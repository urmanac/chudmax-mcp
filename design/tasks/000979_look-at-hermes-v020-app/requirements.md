# Requirements: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

## Context

Upstream `nousresearch/hermes-agent` released **v1.0.0 on 2026-12-08**. Since
the last status evaluation (task 000944) the whole T-0037 roadmap (19 tickets,
phases 1–18) landed with live-fire receipts, chudmax-mcp tagged `v0.2.0`
(already `Latest`), the repo became Headframe's deployment repo
(`k8s/clusters/chudmax/` Flux Operator bootstrap root), and the hermes-agent
chart has an open PR (`urmanac/hermes-agent#3`, branch `feat/config-values`)
that becomes chart **0.2.0** (app **v1.0.0**, declarative `config` through
upstream's managed scope, PVC keep, webapp switch).

Since the first draft of this spec (`a6e47a2`), three milestones moved
(`handoff-reported`): the Flux Operator cutover already executed (all 8
Kustomizations + 11 HelmReleases Ready, Hermes still held at chart 0.1.0 /
image v0.23.5); Open Question 1 resolved (`qwen4-35b-a3b-compact` @ 262144 is
live on both the engine and Hermes' PVC config); and the chart's kind-smoke
ran on arm64 (PR #3). The canonical rollout order now lives in
**`urmanac/chudmax-mcp#40`** (11-step serial gate) — this spec rebases onto it
rather than maintaining a second parallel sequence.

*(Epistemic labels: `verified-here` = repo files read directly in this
sandbox; `handoff-reported` = live cluster / GitHub state reported by the
coordinator, including issues `chudmax-mcp#28`–`#41` — this sandbox has no
`gh` CLI and no cluster access; `speculation` = unverified inference.)*

## User stories

**US-1 — The complete picture (owner).** As the owner, I want the T-0037
roadmap reconciled ticket-by-ticket against receipts on `main`, with the
corrections that matter: TLS was **not** delivered by phase 15 (Gateways on
`main` are HTTP — deferred), the fetcher landed in PR #1 (so the parts-range
is #1–#10), and every "done" claim carries a canonical label — so I can see
what is done, what is staged, and what was consciously deferred.

**US-2 — The release plan (operator).** As the operator, I want `tasks.md` to
mirror `urmanac/chudmax-mcp#40`'s 11 steps one-for-one, every checkbox owned —
`[sandbox-pr]` (a PR a Helix task sandbox can author on a feature branch,
never pushing directly to `main`) or `[coordinator]` (merges to `main`, tags,
GitHub Release edits, live `kubectl`/host work) — so the stateful Hermes
reaches v1.0.0 through the `hermes-test` gate instead of a Flagger canary it
cannot have (#41).

**US-3 — No silent gaps (owner).** As the owner, I want every loose end named
in the plan — Renovate off, image-automation values unwired, the engine key
seeded on Hermes' PVC by `phase-16/install.sh`, #32 (LICENSEs), #33
(`publish.yml` RC/Release gap), #38 (web MCP drop on boot timeout), #39
(cutover runbook defects), #28 (stale phase headers), merged-branch cleanup —
each either scheduled in `tasks.md` or recorded as an accepted deferral.

## Scope

- Read-only forensics of `chudmax-mcp`, `hermes-agent`, `helix-specs` (git
  log/branches/tags, CHANGELOGs, placement READMEs and receipts), plus the
  three spec docs in this directory. No code changes to any repo in this task.
- Live cluster and GitHub state (the cutover execution, the PR #3 kind run,
  issues #28–#41) is `handoff-reported` from the coordinator's workstation,
  not verifiable here.

## Acceptance criteria

- Every claim carries exactly one canonical label (`verified-here`,
  `handoff-reported`, `speculation`); the vague "receipted" is not used.
- `tasks.md` mirrors `#40`'s steps 1–11 in order (1–2 marked done), every
  checkbox prefixed `[sandbox-pr]` or `[coordinator]`.
- The production bump (step 10) carries an explicit abort criterion and the
  backup-first rule; `webapp.enabled` staying `false` is stated on the bump.
- Deferrals are labeled as such: MetalLB BGP/multi-node (phase 20+), TLS :443
  (deferred), Hermes Flagger canary (for now — #41).
- Nothing in the code repos was modified.

## Open Questions

1. **Renovate vs. the Hermes bump:** `renovate.json` currently does not
   exclude the hermes `ref.tag`. Keep the explicit human-review rule ("never
   merge a Hermes `ref.tag` bump on its own"), or add an explicit Renovate
   exclusion for it until the v1.0.0 bump lands?
2. **Who owns the #38 fix** (an `initialize` timeout at boot drops an MCP
   server for the pod's life): `chudmax-web` (the app), the engine fork, or
   the chart wiring? The issue lives on `chudmax-mcp`; the answer decides
   which sandbox PR opens the fix.
