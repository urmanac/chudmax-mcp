# Implementation Tasks: Phase 15a — Live Prometheus Monitoring Stack on the Scratch k3s Cluster

## Kit files (k8s/placement/phase-15a/)

- [x] Create `k8s/placement/phase-15a/README.md`: run order (install.sh → coordinator
      live-fire → verify.sh → sanitized receipts.md), the env contract
      (`STRATA_API_KEY` override, secret-name vars, exit codes 2/3/4), the
      MetricTemplate→15b deferral note, the `kustomization-flux.yaml`-stays-off note,
      and the honest-framing section (phase-14 precedent)
- [x] Create `k8s/placement/phase-15a/install.sh`: no-cluster fail-fast accepting
      `(kubectl not found|no kubeconfig found)` (no hang); preflight receipts
      (flux-system pods, Traefik, engine Service + EndpointSlice, Secret
      `chudmax-mcp-auth`, GitRepository `chudmax-mcp` — apply phase-12's
      `fleet-gitrepository.yaml` if missing); `kubectl apply -k
      k8s/monitoring/controllers`; bounded wait for OCIRepository + HelmRelease Ready;
      create Secret `chudmax-engine-metrics-auth` in `monitoring` (token copied from
      `chudmax-mcp-auth` or `STRATA_API_KEY`; dry-run-client apply, value never printed);
      `kubectl apply -f` the EIGHT config files with `metrictemplates.yaml` explicitly
      excluded; `kubectl patch servicemonitor/chudmax-engine -n monitoring --type=json
      --patch-file engine-metrics-auth-patch.yaml`; wait pods Ready; negative assert no
      `alertmanager-*`/`grafana-*` workloads; print the verify.sh pointer
- [x] Create `k8s/placement/phase-15a/engine-metrics-auth-patch.yaml`: json6902 patch
      adding `spec.endpoints[0].authorization` = `{type: Bearer, credentials: {name:
      chudmax-engine-metrics-auth, key: token}}` — Secret NAME only, nothing else
- [x] Create `k8s/placement/phase-15a/node-exporter-off-patch.yaml` (the approved
      spec's live-verified catch #1): merge patch `spec.values.nodeExporter.enabled=false`
      — hostNetwork Traefik already binds *:9100; the chart's default node-exporter
      would CrashLoopBackOff and hang the HelmRelease rollout. Applied immediately after
      the controllers apply, before the chart artifact resolves
- [x] Create `k8s/placement/phase-15a/verify.sh`: no-cluster fail-fast (same die
      message); stack receipts (HelmRelease Ready, Prometheus STATEFULSET readyReplicas
      receipt — guess-free, the Prometheus CR's condition type varies by operator
      version — negative alertmanager/grafana assert); live targets via `kubectl get --raw` service-proxy
      (`/api/v1/targets`): the three pools (`podMonitor/monitoring/flux-system`,
      `podMonitor/monitoring/gateway-traefik`, `serviceMonitor/monitoring/chudmax-engine`)
      present with every target `health:"up"` (prefix-matched job labels); ingestion
      queries: ≥1 `gotk_resource_info`, ≥1 `traefik_service_requests_total`, ≥1 `vllm:*`,
      ≥1 `strata:*`; rules loaded (`chudmax.*` groups via `/api/v1/rules`); boundary
      re-receipts (GitRepository Ready, phase-13 route objects still
      Accepted/ResolvedRefs); ALL output through the mask helper (RFC1918 →
      `<RFC1918>`/`<NODE-IP>`, `Bearer <v>` → `Bearer <MASKED>`)
- [x] Create `k8s/placement/phase-15a/receipts.md` stub (filled by the coordinator after
      live-fire, sanitized)
- [x] Mask helper + fail-fast shared shape consistent with the phase-13/14 scripts
      (phase-14's `die`/`log`/`run`/`MASK_FILE` idiom reused; the kubeconfig leg
      improved to prefer whichever of /etc/rancher/k3s/k3s.yaml or ~/.kube/config exists)

## CI (placement-validate.yml)

- [x] Add a `phase-15a` job: install shellcheck + kustomize v5.4.3 + kubeconform v0.6.7
      (same pin pattern as the phase-13/14 jobs)
- [x] `bash -n` + shellcheck on `phase-15a/install.sh` and `phase-15a/verify.sh`
      (shellcheck clean locally; the deferral grep forced the metrictemplates FILENAME
      out of install.sh's prose — the README carries it)
- [x] No-cluster fail-fast proof: run both scripts under `timeout 60`, expect nonzero
      exit + output matching `(kubectl not found|no kubeconfig found)` (exercised
      locally: both die exit 2 with the accepted message, no hang)
- [x] Mechanical deferral proof: grep-assert `install.sh`'s applied-file list does NOT
      contain `metrictemplates.yaml` (and DOES list the eight applied files) — proven
      locally
- [x] Patch-file proof: `engine-metrics-auth-patch.yaml` references
      `chudmax-engine-metrics-auth` + key `token` and contains no credential value
- [x] Render proofs: `kustomize build k8s/monitoring/controllers` + strict kubeconform
      (datreeio CRDs catalog) on the eight config files — 13/13 valid locally
- [x] Hygiene: RFC1918 grep + bearer-value grep over `k8s/placement/phase-15a/` and the
      workflow file itself — both clean locally

## Repo hygiene

- [x] Confirm NO changes under `k8s/monitoring/` (git status: only phase-15a/ + the
      workflow; the auth block rides the patch file)
- [x] Run the existing hygiene/validators locally (bash -n, shellcheck clean,
      kustomize build + kubeconform 13/13 strict, fail-fast exercised, mask rules
      functionally proven, python parsers tested on synthetic JSON)
- [x] STOP before opening the final PR — the coordinator ran live-fire on the k3s
      cluster (install.sh → verify.sh from `feature/000950-phase-15a-live`): **100%
      PASS**, sanitized receipts returned and recorded

## Round 2 — the live-fire fixes (2026-12-02: verify.sh exit 0, 100% pass)

- [x] k8s/monitoring/configs/ (4 files): `namespaceSelector: { }` →
      `namespaceSelector: { any: true }` (podmonitor-gateway, podmonitor-flagger,
      servicemonitor-chudmax-engine, servicemonitor-chudmax-web) — empty {} means ONLY
      the monitor's own namespace in the Prometheus operator (unlike NetworkPolicy);
      podmonitor-flagger/gateway comments updated
- [x] k8s/monitoring/controllers/kube-prometheus-stack/release.yaml:
      serviceDiscoveryRole: EndpointSlice (the selectorless engine Service has no legacy
      Endpoints) + serviceMonitor/podMonitor/ruleSelectorNilUsesHelmValues: false + the
      three selectors {} (the release-scoped defaults dropped the chart's own KSM
      ServiceMonitor [labeled component: metrics] and the chudmax PrometheusRule)
- [x] install.sh: helm-controller preflight selector `-l app=helm-controller` (Flux
      v2.10.1's label, matching podmonitor-flux.yaml)
- [x] install.sh: REMOVE the chudmax-mcp-auth donor fallback — STRATA_API_KEY or an
      existing monitoring/chudmax-engine-metrics-auth Secret, else die exit 2 (the
      tickets-mcp bearer is DISTINCT from the engine's API key — live-verified)
- [x] verify.sh: HTTPRoute condition jsonpath → `.status.parents[0].conditions` (Gateway
      API puts Accepted/ResolvedRefs under status.parents, not status.conditions)
- [x] verify.sh: check_targets keys pools by `scrapePool` (the operator pool names) not
      `labels.job` (relabeled to 'monitoring/flux-system' etc. live) — parser re-tested
      against the live-shaped synthetic JSON
- [x] Fill `receipts.md` with the sanitized live-fire receipts (2026-12-02, 100% pass)
- [x] Update README.md (token source: STRATA_API_KEY or existing Secret — the donor is
      gone) + design.md learnings + requirements.md open-question resolutions
- [x] Re-run local validation (bash -n, shellcheck clean, kustomize build BOTH profiles
      + strict kubeconform 16/16, hygiene + deferral greps clean, fail-fast exercised,
      release.yaml values + any:true receipts grepped in the builds)
- [x] Merge origin/main (up to date), push, and open the PR via propose_pull_request
      — **PR #18 open**: https://github.com/urmanac/chudmax-mcp/pull/18
      (feature/000950-phase-15a-live → main; awaiting the user's merge)
