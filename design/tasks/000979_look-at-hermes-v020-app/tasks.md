# Implementation Tasks: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

Sequence owner: **`urmanac/chudmax-mcp#40`** (11-step serial gate). This
checklist mirrors its steps 1:1; steps 1–2 are already done. Ownership tags:
`[sandbox-pr]` = a PR a Helix task sandbox can author on a feature branch
(never pushing directly to `main`); `[coordinator]` = merges to `main`, tags,
GitHub Release edits, and live `kubectl`/host operations.

## This task's implementation slice (approved reviewer scope, `urmanac/chudmax-mcp` PR)

Sibling sandbox tasks own the other `[sandbox-pr]` slices; this task's branch
(`feature/000979-hermes-v020-chart-and`) stays strictly inside the files below.
PR **#47** (`chudmax-mcp`) is **MERGED** (CI green; rebased on `f84b8d7`). The
documented optional follow-up — extending the Renovate `matchFileNames` to
`apps/hermes/helmrelease.yaml` (the image-tag path) — stays with the coordinator
to decide; the never-merge-alone human rule covers it meanwhile.

- [x] [sandbox-pr] `k8s/clusters/chudmax/README.md`: status paragraph → executed cutover *(landed via #42; this PR keeps only the fixes #42 did not carry — step 0a EndpointSlice host, step 0b notes, step 0 CR snapshots, prerequisites versions, first bullet)*
- [x] [sandbox-pr] #39 runbook fixes: step 0 export loop + step 1.1 `--force-conflicts` + step 1.3 `-n <ns>` + hook/SPIRE notes *(landed via #42; this PR adds the CR snapshots and the step-0a/0b pieces that were missing)*
- [x] [sandbox-pr] #28: phase-15b + phase-18 stale `LIVE-FIRE STATUS: PENDING` banners → `PASSED — 100% (2026-12-02)` with receipts.md pointers
- [x] [sandbox-pr] Top-level `README.md` (placement kits, opt-in SPIFFE mTLS, published image tags 0.2.0/0.1.1; the intro itself landed via #42) and `k8s/fetcher/README.md` ("Deployment wiring (shipped)")
- [x] [sandbox-pr] New `k8s/placement/README.md` indexing phases 11–18 (purpose, live-fire status, prerequisites)
- [x] [sandbox-pr] `renovate.json`: the temporary hermes `ocirepository.yaml` `enabled: false` packageRule (answer 1: explicit exclusion; description states Hermes runs image v0.23.6 and drops the backup phrase per the updated handoff)
- [x] [sandbox-pr] Hygiene: RFC1918, bearer, no-Secret, ticket-id greps over `k8s/clusters/`, `renovate.json`, `k8s/placement/` — all PASS

## #40 step 3 — cutover soak

- [ ] [coordinator] Turn Renovate ON for `urmanac/chudmax-mcp` (config already validated in CI) — before any Hermes bump
- [x] [sandbox-pr] Apply the hermes `ref.tag` guard per Open Question 1: document the never-merge-alone rule, or add the Renovate exclusion until the v1.0.0 bump lands (done in THIS task's PR: the `renovate.json` packageRule; answer 1 chosen: explicit exclusion)
- [ ] [sandbox-pr] Wire `k8s/image-automation/values/` into the `chudmax-mcp` and `chudmax-web` HelmReleases (an active change — the setter file's 0.2.0/0.1.0 tags differ from some chart defaults; verify the rendered result) *(sibling task)*
- [ ] [coordinator] Merge and apply 1 Renovate PR + 1 image-automation review PR (this finishes the soak)
- [ ] [coordinator] Delete the legacy `GitRepository flux-system/chudmax-mcp`
- [x] [sandbox-pr] Update the `k8s/clusters/chudmax/README.md` status paragraph: cutover executed 2026-12-09 04:23–04:25 UTC at `main@42ac1fb` (8 Kustomizations + 11 HelmReleases Ready, +1 helm revision each, zero pod restarts) *(done in this task's slice)*
- [x] [sandbox-pr] Land the #39 cutover-runbook fixes: the `flux export` empty-snapshot fallback on Flux 2.10.1, `--force-conflicts`, `-n <ns>`, tool prerequisites *(done in this task's slice)*

## #40 step 4 — licenses (chudmax-mcp#32)

- [ ] [sandbox-pr] LICENSE PRs across `urmanac/chudmax-mcp`, `-engine`, `-web`, `hermes-agent`: Apache-2.0 for Urmanac's code, preserving MIT notices for Strata and Hermes Agent
- [ ] [coordinator] Cut the patch releases `chudmax-engine 0.1.1` and `chudmax-web 0.1.1` (must precede `hermes-agent 0.2.0` and `chudmax-mcp v0.3.0`)
- [ ] [coordinator] Merge the bump PRs (Renovate or hand) that move the cluster's engine/web OCIRepository tags to the 0.1.1 charts

## #40 step 5 — hermes-agent#3 merge (no tag)

- [ ] [sandbox-pr] Re-run the `FROM_IMAGE=nousresearch/hermes-agent:v0.23.5` upgrade leg after the latest template edits and record the resolved digests
- [ ] [sandbox-pr] Run `kind-smoke.sh` on amd64 (the live cluster is amd64; the arm64 run already passed per PR #3)
- [ ] [sandbox-pr] Update the CHANGELOG's kind-run paragraph to the completed state (drop the stale "The kind run is pending" text)
- [ ] [coordinator] Merge `urmanac/hermes-agent#3` to `main` — do NOT tag `v0.2.0` yet

## #40 step 6 — hermes-test (chart 0.2.0 from Git)

- [ ] [sandbox-pr] Author the `hermes-test` manifests (isolated PVC, no Telegram secret, chart 0.2.0 from Git, image v1.0.0)
- [ ] [coordinator] Stand up `hermes-test` — the first amd64 run of chart 0.2.0 + v1.0.0
- [ ] [coordinator] Check gateway-restart drain against the 60 s `terminationGracePeriodSeconds`
- [ ] [coordinator] Run `hermes doctor` on v1.0.0; record whether "install out of sync" still reports

## #40 step 7 — restore + upgrade rehearsal

- [ ] [coordinator] Restore a copy of the real v0.23.5 volume into `hermes-test`
- [ ] [coordinator] Upgrade `hermes-test` in place to v1.0.0 (proves the migration and the rollback/restore path); record receipts that carry the step-10 abort criterion

## #40 step 8 — chart prerelease v0.2.0-rc.1

- [ ] [sandbox-pr] Update `urmanac/hermes-agent/.github/workflows/publish.yml` first (#33): accept `-rc.*` prerelease tags (tag ↔ `Chart.yaml` version and the CHANGELOG-heading rule), and create GitHub Releases
- [ ] [coordinator] Tag `v0.2.0-rc.1` and confirm the chart publishes to `ghcr.io/urmanac/hermes-agent`
- [ ] [coordinator] Point `hermes-test` at the prerelease chart from OCI GHCR

## #40 step 9 — stable tag v0.2.0

- [ ] [sandbox-pr] Retitle the CHANGELOG section to `[v0.2.0] - <date>` and add the compare link
- [ ] [coordinator] Tag `urmanac/hermes-agent` `v0.2.0` (publish.yml ships the chart, cosign-signed)
- [ ] [coordinator] Create the `urmanac/hermes-agent` v0.2.0 GitHub Release with `prerelease: true` (note: `chudmax-mcp v0.2.0` is already `Latest`; this promotion gate is hermes-agent's)

## #40 step 10 — the production Hermes bump

- [ ] [coordinator] Take the 0600 off-pod `hermes backup` (per `apps/hermes/README.md`)
- [ ] [sandbox-pr] The single bump PR: `ocirepository.yaml` ref.tag → 0.2.0, `helmrelease.yaml` image tag → v1.0.0, remove the `postRenderers` block (chart 0.2.0 ships the PVC keep annotation); state explicitly that `webapp.enabled` stays `false` / out of scope on this cluster
- [ ] [coordinator] Merge the bump PR; verify: pod log shows the `54 -> 57` config and `33 -> 35` state.db migrations; `ENGINE_MODEL=qwen4-35b-a3b-compact k8s/placement/phase-16/verify.sh` passes; `hermes mcp test chudmax-tickets` exits 0; pod log shows live Telegram polling
- [ ] [coordinator] Honor the explicit abort criterion: a failed step-7 rehearsal leg or a failed production first boot (missing migration line, readiness failure, failed verify receipts) → stop and restore the backup per the runbook rollback (flux suspend, scale to 0, one-off v0.23.5 restore pod) — never retry in place

## #40 step 11 — closeout and chudmax-mcp v0.3.0

- [ ] [coordinator] Promote the `urmanac/hermes-agent` v0.2.0 GitHub Release to `Latest`
- [ ] [coordinator] Remove `hermes-test`
- [ ] [coordinator] Land the remaining loose ends: declarative engine key (`api_key: ${ENGINE_API_KEY}` + `extraEnv` secretKeyRef — replaces the `phase-16/install.sh`-seeded PVC key; the pod restarts)
- [ ] [coordinator] Cut `urmanac/chudmax-mcp v0.3.0` (CHANGELOG `[Unreleased]` → `[v0.3.0]`; publish.yml; prerelease → `Latest` after the cluster runs it)
- [ ] [sandbox-pr] Prepare the verified factual release brief (receipts, live-fire stories, artifact digests); Chudmax authors the minor-release blog post via the `chudmax-tickets` MCP `read_doc` door (RELEASING.md §4)

## Parallel hygiene (any time)

- [x] [sandbox-pr] #28: remove the stale "LIVE-FIRE STATUS: PENDING" headers in the phase-15b and phase-18 READMEs *(done in this task's slice)*
- [ ] [sandbox-pr] Fix #38 (MCP server dropped for the pod's life when `initialize` times out at boot) — owned by `urmanac/chudmax-web` (answer 2); sibling task
- [ ] [coordinator] Delete the merged/stale branches at discretion: `feat/hermes-helmrelease`, `chore/canary-kind-opt-in`, `feat/t0039-fetcher-sidecar`, `rehome/t0039-fetcher-sidecar`, `feat/flux-operator-bootstrap`, `fix/mirror-hermes-v1`, and the 10 merged `feature/0008xx–0009xx` branches
