# Requirements: Phase 15a — Live Prometheus Monitoring Stack on the Scratch k3s Cluster

T-0037 phase 15a: deploy the **full-stack** monitoring profile (`k8s/monitoring/controllers`
then the chudmax configs) onto the live single-node k3s scratch cluster and **prove live
scraping** of the three real target families: Flux v2.10.1 (all 7 controllers), mirrored
Traefik 43.0.0 (port name `metrics` :9100), and Strata's bearer-authenticated `/metrics`
via the `chudmax-engine` Service (EndpointSlice → the host engine, `api_key=true`).
Flagger is NOT installed yet (phase 15b), so its MetricTemplates are deferred and its
CRD-absent trap is handled by construction. The kit pauses before the final PR: the
coordinator live-fires it on the cluster and returns sanitized receipts.

**Scope of change:** a new kit `k8s/placement/phase-15a/` + one CI job in
`placement-validate.yml`. The `k8s/monitoring/` module itself is NOT edited (the reviewed
observability contract stays byte-identical).

## User stories

### US1 — The Prometheus stack runs on the cluster (full-stack profile, minimal shape)
As the coordinator, I run the kit's installer and get kube-prometheus-stack (Prometheus +
operator + kube-state-metrics + node-exporter, retention 24h, 200m/200Mi requests) live in
namespace `monitoring` — with **Alertmanager off and Grafana disabled** as the profile pins.

Acceptance criteria:
- [ ] `install.sh` applies `k8s/monitoring/controllers` (kubectl -k), waits for the
      OCIRepository + HelmRelease to go Ready (bounded wait, minutes-scale, rerunnable),
      and the `monitoring` pods are Ready.
- [ ] Negative assertion passes: NO `alertmanager-*` and NO `grafana-*` workloads exist
      in `monitoring` (the profile's off-switches are actually off).
- [ ] `verify.sh` receipts the live stack: HelmRelease Ready, Prometheus pod Ready,
      Alertmanager/Grafana absent.

### US2 — All three chudmax target families are scraped and ingested
As the coordinator, I see the chudmax configs (PodMonitors/ServiceMonitors/
PrometheusRules/NetworkPolicies/dashboard) applied and Prometheus actually scraping.

Acceptance criteria:
- [ ] `install.sh` applies the eight config files EXCLUDING `metrictemplates.yaml`
      (Flagger CRD absent — see US5), then patches the engine ServiceMonitor with the
      Bearer authorization block (Secret **name only**).
- [ ] `verify.sh` (via `kubectl get --raw` service-proxy of
      `kube-prometheus-stack-prometheus:9090`, output masked) proves:
      scrape pools for `podMonitor/monitoring/flux-system`, `podMonitor/monitoring/gateway-traefik`,
      and `serviceMonitor/monitoring/chudmax-engine` all exist with every target `health:"up"`;
      `gotk_resource_info` series exist (kube-state-metrics customResourceState working);
      `traefik_service_requests_total` series exist (services/routers labels live);
      ≥1 `vllm:*` AND ≥1 `strata:*` series exist (the engine's exposition ingested).
- [ ] The PrometheusRule group (`chudmax.*` alerts) is loaded (`/api/v1/rules`).
- [ ] The applied NetworkPolicies are additive-only on the live cluster: the phase-13
      Gateway→tickets route and the flux webhook route still work after the overlay
      (verify.sh re-receipts both Services/routes' health).

### US3 — The bearer-authenticated engine scrape leaks nothing
As the coordinator, the engine's `api_key=true` is honored without any credential entering
the public repo.

Acceptance criteria:
- [ ] `install.sh` creates Secret `chudmax-engine-metrics-auth` (key `token`) in the
      `monitoring` namespace, sourcing the token at run time from the existing Secret
      `chudmax-mcp-auth` (chudmax-releases) — or env `STRATA_API_KEY` override. The value
      is never printed, never written to a file in the repo.
- [ ] The patch file references the Secret by **name only** (`chudmax-engine-metrics-auth`
      / `token`); CI's bearer-value hygiene grep holds over `phase-15a/`.
- [ ] ALL kit output is masked by construction: every RFC1918 address (node IP, pod IPs,
      the engine's LAN EndpointSlice address) prints as `<RFC1918>`/`<NODE-IP>`, every
      `Bearer <value>` prints as `Bearer <MASKED>`.

### US4 — The kit proves its plumbing without a cluster (CI)
As a reviewer, CI re-proofs the kit on every push/PR with no cluster access.

Acceptance criteria:
- [ ] New `phase-15a` job in `placement-validate.yml`: `bash -n` + shellcheck on both
      scripts; no-cluster fail-fast accepting `(kubectl not found|no kubeconfig found)`
      (bounded, e.g. `timeout 60`); `kustomize build k8s/monitoring/controllers` renders
      and the eight config files pass strict kubeconform (datreeio CRDs catalog).
- [ ] Mechanical deferral proof: the applied-file list in `install.sh` does NOT contain
      `metrictemplates.yaml` (grep-asserted), so 15b's Flagger dependency can't silently
      regress into 15a.
- [ ] RFC1918 hygiene grep + bearer-value grep hold over `k8s/placement/phase-15a/` and
      the workflow file itself.

### US5 — MetricTemplates defer cleanly to phase 15b
As the coordinator, applying the configs never fails on the missing `flagger.app/v1beta1`
MetricTemplate CRD.

Acceptance criteria:
- [ ] `metrictemplates.yaml` is omitted from the 15a applies (mechanically, per US4) and
      the kit README records the deferral + the 15b handoff (templates land with Flagger's
      CRDs; provider address already pins the full-stack endpoint).
- [ ] The `podmonitor-flagger.yaml` PodMonitor may still apply in 15a (CRD exists once the
      operator is up) — it selects no pods until 15b installs Flagger (empty pool, harmless).

## Non-goals (explicit)
- Grafana UI enablement, Alertmanager routing/paging (no contract yet).
- Flagger install and canary wiring (phase 15b), turning on
  `k8s/monitoring/kustomization-flux.yaml` (15b — the configs reconcile would fail on the
  missing MetricTemplate CRD today).
- Mirroring the kube-prometheus-stack chart into `ghcr.io/urmanac/charts` (the reviewed
  manifest pins upstream; see Open Questions).
- Tightening the data-plane NetworkPolicy ports (phase 12's inventory owns that).

## Open Questions

1. **Chart source stays upstream?** Verified: `repository.yaml` pins upstream
   `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack` (semver `69.x`) —
   NOT the mirrored `oci://ghcr.io/urmanac/charts/kube-prometheus-stack`. Plan keeps
   upstream (public, anonymous pull, the manifest is the reviewed contract). Confirm — or
   does the urmanac mirror exist for 69.x and supply-chain policy wants it now?
2. **Token donor assumption:** plan assumes the live Strata `api_key` is the SAME secret
   guarding `/mcp` (i.e. Secret `chudmax-mcp-auth`, key `token` — the credential
   tickets-mcp already uses), so install.sh copies it. If `/metrics` is guarded by a
   different key, the coordinator supplies `STRATA_API_KEY` at run time. Confirm?
3. **Secret name/namespace:** `chudmax-engine-metrics-auth` in namespace `monitoring`
   (matches the base file's commented block; the operator resolves credentials Secrets in
   the ServiceMonitor's namespace). OK?
4. **Dashboard ConfigMap included?** Plan applies `dashboards-configmap.yaml` for parity
   with the configs profile even though Grafana is off (dormant ConfigMap). Leaner
   alternative: exclude it too and let 15b backfill. Preference?
5. **Flux turn-on ownership:** plan keeps `kustomization-flux.yaml` unapplied in 15a
   (kubectl-driven install; Flux would fail reconciling `configs/` on the missing
   MetricTemplate CRD) and hands the turn-on to 15b. Confirm 15b owns it?
