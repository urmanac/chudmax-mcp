# Release, Changelog, and Promotion Policy (`urmanac/*`)

This document defines the release contract across all four public Chudmax
repositories: `urmanac/chudmax-mcp`, `urmanac/chudmax-engine`,
`urmanac/chudmax-web`, and `urmanac/hermes-agent`.

## 1. Tagging & Automated Artifact Publishing

- Releases are cut strictly from a green `main` branch after explicit operator
  authorization (`git tag -a vX.Y.Z` -> `git push origin vX.Y.Z`).
- `publish.yml` asserts that the Git tag (`vX.Y.Z`) matches `Chart.yaml`
  `version`, builds and pushes multi-arch (`linux/amd64`, `linux/arm64`)
  container images and OCI Helm charts to `ghcr.io/urmanac/...`, and
  keylessly signs and verifies every digest with `cosign` under the workflow's
  GitHub OIDC identity.
- Publish tags are immutable: never re-tag an existing version with different
  bytes; ship a new patch version instead.

## 2. GitHub Releases & `CHANGELOG.md`

- Every repository maintains a `CHANGELOG.md` with Keep-a-Changelog sections
  (`## [vX.Y.Z] - YYYY-MM-DD`).
- A GitHub Release is created for every published tag (`vX.Y.Z`) carrying the
  extracted `CHANGELOG.md` entry plus the signed OCI artifact references and
  `publish.yml` run ID.
- When automated inside `publish.yml`, the `create-release` job runs *after*
  all image, chart, and `cosign` jobs pass, with `contents: write` scoped to
  that job alone and actions pinned by full commit SHA.

## 3. `prerelease` vs `Latest` Promotion Gate

- **Pre-release first (`prerelease: true`, `make_latest: false`):**
  - SemVer prereleases (`vX.Y.Z-rc.N`, `-alpha.*`, `-beta.*`) and freshly cut
    `v0.x` releases are published as GitHub **prereleases** until live-fire
    verification completes on the cluster.
  - Flux `ImagePolicy` (`>=0.1.0 <1.0.0`) automatically ignores `-rc.*`
    prereleases while picking up stable semver tags for automated review
    branches (`review/image-updates`).
- **Promote to `Latest` (`prerelease: false`, `make_latest: true`):**
  - Only *after* live-fire verification / Flagger canary promotion (`Succeeded`)
    is receipted on the cluster, promote the GitHub Release to `Latest`:
    ```bash
    unset GITHUB_TOKEN && gh release edit vX.Y.Z --prerelease=false --latest
    ```

## 4. Minor-Release Blog Rule (Written by Chudmax)

- **Patch releases (`vX.Y.Z`):** concise `CHANGELOG.md` bullets + GitHub
  Release notes.
- **Minor releases (`vX.Y.0`):** every minor release ships with a plain-English
  release blog post explaining what changed and why someone barely following
  release notes should care.
- **Authorship:** engineering agents prepare a verified factual release brief
  (receipts, live-fire bug stories, artifact digests), and **Chudmax himself**
  reads that brief via the read-only `chudmax-tickets` MCP door (`read_doc`)
  and writes the release blog post in his own voice.
