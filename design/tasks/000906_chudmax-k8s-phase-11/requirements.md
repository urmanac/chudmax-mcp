# Requirements: chudmax k8s phase 11 reach the host

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

T-0037 phase 11 (`kubernetes/phases.md`): **reach the host — a pod reaches the engine at the host's LAN address (the card names it; never printed here) through the engine Service.** GATED ON THE HUMAN: name the first cluster, grant access (kubeconfig), walk the platform inventory (Flux version, controllers, LoadBalancer). Depends on phase 10 (merged; the engine chart is published, public and cosign-verified — 2026-11-28 receipts). Steering note (2026-11-26, `handoff-reported`): an unnamed local k3s instance on the LAN (no MetalLB; Traefik Gateway API on `hostNetwork: true`) is the approved fast live-fire target for phases 11–17, before any Cozystack / BGP-MetalLB promotion (phase 20+).

This phase is live-fire operations, not new logic: the engine chart already proves the Service→EndpointSlice→external-host shape on kind (phase 6) — phase 11 reruns the same hook against the real engine with real installer-supplied values. The deliverables are the live-fire receipt and the platform inventory; the only code-repo edits are small honest-framing text flips.

## Preconditions (verified, 2026-11-29)

- [x] The engine chart is published and public: `oci://ghcr.io/urmanac/chudmax-engine:0.1.0` (phase-10 receipts, verified anonymous pull 2026-11-28) — `verified-here` (phase-10 tasks.md).
- [x] The chart's shape (`verified-here`, local clone of `urmanac/chudmax-engine` @ `main`): a ClusterIP Service **without a selector**, an EndpointSlice rendered **only when `endpoint.host` is set** (addressType IPv4 — an IP, not a DNS name), and a test-hook pod (curlimages/curl, gated `test.enabled`) that curls `http://<fullname>:8080/health` — fails by design with the endpoint unset.
- [x] Phase-10's open items (the `chudmax/fetcher` package flip, the remaining mirror flips) are **not blockers**: the engine chart is public and the hook's image (`curlimages/curl` from docker.io) needs no mirror.
- [x] **The sandbox cannot reach the engine or the LAN** (`verified-here`, probed 2026-11-29: `curl` exit 7 on the card's address; the sandbox sits on a TEST-NET with no LAN route). Live-fire therefore runs from a LAN-attached operator seat, or via a human-arranged relay — the runbook is identical either way, because the POD is the probe.
- [x] The engine on the GPU host is the same Strata server the mock rehearsed (`handoff-reported`, monitoring card): it serves `GET /health`, and its Host guard **admits IP-literal hosts** (verified). The hook's curl sends the Service DNS name as Host — the phase-6 receipt proved that same shape passes against Strata.
- [ ] **HUMAN GATE 1 — name the first cluster.** The approved k3s-lab candidate is on the table; the name (and the final target choice) is the human's.
- [ ] **HUMAN GATE 2 — grant access.** A kubeconfig that works from the operator seat the runbook runs on (mechanism: the human's call — see design's operating modes).
- [ ] **HUMAN GATE 3 — walk the platform inventory.** The agent supplies the checklist/template; the human confirms or executes it (design §Inventory).

## User stories

1. **As the human**, I want the engine pointer installed on the first cluster with the real address as installer-supplied values — so pods get the stable in-cluster name `http://chudmax-engine.<ns>.svc:8080` and **nothing public ever carries the address**.
2. **As the phase's proof**, I want `helm test` to pass: the hook pod curls `/health` through the Service → 200 — the same hook that rehearsed the mock on kind, now against the real engine. One probe, three lifetimes: the kind bridge → the lab (now) → Cozystack (phase 20+ promotion).
3. **As the operator**, I want a probe ladder when the hook fails, so a Host-guard 403 is never mistaken for a network fault (the phase-6 lesson), with the winning route recorded on the receipt.
4. **As the platform record**, I want the inventory walked and receipted — Flux presence/version, controllers, Traefik/Gateway API state, LoadBalancer state, CNI, nodes — the facts phases 12–17 build on (Flux wiring, the hostNetwork Gateway exposure, the MetalLB absence noted for phase 20+).
5. **As the security owner**, I want the LAN address, kubeconfig contents and cluster server URLs in **no public artifact** — receipts are sanitized; values enter only at install time.
6. **As the honest record**, I want the receipts labeled (`verified-here` / `handoff-reported` / `speculation`) and the honest framing printed: this proves **pod → pointer Service → external engine** reachability — not the web→engine data path (phase 15's route decision), not the Flux artifact path (phase 12).

## Acceptance criteria

**Access and install**
- [ ] `kubectl` works against the named cluster from the chosen operator seat (version + context receipt, sanitized).
- [ ] The engine release installs from the published OCI ref (`helm install` off `oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0` — the anonymous pull re-proves phase-10 publicness) into namespace `chudmax-releases` (the repo-sync convention), release name `chudmax-engine` (fullname → `chudmax-engine`, matching the umbrella's `fullnameOverride`).
- [ ] The EndpointSlice carries the card's address at `endpoint.port` 8080 and the endpoint shows ready (`kubectl get endpointslice`/`endpoints` — receipt shows readiness, redacts the address).
- [ ] `helm test` passes: the hook pod's curl → 200.

**On failure — the ladder**
- [ ] If the hook does not return 200, the ladder runs and the receipt records the rung that won (or the finding): (1) operator-seat curl of the engine directly (is the engine up at all?); (2) node-side curl (does the node reach it?); (3) an in-cluster debug pod curling the endpoint IP with explicit `Host` variants (`-H 'Host: chudmax-engine'`). 403 = reached-but-guarded; refused/timeout = network — never conflated.

**Inventory (the card's third gate)**
- [ ] The inventory receipt records: cluster name + context, k8s server version, node(s) + arch, CNI (+ whether NetworkPolicy is enforced), Flux presence/version (**absence is a fact, not a fault** — phase 12 wires it), controllers (Traefik version, Gateway API CRDs + GatewayClass state, servicelb/klipper-lb, local-path-provisioner, metrics-server, coredns), LoadBalancer state (MetalLB absent per the note; whatever exists is recorded), storage classes — and whether the k3s node shares the host with the engine.

**Hygiene (hard)**
- [ ] The card's LAN address, kubeconfig contents and cluster server URLs appear in **no public file, receipt, screenshot or PR** — receipts reference "the card's address"; values enter only via `--set` / an untracked values file at install time; pasted outputs are redacted before recording.
- [ ] The engine host is untouched (the cross-cutting rule: the box is only ever read by the pre-flight curl — the install record edit is phase 14's).

**Flow**
- [ ] Sanitized receipts (install, test, ladder, inventory) recorded in this task dir with labels; the full-fidelity copy (real address, kubeconfig location, inventory specifics) lands in the private deployment record (owner-maintained).
- [ ] A small doc-flip PR in `chudmax-mcp` (optional, review's call): the kind-smoke honest framing + umbrella README pointers gain the receipt reference (past tense); **no chart-template edits, no re-publish**.
- [ ] `mark_task_complete` after the live-fire receipt + inventory are recorded.

## Out of scope

- Flux install / GitRepository / repo-sync wiring on the cluster — **phase 12**.
- The umbrella (web + mcp pods) on the lab — **phase 12**; the web→engine route decision — **phase 15**.
- MetalLB / any LoadBalancer work — the pointer path needs none (ClusterIP); phase 20+ promotion.
- mTLS, Gateway/ingress exposure, monitoring-stack placement — phases 12/15.
- Any engine-chart re-publish (template comments stay as-is; no version bump).

## Open Questions

1. **Target confirmation** — is the unnamed k3s instance the first cluster for phase 11 (it is the approved option, 2026-11-26), or does phase 11 wait for a different/Cozystack target?
2. **Access mechanism** — the sandbox cannot reach the LAN (verified 2026-11-29). Do you want (a) **human-run mode** (agent authors the runbook, you execute from a LAN seat, receipts pasted back) as primary, or (b) a sandbox-reachable path you arrange (relay/tunnel/proxy to the k3s apiserver) so the agent runs it? The runbook is identical either way.
3. **Same host or not** — does the k3s node share the machine with the engine? Same-host DNAT-hairpin to the node's own LAN IP is the one routing shape kind did **not** rehearse; the ladder covers it either way, but knowing changes the receipt's route description.
4. **Namespace** — install into `chudmax-releases` (the repo-sync README's convention), or another namespace you prefer for the lab?
5. **Heads-up, not a blocker** — is the engine currently up and serving `/health` on 8080? The runbook's pre-flight answers it live; if it is down, phase 11 waits on the engine, not on k8s.
