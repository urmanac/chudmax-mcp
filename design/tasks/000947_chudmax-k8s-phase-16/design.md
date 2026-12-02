# Design: Deploy Hermes Agent Beside Chudmax on the Live k3s Cluster

## The chart decision (the phase's one open evaluation — RESOLVED)

**Stay on `oci://ghcr.io/urmanac/hermes-agent:0.1.0` (our phase-9 MVP chart).
Decline the community chart for phase 16.** Verified 2026-12-02:

| Check | urmanac/hermes-agent 0.1.0 | jyje/hermes-agent-helm 1.29.2 |
|---|---|---|
| License | ours (org-published) | **MIT + LICENSE now shipped** (the old blockers are fixed) |
| appVersion | 0.23.4 (image tag set via values → v0.23.5) | v0.23.5 |
| PVC keep policy | no annotation (delete-on-uninstall); addable post-install via one `kubectl annotate` | **also NO `helm.sh/resource-policy: keep` by default** — only via `persistence.annotations` values; same net behavior |
| :8642 bearer wiring | `apiServer.existingSecret` → `API_SERVER_KEY` env (template guard) | same upstream env contract via its own `secret` + values |
| non-root / s6 | documented deviation, no `runAsNonRoot` (s6 stage2 root window) | hardened variants exist but must be verified against s6 stage2 |
| Surface | ~100-line chart, receipted end-to-end by the phase-9 kind rehearsal | 39KB values, 22KB schema, deployment/statefulset/teams/A2A/bitwarden/telegram controllers, ExternalSecret/HTTPRoute/ingress options |

Rationale: the community chart's two advantages (keep-PVC annotation,
current appVersion) cost us one values/annotate line on OUR chart; its costs
are a new trust+translation surface (mirror entry, values diff, controller
choice) with zero capability phase 16 needs. The phase-9 kind rehearsal
already proved the exact proofs phase 16 re-runs live against our chart
(install, pod-delete PVC survival, provider seed, backup/restore, MCP
same-namespace reachability). Adoption is recorded as a later-phase
candidate — re-evaluate only when Hermes becomes a durable resident (then:
mirror the chart via `k8s/mirror/flux-mirror.yaml` under the `charts/` prefix
and diff its values against this phase's `--set` contract).

## Architecture (the new objects — nothing else changes)

```
namespace chudmax-releases (the mcp release's namespace — SAME-NS so the mcp
chart's default ingress NetworkPolicy admits hermes with zero changes):
  Secret hermes-api-key      (key API_SERVER_KEY — the :8642 bearer; install-created)
  PersistentVolumeClaim hermes   2Gi, default class local-path (rancher.io/local-path, ext4 — SQLite WAL safe)
                                annotated helm.sh/resource-policy: keep
  Deployment hermes             1 replica, Recreate (single-writer), args ["gateway","run"],
                                image ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5 (mirrored, anonymous-pullable),
                                s6 root-then-drop → runtime UID 10000, no runAsNonRoot,
                                automountServiceAccountToken: false
  Service hermes                ClusterIP :8642 — cluster-internal ONLY (no Gateway route this phase)
      │  env: API_SERVER_ENABLED/HOST/PORT/KEY (from the Secret) + provider values
      ▼
  hermes gateway ──(OpenAI /v1, Bearer STRATA_API_KEY)──► Service chudmax-engine-chudmax-engine :8080
  hermes gateway ──(Streamable HTTP /mcp, Bearer token)──► Service chudmax-mcp-chudmax-mcp :8080
                (the phase-14-cutover release, 0.1.1 — untouched; the token
                 comes from Secret chudmax-mcp-auth, key `token`)
```

fullnameOverride `hermes` pins the object names (a NEW release — the phase-14
Service-name trap does not apply; the names are receipted after install).

## Key decisions

1. **Configuration lands in `HERMES_HOME/config.yaml` on the PVC via `hermes
   config set` / `hermes mcp add` execs** — the receipted phase-9 shape. The
   upstream `.env.example` carries per-provider env names but no generic
   custom-provider override; config.yaml is the one durable home (it rides
   the PVC through pod deletes — the kind rehearsal read it back). Env
   (`extraEnv`) stays reserved for `API_SERVER_*` only.
2. **The STRATA key lives in `config.yaml` on the PVC (unavoidable —
   `model.api_key` is a config value), so `install.sh` chmods it 600 and
   `verify.sh` enforces the perms** — the phase-14 install-record discipline.
   The key passes to the pod through a 0600 temp file (`kubectl cp`), never
   as a command-line arg visible in the host's `ps`. The MCP token is read
   from `kubectl get secret chudmax-mcp-auth` and piped the same way.
3. **The MCP registration**: `hermes mcp add chudmax-tickets` (remote URL +
   `Authorization: Bearer` header) → `mcp_servers.chudmax-tickets = {url,
   headers}` in config.yaml. Exact CLI flags verified inside the pod at
   runtime (`hermes mcp add --help`); the RESULTING config shape is
   upstream-receipted. Tools surface as `mcp_chudmax_tickets_<tool>` —
   `verify.sh` asserts the tool call by that name.
4. **64K context floor**: seeded per the upstream-sanctioned overrides —
   `model.ollama_num_ctx 65536` + `auxiliary.compression.context_length
   65536` (hermes' system prompt is ~41K tokens; the floor applies against
   local base_url hosts). The engine's `/health` `max_context` is receipted
   in verify.sh — if the live model's window is below 65536 the run stops
   there with the receipt, and the coordinator decides.
5. **Masking = phase-14 by construction**: the scripts print
   `<RFC1918>`/`<NODE-IP>` for any private address and `Bearer <MASKED>` for
   any token; the three secrets (STRATA key, MCP token, HERMES API key) are
   never printed or written into the repo. No RFC1918 literal may appear in
   any phase-16 file (CI greps).
6. **Fail-fast discipline**: tools → kubeconfig → reachability die in
   seconds (phase-11/14 precedent); exit codes 2 (env/secrets), 3
   (gate/convergence), 4 (receipt failed). CI runs the no-cluster die inside
   `timeout 60`.

## The env contract (install.sh / verify.sh)

| Variable | Default | Meaning |
|---|---|---|
| `SOURCE_NS` | `chudmax-releases` | the install namespace (with the mcp release) |
| `ENGINE_SERVICE` / `ENGINE_PORT` | `chudmax-engine-chudmax-engine` / `8080` | the live engine Service |
| `ENGINE_MODEL` | `Inkling-2-Mini-SQ-10.strata` | confirmed against the engine's `/v1/models` at run time |
| `STRATA_API_KEY` | (required env) | the engine bearer — out-of-band, never printed |
| `MCP_SERVICE_NAME` / `MCP_PORT` | `chudmax-mcp-chudmax-mcp` / `8080` | the live tickets server |
| `MCP_AUTH_SECRET` | `chudmax-mcp-auth` | the token Secret (key `token`) |
| `HERMES_RELEASE` / `HERMES_CHART` / `HERMES_CHART_VERSION` | `hermes` / `oci://ghcr.io/urmanac/hermes-agent` / `0.1.0` | the published MVP chart |
| `HERMES_IMAGE_REPO` / `HERMES_IMAGE_TAG` | `ghcr.io/urmanac/nousresearch/hermes-agent` / `v0.23.5` | the mirrored image (tag has the `v`) |
| `HERMES_API_SECRET` | `hermes-api-key` | the :8642 bearer Secret (key `API_SERVER_KEY`) |
| `HERMES_PORT` | `8642` | the API server port |

## The run order

```bash
./install.sh   # 1. the release + secrets + config seed + MCP registration (rerunnable)
./verify.sh    # 2. the three proofs: real-model completion, MCP tool call, pod-delete PVC survival
```

Then the coordinator returns sanitized receipts; the final PR opens after
live-fire (NOT before — the pause is part of the deliverable).

## Gotchas & learnings (for the implementer and future phases)

- **The image tag carries the `v`** (`v0.23.5`) — the mirrored tags are
  `v0.23.4`/`v0.23.5`; a tag without `v` 404s.
- **`Recreate`, never RollingUpdate**: two gateways on one SQLite data
  directory is upstream-forbidden; the RWO PVC enforces it anyway.
- **Seed BEFORE relying on the gateway**: the phase-9 rehearsal seeds config
  right after container init; for a post-ready seed, restart the gateway
  (`kubectl rollout restart`) so the run picks the config up — and re-wait
  readiness before verifying.
- **No mounted config.yaml**: hermes runs config migrations against it and
  writes timestamped backups beside it — a ConfigMap mount would collide.
  Exec (`hermes config set` / `hermes mcp add`) is the only supported write path.
- **Probe contract**: `GET /health` (no auth) is the probe route;
  `/health/detailed` and `/v1/*` need the bearer. CI render asserts the
  probes stay on `/health`.
- **The k8s/rehearsal fixture is unrelated** (phase-2/3 tickets fixture);
  the hermes rehearsal precedent lives in the `hermes-agent` repo's
  `kind-smoke.sh` — read it for the proof shapes (pod delete, config
  readback, backup/restore) before writing verify.sh.
- **The local-path provider** hands the pod an empty dir; s6 stage2 chowns
  to `HERMES_UID`/`HERMES_GID` (default 10000) at boot — do not fight it
  with `runAsNonRoot` or `capabilities.drop: ALL` (breaks the stage2 window).

## Implementation notes (the as-built deltas, 2026-12-02)

- **Reviewer notes folded in:** (1) secrets pass through `kubectl exec -i`
  stdin (umask 077) — NO `kubectl cp`, no tar dependency, no argv/ps
  exposure; (2) the engine facts recorded (`/v1/models` bearer-gated,
  `/health` unauthenticated, live preset runs 81920 context so the 65536
  floor fits); (3) verify.sh opens with the Gateway boundary receipt
  (Programmed + both routes Accepted/ResolvedRefs) before any new proof.
- **The STRATA key has a second source:** env `STRATA_API_KEY`, or — when
  empty — read silently from Secret `chudmax-engine-metrics-auth`
  (`monitoring`, key `token`), the same engine key the phase-15a metrics
  kit established. One less env var at live-fire.
- **The MCP token never touches the PVC** (an upgrade over the approved
  plan's "token piped via stdin"): the pod env carries it
  (`extraEnv[0].valueFrom.secretKeyRef` → `chudmax-mcp-auth`) and config.yaml
  stores the `${ENV}` ref — the upstream header-template shape (evidenced by
  upstream's own MCP redaction code / header templates). `hermes mcp test`
  gates the resolution; the literal-token fallback is documented in the
  README + the install.sh die message.
- **The seed is ONE python heredoc** through `kubectl exec -i -- python3 -`
  (not a sequence of `hermes config set` argv calls): writes the receipted
  key shapes (phase-9 rehearsal + the upstream MCP docs page), chmods 600
  itself, preserves existing keys (verified against a mock HERMES_HOME with
  a pre-existing `gateway:` section — nothing clobbered). Readback via
  `hermes config get` is the receipt that hermes parses it.
- **The boot race is handled by ordering, not hope:** install without
  `--wait` → pod Running + stage2's config.yaml exists → seed → ONE
  `rollout restart` + `rollout status`. The second boot is the converged one.
- **Gates are tools-first** (kubectl → kubeconfig → healthz → helm), matching
  phase-12..15a's CI-accepted die messages exactly.
- **Local validation receipts (this sandbox):** shellcheck v0.10.0 clean on
  both scripts; both die rc=2 with the accepted message and no cluster; the
  helm render receipt ran against the PUBLISHED 0.1.0 chart (anonymous GHCR
  pull — 12/12 assertions, kubeconform strict 4/4 valid); the seed heredoc
  was extracted byte-identically and EXECUTED against a mock HERMES_HOME
  (all seven assertions + the `${ENV}` ref intact); RFC1918 + bearer hygiene
  greps clean; the edited workflow parses (6 jobs).
- **Residual live-fire risks (receipted by construction, not by the sandbox):**
  the `${ENV}` MCP header resolution (gated by `mcp test`), the config.yaml
  0600 surviving a boot's config migration (verify re-tightens + receipts),
  and whether the gateway genuinely refuses pre-provider (the ordering
  handles both cases).

## Live-fire results (2026-12-02 — PASSED 100%, the four catches folded in)

All three proofs green on the real cluster (`receipts.md` carries the
sanitized record); verify.sh exited 0. Four real-world details the sandbox
could NOT catch — each now in the kit:

1. **The image ships `ruamel.yaml`, NOT PyYAML** (`import yaml` →
   ModuleNotFoundError) **and plain `python3` execs run as ROOT** (the
   `hermes` CLI shim drops privileges, raw python3 does not) — root-written
   config.yaml was unreadable to the supervised UID 10000. The seed now
   execs `/command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 -`
   with `ruamel.yaml` (`preserve_quotes`, load-or-{}, dump).
2. **The active model reads/writes `model.default`** (NOT `model.model`; a
   stale stock default `anthropic/claude-opus-4.6` made the TUI status bar
   and system prompt LIE while the wire talked to Strata) — the seed sets
   `model.default`, pops a stale `model.model`, and verify.sh asserts the
   readback. **And the `/v1/models` id is `inkling-2-mini-sq-10`**
   (lowercase, no `.strata` suffix — that suffix is the Prometheus job
   shape); ENGINE_MODEL's default now matches it.
3. **k3s local-path mounts EMPTY PVCs as mode 0777**, tripping Hermes's
   `unsafe_control_permissions` security gate — the seed tightens
   `HERMES_HOME` to 0700 beside config.yaml's 0600; verify.sh re-tightens
   and receipts (both files) via the `tighten_home` helper.
4. **The mask rules need GNU sed** (BSD/macOS sed lacks `\b`) — a README/CI
   note; the k3s host is GNU.

Also receipted live: the `${ENV}` MCP header RESOLVED on v0.23.5 (`hermes
mcp test` → connected — the fallback never fired); the one-shot MCP proof
ran 29s / 8 messages / 6 tool calls with the verbatim
`origin revision: main@sha1:…` (the cluster's artifact — the T-0024/T-0027
proof point); the pod-delete survival rode PV `pvc-67e605e7-…` (name
receipted in receipts.md); the Gateway boundary stayed intact. The seed
harness was re-run post-fix (stale-model pop, ref intact, 0700/0600,
existing keys preserved) with a real `ruamel.yaml` on PYTHONPATH.
