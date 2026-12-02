#!/usr/bin/env bash
# Phase 15b install: the mirrored chudmax-web + Flagger + loadtester onto the
# live k3s scratch cluster, the FIXED MetricTemplates applied now that Flagger's
# CRDs exist, and the Canary object initialized — the deploy half of the
# live-fire (the coordinator drives the two upgrades; README has the commands).
#
# Run order: preflight -> chart installs (flagger first: it brings the
# flagger.app CRDs) -> metrictemplates -> bearer -> chudmax-web -> canary.
#
# Rerunnable. Exit codes (the phase-14/15a convention):
#   2 = environment/secrets   3 = gate/convergence   4 = (verify.sh only)
# Hygiene: the token never prints and never enters a committed file — it goes
# from the live Secret (or $MCP_BEARER) straight into a temp values file that
# is deleted the moment the Secret is applied.

set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
MONITORING_NS="${MONITORING_NS:-monitoring}"
GATEWAY_NAME="${GATEWAY_NAME:-chudmax-gateway}"
TRAEFIK_SERVICE="${TRAEFIK_SERVICE:-traefik}"
WEB_HOST="${WEB_HOST:-web.chudmax}"
MCP_SERVICE="${MCP_SERVICE:-chudmax-mcp-chudmax-mcp}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_AUTH_KEY="${MCP_AUTH_KEY:-token}"
WEB_VALUES_SECRET="${WEB_VALUES_SECRET:-chudmax-web-mcp-values}"
PROM_ADDRESS="${PROM_ADDRESS:-http://kube-prometheus-stack-prometheus.monitoring:9090}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-900}"

KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${KIT_DIR}/../../.." && pwd)"
METRICTEMPLATES="${REPO_ROOT}/k8s/monitoring/configs/metrictemplates.yaml"

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
receipt() { printf '  [receipt] %s\n' "$*"; }
warn() { printf '  [warn] %s\n' "$*" >&2; }

TMP_VALUES=""
cleanup() { [ -n "$TMP_VALUES" ] && rm -f "$TMP_VALUES"; return 0; }
trap cleanup EXIT

# ---------------------------------------------------------------- preflight
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — install kubectl first" 2
[ -f "${KUBECONFIG:-$HOME/.kube/config}" ] || [ -n "${KUBECONFIG:-}" ] \
  || die "no kubeconfig found — set KUBECONFIG or ~/.kube/config" 2
kubectl get namespace --request-timeout=15s >/dev/null 2>&1 \
  || die "the cluster is not reachable (kubectl get namespace timed out)" 2
echo "preflight OK (kubectl + kubeconfig + reachable)"
receipt "helm-controller: $(kubectl -n "$FLUX_NS" get deploy helm-controller -o jsonpath='{.metadata.name}' 2>/dev/null || echo MISSING)"
kubectl -n "$FLUX_NS" get deploy helm-controller --request-timeout=15s >/dev/null 2>&1 \
  || die "helm-controller is not in $FLUX_NS — install Flux first (phase 12)" 3

# The TRAEFIK_URL is derived from the live cluster, never assumed (the
# reviewer's catch: the live Service in $FLUX_NS is 'traefik', the web
# entrypoint on port 80).
kubectl -n "$FLUX_NS" get svc "$TRAEFIK_SERVICE" >/dev/null 2>&1 \
  || die "the Traefik Service $TRAEFIK_SERVICE is missing in $FLUX_NS — phase 12's install owns it" 3
TRAEFIK_PORT="$(kubectl -n "$FLUX_NS" get svc "$TRAEFIK_SERVICE" -o jsonpath='{.spec.ports[?(@.name=="web")].port}' 2>/dev/null)"
[ -n "$TRAEFIK_PORT" ] || TRAEFIK_PORT="$(kubectl -n "$FLUX_NS" get svc "$TRAEFIK_SERVICE" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null)"
[ -n "$TRAEFIK_PORT" ] || TRAEFIK_PORT="80"
TRAEFIK_URL="http://${TRAEFIK_SERVICE}.${FLUX_NS}.svc.cluster.local:${TRAEFIK_PORT}"
receipt "TRAEFIK_URL (derived live): ${TRAEFIK_URL}"

wait_for() { # wait_for <description> <budget-s> <cmd...>
  local what="$1" budget="$2"; shift 2
  local waited=0
  until "$@" >/dev/null 2>&1; do
    sleep 5; waited=$((waited + 5))
    if [ "$waited" -ge "$budget" ]; then
      die "timed out after ${budget}s waiting for: $what" 3
    fi
  done
  receipt "$what: Ready (${waited}s)"
}

ready_helmrelease() { # ready_helmrelease <name> <namespace>
  [ "$(kubectl -n "$2" get helmrelease "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ]
}
ready_ocirepository() {
  [ "$(kubectl -n "$1" get ocirepository "$2" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ]
}

# ------------------------------------------------- baseline (boundary intact)
for obj in "$FLUX_NS/gateway/$GATEWAY_NAME" "$FLUX_NS/httproute/flux-webhook-receiver" "$RELEASE_NS/httproute/chudmax-tickets"; do
  kubectl -n "${obj%%/*}" get "${obj#*/}" --request-timeout=15s >/dev/null 2>&1 \
    || die "baseline object missing: $obj (the live cluster is not in the expected state)" 3
done
receipt "baseline: Gateway $GATEWAY_NAME + routes flux-webhook-receiver / chudmax-tickets present"
GITREPO_READY="$(kubectl -n "$FLUX_NS" get gitrepository chudmax-mcp -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo Unknown)"
receipt "GitRepository chudmax-mcp Ready: ${GITREPO_READY}"
[ "$GITREPO_READY" = "True" ] || warn "the fleet GitRepository is not Ready — the Flux turn-on stays deferred anyway (post-merge)"

# ------------------------------------------------ 1) charts (flagger first)
echo "applying the OCIRepositories + the Flagger/loadtester HelmReleases"
kubectl apply -f "$KIT_DIR/ocirepositories.yaml"
kubectl apply -f "$KIT_DIR/helmrelease-flagger.yaml"
kubectl apply -f "$KIT_DIR/helmrelease-loadtester.yaml"
for repo in flagger loadtester; do
  wait_for "OCIRepository $repo" "$WAIT_TIMEOUT" ready_ocirepository "$FLUX_NS" "$repo"
done
wait_for "HelmRelease flagger" "$WAIT_TIMEOUT" ready_helmrelease flagger "$FLUX_NS"
wait_for "HelmRelease loadtester" "$WAIT_TIMEOUT" ready_helmrelease loadtester "$FLUX_NS"
receipt "flagger CRDs present: $(kubectl get crd canaries.flagger.app metrictemplates.flagger.app -o name 2>/dev/null | tr '\n' ' ')"

# ------------------------------- 2) the MetricTemplates (15a's deferred turn-on)
[ -f "$METRICTEMPLATES" ] || die "metrictemplates.yaml not found at $METRICTEMPLATES" 2
kubectl apply -f "$METRICTEMPLATES"
receipt "MetricTemplates applied (flux-system): $(kubectl -n "$FLUX_NS" get metrictemplates -o name | tr '\n' ' ')"

# ------------------------------------- 3) the bearer -> the values Secret
# Source: $MCP_BEARER, else the LIVE Secret (never printed, never committed).
if [ -n "${MCP_BEARER:-}" ]; then
  receipt "bearer source: \$MCP_BEARER (${#MCP_BEARER} chars)"
else
  MCP_BEARER="$(kubectl -n "$RELEASE_NS" get secret "$MCP_AUTH_SECRET" \
    -o jsonpath="{.data.${MCP_AUTH_KEY}}" 2>/dev/null | base64 -d | tr -d '\n\r')" || MCP_BEARER=""
  [ -n "$MCP_BEARER" ] \
    || die "no bearer: set MCP_BEARER, or create Secret ${MCP_AUTH_SECRET} (key ${MCP_AUTH_KEY}) in ${RELEASE_NS} — phase 11's install made it" 2
  receipt "bearer source: Secret ${RELEASE_NS}/${MCP_AUTH_SECRET} (key ${MCP_AUTH_KEY}) (${#MCP_BEARER} chars)"
fi
TMP_VALUES="$(mktemp)"
umask 077
cat > "$TMP_VALUES" <<VALUES
mcpConfig:
  mcpServers:
    tickets:
      url: http://${MCP_SERVICE}.${RELEASE_NS}.svc.cluster.local:8080/mcp
      headers:
        Authorization: Bearer ${MCP_BEARER}
VALUES
umask 022
kubectl -n "$RELEASE_NS" create secret generic "$WEB_VALUES_SECRET" \
  --from-file=values.yaml="$TMP_VALUES" --dry-run=client -o yaml | kubectl apply -f -
rm -f "$TMP_VALUES"; TMP_VALUES=""
receipt "Secret ${RELEASE_NS}/${WEB_VALUES_SECRET} upserted (key values.yaml, mcpConfig with the bearer; value never printed)"

# ------------------------------------------------- 4) chudmax-web
echo "applying the chudmax-web HelmRelease (service.enabled=false, Flagger owns the Services/HTTPRoute)"
kubectl apply -f "$KIT_DIR/networkpolicy-chudmax-web-canary-ingress.yaml"
kubectl apply -f "$KIT_DIR/helmrelease-chudmax-web.yaml"
wait_for "HelmRelease chudmax-web" "$WAIT_TIMEOUT" ready_helmrelease chudmax-web "$RELEASE_NS"
receipt "web image: $(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.spec.template.spec.containers[0].image}')"
receipt "web args: $(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.spec.template.spec.containers[0].args}' | tr -d '\n')"
# The broken-upgrade patch's precondition (the two ops test index 6/7 — a shape
# drift must fail HERE, loudly, not silently break the wrong arg).
if ! { [ "$(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.spec.template.spec.containers[0].args[6]}')" = "--mcp-config" ] \
  && [ "$(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.spec.template.spec.containers[0].args[7]}')" = "/etc/strata/mcp-config.json" ]; }; then
  die "the rendered web args do not match the broken-upgrade patch's pinned indexes (6/7) — re-derive the patch" 3
fi
receipt "args shape OK: --mcp-config at index 6/7 (the broken patch's precondition)"

# ------------------------------------------------- 5) the Canary
echo "applying the Canary (envsubst TRAEFIK_URL=${TRAEFIK_URL})"
sed "s|\${TRAEFIK_URL}|${TRAEFIK_URL}|g" "$KIT_DIR/canary-chudmax-web.yaml" | kubectl apply -f -
wait_for "Canary initialized (the -primary Deployment exists)" "$WAIT_TIMEOUT" \
  kubectl -n "$RELEASE_NS" get deploy chudmax-web-primary
receipt "Canary chudmax-web phase: $(kubectl -n "$RELEASE_NS" get canary chudmax-web -o jsonpath='{.status.phase}' 2>/dev/null || echo pending)"
receipt "Flagger route: $(kubectl -n "$RELEASE_NS" get httproute chudmax-web -o jsonpath='{.metadata.name}' 2>/dev/null || echo MISSING)"
receipt "boundary re-check: Gateway $(kubectl -n "$FLUX_NS" get gateway "$GATEWAY_NAME" -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || echo '?'), routes: $(kubectl -n "$RELEASE_NS" get httproute chudmax-tickets -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo '?') chudmax-tickets / $(kubectl -n "$FLUX_NS" get httproute flux-webhook-receiver -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo '?') flux-webhook-receiver"

echo "install complete — the Canary is Initialized and IDLE (no analysis runs until a pod-template change)."
echo "The live-fire (README's run order): the good upgrade, then the broken upgrade; verify.sh receipts both."
