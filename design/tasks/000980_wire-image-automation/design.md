# Design: Wire Image-Automation Values into chudmax-mcp and chudmax-web HelmReleases

## The key-shape problem (the whole design turns on this)

`values-image-policy.yaml` and the two charts disagree:

| Consumer | Chart expects | Policy file provides | Verdict |
|---|---|---|---|
| `chudmax-mcp` chart (`k8s/chart/chudmax-mcp/values.yaml`) | top-level `image.*` (fetcher) + `server.image.*` (tickets-mcp) | exactly that | ✓ whole file works; `web.image.*` is inert (helm keeps unknown values) |
| `chudmax-web` chart (`chudmax-web/values.yaml`) | top-level `image.repository`/`image.tag` | `web.image.*` | ✗ mismatch |

Feeding the whole file to `HelmRelease/chudmax-web` would merge the FETCHER's
`image: {ghcr.io/urmanac/chudmax/fetcher, 0.2.0}` into the web chart's
top-level `image` — the web Deployment would run the fetcher image.
`valuesFrom.targetPath` cannot fix this: it merges the whole valuesKey at a
path, it cannot extract or remap subtrees. So the web leg needs its own
key shape at the source.

## Hard constraints found in the two validate workflows (do not violate)

- `clusters-validate.yml` step 6 greps the SINGLE file
  `k8s/image-automation/values/values-image-policy.yaml` for all six markers,
  exactly once each, and asserts `update.path == ./k8s/image-automation/values`.
- `placement-validate.yml` phase-18 asserts `flux-system:<policy>:name/tag`
  markers live in that same file, and helm-templates its full content against
  the published `oci://ghcr.io/urmanac/chudmax-mcp` chart.
- `placement-validate.yml` is OUTSIDE this PR's allowed paths.

⇒ The six markers must STAY in `values-image-policy.yaml`; the file cannot be
split. Instead, ADD a sibling file for the web release.

## Decision: add a web-shaped sibling file inside the Setters path

- New `k8s/image-automation/values/values-image-policy-web.yaml`: web image at
  top-level `image.repository`/`image.tag` with the
  `flux-system:chudmax-web:name/tag` markers.
- `ImageUpdateAutomation` `update.path` is the whole `values/` directory, so
  the Setters walker rewrites BOTH files on every automation run — the web
  tags stay in sync with the original file with zero extra Flux objects.
- `values-image-policy.yaml` keeps all six markers → both workflows stay green
  with no edits to their marker checks. Only comment touch-ups (the stale
  "the umbrella/web release reads web.image.*" consumer note and the IUA
  "rewrites ONLY values/values-image-policy.yaml" comment).

## Wiring (mirrors the monitoring precedent exactly)

The repo already proves this pattern:
`k8s/monitoring/controllers/kube-prometheus-stack/` wires a generated
ConfigMap into a HelmRelease `valuesFrom` via `configMapGenerator` +
`kustomizeconfig.yaml` (nameReference on `spec/valuesFrom/name`).

Per app directory (`apps/chudmax-mcp/`, `apps/chudmax-web/`):

1. `kustomization.yaml` gains:
   - `configMapGenerator` — name `chudmax-mcp-image-values` /
     `chudmax-web-image-values`; `namespace: chudmax-releases` (must equal the
     HelmRelease's namespace — helm-controller reads valuesFrom resources
     there); `files: values.yaml=<path>` alias so `valuesKey: values.yaml`
     matches the existing valuesFrom entries; `options.labels`
     `app.kubernetes.io/part-of: chudmax` + `component: placement`.
   - Files are referenced PARENT-RELATIVE
     (`../../../../image-automation/values/...`) — only valid because every
     kustomize build in CI and Flux itself run with
     `LoadRestrictionsNone` (workflow step 1 passes the flag; Flux always
     does).
   - Keep the default content-hash name suffix: a tag bump changes the
     ConfigMap name, the nameReference rewrites the HelmRelease ref, and
     helm-controller reconciles immediately (vs waiting on the 1h interval
     with a static name). Step 6's regex `-image-values(-[a-z0-9]+)?$` was
     written for exactly this hashed form.
2. New `kustomizeconfig.yaml` (byte-for-byte the monitoring shape):
   `nameReference: ConfigMap → HelmRelease spec/valuesFrom/name`; referenced
   by a `configurations:` entry.
3. `helmrelease.yaml` gains a ConfigMap `valuesFrom` entry (ConfigMap first,
   existing Secret last — keys are disjoint so order is cosmetic):
   - `chudmax-mcp`: file `values-image-policy.yaml` as-is (web keys inert).
   - `chudmax-web`: file `values-image-policy-web.yaml`, AND the inline
     `image: {repository, tag}` block is REMOVED from `spec.values` — inline
     values win over valuesFrom, so keeping it would freeze web at 0.1.0
     forever (and step 6 fails on it explicitly).

Layer notes: the two generators live in the app subdirectories, so the
`apps/kustomization.yaml` contract ("no generators and no patches here") stays
literally true; `apps-canary` renders no HelmReleases; the root build does not
include layer contents, so no `prune: disabled` annotation is needed on the
generated ConfigMaps (workflow step 5).

## Why the wiring also fixes a latent downgrade

`HelmRelease/chudmax-mcp` sets no image values today, so the next
helm-controller upgrade renders the chart defaults — and the chart's
`server.image.tag` default is `0.1.1`, below the live tickets-mcp `0.2.0`.
Wiring the policy file pins `server.image.tag: 0.2.0` at the automation's
source of truth, eliminating chart-default drift for all three images.

## Out of scope

READMEs (the `k8s/image-automation/README.md` phase-18 note goes stale —
sibling docs PR territory), `docs/RELEASING.md` §5 caveat 2, `renovate.json`,
`ocirepository.yaml`, `LICENSE`, `placement-validate.yml`, the rehearsal kit
(`k8s/image-automation/rehearsal/`, `image-automation-rehearse.sh` uses its own
seeded repo and is unaffected).

## Implementation Notes (learned while implementing)

- The design held exactly as written: all 13 kustomizations under
  `k8s/clusters/chudmax/` build green with LoadRestrictionsNone (including the
  parent-relative `files:` paths), the monitoring-precedent nameReference
  rewrites the hashed names, and both workflows' marker/file checks pass
  unmodified.
- Verified locally with the EXACT CI pins (downloaded to /tmp/tools):
  kustomize v5.8.3, kubeconform v0.6.7, helm v3.16.4, yq v4.44.3, python3.
  kubeconform strict: 19/19 resources valid across the two app builds + the
  apps layer. The flux CLI was not installed locally; step 2 (flux build
  --dry-run) is CI's job — the layers carry no patches, so kustomize build is
  an equivalent check for them.
- Rendered tags in the generated ConfigMaps: fetcher 0.2.0, tickets-mcp 0.2.0,
  web 0.1.0 — exactly the live versions (zero downgrade), proven by `yq` over
  the built apps layer.
- Chart-level render proofs (helm template over the network):
  - `oci://ghcr.io/urmanac/chudmax-mcp` --version 0.2.0 AND 0.1.1 with
    `values-image-policy.yaml` → `ghcr.io/urmanac/chudmax/fetcher:0.2.0` +
    `"ghcr.io/urmanac/chudmax/tickets-mcp:0.2.0"`; the web image is NOT
    rendered (web.image.* inert — as designed).
  - GOTCHA: the tickets-mcp image renders QUOTED
    (`image: "ghcr.io/urmanac/chudmax/tickets-mcp:0.2.0"`) while the fetcher
    renders unquoted — substring greps still match (phase-18's CI relies on
    this), but anchored `image: ghcr.io/...` patterns miss it.
  - `oci://ghcr.io/urmanac/chudmax-web` --version 0.1.0 with
    `values-image-policy-web.yaml` → `image: ghcr.io/urmanac/chudmax/web:0.1.0`
    (unquoted) — the key-shape fix is proven against the published chart; the
    same check is now CI-enforced by the new step-6 block, which was also run
    VERBATIM locally (extracted from the committed workflow).
- Chart-default downgrade CONFIRMED: `helm template` on the 0.2.0 mcp chart
  with NO values renders `"ghcr.io/urmanac/chudmax/tickets-mcp:0.1.1"` — the
  wiring eliminates a real regression the next chart bump would have shipped.
- Hygiene: RFC1918, bearer-value, Secret-in-Git (source AND rendered), and
  ticket-ID greps all clean across `k8s/clusters/`, `k8s/image-automation/`,
  and the workflow.
- ConfigMap names rendered: `chudmax-mcp-image-values-kgt765d75b`,
  `chudmax-web-image-values-4m8b8g2b6f` (namespace chudmax-releases); the
  step-6 regex `-image-values(-[a-z0-9]+)?$` matches the hashed form as
  anticipated.
- Commit hygiene: the repo's commit-msg hook enforces conventional commits
  (types feat/fix/docs/chore/ci/...); subjects should stay ≤ 72 chars.
