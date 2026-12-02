# Phase 15b live-fire receipts (sanitized — 100% PASS, both legs)

Executed on the live single-node k3s scratch cluster (2026-12-02 UTC). All
receipts below carry names, counts, and statuses only — zero RFC1918 IPs, zero
credentials.

## Live-fire catches folded into this PR

1. **Flux v2 `HelmRelease` OCI reference:** `spec.chart.spec.sourceRef.kind: OCIRepository` is rejected by Flux v2; switched all three `HelmRelease`s to `spec.chartRef` (`kind: OCIRepository`).
2. **Implicit default-deny ingress from Phase 15a:** `NetworkPolicy/allow-monitoring-scrape-web` selects `app.kubernetes.io/name=chudmax-web` for namespace `monitoring` only, blocking `flux-system` (`traefik` + `loadtester`) until additive `NetworkPolicy/chudmax-web-canary-ingress` was added.
3. **Post-traffic idle `0/0 = NaN` in `chudmax-http-success-rate`:** After traffic stops, `sum(rate(...))` returns `0` (a non-empty vector), so `or vector(1)` did not prevent `0 / 0 = NaN`; wrapped the denominator in `clamp_min(..., 1e-9)`.
4. **Script fixes:** `REPO_ROOT` (`../../..`), DNS-based `TRAEFIK_URL`, `flux-webhook-receiver` namespace (`flux-system`), `python3` percent-encoding in `prom_query`, `"]` anchor in Prometheus JSON value regexes, and `up{job="monitoring/flagger"} == 1`.

## Leg 1 — Good upgrade promotion (`Succeeded`, `verify.sh` exit 0)

- Trigger: `kubectl -n chudmax-releases set env deployment/chudmax-web CHUDMAX_ROLLOUT=15b-good-clean`
- Live Flagger progression: `0 -> 10 -> 20 -> 30 -> 40 -> 50 -> Promoting -> Finalising -> Succeeded`
- Live Traefik 3.8.0 weighted split observed in Prometheus: `900` primary / `100` canary HTTP 200 responses (`@kubernetesgateway` labels)
- Live MetricTemplates during traffic: `chudmax-http-success-rate = 100`, `chudmax-http-p99-latency = 0.099s`
- Post-promotion `verify.sh` output (exit 0):
  - `HelmRelease flagger (flux-system): Ready`, `loadtester (flux-system): Ready`, `chudmax-web (chudmax-releases): Ready`
  - `MetricTemplates present (flux-system)`: all 4 (`chudmax-http-success-rate`, `chudmax-http-p99-latency`, `chudmax-strata-ttft-p95`, `chudmax-strata-queue-depth`)
  - `Gateway chudmax-gateway: Programmed`; pre-existing routes `flux-webhook-receiver` and `chudmax-tickets` both `Accepted=True ResolvedRefs=True`; Flagger route `chudmax-web` attached on distinct host `web.chudmax`
  - `Canary chudmax-web phase: Succeeded` (`Last Applied Spec = Last Promoted Spec = 7bbdbd4c55`)
  - `success-rate template evaluates LIVE: 100`; `4` Traefik `@kubernetesgateway` series matched; `PodMonitor monitoring/flagger: 1 UP target(s)`
  - `bearer Secret chudmax-releases/chudmax-mcp-auth: present (64-char count, value never printed)`; `values Secret chudmax-releases/chudmax-web-mcp-values: present`

## Leg 2 — Broken MCP upgrade rollback (`Failed`, `verify.sh` exit 0)

- Trigger: applied `mcp-config-broken.yaml` + `broken-upgrade-patch.yaml` (pointing `chudmax-web` MCP hub at unreachable endpoint; same image bytes)
- Live Flagger progression: stayed halted at `0%` canary weight across 5 failed `pre-rollout check smoke-test` attempts -> `Rolling back chudmax-web.chudmax-releases failed checks threshold reached 5` -> `Canary failed! Scaling down chudmax-web.chudmax-releases`
- Post-rollback `verify.sh` output (exit 0):
  - `Canary chudmax-web phase: Failed` (`Last Applied Spec: 6b4b876cbd`, `Last Promoted Spec` preserved at `7bbdbd4c55`)
  - `VERDICT: a rollback is recorded (phase Failed — the broken upgrade's outcome)`
  - `success-rate template evaluates LIVE: 100`; `4` Traefik `@kubernetesgateway` series matched; `PodMonitor monitoring/flagger: 1 UP target(s)`
  - Gateway boundary intact (`chudmax-gateway` Programmed; `flux-webhook-receiver` and `chudmax-tickets` undisturbed).
