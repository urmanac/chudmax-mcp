#!/usr/bin/env bash
# The phase-14 cutover runbook (T-0037): upgrade the mcp release to the
# published 0.1.1 chart (the keep-alive fix), prove the desync fix through
# the Gateway, and prepare the human's one edit.
#
#     ./cutover.sh
#
# RUNS ON THE k3s HOST (the phase-11/12/13 operating mode). Rerunnable — an
# already-upgraded release skips the helm step but re-proves everything.
# Printed output is masked: RFC1918 addresses, the derived node IP, and ANY
# `Bearer <value>` never print (paste-safe). The bearer token VALUE is handled
# exactly once, here: written into the ready-to-merge snippet file (chmod 600,
# the human's home) — never printed, never logged, never committed.
#
# What it does:
#   1. preflights — tools, kubeconfig/cluster (fail fast, exit 2), the
#      release's AUTH GATE, the live Service, the phase-13 route
#      (Accepted/ResolvedRefs) + the Gateway (Programmed);
#   2. upgrades the release to oci://ghcr.io/urmanac/chudmax-mcp:0.1.1 with
#      --reset-then-reuse-values (NEVER --reuse-values — live-verified on the
#      scratch cluster: reuse preserves the OLD chart's default image tags, so
#      the chart version moves but the pods stay on 0.1.0 and still 501;
#      reset-then-reuse takes the 0.1.1 defaults while preserving the
#      user-supplied values: server.auth.enabled=true, server.auth.secretName,
#      the networkPolicy overrides) — cosign-verified when cosign is present;
#   3. asserts the Deployment's containers run :0.1.1 (the values-mode trap's
#      mechanical gate — the chart version string alone lies);
#   4. the DESYNC PROOF — ONE pooled HTTP/1.1 connection through the Gateway
#      (a single curl with --next sections): bearer-with-body 200,
#      headerless-with-body 401, the IMMEDIATE NEXT bearer request 200 (on
#      0.1.0 the third leg deterministically 501s — the poisoned pool);
#   5. the name-resolution check for the cutover URL's hostname on THIS host
#      (prints the exact /etc/hosts line when missing — the box-change
#      inventory item; the edit is the human's);
#   6. writes the ready-to-merge JSON snippet (the chudmax-tickets entry, the
#      real token, 0600) and prints the merge + restart instructions — the
#      merge targets the model INSTALL RECORD (~/.local/share/strata/install/
#      strata-<model>.json; chmod 600 after the edit — it holds the bearer
#      header), NEVER the launch file (~/.local/state/strata/launch/<preset>.json:
#      'strata launch' REBUILDS it from the record on every run — the T-0023
#      lesson, verified live).
#
# Exit codes: 2 = environment/secrets, 3 = gate/convergence, 4 = a receipt
# failed (the desync proof).
set -euo pipefail

SOURCE_NS="${SOURCE_NS:-chudmax-releases}"
FLUX_NS="${FLUX_NS:-flux-system}"
MCP_SERVICE_NAME="${MCP_SERVICE_NAME:-chudmax-mcp-chudmax-mcp}"
MCP_AUTH_SECRET="${MCP_AUTH_SECRET:-chudmax-mcp-auth}"
MCP_HOSTNAME="${MCP_HOSTNAME:-chudmax}"
MCP_PORT="${MCP_PORT:-8080}"
ROUTE="${ROUTE:-chudmax-tickets}"
GATEWAY="${GATEWAY:-chudmax-gateway}"
CHART_REF="${CHART_REF:-oci://ghcr.io/urmanac/chudmax-mcp}"
CHART_VERSION="${CHART_VERSION:-0.1.1}"
RELEASE="${RELEASE:-chudmax-mcp}"
SNIPPET_PATH="${SNIPPET_PATH:-${HOME}/chudmax-phase14-snippet.json}"
NODE_IP="${NODE_IP:-}"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# The mask rules: the RFC1918 catch-alls + the bearer rule (phase 14 is the
# first kit whose scripts HANDLE the token's value — the mask must cover the
# one value that can actually appear in output). The node-IP rule is APPENDED
# when the address is derived. `sed -f` reads the rules from the temp file —
# the script and its input must not share stdin (the phase-13 gotcha).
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
indent() { sed 's/^/          /'; }

# --- 0. tools + kubeconfig + the node IP (the no-cluster fail-fast) -----------
# The kubeconfig check runs BEFORE the helm check so the no-cluster die lands
# on the accepted message in CI (runners pre-install kubectl but not helm).
command -v kubectl >/dev/null 2>&1 || die "kubectl not found — run this on the k3s host (bootstrap-k3s.sh wires the kubeconfig)" 2
if [ -z "${KUBECONFIG:-}" ]; then
  [ -f /etc/rancher/k3s/k3s.yaml ] || [ -f "${HOME}/.kube/config" ] || die "no kubeconfig found (set KUBECONFIG, or install k3s — bootstrap-k3s.sh)" 2
  export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
fi
command -v helm >/dev/null 2>&1 || die "helm not found — run bootstrap-k3s.sh first (it installs helm)" 2
run kubectl get --raw=/healthz --request-timeout=10s >/dev/null \
  || die "the cluster is not reachable (kubectl get --raw=/healthz failed) — run this on the k3s host with a working kubeconfig" 2
if [ -z "$NODE_IP" ]; then
  NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi
[ -n "$NODE_IP" ] || die "no node InternalIP found and NODE_IP is unset — pass NODE_IP=<the address a caller dials>" 2
printf 's/%s/<NODE-IP>/g\n' "${NODE_IP//./\\.}" >> "$MASK_FILE"
log "the Gateway address under test: ${NODE_IP}:80 (masked in receipts)"

# Best-effort: the engine binary's version (the compatibility facts are
# verified on Strata 0.1.70 — an older fork's upgrade precedes the edit).
if command -v strata >/dev/null 2>&1; then
  strata_v="$( (strata --version 2>/dev/null || strata version 2>/dev/null) | head -n 1 || true)"
  if [ -n "$strata_v" ]; then
    log "the engine binary on this host: strata (${strata_v}) — the url+headers facts are verified on Strata 0.1.70"
  fi
fi

# --- 1. preflight: the release, the AUTH GATE, the Service, the phase-13 route --
log "== preflight: the release, the AUTH GATE (the invariant, re-checked), the Service, the route =="
deploy="$(kubectl -n "$SOURCE_NS" get deploy -l app.kubernetes.io/name=chudmax-mcp -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
[ -n "$deploy" ] || die "no Deployment labeled app.kubernetes.io/name=chudmax-mcp in ${SOURCE_NS} — the phase-12 release is not installed" 3
args="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{.spec.template.spec.containers[*].args}')"
printf '%s' "$args" | grep -q -- '--bearer-token-file' \
  || die "AUTH GATE: the server's args carry no --bearer-token-file — the release is UNAUTHENTICATED; the exposure must never go live open (fix the release, never the gate)" 3
kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" >/dev/null 2>&1 \
  || die "AUTH GATE: Secret ${MCP_AUTH_SECRET} missing in ${SOURCE_NS}" 3
log "AUTH GATE: passed (--bearer-token-file + the Secret; the token value is not read until the snippet step)"

svc_port="$(kubectl -n "$SOURCE_NS" get svc "$MCP_SERVICE_NAME" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null || true)"
[ "$svc_port" = "$MCP_PORT" ] || die "SERVICE GATE: Service ${MCP_SERVICE_NAME} is not in ${SOURCE_NS} on :${MCP_PORT} — the live Services:
$(kubectl -n "$SOURCE_NS" get svc -o custom-columns=NAME:.metadata.name,PORTS:.spec.ports[*].port --no-headers 2>/dev/null || true)
  (a sync-install.sh re-run renames the Service via its fullnameOverride pin — re-run phase-13's expose.sh with the matching MCP_SERVICE_NAME)" 3

# The route's parent conditions: in Gateway API v1 an HTTPRoute's parents carry
# Accepted + ResolvedRefs (the live-fire catch: Programmed is a GATEWAY
# condition — a route-side Programmed check never returns).
route_acc="$(kubectl -n "$SOURCE_NS" get httproute "$ROUTE" -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
route_refs="$(kubectl -n "$SOURCE_NS" get httproute "$ROUTE" -o jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}' 2>/dev/null || true)"
[ "$route_acc" = "True" ] || die "the route ${ROUTE} is not Accepted — run phase-13's expose.sh first" 3
[ "$route_refs" = "True" ] || die "the route ${ROUTE} did not resolve its backendRef — run phase-13's expose.sh first" 3
gw_prog="$(kubectl -n "$FLUX_NS" get gateway "$GATEWAY" -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null || true)"
[ "$gw_prog" = "True" ] || die "the Gateway ${GATEWAY} is not Programmed — run phase-13's expose.sh first" 3
log "preflight: passed (route ${ROUTE}: Accepted + ResolvedRefs — Host: ${MCP_HOSTNAME}, /mcp → ${MCP_SERVICE_NAME}:${MCP_PORT}; Gateway: Programmed)"

# --- 2. the upgrade: the published 0.1.1 chart, --reset-then-reuse-values -------
log "== the release upgrade: ${CHART_REF} version ${CHART_VERSION} (--reset-then-reuse-values) =="
cur="$(helm -n "$SOURCE_NS" status "$RELEASE" 2>/dev/null | sed -n 's/^CHART: *//p' || true)"
cur="${cur#"${RELEASE}"-}"
if [ "$cur" = "$CHART_VERSION" ]; then
  log "the release already reports chart ${CHART_VERSION} — the helm step is skipped (rerunnable); the IMAGE ASSERTION below still runs"
else
  if [ -n "$cur" ]; then
    log "upgrading: chart ${cur} -> ${CHART_VERSION}"
  else
    log "upgrading: (the current chart version did not parse — proceeding) -> ${CHART_VERSION}"
  fi
  if command -v cosign >/dev/null 2>&1; then
    log "cosign present — verifying the chart package's signature (keyless; identity pinned to the publish.yml workflow)"
    run cosign verify \
      --certificate-oidc-issuer https://token.actions.githubusercontent.com \
      --certificate-identity-regexp \
        '^https://github.com/urmanac/chudmax-mcp/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)' \
      "${CHART_REF#oci://}:${CHART_VERSION}" \
      || die "cosign verify did not pass — STOP and escalate (the receipt says the package is signed)" 2
  else
    log "cosign absent on this host — v0.1.1 is receipted cosign-signed (anonymous pulls verified); verify manually if in doubt"
  fi
  # --reset-then-reuse-values, NEVER --reuse-values: reuse preserves the OLD
  # chart's default image tags (live-verified on the scratch cluster: the chart
  # version moves but the pods stay on 0.1.0 and still 501). Reset-then-reuse
  # takes the 0.1.1 defaults and re-applies only the user-supplied values (auth
  # ON, the Secret name, the networkPolicy overrides). NO fullnameOverride —
  # the live Service name must not change (the phase-13 route targets it).
  run helm upgrade --install "$RELEASE" "$CHART_REF" \
    --version "$CHART_VERSION" --namespace "$SOURCE_NS" --create-namespace \
    --reset-then-reuse-values \
    || die "the helm upgrade failed — nothing else runs until it converges" 3
fi
run kubectl -n "$SOURCE_NS" get svc "$MCP_SERVICE_NAME" -o name \
  || die "Service ${MCP_SERVICE_NAME} is GONE after the upgrade (the fullnameOverride convergence — a sync-install.sh re-run renamed it):
  re-run phase-13's expose.sh with the matching MCP_SERVICE_NAME, then re-run this script" 3

log "== rollout: the deployment converges on the new pods =="
run kubectl -n "$SOURCE_NS" rollout status deploy/"$deploy" --timeout=300s \
  || { log "== LADDER: the rollout did not converge =="
       run kubectl -n "$SOURCE_NS" describe deploy "$deploy"
       run kubectl -n "$SOURCE_NS" logs deploy/"$deploy" --all-containers --tail=20
       die "the deployment did not roll to chart ${CHART_VERSION} — see the ladder above" 3; }

# --- 3. the IMAGE ASSERTION (the values-mode trap's mechanical gate) -------------
log "== IMAGE ASSERTION: every container must run :${CHART_VERSION} =="
imgs="$(kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}={.image}{"\n"}{end}')"
[ -n "$imgs" ] || die "IMAGE ASSERTION: could not read the Deployment's container images" 3
bad=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  case "$line" in
    *":${CHART_VERSION}") log "on ${CHART_VERSION}: ${line}" ;;
    *) bad="${bad} ${line%%=*}" ;;
  esac
done <<EOF
${imgs}
EOF
if [ -n "$bad" ]; then
  die "IMAGE ASSERTION FAILED — these containers are NOT on :${CHART_VERSION}:${bad}
  the values-mode trap: --reuse-values preserves the OLD chart's default image tags (the pods
  stay on 0.1.0 and still 501). Re-run this script — it upgrades with
  --reset-then-reuse-values (the 0.1.1 defaults + the user-supplied values preserved).
  (a deliberate digest pin is the documented exception — verify it against the
  ${CHART_VERSION} manifest yourself)" 3
fi
log "IMAGE ASSERTION: passed — every container runs :${CHART_VERSION}"

# --- 4. the desync proof: ONE pooled connection, three sequential requests -------
# The v0.1.1 fix (PR #16): the server closes the HTTP/1.1 connection on 401, so
# a body-carrying unauthorized POST no longer leaves unread bytes on Traefik's
# pooled backend connection. The proof shape (the phase-13 repro, inverted): a
# SINGLE curl invocation with --next sections (the connection cache persists
# across sections; every option is re-specified per section) — bearer-with-body
# 200, headerless-with-body 401, the IMMEDIATE NEXT bearer request 200. On
# 0.1.0 the third leg deterministically 501s. The scratch cluster already
# returned this shape (2026-12-02) — this run re-proves it on the named cluster
# BEFORE the cutover proceeds.
probe_desync() { # rc 0 iff the desync shape holds
  local pod="phase14-probe-desync" phase="" logs="" rc=0
  local checks
  checks="$(cat <<SCRIPT
body='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_tickets","arguments":{}}}'
codes=\$(curl -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" \\
    "http://${NODE_IP}:80/mcp" \\
  --next -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    --data "\$body" "http://${NODE_IP}:80/mcp" \\
  --next -s -o /dev/null -w '%{http_code}\n' --max-time 10 \\
    -X POST -H 'Content-Type: application/json' -H "Host: ${MCP_HOSTNAME}" \\
    -H "Authorization: Bearer \$(cat /var/run/mcp-auth/token)" --data "\$body" \\
    "http://${NODE_IP}:80/mcp")
c1=\$(printf '%s' "\$codes" | sed -n 1p)
c2=\$(printf '%s' "\$codes" | sed -n 2p)
c3=\$(printf '%s' "\$codes" | sed -n 3p)
echo "DESYNC-1:\$c1"
echo "DESYNC-2:\$c2"
echo "DESYNC-3:\$c3"
SCRIPT
)"
  kubectl -n "$SOURCE_NS" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  cat <<EOF | kubectl apply -f - >/dev/null 2>&1 || { log "the probe pod ${pod} did not apply"; return 1; }
apiVersion: v1
kind: Pod
metadata:
  name: ${pod}
  namespace: ${SOURCE_NS}
spec:
  restartPolicy: Never
  containers:
    - name: curl
      image: curlimages/curl:8.12.1
      command: ["sh","-c"]
      args:
        - |
$(printf '%s\n' "$checks" | indent)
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
  for _ in $(seq 1 30); do
    phase="$(kubectl -n "$SOURCE_NS" get pod "$pod" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    [ "$phase" = "Succeeded" ] && break
    sleep 2
  done
  logs="$(kubectl -n "$SOURCE_NS" logs "$pod" 2>&1 || true)"
  printf '%s\n' "$logs" | mask
  kubectl -n "$SOURCE_NS" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  printf '%s' "$logs" | grep -q 'DESYNC-1:200' \
    && printf '%s' "$logs" | grep -q 'DESYNC-2:401' \
    && printf '%s' "$logs" | grep -q 'DESYNC-3:200' || rc=1
  [ "$phase" = "Succeeded" ] || rc=1
  return "$rc"
}

log "== the DESYNC PROOF: one pooled connection — 200 / 401 / the immediate next 200 =="
if ! probe_desync; then
  log "== LADDER: the desync proof failed =="
  log "rung 1 — is the release REALLY on 0.1.1? (the chart version string lies — the IMAGE ASSERTION above is the truth)"
  run kubectl -n "$SOURCE_NS" get deploy "$deploy" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}={.image}{"\n"}{end}'
  log "rung 2 — the server's recent logs (the 401 path's Connection: close is the fix):"
  run kubectl -n "$SOURCE_NS" logs deploy/"$deploy" --all-containers --tail=20
  log "rung 3 — Traefik's recent logs (a poisoned pool 501s the next request on it):"
  run kubectl -n "$FLUX_NS" logs deploy/traefik --tail=20
  die "the desync proof did not hold (expected 200/401/200 on ONE pooled connection; a third-leg 501 = the 0.1.1 fix is NOT aboard — check the IMAGE ASSERTION)" 4
fi
log "desync receipt: bearer-with-body 200, headerless-with-body 401, the IMMEDIATE NEXT bearer request 200 — the v0.1.1 keep-alive fix is aboard"

# --- 5. the name-resolution check (the box-change inventory item) ----------------
log "== NAME RESOLUTION: the cutover URL needs ${MCP_HOSTNAME} resolvable on THIS host =="
resolved=""
if command -v getent >/dev/null 2>&1; then
  resolved="$(getent hosts "$MCP_HOSTNAME" 2>/dev/null | awk 'NR==1{print $1}' || true)"
fi
if [ -n "$resolved" ]; then
  log "resolved: ${MCP_HOSTNAME} answers on this host (the address is not printed — paste-safety); the engine's URL can use the hostname form"
else
  log "WARNING: ${MCP_HOSTNAME} does not resolve on this host yet (the phase-13 receipts prove the LAN workstation resolves it — THIS host is the check)"
  log "  the box-change inventory item — as root, add the /etc/hosts line:"
  log "    echo '<node-IP> ${MCP_HOSTNAME}' >> /etc/hosts   (the node IP is the Gateway address printed above, masked)"
  log "  (or make the LAN resolver serve the name — either works; the engine's URL is http://${MCP_HOSTNAME}/mcp)"
  log "  the edit is the human's (the plan's one box change) — this script does not touch /etc/hosts"
fi

# --- 6. the snippet: the ready-to-merge entry (the human's one edit) -------------
log "== the human's edit: the ready-to-merge snippet =="
token="$(kubectl -n "$SOURCE_NS" get secret "$MCP_AUTH_SECRET" -o jsonpath='{.data.token}' | base64 -d || true)"
[ -n "$token" ] || die "the Secret ${MCP_AUTH_SECRET} carries no token data — the URL registration would never authenticate" 3
umask 077
snip_tmp="$(mktemp "${SNIPPET_PATH}.XXXXXX")"
cat > "$snip_tmp" <<EOF
{
  "chudmax-tickets": {
    "url": "http://${MCP_HOSTNAME}/mcp",
    "headers": {
      "Authorization": "Bearer ${token}"
    }
  }
}
EOF
mv "$snip_tmp" "$SNIPPET_PATH"
chmod 600 "$SNIPPET_PATH"
unset token

log "-- the snippet's shape (the real Authorization value is ONLY inside ${SNIPPET_PATH} — never printed) --"
log "{
  \"chudmax-tickets\": {
    \"url\": \"http://${MCP_HOSTNAME}/mcp\",
    \"headers\": { \"Authorization\": \"Bearer <MASKED — the real value is in the snippet file>\" }
  }
}"

install_dir="${HOME}/.local/share/strata/install"
candidates=""
if [ -d "$install_dir" ]; then
  for f in "$install_dir"/strata-*.json; do
    [ -e "$f" ] || continue
    candidates="${candidates}${candidates:+ }${f}"
  done
fi
already=""
if [ -n "$candidates" ]; then
  for f in $candidates; do
    if grep -qs 'chudmax-tickets' "$f"; then
      # The record carries (or is about to carry) the bearer header — close its
      # perms now (the human-requested hygiene; content is never touched here).
      chmod 600 "$f" 2>/dev/null || true
      already="${already} ${f##*/}"
    fi
  done
fi

log "-- the merge + restart instructions (the plan's one box change) --"
log "  1. merge the entry in ${SNIPPET_PATH} (0600 — the real token inside; do NOT paste it) into the"
log "     MODEL INSTALL RECORD of the model you run: ${install_dir}/strata-<model>.json"
if [ -n "$candidates" ]; then
  log "     detected install record(s): ${candidates}"
  log "     (the ACTIVE installs are the ones ~/.config/strata/settings.json lists under 'installs')"
else
  log "     (no install record detected under ${install_dir} for THIS user — the engine may run as"
log "     another user; the path shape is ~/.local/share/strata/install/strata-<model>.json in the engine user's home)"
fi
log "     place the entry under the existing mcp_servers / mcpServers / mcp key (create mcp_servers if absent)"
log "     THE TARGET IS THE INSTALL RECORD — NOT ~/.local/state/strata/launch/<preset>.json:"
log "     'strata launch' REBUILDS that launch file from the install record on EVERY run (the"
log "     T-0023 lesson, verified live) — an edit in the launch file survives nothing; the"
log "     record's mcp_servers/mcpServers/mcp keys persist across re-adopts AND launches"
if [ -n "$already" ]; then
  log "     NOTE: the chudmax-tickets entry ALREADY appears in:${already} — the edit may be done (verify.sh re-checks;"
log "     the detected record(s) were chmod 600'd just now — the token's home stays closed)"
fi
log "  1b. the record now holds a bearer header — chmod 600 it (as the user running the engine):"
log "      chmod 600 ${install_dir}/strata-<model>.json   (verify.sh enforces this)"
log "  2. ${MCP_HOSTNAME} must resolve on this host (the check above) — the engine's URL is http://${MCP_HOSTNAME}/mcp"
log "  3. restart the engine (your usual way — the launch file is rebuilt FROM the install record,"
log "     which is exactly how the entry reaches the hub)"
log "  4. then run ./verify.sh"
log "  (a fully hand-done alternative: read the token yourself with"
log "   kubectl -n ${SOURCE_NS} get secret ${MCP_AUTH_SECRET} -o jsonpath='{.data.token}' | base64 -d"
log "   and write the entry by hand — the value still never prints from this script)"

# --- the receipt -----------------------------------------------------------------
res_state="MISSING (the /etc/hosts line above)"
if [ -n "$resolved" ]; then
  res_state="yes"
fi
log "== RECEIPT (masked — paste-safe) =="
log "UPGRADED: ${RELEASE} -> chart ${CHART_VERSION} (--reset-then-reuse-values: the 0.1.1 defaults + the user-supplied values preserved)"
log "IMAGE ASSERTION: every container runs :${CHART_VERSION}"
log "DESYNC PROOF: 200 / 401 / the immediate next 200 on ONE pooled connection (the v0.1.1 keep-alive fix aboard)"
log "RESOLUTION: ${MCP_HOSTNAME} on this host: ${res_state}"
log "SNIPPET: ${SNIPPET_PATH} (0600, the real token inside — merge it, never paste it)"
log "next: the human merges the snippet + restarts the engine, then ./verify.sh"
log "exit 0: the pre-cutover runbook is complete"
