# Design: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

## Verdict

**The original T-0037 roadmap is fully achieved** — all 19 planned tickets
(A–S, phases 1–18) are receipted done, with two documented deferrals. What
remains is not roadmap debt but the **post-roadmap release program** the v1.0.0
upstream release and the Flux Operator cutover created: publish chart 0.2.0,
cut the cluster over to `k8s/clusters/chudmax/`, bump Hermes to v1.0.0 in one
gated PR, then wire the Flux-world loose ends and cut chudmax-mcp v0.3.0 with
the blog post. tasks.md is that program as a checklist.

## Part 1 — the long-term roadmap vs. receipts

Plan source: the SPIKE table in `helix-specs/design/tasks/000888_fetch-mr-17/design.md`
(the public mirror of T-0037 `phases.md`). Reconciliation (all evidence on
`main` of the named repos, read 2026-12-09):

| Phase | Ticket | State | Receipt |
|---|---|---|---|
| 1 | A HTTP ticket server | Done | inside 000888 (000944 eval) |
| 2–8 | B–H fetcher, image/chart, repo-sync, sync/canary/image-automation rehearsals, engine+web charts+umbrella | Done | PRs #2–#10; phase 7/8 CI legs green |
| 9–10 | I Hermes chart, J publishing handoff | Done | `hermes-agent` v0.1.0 tag (published, cosign-signed); PR #12 |
| 11–13 | K–L–M reach engine, live sync, stable address | Done | PRs #13–#15; `phase-12/13/receipts.md` |
| 14 | N ticket cutover (the human's one edit) | Done | PR; `phase-14/receipts.md`; T-0024/T-0027 closed |
| 15a/15b | O canary vs real engine, TLS, web routes | Done | PRs; `phase-15a/15b/receipts.md` (Flagger promotion + rollback `Succeeded`/`Failed`) |
| 16 | P Hermes beside it | Done | PR #19; `phase-16/receipts.md` (100% PASS); MCP-proof gate strengthened 2026-12-08 |
| 17 | Q SPIFFE mTLS | Done | tag `v0.2.0` (PR #20); `phase-17/receipts.md` (SVID-less pod refused at TLS 1.3) |
| 18 | R image-automation handover | Done | PRs #22–#24; `phase-18/receipts.md` (100% PASS; bot commit on `review/image-updates`, main fenced) |
| — | S fork remote-engine | Done | route A (000944 eval) |

**Documented deferrals (not misses):** MetalLB BGP + multi-node Cozystack →
"phase 20+" (phase-18 README); Flagger canary for Hermes → "no Canary for
Hermes, for now" (`apps-canary/kustomization.yaml`).

**Conscious deviations the receipts record:** the phase-13 Gateway address is
a stable **node-IP** (single-node k3s), not MetalLB; the MCP-proof gate in
phase-16's verify.sh was found too weak (echoed prompt) and was replaced by
the `origin revision` line check on 2026-12-08; the v0.2.0 CHANGELOG
over-claimed the PVC keep annotation — corrected in the CHANGELOG's
"Correction to v0.2.0" entry (the cluster carries it via postRenderers until
chart 0.2.0).

## Part 2 — repo state today (the three moving pieces)

| Repo | Released | In flight | Notes |
|---|---|---|---|
| `urmanac/hermes-agent` | v0.1.0 (chart 0.1.0, app 0.23.4) | branch `feat/config-values` = **chart 0.2.0** | CHANGELOG's own precondition: **"The kind run is pending"** — `kind-smoke.sh` (plain + `FROM_IMAGE=…:v0.23.5` upgrade leg) must run before the `v0.2.0` tag; then retitle the CHANGELOG section and add the compare link |
| `urmanac/chudmax-mcp` | v0.2.0 (2026-12-02) | **Unreleased** work on main: Flux Operator bootstrap root, Renovate config, mirror fix (v1.0.0 in), Hermes v1.0.0 runbook | `k8s/clusters/chudmax/` is **"target state, not live yet"** — nothing on the cluster reads it until the cutover runbook runs |
| `urmanac/chudmax-engine` / `-web` | chart 0.1.0 | — | cluster HelmReleases pin them at 0.1.0 (mcp at 0.2.0) |

Cluster runtime state (per the helmrelease + runbook): Hermes runs release
`hermes` in `chudmax-releases`, chart **0.1.0**, image **v0.23.5 held for the
cutover**, PVC `hermes` with a postRenderers `resource-policy: keep` patch,
Telegram wired via Secret `hermes-telegram`, MCP token via pod env
(`${CHUDMAX_TICKETS_TOKEN}` — never on the PVC).

## Part 3 — what upstream v1.0.0 triggers

Upstream released v1.0.0 on 2026-12-08. Consequences already handled on main:

- the mirror selector stopped at `<1.0.0` → fixed (PR #37; the mirror now
  carries v1.0.0, v0.23.6, v0.23.5 with a pull-back receipt against the
  upstream index digest);
- chart `feat/config-values` defaults `image.tag: v1.0.0`, `appVersion: 1.0.0`;
- the cluster **holds v0.23.5** so the Flux cutover adopts Hermes with **no
  version change** (the helmrelease comment and the runbook both pin this);
- the bump is then **its own PR after a backup** because v1.0.0's first boot
  migrates the PVC one way (config schema 54→57, state.db 33→35); rollback is
  **restore, not tag-revert** (v0.23.5 on a migrated home is untested) — the
  runbook spells out the stop-gateway/restore-pod dance.

So "as a matter of course" = the runbooks already exist; what's missing is
**executing them in order and closing the Flux-world gaps first**.

## Part 4 — the release sequence (what tasks.md implements)

```
1. Chart 0.2.0 (hermes-agent)          kind-smoke ×2 → CHANGELOG retitle → merge → tag v0.2.0
2. Flux cutover (chudmax-mcp)          runbook in k8s/clusters/chudmax/README.md — adopts hermes at 0.1.0/v0.23.5, no version change
3. Hermes v1.0.0 bump (one PR)         backup first → ocirepository 0.2.0 + image v1.0.0 + drop postRenderers → verify.sh (ENGINE_MODEL set) + mcp test + Telegram log
4. Flux-world loose ends               Renovate on; image-automation values wired into the HelmReleases; declarative engine key (api_key: ${ENGINE_API_KEY})
5. chudmax-mcp v0.3.0 minor            CHANGELOG [Unreleased] → [v0.3.0]; release brief; the blog post written by Chudmax via the read-only MCP door
```

Steps 1 and 2 are independent (parallel); step 3 needs both; steps 4–5 follow.
The engine/web/mcp component versions are untouched by 1–3 (only Hermes moves).

## Part 5 — the gap inventory (US-3)

| # | Gap | Where it lives | Plan |
|---|---|---|---|
| 1 | kind-smoke run for chart 0.2.0 never executed on a cluster | hermes-agent `feat/config-values` CHANGELOG | task in §Chart |
| 2 | Cluster tree is target-state; cutover not run | chudmax-mcp `k8s/clusters/chudmax/README.md` status paragraph | task in §Cutover |
| 3 | Renovate configured but **not enabled** (hand bumps until it is) | `docs/RELEASING.md` §5 caveat | task in §Wiring |
| 4 | No HelmRelease reads the image-automation values — the phase-18 automation→upgrade chain is inert in the Flux world | `docs/RELEASING.md` §5 caveat | task in §Wiring |
| 5 | Engine API key still hand-seeded in PVC `config.yaml` (not rebuildable from Git + Secrets) | `apps/hermes/helmrelease.yaml` header comment | task in §Wiring |
| 6 | GitHub releases: fresh v0.x stay prerelease until the cluster runs them — promotion steps owed per release | `docs/RELEASING.md` §3/§5 | folded into the release tasks |
| 7 | Stale branches: `feat/hermes-helmrelease` (superseded), `feat/rehome t0039` (empty), `chore/canary-kind-opt-in` (1 old commit) | chudmax-mcp remote branches | housekeeping task |
| 8 | phase-18 README header still says "LIVE-FIRE STATUS: PENDING" though receipts say 100% PASS | `k8s/placement/phase-18/README.md` | housekeeping task |
| 9 | Mirror admits 1.x but the chart-side `HELM_IMAGE` default and mirror `limit 3` interplay should be re-checked at the bump | `k8s/mirror/flux-mirror.yaml` | verified during task in §Cutover preflight |

## Key decisions

1. **Cutover before the version bump.** The runbook's design (adopt at no
   version change, bump separately after a backup) is kept exactly — the
   one-way PVC migration must never ride an infrastructure change.
2. **The bump PR is manual, not Renovate.** The ocirepository comment forbids
   merging a Renovate `ref.tag` bump on its own; Renovate enablement (gap 3)
   happens after the bump so it cannot race it.
3. **Chart 0.2.0's kind run is the hard publish gate** — the CHANGELOG makes
   it explicit; no tag before it.
4. **Deferrals stay deferrals** — MetalLB/multi-node and Hermes-canary are
   recorded decisions, re-evaluated at phase 20+, not tasks now.

## Learnings for future agents

- The public repos carry the receipts; the private source-of-truth repo's
  STATE.md/tickets.md closes (T-0024/T-0027 etc.) are the coordinator's merges,
  not public artifacts.
- `docs/RELEASING.md` is the release contract across all four repos: tags cut
  from green main only, tag==Chart.yaml version asserted by publish.yml, v0.x
  stay prerelease until the cluster runs them, minor releases get a blog post
  authored by Chudmax through the `read_doc` MCP door.
- The cluster tree follows different rules: no tag, no release — a merge to
  main that touches it IS the deploy, but only after the cutover.
- The helmrelease's `config:` overlay is inert under chart 0.1.0 and turns on
  with 0.2.0 — that flip is the moment the declared model id starts to matter.
- `helm upgrade` value modes are settled: `--reset-then-reuse-values`, never
  `--reuse-values` (phase-14 receipt).
- Local sandbox has no helm/kind/kubectl-cluster: cluster steps execute on the
  k3s host by the coordinator, with sanitized receipts pasted back.
