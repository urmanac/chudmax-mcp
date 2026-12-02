# k8s/placement/phase-15b — the live Flagger canary against the scratch cluster

T-0037 phase 15b (depends on phase 15a's live Prometheus): deploy the mirrored
**chudmax-web** chart 0.1.0 plus **Flagger 1.45.0** and its **loadtester
0.39.0** (all from `ghcr.io/urmanac` — charts `oci://ghcr.io/urmanac/charts/*`,
images `ghcr.io/urmanac/fluxcd/*`) onto the live single-node k3s scratch
cluster, wire the FIXED
[`k8s/monitoring/configs/metrictemplates.yaml`](../../monitoring/configs/metrictemplates.yaml)
to the live kube-prometheus-stack, expose the web through the EXISTING
`flux-system/chudmax-gateway` under the distinct host `web.chudmax`, and prove
ONE live canary **promotion (Succeeded)** and ONE broken-upgrade **rollback
(Failed)**. Spec: helix-specs `design/tasks/000951_chudmax-k8s-phase-15b/`.

**LIVE-FIRE STATUS (2026-12-02): PENDING** — the coordinator runs the run order
below on the k3s host from this branch, then pastes the SANITIZED output into
`receipts.md`. The implementing agent deliberately stops before the final PR
until those receipts return.

## The resolution of "pointing at the live Strata engine"

Verified against Strata's pinned source (`de34ebaa…`, the phase-6 pin): the web
chart's `--engine strata` mode spawns a **resident local engine process** —
impossible inside the web pod, exactly as the chart's comment says ("wired in a
later phase, not here"). The web therefore stays `--engine mock` and reaches the
outside world through its MCP hub: `mcpConfig` connects to the live
tickets-mcp at `chudmax-mcp-chudmax-mcp:8080/mcp` **with the bearer** (the hub's
Streamable HTTP transport carries per-server `headers`, verified in the same
source). The web deploys BESIDE the engine Service (`chudmax-engine-chudmax-engine`)
in `chudmax-releases`; the canary's quality signal is the LIVE Traefik +
Prometheus path, not the engine.

## The run order (the coordinator, on the k3s host)

```bash
# 1) install: charts -> metrictemplates -> bearer -> web -> canary
./install.sh
# 2) receipt the initialized, IDLE canary + the live Prometheus wiring
./verify.sh
# 3) THE GOOD UPGRADE (a benign pod-template change — same image bytes; Flagger
#    clones the modified spec as the canary, the suite + metrics pass, the
#    weights step 10->50, promotion -> phase Succeeded)
kubectl -n chudmax-releases set env deployment/chudmax-web CHUDMAX_ROLLOUT=15b-good
kubectl -n chudmax-releases get canary chudmax-web -w   # watch it; Ctrl-C when Promoted
./verify.sh    # receipts phase Succeeded
# 4) THE BROKEN UPGRADE (the well-formed-but-dead hub config: same image bytes,
#    the webhook suite is the only tripwire — the metrics stay healthy)
kubectl -n chudmax-releases apply -f mcp-config-broken.yaml
kubectl -n chudmax-releases patch deployment chudmax-web --type=json --patch-file broken-upgrade-patch.yaml
kubectl -n chudmax-releases get canary chudmax-web -w   # watch it halt + roll back; phase Failed
./verify.sh    # receipts phase Failed; the primary is restored
# 5) paste the sanitized output of 2/3/4's verify runs into receipts.md
```

Rerunnable both. The masking is by construction (RFC1918 → `<RFC1918>`, any
`Bearer <value>` → `Bearer <MASKED>`, the token only ever receipts as a
character count), but the rule stands: codes + facts only, never raw tool
output from outside these scripts, never bodies, never tokens.

## What verify.sh proves (the receipts)

1. **Releases:** HelmReleases `flagger` / `loadtester` (flux-system) and
   `chudmax-web` (chudmax-releases) Ready; their pods; the web's image.
2. **MetricTemplates:** the four objects in flux-system (the fixed
   success-rate + the new p99 + the two untouched strata templates).
3. **Boundary intact:** Gateway `chudmax-gateway` Programmed; the PRE-EXISTING
   routes `flux-webhook-receiver` + `chudmax-tickets` still
   Accepted/ResolvedRefs; the Flagger-generated route `chudmax-web` accepted —
   attached beside, detached nothing.
4. **Verdicts:** the Canary's phase (`Succeeded` / `Failed`) + its weight trail.
5. **Live Prometheus** (via the `kubectl get --raw` service-proxy, the 15a
   technique): the fixed success-rate template evaluated END-TO-END (a real
   number in every state — the or-vector guards hold), the canary-service
   Traefik `@kubernetesgateway` series receipted, and the
   `podMonitor/monitoring/flagger` pool UP (15a's empty pool went live — the
   chart's pods carry `podLabels: {app: flagger}`, the legacy label the idle
   monitor selects).
6. **Secrets:** `chudmax-mcp-auth` (a character count) + `chudmax-web-mcp-values`
   (name only) — the bearer never prints, never enters the repo.

**Honest framing:** the scripts prove the deploy, the boundary, the live metric
path and the canary verdicts. They do NOT prove long-retention behavior or any
Grafana view (disabled in 15a).

## The env contract (both scripts honor the same vars)

| Variable | Default | Meaning |
|---|---|---|
| `FLUX_NS` | `flux-system` | the Gateway + Traefik + Flux home; Flagger + loadtester install here |
| `RELEASE_NS` | `chudmax-releases` | the web, the Canary, the tickets-mcp and the engine pointer Service |
| `GATEWAY_NAME` | `chudmax-gateway` | the EXISTING Gateway (never modified) |
| `TRAEFIK_SERVICE` | `traefik` | the live Traefik Service (port 80, web entrypoint) |
| `WEB_HOST` | `web.chudmax` | the Canary's route host — a scratch doc name, no real domain |
| `MCP_SERVICE` | `chudmax-mcp-chudmax-mcp` | the live tickets-mcp Service |
| `MCP_AUTH_SECRET` / `MCP_AUTH_KEY` | `chudmax-mcp-auth` / `token` | the tickets bearer's live Secret (phase 11's) |
| `MCP_BEARER` | (unset) | the bearer, when not read from the live Secret — never printed |
| `PROM_ADDRESS` | `http://kube-prometheus-stack-prometheus.monitoring:9090` | baked into the MetricTemplates; receipted |
| `WAIT_TIMEOUT` | `900` | install.sh's OCI/HelmRelease/Canary wait budget (s) |
| `LIVE_WAIT` | `240` | reserved for verify.sh's live-check retries |

Exit codes (the phase-14/15a convention): **2** = environment/secrets, **3** =
gate/convergence, **4** = a receipt failed. Both scripts fail fast with no
cluster (tools → kubeconfig → reachability, seconds, no hang) — the CI accepts
the die messages `(kubectl not found|no kubeconfig found)`.

## What the kit deliberately does NOT do

- **No final PR from the implementing agent** — the branch pauses after the CI
  is green; the coordinator's live-fire receipts are the merge condition.
- **No `kustomization-flux.yaml` turn-on** — Flux reconciling `k8s/monitoring/`
  before this branch reaches main would reconcile PRE-merge main (without the
  fixed metrictemplates.yaml). The turn-on is a deliberate post-merge step.
- **No engine attach in the web** — see the resolution note above; no change to
  the engine pointer Service, no engine-side deploy.
- **No new images** — both upgrade legs reuse the SAME image bytes; the broken
  upgrade only repoints the hub config.
- **No chart-mirror change** — `k8s/mirror/` is untouched; the artifacts used
  here were verified anonymously pullable before this phase started.

## Footprint note (single-node scratch budget)

The install adds: the Flagger Deployment (32Mi/10m requests), the loadtester
(64Mi/10m), one chudmax-web pod (chart defaults; resources `{}`), plus
Flagger's generated Services + HTTPRoute. The Prometheus stack from 15a is
untouched.
