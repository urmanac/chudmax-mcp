# Implementation Tasks: Hermes v0.2.0 Chart and v1.0.0 App Release Readiness

## Chart 0.2.0 publish (`urmanac/hermes-agent`, branch `feat/config-values`)

- [ ] Run `kind-smoke.sh` plain against the branch tree (app v1.0.0) and record the digest the node resolved
- [ ] Run `kind-smoke.sh` with `FROM_IMAGE=nousresearch/hermes-agent:v0.23.5` (the in-place upgrade leg: schema-54 seed → 0.2.0 → migration 54→57 checked) and record receipts
- [ ] Fix anything the two kind runs surface (managed overlay, webapp legs, PVC keep, ownership checks)
- [ ] Retitle the CHANGELOG `Unreleased` section to `[v0.2.0] - <date>` and add the compare link
- [ ] Merge `feat/config-values` → `main` (green CI), cut tag `v0.2.0`, confirm publish.yml ships the chart to `ghcr.io/urmanac/hermes-agent:0.2.0` (cosign-signed)
- [ ] Create the GitHub Release for v0.2.0 as a prerelease (RELEASING.md §3; promote after the cluster runs it)

## Cluster Flux cutover (`urmanac/chudmax-mcp`, `k8s/clusters/chudmax/`)

- [ ] Re-check the declared `config.model.default` (`qwen4-35b-a3b-compact`) against the live engine's bearer-gated `/v1/models` before anything ships; correct the overlay if the id is stale (Open Question 1)
- [ ] Run the cutover runbook (`k8s/clusters/chudmax/README.md`) on the k3s host — FluxInstance adopts every hand-installed release with no version change (hermes stays chart 0.1.0 / v0.23.5)
- [ ] Confirm the adoption receipts: all four HelmReleases Ready, PVC `hermes` untouched, `helm.sh/resource-policy: keep` patch still applied, boundary objects (Gateway, routes, NetworkPolicies, SPIFFE IDs) intact
- [ ] Update the README status paragraph from "target state, not live yet" to the completed-cutover wording (the runbook's own instruction)

## Hermes v1.0.0 upgrade (one PR, after both above)

- [ ] Take the pre-upgrade backup (`hermes backup` → off-pod 0600 copy → delete in-pod) per the runbook
- [ ] Land the one PR: `ocirepository.yaml` ref.tag → 0.2.0, `helmrelease.yaml` image tag → v1.0.0, drop the `postRenderers` block (chart 0.2.0 ships the PVC keep annotation)
- [ ] Verify the first boot: pod log shows `[config-migrate] Migrating config schema 54 -> 57`
- [ ] Post-upgrade proofs: `phase-16/verify.sh` with `ENGINE_MODEL=<config.model.default>` passes; `hermes mcp test chudmax-tickets` exits 0; pod log shows Telegram polling connected
- [ ] Record sanitized receipts; promote the v0.2.0 GitHub Release to Latest

## Flux-world loose ends (`urmanac/chudmax-mcp`)

- [ ] Wire the image-automation values (`k8s/image-automation/values/`) into the component HelmReleases so merging a `review/image-updates` PR deploys (RELEASING.md §5 caveat 2)
- [ ] Make the engine key declarative: `api_key: ${ENGINE_API_KEY}` in the hermes `config:` overlay + `extraEnv` secretKeyRef to an engine-key Secret; then the PVC holds no secret and Git + Secrets rebuild Hermes on a fresh PVC
- [ ] Turn Renovate on for the repository (config already validated in CI); confirm its groups leave the image-automation values and the hermes `ref.tag` alone
- [ ] Housekeeping: delete stale branches (`feat/hermes-helmrelease`, `feat/t0039-fetcher-sidecar`, `rehome/t0039-fetcher-sidecar`; decide `chore/canary-kind-opt-in`) — Open Question 2
- [ ] Housekeeping: fix the phase-18 README's stale "LIVE-FIRE STATUS: PENDING" header (receipts say 100% PASS)

## chudmax-mcp v0.3.0 minor release

- [ ] Fold the `[Unreleased]` CHANGELOG entries into `[v0.3.0] - <date>` when the above receipts land (Open Question 4: cut after the v1.0.0 upgrade so the blog covers it)
- [ ] Cut tag `v0.3.0` from green main (publish.yml; GitHub Release prerelease → promote after the cluster runs it)
- [ ] Prepare the verified factual release brief (receipts, live-fire stories, digests) and have Chudmax write the minor-release blog post via the `chudmax-tickets` MCP `read_doc` door (RELEASING.md §4)
