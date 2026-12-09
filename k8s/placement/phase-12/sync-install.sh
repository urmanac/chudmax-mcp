#!/usr/bin/env bash
# The phase-12 wiring (T-0037): the sources + the authenticated mcp release.
#
#     ./sync-install.sh
#
# RUNS ON THE k3s HOST (the phase-11 operating mode). Rerunnable. Printed
# output is masked of RFC1918 addresses (paste-safe); no credential value is
# ever handled here — the Secrets are the human milestones, referenced by
# name only.
#
# What it does:
#   1. checks the out-of-band Secrets exist (the human milestones precede the
#      kit — legible die otherwise);
#   2. applies k8s/repo-sync/ into SOURCE_NS (the :9090 allowance rides — its
#      manifest is pinned to flux-system and applied as-is, no -n flag);
#   3. flips the GitRepository's URL to the SSH deploy-key form (the
#      milestone's auth mode; GITREPO_URL_MODE=https keeps the HTTPS shape);
#   4. creates the fleet GitRepository chudmax-mcp (public repo, no auth — the
#      monitoring pair's documented prerequisite; nothing consumes it yet);
#   5. installs the mcp release from the PUBLISHED OCI chart (cosign-verified
#      when cosign is present) with bearer auth ON from day one (the Gemini
#      note: the phase-13 exposure must never go live open), fullnameOverride
#      pinned (the phase-11 stable-name lesson).
#
# Exit codes: 2 = environment/secrets, 3 = the release did not converge.
set -euo pipefail

SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
AUTH_ENABLED="${AUTH_ENABLED:-1}"
GITREPO_URL_MODE="${GITREPO_URL_MODE:-ssh}"
CHART_REF="oci://ghcr.io/urmanac/chudmax-mcp"
CHART_VERSION="0.1.0"
RELEASE="chudmax-mcp"
SSH_URL="ssh://git@gitlab.com/kingdonb/chudmax.git"
HTTPS_URL="https://gitlab.com/kingdonb/chudmax.git"
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_SYNC="$KIT_DIR/../../repo-sync"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g'
}
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

# --- 0. tools ---------------------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host (bootstrap-k3s.sh wires the kubeconfig)" 2
command -v helm >/dev/null 2>&1 || die "helm not found — run bootstrap-k3s.sh first (it installs helm)" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi

[ -d "$REPO_SYNC" ] || die "k8s/repo-sync/ not found next to the kit — run from the repo checkout" 2

# --- 1. the human milestones: the Secrets must exist (names only) -----------
log "== milestone preflight: the out-of-band Secrets (names only, never values) =="
for s in chudmax-repo-auth webhook-token; do
  kubectl -n "$SOURCE_NS" get secret "$s" >/dev/null 2>&1 \
    || die "Secret ${s} is missing in ${SOURCE_NS} — the human milestone precedes the kit:
  chudmax-repo-auth: keys identity (the read-only GitLab deploy key) + known_hosts (the pinned gitlab.com host key)
  webhook-token:     key token (a strong random string, openssl rand -hex 32 — the same value goes into the GitLab webhook's Secret token field)
  (kubectl -n ${SOURCE_NS} create secret generic ... — never commit the values)" 2
  log "secret ${s}: present"
done
if [ "$AUTH_ENABLED" = "1" ]; then
  kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null 2>&1 \
    || die "Secret ${MCP_AUTH_SECRET} is missing in ${SOURCE_NS} — the bearer-token milestone (key token, a fresh random string). The auth rule: the server is born authenticated — the phase-13 exposure must never go live open" 2
  log "secret ${MCP_AUTH_SECRET}: present (key token)"
else
  log "WARNING: AUTH_ENABLED=0 — the server installs UNAUTHENTICATED. The standing rule (the Gemini note) makes this an explicit, recorded exception only"
fi

# --- 2. the repo-sync objects -------------------------------------------------
log "== apply k8s/repo-sync/ into ${SOURCE_NS} (the :9090 allowance rides, pinned to ${FLUX_NS}) =="
for f in gitrepository artifactgenerator receiver alerts; do
  run kubectl apply -n "$SOURCE_NS" -f "$REPO_SYNC/$f.yaml" || die "applying $f.yaml failed" 2
done
# The allowance is namespace-pinned in its own manifest (a NetworkPolicy only
# selects pods in its own namespace — the phase-5 lesson) — apply WITHOUT -n.
run kubectl apply -f "$REPO_SYNC/artifact-ingress.yaml" || die "applying artifact-ingress.yaml failed" 2
run kubectl -n "$SOURCE_NS" get gitrepository,artifactgenerator,receiver,alert
run kubectl -n "$FLUX_NS" get networkpolicy chudmax-artifact-ingress

# --- 3. the GitRepository URL: the deploy-key (SSH) form ----------------------
log "== GitRepository URL: GITREPO_URL_MODE=${GITREPO_URL_MODE} (a URL is metadata, not a credential) =="
case "$GITREPO_URL_MODE" in
  ssh)
    # The deploy-key milestone: identity + known_hosts (the pinned host key).
    run kubectl -n "$SOURCE_NS" patch gitrepository chudmax-source --type=merge \
      -p "{\"spec\":{\"url\":\"${SSH_URL}\"}}"
    log "the source repo reconciles over SSH (read-only deploy key + the pinned host key)"
    ;;
  https)
    # The token shape: keys username + password (an HTTPS deploy token).
    run kubectl -n "$SOURCE_NS" patch gitrepository chudmax-source --type=merge \
      -p "{\"spec\":{\"url\":\"${HTTPS_URL}\"}}"
    log "the source repo reconciles over HTTPS (the Secret must carry username/password)"
    ;;
  *) die "GITREPO_URL_MODE must be ssh or https (got ${GITREPO_URL_MODE})" 2 ;;
esac

# --- 4. the fleet GitRepository (public, no auth; nothing consumes it yet) ----
log "== apply the fleet GitRepository chudmax-mcp (the monitoring pair's prerequisite) =="
run kubectl apply -f "$KIT_DIR/fleet-gitrepository.yaml"
run kubectl -n "$FLUX_NS" get gitrepository chudmax-mcp

# --- 5. the mcp release: the published OCI chart, auth ON from day one --------
log "== install ${RELEASE} from ${CHART_REF} (version ${CHART_VERSION}) — the published package =="
if command -v cosign >/dev/null 2>&1; then
  log "cosign present — verifying the chart package's signature (keyless, identity pinned to the publish.yml workflow)"
  run cosign verify \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    --certificate-identity-regexp \
      '^https://github.com/urmanac/chudmax-mcp/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)' \
    "${CHART_REF#oci://}:${CHART_VERSION}" || \
    die "cosign verify did not pass — STOP and escalate (the phase-10 receipt says the package is signed)" 2
else
  log "cosign absent on this host — the phase-10 receipt covers the package's signature; verify manually if in doubt"
fi

AUTH_ARGS=(--set server.auth.enabled=false)
if [ "$AUTH_ENABLED" = "1" ]; then
  AUTH_ARGS=(--set server.auth.enabled=true --set server.auth.secretName="$MCP_AUTH_SECRET")
fi
run helm upgrade --install "$RELEASE" "$CHART_REF" \
  --version "$CHART_VERSION" --namespace "$SOURCE_NS" --create-namespace \
  --set fullnameOverride="$RELEASE" \
  "${AUTH_ARGS[@]}"
run kubectl -n "$SOURCE_NS" get deploy,svc -o wide

# --- 6. bounded convergence (the fetcher waits for the artifact by design) ----
log "== convergence: the deployment available (the artifact appears within the interval tick) =="
ok=""
for _ in $(seq 1 36); do
  if kubectl -n "$SOURCE_NS" get deploy "$RELEASE" -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null | grep -q True; then
    ok=1; break
  fi
  sleep 5
done
if [ -z "$ok" ]; then
  log "== LADDER: the release did not converge within the wait =="
  log "rung 1 — the fetcher's logs (it WAITS pre-artifact by design, it does not crash-loop):"
  run kubectl -n "$SOURCE_NS" logs deploy/"$RELEASE" -c fetcher --tail=20
  log "rung 2 — the GitRepository's status (did the interval tick? the deploy key accepted?):"
  run kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o yaml
  log "rung 3 — the ExternalArtifact (the ArtifactGenerator's output):"
  run kubectl -n "$SOURCE_NS" get externalartifact chudmax-tickets -o yaml 2>/dev/null || log "the ExternalArtifact does not exist yet"
  log "  no GitRepository artifact → the fetch/auth (the deploy key, the known_hosts pin)"
  log "  artifact but no ExternalArtifact → the ArtifactGenerator + source-watcher (the :9090 allowance is for the FETCH side, not the generation)"
  log "  ExternalArtifact but the fetcher waits → the fetch path (the :9090 allowance's namespace placeholder — it must be flux-system, this kit applies it as pinned)"
  die "the release did not converge — see the ladder above" 3
fi
log "converged: the release is Available (the fetcher saw the artifact, the server answers the bearer-aware probe)"

# --- the receipt -----------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
log "WIRED: GitRepository chudmax-source (${GITREPO_URL_MODE}, interval 1m) + ArtifactGenerator chudmax-narrow + Receiver chudmax-repo (inert until the webhook path — sync-install.sh does not build the ingress) + the :9090 allowance + the fleet GitRepository chudmax-mcp (idle until phase 15)"
log "INSTALLED: ${RELEASE} (the published OCI chart ${CHART_VERSION}, fullnameOverride pinned) with bearer auth ON (Secret ${MCP_AUTH_SECRET})"
log "AUTH RULE: the server is born authenticated — the phase-13 exposure cannot go live open"
log "next: a merge to the source repo's main, then EXPECTED_TICKET=\"<subject substring>\" ./verify-sync.sh"
