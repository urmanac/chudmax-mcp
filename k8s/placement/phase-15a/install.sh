#!/usr/bin/env bash
# The phase-15a install runbook (T-0037): the full-stack monitoring profile
# (k8s/monitoring/controllers + the chudmax configs) onto the live single-node
# k3s scratch cluster, wired for the THREE real target families — Flux v2.10.1,
# mirrored Traefik 43.0.0 (:9100), and Strata's bearer-authenticated /metrics
# via the chudmax-engine Service.
#
#     ./install.sh
#
# RUNS ON THE k3s HOST (the phase-11/12/13/14 operating mode). Rerunnable —
# applies are idempotent, patches are idempotent, and the waits short-circuit
# when everything is already Ready. Printed output is masked: RFC1918
# addresses and ANY `Bearer <value>` never print (paste-safe by construction).
#
# k8s/monitoring/ stays byte-identical — this kit carries the per-install
# deltas as two committed patch files (names/values only, no credentials):
#   node-exporter-off-patch.yaml     the LIVE-VERIFIED catch: hostNetwork
#                                    Traefik already binds *:9100 — the chart's
#                                    default node-exporter (hostNetwork :9100
#                                    too) would CrashLoopBackOff ("bind:
#                                    address already in use") and hang the
#                                    HelmRelease rollout. OFF.
#   engine-metrics-auth-patch.yaml   the Bearer authorization block for the
#                                    engine scrape — Secret NAME only; the token
#                                    comes from STRATA_API_KEY or an
#                                    already-present Secret
#                                    chudmax-engine-metrics-auth in the
#                                    ServiceMonitor's namespace ("monitoring") —
#                                    NEVER from chudmax-mcp-auth (that Secret
#                                    carries the tickets-mcp bearer, which is
#                                    DISTINCT from the engine's own API key —
#                                    live-verified). The value never prints.
#
# The MetricTemplate deferral: the Flagger MetricTemplates file in configs/
# needs the flagger.app/v1beta1 MetricTemplate CRD, which only Flagger's
# install creates (phase 15b) — the config file list below EXCLUDES it by
# design, and the CI greps that exclusion mechanically. (The filename is kept
# out of THIS script on purpose so that grep stays mechanical — the kit README
# names it.)
set -euo pipefail

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# The mask rules (the phase-13/14 idiom): the RFC1918 catch-alls + the bearer
# rule. `sed -f` reads the rules from the temp file — the script and its input
# must not share stdin.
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

unset CDPATH 2>/dev/null || true   # `cd` must not search CDPATH under the SCRIPT_DIR resolution
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
MONITORING_KUSTOMIZATION="${SCRIPT_DIR}/../../monitoring/controllers"
CONFIGS_DIR="${SCRIPT_DIR}/../../monitoring/configs"
FLEET_GITREPOSITORY_YAML="${SCRIPT_DIR}/../phase-12/fleet-gitrepository.yaml"
NODE_EXPORTER_OFF_PATCH="${SCRIPT_DIR}/node-exporter-off-patch.yaml"
ENGINE_AUTH_PATCH="${SCRIPT_DIR}/engine-metrics-auth-patch.yaml"

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
MONITORING_NS="${MONITORING_NS:-monitoring}"
ENGINE_SERVICE="${ENGINE_SERVICE:-chudmax-engine-chudmax-engine}"
ENGINE_SERVICE_NAME_LABEL="chudmax-engine"        # the ServiceMonitor's selector label value (live-verified)
METRICS_SECRET="${METRICS_SECRET:-chudmax-engine-metrics-auth}"  # lives in MONITORING_NS (the ServiceMonitor's namespace)
METRICS_SECRET_KEY="${METRICS_SECRET_KEY:-token}"
STRATA_API_KEY="${STRATA_API_KEY:-}"              # the engine's API key for /metrics (required unless the Secret already exists) — NEVER printed
WAIT_TIMEOUT="${WAIT_TIMEOUT:-900}"               # the HelmRelease/OCIRepository wait budget (s)

# The EIGHT applied config files — the Flagger MetricTemplates file is
# DEFERRED to phase 15b (the flagger.app/v1beta1 MetricTemplate CRD does not
# exist until Flagger installs there; the README carries the filename). The
# list is CI-grepped: the exclusion is mechanical.
CONFIG_FILES=(
  podmonitor-flux.yaml
  podmonitor-flagger.yaml
  podmonitor-gateway.yaml
  servicemonitor-chudmax-web.yaml
  servicemonitor-chudmax-engine.yaml
  prometheusrules.yaml
  networkpolicy-allow-monitoring-scrape.yaml
  dashboards-configmap.yaml
)

# --- 0. the no-cluster fail-fast (the CI-accepted die messages) ---------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  if [ -f /etc/rancher/k3s/k3s.yaml ]; then
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
  elif [ -f "${HOME}/.kube/config" ]; then
    :   # kubectl finds ~/.kube/config on its own
  else
    die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  fi
fi
run kubectl get --raw=/healthz --request-timeout=10s >/dev/null \
  || die "the cluster is not reachable (kubectl get --raw=/healthz failed) — run this on the k3s host with a working kubeconfig" 2

# --- helpers -------------------------------------------------------------------
wait_condition() { # <ns> <kind> <name> <condition> — bounded; no hang
  local ns="$1" kind="$2" name="$3" cond="$4" waited=0 status jpath
  jpath="$(printf '{.status.conditions[?(@.type=="%s")].status}' "$cond")"
  while :; do
    status="$(kubectl -n "$ns" get "$kind" "$name" -o "jsonpath=$jpath" 2>/dev/null || true)"
    if [ "$status" = "True" ]; then
      log "${kind}/${name}: ${cond}=True (after ${waited}s)"
      return 0
    fi
    if [ "$waited" -ge "$WAIT_TIMEOUT" ]; then
      log "${kind}/${name} never reached ${cond}=True within ${WAIT_TIMEOUT}s — inspect:"
      run kubectl -n "$ns" describe "$kind" "$name" | tail -n 25 || true
      die "${kind}/${name} did not converge (${cond}=True) — see the events above" 3
    fi
    sleep 10
    waited=$((waited + 10))
  done
}

log "== PREFLIGHT (masked — paste-safe) =="

# the reconcilers: helm-controller drives the HelmRelease (Flux v2.10.1 labels
# its deployments app=<name> — the same selector podmonitor-flux.yaml matches)
helm_ctl="$(kubectl -n "$FLUX_NS" get pods -l app=helm-controller -o name 2>/dev/null || true)"
[ -n "$helm_ctl" ] || die "helm-controller is not running in ${FLUX_NS} — the HelmRelease would never reconcile (is this the phase-11 Flux install?)" 3
log "helm-controller: running"

# the fleet GitRepository — the monitoring pair's documented prerequisite
# (phase-12 created it unconsumed; 15a only ensures it — the Kustomization
# wiring turns on at 15b, NOT here: configs/ reconcile would fail on the
# missing flagger.app MetricTemplate CRD)
if ! kubectl -n "$FLUX_NS" get gitrepository chudmax-mcp >/dev/null 2>&1; then
  log "GitRepository chudmax-mcp missing — applying phase-12's fleet-gitrepository.yaml (the public repo, no auth)"
  run kubectl apply -f "$FLEET_GITREPOSITORY_YAML" || die "could not apply the fleet GitRepository (phase-12's manifest)" 3
fi
log "GitRepository chudmax-mcp: present (consumed at 15b — deliberately NOT wired to Kustomizations in 15a)"

# Traefik — the other side of the :9100 collision, and the gateway PodMonitor's target
traefik="$(kubectl -n "$FLUX_NS" get pods -l app.kubernetes.io/name=traefik -o name 2>/dev/null || true)"
[ -n "$traefik" ] || die "no Traefik pods in ${FLUX_NS} (label app.kubernetes.io/name=traefik) — the gateway PodMonitor would scrape nothing" 3
log "Traefik pods: present (hostNetwork :9100 metrics — node-exporter must stay OFF, the live-verified catch)"

# the engine Service (live-verified: label app.kubernetes.io/name: chudmax-engine,
# named port http :8080 — zero edits needed; the ServiceMonitor matches as-is)
eng_label="$(kubectl -n "$RELEASE_NS" get service "$ENGINE_SERVICE" -o jsonpath='{.metadata.labels.app\.kubernetes\.io/name}' 2>/dev/null || true)"
if [ "$eng_label" != "$ENGINE_SERVICE_NAME_LABEL" ]; then
  die "Service ${RELEASE_NS}/${ENGINE_SERVICE} lacks label app.kubernetes.io/name: ${ENGINE_SERVICE_NAME_LABEL} (found: '${eng_label:-<none>}') — the ServiceMonitor's selector would match nothing" 3
fi
eng_port="$(kubectl -n "$RELEASE_NS" get service "$ENGINE_SERVICE" -o jsonpath='{range .spec.ports[*]}{.name}:{.port}{" "}{end}' 2>/dev/null || true)"
log "engine Service ${ENGINE_SERVICE}: label ok, ports: ${eng_port}"
eng_eps="$(kubectl -n "$RELEASE_NS" get endpointslices -l "kubernetes.io/service-name=${ENGINE_SERVICE}" -o name 2>/dev/null || true)"
[ -n "$eng_eps" ] || die "no EndpointSlice for ${ENGINE_SERVICE} — the selectorless Service has no targets (re-run phase-11's install with the endpoint set)" 3
log "engine EndpointSlice: present (the scrape target is the host engine — the address never prints, the mask covers it)"

# the metrics Secret's namespace pre-receipt (the LIVE-VERIFIED catch #2: the
# operator resolves authorization.credentials in the ServiceMonitor's OWN
# namespace — "monitoring" — never the release namespace)
metrics_secret_exists=0
if kubectl -n "$MONITORING_NS" get secret "$METRICS_SECRET" >/dev/null 2>&1; then
  metrics_secret_exists=1
  log "Secret ${MONITORING_NS}/${METRICS_SECRET}: present (token presence receipted, the value never prints)"
fi

# the token source (the value never prints — it rides variable-to-Secret only).
# LIVE-VERIFIED (2026-12-02): Secret chudmax-mcp-auth carries the tickets-mcp
# bearer token, which is DISTINCT from Strata's own engine API key that
# authenticates :8080/metrics — there is deliberately NO donor fallback.
if [ -n "$STRATA_API_KEY" ]; then
  log "token source: STRATA_API_KEY (the env override; value never printed)"
elif [ "$metrics_secret_exists" = 1 ]; then
  log "token source: none provided — the existing ${METRICS_SECRET} Secret stands (no rewrite)"
else
  die "no token source for the engine scrape: STRATA_API_KEY unset and Secret ${MONITORING_NS}/${METRICS_SECRET} absent (the live engine has api_key=true — /metrics requires Bearer; that key is DISTINCT from chudmax-mcp-auth's tickets-mcp bearer)" 2
fi

# --- 1. the controllers profile (the Prometheus stack) --------------------------
log "== INSTALL =="
log "applying the controllers profile: kubectl apply -k k8s/monitoring/controllers"
run kubectl apply -k "$MONITORING_KUSTOMIZATION" || die "the controllers profile did not apply" 3

# the node-exporter OFF patch — IMMEDIATELY after the apply, before the chart
# artifact resolves, so helm-controller renders with it (a lost race still
# converges: the patch triggers an upgrade that removes the DaemonSet)
log "patching HelmRelease kube-prometheus-stack: nodeExporter.enabled=false (the :9100 collision with hostNetwork Traefik)"
run kubectl -n "$MONITORING_NS" patch helmrelease kube-prometheus-stack --type=merge --patch-file "$NODE_EXPORTER_OFF_PATCH" \
  || die "the node-exporter-off patch did not apply (is HelmRelease kube-prometheus-stack in ${MONITORING_NS}?)" 3

# the metrics Secret in the ServiceMonitor's namespace (idempotent upsert; the
# token travels variable-to-Secret only and NEVER prints). No donor fallback —
# chudmax-mcp-auth is the tickets-mcp bearer, DISTINCT from the engine's API
# key (live-verified).
if [ -n "$STRATA_API_KEY" ]; then
  log "ensuring Secret ${MONITORING_NS}/${METRICS_SECRET} (key ${METRICS_SECRET_KEY}; value never printed)"
  metrics_token="$STRATA_API_KEY"
  kubectl -n "$MONITORING_NS" create secret generic "$METRICS_SECRET" \
    --from-literal="${METRICS_SECRET_KEY}=${metrics_token}" \
    --dry-run=client -o yaml 2>/dev/null | kubectl apply -f - >/dev/null 2>&1 \
    || die "could not create Secret ${MONITORING_NS}/${METRICS_SECRET}" 2
  unset metrics_token
  log "Secret ${MONITORING_NS}/${METRICS_SECRET}: ensured (upserted — rerunnable)"
elif [ "$metrics_secret_exists" = 1 ]; then
  log "Secret ${MONITORING_NS}/${METRICS_SECRET}: left as-is (the existing Secret stands)"
else
  die "no token source for Secret ${MONITORING_NS}/${METRICS_SECRET}: STRATA_API_KEY unset and no existing Secret (that key is DISTINCT from chudmax-mcp-auth's tickets-mcp bearer)" 2
fi

# the wait chain: the artifact first, then the release (install.crds: Create
# lands the monitoring.coreos.com CRDs with it — the configs need them)
log "waiting for OCIRepository kube-prometheus-stack (the chart pull; up to ${WAIT_TIMEOUT}s)"
wait_condition "$MONITORING_NS" ocirepository kube-prometheus-stack Ready
log "waiting for HelmRelease kube-prometheus-stack (the chart install; up to ${WAIT_TIMEOUT}s)"
wait_condition "$MONITORING_NS" helmrelease kube-prometheus-stack Ready

# --- 2. the chudmax configs (the eight files; MetricTemplates deferred) ---------
log "applying the chudmax configs (eight files; the Flagger MetricTemplates file DEFERRED to phase 15b — the flagger.app MetricTemplate CRD does not exist yet)"
for f in "${CONFIG_FILES[@]}"; do
  run kubectl apply -f "${CONFIGS_DIR}/${f}" || die "config ${f} did not apply" 3
done
log "configs: applied (${#CONFIG_FILES[@]} files)"

# the engine auth block (the Secret NAME rides the committed patch; the token
# rides the Secret created above)
log "patching ServiceMonitor chudmax-engine: the Bearer authorization block (Secret ${METRICS_SECRET}, referenced by NAME only)"
run kubectl -n "$MONITORING_NS" patch servicemonitor chudmax-engine --type=json --patch-file "$ENGINE_AUTH_PATCH" \
  || die "the engine auth patch did not apply (is ServiceMonitor chudmax-engine in ${MONITORING_NS}?)" 3

# --- 3. the receipts -------------------------------------------------------------
log "== RECEIPTS (masked — paste-safe) =="
monitors="$(kubectl -n "$MONITORING_NS" get servicemonitor,podmonitor,prometheusrule -o name 2>/dev/null || true)"
log "monitoring objects (ServiceMonitors/PodMonitors/PrometheusRule):"
printf '%s\n' "$monitors" | mask

# the negative assert: the profile's off-switches are actually off
objects="$(kubectl -n "$MONITORING_NS" get deploy,sts,ds,pod,svc -o name 2>/dev/null || true)"
bad="$(printf '%s\n' "$objects" | grep -E 'alertmanager|grafana' || true)"
if [ -n "$bad" ]; then
  log "UNEXPECTED objects present in ${MONITORING_NS}:"
  printf '%s\n' "$bad" | mask
  die "the profile's off-switches leaked — Alertmanager/Grafana objects exist in ${MONITORING_NS}" 3
fi
log "negative assert ok: NO alertmanager/grafana objects in ${MONITORING_NS}"
node_exp="$(kubectl -n "$MONITORING_NS" get ds -o name 2>/dev/null | grep node-exporter || true)"
[ -z "$node_exp" ] || die "prometheus-node-exporter exists in ${MONITORING_NS} despite the off patch — the :9100 collision would CrashLoop it; check the HelmRelease values" 3
log "negative assert ok: node-exporter ABSENT (the node's :9100 belongs to hostNetwork Traefik)"

pods="$(kubectl -n "$MONITORING_NS" get pods -o wide 2>/dev/null || true)"
log "monitoring pods:"
printf '%s\n' "$pods" | mask

log "== NEXT =="
log "run ./verify.sh — the live-fire receipts (targets up, series ingested, alerts loaded)"
log "paste the output SANITIZED into receipts.md (the masking is by construction; never paste raw tool output from outside these scripts)"
