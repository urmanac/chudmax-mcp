# Phase 17 live-fire receipts (sanitized — 100% PASS)

Executed on the live single-node k3s scratch cluster (2026-12-02 UTC) against
the published, cosign-signed `v0.2.0` artifacts (`oci://ghcr.io/urmanac/chudmax-mcp:0.2.0`,
`ghcr.io/urmanac/chudmax/fetcher:0.2.0`, `publish.yml` run `46905604035`). All
receipts carry public SPIFFE IDs, digests, statuses, and error codes only — zero
RFC1918 IPs, zero credentials.

## Live-fire catches folded into this kit

1. **Rollout ordering (Step 4 -> Step 5):** upgrading `chudmax-mcp` with `--mtls` and `--wait` before flipping `source-watcher` to mTLS deadlocks a fresh pod waiting for `/data/current/artifact.json`; moved `rollout status` + `wait_spiffeid chudmax-fetcher` after Step 5 flips `source-watcher`.
2. **Live Deployment name & distroless fetcher container:** live Deployment is `chudmax-mcp-chudmax-mcp`; `/data/current/artifact.json` is read from `-c server` (which mounts `/data` and ships `cat`).
3. **Negative pod numeric UID:** `curlimages/curl:8.10.1` has non-numeric user `curl_user`, rejected by `runAsNonRoot: true` until `runAsUser: 100` was added to `unauthorized-fetcher.yaml`.
4. **Boundary check fixes:** `HTTPRoute chudmax-tickets` lives in `chudmax-releases` (not `flux-system`); Prometheus `source-watcher` target matches on `.labels.pod`; ISO-8601 timestamps parsed via `python3` for GNU/BSD portability.

## Sanitized `verify.sh` receipts (`exit 0` — `ALL PHASE-17 RECEIPTS PASSED`)

1. **SPIRE + least-privilege identities (`spire-crds 0.6.1`, `spire 0.30.3`, trust domain `chudmax.scratch`, default `ClusterSPIFFEID` disabled):**
   - `spire-server-0`, `spire-agent`, `spire-spiffe-csi-driver`: all Ready
   - `ClusterSPIFFEID flux-source-watcher`: `podsSelected=1` -> `spiffe://chudmax.scratch/ns/flux-system/sa/source-watcher`
   - `ClusterSPIFFEID chudmax-fetcher`: `podsSelected=1` -> `spiffe://chudmax.scratch/ns/chudmax-releases/sa/chudmax-mcp-chudmax-mcp`
2. **mTLS gate active on both ends:**
   - `source-watcher` args carry `--authorized-artifact-client-spiffe-id=spiffe://chudmax.scratch/ns/chudmax-releases/sa/chudmax-mcp-chudmax-mcp`
   - `source-watcher` logged: `artifact server will use inter-controller mTLS via SPIFFE`
   - `fetcher:0.2.0` args carry `--mtls` and `--spiffe-server-id=spiffe://chudmax.scratch/ns/flux-system/sa/source-watcher`
3. **Authorized proof (live mTLS artifact sync):**
   - Digest `sha256:faa31b90ba3560a02454f7dd41748be7d4590eb21f935e6abddd8366579b3bda` synced over mTLS (`unpacked 2026-12-02T14:48:37Z >= gate flip 2026-12-02T14:47:44Z`)
   - Recorded URL: `https://source-watcher.flux-system.svc.cluster.local./externalartifact/chudmax-releases/chudmax-tickets/3961359086.tar.gz` (in-memory `http:// -> https://` rewrite verified)
4. **Negative proof (SVID-less pod refused at TLS 1.3 handshake):**
   - `chudmax-unauthorized-fetcher` (identical NetworkPolicy labels, no SPIFFE SVID) refused with `rc 56`: `OpenSSL SSL_read: error:0A00045C:SSL routines::tlsv13 alert certificate required`
   - `source-watcher` logged: `client didn't provide a certificate`
   - Temporary pod cleaned up immediately after verification
5. **Boundary intact:**
   - `HTTPRoute chudmax-releases/chudmax-tickets`: `Accepted=True`
   - `HTTPRoute flux-system/flux-webhook-receiver`: `Accepted=True`
   - `Gateway flux-system/chudmax-gateway`: `Programmed=True`
   - Traefik pods ready; Prometheus `source-watcher` scrape target `up`.
