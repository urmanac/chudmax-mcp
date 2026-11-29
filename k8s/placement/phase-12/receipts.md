# The phase-12 live-fire receipts (sanitized — paste-safe)

Every claim here is `verified-here` (the coordinator's live-fire run on the
named k3s, 2026-11-28/29). The bundle is strictly sanitized: **zero RFC1918
addresses/CIDRs, zero WAN addresses, zero token values, zero unredacted
webhook-path hashes** — the kit's mask rules held end-to-end (the one
RFC1918 literal in the raw run output — the service-CIDR pin — is masked
below as `<service-cidr>`). Full-fidelity output lives in the private deployment
record.

## The human milestones (complete; names only)

- **Namespace:** `chudmax-releases`.
- **Secrets created out-of-band** (the kit's preflight passed against them):
  - `chudmax-repo-auth` (Opaque; keys `identity`, `identity.pub`,
    `known_hosts` — the pinned `gitlab.com` RSA/ED25519/ECDSA host keys; the
    read-only deploy key `flux-chudmax-readonly` registered on the private
    source repo).
  - `webhook-token` (Opaque; key `token`).
  - `chudmax-mcp-auth` (Opaque; key `token`) — **`server.auth.enabled=true`
    from day one** (the auth rule held).
- **Router + GitLab:** the WAN port-forward to host :80 (the exported port is
  the router's — the address masked); the GitLab webhook configured with the
  Receiver path `/hook/<redacted-sha256>` + the webhook token. GitLab's
  "Test → Push events" returned **`Hook executed successfully: HTTP 200`**.

## The platform inventory (the phase's two questions, answered live)

- **Cluster:** single-node k3s `v1.37.2+k3s1` (containerd `2.3.7-k3s1`,
  Ubuntu 26.04.1 LTS, Linux `7.0.0-44-generic` amd64;
  `--disable=traefik --disable=servicelb`; the Gateway API **v1 CRDs
  pre-installed** via `helm-install-gateway-api-crd` — no CRD install was
  needed).
- **Flux v2.10.1** in `flux-system`, **all 7 controllers 1/1 Ready** — the
  phase's first question:
  | Controller | Version |
  |---|---|
  | helm-controller | v1.7.2 |
  | image-automation-controller | v1.3.1 |
  | image-reflector-controller | v1.3.1 |
  | kustomize-controller | v1.10.2 |
  | notification-controller | v1.10.1 |
  | source-controller | v1.10.2 |
  | **source-watcher** | **v2.3.1** (the ArtifactGenerator route confirmed) |
- **NetworkPolicies** — the phase's second question. Shipped in
  `flux-system`: `allow-egress` (podSelector: {}), `allow-scraping`
  (podSelector: {}, :8080), `allow-webhooks` (`app=notification-controller`,
  :9292) — **plus the kit's additive `chudmax-artifact-ingress`** (admits
  `chudmax-releases` / `app.kubernetes.io/name=chudmax-mcp` to
  source-watcher :9090). The webhook leg needed **no new policy** (as
  designed — the shipped `allow-webhooks` admits it).
- **The honest enforcement finding (re-confirmed live):** under k3s default
  flannel/kube-router, a scratch default-deny-**egress** NetworkPolicy did
  NOT block pod→host-:8080 egress (HTTP 200). The design never relied on it:
  `server.auth.enabled=true` from day one is the outer boundary (verified
  fail-closed below); mTLS is phase 17.

## The Traefik install receipt (the webhook leg)

- Chart: `oci://ghcr.io/urmanac/charts/traefik` **43.0.0** (the mirror; image
  digest `sha256:13bbca39…`), image `ghcr.io/urmanac/library/traefik:3.8.0`
  — **`image.tag: '3.8.0'` required** (the mirror's tag has no `v`; the
  chart's `v3.8.0` appVersion default would miss it).
- Values as reviewed, exactly: `hostNetwork: true` (top-level),
  `deployment.dnsPolicy: ClusterFirstWithHostNet`,
  `updateStrategy.type: Recreate` (top-level),
  `service.spec.type: ClusterIP`, `providers.kubernetesGateway.enabled:
  true`, `gateway.enabled: false`, `ports.traefik.port: 9000` +
  `ports.traefik.hostIP: 127.0.0.1` (**host :8080 untouched for the engine**),
  `ports.web.port: 80`, `ports.websecure.port: 443`,
  `metrics.prometheus.addServicesLabels: true` + `addRoutersLabels: true`,
  `podSecurityContext.runAsUser: 0` / `runAsNonRoot: false`,
  `capabilities: drop [ALL] + add [NET_BIND_SERVICE]`.
- Receipts: **GatewayClass `traefik` Accepted=True**; the engine's :8080
  stayed **HTTP 200 untouched** through the install.
- Gateway `chudmax-gateway` (flux-system, :80) **Programmed=True**;
  HTTPRoute → **Service `webhook-receiver:80`** (→ notification-controller
  :9292), path `/hook/<redacted-sha256>`.
- The webhook surface, fail-closed verified:
  - `POST /hook/<redacted>` **without** the token → **HTTP 400** (rejected by
    notification-controller);
  - `POST /hook/<redacted>` **with** `X-Gitlab-Event: Push Hook` + the valid
    `X-Gitlab-Token` → **HTTP 200**;
  - `GET /` → **HTTP 404** (no unintended paths exposed on :80).

## The sync receipts (the phase's proof)

**0. The initial sync + the authenticated server.** The release installed
from `oci://ghcr.io/urmanac/chudmax-mcp` version 0.1.0 (image digest
`sha256:8a579bb0…`) with `server.auth.enabled=true`,
`server.auth.secretName=chudmax-mcp-auth`, and the install's one addition:
`networkPolicy.egress.apiServer.cidrs={<service-cidr>}` (an explicit pin of the
service CIDR for the apiserver-egress rule — the chart's `mode: auto`
fallback would have discovered it; the pin is the recorded choice).
- The pod went **2/2 Running** (fetcher 0.1.0 + tickets-mcp 0.1.0) in **23s**.
- **Unauthenticated `POST /mcp` → HTTP 401** (fail-closed verified).
- Authenticated `repo_facts` → 200, initial revision
  `main@sha1:c3ea8d14…`; authenticated `list_tickets` → 200, **40 live
  tickets** (T-0001..T-0040).

**1. The interval leg — a merge → `list_tickets` in 49 seconds.** Merge
commit `8626d098…` on main at `2026-11-29T04:35:47Z` (updated T-0037
proposed → in-progress). Flux fetched main, the ArtifactGenerator rebuilt
`ExternalArtifact/chudmax-tickets` (`latest@sha256:4da79a56…`), and
chudmax-mcp unpacked/swapped `/data/current` at `04:36:36Z` — **49s
end-to-end, 0 restarts on both containers**. Live `list_tickets` flipped
T-0037 proposed → in-progress (counts: in-progress 2→3, proposed 6→5).

**2. The feature-branch no-op — harmless, as designed.** A non-main push
fired the Push Hook → notification-controller received at
`04:52:38.118Z` and annotated `GitRepository/chudmax-source` at
`04:52:38.124Z` (**6ms**). The GitRepository reconciled main immediately and
confirmed the revision stayed `main@sha1:8626d098…` and the ExternalArtifact
stayed `latest@sha256:4da79a56…` — **zero swap**.

**3. The webhook leg — a merge → live MCP in 10 seconds.** Merge commit
`6912d443…` on main at `04:56:50Z`. The GitLab Push Hook delivered via
router NAT → Traefik :80 → `webhook-receiver` → notification-controller
annotated the GitRepository at `04:56:51.946Z` (**+1.9s from the merge**).
source-controller updated the GitRepository at `04:57:00.287Z` (+10.3s);
source-watcher rebuilt the ExternalArtifact (`latest@sha256:faa31b90…`) at
`04:57:00.329Z` (+10.3s, 42ms after the clone); the fetcher unpacked and
atomically swapped `/data/current` at `04:57:00Z` — **10 seconds end-to-end
from the GitLab merge to live authenticated MCP**, **0 pod restarts**
(fetcher 0, server 0).

## Deviations and notes (recorded, none blocking)

- The installed HTTPRoute carried the name `flux-webhook-receiver` (the
  kit's template renders `chudmax-webhook-receiver`) and used an **Exact**
  path match (the template ships `PathPrefix`) — a per-install naming/match
  choice, cosmetically different, functionally equivalent for the hash path.
  The kit's template stays as reviewed; the receipt records the install as
  run.
- The install added the service-CIDR pin (above) — recorded as the actual
  values.
- The fleet GitRepository `chudmax-mcp` (public, idle until phase 15) rides
  `sync-install.sh`; its standalone receipt lands with the phase-15 wiring
  (it was not separately exercised in this run — the phase's proof does not
  depend on it).
