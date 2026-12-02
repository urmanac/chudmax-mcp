# Design: chudmax k8s phase 14: the ticket-server cutover

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

Phase 14 is the plan's one deliberate box change — and it is **almost entirely a wiring phase**: the route exists (phase 13's `chudmax-tickets`, Accepted/ResolvedRefs, bearer-gated), the server is published at 0.1.1 with the desync fix, and the fork's hub already accepts a server by `url` (MR !18 resolved, `verified-here` on Strata 0.1.70). The phase upgrades the release to 0.1.1, proves the fix, prepares the human's exact edit, and receipts the cutover. The only NEW edge in the whole system is one config entry. Requirements are in `requirements.md` in this directory.

## The shape

```
the engine host (Strata 0.1.70 — the k3s node itself)
  │  NEW: the active launch config (~/.local/state/strata/launch/<preset>.json)
  │       mcp_servers.chudmax-tickets = { url: http://chudmax/mcp,
  │                                      headers: { Authorization: Bearer <Secret chudmax-mcp-auth token> } }
  ▼
http://chudmax/mcp  (the phase-13 stable address — the node IP :80, UNCHANGED)
  ──► Traefik (hostNetwork :80 — the phase-12 install)
        Gateway chudmax-gateway (allowedRoutes In [flux-system, chudmax-releases])
          ├── HTTPRoute flux-webhook-receiver (flux-system — untouched)
          └── HTTPRoute chudmax-tickets (chudmax-releases — untouched)
                Host: chudmax + PathPrefix /mcp → Service chudmax-mcp-chudmax-mcp :8080
                  (the release NOW at chart/image 0.1.1 — the keep-alive fix aboard)
```

Before: the engine read tickets through a host clone kept fresh by a hand-run/scheduled `git pull` (the T-0024/T-0027 arrangement). After: the engine dials the cluster's server, which reads the Flux-synced artifact — freshness and schedule become the cluster's problem (the 1m interval + the webhook). The host clone and the pull line leave the ticket path.

## Key decisions

1. **The edit target is the ACTIVE launch config, and the edit stays human-owned.** `strata_cli/launch/adopt.py` preserves `mcp_servers`/`mcpServers`/`mcp` across re-adopts **only in the active launch config file** `~/.local/state/strata/launch/<preset>.json`; the generated `strata-<preset>.json` is overwritten by every `strata launch` — an edit there is silently lost. The plan's milestone makes the edit + restart the human's (`verified-here`); the kit never writes the launch config — `cutover.sh` writes the ready-to-merge block beside it (a 0600 file with the real token, in the human's home, the token never printed) and `verify.sh` checks the merged result. The human merges, restarts the engine their usual way, and attests the engine-side tool call.
2. **The entry shape is the verified one — nothing clever.** `chudmax-tickets` under whichever of the three preserved key spellings the file already uses: `url` = `http://<MCP_HOSTNAME>/mcp` (default hostname `chudmax`), `headers` = `{"Authorization": "Bearer <token>"}`. No `transport` field needed (HttpTransport is the native Streamable-HTTP client), no session-id handshake (plain `application/json` accepted), 202 empty-body notifications handled (`verified-here`, MR !18). `verify.sh` accepts all three key spellings; the URL must be the hostname form — the node-IP-with-Host-header shape is documented as a fallback only if name resolution cannot be fixed.
3. **Name resolution is a preflight, not an assumption.** The phase-13 receipts prove a LAN workstation resolves `chudmax`; whether the k3s node itself does is unknown until checked. `cutover.sh` resolves `<MCP_HOSTNAME>` on the host and — if it fails — prints the exact `/etc/hosts` line (`<node-IP> chudmax`, the node IP masked in pasted output) as a box-change-inventory item for the human. The URL-by-hostname shape rides the phase-13 hostname gate as designed; no DNS provisioning is pulled forward.
4. **The upgrade rides the published package with values preserved.** `helm upgrade --install chudmax-mcp oci://ghcr.io/urmanac/chudmax-mcp --version 0.1.1 -n chudmax-releases` with the live values reused — auth stays ON (the standing invariant), the Service keeps `chudmax-mcp-chudmax-mcp`, the phase-13 route/policy stay valid untouched. Cosign verify first when cosign is present (the phase-12 pattern). Post-upgrade, the script re-derives the Service name and **dies legibly with the fix-instruction if it changed** (a changed name means the `fullnameOverride` pin leaked in — re-run phase-13's `expose.sh` with the matching `MCP_SERVICE_NAME` before any cutover). This is the first release change since phase 12, so the convergence gotcha is checked, not assumed.
5. **The desync proof is the upgrade's gate — the 0.1.0 workaround retires.** The phase-13 finding (a body-carrying 401 leaves unread bytes on Traefik's pooled connection; the next request 501s) is FIXED in v0.1.1 (`Connection: close` on 401, PR #16). The proof must ride **one pooled connection**: a single `curl` invocation (probe pod, Secret-mounted token) making three sequential requests through the Gateway — bearer-with-JSON-body → 200, headerless-**with-JSON-body** → 401, immediate next bearer request → **200** (on 0.1.0 that third leg deterministically 501s). Until this passes, cutover does not proceed — the engine's keep-alive client would hit exactly the poisoned-pool behavior. The probe legs now use real JSON bodies; phase-13's empty-body workaround is retired in this kit and annotated in the phase-13 README (the patch shipped).
6. **Strict masking gains the bearer rule.** The kit convention (mask all output, RFC1918 → `<RFC1918>`/`<NODE-IP>`, tokens never printed) extends with a bearer-pattern rule: any `Bearer <value>` in any printed line masks as `Bearer <MASKED>` — phase 14 is the first kit whose scripts handle the token's VALUE (writing the snippet file), so the mask must cover the one value that can actually appear. The snippet file is 0600, lives in the human's home, is never committed and never pasted; `verify.sh`'s config check prints presence, never the header value.
7. **No-cluster fail-fast is a script contract, not a hope.** The coordinator runs these on the k3s host, but CI runs them with no cluster: both scripts check their environment FIRST (tools, kubeconfig, cluster reachability) and die legibly with exit 2 inside seconds — no retries, no hangs. The CI job proves it with a stub `KUBECONFIG` under a bounded timeout. Exit codes follow the kit convention: 2 = environment, 3 = gate/convergence.
8. **Receipts and the pause flow carry over.** The coordinator's `cutover.sh` + `verify.sh` runs and the human's engine-side tool call paste back sanitized into `receipts.md` (kit + task dir); **the final PR opens only after the receipts land** (the phase-13 pattern). The private bookkeeping — T-0024/T-0027 marked done in STATE.md, the count line updated, the host clone + git-pull line's retirement recorded — rides the coordinator's private merges (the usual T-0037 discipline); the public kit carries names only.

## Gotchas the kit documents

- **The generated-file trap:** `strata launch` regenerates `strata-<preset>.json` — an edit there survives nothing. Only the active launch config's preserved keys survive re-adopts (`verified-here`).
- **The Service-name trap:** any re-run of `sync-install.sh` (which pins `fullnameOverride`) renames the Service; the route's backendRef then points at a ghost and the engine's URL keeps working only because Traefik 502s, not because the server moved. Re-run phase-13's `expose.sh` with the matching `MCP_SERVICE_NAME` after ANY release re-install.
- **The curl keep-alive trap:** the desync proof is only meaningful on ONE pooled connection — three separate curl invocations may open three connections and prove nothing. One invocation, sequential URLs.
- **The engine-restart trap:** a restarted engine that still fails to reach `chudmax` usually means the name-resolution preflight item was skipped — the box's resolver, not the cluster, is the first suspect (the route's receipts are the control).

## Notes for future agents (learnings)

- **The engine's hub config contract (verified on Strata 0.1.70):** servers by `url` + `headers` work natively in `serve/mcp.py`'s HttpTransport; plain `application/json` without `Mcp-Session-Id` is accepted; 202 empty-body responses are handled. Re-adopts preserve `mcp_servers`/`mcpServers`/`mcp` in `~/.local/state/strata/launch/<preset>.json` only. This closes the MR !18 speculation recorded in the 000888 spike ("whether the fork's hub accepts the server by `url`").
- **The 0.1.1 framing fix retires the phase-13 probe workaround** — future kits against a ≥0.1.1 release can POST real bodies on 401 legs; the empty-body rule applies only to a 0.1.0-behind-Traefik release.
- **The published-package path:** `publish.yml` fires on `v*` tags only; the chart + images move together (chart 0.1.1 pins image tags 0.1.1). The v0.1.1 tag at HEAD `9dd1b67` means `oci://ghcr.io/urmanac/chudmax-mcp:0.1.1` is consumable directly — no re-publish in this phase.
- **Kit script conventions (phases 11–14):** exit 2 = environment/secrets, 3 = gate/convergence; `mask()` via a `sed -f "$MASK_FILE"` temp file (never `sed -f -` — the stdin-sharing gotcha); probe pods mount Secrets (the token never enters shell vars on the verification path); HTTPRoute waits check Accepted/ResolvedRefs (route) + Programmed (Gateway) — a route-side Programmed wait never returns.
- **Phase-15 pull-forward:** the real-engine canary (phase 15) rehearses against this exact URL shape; the web routes' TLS story (phase 15) and mTLS (phase 17) sit on the same Gateway. Nothing in this phase's URL registration assumes plaintext forever — the entry's `url` is the one value a future TLS flip edits.
