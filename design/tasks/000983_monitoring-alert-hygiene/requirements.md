# Requirements: Monitoring Alert Hygiene and Canary Scrape Fix

Fix the verified monitoring findings from the 2026-12-09 cluster audit (T-0049) in `urmanac/chudmax-mcp`. Today three permanent `Kube*Down` alerts fire on k3s because the chart scrapes control-plane components that k3s does not run; the Flagger canary alert gets stuck firing on `Succeeded` canaries; a VRAM alert fires permanently on a healthy loaded model; the Strata canary templates mix mock-engine series from `chudmax-web` into real engine queries; and the web ServiceMonitor misses Flagger's canary Service during rollouts.

Work happens on a **feature branch only** (never push to `main`). Strict write set: `k8s/monitoring/configs/prometheusrules.yaml`, `k8s/monitoring/configs/metrictemplates.yaml`, `k8s/monitoring/configs/servicemonitor-chudmax-web.yaml`, `k8s/monitoring/controllers/kube-prometheus-stack/release.yaml`, and (only if docs go stale) `k8s/monitoring/README.md`. Do NOT touch `networkpolicy-allow-monitoring-scrape.yaml`, `k8s/clusters/chudmax/`, `renovate.json`, or `LICENSE`.

## User Stories

### US1 — Stop permanent k3s control-plane alert noise

As the operator, I want the kube-prometheus-stack to stop scraping control-plane components k3s doesn't run, so `KubeSchedulerDown`, `KubeProxyDown`, and `KubeControllerManagerDown` stop firing forever.

**Acceptance criteria**
- `k8s/monitoring/controllers/kube-prometheus-stack/release.yaml` sets `kubeControllerManager.enabled: false`, `kubeScheduler.enabled: false`, `kubeProxy.enabled: false`, and `kubeEtcd.enabled: false`.
- `kustomize build k8s/monitoring/controllers` no longer renders the four component ServiceMonitors, and their `absent()`-style `Kube*Down` alert groups no longer render.
- k3s reality preserved: `kubeApiServer`, `kubelet`, `coreDns`, `kubeStateMetrics`, `nodeExporter` stay enabled (they exist on k3s).

### US2 — Fix the stuck canary failed-checks alert

As the operator, I want `ChudmaxFlaggerCanaryFailedChecks` to fire only while a canary analysis is running or has failed, so a `Succeeded` canary whose `gotk_canary_failed_checks` counter never resets stops alerting permanently.

**Acceptance criteria**
- The alert expression combines `gotk_canary_failed_checks > 0` with the canary phase via `gotk_resource_info{customresource_kind="Canary", phase=~...}` (exact labels per design.md — verified from the existing rules and kube-state-metrics config, not guessed).
- A `Succeeded` canary with a stale `failedChecks > 0` no longer matches (alert resolves after the change).
- A `Failed` canary (rolled-back rollout) still fires until the next run resets the counter, per the audit's "failed/active" gating intent.
- Severity stays `warning`; no `for:` is introduced; the alert name is unchanged.

### US3 — Make the VRAM saturation alert meaningful

As the operator, I want `ChudmaxStrataGpuMemorySaturated` to distinguish a loaded-but-idle model (holds ~97% VRAM by design) from real memory pressure, so it doesn't fire permanently.

**Acceptance criteria**
- The alert keeps a VRAM-usage component (`strata:gpu_mem_used_bytes / strata:gpu_mem_total_bytes > 0.95`) and adds a pressure/activity condition chosen per design.md (primary: KV-cache pressure; fallback: serving-activity gate) — a bare threshold raise is NOT acceptable.
- `for: 5m` and `severity: warning` are preserved; alert name unchanged.
- The annotations text is updated to describe the new condition.

### US4 — Scope the Strata canary templates to the real engine

As the Flagger canary, I want my metric templates to query only the real engine's series, so mock-engine `vllm:*` series from `chudmax-web` never pollute my TTFT/queue checks.

**Acceptance criteria**
- `chudmax-strata-ttft-p95` and `chudmax-strata-queue-depth` in `k8s/monitoring/configs/metrictemplates.yaml` select `job="chudmax-engine-chudmax-engine"` (the real engine Service's name, verified against the hermes HelmRelease `base_url` and the engine chart fullname).
- The other templates (`chudmax-http-success-rate`, `chudmax-http-p99-latency`) are untouched.
- Queries still parse as PromQL (CI's `promtool` job pattern).

### US5 — Scrape Flagger canary pods during rollouts

As the operator, I want the web ServiceMonitor to match Flagger's generated canary Service, so canary pods are actually scraped while a rollout runs.

**Acceptance criteria**
- `servicemonitor-chudmax-web.yaml` selects `app.kubernetes.io/name In [chudmax-web, chudmax-web-canary]` (matchExpressions).
- The header comment is corrected: it currently claims Flagger "copies the original Service's labels", which is wrong — Flagger v1.45's non-mesh router sets each generated Service's own `app.kubernetes.io/name` label to the service name (apex `chudmax-web`, canary `chudmax-web-canary`, primary `chudmax-web-primary`; verified from fluxcd/flagger@v1.45.0 `pkg/router/kubernetes_default.go`).
- `chudmax-web-primary` is deliberately NOT added: its pods are already scraped via the apex Service (whose selector points at primary pods), and adding it would double-scrape them.

### US6 — Validation receipts

As the implementer, I want every local monitoring/clusters validation check green before pushing.

**Acceptance criteria**
- `kustomize build` both profiles, `flux schema validate` (release.yaml, repository.yaml, kustomization-flux.yaml), `kubeconform -strict`, `promtool check rules`, and the RFC1918/bearer/Secret-manifest hygiene greps all pass (exact commands in design.md).
- Rendering receipts confirm the four component ServiceMonitors and their `Kube*Down` groups are gone from the built controllers profile.

## Open Questions

1. **Primary Service in the canary scrape selector** — the audit's list is `[chudmax-web, chudmax-web-canary]`, and I agree `-primary` should be excluded (its pods are already scraped via the apex Service; adding it double-scrapes). Confirm the audit agrees, or if the primary should be included for rollout-window symmetry.
2. **Failed-phase inclusion in the canary alert gate** — I propose the whitelist `Progressing|Waiting|WaitingPromotion|Promoting|Finalising|Failed`: fires during an active analysis AND on a rolled-back (`Failed`) canary, resolves on `Succeeded`. If the intent was "only while the analysis actively runs" (drop `Failed`), say so.
3. **KV-cache pressure gate** — the VRAM alert's pressure condition assumes `vllm:kv_cache_usage_perc` exists on the real engine's exposition and is a 0–1 fraction (per the repo's verified metric contract). If the live engine shows it missing, degenerate, or on a 0–100 scale, the fallback is the serving-activity gate (`num_requests_running/waiting > 0`). OK to proceed with KV-pressure primary + activity fallback?
4. **Live cluster reachability** — live re-verifications (engine `/metrics` curl for the kv gauge; `kubectl` receipt of the generated Service labels) are only possible if a cluster is reachable during implementation. Otherwise we ship on rendered-output + CI receipts only.
