# Implementation Tasks: Chudmax K8s Phase 15b Live Flagger Canary Rollout

## Kit scaffolding

- [~] Create `k8s/placement/phase-15b/` with `README.md` (run order, env
      contract table, receipts guide, exit codes 2/3/4 per the 15a convention)
- [~] Add `ocirepositories.yaml` + `helmrelease-flagger.yaml` /
      `helmrelease-loadtester.yaml` (mirror chart refs 1.45.0 / 0.39.0,
      `meshProvider: gatewayapi:v1`, `prometheus.install: false`, images from
      the mirror)
- [ ] Add `helmrelease-chudmax-web.yaml` (chart `oci://ghcr.io/urmanac/chudmax-web`
      0.1.0, `service.enabled: false`, `mcpConfig` → `chudmax-mcp-chudmax-mcp`
      with the auth header referenced by Secret name only, host allowlist for
      `web.chudmax` + mid-form Service names)

## metrictemplates fix (the one code change in k8s/monitoring/)

- [ ] Fix `chudmax-http-success-rate` in `k8s/monitoring/configs/metrictemplates.yaml`:
      `{{ target }}`/`{{ namespace }}`/`{{ interval }}` variables,
      `@kubernetesgateway` service-label regex anchored on the verified
      anatomy, `code!~"5.."` numerator + `or vector(...)` NaN/empty guard
- [ ] Add `chudmax-http-p99-latency` template (p99 of
      `traefik_service_request_duration_seconds_bucket`, same service regex)

## Canary choreography

- [ ] Add `canary-chudmax-web.yaml` in `chudmax-releases` (interval 1m,
      stepWeight 10, maxWeight 50, threshold 5, progressDeadlineSeconds 300,
      gatewayRef `flux-system/chudmax-gateway`, hosts `[web.chudmax]`, the two
      templateRefs, pre-rollout smoke suite against the canary Service DNS,
      background `hey` load-test webhook — `${TRAEFIK_URL}` envsubst'd)
- [ ] Add `broken-upgrade-patch.yaml` (JSON patch: hub config → dead MCP
      endpoint; same image bytes)
- [ ] Write `install.sh` (preflight fail-fast → flagger → wait CRDs →
      `kubectl apply -f metrictemplates.yaml` → chudmax-web with bearer
      materialized from Secret `chudmax-releases/chudmax-mcp-auth` or
      `MCP_BEARER` → Canary → waits; token never printed, no committed token)
- [ ] Write `verify.sh` (receipts: HelmReleases/pods Ready, Gateway Programmed
      + both existing routes still Accepted/ResolvedRefs + Flagger-generated
      route Accepted, MetricTemplates live-queryable via the 15a
      service-proxy technique, `monitoring/flagger` PodMonitor target UP,
      promotion `Succeeded` + rollback `Failed` trails, sanitized)
- [ ] Add `receipts.md` skeleton for the coordinator's sanitized paste

## CI

- [ ] Add the phase-15b job to `.github/workflows/placement-validate.yml`:
      shellcheck + `bash -n` + RFC1918 grep + Bearer-literal grep +
      metrictemplates template-variable regression tripwire, all fail-fast

## Flux turn-on (conditional — see open question 4)

- [ ] Pre-validate the `k8s/monitoring/` Kustomization (metrictemplates now
      applies cleanly once the flagger CRDs exist); document its apply timing
      (post-merge) or wire the coordinator's branch-override apply

## Live-fire handoff (the deliberate pause)

- [ ] Run shellcheck + CI job locally; confirm zero hygiene findings
- [ ] STOP before opening the PR — hand the run order to the coordinator for
      live-fire (promotion `Succeeded`, rollback `Failed`); the final PR with
      filled `receipts.md` opens after sanitized receipts return
