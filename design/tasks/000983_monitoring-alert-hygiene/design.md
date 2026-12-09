# Design: Monitoring Alert Hygiene and Canary Scrape Fix

## Verified mechanics (the receipts behind every change)

- **k3s control-plane**: k3s runs no scrapeable kube-controller-manager/scheduler/kube-proxy (metrics bind localhost / components are embedded; default k3s uses kine+sqlite, not etcd). kube-prometheus-stack defaults these four components to `enabled: true`, rendering ServiceMonitors with zero targets and `absent(up{job=...})`-based `Kube*Down` alerts that fire forever. `k8s/monitoring/controllers/kube-prometheus-stack/release.yaml` currently has no component keys at all — the fix adds them.
- **Stuck canary alert** (fluxcd/flagger@v1.45.0, `pkg/controller/scheduler.go` + `pkg/canary/status.go`): a new revision triggers `SyncStatus(...Phase: Progressing)` which resets `FailedChecks` to 0; phase transitions to `Succeeded`/`Failed` go through `SetStatusPhase`/`SyncStatus` and PRESERVE `FailedChecks`. So a canary that passed with mid-run failed checks keeps `failedChecks > 0` with `phase=Succeeded` until the next run — and today's expr `gotk_canary_failed_checks > 0` fires the whole time.
- **Canary Service labels** (fluxcd/flagger@v1.45.0, `pkg/router/kubernetes_default.go` — the non-mesh `kubernetes` router this stack uses): `reconcileService` sets the generated Service's own label `{<labelSelector>: <service name>}`. With the web deployment's selector `app.kubernetes.io/name: chudmax-web`:
  - apex `chudmax-web` → label `app.kubernetes.io/name: chudmax-web`, selector → primary pods (steady-state serving; matched today)
  - canary `chudmax-web-canary` → label `app.kubernetes.io/name: chudmax-web-canary` (NOT matched today → the audit's scrape gap)
  - primary `chudmax-web-primary` → label `app.kubernetes.io/name: chudmax-web-primary` (pods already covered via the apex selector — exclude to avoid double-scraping)
  The current `servicemonitor-chudmax-web.yaml` header comment ("flagger copies the original Service's labels") is factually wrong and gets rewritten.
- **Mock-engine pollution**: the web chart runs Strata in-process with `--engine mock` (`engineMode: mock`), so the web's Services (`job="chudmax-web"` apex, `job="chudmax-web-canary"` canary) serve `vllm:*` series too. The real engine is scraped by `servicemonitor-chudmax-engine` → the operator sets `job` = Service name = `chudmax-engine-chudmax-engine` (chart fullname; confirmed by the hermes HelmRelease `base_url: http://chudmax-engine-chudmax-engine...`). Scoping the two Strata templates with that `job` value separates them. (The phase-7 rehearsal fixture `k8s/canary/metric-templates.yaml` holds different templates — no overlap, out of scope.)
- **Metric contract** (verified names from `k8s/monitoring/README.md`, the rules header, and `kube-state-metrics-config.yaml`): `strata:gpu_mem_used_bytes` / `strata:gpu_mem_total_bytes` (labeled `gpu="<index>"`; emitted by the real engine only — the CI strata-smoke shows CPU-only runners emit no gpu families), `vllm:kv_cache_usage_perc`, `vllm:num_requests_running/waiting`, and the kube-state-metrics gauges/info: `gotk_canary_failed_checks` + `gotk_resource_info` (with `phase`, `suspended`, `weight` info labels; both carry `exported_namespace`/`name` per the Flux ksm `NamespaceLocality` convention — the existing `ChudmaxFluxSourceNotReady` alert already relies on those labels).

## Changes

### 1. `controllers/kube-prometheus-stack/release.yaml` — disable four components

Add to `spec.values` (near the top, after `alertmanager`):

```yaml
# k3s runs none of these control-plane components as scrapeable targets
# (audit T-0049): their ServiceMonitors have zero targets and their
# absent()-based Kube*Down alerts fire permanently. kubeApiServer, kubelet,
# coreDns, kubeStateMetrics and nodeExporter all exist on k3s and stay on.
kubeControllerManager: { enabled: false }
kubeScheduler: { enabled: false }
kubeProxy: { enabled: false }
kubeEtcd: { enabled: false }
```

Decision: edit the shared base (not a cluster patch) — every environment this repo ships (standalone k3s, chudmax cluster, kind rehearsals) runs k3s/kind control-planes that expose none of these. Disabling removes both the ServiceMonitors and the per-component recording/alert rule groups upstream renders.

### 2. `configs/prometheusrules.yaml` — gate the canary alert on phase

```promql
gotk_canary_failed_checks > 0
  and on(exported_namespace, name)
  gotk_resource_info{customresource_kind="Canary", phase=~"Progressing|Waiting|WaitingPromotion|Promoting|Finalising|Failed"} == 1
```

- Fires while an analysis runs with accumulated failed checks, and stays on a `Failed` (rolled-back) canary until the next run resets the counter; resolves on `Succeeded`. Matches the audit's "failed/active" intent.
- Keep `severity: warning`, no `for:`; nudge the description text to say "analysis is unhappy while it runs (or the rollout failed)".
- The whitelist uses the verified v1.45 phase set (`Initializing`/`Initialized` excluded — failedChecks is always 0 there; `Succeeded`/`Terminated` excluded — the fix).

### 3. `configs/prometheusrules.yaml` — VRAM pressure condition

```promql
(strata:gpu_mem_used_bytes / strata:gpu_mem_total_bytes) > 0.95
  and on()
  (max(vllm:kv_cache_usage_perc) > 0.9)
```

- Rationale: a loaded idle model parks ~97% VRAM by design (weights); VRAM% alone cannot distinguish that from pressure at ANY threshold (≥99% misses pre-OOM windows). The honest pressure signal is the KV cache — near-full KV means new sequences will wait/preempt. Idle model → kv ≈ 0 → silent; real serving pressure → fires.
- `max()` over the kv gauge makes the join label-agnostic (`and on()` matches on the empty label set — valid PromQL, `promtool check rules` is the parse receipt).
- Keep `for: 5m`, `severity: warning`, alert name; update summary/description (e.g. "VRAM >95% with KV cache >90% — allocation pressure, not parked weights").
- Fallback (if the live engine's kv gauge is absent/degenerate or 0–100-scaled): gate on serving activity instead — `and on() (max(vllm:num_requests_running) > 0 or max(vllm:num_requests_waiting) > 0)`.

### 4. `configs/metrictemplates.yaml` — job selectors

- `chudmax-strata-ttft-p95`: `vllm:time_to_first_token_seconds_bucket{job="chudmax-engine-chudmax-engine"}`
- `chudmax-strata-queue-depth`: `vllm:num_requests_waiting{job="chudmax-engine-chudmax-engine"}`

Behavioral note: if the engine scrape is down the queries now return empty (Flagger counts that as a failed check) — correct semantics (alert on the real engine's absence) and previously masked by mock-series pollution.

### 5. `configs/servicemonitor-chudmax-web.yaml` — canary selector

```yaml
selector:
  matchExpressions:
    - key: app.kubernetes.io/name
      operator: In
      values: [chudmax-web, chudmax-web-canary]
```

Rewrite the header comment with the verified label scheme (apex/canary/primary labels; primary excluded on purpose — pods covered via the apex; no double-scrape). Leave `namespaceSelector: any: true`, endpoint (`http`, `/metrics`, `format=prometheus`), and interval untouched.

### 6. `k8s/monitoring/README.md` — docs only if stale

Check whether the README's alert/scrape descriptions mention the old firing conditions or the old selector claim; update minimally if so. Skip otherwise.

## Validation plan (local receipts, CI-equivalent)

Tool pins from `.github/workflows/monitoring-validate.yml`: kustomize v5.4.3, kubeconform v0.6.7, promtool (prometheus v2.53.4 LTS), flux-schema 0.18.0.

1. `kustomize build k8s/monitoring/controllers > controllers.yaml` — then grep the render: zero `ServiceMonitor` with `jobName`/names `kube-controller-manager|kube-scheduler|kube-proxy|kube-etcd`, zero `KubeControllerManagerDown|KubeSchedulerDown|KubeProxyDown|KubeEtcdDown` alerts.
2. `kustomize build k8s/monitoring/configs > configs.yaml` — renders the two rule changes and the ServiceMonitor change.
3. `flux schema validate k8s/monitoring/kustomization-flux.yaml --schema-location default` (plus `.../repository.yaml` and `.../release.yaml`).
4. `kubeconform -strict -summary -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' <(kustomize build ...)` on both profiles (do NOT add `-ignore-missing-schemas`).
5. `promtool check rules` on the extracted `PrometheusRule` spec blocks (CI's python-split pattern) — parse receipt for the new expressions.
6. Hygiene greps per `clusters-validate.yml` step 8 patterns over the write set: no RFC1918 literals, no bearer-shaped values, no `kind: Secret` manifests, no ticket ids.
7. If a cluster is reachable: `curl` the engine `/metrics` for the kv gauge scale; `kubectl get svc -l ...` label receipt for the Flagger-generated Services.

## Risks / notes for the implementer

- `and on()` (empty label list) is legal PromQL; promtool v2.53.4 is the arbiter. If an edge bites, the equivalent rewrite is to `or vector(0)`-wrap the gate side — don't weaken the condition.
- The four `enabled: false` keys must go under `spec.values` directly (the chart reads them at top level), not under `prometheus:`; keep the existing inline-comment style of the file.
- `gotk_resource_info` phase values are the raw `status.phase` strings — case-sensitive regex; verify against a rendered canary's phase if a cluster is reachable.
- Branch discipline: feature branch from `main`, PR only; the write set stays disjoint from parallel PRs (never touch `networkpolicy-allow-monitoring-scrape.yaml`, `k8s/clusters/chudmax/`, `renovate.json`, `LICENSE`).

## Implementation Notes (from the implementing session)

- Tooling: installed the CI pins into `/tmp/monitoring-tools` (kustomize v5.4.3, kubeconform v0.6.7, promtool from prometheus v2.53.4) — nothing was preinstalled in the sandbox; replicate CI's exact commands rather than improvising tool versions.
- `kustomize build k8s/monitoring/controllers` renders ONLY the Flux objects (4 docs: OCIRepository, HelmRelease, ConfigMap, Kustomization) — the chart's ServiceMonitors/alerts never appear in any kustomize render, before or after this change. The pre-change "ServiceMonitors present" state also never appeared; the receipt for the component disables is the HelmRelease `spec.values` (grep the four `enabled: false` keys). CI's kustomize job has the same blind spot, so this matches the authoritative receipts.
- promtool v2.53.4 parses `and on(exported_namespace, name)` and `and on()` fine — 4 alerts + 4 MetricTemplate queries all SUCCESS via the CI's python-extraction pattern (reused verbatim from `monitoring-validate.yml`).
- flux CLI (schema plugin) is not installed in the sandbox → `flux schema validate` is deferred to CI; kubeconform `-strict` already validates the HelmRelease object against the Flux CRD schema, so the values-only change is covered locally.
- No kubeconfig / cluster reachable from the sandbox → the engine `/metrics` kv-gauge check and the `kubectl` Service-label receipt are deferred to the cluster (the audit's findings ARE the live receipts; the changes follow them verbatim).
- README: only ONE stale row found (the phase-7 interop table's "flagger clones them / keep original labels" row) — corrected to the verified v1.45 label scheme. No other alert/scrape wording needed edits.
- Commit message hook in chudmax-mcp enforces conventional commits (`type(scope): description`) — same as helix-specs.
