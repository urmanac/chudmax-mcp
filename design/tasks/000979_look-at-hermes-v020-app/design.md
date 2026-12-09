# Design: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

## Verdict

**The original T-0037 roadmap is fully achieved** — all 19 planned tickets
(A–S, phases 1–18) are done, with three documented deferrals (MetalLB
BGP/multi-node → phase 20+; TLS :443 → deferred; a Flagger canary for Hermes
→ #41, "for now"). What remains is the **post-roadmap release program**, whose
canonical order is tracked in `urmanac/chudmax-mcp#40` (11-step serial gate,
`handoff-reported`). This spec rebases onto #40 — `tasks.md` mirrors its steps
1–11 one-for-one instead of maintaining a parallel sequence. Because Hermes is
stateful and cannot ride a Flagger canary yet (#41), #40 gates production
behind an isolated in-cluster `hermes-test` instance instead of tagging v0.2.0
immediately after the merge.

## Part 1 — the long-term roadmap vs. evidence

Plan source: the SPIKE table in `helix-specs/design/tasks/000888_fetch-mr-17/design.md`
(public mirror of T-0037 `phases.md`). Reconciliation against `main` of the
named repos (read 2026-12-09; `verified-here` unless noted):

| Phase | Ticket | State | Evidence |
|---|---|---|---|
| 1 | A HTTP ticket server | Done | inside 000888 (000944 eval) |
| 2–8 | B–H fetcher, mcp image+chart, repo-sync, sync/canary/image-automation CI rehearsals, engine+web charts+umbrella | Done | PRs **#1–#10** (fetcher landed in PR #1; #7 = the Hermes chart, #8 = monitoring) |
| 9–10 | I Hermes chart, J publishing handoff | Done | `hermes-agent` v0.1.0 tag (published, cosign-signed); PR #12 |
| 11–13 | K–L–M reach engine, live sync, stable address | Done | PRs #13–#15; phase-12/13 receipts |
| 14 | N ticket cutover (the human's one edit) | Done | merged kit; phase-14 receipts; T-0024/T-0027 closed |
| 15a/15b | O live Prometheus monitoring (15a); live Flagger web canary promotion + rollback (15b) | Done — **TLS not delivered** | PRs; phase-15a/15b receipts. Gateways on `main` are HTTP; the phase-15 spec listed TLS :443 but it did not ship (deferred) |
| 16 | P Hermes beside it | Done | PR #19; phase-16 receipts (100% PASS); the MCP-proof gate was strengthened 2026-12-08 (the `origin revision` line replaces the echoed tool-name grep) and `model.context_length` now seeds from the engine's `/health` |
| 17 | Q SPIFFE mTLS | Done | tag `v0.2.0` (PR #20); phase-17 receipts (SVID-less pod refused at TLS 1.3) |
| 18 | R image-automation handover | Done | PRs #22–#24; phase-18 receipts (bot commit on `review/image-updates`, `main` fenced) |
| — | S fork remote-engine | Done | route A (000944 eval) |

**Documented deferrals (not misses):** MetalLB BGP + multi-node Cozystack →
"phase 20+" (phase-18 README); TLS :443 on the Gateway → later, no phase owns
it yet; Flagger canary for Hermes → #41 (stateful, single-writer SQLite —
"no Canary for Hermes, for now").

**Conscious deviations the record shows:** the phase-13 stable address is a
node-IP (single-node k3s), not MetalLB; the phase-16 MCP-proof gate was
replaced after it was found too weak; the v0.2.0 CHANGELOG over-claimed the
PVC keep annotation, corrected by its own "Correction to v0.2.0" entry (the
cluster carries it via postRenderers until chart 0.2.0).

## Part 2 — repo and cluster state today

| Piece | State | Evidence |
|---|---|---|
| `urmanac/chudmax-mcp` | v0.2.0 released and already `Latest`; unreleased on main: the clusters tree, Renovate config (off), mirror fix, Hermes runbook docs | tags + CHANGELOG (`verified-here`); Latest status (`handoff-reported`) |
| Cluster `chudmax` | **Cutover executed** 2026-12-09 04:23–04:25 UTC at `main@42ac1fb`: FluxInstance live with sync enabled, **8 Kustomizations + 11 HelmReleases Ready**, every adopted release +1 helm revision, zero pod restarts; Hermes still chart 0.1.0 / image v0.23.5; legacy `GitRepository flux-system/chudmax-mcp` still installed; the soak (runbook step 5) not finished | `handoff-reported` |
| `k8s/clusters/chudmax/README.md` | Status paragraph still says "target state, not live yet" — stale after the cutover | `verified-here` |
| `urmanac/hermes-agent` | v0.1.0 published; PR #3 (`feat/config-values`) = chart 0.2.0; kind-smoke **ran on arm64** (fresh v1.0.0 install, in-place v0.23.5 upgrade, webapp legs); the CHANGELOG's "The kind run is pending" paragraph is stale branch text; owed: the upgrade-leg re-run after the latest template edits, digests recorded, an **amd64** run (the live cluster is amd64) | branch + tags (`verified-here`); the kind run (`handoff-reported`) |
| `urmanac/chudmax-engine` / `-web` | chart 0.1.0 published; cluster HelmReleases pin engine/web OCIRepository tags at 0.1.0, mcp at 0.2.0 | `verified-here` |

Hermes runtime shape (helmrelease + README, `verified-here`): release `hermes`
in `chudmax-releases`, chart 0.1.0, image v0.23.5 held for the cutover, PVC
`hermes` + postRenderers keep patch, Telegram via Secret `hermes-telegram`,
MCP token via pod env, `model.api_key` seeded into PVC `config.yaml` by
`phase-16/install.sh`.

## Part 3 — what upstream v1.0.0 triggers

Upstream released v1.0.0 on 2026-12-08. Already handled on `main`
(`verified-here` unless noted): the mirror selector fix (PR #37; mirror-sync
verified v1.0.0 against the upstream index digest — `handoff-reported`); chart
PR #3 defaulting `image.tag: v1.0.0` / `appVersion: 1.0.0`; the cluster held
v0.23.5 so the Flux cutover adopted Hermes with **no version change** (now
done). Still ahead (`handoff-reported` via #40): the bump is its own PR after
a backup, because v1.0.0's first boot migrates the PVC one way (config 54→57,
state.db 33→35); rollback is **restore, not tag-revert**; and production is
additionally gated on the `hermes-test` rehearsal (steps 6–8) before the bump.

## Part 4 — the release sequence = #40 (rebased)

Canonical tracker: **`urmanac/chudmax-mcp#40`** (11-step serial gate,
`handoff-reported`). Steps 1–2 are done; `tasks.md` mirrors steps 3–11 plus a
parallel hygiene lane. The sequence:

1. `[x]` Mirror carries v1.0.0 (PR #37; verified against the upstream digest).
2. `[x]` Bootstrap root merged (#36) with Hermes held on v0.23.5; initial
   cutover applied (2026-12-09, 8 Kustomizations + 11 HelmReleases Ready).
3. `[ ]` **Cutover soak** (runbook step 5): Renovate ON **before** any Hermes
   bump; image-automation values wired into the chudmax-mcp and chudmax-web
   HelmReleases (an active change — the setter file's 0.2.0/0.1.0 tags differ
   from some chart defaults); 1 Renovate PR + 1 image-automation review PR
   merged and applied; legacy `GitRepository flux-system/chudmax-mcp`
   deleted; README status paragraph updated.
4. `[ ]` **LICENSEs (#32)** across all four `urmanac/*` repos — Apache-2.0 for
   Urmanac's code, MIT notices preserved for Strata and Hermes Agent; entails
   patch releases `chudmax-engine 0.1.1` and `chudmax-web 0.1.1` before
   `hermes-agent 0.2.0` and `chudmax-mcp v0.3.0`.
5. `[ ]` **`hermes-agent#3` remaining checks** (the v0.23.5 upgrade-leg
   re-run after the latest template edits, digests recorded, amd64 leg,
   CHANGELOG cleanup) → merge to main; **do not tag v0.2.0 yet**.
6. `[ ]` **`hermes-test` stand-up**: isolated PVC, no Telegram, chart 0.2.0
   **from Git** on v1.0.0 — the first amd64 run; check gateway-restart drain
   vs. the 60 s `terminationGracePeriodSeconds` and whether `hermes doctor`
   on v1.0.0 still reports "install out of sync".
7. `[ ]` **Restore + upgrade rehearsal**: restore a copy of the real v0.23.5
   volume into `hermes-test`, then upgrade it in place to v1.0.0 — proves the
   migration AND the rollback/restore path; its receipts carry the abort
   criterion the production bump honors.
8. `[ ]` **Chart prerelease `v0.2.0-rc.1`**: `publish.yml` updated FIRST
   (#33 — today it requires tag == `Chart.yaml` version and a matching
   `## [v$VER]` CHANGELOG heading, blocking RC tags, and creates no GitHub
   Releases); `hermes-test` then follows the prerelease chart from OCI GHCR.
9. `[ ]` **Stable tag `urmanac/hermes-agent` v0.2.0** + GitHub Release
   `prerelease: true` (repo names matter: `chudmax-mcp v0.2.0` is already
   `Latest`; this promotion gate is hermes-agent's).
10. `[ ]` **The production Hermes bump**: 0600 off-pod `hermes backup` → the
   single PR (`ocirepository.yaml` → 0.2.0, image → v1.0.0, `postRenderers`
   removed; `webapp.enabled` stays `false` on this cluster) → migration
   (54→57, 33→35), `ENGINE_MODEL=qwen4-35b-a3b-compact phase-16/verify.sh`,
   `hermes mcp test chudmax-tickets`, live Telegram polling.
11. `[ ]` **Closeout**: promote `hermes-agent v0.2.0` to Latest, remove
   `hermes-test`, land the loose ends, cut `chudmax-mcp v0.3.0` (factual
   release brief → Chudmax-authored minor-release blog post).

#40 is serial: 3 → 4 → 5 → 6 → 7 → 8 → 9 → 10 → 11; the only parallel track
is the hygiene lane in `tasks.md`.

## Part 5 — the gap inventory

| # | Gap | Evidence | Plan (tasks.md) |
|---|---|---|---|
| 1 | Chart 0.2.0 publish gates not fully discharged: kind run passed on arm64 only; the v0.23.5 upgrade leg needs a re-run after the latest template edits; digests unrecorded; no amd64 run; stale "kind run is pending" CHANGELOG text | PR #3 `handoff-reported`; branch text `verified-here` | steps 5, 8, 9 |
| 2 | Flux cutover: initial adoption done; the soak (runbook step 5) open; legacy `GitRepository flux-system/chudmax-mcp` still installed; README status paragraph stale | `handoff-reported` + `verified-here` | step 3 |
| 3 | Renovate configured but not enabled; `renovate.json` does not exclude the hermes `ref.tag` | `docs/RELEASING.md` §5 caveat (`verified-here`) | step 3 (ON before the bump; Open Question 1) |
| 4 | No HelmRelease reads the image-automation values — the phase-18 automation→upgrade chain is inert in the Flux world; the setter tags (0.2.0/0.1.0) differ from some chart defaults, so wiring is an active change, not a no-op | `docs/RELEASING.md` §5 caveat (`verified-here`) | step 3 |
| 5 | `model.api_key` lives in PVC `config.yaml` (seeded by `phase-16/install.sh`) — Git + Secrets cannot rebuild a working Hermes on a fresh PVC; the declarative fix (`api_key: ${ENGINE_API_KEY}` + secretKeyRef) restarts the pod | helmrelease header comment (`verified-here`) | step 11 (loose ends) |
| 6 | `publish.yml` (hermes-agent) blocks `-rc.*` tags, requires a matching CHANGELOG heading, and creates no GitHub Releases (#33) | `handoff-reported` | steps 8–9 |
| 7 | Merged/stale branches pending deletion: `feat/hermes-helmrelease` (closed PR #35), `chore/canary-kind-opt-in` (PR #11 head), the `feat/rehome t0039-fetcher-sidecar` pair (PR #1 heads), plus `feat/flux-operator-bootstrap`, `fix/mirror-hermes-v1`, and the 10 merged `feature/0008xx–0009xx` branches | `handoff-reported` | hygiene |
| 8 | Stale "LIVE-FIRE STATUS: PENDING" headers in the phase-15b **and** phase-18 READMEs (#28) | `verified-here` (both files) | hygiene |
| 9 | #38: chudmax-web drops an MCP server for the life of the pod when `initialize` times out at boot (stalled the chudmax-web canary pre-rollout smoke during the cutover) | `handoff-reported` | hygiene (Open Question 2) |
| 10 | #39: cutover runbook defects found live — `flux export source all -A` / `flux export hr -A` return empty snapshots on Flux 2.10.1; `--force-conflicts`, `-n <ns>`, and tool prerequisites missing | `handoff-reported` | step 3 |
| 11 | #32: LICENSEs across all four repos (Apache-2.0 for Urmanac's code; MIT notices preserved for Strata and Hermes Agent), entailing engine 0.1.1 / web 0.1.1 patch releases | `handoff-reported` | step 4 |

(Dropped from the first draft: the old Gap 9 "mirror/chart image-default
interplay" — no `HELM_IMAGE` exists; `HERMES_IMAGE` in `kind-smoke.sh` pulls
Docker Hub directly, and the GHCR mirror's v1.0.0 digest is already verified.)

## Key decisions

1. **Rebase, don't parallel-plan.** #40 is the canonical sequence; `tasks.md`
   mirrors it; this spec carries the analysis, not a competing order.
2. **`hermes-test` is the production gate** (stateful Hermes + no Flagger
   canary, #41): Git-chart soak → restore+upgrade rehearsal → `-rc.1` from
   OCI → stable tag → the bump. The bump honors an explicit abort criterion
   fed by step 7's receipts (any failed rehearsal leg, or a failed production
   first boot → stop and restore the backup; never retry in place).
3. **Renovate ON before the Hermes bump** (reverses the first draft: the soak
   cannot finish without a merged-and-applied Renovate PR). The human-review
   rule stands — a Hermes `ref.tag` bump never merges on its own; whether to
   also exclude it in `renovate.json` is Open Question 1.
4. **LICENSE before the chart tag** — the engine/web 0.1.1 patch releases
   (#32) precede `hermes-agent 0.2.0` and `chudmax-mcp v0.3.0`.
5. **The model id is settled:** `qwen4-35b-a3b-compact` (262144) is live on
   both the engine's `/v1/models` and Hermes' PVC config
   (`handoff-reported`). The `inkling-2-mini-sq-10` default in
   `phase-16/{install,verify}.sh` is the intentional public default (public
   defaults never pull Qwen — not drift). Model verification belongs at the
   0.2.0 bump step: `config:` is inert under chart 0.1.0, so there is nothing
   to verify at a cutover preflight.
6. **webapp stays off on this cluster** — stated explicitly in the bump PR;
   the chart's webapp work serves future exposure and is out of scope here.
7. **Deferrals stay deferrals:** MetalLB BGP/multi-node (phase 20+), TLS :443
   (deferred, unowned), Hermes canary (#41, for now).

## Implementation notes (000979 execution)

- Rebase record (pre-PR review): PRs #42 (docs/cutover-done), #43 (Apache-2.0),
  #44 (Hermes v0.23.6) and #45 (cosign + publish.yml) merged to `main` at
  `f84b8d7`. The branch was rebuilt from `origin/main` with the exact adjustments:
  DROPPED the hunks #42 already landed (both status paragraphs, the step-0 export
  loop — their per-namespace variant, the step-0 check line, step 1.1
  `--force-conflicts`, step 1.3 `-n` + hook/SPIRE notes, the intro rewrite).
  KEPT as unique commits: the placement index + 15b/18 receipt banners (#28), the
  fetcher mTLS shipped note, the renovate hold (description updated: Hermes runs
  image v0.23.6; no backup phrase — the v1.0.0 bump is one PR combining the chart
  ref.tag and the image tag), and the genuinely-missing non-overlapping fixes:
  step 0a EndpointSlice-sourced engine host, step 0b tools-check + stale-phase
  note, the Receiver/ArtifactGenerator/image-automation CR snapshots in step 0,
  the runbook prerequisites with versions, the first Before-you-start bullet, and
  the top-README placement/mTLS/image-tag touches. Verified:
  `git merge-tree --write-tree origin/main HEAD` zero conflicts; renovate.json
  valid JSON; hygiene greps PASS; force-pushed as instructed and re-proposed.

- This task's PR is the reviewer-approved slice only: clusters README (status + #39
  runbook fixes), the #28 banners, the top/fetcher README updates, the new
  `k8s/placement/README.md` index, and the `renovate.json` guard — on
  `feature/000979-hermes-v020-chart-and`, no direct `main` pushes, `hermes-agent`/
  `chudmax-web`/LICENSE untouched (sibling tasks own those; the LICENSE slice landed
  via #43, cosign enforcement via #45).
- OQ answers applied: the Renovate guard is the explicit exclusion (`matchFileNames:
  [k8s/clusters/chudmax/apps/hermes/ocirepository.yaml]`, `enabled: false`, described
  as temporary until the v1.0.0 bump PR); #38 is owned by `chudmax-web` (sibling task).
- Residual flagged for the coordinator (not silently widened): the rule covers only the
  hermes `ocirepository.yaml`; the hermes IMAGE tag in `apps/hermes/helmrelease.yaml`
  (v0.23.5, not under the `ghcr.io/urmanac/chudmax/*` disable rule) is still bumpable by
  Renovate once the mirror carries newer tags — the human never-merge-alone rule covers
  it; extending `matchFileNames` to the helmrelease is a one-line follow-up if wanted.
- The runbook's `flux export` replacement uses a per-namespace/per-kind loop over
  flux-system, chudmax-releases, spire-crds, spire-system, monitoring (sources: git/oci/
  helm/bucket/chart; helmreleases), plus `kubectl get` snapshots for the Receiver/
  ArtifactGenerator/image-automation CRs (no `flux export` form exists for those).
- Engine host: `ENGINE_HOST=$(kubectl ... get endpointslice ... )` + an UNQUOTED heredoc
  (`<<EOF`, not `<<'EOF'`) so the variable expands; the value is never printed, so the
  RFC1918 hygiene grep stays clean.
- The step-0b tools check is `curl http://chudmax-web-primary.chudmax-releases:8080/
  v1/mcp/tools | grep -c tickets__` (the same compare the cluster's pre-rollout smoke
  runs, `apps-canary/canary-chudmax-web.yaml`) — 7 expected (#38 drops a server for the
  pod's life on an `initialize` timeout).
- Hygiene validated locally with the exact CI patterns (clusters-validate step 8 +
  placement-validate's grep): RFC1918, bearer, `kind: Secret`, `T-00xx` ticket ids over
  `k8s/clusters/`, `renovate.json`; RFC1918 over `k8s/placement/`. All PASS. The
  placement README intentionally contains `T-0037` (the ticket-id grep does not target
  `k8s/placement/`; existing kit READMEs already do).
- Chart default image tags (verified in `k8s/chart/chudmax-mcp/values.yaml`): fetcher
  `0.2.0`, tickets-mcp `0.1.1` — the top README's "published images" bullet now states
  those, not the two equal tags it claimed before.
- Gotcha: relative links in `k8s/fetcher/README.md` resolve from `k8s/fetcher/` — the
  phase-17 receipts path is referenced as plain code text, not a link, to avoid a broken
  relative target.

## Learnings for future agents

- The three canonical labels are the only epistemic markers
  (`verified-here` / `handoff-reported` / `speculation`); do not invent
  synonyms like "receipted".
- The bootstrap tree manages **11 HelmReleases and 8 Kustomizations** — count
  from the tree, not from the four `apps/` directories.
- Renovate ordering matters: finishing the soak requires a Renovate PR merged
  AND applied, so enablement precedes the Hermes bump, and the hermes
  `ref.tag` needs guarding either way.
- `publish.yml`'s tag==`Chart.yaml` + CHANGELOG-heading assertions are the
  reason an RC tag needs workflow work first (#33).
- `docs/RELEASING.md` is the release contract across all four repos; the
  cluster tree is not released — a merge to `main` that touches it is the
  deploy (after the cutover, which has now happened).
- The private source-of-truth repo's STATE.md/tickets.md closes (T-0024/T-0027
  etc.) are the coordinator's merges, not public artifacts.
- The local sandbox has no helm/kind/gh/cluster access: cluster steps execute
  on the host by the coordinator, with sanitized receipts pasted back.
