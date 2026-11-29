# Requirements: chudmax k8s phase 13: a stable node-IP address

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

T-0037 phase 13 (`kubernetes/phases.md`): **a stable address**. The card's update (2026-11-26) changes the shape: for the k3s smoke/play-testing cluster, **skip MetalLB / the floating IP entirely** — the stable address is **the k3s node IP**, where the phase-12 Traefik already listens with `hostNetwork: true` on :80. The phase attaches the **tickets-mcp route** to the existing Gateway (`chudmax-gateway`, flux-system), receipts the exposure end-to-end, and records the address decision. **MetalLB is explicitly deferred to phase 20+ — and specifically BGP mode, not L2/ARP** (L2/ARP is not the chosen path at any phase). On Cozystack later, the platform's LoadBalancer/MetalLB path wires cleanly via overlay. **Security invariant (2026-11-25, hard):** the exposed Gateway address may only carry tickets-mcp publicly **with `server.auth.enabled=true`** (the phase-4b bearer token) — no unauthenticated exposure, ever.

**Operating mode (settled, the phase-11/12 precedent):** the CI sandbox cannot reach the private LAN, so the agent ships a public-safe kit in `urmanac/chudmax-mcp` (`k8s/placement/phase-13/`), CI validates the plumbing, and **the coordinator runs the live-fire runbook on the k3s host** and pastes masked receipts back.

## Preconditions (verified, phase-12 receipts 2026-11-28/29)

- [x] **Traefik is installed and receipted** (`verified-here`): mirrored chart `oci://ghcr.io/urmanac/charts/traefik` 43.0.0, image `ghcr.io/urmanac/library/traefik:3.8.0`, `hostNetwork: true` (top-level), :80/:443 bound on the node, ping entrypoint loopback :9000, `service.spec.type=ClusterIP`, Recreate strategy. GatewayClass `traefik` Accepted=True; **Gateway `chudmax-gateway` (flux-system, listener `web` :80) Programmed=True**; `allowedRoutes: Same` (phase-12's route lives in flux-system).
- [x] **The mcp release is authenticated from day one** (`verified-here`): release `chudmax-mcp` in `chudmax-releases` (published OCI chart 0.1.0, `fullnameOverride` pinned), `server.auth.enabled=true` + Secret `chudmax-mcp-auth` (key `token`); **unauthenticated `POST /mcp` → 401 fail-closed** receipted. Service `chudmax-mcp` :8080 (ClusterIP, the chart's `server.port`).
- [x] **The :80 listener already multiplexes one public route** (`verified-here`): the webhook HTTPRoute (`/hook/<hash>` → `webhook-receiver` :80) is fail-closed (no-token POST → 400, valid-token → 200, `GET /` → 404). The router NAT (WAN:`<port>` → host :80) is the human's leg and is live — **the exported address already reaches this Gateway**.
- [x] **The node IP is already the dialable Gateway address** — hostNetwork binds Traefik on the node's interfaces; no Service, no LB, no new install is needed for the address. The plan's "MetalLB floating IP" acceptance is superseded by the card's 2026-11-26 update.
- [x] **The engine's :8080 stays Strata's** — the collision is provably avoided (ping on loopback); phase 13 touches nothing on :8080.

## User stories

1. **As the coordinator**, I want the stable address recorded and in use — **in-LAN callers dial the node IP :80; outside callers dial the exported router address** (the phase-12 NAT leg) — with nothing new to run: no MetalLB, no floating IP, no second controller.
2. **As the phase's proof**, I want the tickets-mcp route attached to the existing Gateway and proven through the address: `POST /mcp` (list_tickets) **→ 401 without the bearer token, → 200 with it**, while the webhook route keeps answering unchanged and `GET /` stays 404.
3. **As the security owner**, I want the invariant **enforced mechanically, not by memo**: the wiring script refuses to attach the route unless the release is receipted authenticated (the `--bearer-token-file` arg present + the auth Secret mounted), the probe proves fail-closed 401 through the Gateway, and the route inventory on `chudmax-gateway` is exactly **the webhook (Receiver-token-gated, phase-12) + tickets-mcp (bearer-gated)** — no catch-all route, no new listener, no host wildcard.
4. **As the honest record**, I want receipts labeled (`verified-here` / `handoff-reported` / `speculation`) and the framing printed: **pod-move survival is proven** (the address is the node IP — Traefik and mcp pods can restart/reschedule without changing it); **node-loss survival is NOT proven on the single-node smoke cluster — by design** (that is exactly what MetalLB/BGP buys, deferred to phase 20+; L2/ARP mode is explicitly not the path).
5. **As the platform record**, I want the decision carried forward: the phase-13 row close-out and the address receipt ride the coordinator's private-repo merges (the usual T-0037 discipline), and phase 20+'s Cozystack note says its LoadBalancer/MetalLB path replaces this kit's shape via overlay — nothing here hardcodes assumptions that block it.

## Acceptance criteria

**The kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-13/`)**
- [ ] `README.md` — what phase 13 is; the card's update quoted (MetalLB skipped on the smoke cluster, BGP-only at 20+, the Cozystack overlay forward); the run order (expose → verify); the object graph (one Gateway, two routes); the **auth invariant section** (the exposure never goes live open; the gate is mechanical); the honest framing (pod-move yes, node-loss no — the MetalLB trade); the masking rules (RFC1918/WAN addresses, webhook token, bearer token never print).
- [ ] `gateway.yaml` — the phase-13 shape of `chudmax-gateway`: same listener (`web`, :80, HTTP) with `allowedRoutes` widened from `Same` to a **namespace Selector** admitting `chudmax-releases` (label `kubernetes.io/metadata.name`) — routes attach without a ReferenceGrant (each route's backend is same-namespace). No other listener, no hostnames, no TLS changes (phase 15's).
- [ ] `httproute-tickets.yaml` — HTTPRoute **in `chudmax-releases`**, `parentRefs` → `chudmax-gateway` / `sectionName: web` (cross-namespace Gateway attachment is allowedRoutes-governed, not ReferenceGrant-governed), path match **`PathPrefix /mcp`** (narrow surface; the server accepts any path, the route forwards only /mcp), backendRef → **Service `chudmax-mcp` :8080** (same namespace — no ReferenceGrant).
- [ ] `expose.sh` — the wiring runbook (rerunnable): preflight (the `chudmax-mcp` release exists; **the auth gate — the deployment args carry `--bearer-token-file` AND Secret `chudmax-mcp-auth` exists; die legibly otherwise, never attach an unauthenticated surface**); apply `gateway.yaml` + the route; wait for the route's `Programmed=True`; an in-cluster smoke call (bearer-aware probe pod, the phase-12 mounted-Secret pattern) through the Gateway; masked output.
- [ ] `verify.sh` — the live-fire proof: the **address proofs through the node IP** (headerless `POST /mcp` → 401; token-bearing `POST /mcp` → 200 with the list_tickets body check); the **coexistence receipts** (`GET /` → 404; the webhook path still answers its fail-closed 400/200 shape); the **route inventory receipt** (`kubectl get httproute -A` → exactly the two routes attach to `chudmax-gateway`); the **pod-move survival receipt** (delete the Traefik pod AND the mcp pod in turn — the node-IP address is unchanged, both routes recover, 0 manual fixes); the honest framing printed (node loss not survivable on the single node — the phase-20+ MetalLB/BGP trade). The auth gate re-checked (verify refuses to run against an unauthenticated release).

**CI (extend `.github/workflows/placement-validate.yml`)**
- [ ] A `phase-13` job: `bash -n` + shellcheck on both scripts; the no-env fail-fast run (the usage-die plumbing proof); kubeconform `-strict` on `gateway.yaml` + `httproute-tickets.yaml` (the datreeio CRDs-catalog pattern phase 12 uses); the RFC1918 hygiene grep already covers `k8s/placement/**` — the new files ride it.

**The live-fire run (coordinator-executed, after the kit merges)**
- [ ] `expose.sh` receipts (the auth gate's pass, Programmed=True, the smoke call) and `verify.sh` receipts (401/200 through the node IP, coexistence, route inventory, pod-move survival) — pasted sanitized into `receipts.md` in this task dir; the full-fidelity copy in the private deployment record.
- [ ] The address recorded in the private record: in-LAN = the node IP :80; outside = the exported router address (already live from phase 12); the Gateway status-address cosmetic (Traefik may report the Service/ClusterIP shape there — the dialable fact is what receipts prove) noted, not chased.

**Hygiene (hard)**
- [ ] No RFC1918/WAN address, no webhook token, no bearer token in any public file, receipt, or log line — addresses enter via env or live cluster derivation at run time and are masked; the probe pod mounts the Secret (the token never touches args or logs).
- [ ] The engine, the chart templates, and the phase-12 kit stay unedited (the phase-12 Gateway manifest is superseded by phase 13's shape at run time — documented, not reverted in place).

**Flow**
- [ ] One PR in `chudmax-mcp`: the phase-13 kit + the CI job + the small text flip (phase-12 README's forward note repointed: phase 13 rides this Traefik install and owns the widened Gateway shape). No chart template edits, no re-publish.
- [ ] `mark_task_complete` after the coordinator's receipts are recorded.

## Out of scope

- **MetalLB — phase 20+**, and **BGP mode only** (L2/ARP explicitly not the path); the Cozystack LoadBalancer wiring via overlay — phase 20+.
- TLS on :443, hostname/DNS-based routing, the web harness's routes and the canary — **phase 15** (the widened Gateway already admits release-namespace routes it will need).
- mTLS on the exposed paths — **phase 17**.
- The engine cutover to `chudmax-tickets` by `url` — **phase 14** (this phase changes nothing on the engine).
- Any change to the ticket server, the chart, or the fetcher — the exposure is Gateway-API wiring only.

## Open Questions

1. **The webhook route shares the exposed address** — the invariant reads "may only carry tickets-mcp publicly"; the Receiver's webhook path (machine-to-machine, token-verified server-side by the notification-controller — phase-12's fail-closed receipt) predates this phase and rides the same listener. Reading it as "no *unauthenticated* surface" (the webhook is token-gated) vs "literally only tickets-mcp": the spec assumes the former (the webhook stays; removing it would undo the phase-12 way-in). Confirm.
2. **Outside-LAN proof depth** — is the phase's proof the in-LAN node-IP call (the phase-12 NAT receipts already prove the outside hop for the webhook), with the exported-address tickets call as a bonus receipt if the coordinator can reach it — or must the tickets call also be made through the exported address?
