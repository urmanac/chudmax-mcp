# Requirements: Wire Image-Automation Values into chudmax-mcp and chudmax-web HelmReleases

Closes issue #40 Step 3 in `urmanac/chudmax-mcp` and the stale caveat in
`docs/RELEASING.md` §5 ("no HelmRelease reads the image-automation values yet").

## Background

Flux `ImageUpdateAutomation chudmax-image-updates` already rewrites
`k8s/image-automation/values/values-image-policy.yaml` with resolved image tags
(`image.*` = fetcher, `server.image.*` = tickets-mcp, `web.image.*` = web), but
neither `HelmRelease/chudmax-mcp` nor `HelmRelease/chudmax-web`
(`k8s/clusters/chudmax/apps/`) consumes it. The releases still ride chart
defaults and inline pins, so merging an image-automation review PR deploys
nothing.

## User Stories

1. **As the release coordinator**, when I merge a `review/image-updates` PR
   (bot commit bumping a tag), the affected HelmRelease picks the new tag up
   without a manual `helm upgrade` — the merged commit itself is the next
   upgrade's values input.
2. **As an operator**, the `chudmax-web` release must receive the web image as
   top-level `image.repository` + `image.tag` (the standalone `chudmax-web`
   chart's shape) — never the fetcher image, and never via a `web.image.*`
   key the chart does not read.
3. **As a reviewer**, CI must keep proving the setter contract: the six
   `$imagepolicy` markers stay in `values-image-policy.yaml`, every
   HelmRelease `valuesFrom` ConfigMap reference resolves inside the same
   rendered layer, and a release reading a `*-image-values` ConfigMap pins no
   image inline.

## Acceptance Criteria

- [ ] `HelmRelease/chudmax-mcp` consumes the setter values via
      `spec.valuesFrom` → ConfigMap carrying `image.*` (fetcher) +
      `server.image.*` (tickets-mcp).
- [ ] `HelmRelease/chudmax-web` consumes the setter values via
      `spec.valuesFrom` → ConfigMap carrying TOP-LEVEL `image.*` (web), and no
      longer pins `image` in `spec.values` (required by
      `clusters-validate.yml` step 6).
- [ ] Rendered tags equal the live versions with zero unintended downgrade:
      fetcher `0.2.0`, tickets-mcp `0.2.0`, web `0.1.0`.
- [ ] `kustomize build --load-restrictor LoadRestrictionsNone` succeeds for
      every kustomization under `k8s/clusters/chudmax/` and for all seven Flux
      layers as Flux builds them.
- [ ] Marker contract intact: each of the six
      `# {"$imagepolicy": "flux-system:..."}` markers still appears exactly
      once in `values-image-policy.yaml` (both validate workflows grep that
      exact file), and `ImageUpdateAutomation` `update.path` stays
      `./k8s/image-automation/values`.
- [ ] Hygiene greps pass: no RFC1918 literals, no bearer values, no Secret
      manifests in Git, no ticket IDs — across `k8s/clusters/`,
      `k8s/image-automation/`, and the workflow files.
- [ ] Only the allowed paths are touched: `k8s/clusters/chudmax/apps/chudmax-mcp/`,
      `k8s/clusters/chudmax/apps/chudmax-web/`, `k8s/image-automation/`, and
      `.github/workflows/clusters-validate.yml` if needed. No READMEs, no
      `renovate.json`, no `ocirepository.yaml`, no `LICENSE`, no `docs/`.

## Open Questions

- `docs/RELEASING.md` §5 caveat 2 becomes stale once this lands, but `docs/`
  is outside this PR's allowed paths. Leave the caveat update to the sibling
  docs PR (default), or include it here despite the path restriction?
- The hashed (content-suffixed) generated ConfigMaps accumulate in
  `chudmax-releases` because the `apps` Flux layer runs with `prune: false` —
  roughly one small ConfigMap per image bump. Accept this (matches the
  monitoring precedent and gives near-immediate propagation), or disable the
  name suffix for a static name at the cost of propagation waiting on the 1h
  HelmRelease interval? (Default: keep the hash, accept the litter.)
