# Requirements: MCP Reconnect Retry with Backoff in chudmax-web

## Background

During the 2026-12-09 cluster cutover, `chudmax-web` pods that started before `chudmax-mcp` was ready logged
`MCP server 'tickets' did not start: initialize timed out after 120 s. Its tools are left out; the chat works without them.`
and then never retried for the rest of the pod's life. `/health` kept returning 200, so the pod stayed Ready and was never
replaced — a long-lived primary served `/v1/mcp/tools` without the 7 ticket tools while a fresh Flagger canary pod had
them all, which stalled the pre-rollout smoke test that compares `/v1/mcp/tools` between primary and canary
(urmanac/chudmax-mcp#38).

The MCP hub logic lives in the vendored Strata checkout (`terminal/serve/mcp.py`, pinned SHA `de34ebaa`, tag
`v0.2.21-mbp.rtx.1`). Upstream has no retry fix (the latest upstream change to `mcp.py` is 2026-11-19; the pin is
2026-11-24), so the change is carried in `urmanac/chudmax-web`.

## User stories

1. **As an operator**, when `chudmax-web` starts before `chudmax-mcp` (the startup-order race), I want the hub to keep
   retrying the failed `initialize` in the background with exponential backoff, so the 7 ticket tools appear on
   `/v1/mcp/tools` as soon as `chudmax-mcp` becomes reachable — without deleting or restarting the web pod.
2. **As the chat user**, while an upstream MCP server is temporarily unreachable I want graceful degraded chat exactly
   as today (the chat works, the missing server's tools are absent), and `engineMode: "mock"` canary rehearsals
   unchanged.
3. **As CI**, I want deterministic tests proving the whole recovery arc: startup failure of an MCP server → `/health`
   and degraded startup behave as designed → the upstream MCP server comes online → `chudmax-web` reconnects and
   `/v1/mcp/tools` lists the recovered tools with no process restart.

## Acceptance criteria

- [ ] A configured MCP server whose initial `initialize` fails (unreachable URL or timeout) is retried in the
      background with exponential backoff — bounded (capped interval, bounded retry window) — and once it succeeds the
      server's tools appear on `GET /v1/mcp/tools` and `GET /mcp` without a process restart.
- [ ] A server that was ready and lost its connection later (`status: "stopped"`, e.g. process death or an expired
      session) is also reconnected by the background retry, not only lazily on the next tool call.
- [ ] While an upstream MCP server is down, today's behavior is preserved: `/health` returns 200, the pod stays Ready,
      the chat works without the missing server's tools, and calling a missing tool still answers a clear error.
- [ ] `--engine mock` behavior is unchanged, including the phase-7 broken-upgrade webhook gate: an unreachable MCP
      server is still omitted at check time — the retry does not make a broken upgrade pass.
- [ ] Retry behavior is configurable in the run config's `mcp` block (`retry_initial_s`, `retry_max_s`,
      `retry_window_s`; window `0` disables the background retry) with safe defaults; every attempt, the recovery and
      the give-up are each visible as one log line.
- [ ] The change ships as a patch carried in `chudmax-web` (`web-image/patches/`), applied by the image build at the
      pinned Strata SHA; a future `STRATA_PIN` bump fails loudly if the patch no longer applies.
- [ ] Automated tests run in CI (no GPU, no network beyond localhost) and prove: startup failure → `/health` 200 and
      empty `/v1/mcp/tools` → upstream MCP server comes online → tools listed again, no restart; bounded retry
      attempts; `close()` stops the retry; a later connection loss also recovers.
- [ ] Nothing outside `urmanac/chudmax-web` changes: no `LICENSE`, `chudmax-mcp` or `hermes-agent` edits, no direct
      `main` push (feature branch + PR only).

## Out of scope

- Changing `/health` semantics or Flagger probe behavior (recovery is observable via logs and the MCP endpoints).
- Upstreaming the patch to kingdonb/Strata (recorded as follow-up; the patch header names its base SHA so any future
  re-pin re-derives it consciously).
- chudmax-mcp / engine-side changes, and pod-ordering hacks (init containers, dependency ordering) — the in-process
  retry replaces them.

## Open Questions

1. **Retry window default.** Bounded 30 min (my proposal: a permanently-wrong URL stops retrying with one clear "gave
   up" log line; the existing lazy retry on a tool call still applies afterwards) — or retry forever at the capped
   60 s interval?
2. **Release scope.** Does this task include the release act — Chart.yaml `version`/`appVersion` and `values.yaml`
   `image.tag` bumped to `0.1.1`, then the maintainer pushes tag `v0.1.1` so the publish workflow ships the signed
   image+chart — or does it stop at a merged PR with release handled separately?
3. **Retry observability.** Should retry progress be surfaced in `GET /mcp` / `GET /health` responses (e.g. a
   `retrying` state), or keep the response shapes byte-stable (the phase-7 canary byte-equality check prefers stable
   shapes) and make the log the only signal? Default: log-only.
