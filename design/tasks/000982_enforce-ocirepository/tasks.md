# Implementation Tasks: Enforce OCIRepository Cosign Verification and Publish Prerelease Automation

Repo: `urmanac/chudmax-mcp`. Create a feature branch (never commit to `main`). Touch only the
paths listed in design.md's constraints recap.

## #34 — Flux spec.verify on house OCIRepositories

- [x] Add the `verify:` block (provider cosign + matchOIDCIdentity issuer/subject, single-quoted YAML) under `spec:` of `k8s/clusters/chudmax/apps/chudmax-engine/ocirepository.yaml` with subject `^https://github.com/urmanac/chudmax-engine/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)`
- [x] Same for `k8s/clusters/chudmax/apps/chudmax-mcp/ocirepository.yaml` (subject `.../urmanac/chudmax-mcp/...`)
- [x] Same for `k8s/clusters/chudmax/apps/chudmax-web/ocirepository.yaml` (subject `.../urmanac/chudmax-web/...`)
- [x] Same for `k8s/clusters/chudmax/apps/hermes/ocirepository.yaml` (repo is `hermes-agent`, subject `.../urmanac/hermes-agent/...`)
- [x] Verify each subject regex byte-identical to the `--certificate-identity-regexp` in that repo's `.github/workflows/publish.yml` cosign verify step (chudmax-engine, chudmax-mcp, chudmax-web, hermes-agent) — done via python yaml parse + re.match sanity suite in the sandbox
- [ ] Pre-merge smoke gate: `cosign verify --certificate-oidc-issuer https://token.actions.githubusercontent.com --certificate-identity-regexp '<subject>' ghcr.io/urmanac/<repo>:<pinned-tag>` passes for engine:0.1.0, chudmax-mcp:0.2.0, chudmax-web:0.1.0, hermes-agent:0.1.0 (do not merge on failure)
- [ ] `clusters-validate` passes on the cluster tree (kubeconform strict accepts the `verify:` block)

## #34 — Placement runbooks: tighten cosign verify

- [~] `k8s/placement/phase-12/sync-install.sh`: add `--certificate-oidc-issuer https://token.actions.githubusercontent.com` and `--certificate-identity-regexp '^https://github.com/urmanac/chudmax-mcp/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)'` to the `cosign verify` call; update the adjacent log line to say identity-pinned
- [~] `k8s/placement/phase-14/cutover.sh`: same flags on its `cosign verify` call (keep `run ... || die` shape and exit codes)
- [ ] Both scripts pass `bash -n` and shellcheck v0.10.0 locally; `placement-validate` green in CI

## #33 — publish.yml prerelease + create-release

- [ ] Add a tag-shape guard (tag pushes: `^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$` only, legible rejection otherwise) in the version-resolve steps of `fetcher-image`, `tickets-image`, `chart`
- [ ] Update the workflow header comment to document `vX.Y.Z-rc.N` prerelease tags and the prerelease-release behavior
- [ ] Add the `create-release` job: `needs: [fetcher-image, tickets-image, chart]`, `if: startsWith(github.ref, 'refs/tags/v')`, `runs-on: ubuntu-24.04`, `permissions: contents: write` (job-scoped only)
- [ ] In `create-release`: extract the `## [<tag>]` section from `CHANGELOG.md` to a notes file; fail legibly when the section is missing
- [ ] In `create-release`: append signed OCI artifact refs (fetcher + tickets-mcp images, chudmax-mcp chart) and the `publish.yml` run ID to the notes
- [ ] In `create-release`: create the GitHub Release with `prerelease: true`, `make_latest: "false"` using a release action pinned by full commit SHA (e.g. `softprops/action-gh-release`), checkout also SHA-pinned
- [ ] Confirm the `make_latest`/`prerelease` inputs render as expected (static values per RELEASING.md §3; promotion stays the manual `gh release edit` step)

## Validation

- [ ] `git diff` shows changes confined to the allowed paths (no helmrelease.yaml, README, renovate.json, LICENSE, Chart.yaml, CHANGELOG.md edits)
- [ ] Run `bash -n` + shellcheck on both scripts; push the branch and watch `placement-validate`, `clusters-validate` on the PR (tag-path workflow changes are only exercised by an actual `v*` tag push — note that in the PR body)
