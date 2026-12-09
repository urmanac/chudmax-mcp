# Implementation Tasks: MCP Reconnect Retry with Backoff in chudmax-web

- [x] Create a feature branch in `/home/retro/work/chudmax-web` (never commit to or push `main`)
- [x] Write `web-image/patches/0001-mcp-retry.patch` against `terminal/serve/mcp.py` @ `de34ebaa`: one daemon retry
      thread per server (spawned on a failed initial start and on a failed lazy restart in `call()`; exponential
      backoff `retry_initial_s` 5 → `retry_max_s` 60; window `retry_window_s` 1800; also re-attempts `stopped`
      servers; `close()` stops it; single live loop per server), `DEFAULTS` + `settings_from` validation for the three
      keys, and the retrying / recovered / gave-up log lines; header comment naming the base SHA
- [~] Update `web-image/Dockerfile` to a multi-stage build (builder stage: `apt-get install patch`, apply the patch to
      the COPY'd `terminal/`; final stage unchanged: runtime wheels, uid 65532, ENTRYPOINT `python -m serve.server`)
- [x] Update `web-image/README.md`: the `cp -r web-image/patches` step for local builds, the patch base-SHA note and
      the pin-derivation protocol
- [x] Add `web-image/tests/test_mcp_retry.py` with the four deterministic tests (startup failure → recovery without
      restart; bounded attempts; `close()` stops the retry; lost connection recovers — `127.0.0.1` only, stdlib +
      `serve/mcp_fake_server.py`, fast retry settings)
- [x] Update `.github/workflows/publish.yml`: `cp -r web-image/patches` into both build contexts before `podman build`;
      add the pytest step running the tests against a patched scratch checkout
- [x] Validate locally: `helm lint`, `helm template`, `kubeconform -strict`; `podman build` the amd64 image (patch
      applies cleanly); run the new test suite
- [x] Bump `Chart.yaml` `version` + `appVersion` and `values.yaml` `image.tag` to `0.1.1` (the publish workflow
      asserts tag == Chart version)
- [~] Propose the PR (feature branch → `main`), address review, merge — PR #3 is open with CI **green** (run
      48239766791, head c8f2316); awaiting the merge on GitHub
- [ ] Release: maintainer pushes tag `v0.1.1` → publish workflow ships the signed image + chart; then the live check —
      chudmax-mcp down, web pod rolled to the new image, `/health` 200 with tools absent, mcp back → the 7 ticket
      tools recover on `/v1/mcp/tools` without a pod deletion; record the receipt
