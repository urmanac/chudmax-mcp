# Implementation Tasks: Monitoring Alert Hygiene and Canary Scrape Fix

- [x] Create a feature branch in `chudmax-mcp` from `main` (never commit/push directly to `main`); confirm the write set is only the five allowed files
- [~] `k8s/monitoring/controllers/kube-prometheus-stack/release.yaml`: add `kubeControllerManager`, `kubeScheduler`, `kubeProxy`, `kubeEtcd` with `enabled: false` under `spec.values` (with the k3s rationale comment); keep kubeApiServer/kubelet/coreDns/kubeStateMetrics/nodeExporter enabled
- [ ] `k8s/monitoring/configs/prometheusrules.yaml`: re-gate `ChudmaxFlaggerCanaryFailedChecks` with the phase join (`gotk_resource_info{customresource_kind="Canary", phase=~"Progressing|Waiting|WaitingPromotion|Promoting|Finalising|Failed"}`), keep name/severity/no `for:`, adjust description
- [ ] `k8s/monitoring/configs/prometheusrules.yaml`: re-gate `ChudmaxStrataGpuMemorySaturated` with the KV-pressure condition (`... > 0.95 and on() (max(vllm:kv_cache_usage_perc) > 0.9)`), keep `for: 5m` and name, update annotations; apply the serving-activity fallback if the kv gauge proves missing/degenerate
- [ ] `k8s/monitoring/configs/metrictemplates.yaml`: add `{job="chudmax-engine-chudmax-engine"}` to `vllm:time_to_first_token_seconds_bucket` (ttft-p95) and `vllm:num_requests_waiting` (queue-depth); leave the two http templates untouched
- [ ] `k8s/monitoring/configs/servicemonitor-chudmax-web.yaml`: switch the selector to `matchExpressions: app.kubernetes.io/name In [chudmax-web, chudmax-web-canary]` and rewrite the header comment with the verified Flagger v1.45 label scheme (apex/canary/primary; primary deliberately excluded)
- [ ] `k8s/monitoring/README.md`: update alert/scrape wording only if the changes made it stale; otherwise leave untouched
- [ ] Validate: `kustomize build k8s/monitoring/controllers` — assert the four component ServiceMonitors and their `Kube*Down` alert groups no longer render
- [ ] Validate: `kustomize build k8s/monitoring/configs`; `flux schema validate` on `kustomization-flux.yaml`, `repository.yaml`, `release.yaml`; `kubeconform -strict` both profiles (no `-ignore-missing-schemas`); `promtool check rules` on the extracted PrometheusRule specs
- [ ] Validate: hygiene greps over the write set (RFC1918 literals, bearer-shaped values, `kind: Secret` manifests, ticket ids) per the clusters-validate step-8 patterns
- [ ] If a cluster is reachable: live re-verify the engine `/metrics` kv gauge (scale/validity) and `kubectl` receipt of the Flagger-generated Service labels; reconcile the final expressions with the receipts
- [ ] Commit on the feature branch, push, and open a PR to `main` (feature branch ONLY) with the validation receipts
