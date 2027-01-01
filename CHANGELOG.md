# Changelog

All notable changes to `urmanac/chudmax-mcp` are documented in this file.
See [docs/RELEASING.md](docs/RELEASING.md) for the release, prerelease-to-Latest
promotion, and minor-release blog policy.

## [Unreleased]

### Fixed
- **Hermes's morning brief no longer loses its upgrade check to an advisory it cannot read** (`tools/hermes/daily_brief.py`).
  On 2026-12-30 upstream's first advisory with a range in date-style versions (`>= 2026.8.13, <= 2026.9.24`) ended the check
  with a `TypeError`. A range is now in, out or unreadable, and an unreadable one is never counted as "not covered": the
  brief says "not urgent" only when every advisory was judged, and names the ones that were not. Each source the check
  asks fails by itself and is told as not checked; the check reads every page of advisories; a mirror that did not answer
  no longer counts as a mirror without the release, which starts a workflow.
- **The scripts of Hermes's two webhook routes no longer fail on an event of an unexpected shape**
  (`tools/hermes/upstream_event.py`, `version_event.py`). A list where an object is expected, or a number where text is,
  ended them with an error; now such an event is not news. And a value in the brief's state file that is not a version
  no longer makes `upstream_event.py` drop every later release as "older than what is known".

### Added
- **The inference engine runs as a pod (`k8s/clusters/chudmax/engine/`).** A Flux layer of its own, `engine`, holds NVIDIA's
  device plugin and the Deployment `strata-engine`: one model on the node's one graphics card, on the node's port 8080,
  from an image pinned by tag and digest. The pod count is the switch between this pod and an engine started on the host,
  so Git holds no `replicas` field and CI checks that; a guard waits until the card is free. The cluster README says how
  to start it on a k3s box of your own (the host's NVIDIA runtime, the model files, the volume and the Secrets made by
  hand), how to watch it, what a reboot did on 2027-01-01, and its limits (`k8s/clusters/chudmax/README.md`, "The engine,
  and who has the card").
- **A C4 map of the model service** (`docs/model-service-c4.md`): the engine pod and the chat page drawn seven times, each
  for its own reader: context, containers, the inside of the engine pod, where each piece is written, deployment, a boot
  step by step, and the switch of the card. The pictures are drawn from one model in `docs/c4/model-service.html`.
- **Hermes installs his scripts from `main` himself** (`tools/hermes/follow_main.py`, his job `follow-main`, 07:45 New
  York, no model called). It installs from a commit only when `hermes-scripts-test` passed on it, never overwrites or
  puts back a script that was changed or removed on the volume, and says each thing once. Nobody copies a script after
  a merge any more; a prompt is still saved by hand (`tools/hermes/README.md`, "The job: `follow_main.py`").
- **Hermes's tool for his own repository** (`tools/hermes/brain.py`, for the private `urmanac/chudmax-brain`). It commits
  copies of the files a list of his allows, with an explanation and with the model and the harness named, and pushes
  them with his own key. It never copies the places where keys, tokens, the routes' secrets and the conversation
  history are kept, stops a commit when a file holds a secret, checks again everything a push would send, forces
  nothing, and holds the first import until the human has read it. The morning brief names what he wrote and has
  not committed or pushed. His instructions for it are a skill (`tools/hermes/skills/chudmax-brain/SKILL.md`).
- **The brief names a prompt on `main` that is not the one saved in Hermes** (`prompts/NAME.txt` against his job or
  route called `NAME`). Nothing installs a prompt, and one was a commit behind on 2026-12-30 with nothing to say so.
- **Tests for `upstream_event.py`**, which had none, and recurrence tests for the job and for the routes' scripts
  (`tools/hermes/README.md`, "Tests"). A script without a test now fails the suite.
- **Where Hermes's files come from, written down** (`tools/hermes/README.md`, "Two kinds of files on Hermes's volume").
  The scripts and prompts follow `main` of this repository, and Hermes fetches them himself, so a merge that touches
  `tools/hermes` is a deploy to him. What Hermes writes himself gets a private repository of his own. The page says
  which parts of this are built.
- **The brief names scripts on Hermes's volume that are not the copies on `main`**, where their tests run. The
  volume was one commit behind when this was written.
- **The `hermes-scripts-test` workflow** runs the tests in `tools/hermes`; no workflow did. The tests of the upgrade check
  are in two files by kind: one day's data replayed, and promises tried against answers of every wrong shape
  (`tools/hermes/README.md`, "Tests").

### Changed
- **The chat page runs `strata-page` 0.3.1** (chart and image; it was 0.3.0), so its Monitor shows cached tokens, prefill speed
  and writing speed. The page's pod restarts once; nothing else in the cluster changes.

## [v0.3.1] - 2026-12-29

### Added
- **A second Hermes for tests (`k8s/clusters/chudmax/apps-test/`):** in a Flux layer and a namespace of its own, so it can fail
  without holding up anything else. No Telegram, webhook, Webapp or route. Its engine key comes from a Secret, and a NetworkPolicy limits what it can reach.

### Changed
- **The `strata-page` image is made from Strata `v0.2.46-wolf.1`** (Terminal 0.1.98; it was `v0.2.44-mbp.rtx.1`, Terminal 0.1.96).
  A page in front of another engine now shows cached tokens, prefill speed and writing speed in its Monitor
  ([kingdonb/Strata#280](https://github.com/kingdonb/Strata/pull/280)). The package is from the fork's Wolf train, whose
  feed is signed with a key of its own (`e7090ff6b0d3a5a0`); the checksum in the Dockerfile is the one in that signed feed.
- **`chudmax-mcp` chart 0.3.1 and `strata-page` chart 0.3.1:** the default image tags are `0.3.1`. The templates, and the
  `fetcher`, `tickets-mcp` and `mecris-house` images, are the same as in 0.3.0.

## [v0.3.0] - 2026-12-26

### Added
- **The `strata-page` chart (`k8s/chart/strata-page`):** the Strata web chat as a front-end without a GPU, in
  front of an engine that runs elsewhere. People sign in with a key (`auth.mode: key`); the chart does not render
  without a reference to it. Runs as uid 65532 with a read-only root, takes its tool servers from a Secret and its
  skills from the values, and can render an HTTPRoute and an ingress NetworkPolicy.
- **The `strata-page` and `mecris-house` images (amd64):** the first is made from the signed Linux package of a Strata
  fork release, pinned by checksum, and stops when a key is missing. The second is Mecris's five read-only readings
  over MCP, from one Mecris commit with a checksum per file. It has no sign-in, so it holds only harmless readings.
- **License: Apache License 2.0.** `LICENSE`, a `NOTICE`, and `THIRD_PARTY_NOTICES.md`
  (the third-party material the repository contains and its published artifacts
  redistribute, with the MIT notice texts). The charts carry
  `artifacthub.io/license` and `org.opencontainers.image.licenses` annotations and the
  `chudmax-mcp` chart package ships the `LICENSE`; both images carry the
  `org.opencontainers.image.licenses=Apache-2.0` label and ship the project's `LICENSE`
  and `NOTICE` under `/usr/share/licenses/chudmax-mcp`; the fetcher image now ships the
  license and notice files of the Go packages linked into its binary (including the ones
  nested below a module's root) under `/usr/share/licenses/fetcher`, with a note on where
  to get the source of the MPL-2.0 modules. The monitoring manifests adapted from the Flux
  monitoring example name their upstream file. Earlier releases were published without a license.
- **GitOps bootstrap root (`k8s/clusters/chudmax/`):** this repo is now also Headframe's
  deployment repo (the cluster moved onto the root through the cutover runbook). A Flux
  Operator `0.64.1` HelmRelease (installed once by Helm, then managed by Flux from its
  own `OCIRepository`), a `FluxInstance` (Flux `2.10.1`, all seven
  controllers including source-watcher with its SPIFFE workload-API patch), and one
  HelmRelease per component that adopts the hand-installed releases in place with no
  version change. Layered `crds → infrastructure → configs → apps`, with `prune: false`
  during adoption and a permanent prune-disabled annotation on stateful and foundational
  objects. The directory's README is the cutover runbook.
- **Renovate (`renovate.json`):** the `flux` manager over `k8s/clusters` and
  `k8s/monitoring/controllers`, a regex manager for the FluxInstance's Flux version, and
  `flux` and `spire` update groups, and the `github-actions` manager for the SHA pins in
  `clusters-validate`. Dependabot has no Flux support, so it cannot bump a chart
  referenced from a Flux `OCIRepository` or `HelmRepository`. The config is validated in
  CI; Renovate itself is not yet turned on for this repository.
- **`k8s/monitoring/configs/servicemonitor-flux-operator.yaml`:** scrapes the Flux
  Operator, in place of the chart's own ServiceMonitor, which fails to install on a
  cluster without the Prometheus Operator CRDs.
- **`clusters-validate` workflow:** kustomize and Flux builds of every layer, the
  FluxInstance built against the Flux Operator's own manifests, schema validation, the
  adoption contract, substitution and hygiene checks.
- **flux-retro layer (`k8s/clusters/chudmax/flux-retro/`):** an eighth Flux Kustomization,
  beside the others (it depends on no layer and none depends on it). It installs
  [flux-retro](https://github.com/kingdonb/flux-retro) from its `OCIRepository`, served at
  `http://flux-retro.chudmax` by an `HTTPRoute` the chart renders, in LAN mode (no
  sign-in); the Gateway now admits the `flux-retro` namespace. It also brings a Podinfo
  fixture in the `podinfo` namespace, applied from the branch `flux-retro/podinfo` through
  its own `GitRepository` and push key, by a Kustomization that runs as a service account
  limited to that namespace: the workloads flux-retro can write to. The fixture is Podinfo
  twice, a plain Deployment and a HelmRelease of the Podinfo chart (`podinfo-chart`, for
  flux-retro 0.1.0, which automates image tags in HelmRelease values). The service account
  is a fence for plain manifests only; the README says where it stops. `clusters-validate`
  knows the eighth layer, its release and its namespaces.

### Changed
- **`chudmax-mcp` chart 0.3.0:** the default `fetcher` and `tickets-mcp` image tags are both `0.3.0`
  (`tickets-mcp` was still `0.1.1`). The templates are the same as in 0.2.0.
- **flux-retro can commit to `main`** (0.1.0-rc.8). It pushes with the `GitRepository`
  `flux-system/chudmax-mcp-push`, and may read that one Secret in `flux-system` by name
  (`gitSecrets`) and no other there. `main` no longer requires pull requests. The dashboard
  has no sign-in, so this reaches as far as the home network does; the README says so.
- **The cluster runs from `k8s/clusters/chudmax/`** since 2026-12-09. The cutover adopted
  every hand-installed release in place: one new Helm revision each, no pod restarts, no
  version changes. The seven-day soak is running; the old `flux-system/chudmax-mcp`
  GitRepository goes after it.
- **Hermes runs chart 0.2.0 and image v1.0.0** (from v0.23.6). The chart's managed config
  now pins the model, endpoint and context window from Git, and the PVC carries
  `helm.sh/resource-policy: keep` from the chart, so the post-render patch is gone. The
  first boot migrates the volume one way (config schema 56 -> 57, state.db 34 -> 35). The
  temporary Renovate hold on the chart is removed.

### Fixed
- **Cutover runbook, from the real run:** step 0's `flux export` commands used a flag
  and a subcommand that do not exist and left empty snapshots; step 1's two
  `kubectl diff` commands needed `--force-conflicts` and `-n <namespace>`; the expected
  hook and webhook noise is now listed.
- **Correction to v0.2.0:** the hermes-agent `0.1.0` chart's PVC does **not** carry
  `helm.sh/resource-policy: keep`, as the v0.2.0 entry below claimed. The cluster now adds
  it through a HelmRelease post-render patch; hermes-agent chart `0.2.0` ships it.
- **Hermes install seeds the real context window (`k8s/placement/phase-16/`):**
  `model.context_length` comes from `ENGINE_CONTEXT` or the engine's `/health`
  `max_context`, instead of a fixed `65536`.
- **phase-16 `verify.sh` MCP proof:** it now requires the `origin revision: <ref>@sha1:<40 hex>`
  line that only `mcp__chudmax_tickets__repo_facts` returns. The old check grepped for the
  tool name, which Hermes echoes from the prompt, so it always passed.

### Added
- `k8s/clusters/chudmax/apps/hermes/README.md`: Hermes operating notes and an
  "Upgrading to Hermes v1.0.0" runbook (backup, the one-way migration, rollback by restore).
- phase-16 README: restart Hermes after rotating the tickets token; `config.yaml` is
  `0640` after the image's boot hook runs.

### Changed
- The README describes chudmax-mcp as the deployment repo and lists the CI workflows as
  they are.
- `rehearsal-sync` skips changes under `k8s/clusters/**`.
- The image-update pull request body diffs the whole `k8s/image-automation/values/`
  directory instead of a single file.

## [v0.2.0] - 2026-12-02

### Added
- **Opt-in Flux v2.10 RFC-0014 SPIFFE mTLS (`k8s/fetcher`, `k8s/chart/chudmax-mcp` 0.2.0, `k8s/placement/phase-17/`):**
  - Added `github.com/spiffe/go-spiffe/v2` Workload API support (`--mtls`, `--spiffe-socket`, `--spiffe-server-id`) with automatic in-memory `http:// -> https://` rewrite and Go handshake matrix unit tests (`mtls_test.go`).
  - Added opt-in `fetcher.tls.*` values to `chudmax-mcp` chart (`enabled: false` by default).
  - Live-fired on k3s with SPIRE (`spire-crds 0.6.1` / `spire 0.30.3`): authorized `fetcher:0.2.0` synced over TLS 1.3 SPIFFE mTLS; unauthorized SVID-less pod with identical NetworkPolicy labels was refused at the TLS 1.3 handshake (`tlsv13 alert certificate required`).
- **Live Prometheus monitoring stack (`k8s/placement/phase-15a/`, `k8s/monitoring/`):**
  - Live-fired `kube-prometheus-stack` `69.8.2` (Alertmanager/Grafana/node-exporter off) scraping Flux (`7/7`), Traefik (`:9100`), `kube-state-metrics` (`gotk_resource_info`), and bearer-authenticated Strata GPU metrics (`vllm:*`, `strata:*`).
  - Fixed Prometheus Operator `namespaceSelector: { any: true }` across cross-namespace monitors, `serviceDiscoveryRole: EndpointSlice`, and `*SelectorNilUsesHelmValues: false`.
- **Live Flagger canary promotion & rollback (`k8s/placement/phase-15b/`, `k8s/monitoring/configs/metrictemplates.yaml`):**
  - Live-fired Flagger `1.45.0` + loadtester `0.39.0` + `chudmax-web:0.1.0` on Traefik Gateway API (`@kubernetesgateway` labels, `clamp_min` idle-window NaN guard, additive `chudmax-web-canary-ingress` NetworkPolicy): proved both promotion (`Succeeded`) and broken-MCP rollback (`Failed`).
- **Hermes Agent beside chudmax (`k8s/placement/phase-16/`):**
  - Live-fired `oci://ghcr.io/urmanac/hermes-agent:0.1.0` (`v0.23.5`) with persistent `local-path` PVC (`helm.sh/resource-policy: keep`), wired to live Strata GPU (`inkling-2-mini-sq-10`) and bearer-authenticated `chudmax-tickets` MCP via `${CHUDMAX_TICKETS_TOKEN}` env ref; proved live completion, MCP tool call, and pod-delete PVC survival.
- **Live Flux image automation & handover (`k8s/image-automation/`, `k8s/placement/phase-18/`):**
  - Finalized dedicated push `GitRepository` (`chudmax-mcp-push`), `values-image-policy.yaml` setter markers, `review/image-updates` push branch (never `main`), and handover runbook.
- **Release policy (`docs/RELEASING.md`) & `CHANGELOG.md`.**

## [v0.1.1] - 2026-11-29

### Fixed
- **HTTP/1.1 keep-alive `401 -> 501` proxy desync (`k8s/tickets-mcp/ticket_mcp.py`):** close HTTP/1.1 connections cleanly on `401 Unauthorized` (`Connection: close` + `self.close_connection = True`) so unread request bodies cannot poison Traefik's keep-alive pool; added persistent-connection regression test.
- **Placement kits:** added Phase 13 Gateway exposure (`k8s/placement/phase-13/`) and Phase 14 Strata HTTP MCP cutover (`k8s/placement/phase-14/`).

## [v0.1.0] - 2026-11-28

### Added
- Initial public release of `chudmax-mcp` Helm chart, `fetcher` Go sidecar, `tickets-mcp` HTTP MCP server, Flux `ExternalArtifact` repo-sync manifests, and Phase 11–12 live k3s placement kits.
