# k8s/placement/phase-16 — Hermes beside it (the agent joins the box)

Phase 16: the Hermes Agent (upstream `nousresearch/hermes-agent`)
installs beside the chudmax stack on the live scratch k3s cluster — release
`hermes` in `chudmax-releases`, `HERMES_HOME` persistent on the default
StorageClass (`local-path`), the OpenAI-compatible API server (:8642)
cluster-internal behind a bearer Secret, the provider pointed at the LIVE
Strata engine Service, and the live bearer-authenticated tickets MCP server
registered. The kit PROVED, on the real cluster (live-fire 2026-12-02,
sanitized receipts in `receipts.md`): **Hermes answers from chudmax's real
model**, **an MCP tool call actually executes through the agent**, and **a
pod delete loses no HERMES_HOME state on the PVC** — with the Gateway
boundary undisturbed. The design notes live outside this repo; this README and
`receipts.md` are the public record.

**The chart decision (receipted 2026-12-02): STAY on
`oci://ghcr.io/urmanac/hermes-agent:0.1.0`** — the phase-9 MVP chart,
end-to-end receipted by the phase-9 kind rehearsal (`kind-smoke.sh`:
install, pod-delete PVC survival, provider seed, backup/restore, MCP
same-namespace reachability — the exact proofs phase 16 re-runs live). The
community chart `jyje/hermes-agent-helm` 1.29.2 (appVersion v0.23.5) FIXED
its old blockers (MIT + LICENSE now ship) but is still declined for this
phase: its PVC template carries **no `helm.sh/resource-policy: keep` by
default** (only via `persistence.annotations` values — the same net behavior
we get with one `kubectl annotate` on our own PVC), and its surface is 39KB
of values across deployment/statefulset/teams/A2A/bitwarden/telegram
controllers — a new trust + translation surface for zero capability phase 16
needs. Adoption is recorded as a later-phase candidate (mirror the chart via
`k8s/mirror/flux-mirror.yaml` under the `charts/` prefix and diff its values
against this phase's `--set` contract — only when Hermes becomes a durable
resident rather than a scratch-cluster proof).

## The run order

```bash
# 1. the release + secrets + seed + registration (rerunnable)
STRATA_API_KEY=... ./install.sh        # or: sourced from Secret
                                       # chudmax-engine-metrics-auth (monitoring)

# 2. the three live-fire proofs (rerunnable)
./verify.sh
```

The operating mode is the phase-11..15a precedent: the coordinator runs this
kit on the k3s host, receipts are pasted back sanitized. The scripts' output
is masked by construction (the phase-13/14/15a idiom): RFC1918 addresses
print as `<RFC1918>` and any `Bearer <value>` prints as `Bearer <MASKED>`;
the STRATA key and the generated API-server key never print and never appear
in argv — they travel through `kubectl exec -i` stdin (no `kubectl cp`, no
tar dependency, no `ps` exposure — the reviewer note).

## The object graph (all objects NEW — nothing else changes)

```
namespace chudmax-releases (with the mcp release — SAME-NS so the mcp chart's
default ingress NetworkPolicy admits hermes unchanged):
  Secret hermes-api-key         (key API_SERVER_KEY — the :8642 bearer; generated,
                                a 0600 copy saved to ~/chudmax-phase16-hermes-api-key.txt)
  PersistentVolumeClaim hermes  2Gi, default class local-path (ext4 — SQLite WAL safe),
                                annotated helm.sh/resource-policy: keep
  Deployment hermes             Recreate (single-writer), image
                                ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5
                                (flux-mirrored; tag carries the `v`), s6
                                root-then-drop → runtime UID 10000, no k8s API token
  Service hermes                ClusterIP :8642 — cluster-internal ONLY (no Gateway route)
      │  env: API_SERVER_* (from the Secret) + CHUDMAX_TICKETS_TOKEN
      │        (valueFrom → Secret chudmax-mcp-auth, key token)
      ▼
  hermes gateway ──(OpenAI /v1, Bearer STRATA)──► Service chudmax-engine-chudmax-engine :8080
  hermes gateway ──(Streamable HTTP /mcp)───────► Service chudmax-mcp-chudmax-mcp :8080/mcp
```

The engine is the live Strata GPU model (`/v1/models` advertises the id
`inkling-2-mini-sq-10` — lowercase, NO `.strata` suffix; that suffix is the
Prometheus-side job shape only; `/v1` requires `Authorization: Bearer
<STRATA_API_KEY>`). `/health` is unauthenticated and reports the engine's
`max_context`; install.sh seeds `model.context_length` from it unless
`ENGINE_CONTEXT` is set. The tickets MCP token comes from
Secret `chudmax-mcp-auth` (key `token`) — DISTINCT from the STRATA key (the
phase-14/15a boundary).

## The two secrets and where they live (the phase's hygiene design)

- **The MCP token never lands on the PVC**: the pod carries it as env
  `CHUDMAX_TICKETS_TOKEN` (`extraEnv[0].valueFrom.secretKeyRef` → Secret
  `chudmax-mcp-auth`) and config.yaml stores ONLY the `${ENV}` ref —
  `Authorization: Bearer ${CHUDMAX_TICKETS_TOKEN}` (the upstream
  header-template shape; upstream's own MCP redaction code is built around
  exactly this shape). **LIVE-RECEIPTED: the ref resolved on v0.23.5**
  (`hermes mcp test chudmax-tickets` → connected); the literal-token
  fallback remains documented for future upgrades.
- **The STRATA key rides config.yaml on the PVC** (`model.api_key` is a
  config value; there is no verified env-ref path for it) — the phase-14
  install-record discipline applies: `chmod 600` after the seed (install.sh
  does it; verify.sh re-tightens if a boot's config migration reset it).
  The key reaches the pod through `kubectl exec -i` stdin (never argv).

The seed itself is ONE python heredoc through `kubectl exec -i --
/command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 -` — the image
ships `ruamel.yaml`, NOT PyYAML, and plain `python3` execs run as root
(root-written config.yaml is unreadable to the supervised UID 10000; the
s6-setuidgid + venv-python shape keeps the file hermes-owned). It writes the
receipted key shapes (phase-9 rehearsal + the upstream MCP docs + the
live-fire catches):

```yaml
model:
  provider: custom
  default: inkling-2-mini-sq-10          # the ACTIVE model reads/writes model.default
  base_url: http://chudmax-engine-chudmax-engine.chudmax-releases:8080/v1
  api_key: <the STRATA key — 0600 file>
  context_length: <ENGINE_CONTEXT, default the engine's /health max_context>
mcp_servers:
  chudmax-tickets:
    url: http://chudmax-mcp-chudmax-mcp.chudmax-releases:8080/mcp
    headers:
      Authorization: "Bearer ${CHUDMAX_TICKETS_TOKEN}"
```

and tightens permissions in the same write: `HERMES_HOME` → 0700 (k3s
local-path mounts EMPTY PVCs as 0777, which trips Hermes's
`unsafe_control_permissions` security gate) and `config.yaml` → 0600. A
stale `model.model` key (the pre-fix seed's spelling) is popped and
receipted, and so are the fixed 65536 `model.ollama_num_ctx` and
`auxiliary.compression.context_length` that earlier versions of this kit
seeded (they capped Hermes below the engine's real window).

## The boot race (why install.sh seeds before readiness)

A gateway without a provider config can refuse to boot (the phase-9
rehearsal's finding). install.sh therefore: installs WITHOUT `--wait`, waits
only for pod Running + the stage2-seeded `config.yaml` to exist, reads the
context window (`ENGINE_CONTEXT`, else the engine's unauthenticated
`/health`), seeds IMMEDIATELY (retry-bounded), confirms the engine's `/v1/models` lists the
configured id (bearer-gated — through stdin), gates on `hermes mcp test`,
annotates the PVC, then does ONE `rollout restart` + `rollout status` for
the deterministic converged boot. Reruns are the same flow (idempotent).

## The env contract

| Variable | Default | Meaning |
|---|---|---|
| `SOURCE_NS` | `chudmax-releases` | the install namespace (with the mcp release) |
| `ENGINE_SERVICE` / `ENGINE_PORT` | `chudmax-engine-chudmax-engine` / `8080` | the live engine Service |
| `ENGINE_MODEL` | `inkling-2-mini-sq-10` | confirmed against the engine's bearer-gated `/v1/models` (the id there has NO `.strata` suffix) |
| `ENGINE_CONTEXT` | (empty → engine `/health` `max_context`) | `model.context_length`, in tokens; install.sh dies if neither is a number and warns if it exceeds `max_context` |
| `STRATA_API_KEY` | (env, or Secret `chudmax-engine-metrics-auth` in `monitoring`) | the engine bearer — never printed, never in argv |
| `MCP_SERVICE_NAME` / `MCP_PORT` | `chudmax-mcp-chudmax-mcp` / `8080` | the live tickets server |
| `MCP_AUTH_SECRET` | `chudmax-mcp-auth` | the token Secret (key `token`) |
| `HERMES_RELEASE` | `hermes` | the release + all object names (fullnameOverride) |
| `HERMES_CHART` / `HERMES_CHART_VERSION` | `oci://ghcr.io/urmanac/hermes-agent` / `0.1.0` | the published MVP chart |
| `HERMES_IMAGE_REPO` / `HERMES_IMAGE_TAG` | `ghcr.io/urmanac/nousresearch/hermes-agent` / `v0.23.5` | the mirrored image (the `v` matters) |
| `HERMES_API_SECRET` | `hermes-api-key` | the :8642 bearer Secret (key `API_SERVER_KEY`) |
| `HERMES_PORT` | `8642` | the API server port |
| `GATEWAY` / `ROUTE_TICKETS` / `ROUTE_WEBHOOK` | `chudmax-gateway` / `chudmax-tickets` / `flux-webhook-receiver` | the boundary receipt's objects (verify.sh) |
| `WAIT_TIMEOUT` | `600` | the convergence wait budget (s) |

Exit codes (both scripts): 2 = tools/env, 3 = gate/convergence, 4 = a
receipt failed. Both fail fast with no cluster (tools → kubeconfig →
reachability, seconds, no hang).

## The three proofs (verify.sh's receipts)

1. **Real model** — `hermes config get model.base_url` == the engine's `/v1`
   Service URL; `model.context_length` is a token count (checked against
   the engine's `/health` `max_context`); a bearer
   `/v1/chat/completions` through the hermes SERVICE (in-pod curl, the key
   from the pod's own env — never argv) returns choices + non-empty content.
2. **MCP tool call** — a one-shot `hermes chat -q "Use the repo_facts tool
   from the chudmax-tickets MCP server …" --run-budget 240 --max-turns 8`
   (non-TTY under exec → answers and exits); the output must carry an
   `origin revision: <ref>@sha1:<40 hex>` line, which only the tool
   (`mcp__chudmax_tickets__repo_facts`) returns. Hermes echoes the prompt
   first, so the prompt names neither the tool's full name nor a sha — an
   earlier gate grepped for the tool name and matched its own prompt.
   The 2026-12-02 run printed `origin revision: main@sha1:…` (the cluster's
   artifact), but that gate did not prove it.
3. **Pod-delete PVC survival** — the PV identity, a 0600 marker, the provider
   config and the MCP registration read back IDENTICAL from the replacement
   pod; the PVC's volumeName unchanged; config.yaml re-tightened to 600.

Plus the boundary receipt: Gateway `chudmax-gateway` Programmed=True and
BOTH existing HTTPRoutes (`flux-webhook-receiver`, `chudmax-tickets`)
Accepted/ResolvedRefs=True — phase 16 disturbed nothing.

## Rotating the MCP token

After rotating Secret `chudmax-mcp-auth`, restart the Hermes pod
(`kubectl -n chudmax-releases rollout restart deployment hermes`). The pod
reads `CHUDMAX_TICKETS_TOKEN` from env only at start, and Hermes v1.0.0 also
parks an MCP server after a 401/403 until its credentials change. Then rerun
`hermes mcp test chudmax-tickets`.

## The gotchas (each one receipted — three by the 2026-12-02 live-fire)

- **The image tag carries the `v`** — `v0.23.5`; a bare `0.23.5` 404s.
- **The image ships `ruamel.yaml`, NOT PyYAML** — a seed script doing
  `import yaml` dies with ModuleNotFoundError; and a plain `python3` exec
  runs as ROOT, leaving root-owned files the supervised UID 10000 cannot
  read. The seed execs `/command/s6-setuidgid hermes
  /opt/hermes/.venv/bin/python3 -` (the `hermes` CLI shim drops privileges
  on its own — only raw python3 needed the fix).
- **The active model key is `model.default`** (NOT `model.model`) — the
  stock default is `anthropic/claude-opus-4.6`; left alone, the TUI status
  bar and the system prompt claim claude-opus-4.6 while the wire talks to
  Strata `inkling-2-mini-sq-10`. The seed sets `model.default` and pops a
  stale `model.model`; verify.sh asserts the readback (`tail -n 1` strips
  the pnpm notice that can ride `hermes config get` output).
- **k3s local-path mounts EMPTY PVCs as mode 0777** — Hermes's security
  gate (`unsafe_control_permissions: /opt/data has mode 0777, writable by
  another user`) trips on it; the seed tightens `/opt/data` to 0700 beside
  config.yaml's 0600 (verify.sh re-tightens + receipts if a boot resets it).
  stage2 sets config.yaml to 0640 on every boot, so expect that receipt
  after each restart; install.sh and verify.sh re-tighten to 0600 and do not
  fail on it.
- **The mask rules need GNU sed** — BSD/macOS sed lacks `\b` word
  boundaries and would mangle the rules; fine on the GNU-sed k3s host.
- **`Recreate`, never RollingUpdate** — two gateways on one SQLite data
  directory is upstream-forbidden; the RWO PVC enforces it anyway.
- **No mounted config.yaml** — hermes runs config migrations against it and
  writes timestamped backups beside it; exec-based seeding is the only path.
- **No `runAsNonRoot` / `capabilities.drop: ALL`** — s6 stage2 runs as root
  (chown, remap, first-boot seed) and drops to UID 10000; forcing non-root
  breaks the stage2 window (the chart's documented deviation).
- **The single-writer MCP note** — stdio servers park a second Hermes
  context on a held resource; chudmax-tickets is HTTP (Streamable) — no
  local resource is held, the gateway + one-shot CLI coexist.
- **The CI render receipt is the contract** — placement-validate.yml's
  phase-16 job templates the published chart with the EXACT `--set` list of
  install.sh (image, existingSecret, extraEnv valueFrom, fullnameOverride)
  and asserts the render — the values contract cannot drift silently.

## Honest framing

PROVEN LIVE (2026-12-02, `receipts.md`): the release/image actually aboard,
the provider pointed at the live engine with a real completion returned, an
MCP tool call executing through the agent (the verbatim cluster-artifact
receipt), the boundary undisturbed, and the pod-delete survival of the whole
HERMES_HOME on the same PV — with the `${ENV}` MCP header resolving on
v0.23.5 and the local-path 0777 catch handled. **NOT proven (unchanged
facts):** long-run memory/cron behavior (a durable-resident phase), TLS on
:443 (phase 15's surface, unchanged), node-loss survival (phase 20+, the
MetalLB/BGP trade), and the STRATA key's wire shape beyond the end-to-end
proof (the completion covers it). The PR opens with these receipts; the
coordinator re-runs the kit only if the cluster drifts.
