#!/usr/bin/env bash
# The phase-11 live-fire verify (T-0037): install the published engine pointer
# chart with the real address and prove a pod reaches the engine through the
# Service.
#
#     sudo ENGINE_HOST_IP=<the engine's LAN address> ./verify.sh
#
# RUNS ON THE k3s HOST (the single-node lab IS the engine host — the phase's
# same-host DNAT-hairpin scenario). The address is env-gated: no default, no
# baked literal. EVERY printed line goes through the mask filter (the engine
# address + a generic RFC1918 catch-all), so the output is paste-safe for
# public artifacts by construction.
#
# Exit codes: 2 = env/usage, 3 = the engine unreachable pre-install (phase 11
# waits on the engine), 4 = the pointer did not wire, 5 = the probes failed
# (the ladder receipt has the finding class).
set -euo pipefail

ENGINE_HOST="${ENGINE_HOST_IP:-}"
ENGINE_PORT="${ENGINE_PORT:-8080}"
CHART_REF="oci://ghcr.io/urmanac/chudmax-engine"
CHART_VERSION="0.1.0"
RELEASE="chudmax-engine"
NAMESPACE="chudmax-releases"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

[ -n "$ENGINE_HOST" ] || die "ENGINE_HOST_IP is required — set it to the engine's LAN address, e.g.
  sudo ENGINE_HOST_IP=<addr> $0
(no default, no fallback literal: the address is installer-supplied and never
committed; this script's output is masked, so pasting its receipts is safe)" 2

# The mask filter: the engine address explicitly (it need not be RFC1918), then
# ANY RFC1918 dotted quad (bare address or /CIDR) — node IPs, endpoint IPs,
# ufw rules, whatever kubectl prints.
mask() {
  sed -e "s/${ENGINE_HOST//./\\.}/<ENGINE-HOST-IP>/g" \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g'
}
log() { printf '%s\n' "$*" | mask; }
# Run a command, mask its output, propagate its exit code (without tripping -e).
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

# The diagnostic ladder — called when the hook or a probe fails. Prints the
# finding class from the receipts already on the screen; never "fixes" anything.
ladder() {
  log "== LADDER: the finding class (from the receipts above) =="
  log "rung 1 — the pre-flight (direct from this host): if THAT failed, the engine is down or LAN-blocked — phase 11 waits on the engine; the box is not edited here"
  log "rung 2 — this host reaching the engine port (same box as the k3s node):"
  run curl -sS -o /dev/null -w 'HTTP:%{http_code}\n' --max-time 5 "http://${ENGINE_HOST}:${ENGINE_PORT}/health" || true
  log "rung 3 — the probe pods' outputs above are the verdict:"
  log "  HTTP:000 / timeout → pod→host INPUT blocked: check the ufw rules bootstrap-k3s.sh lays down (the pod/service CIDR paths to the engine port)"
  log "  connection refused → the engine not listening on the dialed address/port"
  log "  HTTP:403 → reached-but-guarded: the engine's STRATA_ALLOWED_HOSTS would need the dialed Host name — ESCALATE to the human (note: both Host shapes were verified-live admitted 2026-11-29, so a 403 would be a NEW finding)"
  log "  PROBE B ok but PROBE A failed → the kube-proxy/Service layer (or the service-name Host shape) — PROBE B's raw route works"
}

# --- 0. tooling --------------------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run bootstrap-k3s.sh first (it wires the k3s kubeconfig)"
command -v helm >/dev/null 2>&1 || die "helm not found — run bootstrap-k3s.sh first (it installs helm)"
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)"
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi

# --- 1. access receipt -------------------------------------------------------
log "== access receipt =="
run kubectl version
run kubectl config current-context
run kubectl get nodes -o wide

# --- 2. pre-flight: the engine up, independent of k8s (direct from this host)
log "== pre-flight: GET /health direct from this host (no k8s involved) =="
body="$(curl -fsS --max-time 5 "http://${ENGINE_HOST}:${ENGINE_PORT}/health" 2>&1 || true)"
printf '%s\n' "$body" | mask
printf '%s' "$body" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"' \
  || die "the engine did not answer /health with the ok body — phase 11 waits on the engine (the box is not edited here)" 3
log "pre-flight: the engine is up, /health ok"

# --- 3. the published chart, pulled anonymously (the phase-10 publicness) ----
log "== anonymous chart pull (no login — proves the published package is public) =="
run helm pull "$CHART_REF" --version "$CHART_VERSION" --destination /tmp

# --- 4. install (upgrade --install: reruns and ladder iterations are safe) ---
log "== install: release ${RELEASE} into ns ${NAMESPACE} (fullnameOverride pinned — the stable name) =="
run helm upgrade --install "$RELEASE" "$CHART_REF" \
  --version "$CHART_VERSION" --namespace "$NAMESPACE" --create-namespace \
  --set "fullnameOverride=${RELEASE}" \
  --set "endpoint.host=${ENGINE_HOST}" --set "endpoint.port=${ENGINE_PORT}"
run kubectl -n "$NAMESPACE" get service,endpoints -o wide

# --- 5. the pointer is wired: the endpoint goes ready -------------------------
log "== pointer assert: the Service reports a ready endpoint =="
ready=""
for _ in $(seq 1 30); do
  ready="$(kubectl -n "$NAMESPACE" get endpoints "$RELEASE" -o jsonpath='{.subsets[0].addresses[*].ip}' 2>/dev/null || true)"
  [ -n "$ready" ] && break
  sleep 2
done
[ -n "$ready" ] || die "the Service has no ready endpoint after the retries — the EndpointSlice did not take (see the install receipt above)" 4
log "pointer wired: the endpoint is ready (the address is masked in receipts)"

# --- 6. the chart's own hook (the same hook kind rehearsed) -------------------
log "== helm test (the chart's /health hook) =="
helm test "$RELEASE" --namespace "$NAMESPACE" || { ladder; exit 5; }

# --- 7/8. the probes (create → wait → logs; never --rm -i: the attach race
# loses fast curls' stdout — the phase-6 lesson) -------------------------------
# Prints the pod's masked logs; rc 0 iff they carry HTTP:200 + the Strata body.
probe() { # probe <suffix> <url>
  local pod="phase11-probe-$1" url="$2" phase="" logs="" rc=0
  kubectl -n "$NAMESPACE" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  kubectl -n "$NAMESPACE" run "$pod" --restart=Never --image=curlimages/curl:8.12.1 \
    --command -- curl -fsS --max-time 10 -w '\nHTTP:%{http_code}' "$url" >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do
    phase="$(kubectl -n "$NAMESPACE" get pod "$pod" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    case "$phase" in Succeeded|Failed) break ;; esac
    sleep 2
  done
  logs="$(kubectl -n "$NAMESPACE" logs "$pod" 2>&1 || true)"
  printf '%s\n' "$logs" | mask
  kubectl -n "$NAMESPACE" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  printf '%s' "$logs" | grep -q 'HTTP:200' || rc=1
  printf '%s' "$logs" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"' || rc=1
  printf '%s' "$logs" | grep -Eq '"service"[[:space:]]*:[[:space:]]*"strata"' || rc=1
  return "$rc"
}

log "== PROBE A: in-cluster pod → http://${RELEASE}:${ENGINE_PORT}/health (the proof) =="
probe a "http://${RELEASE}:${ENGINE_PORT}/health" || { ladder; exit 5; }
log "PROBE A: 200 + the Strata body — the pod reaches the engine through the Service"

log "== PROBE B: in-cluster pod → the address literal (the raw routing receipt) =="
probe b "http://${ENGINE_HOST}:${ENGINE_PORT}/health" || { ladder; exit 5; }
log "PROBE B: 200 + the Strata body — the raw pod→host path also works"

# --- the receipt ---------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "PROVEN: pod → selectorless Service (${RELEASE}:${ENGINE_PORT}) → EndpointSlice → the engine host (the same-host DNAT hairpin) — /health 200 + the Strata body, via the chart's helm-test hook AND both probe pods"
log "NOT proven here: the web→engine data path (phase 15); the Flux artifact path (phase 12); any LoadBalancer/ingress (none exists by design — MetalLB deferred to phase 20+)"
log "exit 0: phase 11's proof is in the receipts above"
