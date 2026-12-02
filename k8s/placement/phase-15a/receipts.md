# k8s/placement/phase-15a — receipts (sanitized, LIVE-FIRE 100% PASS)

The coordinator live-fired the kit on the k3s host and pasted the receipts
below. The scripts' printed output is masked by construction (RFC1918 →
`<RFC1918>`, any `Bearer <value>` → `Bearer <MASKED>`, the metrics token only
ever receipts as a character count) — the pastes carry codes + facts only,
never bodies, never tokens.

## Live-fire verdict

**PASSED 100%** — verify.sh exit 0: every target UP, every metric family
ingested, every alert rule loaded, the Gateway boundary intact.

## install.sh (date: 2026-12-02 UTC, by: coordinator)

- [x] preflight receipts (helm-controller, GitRepository chudmax-mcp, Traefik
      pods, engine Service label/port + EndpointSlice, token source)
- [x] the controllers profile applied; OCIRepository + HelmRelease Ready
- [x] the node-exporter-off patch receipt (the :9100 catch)
- [x] Secret `monitoring/chudmax-engine-metrics-auth` ensured (token never printed)
- [x] the eight configs applied (the Flagger MetricTemplates file deferred to 15b)
- [x] the ServiceMonitor chudmax-engine auth patch receipt
- [x] the negative asserts (no alertmanager/grafana objects, node-exporter absent)

## verify.sh (date: 2026-12-02 UTC, by: coordinator)

- [x] stack receipts (HelmRelease Ready, Prometheus sts 1/1, negative asserts)
- [x] boundary receipts (GitRepository Ready, both HTTPRoutes
      Accepted/ResolvedRefs, Gateway Programmed)
- [x] auth wiring receipts (the Bearer block → Secret name; token char count)
- [x] live targets: flux pool up, gateway-traefik pool up, chudmax-engine pool up
- [x] series ingested: gotk_resource_info, traefik_service_requests_total,
      vllm:*, strata:* (each ≥ 1)
- [x] the chudmax.* alert groups loaded

### The environment (facts, zero RFC1918 IPs / zero credentials)

- Cluster: single-node k3s scratch cluster (Flux v2.10.1, mirrored Traefik
  43.0.0 hostNetwork :9100, chudmax-engine:0.1.0, chudmax-mcp:0.1.1)
- HelmRelease `monitoring/kube-prometheus-stack`: Ready=True (applied revision
  **69.8.2**, chart pulled from the **mirrored**
  `oci://ghcr.io/urmanac/charts/kube-prometheus-stack` — see the note below)
- Prometheus StatefulSet `prometheus-kube-prometheus-stack-prometheus`: 1/1
  Ready (0 restarts)
- Pods in namespace `monitoring` (all Running, 0 restarts):
  - kube-prometheus-stack-kube-state-metrics (1/1 Running)
  - kube-prometheus-stack-operator (1/1 Running)
  - prometheus-kube-prometheus-stack-prometheus-0 (2/2 Running)

### Negative assertions (the profile's off-switches held)

- Alertmanager objects in monitoring: 0 (absent)
- Grafana objects in monitoring: 0 (absent)
- prometheus-node-exporter DaemonSet/pods: 0 (absent — the node's :9100 stays
  with hostNetwork Traefik; the live-verified catch #1 held)

### Auth wiring

- ServiceMonitor `monitoring/chudmax-engine`: authorization Bearer → Secret
  `monitoring/chudmax-engine-metrics-auth` (key `token`, 42 chars — value
  never printed). **Distinct from `chudmax-mcp-auth`** (that Secret carries
  the tickets-mcp bearer, NOT the engine's API key — the round-2 install.sh
  has no donor fallback).

### Active targets (18/18 UP across 12 scrape pools)

- `podMonitor/monitoring/flux-system/0`: 7/7 up
- `podMonitor/monitoring/gateway-traefik/0`: 1/1 up
- `serviceMonitor/monitoring/chudmax-engine/0`: 1/1 up (the bearer-authenticated
  engine scrape — the phase-15a headline)
- `serviceMonitor/monitoring/kube-prometheus-stack-kube-state-metrics/0`: 1/1 up
- (plus apiserver ×1, coredns ×1, kubelet ×3, operator ×1, prometheus ×2 — all up)

### Series ingested in Prometheus

- `gotk_resource_info`: 7 series (HelmRelease monitoring/kube-prometheus-stack,
  OCIRepository monitoring/kube-prometheus-stack, GitRepository
  flux-system/chudmax-mcp, GitRepository chudmax-releases/chudmax-source,
  ArtifactGenerator chudmax-releases/chudmax-narrow, ExternalArtifact
  chudmax-releases/chudmax-tickets, Receiver chudmax-releases/chudmax-repo —
  all ready=True)
- `traefik_service_requests_total`: 3 series
- `vllm:*`: 86 series (the live Strata engine via bearer-authenticated /metrics)
- `strata:*`: 21 series

### Alert rule groups loaded

- chudmax.canary: 1 rule
- chudmax.flux-sync: 1 rule
- chudmax.strata-gpu: 2 rules

### Gateway boundary intact (the overlay severed nothing)

- GitRepository `flux-system/chudmax-mcp`: Ready=True
- HTTPRoute `chudmax-releases/chudmax-tickets`: Accepted=True + ResolvedRefs=True
- HTTPRoute `flux-system/flux-webhook-receiver`: Accepted=True + ResolvedRefs=True
- Gateway `flux-system/chudmax-gateway`: Programmed=True

### Deferred to phase 15b

- The Flagger MetricTemplates file (the flagger.app MetricTemplate CRD) and
  the `kustomization-flux.yaml` Flux reconciliation turn-on.

## Notes / deviations observed during live-fire (the round-2 fixes)

Four real bugs in `k8s/monitoring/` + four script bugs — only a live
Prometheus Operator + k3s run could expose them; all fixed in round 2:

1. **Empty `namespaceSelector: {}` means ONLY the monitor's own namespace** in
   monitoring.coreos.com/v1 (unlike a NetworkPolicy's empty selectors) — the
   cross-namespace monitors (Traefik in flux-system, the engine/web Services in
   chudmax-releases) discovered nothing; fixed to `namespaceSelector: {any: true}`
   in the four configs files.
2. **`serviceDiscoveryRole: EndpointSlice`** — the selectorless engine Service
   has no legacy v1/Endpoints; the operator's default discovery role found 0
   engine targets.
3. **The release-scoped selector defaults dropped chart-owned objects**:
   `ruleSelector` defaulted to `release: kube-prometheus-stack` (0 chudmax.*
   groups) and the label-restricted `serviceMonitorSelector` dropped the chart's
   own kube-state-metrics ServiceMonitor (labeled component: metrics —
   `gotk_resource_info` stayed 0). Fixed with the three `*SelectorNilUsesHelmValues:
   false` + open selectors in release.yaml.
4. **Script receipts**: the helm-controller selector is `app=` (Flux v2.10.1);
   HTTPRoute conditions live under `.status.parents[0].conditions`; the targets
   API's `scrapePool` (not the relabeled `labels.job`) carries the operator pool
   names; and **`chudmax-mcp-auth` is DISTINCT from the engine's API key** — the
   donor fallback is removed (STRATA_API_KEY or the existing metrics Secret only).

- Chart source note (recorded, NOT changed in round 2): the live-fire pulled
  the chart from the **mirrored** `oci://ghcr.io/urmanac/charts/kube-prometheus-stack`
  (69.8.2) while `repository.yaml` still pins upstream
  `oci://ghcr.io/prometheus-community/charts/kube-prometheus-stack` (semver
  69.x). Reconciling via Flux at 15b would pull upstream — same semver, but a
  source flip vs the live install. Re-pointing `repository.yaml` to the mirror
  is a deliberate 15b decision (raised for the coordinator in the PR).
