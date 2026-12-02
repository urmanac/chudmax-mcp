#!/usr/bin/env bash
# The phase-15a live-fire verify (T-0037): the monitoring stack's proof on the
# live single-node k3s scratch cluster.
#
#     ./verify.sh
#
# RUNS ON THE k3s HOST, AFTER install.sh. Rerunnable — the live checks retry
# inside a bounded window (Prometheus needs its first scrape interval before
# every target reads up). Printed output is masked: RFC1918 addresses (the
# node IP, pod IPs, the engine's LAN EndpointSlice address) and ANY
# `Bearer <value>` never print — paste-safe by construction. The metrics
# token NEVER prints — its receipt is a character count only.
#
# The Prometheus API is reached with plain kubectl auth through the
# service-proxy path (no probe pod needed):
#   /api/v1/namespaces/monitoring/services/http:kube-prometheus-stack-prometheus:9090/proxy/...
# (the phase-14 probe-pod pattern remains the documented fallback if that path
# is ever blocked).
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

FLUX_NS="${FLUX_NS:-flux-system}"
RELEASE_NS="${RELEASE_NS:-chudmax-releases}"
MONITORING_NS="${MONITORING_NS:-monitoring}"
ENGINE_SERVICE="${ENGINE_SERVICE:-chudmax-engine-chudmax-engine}"
METRICS_SECRET="${METRICS_SECRET:-chudmax-engine-metrics-auth}"
METRICS_SECRET_KEY="${METRICS_SECRET_KEY:-token}"
PROM_SERVICE="${PROM_SERVICE:-kube-prometheus-stack-prometheus}"
PROM_PORT="${PROM_PORT:-9090}"
LIVE_WAIT="${LIVE_WAIT:-240}"   # the live-check retry budget (s) — the first scrape interval lives here

PROM_PROXY="/api/v1/namespaces/${MONITORING_NS}/services/http:${PROM_SERVICE}:${PROM_PORT}/proxy"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR" "$MASK_FILE"' EXIT

# --- 0. the no-cluster fail-fast (the CI-accepted die messages) ---------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
command -v python3 >/dev/null 2>&1 || die "python3 not found — verify.sh needs it for the Prometheus API receipts (install python3)" 2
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
      log "${kind}/${name}: ${cond}=True"
      return 0
    fi
    if [ "$waited" -ge 120 ]; then
      log "${kind}/${name} never reached ${cond}=True — inspect:"
      run kubectl -n "$ns" describe "$kind" "$name" | tail -n 25 || true
      die "${kind}/${name} is not ${cond}=True — re-run install.sh first" 3
    fi
    sleep 10
    waited=$((waited + 10))
  done
}

jpath_condition() { # <type> — for objects whose conditions sit at .status.conditions (e.g. Gateway, Flux sources)
  printf '{.status.conditions[?(@.type=="%s")].status}' "$1"
}

jpath_route_condition() { # <type> — Gateway API ROUTES keep conditions under .status.parents[*] (live-verified:
  # .status.conditions is absent on HTTPRoute; reading it yields empty strings)
  printf '{.status.parents[0].conditions[?(@.type=="%s")].status}' "$1"
}

log "== STACK RECEIPTS (masked — paste-safe) =="

wait_condition "$MONITORING_NS" helmrelease kube-prometheus-stack Ready

# the Prometheus StatefulSet's rollout (guess-free — readyReplicas vs replicas;
# the Prometheus CR's condition TYPE varies across operator versions, so the
# sts carries the receipt)
ststs="$(kubectl -n "$MONITORING_NS" get sts prometheus-kube-prometheus-stack-prometheus -o jsonpath='{.status.readyReplicas}{"/"}{.status.replicas}' 2>/dev/null || true)"
if [ "${ststs:-0/0}" = "1/1" ]; then
  log "prometheus sts prometheus-kube-prometheus-stack-prometheus: ready 1/1"
else
  die "the Prometheus StatefulSet is not ready (${ststs:-<none>}) — re-run install.sh and check its events" 3
fi

# the negative asserts: the profile's off-switches are actually off
objects="$(kubectl -n "$MONITORING_NS" get deploy,sts,ds,pod,svc -o name 2>/dev/null || true)"
bad="$(printf '%s\n' "$objects" | grep -E 'alertmanager|grafana' || true)"
if [ -n "$bad" ]; then
  log "UNEXPECTED objects present in ${MONITORING_NS}:"
  printf '%s\n' "$bad" | mask
  die "Alertmanager/Grafana objects exist — the profile's off-switches leaked" 3
fi
log "negative assert ok: NO alertmanager/grafana objects in ${MONITORING_NS}"
node_exp="$(kubectl -n "$MONITORING_NS" get ds -o name 2>/dev/null | grep node-exporter || true)"
if [ -n "$node_exp" ]; then
  die "prometheus-node-exporter exists despite the off patch — the :9100 collision with hostNetwork Traefik (live-verified catch #1); re-run install.sh" 3
fi
log "negative assert ok: node-exporter ABSENT (the node's :9100 belongs to hostNetwork Traefik)"

pods="$(kubectl -n "$MONITORING_NS" get pods 2>/dev/null || true)"
log "monitoring pods:"
printf '%s\n' "$pods" | mask

# --- the boundary receipts (the overlay severed nothing) ------------------------
log "== BOUNDARY RECEIPTS =="
wait_condition "$FLUX_NS" gitrepository chudmax-mcp Ready

boundary_fail=0
for route in "${RELEASE_NS}/chudmax-tickets" "${FLUX_NS}/flux-webhook-receiver"; do
  r_ns="${route%%/*}"; r_name="${route##*/}"
  acc="$(kubectl -n "$r_ns" get httproute "$r_name" -o "jsonpath=$(jpath_route_condition Accepted)" 2>/dev/null || true)"
  res="$(kubectl -n "$r_ns" get httproute "$r_name" -o "jsonpath=$(jpath_route_condition ResolvedRefs)" 2>/dev/null || true)"
  if [ "$acc" = "True" ] && [ "$res" = "True" ]; then
    log "HTTPRoute ${r_ns}/${r_name}: Accepted + ResolvedRefs (the boundary holds)"
  else
    log "FAIL HTTPRoute ${r_ns}/${r_name}: Accepted=${acc:-<none>} ResolvedRefs=${res:-<none>}"
    boundary_fail=1
  fi
done
gw_prog="$(kubectl -n "$FLUX_NS" get gateway chudmax-gateway -o "jsonpath=$(jpath_condition Programmed)" 2>/dev/null || true)"
if [ "$gw_prog" = "True" ]; then
  log "Gateway chudmax-gateway: Programmed"
else
  log "FAIL Gateway chudmax-gateway: Programmed=${gw_prog:-<none>}"
  boundary_fail=1
fi
[ "$boundary_fail" = 0 ] || die "a boundary receipt failed — the monitoring overlay must never sever the Gateway paths; check the NetworkPolicy union" 4

# --- the auth wiring receipts (catches #2/#3) ------------------------------------
log "== AUTH WIRING RECEIPTS =="
auth_name="$(kubectl -n "$MONITORING_NS" get servicemonitor chudmax-engine -o jsonpath='{.spec.endpoints[0].authorization.credentials.name}' 2>/dev/null || true)"
auth_key="$(kubectl -n "$MONITORING_NS" get servicemonitor chudmax-engine -o jsonpath='{.spec.endpoints[0].authorization.credentials.key}' 2>/dev/null || true)"
auth_type="$(kubectl -n "$MONITORING_NS" get servicemonitor chudmax-engine -o jsonpath='{.spec.endpoints[0].authorization.type}' 2>/dev/null || true)"
if [ "$auth_type" = "Bearer" ] && [ "$auth_name" = "$METRICS_SECRET" ] && [ "$auth_key" = "$METRICS_SECRET_KEY" ]; then
  log "ServiceMonitor chudmax-engine: authorization Bearer -> Secret ${MONITORING_NS}/${auth_name} (key ${auth_key}) — name only, as committed"
else
  log "FAIL ServiceMonitor chudmax-engine authorization: type=${auth_type:-<none>} credentials=${auth_name:-<none>}/${auth_key:-<none>} (expected Bearer ${METRICS_SECRET}/${METRICS_SECRET_KEY})"
  die "the engine auth block is not in place — re-run install.sh (the patch step)" 4
fi
if kubectl -n "$MONITORING_NS" get secret "$METRICS_SECRET" >/dev/null 2>&1; then
  tok_chars="$(kubectl -n "$MONITORING_NS" get secret "$METRICS_SECRET" -o "jsonpath={.data.${METRICS_SECRET_KEY}}" 2>/dev/null | base64 -d 2>/dev/null | wc -c | tr -d ' ')"
  if [ "${tok_chars:-0}" -ge 8 ]; then
    log "Secret ${MONITORING_NS}/${METRICS_SECRET}: token present (${tok_chars} chars — the value never prints)"
  else
    die "Secret ${MONITORING_NS}/${METRICS_SECRET} carries no usable ${METRICS_SECRET_KEY} (${tok_chars:-0} chars) — re-run install.sh with a token source" 2
  fi
else
  die "Secret ${MONITORING_NS}/${METRICS_SECRET} missing — the ServiceMonitor's namespace is where the operator resolves credentials (catch #2); re-run install.sh" 2
fi

# --- the live-fire receipts (targets, series, rules) — bounded retry -------------
log "== LIVE-FIRE RECEIPTS (retrying up to ${LIVE_WAIT}s — the first scrape interval lives here) =="

# targets: the three real pools, every target up (keys pools by SCRAPEPOOL — the
# operator pool names; live-verified: labels.job is relabeled by the operator's
# relabeling to 'monitoring/flux-system' etc., while scrapePool carries
# 'podMonitor/monitoring/flux-system/0' — prefix-matched;
# podmonitor-flagger's pool may exist and be EMPTY until phase 15b — never asserted)
check_targets() { # <tmp-file> -> prints OK/FAIL lines, rc 0 when all three pools are up
  python3 - "$1" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
targets = doc.get("data", {}).get("activeTargets", [])
pools = {}
for t in targets:
    pool = t.get("scrapePool", "<no-scrapePool>")
    pools.setdefault(pool, []).append(t.get("health", "?"))
def matching(prefix):
    return {p: hs for p, hs in pools.items() if p.startswith(prefix)}
rc = 0
for name, prefix in (
    ("flux", "podMonitor/monitoring/flux-system"),
    ("traefik", "podMonitor/monitoring/gateway-traefik"),
    ("engine", "serviceMonitor/monitoring/chudmax-engine"),
):
    pools_for = matching(prefix)
    if not pools_for:
        print(f"FAIL {name}: no target pool matching {prefix}")
        rc = 1
        continue
    for pool, hs in pools_for.items():
        up = all(h == "up" for h in hs)
        print(f"{'OK' if up else 'FAIL'} {name}: pool {pool} — {len(hs)} target(s), health {','.join(hs)}")
        rc = 1 if not up else rc
sys.exit(rc)
PY
}

check_rules() { # <tmp-file> -> prints the chudmax.* groups, rc 0 when at least one loaded
  python3 - "$1" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
groups = doc.get("data", {}).get("groups", [])
chud = [(g.get("name", "?"), len(g.get("rules", []))) for g in groups if (g.get("name") or "").startswith("chudmax.")]
if not chud:
    print("FAIL rules: no chudmax.* rule group loaded")
    sys.exit(1)
for name, n in chud:
    print(f"OK rules: group {name} — {n} rule(s) loaded")
sys.exit(0)
PY
}

series_count() { # <urlencoded-promql> -> prints the count, or nothing on API failure
  local res
  res="$(kubectl get --raw "${PROM_PROXY}/api/v1/query?query=$1" --request-timeout=20s 2>/dev/null || true)"
  [ -n "$res" ] || { printf '0'; return 0; }
  printf '%s' "$res" | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); r=d.get("data",{}).get("result",[])
    print(int(float(r[0]["value"][1])) if r else 0)
except Exception:
    print(0)' 2>/dev/null || printf '0'
}

live_attempt() { # rc 0 when targets + series + rules are all green
  local fail="" out rc
  local tjson tfile
  tjson="$(kubectl get --raw "${PROM_PROXY}/api/v1/targets?state=active" --request-timeout=20s 2>/dev/null || true)"
  if [ -z "$tjson" ]; then
    log "attempt: the targets API returned nothing (proxy path: ${PROM_PROXY})"
    return 1
  fi
  tfile="${TMP_DIR}/targets.json"
  printf '%s' "$tjson" > "$tfile"
  if out="$(check_targets "$tfile" 2>&1)"; then rc=0; else rc=1; fi
  printf '%s\n' "$out" | mask
  [ "$rc" = 0 ] || fail="${fail}targets; "

  local label q n
  for pair in \
    "gotk_resource_info (kube-state-metrics customResourceState):count%28gotk_resource_info%29" \
    "traefik_service_requests_total (the gateway layer):count%28traefik_service_requests_total%29" \
    "vllm:* (the engine's LLM exposition):count%28%7B__name__%3D~%22vllm%3A.%2B%22%7D%29" \
    "strata:* (the engine's GPU/live exposition):count%28%7B__name__%3D~%22strata%3A.%2B%22%7D%29"; do
    # the label is everything before 'count%28' (labels carry prose and ':'; the
    # query carries no raw ':'), the query is the reconstruction
    label="${pair%%count%28*}"
    q="count%28${pair#*count%28}"
    n="$(series_count "$q")"
    if [ "${n:-0}" -ge 1 ]; then
      log "OK ${label}: ${n} series ingested"
    else
      log "attempt FAIL ${label}: 0 series (expected >= 1)"
      fail="${fail}${label}; "
    fi
  done

  local rjson rfile
  rjson="$(kubectl get --raw "${PROM_PROXY}/api/v1/rules" --request-timeout=20s 2>/dev/null || true)"
  if [ -z "$rjson" ]; then
    log "attempt: the rules API returned nothing"
    fail="${fail}rules; "
  else
    rfile="${TMP_DIR}/rules.json"
    printf '%s' "$rjson" > "$rfile"
    if out="$(check_rules "$rfile" 2>&1)"; then rc=0; else rc=1; fi
    printf '%s\n' "$out" | mask
    [ "$rc" = 0 ] || fail="${fail}rules; "
  fi

  [ -z "$fail" ] || { log "live attempt not green yet (${fail})"; return 1; }
  return 0
}

live_tries=$(( LIVE_WAIT / 20 ))
live_ok=0
for attempt in $(seq 1 "$live_tries"); do
  if live_attempt; then live_ok=1; break; fi
  if [ "$attempt" -lt "$live_tries" ]; then sleep 20; fi
done
[ "$live_ok" = 1 ] || die "the live-fire receipts never went green within ${LIVE_WAIT}s — check the FAIL lines above, the operator (deploy/kube-prometheus-stack-operator in ${MONITORING_NS}), and the targets API receipts printed during the attempts" 4

# --- the receipt -----------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "PROVEN: the full-stack profile live (HelmRelease Ready, Prometheus Ready, NO alertmanager/grafana, node-exporter OFF — the :9100 collision catch), the three target families up (flux podMonitor, gateway-traefik PodMonitor, chudmax-engine ServiceMonitor with Bearer), series ingested (gotk_*, traefik_service_requests_total, vllm:*, strata:*), the chudmax.* alert groups loaded, and the Gateway boundary intact (chudmax-tickets + flux-webhook-receiver routes, chudmax-gateway Programmed)"
log "DEFERRED to phase 15b: metrictemplates.yaml (the flagger.app MetricTemplate CRD) and the kustomization-flux.yaml turn-on"
log "next: paste the receipts SANITIZED into receipts.md — codes + facts only, never raw bodies, never tokens"
