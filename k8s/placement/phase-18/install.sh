#!/usr/bin/env bash
# The phase-18 wiring (T-0037): the live Flux image automation.
#
#     PUSH_SSH_KEY_FILE=/path/to/deploy_key ./install.sh      # the SSH form (preferred)
#   or
#     PUSH_TOKEN=github_pat_xxx ./install.sh                  # the HTTPS-token form
#   (an already-present Secret chudmax-mcp-push-auth in flux-system wins — the
#    kit is rerunnable and never overwrites a standing credential)
#
# RUNS ON THE k3s HOST (the phase-11 operating mode). Rerunnable. Printed
# output is masked of RFC1918 addresses and Bearer values (paste-safe); the
# push credential never prints and never rides a child's argv.
#
# What it does:
#   1. preflight — kubectl + kubeconfig fail-fast (seconds, no hang), then the
#      two image controllers must be present (the phase-12 bootstrap carried
#      them; this kit never installs controllers);
#   2. the push credential — ensure Secret chudmax-mcp-push-auth in flux-system
#      (SSH: identity/identity.pub/known_hosts · HTTPS: username/password),
#      from the env or the already-present Secret (names only, never values);
#   3. applies the push GitRepository (the committed SSH URL; the HTTPS form is
#      a receipted runtime delta — the phase-12 GITREPO_URL_MODE idiom) and the
#      image-automation module (3× ImageRepository, 3× ImagePolicy, the egress
#      allow, the ImageUpdateAutomation);
#   4. waits Ready and receipts.
#
# NEVER touches chudmax-releases/chudmax-source or its read-only Secret
# chudmax-repo-auth (receipted by name/keys only). The automation's write
# surface is urmanac/chudmax-mcp review/* ONLY — NEVER main (GitHub's
# protected main is the fence; the rehearsal's main-protect-hook receipt).
#
# Exit codes: 2 = environment/secrets, 3 = gate/convergence, 4 = a receipt failed.
set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
SECRET_NAME="${SECRET_NAME:-chudmax-mcp-push-auth}"
SSH_URL="ssh://git@github.com/urmanac/chudmax-mcp.git"
PUBLIC_URL="${PUBLIC_URL:-https://github.com/urmanac/chudmax-mcp.git}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-420}"
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
IMAGE_AUTO="$KIT_DIR/../../image-automation"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/[Bb]earer \([A-Za-z0-9+/=_.~-]\{8,\}\)/Bearer <MASKED>/g'
}
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

# --- 0. tools -----------------------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host (bootstrap-k3s.sh wires the kubeconfig)" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi
[ -d "$IMAGE_AUTO" ] || die "k8s/image-automation/ not found next to the kit — run from the repo checkout" 2
TMPD="$(mktemp -d)"; chmod 700 "$TMPD"
trap 'rm -rf "$TMPD"' EXIT

# --- 1. the controllers gate ----------------------------------------------------
log "== preflight: the image automation controllers (${FLUX_NS}) =="
for c in image-reflector-controller image-automation-controller; do
  kubectl -n "$FLUX_NS" get deploy "$c" >/dev/null 2>&1 \
    || die "deploy ${c} is not in ${FLUX_NS} — the flux bootstrap carried both image controllers; if this cluster lacks them, escalate (do not ad-hoc install controllers here)" 3
  log "controller ${c}: present"
done

# --- 2. the push credential ------------------------------------------------------
# Priority: an existing Secret WINS (rerunnable; never overwritten) →
# PUSH_SSH_KEY_FILE (the zero-PAT path) → PUSH_TOKEN (the HTTPS form).
log "== the push credential: Secret ${SECRET_NAME} (${FLUX_NS}) — key names only, never values =="
secret_keys() { kubectl -n "$FLUX_NS" get secret "$SECRET_NAME" -o go-template='{{range $k, $v := .data}}{{$k}} {{end}}'; }
MODE=""
if kubectl -n "$FLUX_NS" get secret "$SECRET_NAME" >/dev/null 2>&1; then
  keys="$(secret_keys)"
  case "$keys" in
    *identity*) MODE=ssh ;;
    *username*) MODE=https ;;
    *) die "Secret ${SECRET_NAME} exists with unrecognized keys (${keys}) — expected identity(+known_hosts) or username/password" 2 ;;
  esac
  log "existing Secret ${SECRET_NAME}: keys ${keys}→ mode ${MODE} (preserved — the kit never overwrites a standing credential)"
elif [ -n "${PUSH_SSH_KEY_FILE:-}" ]; then
  MODE=ssh
  [ -f "$PUSH_SSH_KEY_FILE" ] || die "PUSH_SSH_KEY_FILE=${PUSH_SSH_KEY_FILE} is not a readable file" 2
  if [ -f "${PUSH_SSH_KEY_FILE}.pub" ]; then
    cp "${PUSH_SSH_KEY_FILE}.pub" "$TMPD/identity.pub"
  else
    command -v ssh-keygen >/dev/null 2>&1 || die "ssh-keygen not found — provide the deploy key's .pub beside PUSH_SSH_KEY_FILE" 2
    ssh-keygen -y -f "$PUSH_SSH_KEY_FILE" > "$TMPD/identity.pub"
  fi
  if [ -n "${PUSH_KNOWN_HOSTS_FILE:-}" ]; then
    [ -f "$PUSH_KNOWN_HOSTS_FILE" ] || die "PUSH_KNOWN_HOSTS_FILE is not a readable file" 2
    cp "$PUSH_KNOWN_HOSTS_FILE" "$TMPD/known_hosts"
  else
    command -v ssh-keyscan >/dev/null 2>&1 || die "ssh-keyscan not found — provide PUSH_KNOWN_HOSTS_FILE (the pinned github.com host keys)" 2
    ssh-keyscan -t rsa,ecdsa,ed25519 github.com > "$TMPD/known_hosts" 2>/dev/null || true
    [ -s "$TMPD/known_hosts" ] || die "ssh-keyscan produced no github.com host keys — :22 reachability required (or provide PUSH_KNOWN_HOSTS_FILE)" 3
  fi
  chmod 600 "$TMPD/identity.pub" "$TMPD/known_hosts"
  if ! kubectl create secret generic "$SECRET_NAME" -n "$FLUX_NS" \
        --from-file=identity="$PUSH_SSH_KEY_FILE" \
        --from-file=identity.pub="$TMPD/identity.pub" \
        --from-file=known_hosts="$TMPD/known_hosts" \
        --dry-run=client -o yaml 2>/dev/null | kubectl apply -f - 2>&1 | mask; then
    die "creating Secret ${SECRET_NAME} (ssh form) failed" 2
  fi
  log "Secret ${SECRET_NAME}: wired from PUSH_SSH_KEY_FILE (keys identity, identity.pub, known_hosts — values never printed)"
elif [ -n "${PUSH_TOKEN:-}" ]; then
  MODE=https
  PUSH_USER="${PUSH_USER:-chudmax-flux-bot}"
  user_b64="$(printf '%s' "$PUSH_USER" | base64 | tr -d '\n')"
  pass_b64="$(printf '%s' "$PUSH_TOKEN" | base64 | tr -d '\n')"
  cat > "$TMPD/push-secret.yaml" <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: ${SECRET_NAME}
  namespace: ${FLUX_NS}
type: Opaque
data:
  username: ${user_b64}
  password: ${pass_b64}
EOF
  chmod 600 "$TMPD/push-secret.yaml"
  kubectl apply -f "$TMPD/push-secret.yaml" >/dev/null 2>&1 || die "creating Secret ${SECRET_NAME} (https form) failed" 2
  rm -f "$TMPD/push-secret.yaml"
  log "Secret ${SECRET_NAME}: wired from PUSH_TOKEN (keys username, password — values never printed)"
else
  die "the image-automation push credential is required — set PUSH_SSH_KEY_FILE (a write-enabled deploy key on urmanac/chudmax-mcp) or PUSH_TOKEN (an HTTPS fine-grained PAT scoped to that repo), or pre-create Secret ${SECRET_NAME} in ${FLUX_NS}; the write surface is review/* ONLY — NEVER main" 2
fi

# --- 3. the push GitRepository (the URL follows the credential's form) -----------
log "== the push GitRepository chudmax-mcp-push (mode ${MODE}) =="
if [ "$MODE" = ssh ]; then
  run kubectl apply -n "$FLUX_NS" -f "$IMAGE_AUTO/gitrepository-push.yaml" || die "applying gitrepository-push.yaml failed" 2
  log "the automation reconciles urmanac/chudmax-mcp over SSH (the write-enabled deploy key + the pinned github.com host keys)"
else
  sed 's|ssh://git@github.com/urmanac/chudmax-mcp.git|https://github.com/urmanac/chudmax-mcp.git|' \
    "$IMAGE_AUTO/gitrepository-push.yaml" > "$TMPD/gitrepository-push-https.yaml"
  run kubectl apply -n "$FLUX_NS" -f "$TMPD/gitrepository-push-https.yaml" || die "applying the https-form gitrepository-push failed" 2
  log "RUNTIME DELTA (receipted): the GitRepository applied with the HTTPS form (PUSH_TOKEN mode) — the committed manifest keeps the SSH form"
fi

# --- 4. the image-automation module ----------------------------------------------
log "== apply the image-automation module (the phase-8 objects, the phase-18 wiring) =="
for f in imagerepository imagepolicy imageupdateautomation networkpolicy-allow-image-controllers-egress; do
  run kubectl apply -n "$FLUX_NS" -f "$IMAGE_AUTO/$f.yaml" || die "applying $f.yaml failed" 2
done
run kubectl -n "$FLUX_NS" get imagerepository,imagepolicy,imageupdateautomation

# --- 5. the Ready waits ------------------------------------------------------------
log "== waiting Ready (timeout ${WAIT_TIMEOUT}s — the first 5m scan tick lives here) =="
for obj in gitrepository/chudmax-mcp-push \
           imagerepository/chudmax-fetcher imagerepository/chudmax-tickets-mcp imagerepository/chudmax-web \
           imagepolicy/chudmax-fetcher imagepolicy/chudmax-tickets-mcp imagepolicy/chudmax-web \
           imageupdateautomation/chudmax-image-updates; do
  run kubectl -n "$FLUX_NS" wait --for=condition=ready --timeout="${WAIT_TIMEOUT}s" "$obj" \
    || die "${obj} did not go Ready within ${WAIT_TIMEOUT}s" 3
done

# --- 6. the receipts (names only — verify.sh owns the live proofs) -----------------
log "== RECEIPT (masked — paste-safe) =="
log "WIRED: 3× ImageRepository (ghcr.io/urmanac/chudmax/{fetcher,tickets-mcp,web}, anonymous scans) + 3× ImagePolicy (semver '>=0.1.0 <1.0.0', prereleases excluded) + ImageUpdateAutomation chudmax-image-updates (Setters over values-image-policy.yaml, push branch review/image-updates — NEVER main) + the additive egress allow for the two controllers"
log "CREDENTIAL: Secret ${SECRET_NAME} (${FLUX_NS}, mode ${MODE}) — the push surface is urmanac/chudmax-mcp review/* only; protected main is the fence"
run_at="$(kubectl -n "$FLUX_NS" get imageupdateautomation chudmax-image-updates -o jsonpath='{.status.lastAutomationRunTime}' 2>/dev/null || true)"
last_push="$(kubectl -n "$FLUX_NS" get imageupdateautomation chudmax-image-updates -o jsonpath='{.status.lastPushCommit}' 2>/dev/null || true)"
log "automation status: lastAutomationRunTime=${run_at:-<none yet>} lastPushCommit=${last_push:-<none yet — the first changed tag produces the review commit>}"
if kubectl -n "$SOURCE_NS" get secret chudmax-repo-auth >/dev/null 2>&1; then
  log "UNTOUCHED (receipt): Secret chudmax-repo-auth (${SOURCE_NS}) present, keys: $(kubectl -n "$SOURCE_NS" get secret chudmax-repo-auth -o go-template='{{range $k, $v := .data}}{{$k}} {{end}}')— the read-only data path"
else
  log "UNTOUCHED (receipt): Secret chudmax-repo-auth ABSENT in ${SOURCE_NS} (the data path's credential — flag to the coordinator if this cluster should carry it)"
fi
log "next: push a new semver tag to any house image (or wait for the 5m scan tick), then EXPECT the review/image-updates commit — ./verify.sh proves the chain"
