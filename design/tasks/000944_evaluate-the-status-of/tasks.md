# Implementation Tasks: chudmax-mcp Status Evaluation

## Evaluation steps (this task — pure analysis, no code changes)

- [x] Inventory the repo (kits, charts, workflows, README claims)
- [x] Run the fetcher's `go vet` + `go test ./...` locally — PASS
- [x] Run the tickets-mcp `selftest.py` locally — PASS (incl. keep-alive checks)
- [x] Audit git state (branches merged, tags, chart versions, publish triggers)
- [x] Reconstruct the 19-ticket plan from the 000888 spike table
- [x] Reconcile the plan against the live Helix board (16 done / 1 backlog / 1 planning)
- [x] Confirm phases 15–18 have no cards by design (create-when-phase-starts rule)
- [x] Locate the HANDOFF: phase-10 publishing handoff done; phase-18 handover not reached
- [x] Write the status report (design.md) and push

## Identified follow-up work (owned by future tickets, not this one)

- [ ] Restart the phase-14 cutover card (`spt_01m89psf1wgcd194vq9g8yyf4e`, backlog)
- [ ] Create phase-15 card when 14 closes (canary vs real engine, web routes, TLS :443)
- [ ] Create phase-16 card when its phase starts (Hermes beside it / community chart evaluation)
- [ ] Create phase-17 card when its phase starts (mTLS on artifact/webhook paths)
- [ ] Create phase-18 card when its phase starts (handover)
- [ ] Optionally cut a `v0.1.1` tag to publish the in-tree chart fix to OCI
