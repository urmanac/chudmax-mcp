# Requirements: Deploy Hermes Agent Beside Chudmax on the Live k3s Cluster

T-0037 phase 16 ("Hermes beside it"): a new placement kit `k8s/placement/phase-16/`
in `urmanac/chudmax-mcp` that installs the Hermes agent (upstream
`nousresearch/hermes-agent` image, already mirrored at
`ghcr.io/urmanac/nousresearch/hermes-agent`) onto the live k3s scratch cluster,
in namespace `chudmax-releases`, with persistent `HERMES_HOME` storage on the
k3s default StorageClass (`local-path`), wired to:

- the live Strata GPU engine (real model id `inkling-2-mini-sq-10` — the
  `/v1/models` id; the `.strata` suffix is the Prometheus-side job shape
  only) at
  `http://chudmax-engine-chudmax-engine.chudmax-releases:8080/v1`
  (OpenAI-compatible, `Authorization: Bearer <STRATA_API_KEY>`), and
- the live bearer-authenticated tickets MCP server at
  `http://chudmax-mcp-chudmax-mcp.chudmax-releases:8080/mcp`
  (token from Secret `chudmax-mcp-auth`, key `token`).

The kit must PROVE two things on the live cluster: (1) Hermes answers from
chudmax's real model, and (2) a pod delete loses no `HERMES_HOME` state —
the PVC carries the config, MCP registration, and marker across a new pod.

## User Stories

**US-1 — Install (coordinator).** As the coordinator running the kit on the
k3s host, I run `./install.sh` once (rerunnable) and get: the Hermes release
installed from the published chart with the mirrored image, a bearer-keyed
API server on :8642 (Cluster-internal Service only), a PVC on `local-path`,
the provider config seeded against the engine, and the tickets MCP server
registered. All secret values flow out-of-band and nothing secret prints.

**US-2 — Proof (coordinator).** As the coordinator, I run `./verify.sh` and
get the three receipts: a chat completion that demonstrably comes from the
engine's real model (not a canned mock turn), an MCP tool call executed
through Hermes against the tickets server, and a pod-delete survival proof
(marker + config readback intact on the same PVC/PV in the new pod).

**US-3 — Hygiene.** As the repo owner, I get CI validation (a `phase-16` job
in `placement-validate.yml`) that proves the plumbing on every push/PR:
scripts parse + shellcheck, no-cluster fail-fast, the exact helm render
receipt + kubeconform, and the RFC1918/Bearer hygiene greps. No RFC1918 IP
or credential value may ever land in the repo.

**US-4 — Zero blast radius.** As the operator of the live box, phase 16
touches ONLY new objects. The Gateway `flux-system/chudmax-gateway`, its
routes (`flux-webhook-receiver`, `chudmax-tickets`), the engine release, the
mcp release, and the host Strata process are untouched. Hermes' API server
stays cluster-internal (no Gateway route in this phase).

## Acceptance Criteria

- [ ] `k8s/placement/phase-16/README.md` documents the run order, the object
  graph, the env contract, the chart-decision receipt, masking rules, and
  honest framing (what the scripts prove vs. what the human receipts).
- [ ] `install.sh` (rerunnable, fail-fast, masked output):
  - requires the STRATA key out-of-band — env `STRATA_API_KEY` or, when the
    env is empty, sourced silently from Secret `chudmax-engine-metrics-auth`
    (`monitoring`, key `token` — the same engine key, the phase-15a pattern);
    never printed, never in argv;
  - installs/upgrades release `hermes` from `oci://ghcr.io/urmanac/hermes-agent:0.1.0`
    into `chudmax-releases` with image `ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5`,
    `apiServer.existingSecret` bearer key, `storage.size 2Gi`, default (local-path) class;
  - ensures Secret `hermes-api-key` (key `API_SERVER_KEY`) exists — generates
    a key when absent (created via stdin `--from-file=/dev/stdin`, a 0600 copy
    saved, printed masked);
  - seeds the provider config via ONE python heredoc through `kubectl exec -i`
    stdin (no argv secrets, umask 077 + chmod 600 in the seed itself): provider
    `custom`, the engine's model id, the engine `/v1` base URL, the STRATA key
    into `model.api_key`, the 64K context-floor overrides;
  - registers the tickets MCP server by seeding `mcp_servers.chudmax-tickets`
    with the `${ENV}` header ref — the pod env carries the token via
    `extraEnv[0].valueFrom.secretKeyRef` → Secret `chudmax-mcp-auth` — so the
    MCP token NEVER lands on the PVC; `hermes mcp list` + `hermes mcp test`
    gate the registration (the literal-token fallback is documented on a 401);
  - confirms the engine's bearer-gated `/v1/models` lists the configured id
    (through stdin, not argv) and receipts the engine `/health` context;
  - `chmod 600`s `config.yaml` on the PVC (it holds the STRATA key);
  - annotates the PVC `helm.sh/resource-policy: keep` (uninstall protection);
  - converges with ONE `rollout restart` + `rollout status` and receipts the
    live object names (Deployment, Service, PVC, StorageClass = `local-path`).
- [ ] `verify.sh` (rerunnable, fail-fast, masked output) proves all three,
  plus the boundary receipt (the reviewer note):
  - **boundary undisturbed:** Gateway `flux-system/chudmax-gateway`
    Programmed=True and BOTH existing HTTPRoutes (`flux-webhook-receiver`,
    `chudmax-tickets`) Accepted/ResolvedRefs=True;
  - **real-model completion:** bearer POST to the Hermes Service
    `:8642/v1/chat/completions` (in-pod curl; the key from the pod's own env
    — never argv) returns 200 with a non-empty completion; the provider
    receipt (`hermes config get model.base_url`) shows the engine Service,
    and the engine's `/health` (unauthenticated) context is receipted;
  - **MCP tool call:** a non-interactive one-shot `hermes chat -q "…"
    --run-budget --max-turns` turn whose transcript shows the registered MCP
    tool executing (`mcp_chudmax_tickets_*` naming) against the tickets
    server, returning real ticket-server data;
  - **pod-delete survival:** record the PV/PVC identity, delete the pod,
    wait the new pod ready, read back the marker + provider config + MCP
    registration on the SAME PV — all intact (config.yaml re-tightened to
    600 if a boot migration reset it, receipted not failed).
- [ ] CI: a `phase-16` job in `placement-validate.yml` runs bash -n +
  shellcheck on both scripts, the no-cluster fail-fast die (inside a
  timeout), the helm render receipt (exact `--set` contract, image string
  asserted, kubeconform strict), and the RFC1918 + bearer hygiene greps over
  `k8s/placement/phase-16/`.
- [ ] Nothing outside `k8s/placement/phase-16/` and
  `.github/workflows/placement-validate.yml` changes in `chudmax-mcp`.
- [ ] `k8s/placement/phase-16/receipts.md` carries the sanitized live-fire
  receipts (2026-12-02: all three proofs green, boundary intact, the four
  catches recorded).
- [ ] The final PR is NOT opened by this task: the coordinator first runs
  live-fire on the cluster and returns sanitized receipts; the PR opens after.

## Out of Scope

- No Gateway/HTTPRoute/TLS exposure of Hermes' :8642 (phase 15 owns TLS; a
  future phase may route Hermes).
- No changes to the `hermes-agent` chart repo (the published 0.1.0 chart is
  consumed as-is via `--set`).
- No dashboard/webapp enablement (:9119/:9120 stay off).
- No adoption of the community `jyje/hermes-agent-helm` chart (evaluated and
  declined for phase 16 — see design.md; recorded for a later phase).
- Node-loss survival, MetalLB/BGP, mTLS — later phases, unchanged facts.

## Open Questions

1. **The `${ENV}` header ref on live v0.23.5:** the seeded MCP header is
   `Bearer ${CHUDMAX_TICKETS_TOKEN}` (the upstream header-template shape —
   upstream's MCP redaction code is built around exactly this shape), but
   the connect-time resolution is confirmed only by code evidence, not by a
   live receipt. install.sh's `hermes mcp test` gates it; if it 401s, the
   documented fallback re-seeds the literal token (chmod 600). Live-fire
   settles it.
2. **PVC uninstall protection:** implemented as the `keep` annotation
   (default). If the coordinator prefers the scratch-cluster disposable
   posture instead, drop the annotate line — one-line change.

Resolved during implementation (recorded for the next reader): the one-shot
proof command is `hermes chat -q "…"` (non-TTY under `kubectl exec` answers
and exits; `--run-budget`/`--max-turns` bound it — receipted from the
upstream `_parser.py`); the engine model id is confirmed mechanically by
install.sh against the engine's bearer-gated `/v1/models` (the reviewer
note: `/health` is the unauthenticated route; the live preset runs 81920
context, so the 65536 floor fits).
