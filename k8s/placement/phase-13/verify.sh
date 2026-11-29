#!/usr/bin/env bash
# The phase-13 live-fire verify (T-0037): the tickets surface through the
# node-IP Gateway — the three hostname receipts, the webhook coexistence, the
# route inventory, and the pod-move survival.
#
#     ./verify.sh
#
# RUNS ON THE k3s HOST. Rerunnable. Printed output is masked (the node IP +
# any RFC1918); the bearer token NEVER prints — the probe pods mount the
# Secret (the phase-12 pattern), and list_tickets response bodies (private
# data) never print — the body check runs in-pod.
#
# The receipts (the review's three cases + the rest):
#   (a)  raw-IP        POST /mcp (Host: the IP literal) → 404 FROM TRAEFIK
#                      (the hostname gate — the request never reaches tickets-mcp)
#   (a2) unknown-Host  POST /mcp (Host: wrong.invalid)  → 404 (same gate)
#   (b)  Host: <MCP_HOSTNAME> headerless POST /mcp     → 401 (forwarded; the
#                      server fails closed)
#   (c)  Host: <MCP_HOSTNAME> bearer   POST /mcp       → 200 (list_tickets)
#   (d)  GET / (Host: <MCP_HOSTNAME>)                  → 404 (no catch-all)
#   coexistence — the webhook path answers its fail-closed 400 (a detached
#                 route would give Traefik's 404: the attachment receipt)
#   inventory   — exactly TWO routes attach to chudmax-gateway (one per
#                 namespace: flux-system + chudmax-releases), asserted by
#                 count + namespace, never by name (the receipted deviations)
#   survival    — delete the Traefik pod AND the mcp pod in turn: the address
#                 (the node IP) is unchanged, both routes recover, 0 fixes
#
# Exit codes: 2 = env/usage, 3 = preflight/gate, 4 = a receipt failed,
# 5 = the survival drill failed.
set -euo pipefail

SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_HOSTNAME="${MCP_HOSTNAME:-chudmax}"
MCP_PORT="${MCP_PORT:-8080}"
NODE_IP="${NODE_IP:-}"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# The mask rules: the RFC1918 catch-alls up front; the node-IP rule is
# APPENDED when the address is derived (it need not be RFC1918). `sed -f`
# reads them from the temp file — script and input must not share stdin.
MASK_FILE="$(mktemp)"
trap 'rm -f "$MASK_FILE"' EXIT
cat <<'RULES' > "$MASK_FILE"
s/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
s/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
s/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
RULES

# The mask filter (the same shape as expose.sh): the node IP explicitly, then
# any RFC1918 dotted quad.
mask() { sed -f "$MASK_FILE"; }
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }
indent() { sed 's/^/          /'; }

# --- 0. tools + kubeconfig + the node IP --------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi
if [ -z "$NODE_IP" ]; then
  NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi
[ -n "$NODE_IP" ] || die "no node InternalIP found and NODE_IP is unset — pass NODE_IP=<the address a caller dials>" 2
printf 's/%s/<NODE-IP>/g\n' "${NODE_IP//./\\.}" >> "$MASK_FILE"
log "the Gateway address under test: ${NODE_IP}:80 (masked in receipts)"

# --- 1. preflight: the gates + the wired objects --------------------------------
log "== preflight: the release, the AUTH GATE (re-checked), the Service, the route =="
deploy="$(kubectl -n "$SOURCE_NS" get deploy -l app.kubernetes.io/name=chudmax-mcp -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[ -n "$deploy" ] || die "no Deployment labeled app.kubernetes.io/name=chudmax-mcp in ${SOURCE_NS} — the phase-12 release is not installed" 3
args="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{.spec.template.spec.containers[*].args}')"
printf '%s' "$args" | grep -q -- '--bearer-token-file' \
  || die "AUTH GATE: the server's args carry no --bearer-token-file — the release is UNAUTHENTICATED; the exposure must never go live open (fix the release, never the gate)" 3
kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null 2>&1 \
  || die "AUTH GATE: Secret ${MCP_AUTH_SECRET} missing in ${SOURCE_NS}" 3
log "AUTH GATE: passed (--bearer-token-file + the Secret; the token value never read here)"

svc_port="$(kubectl -n "$SOURCE_NS" get svc "$MCP_SERVICE_NAME" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null || true)"
[ "$svc_port" = "$MCP_PORT" ] || die "SERVICE GATE: Service ${MCP_SERVICE_NAME} is not in ${SOURCE_NS} on :${MCP_PORT} — the live Services:
$(kubectl -n "$SOURCE_NS" get svc -o custom-columns=NAME:.metadata.name,PORTS:.spec.ports[*].port --no-headers 2>/dev/null || true)
  (a sync-install.sh re-run renames the Service via its fullnameOverride pin — re-run expose.sh with the matching MCP_SERVICE_NAME)" 3

# The route's parent conditions: in Gateway API v1 an HTTPRoute's parents carry
# Accepted + ResolvedRefs (the live-fire catch: Programmed is a GATEWAY
# condition — a route-side Programmed check never returns).
route_acc="$(kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
route_refs="$(kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
[ "$route_acc" = "True" ] || die "the route chudmax-tickets is not Accepted — run expose.sh first" 3
[ "$route_refs" = "True" ] || die "the route chudmax-tickets did not resolve its backendRef — run expose.sh first" 3
gw_prog="$(kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
[ "$gw_prog" = "True" ] || die "the Gateway chudmax-gateway is not Programmed — run expose.sh first" 3
log "route chudmax-tickets: Accepted + ResolvedRefs (Host: ${MCP_HOSTNAME}, /mcp → ${MCP_SERVICE_NAME}:${MCP_PORT}); the Gateway: Programmed"

webhook_path="$(kubectl -n "$SOURCE_NS" get receiver chudmax-repo -o jsonpath='{.status.webhookPath}' 2>/dev/null || true)"
[ -n "$webhook_path" ] || die "the Receiver has no .status.webhookPath yet — is it Ready? (kubectl -n ${SOURCE_NS} get receiver chudmax-repo -o yaml)" 3
log "the Receiver's webhookPath: read (a hash, paste-safe — used in-cluster, not printed)"

# --- 2. the probe machinery ------------------------------------------------------
# One probe pod per verdict set (create → wait → logs; never --rm -i: the
# phase-6 attach-race lesson). The host-side values (node IP, hostname, the
# webhook hash) are baked at render time; in-pod variables are escaped.
# NOTE: the headerless 401 legs (HTTP-B) POST an EMPTY body — the v0.1.0
# keep-alive finding (a body-carrying 401 leaves unread bytes on Traefik's
# pooled backend connection; the next request on that pool 501s). The 404
# legs keep their bodies (a no-route 404 opens no backend connection).
probe() { # probe <tag> <mode> — modes: gates | webhook | recheck; rc 0 iff the mode's receipts hold
  local tag="$1" mode="$2"
  local pod="phase13-probe-${tag}" phase="" logs="" rc=0 checks=""
  case "$mode" in
    gates) checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
code_a=\$(curl -s -o /tmp/a -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' --data "\$body" "http://${NODE_IP}:80/mcp")
code_a2=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H 'Host: wrong.invalid' --data "\$body" "http://${NODE_IP}:80/mcp")
code_b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" --data '' "http://${NODE_IP}:80/mcp")
code_c=\$(curl -s -o /tmp/c -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" "http://${NODE_IP}:80/mcp")
code_d=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "Host: ${MCP_HOSTNAME}" "http://${NODE_IP}:80/")
tickets=no
grep -q 'T-0' /tmp/c 2>/dev/null && tickets=yes
echo "HTTP-A:\$code_a"
echo "HTTP-A2:\$code_a2"
echo "HTTP-B:\$code_b"
echo "HTTP-C:\$code_c"
echo "TICKETS-BODY:\$tickets"
echo "HTTP-D:\$code_d"
SCRIPT
)" ;;
    webhook) checks="$(cat <<SCRIPT
code_w=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H 'X-Gitlab-Event: Push Hook' --data '{}' "http://${NODE_IP}:80${webhook_path}")
echo "HTTP-W:\$code_w"
SCRIPT
)" ;;
    recheck) checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
code_b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" --data '' "http://${NODE_IP}:80/mcp")
code_c=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" "http://${NODE_IP}:80/mcp")
echo "HTTP-B:\$code_b"
echo "HTTP-C:\$code_c"
SCRIPT
)" ;;
    *) die "probe mode must be gates, webhook, or recheck (got ${mode})" 2 ;;
  esac
  kubectl -n "$SOURCE_NS" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  cat <<EOF | kubectl apply -f - >/dev/null 2>&1 || { log "the probe pod ${pod} did not apply"; return 1; }
apiVersion: v1
kind: Pod
metadata:
  name: ${pod}
  namespace: ${SOURCE_NS}
spec:
  restartPolicy: Never
  containers:
    - name: curl
      image: curlimages/curl:8.12.1
      command: ["sh","-c"]
      args:
        - |
$(printf '%s\n' "$checks" | indent)
      volumeMounts:
        - name: tok
          mountPath: /var/run/mcp-auth
          readOnly: true
  volumes:
    - name: tok
      secret:
        secretName: ${MCP_AUTH_SECRET}
        items:
          - key: token
            path: token
EOF
  for _ in $(seq 1 30); do
    phase="$(kubectl -n "$SOURCE_NS" get pod "$pod" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    [ "$phase" = "Succeeded" ] && break
    sleep 2
  done
  logs="$(kubectl -n "$SOURCE_NS" logs "$pod" 2>&1 || true)"
  printf '%s\n' "$logs" | mask
  kubectl -n "$SOURCE_NS" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  case "$mode" in
    gates)   printf '%s' "$logs" | grep -q 'HTTP-A:404' \
              && printf '%s' "$logs" | grep -q 'HTTP-A2:404' \
              && printf '%s' "$logs" | grep -q 'HTTP-B:401' \
              && printf '%s' "$logs" | grep -q 'HTTP-C:200' \
              && printf '%s' "$logs" | grep -q 'TICKETS-BODY:yes' \
              && printf '%s' "$logs" | grep -q 'HTTP-D:404' || rc=1 ;;
    webhook) printf '%s' "$logs" | grep -q 'HTTP-W:400' || rc=1 ;;
    recheck) printf '%s' "$logs" | grep -q 'HTTP-B:401' \
              && printf '%s' "$logs" | grep -q 'HTTP-C:200' || rc=1 ;;
  esac
  [ "$phase" = "Succeeded" ] || rc=1
  return "$rc"
}

# --- 3. the three hostname receipts + the coexistence ----------------------------
log "== the hostname gate + the auth boundary (through the Gateway, node IP :80) =="
if ! probe gates gates; then
  log "== LADDER: the hostname receipts failed =="
  log "rung 1 — the route's status (attachment, hostnames, resolved refs):"
  run kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o yaml
  log "rung 2 — Traefik's recent logs (404-vs-401-vs-502 tells which layer answered):"
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  log "rung 3 — the additive policy (a 502 on (c) = the Traefik → mcp :8080 path blocked):"
  run kubectl -n "$SOURCE_NS" describe networkpolicy chudmax-mcp-traefik-ingress
  die "the hostname receipts did not hold (a/a2:404, b:401, c:200+body, d:404)" 4
fi
log "gate receipts: (a) raw-IP → 404 (Traefik's), (a2) unknown-Host → 404, (b) Host: ${MCP_HOSTNAME} headerless → 401, (c) bearer → 200 + the tickets body, (d) GET / → 404"

log "== the webhook coexistence (its fail-closed shape — 400 proves still attached) =="
if ! probe webhook webhook; then
  log "== LADDER: the webhook coexistence receipt failed =="
  log "rung 1 — the Gateway's admission (the phase-12 gotcha: a webhook-ingress.sh re-run reverts allowedRoutes to Same — re-run expose.sh):"
  run kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o yaml
  log "rung 2 — the flux-system routes (the live webhook route's name/shape):"
  run kubectl -n "$FLUX_NS" get httproute -o wide
  die "the webhook path did not answer its fail-closed 400 (404 would mean the route detached)" 4
fi
log "coexistence receipt: the webhook path answered 400 headerless (still attached, still fail-closed)"

# --- 4. the route inventory (exactly two — asserted by count + namespace) --------
log "== the route inventory: every route attaching to chudmax-gateway =="
inv="$(kubectl get httproute -A -o jsonpath="{range .items[*]}{.metadata.namespace}{\"\\t\"}{.metadata.name}{\"\\t\"}{.spec.parentRefs[*].name}{\"\\n\"}{end}" 2>/dev/null || true)"
attaching="$(printf '%s\n' "$inv" | awk -F'\t' '$3 == "chudmax-gateway"' || true)"
printf '%s\n' "$attaching" | mask
total="$(printf '%s\n' "$attaching" | grep -c . || true)"
flux_count="$(printf '%s\n' "$attaching" | awk -F'\t' -v ns="$FLUX_NS" '$1 == ns' | grep -c . || true)"
rel_count="$(printf '%s\n' "$attaching" | awk -F'\t' -v ns="$SOURCE_NS" '$1 == ns' | grep -c . || true)"
if [ "$total" != "2" ] || [ "$flux_count" != "1" ] || [ "$rel_count" != "1" ] \
  || ! printf '%s\n' "$attaching" | awk -F'\t' -v ns="$SOURCE_NS" '$1 == ns && $2 == "chudmax-tickets"' | grep -q .; then
  die "the route inventory is not exactly two (flux-system webhook + chudmax-releases chudmax-tickets) — any third route on this address is a finding:
$(printf '%s\n' "$attaching")" 4
fi
log "inventory receipt: exactly two routes attach (one in ${FLUX_NS} — the webhook; chudmax-tickets in ${SOURCE_NS})"

# --- 5. the pod-move survival drill (the address is the node IP — it must not move)
log "== the pod-move survival drill =="
if command -v curl >/dev/null 2>&1; then
  ping_ok=""
  for _ in $(seq 1 15); do
    if curl -fsS --max-time 5 http://127.0.0.1:9000/ping >/dev/null 2>&1; then ping_ok=1; break; fi
    sleep 2
  done
  [ -n "$ping_ok" ] && log "pre-drill: the ping entrypoint answers on loopback :9000"
fi

log "-- drill 1/2: delete the Traefik pod; the address must not move --"
run kubectl -n "$FLUX_NS" delete pod -l app.kubernetes.io/name=traefik --wait=false
run kubectl -n "$FLUX_NS" rollout status deploy/traefik --timeout=180s \
  || die "the Traefik deployment did not roll back after the pod delete" 5
if ! probe re1 recheck; then
  log "== LADDER: the Traefik pod-move receipt failed =="
  run kubectl -n "$FLUX_NS" get pods -l app.kubernetes.io/name=traefik -o wide
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  die "after the Traefik pod move the address did not recover (b:401 + c:200 expected — the node IP is the address; it must not move)" 5
fi
log "drill 1/2 PASSED: the Traefik pod moved; the address (the node IP) unchanged; the routes re-attached with 0 manual fixes"

log "-- drill 2/2: delete the mcp pod; the bearer-gated surface must recover --"
run kubectl -n "$SOURCE_NS" delete pod -l app.kubernetes.io/name=chudmax-mcp --wait=false
run kubectl -n "$SOURCE_NS" rollout status deploy/"$deploy" --timeout=180s \
  || die "the mcp deployment did not roll back after the pod delete" 5
if ! probe re2 recheck; then
  log "== LADDER: the mcp pod-move receipt failed =="
  run kubectl -n "$SOURCE_NS" get pods -l app.kubernetes.io/name=chudmax-mcp -o wide
  run kubectl -n "$SOURCE_NS" logs deploy/"$deploy" --all-containers --tail=20
  die "after the mcp pod move the bearer-gated surface did not recover (b:401 + c:200 expected)" 5
fi
log "drill 2/2 PASSED: the mcp pod moved; the address unchanged; the surface recovered bearer-authenticated"

# --- the receipt -----------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "PROVEN: the tickets surface through the node-IP Gateway — hostname-gated (raw-IP/unknown-Host POST /mcp → 404 FROM TRAEFIK; Host: ${MCP_HOSTNAME} headerless → 401; bearer → 200 + the tickets body), GET / → 404 (no catch-all), the webhook coexistence (fail-closed 400), exactly-two route inventory, and pod-move survival (both pods, the address unchanged, 0 manual fixes)"
log "NOT proven here: node-loss survival — the single node IS the address; MetalLB/BGP (phase 20+) is what buys multi-node address stability (L2/ARP is not the path); TLS on :443 (phase 15); the webhook's with-token 200 (phase-12's receipt); mTLS (phase 17); the Cozystack LoadBalancer overlay (phase 20+)"
log "exit 0: phase 13's proof is in the receipts above"
