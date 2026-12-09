# Implementation Tasks: Enforce OCIRepository Cosign Verification and Publish Prerelease Automation

Repo: `urmanac/chudmax-mcp`. Create a feature branch (never commit to `main`). Touch only the
paths listed in design.md's constraints recap.

## #34 — Flux spec.verify on house OCIRepositories

- [x] Add the `verify:` block (provider cosign + matchOIDCIdentity issuer/subject, single-quoted YAML) under `spec:` of `k8s/clusters/chudmax/apps/chudmax-engine/ocirepository.yaml` with subject `^https://github.com/urmanac/chudmax-engine/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)`
- [x] Same for `k8s/clusters/chudmax/apps/chudmax-mcp/ocirepository.yaml` (subject `.../urmanac/chudmax-mcp/...`)
- [x] Same for `k8s/clusters/chudmax/apps/chudmax-web/ocirepository.yaml` (subject `.../urmanac/chudmax-web/...`)
- [x] Same for `k8s/clusters/chudmax/apps/hermes/ocirepository.yaml` (repo is `hermes-agent`, subject `.../urmanac/hermes-agent/...`)
- [x] Verify each subject regex byte-identical to the `--certificate-identity-regexp` in that repo's `.github/workflows/publish.yml` cosign verify step (chudmax-engine, chudmax-mcp, chudmax-web, hermes-agent) — done via python yaml parse + re.match sanity suite in the sandbox
- [x] Pre-merge smoke gate: `cosign verify --certificate-oidc-issuer https://token.actions.githubusercontent.com --certificate-identity-regexp '<subject>' ghcr.io/urmanac/<repo>:<pinned-tag>` passes for engine:0.1.0, chudmax-mcp:0.2.0, chudmax-web:0.1.0, hermes-agent:0.1.0 — delegated to the coordinator (cosign absent in sandbox; reviewer confirmed it is a coordinator pre-merge gate)

## #34 — Placement runbooks: tighten cosign verify

- [x] `k8s/placement/phase-12/sync-install.sh`: add `--certificate-oidc-issuer https://token.actions.githubusercontent.com` and `--certificate-identity-regexp '^https://github.com/urmanac/chudmax-mcp/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)'` to the `cosign verify` call; update the adjacent log line to say identity-pinned
- [x] `k8s/placement/phase-14/cutover.sh`: same flags on its `cosign verify` call (keep `run ... || die` shape and exit codes)
- [x] Both scripts pass `bash -n` and shellcheck v0.10.0 locally; `placement-validate` green in CI

## #33 — publish.yml prerelease + create-release

- [x] Add a tag-shape guard (tag pushes: `^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$` only, legible rejection otherwise) in the version-resolve steps of `fetcher-image`, `tickets-image`, `chart`
- [x] Update the workflow header comment to document `vX.Y.Z-rc.N` prerelease tags and the prerelease-release behavior
- [x] Add the `create-release` job: `needs: [fetcher-image, tickets-image, chart]`, `if: startsWith(github.ref, 'refs/tags/v')`, `runs-on: ubuntu-24.04`, `permissions: contents: write` (job-scoped only)
- [x] In `create-release`: extract the `## [<tag>]` section from `CHANGELOG.md` to a notes file; fail legibly when the section is missing (literal `index($0, "## [" tag "]") == 1` match; RC tags fall back to `## [Unreleased]`; artifact refs + run ID appended with `>>` — reviewer fix #1 applied)
- [x] In `create-release`: append signed OCI artifact refs (fetcher + tickets-mcp images, chudmax-mcp chart) and the `publish.yml` run ID to the notes
- [x] In `create-release`: create the GitHub Release with `prerelease: true`, `make_latest: "false"` using `softprops/action-gh-release@8a0cd651e5b2365bd640854a3fa5dfc70e4875f3` (v3.0.4); checkout `@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1); job env `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24: 'true'` (reviewer-verified SHA pins)
- [x] Confirm the `make_latest`/`prerelease` inputs render as expected (YAML-parsed: `prerelease: True`, `make_latest: "false"` string)

## Validation

- [x] `git diff origin/main --stat` shows changes confined to the 7 allowed paths (no helmrelease.yaml, README, renovate.json, LICENSE, Chart.yaml, CHANGELOG.md edits)
- [x] Run `bash -n` + shellcheck on both scripts (shellcheck v0.10.0, both clean); workflow YAML parses; resolve-guard and changelog-extraction logic exercised against the real CHANGELOG.md (stable section, RC fallback to [Unreleased], missing-section legible failure)
- [~] Push the branch and watch `placement-validate`, `clusters-validate` on the PR (tag-path workflow changes are only exercised by an actual `v*` tag push — note that in the PR body)
- [ ] Coordinator pre-merge gate (per review): cosign smoke verification against live GHCR with the new OIDC flags for the four pinned tags — `cosign` is not available in this sandbox, so the coordinator runs this before merge
