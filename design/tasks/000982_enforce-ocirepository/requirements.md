# Requirements: Enforce OCIRepository Cosign Verification and Publish Prerelease Automation

Two related supply-chain gaps in `urmanac/chudmax-mcp`:

- **Issue #34:** Flux reconciles house charts from `ghcr.io/urmanac/*` without checking
  signatures. The charts ARE keylessly cosign-signed by each repo's `publish.yml`, but
  neither the cluster (`OCIRepository` manifests) nor the placement runbooks (`cosign verify`
  calls) pin the OIDC identity — an attacker who could push to GHCR could substitute an
  unsigned or foreign-signed chart.
- **Issue #33:** `publish.yml` fires on any `v*` tag but has no GitHub Release step, and
  prerelease tags (`vX.Y.Z-rc.N`) are undocumented. `docs/RELEASING.md` §2–§3 mandates a
  `create-release` job (changelog section + artifact refs + run ID, `prerelease: true`,
  `make_latest: false` until live-fire promotion).

## User Stories

### US-1: Flux only accepts OIDC-verified house charts (#34)
As the cluster operator, when Flux reconciles any of the four house `OCIRepository` objects
(`chudmax-engine`, `chudmax-mcp`, `chudmax-web`, `hermes-agent`), it must verify the artifact
with cosign keyless verification and accept it only when the signature's OIDC identity
matches the publishing repo's workflow — otherwise reconciliation fails with a legible error.

**Acceptance criteria**
- [ ] Each of the four `k8s/clusters/chudmax/apps/*/ocirepository.yaml` gains:
  ```yaml
  verify:
    provider: cosign
    matchOIDCIdentity:
      - issuer: '^https://token\.actions\.githubusercontent\.com$'
        subject: '<per-repo regex, see design.md>'
  ```
- [ ] Each `subject` regex is byte-identical to the `--certificate-identity-regexp` used in
  that repo's own `.github/workflows/publish.yml` cosign verify step (checked in
  `/home/retro/work/{chudmax-engine,chudmax-mcp,chudmax-web,hermes-agent}`).
- [ ] Before merge, the four currently pinned tags (engine `0.1.0`, mcp `0.2.0`, web `0.1.0`,
  hermes `0.1.0`) each pass `cosign verify` locally with the same OIDC flags — i.e. the
  enforcement will not break the running cluster on first reconcile.
- [ ] `clusters-validate` (kubeconform strict) still passes on the cluster tree.

### US-2: Placement runbooks verify identity, not just a signature (#34)
As the operator running `phase-12/sync-install.sh` or `phase-14/cutover.sh` on the k3s host,
the script's `cosign verify` must fail unless the chart was signed by
`urmanac/chudmax-mcp`'s `publish.yml` workflow identity.

**Acceptance criteria**
- [ ] Both scripts' `cosign verify` calls pass
  `--certificate-oidc-issuer https://token.actions.githubusercontent.com` and
  `--certificate-identity-regexp '^https://github.com/urmanac/chudmax-mcp/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)'`.
- [ ] Both scripts pass `bash -n` and `shellcheck` (already run in `placement-validate` CI).

### US-3: RC tags publish cleanly end-to-end (#33)
As a maintainer, pushing `vX.Y.Z-rc.N` runs the same image/chart/sign pipeline as a stable
tag, and the workflow accepts exactly stable or `-rc.N` prerelease tags and rejects
everything else with a clear message.

**Acceptance criteria**
- [ ] Tag trigger still `v*`; a new guard step accepts only `vX.Y.Z` or `vX.Y.Z-rc.N`.
- [ ] The existing tag-vs-`Chart.yaml` version assertion still passes for prerelease chart
  versions (e.g. Chart `version: 0.2.1-rc.1`).
- [ ] No change to Chart.yaml / CHANGELOG.md content is required by this workflow change.

### US-4: Every published tag gets a prerelease GitHub Release (#33)
As a maintainer, after images, chart, and cosign verification jobs all pass, a
`create-release` job extracts the tag's `CHANGELOG.md` section and creates a GitHub Release
marked `prerelease: true`, `make_latest: false` per RELEASING.md §2–§3.

**Acceptance criteria**
- [ ] `create-release` job: `needs: [fetcher-image, tickets-image, chart]`, `runs-on:
  ubuntu-24.04`, `permissions: contents: write` scoped to that job only.
- [ ] All actions in the job pinned by full commit SHA.
- [ ] Job skipped on `workflow_dispatch` (no tag to release).
- [ ] Release notes = the `## [<tag>]` CHANGELOG.md section + signed OCI artifact refs +
  `publish.yml` run ID (RELEASING.md §2).
- [ ] Missing CHANGELOG section fails the job with a legible message (changelog-first
  tagging).

## Constraints

- Feature branch only; never push directly to `main`.
- Touch ONLY: `k8s/clusters/chudmax/apps/*/ocirepository.yaml`,
  `k8s/placement/phase-12/sync-install.sh`, `k8s/placement/phase-14/cutover.sh`,
  `.github/workflows/publish.yml`.
- Do NOT touch `helmrelease.yaml`, READMEs, `renovate.json`, `LICENSE`, `Chart.yaml`,
  `CHANGELOG.md`, or any sibling workflow.

## Open Questions

- The request sketches the subject regex with a trailing `.*$` and escaped `github\.com`,
  but all four `publish.yml` verify steps use the shorter form
  `^https://github.com/urmanac/<repo>/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)`
  (unescaped dots, no trailing anchor). The spec follows the workflow-exact form ("verify
  exact regex against each repo's publish.yml"). Confirm the workflow-exact form is wanted,
  or whether the `.*$`/escaped-dot variant is preferred.
- Should the historical runbook copy `k8s/placement/phase-15b/ocirepositories.yaml` (which
  the chudmax-web comment references) get the same `verify:` block in a later PR? It is
  outside this task's allowed paths, so it is left untouched here.
