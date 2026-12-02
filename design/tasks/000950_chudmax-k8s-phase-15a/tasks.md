# Implementation Tasks: Phase 15a — Live Prometheus Monitoring Stack on the Scratch k3s Cluster

## Kit files (k8s/placement/phase-15a/)

- [ ] Create `k8s/placement/phase-15a/README.md`: run order (install.sh → coordinator
      live-fire → verify.sh → sanitized receipts.md), the env contract
      (`STRATA_API_KEY` override, secret-name vars, exit codes 2/3/4), the
      MetricTemplate→15b deferral note, the `kustomization-flux.yaml`-stays-off note,
      and the honest-framing section (phase-14 precedent)
- [ ] Create `k8s/placement/phase-15a/install.sh`: no-cluster fail-fast accepting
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
- [ ] Create `k8s/placement/phase-15a/engine-metrics-auth-patch.yaml`: json6902 patch
      adding `spec.endpoints[0].authorization` = `{type: Bearer, credentials: {name:
      chudmax-engine-metrics-auth, key: token}}` — Secret NAME only, nothing else
- [ ] Create `k8s/placement/phase-15a/verify.sh`: no-cluster fail-fast (same die
      message); stack receipts (HelmRelease Ready, Prometheus pod Ready, negative
      alertmanager/grafana assert); live targets via `kubectl get --raw` service-proxy
      (`/api/v1/targets`): the three pools (`podMonitor/monitoring/flux-system`,
      `podMonitor/monitoring/gateway-traefik`, `serviceMonitor/monitoring/chudmax-engine`)
      present with every target `health:"up"` (prefix-matched job labels); ingestion
      queries: ≥1 `gotk_resource_info`, ≥1 `traefik_service_requests_total`, ≥1 `vllm:*`,
      ≥1 `strata:*`; rules loaded (`chudmax.*` groups via `/api/v1/rules`); boundary
      re-receipts (GitRepository Ready, phase-13 route objects still
      Accepted/ResolvedRefs); ALL output through the mask helper (RFC1918 →
      `<RFC1918>`/`<NODE-IP>`, `Bearer <v>` → `Bearer <MASKED>`)
- [ ] Create `k8s/placement/phase-15a/receipts.md` stub (filled by the coordinator after
      live-fire, sanitized)
- [ ] Mask helper + fail-fast shared shape consistent with the phase-13/14 scripts
      (read those two scripts' helpers for the exact idiom — they are small)

## CI (placement-validate.yml)

- [ ] Add a `phase-15a` job: install shellcheck + kustomize v5.4.3 + kubeconform v0.6.7
      (same pin pattern as the phase-13/14 jobs)
- [ ] `bash -n` + shellcheck on `phase-15a/install.sh` and `phase-15a/verify.sh`
- [ ] No-cluster fail-fast proof: run both scripts under `timeout 60`, expect nonzero
      exit + output matching `(kubectl not found|no kubeconfig found)`
- [ ] Mechanical deferral proof: grep-assert `install.sh`'s applied-file list does NOT
      contain `metrictemplates.yaml` (and DOES list the eight applied files)
- [ ] Patch-file proof: `engine-metrics-auth-patch.yaml` references
      `chudmax-engine-metrics-auth` + key `token` and contains no credential value
- [ ] Render proofs: `kustomize build k8s/monitoring/controllers` + strict kubeconform
      (datreeio CRDs catalog) on the eight config files
- [ ] Hygiene: RFC1918 grep + bearer-value grep over `k8s/placement/phase-15a/` and the
      workflow file itself

## Repo hygiene

- [ ] Confirm NO changes under `k8s/monitoring/` (the module stays byte-identical; the
      auth block rides the patch file)
- [ ] Run the existing hygiene/validators locally if available (bash -n, shellcheck,
      kustomize build, kubeconform) before handing to the coordinator
- [ ] STOP before opening the final PR — the coordinator runs live-fire on the k3s
      cluster and returns sanitized receipts for `receipts.md`; the PR opens after
      receipts land
