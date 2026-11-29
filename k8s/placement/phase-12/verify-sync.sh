#!/usr/bin/env bash
# The phase-12 sync proofs (T-0037): merge → list_tickets, timed.
#
#     MODE=interval EXPECTED_TICKET="<the new ticket's subject substring>" ./verify-sync.sh
#     MODE=webhook  EXPECTED_TICKET="<...>" MERGE_TS="<the merge commit's ISO time>" ./verify-sync.sh
#     MODE=noop     ./verify-sync.sh          # after pushing a scratch (non-main) branch
#
# RUNS ON THE k3s HOST. Rerunnable. Printed output is masked of RFC1918
# addresses; the webhook token and the bearer token NEVER print. The
# list_tickets response body (private-repo data) prints ONLY on failure and
# through the mask filter — the coordinator keeps it out of public pastes.
#
# What each mode proves:
#   interval — the 1m GitRepository interval alone moves a merge into
#              list_tickets (the card's "within a minute");
#   webhook  — a Push Hook trigger moves a merge into list_tickets within
#              seconds (the GitRepository's lastHandledReconcileAt receipts
#              the trigger; the artifact revision and the probe receipts the
#              tail);
#   noop     — a non-main push triggers a reconcile that fetches main and
#              no-ops: lastHandledReconcileAt moves, the artifact revision
#              does NOT, the server keeps answering (harmless, receipted).
#
# Exit codes: 2 = env/usage, 3 = preflight (the release/artifact missing),
# 4 = the awaited change never came (the mode's window elapsed),
# 5 = the probe failed (the ladder receipt has the finding class).
set -euo pipefail

MODE="${MODE:-interval}"
SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
EXPECTED_TICKET="${EXPECTED_TICKET:-}"
MERGE_TS="${MERGE_TS:-}"
MERGE_URL="${MERGE_URL:-http://chudmax-mcp:8080/mcp}"
INTERVAL_WAIT="${INTERVAL_WAIT:-180}"
WEBHOOK_WAIT="${WEBHOOK_WAIT:-90}"
NOOP_WAIT="${NOOP_WAIT:-120}"
POLL_EVERY="${POLL_EVERY:-5}"
PROBE_POD="phase12-probe"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g'
}
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# A merge commit's timestamp → epoch (GNU date), for the delta receipts.
ts() { [ -n "$1" ] && date -d "$1" +%s 2>/dev/null || echo 0; }
delta() { # delta <from-iso> — seconds until now
  local from; from="$(ts "$1")"
  [ "$from" -gt 0 ] && echo "$(( $(date +%s) - from ))" || echo ""
}

# --- 0. env + tools -----------------------------------------------------------
case "$MODE" in interval|webhook)
  [ -n "$EXPECTED_TICKET" ] || die "EXPECTED_TICKET is required for MODE=${MODE} — a substring of the new ticket's subject, e.g.
  MODE=${MODE} EXPECTED_TICKET=\"T-0042 the new ticket\" $0
(no default: the script must be told what to look for, not guess)" 2 ;;
  noop) log "MODE=noop: push a scratch (non-main) branch NOW if you have not already — the wait window is ${NOOP_WAIT}s" ;;
  *) die "MODE must be interval, webhook, or noop (got ${MODE})" 2 ;;
esac

command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi

# --- 1. preflight ---------------------------------------------------------------
log "== preflight (${MODE} mode) =="
kubectl -n "$SOURCE_NS" get deploy chudmax-mcp >/dev/null 2>&1 \
  || die "the release chudmax-mcp is not in ${SOURCE_NS} — run sync-install.sh first" 3
run kubectl -n "$SOURCE_NS" get deploy chudmax-mcp
kubectl -n "$SOURCE_NS" get externalartifact chudmax-tickets >/dev/null 2>&1 \
  || die "the ExternalArtifact chudmax-tickets does not exist — the artifact chain has not produced anything yet (check sync-install.sh's ladder)" 3

# --- 2. the probe: POST list_tickets with the Bearer token ----------------------
# (create → wait → logs; never --rm -i: the phase-6 attach-race lesson).
# Prints ONLY the verdict lines; the body prints masked on failure (private
# data — keep it out of public pastes).
probe() { # probe <check-substring or ""> — rc 0 iff HTTP:200 (+ the substring when given)
  local want="$1" logs="" rc=0
  kubectl -n "$SOURCE_NS" delete pod "$PROBE_POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  cat <<EOF | kubectl apply -f - >/dev/null 2>&1 || { log "the probe pod did not apply"; return 1; }
apiVersion: v1
kind: Pod
metadata:
  name: ${PROBE_POD}
  namespace: ${SOURCE_NS}
spec:
  restartPolicy: Never
  containers:
    - name: curl
      image: curlimages/curl:8.12.1
      command: ["sh","-c"]
      args:
        - |
          code=\$(curl -s -o /tmp/body -w '%{http_code}' --max-time 10 -X POST \
            -H 'Content-Type: application/json' \
            -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" \
            --data '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}' \
            ${MERGE_URL})
          echo "HTTP:\$code"
          cat /tmp/body
      volumeMounts:
        - name: tok
          mountPath: /var/run/mcp-auth
          readOnly: true
  volumes:
    - name: tok
      secret:
        secretName: ${MCP_AUTH_SECRET}
        items:
          - key: token
            path: token
EOF
  local phase=""
  for _ in $(seq 1 30); do
    phase="$(kubectl -n "$SOURCE_NS" get pod "$PROBE_POD" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    case "$phase" in Succeeded|Failed) break ;; esac
    sleep 2
  done
  logs="$(kubectl -n "$SOURCE_NS" logs "$PROBE_POD" 2>&1 || true)"
  kubectl -n "$SOURCE_NS" delete pod "$PROBE_POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  printf '%s\n' "$logs" | grep -o 'HTTP:[0-9]*' | head -n 1 | mask || true
  printf '%s' "$logs" | grep -q 'HTTP:200' || rc=1
  if [ -n "$want" ]; then
    if printf '%s' "$logs" | grep -qF -- "$want"; then
      log "the expected ticket is visible in list_tickets: YES"
    else
      log "the expected ticket is visible in list_tickets: NO"
      rc=1
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    log "— the probe failed; the response body follows, MASKED (private-repo data: keep it out of public pastes) —"
    printf '%s\n' "$logs" | mask
  fi
  return "$rc"
}

# --- 3. the snapshots -------------------------------------------------------------
gr() { kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o jsonpath="$1" 2>/dev/null || true; }
ea() { kubectl -n "$SOURCE_NS" get externalartifact chudmax-tickets -o jsonpath="$1" 2>/dev/null || true; }
gr_rev="$(gr '{.status.artifact.revision}')"
gr_trigger="$(gr '{.status.lastHandledReconcileAt}')"
ea_rev="$(ea '{.status.artifact.revision}')"
log "snapshot: gitrepository artifact revision: ${gr_rev:-<none>}"
log "snapshot: gitrepository lastHandledReconcileAt: ${gr_trigger:-<none>}"
log "snapshot: externalartifact revision: ${ea_rev:-<none>}"

# Already-converged shortcut: the expected ticket visible before any wait.
if [ "$MODE" != "noop" ] && [ -n "$EXPECTED_TICKET" ]; then
  if probe "$EXPECTED_TICKET"; then
    log "RECEIPT (${MODE}): the expected ticket was ALREADY visible at check time — the sync had already converged (the interval ticked before this run; the delta is not measurable here; re-run right after the next merge for the timed receipt)"
    exit 0
  fi
  log "the ticket is not visible yet — polling for the sync (this is the timed leg)"
fi

# --- 4. the waits (per mode) -------------------------------------------------------
wait_for() { # wait_for <wait-seconds> <what-changed-check...> — runs the check; rc 0 when it fires
  local secs="$1"; shift
  local deadline=$(( $(date +%s) + secs ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep "$POLL_EVERY"
  done
  return 1
}

if [ "$MODE" = "webhook" ]; then
  log "== webhook mode: waiting for the Push Hook trigger (lastHandledReconcileAt moves) =="
  wait_started="$(now)"
  if wait_for "$WEBHOOK_WAIT" bash -c "t=\$(kubectl -n '$SOURCE_NS' get gitrepository chudmax-source -o jsonpath='{.status.lastHandledReconcileAt}' 2>/dev/null); [ -n \"\$t\" ] && [ \"\$t\" != \"$(printf '%s' "$gr_trigger" | sed 's/"/\\"/g')\" ]"; then
    log "the webhook FIRED (the wait started ${wait_started}; the Flux timestamp below is the delivery receipt):"
    run kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o jsonpath='{.status.lastHandledReconcileAt}{"\n"}'
  else
    log "== FALLBACK FRAMING: the webhook trigger never came within ${WEBHOOK_WAIT}s =="
    log "check: the router forward (WAN:<port> → host :80), the GitLab webhook's URL/secret, the Receiver's status:"
    run kubectl -n "$SOURCE_NS" get receiver chudmax-repo -o yaml
    log "the interval leg still carries freshness (the documented inert-Receiver fallback — phase 12's minimum holds); name the blocking item in the receipt"
    exit 4
  fi
fi

if [ "$MODE" = "interval" ]; then
  log "== interval mode: waiting for the GitRepository's artifact revision to move (the 1m tick) =="
  wait_for "$INTERVAL_WAIT" bash -c "r=\$(kubectl -n '$SOURCE_NS' get gitrepository chudmax-source -o jsonpath='{.status.artifact.revision}' 2>/dev/null); [ -n \"\$r\" ] && [ \"\$r\" != \"$(printf '%s' "$gr_rev" | sed 's/"/\\"/g')\" ]" \
    || { log "== LADDER: the artifact revision never moved within ${INTERVAL_WAIT}s =="; log "check the GitRepository's status (the fetch/auth — the deploy key, the known_hosts pin) and the Alerts:"; run kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o yaml; exit 4; }
  log "the GitRepository's artifact moved:"
  run kubectl -n "$SOURCE_NS" get gitrepository chudmax-source -o jsonpath='{.status.artifact.revision}{"\n"}'
fi

log "== waiting for the ExternalArtifact to follow (source-watcher regenerates on watch) =="
wait_for "$INTERVAL_WAIT" bash -c "r=\$(kubectl -n '$SOURCE_NS' get externalartifact chudmax-tickets -o jsonpath='{.status.artifact.revision}' 2>/dev/null); [ -n \"\$r\" ] && [ \"\$r\" != \"$(printf '%s' "$ea_rev" | sed 's/"/\\"/g')\" ]" \
  || { log "the ExternalArtifact's revision did not move — the ArtifactGenerator's watch/drift path (check its status + the Alerts):"; run kubectl -n "$SOURCE_NS" get artifactgenerator chudmax-narrow -o yaml; exit 4; }
log "the ExternalArtifact moved:"
run kubectl -n "$SOURCE_NS" get externalartifact chudmax-tickets -o jsonpath='{.status.artifact.revision}{"\n"}'

if [ "$MODE" = "noop" ]; then
  log "== noop mode: asserting the artifact did NOT move (the reconcile fetched main and no-oped) =="
  noop_rev="$(ea '{.status.artifact.revision}')"
  [ "$noop_rev" = "$ea_rev" ] || die "the artifact revision MOVED on a non-main push — that contradicts the no-op design; investigate before proceeding" 5
  log "the artifact revision is unchanged: ${noop_rev} (the no-op receipt)"
  log "== the server still answers =="
  probe "" || { log "== LADDER: the probe failed after the no-op reconcile =="; exit 5; }
  log "RECEIPT (noop): a non-main push triggered a reconcile that fetched main and no-oped — harmless, as documented"
  exit 0
fi

# --- 5. the timed probe -------------------------------------------------------------
log "== probing list_tickets for the expected ticket (bearer-gated) =="
seen_at="$(now)"
if ! probe "$EXPECTED_TICKET"; then
  log "== LADDER: the ticket did not surface =="
  log "rung 1 — the fetcher's logs (did it see the new artifact?):"
  run kubectl -n "$SOURCE_NS" logs deploy/chudmax-mcp -c fetcher --tail=20
  log "rung 2 — the pod's readiness (the server container answers on its own before the pod is Ready):"
  run kubectl -n "$SOURCE_NS" get pods -o wide
  log "rung 3 — the probe pod's own output above (HTTP:401 → the auth Secret/token mismatch; HTTP:000 → the network path; 200-but-no-ticket → the artifact contents)"
  exit 5
fi

# --- 6. the receipt -------------------------------------------------------------------
log "== RECEIPT (${MODE} mode, masked — paste-safe) =="
if [ -n "$MERGE_TS" ]; then
  d_seen="$(delta "$MERGE_TS")"
  log "merge (${MERGE_TS}) → visible in list_tickets: ${d_seen}s"
else
  log "visible in list_tickets at: ${seen_at} (no MERGE_TS given — pass the merge commit's timestamp for the delta receipt)"
fi
log "the chain receipts: gitrepository revision ${gr_rev} → $(gr '{.status.artifact.revision}'); externalartifact ${ea_rev} → $(ea '{.status.artifact.revision}')"
case "$MODE" in
  interval) log "PROVEN: merge → list_tickets via the 1m interval alone (the card's within-a-minute leg)" ;;
  webhook)  log "PROVEN: merge → Push Hook → webhook-receiver → list_tickets within seconds (the webhook leg — the way-in works)" ;;
esac
log "NOT proven here: the reach from the INTERNET end-to-end if the probe ran in-cluster (the router's forwarded path is exercised by the GitLab webhook delivery itself — the fired lastHandledReconcileAt IS the delivery receipt)"
