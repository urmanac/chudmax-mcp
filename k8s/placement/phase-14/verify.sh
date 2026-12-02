#!/usr/bin/env bash
# The phase-14 post-cutover verify (T-0037): the ticket-server cutover's proof.
#
#     ./verify.sh
#
# RUNS ON THE k3s HOST, AFTER cutover.sh AND the human's edit + engine restart.
# Rerunnable. Printed output is masked (the node IP + any RFC1918 + ANY
# `Bearer <value>`); the bearer token NEVER prints — the probe pods mount the
# Secret (the phase-12 pattern), list_tickets response bodies (private data)
# never print — the body check runs in-pod, and the install-record check greps
# presence only.
#
# The receipts:
#   desync      — ONE pooled connection (a single curl with --next sections):
#                 bearer-with-body 200, headerless-with-body 401, the IMMEDIATE
#                 NEXT bearer request 200 (the v0.1.1 fix; on 0.1.0 the third
#                 leg deterministically 501s — the poisoned pool)
#   (a)  raw-IP        POST /mcp (JSON body) → 404 FROM TRAEFIK (the hostname gate)
#   (a2) unknown-Host  POST /mcp (Host: wrong.invalid, body) → 404 (same gate)
#   (b)  Host: <MCP_HOSTNAME> headerless POST /mcp WITH A JSON BODY → 401
#        (the v0.1.0 empty-body workaround is RETIRED — at 0.1.1 the 401 closes
#        the connection, so bodies are safe)
#   (c)  Host: <MCP_HOSTNAME> bearer POST /mcp → 200 (the list_tickets body)
#   (d)  GET / (Host: <MCP_HOSTNAME>) → 404 (no catch-all)
#   coexistence — the webhook path keeps its fail-closed 400 (a detached route
#                 would give Traefik's 404: the attachment receipt)
#   inventory   — exactly TWO routes attach to chudmax-gateway (one per
#                 namespace), asserted by count + namespace, never by name
#   drills      — delete the Traefik pod AND the mcp pod in turn: the address
#                 (the node IP) is unchanged, the surface recovers (re-proven
#                 at 0.1.1 — the upgrade is exactly the change that could break it)
#   config      — the human's MODEL INSTALL RECORD
#                 (~/.local/share/strata/install/strata-<model>.json) carries
#                 the chudmax-tickets entry (url + the Bearer header; the value
#                 never prints) and is chmod 600 (the perms receipt)
#
# Exit codes: 2 = env/usage, 3 = preflight/gate, 4 = a receipt failed.
set -euo pipefail

SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_HOSTNAME="${MCP_HOSTNAME:-chudmax}"
MCP_PORT="${MCP_PORT:-8080}"
ROUTE="${ROUTE:-chudmax-tickets}"
GATEWAY="${GATEWAY:-chudmax-gateway}"
CHART_VERSION="${CHART_VERSION:-0.1.1}"
NODE_IP="${NODE_IP:-}"
INSTALL_RECORD="${INSTALL_RECORD:-}"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# The mask rules: the RFC1918 catch-alls + the bearer rule (the install record
# carries the real token — nothing that ever touches it may print it). The
# node-IP rule is APPENDED when the address is derived. `sed -f` reads the
# rules from the temp file — the script and its input must not share stdin.
MASK_FILE="$(mktemp)"
trap 'rm -f "$MASK_FILE"' EXIT
cat <<'RULES' > "$MASK_FILE"
s/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
s/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
s/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g
s/[Bb]earer [A-Za-z0-9._~+/=-]\{8,\}/Bearer <MASKED>/g
RULES

mask() { sed -f "$MASK_FILE"; }
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }
indent() { sed 's/^/          /'; }

# --- 0. tools + kubeconfig + the node IP (the no-cluster fail-fast) -----------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi
run kubectl get --raw=/healthz --request-timeout=10s >/dev/null \
  || die "the cluster is not reachable (kubectl get --raw=/healthz failed) — run this on the k3s host with a working kubeconfig" 2
if [ -z "$NODE_IP" ]; then
  NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi
[ -n "$NODE_IP" ] || die "no node InternalIP found and NODE_IP is unset — pass NODE_IP=<the address a caller dials>" 2
printf 's/%s/<NODE-IP>/g\n' "${NODE_IP//./\\.}" >> "$MASK_FILE"
log "the Gateway address under test: ${NODE_IP}:80 (masked in receipts)"

# --- 1. preflight: the gates + the wired objects + the 0.1.1 image receipt -------
log "== preflight: the release, the AUTH GATE, the Service, the route, the images =="
deploy="$(kubectl -n "$SOURCE_NS" get deploy -l app.kubernetes.io/name=chudmax-mcp -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[ -n "$deploy" ] || die "no Deployment labeled app.kubernetes.io/name=chudmax-mcp in ${SOURCE_NS} — the phase-12 release is not installed" 3
args="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{.spec.template.spec.containers[*].args}')"
printf '%s' "$args" | grep -q -- '--bearer-token-file' \
  || die "AUTH GATE: the server's args carry no --bearer-token-file — the release is UNAUTHENTICATED; the exposure must never go live open (fix the release, never the gate)" 3
kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null 2>&1 \
  || die "AUTH GATE: Secret ${MCP_AUTH_SECRET} missing in ${SOURCE_NS}" 3
log "AUTH GATE: passed (--bearer-token-file + the Secret; the token value never read here)"

imgs="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}={.image}{"\n"}{end}')"
[ -n "$imgs" ] || die "could not read the Deployment's container images" 3
not_new="$(printf '%s\n' "$imgs" | grep -v ":${CHART_VERSION}$" || true)"
if [ -n "$not_new" ]; then
  die "the release's containers are not all on :${CHART_VERSION}:
${not_new}
  run phase-14's cutover.sh first (it upgrades with --reset-then-reuse-values and asserts the images —
  plain --reuse-values preserves the OLD chart's default image tags: the chart version lies, these do not)" 3
fi
printf '%s\n' "$imgs" | while IFS= read -r line; do
  [ -n "$line" ] && log "on ${CHART_VERSION}: ${line}"
done
log "IMAGE receipt: every container runs :${CHART_VERSION}"

svc_port="$(kubectl -n "$SOURCE_NS" get svc "$MCP_SERVICE_NAME" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null || true)"
[ "$svc_port" = "$MCP_PORT" ] || die "SERVICE GATE: Service ${MCP_SERVICE_NAME} is not in ${SOURCE_NS} on :${MCP_PORT} — the live Services:
$(kubectl -n "$SOURCE_NS" get svc -o custom-columns=NAME:.metadata.name,PORTS:.spec.ports[*].port --no-headers 2>/dev/null || true)
  (a sync-install.sh re-run renames the Service via its fullnameOverride pin — re-run expose.sh with the matching MCP_SERVICE_NAME)" 3

# The route's parent conditions: Accepted + ResolvedRefs (Programmed is a
# GATEWAY condition — the phase-13 live-fire catch).
route_acc="$(kubectl -n "$SOURCE_NS" get httproute "$ROUTE" -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
route_refs="$(kubectl -n "$SOURCE_NS" get httproute "$ROUTE" -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
[ "$route_acc" = "True" ] || die "the route ${ROUTE} is not Accepted — run phase-13's expose.sh first" 3
[ "$route_refs" = "True" ] || die "the route ${ROUTE} did not resolve its backendRef — run phase-13's expose.sh first" 3
gw_prog="$(kubectl -n "$FLUX_NS" get gateway "$GATEWAY" -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
[ "$gw_prog" = "True" ] || die "the Gateway ${GATEWAY} is not Programmed — run phase-13's expose.sh first" 3
log "route ${ROUTE}: Accepted + ResolvedRefs (Host: ${MCP_HOSTNAME}, /mcp → ${MCP_SERVICE_NAME}:${MCP_PORT}); the Gateway: Programmed"

webhook_path="$(kubectl -n "$SOURCE_NS" get receiver chudmax-repo -o jsonpath='{.status.webhookPath}' 2>/dev/null || true)"
[ -n "$webhook_path" ] || die "the Receiver has no .status.webhookPath yet — is it Ready? (kubectl -n ${SOURCE_NS} get receiver chudmax-repo -o yaml)" 3
log "the Receiver's webhookPath: read (a hash, paste-safe — used in-cluster, not printed)"

# --- 2. the probe machinery ------------------------------------------------------
# One probe pod per verdict set (create → wait → logs; never --rm -i: the
# phase-6 attach-race lesson). The host-side values (node IP, hostname, the
# webhook hash) are baked at render time; in-pod variables are escaped.
# PHASE-14: the headerless 401 leg (HTTP-B) POSTS A REAL JSON BODY — the
# v0.1.0 empty-body workaround is RETIRED (at 0.1.1 the 401 closes the
# connection; the image receipt above is the proof the fix is aboard).
probe() { # probe <tag> <mode> — modes: gates | desync | webhook | recheck; rc 0 iff the mode's receipts hold
  local tag="$1" mode="$2"
  local pod="phase14-probe-${tag}" phase="" logs="" rc=0 checks=""
  case "$mode" in
    gates) checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
code_a=\$(curl -s -o /tmp/a -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' --data "\$body" "http://${NODE_IP}:80/mcp")
code_a2=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H 'Host: wrong.invalid' --data "\$body" "http://${NODE_IP}:80/mcp")
code_b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" --data "\$body" "http://${NODE_IP}:80/mcp")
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
    desync) checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
codes=\$(curl -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" \\
    "http://${NODE_IP}:80/mcp" \\
  --next -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    --data "\$body" "http://${NODE_IP}:80/mcp" \\
  --next -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" \\
    "http://${NODE_IP}:80/mcp")
c1=\$(printf '%s' "\$codes" | sed -n 1p)
c2=\$(printf '%s' "\$codes" | sed -n 2p)
c3=\$(printf '%s' "\$codes" | sed -n 3p)
echo "DESYNC-1:\$c1"
echo "DESYNC-2:\$c2"
echo "DESYNC-3:\$c3"
SCRIPT
)" ;;
    webhook) checks="$(cat <<SCRIPT
code_w=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H 'X-Gitlab-Event: Push Hook' --data '{}' "http://${NODE_IP}:80${webhook_path}")
echo "HTTP-W:\$code_w"
SCRIPT
)" ;;
    recheck) checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
code_b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" --data "\$body" "http://${NODE_IP}:80/mcp")
code_c=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" "http://${NODE_IP}:80/mcp")
echo "HTTP-B:\$code_b"
echo "HTTP-C:\$code_c"
SCRIPT
)" ;;
    *) die "probe mode must be gates, desync, webhook, or recheck (got ${mode})" 2 ;;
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
    desync)  printf '%s' "$logs" | grep -q 'DESYNC-1:200' \
              && printf '%s' "$logs" | grep -q 'DESYNC-2:401' \
              && printf '%s' "$logs" | grep -q 'DESYNC-3:200' || rc=1 ;;
    webhook) printf '%s' "$logs" | grep -q 'HTTP-W:400' || rc=1 ;;
    recheck) printf '%s' "$logs" | grep -q 'HTTP-B:401' \
              && printf '%s' "$logs" | grep -q 'HTTP-C:200' || rc=1 ;;
  esac
  [ "$phase" = "Succeeded" ] || rc=1
  return "$rc"
}

# --- 3. the desync proof + the boundary at 0.1.1 + the coexistence ----------------
log "== the DESYNC PROOF (one pooled connection — 200 / 401 / the immediate next 200) =="
if ! probe d1 desync; then
  log "== LADDER: the desync proof failed =="
  log "rung 1 — the IMAGE receipt above is the truth (a third-leg 501 = the fix is NOT aboard):"
  run kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}={.image}{"\n"}{end}'
  log "rung 2 — Traefik's recent logs (a poisoned pool 501s the next request on it):"
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  die "the desync proof did not hold (expected 200/401/200 on ONE pooled connection)" 4
fi
log "desync receipt: bearer-with-body 200, headerless-with-body 401, the IMMEDIATE NEXT bearer request 200 (one pooled connection — the v0.1.1 fix)"

log "== the hostname gate + the auth boundary re-proven at ${CHART_VERSION} (with bodies — the workaround is retired) =="
if ! probe gates gates; then
  log "== LADDER: the hostname receipts failed =="
  log "rung 1 — the route's status (attachment, hostnames, resolved refs):"
  run kubectl -n "$SOURCE_NS" get httproute "$ROUTE" -o yaml
  log "rung 2 — Traefik's recent logs (404-vs-401-vs-502 tells which layer answered):"
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  log "rung 3 — the additive policy (a 502 on (c) = the Traefik → mcp :8080 path blocked):"
  run kubectl -n "$SOURCE_NS" describe networkpolicy chudmax-mcp-traefik-ingress
  die "the hostname receipts did not hold (a/a2:404, b-with-body:401, c:200+body, d:404)" 4
fi
log "gate receipts: (a) raw-IP → 404 (Traefik's), (a2) unknown-Host → 404, (b) Host: ${MCP_HOSTNAME} headerless WITH BODY → 401, (c) bearer → 200 + the tickets body, (d) GET / → 404"

log "== the webhook coexistence (its fail-closed shape — 400 proves still attached) =="
if ! probe webhook webhook; then
  log "== LADDER: the webhook coexistence receipt failed =="
  log "rung 1 — the Gateway's admission (the phase-12 gotcha: a webhook-ingress.sh re-run reverts allowedRoutes to Same — re-run phase-13's expose.sh):"
  run kubectl -n "$FLUX_NS" get gateway "$GATEWAY" -o yaml
  log "rung 2 — the flux-system routes (the live webhook route's name/shape):"
  run kubectl -n "$FLUX_NS" get httproute -o wide
  die "the webhook path did not answer its fail-closed 400 (404 would mean the route detached)" 4
fi
log "coexistence receipt: the webhook path answered 400 headerless (still attached, still fail-closed)"

# --- 4. the route inventory (exactly two — asserted by count + namespace) --------
log "== the route inventory: every route attaching to ${GATEWAY} =="
inv="$(kubectl get httproute -A -o jsonpath="{range .items[*]}{.metadata.namespace}{\"\\t\"}{.metadata.name}{\"\\t\"}{.spec.parentRefs[*].name}{\"\\n\"}{end}" 2>/dev/null || true)"
attaching="$(printf '%s\n' "$inv" | awk -F'\t' -v gw="$GATEWAY" '$3 == gw' || true)"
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

# --- 5. the pod-move survival drills at 0.1.1 (the address is the node IP) --------
log "== the pod-move survival drills (re-proven at ${CHART_VERSION} — the upgrade is exactly the change that could break them) =="
if command -v curl >/dev/null 2>&1; then
  ping_ok=""
  for _ in $(seq 1 15); do
    if curl -fsS --max-time 5 http://127.0.0.1:9000/ping >/dev/null 2>&1; then ping_ok=1; break; fi
    sleep 2
  done
  if [ -n "$ping_ok" ]; then
    log "pre-drill: the ping entrypoint answers on loopback :9000"
  fi
fi

log "-- drill 1/2: delete the Traefik pod; the address must not move --"
run kubectl -n "$FLUX_NS" delete pod -l app.kubernetes.io/name=traefik --wait=false
run kubectl -n "$FLUX_NS" rollout status deploy/traefik --timeout=180s \
  || die "the Traefik deployment did not roll back after the pod delete" 4
if ! probe re1 recheck; then
  log "== LADDER: the Traefik pod-move receipt failed =="
  run kubectl -n "$FLUX_NS" get pods -l app.kubernetes.io/name=traefik -o wide
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  die "after the Traefik pod move the address did not recover (b:401 + c:200 expected — the node IP is the address; it must not move)" 4
fi
log "drill 1/2 PASSED: the Traefik pod moved; the address (the node IP) unchanged; the routes re-attached with 0 manual fixes"

log "-- drill 2/2: delete the mcp pod; the bearer-gated surface must recover --"
run kubectl -n "$SOURCE_NS" delete pod -l app.kubernetes.io/name=chudmax-mcp --wait=false
run kubectl -n "$SOURCE_NS" rollout status deploy/"$deploy" --timeout=180s \
  || die "the mcp deployment did not roll back after the pod delete" 4
if ! probe re2 recheck; then
  log "== LADDER: the mcp pod-move receipt failed =="
  run kubectl -n "$SOURCE_NS" get pods -l app.kubernetes.io/name=chudmax-mcp -o wide
  run kubectl -n "$SOURCE_NS" logs deploy/"$deploy" --all-containers --tail=20
  die "after the mcp pod move the bearer-gated surface did not recover (b:401 + c:200 expected)" 4
fi
log "drill 2/2 PASSED: the mcp pod moved; the address unchanged; the surface recovered bearer-authenticated"

# --- 6. the config check: the human's one edit, verified --------------------------
# The DURABLE edit target is the MODEL INSTALL RECORD
# (~/.local/share/strata/install/strata-<model>.json — the active installs are
# the ones ~/.config/strata/settings.json lists under 'installs'). The launch
# file (~/.local/state/strata/launch/<preset>.json) is REBUILT by 'strata
# launch' from the record on every run (the T-0023 lesson, verified live) —
# it is never the target and never checked.
log "== the config check: the engine's MODEL INSTALL RECORD carries the chudmax-tickets entry =="
install_dir="${HOME}/.local/share/strata/install"
if [ -z "$INSTALL_RECORD" ]; then
  for f in "$install_dir"/strata-*.json; do
    [ -e "$f" ] || continue
    if grep -qs 'chudmax-tickets' "$f"; then
      INSTALL_RECORD="$f"
      break
    fi
  done
fi
if [ -z "$INSTALL_RECORD" ] || [ ! -f "$INSTALL_RECORD" ]; then
  die "no install record carrying the chudmax-tickets entry found (${install_dir}/strata-<model>.json; set INSTALL_RECORD=<path> if the engine runs as another user; the ACTIVE installs are the ones ~/.config/strata/settings.json lists under 'installs'). THE LAUNCH FILE ~/.local/state/strata/launch/<preset>.json IS NOT THE TARGET — 'strata launch' rebuilds it from the record on every run (the T-0023 lesson)" 3
fi
log "the install record: ${INSTALL_RECORD}"

# Presence checks — grep only; the record carries the real token, nothing prints.
grep -q 'chudmax-tickets' "$INSTALL_RECORD" \
  || die "the install record carries no chudmax-tickets entry — merge the cutover.sh snippet (under mcp_servers / mcpServers / mcp — adopt.py preserves all three spellings) and restart the engine" 4
grep -q "http://${MCP_HOSTNAME}/mcp" "$INSTALL_RECORD" \
  || die "the install record carries no http://${MCP_HOSTNAME}/mcp url — the phase-13 route is hostname-gated (Host: ${MCP_HOSTNAME}); other URLs do not match the route" 4

if command -v python3 >/dev/null 2>&1; then
  want_url="http://${MCP_HOSTNAME}/mcp"
  if python3 - "$INSTALL_RECORD" "$want_url" <<'PY'
import json, sys
path, want_url = sys.argv[1], sys.argv[2]
with open(path) as fh:
    cfg = json.load(fh)
entry = None
holder = None
for key in ("mcp_servers", "mcpServers", "mcp"):
    srv = cfg.get(key) if isinstance(cfg, dict) else None
    if isinstance(srv, dict) and "chudmax-tickets" in srv:
        holder, entry = key, srv["chudmax-tickets"]
        break
assert entry is not None, "no chudmax-tickets entry under mcp_servers/mcpServers/mcp"
assert isinstance(entry, dict), "the chudmax-tickets entry is not an object"
assert entry.get("url") == want_url, "the entry's url is not " + want_url
hdrs = entry.get("headers") or {}
auth = hdrs.get("Authorization") or hdrs.get("authorization") or ""
assert auth.startswith("Bearer "), "the Authorization header is not the Bearer shape"
assert len(auth) > len("Bearer "), "the Bearer value is empty"
print("CONFIG-JSON:valid (the entry under " + holder + ")")
PY
  then
    log "config receipt: the chudmax-tickets entry is present and JSON-valid (url + the Bearer header; the value never printed)"
  else
    die "the install record does not parse as JSON, or the chudmax-tickets entry is malformed (the merge went wrong?) — fix the edit and re-run" 4
  fi
else
  grep -q 'Bearer' "$INSTALL_RECORD" \
    || die "the install record carries no Bearer-shaped Authorization header (python3 absent — the grep-shape fallback)" 4
  log "config receipt (grep-shape — python3 absent on this host): the entry, the url, and the Bearer header are present (the value never printed)"
fi

# The perms invariant: the record now holds the bearer header (the Secret's
# value) — group/other must be closed (chmod 600; the cutover instructions ask
# for it, and the already-carrying records were chmod'd on the way in).
rec_perm="$(stat -c '%a' "$INSTALL_RECORD" 2>/dev/null || true)"
case "$rec_perm" in
  *00) log "perms receipt: the install record is ${rec_perm} (group/other closed — the bearer header's home is 600)" ;;
  *) die "the install record's perms are ${rec_perm}, not 600 — the file holds the Authorization: Bearer header (the Secret's value): chmod 600 ${INSTALL_RECORD}, then re-run" 4 ;;
esac

# --- 7. the engine-side receipt (the human's tool call — the live-fire proof) -----
log "== the engine-side receipt (the human runs this — the scripts cannot drive the engine) =="
log "the cutover's final proof is a tool call THROUGH the restarted engine:"
log "  1. in a Strata session on the host, ask the engine to list tickets via chudmax-tickets"
log "     (the hub's registered-by-url server — the restart rebuilt the launch file from the"
log "     install record, which is how the entry reached the hub)"
log "  2. the answer's repo_facts origin should report the CLUSTER's artifact revision (the pod's"
log "     mounted copy — the Flux-synced main@sha1:…), NOT the host clone's HEAD: that is the"
log "     T-0024/T-0027 close-out's proof point — the engine no longer depends on the host clone's"
log "     freshness (the clone + the git-pull line leave the ticket path)"
log "  3. paste the receipt SANITIZED (the tool output carries private ticket subjects — mask them;"
log "     receipts record codes + facts, never bodies, never tokens)"

# --- the receipt -----------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "PROVEN: the release on ${CHART_VERSION} (the image receipt), the desync fix through the Gateway (200/401/200 on ONE pooled connection), the boundary re-proven at ${CHART_VERSION} (a/a2:404, b-with-body:401, c:200+body, d:404), the webhook coexistence (fail-closed 400), exactly-two route inventory, pod-move survival (both pods, the address unchanged)"
log "CONFIG: the model install record (${INSTALL_RECORD}) carries the chudmax-tickets url entry (shape-verified, chmod 600; the token never printed)"
log "NOT proven here: the engine actually CALLING through the hub (the human's tool-call receipt — the instructions above); node-loss survival (the MetalLB/BGP trade, phase 20+); TLS on :443 (phase 15); mTLS (phase 17)"
log "exit 0: the post-cutover proof is in the receipts above"
