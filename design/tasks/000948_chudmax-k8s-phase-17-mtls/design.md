# Design: Enable SPIFFE mTLS on the Flux Artifact Fetch Path

## Architecture

```
                         ┌─ SPIRE (helm: spire-crds + spire, ns spire-system/spire-crds)
                         │  spire-server + spire-agent DaemonSet + spiffe-csi-driver
                         │  ClusterSPIFFEIDs (className spire-system-spire):
                         │    flux-source-watcher  → spiffe://<td>/ns/flux-system/sa/source-watcher
                         │    chudmax-fetcher      → spiffe://<td>/ns/chudmax-releases/sa/<chart SA>
                         │  (chart's default ClusterSPIFFEID disabled — least privilege)
                         │
  fetcher sidecar ───────┼── X509-SVID via Workload API UDS
  (chudmax-releases)     │   (CSI volume csi.spiffe.io → /spiffe-workload-api/spire-agent.sock,
   pod label             │    env SPIFFE_ENDPOINT_SOCKET, RFC-0014 contract)
   spiffe.io/identity    │
   "true" (tls only)     ▼
   https://source-watcher.flux-system.svc.cluster.local./…   ← scheme rewritten in memory
        │  Service: http :80 → :9090  +  https :443 → :9090 (PR #6149 shape)
        ▼
  source-watcher pod :9090 — TLS-REQUIRED once --authorized-artifact-client-spiffe-id
  (pod label app=source-watcher selects the ClusterSPIFFEID)  is set; server validates the
  fetcher's SVID against the authorized ID; log "artifact server will use inter-controller
  mTLS via SPIFFE"; certless/wrong-identity clients die at the TLS handshake.
```

## Verified upstream facts (RFC-0014 + Flux v2.10, all checked during planning)

| Fact | Source |
|---|---|
| Server gate: repeatable `--authorized-artifact-client-spiffe-id=<id-or-prefix>` on source-watcher/source-controller; presence gates the feature ("not all types of traffic need to be enabled together") | flux2 `rfcs/0014-…/README.md` + e2e `tests/inter-ctrl-spiffe-mtls/run.sh` |
| Client SVID: env `SPIFFE_ENDPOINT_SOCKET=unix:///spiffe-workload-api/spire-agent.sock`, CSI volume `driver: csi.spiffe.io` mounted at `/spiffe-workload-api` readOnly, pods labeled `spiffe.io/identity: "true"` | same e2e run.sh (COMMON_PATCH) |
| URL migration is stateless: clients rewrite `http://`→`https://` in memory; `.status.artifact.url` unchanged | RFC-0014 "Artifact Server mTLS Migration" |
| Service gains named `https` port **443 → targetPort `http`** (pod :9090); the SAME pod port serves TLS when gated | flux2 PR #6149 (checked the diff) |
| SPIRE: `spiffe/spire-crds` 0.6.1 (ns spire-crds) + `spiffe/spire` 0.30.3 (ns spire-system) with sets `global.spire.trustDomain`, `global.spire.namespaces.create=true`, `spire-server.controllerManager.enabled=true`, `spire-server.controllerManager.identities.clusterSPIFFEIDs.default.enabled=false`, `spire-agent.sds.enabled=true`, `spiffe-csi-driver.enabled=true`, `spiffe-oidc-discovery-provider.enabled=false` | e2e workflow + run.sh (pinned versions) |
| ClusterSPIFFEID shape: `className: spire-system-spire`, `spiffeIDTemplate: "spiffe://<td>/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}"`, `podSelector` + `namespaceSelector: kubernetes.io/metadata.name` | e2e `manifests/spire.yaml` |
| Startup proof log: "artifact server will use inter-controller mTLS via SPIFFE" (server side); "artifact fetcher will use …" (client side) | e2e assert_log |
| Negative proof: curl without SVID → handshake failure; server log "http: TLS handshake error" containing "client didn't provide a certificate" | e2e expect_tls_rejection + wait_podinfo_handshake_error |
| Fetcher TLS opt-in point: `fetch.WithTLSConfig(*tls.Config)` on `fluxcd/pkg/http/fetch` ArchiveFetcher | local module cache v0.32.0 |

## Key decisions

- **D1 — SPIRE helm charts, not cert-manager-csi-driver-spiffe.** RFC-0014's
  contract is the SPIFFE Workload API UDS (`SPIFFE_ENDPOINT_SOCKET`) with
  automatic rotation; cert-manager's SPIFFE CSI driver writes static cert files
  at pod start and serves no Workload API, so it cannot back the RFC contract.
  SPIRE (server + agent + spiffe-csi-driver) is also exactly what Flux's own
  e2e exercises, pinning the same chart versions.
- **D2 — Minimal blast radius.** Only source-watcher's artifact HTTP server gets
  the mTLS gate, and only the fetcher's identity is authorized. source-controller,
  kustomize/helm/notification controllers, the events path, Traefik, Prometheus
  (metrics on `http-prom` :8080 — a different port), and Strata stay untouched.
  source-watcher's own upstream fetch (ArtifactGenerator → GitRepository artifact
  from source-controller) stays plain HTTP because its *client-side* gate flag
  (`--authorized-artifact-server-spiffe-id`) is deliberately NOT set. On this
  cluster the fetcher is the sole consumer of source-watcher's artifacts
  (`k8s/repo-sync` has no Kustomization/HelmRelease sourceRef to it), so
  least-privilege (authorize ONLY the fetcher) is also complete.
- **D3 — Fetcher opt-in (backwards compatible).** New flags on both modes:
  `--mtls` (bool, default off), `--spiffe-socket` (default: `$SPIFFE_ENDPOINT_SOCKET`,
  else `unix:///spiffe-workload-api/spire-agent.sock`), `--spiffe-server-id`
  (required with `--mtls`; exact ID or trailing-slash prefix, RFC-0014 semantics).
  When enabled: rewrite the artifact URL scheme `http://`→`https://` in memory
  (port untouched → :443 → Service https → pod :9090 TLS), build a TLS client
  config from a `go-spiffe/v2` X509Source (own SVID + trust bundle) with an
  authorizer for the server ID, and pass it via `fetch.WithTLSConfig`. Digest
  verification, retries, caps: unchanged. The X509Source is opened once per
  process (watch mode) and closed on shutdown; `fetch` mode opens/uses/closes.
- **D4 — Testable seam.** The TLS config assembly is a thin pure function
  `clientTLSConfig(cert, key, bundle, authorizedServerID)`; the socket-backed
  X509Source is a separate thin wrapper. Unit tests run an in-process TLS server
  with a synthetic URI-SAN cert and prove the handshake matrix (no client cert →
  refuse; unauthorized SVID → refuse; authorized SVID → fetch OK), plus URL
  rewrite and flag-validation tests — no SPIRE needed in CI.
- **D5 — Chart opt-in.** `fetcher.tls.{enabled:false, spiffeSocket,
  serverSpiffeID}`; when enabled the deployment template adds the pod label
  `spiffe.io/identity: "true"`, the CSI volume + mount, the env, and the three
  args; image tag bumps to 0.2.0 (chart version bumped too). Default render is
  byte-equivalent to today's.
- **D6 — Enablement order (live).** (1) SPIRE up; (2) ClusterSPIFFEIDs applied;
  (3) Service https port ensured (idempotent skip if already present in gotk
  2.10.1); (4) HelmRelease values upgrade → new fetcher (mTLS) rolls — it retries
  against the still-plain server, previous revision keeps serving; (5) source-watcher
  patched (env/CSI/label/flag) → rolls → next fetcher resync succeeds over mTLS.
  Transient staleness window is accepted (AC/requirements OQ3); `/data/current`
  always serves a complete tree.
- **D7 — Negative test placement.** The unauthorized pod runs in the fetcher's
  namespace with the fetcher's own pod labels (so any NetworkPolicy that admits
  the fetcher admits it), the CSI socket mounted, but NO ClusterSPIFFEID selects
  it → no SVID → curl to the https artifact URL fails at the handshake. If a
  network policy blocks it first (timeout), verify.sh fails with an explicit
  "network refused before TLS" message — the honest failure mode.
- **D8 — Kit conventions** (phase-11..15a precedent): install.sh/verify.sh are
  rerunnable, fail fast with no cluster (exit 2 env, 3 gate/convergence, 4
  receipt), print facts not values; env contract: `TRUST_DOMAIN` (default
  `chudmax.scratch`), `FLUX_NS`, `RELEASE_NS`, `FETCHER_SPIFFE_ID` (default
  `spiffe://<td>/ns/<RELEASE_NS>/sa/chudmax-mcp`, overridable for the live SA
  name), `CHART_VERSION` (0.2.0), `WAIT_TIMEOUT`. Receipts into `receipts.md`,
  sanitized by construction.
- **D9 — Honest framing.** NetworkPolicies stay (defense in depth); mTLS closes
  the *identity* gap (any reachable pod can no longer plain-HTTP the artifact).
  The scripts prove the mTLS sync, the handshake refusal, and the untouched
  boundary — not SPIRE HA, federation, or multi-cluster trust (none exist here).

## Codebase notes / learnings for implementers

- The fetcher is the only new Go code in the k8s plan (T-0037 phase 2); `coreFlags`
  parses args BEFORE reading values (locked by a regression test — keep that order
  when adding the three flags).
- The chart's fetcher container gets its kube credentials from a projected
  `sa-token` volume with pod-level automount OFF — the SPIFFE socket is a separate
  CSI volume; do not touch the token wiring.
- The ExternalArtifact URL is `http://source-watcher.<ns>.svc.cluster.local./…`
  (no port; trailing dot is fine for TLS). The chart's egress policy targets the
  backend port 9090 — after enabling the gate BOTH Service ports still map to pod
  :9090, so the policy needs no change.
- CI already runs per-phase jobs in `placement-validate.yml`; mirror the phase-15a
  job's structure (tool installs, bash -n/shellcheck, fail-fast env gate, kubeconform
  strict renders, RFC1918 + bearer hygiene greps).
- The fetcher `watch` mode's ExternalArtifact RBAC (get/watch) is unchanged; the
  Workload API access needs no RBAC (CSI-mounted UDS).
- source-watcher v2.3.1's shipped Service manifest has ONLY `http :80` — the
  `https :443` port comes from the flux2 base kustomizations (post-#6149), so
  verify it on the live cluster and let install.sh add it idempotently if absent.
