# Design: Phase 15a — Live Prometheus Monitoring Stack on the Scratch k3s Cluster

The kit follows the phase-11..14 operating mode: scripts run on the k3s host from a repo
checkout, output is masked (RFC1918 → `<RFC1918>`/`<NODE-IP>`, `Bearer <v>` →
`Bearer <MASKED>`), and sanitized receipts are pasted back. The `k8s/monitoring/` module
is applied AS-IS — the design work is the **install order, the MetricTemplate deferral,
and the engine's Bearer authorization wiring**.

## Deliverable tree (urmanac/chudmax-mcp)

```
k8s/placement/phase-15a/
  README.md                     run order, env contract, deferral + Flux notes, honest framing
  install.sh                    preflight → stack → secret → configs → auth patch → waits
  verify.sh                     live-fire receipts (targets up, series ingested, alerts loaded)
  engine-metrics-auth-patch.yaml  the Bearer authorization block (Secret NAME only — committable)
  receipts.md                   the coordinator's sanitized receipts (stub first, filled after live-fire)
.github/workflows/placement-validate.yml   + phase-15a job
```

No overlay kustomization — see D1 for why the patch-file route wins.

## Verified facts this kit stands on (do not re-speculate)

1. Flux v2.10.1 (7 controllers incl. source-watcher) live in `flux-system`, metrics on port
   name `http-prom` :8080; Flux's shipped allow-scrape NetworkPolicy admits cross-ns :8080
   (no companion policy needed — `podmonitor-flux.yaml`'s documented premise holds).
2. Mirrored Traefik 43.0.0 live in `flux-system`, hostNetwork, port name `metrics` :9100,
   `addServicesLabels/addRoutersLabels=true` (so `traefik_service_requests_total` carries
   the `service` label the MetricTemplate queries need — 15b's problem, but the data flows).
3. `chudmax-engine:0.1.0` live in `chudmax-releases`: selectorless Service
   `chudmax-engine-chudmax-engine:8080` (label `app.kubernetes.io/name: chudmax-engine`)
   pointing at the host engine via installer EndpointSlice.
4. The live Strata engine has `api_key=true` → `/metrics` needs `Authorization: Bearer`;
   an API-keyed Strata skips the Host guard, so the IP-literal scrape works (verified
   premise in `servicemonitor-chudmax-engine.yaml`).
5. Flagger CRDs (`flagger.app/v1beta1 MetricTemplate`) are NOT installed → any apply of
   `configs/` including `metrictemplates.yaml` fails. Phase 15b installs Flagger.
6. Chart source verified: `controllers/kube-prometheus-stack/repository.yaml` pins
   **upstream** `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack`
   (semver `69.x`) — public, anonymous pull; no mirror in the path.
7. The fleet GitRepository ALREADY exists as a manifest: phase-12's
   `k8s/placement/phase-12/fleet-gitrepository.yaml` (GitRepository `chudmax-mcp` →
   https://github.com/urmanac/chudmax-mcp, branch main, no auth — public repo), created
   deliberately unconsumed. Phase 15a only receipts/ensures it; it does not consume it.
8. k3s netpol enforcement is real on this box (the phase-13 lesson) EXCEPT pod→host-IP
   egress was excused — which is exactly the scrape paths (Prometheus pod → node IP :9100
   for hostNetwork Traefik, Prometheus pod → host LAN IP for the engine EndpointSlice).

## Install path (the run order)

```mermaid
flowchart TD
    A[install.sh preflight: kubectl + kubeconfig fail-fast, no hang] --> B[Receipts: flux-system pods, Traefik, engine Service + EndpointSlice, chudmax-mcp-auth Secret, GitRepository chudmax-mcp — apply phase-12's file if missing]
    B --> C["kubectl apply -k k8s/monitoring/controllers (Namespace + OCIRepository + HelmRelease)"]
    C --> D[Wait bounded: OCIRepository Ready, HelmRelease Ready — CRDs land with install.crds: Create]
    D --> E["Create Secret chudmax-engine-metrics-auth in monitoring (token copied from chudmax-mcp-auth, or STRATA_API_KEY; dry-run apply — idempotent, value never printed)"]
    E --> F["kubectl apply -f the EIGHT config files (metrictemplates.yaml EXCLUDED — printed note)"]
    F --> G["kubectl patch servicemonitor/chudmax-engine -n monitoring --type=json --patch-file engine-metrics-auth-patch.yaml"]
    G --> H[Wait: monitoring pods Ready; negative assert no alertmanager/grafana workloads]
    H --> I[Print: run ./verify.sh]
```

Exit codes inherit the phase-14 convention: 2 = environment/secrets, 3 = gate/convergence,
4 = a receipt failed. Both scripts fail fast with no cluster
(`(kubectl not found|no kubeconfig found)` — no hang).

## Key decisions

- **D1 — No cross-tree kustomize overlay; per-file `-f` + `kubectl patch` instead.**
  `kubectl apply -k` enforces `LoadRestrictionsRootOnly`: a phase-15a kustomization
  referencing `../../monitoring/controllers` dies with "file is not in or below <root>".
  And kustomize cannot drop `metrictemplates.yaml` from the `configs/` base. So:
  `kubectl apply -k k8s/monitoring/controllers` (its own root ✓) + `kubectl apply -f`
  each config file (root-only irrelevant for -f; the files pin explicit namespaces — the
  configs profile sets NO kustomization-level namespace on purpose, verified in its
  header) + a committed json6902 patch file for the engine auth block. The base stays
  authoritative; the patch is additive and idempotent. The explicit file list in
  install.sh doubles as the mechanical deferral proof (CI greps it).
- **D2 — MetricTemplates deferred to 15b.** `metrictemplates.yaml` needs
  `flagger.app/v1beta1` CRDs that only Flagger's install creates. 15b lands the templates
  (with Flagger) against the already-live full-stack Prometheus endpoint
  (`http://kube-prometheus-stack-prometheus.monitoring:9090` — what the file already
  pins). The `podmonitor-flagger.yaml` PodMonitor still applies in 15a (operator CRD,
  exists post-HelmRelease) and idles as an empty pool.
- **D3 — Engine auth: name-only patch + runtime token copy.** The committed patch adds
  `spec.endpoints[0].authorization = {type: Bearer, credentials: {name:
  chudmax-engine-metrics-auth, key: token}}`. install.sh creates that Secret in the
  ServiceMonitor's namespace (`monitoring` — where the operator resolves it) by copying
  the token from Secret `chudmax-mcp-auth` (chudmax-releases, key `token` — the live
  engine's api_key is the credential tickets-mcp already uses), with `STRATA_API_KEY`
  as the escape hatch. `--dry-run=client -o yaml | kubectl apply -f -` keeps re-runs
  idempotent; the value never prints.
- **D4 — Chart source stays upstream (verified).** `repository.yaml` already pins upstream
  69.x via OCIRepository with the chart-tar layerSelector. No 15a change; the mirror
  question is Open Question 1.
- **D5 — `kustomization-flux.yaml` stays OFF in 15a.** Flux would reconcile `configs/`
  from the fleet GitRepository and fail on the MetricTemplate CRD (and pre-merge it
  couldn't even see 15a's changes). 15b owns turning the pair on. install.sh only
  receipts the GitRepository (apply phase-12's `fleet-gitrepository.yaml` if missing —
  idempotent, no auth).
- **D6 — Dashboards ConfigMap included (parity).** Dormant with Grafana off, but keeps
  the applied set identical to what the configs profile reconciles, so 15b doesn't
  backfill. Flagged as Open Question 4 in case leanness wins.
- **D7 — NetworkPolicy union re-checked for the live cluster.** Existing selecting
  policies today: the chart's `chudmax-mcp-chudmax-mcp-ingress` (selects the mcp pods)
  and phase-13's `chudmax-mcp-traefik-ingress` (also mcp pods). The monitoring overlay's
  two policies select NEW pod sets (chudmax-web — none live, no-op today; Traefik pods).
  For Traefik: `allow-monitoring-scrape-traefik` admits monitoring-ns :9100 and keeps
  80/443 open to all — additive vs the no-policy baseline that exists today; if
  kube-router skips enforcement on hostNetwork pods (likely), the policy is a no-op for
  the data plane either way. No previously-admitted path narrows.
- **D8 — Verification via `kubectl get --raw` service-proxy, no probe pod.**
  `/api/v1/namespaces/monitoring/services/http:kube-prometheus-stack-prometheus:9090/proxy/...`
  reaches targets/query/rules with plain kubectl auth on the scratch cluster. (The
  phase-14 probe-pod pattern remains the fallback if the proxy path is ever blocked.)
  ALL output passes the mask helper — the targets/rules JSON carries pod IPs and the
  engine's LAN EndpointSlice address (RFC1918).
- **D9 — CI job shape** reuses the placement-validate.yml phase-13/14 pattern:
  shellcheck + no-cluster fail-fast (timeout 60, alternation grep) + hygiene greps +
  kustomize v5.4.3/kubeconform v0.6.7 strict with the datreeio CRDs catalog (same pins
  monitoring-validate.yml receipts). No helm needed in this job.

## The verification receipts (verify.sh)

1. No-cluster fail-fast (the CI-required die message).
2. Stack receipts: HelmRelease Ready; Prometheus pod Ready; kube-state-metrics + operator
   pods Ready; NEGATIVE: no `alertmanager-*`/`grafana-*` workloads in `monitoring`.
3. Live scrape targets (`/api/v1/targets`, state=active): the three pools
   (`podMonitor/monitoring/flux-system`, `podMonitor/monitoring/gateway-traefik`,
   `serviceMonitor/monitoring/chudmax-engine`) present with every target `health:"up"`.
   Job-label naming is prefix-matched (`podMonitor/<ns>/<name>...`) — not exact-index.
4. Ingestion proofs (`/api/v1/query`): `count(gotk_resource_info)` ≥ 1;
   `count(traefik_service_requests_total)` ≥ 1; `count({__name__=~"vllm:.*"})` ≥ 1;
   `count({__name__=~"strata:.*"})` ≥ 1.
5. Rules loaded (`/api/v1/rules`): the `chudmax.*` groups present (e.g.
   `chudmax.strata-gpu`).
6. Boundary re-receipts: GitRepository `chudmax-mcp` exists/Ready; the phase-13 route
   objects still Accepted/ResolvedRefs; the tickets Service still :8080 (the overlay
   didn't sever anything).

## Footprint note (single-node scratch budget)

kube-prometheus-stack 69.x with Alertmanager off + Grafana disabled leaves: operator,
Prometheus (200m/200Mi requests, retention 24h), kube-state-metrics, and node-exporter
(chart default, stays on — the box's health becomes queryable, not scope creep). First
install pulls images from quay.io/registry.k8s.io (public); the HelmRelease wait budgets
~15 min (env-tunable) for the box's pull speed.

## Gotchas & learnings for the implementing agent

- **LoadRestrictionsRootOnly is the overlay killer** — any overlay composing sibling
  dirs (`phase-15a` → `../../monitoring/...`) fails under `kubectl -k`; kustomize also
  can't remove resources from a base. Per-file `-f` + patch is the pattern that works.
- **The configs profile pins explicit namespaces per file** (NO kustomization-level
  `namespace:` — verified in its header, kustomize's namespace transformer would override
  per-file pins). This makes plain `kubectl apply -f` per file safe.
- **CRD ordering is the wait chain**: config objects need the operator CRDs → wait for
  HelmRelease Ready (install.crds: Create) BEFORE applying configs.
- **The engine scrape target is a host LAN IP** — it WILL appear in targets/endpoint
  output; the mask helper is not optional. The CI RFC1918 grep covers the repo; the
  runtime mask covers the pasted receipts.
- **`podMonitor-flagger` pool is empty until 15b** — don't assert its target health.
- **Job-label prefixes** for target asserts: `podMonitor/monitoring/flux-system...`,
  `serviceMonitor/monitoring/chudmax-engine...`.
- **Honest framing** (phase-14 precedent): the scripts prove scraping/ingestion/alerts;
  they do NOT prove Grafana dashboards (disabled) or any Flagger analysis (15b).

## Implementation notes (2026-12-02 — implemented on `feature/000950-phase-15a-live`)

- Implemented + pushed as commit `814a9e4` (kit files + the `phase-15a` CI job);
  `k8s/monitoring/` untouched (git status proof).
- **The three approved live-verified catches are wired**: (1) `node-exporter-off-patch.yaml`
  (HelmRelease merge patch, `nodeExporter.enabled=false`) applied immediately after the
  controllers apply — before the chart artifact resolves; a lost race still converges
  (the patch triggers an upgrade that removes the DaemonSet). (2) the metrics Secret
  lives in `monitoring` (the ServiceMonitor's OWN namespace) with a preflight receipt;
  (3) the engine Service label/port receipt (zero manifest edits needed).
- **shellcheck SC1007 on the `CDPATH= cd` idiom** → replaced with an early
  `unset CDPATH` + plain `cd -- "$(dirname -- "$0")"` (phase-13/14 avoid SCRIPT_DIR
  entirely; keeping it was worth the two-line fix).
- **Operator-precedence bug caught in review**: `"$(kubectl ... || true | grep x)`
  parses as `kubectl || (true | grep x)` — the grep ONLY runs on the failure branch, so
  the negative assert would never fire. Correct form: `"$(kubectl ... | grep x || true)`.
- **The kubeconfig leg improved over the phase-14 idiom**: the copied shape exported
  `/etc/rancher/k3s/k3s.yaml` unconditionally — breaking runs on hosts with ONLY
  `~/.kube/config`. Now prefers whichever kubeconfig file exists; the accepted die
  message (`no kubeconfig found`) is unchanged for CI.
- **The mechanical deferral grep forced the metrictemplates FILENAME out of
  install.sh entirely** (prose included) — it lives in the kit README only; install.sh
  says "the Flagger MetricTemplates file". A grep over comments is not mechanical.
- **The Prometheus CR's condition TYPE is a guess** (`Ready` may not exist across
  operator versions) → verify.sh receipts the Prometheus STATEFULSET instead
  (`readyReplicas`/`replicas` jsonpath) — guess-free.
- **Local validation receipts**: bash -n ✓, shellcheck clean ✓, kustomize v5.4.3 build
  + kubeconform v0.6.7 strict = 13/13 valid ✓, no-cluster fail-fast exercised on both
  scripts (exit 2, accepted message, no hang) ✓, mask rules functionally proven
  (RFC1918 classes + Bearer masked; public RFC5737 + ports untouched) ✓, the embedded
  python parsers + query-pair splitting tested on synthetic JSON ✓.
- **URL-encoding discipline for the Prometheus query API** (no curl; `kubectl get
  --raw`): `(`=`%28`, `)`=`%29`, `{`=`%7B`, `}`=`%7D`, `"`=`%22`, `=`=`%3D`, `:`=`%3A`,
  `+`=`%2B` (a literal `+` decodes as a SPACE). Family counts use `count({__name__=~"vllm:.+"})`.
- **Query-pair parsing**: `label="${pair%%count%28*}"` + `q="count%28${pair#*count%28}"`
  — labels carry prose/`:`; the encoded query carries no raw `:`, so the split is
  unambiguous.

## Round-2 learnings (the live-fire's four operator-semantics lessons — 2026-12-02)

The live run (verify.sh exit 0, 100% pass) exposed four bugs ONLY a live
Prometheus Operator + k3s run could show — fixed DIRECTLY in `k8s/monitoring/`
(per the coordinator: so Flux cannot revert them at the 15b turn-on). These are
the transferable lessons for any future monitoring module work:

1. **Empty `namespaceSelector: {}` in monitoring.coreos.com/v1 means ONLY the
   monitor's own namespace — NOT all namespaces.** (Unlike a k8s NetworkPolicy,
   where empty selectors match everything.) Cross-namespace monitors need
   `namespaceSelector: {any: true}`. Fixed in podmonitor-gateway,
   podmonitor-flagger, servicemonitor-chudmax-engine, servicemonitor-chudmax-web.
2. **The operator's default service discovery role is `endpoints` (the legacy
   v1/Endpoints object).** A selectorless Service whose targets exist only as a
   modern `discovery.k8s.io/v1` EndpointSlice is INVISIBLE to default discovery
   — set `prometheusSpec.serviceDiscoveryRole: EndpointSlice`.
3. **The chart's release-scoped selector defaults hide objects**: without
   `*SelectorNilUsesHelmValues: false`, `ruleSelector` defaults to
   `release: kube-prometheus-stack` (the chudmax PrometheusRule — labeled
   `component: monitoring` — was dropped, 0 groups loaded) and the label-restricted
   `serviceMonitorSelector` dropped the chart's OWN kube-state-metrics
   ServiceMonitor (labeled `component: metrics` — `gotk_resource_info` stayed 0).
   Use open selectors + `NilUsesHelmValues: false` for all three (monitor/podMonitor/rule).
4. **Prometheus relabels `labels.job`** — the targets API's stable operator
   names live in `scrapePool` (`podMonitor/monitoring/flux-system/0`), while
   `labels.job` reads `monitoring/flux-system` / `chudmax-engine-chudmax-engine`.
   Assert on `scrapePool`.

Script-level round-2 fixes (receipt shapes, live-verified): the Flux controller
pod label is `app=<name>` (not `app.kubernetes.io/name=`); Gateway API ROUTE
conditions live under `.status.parents[0].conditions` (`.status.conditions` is
absent on HTTPRoute — the Gateway CR itself keeps top-level conditions); and
**`chudmax-mcp-auth` ≠ the engine's API key** (the tickets-mcp bearer is a
DIFFERENT credential from Strata's `/metrics` key — the donor fallback was a
design error, now removed).

Chart-source note (unchanged in 15a, raised for 15b): the live install pulled
from the mirrored `oci://ghcr.io/urmanac/charts/kube-prometheus-stack` (69.8.2)
while `repository.yaml` pins upstream — re-pointing before the Flux turn-on is
the pending 15b decision (receipts.md records it).
