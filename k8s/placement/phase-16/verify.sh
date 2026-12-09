#!/usr/bin/env bash
# The phase-16 verify runbook: the three live-fire proofs that the
# hermes release beside chudmax is REAL and DURABLE —
#
#   1. THE REAL MODEL: a bearer completion through the hermes Service that
#      comes from the live Strata engine (the provider config readback + the
#      seeded model.context_length checked against the engine's /health
#      max_context + a non-empty completion).
#   2. THE MCP TOOL CALL: a non-interactive hermes turn whose output carries
#      the `origin revision: <ref>@sha1:<40 hex>` line that only the tickets
#      server's repo_facts tool (`mcp__chudmax_tickets__repo_facts`) returns.
#   3. THE POD-DELETE PVC SURVIVAL: the marker + the provider config + the MCP
#      registration all read back on the SAME PV from a brand-new pod.
#
# plus the boundary receipt (reviewer note): Gateway chudmax-gateway
# Programmed=True and BOTH existing HTTPRoutes Accepted/ResolvedRefs=True —
# phase 16 must not have disturbed the phase-12/13 exposure.
#
#     ./verify.sh
#
# RUNS ON THE k3s HOST. Rerunnable. Masked output (RFC1918 + bearer values
# never print). No secret value is required as env: the :8642 bearer is read
# inside the pod from its own $API_SERVER_KEY env (never in argv), and the
# MCP token never leaves the cluster.
set -euo pipefail

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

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

# The env contract (all defaults — verify needs NO secret env)
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
ENGINE_SERVICE="${ENGINE_SERVICE:-chudmax-engine-chudmax-engine}"
ENGINE_PORT="${ENGINE_PORT:-8080}"
ENGINE_MODEL="${ENGINE_MODEL:-inkling-2-mini-sq-10}"   # the /v1/models id (`.strata` is the Prometheus-side suffix only)
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
HERMES_RELEASE="${HERMES_RELEASE:-hermes}"
HERMES_PORT="${HERMES_PORT:-8642}"
GATEWAY="${GATEWAY:-chudmax-gateway}"
ROUTE_TICKETS="${ROUTE_TICKETS:-chudmax-tickets}"
ROUTE_WEBHOOK="${ROUTE_WEBHOOK:-flux-webhook-receiver}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-600}"

ENGINE_URL="http://${ENGINE_SERVICE}.${SOURCE_NS}:${ENGINE_PORT}"
HERMES_URL="http://${HERMES_RELEASE}.${SOURCE_NS}:${HERMES_PORT}"
POD_LABEL="app.kubernetes.io/instance=${HERMES_RELEASE}"

# --- 0. the no-cluster fail-fast (the CI-accepted die messages) ---------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  if [ -f /etc/rancher/k3s/k3s.yaml ]; then
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
  elif [ -f "${HOME}/.kube/config" ]; then
    :
  else
    die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  fi
fi
run kubectl get --raw=/healthz --request-timeout=10s >/dev/null \
  || die "the cluster is not reachable (kubectl get --raw=/healthz failed) — run this on the k3s host with a working kubeconfig" 2

# --- helpers -------------------------------------------------------------------
resolve_pod() {
  kubectl -n "$SOURCE_NS" get pods -l "$POD_LABEL" \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
}

wait_pod_ready() { # <pod> — bounded
  local pod="$1" waited=0 ready
  while :; do
    ready="$(kubectl -n "$SOURCE_NS" get pod "$pod" \
      -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
    [ "$ready" = "True" ] && return 0
    if [ "$waited" -ge "$WAIT_TIMEOUT" ]; then
      run kubectl -n "$SOURCE_NS" describe pod "$pod" | tail -n 25 || true
      die "pod ${pod} never became Ready within ${WAIT_TIMEOUT}s" 3
    fi
    sleep 5
    waited=$((waited + 5))
  done
}

tighten_home() { # <pod> — the local-path 0777 catch + the config-key 0600 (self-healing, receipted)
  local pod="$1" home_mode cfg_mode
  home_mode="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$pod" -- stat -c '%a' /opt/data 2>/dev/null || true)"
  if [ "$home_mode" != "700" ]; then
    run kubectl -n "$SOURCE_NS" exec "$pod" -- chmod 700 /opt/data
    log "/opt/data mode was ${home_mode:-<none>} (k3s local-path mounts empty PVCs 0777 — Hermes's unsafe_control_permissions gate) — tightened to 700"
  else
    log "/opt/data mode: 700 (held)"
  fi
  cfg_mode="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$pod" -- stat -c '%a' /opt/data/config.yaml 2>/dev/null || true)"
  if [ "$cfg_mode" != "600" ]; then
    run kubectl -n "$SOURCE_NS" exec "$pod" -- chmod 600 /opt/data/config.yaml
    log "config.yaml mode was ${cfg_mode:-<none>} (a boot's config migration can reset it) — re-tightened to 600"
  else
    log "config.yaml mode: 600 (held)"
  fi
}

log "== PHASE-16 VERIFY: hermes beside chudmax (masked — paste-safe) =="

POD="$(resolve_pod)"
[ -n "$POD" ] || die "no hermes pod found under label ${POD_LABEL} — run install.sh first" 3
wait_pod_ready "$POD"
log "pod ${POD}: Ready"
tighten_home "$POD"

# --- 1. the boundary receipt (phase 16 disturbed nothing) ---------------------
gw_prog="$(kubectl -n "$FLUX_NS" get gateway "$GATEWAY" \
  -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
[ "$gw_prog" = "True" ] \
  || die "Gateway ${FLUX_NS}/${GATEWAY}: Programmed=${gw_prog:-<none>} — the phase-12 boundary regressed (phase 16 must not touch it)" 4
log "boundary: gateway ${FLUX_NS}/${GATEWAY} Programmed=True"

for route in "${FLUX_NS}/${ROUTE_WEBHOOK}" "${SOURCE_NS}/${ROUTE_TICKETS}"; do
  ns="${route%%/*}"; name="${route#*/}"
  acc="$(kubectl -n "$ns" get httproute "$name" \
    -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
  res="$(kubectl -n "$ns" get httproute "$name" \
    -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
  if [ "$acc" != "True" ] || [ "$res" != "True" ]; then
    die "HTTPRoute ${route}: Accepted=${acc:-<none>} ResolvedRefs=${res:-<none>} — the existing route regressed" 4
  fi
  log "boundary: httproute ${route} Accepted=True ResolvedRefs=True (undisturbed)"
done

# --- 2. THE REAL MODEL (the provider receipt + the completion) -----------------
# `tail -n 1` strips the pnpm notice that can ride config-get output (live-fire)
base_url="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD" -- hermes config get model.base_url 2>/dev/null | mask | tail -n 1 || true)"
model_id="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD" -- hermes config get model.default 2>/dev/null | mask | tail -n 1 || true)"
[ "$base_url" = "${ENGINE_URL}/v1" ] \
  || die "hermes model.base_url is '${base_url}' — expected ${ENGINE_URL}/v1 (run install.sh)" 4
[ "$model_id" = "$ENGINE_MODEL" ] \
  || die "hermes model.default is '${model_id:-<none>}' — expected ${ENGINE_MODEL}; a stale stock default makes the status bar and system prompt LIE about the model (run install.sh)" 4
log "provider: model.default=${model_id} base_url=${base_url}"

health_out="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD" \
  -- sh -c "curl -fsS ${ENGINE_URL}/health" 2>&1 || true)"
health_ctx="$(printf '%s' "$health_out" | grep -oE '"max_context"[[:space:]]*:[[:space:]]*[0-9]+' \
  | grep -oE '[0-9]+$' | head -n 1 || true)"
ctx_len="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD" -- hermes config get model.context_length 2>/dev/null | mask | tail -n 1 || true)"
case "$ctx_len" in
  ''|*[!0-9]*) die "hermes model.context_length is '${ctx_len:-<none>}' — expected a token count (run install.sh; it seeds it from ENGINE_CONTEXT or the engine's /health max_context)" 4 ;;
esac
if [ -n "$health_ctx" ] && [ "$ctx_len" -gt "$health_ctx" ]; then
  log "WARNING: model.context_length=${ctx_len} is larger than the engine's max_context=${health_ctx}"
fi
log "context window: model.context_length=${ctx_len}, engine /health max_context=${health_ctx:-<not reported>}"

body='{"model":"'"${ENGINE_MODEL}"'","messages":[{"role":"user","content":"Reply with exactly the word: ready"}]}'
# $API_SERVER_KEY must expand INSIDE the pod (the value never rides argv) —
# the single quotes are the mechanism, not a bug:
# shellcheck disable=SC2016
shcmd='curl -fsS -H "Authorization: Bearer $API_SERVER_KEY" -H "Content-Type: application/json" -d @- '"${HERMES_URL}"'/v1/chat/completions'
resp="$(printf '%s' "$body" | timeout 180 kubectl -n "$SOURCE_NS" exec -i "$POD" -- sh -c "$shcmd" 2>&1)" \
  || { printf '%s\n' "$resp" | mask | tail -n 5; die "the completion through hermes:${HERMES_PORT} failed — see the output above" 4; }
printf '%s' "$resp" | grep -q '"choices"' \
  || { printf '%s\n' "$resp" | mask | tail -n 5; die "the completion response carries no choices — not an OpenAI completion" 4; }
content="$(printf '%s' "$resp" | grep -oE '"content": *"[^"]{2,}' | head -n 1 || true)"
[ -n "$content" ] \
  || { printf '%s\n' "$resp" | mask | tail -n 5; die "the completion content is empty — the engine did not answer" 4; }
resp_model="$(printf '%s' "$resp" | grep -oE '"model": *"[^"]+"' | head -n 1 || true)"
log "completion: $(printf '%s' "$content" | cut -c1-200)"
log "completion receipt: ${resp_model:-<model field absent>} (the reply is the LIVE engine's — not a canned mock turn)"

# --- 3. THE MCP TOOL CALL (a model-driven turn through the registered server) --
log "mcp tool-call proof: one-shot hermes turn asking for the repo_facts tool (budget 240s / 8 turns)"
# Hermes echoes the prompt before the turn runs, so the prompt must not contain
# what the gate looks for. The gate is the origin revision line with a full
# sha1, which only the tool's output carries; the prompt names neither.
chat_out="$(timeout 300 kubectl -n "$SOURCE_NS" exec "$POD" -- \
  hermes chat -q "Use the repo_facts tool from the chudmax-tickets MCP server now, then copy the line of its output that starts with 'origin revision' verbatim." \
  --run-budget 240 --max-turns 8 2>&1)" \
  || { printf '%s\n' "$chat_out" | mask | tail -n 10; die "the one-shot hermes turn failed (timeout/budget) — see the tail above" 4; }
origin_line="$(printf '%s\n' "$chat_out" | mask | grep -oE 'origin revision: *[^ ]+@sha1:[0-9a-f]{40}' | head -n 1 || true)"
[ -n "$origin_line" ] \
  || { printf '%s\n' "$chat_out" | mask | tail -n 20; die "the output has no 'origin revision: <ref>@sha1:<40 hex>' line — mcp__chudmax_tickets__repo_facts did not run (or its result never reached the reply)" 4; }
log "MCP tool call EXECUTED (mcp__chudmax_tickets__repo_facts): ${origin_line} — the masked tail:"
printf '%s\n' "$chat_out" | mask | tail -n 12

# --- 4. THE POD-DELETE PVC SURVIVAL --------------------------------------------
volume_before="$(kubectl -n "$SOURCE_NS" get pvc "$HERMES_RELEASE" -o jsonpath='{.spec.volumeName}')"
[ -n "$volume_before" ] || die "PVC ${HERMES_RELEASE} is not bound (no volumeName) — the home is not persistent" 3
marker="$(date -u +%Y%m%dT%H%M%SZ)"
run kubectl -n "$SOURCE_NS" exec "$POD" -- \
  sh -c "umask 077; printf 'phase16-survived ${marker}\n' > /opt/data/.chudmax-phase16-marker"
marker_read="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$POD" -- cat /opt/data/.chudmax-phase16-marker 2>/dev/null || true)"
[ "$marker_read" = "phase16-survived ${marker}" ] || die "the marker write/read failed pre-delete" 4
log "pod-delete proof: marker written (${marker}), PV ${volume_before} — deleting pod ${POD} NOW"

kubectl -n "$SOURCE_NS" delete pod "$POD" >/dev/null
waited=0
while :; do
  POD2="$(resolve_pod)"
  if [ -n "$POD2" ] && [ "$POD2" != "$POD" ]; then
    phase="$(kubectl -n "$SOURCE_NS" get pod "$POD2" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    [ "$phase" = "Running" ] && break
  fi
  if [ "$waited" -ge "$WAIT_TIMEOUT" ]; then
    die "the replacement pod never appeared/ran within ${WAIT_TIMEOUT}s" 3
  fi
  sleep 5
  waited=$((waited + 5))
done
wait_pod_ready "$POD2"
log "replacement pod ${POD2}: Ready (the old pod ${POD} is gone)"

marker2="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$POD2" -- cat /opt/data/.chudmax-phase16-marker 2>/dev/null || true)"
[ "$marker2" = "phase16-survived ${marker}" ] \
  || die "the marker did not survive the pod delete ('${marker2}') — the home was NOT on the PVC" 4
base_url2="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD2" -- hermes config get model.base_url 2>/dev/null | mask | tail -n 1 || true)"
[ "$base_url2" = "${ENGINE_URL}/v1" ] \
  || die "the provider config did not survive the pod delete ('${base_url2}')" 4
model_id2="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD2" -- hermes config get model.default 2>/dev/null | mask | tail -n 1 || true)"
[ "$model_id2" = "$ENGINE_MODEL" ] \
  || die "model.default did not survive the pod delete ('${model_id2:-<none>}' — expected ${ENGINE_MODEL})" 4
mcp2="$(timeout 90 kubectl -n "$SOURCE_NS" exec "$POD2" -- hermes mcp list 2>&1 || true)"
printf '%s\n' "$mcp2" | mask | grep -q chudmax-tickets \
  || die "the MCP registration did not survive the pod delete — mcp list lost chudmax-tickets" 4
volume_after="$(kubectl -n "$SOURCE_NS" get pvc "$HERMES_RELEASE" -o jsonpath='{.spec.volumeName}')"
[ "$volume_after" = "$volume_before" ] \
  || die "the PVC's volume changed across the delete (${volume_before} → ${volume_after})" 4
tighten_home "$POD2"

log "SURVIVAL OK: marker + provider config (model.default + model.base_url) + MCP registration on the SAME PV (${volume_before}) across pod delete ${POD} → ${POD2}"
log "VERIFY OK — all three proofs green (real model, MCP tool call, pod-delete PVC survival)"
