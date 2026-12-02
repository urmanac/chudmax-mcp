# Implementation Tasks: Chudmax K8s Phase 15b Live Flagger Canary Rollout

## Kit scaffolding

- [x] Create `k8s/placement/phase-15b/` with `README.md` (run order, env
      contract table, receipts guide, exit codes 2/3/4 per the 15a convention)
- [x] Add `ocirepositories.yaml` + `helmrelease-flagger.yaml` /
      `helmrelease-loadtester.yaml` (mirror chart refs 1.45.0 / 0.39.0,
      `meshProvider: gatewayapi:v1`, `prometheus.install: false`, images from
      the mirror; flagger carries `crd.create: true` + the `podLabels:
      {app: flagger}` the idle PodMonitor selects)
- [x] Add `helmrelease-chudmax-web.yaml` (chart `oci://ghcr.io/urmanac/chudmax-web`
      0.1.0, `service.enabled: false`, `mcpConfig` → `chudmax-mcp-chudmax-mcp`
      with the auth header arriving via `valuesFrom` from the install-created
      Secret `chudmax-web-mcp-values` — Secret referenced by name only, host
      allowlist for `web.chudmax` + mid-form Service names + loopback)

## metrictemplates fix (the one code change in k8s/monitoring/)

- [x] Fix `chudmax-http-success-rate` in `k8s/monitoring/configs/metrictemplates.yaml`:
      `{{ target }}`/`{{ namespace }}`/`{{ interval }}` variables,
      `@kubernetesgateway` service-label regex anchored on the verified
      anatomy, and NaN-proof guards (`or vector(0)` numerator / `or vector(1)`
      denominator — a finite number in every state; resolved the fallback
      open question: no single trailing fallback, BOTH operands guarded)
- [x] Add `chudmax-http-p99-latency` template (p99 of
      `traefik_service_request_duration_seconds_bucket`, same service regex,
      NO fallback by design — an empty result fails the analysis, the
      load-test webhook keeps every window fed)

## Canary choreography

- [x] Add `canary-chudmax-web.yaml` in `chudmax-releases` (interval 1m,
      stepWeight 10, maxWeight 50, threshold 5, progressDeadlineSeconds 300,
      gatewayRef `flux-system/chudmax-gateway`, hosts `[web.chudmax]`, the two
      templateRefs, pre-rollout smoke suite against the canary Service DNS,
      background `hey` load-test webhook — `${TRAEFIK_URL}` envsubst'd)
- [x] Add `broken-upgrade-patch.yaml` (JSON patch with test-ops pinning args
      indexes 6/7: hub config → dead MCP endpoint; same image bytes) +
      `mcp-config-broken.yaml` (the well-formed-but-dead ConfigMap)
- [x] Write `install.sh` (preflight fail-fast → flagger → wait CRDs →
      `kubectl apply -f metrictemplates.yaml` → the bearer Secret via
      valuesFrom materialized from Secret `chudmax-releases/chudmax-mcp-auth`
      or `MCP_BEARER` → chudmax-web → Canary → waits; token never printed,
      no committed token; the rendered args shape receipted before the broken
      patch's precondition)
- [x] Write `verify.sh` (receipts: HelmReleases/pods Ready, Gateway Programmed
      + both existing routes still Accepted/ResolvedRefs + Flagger-generated
      route Accepted, the fixed success-rate template evaluated end-to-end via
      the 15a service-proxy technique, the canary-service Traefik series,
      `monitoring/flagger` PodMonitor target UP, promotion `Succeeded` +
      rollback `Failed` verdicts, sanitized)
- [x] Add `receipts.md` skeleton for the coordinator's sanitized paste

## CI

- [x] Add the phase-15b job to `.github/workflows/placement-validate.yml`:
      shellcheck + `bash -n` + no-cluster fail-fast + kubeconform strict +
      valuesFrom/bearer/RFC1918 hygiene + the metrictemplates
      template-variable regression tripwire, all fail-fast (11 steps; the
      workflow YAML parses; both scripts die `no kubeconfig found` exit 2
      without a cluster)

## Flux turn-on (deferred per the review — post-merge only)

- [x] RESOLVED: the `k8s/monitoring/` Kustomization turn-on is DEFERRED to
      post-merge (the reviewer's guardrail 4: Flux would otherwise reconcile
      pre-merge main without the fixed metrictemplates.yaml). The
      pre-existing `kustomization-flux.yaml` stays OFF, untouched; the
      README documents the timing. No code change shipped for this.

## Live-fire handoff (the deliberate pause)

- [x] Local validation done: `bash -n` both scripts, the no-cluster fail-fast
      behavior (exit 2, the CI-grepped die message), YAML parses, ALL the
      CI's structural/hygiene greps executed locally and green. (shellcheck
      itself runs in CI — not installable in this sandbox.)
- [x] STOP before opening the PR — the branch is pushed
      (`feature/000951-chudmax-k8s-phase-15b`); the coordinator runs live-fire
      (promotion `Succeeded`, rollback `Failed`) and returns sanitized
      receipts; the final PR opens after they land.
