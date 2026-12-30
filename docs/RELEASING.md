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

## 5. The Deployment Side (`k8s/clusters/chudmax/`)

`urmanac/chudmax-mcp` is also the deployment repo for Headframe's own cluster.
Its bootstrap root, [`k8s/clusters/chudmax/`](../k8s/clusters/chudmax/README.md),
follows different rules from the charts and images above:

- **It is not released.** There is no tag, version or GitHub Release for the
  cluster tree. A merge to `main` that touches it is the deploy: the Flux
  Operator's `FluxInstance` syncs `main` and applies it (live since the
  2026-12-09 cutover; the runbook is in that directory).
- **Chart and image tags are the release artifacts.** The cluster consumes the
  published, signed OCI charts and images by tag, exactly like any other user.
- **Upgrades arrive as pull requests** (the target; see the two caveats):
  - the Flux Operator chart, the Flux version (`FluxInstance`
    `spec.distribution.version`) and third-party charts arrive as **Renovate**
    pull requests (the operator and Flux grouped together, the SPIRE charts
    grouped together); `clusters-validate` checks each one before merge.
    Caveat: `renovate.json` is in place but Renovate is not yet turned on for
    this repository, so until it is, these bumps are made by hand;
  - our own images (`ghcr.io/urmanac/chudmax/*`) arrive as **image-automation
    review pull requests** from `review/image-updates`, opened by
    `image-update-pr`. Caveat: no HelmRelease reads the image-automation values
    yet (wiring them in is a follow-up pull request), so until then merging one
    of these pull requests deploys nothing, and Renovate is configured to leave
    these images alone.
- **Hermes's scripts and prompts (`tools/hermes/`) follow `main` as well,**
  by another road: Hermes fetches them himself, and Flux has no part in it.
  A merge to `main` that touches that directory is a deploy to Hermes: his
  job installs the scripts the next morning, if the tests passed on that
  commit. Prompts are still saved by hand. See
  [tools/hermes/README.md](../tools/hermes/README.md), "Two kinds of files on
  Hermes's volume", for what that means and for what is built of it.
- **Promotion to `Latest` follows the cluster.** A fresh release stays a
  GitHub prerelease until the cluster runs that version (and, for the web
  image, a Flagger canary has promoted it); only then promote it as in §3.
