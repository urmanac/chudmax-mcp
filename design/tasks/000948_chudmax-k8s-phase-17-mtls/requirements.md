# Requirements: Enable SPIFFE mTLS on the Flux Artifact Fetch Path

T-0037 phase 17: enable Flux v2.10 native SPIFFE-based mTLS (RFC-0014) on the
live scratch k3s cluster so the artifact fetch path — source-watcher's artifact
server (:9090, TLS-gated) ← the chudmax-mcp fetcher sidecar — requires
cryptographic workload identity (X.509 SVIDs), closing the gap honestly
documented in Phase 11 (on this cluster anyone on the pod network could plain-HTTP
the artifact URL; NetworkPolicy narrows reachability but grants no identity).

## User Stories

1. **Authorized sync over mTLS.** As the cluster operator, I want the fetcher
   sidecar to authenticate to source-watcher with its SPIFFE X.509-SVID so the
   ExternalArtifact `chudmax-tickets` sync works only for the authorized workload.
2. **Unauthorized clients refused at the handshake.** As the cluster operator, I
   want a pod without a valid/authorized SPIFFE SVID to be refused at the TLS
   handshake when fetching from `source-watcher:9090`, so artifact distribution
   is identity-gated, not just network-gated.
3. **Fully opt-in.** As a developer running default chart/kind/helm CI, I want
   the fetcher's mTLS support flag-off by default so every existing test stays
   green without SPIRE.
4. **Clean live-fire runbook.** As the coordinator, I want rerunnable
   install/verify scripts with sanitized receipts that leave the Gateway routes
   (flux-webhook-receiver, chudmax-tickets), hostNetwork Traefik, and Prometheus
   scraping untouched.

## Acceptance Criteria

- **AC1 (authorized proof):** with mTLS enabled on both ends, the fetcher sidecar
  syncs ExternalArtifact `chudmax-tickets`: `/data/current/artifact.json` carries
  the digest currently in the ExternalArtifact's status, unpacked after the
  source-watcher gate flip; the fetcher pod args show the mTLS flags.
- **AC2 (unauthorized proof):** a test pod (same reachability to :9090 as the
  fetcher, socket mounted, but not selected by any ClusterSPIFFEID → no SVID)
  fails to fetch at the TLS handshake (curl error, not HTTP status), and
  source-watcher logs a TLS handshake error naming the missing client certificate.
- **AC3 (opt-in default):** `helm template` with default values renders exactly
  today's objects (no CSI volume, no SPIFFE env/args, no identity label); the
  fetcher's Go unit tests pass, including the new mTLS handshake matrix.
- **AC4 (server gate):** source-watcher's Deployment carries the env + CSI mount
  + `--authorized-artifact-client-spiffe-id=<fetcher identity>`; the Service has
  the named `https` port 443 → targetPort `http` (:9090); the log line
  "artifact server will use inter-controller mTLS via SPIFFE" is present.
- **AC5 (boundary intact):** verify receipts show HTTPRoutes `chudmax-tickets` +
  `flux-webhook-receiver` Accepted, Gateway `chudmax-gateway` Programmed, Traefik
  pods up, and the source-watcher Prometheus target up.
- **AC6 (CI):** a `phase-17` job in `placement-validate.yml` passes: bash -n +
  shellcheck on the new scripts, no-cluster fail-fast, RFC1918 and Bearer hygiene
  greps, kubeconform on the kit manifests and both chart render variants.
- **AC7 (hygiene):** receipts are sanitized by construction (RFC1918 →
  `<RFC1918>`, no token/bearer values, codes + facts only).

## Scope

In `urmanac/chudmax-mcp`: opt-in mTLS support in `k8s/fetcher` (+ Go unit tests),
opt-in values/wiring in `k8s/chart/chudmax-mcp`, and the `k8s/placement/phase-17/`
kit (README.md, install.sh, verify.sh, ClusterSPIFFEID manifests, unauthorized-pod
manifest, receipts placeholder) plus the CI job. Out of scope: source-controller
and the other Flux controllers stay plain-HTTP (the RFC gates traffic types
independently); no changes to `k8s/repo-sync`, the Gateway routes, Strata :8080,
or the monitoring stack.

## Open Questions

Resolved at review (2026-12-02, with live-cluster facts): the source-watcher
Service ALREADY carries both ports (idempotent check kept); the deployed
fetcher SA is `chudmax-mcp-chudmax-mcp` (the default `FETCHER_SPIFFE_ID`);
the live mcp install is a DIRECT Helm release — install.sh upgrades it via
`helm upgrade --reset-then-reuse-values` (not a Flux HelmRelease patch); and
the published 0.2.0 chart/image only exist after merge+tag, so install.sh
takes `CHART_REF`/`FETCHER_IMAGE` rehearsal overrides. The transient
enablement window (requirements story 3's ordering) is accepted as designed.

Still open:

1. The request cites `kubernetes/phases.md` for the phase-17 plan, but no such
   file exists in the local clone (the phase trail lives in
   `k8s/placement/phase-N/README.md`s). Should the phase-17 README follow the
   per-phase convention (assumed), and is a `phases.md` update expected
   somewhere?
2. Trust domain value for the scratch cluster (default proposal:
   `chudmax.scratch`) — any stable string works; confirm preference.
3. Is the certless negative test sufficient, or is the stronger "valid but
   unauthorized SVID is also refused" variant (impostor ClusterSPIFFEID + a
   SPIFFE-aware impostor client) required as part of AC2? (Documented as a
   follow-up in the phase-17 README; the certless refusal is implemented.)
