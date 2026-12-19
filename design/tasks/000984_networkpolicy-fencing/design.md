# Design: NetworkPolicy Fencing for chudmax-web-primary and hermes-agent

## Context

- Production: single-node k3s — flannel data plane + embedded kube-router
  netpol controller enforcing NetworkPolicy (receipted in
  `k8s/placement/phase-12/`: "Ingress default-deny DOES hold"; flannel itself
  does not enforce). The composition rule: the moment any NetworkPolicy
  selects a pod, its ingress is default-deny for everything the union of all
  selecting policies does not admit.
- Pod label anatomy (audit-verified): at rest Flagger scales the
  `chudmax-web` Deployment to 0. Canary pods (during rollouts) carry
  `app.kubernetes.io/name: chudmax-web` + `app.kubernetes.io/instance:
  chudmax-web`; primary pods (always running) carry
  `app.kubernetes.io/name: chudmax-web-primary` (Flagger appends `-primary`
  to the name label) + the unchanged instance label.
- hermes pods (from the local `hermes-agent` chart, `_helpers.tpl`): pod
  template labels are `app.kubernetes.io/name: hermes-agent` (chart name) +
  `app.kubernetes.io/instance: hermes` (release name). The Service and the
  `helm test` hook share these selector labels; the API server serves :8642
  (`apiServer.port`).

## Change 1 — chudmax-web selector fix (two files)

Both policies' `spec.podSelector` becomes:

```yaml
podSelector:
  matchExpressions:
    - key: app.kubernetes.io/name
      operator: In
      values:
        - chudmax-web
        - chudmax-web-primary
```

- `allow-monitoring-scrape-web` (`k8s/monitoring/configs/…`): the four
  :8080 ingress rules stay exactly as they are (monitoring namespace,
  Traefik pods any ns, Flagger pods any ns, same-namespace pods). The header
  comment gains one line: the policy also selects the Flagger-generated
  `-primary` pods, because at rest the canary Deployment is scaled to 0 and
  the primary is the only web pod running.
- `chudmax-web-canary-ingress` (`k8s/clusters/chudmax/apps-canary/…`): the
  single flux-system :8080 admission stays. The header comment is rewritten
  to state that the monitoring-layer policy admits FOUR peer types (the
  monitoring namespace, Traefik pods, Flagger pods, same-namespace pods) —
  correcting the old "admits only namespace monitoring" claim. Keep the
  "Deployed copy of k8s/placement/phase-15b/…" pointer line; the kit is the
  historical runbook and is intentionally not updated.

**D1 — name-based matchExpressions, not the instance-label matchLabel.** The
In-list is explicit about the two pod identities a policy must cover (the next
audit reads the intent straight off the selector) and is independent of what
Flagger does to the other labels; the repo already uses `matchExpressions In`
in NetworkPolicies (`k8s/image-automation/networkpolicy-allow-image-controllers-egress.yaml`).
The `app.kubernetes.io/instance: chudmax-web` form also works today (Flagger
leaves the instance label untouched — audit-verified) and is the acceptable
fallback if review prefers it.

**Behavioral consequence (this is the fix, and the thing to watch):** the
primary pods become policy-selected at rest, so their ingress flips from
fully open to default-deny plus the union of admissions:

```mermaid
flowchart LR
  W["chudmax-web-primary pods (and canary pods) :8080"]
  M["Prometheus — monitoring ns"] -->|scrape| W
  T["Traefik — flux-system"] -->|Gateway data plane| W
  F["Flagger — flux-system"] --> W
  L["loadtester / any flux-system pod"] --> W
  S["same-namespace pods"] --> W
  K["kubelet probes — node host"] -.->|"not pod ingress — passes"| W
```

Every previously-working path stays admitted. Post-sync checks: web pods
Ready, Prometheus web scrape targets UP, Gateway traffic flows. Rollback is a
git revert (Flux syncs the previous state).

## Change 2 — hermes default-deny ingress (new file + one kustomization line)

`k8s/clusters/chudmax/apps/hermes/networkpolicy.yaml`:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: hermes-agent-default-deny-ingress
  namespace: chudmax-releases
  labels:
    app.kubernetes.io/part-of: chudmax
    app.kubernetes.io/component: placement
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: hermes-agent
  policyTypes:
    - Ingress
  ingress: []
```

- `ingress: []` denies ALL pod-to-pod ingress to :8642. The audit's goal:
  the API server's unsandboxed local terminal backend must not be reachable
  from arbitrary cluster pods.
- **Kubelet probes still succeed**: the startup/readiness/liveness probes hit
  `/health` from the host node — host-sourced traffic is not pod ingress on
  this CNI (audit-stated for k3s/Flannel). Re-verify after the first sync
  (pod Ready is the live receipt).
- **Egress untouched** (no Egress policyType): Telegram polling, engine calls
  (`http://chudmax-engine-chudmax-engine.chudmax-releases:8080/v1`), and
  tickets-mcp calls keep working.
- Operator paths unaffected: `kubectl exec` and port-forward are
  apiserver/host-sourced; the phase-16 `verify.sh` runs on the k3s host.
- **Known casualty:** the chart's `hermes-test` hook pod (same namespace) is
  denied on `helm test hermes` — helm-controller never runs test hooks, and
  current verification paths don't go pod-to-pod (see requirements.md
  Open Question 1).

```mermaid
flowchart LR
  H["hermes-agent pod :8642"]
  X["any cluster pod"] -.->|"DENIED"| H
  K["kubelet probes — node host"] -.->|"allowed — not pod ingress"| H
  H -->|"egress, unrestricted"| TG["Telegram API (polling)"]
  H -->|"egress"| E["chudmax-engine :8080"]
  H -->|"egress"| MCP["tickets-mcp :8080"]
```

**D2 — policy name `hermes-agent-default-deny-ingress`.** Named after the
workload the policy fences (the pod label), not the HelmRelease, matching how
the repo names web/traefik policies after their selected pods. Namespace is
pinned explicitly (`chudmax-releases`) — the `apps` layer has no
kustomization-level namespace transformer.

## Change 3 — verification (mirror the CI receipts)

1. `kustomize build --load-restrictor LoadRestrictionsNone <dir>` for every
   directory with a `kustomization.yaml` under `k8s/clusters/chudmax/` (root,
   `flux-system`, `crds`, `infrastructure/*`, `apps/*` incl. hermes,
   `apps-canary`) plus `k8s/monitoring/configs`.
2. `kubeconform -strict -summary` on the built outputs — core
   `networking.k8s.io/v1 NetworkPolicy` needs no CRD catalog.
3. Hygiene greps mirroring `clusters-validate.yml` step 8: no RFC1918
   literals, no bearer-literal values, no `kind: Secret` manifests, no
   `T-00xx` ticket ids under `k8s/clusters/`, model names only under
   `apps/hermes/`. CI (`clusters-validate.yml`, `monitoring-validate.yml`)
   re-runs all of this on the PR.

## Outcome (2026-12-19): both gaps closed on `main`, PR #48 closed as superseded

PR #48 (this branch) passed CI but was closed unmerged — `main` had already
resolved both gaps through parallel PRs:

- **Gap 1 landed via PR #93** (`fix/fence-chudmax-web-primary`, commits
  `44cce73` + `176340a`): the same selector shape this task specced —
  `app.kubernetes.io/name In [chudmax-web, chudmax-web-primary]` in BOTH
  policies, with the corrected four-peer-types header. `git diff origin/main
  feature/...` on the two files shows them **byte-identical** to this branch's
  versions — the spec was implemented verbatim, just from a parallel branch.
- **Gap 2 resolved by the parallel hermes Webapp/webhook work** (chart 0.3.0,
  `httproute.yaml` + `webhook.yaml` on `main`). The deployed HelmRelease now
  sets `networkPolicy.enabled: true` with `webapp.from` = [Traefik in
  flux-system] and **`apiServer.from: []`** — the chart 0.3.0 NetworkPolicy
  template gives a port with no peers NO rule, so **nothing reaches :8642
  from another pod**; Traefik → Webapp :9120 and notification-controller →
  webhook :8644 are the only admissions (the latter via
  `hermes-webhook-from-flux` in webhook.yaml). The audit's default-deny goal
  is met, with the Webapp/webhook paths this fence must now keep open.

Lesson for clones: when the audit era and the implementation era differ,
**re-check `main` for parallel landings before proposing** — the same fix can
arrive from a sibling PR while the target system itself evolves (here: hermes
gained intended ingress paths, which a strict empty-ingress policy would have
fought). Verified no residual gap: :8642 pod-to-pod denied, :9120 Traefik
only, :8644 notification-controller only.

## Gotchas / Learnings

- **Never write a ticket id in comments under `k8s/clusters/`** — the CI
  hygiene grep fails on `T-00[0-9][0-9]`. Reference "the 2026-12-09 cluster
  audit" instead. (`k8s/placement/` kits are exempt from that grep, which is
  why phase-15b kit comments carry a ticket id while the deployed copies do
  not.)
- The cluster tree builds need `--load-restrictor LoadRestrictionsNone` (the
  CI's own step does this — remote-base-less trees, but the flag is the
  receipted invocation).
- `k8s/monitoring/configs` has NO kustomization-level namespace; every object
  pins its explicit namespace (the web policy → `chudmax-releases`). Don't
  introduce one.
- The deployed files under `k8s/clusters/` are "deployed copies" of the
  historical phase kits in `k8s/placement/`; diverging comments are the
  established pattern, not drift to reconcile.
- ServiceMonitors select Services by label, not pods —
  `servicemonitor-chudmax-web.yaml` needs no change for this fix.
- Only `kubectl` is preinstalled in the sandbox; kustomize/kubeconform come
  from the pinned release URLs the workflows download (sha256-verified there).

## Implementation Notes (2026-12-09 run)

- Four code commits on the feature branch, one per file: monitoring selector,
  canary-ingress selector + header, new hermes policy, kustomization wiring.
- Tools fetched exactly per the CI pins — kustomize v5.8.3 + kubeconform
  v0.6.7, both sha256-verified against the values in `clusters-validate.yml`;
  the sandbox reaches github.com/releases fine.
- `kustomize build` green on all 13 kustomization dirs under
  `k8s/clusters/chudmax/` plus `k8s/monitoring/configs` (hermes renders 3
  objects now, the third being the new policy).
- kubeconform wrinkle (local-only): 2 pre-existing `ClusterSPIFFEID`
  "could not find schema" errors in `infrastructure/configs` — the datreeio
  catalog has no spiffe schema; the CI generates one from the spire-crds
  chart. Untouched by this diff. Local equivalent: `-skip
  CustomResourceDefinition,ClusterSPIFFEID` → 89 valid / 0 invalid; plus a
  no-skip default-schemas strict run over the three changed policy files →
  4/4 valid. CI will do the full schema dance.
- Hygiene green, mirroring step 8 + the monitoring-validate rules: no RFC1918,
  no bearer literals, no Secret manifests (nor rendered ones in any build),
  no ticket ids under `k8s/clusters/`, model-name containment holds.
- Rendered-output spot checks: hermes policy ships `ingress: []` /
  `policyTypes: [Ingress]` / the `hermes-agent` label; both web policies ship
  the `In [chudmax-web, chudmax-web-primary]` selector with every admission
  rule byte-identical to before.
