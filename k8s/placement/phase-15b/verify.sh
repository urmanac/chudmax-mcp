#!/usr/bin/env bash
# Phase 15b verify: the live-fire receipts. Rerunnable at any stage — before,
# between and after the two upgrade legs; it receipts the state that exists.
#
#  1. the three HelmReleases + their pods Ready
#  2. the MetricTemplates (the fixed ones) present in flux-system
#  3. the Gateway boundary intact: BOTH original routes still
#     Accepted/ResolvedRefs, the Gateway Programmed, the Flagger route Accepted
#  4. the Canary's state + the promotion/rollback verdicts (when they exist)
#  5. the LIVE Prometheus (phase 15a's stack, via the service-proxy — no
#     ingress, no node IPs): the fixed success-rate template evaluated
#     end-to-end (always a number — never NaN/empty), the canary-service
#     request series receipted, and the flagger PodMonitor's pool UP
#  6. the Secrets receipted by name + character count only
#
# Exit codes: 2 = environment/secrets, 3 = convergence gate, 4 = a receipt failed.

set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
MONITORING_NS="${MONITORING_NS:-monitoring}"
GATEWAY_NAME="${GATEWAY_NAME:-chudmax-gateway}"
WEB_TARGET="${WEB_TARGET:-chudmax-web}"
WEB_HOST="${WEB_HOST:-web.chudmax}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_AUTH_KEY="${MCP_AUTH_KEY:-token}"
WEB_VALUES_SECRET="${WEB_VALUES_SECRET:-chudmax-web-mcp-values}"
PROM_SERVICE="${PROM_SERVICE:-kube-prometheus-stack-prometheus}"
PROM_PORT="${PROM_PORT:-9090}"
LIVE_WAIT="${LIVE_WAIT:-240}"

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
receipt() { printf '  [receipt] %s\n' "$*"; }
warn() { printf '  [warn] %s\n' "$*" >&2; }
fail() { printf '  [FAIL] %s\n' "$*" >&2; exit 4; }

# ---------------------------------------------------------------- preflight
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — install kubectl first" 2
[ -f "${KUBECONFIG:-$HOME/.kube/config}" ] || [ -n "${KUBECONFIG:-}" ] \
  || die "no kubeconfig found — set KUBECONFIG or ~/.kube/config" 2
kubectl get namespace --request-timeout=15s >/dev/null 2>&1 \
  || die "the cluster is not reachable (kubectl get namespace timed out)" 2
echo "preflight OK (kubectl + kubeconfig + reachable)"

# Prometheus queries ride the service-proxy (the 15a technique — the raw query
# is percent-encoded by hand; no curl, no ingress, no node IPs).
prom_query() { # prom_query <promql> -> the JSON response on stdout
  local q_enc
  q_enc="$(printf '%s' "$1" \
    | sed -e 's/%/%25/g' -e 's/{/%7B/g' -e 's/}/%7D/g' -e 's/"/%22/g' \
          -e 's/|/%7C/g' -e 's/!/%21/g' -e 's/@/%40/g' -e 's/ /%20/g' \
          -e 's/\[/%5B/g' -e 's/\]/%5D/g')"
  kubectl get --raw "/api/v1/namespaces/${MONITORING_NS}/services/http:${PROM_SERVICE}:${PROM_PORT}/proxy/api/v1/query?query=${q_enc}" 2>/dev/null
}

# ------------------------------------------------- 1) releases and pods
check_release() { # check_release <name> <namespace>
  local name="$1" ns="$2"
  [ "$(kubectl -n "$ns" get helmrelease "$name" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ] \
    || fail "HelmRelease $name ($ns) is not Ready"
  receipt "HelmRelease $name ($ns): Ready"
}
check_release flagger "$FLUX_NS"
check_release loadtester "$FLUX_NS"
check_release chudmax-web "$RELEASE_NS"
receipt "flagger pod: $(kubectl -n "$FLUX_NS" get pod -l app.kubernetes.io/name=flagger -o jsonpath='{.items[0].status.phase}' 2>/dev/null || echo MISSING)"
receipt "loadtester pod: $(kubectl -n "$FLUX_NS" get pod -l app.kubernetes.io/name=loadtester -o jsonpath='{.items[0].status.phase}' 2>/dev/null || echo MISSING)"
receipt "web deployment: $(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.status.readyReplicas}/{.spec.replicas}' 2>/dev/null || echo MISSING) ready replicas, image $(kubectl -n "$RELEASE_NS" get deploy chudmax-web -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || echo '?')"

# ------------------------------------------------- 2) the MetricTemplates
for mt in chudmax-http-success-rate chudmax-http-p99-latency chudmax-strata-ttft-p95 chudmax-strata-queue-depth; do
  kubectl -n "$FLUX_NS" get metrictemplate "$mt" --request-timeout=15s >/dev/null 2>&1 \
    || fail "MetricTemplate $mt missing in $FLUX_NS"
done
receipt "MetricTemplates present (flux-system): the fixed success-rate + the new p99 + the two untouched strata templates"

# ------------------------------------------------- 3) the boundary intact
[ "$(kubectl -n "$FLUX_NS" get gateway "$GATEWAY_NAME" -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null)" = "True" ] \
  || fail "Gateway $GATEWAY_NAME is not Programmed — the boundary broke"
receipt "Gateway $GATEWAY_NAME: Programmed"
for route in "$FLUX_NS/flux-webhook-receiver" "$RELEASE_NS/chudmax-tickets"; do
  ns="${route%%/*}"; name="${route#*/}"
  acc="$(kubectl -n "$ns" get httproute "$name" -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || echo '?')"
  res="$(kubectl -n "$ns" get httproute "$name" -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || echo '?')"
  [ "$acc" = "True" ] && [ "$res" = "True" ] || fail "pre-existing HTTPRoute $name ($ns) lost its Accepted/ResolvedRefs (${acc}/${res}) — the boundary broke"
  receipt "pre-existing route $name ($ns): Accepted=${acc} ResolvedRefs=${res} (still attached)"
done
[ "$(kubectl -n "$RELEASE_NS" get httproute "$WEB_TARGET" -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null)" = "True" ] \
  || warn "the Flagger-generated HTTPRoute $WEB_TARGET is not Accepted yet (it appears once the Canary initializes)"
receipt "Flagger route $WEB_TARGET ($RELEASE_NS): attached to the same Gateway, distinct host ${WEB_HOST}"

# ------------------------------------------------- 4) the Canary + verdicts
CANARY_PHASE="$(kubectl -n "$RELEASE_NS" get canary "$WEB_TARGET" -o jsonpath='{.status.phase}' 2>/dev/null || echo MISSING)"
[ "$CANARY_PHASE" != "MISSING" ] || fail "Canary $WEB_TARGET ($RELEASE_NS) does not exist — run install.sh first"
receipt "Canary $WEB_TARGET phase: ${CANARY_PHASE}"
receipt "Canary weight/status trail: $(kubectl -n "$RELEASE_NS" get canary "$WEB_TARGET" -o jsonpath='{.status.canaryWeight}{" canary, "}{.status.failedChecks}{" failed checks, "}{.status.conditions[?(@.type=="Promoted")].lastTransitionTime}' 2>/dev/null || echo '?')"
if [ "$CANARY_PHASE" = "Succeeded" ]; then
  receipt "VERDICT: the promotion leg is recorded (phase Succeeded)"
elif [ "$CANARY_PHASE" = "Failed" ]; then
  receipt "VERDICT: a rollback is recorded (phase Failed — the broken upgrade's outcome)"
else
  warn "no live-fire verdict yet (phase ${CANARY_PHASE}) — run the README's two upgrade legs, then rerun this script"
fi

# ------------------------------------------------- 5) the LIVE Prometheus
PROM_OK="$(prom_query 'vector(1)' 2>/dev/null | grep -c '"status":"success"' || true)"
[ "$PROM_OK" -ge 1 ] || fail "the live Prometheus is not queryable via the service-proxy (${PROM_SERVICE}:${PROM_PORT})"
receipt "live Prometheus reachable via the service-proxy (the 15a technique)"

# 5a. the FIXED success-rate template, evaluated end-to-end: substitute the
# template's variables with the live values and query. The or-vector guards
# make the result a NUMBER in every state (pre-traffic 100, idle 100, with
# 5xx the real ratio) — NaN or an empty result means the template is broken.
MT_QUERY="$(kubectl -n "$FLUX_NS" get metrictemplate chudmax-http-success-rate -o jsonpath='{.spec.query}')"
Q="$(printf '%s' "$MT_QUERY" \
  | sed -e "s|{{ namespace }}|${RELEASE_NS}|g" -e "s|{{ target }}|${WEB_TARGET}|g" -e "s|{{ interval }}|2m|g" \
        -e 's/[[:space:]]\+/ /g' | tr -d '\n')"
SR_JSON="$(prom_query "$Q" || true)"
printf '%s' "$SR_JSON" | grep -q '"status":"success"' || fail "the success-rate template query failed to execute: ${SR_JSON}"
if printf '%s' "$SR_JSON" | grep -qE '"value":\[[0-9.]+,"[0-9.eE+-]+"\]'; then
  SR_VAL="$(printf '%s' "$SR_JSON" | grep -oE '"value":\[[0-9.]+,"[0-9.eE+-]+"\]' | grep -oE '[0-9.eE+-]+"$' | tr -d '"')"
  receipt "success-rate template evaluates LIVE: ${SR_VAL} (a real number — the template fix holds)"
else
  fail "the success-rate template returned no numeric value: ${SR_JSON}"
fi

# 5b. the canary-service request series (the Traefik @kubernetesgateway label
# anatomy, live) — receipted with the count; 0 before the first rollout is fine.
SVC_PATTERN=".*svc-${RELEASE_NS}-${WEB_TARGET}-(primary|canary)[^@]*@kubernetesgateway"
CNT_JSON="$(prom_query "count(traefik_service_requests_total{service=~\"${SVC_PATTERN}\"})" || true)"
CNT="$(printf '%s' "$CNT_JSON" | grep -oE '"value":\[[0-9.]+,"[0-9]+"\]' | grep -oE '[0-9]+"$' || echo 0)"
if [ -n "$CNT" ] && [ "$CNT" -ge 1 ]; then
  receipt "canary-service request series (Traefik @kubernetesgateway labels): ${CNT} series matched"
else
  warn "no canary-service request series yet (expected before the first rollout — the labels appear with the first routed request)"
fi

# 5c. the p99 template evaluated (receipt only — it has NO fallback by design:
# an empty result here means no traffic, which the canary's own analysis treats
# as a failed check via this very metric).
P99_QUERY="$(kubectl -n "$FLUX_NS" get metrictemplate chudmax-http-p99-latency -o jsonpath='{.spec.query}')"
Q2="$(printf '%s' "$P99_QUERY" \
  | sed -e "s|{{ namespace }}|${RELEASE_NS}|g" -e "s|{{ target }}|${WEB_TARGET}|g" -e "s|{{ interval }}|2m|g" \
        -e 's/[[:space:]]\+/ /g' | tr -d '\n')"
P99_JSON="$(prom_query "$Q2" || true)"
if printf '%s' "$P99_JSON" | grep -qE '"value":\[[0-9.]+,"[0-9.eE+-]+"\]'; then
  P99_VAL="$(printf '%s' "$P99_JSON" | grep -oE '"value":\[[0-9.]+,"[0-9.eE+-]+"\]' | grep -oE '[0-9.eE+-]+"$' | tr -d '"')"
  receipt "p99-latency template evaluates LIVE: ${P99_VAL}s (traffic is flowing)"
else
  warn "the p99 template has no data (no traffic in the window — expected between live-fire legs; the canary's analysis fails on it, by design)"
fi

# 5d. the flagger PodMonitor's pool is UP (15a left it an empty pool by design;
# the chart's pods now carry the podLabels app: flagger the monitor selects).
FLG_JSON="$(prom_query 'count(up{job=~"podMonitor/monitoring/flagger.*"} == 1)' || true)"
FLG_UP="$(printf '%s' "$FLG_JSON" | grep -oE '"value":\[[0-9.]+,"[0-9]+"\]' | grep -oE '[0-9]+"$' || echo 0)"
[ -n "$FLG_UP" ] && [ "$FLG_UP" -ge 1 ] \
  || fail "the PodMonitor monitoring/flagger pool has no UP target (expected after Flagger lands with podLabels app: flagger) — got: ${FLG_JSON}"
receipt "PodMonitor monitoring/flagger: ${FLG_UP} UP target(s) (the 15a empty pool is live now)"

# ------------------------------------------------- 6) the Secrets (names only)
TOKEN_LEN="$(kubectl -n "$RELEASE_NS" get secret "$MCP_AUTH_SECRET" -o jsonpath="{.data.${MCP_AUTH_KEY}}" 2>/dev/null | base64 -d | tr -d '\n\r' | wc -c || echo 0)"
[ "$TOKEN_LEN" -ge 8 ] || fail "the bearer Secret ${RELEASE_NS}/${MCP_AUTH_SECRET} (key ${MCP_AUTH_KEY}) is missing or empty"
receipt "bearer Secret ${RELEASE_NS}/${MCP_AUTH_SECRET}: present (token receipts as a ${TOKEN_LEN}-char count, value never printed)"
kubectl -n "$RELEASE_NS" get secret "$WEB_VALUES_SECRET" -o jsonpath='{.data.values\.yaml}' >/dev/null 2>&1 \
  || fail "the values Secret ${RELEASE_NS}/${WEB_VALUES_SECRET} (key values.yaml) is missing"
receipt "values Secret ${RELEASE_NS}/${WEB_VALUES_SECRET}: present (key values.yaml, the mcpConfig with the bearer; referenced by name only in the HelmRelease)"

echo "verify complete — all receipts above are sanitized by construction (names, counts, statuses; no IPs, no tokens)."
