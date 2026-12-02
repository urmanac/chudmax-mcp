# The phase-14 live-fire receipts (sanitized — paste-safe)

Every claim here is `verified-here` (the coordinator's + the human's live-fire
run on the named k3s host + the Strata engine, 2026-12-01) — **verify.sh
exited 0 on the very first try**. Strictly sanitized: zero RFC1918/WAN
addresses, zero credential values, zero private ticket subjects — the kit's
mask rules held end-to-end. The committed copy rides the PR in the kit
(`k8s/placement/phase-14/receipts.md`); the full-fidelity record lives in the
private deployment record.

## 1. The v0.1.1 publish + the live upgrade (the upgrade receipts)

- Tagged `v0.1.1` on `urmanac/chudmax-mcp` (main @ `9dd1b67`); `publish.yml`
  run 46788353929 succeeded 3/3 (chart 16s, tickets-image 28s, fetcher-image
  2m35s) with keyless cosign sign + verify.
- Anonymous credential-free GHCR pulls verified:
  - `ghcr.io/urmanac/chudmax/tickets-mcp:0.1.1` (sha256:ed7f5651…)
  - `ghcr.io/urmanac/chudmax/fetcher:0.1.1` (sha256:216d1bd3…)
  - `oci://ghcr.io/urmanac/chudmax-mcp:0.1.1` (sha256:14b33b82…)
- Upgraded `chudmax-releases/chudmax-mcp` via `helm upgrade chudmax-mcp
  oci://ghcr.io/urmanac/chudmax-mcp --version 0.1.1 -n chudmax-releases
  --reset-then-reuse-values --wait` — confirming live that **`--reuse-values`
  kept the 0.1.0 image tags while `--reset-then-reuse-values` rolled BOTH
  containers cleanly onto :0.1.1**, preserving `server.auth.enabled=true`,
  `secretName=chudmax-mcp-auth`, the Service name `chudmax-mcp-chudmax-mcp`,
  and the networkPolicy overrides.

## 2. The human edit + the Strata restart (the cutover receipts)

- **The T-0023 confirmation, live:** editing
  `~/.local/state/strata/launch/<preset>.json` was **overwritten back to
  stdio on `strata launch`**; editing the real model install records
  (`~/.local/share/strata/install/strata-inkling-2-mini-sq-10.json` and
  `strata-q2_0.json`, chmod 600, `.bak-phase14` backups) **persisted cleanly
  across `strata launch`**.
- Host name resolution: `chudmax` already resolved to 127.0.1.1 locally (no
  `/etc/hosts` edit needed).
- Process check after the restart: **zero stdio `ticket_mcp.py` child
  processes under Strata**; the only `ticket_mcp.py` running on the host is
  UID 65532 inside the `chudmax-mcp:0.1.1` pod.

## 3. verify.sh — the full live-fire output (exit 0, first try)

- AUTH GATE: passed (`--bearer-token-file` + Secret `chudmax-mcp-auth`).
- IMAGE receipt: every container runs `:0.1.1` (fetcher:0.1.1,
  tickets-mcp:0.1.1).
- Route & Gateway: `chudmax-tickets` Accepted + ResolvedRefs (Host: `chudmax`,
  `/mcp` → `chudmax-mcp-chudmax-mcp:8080`); `chudmax-gateway` Programmed.
- **The desync proof (one pooled curl connection with `--next`):**
  DESYNC-1:200 (bearer with JSON body) · DESYNC-2:401 (headerless with JSON
  body — `Connection: close`) · **DESYNC-3:200 (the immediate next bearer
  request — the 0.1.1 fix proven)**.
- The hostname + auth boundary at 0.1.1 (full JSON bodies — the empty-body
  workaround retired): HTTP-A (raw-IP POST /mcp) → **404** (Traefik's);
  HTTP-A2 (Host: wrong.invalid) → **404**; HTTP-B (Host: chudmax headerless
  WITH BODY) → **401**; HTTP-C (bearer) → **200 + TICKETS-BODY:yes**; HTTP-D
  (GET /) → **404**.
- Webhook coexistence: **HTTP-W:400** (still attached, fail-closed).
- Route inventory: **exactly two routes** attach to `chudmax-gateway`
  (`chudmax-releases/chudmax-tickets`, `flux-system/flux-webhook-receiver`).
- Pod-move survival drills at 0.1.1: pre-drill — Traefik `/ping` answered on
  127.0.0.1:9000; drill 1/2 (the Traefik pod deleted → rolled out):
  HTTP-B:401, HTTP-C:200 — PASSED (0 manual fixes); drill 2/2 (the
  chudmax-mcp pod deleted → rolled out): HTTP-B:401, HTTP-C:200 — PASSED
  (0 manual fixes).
- Config check: the model install record
  (`<HOME>/.local/share/strata/install/strata-inkling-2-mini-sq-10.json`)
  **CONFIG-JSON:valid** (`chudmax-tickets` under `mcp_servers` with url +
  `Authorization: Bearer <MASKED>`).

## 4. The engine-side tool call (the cutover's final proof)

- Inside a live **Strata 0.1.70 chat session on the host** (Inkling-2-Mini
  SQ-10), calling `chudmax-tickets` `repo_facts` through Strata's native
  HttpTransport returned artifact provenance **directly from the Kubernetes
  pod** instead of the host git clone:
  - source: externalartifact `chudmax-releases/chudmax-tickets`
  - revision: `latest@sha256:faa31b90…`
  - origin revision: `main@sha1:6912d44…`
  - "source: artifact.json beside the tree, reread through the current
    symlink on every call; no git was asked"
- **MR !18's fork-hub compatibility is confirmed end-to-end live.** This
  closes **T-0024** (freshness) and **T-0027** (scheduled sync) in the private
  repo's bookkeeping (the coordinator's merge records them; the host clone +
  the git-pull line leave the ticket path).

## Honest framing

**Proven** (all `verified-here`, 2026-12-01): the release on 0.1.1 (the image
receipt + the upgrade receipt), the desync fix through the Gateway
(200/401/200 on ONE pooled connection), the boundary re-proven with bodies,
the webhook coexistence, the exactly-two route inventory, pod-move survival at
0.1.1, the install-record registration (shape + perms), and the ENGINE-SIDE
tool call through the restarted engine's hub — **the cutover is LIVE**.
**Not in scope here:** node-loss survival (the MetalLB/BGP trade, phase 20+);
TLS on :443 (phase 15); mTLS (phase 17).
