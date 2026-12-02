#!/usr/bin/env bash
# T-0037 phase 17: SPIFFE mTLS for the artifact fetch path (Flux RFC-0014).
#
# Turns the artifact fetch source-watcher:9090 <-> chudmax-mcp fetcher into a
# mutually-authenticated TLS channel: SPIRE mints the identities (spire-crds +
# spire charts, the Flux v2.10 e2e's pinned versions), the fetcher sidecar
# presents its X509-SVID (chart values fetcher.tls.enabled=true), and
# source-watcher requires client SVIDs via
# --authorized-artifact-client-spiffe-id. Rerunnable; the enablement order
# (fetcher first, server gate second) accepts a transient window where the
# fetcher retries — /data/current keeps serving the previous complete tree.
#
# Exit codes: 2 = environment (tools/kubeconfig/reachability), 3 = a gate
# (install/rollout/wait) failed. Facts only — no token or identity material
# is printed (the SPIFFE IDs are public names, the trust bundle is public).
set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
TRUST_DOMAIN="${TRUST_DOMAIN:-chudmax.scratch}"
# The authorized fetcher identity — the live release's ServiceAccount
# (live-verified 2026-12-02: chudmax-mcp-chudmax-mcp). Override when the
# deployed SA differs; the preflight receipt prints the live SA name.
FETCHER_SPIFFE_ID="${FETCHER_SPIFFE_ID:-spiffe://${TRUST_DOMAIN}/ns/${RELEASE_NS}/sa/chudmax-mcp-chudmax-mcp}"
SERVER_SPIFFE_ID="spiffe://${TRUST_DOMAIN}/ns/${FLUX_NS}/sa/source-watcher"
SPIRE_CRDS_CHART_VERSION="${SPIRE_CRDS_CHART_VERSION:-0.6.1}"
SPIRE_CHART_VERSION="${SPIRE_CHART_VERSION:-0.30.3}"
# The published OCI chart by default; point CHART_REF at a local chart path
# (and FETCHER_IMAGE at a repo:tag) to rehearse BEFORE the v0.2.0 tag exists.
CHART_REF="${CHART_REF:-oci://ghcr.io/urmanac/chudmax-mcp}"
CHART_VERSION="${CHART_VERSION:-0.2.0}"
FETCHER_IMAGE="${FETCHER_IMAGE:-}"
HELM_RELEASE="${HELM_RELEASE:-chudmax-mcp}"
MCP_DEPLOYMENT="${MCP_DEPLOYMENT:-chudmax-mcp-chudmax-mcp}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-900}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300}"

die_env() { printf 'FAIL: %s\n' "$*" >&2; exit 2; }
die_gate() { printf 'FAIL: %s\n' "$*" >&2; exit 3; }
receipt() { printf 'RECEIPT %s\n' "$*"; }

# wait_spiffeid <name> waits until the ClusterSPIFFEID selects at least one pod.
wait_spiffeid() {
    local selected
    for _ in $(seq 1 60); do
        selected=$(kubectl get clusterspiffeid "$1" -o jsonpath='{.status.stats.podsSelected}' 2>/dev/null || true)
        [[ "${selected:-0}" -gt 0 ]] && return 0
        sleep 2
    done
    die_gate "ClusterSPIFFEID $1 selected no pods"
}

for bin in kubectl helm jq curl; do
    command -v "${bin}" >/dev/null 2>&1 || die_env "${bin} not found"
done
if [[ -z "${KUBECONFIG:-}" && ! -f "${HOME}/.kube/config" ]]; then
    die_env "no kubeconfig found"
fi
kubectl get --raw=/healthz >/dev/null 2>&1 || die_env "the cluster is not reachable"

##############################################################################
receipt "preflight: the live release facts (deployment, SA name, Service ports)"
##############################################################################
kubectl -n "${RELEASE_NS}" get "deployment/${MCP_DEPLOYMENT}" >/dev/null 2>&1 \
    || die_gate "deployment ${MCP_DEPLOYMENT} not found in ${RELEASE_NS} (override MCP_DEPLOYMENT)"
LIVE_SA=$(kubectl -n "${RELEASE_NS}" get "deployment/${MCP_DEPLOYMENT}" \
    -o jsonpath='{.spec.template.spec.serviceAccountName}')
receipt "fetcher SA (live): ${LIVE_SA} — the authorized identity is ${FETCHER_SPIFFE_ID}"
kubectl -n "${FLUX_NS}" get deployment/source-watcher -o name >/dev/null 2>&1 \
    || die_gate "deployment/source-watcher not found in ${FLUX_NS}"
if kubectl -n "${FLUX_NS}" get svc/source-watcher -o json | jq -e '.spec.ports[]? | select(.name=="https")' >/dev/null; then
    receipt "Service ${FLUX_NS}/source-watcher already carries the https port (Flux v2.10 shipped it)"
else
    receipt "Service ${FLUX_NS}/source-watcher carries only http — install.sh will add https :443"
fi

##############################################################################
receipt "step 1: SPIRE (spire-crds ${SPIRE_CRDS_CHART_VERSION}, spire ${SPIRE_CHART_VERSION}, trust domain ${TRUST_DOMAIN})"
##############################################################################
helm repo add spiffe https://spiffe.github.io/helm-charts-hardened >/dev/null 2>&1 || true
helm repo update spiffe >/dev/null
helm upgrade --install spire-crds spiffe/spire-crds \
    --version "${SPIRE_CRDS_CHART_VERSION}" \
    --namespace spire-crds --create-namespace \
    --wait --timeout "${WAIT_TIMEOUT}s" || die_gate "spire-crds install failed"
helm upgrade --install spire spiffe/spire \
    --version "${SPIRE_CHART_VERSION}" \
    --namespace spire-system --create-namespace \
    --set global.spire.trustDomain="${TRUST_DOMAIN}" \
    --set global.spire.namespaces.create=true \
    --set spire-server.controllerManager.enabled=true \
    --set spire-server.controllerManager.identities.clusterSPIFFEIDs.default.enabled=false \
    --set spire-agent.sds.enabled=true \
    --set spiffe-csi-driver.enabled=true \
    --set spiffe-oidc-discovery-provider.enabled=false \
    --wait --timeout "${WAIT_TIMEOUT}s" || die_gate "spire install failed"
kubectl -n spire-system wait --for=condition=Ready pods --all --timeout="${ROLLOUT_TIMEOUT}s" \
    || die_gate "spire-system pods not Ready"

##############################################################################
receipt "step 2: the two ClusterSPIFFEIDs (least privilege — the chart's default stays disabled)"
##############################################################################
sed -e "s|__TRUST_DOMAIN__|${TRUST_DOMAIN}|g" -e "s|__RELEASE_NS__|${RELEASE_NS}|g" \
    "$(dirname "${BASH_SOURCE[0]}")/spire-ids.yaml" | kubectl apply -f - \
    || die_gate "spire-ids apply failed"
wait_spiffeid flux-source-watcher

##############################################################################
receipt "step 3: the Service https port (idempotent — skip when present)"
##############################################################################
if kubectl -n "${FLUX_NS}" get svc/source-watcher -o json | jq -e '.spec.ports[]? | select(.name=="https")' >/dev/null; then
    receipt "skip: the https port is already present"
else
    kubectl -n "${FLUX_NS}" patch svc/source-watcher --type=json -p \
        '[{"op":"add","path":"/spec/ports/-","value":{"name":"https","port":443,"protocol":"TCP","targetPort":"http"}}]' \
        || die_gate "the Service https patch failed"
fi

##############################################################################
receipt "step 4: the mcp release upgrade (fetcher rolls FIRST — mTLS on; it retries until step 5 flips the server)"
##############################################################################
UPGRADE_ARGS=(upgrade "${HELM_RELEASE}" "${CHART_REF}" -n "${RELEASE_NS}"
    --reset-then-reuse-values --timeout "${WAIT_TIMEOUT}s"
    --set fetcher.tls.enabled=true
    --set fetcher.tls.spiffeSocket=unix:///spiffe-workload-api/spire-agent.sock
    --set "fetcher.tls.serverSpiffeID=${SERVER_SPIFFE_ID}")
if [[ "${CHART_REF}" == oci://* ]]; then
    UPGRADE_ARGS+=(--version "${CHART_VERSION}")
fi
if [[ -n "${FETCHER_IMAGE}" ]]; then
    UPGRADE_ARGS+=(--set "image.repository=${FETCHER_IMAGE%:*}" --set "image.tag=${FETCHER_IMAGE##*:}")
fi
helm "${UPGRADE_ARGS[@]}" || die_gate "the mcp release upgrade failed (fetcher ${CHART_REF} ${CHART_VERSION}; is it published? use CHART_REF/FETCHER_IMAGE for a pre-tag rehearsal)"
# rollout wait moved after step 5 flips source-watcher to mTLS (avoids chicken-and-egg deadlock on new pod /data/current)

##############################################################################
receipt "step 5: the source-watcher gate (--authorized-artifact-client-spiffe-id=${FETCHER_SPIFFE_ID})"
##############################################################################
STRATEGIC_PATCH=$(cat <<EOF
spec:
  template:
    spec:
      containers:
        - name: manager
          env:
            - name: SPIFFE_ENDPOINT_SOCKET
              value: unix:///spiffe-workload-api/spire-agent.sock
          volumeMounts:
            - name: spiffe-workload-api
              mountPath: /spiffe-workload-api
              readOnly: true
      volumes:
        - name: spiffe-workload-api
          csi:
            driver: csi.spiffe.io
            readOnly: true
EOF
)
kubectl -n "${FLUX_NS}" patch deployment/source-watcher --type=strategic -p "${STRATEGIC_PATCH}" \
    || die_gate "the source-watcher strategic patch failed"
if kubectl -n "${FLUX_NS}" get deployment/source-watcher \
    -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -qF "${FETCHER_SPIFFE_ID}"; then
    receipt "skip: source-watcher already authorizes ${FETCHER_SPIFFE_ID}"
else
    ARG_PATCH=$(jq -n --arg value "--authorized-artifact-client-spiffe-id=${FETCHER_SPIFFE_ID}" \
        '[{op:"add",path:"/spec/template/spec/containers/0/args/-",value:$value}]')
    kubectl -n "${FLUX_NS}" patch deployment/source-watcher --type=json -p "${ARG_PATCH}" \
        || die_gate "the source-watcher arg patch failed"
fi
kubectl -n "${FLUX_NS}" rollout status deployment/source-watcher --timeout="${ROLLOUT_TIMEOUT}s" \
    || die_gate "the source-watcher rollout did not converge"
kubectl -n "${FLUX_NS}" logs deployment/source-watcher | grep -qF "artifact server will use inter-controller mTLS via SPIFFE" \
    || die_gate "source-watcher did not log the mTLS gate line"

kubectl -n "${RELEASE_NS}" rollout status "deployment/${MCP_DEPLOYMENT}" --timeout="${ROLLOUT_TIMEOUT}s" \
    || die_gate "the fetcher rollout did not converge after mTLS gate flip"
wait_spiffeid chudmax-fetcher
receipt "install done: run verify.sh for the live-fire receipts"
