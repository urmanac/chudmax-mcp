# k8s/placement/phase-16 — the live-fire receipts (2026-12-02 UTC, PASSED 100%)

The coordinator ran this kit on the chudmax k3s host and returned these
sanitized receipts (zero RFC1918 addresses, zero token values — paste-safe by
construction; the mask rules held). `verify.sh` exited 0: all three proofs
green, boundary intact.

- **Release:** `helm upgrade --install hermes oci://ghcr.io/urmanac/hermes-agent:0.1.0`
  (image `ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5`, namespace
  `chudmax-releases`, default StorageClass `local-path`, PVC annotated
  `helm.sh/resource-policy=keep`).
- **Auth & MCP wiring:**
  - `STRATA_API_KEY` sourced from Secret `monitoring/chudmax-engine-metrics-auth`
    (value never printed).
  - Secret `chudmax-releases/hermes-api-key` generated (0600 backup, value never printed).
  - `CHUDMAX_TICKETS_TOKEN` wired via `extraEnv` valueFrom Secret
    `chudmax-releases/chudmax-mcp-auth` (key `token`); config.yaml holds only
    `${CHUDMAX_TICKETS_TOKEN}`; `hermes mcp test chudmax-tickets` → connected
    (**the ${ENV} header resolved on live v0.23.5** — the fallback never fired).
  - `/opt/data` tightened to 0700 (the k3s local-path 0777 catch); `/opt/data/config.yaml` tightened to 0600.
- **Engine verification:**
  - `/v1/models` lists `inkling-2-mini-sq-10` (confirmed; max_model_len 81920).
  - `/health` reports `max_context: 81920` (the 65536 floor fits).
  - `model.default` set to `inkling-2-mini-sq-10` (verified via
    `hermes config get model.default`).
- **Proof 1 — real-model completion** (bearer POST
  `http://hermes.chudmax-releases:8642/v1/chat/completions`):
  HTTP 200, model `inkling-2-mini-sq-10`, non-empty live completion (`ready`).
- **Proof 2 — live MCP tool call** (one-shot `hermes chat -q` asking for
  `mcp_chudmax_tickets_repo_facts`): executed in 29s (8 messages, 6 tool
  calls); Hermes reported verbatim:
  `origin revision: main@sha1:6912d4431001a4522a76e9a210bf7b97359519bc`
  and noted pod mode (artifact tarball, not live git) — the T-0024/T-0027
  proof point (the tickets facts come from the CLUSTER's artifact).
- **Proof 3 — pod-delete PVC survival:** marker written (`20261202T033847Z`)
  on PV `pvc-67e605e7-9b72-478b-b8e0-8f26a49fa1f5`; deleted pod
  `hermes-6d6949fbbd-sscf4` → replacement pod `hermes-6d6949fbbd-nzbh2`
  Ready; marker, provider config (`model.base_url`), and MCP registration
  (`chudmax-tickets`) all survived intact on the SAME PV
  (`pvc-67e605e7-9b72-478b-b8e0-8f26a49fa1f5`); config.yaml re-tightened to 600.
- **Gateway boundary undisturbed:**
  - Gateway `flux-system/chudmax-gateway`: Programmed=True.
  - HTTPRoute `flux-system/flux-webhook-receiver`: Accepted=True ResolvedRefs=True.
  - HTTPRoute `chudmax-releases/chudmax-tickets`: Accepted=True ResolvedRefs=True.

The four live-fire catches (folded into the kit, see the README gotchas):
the image ships `ruamel.yaml` not PyYAML and plain-`python3` execs write
root-owned files (the seed now runs
`/command/s6-setuidgid hermes /opt/hermes/.venv/bin/python3 -`); the active
model reads/writes `model.default` (NOT `model.model`) and the `/v1/models`
id is `inkling-2-mini-sq-10`; k3s local-path mounts empty PVCs 0777 (HERMES_HOME
tightened to 0700 beside config.yaml's 0600); the mask rules need GNU sed
(BSD sed lacks `\b` — fine on the GNU-sed k3s host).
