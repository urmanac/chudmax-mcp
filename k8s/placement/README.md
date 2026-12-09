# k8s/placement — the live placement kits (phases 11–18)

The kits under this directory are the historical runbooks of T-0037's second
half: how each piece first went live on Headframe's single-node k3s cluster —
one directory per phase, each with `install.sh` / `verify.sh` and a sanitized
`receipts.md` where the live run completed. The cluster does **not** read this
tree: the live objects live in
[`k8s/clusters/chudmax/`](../clusters/chudmax/), which holds its own copies
wherever the two overlap. `placement-validate` checks these kits as they are.

| Phase | Kit | Purpose | Live-fire | Prerequisites (beyond kubeconfig) |
|---|---|---|---|---|
| 11 | `phase-11` | a pod reaches the host engine through the engine Service | done — the route was proven live; receipts pasted to the task, no committed `receipts.md` | the engine's bearer key, out of band |
| 12 | `phase-12` | Flux syncs the data repo's `main` for real; the platform inventory | PASSED — [`phase-12/receipts.md`](phase-12/receipts.md) | the read-only deploy key, the Receiver webhook token |
| 13 | `phase-13` | the Gateway holds the stable address; the ticket server exposed through it | PASSED — [`phase-13/receipts.md`](phase-13/receipts.md) | the webhook path Secret |
| 14 | `phase-14` | the cutover: the engine registers `chudmax-tickets` by `url` | PASSED — [`phase-14/receipts.md`](phase-14/receipts.md) | the human's one config edit + one engine restart |
| 15a | `phase-15a` | live kube-prometheus-stack scraping Flux, Traefik and Strata | PASSED 100% — [`phase-15a/receipts.md`](phase-15a/receipts.md) | the engine metrics token (Secret `chudmax-engine-metrics-auth` in `monitoring`) |
| 15b | `phase-15b` | live Flagger canary promotion and rollback on `chudmax-web` | PASSED — [`phase-15b/receipts.md`](phase-15b/receipts.md) | phase 15a's Prometheus; the mirrored web chart |
| 16 | `phase-16` | Hermes beside chudmax, answering from the engine's model | PASSED 100% — [`phase-16/receipts.md`](phase-16/receipts.md) | the engine key and the MCP token, out of band |
| 17 | `phase-17` | opt-in SPIFFE mTLS for the fetcher | PASSED — [`phase-17/receipts.md`](phase-17/receipts.md) | SPIRE installed; the source-watcher workload-API wiring |
| 18 | `phase-18` | Flux image automation live; the release-handover runbook | PASSED — [`phase-18/receipts.md`](phase-18/receipts.md) | the image-automation push deploy key (or PAT) |

Phases 1–10 (the parts, before a cluster existed) are recorded in the repos
that built them: `urmanac/chudmax-mcp` (fetcher, ticket server, chart,
repo-sync, image-automation), `urmanac/chudmax-engine`, `urmanac/chudmax-web`,
`urmanac/hermes-agent`, and the kind-rehearsal workflows in
`.github/workflows/`.

Masking rule for every kit: private (RFC1918) addresses print as `<RFC1918>`
and bearer values as `Bearer <MASKED>`; nothing secret is ever committed.
