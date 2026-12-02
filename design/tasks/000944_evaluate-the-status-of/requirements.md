# Requirements: chudmax-mcp Status Evaluation

## Context

The request is a pure evaluation — no code changes. `urmanac/chudmax-mcp` is the
packaging home of the ChudMax MCP pod: the artifact-fetcher sidecar (Go), the
published canonical ticket server (`k8s/tickets-mcp/`), the `chudmax-mcp` Helm
chart, and the `chudmax` umbrella chart, plus the Flux/GitOps kits (canary,
image-automation, mirror, monitoring, placement, rehearsal, repo-sync).

The owner raised a second, more urgent question mid-task: the ticket stream
looked broken — the backlog seemed emptied and only ~16 of the expected 18–19
tickets were visible. The deliverable is therefore a two-part status report:
(1) the verified state of the code/repo, and (2) a full accounting of the
planned ticket set vs. the Helix board, including what happened to the
"missing" tickets and where the HANDOFF stands.

## User story

As the owner of the ChudMax workbench, I want a status evaluation of
`chudmax-mcp` so I know what is complete and verified, whether any planned
tickets were lost or dumped from the board, and what the next ticket to work
is — without trusting the README's own "Status" section blindly.

## Scope

- Run the repo's local checks in this sandbox and compare results against the
  README's claims.
- Audit git state: merged branches, tags, chart versions, commit timeline.
- Reconstruct the ticket plan from the spike doc
  (`helix-specs/design/tasks/000888_fetch-mr-17/design.md` — the 19-ticket
  SPIKE table) and reconcile it card-by-card against the live Helix board
  (`helix spectask board`), including the stuck phase-14 card.
- Record what remains and who owns the next move.

## Acceptance criteria

- Every claim marked "verified" in the report was actually executed in this
  sandbox during this task.
- Board claims come from the live board query, not from memory or the git
  history alone.
- Claims that cannot be run here (cluster live-fire, image/chart publishing,
  CI green status) are labeled CI-configured / receipted-elsewhere, not
  verified-here.
- The report names the remaining roadmap work with pointers into the kit docs
  and the spike table.
- No files in `chudmax-mcp` (or any other code repo) were modified.

## Open Questions

- Phase 14 sits in backlog (you moved it there after it stalled in planning).
  Restart it now with `helix spectask start`, or hold it until you want the
  box's one edit (the cutover) scheduled? Note: moving to backlog cleared its
  specs/branch/session, so it starts genuinely fresh.
- Phases 15–18 (canary vs real engine, Hermes beside it, mTLS, handover) have
  NO board cards. The spike's rule is "one ticket per phase, created when the
  phase starts" — so their absence is by design. Should they be pre-created as
  backlog cards anyway so they are visible, or keep the plan's rule?
- The in-tree `chudmax-mcp` chart is at 0.1.1 but the only git tag is `v0.1.0`,
  so the published OCI chart package is still 0.1.0 — cut a `v0.1.1` tag, or
  leave it umbrella-in-tree-only until the next release?
