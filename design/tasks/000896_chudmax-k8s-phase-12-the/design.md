# Design: chudmax k8s phase 12: the sync, for real

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

The phase turns the phase-5 rehearsal's proven sync chain into the real deployment on the phase-11 k3s, plus the decided webhook way-in. The manifests themselves already exist and validate (phase 4's `k8s/repo-sync/`); this phase wires them, installs the ticket server authenticated, builds the webhook ingress on the ADR-001 Traefik shape, proves both freshness legs live, and walks the inventory the card demands (Flux version + controllers + NetworkPolicies). Deliverable shape follows the phase-11 placement-kit pattern: a public-safe kit the coordinator runs on the host, CI-validated, receipts pasted back masked.

## What this settles

1. **Coordinator-run kit again.** The sandbox cannot reach the LAN/cluster (phase-11 verified). So `k8s/placement/phase-12/` is a runbook + scripts + manifests; the coordinator executes; output is masked by construction (the phase-11 masking precedent: no WAN/RFC1918 address, no token — env-gated values, replaced literals in output).

2. **The mcp release is born authenticated.** The Gemini note (2026-11-25) makes `server.auth.enabled=true` (`--bearer-token-file`) mandatory before tickets-mcp is exposed beyond the cluster. Rather than bolting auth on at phase 13, the release installs with it from day one: the coordinator creates a random-token Secret out-of-band; the chart mounts it at `/var/run/mcp-auth`; the server re-reads the file per request (rotation needs no restart); missing Secret → the pod never mounts → never Ready (fail-closed by construction); the readiness probe sends the Bearer header when auth is on (phase-5's fix, already shipped). The phase-13 exposure then inherits an authenticated server — it cannot go live open.

3. **The webhook path, concretely (the 2026-11-26 decision, implemented).** GitLab fires the Push Hook at the exported address; the router NATs WAN:`<port>` → host :80; **Traefik** (the ADR-001 chart, 43.0.0 — the phase-7-rehearsed values: `providers.kubernetesGateway.enabled=true`, `gateway.enabled=false`, now with hostNetwork on the :80 phase 11 deliberately freed) acts as the Gateway API controller; our own **Gateway** (HTTP listener :80) + **HTTPRoute** match the Receiver's hook path and route to the notification-controller Service in `flux-system` (:80 → pod :9292). Ordering constraint: the Receiver must exist **before** the HTTPRoute — the path is only knowable from `.status.webhookPath` (`/hook/sha256sum(token+name+namespace)`); the runbook reads the status and renders the route at run time (read, never hand-computed).

4. **Two GitRepositories, two roles — one auth'd, one public.**
   - `chudmax-source` (release namespace, `k8s/repo-sync/`): the **data** source — the private repo's `main`, `interval: 1m`, `secretRef: chudmax-repo-auth`. The human milestone's "read-only GitLab deploy key with pinned host key" pins the auth mode to **SSH**: the Secret carries `identity` + `known_hosts` (the pinned `gitlab.com` host key), and the runbook flips `spec.url` to `ssh://git@gitlab.com/kingdonb/chudmax.git` as a per-install edit (the public manifest keeps the HTTPS URL as the generic shape; the URL is metadata, not a credential — the owner's ruling).
   - `chudmax-mcp` (flux-system): the **fleet** source — the public `urmanac/chudmax-mcp` repo, no auth. Created here because `k8s/monitoring/kustomization-flux.yaml` documents exactly this name as its prerequisite; no consuming Kustomization is created yet (the manifests still land by runbook), so the phase stays minimal while phase 15's wiring becomes trivial.

5. **NetworkPolicies: shipped policies stay ON; two allowances, one new.** The phase-11 bootstrap ran `flux install` with the shipped policies (default). The design:
   - **Artifact leg (:9090):** `k8s/repo-sync/artifact-ingress.yaml` applies as shipped — pinned to `flux-system`, its `chudmax-releases` placeholder already matches the release namespace (zero edits on this install). The coordinator has `flux-system` write access on this k3s (they bootstrapped it); the Cozystack "platform carries the rule" option is the phase-20+ note, restated in the README.
   - **Webhook leg (:9292):** Flux's shipped `allow-webhook` policy exists precisely to admit cross-namespace ingress to the notification controller's webhook port — the Traefik→:9292 route should need **no new policy**; the inventory **verifies this live** (a real POST through the path is the proof) instead of assuming it.
   - **The mcp pod's egress:** the chart's defaults ride — `apiServer.mode: auto` resolves plain NetworkPolicies on k3s (no Cilium; the phase-5 guidance); the artifact rule targets source-watcher's pods by the `app: source-watcher` label the v2.10.1 bundle puts on them (receipted in phase 4b/5).
   - **Enforcement truth:** flannel does not enforce; the kube-router netpol controller does (phase-11's honest finding) — the inventory records it plus the scratch default-deny check, and re-notes the phase-11 finding that default-deny-egress does not block pod→host-IP egress on this CNI.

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
        ──► Traefik (hostNetwork :80, Gateway API controller)
        ──► HTTPRoute (path = Receiver .status.webhookPath)
        ──► notification-controller :9292 (shipped allow-webhook)
        ──► triggers GitRepository reconcile ──► (same tail as above)
```

Alerts (info) + Provider wrap both legs: artifact updates and failures ping the channel (address in the Secret; the chat type is the coordinator's swap).

## The install order (the runbook's spine)

1. **Human, out-of-band:** the read-only deploy key + the pinned host key; the webhook token; the bearer-token Secret; (later, for the webhook leg) the router port-forward + the GitLab webhook (URL = `<exported address><webhookPath>`, Push Hook, the secret token).
2. Wire the sources: repo-sync objects into `chudmax-releases` (+ the :9090 allowance, as pinned); the GitRepository URL flip to SSH; the fleet GitRepository `chudmax-mcp`.
3. Install the mcp release (auth ON) — the fetcher waits, then converges when the artifact appears.
4. **Interval proof** (a merge → within a minute).
5. **Webhook leg:** Traefik + Gateway + HTTPRoute (path from the Receiver's status) + the router forward + the GitLab webhook config.
6. **Webhook proof** (a second merge → within seconds) + the no-op branch check.
7. **Inventory** walked; receipts labeled and recorded; the honest framing printed.

## Notes for future agents (learnings)

- **Phase-11 receipts are this phase's inputs:** k3s `v1.37.2+k3s1`; Flux v2.10.1 + `source-watcher,image-reflector-controller,image-automation-controller`; flannel + kube-router netpol; Traefik/servicelb absent; :80/:443 freed; Gateway API CRDs pre-present; ufw pod/service-CIDR paths; namespace `chudmax-releases`; no GitRepository objects (phase 12 wires them).
- **The webhookPath is read, never computed:** `.status.webhookPath` after the Receiver is Ready; the HTTPRoute is rendered at run time from it (the phase-5 rehearsal's receipt: `/hook/sha256sum(token+name+namespace)`).
- **The Traefik value precedent is already in-repo:** `k8s/canary/canary-rehearse.sh` (the ADR-001 install, chart 43.0.0, `providers.kubernetesGateway.enabled=true`, `gateway.enabled=false`) — phase 12 copies it and adds hostNetwork; phase 15 reuses the result for the web routes (this is the pull-forward the phase-11 README's "phase 15's install" note becomes).
- **Auth-from-day-one is the standing rule:** any future exposure of tickets-mcp (phase 13's address work) inherits `server.auth.enabled=true` from this install; no phase may expose the server without it.
- **The :9090 allowance is a `flux-system` object by necessity** (a NetworkPolicy only selects pods in its own namespace — the phase-5 rehearsal burned a run proving it). On our k3s the coordinator applies it; on platform-owned flux-systems (Cozystack, phase 20+) the platform carries the equivalent rule — every future install of this chart must answer that question before the fetcher will ever converge.
- **The two-source naming:** `chudmax-source` = the private data repo (auth'd, release namespace); `chudmax-mcp` = the public fleet repo (no auth, flux-system) that the monitoring Kustomizations already pin by name. Renames are per-install edits, documented.
- **Revision honesty:** with the ArtifactGenerator route, `repo_facts` reports the content-hash revision; the git SHA lives on the GitRepository's status and in the Alerts. The phase-12 receipts record exactly what the probe sees.
- **Masking rules carry over** from the phase-11 kit: env-gated values at run time, replaced literals in all output, receipts paste-safe by construction. Here the masked set grows: the exported/WAN address, the webhook token, the bearer token.
