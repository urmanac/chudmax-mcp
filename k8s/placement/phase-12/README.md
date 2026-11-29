# k8s/placement/phase-12 — the sync, for real (the live-fire kit)

T-0037 phase 12: Flux on the named cluster (the phase-11 single-node k3s)
syncs the private source-of-truth repo's `main`; **a merge shows up in
`list_tickets` within a minute** (the GitRepository's 1m interval), **then
within seconds once the webhook has a way in** (the Receiver's path). Spec:
helix-specs `design/tasks/000896_chudmax-k8s-phase-12-the/`.

**The operating mode (the phase-11 precedent):** the CI sandbox cannot reach
the private LAN/cluster, so the coordinator runs this kit on the k3s host and
pastes the receipts back. The scripts' printed output is **masked — any
RFC1918 address prints as `<RFC1918>`** — so pasting is safe by construction.
Still: never type a raw address, the webhook token, or the bearer token into
any file, commit, or screenshot.

## The run order

```bash
# 0. the human milestones (out-of-band, BEFORE the kit):
#    - the read-only GitLab deploy key (identity + known_hosts with the pinned
#      gitlab.com host key) -> Secret chudmax-repo-auth in chudmax-releases
#    - a strong random webhook token (openssl rand -hex 32; the same value into
#      the GitLab webhook's "Secret token" field) -> Secret webhook-token
#    - a fresh random bearer token -> Secret chudmax-mcp-auth (key: token)

# 1. the sources + the release (rerunnable)
./sync-install.sh

# 2. the interval proof (after a merge to the source repo's main)
EXPECTED_TICKET="<the new ticket's subject substring>" ./verify-sync.sh

# 3. the webhook leg (the 2026-11-26 decision, implemented)
./webhook-ingress.sh
#    then the human leg: the router DMZ/NAT port-forward (WAN:<port> -> host
#    :80) and the GitLab webhook (URL = <exported address><webhookPath>,
#    "Push Hook" events, the secret token)

# 4. the webhook proof (a second merge)
MODE=webhook EXPECTED_TICKET="<...>" ./verify-sync.sh
#    + the feature-branch no-op check: push a scratch branch, then
MODE=noop ./verify-sync.sh

# 5. the platform inventory: run the commands in inventory-checklist.md,
#    re-confirm the receipted answers; the sanitized copy is the receipt
```

## The object graph (both legs)

```
interval leg (always on):
  merge ──► main (private source repo)
  GitRepository chudmax-source (interval 1m, SSH deploy key, pinned host key)
        │ FULL artifact tarball
        ▼
  ArtifactGenerator chudmax-narrow ──► ExternalArtifact chudmax-tickets
        │ fetcher GET via source-watcher storage :9090 (the flux-system allowance)
        ▼
  /data/current swap ──► the server rereads per call ──► list_tickets (bearer-gated)

webhook leg (once the way-in is built):
  merge ──► GitLab Push Hook ──► router DMZ/NAT (WAN:<port> → host :80)
        ──► Traefik (hostNetwork :80, Gateway API controller, mirrored chart+image)
        ──► HTTPRoute in flux-system (path = the Receiver's .status.webhookPath)
        ──► Service webhook-receiver :80 (→ notification-controller :9292,
            admitted by the shipped allow-webhooks policy)
        ──► triggers the GitRepository reconcile ──► (same tail as above)

Alerts (info) + Provider wrap both legs (artifact updates + failures).
```

## The env contract

| Variable | Who sets it | Meaning |
|---|---|---|
| `SOURCE_NS` | optional | the release namespace (default `chudmax-releases` — matches `k8s/repo-sync/` and the phase-11 install; zero placeholder edits) |
| `FLUX_NS` | optional | Flux's home (default `flux-system`) |
| `MCP_AUTH_SECRET` | optional | the bearer-token Secret's name (default `chudmax-mcp-auth`) |
| `AUTH_ENABLED` | optional | `1` (default) installs the server with `server.auth.enabled=true` — the standing rule; `0` only for an explicit, recorded exception |
| `GITREPO_URL_MODE` | optional | `ssh` (default — the deploy-key milestone) or `https`; `ssh` patches the GitRepository's URL to the SSH deploy-key form |
| `EXPECTED_TICKET` | verify-sync.sh | a substring of the new ticket's subject to look for in `list_tickets` |
| `MERGE_TS` | optional (verify) | the merge commit's timestamp, for the delta receipt |
| `MODE` | verify-sync.sh | `interval` (default), `webhook`, or `noop` |

## The secrets contract (created out-of-band, names only — never values)

| Secret | Namespace | Keys | Created by |
|---|---|---|---|
| `chudmax-repo-auth` | `chudmax-releases` | `identity` (the read-only deploy key), `known_hosts` (the pinned `gitlab.com` host key) | the human (the milestone) |
| `webhook-token` | `chudmax-releases` | `token` (a strong random string — `openssl rand -hex 32`; the same value into the GitLab webhook's "Secret token" field) | the human (the milestone) |
| `chudmax-mcp-auth` | `chudmax-releases` | `token` (a fresh random string) | the human (the milestone) |

The install scripts check these Secrets exist and die legibly otherwise — the
milestones precede the kit. The Receiver's `.status.webhookPath`
(`/hook/sha256sum(token+name+namespace)`) MAY appear in receipts (it is a
hash, not the token; with a strong random token the preimage is infeasible) —
the token itself never prints.

## The webhook-path decision (2026-11-26, implemented here)

**Standard Flux Receiver exposed via Gateway API HTTPRoute on Traefik + router
DMZ/NAT port-forwarding to the exported port.** Concretely:

- **Traefik** (the mirrored chart `oci://ghcr.io/urmanac/charts/traefik`
  43.0.0) installs into `flux-system` as the Gateway API controller, with the
  **exact live-verified value contract** (`webhook-ingress.sh`): mirrored image
  `ghcr.io/urmanac/library/traefik:3.8.0` (`image.tag='3.8.0'` — no `v`
  prefix; the chart's `v3.8.0` appVersion default would miss the mirror),
  `providers.kubernetesGateway.enabled=true`, `gateway.enabled=false`,
  **`ports.traefik.port=9000` + `ports.traefik.hostIP=127.0.0.1`** (the
  ping/API entrypoint on loopback — `/ping` probes work; NOT
  `ports.traefik.enabled=false`, which kills the probes; :8080 stays Strata's),
  `ports.web.port=80`, `ports.websecure.port=443`,
  `deployment.dnsPolicy=ClusterFirstWithHostNet`,
  `deployment.updateStrategy.type=Recreate`, `podSecurityContext.runAsUser=0`
  + `runAsNonRoot=false`, `securityContext.capabilities={drop: [ALL],
  add: [NET_BIND_SERVICE]}`, `service.spec.type=ClusterIP` (43.0.0's schema
  rejects `service.type`), and `metrics.prometheus.addServicesLabels/
  addRoutersLabels=true` (phase 15's monitoring rides this install).
  Live receipt (scratch k3s): pod 1/1 Running on the mirrored tag,
  GatewayClass `traefik` Accepted=True, :80 answers a Traefik 404, the
  engine's :8080 `/health` stays 200 untouched.
- **Gateway + HTTPRoute** live in `flux-system` (no ReferenceGrant needed;
  if they move out, the ReferenceGrant into `flux-system` is required). The
  HTTPRoute's backendRef targets **Service `webhook-receiver` port 80 in
  `flux-system`** (→ the notification-controller pod's :9292 — NOT the
  `notification-controller` Service, which serves the event APIs on
  :80/:9090). The route rides the shipped `allow-webhooks` policy (podSelector
  `app=notification-controller`, :9292) — proven by a real POST, not assumed.
- The HTTPRoute's path match is **read from the Receiver's
  `.status.webhookPath` at run time** (never computed by hand), so the
  Receiver must exist before the route is rendered.

## The auth rule (the Gemini note, 2026-11-25)

`server.auth.enabled=true` (`--bearer-token-file`) is REQUIRED before
tickets-mcp is exposed beyond the cluster. The release installs authenticated
**from day one** — the phase-13 exposure inherits an authenticated server and
cannot go live open. Fail-closed by construction: the missing Secret means the
pod never mounts and never goes Ready. The receipted scratch finding (a
default-deny-egress NetworkPolicy did NOT block pod→host-IP egress on this
CNI) makes the token the real outer boundary; mTLS is phase 17.

## The fallback (honest, designed)

If the webhook leg stalls (router access, GitLab webhook config, hostNetwork
surprise), the interval-only state closes the phase minimum — the documented
inert-Receiver shape (`k8s/repo-sync/README.md`) and the card's "within a
minute" still hold. `verify-sync.sh` prints this framing on any webhook-leg
failure and names the blocking item. The ladder discipline (classify the
finding, escalate, never "fix" what is not ours) carries over from phase 11.

## Forward notes

- **Phase 13** — the exposure rides THIS Traefik install and the node-IP
  address its hostNetwork :80 already serves (no MetalLB — BGP-only, phase
  20+); it owns the widened Gateway shape (`k8s/placement/phase-13/` — re-run
  its `expose.sh` if a webhook-ingress.sh re-run reverts `allowedRoutes`) and
  must not go live without the auth this phase turned on.
- **Phase 14** — the engine's cutover to `chudmax-tickets` by `url` (the box's
  one edit; the engine itself is never edited by the agent).
- **Phase 15** — this phase's Traefik is the install phase 15 reuses for the
  web routes (the pull-forward); the fleet GitRepository `chudmax-mcp` created
  here is the monitoring pair's documented prerequisite.
- **Phase 17** — mTLS on the artifact/webhook paths.
- **Phase 20+** — Cozystack promotion, where `flux-system` is platform-owned:
  the :9090 allowance must be carried by the platform (the
  `artifact-ingress.yaml` note stands).
