# Design: chudmax k8s phase 12: the sync, for real

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

The phase turns the phase-5 rehearsal's proven sync chain into the real deployment on the phase-11 k3s, plus the decided webhook way-in. The manifests themselves already exist and validate (phase 4's `k8s/repo-sync/`); this phase wires them, installs the ticket server authenticated, builds the webhook ingress on the ADR-001 Traefik shape, proves both freshness legs live, and walks the inventory the card demands (Flux version + controllers + NetworkPolicies). Deliverable shape follows the phase-11 placement-kit pattern: a public-safe kit the coordinator runs on the host, CI-validated, receipts pasted back masked.

## What this settles

1. **Coordinator-run kit again.** The sandbox cannot reach the LAN/cluster (phase-11 verified). So `k8s/placement/phase-12/` is a runbook + scripts + manifests; the coordinator executes; output is masked by construction (the phase-11 masking precedent: no WAN/RFC1918 address, no token — env-gated values, replaced literals in output).

2. **The mcp release is born authenticated, installed from the published chart.** The release installs from **`oci://ghcr.io/urmanac/chudmax-mcp --version 0.1.0`** — phase 10 published it publicly (cosign-signed; verified anonymous pull), so no fleet-repo dependency and no in-tree checkout on the host (the in-tree `k8s/chart/chudmax-mcp` stays the documented fallback). The Gemini note (2026-11-25) makes `server.auth.enabled=true` (`--bearer-token-file`) mandatory before tickets-mcp is exposed beyond the cluster; rather than bolting auth on at phase 13, the release installs with it from day one: the coordinator creates a random-token Secret out-of-band; the chart mounts it at `/var/run/mcp-auth`; the server re-reads the file per request (rotation needs no restart); missing Secret → the pod never mounts → never Ready (fail-closed by construction); the readiness probe sends the Bearer header when auth is on (phase-5's fix, already shipped). The phase-13 exposure then inherits an authenticated server — it cannot go live open.

3. **The webhook path, concretely (the 2026-11-26 decision, implemented; the install contract review-approved AND live-verified on the scratch k3s).** GitLab fires the Push Hook at the exported address; the router NATs WAN:`<port>` → host :80; **Traefik** (the mirrored chart `oci://ghcr.io/urmanac/charts/traefik` 43.0.0) acts as the Gateway API controller, installed in `flux-system` with the **exact live-verified value contract** — on this host :8080 belongs to Strata and `net.ipv4.ip_unprivileged_port_start=1024`, so the chart's defaults collide and privileged ports need help:

   | Value key | Setting | Why |
   |---|---|---|
   | `image.registry` / `image.repository` / `image.tag` | `ghcr.io` / `urmanac/library/traefik` / `'3.8.0'` | the mirrored image (the phase-10 mirror pattern; not docker.io). **The mirror's tag has NO `v` prefix while chart 43.0.0 defaults appVersion to `v3.8.0` — the explicit tag is required.** Live-verified: the pod runs on `ghcr.io/urmanac/library/traefik:3.8.0` |
   | `providers.kubernetesGateway.enabled` | `true` | the Gateway API provider (the ADR-001 shape, phase-7-rehearsed) |
   | `gateway.enabled` | `false` | the chart's default Gateway is unwanted — ours is the only one |
   | `ports.traefik.port` / `ports.traefik.hostIP` | `9000` / `127.0.0.1` | the dashboard/API + `/ping` entrypoint moved OFF 8080 (Strata's port) and **bound to loopback only** — readiness/liveness probes keep working natively and `0.0.0.0:8080` is untouched. NOT `ports.traefik.enabled=false`, which would disable the `/ping` probes |
   | `ports.web.port` / `ports.websecure.port` | `80` / `443` | the freed data-plane ports the router forwards to — the chart's DEFAULTS are 8000/8443 (the rehearsal rode those), so BOTH are explicit here (chart-source-verified) |
   | `deployment.dnsPolicy` | `ClusterFirstWithHostNet` | the hostNetwork pod must still resolve cluster DNS — **nested under `deployment:`**, not top-level (chart-source-verified) |
   | `hostNetwork` | `true` | **TOP-LEVEL key** in chart 43.0.0 (`deployment.hostNetwork` does not exist — verified against the published chart's values.yaml) |
   | `updateStrategy.type` | `Recreate` | **TOP-LEVEL key**; a Rolling upgrade of a hostNetwork deployment holding :80/:443 would deadlock on the Surge pod's bind failure — Recreate avoids it (chart-source-verified) |
   | `podSecurityContext.runAsUser` / `runAsNonRoot` | `0` / `false` | hostNetwork + privileged-port binding runs as root |
   | `securityContext.capabilities` | `drop: [ALL]`, `add: [NET_BIND_SERVICE]` | the only added capability is port binding (:80/:443 under `ip_unprivileged_port_start=1024`) |
   | `service.spec.type` | `ClusterIP` | hostNetwork serves directly; 43.0.0's schema rejects `service.type` — it requires `service.spec.type` (schema-verified) |
   | `metrics.prometheus.addServicesLabels` / `addRoutersLabels` | `true` / `true` | `traefik_service_requests_total` carries the labels phase 15's monitoring templates expect — out of the box |

   **The live receipt** (`verified-here`, scratch k3s): the Traefik pod 1/1 Running on the mirrored tag; GatewayClass `traefik` **Accepted=True**; HTTP :80 answers (Traefik's 404 with no routes yet — the listener works); the engine's :8080 `/health` stays 200 untouched (the collision is provably avoided).

   Our own **Gateway** (HTTP listener :80) + **HTTPRoute** live in `flux-system` next to Traefik — no ReferenceGrant needed; if a later move takes them out, the ReferenceGrant into `flux-system` is required. The HTTPRoute's backendRef targets **Service `webhook-receiver` port 80 in `flux-system`** (→ the notification-controller pod's :9292) — **not** the `notification-controller` Service (that one serves the event/notification APIs on :80/:9090, not the Receiver endpoint). The Receiver route rides the shipped `allow-webhooks` policy (podSelector `app=notification-controller`, :9292); a real POST through the path is the proof, not an assumption. Ordering constraint: the Receiver must exist **before** the HTTPRoute — the path is only knowable from `.status.webhookPath` (`/hook/sha256sum(token+name+namespace)`); the runbook reads the status and renders the route at run time (read, never hand-computed).

4. **Two GitRepositories, two roles — one auth'd, one public.**
   - `chudmax-source` (release namespace, `k8s/repo-sync/`): the **data** source — the private repo's `main`, `interval: 1m`, `secretRef: chudmax-repo-auth`. The human milestone's "read-only GitLab deploy key with pinned host key" pins the auth mode to **SSH**: the Secret carries `identity` + `known_hosts` (the pinned `gitlab.com` host key), and the runbook flips `spec.url` to `ssh://git@gitlab.com/kingdonb/chudmax.git` as a per-install edit (the public manifest keeps the HTTPS URL as the generic shape; the URL is metadata, not a credential — the owner's ruling).
   - `chudmax-mcp` (flux-system): the **fleet** source — the public `urmanac/chudmax-mcp` repo, no auth. Created here because `k8s/monitoring/kustomization-flux.yaml` documents exactly this name as its prerequisite; no consuming Kustomization is created yet (the manifests still land by runbook), so the phase stays minimal while phase 15's wiring becomes trivial. The mcp release itself does **not** depend on this object — it installs from the published OCI chart (decision 2).

5. **NetworkPolicies: the shipped set is receipted; two allowances, one new.** The shipped policies in `flux-system` (receipted live, `verified-here`): **`allow-egress`** (podSelector: {}), **`allow-scraping`** (podSelector: {}, :8080), **`allow-webhooks`** (podSelector `app=notification-controller`, :9292). The design:
   - **Artifact leg (:9090):** `k8s/repo-sync/artifact-ingress.yaml` applies as shipped — pinned to `flux-system`, its `chudmax-releases` placeholder already matches the release namespace (zero edits on this install). The coordinator has `flux-system` write access on this k3s (they bootstrapped it); the Cozystack "platform carries the rule" option is the phase-20+ note, restated in the README.
   - **Webhook leg (:9292):** the shipped `allow-webhooks` policy already admits ingress to the notification-controller pods on :9292 — the Traefik → `webhook-receiver` :80 route needs **no new policy**; the live-fire POST proves it rather than assuming it.
   - **The mcp pod's egress:** the chart's defaults ride — `apiServer.mode: auto` resolves plain NetworkPolicies on k3s (no Cilium; the phase-5 guidance); the artifact rule targets source-watcher's pods by the `app: source-watcher` label the v2.10.1 bundle puts on them (receipted in phase 4b/5).
   - **The honest limitation (documented, not hidden):** on this CNI (flannel/kube-router), a scratch default-deny-egress NetworkPolicy did **not** block pod→host-IP egress — a known scratch-cluster finding. The design does not rely on NetworkPolicy as the data path's outer boundary: the bearer auth from day one (decision 2) and phase 17's mTLS are the real boundary. The policies still matter where enforcement holds — cross-namespace **ingress** default-deny does hold, which is precisely why the :9090 allowance exists.

6. **The proofs and their receipts.** Both legs measure real deltas: the merge commit's authored time vs the timestamp of the `list_tickets` call that first sees the new ticket (the probe POSTs `list_tickets` to the pod's `/mcp` with the mounted Bearer token — the token never prints). The webhook leg additionally receipts the GitRepository's `lastHandledReconcileAt`/artifact `lastUpdateTime` delta so the trigger path is visible, not just the end-to-end time. A feature-branch push receipts the harmless no-op (a reconcile that fetches `main` unchanged). Window honesty: the interval leg is "within ~1m plus one reconcile", observed and printed, not asserted against a hard SLA.

7. **The fallback is designed, not hoped.** If the webhook leg stalls (router access, GitLab webhook config, hostNetwork surprise), the interval-only state closes the phase minimum — it is the documented inert-Receiver shape (`k8s/repo-sync/README.md`) and the card's "within a minute" still holds. The kit prints this framing on any webhook-leg failure and names the blocking item; the phase-11 ladder discipline (classify the finding, escalate, never "fix" what isn't ours) applies.

8. **The inventory answers the card's questions live.** Which Flux version and controllers the cluster provides — re-verified on the cluster (`kubectl -n flux-system get deployments`, `flux --version`), not carried forward from the bootstrap receipt; source-watcher present (the ArtifactGenerator route is therefore confirmed, not the `spec.ignore` fallback); both image controllers present and idle (wiring is a later phase). What NetworkPolicies come with it — the shipped set enumerated, the enforcement truth recorded, both allowances receipted. The sanitized answers land in this task dir; the full-fidelity copy in the private deployment record.

## The object graph (both legs)

```
interval leg (always on):
  merge ──► main (private source repo)
  GitRepository chudmax-source (interval 1m, SSH deploy key, pinned host key)
        │ FULL artifact tarball (complete for the cluster's own sync later)
        ▼
  ArtifactGenerator chudmax-narrow ──► ExternalArtifact chudmax-tickets (content-hash revision)
        │ fetcher GET via source-watcher storage :9090 (the flux-system allowance)
        ▼
  /data/current swap ──► server rereads per call ──► list_tickets   [bearer-gated]

webhook leg (once the way-in is built):
  merge ──► GitLab Push Hook ──► router DMZ/NAT (WAN:<port> → host :80)   [human's leg]
        ──► Traefik (hostNetwork :80, Gateway API controller, mirrored chart+image)
        ──► HTTPRoute in flux-system (path = Receiver .status.webhookPath)
        ──► Service webhook-receiver :80 (→ notification-controller pod :9292, shipped allow-webhooks)
        ──► triggers GitRepository reconcile ──► (same tail as above)
```

Alerts (info) + Provider wrap both legs: artifact updates and failures ping the channel (address in the Secret; the chat type is the coordinator's swap).

## The install order (the runbook's spine)

1. **Human, out-of-band:** the read-only deploy key + the pinned host key; the webhook token; the bearer-token Secret; (later, for the webhook leg) the router port-forward + the GitLab webhook (URL = `<exported address><webhookPath>`, Push Hook, the secret token).
2. Wire the sources: repo-sync objects into `chudmax-releases` (+ the :9090 allowance, as pinned); the GitRepository URL flip to SSH; the fleet GitRepository `chudmax-mcp`.
3. Install the mcp release from `oci://ghcr.io/urmanac/chudmax-mcp --version 0.1.0` (cosign-verified, auth ON) — the fetcher waits, then converges when the artifact appears.
4. **Interval proof** (a merge → within a minute).
5. **Webhook leg:** Traefik per the hostNetwork-safe contract (mirrored chart/image, `ports.traefik` off, web/websecure 80/443, `service.spec.type=ClusterIP`, `ClusterFirstWithHostNet`, NET_BIND_SERVICE, the metrics labels) + Gateway + HTTPRoute (path from the Receiver's status, backend `webhook-receiver` :80) + the router forward + the GitLab webhook config.
6. **Webhook proof** (a second merge → within seconds) + the no-op branch check.
7. **Inventory** walked; receipts labeled and recorded; the honest framing printed.

## Implementation notes (added during the build, 2026-11-29)

- **The Traefik value keys were verified against the PUBLISHED chart**, not from memory: the mirror's OCI chart was pulled over the GHCR token API (`ghcr.io/token?scope=repository:urmanac/charts/traefik:pull` → manifest → blob) and `values.yaml` grepped. Two keys the review note implied differently were corrected in the kit: `hostNetwork` and `updateStrategy` are **top-level** in chart 43.0.0 (the review's `deployment.dnsPolicy` note about nesting was accurate — dnsPolicy IS the nested one). The `web` entrypoint's default port is 8000 — the explicit `ports.web.port=80` is load-bearing, matching the Gateway listener.
- **The kit's secrets preflight dies legibly** when the human milestones are missing — `sync-install.sh` refuses to run half-wired rather than creating placeholder Secrets.
- **The GitRepository URL flip is a `kubectl patch`** (idempotent, rerunnable); the public manifest keeps HTTPS as the generic shape while the install runs SSH by default (`GITREPO_URL_MODE`).
- **The verify script's already-converged shortcut:** if the expected ticket is visible before any wait (the interval ticked between the merge and the run), the receipt says so honestly instead of inventing a delta — rerun right after the next merge for the timed receipt.
- **The no-op mode's assertion direction:** lastHandledReconcileAt must MOVE while the artifact revision must NOT — a moved artifact on a non-main push is die-worthy (exit 5), not a note.
- **Cosign is best-effort at install** (keyless verify when the binary exists on the host; the phase-10 receipt otherwise) — no hard dependency added to the host.
- **The live-fire run went GREEN end-to-end** (2026-11-28/29, `verified-here` — `receipts.md` in this dir and in the kit): the interval leg **49s**, the webhook leg **10s** end-to-end (trigger +1.9s), the no-op check clean (trigger moved, artifact did NOT), unauthenticated POST → 401 fail-closed, the fail-closed webhook surface (no-token → 400, GET / → 404), the engine's :8080 untouched through the Traefik install. Two per-install deviations recorded honestly: the installed HTTPRoute was named `flux-webhook-receiver` with an Exact match (the template ships `chudmax-webhook-receiver`/PathPrefix — cosmetically equivalent), and the install pinned `networkPolicy.egress.apiServer.cidrs={<service-cidr>}` explicitly instead of relying on the `auto` fallback.

## Notes for future agents (learnings)

- **Phase-11 receipts are this phase's inputs:** k3s `v1.37.2+k3s1`; Flux v2.10.1 + `source-watcher,image-reflector-controller,image-automation-controller`; flannel + kube-router netpol; Traefik/servicelb absent; :80/:443 freed; Gateway API CRDs pre-present; ufw pod/service-CIDR paths; namespace `chudmax-releases`; no GitRepository objects (phase 12 wires them).
- **The webhookPath is read, never computed:** `.status.webhookPath` after the Receiver is Ready; the HTTPRoute is rendered at run time from it (the phase-5 rehearsal's receipt: `/hook/sha256sum(token+name+namespace)`).
- **The Traefik live-install contract (review-approved, live-verified on the scratch k3s):** mirrored chart `oci://ghcr.io/urmanac/charts/traefik` 43.0.0, mirrored image `ghcr.io/urmanac/library/traefik:3.8.0` — **the mirror's tag has no `v` prefix**, so `image.tag: '3.8.0'` is explicit (chart 43.0.0's appVersion default is `v3.8.0` and would 404 the mirror). Keep the ping entrypoint alive on **loopback** (`ports.traefik.port=9000`, `ports.traefik.hostIP=127.0.0.1`) rather than `ports.traefik.enabled=false` (which kills `/ping`). HostNetwork set — the exact key paths verified against the published chart's values.yaml (pulled from the mirror over the GHCR API): `hostNetwork: true` is **TOP-LEVEL** (`deployment.hostNetwork` does not exist), `deployment.dnsPolicy` IS nested under `deployment:`, `updateStrategy.type` is **TOP-LEVEL**, the `web` entrypoint's default port is **8000** (so `ports.web.port=80` is load-bearing), `ports.metrics` defaults to :9100 (the monitoring module's expectation holds untouched), and `service.spec.type` is the required nesting (the schema rejects `service.type`). Live receipt: pod 1/1 Running, GatewayClass `traefik` Accepted=True, :80 answers a Traefik 404, the engine's :8080 `/health` stays 200 untouched. Phase 15 reuses the result for the web routes.
- **The Receiver's Service is `webhook-receiver`,** not `notification-controller`: in `flux-system`, `webhook-receiver` (port 80 → targetPort 9292) is the Receiver endpoint; `notification-controller` serves the event APIs on :80/:9090. HTTPRoute backendRefs target `webhook-receiver`; same-namespace placement (flux-system) avoids the ReferenceGrant.
- **k3s v1.37.2+k3s1 ships the Gateway API CRDs** (`helm-install-gateway-api-crd`, full v1) — no separate CRD install on this cluster (the rehearsal's CRD-apply step is unnecessary here).
- **The mirror pattern (phase 10) extends to third-party charts:** `ghcr.io/urmanac/charts/traefik` + `ghcr.io/urmanac/library/traefik` — external docker.io / traefik.github.io pulls are not the install path.
- **The scratch default-deny-egress finding:** a default-deny-egress NetworkPolicy did NOT block pod→host-IP egress on flannel/kube-router (`verified-here`, scratch k3s) — never rely on egress policies as the outer boundary; auth (day one) + mTLS (17) are the boundary; ingress default-deny DOES hold (the :9090 allowance exists for that reason).
- **Auth-from-day-one is the standing rule:** any future exposure of tickets-mcp (phase 13's address work) inherits `server.auth.enabled=true` from this install; no phase may expose the server without it.
- **The :9090 allowance is a `flux-system` object by necessity** (a NetworkPolicy only selects pods in its own namespace — the phase-5 rehearsal burned a run proving it). On our k3s the coordinator applies it; on platform-owned flux-systems (Cozystack, phase 20+) the platform carries the equivalent rule — every future install of this chart must answer that question before the fetcher will ever converge.
- **The two-source naming:** `chudmax-source` = the private data repo (auth'd, release namespace); `chudmax-mcp` = the public fleet repo (no auth, flux-system) that the monitoring Kustomizations already pin by name. Renames are per-install edits, documented.
- **Revision honesty:** with the ArtifactGenerator route, `repo_facts` reports the content-hash revision; the git SHA lives on the GitRepository's status and in the Alerts. The phase-12 receipts record exactly what the probe sees.
- **Masking rules carry over** from the phase-11 kit: env-gated values at run time, replaced literals in all output, receipts paste-safe by construction. Here the masked set grows: the exported/WAN address, the webhook token, the bearer token.
