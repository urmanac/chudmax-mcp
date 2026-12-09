# Requirements: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

## Context

Upstream `nousresearch/hermes-agent` released **v1.0.0 on 2026-12-08**. Since the
last status evaluation (task 000944, 2026-12-02) a lot landed: every remaining
roadmap phase (14–18) live-fired and merged, chudmax-mcp tagged `v0.2.0`, the
repo became Headframe's deployment repo (`k8s/clusters/chudmax/` Flux Operator
bootstrap root), and the hermes-agent chart has a staged `feat/config-values`
branch that becomes chart **0.2.0** (app **v1.0.0**, declarative `config`
through upstream's managed scope, PVC keep, webapp switch).

The owner wants: (1) a complete picture of the long-term roadmap vs. what is
done, (2) what happens now as a matter of course because of upstream v1.0.0,
(3) an answer to "have we achieved all our goals?", and (4) a concrete plan
that ensures any gaps close **before** the v0.2.0 chart publishes and before
the next minor release of chudmax-mcp and friends.

## User stories

**US-1 — The complete picture (owner).** As the owner, I want the T-0037
roadmap (19 tickets, phases 1–18) reconciled ticket-by-ticket against
receipts on `main`, so I can see at a glance what is receipted-done, what is
staged-but-not-landed, and what was consciously deferred — without trusting a
summary that came from memory.

**US-2 — The release plan (operator).** As the operator, I want the exact
ordered sequence that takes the cluster from today's state (Hermes on chart
0.1.0 / image v0.23.5, cluster tree not yet live) to (chart 0.2.0 published →
Flux cutover adopts at no version change → one PR bumps Hermes to v1.0.0),
each step gated and receipted, so nothing surprises the PVC's one-way
config/state.db migration.

**US-3 — No silent gaps (owner).** As the owner, I want every loose end the
post-roadmap work created named in the plan — Renovate configured but not
enabled, image-automation values not yet read by any HelmRelease, the engine
API key still hand-seeded on Hermes' PVC, stale branches, a stale
phase-18 status header — so each is either scheduled in tasks.md or recorded
as an accepted deferral, none silently dropped.

## Scope

- Read-only forensics of `chudmax-mcp`, `hermes-agent`, `helix-specs` (git
  log/branches/tags, CHANGELOGs, placement READMEs and receipts).
- The three spec docs in this directory. The design.md carries the
  reconciliation and the release sequence; tasks.md is the executable
  checklist that implements it later.
- No code changes to any repo in this task.

## Acceptance criteria

- Every "done" claim in design.md is backed by a named receipt (a merged PR,
  `k8s/placement/phase-*/receipts.md`, a git tag, or a CHANGELOG entry) —
  labeled `verified-here` when executed in this sandbox and `receipted` when
  evidenced from the repos.
- The plan (tasks.md) covers, in dependency order: chart 0.2.0 publish
  preconditions, the cluster Flux cutover, the Hermes v1.0.0 upgrade, and the
  next chudmax-mcp minor release (including the minor-release blog rule).
- Every deferred item is labeled deferred with its reason (e.g. MetalLB BGP →
  phase 20+; "no Canary for Hermes, for now").
- Nothing in the code repos was modified.

## Open Questions

1. **The declared engine model id.** The cluster tree's `config:` pins
   `model.default: qwen4-35b-a3b-compact` (context 262144). Phase-16 seeded
   `inkling-2-mini-sq-10`. Has the live engine's `/v1/models` id changed to
   the qwen id? If not, the chart-0.2.0 overlay's first boot would pin Hermes
   to a nonexistent model — the id must be re-checked at the cutover run and
   the overlay corrected before the v1.0.0 bump PR.
2. **Stale branches in chudmax-mcp** — `feat/hermes-helmrelease` (superseded
   by `k8s/clusters/chudmax/apps/hermes/`), `feat/t0039-fetcher-sidecar` /
   `rehome/t0039-fetcher-sidecar` (no commits beyond main), and
   `chore/canary-kind-opt-in` (one old CI chore commit). Delete all, or keep
   any?
3. **Order of the two independent releases** — the plan assumes chart 0.2.0
   publish and the cluster Flux cutover can proceed in parallel, with the
   Hermes v1.0.0 bump after both. Confirm, or is the cutover wanted first?
4. **v0.3.0 timing** — should the next chudmax-mcp minor release (with the
   Chudmax-authored blog post) be cut after the Hermes v1.0.0 receipts land,
   so the blog tells the whole v1.0.0 story?
