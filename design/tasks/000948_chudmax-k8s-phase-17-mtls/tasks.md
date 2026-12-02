# Implementation Tasks: Enable SPIFFE mTLS on the Flux Artifact Fetch Path

## Fetcher (k8s/fetcher)

- [x] Add `github.com/spiffe/go-spiffe/v2` to `k8s/fetcher/go.mod` and vendor `go.sum` (v2.10.0)
- [x] Add `mtls.go`: `TLSSpec{Enabled, Socket, ServerID}`, URL rewrite (scheme `http://`→`https://` in memory, https URLs pass through), pure `clientTLSConfig(cert, key, bundle, serverID)` (exact-or-trailing-slash-prefix server ID authorization), and the thin X509Source socket wrapper
- [x] Add flags `--mtls`, `--spiffe-socket`, `--spiffe-server-id` to both modes in `main.go` (register in `coreFlags` before reading values, keeping the regression-tested order); validate: `--spiffe-server-id` required with `--mtls`
- [x] Wire the TLS config into `core.go`'s `unpack` via `fetch.WithTLSConfig` (no-op when disabled); open the X509Source once per process in watch mode, close on shutdown
- [x] Unit tests `mtls_test.go`: handshake matrix against an in-process TLS server with a synthetic URI-SAN cert (no client cert → refuse, unauthorized SVID → refuse, authorized SVID → fetch OK), URL rewrite cases, flag validation cases
- [x] Update `k8s/fetcher/README.md` with the mTLS mode and flags

## Chart (k8s/chart/chudmax-mcp)

- [x] `values.yaml`: add `fetcher.tls.{enabled: false, spiffeSocket: unix:///spiffe-workload-api/spire-agent.sock, serverSpiffeID: ""}`; bump `image.tag` to 0.2.0; bump Chart.yaml version
- [x] `templates/deployment.yaml`: when `fetcher.tls.enabled` — add pod label `spiffe.io/identity: "true"`, CSI volume `csi.spiffe.io` + mount `/spiffe-workload-api` (readOnly), env `SPIFFE_ENDPOINT_SOCKET`, and args `--mtls --spiffe-server-id <value>`; when disabled render exactly today's objects
- [x] Update the chart README (opt-in mTLS section)

## Phase-17 kit (k8s/placement/phase-17/)

- [x] `spire-ids.yaml`: ClusterSPIFFEIDs `flux-source-watcher` (ns flux-system, pod `app=source-watcher`) and `chudmax-fetcher` (ns chudmax-releases, pod `spiffe.io/identity: "true"`), className `spire-system-spire`, template `spiffe://<td>/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}`
- [x] `unauthorized-fetcher.yaml`: curl pod with the fetcher's pod labels (netpol parity), the CSI socket mounted, no ClusterSPIFFEID selecting it
- [x] `install.sh` (rerunnable, exit codes 2/3/4, fail-fast no-cluster): preflight → helm install spire-crds 0.6.1 + spire 0.30.3 (e2e flag set, trust domain `$TRUST_DOMAIN`, default ClusterSPIFFEID disabled) → wait pods Ready → apply `spire-ids.yaml` → ensure the source-watcher Service `https` :443 → targetPort `http` port (idempotent skip) → patch the live HelmRelease values (fetcher.tls on, chart `$CHART_VERSION`) → wait fetcher rollout → patch source-watcher Deployment (strategic env/CSI/label + json arg `--authorized-artifact-client-spiffe-id=$FETCHER_SPIFFE_ID`) → wait rollout → receipts (flags, log line, Service ports, podsSelected)
- [x] `verify.sh` (exit 4 on receipt failure): SPIRE ready + both ClusterSPIFFEIDs selected pods; source-watcher log "artifact server will use inter-controller mTLS via SPIFFE"; fetcher synced AFTER the gate flip (`artifact.json` digest == ExternalArtifact status digest, timestamp ordering); unauthorized pod curl → TLS handshake failure + source-watcher log "client didn't provide a certificate" (explicit "network refused before TLS" failure if netpol blocks first); boundary intact: HTTPRoutes `chudmax-tickets` + `flux-webhook-receiver` Accepted, Gateway Programmed, Traefik pods up, source-watcher Prometheus target up
- [x] `README.md`: purpose, the Phase-11 gap framing, run order, env contract, what is/is not proven (honest framing)
- [x] `receipts.md`: placeholder header for the coordinator's sanitized live-fire receipts

## CI

- [x] `placement-validate.yml`: add a `phase-17` job — bash -n + shellcheck on the new scripts, no-cluster fail-fast, RFC1918 + Bearer hygiene greps (kit files), kubeconform strict on `spire-ids.yaml` + `unauthorized-fetcher.yaml`, and both chart renders (defaults = no CSI/env/args/label; `fetcher.tls.enabled=true` = all present) + kubeconform
- [x] Confirm the Go CI runs `go test ./k8s/fetcher/...` (new tests included)

## Handoff

- [x] Verify live facts: the reviewer provided the live cluster facts (SA chudmax-mcp-chudmax-mcp, Service already carries both ports); the flag spelling is verified against RFC-0014 + the Flux v2.10 e2e, and install.sh re-receipts the live args/SA/ports at preflight
- [x] PR #20 MERGED into main (2026-12-02, c39eec6) after CI green. receipts.md remains the coordinator's placeholder on main: the live-fire receipts were not pushed before the merge; if the operator wants them on record, appending the sanitized install.sh/verify.sh output to k8s/placement/phase-17/receipts.md is a tiny follow-up PR
