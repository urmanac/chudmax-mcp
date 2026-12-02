# k8s/placement/phase-15a — the live monitoring stack on the scratch k3s cluster

T-0037 phase 15a: deploy the **full-stack** monitoring profile —
`k8s/monitoring/controllers` (kube-prometheus-stack: Prometheus + operator +
kube-state-metrics; **Alertmanager off, Grafana disabled, node-exporter OFF**)
then the chudmax configs — onto the live single-node k3s scratch cluster, and
**prove live scraping** of the three real target families: Flux v2.10.1 (7
controllers), mirrored Traefik 43.0.0 (port name `metrics` :9100), and Strata's
bearer-authenticated `/metrics` via the `chudmax-engine` Service. Spec:
helix-specs `design/tasks/000950_chudmax-k8s-phase-15a/`.

**LIVE-FIRE STATUS (2026-12-02): PASSED 100%** — verify.sh exit 0, 18/18
targets up, `vllm:*` 86 + `strata:*` 21 + `gotk_resource_info` 7 series
ingested, all `chudmax.*` alert groups loaded, the Gateway boundary intact.
Receipts: `receipts.md`. The live run exposed four operator-semantics bugs in
`k8s/monitoring/` (empty `namespaceSelector: {}` means ONLY the monitor's own
namespace; `serviceDiscoveryRole: EndpointSlice` needed for the selectorless
engine Service; the release-scoped selector defaults dropped the chart's own
KSM ServiceMonitor and the chudmax PrometheusRule) — fixed DIRECTLY in the
module so Flux cannot revert them at 15b — plus four script receipt fixes
(`app=` selector, `.status.parents[0].conditions`, `scrapePool` keying, and
the token distinctness below).

The kit still carries the per-install deltas as two committed patch files
(names/values only, never credentials); the live-fire's module-semantics fixes
landed DIRECTLY in `k8s/monitoring/` — so Flux cannot revert them at the 15b
turn-on (see the LIVE-FIRE STATUS above):

| Patch | Applied as | Why |
|---|---|---|
| `node-exporter-off-patch.yaml` | `kubectl -n monitoring patch helmrelease kube-prometheus-stack --type=merge --patch-file ...` | **The live-verified catch:** hostNetwork Traefik already binds `*:9100` (`--entryPoints.metrics.address=:9100`); the chart's DEFAULT node-exporter (hostNetwork :9100 too) would CrashLoopBackOff with `bind: address already in use` and hang the HelmRelease rollout (helm-controller waits on workload readiness by default). The patch lands immediately after the controllers apply, before the chart artifact resolves; a lost race still converges (the patch triggers an upgrade that removes the DaemonSet). The node's host metrics stay served — by Traefik, scraped via `podmonitor-gateway.yaml`. |
| `engine-metrics-auth-patch.yaml` | `kubectl -n monitoring patch servicemonitor chudmax-engine --type=json --patch-file ...` | The live Strata engine has `api_key=true` — `/metrics` requires Bearer. The block references Secret `chudmax-engine-metrics-auth` **by name only** (JSON-Patch `add` replaces on re-run — idempotent). |

**The metrics Secret's namespace (live-verified catch #2):** Secret
`chudmax-engine-metrics-auth` (key `token`) MUST live in namespace `monitoring`
— the ServiceMonitor's OWN namespace, where the Prometheus operator resolves
`authorization.credentials`. NOT `chudmax-releases`. install.sh creates it
there; verify.sh receipts it (a character count — the value never prints).

**The token source (live-verified distinctness):** the engine's API key that
authenticates `:8080/metrics` is **DISTINCT from `chudmax-mcp-auth`'s
tickets-mcp bearer** — there is deliberately NO donor fallback. install.sh
accepts `STRATA_API_KEY` (upserts the Secret, rerunnable) or preserves an
already-existing Secret `chudmax-engine-metrics-auth` in `monitoring`; with
neither it fails with exit 2 and a clear message. The value never prints,
never enters the repo (CI greps both).

## What the kit deliberately does NOT do

- **MetricTemplates deferred to phase 15b** — `configs/metrictemplates.yaml`
  needs the `flagger.app/v1beta1` MetricTemplate CRD, which only Flagger's
  install creates. install.sh applies the other EIGHT config files and
  explicitly skips it (the list is CI-grepped — adding it back fails CI).
  `podmonitor-flagger.yaml` still applies in 15a (the operator's CRD exists
  post-install) and idles as an empty pool until Flagger lands.
- **`kustomization-flux.yaml` stays OFF in 15a** — the install is kubectl-driven
  (this PR branch is not on `main` yet, so the fleet GitRepository could not see
  it; and Flux reconciling `configs/` would fail on the missing MetricTemplate
  CRD anyway). The GitRepository `chudmax-mcp` (phase-12's manifest, public
  repo, no auth) is only ensured/receipted. **15b owns the Flux turn-on.**
- **No chart-mirror change** — `repository.yaml` pins upstream
  `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack` (semver
  `69.x`; public, anonymous pull). The live-fire receipts record the chart
  actually pulled from the **mirrored**
  `oci://ghcr.io/urmanac/charts/kube-prometheus-stack` (69.8.2) — re-pointing
  `repository.yaml` to the mirror before the 15b Flux turn-on is a deliberate
  follow-up decision (raised in the PR; see receipts.md's notes).

## The run order

```bash
./install.sh    # preflight → stack → node-exporter-off + auth patches → configs → receipts
./verify.sh     # the live-fire receipts (targets up, series ingested, alerts loaded)
```

Rerunnable both. The coordinator runs them on the k3s host from this branch,
then pastes the output SANITIZED into `receipts.md` — the masking is by
construction (RFC1918 → `<RFC1918>`, any `Bearer <value>` → `Bearer <MASKED>`,
the token only ever receipts as a character count), but the rule stands: codes
+ facts only, never raw tool output from outside these scripts, never bodies,
never tokens.

## What verify.sh proves (the receipts)

1. **Stack:** HelmRelease Ready, Prometheus CR Ready, NO alertmanager/grafana
   objects, node-exporter ABSENT (the :9100 catch).
2. **Boundary intact:** GitRepository `chudmax-mcp` Ready; HTTPRoutes
   `chudmax-tickets` + `flux-webhook-receiver` Accepted/ResolvedRefs; Gateway
   `chudmax-gateway` Programmed — the monitoring NetworkPolicies never severed
   the Gateway paths.
3. **Auth wiring:** ServiceMonitor `chudmax-engine` carries `authorization:
   Bearer → Secret monitoring/chudmax-engine-metrics-auth` (name only); the
   Secret holds a usable token (character count only).
4. **Live targets** (via `kubectl get --raw` service-proxy of
   `http:kube-prometheus-stack-prometheus:9090`): all targets up for
   `podMonitor/monitoring/flux-system`, `podMonitor/monitoring/gateway-traefik`,
   `serviceMonitor/monitoring/chudmax-engine` (prefix-matched job labels;
   flagger's empty pool is never asserted).
5. **Series ingested:** ≥1 `gotk_resource_info` (kube-state-metrics
   customResourceState), ≥1 `traefik_service_requests_total` (the gateway
   layer), ≥1 `vllm:*` AND ≥1 `strata:*` (the engine's exposition).
6. **Alerts loaded:** the `chudmax.*` PrometheusRule groups.

**Honest framing (the phase-14 precedent):** the scripts prove scraping,
ingestion, and rule loading. They do NOT prove Grafana dashboards (disabled),
any Flagger analysis (15b), or long-retention behavior (24h retention is the
reviewed value; proving retention needs a day of soak).

## The env contract (both scripts honor the same vars)

| Variable | Default | Meaning |
|---|---|---|
| `FLUX_NS` | `flux-system` | the Gateway + Traefik + Flux home (phase-12's) |
| `RELEASE_NS` | `chudmax-releases` | the engine Service's namespace (phase-11's) |
| `MONITORING_NS` | `monitoring` | the chart's namespace (the controllers kustomization pins it) |
| `ENGINE_SERVICE` | `chudmax-engine-chudmax-engine` | the live selectorless Service (label `app.kubernetes.io/name: chudmax-engine`, named port `http` :8080 — live-verified, zero edits needed) |
| `METRICS_SECRET` / `METRICS_SECRET_KEY` | `chudmax-engine-metrics-auth` / `token` | the scrape Secret — in `MONITORING_NS` (the ServiceMonitor's namespace) |
| `STRATA_API_KEY` | (unset) | the engine's API key for `/metrics` (required unless the Secret already exists) — DISTINCT from `chudmax-mcp-auth`'s tickets-mcp bearer; never printed |
| `PROM_SERVICE` / `PROM_PORT` | `kube-prometheus-stack-prometheus` / `9090` | the service-proxy scrape target (verify.sh) |
| `WAIT_TIMEOUT` | `900` | install.sh's HelmRelease/OCIRepository wait budget (s) — the first chart pull + image pulls live here |
| `LIVE_WAIT` | `240` | verify.sh's live-check retry budget (s) — the first scrape interval lives here |

Exit codes (the phase-14 convention): **2** = environment/secrets, **3** =
gate/convergence, **4** = a receipt failed. Both scripts fail fast with no
cluster (tools → kubeconfig → reachability, seconds, no hang) — the CI accepts
the die messages `(kubectl not found|no kubeconfig found)` (ubuntu-24.04
runners pre-install kubectl, so the kubeconfig leg fires there).

## The install path (what install.sh actually does)

```
preflight (kubectl + kubeconfig + reachability fail-fast, no hang)
  receipts: helm-controller, GitRepository chudmax-mcp (ensure), Traefik pods,
            engine Service label/port + EndpointSlice,
            Secret monitoring/chudmax-engine-metrics-auth (pre-existing receipt),
            token source (STRATA_API_KEY | existing Secret — NO donor fallback)
kubectl apply -k k8s/monitoring/controllers          (Namespace + OCIRepository + HelmRelease)
kubectl patch helmrelease ... nodeExporter.enabled=false   (the :9100 catch — immediately after)
ensure Secret monitoring/chudmax-engine-metrics-auth       (STRATA_API_KEY upsert; dry-run-client; skipped when the Secret already stands)
wait OCIRepository Ready → wait HelmRelease Ready    (the CRDs land with install.crds: Create)
kubectl apply -f the EIGHT config files              (metrictemplates.yaml deferred to 15b)
kubectl patch servicemonitor chudmax-engine --type=json    (the Bearer block, name only)
receipts: monitors listing, negative asserts, pods
```

The NetworkPolicy union was re-checked for THIS cluster (see the spec's
design.md D7): the existing selecting policies cover the mcp pods; the
overlay's two policies select NEW pod sets — `chudmax-web` (no pods live,
no-op) and the Traefik pods (additive: monitoring-ns :9100 + 80/443 open to
all, matching today's no-policy baseline for the data plane). Live-fire
receipted the boundary intact (both routes Accepted/ResolvedRefs, the Gateway
Programmed) after the policies applied.

## Footprint note (single-node scratch budget)

With Alertmanager off, Grafana disabled, and node-exporter patched off, the
install leaves: the operator, kube-state-metrics, and the Prometheus
StatefulSet (200m/200Mi requests, 24h retention — the reviewed values). First
install pulls images from quay.io/registry.k8s.io (public).
