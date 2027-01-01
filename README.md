# chudmax-mcp

The deployment repo for Headframe, and the packaging home for its MCP pod.
[`k8s/clusters/chudmax/`](k8s/clusters/chudmax/) is the GitOps bootstrap root of
Headframe's own cluster (Flux Operator). The cluster has run from it since
2026-12-09, so a merge to `main` that touches it is a deploy. Its README covers the
pattern, the layout, how upgrades are meant to arrive (Renovate pull requests for
Flux, the Flux Operator and third-party charts, once Renovate is turned on for this
repository; image-automation review pull requests for our own images, once the
releases read the image-automation values) and the runbook. The umbrella chart
stays for plain-Helm users. The placement kits under
[`k8s/placement/`](k8s/placement/) are the historical runbooks of how each piece
first went live (phases 11–18, indexed in that directory's README); the cluster
does not read them.

The cluster also runs its inference engine as a pod. The `engine` layer
([`k8s/clusters/chudmax/engine/`](k8s/clusters/chudmax/engine/)) holds NVIDIA's
device plugin and the Deployment `strata-engine`: one model on the node's one
graphics card. Its image comes from a fork of Strata and is pinned by digest; it
is not cosign-signed. The cluster README's section
[The engine, and who has the card](k8s/clusters/chudmax/README.md#the-engine-and-who-has-the-card)
says how to start it on a k3s box of your own, what a reboot did here, and what
was not tried.
A [C4 map of the model service](docs/model-service-c4.md) draws the engine and
the chat page seven times, each for its own reader.

The MCP pod is the artifact-fetcher sidecar plus the published canonical ticket
server, and this repo ships the chart that runs both.

Flux (source-controller) fetches, verifies and packs a git repo and serves the
result as an artifact; source-watcher's ArtifactGenerator narrows it to what
the ticket server reads. The fetcher in [`k8s/fetcher/`](k8s/fetcher/) is the
consuming side: it watches one ExternalArtifact, downloads the tarball, checks
the digest, unpacks beside the previous copy, and swaps a symlink so a reader
never sees half a tree.

The workbench's other installable charts moved out at the phase-10 publishing
milestone: the engine and web charts live in `urmanac/chudmax-engine` and
`urmanac/chudmax-web` (the umbrella here resolves their published OCI
references), and the Hermes chart lives in `urmanac/hermes-agent`. Every
published image and chart is cosign-signed keylessly by its repo's CI, and the
third-party dependencies are mirrored by [`k8s/mirror/`](k8s/mirror/). No git code, no restarts, no half-updated reads.

## What this repo delivers

- **The fetcher** — one small Go binary, two modes:
  - `fetch --url URL --digest sha256:... --root DIR` — one-shot: download,
    verify, unpack, swap.
  - `watch --namespace NS --name NAME --root DIR` — read the one ExternalArtifact
    the pod's Role allows (`get`, `watch`) at startup, then watch it; re-reads
    every minute as a fallback and reconnects when the stream drops. An
    artifact that does not exist yet (a fresh install) is waited for, not fatal.
    An opt-in SPIFFE mTLS mode (`--mtls`, phase 17, live-fired) presents the pod's
    X.509-SVID to Flux's source-watcher; see [`k8s/fetcher/README.md`](k8s/fetcher/README.md).
- **The published ticket server** — [`k8s/tickets-mcp/`](k8s/tickets-mcp/):
  the canonical tickets-mcp itself, published byte-exact from the source-of-truth
  repo (where the real data stays private): the seven read-only tools over stdio
  and HTTP, the fixed per-call contract — every call rereads `current` and its
  `artifact.json` — and the optional bearer auth. The `tickets.md` / docs /
  decisions files beside it are **invented, test-only fixtures** for the server's
  own selftest; no real ticket data ever enters this repo.
- **The volume contract** — see [`k8s/fetcher/README.md`](k8s/fetcher/README.md):
  content-addressed revision dirs, a `current` symlink swapped atomically, and
  an `artifact.json` beside every tree (url, revision, digest, produced,
  unpacked, origin_revision, source).

## The chart's default install

`helm install` runs TWO containers: the fetcher sidecar and the published
server (`--http 8080 --host 0.0.0.0 --data-root /data`), with a Service and an
ingress NetworkPolicy for the server's port. The published server is the real
interface, not an example; the chart README
([`k8s/chart/chudmax-mcp/README.md`](k8s/chart/chudmax-mcp/README.md)) covers
the defaults, the bring-your-own override, and the optional bearer auth.

## Install

```
go install github.com/urmanac/chudmax-mcp/k8s/fetcher@latest
fetcher fetch --url <artifact-url> --digest <sha256:...> --root /data
```

The chart:

```
helm install chudmax-mcp k8s/chart/chudmax-mcp
```

Two things a fresh install does not have yet:

- **The ExternalArtifact.** The chart only needs its name
  (`externalArtifact.name`) — source-watcher's ArtifactGenerator creates it;
  the manifests live in `k8s/repo-sync/`. Until it exists, the fetcher
  container WAITS (logging and retrying every resync period — it does not
  crash-loop) and self-heals once the artifact appears.
- **The published images.** The chart's default tags
  `ghcr.io/urmanac/chudmax/fetcher:0.3.1` and
  `ghcr.io/urmanac/chudmax/tickets-mcp:0.3.1` are published by this repo's CI on
  `v<semver>` tags (multi-arch manifest lists, cosign-signed keylessly,
  anonymous GHCR pulls). Build them yourself meanwhile:

  ```
  podman build --platform linux/amd64,linux/arm64 \
    --manifest ghcr.io/urmanac/chudmax/fetcher:0.3.1 \
    -f k8s/image/Dockerfile k8s
  podman build --platform linux/amd64,linux/arm64 \
    --manifest ghcr.io/urmanac/chudmax/tickets-mcp:0.3.1 \
    -f k8s/tickets-mcp/Dockerfile k8s/tickets-mcp
  ```

## Status

- The fetcher is complete and tested (tarball fixtures over HTTP, fake-client
  watch tests; no cluster needed), including the phase-4b fixes: the shared
  tunables actually parse (a regression test locks the order), the fresh-install
  wait replaces the startup crash, and artifact.json records the origin revision
  the generator annotates.
- The published server is the canonical implementation, byte-exact, tested by
  its own selftest: 32 checks over both transports against the synthetic fixture
  tree, including the per-call proof (a symlink swap is visible on the next call
  without a restart, pruning the starting revision changes nothing, and docs
  reread per call), the relative-launch shape, and the bearer option
  (fail-closed 401s, per-request token rotation).
- CI (`.github/workflows/`); the validation workflows run on pushes to `main`
  and on pull requests, several of them only when their paths change:
  - `fetcher-test`: vet, tests, arm64 build check for the fetcher.
  - `image-chart`: chart lint/template in the value variants, kubeconform on the
    rendered templates, two-architecture image builds for both images (no push),
    and the `tickets-test` job (the server's selftest plus the fixture-hygiene
    check).
  - `repo-sync-validate`: Flux-schema validation of the repo-sync manifests.
  - `monitoring-validate`: both monitoring profiles build, schema checks, PromQL
    checks, the engine scrape smoke.
  - `clusters-validate`: the bootstrap root builds (kustomize and Flux, per
    layer), the FluxInstance builds against the Flux Operator's own manifests,
    schemas, the adoption contract, substitution and hygiene checks, and the
    Renovate config.
  - `placement-validate`, `image-automation`, `rehearsal-sync`, `canary-kind`,
    `umbrella-kind`, `mirror-sync`: the placement kits, the image-automation
    rehearsal, the kind rehearsals and the registry mirror.
  - `image-update-pr` opens the image-automation review pull request; `publish`
    releases images and the chart on a `v<semver>` tag.
- Both images are manifest lists for amd64 and arm64 with emulation-free builds
  (the fetcher cross-compiles; the ticket server has no RUN at all).

## License

Apache License 2.0; see [LICENSE](LICENSE) and [NOTICE](NOTICE). Copyright 2026 The
Urmanac Authors.

[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists the third-party material this
repository contains and its published artifacts redistribute: the monitoring manifests adapted
from the Flux monitoring example, the Go modules linked into the fetcher image (which carries
their license files under `/usr/share/licenses/fetcher`; both images carry this project's
`LICENSE` and `NOTICE` under `/usr/share/licenses/chudmax-mcp`), the base images, and the
upstream charts and images that `k8s/mirror/` copies unmodified, which stay under their
own licenses.
