# Design: Enforce OCIRepository Cosign Verification and Publish Prerelease Automation

Repo: `urmanac/chudmax-mcp` (feature branch only). Two issues, one small PR each or one PR —
implementer's call; the paths are disjoint per file.

## Part 1 — Flux `spec.verify` on house OCIRepositories (#34)

### Facts discovered

- All four publishing repos use the **identical** cosign verify regex shape in their
  `.github/workflows/publish.yml` (verified by grep over
  `/home/retro/work/{chudmax-engine,chudmax-mcp,chudmax-web,hermes-agent}`):
  `^https://github.com/urmanac/<repo>/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)`
  — no trailing `.*$`, dots in `github.com` unescaped. RE2-anchored at `^`, so it matches the
  full OIDC subject `...@refs/tags/v0.2.0` (and `...@refs/tags/v0.2.1-rc.1`).
- The four manifests pin: engine `0.1.0`, mcp `0.2.0`, web `0.1.0`, hermes `0.1.0`
  (helm-chart layers, `layerSelector` mediaType `...helm.chart.content.v1.tar+gzip`).
- Flux API (`source.toolkit.fluxcd.io/v1`): `spec.verify.provider: cosign` +
  `spec.verify.matchOIDCIdentity[]` with `issuer`/`subject` regexes; no `secretRef` needed for
  keyless. Flux runs cosign under the hood with these as regexp checks.
- YAML quoting: the regexes contain `\.` — must be **single-quoted** YAML scalars (double
  quotes would make `\.` an invalid YAML escape).
- `clusters-validate` kubeconform-validates these files against the Flux CRD schemas
  (fetched via the flux-operator CLI), so `verify:` will be schema-checked in CI.

### The change (4 files, mechanical)

Insert a `verify:` block under `spec:` of each file, only the `subject` differing:

```yaml
spec:
  interval: 1h
  url: oci://ghcr.io/urmanac/chudmax-engine
  ref:
    tag: "0.1.0"
  verify:
    provider: cosign
    matchOIDCIdentity:
      - issuer: '^https://token\.actions\.githubusercontent\.com$'
        subject: '^https://github.com/urmanac/chudmax-engine/\.github/workflows/publish\.yml@refs/(tags/v|heads/main)'
```

Per-repo subjects (`<repo>` = engine→`chudmax-engine`, mcp→`chudmax-mcp`, web→`chudmax-web`,
hermes dir→repo `hermes-agent`, URL `ghcr.io/urmanac/hermes-agent`).

**Decision — workflow-exact regex:** the deployed policy copies the signing workflow's regex
byte-for-byte rather than the request's sketched variant. Rationale: one source of truth; the
receipt and the gate can never drift. Functionally equivalent in RE2. (Surfaced in Open
Questions.)

**Gotcha:** `k8s/placement/phase-15b/ocirepositories.yaml` is a historical runbook copy of the
chudmax-web document — it is NOT in this task's allowed paths; leave it (the comment in
`apps/chudmax-web/ocirepository.yaml` already says the cluster does not read it).

**Pre-merge smoke gate (read-only, no repo edit):** run
`cosign verify --certificate-oidc-issuer https://token.actions.githubusercontent.com
--certificate-identity-regexp '<subject>' ghcr.io/urmanac/<repo>:<pinned-tag>` for all four
pins before merging. If any fails, do not merge — removing a signature expectation is a
separate decision. Rollback if a reconcile fails post-merge: drop the `verify:` block.

## Part 2 — placement scripts' cosign verify tightened (#34)

Two call sites, both verify only the chudmax-mcp chart:

- `k8s/placement/phase-12/sync-install.sh` (~L118):
  `run cosign verify "${CHART_REF#oci://}:${CHART_VERSION}"` → add the two OIDC flags with the
  chudmax-mcp regex, and update the adjacent log line ("keyless, the phase-10 workflow's
  shape") to say identity-pinned.
- `k8s/placement/phase-14/cutover.sh` (~L150): same flags; keep the `run ... || die` shape and
  exit codes (2 = env, 3 = converge) untouched.

The flags mirror the `publish.yml` receipts exactly (plain `--certificate-oidc-issuer` exact
match + `--certificate-identity-regexp`), so a script pass ⇒ the same artifact would pass
Flux's new gate. CI already runs `bash -n` + shellcheck v0.10.0 on both scripts
(`placement-validate` phase-12/phase-14 jobs) — run them locally too.

## Part 3 — `publish.yml` prereleases + `create-release` job (#33)

### Current state

Jobs `fetcher-image`, `tickets-image`, `chart` on `ubuntu-latest`; each resolves
`VER` from the tag (`${GITHUB_REF_NAME#v}`) and asserts equality with `Chart.yaml` `version`,
then cosign signs + verifies its digest inline. Trigger: `push: tags: ['v*']` +
`workflow_dispatch`. Top-level `permissions: contents: read`.

### Changes

1. **Prerelease tag guard ("cleanly"):** in each job's resolve step (or once, ideally as a
   reusable first step), validate `GITHUB_REF_NAME` matches `^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$`
   on tag pushes; anything else exits with a legible message. The existing
   tag-vs-Chart.yaml equality assert already handles prerelease versions (Helm and GHCR
   accept `X.Y.Z-rc.N` as a chart version / OCI tag — no other pipeline change needed).
2. **Header comment:** document that `vX.Y.Z-rc.N` tags flow through identically and that
   every tag gets a prerelease GitHub Release.
3. **New `create-release` job:**

```yaml
create-release:
  needs: [fetcher-image, tickets-image, chart]
  if: startsWith(github.ref, 'refs/tags/v')
  runs-on: ubuntu-24.04
  permissions:
    contents: write
  steps:
    - uses: actions/checkout@<full commit SHA>
    - name: extract the CHANGELOG section for the tag
      run: |
        TAG="${GITHUB_REF_NAME}"
        awk -v sec="^## \\[${TAG}\\] " '
          $0 ~ sec {on=1; next} on && /^## /{exit} on{print}
        ' CHANGELOG.md > release-notes.md
        [ -s release-notes.md ] || { echo "no CHANGELOG.md section '## [${TAG}]' — cut the changelog before tagging"; exit 1; }
    - name: compose the notes (changelog + artifact refs + run ID)
      run: |
        {
          cat release-notes.md
          printf '\n### Artifacts (cosign-signed, keyless)\n'
          printf -- '- Image: `ghcr.io/urmanac/chudmax/fetcher:%s`\n' "${TAG#v}"
          printf -- '- Image: `ghcr.io/urmanac/chudmax/tickets-mcp:%s`\n' "${TAG#v}"
          printf -- '- Chart: `oci://ghcr.io/urmanac/chudmax-mcp` version `%s`\n' "${TAG#v}"
          printf -- '- publish.yml run: %s\n' "${GITHUB_RUN_ID}"
        } > release-notes.md
    - name: create the prerelease release
      uses: softprops/action-gh-release@<full commit SHA>
      with:
        tag_name: ${{ github.ref_name }}
        name: ${{ github.ref_name }}
        body_path: release-notes.md
        prerelease: true
        make_latest: "false"
```

**Decisions:**
- `prerelease: true` / `make_latest: "false"` are **static**, not conditional on `-rc.` —
  RELEASING.md §3 says *all* fresh releases (RCs and freshly cut `v0.x`) start as prereleases
  and are promoted manually via `gh release edit vX.Y.Z --prerelease=false --latest` after
  live-fire verification. No branching logic to maintain.
- Needs list covers "after image, chart, and cosign verification jobs pass" because cosign
  sign+verify is inline in the three build jobs (there is no separate verify job).
- `softprops/action-gh-release` chosen (supports `make_latest`); pick a current release and
  pin its **full commit SHA** at implementation time. `checkout` too. The existing jobs keep
  their `@v4`/`@v3` pins — only the new job is required to be SHA-pinned by the request.
- The job re-resolves nothing: the version-assert in the build jobs guarantees
  tag == Chart.yaml == pushed artifact tags.

### CHANGELOG section format (for the extractor)

Headers are `## [vX.Y.Z] - YYYY-MM-DD` (also `## [Unreleased]`, `## [vX.Y.Z-rc.N]` would be
the RC shape). Extract from the matching header to the next `## ` heading.

## Constraints recap (the collision fence)

Allowed paths ONLY: `k8s/clusters/chudmax/apps/*/ocirepository.yaml` (4 files),
`k8s/placement/phase-12/sync-install.sh`, `k8s/placement/phase-14/cutover.sh`,
`.github/workflows/publish.yml`. Everything else — `helmrelease.yaml`, READMEs,
`renovate.json`, `LICENSE`, `Chart.yaml`, `CHANGELOG.md`, sibling workflows — untouched.
Push to a feature branch; never `main`.

## Learnings for future agents

- Every repo's publish pipeline signs digests and verifies with the same OIDC regexp shape;
  copy regexes FROM the workflow, never re-type them.
- Placement scripts follow a house style: `run <cmd>` (masked output) + `|| die "..." N` with
  exit codes 2 = environment, 3 = convergence; keep it.
- CI gates to rely on: `clusters-validate` (kubeconform strict + flux-operator-fetched
  schemas), `placement-validate` (bash -n + shellcheck + no-cluster fail-fast probes that
  grep the die messages — changing a die message can break phase jobs' greps).
- `publish.yml` currently uses tag-based action pins; only new jobs must be SHA-pinned.

## Implementation Notes (2026-12-09)

- **Commit series on `feature/000982-enforce-ocirepository`:**
  1. `feat(clusters): enforce keyless cosign OIDC verification on house OCIRepositories (#34)`
     — the 4 verify blocks; validated by python yaml.safe_load + a re.match sanity suite
     (matches `refs/tags/v*` incl. RCs and `refs/heads/main`; rejects other refs).
  2. `feat(placement): pin cosign verify to the publish.yml OIDC identity in phase-12/14
     runbooks (#34)` — both scripts pass `bash -n` + shellcheck v0.10.0 (binary downloaded
     from GitHub releases into /tmp, same URL as CI uses).
  3. `feat(ci): RC prerelease tags and changelog-driven GitHub releases in publish.yml (#33)`.
- **Reviewer answers folded in:** OQ1 → workflow-exact regex (as implemented); OQ2 →
  `phase-15b/ocirepositories.yaml` untouched; create-release appends artifact refs with
  `>>` (no self-clobbering `>` redirect); SHA pins
  `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1) and
  `softprops/action-gh-release@8a0cd651e5b2365bd640854a3fa5dfc70e4875f3` (v3.0.4) plus job
  env `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24: 'true'`.
- **RC handling:** the tag guard is a runtime `grep -qE '^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$'`
  (a GitHub `on.push.tags` glob cannot express this precisely — trigger stays `v*`, the
  guard rejects legibly). Chart version may equal `${VER}` or the RC base `${VER%%-rc.*}`;
  `helm package --version "${VER}"` is unconditional — a no-op for stable/dispatch (Chart
  version equals VER there), so no extra env var or branching needed in the package step.
  Tested: `v0.2.0-rc.1` over Chart `0.2.0` passes; `v0.2.1-rc.1` over `0.2.0` dies (base
  mismatch); beta tags and malformed tags die at the guard.
- **Gotcha (found by test):** `awk -v tag "${TAG}"` is invalid — mawk/gawk need one
  `var=value` argument (`-v tag="${TAG}"`); the first implementation errored
  "improper assignment: -v tag" and was fixed before commit.
- **Gotcha (found by YAML parse):** a GitHub step `name:` containing `: ` (colon-space)
  breaks plain-scalar YAML ("mapping values are not allowed here") — use an em-dash
  (the file's existing style) instead of a colon in step names.
- **Changelog extraction:** literal `index($0, "## [" tag "]") == 1` (the closing `]` makes
  it exact — `## [v0.2.0.1]` cannot false-match `v0.2.0`); RC tags fall back to
  `## [Unreleased]`; verified against the real CHANGELOG.md (v0.2.0 → 10 bullets, RC →
  48-line Unreleased fallback, `v9.9.9` → legible death). Test script saved at
  `design/tasks/000982_enforce-ocirepository/test-release-notes.sh`.
- **cosign absent in sandbox** → the four pinned-tag smoke verifications are a coordinator
  pre-merge gate (reviewer confirmed). Everything checkable locally was checked: YAML parse
  (all 5 files), bash -n, shellcheck v0.10.0 on both scripts, functional bash tests of the
  guard/RC logic and the extraction/append flow, and a re.match suite for the four subjects.
- Shellcheck of workflow run blocks in isolation produces only inherent false positives
  (SC2148 no shebang, SC2296 on `${{ }}`, SC2016 on intentional printf formats, pre-existing
  SC2086/SC2015 infos in the old steps); the new blocks add no real findings — and CI does
  not shellcheck workflow files at all (only the k8s/placement scripts).
