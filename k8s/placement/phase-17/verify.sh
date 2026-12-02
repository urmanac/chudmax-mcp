#!/usr/bin/env bash
# T-0037 phase 17: the live-fire receipts. Run AFTER install.sh. Proves:
#   1. SPIRE is up and both ClusterSPIFFEIDs selected their pods (identities
#      minted: source-watcher's and the fetcher's).
#   2. The mTLS gate is real on both ends: source-watcher carries the
#      --authorized-artifact-client-spiffe-id flag and logged the gate line;
#      the fetcher pod runs with --mtls and its authorized server ID.
#   3. THE AUTHORIZED PROOF: the fetcher synced the ExternalArtifact OVER the
#      gated path — /data/current/artifact.json's digest equals the
#      ExternalArtifact's status digest, the recorded URL is https (the
#      in-memory rewrite), and the unpack happened after the gated
#      source-watcher pod started.
#   4. THE NEGATIVE PROOF: the unauthorized pod (same NetworkPolicy
#      reachability, no SVID) is refused at the TLS handshake, and
#      source-watcher logged the missing-client-certificate handshake error.
#   5. The boundary is intact: the Gateway routes, the Gateway, the Traefik
#      pods, and the source-watcher Prometheus target are all still up.
# Exit codes: 2 = environment, 4 = a receipt failed. Facts only — never raw
# tool output, bodies, or tokens; the masking is by construction.
set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
TRUST_DOMAIN="${TRUST_DOMAIN:-chudmax.scratch}"
FETCHER_SPIFFE_ID="${FETCHER_SPIFFE_ID:-spiffe://${TRUST_DOMAIN}/ns/${RELEASE_NS}/sa/chudmax-mcp-chudmax-mcp}"
EA_NAME="${EA_NAME:-chudmax-tickets}"
HELM_RELEASE="${HELM_RELEASE:-chudmax-mcp}"
MCP_DEPLOYMENT="${MCP_DEPLOYMENT:-chudmax-mcp-chudmax-mcp}"
UNAUTH_POD="${UNAUTH_POD:-chudmax-unauthorized-fetcher}"
PROM_SERVICE="${PROM_SERVICE:-kube-prometheus-stack-prometheus}"
PROM_PORT="${PROM_PORT:-9090}"

die_env() { printf 'FAIL: %s\n' "$*" >&2; exit 2; }
fail_receipt() { printf 'FAIL: %s\n' "$*" >&2; exit 4; }
receipt() { printf 'RECEIPT %s\n' "$*"; }

# Poll-until helpers (each polls the VALUE, not a command that always exits 0).
wait_pods_selected() { # <id>
    for _ in $(seq 1 60); do
        sel=$(kubectl get "clusterspiffeid/$1" -o jsonpath='{.status.stats.podsSelected}' 2>/dev/null || true)
        [[ "${sel:-0}" -gt 0 ]] && return 0
        sleep 2
    done
    return 1
}
wait_log_line() { # <namespace> <deployment> <substring>
    for _ in $(seq 1 60); do
        kubectl -n "$1" logs "deployment/$2" --since=15m 2>/dev/null | grep -qF "$3" && return 0
        sleep 2
    done
    return 1
}
wait_pod_running() { # <namespace> <pod>
    for _ in $(seq 1 120); do
        [[ "$(kubectl -n "$1" get pod "$2" -o jsonpath='{.status.phase}' 2>/dev/null)" == "Running" ]] && return 0
        sleep 2
    done
    return 1
}

for bin in kubectl jq curl; do
    command -v "${bin}" >/dev/null 2>&1 || die_env "${bin} not found"
done
if [[ -z "${KUBECONFIG:-}" && ! -f "${HOME}/.kube/config" ]]; then
    die_env "no kubeconfig found"
fi
kubectl get --raw=/healthz >/dev/null 2>&1 || die_env "the cluster is not reachable"

##############################################################################
receipt "1. SPIRE + identities"
##############################################################################
kubectl -n spire-system wait --for=condition=Ready pods --all --timeout=120s \
    || fail_receipt "spire-system pods are not Ready"
for id in flux-source-watcher chudmax-fetcher; do
    wait_pods_selected "${id}" || fail_receipt "ClusterSPIFFEID ${id} selected no pods"
    receipt "ClusterSPIFFEID ${id} podsSelected=$(kubectl get "clusterspiffeid/${id}" -o jsonpath='{.status.stats.podsSelected}')"
done
receipt "identities minted: source-watcher spiffe://${TRUST_DOMAIN}/ns/${FLUX_NS}/sa/source-watcher; fetcher ${FETCHER_SPIFFE_ID}"

##############################################################################
receipt "2. the mTLS gate on both ends"
##############################################################################
ARGS=$(kubectl -n "${FLUX_NS}" get deployment/source-watcher -o jsonpath='{.spec.template.spec.containers[0].args}')
printf '%s' "${ARGS}" | grep -qF "authorized-artifact-client-spiffe-id=${FETCHER_SPIFFE_ID}" \
    || fail_receipt "source-watcher does not carry the authorized fetcher ID"
receipt "source-watcher args carry --authorized-artifact-client-spiffe-id=${FETCHER_SPIFFE_ID}"
SOCKET=$(kubectl -n "${FLUX_NS}" get deployment/source-watcher \
    -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="SPIFFE_ENDPOINT_SOCKET")].value}')
[[ "${SOCKET}" == "unix:///spiffe-workload-api/spire-agent.sock" ]] \
    || fail_receipt "source-watcher lacks the SPIFFE_ENDPOINT_SOCKET env"
wait_log_line "${FLUX_NS}" source-watcher "artifact server will use inter-controller mTLS via SPIFFE" \
    || fail_receipt "source-watcher did not log the artifact-server mTLS gate line"
receipt "source-watcher logged: artifact server will use inter-controller mTLS via SPIFFE"

FARGS=$(kubectl -n "${RELEASE_NS}" get "deployment/${MCP_DEPLOYMENT}" -o jsonpath='{.spec.template.spec.containers[?(@.name=="fetcher")].args}')
printf '%s' "${FARGS}" | grep -qF -- "--mtls" || fail_receipt "the fetcher does not run with --mtls"
printf '%s' "${FARGS}" | grep -qF -- "--spiffe-server-id" || fail_receipt "the fetcher lacks --spiffe-server-id"
receipt "fetcher args carry --mtls and the authorized server ID"

##############################################################################
receipt "3. the authorized proof: the fetcher synced over the gated path"
##############################################################################
kubectl -n "${RELEASE_NS}" get "deployment/${MCP_DEPLOYMENT}" \
    -o jsonpath='{.status.readyReplicas}' | grep -q '^1$' \
    || fail_receipt "the fetcher deployment is not ready"
EA_DIGEST=$(kubectl -n "${RELEASE_NS}" get "externalartifact/${EA_NAME}" -o jsonpath='{.status.artifact.digest}')
[[ -n "${EA_DIGEST}" ]] || fail_receipt "the ExternalArtifact ${EA_NAME} has no digest in status"
META_JSON=$(kubectl -n "${RELEASE_NS}" exec "deployment/${MCP_DEPLOYMENT}" -c server -- cat /data/current/artifact.json) \
    || fail_receipt "the fetcher's /data/current/artifact.json is not readable"
META_DIGEST=$(printf '%s' "${META_JSON}" | jq -r '.digest')
[[ "${META_DIGEST}" == "${EA_DIGEST}" ]] \
    || fail_receipt "the fetcher serves digest ${META_DIGEST}, the status wants ${EA_DIGEST}"
META_URL=$(printf '%s' "${META_JSON}" | jq -r '.url')
printf '%s' "${META_URL}" | grep -q '^https://' \
    || fail_receipt "the recorded artifact URL is not https (no rewrite happened)"
SW_TIME=$(printf '%s' "${META_JSON}" | jq -r '.unpacked')
GATE_POD_START=$(kubectl -n "${FLUX_NS}" get pods -l app=source-watcher \
    -o jsonpath='{.items[0].status.startTime}')
SW_EPOCH=$(python3 -c "import sys,datetime; print(int(datetime.datetime.fromisoformat(sys.argv[1].replace('Z','+00:00')).timestamp()))" "${SW_TIME}") || die_env "cannot parse ${SW_TIME}"
GATE_EPOCH=$(python3 -c "import sys,datetime; print(int(datetime.datetime.fromisoformat(sys.argv[1].replace('Z','+00:00')).timestamp()))" "${GATE_POD_START}") || die_env "cannot parse ${GATE_POD_START}"
[[ "${SW_EPOCH}" -ge "${GATE_EPOCH}" ]] \
    || fail_receipt "the fetch predates the gated source-watcher pod (no proof of an mTLS sync)"
receipt "digest ${META_DIGEST} synced over mTLS (unpacked ${SW_TIME} >= gate flip ${GATE_POD_START}); URL ${META_URL}"

##############################################################################
receipt "4. the negative proof: the SVID-less pod is refused at the handshake"
##############################################################################
sed -e "s|__RELEASE_NS__|${RELEASE_NS}|g" \
    "$(dirname "${BASH_SOURCE[0]}")/unauthorized-fetcher.yaml" | kubectl apply -f - \
    || fail_receipt "the unauthorized pod could not be applied"
wait_pod_running "${RELEASE_NS}" "${UNAUTH_POD}" || fail_receipt "the unauthorized pod never ran"
EA_URL=$(kubectl -n "${RELEASE_NS}" get "externalartifact/${EA_NAME}" -o jsonpath='{.status.artifact.url}')
TLS_URL=$(printf '%s' "${EA_URL}" | sed 's|^http://|https://|')
set +e
CURL_OUT=$(kubectl -n "${RELEASE_NS}" exec "${UNAUTH_POD}" -c curl -- \
    curl -k -sS --max-time 5 "${TLS_URL}" -o /dev/null 2>&1)
CURL_RC=$?
set -e
case "${CURL_RC}" in
    0) fail_receipt "the unauthorized fetch was ACCEPTED (no identity gate at :9090)" ;;
    7 | 28) fail_receipt "the network refused the pod before TLS could (rc ${CURL_RC}) — check the netpols; the TLS-layer proof needs reachability" ;;
    *) receipt "unauthorized fetch refused (rc ${CURL_RC}): ${CURL_OUT}" ;;
esac
wait_log_line "${FLUX_NS}" source-watcher "client didn't provide a certificate" \
    || fail_receipt "source-watcher did not log the missing-client-certificate handshake error"
receipt "source-watcher logged the TLS handshake error: client didn't provide a certificate"

##############################################################################
receipt "5. the boundary is intact"
##############################################################################
for pair in "${RELEASE_NS}:chudmax-tickets" "${FLUX_NS}:flux-webhook-receiver"; do
    rns="${pair%%:*}"; route="${pair#*:}"
    kubectl -n "${rns}" get "httproute/${route}" \
        -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' \
        | grep -q True || fail_receipt "HTTPRoute ${route} is not Accepted"
    receipt "HTTPRoute ${route} Accepted"
done
kubectl -n "${FLUX_NS}" get gateway/chudmax-gateway \
    -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' \
    | grep -q True || fail_receipt "the Gateway is not Programmed"
receipt "Gateway chudmax-gateway Programmed"
kubectl -n "${FLUX_NS}" get pods -l app.kubernetes.io/name=traefik -o json \
    | jq -e '[.items[] | select(any(.status.containerStatuses[]?; .ready)) | length] | add > 0' >/dev/null \
    || fail_receipt "no ready Traefik pods"
receipt "Traefik pods ready"
PROM_TARGETS=$(kubectl get --raw "/api/v1/namespaces/monitoring/services/http:${PROM_SERVICE}:${PROM_PORT}/proxy/api/v1/targets?state=active" 2>/dev/null) \
    || fail_receipt "the Prometheus API is not reachable"
printf '%s' "${PROM_TARGETS}" | jq -e '[.data.activeTargets[] | select((.labels.pod // "") | contains("source-watcher")) | select(.health=="up")] | length > 0' >/dev/null \
    || fail_receipt "the source-watcher Prometheus target is not up (the metrics port must survive the gate)"
receipt "the source-watcher Prometheus target is up"

receipt "ALL PHASE-17 RECEIPTS PASSED"
