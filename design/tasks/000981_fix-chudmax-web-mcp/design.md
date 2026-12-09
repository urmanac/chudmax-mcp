# Design: MCP Reconnect Retry with Backoff in chudmax-web

## Current behavior (the bug's mechanism)

All inside the vendored Strata file `terminal/serve/mcp.py` at pin `de34ebaa`, served by `serve/server.py`:

- `McpHub.start()` starts every configured server on its own daemon thread; each `McpServer._start()` sends
  `initialize` (timeout `start_timeout_s`, default 120 s) then `tools/list`; on any `McpError` it sets
  `status="failed"`, clears `tools`, closes the transport and prints the "did not start ... left out" line. Nothing
  ever calls `_start()` again for that server — the failure is permanent.
- `GET /v1/mcp/tools` (server.py ~L7645) returns `hub.openai_tools()` → `routes()`, which only includes servers with
  `status in ("ready", "stopped")`. A `failed` server's tools are absent forever; because its tools are never offered,
  the lazy restart in `McpServer.call()` (rate-limited to one attempt / 10 s) is unreachable for it.
- `GET /health` (server.py ~L7660) is independent of MCP state and always 200 while the process lives — the pod stays
  Ready through the outage (by design; keep it).

## The fix: a bounded background retry loop in `McpServer`

- When a start attempt fails — the initial `McpServer.start()` and also the "had stopped; starting it again" path in
  `call()` when that restart fails — `McpServer` spawns ONE daemon retry thread (`mcp-retry-<server>`). A later
  failure episode may spawn a new loop after the previous one ended; two loops never run at once.
- The loop sleeps `retry_initial_s` (default 5 s), doubling up to `retry_max_s` (default 60 s), and retries `_start()`
  — the same locked state machine (`self.lock` guards the transport/status/tools swap, exactly as today) — until the
  server is `ready`, the window `retry_window_s` (default 1800 s) expires, or `close()` sets the loop's stop event.
  `retry_window_s: 0` disables the loop (old behavior).
- It also re-attempts servers in `status == "stopped"` (was ready, later died — the "lost connection" leg). Safe
  alongside `call()`'s own lazy restart: both take `self.lock`, and `_start()` closes the dead transport first.
- Log lines: one per attempt (`... retrying (attempt N, ...)`), one on success (`... recovered on retry (attempt N,
  ...s)`), one on window expiry (`... gave up retrying after 1800 s (N attempts)`). No other noise.
- No changes to `routes()` / `status()` / `openai_tools()` shapes: they recompute per request, so recovered tools
  appear on the next `GET /v1/mcp/tools` with nothing to invalidate. `/health`, the degraded chat path and the mock
  engine are untouched.

New optional keys in the config's `mcp` block, validated by `settings_from` like the other second-valued settings:
`retry_initial_s` (5.0), `retry_max_s` (60.0), `retry_window_s` (1800.0; 0 = off). Small values keep tests fast and
deterministic (no long sleeps).

## How the change is carried in chudmax-web (key decision)

The hub code is vendored upstream — the image builds from the pinned Strata checkout — so the fix ships as a
chudmax-owned patch:

- `web-image/patches/0001-mcp-retry.patch`: a normal git patch against `terminal/serve/mcp.py`, with a header comment
  naming the base SHA (`de34ebaa...`).
- `web-image/Dockerfile` becomes a small multi-stage build: a throwaway builder stage installs GNU `patch`, applies
  the patch to the COPY'd `terminal/`, and the final stage (unchanged recipe — runtime wheels, uid 65532, ENTRYPOINT
  `python -m serve.server`) copies only the patched tree. The build context stays the pristine pinned Strata checkout;
  the build itself fails loudly when the patch no longer applies — that is the re-pin guard.
- CI (`.github/workflows/publish.yml`, both jobs): after cloning Strata at the pin, `cp -r web-image/patches` into the
  build context before `podman build`. `web-image/README.md` gains the same one-line step for local builds.

Rejected alternatives:

- **Whole-file overlay** (`COPY` a patched `mcp.py` over the checkout): silently shadows future upstream `mcp.py`
  changes on a re-pin; review-unfriendly (a 41 KB file copy instead of a diff).
- **Patch applied in CI only**: local builds per the README would silently produce an unpatched image.
- **Bump `STRATA_PIN`**: no upstream fix exists to bump to (verified: the pin is newer than the latest upstream
  `mcp.py` commit, and none of the recent upstream commits add a retry).

## Tests

`web-image/tests/test_mcp_retry.py` — unittest style (matching upstream `serve/test_mcp.py`), run by pytest in CI
against the patched checkout. Needs only pytest + stdlib + upstream's `serve/mcp_fake_server.py` (its
`http_server(port)` serves in its own daemon thread, so "port closed at first, opened later on the same port" is
exactly the cutover scenario):

1. `test_startup_failure_then_recovery_without_restart` — the issue, end to end: bind/close an ephemeral port; run the
   real server (MockEngine, `--engine mock`) with the dead URL as `tickets` in `mcp_servers`; assert `GET /health`
   → 200 and `GET /v1/mcp/tools` → `[]` (degraded startup as designed, tools absent during the retry window); start
   `fake.http_server(port)`; poll with a bounded deadline until `tickets__*` tools appear; also assert a `hub.call` of
   a missing tool while down returns the clear "no tool named" error (chat degradation intact). No restart anywhere.
2. `test_retry_attempts_are_bounded` — a stdio command that appends to a file and exits 1 counts attempts; with a
   ~2 s window and fast backoff the count stops growing after the window and stays ≤ the backoff-math bound.
3. `test_close_stops_the_retry` — `hub.close()` ends the retry thread within a grace period (no orphan loops).
4. `test_lost_connection_recovers` — a ready stdio hub; kill the child process; the background retry returns it to
   `ready` (and its tools stay served) without any tool call triggering it.

CI: the `publish.yml` validate job gains a step (after cloning the pin and applying the patch to a scratch checkout):
`pip install pytest`, `python -m pytest web-image/tests -v` with PYTHONPATH at the patched tree. Hygiene: the patch
and tests stay free of RFC1918 literals (`publish.yml` greps `web-image/**` for them) — use `127.0.0.1` only.

## Rollout

PR on a `chudmax-web` feature branch → CI green (chart lint/template/kubeconform, both-arch image build, tests) →
merge → release bump (Chart.yaml `version`/`appVersion`, `values.yaml` `image.tag` → `0.1.1`) → maintainer tags
`v0.1.1` → the publish workflow pushes the signed image + chart. Pods pick it up on the next rollout. The live check
(stop chudmax-mcp, restart the web pod, watch the tools return when mcp is back — no pod deletion) closes issue #38.

## Implementation notes (2026-12-09, what actually happened)

- The patch, the tests, the Dockerfile, the README, the CI step and the 0.1.1 bump are all on
  `feature/000981-mcp-reconnect-retry-with` — validated locally: `git apply --check` clean on the pristine pin, docker
  build OK (amd64; the builder's `patch` failed loudly when fed an already-patched tree, which PROVED the re-pin
  guard), the image runs standalone (`/health` 200, patched `DEFAULTS` present), chart lint/template/kubeconform
  clean, LAN-hygiene grep clean, and the test suite 6/6 green twice (5.6 s).
- Discovery: `McpHub.call()` converts a server's `McpError` into an `{'ok': False, 'text': 'error: ...'}` result dict
  (the model reads it as text — upstream's `test_errors_become_text`). So tests assert on the dict, not on a raised
  exception; only `McpServer.call` raises.
- Gotcha: in test code `from serve.server import ... serve` shadows the `serve` MODULE with the `serve` FUNCTION —
  compute paths from `mcp_fake_server.__file__` instead of `serve.__file__`.
- The sandbox has no pip/pip3/uv: the local test run fetched the pinned wheels (regex/jinja2/markupsafe/pyyaml/tqdm/
  psutil) straight from PyPI's JSON API and unzipped them to a PYTHONPATH dir. The mcp module chain is stdlib-only,
  but the full-stack test constructs `Service`, whose `__init__` imports `strata_tokenizer` → `regex` — so the CI test
  step installs the checkout's pinned `terminal/requirements.txt` (what the image installs) beside pytest.
- The Dockerfile's `patch` has NO `--forward` on purpose: an already-applied patch fails the build (rejected hunks),
  which is exactly the double-apply/drift guard. Verified live.
- The clone's tree must stay PRISTINE for the image build (the Dockerfile applies the patch); the CI test step uses a
  SEPARATE `cp -a` copy patched with `git apply`. Two consumers, no double-apply.
- CI incident on the first PR run (48239041969): build + tests PASSED; the 'verify both architectures' step failed
  instantly — the release bump had renamed the validate build's manifest tag but not the verify step's hard-coded
  inspect of the old tag. Fixed by giving the throwaway validate manifest a version-independent name
  (`VALIDATE_MANIFEST: web-ci:validate`) shared by both steps — version bumps can no longer desync them. Lesson: when
  renaming anything two steps reference, grep the workflow for the old name before committing.

- The hub already survives later crashes: `routes()` keeps `stopped` servers' tools and `call()` restarts lazily. The
  ONLY hole is `failed` at startup — don't touch the working lazy path.
- `serve/mcp.py` is stdlib-only (it imports `serve.lifeline`, also stdlib) — the tests need just pytest.
- `publish.yml` runs a LAN-address grep over `web-image/**`: never write `10.*`, `172.*`, `192.168.*` literals into the
  patch or tests; the fake server and tests all live on `127.0.0.1`.
- Pin protocol: any `STRATA_PIN` bump must re-derive `web-image/patches/*` (the build fails otherwise) and update the
  patch header's base SHA. The multi-stage Dockerfile keeps the final image bytes identical to today's recipe.
- The phase-7 pre-rollout gate depends on an unreachable server being omitted AT CHECK TIME; the default window (30
  min) far exceeds the webhook timeout, so the broken-upgrade leg of the canary rehearsal is unaffected.
