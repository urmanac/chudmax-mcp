# Implementation Tasks: Deploy Hermes Agent Beside Chudmax on the Live k3s Cluster

All work lands in `urmanac/chudmax-mcp` (the code repo, implementation phase):
`k8s/placement/phase-16/` + one CI job. Nothing else in the repo changes.

- [x] Create `k8s/placement/phase-16/install.sh`:
  - [ ] fail-fast preamble (kubectl + kubeconfig + helm checks, seconds, no hang; exit 2 on env/secrets)
  - [ ] require `STRATA_API_KEY` env (masked, out-of-band); preflight the engine (`chudmax-engine-chudmax-engine:8080`) and tickets (`chudmax-mcp-chudmax-mcp:8080`) Services in `chudmax-releases`
  - [ ] ensure Secret `hermes-api-key` (key `API_SERVER_KEY`) — generate + save 0600 when absent, print masked
  - [ ] install/upgrade release `hermes` from `oci://ghcr.io/urmanac/hermes-agent:0.1.0` (`--set` image repo/tag v0.23.5, `apiServer.existingSecret=hermes-api-key`, `fullnameOverride=hermes`, `storage.size=2Gi`, default class) and wait readiness
  - [ ] annotate PVC `helm.sh/resource-policy: keep`
  - [ ] seed provider config via exec (`model.provider custom`, `model.model` confirmed against engine `/v1/models`, `model.base_url http://chudmax-engine-chudmax-engine.chudmax-releases:8080/v1`, `model.api_key` from a 0600 pod-temp file, `model.ollama_num_ctx 65536`, `auxiliary.compression.context_length 65536`); chmod 600 config.yaml; restart gateway + re-wait
  - [ ] register MCP: read `chudmax-mcp-auth` token via kubectl (never printed) and `hermes mcp add chudmax-tickets` (URL + bearer header; flags verified with `--help` at runtime)
  - [ ] receipt the live objects (Deployment/Service/PVC names, StorageClass `local-path`) with masking
- [x] Create `k8s/placement/phase-16/verify.sh`:
  - [ ] same fail-fast preamble + masking discipline (exit 4 on a failed receipt)
  - [ ] receipt 1 — real-model completion: bearer POST `hermes:8642/v1/chat/completions` → 200 + non-empty completion; receipt `hermes config get model.base_url`; receipt engine `/health` (model id + max_context)
  - [ ] receipt 2 — MCP tool call: non-interactive hermes invocation executing `mcp_chudmax_tickets_*` against the tickets server, asserting real returned data in the transcript (CLI shape discovered via `hermes --help` inside the pod)
  - [ ] receipt 3 — pod-delete survival: record PV/PVC identity + write a marker + read config, `kubectl delete pod`, wait the new pod, read back marker + provider config + MCP registration on the SAME PV (also assert config.yaml 600)
- [x] Create `k8s/placement/phase-16/README.md`: run order, object graph, env contract, chart-decision receipt (stay on urmanac 0.1.0; community chart declined — see the spec), masking rules, honest framing (scripts prove X; the human/coordinator receipts Y), gotchas
- [x] Add the `phase-16` job to `.github/workflows/placement-validate.yml`:
  - [ ] `bash -n` + shellcheck both scripts
  - [ ] no-cluster fail-fast die test (inside `timeout 60`; grep accepts every tool die)
  - [ ] helm render receipt: `helm template` `oci://ghcr.io/urmanac/hermes-agent --version 0.1.0` with the EXACT install `--set` contract; assert image `ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5`, `API_SERVER_KEY` secretKeyRef → `hermes-api-key`, args `["gateway","run"]`, `/health` probes, PVC without a pinned storageClassName; kubeconform strict
  - [ ] RFC1918 hygiene grep + bearer-value hygiene grep over `k8s/placement/phase-16/`
- [x] Validate locally: shellcheck v0.10.0 clean; both scripts die rc=2 with the
  CI-accepted message and no cluster; the helm render receipt ran against the
  PUBLISHED 0.1.0 chart (12/12 assertions, kubeconform strict 4/4); the seed
  heredoc executed against a mock HERMES_HOME (`${ENV}` ref intact, existing
  keys preserved); RFC1918 + bearer hygiene greps clean; workflow parses (6 jobs)
- [x] Add `k8s/placement/phase-16/receipts.md` — the sanitized live-fire receipts (2026-12-02: all three proofs green, boundary intact), then shellcheck/hygiene/mergeability re-verified, branch pushed, PR proposed
- [x] Push the implementation branch and STOP — do NOT open the final PR; hand the kit to the coordinator for live-fire, await sanitized receipts (real-model completion, MCP tool call, pod-delete survival), then the PR opens
- [x] Apply the four live-fire fixes (all four caught on the real cluster, 2026-12-02): (1) the seed runs via `/command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 -` with `ruamel.yaml` (the image ships NO PyYAML — plain `python3` also left config.yaml root-owned); (2) the active model reads/writes `model.default` (NOT `model.model`; stock default is anthropic/claude-opus-4.6) and ENGINE_MODEL defaults to `inkling-2-mini-sq-10` (the /v1/models id — `.strata` is the Prometheus-side suffix only); (3) `chmod 700 /opt/data` beside the config 600 (k3s local-path mounts empty PVCs 0777 → Hermes's unsafe_control_permissions gate); (4) README/CI note: the mask rules need GNU sed (BSD sed lacks `\b`)
- [x] Add `k8s/placement/phase-16/receipts.md` — the sanitized live-fire receipts (2026-12-02: all three proofs green, boundary intact), then shellcheck/hygiene/mergeability re-verified, branch pushed, PR proposed
