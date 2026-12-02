#!/usr/bin/env bash
# The phase-18 live-fire receipts (T-0037): the image-automation chain, PROVEN.
#
#     ./verify.sh
#
# RUNS ON THE k3s HOST (the phase-11 operating mode). Rerunnable. Printed
# output is masked of RFC1918 addresses and Bearer values (paste-safe). The
# review-branch receipt is CREDENTIAL-FREE: the repo is public, so an
# ANONYMOUS git ls-remote resolves it — no push token is ever handled here.
#
# The receipts (any failure exits 4):
#   1. the two image controllers Running (the automation's runtime);
#   2. the 3× ImageRepository scanned (Ready + lastScanResult.tagCount ≥ 1);
#   3. the 3× ImagePolicy resolved (Ready + status.latestRef, a plain-semver tag
#      — the range excludes prereleases);
#   4. ImageUpdateAutomation Ready + lastAutomationRunTime (+ lastPushCommit
#      when a change has been pushed);
#   5. the review branch: review/image-updates tip == lastPushCommit via the
#      anonymous ls-remote (branch absent + no push yet = a loud note, not a
#      failure — push a new semver tag and re-run per the runbook);
#   6. the boundary untouched: Gateway chudmax-gateway Programmed, both
#      HTTPRoutes Accepted/ResolvedRefs, GitRepository chudmax-source + its
#      read-only Secret receipted by name/keys only, the push GitRepository
#      Ready with its artifact revision.
#
# Exit codes: 2 = environment/secrets, 3 = gate/convergence, 4 = a receipt failed.
set -euo pipefail

FLUX_NS="${FLUX_NS:-flux-system}"
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
PUBLIC_URL="${PUBLIC_URL:-https://github.com/urmanac/chudmax-mcp.git}"
REVIEW_BRANCH="${REVIEW_BRANCH:-review/image-updates}"
GATEWAY="${GATEWAY:-chudmax-gateway}"
ROUTE_TICKETS="${ROUTE_TICKETS:-chudmax-tickets}"
ROUTE_WEBHOOK="${ROUTE_WEBHOOK:-flux-webhook-receiver}"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/[Bb]earer \([A-Za-z0-9+/=_.~-]\{8,\}\)/Bearer <MASKED>/g'
}
log() { printf '%s\n' "$*" | mask; }
# The Ready condition of a Flux CR (source.toolkit / image.toolkit).
flux_ready() { kubectl -n "$FLUX_NS" get "$1" -o "jsonpath={.status.conditions[?(@.type==\"Ready\")].status}" 2>/dev/null || true; }

# --- 0. tools -----------------------------------------------------------------
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host (bootstrap-k3s.sh wires the kubeconfig)" 2
command -v git >/dev/null 2>&1 || die "git not found — the review-branch receipt needs an anonymous ls-remote" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi
kubectl get --raw=/readyz >/dev/null 2>&1 || die "the cluster is not reachable via ${KUBECONFIG} — check the kubeconfig/host" 2

fails=0
note_fail() { log "RECEIPT FAILED: $*"; fails=$((fails + 1)); }

# --- 1. the controllers ---------------------------------------------------------
log "== 1. the image automation controllers (${FLUX_NS}) =="
for c in image-reflector-controller image-automation-controller; do
  ready="$(kubectl -n "$FLUX_NS" get deploy "$c" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
  if [ "${ready:-0}" != "0" ] && [ -n "$ready" ]; then
    log "controller ${c}: ${ready}/1 Running"
  else
    note_fail "controller ${c} is not Running — the automation's runtime is down"
  fi
done

# --- 2. the ImageRepositories (the scans) ----------------------------------------
log "== 2. the ImageRepositories (anonymous scans over the public GHCR packages) =="
for img in chudmax-fetcher chudmax-tickets-mcp chudmax-web; do
  [ "$(flux_ready "imagerepository/$img")" = "True" ] || { note_fail "ImageRepository ${img} is not Ready"; continue; }
  count="$(kubectl -n "$FLUX_NS" get imagerepository "$img" -o jsonpath='{.status.lastScanResult.tagCount}' 2>/dev/null || true)"
  scan="$(kubectl -n "$FLUX_NS" get imagerepository "$img" -o jsonpath='{.status.lastScanResult.scanTime}' 2>/dev/null || true)"
  canonical="$(kubectl -n "$FLUX_NS" get imagerepository "$img" -o jsonpath='{.status.canonicalImageName}' 2>/dev/null || true)"
  if [ -n "$count" ] && [ "$count" -ge 1 ] 2>/dev/null; then
    log "ImageRepository ${img}: Ready — scanned ${count} tags at ${scan} (${canonical})"
  else
    note_fail "ImageRepository ${img}: Ready but no tags scanned (tagCount=${count:-<none>}) — the GHCR package must be public"
  fi
done

# --- 3. the ImagePolicies (the resolutions) --------------------------------------
log "== 3. the ImagePolicies (semver '>=0.1.0 <1.0.0', prereleases excluded) =="
for p in chudmax-fetcher chudmax-tickets-mcp chudmax-web; do
  [ "$(flux_ready "imagepolicy/$p")" = "True" ] || { note_fail "ImagePolicy ${p} is not Ready"; continue; }
  name="$(kubectl -n "$FLUX_NS" get imagepolicy "$p" -o jsonpath='{.status.latestRef.name}' 2>/dev/null || true)"
  tag="$(kubectl -n "$FLUX_NS" get imagepolicy "$p" -o jsonpath='{.status.latestRef.tag}' 2>/dev/null || true)"
  if [ -z "$tag" ]; then
    note_fail "ImagePolicy ${p}: Ready but status.latestRef is empty — no tag matched the range yet"
  elif printf '%s' "$tag" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    log "ImagePolicy ${p}: Ready — resolved ${name}:${tag} (a plain semver tag, no prerelease)"
  else
    note_fail "ImagePolicy ${p}: resolved tag '${tag}' is not a plain semver — the range must be excluding prereleases"
  fi
done

# --- 4. the ImageUpdateAutomation ------------------------------------------------
log "== 4. the ImageUpdateAutomation chudmax-image-updates =="
auto_ready="$(flux_ready imageupdateautomation/chudmax-image-updates)"
[ "$auto_ready" = "True" ] \
  || note_fail "ImageUpdateAutomation chudmax-image-updates is not Ready (${auto_ready:-<none>})"
run_at="$(kubectl -n "$FLUX_NS" get imageupdateautomation chudmax-image-updates -o jsonpath='{.status.lastAutomationRunTime}' 2>/dev/null || true)"
last_push="$(kubectl -n "$FLUX_NS" get imageupdateautomation chudmax-image-updates -o jsonpath='{.status.lastPushCommit}' 2>/dev/null || true)"
log "ImageUpdateAutomation: Ready=${auto_ready:-<none>} lastAutomationRunTime=${run_at:-<none>} lastPushCommit=${last_push:-<none yet>}"
[ -n "$run_at" ] || note_fail "ImageUpdateAutomation has never run (lastAutomationRunTime empty)"

# --- 5. the review branch (the ANONYMOUS ls-remote — no credential here) ---------
log "== 5. the review branch ${REVIEW_BRANCH} (anonymous ls-remote of ${PUBLIC_URL}) =="
tip="$(git ls-remote "$PUBLIC_URL" "refs/heads/${REVIEW_BRANCH}" 2>/dev/null | awk '{print $1}')"
if [ -z "$tip" ]; then
  if [ -n "$last_push" ]; then
    note_fail "the automation reports lastPushCommit=${last_push} but the review branch is ABSENT on the remote — the push credential or the fence changed; STOP and escalate"
  else
    log "NOTE: no ${REVIEW_BRANCH} on the remote and no automation push yet — expected before the first changed tag; push a new semver tag (or wait for the 5m scan) and re-run (the runbook's release leg expects this receipt)"
  fi
else
  log "review branch ${REVIEW_BRANCH}: tip ${tip}"
  if [ -n "$last_push" ]; then
    if [ "$tip" = "$last_push" ]; then
      log "RECEIPT: the review tip == lastPushCommit — the automation's commit is LIVE on the remote (main never moved)"
    else
      note_fail "the review tip (${tip}) diverges from lastPushCommit (${last_push}) — inspect who wrote to the branch"
    fi
  else
    log "NOTE: the review branch exists but lastPushCommit is unset — the next automation tick reconciles the status"
  fi
fi

# --- 6. the boundary (untouched) ---------------------------------------------------
log "== 6. the boundary (the phase-18 wiring disturbed nothing) =="
prog="$(kubectl -n "$FLUX_NS" get gateway "$GATEWAY" -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
if [ "$prog" = "True" ]; then
  log "Gateway ${GATEWAY}: Programmed=True"
else
  note_fail "Gateway ${GATEWAY} is not Programmed (${prog:-<none>})"
fi
for pair in "${SOURCE_NS}:${ROUTE_TICKETS}" "${FLUX_NS}:${ROUTE_WEBHOOK}"; do
  rns="${pair%%:*}"; r="${pair#*:}"
  acc="$(kubectl -n "$rns" get httproute "$r" -o jsonpath='{.status.parents[*].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
  res="$(kubectl -n "$rns" get httproute "$r" -o jsonpath='{.status.parents[*].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
  if [ "$acc" = "True" ] && [ "$res" = "True" ]; then
    log "HTTPRoute ${r}: Accepted=True ResolvedRefs=True"
  else
    note_fail "HTTPRoute ${r}: Accepted=${acc:-<none>} ResolvedRefs=${res:-<none>} — the Gateway paths must stay intact"
  fi
done
src_ready="$(kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o "jsonpath={.status.conditions[?(@.type==\"Ready\")].status}" 2>/dev/null || true)"
if [ "$src_ready" = "True" ]; then
  log "GitRepository chudmax-source (${SOURCE_NS}): Ready — the read-only data path is intact"
else
  note_fail "GitRepository chudmax-source (${SOURCE_NS}) is not Ready (${src_ready:-<none>}) — the phase-18 wiring must never disturb it"
fi
if kubectl -n "$SOURCE_NS" get secret chudmax-repo-auth >/dev/null 2>&1; then
  log "Secret chudmax-repo-auth (${SOURCE_NS}): keys $(kubectl -n "$SOURCE_NS" get secret chudmax-repo-auth -o "go-template={{range \$k, \$v := .data}}{{\$k}} {{end}}")— receipted by name/keys only (the read-only deploy key, never upgraded)"
else
  log "Secret chudmax-repo-auth: ABSENT in ${SOURCE_NS} (receipted — flag to the coordinator if this cluster should carry it)"
fi
push_ready="$(flux_ready gitrepository/chudmax-mcp-push)"
push_rev="$(kubectl -n "$FLUX_NS" get gitrepository chudmax-mcp-push -o jsonpath='{.status.artifact.revision}' 2>/dev/null || true)"
if [ "$push_ready" = "True" ]; then
  log "GitRepository chudmax-mcp-push (${FLUX_NS}): Ready — artifact ${push_rev:-<none>}"
else
  note_fail "GitRepository chudmax-mcp-push is not Ready (${push_ready:-<none>}) — the automation's checkout source"
fi

# --- the verdict --------------------------------------------------------------------
log "== RECEIPT (masked — paste-safe) =="
if [ "$fails" -eq 0 ]; then
  log "PASS: scan → policy → automation receipts${last_push:+ + the review-branch commit receipt}; the boundary intact; the read-only data path untouched"
  log "next (the runbook): the review-branch commit → the MR → the merge → the release upgrade with -f k8s/image-automation/values/values-image-policy.yaml → (15b) the Flagger canary → T-0037 closes"
  exit 0
fi
log "FAIL: ${fails} receipt(s) failed — see the RECEIPT FAILED lines above"
exit 4
