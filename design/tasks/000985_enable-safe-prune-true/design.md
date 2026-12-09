# Design: Enable Safe Flux Prune on Config/App Layers and Adopt spire-crds Namespace

## Current state (verified in repo)

- Seven Flux layer Kustomizations in `k8s/clusters/chudmax/{infrastructure,apps,crds}.yaml`, all
  `spec.prune: false`, all carrying `kustomize.toolkit.fluxcd.io/prune: disabled` (root-GC
  protection for the layer Kustomizations themselves — independent of `spec.prune`, keep them).
- The root `flux-system` Kustomization (operator-managed) has prune on and only ever sees the
  seven layer Kustomizations; layer contents are not in the root render, so this change cannot
  trigger root-level GC.
- PR #46 wired `configMapGenerator` (default hash suffix) into `apps/chudmax-mcp/kustomization.yaml`
  and `apps/chudmax-web/kustomization.yaml`; the hashed names are rewritten into the HelmReleases'
  `valuesFrom` via `kustomizeconfig.yaml` nameReference. No image bump has happened since the
  wiring merged, so no hashed-ConfigMap orphan exists in the inventory yet.
- Existing protected set (annotation already in Git): FluxInstance, flux-operator
  OCIRepository+HelmRelease, Namespaces `chudmax-releases`/`monitoring` (the latter via patches),
  the seven layer Kustomizations, HelmReleases `spire-crds`/`spire`/`traefik`/
  `kube-prometheus-stack` (patched)/`flagger`/`hermes`, Canary `chudmax-web`.

## Flux GC semantics used for the safety argument (verified in kustomize-controller v1.7.1,
the version Flux 2.10.1 runs here)

- Prune deletes objects in `.status.inventory` that are missing from the current render
  (`r.prune` → `DeleteAll` over stale objects, inclusion by the layer's owner labels, exclusion
  by `prune: disabled` / `reconcile: disabled` annotations).
- Enabling `prune: true` on an **unchanged render deletes nothing**: stale set = inventory ∖ render = ∅.
- Objects that left the render **while prune was false** (e.g. the old hashed dashboard ConfigMap
  from commit 9dc9149) were already dropped from the inventory — the flip will NOT collect them;
  they persist until hand-deleted.
- After the flip, every orphan is collected on the first reconcile that stops rendering it
  (this is what fixes the hashed-ConfigMap accumulation).
- Deleting a HelmRelease object via GC makes helm-controller uninstall the release and its
  chart-rendered resources (PVC `hermes` is kept by `helm.sh/resource-policy: keep` in the
  release's postRenderers, and the `hermes` HelmRelease itself is prune-disabled).

## Change 1 — Layer flips

| Layer | File | Field | From → To |
|---|---|---|---|
| `infra-configs` | `k8s/clusters/chudmax/infrastructure.yaml` (L97) | `spec.prune` | false → true |
| `monitoring-configs` | `k8s/clusters/chudmax/infrastructure.yaml` (L126) | `spec.prune` | false → true |
| `apps` | `k8s/clusters/chudmax/apps.yaml` (L22) | `spec.prune` | false → true |
| `apps-canary` | `k8s/clusters/chudmax/apps.yaml` (L46) | `spec.prune` | false → true |

`crds` (crds.yaml), `infra-controllers` (infrastructure.yaml L26), `monitoring-controllers`
(L49) stay `false`. No other spec field changes; comments adjacent to the flipped fields are
updated only where they state the old prune rationale.

## Change 2 — Rendered-resource audit of the four flipped layers

Conclusion: **no new `prune: disabled` annotations are needed.** Every rendered object is
non-stateful, re-creatable config; nothing matches a protection rule (no Namespace, no PVC, no
adopted controller, no CRD owner rendered by these layers). The only protected object each layer
renders is already annotated.

- **infra-configs** (renders `infrastructure/configs` + `../../../../image-automation`):
  ClusterSPIFFEID `flux-source-watcher`, `chudmax-fetcher`; Gateway `flux-system/chudmax-gateway`;
  NetworkPolicy `chudmax-releases/chudmax-mcp-traefik-ingress`; HTTPRoute
  `chudmax-releases/chudmax-tickets`, `flux-system/flux-webhook-receiver`; GitRepository
  `chudmax-mcp-push`, ImageRepository ×3, ImagePolicy ×3, ImageUpdateAutomation
  `chudmax-image-updates`, NetworkPolicy `allow-image-controllers-egress` (flux-system). All
  unprotected config.
- **monitoring-configs** (renders `k8s/monitoring/configs`): ConfigMap
  `monitoring/chudmax-grafana-dashboards` (static), MetricTemplate ×4 (flux-system),
  NetworkPolicy ×2 (`allow-monitoring-scrape-traefik` flux-system + web one in
  chudmax-releases), PodMonitor ×3 / ServiceMonitor ×3 / PrometheusRule
  `chudmax-monitoring-alerts` (monitoring). All unprotected config.
- **apps**: OCIRepository `chudmax-engine`/`chudmax-mcp`/`chudmax-web`/`hermes-agent`
  (flux-system) — unprotected; HelmReleases `chudmax-engine`/`chudmax-mcp`/`chudmax-web`
  (chudmax-releases) — unprotected **by design** (README documents removal = uninstall);
  HelmRelease `hermes` — **protected** (owns PVC, annotated); generated ConfigMaps
  `chudmax-mcp-image-values-<hash>` / `chudmax-web-image-values-<hash>` (flux-system) —
  unprotected **by design** (hash rotation is exactly what prune must collect);
  repo-sync: ArtifactGenerator `chudmax-narrow`, Receiver `chudmax-repo` (chudmax-releases),
  NetworkPolicy `chudmax-artifact-ingress` (flux-system) — unprotected config
  (`gitrepository.yaml`, `alerts.yaml` excluded by the layer kustomization).
- **apps-canary**: Canary `chudmax-web` — **protected** (annotated); NetworkPolicy
  `chudmax-web-canary-ingress` — unprotected config.

Documented asymmetry (README note, no code change): the `hermes-agent` OCIRepository is NOT
protected; deleting `apps/hermes/ocirepository.yaml` from Git would GC it and leave the
protected `hermes` HelmRelease without a chart source (release keeps running, upgrades stall).
This matches the existing "their OCIRepositories" policy; revisit only if it bites.

## Change 3 — Adopt the `spire-crds` Namespace

Append to `k8s/clusters/chudmax/crds/namespaces.yaml` (multi-doc file):

```yaml
---
apiVersion: v1
kind: Namespace
metadata:
  name: spire-crds
  labels:
    name: spire-crds
    app.kubernetes.io/part-of: chudmax
    app.kubernetes.io/component: crds
  annotations:
    kustomize.toolkit.fluxcd.io/prune: disabled
```

- Comment in-file: target/storage namespace of HelmRelease `spire-crds`
  (`install.createNamespace: true`), created by Helm out of band and unowned; adopted here so
  it is reproducible, and prune-disabled so a future crds-layer prune could never collect it.
- SSA adoption semantics: kustomize-controller applies as a new field manager; same-valued
  fields (e.g. the legacy `name:` label, if present) transfer ownership silently; a conflicting
  field would fail the apply loudly — safe. Verify live labels against
  `kubectl get ns spire-crds -o yaml` during implementation.
- Do NOT add `spire-system`/`spire-server` — audit verified they are owned by HelmRelease `spire`.

## Change 4 — README *Prune policy* section (only this section)

- Replace the "After the soak a separate, reviewed pull request may switch..." paragraph with
  the new state: prune is ON for `infra-configs`, `monitoring-configs`, `apps`, `apps-canary`
  (this change); still OFF for `crds`, `infra-controllers`, `monitoring-controllers` (adopted
  controllers + CRDs; generated-hash objects there would orphan on values bumps — triage first).
- Update the deletion-consequences list to the four pruned layers only; `loadtester` drops out
  (it lives in `infra-controllers`, still unpruned); keep the OCIRepository consequence and add
  the hermes-OCIRepository asymmetry sentence.
- Namespaces bullet: "`chudmax-releases` and `monitoring`" → "`chudmax-releases`, `monitoring`
  and `spire-crds`".
- Keep the inventory-check instruction, rephrased as the check performed for this flip
  (expected result: nothing unexpected; flipped-on-unchanged-render collects nothing), plus a
  note that pre-flip orphans (e.g. the old hashed dashboard ConfigMap) are outside the inventory
  and need `kubectl delete` by hand.

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Flip deletes something unexpected | GC is inventory-driven; unchanged render ⇒ empty stale set. Pre-merge inventory diff vs `kustomize build` per layer (runbook step in tasks). |
| Deleted-from-Git app HelmRelease uninstalls an app | Intended, documented policy (unprotected releases are the declarative-removal path); `hermes` + Canary stay protected. |
| Hashed ConfigMap GC races valuesFrom | Apply updates valuesFrom to the new hash in the same reconcile; GC runs after apply; helm-controller reads the new ConfigMap. No window. |
| SSA conflict adopting `spire-crds` Namespace | Conflicts fail loudly; verify live object first and align manifest. |
| Parallel PRs colliding | Strict 4-file scope; layer files and namespaces.yaml are not touched by the parallel hermes/renovate PRs. |

## Learnings for future agents

- This repo's prune policy is README-documented and CI-checked (`clusters-validate` step 5
  iterates a hardcoded `protected` list — objects there must exist and carry the annotation;
  extra annotated objects pass; workflow file out of scope here).
- Layer kustomizations reach outside the cluster root (`../../../../repo-sync`,
  `../../../../image-automation`) — always build with `--load-restrictor LoadRestrictionsNone`
  (step 1 does exactly that).
- Flux GC is inventory-based, not applyset-history-based (verified in v1.7.1 source): enabling
  prune later is safe on an unchanged render, and "orphans while prune was false" are permanent
  until hand-deleted — check `git log --diff-filter=D` on layer dirs when planning a flip.
- The monitoring dashboard ConfigMap switched from `configMapGenerator` to static in 9dc9149 —
  the old hash-named ConfigMap is the one known live orphan candidate (`grafana_dashboard: "1"`
  label finds it).

## Implementation notes (post-implementation)

- Delivered in one commit (87ce19e) touching exactly the four allowed files; nothing else
  changed (`git diff --stat`: README +39/-13ish, apps.yaml +11, crds/namespaces.yaml +18,
  infrastructure.yaml +11).
- No cluster access in the sandbox (no kubeconfig; kubectl fails with localhost:8080) — the
  inventory check and the live-namespace label check are operator steps in the PR runbook.
- Local validation without CI tooling: downloaded kustomize v5.8.3 (the exact CI pin, with its
  sha256 verified) to /tmp/bin and built all 13 kustomizations under `k8s/clusters/chudmax/` —
  all clean. flux CLI / kubeconform are unavailable locally; the PR CI runs those steps.
- Rendered-object counts confirmed against the audit table: infra-configs 15 docs, apps 13
  (4 OCIRepository + 4 HelmRelease + 2 hashed ConfigMaps + 3 repo-sync), apps-canary 2,
  crds 4 (2 Namespaces + spire-crds HelmRelease + spiffe HelmRepository), root 10.
- The spec repo enforces conventional commits (`commit-msg` hook) — the suggested free-form
  message in the task brief must be prefixed `type(scope):`.
- **Gotcha (pre-PR review): `clusters-validate` step 8 rejects any private ticket ID matching
  `T-00[0-9][0-9]` anywhere under `k8s/clusters/`.** Never write ticket IDs in manifest
  comments or the cluster README — reference "the 2026-12-09 cluster audit" style dates
  instead. Same caution for PR titles/bodies on the public repo: use the audit date, not the
  ticket ID.
