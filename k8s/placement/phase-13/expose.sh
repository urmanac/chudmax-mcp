#!/usr/bin/env bash
# The phase-13 exposure wiring (T-0037): tickets-mcp rides the phase-12
# Gateway at the node-IP address — no MetalLB (deferred to phase 20+ BGP).
#
#     ./expose.sh
#
# RUNS ON THE k3s HOST (the phase-11/12 operating mode). Rerunnable. Printed
# output is masked (the node IP + any RFC1918 — paste-safe); no credential
# value is ever handled here — the Secret is referenced by name only.
#
# What it does:
#   1. preflight — tools; the release (by the chart's stable name label); the
#      AUTH GATE (the deployment's args carry --bearer-token-file AND the
#      Secret exists — die legibly otherwise, NEVER attach an unauthenticated
#      surface); the SERVICE GATE (MCP_SERVICE_NAME exists live on :8080 — die
#      with the namespace's Service list otherwise; a sync-install.sh re-run
#      renames the Service via its fullnameOverride pin); the Traefik pod
#      label receipt (the NetworkPolicy must match what actually runs); the
#      Receiver (the webhook leg's backend — the coexistence precondition);
#   2. applies the widened Gateway (allowedRoutes In [flux-system,
#      chudmax-releases] — the LIVE webhook route must never detach);
#   3. applies the additive Traefik-ingress NetworkPolicy (the chart's ingress
#      policy is same-namespace-only — required on enforcing CNIs);
#   4. renders + applies the tickets HTTPRoute (hostname- + path-gated);
#   5. waits for the route's Programmed=True and runs the in-cluster smoke
#      call (bearer-aware probe pod mounting the Secret) through the node IP.
#
# Exit codes: 2 = environment/precondition, 3 = the auth/service gate,
# 4 = the apply/Programmed/smoke call did not take.
set -euo pipefail

SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_HOSTNAME="${MCP_HOSTNAME:-chudmax}"
MCP_PORT="${MCP_PORT:-8080}"
NODE_IP="${NODE_IP:-}"
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
SMOKE_POD="phase13-expose-smoke"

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

# The mask filter: the derived/overridden node IP explicitly, then ANY RFC1918
# dotted quad (bare or /CIDR).
mask() { sed -f "$MASK_FILE"; }
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

# --- 0. tools + kubeconfig ----------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi

# The node IP: env override wins; otherwise the first node's InternalIP (the
# smoke cluster is single-node; a multi-node cluster is a phase-20+ story).
if [ -z "$NODE_IP" ]; then
  NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi
[ -n "$NODE_IP" ] || die "no node InternalIP found and NODE_IP is unset — pass NODE_IP=<the address a caller dials>" 2
printf 's/%s/<NODE-IP>/g\n' "${NODE_IP//./\\.}" >> "$MASK_FILE"
log "the Gateway address: ${NODE_IP}:80 (the node IP — hostNetwork; masked in receipts)"

# --- 1. the preflight gates -----------------------------------------------------
log "== preflight: the release, the AUTH GATE, the SERVICE GATE, the Traefik labels =="
deploy="$(kubectl -n "$SOURCE_NS" get deploy -l app.kubernetes.io/name=chudmax-mcp -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[ -n "$deploy" ] || die "no Deployment labeled app.kubernetes.io/name=chudmax-mcp in ${SOURCE_NS} — the phase-12 release is not installed (sync-install.sh)" 3
log "release deployment: ${deploy}"

# THE AUTH GATE (the 2026-11-25 invariant, mechanical): no bearer-token-file
# arg + no Secret → no route, ever.
args="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{.spec.template.spec.containers[*].args}')"
printf '%s' "$args" | grep -q -- '--bearer-token-file' \
  || die "AUTH GATE: the server deployment's args carry no --bearer-token-file — the release is UNAUTHENTICATED and the route will not attach.
  (server.auth.enabled=true is the standing rule — the exposure must never go live open; fix the release, never the gate)" 3
kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null 2>&1 \
  || die "AUTH GATE: Secret ${MCP_AUTH_SECRET} is missing in ${SOURCE_NS} — the bearer-token milestone (key token) precedes the exposure" 3
log "AUTH GATE: passed (--bearer-token-file in the args; Secret ${MCP_AUTH_SECRET} present — the token value is never read here)"

# THE SERVICE GATE (the naming gotcha): the live Service must exist on :8080.
svc_port="$(kubectl -n "$SOURCE_NS" get svc "$MCP_SERVICE_NAME" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null || true)"
[ "$svc_port" = "$MCP_PORT" ] || die "SERVICE GATE: Service ${MCP_SERVICE_NAME} is not in ${SOURCE_NS} on :${MCP_PORT} — the live Services:
$(kubectl -n "$SOURCE_NS" get svc -o custom-columns=NAME:.metadata.name,PORTS:.spec.ports[*].port --no-headers 2>/dev/null || true)
  (a sync-install.sh re-run renames the Service via its fullnameOverride pin — re-run this script with the matching MCP_SERVICE_NAME)" 3
log "SERVICE GATE: passed (Service ${MCP_SERVICE_NAME} on :${MCP_PORT})"

# The Traefik pod label receipt — the NetworkPolicy must match what runs.
traefik_pod="$(kubectl -n "$FLUX_NS" get pods -l app.kubernetes.io/name=traefik -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[ -n "$traefik_pod" ] || die "no pods labeled app.kubernetes.io/name=traefik in ${FLUX_NS} — the phase-12 Traefik install is missing (webhook-ingress.sh), or the labels differ: receipt the real ones (kubectl -n ${FLUX_NS} get pods --show-labels) and align the policy" 3
log "Traefik pod: ${traefik_pod} (label app.kubernetes.io/name=traefik — the policy's podSelector matches)"

kubectl -n "$SOURCE_NS" get receiver chudmax-repo >/dev/null 2>&1 \
  || die "the Receiver chudmax-repo is not in ${SOURCE_NS} — the phase-12 webhook leg must be in place before this phase (its route shares the Gateway)" 3

# --- 2/3. the widened Gateway + the additive policy ------------------------------
log "== apply the widened Gateway (allowedRoutes In [flux-system, chudmax-releases]) =="
run kubectl apply -f "$KIT_DIR/gateway.yaml" || die "the Gateway update did not apply — see the masked output above" 4
log "== apply the additive Traefik-ingress NetworkPolicy =="
run kubectl apply -f "$KIT_DIR/networkpolicy-traefik-ingress.yaml" || die "the NetworkPolicy did not apply — see the masked output above" 4

# --- 4. the tickets HTTPRoute (placeholders substituted at run time) -------------
log "== render + apply the tickets HTTPRoute (Host: ${MCP_HOSTNAME}, /mcp → ${MCP_SERVICE_NAME}:${MCP_PORT}) =="
sed -e "s|__MCP_HOSTNAME__|${MCP_HOSTNAME}|" \
    -e "s|__MCP_SERVICE_NAME__|${MCP_SERVICE_NAME}|" \
    "$KIT_DIR/httproute-tickets.yaml" | run kubectl apply -f - \
  || die "the tickets HTTPRoute did not apply — see the masked output above" 4

# --- 5. the attachment receipt + the smoke call ----------------------------------
# In Gateway API v1 the ROUTE's parent conditions are Accepted + ResolvedRefs
# (the live-fire catch: Programmed is a GATEWAY condition — a route-side
# Programmed wait never returns; Traefik sets Accepted/ResolvedRefs on the
# route and Programmed on the Gateway). The receipts: the route Accepted=True
# + ResolvedRefs=True, the Gateway Programmed=True.
log "== the route's parent acceptance (Accepted + ResolvedRefs) and the Gateway's Programmed =="
route_acc=""
route_refs=""
for _ in $(seq 1 30); do
  route_acc="$(kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
  route_refs="$(kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
  [ "$route_acc" = "True" ] && [ "$route_refs" = "True" ] && break
  sleep 2
done
[ "$route_acc" = "True" ] || die "the tickets HTTPRoute did not reach Accepted=True — check the Gateway's status and Traefik's logs (kubectl -n ${FLUX_NS} get gateway chudmax-gateway -o yaml)" 4
[ "$route_refs" = "True" ] || die "the tickets HTTPRoute did not reach ResolvedRefs=True — the backendRef did not resolve (Service ${MCP_SERVICE_NAME} on :${MCP_PORT}?)" 4
gw_prog="$(kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
[ "$gw_prog" = "True" ] || die "the Gateway did not reach Programmed=True — check Traefik's logs (kubectl -n ${FLUX_NS} logs deploy/traefik --tail=20)" 4
run kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o yaml

log "== the in-cluster smoke call through the Gateway (probe pod mounts the Secret — the token never prints) =="
# The headerless leg POSTs an EMPTY body: the v0.1.0 keep-alive finding — a
# body-carrying 401 leaves unread bytes on Traefik's pooled backend connection
# (the next request on that pool 501s). Fail-closed 401 is proven either way.
kubectl -n "$SOURCE_NS" delete pod "$SMOKE_POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true
cat <<EOF | kubectl apply -f - >/dev/null 2>&1 || die "the smoke probe pod did not apply" 4
apiVersion: v1
kind: Pod
metadata:
  name: ${SMOKE_POD}
  namespace: ${SOURCE_NS}
spec:
  restartPolicy: Never
  containers:
    - name: curl
      image: curlimages/curl:8.12.1
      command: ["sh","-c"]
      args:
        - |
          body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
          code_with=\$(curl -s -o /tmp/body -w '%{http_code}' --max-time 10 -X POST \\
            -H 'Content-Type: application/json' \\
            -H "Host: ${MCP_HOSTNAME}" \\
            -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" \\
            --data "\$body" http://${NODE_IP}:80/mcp)
          code_no=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -X POST \\
            -H 'Content-Type: application/json' \\
            -H "Host: ${MCP_HOSTNAME}" \\
            --data '' http://${NODE_IP}:80/mcp)
          echo "HTTP-WITH-BEARER:\$code_with"
          echo "HTTP-HEADERLESS:\$code_no"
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
phase=""
for _ in $(seq 1 30); do
  phase="$(kubectl -n "$SOURCE_NS" get pod "$SMOKE_POD" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  [ "$phase" = "Succeeded" ] && break
  sleep 2
done
logs="$(kubectl -n "$SOURCE_NS" logs "$SMOKE_POD" 2>&1 || true)"
printf '%s\n' "$logs" | mask
kubectl -n "$SOURCE_NS" delete pod "$SMOKE_POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true
if [ "$phase" != "Succeeded" ] || ! printf '%s' "$logs" | grep -q 'HTTP-WITH-BEARER:200' \
  || ! printf '%s' "$logs" | grep -q 'HTTP-HEADERLESS:401'; then
  log "== LADDER: the smoke call failed =="
  log "rung 1 — the additive policy (the Traefik → mcp :8080 path):"
  run kubectl -n "$SOURCE_NS" describe networkpolicy chudmax-mcp-traefik-ingress
  log "rung 2 — Traefik's recent logs (502 here = the backend path blocked; 404 = the route):"
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  log "rung 3 — the route's status (attachment + resolved refs):"
  run kubectl -n "$SOURCE_NS" get httproute chudmax-tickets -o yaml
  die "the smoke call did not produce bearer:200 + headerless:401 through the Gateway" 4
fi

# --- the receipt -----------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "WIRED: Gateway chudmax-gateway admission widened (In [flux-system, chudmax-releases]) — the LIVE webhook route stays attached; the additive policy chudmax-mcp-traefik-ingress admits the Traefik pods to :${MCP_PORT}; the route chudmax-tickets (Host: ${MCP_HOSTNAME}, /mcp → ${MCP_SERVICE_NAME}:${MCP_PORT}) is Programmed"
log "SMOKE: through the Gateway — bearer POST /mcp → 200, headerless POST /mcp → 401 (fail-closed, the auth invariant holds)"
log "ADDRESS: the node IP :80 (masked) — in-LAN callers dial it with Host: ${MCP_HOSTNAME}; outside callers ride the phase-12 router NAT (WAN:<port> → host :80)"
log "NOT proven here: the full proof set is verify.sh's (the unknown-Host 404 gate, the webhook coexistence, the route inventory, the pod-move survival); node loss is not survivable on the single node (the phase-20+ MetalLB/BGP trade); TLS is phase 15"
