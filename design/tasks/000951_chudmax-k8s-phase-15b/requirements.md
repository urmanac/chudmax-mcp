# Requirements: Chudmax K8s Phase 15b Live Flagger Canary Rollout

## Background

Phase 15a landed the full-stack monitoring profile on the live single-node k3s
scratch cluster and passed live-fire 100% (18/18 targets up, `vllm:*` /
`strata:*` / `gotk_resource_info` ingested). Phase 15b builds on that live
Prometheus: it deploys the mirrored **chudmax-web** chart, **Flagger 1.45.0**
and its **loadtester 0.39.0** into the live cluster, repoints the canary
MetricTemplates at the live kube-prometheus-stack, exposes chudmax-web through
the existing Traefik Gateway, and proves — live, on the real cluster — one
canary **promotion (Succeeded)** and one **broken-upgrade rollback (Failed)**.

All artifacts are pulled from the verified mirror (anonymous pull, no
credentials): charts `oci://ghcr.io/urmanac/charts/flagger` (1.45.0) and
`oci://ghcr.io/urmanac/charts/loadtester` (0.39.0), images
`ghcr.io/urmanac/fluxcd/flagger:1.45.0` and
`ghcr.io/urmanac/fluxcd/flagger-loadtester:0.39.0`, chart
`oci://ghcr.io/urmanac/chudmax-web` (0.1.0), image
`ghcr.io/urmanac/chudmax/web:0.1.0`.

## User Stories

1. **As a platform operator**, I deploy chudmax-web + Flagger + loadtester to
   the live k3s scratch cluster with one rerunnable script, so the scratch
   cluster hosts the full canary chain without any upstream (non-mirrored)
   registry access.
2. **As the web hub**, I connect my `mcpConfig` to the live tickets MCP server
   (`chudmax-mcp-chudmax-mcp:8080`, which requires `Authorization: Bearer`)
   using the token from the live Secret `chudmax-releases/chudmax-mcp-auth`
   (key `token`), so tool calls authenticate without the token ever being
   committed to the repo.
3. **As a gateway admin**, I expose chudmax-web through the existing
   `flux-system/chudmax-gateway` under a distinct hostname, so the new
   HTTPRoute attaches cleanly beside `flux-webhook-receiver` and
   `chudmax-tickets` **without detaching or modifying either**.
4. **As a canary operator**, my MetricTemplates execute correctly against the
   live Prometheus — correct Flagger template variables, correct Traefik
   3.8.0 Gateway-API service-label format (`@kubernetesgateway`), and a
   0/0-NaN guard for zero-5xx windows.
5. **As a release manager**, I see ONE live canary promotion end in phase
   `Succeeded` and ONE broken upgrade end in phase `Failed` (rolled back), both
   recorded as sanitized receipts, so progressive delivery is proven live.
6. **As CI**, `placement-validate.yml` gains a phase-15b job that shellchecks
   the scripts, fails fast, and enforces RFC1918 / Bearer / token hygiene.
7. **As a monitoring admin**, the `monitoring/flagger` PodMonitor (idle empty
   pool in 15a) now scrapes the live Flagger controller, and the Flux
   Kustomization for `k8s/monitoring/` is evaluated for turn-on now that the
   MetricTemplate CRDs exist.

## Acceptance Criteria

- [ ] `k8s/placement/phase-15b/` exists with `README.md`, `install.sh`,
      `verify.sh`, the Canary/patch YAML, chart-install manifests, and a
      `receipts.md` skeleton — mirroring the phase-15a kit conventions
      (exit codes 2=env/secrets, 3=convergence, 4=receipt; fail-fast
      preflight; no hang without a cluster).
- [ ] install.sh deploys, from the mirror only: Flagger 1.45.0
      (`meshProvider: gatewayapi:v1`, `prometheus.install: false` — the live
      kube-prometheus-stack is the metrics source), loadtester 0.39.0, and the
      chudmax-web 0.1.0 chart with `service.enabled: false` (Flagger generates
      the Services and the HTTPRoute).
- [ ] chudmax-web's hub config points at the live tickets MCP service with the
      bearer materialized at install time from the live Secret; the token
      never prints, never enters committed files, and receipts only as a
      character count.
- [ ] `k8s/monitoring/configs/metrictemplates.yaml` is fixed: the
      success-rate template uses Flagger's `{{ target }}` / `{{ namespace }}` /
      `{{ interval }}` variables (NOT `{{ .TargetService.Name }}`), matches
      Traefik's `@kubernetesgateway` service-label anatomy, and carries a
      0/0-NaN guard.
- [ ] install.sh applies the fixed MetricTemplates AFTER the Flagger CRDs
      exist, and the Canary (`chudmax-web` in `chudmax-releases`) references
      them successfully (no template-render errors in flagger logs).
- [ ] The Flagger-generated HTTPRoute attaches to `flux-system/chudmax-gateway`
      with a distinct host; the two existing HTTPRoutes stay
      Accepted/ResolvedRefs and the Gateway stays Programmed throughout.
- [ ] Live-fire produces two receipts: promotion phase `Succeeded` (after the
      pre-rollout suite + metrics pass + weights 10→50) and broken-upgrade
      phase `Failed` with rollback — both pasted sanitized into `receipts.md`.
- [ ] verify.sh proves: HelmReleases/pods Ready, Gateway boundary intact,
      MetricTemplates live-queryable (a real number, not NaN/empty, from the
      success-rate template against the primary's Traefik service label),
      PodMonitor `monitoring/flagger` has an UP target.
- [ ] `.github/workflows/placement-validate.yml` has a phase-15b job:
      shellcheck + `bash -n` + RFC1918 grep + Bearer-literal grep +
      template-variable regression tripwire, fail-fast.
- [ ] The Flux Kustomization for `k8s/monitoring/` is either turned on (if the
      branch visibility allows) or delivered pre-validated with documented
      turn-on timing.
- [ ] **The final PR is NOT opened by this task** — implementation pauses so
      the coordinator can run live-fire and return sanitized receipts.

## Non-Goals / Out of Scope

- No changes to the engine, the umbrella chart, or the phase-15a install
  (its metrictemplates skip-list stays; 15b owns the templates).
- No upstream registry pulls (mirror only), no new images built or retagged
  (the broken upgrade reuses the same image bytes with a broken hub config).
- No Grafana/dashboards work, no alert rule changes.
- No credentials, RFC1918 addresses, or real domains in committed files
  (`web.chudmax` is a scratch-cluster doc name).

## Open Questions

1. **Zero-traffic fallback constant**: when the success-rate template's
   denominator is empty (no traffic in the window), should the `or vector(...)`
   fallback report **100** (treat unmeasurable as healthy; relies on the
   load-test webhook guaranteeing traffic) or **0** (fail closed)? The
   coordinator's catch mentions `'or vector(0)'` — please confirm the wanted
   failure semantics.
2. **chudmax-web chart values surface**: the exact keys for `mcpConfig`
   (and whether it supports per-server auth headers via a plain value,
   an env-var interpolation, or a Secret reference) plus the host-allowlist
   key (the phase-7 hub stripped the port and matched `allowedHosts` exactly,
   including the mid-form canary/primary service names the pre-rollout suite
   curls). Confirmed against `helm show values` at implementation — flag if
   the bearer must land in the HelmRelease spec (in-cluster only) instead of a
   Secret-backed path.
3. **Good-upgrade trigger preference**: a benign pod-template change (env
   var / annotation, zero registry writes — the spec's primary) vs retagging
   `0.1.0` → `0.1.1` in the ghcr mirror (a "real" version bump requiring one
   coordinator registry write). Which do you want recorded as the promotion
   trigger?
4. **Flux Kustomization turn-on timing**: apply the `k8s/monitoring/`
   Kustomization only after this branch merges to main (the fleet GitRepository
   cannot see a feature branch), or have the coordinator apply it manually
   with a branch override during live-fire?
