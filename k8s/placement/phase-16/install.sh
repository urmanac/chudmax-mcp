#!/usr/bin/env bash
# The phase-16 install runbook: Hermes Agent beside chudmax — release
# `hermes` in chudmax-releases, HERMES_HOME persistent on the k3s default
# StorageClass (local-path), the API server (:8642) cluster-internal behind a
# bearer Secret, the provider pointed at the LIVE engine Service, and the
# tickets MCP server registered.
#
#     ./install.sh
#
# RUNS ON THE k3s HOST (the phase-11..15a operating mode). Rerunnable — the
# install is an upgrade with --reset-then-reuse-values (the phase-14 lesson),
# the seed overwrites the same keys, the annotate is --overwrite, and the
# waits short-circuit when everything is already converged. Printed output is
# masked: RFC1918 addresses and ANY `Bearer <value>` never print (paste-safe
# by construction); the STRATA key and the generated API-server key NEVER
# print and never appear in argv (they travel through kubectl exec -i stdin).
#
# The wiring (verified facts this kit stands on — do not re-speculate):
#   1. THE CHART: oci://ghcr.io/urmanac/hermes-agent:0.1.0 — our phase-9 MVP
#      chart, receipted end-to-end by the phase-9 kind rehearsal. The chart
#      decision (stay; the community chart jyje/hermes-agent-helm 1.29.2 is
#      DECLINED for phase 16 — no keep-PVC annotation by default, huge values
#      surface — is receipted in the kit README + the spec).
#   2. THE IMAGE: ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5 — the
#      flux-mirrored copy (the tag carries the `v`; anonymous pulls verified).
#   3. THE ENGINE: Service chudmax-engine-chudmax-engine:8080 — the live
#      Strata GPU model, OpenAI-compatible /v1 with `Authorization: Bearer
#      <STRATA_API_KEY>` (api_key=true). /health is unauthenticated;
#      /v1/models REQUIRES the bearer and advertises the id
#      `inkling-2-mini-sq-10` (lowercase, NO `.strata` suffix — that suffix
#      is the Prometheus-side job shape only). /health reports the engine's
#      max_context; the seed writes it as model.context_length (step 5b)
#      unless ENGINE_CONTEXT overrides it. Earlier versions of this kit seeded
#      a fixed 65536 (ollama_num_ctx + auxiliary.compression.context_length),
#      which capped Hermes below the engine's real window; the seed now
#      removes those two keys if it finds them.
#   4. THE MCP: Service chudmax-mcp-chudmax-mcp:8080/mcp — bearer token from
#      Secret chudmax-mcp-auth (key `token`). The pod reads the token via the
#      CHUDMAX_TICKETS_TOKEN env (extraEnv valueFrom → that Secret) and
#      config.yaml stores ONLY the ${ENV} ref — `Authorization: Bearer
#      ${CHUDMAX_TICKETS_TOKEN}` (the upstream header-template shape) — so
#      the MCP token NEVER lands on the PVC. Fallback if the live v0.23.5
#      does not resolve the ref at connect time (mcp test 401s): re-seed with
#      the literal token (the same stdin seed; chmod 600 after) — README.
#   5. THE BOOT RACE: a gateway without a provider config can refuse to boot
#      (the phase-9 rehearsal's finding) — install.sh waits only for the pod
#      Running + the stage2-seeded config.yaml, seeds IMMEDIATELY, then
#      restarts for the one deterministic converged boot.
#   6. THE SEED MECHANICS (live-fire 2026-12-02): the image ships
#      `ruamel.yaml`, NOT PyYAML (`import yaml` → ModuleNotFoundError), and
#      plain `python3` execs run as ROOT — root-written config.yaml is
#      unreadable to the supervised UID 10000. The seed therefore execs
#      `/command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 -`. The
#      active model reads/writes `model.default` (NOT `model.model`; the
#      stock default is anthropic/claude-opus-4.6 — left alone, the TUI
#      status bar and system prompt LIE about which model is talking). And
#      k3s local-path mounts EMPTY PVCs as mode 0777, tripping Hermes's
#      security gate (`unsafe_control_permissions`) — the seed tightens
#      HERMES_HOME to 0700 beside config.yaml's 0600.
set -euo pipefail

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# The mask rules (the phase-13/14/15a idiom): the RFC1918 catch-alls + the
# bearer rule. `sed -f` reads the rules from the temp file — the script and
# its input must not share stdin.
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

# The env contract (defaults = the live cluster's receipted names)
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
ENGINE_SERVICE="${ENGINE_SERVICE:-chudmax-engine-chudmax-engine}"
ENGINE_PORT="${ENGINE_PORT:-8080}"
ENGINE_MODEL="${ENGINE_MODEL:-inkling-2-mini-sq-10}"   # the /v1/models id (`.strata` is the Prometheus-side suffix only)
ENGINE_CONTEXT="${ENGINE_CONTEXT:-}"   # model.context_length in tokens; empty = the engine's /health max_context
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
MCP_PORT="${MCP_PORT:-8080}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
HERMES_RELEASE="${HERMES_RELEASE:-hermes}"
HERMES_CHART="${HERMES_CHART:-oci://ghcr.io/urmanac/hermes-agent}"
HERMES_CHART_VERSION="${HERMES_CHART_VERSION:-0.1.0}"
HERMES_IMAGE_REPO="${HERMES_IMAGE_REPO:-ghcr.io/urmanac/nousresearch/hermes-agent}"
HERMES_IMAGE_TAG="${HERMES_IMAGE_TAG:-v0.23.5}"
HERMES_API_SECRET="${HERMES_API_SECRET:-hermes-api-key}"
HERMES_PORT="${HERMES_PORT:-8642}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-600}"
STRATA_API_KEY="${STRATA_API_KEY:-}"   # the engine's API key — NEVER printed, NEVER in argv

ENGINE_URL="http://${ENGINE_SERVICE}.${SOURCE_NS}:${ENGINE_PORT}"
MCP_URL="http://${MCP_SERVICE_NAME}.${SOURCE_NS}:${MCP_PORT}/mcp"
POD_LABEL="app.kubernetes.io/instance=${HERMES_RELEASE}"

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
command -v helm >/dev/null 2>&1 || die "helm not found — run this on the k3s host (phase-11 ships it)" 2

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

resolve_pod() { # echo the single pod name (Recreate → one), or nothing
  kubectl -n "$SOURCE_NS" get pods -l "$POD_LABEL" \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
}

secret_token() { # <ns> <secret> <key> — read WITHOUT printing (stdout capture only)
  kubectl -n "$1" get secret "$2" -o "jsonpath={.data.$3}" 2>/dev/null | base64 -d 2>/dev/null || true
}

log "== PHASE-16 INSTALL: hermes beside chudmax (masked — paste-safe) =="

# --- 1. the STRATA key: env, else the phase-15a metrics Secret (same engine key)
if [ -z "$STRATA_API_KEY" ]; then
  STRATA_API_KEY="$(secret_token monitoring chudmax-engine-metrics-auth token)"
  [ -n "$STRATA_API_KEY" ] && log "STRATA_API_KEY: sourced from Secret chudmax-engine-metrics-auth (monitoring) — value never printed"
fi
[ -n "$STRATA_API_KEY" ] \
  || die "STRATA_API_KEY is required — set it (env) or let Secret chudmax-engine-metrics-auth (monitoring, key token) carry it; the value is never printed" 2

# --- 2. the preflights (the live objects this kit dials) -----------------------
run kubectl -n "$SOURCE_NS" get service "$ENGINE_SERVICE" >/dev/null \
  || die "Service ${ENGINE_SERVICE} not found in ${SOURCE_NS} — is the engine release live?" 3
run kubectl -n "$SOURCE_NS" get service "$MCP_SERVICE_NAME" >/dev/null \
  || die "Service ${MCP_SERVICE_NAME} not found in ${SOURCE_NS} — is the mcp release live?" 3
run kubectl -n "$SOURCE_NS" get endpoints "$MCP_SERVICE_NAME" -o jsonpath='{.subsets[0].addresses[0].ip}' | grep -q . \
  || die "Service ${MCP_SERVICE_NAME} has no endpoints — the tickets server is not serving" 3
run kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null \
  || die "Secret ${MCP_AUTH_SECRET} not found in ${SOURCE_NS} — the MCP token source is missing" 3
default_sc="$(kubectl get sc -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{end}')"
[ -n "$default_sc" ] || die "no default StorageClass — the PVC would never bind (k3s ships local-path)" 3
log "preflight: engine Service ${ENGINE_SERVICE}:${ENGINE_PORT}, tickets ${MCP_SERVICE_NAME}:${MCP_PORT}/mcp, Secret ${MCP_AUTH_SECRET}, default StorageClass ${default_sc}"

# --- 3. the bearer-key Secret for the :8642 API server (generate when absent) --
if ! kubectl -n "$SOURCE_NS" get secret "$HERMES_API_SECRET" >/dev/null 2>&1; then
  api_key="$(openssl rand -hex 32 2>/dev/null || head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  keyfile="${HOME}/chudmax-phase16-hermes-api-key.txt"
  (umask 077 && printf '%s\n' "$api_key" > "$keyfile")
  printf '%s' "$api_key" | kubectl -n "$SOURCE_NS" create secret generic "$HERMES_API_SECRET" \
    --from-file=API_SERVER_KEY=/dev/stdin >/dev/null
  # defensive masking: if any later output ever echoed it, it prints <MASKED>
  esc_key="$(printf '%s' "$api_key" | sed 's/[&|]/\\&/g')"
  printf 's/%s/<MASKED>/g\n' "$esc_key" >> "$MASK_FILE"
  log "generated the API-server key → Secret ${HERMES_API_SECRET} (a 0600 copy is at ${keyfile}; the value never prints)"
else
  log "Secret ${HERMES_API_SECRET}: already present (reused)"
fi

# --- 4. the release (no --wait: the gateway may refuse pre-provider; step 7
#        converges) — the EXACT --set contract the CI render receipt mirrors.
log "helm upgrade --install ${HERMES_RELEASE} ${HERMES_CHART}:${HERMES_CHART_VERSION} → ${SOURCE_NS}"
run helm upgrade --install "$HERMES_RELEASE" "$HERMES_CHART" \
  --version "$HERMES_CHART_VERSION" \
  --namespace "$SOURCE_NS" \
  --set "fullnameOverride=${HERMES_RELEASE}" \
  --set "image.repository=${HERMES_IMAGE_REPO}" \
  --set "image.tag=${HERMES_IMAGE_TAG}" \
  --set "apiServer.existingSecret=${HERMES_API_SECRET}" \
  --set extraEnv[0].name=CHUDMAX_TICKETS_TOKEN \
  --set "extraEnv[0].valueFrom.secretKeyRef.name=${MCP_AUTH_SECRET}" \
  --set extraEnv[0].valueFrom.secretKeyRef.key=token \
  --reset-then-reuse-values \
  || die "helm upgrade --install failed — see the output above" 3

# --- 5. the pod up + the stage2 seed landed ------------------------------------
waited=0
while :; do
  phase="$(kubectl -n "$SOURCE_NS" get pods -l "$POD_LABEL" \
    -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)"
  [ "$phase" = "Running" ] && break
  if [ "$waited" -ge 300 ]; then
    run kubectl -n "$SOURCE_NS" describe pod -l "$POD_LABEL" | tail -n 25 || true
    die "the hermes pod never reached Running within 300s — see the events above" 3
  fi
  sleep 5
  waited=$((waited + 5))
done
POD="$(resolve_pod)"
[ -n "$POD" ] || die "no hermes pod found under label ${POD_LABEL}" 3
log "pod ${POD}: Running"

waited=0
until kubectl -n "$SOURCE_NS" exec "$POD" -- test -f /opt/data/config.yaml >/dev/null 2>&1; do
  if [ "$waited" -ge 120 ]; then
    die "config.yaml never appeared (the stage2 first-boot seed) — inspect the pod logs" 3
  fi
  sleep 5
  waited=$((waited + 5))
done
log "stage2 seed landed (config.yaml exists)"

# --- 5b. the context window: ENGINE_CONTEXT, else the engine's /health max_context
#         (/health is unauthenticated; read from inside the pod, like /v1/models)
health_out="$(timeout 60 kubectl -n "$SOURCE_NS" exec "$POD" \
  -- sh -c "curl -fsS ${ENGINE_URL}/health" 2>&1 || true)"
health_ctx="$(printf '%s' "$health_out" | grep -oE '"max_context"[[:space:]]*:[[:space:]]*[0-9]+' \
  | grep -oE '[0-9]+$' | head -n 1 || true)"
if [ -n "$ENGINE_CONTEXT" ]; then
  ctx_source="ENGINE_CONTEXT"
else
  ENGINE_CONTEXT="$health_ctx"
  ctx_source="engine /health max_context"
fi
case "$ENGINE_CONTEXT" in
  ''|*[!0-9]*) die "no context window: set ENGINE_CONTEXT=<tokens>, or let the engine's /health report max_context (it reported: ${health_ctx:-nothing})" 3 ;;
esac
if [ -n "$health_ctx" ] && [ "$ENGINE_CONTEXT" -gt "$health_ctx" ]; then
  log "WARNING: ENGINE_CONTEXT=${ENGINE_CONTEXT} is larger than the engine's max_context=${health_ctx}"
fi
log "context window: ${ENGINE_CONTEXT} tokens (${ctx_source})"

# --- 6. the seed: one stdin script (the key NEVER rides argv — the reviewer
#        note: kubectl exec -i via stdin, umask 077 — no kubectl cp) ---------
SEED_PY="$(cat <<PY
import os
from ruamel.yaml import YAML
home = os.environ.get("HERMES_HOME", "/opt/data")
p = os.path.join(home, "config.yaml")
yml = YAML()
yml.preserve_quotes = True
with open(p) as f:
    cfg = yml.load(f) or {}
stale = cfg.setdefault("model", {}).pop("model", None)
if stale is not None:
    print("removed stale model.model:", stale)
cfg["model"]["provider"] = "custom"
cfg["model"]["default"] = "${ENGINE_MODEL}"
cfg["model"]["base_url"] = "${ENGINE_URL}/v1"
cfg["model"]["api_key"] = "${STRATA_API_KEY}"
cfg["model"]["context_length"] = ${ENGINE_CONTEXT}
for k in ("ollama_num_ctx",):
    if cfg["model"].pop(k, None) is not None:
        print("removed stale model.%s" % k)
comp = (cfg.get("auxiliary") or {}).get("compression") or {}
if comp.pop("context_length", None) is not None:
    print("removed stale auxiliary.compression.context_length")
cfg.setdefault("mcp_servers", {})["chudmax-tickets"] = {
    "url": "${MCP_URL}",
    "headers": {"Authorization": "Bearer \${CHUDMAX_TICKETS_TOKEN}"},
}
with open(p, "w") as f:
    yml.dump(cfg, f)
os.chmod(p, 0o600)
os.chmod(home, 0o700)
print("seeded:", p)
PY
)"
# defensive masking for the seed round-trip (a traceback would echo the source)
esc_strata="$(printf '%s' "$STRATA_API_KEY" | sed 's/[&|]/\\&/g')"
printf 's/%s/<MASKED>/g\n' "$esc_strata" >> "$MASK_FILE"

seeded=""
for _ in 1 2 3; do
  if printf '%s' "$SEED_PY" | timeout 60 kubectl -n "$SOURCE_NS" exec -i "$POD" -- \
    /command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 - 2>&1 | mask | grep -q seeded; then
    seeded="ok"
    break
  fi
  sleep 5
done
[ -n "$seeded" ] || die "the config seed failed after retries (ruamel.yaml / the venv python missing in the pod?) — see the output above" 3
log "seeded: model.default=${ENGINE_MODEL} @ ${ENGINE_URL}/v1, mcp_servers.chudmax-tickets=${MCP_URL} (token via \${CHUDMAX_TICKETS_TOKEN}), model.context_length=${ENGINE_CONTEXT}, HERMES_HOME 0700 + config.yaml 0600 (s6-setuidgid hermes — hermes-owned, not root)"

# --- 7. the model-id confirmation (the engine's bearer-gated /v1/models —
#        through stdin, not argv) ---------------------------------------------
MODELS_SH="curl -fsS -H 'Authorization: Bearer ${STRATA_API_KEY}' ${ENGINE_URL}/v1/models"
models_out="$(printf '%s' "$MODELS_SH" | timeout 60 kubectl -n "$SOURCE_NS" exec -i "$POD" -- sh 2>&1 || true)"
if printf '%s' "$models_out" | mask | grep -q "$ENGINE_MODEL"; then
  log "engine /v1/models lists ${ENGINE_MODEL} (confirmed)"
else
  log "engine /v1/models did not list ${ENGINE_MODEL} — the live list (masked):"
  printf '%s\n' "$models_out" | mask | tail -n 10
  die "ENGINE_MODEL does not match the engine's /v1/models — set ENGINE_MODEL=<a listed id> and re-run" 3
fi

# --- 8. the MCP registration gate (the pod's env carries the token) -----------
mcp_list="$(timeout 90 kubectl -n "$SOURCE_NS" exec "$POD" -- hermes mcp list 2>&1 || true)"
printf '%s\n' "$mcp_list" | mask | grep -q chudmax-tickets \
  || { printf '%s\n' "$mcp_list" | mask; die "mcp list does not show chudmax-tickets — the seed write failed" 3; }
log "mcp list: chudmax-tickets registered"
if timeout 90 kubectl -n "$SOURCE_NS" exec "$POD" -- hermes mcp test chudmax-tickets >/tmp/p16-mcp-test.out 2>&1; then
  log "mcp test chudmax-tickets: connected (the \${ENV} header resolved)"
else
  printf '%s\n' "$(cat /tmp/p16-mcp-test.out)" | mask
  die "mcp test chudmax-tickets failed — if it is a 401, the live v0.23.5 did not resolve the \${ENV} header ref: re-seed with the LITERAL token (replace the Authorization value in the seed, keep chmod 600) and re-run (README: the fallback)" 3
fi

# --- 9. the converged boot (the one deterministic restart) --------------------
kubectl -n "$SOURCE_NS" annotate pvc "$HERMES_RELEASE" \
  helm.sh/resource-policy=keep --overwrite >/dev/null
log "PVC ${HERMES_RELEASE}: annotated helm.sh/resource-policy=keep (uninstall cannot eat the home)"
kubectl -n "$SOURCE_NS" rollout restart deployment "$HERMES_RELEASE" >/dev/null
wait_condition "$SOURCE_NS" deployment "$HERMES_RELEASE" Available
run kubectl -n "$SOURCE_NS" rollout status deployment "$HERMES_RELEASE" --timeout="${WAIT_TIMEOUT}s"

# --- 10. the receipts ----------------------------------------------------------
pod2="$(resolve_pod)"
home_mode="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$pod2" -- stat -c '%a' /opt/data 2>/dev/null || true)"
[ "$home_mode" = "700" ] || { timeout 30 kubectl -n "$SOURCE_NS" exec "$pod2" -- chmod 700 /opt/data || true; }
mode="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$pod2" -- stat -c '%a' /opt/data/config.yaml 2>/dev/null || true)"
[ "$mode" = "600" ] || { timeout 30 kubectl -n "$SOURCE_NS" exec "$pod2" -- chmod 600 /opt/data/config.yaml || true; }
base_url="$(timeout 30 kubectl -n "$SOURCE_NS" exec "$pod2" -- hermes config get model.base_url 2>/dev/null | mask || true)"
log "receipt: deployment/${HERMES_RELEASE} + service/${HERMES_RELEASE}:${HERMES_PORT} + pvc/${HERMES_RELEASE} (${default_sc}) — pod ${pod2}"
log "receipt: hermes config model.base_url = ${base_url:-<read failed>}"
log "INSTALL OK → now run ./verify.sh (the three live-fire proofs)"
