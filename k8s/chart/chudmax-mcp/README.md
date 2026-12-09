# chudmax-mcp — the pod's chart

One chart, one pod, two containers: the **fetcher sidecar** (keeps
`/data/current` on the newest verified Flux artifact — see the volume contract
in [`k8s/fetcher/README.md`](../../fetcher/README.md)) and the **MCP server
container**, which by default is this repo's **published canonical ticket server**
([`k8s/tickets-mcp/`](../../tickets-mcp/) — the source-of-truth server's own file,
byte-exact, on the fixed per-call contract).

## The default install

```
helm install <release> k8s/chart/chudmax-mcp
```

The default values run the server in pod mode: `--http 8080 --host 0.0.0.0
--data-root /data`. Every server call rereads `/data/current` and its
`artifact.json`, so a fetcher swap is visible on the next call without a
restart. Before the ExternalArtifact exists (the `k8s/repo-sync/` work
creates it), the fetcher WAITS — logging and retrying every resync period, no
crash-loop — and self-heals when the artifact appears. Both containers are
honestly probed: the fetcher is ready once `/data/current` exists, and the
server's readiness probe POSTs `list_tickets` to `127.0.0.1:<port>/mcp`
asserting HTTP 200 (GET alone is a 405) — sending the mounted bearer token
when `server.auth.enabled` — so the pod is Ready only when the MCP surface
actually answers.

Both default image tags (`ghcr.io/urmanac/chudmax/fetcher:0.2.0`,
`ghcr.io/urmanac/chudmax/tickets-mcp:0.1.1`) are published by this repo's CI:
on a `v<semver>` tag, the `publish` workflow builds the amd64+arm64 manifest
lists, pushes them to ghcr.io and cosign-signs them keylessly. Until the first
tag lands — or for a local run — build and load them yourself:

```
podman build --platform linux/amd64,linux/arm64 \
  --manifest ghcr.io/urmanac/chudmax/fetcher:0.2.0 -f k8s/image/Dockerfile k8s
podman build --platform linux/amd64,linux/arm64 \
  --manifest ghcr.io/urmanac/chudmax/tickets-mcp:0.1.1 \
  -f k8s/tickets-mcp/Dockerfile k8s/tickets-mcp
```
## Bring your own server

Override the `server.*` values — keep `--data-root` pointed at the shared
volume so the per-call contract holds:

```
helm upgrade <release> k8s/chart/chudmax-mcp \
  --set server.image.repository=<your-image> \
  --set server.image.tag=<tag> \
  --set server.command[0]=<your-server-binary> \
  --set server.args[0]=--http \
  --set server.args[1]=8080 \
  --set server.args[2]=--data-root \
  --set server.args[3]=/data
```

Set `server.enabled=false` to run the fetcher alone (no Service, no ingress
policy). The values knob `automountServiceAccountToken` is POD-level (the
only level the field exists at); the fetcher gets a short-lived projected
token plus the cluster CA regardless, so a user server is not handed
credentials it did not ask for.

## Optional bearer auth

`server.auth.{enabled,secretName,secretKey}`: when enabled, the chart mounts
the Secret read-only at `/var/run/mcp-auth` and appends
`--bearer-token-file /var/run/mcp-auth/<key>` to the server's args. The server
reads the file PER REQUEST, so rotating the Secret needs no restart. The
token VALUE never appears in values — only the Secret's name. (The bearer
token is what `kubernetes/mcp.md` specifies for the hub-facing deployment:
it identifies a caller, not a person.)

## Optional SPIFFE mTLS for the artifact fetch

`fetcher.tls.{enabled,spiffeSocket,serverSpiffeID}` — opt-in (T-0037 phase 17,
Flux RFC-0014). When `enabled: true` the fetcher authenticates to the artifact
server with its X509-SVID: the pod gets the `spiffe.io/identity: "true"` label
(the SPIRE ClusterSPIFFEID's selector), a CSI volume (`csi.spiffe.io`) projects
the SPIFFE Workload API socket at `/spiffe-workload-api`, and the fetch upgrades
the artifact URL `http://` → `https://` in memory (the ExternalArtifact status
URL is never modified). `serverSpiffeID` is REQUIRED when enabled — the
authorized server identity, e.g.
`spiffe://<trust-domain>/ns/flux-system/sa/source-watcher` (exact, or a prefix
ending in `/`). DEFAULT OFF: a default install renders exactly as before and
needs no SPIRE in the cluster (the kind/helm CI renders both variants). The
NetworkPolicy needs NO change when mTLS is on: both Service ports still target
the same pod port (9090), which is what the policy already allows.

## The egress knobs

The egress NetworkPolicy is default-on; the rules it renders:

- DNS (kube-system, UDP/TCP 53),
- the **kube-apiserver** — `apiServer.mode` picks the shape:
  - **`auto` (the default):** a `CiliumNetworkPolicy` with `toEntities:
    [kube-apiserver]` when the cluster has the Cilium CRDs (the only form that
    matches the `hostNetwork: true` static pod — a podSelector resolves to an
    empty set under Cilium/Calico), otherwise a plain ipBlock rule. The rule
    carries BOTH ports — 443 (the Service) and 6443 (the post-DNAT backend
    port; policies evaluate post-DNAT). The fallback discovers the apiserver's
    real endpoint IPs at install time (the `kubernetes` Endpoints object) on
    top of the `apiServer.cidrs` list, so a default install works on stock
    kind with no values.
  - **`cilium`:** the CiliumNetworkPolicy unconditionally.
  - **`cidr`:** the ipBlock rule over `apiServer.cidrs`. Under Cilium, ipBlock
    matches node IPs only with `--policy-cidr-match-mode=nodes` — without it
    the rule silently drops (documented; the phase-5 rehearsal installs
    Cilium with the flag).
  - **`podSelector`:** the static pods by label — LEGACY: it cannot match a
    `hostNetwork: true` apiserver (empty set); kept for platforms whose
    apiserver runs as a regular pod.
- the **artifact server** — source-watcher's storage (default port 9090),
  scoped to that controller's PODS via `sourceController.selector` — the
  labels the Flux install bundle actually puts on the pods (`app:
  source-watcher`; there is no `app.kubernetes.io/name` label on them). The
  ExternalArtifact URL is `http://source-watcher.<ns>.svc.cluster.local./…`
  — no port — so the fetch dials the Service on 80; NetworkPolicies evaluate
  the BACKEND port (the v2.3.1 Service maps 80→9090), the same post-DNAT
  shape as the apiserver rule's 443/6443, and the ingress side needs the
  :9090 allowance **in flux-system** (see `k8s/repo-sync/artifact-ingress.yaml`),

plus `networkPolicy.egress.extra` passthrough. The podSelectors hit ALL
containers in the pod: a server with other egress needs adjusts the
passthroughs or disables the policies. Match your platform's Flux install
(the phase-12 inventory walks it).

## License

Apache License 2.0; the chart package includes the `LICENSE`. The repository's `NOTICE`
and `THIRD_PARTY_NOTICES.md` cover the images the chart installs.
