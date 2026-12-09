# Requirements: Enable Safe Flux Prune on Config/App Layers and Adopt spire-crds Namespace

## Background

The 2026-12-09 cluster audit (T-0049) verified two findings in `urmanac/chudmax-mcp`:

1. All seven Flux layer Kustomizations under `k8s/clusters/chudmax/` run with `spec.prune: false`.
   Since PR #46 added content-hashed `configMapGenerator` ConfigMaps (`chudmax-mcp-image-values`,
   `chudmax-web-image-values`), every image bump rotates the hash and leaves the previous
   ConfigMap orphaned on the cluster forever; deleting a NetworkPolicy, HTTPRoute,
   ClusterSPIFFEID or monitoring object from Git also never cleans it up.
2. The `spire-crds` Namespace (target/storage namespace of the `spire-crds` HelmRelease,
   `install.createNamespace: true`) exists on the cluster but is owned by no manifest in Git.

This task turns prune on for the config and app layers only, with a full audit of what each
flipped layer renders, and adopts the unowned namespace into Git.

## User Stories

1. As a platform operator, when a Renovate/automated image bump rotates the hashed image-values
   ConfigMap names, the previous-hash ConfigMaps are garbage-collected — no orphan accumulates.
2. As a platform operator, when I delete a config object (NetworkPolicy, HTTPRoute, Gateway,
   ClusterSPIFFEID, monitor, dashboard ConfigMap, repo-sync object) from Git in a pruned layer,
   it is removed from the cluster.
3. As a platform operator, stateful/critical objects (the `hermes` HelmRelease and its PVC, the
   `chudmax-web` Canary, all Namespaces, CRD-owning releases like `spire-crds`) are never
   collected by garbage collection, in any layer.
4. As a platform operator, the `spire-crds` Namespace is declared in Git so it is reproducible
   and cannot be accidentally lost (losing it destroys the `spire-crds` HelmRelease storage
   secret and blocks any spire CRD reinstall).

## Requirements

- **R1 — Enable prune on exactly four layers.**
  - `infra-configs` and `monitoring-configs` in `k8s/clusters/chudmax/infrastructure.yaml`:
    `spec.prune: false` → `true`.
  - `apps` and `apps-canary` in `k8s/clusters/chudmax/apps.yaml`: `spec.prune: false` → `true`.
  - `crds`, `infra-controllers`, `monitoring-controllers` stay `spec.prune: false` (controller
    layers carry adopted HelmReleases whose removal would be an uninstall; `crds` owns the
    cluster's CRDs — both stay false unless a future, explicitly-reviewed change proves safety).
  - The `kustomize.toolkit.fluxcd.io/prune: disabled` annotation on each layer Kustomization
    (root GC protection) must be preserved.
- **R2 — Audit every rendered object of the flipped layers.** Every stateful/critical object
  rendered by the four flipped layers must carry `kustomize.toolkit.fluxcd.io/prune: disabled`.
  The audit (see design.md) must confirm: Namespaces — none rendered; PVCs — none rendered;
  HelmReleases — only `hermes` has a protection rule (its PVC), already annotated; the
  `chudmax-engine`/`chudmax-mcp`/`chudmax-web` HelmReleases stay unprotected by design
  (documented as an intentional uninstall-on-removal). No new annotations are expected.
- **R3 — Adopt the unowned `spire-crds` Namespace** in `k8s/clusters/chudmax/crds/namespaces.yaml`
  with `kustomize.toolkit.fluxcd.io/prune: disabled`, shaped like the existing
  `chudmax-releases` Namespace manifest. Do NOT add `spire-system` or `spire-server`
  manifests — the audit verified those are already owned by the `spire` HelmRelease.
- **R4 — Validation.** `kustomize build` (with `--load-restrictor LoadRestrictionsNone`)
  succeeds for every kustomization under `k8s/clusters/chudmax/`, and the `clusters-validate`
  workflow (layer builds via `flux build --dry-run`, strict kubeconform, adoption contract,
  setter contract, postBuild contract) passes on the PR.
- **R5 — File scope (strict, to stay disjoint from parallel PRs).** Only these files may change:
  `k8s/clusters/chudmax/infrastructure.yaml`, `k8s/clusters/chudmax/apps.yaml`,
  `k8s/clusters/chudmax/crds/namespaces.yaml`, and `k8s/clusters/chudmax/README.md`
  (prune policy section only). Must NOT touch: `k8s/monitoring/`, `apps/hermes/`,
  `apps-canary/networkpolicy-*`, `renovate.json`, `LICENSE` (nor `.github/`).
- **R6 — README truth.** The README's *Prune policy* section must describe the new state: which
  layers are pruned, which are not and why, what deletion-from-Git now does per layer, and the
  Namespaces bullet gains `spire-crds`.
- **R7 — Feature branch only.** All changes go to a feature branch merged via PR; never push
  directly to `main`.

## Acceptance Criteria

- [ ] `git diff` touches only the four allowed files.
- [ ] The four layer Kustomizations have `spec.prune: true`; the other three remain `false`.
- [ ] `crds/namespaces.yaml` declares `Namespace spire-crds` with the prune-disabled annotation
      and the repo's label convention; no `spire-system`/`spire-server` manifests added.
- [ ] The rendered-object audit table in design.md is reproduced against fresh
      `kustomize build` output during implementation and matches (no unprotected
      Namespace/PVC/stateful object in a flipped layer).
- [ ] `clusters-validate` passes on the PR (all 7 layers build, strict validation OK).
- [ ] README *Prune policy* section reflects the new prune state and lists the flip-time
      inventory check as performed.
- [ ] Post-merge (operator, runbook step in PR description): `flux get kustomizations -A`
      shows the four flipped layers Ready, and no unexpected GC deletions appear in
      `flux events --for Kustomization/<layer>`.

## Non-Goals

- Enabling prune on `crds`, `infra-controllers`, `monitoring-controllers`.
- Hand-deleting pre-existing cluster orphans (operator action; README gains a pointer).
- Changing image-automation, the repo-sync pipeline, Renovate config, or the CI workflow.

## Open Questions

1. **Pre-existing orphan cleanup:** the old hashed dashboard ConfigMap
   `chudmax-grafana-dashboards-<hash>` (ns `monitoring`, orphaned by commit 9dc9149 when the
   ConfigMap became static) is already outside the layer inventory, so the prune flip can never
   collect it — it must be hand-deleted (`kubectl -n monitoring get cm -l grafana_dashboard=1`
   to confirm, then delete). Do you want that operator cleanup recorded as a follow-up task, or
   left as a README note?
2. **Live `spire-crds` Namespace labels:** we cannot see the cluster from here. Does the live
   object carry the Helm-legacy `name: spire-crds` label? The proposed manifest includes it
   (matches the `chudmax-releases` convention and is safe either way), but implementation should
   verify against `kubectl get ns spire-crds -o yaml` and align before merge.
3. **Workflow protected-list:** should a follow-up PR add the new `spire-crds` Namespace to the
   hardcoded `protected` set in `.github/workflows/clusters-validate.yml` (step 5)? Out of this
   task's strict file scope; the annotation alone already passes the check.
4. **Post-merge soak:** who runs the post-flip verification (cluster access is required)?
