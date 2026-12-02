# k8s/placement/phase-17 — SPIFFE mTLS for the artifact fetch path

T-0037 phase 17: enable Flux v2.10 native SPIFFE-based mTLS (RFC-0014) on the
live single-node k3s scratch cluster (Flux v2.10.1, source-watcher v2.3.1 in
flux-system), so the artifact fetch path — source-watcher's artifact HTTP
server (pod :9090, served through Service :80 AND the named `https` :443) ←
the chudmax-mcp fetcher sidecar — requires cryptographic workload identity
(X.509 SVIDs). Spec: helix-specs `design/tasks/000948_chudmax-k8s-phase-17-mtls/`.

**The gap this closes (the phase-11 honesty):** on this cluster the artifact
URL was plain HTTP — any pod that could REACH source-watcher:9090 could fetch
the artifact; the NetworkPolicies narrow reachability but grant no identity.
Phase 17 moves the enforcement into TLS: the server refuses every client that
does not present a valid, AUTHORIZED SVID — at the handshake, before any
HTTP. The policies stay (defense in depth); identity is the new gate.

**Live cluster facts (verified 2026-12-02):** Service `flux-system/source-watcher`
ALREADY carries both ports (http 80→`http`, https 443→`http` — Flux v2.10.1
shipped PR #6149 out of the box; install.sh keeps the idempotent check); the
deployed chudmax-mcp ServiceAccount in chudmax-releases is
`chudmax-mcp-chudmax-mcp` (the default `FETCHER_SPIFFE_ID`); the live
chudmax-mcp is a DIRECT Helm release (`helm upgrade chudmax-mcp
oci://ghcr.io/urmanac/chudmax-mcp …`), NOT a Flux HelmRelease — install.sh
upgrades it with `--reset-then-reuse-values` exactly like the operator does.

## What install.sh does (rerunnable)

```
preflight (tools → kubeconfig → reachability; receipts: the live SA name, Service ports)
1. SPIRE: helm spire-crds 0.6.1 (ns spire-crds) + spire 0.30.3 (ns spire-system),
   trust domain $TRUST_DOMAIN, the chart's DEFAULT ClusterSPIFFEID disabled
   (least privilege), spiffe-csi-driver on — the Flux v2.10 e2e's exact set
2. the two ClusterSPIFFEIDs (spire-ids.yaml): flux-source-watcher
   (pod app=source-watcher) + chudmax-fetcher (pod spiffe.io/identity="true");
   wait podsSelected > 0 for source-watcher's
3. the Service https :443 → targetPort http (idempotent skip — already live)
4. the mcp release upgrade (fetcher rolls FIRST: mTLS on; it retries against
   the still-plain server — /data/current keeps serving the previous complete
   tree) — helm upgrade --reset-then-reuse-values, wait rollout, wait the
   fetcher identity to be minted
5. the source-watcher gate: strategic patch (env SPIFFE_ENDPOINT_SOCKET + the
   CSI volume/mount — NO pod label needed: the ClusterSPIFFEID selects
   app=source-watcher) + the idempotent json arg
   --authorized-artifact-client-spiffe-id=$FETCHER_SPIFFE_ID; wait rollout;
   receipt the gate log line "artifact server will use inter-controller mTLS
   via SPIFFE"
```

The enablement order (fetcher first, gate second) is deliberate: at every
instant each side either works or retries — and the served tree is never
half-swapped (the fetcher's atomic symlink contract, unchanged since phase 2).

## What verify.sh proves (the receipts)

1. SPIRE pods Ready; both ClusterSPIFFEIDs selected pods (identities minted).
2. The gate on both ends: source-watcher's args carry the authorized fetcher
   ID + the Workload API env; the gate log line present; the fetcher args
   carry `--mtls` + `--spiffe-server-id`.
3. **The authorized proof:** `/data/current/artifact.json` digest == the
   ExternalArtifact's status digest, the recorded URL is https (the in-memory
   rewrite), and `unpacked` >= the gated source-watcher pod's start time — a
   real mTLS sync, not a pre-gate leftover.
4. **The negative proof:** the unauthorized pod (unauthorized-fetcher.yaml:
   the fetcher's own pod labels — NetworkPolicy parity — but NO identity
   label, so NO SVID) curls the https artifact URL and is refused AT THE
   HANDSHAKE (curl error, not HTTP status); source-watcher logs
   "client didn't provide a certificate". If the NETWORK refuses first
   (curl rc 7/28), the receipt FAILS with an explicit message — the TLS-layer
   proof needs reachability.
5. The boundary intact: HTTPRoutes `chudmax-tickets` + `flux-webhook-receiver`
   Accepted, Gateway `chudmax-gateway` Programmed, Traefik pods ready, and the
   source-watcher Prometheus target up (the metrics live on the separate
   `http-prom` :8080 port — the gate never touches them).

**Honest framing:** the scripts prove the mTLS sync, the handshake refusal,
and the untouched boundary. They do NOT prove: the "valid-but-unauthorized
SVID" impostor variant (needs a SPIFFE-aware impostor client — documented
follow-up; the certless refusal is the required proof), SPIRE HA or
federation (none exist here), or long-term SVID rotation behavior (SPIRE
rotates hourly; the fetcher re-reads the source per fetch, and the
multi-hour soak is left to the cluster's normal operation).

## The env contract (both scripts honor the same vars)

| Variable | Default | Meaning |
|---|---|---|
| `FLUX_NS` | `flux-system` | the Flux home (phase-12's) |
| `RELEASE_NS` | `chudmax-releases` | the mcp release's namespace (phase-11's) |
| `TRUST_DOMAIN` | `chudmax.scratch` | the SPIFFE trust domain (any stable string) |
| `FETCHER_SPIFFE_ID` | `spiffe://<td>/ns/<RELEASE_NS>/sa/chudmax-mcp-chudmax-mcp` | the authorized fetcher identity (the live SA name, receipted by the preflight) |
| `SPIRE_CRDS_CHART_VERSION` / `SPIRE_CHART_VERSION` | `0.6.1` / `0.30.3` | the Flux e2e's pinned SPIRE charts |
| `CHART_REF` / `CHART_VERSION` | `oci://ghcr.io/urmanac/chudmax-mcp` / `0.2.0` | the mcp chart — **pre-tag rehearsal:** point `CHART_REF` at a local chart path |
| `FETCHER_IMAGE` | (unset) | **pre-tag rehearsal:** override `repo:tag` for the fetcher image (the published 0.2.0 exists only after the merge + v0.2.0 tag, with explicit operator approval) |
| `HELM_RELEASE` / `MCP_DEPLOYMENT` | `chudmax-mcp` | the direct Helm release + its Deployment name |
| `WAIT_TIMEOUT` / `ROLLOUT_TIMEOUT` | `900` / `300` | helm/spire waits and rollout budgets (s) |
| `EA_NAME` (verify) | `chudmax-tickets` | the one ExternalArtifact |
| `PROM_SERVICE` / `PROM_PORT` (verify) | `kube-prometheus-stack-prometheus` / `9090` | the Prometheus service-proxy target |

Exit codes (the phase-14 convention): **2** = environment, **3** = a gate
failed (install.sh), **4** = a receipt failed (verify.sh). Both scripts fail
fast with no cluster (tools → kubeconfig → reachability) — the CI accepts the
die messages (`<tool> not found|no kubeconfig found`).

## After the live-fire

The coordinator runs both scripts on the k3s host from this branch and pastes
the output SANITIZED into `receipts.md` (RFC1918 → `<RFC1918>`, codes + facts
only). The PR is opened only after the receipts land — the phase pauses
there by design.

## Risks watched for (single-node k3s)

- The spiffe-csi-driver needs the kubelet's plugins dir — k3s symlinks
  `/var/lib/kubelet` to its agent dir, so the chart default usually works;
  the first install is the proof (a stuck registrar socket shows up as pods
  never getting an SVID → the `wait_spiffeid` gates fail with exit 3).
- SPIRE's agent uses k8s_psat attestation (the chart default) — standard
  kubelet TokenRequest, works on k3s.
- If `helm upgrade` of the mcp release fails because the published chart is
  not there yet, use the rehearsal overrides (`CHART_REF`, `FETCHER_IMAGE`)
  — the README section above names them.
