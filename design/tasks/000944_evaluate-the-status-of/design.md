# Design: chudmax-mcp Status Evaluation

## Verdict

The repo is healthy and the ticket stream is NOT broken — nothing was dumped
or lost. Of the 19 planned tickets, 15 are done (13 on the board + phase 1
delivered inside the spike session + ticket S), the only live one (phase 14)
sits in backlog where you moved it, and phases 15–18 have no cards **by
design** (the spike's rule: one ticket per phase, created when the phase
starts). The remaining code work is fully documented in the kit READMEs.
No code changes are required by this task — the evaluation is the deliverable.

## Part 1 — repo status (verified here, 2026-12-02, HEAD `9dd1b67`)

| Area | State | Evidence |
|---|---|---|
| Fetcher (`k8s/fetcher`) | Clean | `go vet` + `go test ./...` pass (`ok … 1.1s`) |
| Ticket server selftest | Clean | `python3 tools/mcp/selftest.py` → OK, incl. the 401 keep-alive checks |
| Git state | Clean | `main == origin/main`, tree clean; every feature/fix branch merged (only `origin/helix-specs` open — expected) |
| Versions | Current | Tag `v0.1.0`; in-tree chart 0.1.1; umbrella 0.1.0 (engine/web OCI deps 0.1.0); deps fresh (k8s.io v0.37.1, fluxcd source-controller api v1.10.2) |
| Timeline | Recent | Last commit 2026-11-29 (PR #16, the tickets-mcp 401 keep-alive fix) |
| CI coverage | CI-configured | 11 workflows: 7 on push to main, 2 on PR, 3 manual (`publish.yml` fires on `v*` tags) |
| Phase-13 live-fire | Receipted-elsewhere | `k8s/placement/phase-13/receipts.md`: hostname-gated `/mcp` via node-IP Gateway, auth gates passed, pod-move drills passed (2026-11-29) |

Known wrinkle: `publish.yml` publishes the fetcher image, tickets-mcp image and
chart only on a `v*` tag. Only `v0.1.0` exists, so the **published OCI
`chudmax-mcp` chart is still 0.1.0** while the in-tree chart (and the
umbrella's `file://` pin) is 0.1.1 — the 0.1.1 keep-alive fix rides the
umbrella path, but a direct `oci://ghcr.io/urmanac/chudmax-mcp` install still
resolves 0.1.0 until a `v0.1.1` tag is cut.

## Part 2 — the ticket trail (19 planned vs. what the board shows)

The plan (`000888_fetch-mr-17/design.md`, SPIKE part 1): **19 tickets — A–J
"make the parts" (10), K–R "put them somewhere" (8), plus conditional S.**
Reconciled card-by-card against the live board (`helix spectask board`,
18 cards):

| Spike slot | Ticket | Board state |
|---|---|---|
| A (phase 1) | HTTP mode + revision reporting | Done — delivered inside the 000888 spike session |
| B–J (phases 2–10) | fetcher, image/chart, repo-sync, sync rehearsal, engine/web charts+umbrella, canary, image automation, Hermes chart, **publishing handoff** | Done — 9 cards, PRs #2–#10 + engine/web/hermes PR #1s |
| K–M (phases 11–13) | reach the host, the sync for real, stable node-IP address | Done — PRs #13/#14 (merged)/#15 |
| **N (phase 14)** | **cutover: engine registers `chudmax-tickets` by url** | **Backlog** — the card you moved from planning; moved-to-backlog cleared its specs/branch/session, so it restarts fresh |
| O–R (phases 15–18) | canary vs real engine, Hermes beside it, mTLS, **handover** | **No cards — by design** ("one per phase, created when the phase starts") |
| S | Strata fork goes remote-engine | Done (created early; route A chosen) |

Plus 2 unplanned extras, both done: phase 4b (mock ticket server) and the
monitoring card (Flux/Gateway/Strata Prometheus stack).

**About "the HANDOFF":** the one the plan names at phase 10 (J — publishing
handoff: repos, CI build/sign/push, `flux mirror`) is **done** (PR #12 merged,
`v0.1.0` published, cosign-signed). The *final* handover is ticket R
(phase 18 — "chudmax carries one release; he proposes tickets thereafter") —
not reached yet.

**Conclusion:** 16 done + 1 backlog (phase 14) + 1 planning (this evaluation) =
exactly the 18 cards on the board. Nothing missing, nothing dumped. The
expected "18–19" was the full plan; the backlog only ever holds the *current*
phase under the create-when-phase-starts rule.

## What remains (the real remaining work)

1. **Phase 14** (backlog card `spt_01m89psf1wgcd194vq9g8yyf4e`) — the human's
   one edit on the box: the engine's INSTALL RECORD registers
   `chudmax-tickets` by `url` (not the generated `strata-<preset>.json`), one
   engine restart; closes T-0024/T-0027; answers the fork-hub compatibility
   question from MR !18.
2. Phases 15–18 — no cards yet; create each when it starts:
   - 15: canary against the real engine; web routes on the phase-12 Traefik
     install; TLS :443; retune the mock-calibrated p99 thresholds
   - 16: Hermes beside it (evaluate `jyje/hermes-agent-helm` vs the custom
     fork — PVC posture + bearer shape)
   - 17: mTLS on the artifact/webhook paths
   - 18: handover
3. Optional housekeeping: cut `v0.1.1` to publish the chart; publish the
   umbrella chart (annotation set, not published).

## Learnings for future agents

- This project's board is intentionally sparse: only the current phase lives
  in backlog/planning; do NOT read an empty backlog as lost work — check the
  spike table in `000888_fetch-mr-17/design.md` first.
- The ticket server (`k8s/tickets-mcp/`) is a byte-exact published fixture;
  its `ticket_mcp.py` lives in the private source repo — never "fix" it here.
- The fetcher module needs network on first build (toolchain + deps
  auto-download); tests run without a cluster (fake client + tarball-over-HTTP
  fixtures).
- helm/podman/gh/cosign are NOT installed in this sandbox; helm lint, kind
  rehearsals, and image builds are CI-only checks.
- Traefik wait contracts: HTTPRoute waits must check Accepted/ResolvedRefs
  (route) + Programmed (gateway) — a route-side `Programmed` wait never
  returns.
- Board forensics: `helix spectask board --project <id> --json | jq` is the
  fast way to reconcile a plan against reality; `.name` is the title field.

## Consequence

No implementation follows from this task. If the open questions are answered,
the natural next step is restarting the phase-14 card.
