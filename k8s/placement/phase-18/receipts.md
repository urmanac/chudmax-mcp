# Phase 18 live-fire receipts (sanitized — 100% PASS)

Executed on the live single-node k3s cluster (2026-12-02 UTC) against `urmanac/chudmax-mcp` `main@0f4d9a49d0cf402297c965e04a5502e9d58fe662` and the published, cosign-signed `0.2.0` / `0.1.0` GHCR images. All receipts carry public refs, tags, digests, and commit SHAs only — zero RFC1918 IPs, zero credentials.

## Credential & branch-protection fence

- Dedicated SSH deploy key (`flux-chudmax-image-automation`, read-write) registered on `urmanac/chudmax-mcp` and stored exclusively in `Secret flux-system/chudmax-mcp-push-auth` (keys `identity`, `identity.pub`, `known_hosts`); temporary local key files deleted immediately after apply.
- GitHub repository ruleset `protect-main-no-force-push` enforces `deletion`, `non_fast_forward`, and `pull_request` (`required_approving_review_count: 0`, `bypass_actors: []`) on `refs/heads/main`, physically preventing any direct push to `main` even with a write-enabled deploy key.
- Data-path isolation verified: `Secret chudmax-releases/chudmax-repo-auth` (read-only deploy key for private `chudmax-source`) remained untouched (`identity`, `identity.pub`, `known_hosts`).

## Sanitized `verify.sh` receipts (`exit 0` — `PASS`)

1. **Image automation controllers (`flux-system`):**
   - `image-reflector-controller`: `1/1 Running`
   - `image-automation-controller`: `1/1 Running`
2. **Anonymous GHCR scans (`ImageRepository`):**
   - `chudmax-fetcher`: `Ready=True`, 3 tags scanned at `2026-12-02T15:22:46Z` (`ghcr.io/urmanac/chudmax/fetcher`)
   - `chudmax-tickets-mcp`: `Ready=True`, 3 tags scanned at `2026-12-02T15:22:46Z` (`ghcr.io/urmanac/chudmax/tickets-mcp`)
   - `chudmax-web`: `Ready=True`, 1 tag scanned at `2026-12-02T15:22:46Z` (`ghcr.io/urmanac/chudmax/web`)
3. **Semver policy resolution (`>=0.1.0 <1.0.0`, prereleases excluded):**
   - `ImagePolicy chudmax-fetcher`: `ghcr.io/urmanac/chudmax/fetcher:0.2.0`
   - `ImagePolicy chudmax-tickets-mcp`: `ghcr.io/urmanac/chudmax/tickets-mcp:0.2.0`
   - `ImagePolicy chudmax-web`: `ghcr.io/urmanac/chudmax/web:0.1.0`
4. **Live `ImageUpdateAutomation` commit on `review/image-updates` (`main` untouched):**
   - `ImageUpdateAutomation chudmax-image-updates`: `Ready=True`, `lastAutomationRunTime=2026-12-02T15:22:58Z`, `lastPushCommit=b86a1978175ffd58c1bcddce163647c50421f6b4`
   - Anonymous `git ls-remote https://github.com/urmanac/chudmax-mcp.git refs/heads/review/image-updates` resolved `b86a1978175ffd58c1bcddce163647c50421f6b4` (`tip == lastPushCommit`), while `origin/main` remained at `0f4d9a49d0cf402297c965e04a5502e9d58fe662`.
   - Bot commit author: `chudmax-flux-bot <flux-bot@chudmax.invalid>`, updating `k8s/image-automation/values-image-policy.yaml` (`fetcher: 0.1.0 -> 0.2.0`, `tickets-mcp: 0.1.0 -> 0.2.0`).
5. **Live-fire observation for human review:**
   - Because `spec.update.path` is `./k8s/image-automation`, Flux's recursive Setters walker also bumped `k8s/image-automation/rehearsal/values-fixture.yaml` alongside `values-image-policy.yaml`. Keeping `review/image-updates` behind human PR review caught this immediately without disturbing `main` or CI rehearsal fixtures (future cleanup: move `values-image-policy.yaml` into a dedicated subdirectory or strip markers from the rehearsal fixture).
6. **Boundary intact:**
   - `Gateway flux-system/chudmax-gateway`: `Programmed=True`
   - `HTTPRoute chudmax-releases/chudmax-tickets`: `Accepted=True`, `ResolvedRefs=True`
   - `HTTPRoute flux-system/flux-webhook-receiver`: `Accepted=True`, `ResolvedRefs=True`
   - `GitRepository chudmax-releases/chudmax-source`: `Ready=True`
   - `GitRepository flux-system/chudmax-mcp-push`: `Ready=True` (`main@sha1:0f4d9a49d0cf402297c965e04a5502e9d58fe662`).
