# Requirements: chudmax k8s phase 12: the sync, for real

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

T-0037 phase 12 (`kubernetes/phases.md`): **the sync, for real** — Flux on the named cluster (the phase-11 single-node k3s) syncs the private source-of-truth repo's `main`; **a merge shows up in `list_tickets` within a minute** (the GitRepository's 1m interval), **then within seconds once the webhook has a way in** (the Receiver's path). Depends on phase 11 (merged — the k3s + Flux receipts are in). Human milestones, all decided: the read-only GitLab deploy key with the pinned host key; the Receiver webhook token; the webhook-path decision (2026-11-26: **standard Flux Receiver exposed via Gateway API HTTPRoute on Traefik + router DMZ/NAT port-forwarding to the exported port**). The Gemini update (2026-11-25): **`server.auth.enabled=true` (`--bearer-token-file`) is REQUIRED before tickets-mcp is exposed beyond the cluster** — the mcp release installs authenticated from day one, so the phase-13 exposure can never go live open. The phase-5 rehearsal finding stands: `k8s/repo-sync/artifact-ingress.yaml` lives in `flux-system`; on this k3s the coordinator owns `flux-system` (the phase-11 bootstrap), so the kit applies the rule directly — the "platform carries the rule" option stays the Cozystack (phase 20+) note.

**Operating mode (settled, phase-11 precedent):** the CI sandbox cannot reach the private LAN/cluster, so the agent ships a public-safe kit in `urmanac/chudmax-mcp` (`k8s/placement/phase-12/`), CI validates it, and **the coordinator runs the live-fire runbook on the k3s host** and pastes masked receipts back.

## Preconditions (verified)

- [x] **Phase-11 receipts** (2026-11-28/29, `verified-here` + `handoff-reported`): k3s `v1.37.2+k3s1`; Flux **v2.10.1** with `--components-extra=source-watcher,image-reflector-controller,image-automation-controller`; CNI flannel with the embedded kube-router netpol controller as the enforcement path; Traefik and servicelb **absent** (the disables); :80/:443 free for the ADR-001 Traefik chart; Gateway API CRDs pre-present; ufw active with the pod/service-CIDR paths opened; release namespace `chudmax-releases`; **no GitRepository/repo-sync objects exist — phase 12 wires them**.
- [x] **The repo-sync manifests ship and validate** (`verified-here`, phase 4): `gitrepository.yaml` (GitRepository `chudmax-source`, `main`, `interval: 1m`, `secretRef: chudmax-repo-auth`, HTTPS URL), `artifactgenerator.yaml` (copy rules → ExternalArtifact `chudmax-tickets`, content-hash revision), `receiver.yaml` (Receiver `chudmax-repo`, `type: gitlab`, `Push Hook`, `secretRef: webhook-token`), `alerts.yaml`; CI runs `flux schema validate` on every push.
- [x] **The chart supports bearer auth** (`verified-here`): `server.auth.{enabled,secretName,secretKey}` mounts the Secret read-only and appends `--bearer-token-file`; the server reads the file per request, fails closed (401), and the readiness probe sends the Bearer header when enabled — the pod cannot go Ready unauthenticated.
- [x] **The phase-5 rehearsal receipts** (`verified-here`): the webhookPath format `/hook/sha256sum(token+name+namespace)` — knowable only from the Receiver's `.status.webhookPath`; the :9090 allowance is required whenever the shipped policies are on; `repo_facts` reports the content-hash revision (the git SHA stays on the GitRepository's status and in Alerts).
- [x] **The ADR-001 Traefik install is rehearsed** (`verified-here`, phase-7 canary): Traefik chart 43.0.0, `providers.kubernetesGateway.enabled=true`, `gateway.enabled=false` (the default Gateway is unwanted), the rehearsed script at `k8s/canary/canary-rehearse.sh` is the value precedent.
- [x] **The mcp chart is in-tree and unpublished** (`verified-here`): `k8s/chart/chudmax-mcp` — the release installs from the repo tree (phase-11's helm pattern), not from an OCI pin.
- [x] **The `artifact-ingress.yaml` placeholder already matches** (`verified-here`): its `chudmax-releases` placeholder equals the phase-11 release namespace — **no per-install edit needed on this deployment**.

## User stories

1. **As the human/coordinator**, I create the out-of-band credentials — the read-only GitLab deploy key (with the pinned `gitlab.com` host key in `known_hosts`), the Receiver webhook token, the mcp bearer-token Secret — and later the GitLab webhook + the router DMZ/NAT port-forward — so no credential value ever enters a repo file, a receipt, or a log line.
2. **As the phase's proof**, I want two timed receipts: a merge to the source repo's `main` reaches `list_tickets` **within a minute** on the interval alone; a second merge reaches it **within seconds** once the webhook has its way in — both with real timestamps (merge commit time vs the call that saw the new ticket).
3. **As the coordinator**, I want a public-safe kit I run on the k3s host: an idempotent wiring runbook, a rerunnable verify script whose output is masked by construction, and an inventory checklist whose commands I just execute.
4. **As the platform record**, I want the inventory walked live on the named cluster — **which Flux version and which controllers it provides** (source-watcher, both image controllers — re-verified, not assumed from the bootstrap), and **what NetworkPolicies come with it** (the shipped per-controller default-deny + `allow-scraping` :8080 + `allow-webhook` :9292 set, the enforcement truth, and the allowances the artifact and webhook paths actually need) — the facts phases 13–17 build on.
5. **As the security owner**, I want the ticket server **born authenticated** (`server.auth.enabled=true` + the coordinator's Secret — fail-closed: no Secret, no Ready pod), the Receiver as the only externally reachable surface and it token-gated, and zero RFC1918/WAN addresses, tokens, or key material in any public file.
6. **As the honest record**, I want every receipt labeled (`verified-here` / `handoff-reported` / `speculation`), the framing printed (the **sync** is proven — the web attach (15), the MetalLB exposure (13/20+), image-automation wiring, and mTLS (17) are not proven here), and the fallback stated: if the webhook leg stalls, the interval-only state is the documented minimum and the webhook leg stays a tracked open item.

## Acceptance criteria

**The kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-12/`)**
- [ ] `README.md` — what phase 12 is; the run order; the object graph (both legs); the secrets contract (names + keys only, created out-of-band); the webhook-path decision recorded (2026-11-26) with the Traefik note; the auth rule (auth ON from day one — the phase-13 exposure must not go live without it); the fallback; the forward notes (phase 14's cutover, phase 15 reuses this Traefik, phase 17's mTLS, phase 20's Cozystack promotion where flux-system is platform-owned).
- [ ] The wiring manifests/runbook steps — apply `k8s/repo-sync/` into `chudmax-releases` (the :9090 allowance rides; no placeholder edit on this install); flip the GitRepository `spec.url` to the SSH deploy-key form (`ssh://git@gitlab.com/kingdonb/chudmax.git` — a per-install edit; the public manifest keeps HTTPS as the generic shape); create the fleet GitRepository `chudmax-mcp` → `https://github.com/urmanac/chudmax-mcp` (public, no auth — the monitoring Kustomizations' documented prerequisite).
- [ ] The mcp release install (runbook) — the in-tree chart with `server.auth.enabled=true`, `server.auth.secretName=<coordinator's Secret>`, into `chudmax-releases`; the fetcher waits pre-artifact and self-heals when the ExternalArtifact appears; the bearer-aware readiness probe proves the authenticated surface.
- [ ] The webhook-ingress manifests/runbook — the ADR-001 Traefik install (chart 43.0.0, `providers.kubernetesGateway.enabled=true`, `gateway.enabled=false`, hostNetwork on the freed :80); a Gateway with an HTTP listener; the HTTPRoute whose path match comes from the **Receiver's `.status.webhookPath` read at run time** (never computed by hand); backend = the notification-controller Service in `flux-system` (pod port :9292 — admitted cross-namespace by the shipped `allow-webhook` policy, **verified live in the inventory, not assumed**).
- [ ] `verify-sync.sh` — the live-fire proofs: the **interval leg** (a merge → `list_tickets` shows it within the ~1m-interval window; merge-commit timestamp vs observed-at timestamp receipted); the **webhook leg** (a second merge → the GitRepository's `lastHandledReconcileAt` delta + `list_tickets` within seconds); the **feature-branch no-op check** (a non-main push triggers a reconcile that fetches `main` and no-ops — harmless, receipted); the probe shape = an in-cluster pod POSTing `list_tickets` to the pod's `/mcp` **with the mounted Bearer token** (the token value never prints); **every printed line is masked** of the WAN/exported address, the webhook token, and the bearer token.
- [ ] `inventory-checklist.md` — the fill-in sections: Flux version + the three extra controllers re-verified live; the shipped NetworkPolicies enumerated (`kubectl get netpol -n flux-system`) + the enforcement truth (the kube-router netpol controller) + a default-deny scratch check; the :9090 allowance receipt; the :9292 webhook admission receipt; the webhook path (masked) + the router-forward receipt.

**CI (extend `.github/workflows/placement-validate.yml`)**
- [ ] `bash -n` + shellcheck on the new scripts; the no-env fail-fast runs (the phase-11 usage-die pattern); `flux schema validate` / kubeconform `-strict` on the new manifests (Gateway, HTTPRoute, the phase-12 set); the hygiene grep (RFC1918 + token/key shapes, Secret-name references allowed) over the new paths; existing workflows stay green.

**The live-fire run (coordinator-executed, after the kit merges)**
- [ ] Secrets created out-of-band (receipt: names only); the repo-sync objects Ready; the mcp release Ready with auth on.
- [ ] The interval-leg receipt (within a minute) recorded — or the honest failure + ladder.
- [ ] The webhook-leg receipt (within seconds) recorded — or the honest fallback record (interval-only) with the blocking item named.
- [ ] The inventory filled (sanitized) into this task dir; the full-fidelity copy into the private deployment record.

**Hygiene (hard)**
- [ ] No RFC1918/WAN address, no webhook token, no bearer token, no private key material in any public file, receipt, or log line; screenshots (if any) cropped.
- [ ] The engine itself stays unedited (phase 14's gate); the k3s host actions here are the coordinator's own runbook steps.

**Flow**
- [ ] One PR in `chudmax-mcp`: the kit + the workflow extension + small text flips (the repo-sync README's phase-12 decisions section and the phase-11 kit's forward notes repointed at the sync receipts) — no chart template edits, no chart re-publish.
- [ ] `mark_task_complete` after the coordinator's receipts are recorded.

## Out of scope

- The external exposure of tickets-mcp (a Gateway/HTTPRoute for it, the phase-13 address work, MetalLB/BGP — phase 13/20+; the exposure must not go live without the auth this phase turns on) — the only externally routed object here is the Receiver's webhook path.
- The web harness, its Traefik routes, the canary, the web→engine attach — phase 15 (this phase installs the Traefik controller the webhook needs; phase 15 reuses it).
- The engine cutover to `chudmax-tickets` by `url` — phase 14.
- mTLS on the artifact/webhook paths — phase 17. Image-automation wiring on the real cluster (the controllers stay idle) — later.
- Fleet Kustomizations consuming the fleet GitRepository (manifest drift self-heal from the public repo) — phase 15; here only the source object is created.
- Cozystack promotion (platform-owned `flux-system`, configs-only monitoring) — phase 20+.

## Open Questions

1. **Traefik pulled forward from phase 15** — phase-11's README pins the ADR-001 chart install to phase 15, but the decided webhook path cannot go live without a Gateway API controller, and none exists on the k3s. This spec pulls the Traefik install into phase 12 (minimal: the Gateway-API provider, no default Gateway, hostNetwork on the freed :80 — the exact values phase 15 reuses for the web routes). Confirm the pull-forward — the alternative is a webhook-less phase 12 with the seconds-proof moved to phase 15.
2. **HTTP on the webhook hop until phase 15** — the router forwards WAN:`<port>` → host :80 and the Receiver path is token-gated, but the Traefik listener is plain HTTP (TLS on :443 arrives with phase 15). The webhook decision's "exported port" wording implies this is accepted; confirm.
3. **The fleet GitRepository without consumers** — this spec creates GitRepository `chudmax-mcp` (public, no auth, one object) so the monitoring pair's documented prerequisite exists and phase 15's wiring is trivial, but nothing consumes it until phase 15. Wire it now (recommended) or defer the object to phase 15 with no dangling source?
