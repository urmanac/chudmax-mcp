#!/usr/bin/env bash
# The phase-12 webhook leg (T-0037): the decided way-in (2026-11-26) —
# standard Flux Receiver exposed via Gateway API HTTPRoute on Traefik + the
# router's DMZ/NAT port-forward to the exported port.
#
#     ./webhook-ingress.sh
#
# RUNS ON THE k3s HOST. Rerunnable. Order matters: the Receiver must exist
# BEFORE this script runs — the HTTPRoute's path match is READ from the
# Receiver's .status.webhookPath (never computed by hand).
#
# What it does:
#   1. installs Traefik (the mirrored chart, the exact live-verified value
#      contract) into flux-system as the Gateway API controller;
#   2. applies the Gateway (chudmax-gateway, the HTTP :80 listener);
#   3. renders + applies the HTTPRoute from the Receiver's webhookPath;
#   4. prints the human leg: the router port-forward + the GitLab webhook
#      (the router config is the human's — this kit cannot reach it).
#
# Exit codes: 2 = environment, 3 = the Receiver/precondition missing,
# 4 = the Traefik install or the route did not take.
set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
TRAEFIK_CHART="oci://ghcr.io/urmanac/charts/traefik"
TRAEFIK_VERSION="43.0.0"
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g'
}
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

# --- 0. tools + preconditions -------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
command -v helm >/dev/null 2>&1 || die "helm not found — run bootstrap-k3s.sh first (it installs helm)" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi

kubectl -n "$SOURCE_NS" get receiver chudmax-repo >/dev/null 2>&1 \
  || die "the Receiver chudmax-repo is not in ${SOURCE_NS} — run sync-install.sh first (the route's path is read from the Receiver's status, so the Receiver MUST exist first)" 3

# The k3s ships the Gateway API CRDs (helm-install-gateway-api-crd, full v1)
# — no separate CRD install. If they are somehow absent, die legibly.
kubectl get gatewayclasses.gateway.networking.k8s.io >/dev/null 2>&1 \
  || die "the Gateway API CRDs are not served — on k3s v1.37.2+k3s1 they ship pre-installed (helm-install-gateway-api-crd); if this cluster lacks them, escalate (do not ad-hoc install CRDs)" 3

# --- 1. Traefik: the mirrored chart, the exact live-verified value contract ---
log "== installing Traefik (mirrored chart, the live-verified hostNetwork contract) =="
# Receipted live (scratch k3s): pod 1/1 Running on ghcr.io/urmanac/library/
# traefik:3.8.0, GatewayClass Accepted=True, :80 answers a Traefik 404, the
# engine's :8080 /health stays 200 untouched.
run helm upgrade --install traefik "$TRAEFIK_CHART" \
  --version "$TRAEFIK_VERSION" -n "$FLUX_NS" --create-namespace \
  --set image.registry=ghcr.io \
  --set image.repository=urmanac/library/traefik \
  --set image.tag='3.8.0' \
  --set providers.kubernetesGateway.enabled=true \
  --set gateway.enabled=false \
  --set ports.traefik.port=9000 \
  --set ports.traefik.hostIP=127.0.0.1 \
  --set ports.web.port=80 \
  --set ports.websecure.port=443 \
  --set deployment.dnsPolicy=ClusterFirstWithHostNet \
  --set hostNetwork=true \
  --set updateStrategy.type=Recreate \
  --set podSecurityContext.runAsUser=0 \
  --set podSecurityContext.runAsNonRoot=false \
  --set securityContext.capabilities.drop='{ALL}' \
  --set securityContext.capabilities.add='{NET_BIND_SERVICE}' \
  --set service.spec.type=ClusterIP \
  --set metrics.prometheus.addServicesLabels=true \
  --set metrics.prometheus.addRoutersLabels=true \
  || die "the Traefik install failed — see the masked output above (the values ARE the reviewed contract; do not improvise)" 2
run kubectl -n "$FLUX_NS" rollout status deploy/traefik --timeout=300s || die "the Traefik deployment did not roll out" 4

# --- 2. the live receipts: the class, the listeners, the untouched engine -----
log "== Traefik receipts =="
run kubectl get gatewayclass traefik -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}{"\n"}'
run kubectl -n "$FLUX_NS" get deploy traefik -o wide
log "ping (loopback :9000):"
run curl -fsS --max-time 5 http://127.0.0.1:9000/ping || die "the ping entrypoint did not answer on loopback :9000" 4
log "HTTP :80 (a bare GET expects Traefik's 404 with no routes yet):"
run curl -s -o /dev/null --max-time 5 -w 'HTTP:%{http_code}\n' http://127.0.0.1:80/ || die "nothing answered on :80" 4
log "the engine's :8080 (untouched — the collision provably avoided):"
run curl -fsS --max-time 5 http://127.0.0.1:8080/health || \
  log "WARNING: the engine's /health did not answer from this host — ESCALATE (the Traefik install must never touch :8080)"

# --- 3. the Gateway + the HTTPRoute (path read from the Receiver's status) ----
log "== apply the Gateway (chudmax-gateway, HTTP :80, same-namespace routes) =="
run kubectl apply -f "$KIT_DIR/gateway.yaml"

hookPath="$(kubectl -n "$SOURCE_NS" get receiver chudmax-repo -o jsonpath='{.status.webhookPath}')"
[ -n "$hookPath" ] || die "the Receiver has no .status.webhookPath yet — is it Ready? (kubectl -n ${SOURCE_NS} get receiver chudmax-repo -o yaml)" 3
log "the Receiver's webhookPath: ${hookPath} (a hash, not the token — paste-safe)"

log "== render + apply the HTTPRoute (backend: Service webhook-receiver :80) =="
sed "s|__WEBHOOK_PATH__|${hookPath}|" "$KIT_DIR/httproute.yaml" | run kubectl apply -f - \
  || die "the HTTPRoute did not apply — see the masked output above" 4

# The route's acceptance receipt (the parents' conditions).
log "== the route's parent acceptance (programmed) =="
for _ in $(seq 1 30); do
  cond="$(kubectl -n "$FLUX_NS" get httproute chudmax-webhook-receiver -o jsonpath='{.status.parents[0].conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
  [ "$cond" = "True" ] && break
  sleep 2
done
[ "$cond" = "True" ] || die "the HTTPRoute did not reach Programmed=True — check the Gateway's status and Traefik's logs" 4
run kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o yaml

# --- 4. the human leg (the router + the GitLab webhook) -----------------------
log "== HUMAN LEG (this kit cannot reach the router or GitLab) =="
log "1. the router DMZ/NAT port-forward: WAN:<port> → this host's :80 (the exported port is the human's choice)"
log "2. the GitLab webhook (Settings → Webhooks on the private source repo):"
log "   URL: http://<the-exported-address>:<the-forwarded-port>${hookPath}"
log "   Trigger: \"Push Hook\" events"
log "   Secret token: the webhook-token Secret's value (the same string — never printed here)"
log "3. then a merge, and: MODE=webhook EXPECTED_TICKET=\"<subject substring>\" ./verify-sync.sh"

log "== RECEIPT (masked — paste-safe) =="
log "PROVEN: Traefik (the mirrored chart, the exact reviewed values) fronts the Gateway on :80; the HTTPRoute routes the Receiver's hook path to Service webhook-receiver :80 in flux-system (the shipped allow-webhooks policy admits it — the real POST is verify-sync.sh's proof)"
log "NOT proven here: the webhook's reach from the INTERNET (the router forward is the human's leg); TLS (phase 15); the mTLS phase 17"
