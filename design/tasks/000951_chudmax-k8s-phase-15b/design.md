# Design: Chudmax K8s Phase 15b Live Flagger Canary Rollout

## Context

Phase 7 rehearsed this canary chain in kind against a one-pod Prometheus with
Strata-native pod metrics; phase 15a turned the real monitoring stack on live
and proved scraping/ingestion. Phase 15b is the same choreography executed
against the **live** cluster and the **live** Prometheus — where three
live-verified realities differ from the rehearsal and drive this design:

1. **Traefik 3.8.0 Gateway-API service labels** (seen in live Prometheus):
   `httproute-<ns>-<route>-gw-flux-system-chudmax-gateway-ep-web-0-<hash>-svc-<ns>-<svc>-0@kubernetesgateway`
   — the `@kubernetescrd` suffix phase 7's Traefik-observer docs show does NOT
   occur on this cluster; canary queries must anchor on `@kubernetesgateway`.
2. **Flagger MetricTemplate variables** are `{{ target }}`, `{{ namespace }}`,
   `{{ interval }}` — the committed
   `k8s/monitoring/configs/metrictemplates.yaml` uses `{{ .TargetService.Name }}`
   (wrong context) and must be fixed.
3. **Zero-5xx windows** make a `code=~"5.."` numerator resolve to an empty
   vector (and any 0/0 to NaN) — Flagger counts empty/NaN as a failed check,
   so the query needs the guard described in D3.

## Architecture

| Piece | Namespace | Source (mirror only) |
|---|---|---|
| Flagger controller (`meshProvider: gatewayapi:v1`, `prometheus.install: false`) | `flux-system` | chart `oci://ghcr.io/urmanac/charts/flagger` 1.45.0, image `ghcr.io/urmanac/fluxcd/flagger:1.45.0` |
| Loadtester | `flux-system` | chart `oci://ghcr.io/urmanac/charts/loadtester` 0.39.0, image `ghcr.io/urmanac/fluxcd/flagger-loadtester:0.39.0` |
| chudmax-web Deployment + Canary + Flagger's generated Services/HTTPRoute | `chudmax-releases` | chart `oci://ghcr.io/urmanac/chudmax-web` 0.1.0, image `ghcr.io/urmanac/chudmax/web:0.1.0` |
| MetricTemplates (fixed) | `flux-system` (already committed there) | `k8s/monitoring/configs/metrictemplates.yaml` |

```mermaid
flowchart LR
  hey[loadtester: hey] -->|Host: web.chudmax| T[Traefik :9100 metrics]
  T -->|traefik_service_requests_total @kubernetesgateway| P[Prometheus kube-prometheus-stack-prometheus.monitoring:9090]
  F[Flagger] -->|custom MetricTemplates| P
  F -->|steps weights| GW[Gateway flux-system/chudmax-gateway]
  GW --> R1[HTTPRoute flux-webhook-receiver — untouched]
  GW --> R2[HTTPRoute chudmax-tickets — untouched]
  GW --> R3[HTTPRoute chudmax-web — Host: web.chudmax, Flagger-generated]
  R3 --> S1[chudmax-web-primary]
  R3 --> S2[chudmax-web-canary]
  W[chudmax-web pods] -->|Bearer| MCP[chudmax-mcp-chudmax-mcp:8080 tickets]
```

Rationale for namespaces: `chudmax-releases` is already in the Gateway's
`allowedRoutes` (live-verified); Flagger + loadtester sit in `flux-system`
beside the Gateway and match `metrictemplates.yaml`'s existing namespace (the
flux2 convention) and the `monitoring/flagger` PodMonitor's
`namespaceSelector: {any: true}`.

## Key Decisions

**D1 — chart install via Flux objects, applied with kubectl (no helm CLI).**
Mirror the 15a kit pattern: committed `OCIRepository` + `HelmRelease` objects
in `k8s/placement/phase-15b/`, applied by install.sh; helm-controller does the
install. This keeps the k3s host dependency set identical to 15a and the fleet
convention intact.

**D2 — the web chart installs with `service.enabled: false`; Flagger owns the
Services and the HTTPRoute.** Canary `spec.service.port/targetPort: 8080`,
`gatewayRefs` → `chudmax-gateway/flux-system`, `hosts: [web.chudmax]` (scratch
doc name, distinct from the live `chudmax` host of `/mcp`, so the attach
collides with nothing). Flagger's gatewayapi support creates and attaches the
route; the Gateway object is never modified — existing routes cannot detach.

**D3 — metrictemplates.yaml fix (the phase's core code change).** Rewrite
`chudmax-http-success-rate` so it:
- uses `{{ target }}` / `{{ namespace }}` / `{{ interval }}` (Flagger's
  template context);
- anchors the service regex on the verified label anatomy, e.g.
  `service=~"httproute-{{ namespace }}-{{ target }}-gw-.*svc-{{ namespace }}-{{ target }}-(primary|canary).*@kubernetesgateway"`,
  with the exact tail wildcarded (the `<hash>`/`-0` segments vary);
- guards the ratio: numerator counts `code!~"5.."` (a real number when zero
  5xx exist, instead of an empty vector) and the whole expression carries an
  `or vector(<fallback>)` for empty windows; fallback constant per the open
  question (default 100 = "unmeasurable counts as healthy").
The ttft/queue-depth templates use no target variables and stay untouched. A
second template `chudmax-http-p99-latency` (p99 of
`traefik_service_request_duration_seconds_bucket`, same service regex) is
added so the analysis has the phase-7 two-metric shape (success rate + p99).
Thresholds live in the Canary, set leniently for live chat traffic
(`thresholdRange.min` ~99% success, `max` ~10s p99) and tunable during
live-fire.

**D4 — MetricTemplates apply AFTER Flagger lands.** Order in install.sh:
flagger (brings the `flagger.app/v1beta1` CRDs) → `kubectl apply -f
k8s/monitoring/configs/metrictemplates.yaml` → chudmax-web → Canary. This is
the turn-on 15a explicitly deferred. The Flux `kustomization-flux.yaml` for
`k8s/monitoring/` is delivered pre-validated; applying it waits for the branch
to reach `main` (open question 4).

**D5 — bearer for the tickets MCP is injected at install time.** install.sh
reads the token from the existing Secret `chudmax-releases/chudmax-mcp-auth`
(key `token`) or accepts `MCP_BEARER` (15a's `STRATA_API_KEY` pattern), and
materializes the hub's `mcpConfig` auth header into the chart values at
install time (envsubst into a temp overlay, deleted after apply). Committed
files reference the Secret by name only; the token never prints and receipts
as a character count. If `helm show values` reveals a Secret-backed /
env-interpolation mechanism for mcpConfig headers, prefer it so the token
never even lands in the HelmRelease spec.

**D6 — good upgrade trigger = benign pod-template change.** `kubectl set env
deployment/chudmax-web CHUDMAX_ROLLOUT=15b-good` (same image bytes — no
registry writes; Flagger clones the modified spec as the canary). Alternative
recorded in open question 3: coordinator retags 0.1.0 → 0.1.1 in the mirror.

**D7 — broken upgrade = broken hub config, same image bytes.** One JSON patch
on the Deployment (committed, name-only — phase-7's `mcp-config-broken.yaml`
mechanism): point the hub config at a dead MCP endpoint. The hub silently
omits the unreachable server → `/v1/mcp/tools` differs / lacks tickets → the
pre-rollout smoke-test webhook fails → Flagger halts → rollback, phase
`Failed`. Metrics stay healthy; the webhook is the tripwire, exactly as in
phase 7.

**D8 — canary analysis shape** (proven in phase 7, retargeted): `interval: 1m`,
`stepWeight: 10`, `maxWeight: 50`, `threshold: 5`,
`progressDeadlineSeconds: 300` (live image pulls need more slack than kind's
pre-pulled 60s). Pre-rollout smoke suite curls the canary Service DNS directly
(weight is 0 at pre-rollout — the gateway path can't reach the canary yet) and
asserts: `/health`, byte-equal `/v1/mcp/tools` primary-vs-canary with tickets
present, tickets selftest questions `ok:true`, a 200 chat. The load-test
webhook (`hey -z 50s -q 10 -c 2` POST `/v1/chat/completions`, `-host
web.chudmax`, no `metadata.type` → Flagger answers `202` and the load streams
in the background through each 1m window) keeps traffic flowing so the Traefik
metric windows are never empty. The web pods' Host guard must accept the
route host + the mid-form Service DNS names — set the chart's host-allowlist
values accordingly (key confirmed at implementation, open question 2).

**D9 — order of the live-fire story: promote first, then roll back.** The
good upgrade runs first (leaves primary healthy, proves the happy path), then
the broken upgrade proves the rollback. Final state: primary = healthy
`0.1.0`. verify.sh receipts both trails (`kubectl get canary -o json` phases
+ flagger events) sanitized.

**D10 — the Gateway boundary is asserted, not assumed.** verify.sh re-receipts
`flux-webhook-receiver` + `chudmax-tickets` Accepted/ResolvedRefs and the
Gateway Programmed after the canary install — the same boundary check 15a
used — proving "attached beside, detached nothing".

## Deliverables (urmanac/chudmax-mcp)

| File | What |
|---|---|
| `k8s/placement/phase-15b/README.md` | run order, env contract, receipts guide |
| `k8s/placement/phase-15b/install.sh` | preflight → flagger → metrictemplates → chudmax-web (+bearer) → Canary → wait |
| `k8s/placement/phase-15b/verify.sh` | live-fire receipts (Ready, boundary, template query sanity, flagger PodMonitor up, canary phases) |
| `k8s/placement/phase-15b/ocirepositories.yaml` + `helmrelease-*.yaml` | the three mirrored chart installs (no token in any committed file) |
| `k8s/placement/phase-15b/canary-chudmax-web.yaml` | the Canary CRD (envsubst: `${TRAEFIK_URL}`) |
| `k8s/placement/phase-15b/broken-upgrade-patch.yaml` | the JSON patch for D7 |
| `k8s/placement/phase-15b/receipts.md` | skeleton; coordinator pastes sanitized output |
| `k8s/monitoring/configs/metrictemplates.yaml` | the D3 fix (+ the p99 template) |
| `.github/workflows/placement-validate.yml` | phase-15b CI job (D11) |

**D11 — CI job.** Steps, all fail-fast (`set -e`): shellcheck both scripts;
`bash -n`; `kubectl`-absent-tolerant env grep; RFC1918 regex grep over the new
dir + the metrictemplates diff; Bearer-literal grep (allowing `Bearer
<MASKED>`-style doc placeholders); a regression tripwire asserting
metrictemplates.yaml contains `{{ target }}`/`{{ interval }}` and no
`{{ .TargetService.Name }}`.

## Implementation notes (from the implementing session, 2026-12-02)

- **The engine-attach resolution (source-verified):** Strata's pinned source
  (`serve/server.py` @ `de34ebaa`) shows `--engine strata` spawns a RESIDENT
  LOCAL engine process — impossible inside the web pod, exactly as the chart's
  comment says. The web stays `--engine mock`; the hub reaches the outside
  world via `--mcp-config` (Streamable HTTP transport, per-server `headers`
  SUPPORTED — `serve/mcp.py`'s HttpTransport merges `cfg["headers"]` into
  every request). The reviewer's re-stated "pointing at the live Strata engine
  via chudmax-engine-chudmax-engine:8080" is resolved as: co-located beside
  the engine pointer Service; the hub connects to tickets-mcp (bearer); the
  canary's quality signal is the live Traefik+Prometheus path. Flagged to the
  user for confirmation before live-fire.
- **The mcpConfig surface (chart-verified):** the chart renders `.Values.mcpConfig`
  VERBATIM into a ConfigMap (`config.json: {{ .Values.mcpConfig | toJson }}`)
  — so the valuesFrom Secret's values.yaml carries the WHOLE
  `{"mcpServers": {...}}` object, bearer header included. The committed
  HelmRelease carries NO mcpConfig key (CI greps `^ +mcpConfig:`).
- **The podLabels catch:** the 1.45.0 flagger chart's pods carry ONLY
  `app.kubernetes.io/*` labels, but the idle `monitoring/flagger` PodMonitor
  selects the legacy `app: flagger` — without the chart's `podLabels:
  {app: flagger}` passthrough the pool would idle EMPTY for ever. Caught by
  reading the chart's deployment template, not guessed.
- **The 0/0-guard shape (better than a single trailing fallback):** a trailing
  `or vector(X)` catches only EMPTY results, never NaN (a NaN element EXISTS
  so `or` never fires). The shipped template or-vectors BOTH ratio operands
  (numerator `or vector(0)` — kills the zero-5xx empty vector; denominator
  `or vector(1)` — kills the idle 0/0 NaN) → a finite number in EVERY state.
  The p99 template keeps NO fallback: an empty p99 means no traffic, which
  the analysis fails on via that metric (the load-test webhook guarantees
  traffic each window). verify.sh therefore asserts the success-rate value is
  ALWAYS numeric (NaN/empty = broken template, exit 4).
- **Bash gotcha (bit me):** a FAILING EXIT trap OVERRIDES the explicit exit
  code (`cleanup() { [ -n "$T" ] && rm ...; }` returned 1 when empty and
  clobbered `exit 2` → 1). End every trap function with `return 0` — or never
  rely on `&&`-chains in traps. Phase-kit authors: this silently corrupts the
  2/3/4 exit-code contract CI and the coordinator branch on.
- **The broken patch's index safety:** the JSON patch test-pins args indexes
  6/7 (`--mcp-config` at 6, the path at 7) AND install.sh receipts the live
  rendered args before the coordinator is handed the patch — a chart-shape
  drift fails loudly at install, not silently at the live-fire.
- **Secret-before-HelmRelease ordering:** the valuesFrom Secret is created
  BEFORE the chudmax-web HelmRelease is applied — no failure window for
  helm-controller (a missing valuesFrom Secret makes the release fail once
  and only self-heal on the next reconcile).
- **monitoring-validate's promtool mechanics:** every MetricTemplate `query:`
  is regex-extracted, dedented by exactly 4 spaces and wrapped in a scratch
  recording rule — multiline queries work (my p99 is multiline); the queries
  must parse as PLAIN PromQL (the Go-template braces live inside quoted
  matchers). The RFC1918/credential hygiene greps in monitoring-validate AND
  placement-validate both run over the changed file on the PR.
- **CI YAML gotcha:** a GitHub step `name:` containing a colon+space
  (`kubeconform: Flux`) breaks YAML parsing ("mapping values are not allowed
  here") — em-dashes in step names.
- **chart value keys verified from the pinned chart sources** (not guessed):
  flagger 1.45.0 (`crd.create` default FALSE — set true; `prometheus.install`;
  `metricsServer`; `podLabels`), loadtester 0.39.0 (`image.repository/tag`,
  service port 80), chudmax-web 0.1.0 (`fullnameOverride`, `service.enabled`,
  `engineMode`, `allowedHosts` list-joined into `STRATA_ALLOWED_HOSTS`,
  `mcpConfig`, port 8080, IP-literal Hosts pass the DNS-rebinding guard so
  the kubelet's podIP readiness probes pass — phase-6/7 proven).

## Learnings for future agents

- This repo's placement kits (phase 11→15a) follow one convention: committed
  README + install.sh + verify.sh + name-only patch files, exit codes
  2/3/4, coordinator runs live-fire and pastes sanitized receipts — reuse it.
- Phase 7's fixtures (`k8s/canary/`) are the mechanical source of truth for
  Flagger choreography (background load-test webhook without
  `metadata.type` → `202`; pre-rollout curls Service DNS directly; the
  `-primary`/`-canary` mid-form host names in the app's allowlist).
- MetricTemplates are stored in `flux-system` and referenced cross-namespace
  by explicit `templateRef.namespace` — Flagger resolves them there.
- `k8s/monitoring/configs/servicemonitor-chudmax-web.yaml` already exists and
  idled through 15a (no web pods); optionally receipt it against Flagger's
  generated Services in verify.sh.
- Live Prometheus is reached in-scripts via `kubectl get --raw` service-proxy
  of `http:kube-prometheus-stack-prometheus:9090` (15a's technique — no
  ingress, no node IPs).
- The engine metrics bearer (`chudmax-engine-metrics-auth`) is DISTINCT from
  the tickets bearer (`chudmax-mcp-auth`) — never conflate the two in scripts.
