# Requirements: Deploy Hermes Agent Beside Chudmax on the Live k3s Cluster

T-0037 phase 16 ("Hermes beside it"): a new placement kit `k8s/placement/phase-16/`
in `urmanac/chudmax-mcp` that installs the Hermes agent (upstream
`nousresearch/hermes-agent` image, already mirrored at
`ghcr.io/urmanac/nousresearch/hermes-agent`) onto the live k3s scratch cluster,
in namespace `chudmax-releases`, with persistent `HERMES_HOME` storage on the
k3s default StorageClass (`local-path`), wired to:

- the live Strata GPU engine (real model `Inkling-2-Mini-SQ-10.strata`) at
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
  - requires `STRATA_API_KEY` (env, out-of-band — never committed, never printed);
  - installs/upgrades release `hermes` from `oci://ghcr.io/urmanac/hermes-agent:0.1.0`
    into `chudmax-releases` with image `ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5`,
    `apiServer.existingSecret` bearer key, `storage.size 2Gi`, default (local-path) class;
  - ensures Secret `hermes-api-key` (key `API_SERVER_KEY`) exists — generates
    a key when absent (saved to a 0600 file, printed masked);
  - seeds the provider config via `kubectl exec` (provider `custom`, the
    engine's model id, the engine `/v1` base URL, the STRATA key into
    `model.api_key`, the 64K context-floor overrides);
  - registers the tickets MCP server via `hermes mcp add` (URL + bearer
    header from Secret `chudmax-mcp-auth`);
  - `chmod 600`s `config.yaml` on the PVC (it holds the STRATA key);
  - annotates the PVC `helm.sh/resource-policy: keep` (uninstall protection);
  - waits readiness and receipts the live object names (Deployment, Service,
    PVC, StorageClass = `local-path`).
- [ ] `verify.sh` (rerunnable, fail-fast, masked output) proves all three:
  - **real-model completion:** bearer POST to the Hermes Service
    `:8642/v1/chat/completions` returns 200 with a completion; the provider
    receipt (`hermes config get model.base_url`) shows the engine Service,
    and the engine's `/health` (model id + max_context) is receipted;
  - **MCP tool call:** a non-interactive Hermes invocation whose transcript
    shows the registered MCP tool executing (`mcp_chudmax_tickets_*` naming)
    against the tickets server, returning real ticket-server data;
  - **pod-delete survival:** record the PV/PVC identity, delete the pod,
    wait the new pod ready, read back the marker + provider config + MCP
    registration on the SAME PV — all intact.
- [ ] CI: a `phase-16` job in `placement-validate.yml` runs bash -n +
  shellcheck on both scripts, the no-cluster fail-fast die (inside a
  timeout), the helm render receipt (exact `--set` contract, image string
  asserted, kubeconform strict), and the RFC1918 + bearer hygiene greps over
  `k8s/placement/phase-16/`.
- [ ] Nothing outside `k8s/placement/phase-16/` and
  `.github/workflows/placement-validate.yml` changes in `chudmax-mcp`.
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

1. **Engine model id string:** the request names `Inkling-2-Mini-SQ-10.strata`;
   the verify run receipts the engine's `/v1/models` list first and the
   install seeds the config with the confirmed id. Confirm at live-fire.
2. **The one-shot MCP-proof command:** the receipts confirm `hermes mcp add`
   and the `mcp_<server>_<tool>` naming, but the exact non-interactive
   one-shot invocation (CLI subcommand/flags) is verified inside the pod at
   implementation time (`hermes --help`). Acceptable, or is there a preferred
   proof path?
3. **PVC uninstall protection:** default plan annotates the PVC
   `helm.sh/resource-policy: keep` so a future `helm uninstall` cannot eat the
   home. Confirm (scratch-cluster disposable posture may prefer no annotation).
4. **HERMES_API_KEY origin:** default generates a random key at install
   (saved 0600, masked in output). If the coordinator wants a specific
   pre-existing key, it rides an env var at install time. Confirm default.
