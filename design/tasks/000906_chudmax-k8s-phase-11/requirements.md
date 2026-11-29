# Requirements: chudmax k8s phase 11 reach the host

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

T-0037 phase 11 (`kubernetes/phases.md`): **reach the host — a pod reaches the engine at the host's LAN address through the engine Service.** GATED ON THE HUMAN: name the first cluster, grant access (kubeconfig), walk the platform inventory (Flux version, controllers, LoadBalancer). Depends on phase 10 (merged; the engine chart is published, public, cosign-verified — 2026-11-28 receipts). Steering (2026-11-26 + the operator's platform guidance, 2026-11-29, `handoff-reported`): the approved fast live-fire target for phases 11–17 is a **fresh single-node k3s installed on the Linux x86_64 host itself** (`--disable=traefik --disable=servicelb`; no MetalLB until Phase 20+ BGP), with promotion to Cozystack / BGP-MetalLB at phase 20+.

**The operating mode is settled:** the CI sandbox cannot reach the private LAN (`verified-here`, probed 2026-11-29 — curl exit 7, no kubeconfig). So the agent ships a **public-safe placement kit in `urmanac/chudmax-mcp`** (`k8s/placement/phase-11/`: bootstrap recipe, inventory checklist, verify script) plus CI validation for it, and **the coordinator runs the live verification on the k3s host**. The pod is the probe — the operator seat never needs to reach the engine directly for the proof.

This phase changes no engine-chart logic: the chart already proves the Service→EndpointSlice→external-host shape on kind (phase 6). Phase 11 reruns the same hook against the real engine with installer-supplied values, adds the same-host routing receipt, and walks the inventory. No chart re-publish.

## Preconditions (verified, 2026-11-29)

- [x] The engine chart is published and public: `oci://ghcr.io/urmanac/chudmax-engine:0.1.0` (phase-10 receipts, verified anonymous pull 2026-11-28) — `verified-here`.
- [x] The chart's shape (`verified-here`, local clone): ClusterIP Service **without a selector**; EndpointSlice rendered **only when `endpoint.host` is set** (addressType IPv4 — an IP, not a DNS name); a test-hook pod (curlimages/curl, gated `test.enabled`) curling `http://<fullname>:8080/health` — fails by design with the endpoint unset.
- [x] Phase-10's open items (the `chudmax/fetcher` package flip, remaining mirror flips) are **not blockers** — the engine chart is public and the hook's image needs no mirror.
- [x] **Target decided** (`handoff-reported`, coordinator 2026-11-29): fresh single-node k3s on the host itself, installed `--disable=traefik --disable=servicelb`; ports :80/:443/:6443 verified free on the host; disabling k3s's bundled Traefik/klipper-lb leaves :80/:443 free for the ADR-001 Traefik 43.0.0 Gateway API chart (`hostNetwork: true`) — a later phase's install, not this one's.
- [x] **The engine is live and Strata** (`handoff-reported`, coordinator's direct observation): bound on `0.0.0.0:8080`; `GET /health` → 200 OK **unauthenticated** with body `{"status": "ok", …, "api_key": true, "loaded": true, "service": "strata"}`. The `api_key: true` field means **`/v1/*` and `/metrics` require Bearer auth** — a forward input for phase 15 (the web attach and the engine ServiceMonitor), recorded in the kit, not patched here.
- [x] **k3s node = the engine host** — the pod dials the node's own LAN IP via the EndpointSlice: the **same-host DNAT-hairpin shape kind never rehearsed**. Routing/firewall checks (host firewall state, node-side vs pod-side probes) are part of the kit and the inventory.
- [x] **Flux inventory target** (`handoff-reported`): Flux **v2.10.1** with `--components-extra=source-watcher,image-reflector-controller,image-automation-controller`. k3s's default CNI is **flannel** (which does not enforce NetworkPolicy by itself — k3s's embedded kube-router netpol controller is the enforcement path): the inventory documents CNI + enforcement state **honestly**.
- [x] **The sandbox cannot reach the LAN** (`verified-here`): the kit's scripts take the address **only from an env var at run time** (`ENGINE_HOST_IP` — no fallback literal, the phase-5 `__RUNNER_HTTP__` render-at-runtime precedent), and all printed output is masked.
- [x] **All five review questions answered (2026-11-29, review-approved):** (1) target = the unnamed single-node k3s on the host, the two disables; (2) mode = **B confirmed** — the coordinator runs from the LAN workstation and pastes sanitized receipts; (3) **k3s shares the machine with the engine** — the hairpin path is the scenario, and **ufw is active on the host**: the bootstrap opens the pod/service CIDR paths (derived live from the cluster — k3s's defaults are what the review named — no RFC1918 literals in any public artifact); (4) namespace `chudmax-releases` confirmed (matches `k8s/repo-sync/` and `k8s/monitoring/` — zero downstream namespace edits); (5) the engine pre-flight is **verified live**: `/health` → 200 AND an explicit `Host: chudmax-engine:8080` → 200 — the Service-name Host shape the hook sends is **already admitted**; the ladder's 403 branch is expected dead but stays for network findings.
- [x] **HUMAN GATE (PASSED — the live-fire run completed 2026-11-28, `verified-here`, receipts.md):** the coordinator executed the runbook on the host — bootstrap receipts (k3s `v1.37.2+k3s1`, the disables held, ufw opened, Gateway API CRDs pre-present), the engine proof (the published chart installed; `helm test` Succeeded with the real Strata body; PROBE A + PROBE B 200 — **the same-host DNAT hairpin first-attempt**), and the inventory (including the honest finding: default-deny-egress does NOT block pod→host-IP egress on this CNI).

## User stories

1. **As the human**, I want the engine pointer installed on the first cluster with the real address as installer-supplied values — so pods get the stable in-cluster name `http://chudmax-engine.<ns>.svc:8080` and nothing public ever carries the address.
2. **As the phase's proof**, I want a pod to reach the engine through the Service: the chart's `helm test` hook (service-name curl) → 200, plus a verify probe asserting the **real Strata answered** (the `/health` body carries `"service": "strata"`) — one probe, three lifetimes: the kind bridge → the lab (now) → Cozystack (phase 20+).
3. **As the coordinator**, I want a clean public-safe kit I can run on the k3s host: idempotent bootstrap, a verify script that is rerunnable (ladder iterations included) and prints **already-masked** receipts, and an inventory checklist whose commands I just execute.
4. **As the platform record**, I want the inventory walked and receipted — k3s version, CNI + NetworkPolicy enforcement truth, Flux presence/version (v2.10.1 + the three extra components), controllers (Traefik and servicelb **absent by the disables**; local-path, metrics-server, coredns present), LoadBalancer state (none — klipper-lb disabled; MetalLB deferred to 20+), host firewall state — the facts phases 12–17 build on.
5. **As the security owner**, I want zero RFC1918 addresses anywhere in `urmanac/*` or `helix-specs`: the address enters only via `ENGINE_HOST_IP` at run time; script output and recorded receipts are masked; CI greps the hygiene.
6. **As the honest record**, I want the receipts labeled (`verified-here` / `handoff-reported` / `speculation`) and the framing printed: this proves **pod → selectorless Service → EndpointSlice → same-host engine** reachability — not the web→engine data path (phase 15), not the Flux artifact path (phase 12), and no LB/ingress proof (none exists by design).

## Acceptance criteria

**The placement kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-11/`)**
- [ ] `README.md` — what phase 11 is; the operating mode (coordinator runs on the host; the sandbox cannot reach the LAN); the run order (bootstrap → verify → inventory); the env contract (`ENGINE_HOST_IP` required, `ENGINE_PORT` default 8080, `KUBECONFIG`/k3s-config handling); the hygiene rules (env-gated address, masked output, no RFC1918 literals); the rollback note (k3s's uninstall script); the forward notes (phase 15's Bearer requirement from `api_key: true`; phase 15's ADR-001 Traefik hostNetwork install on the freed :80/:443; phase 20+ MetalLB).
- [ ] `bootstrap-k3s.sh` — pre-checks :80/:443/:6443 are free (legible per-port failure); installs k3s with `--disable=traefik --disable=servicelb` (skips with a message if k3s is already present); exports/points at the kubeconfig; installs helm if missing (the phase-3 recipe — a download, not a build); installs Flux v2.10.1 with the three extra components (the named inventory target — skip-able via env); prints a firewall reminder (the operator owns host firewall edits).
- [ ] `verify.sh` — the live-fire proof: dies with a usage message if `ENGINE_HOST_IP` is unset (no default, no fallback literal); anonymous `helm pull` of the published chart (the phase-10 publicness receipt); `helm upgrade --install chudmax-engine oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0 -n chudmax-releases --create-namespace --set endpoint.host=$ENGINE_HOST_IP`; asserts the EndpointSlice endpoint goes ready; runs `helm test`; runs **PROBE A** (an in-cluster curl pod → `http://chudmax-engine:8080/health` — the proof, create→wait→logs, never `--rm -i`) and **PROBE B** (the same pod shape against the address literal — the raw routing receipt), asserting 200 + the Strata body (`"status": "ok"`, `"service": "strata"`); on failure runs the ladder (node-side curl, pod-side IP probe with Host variants) and records 403 = reached-but-guarded vs refused/timeout = network; **every line of printed output is masked of `ENGINE_HOST_IP`** — receipts are public-safe by construction.
- [ ] `inventory-checklist.md` — the inventory sections with the exact commands and fill-in fields (public placeholders; the filled answers are the coordinator's receipt).

**CI validation (`.github/workflows/placement-validate.yml`; push-main/PR scoped to the kit)**
- [ ] `bash -n` on both scripts + shellcheck; a no-env `verify.sh` run asserting the fail-fast usage die (the cluster-free plumbing proof); `helm template` against the published OCI chart in both variants (endpoint set → the EndpointSlice renders; default → Service-only, asserted negative) + kubeconform v0.6.7 `-strict` on the renders; the RFC1918 hygiene grep over `k8s/placement/**` and the workflow file.

**The live-fire run (coordinator-executed, after the kit merges)**
- [ ] Bootstrap receipts (port checks, k3s version, nodes ready, flux components up) — recorded sanitized.
- [ ] `verify.sh` PASS receipt: PROBE A + PROBE B → 200 + the Strata body. If the ladder surfaces a 403 (the engine's Host guard wants the Service name in `STRATA_ALLOWED_HOSTS`), the finding is **escalated to the human** with the exact fix recorded — the agent never edits the engine's env.
- [ ] The inventory filled (sanitized) into this task dir; the full-fidelity copy (address, firewall specifics, kubeconfig location) lands in the private deployment record.

**Hygiene (hard)**
- [ ] No RFC1918 literal in any public file, receipt, or log line — `ENGINE_HOST_IP` is env-gated and masked in output; the kit and spec reference "the card's address"; screenshots (if any) cropped of addresses/URLs.
- [ ] The engine itself is never edited by the agent (its env, its install record — phase 14's gate; the k3s install on the host is the coordinator's own approved action).

**Flow**
- [ ] One PR in `chudmax-mcp`: the kit + `placement-validate.yml` + the small text flips (kind-smoke honest framing + umbrella README pointers now name the placement kit as the live-fire receipt source); text-only flips, no `templates/` edits, no chart re-publish.
- [ ] `mark_task_complete` after the coordinator's run receipts are recorded.

## Out of scope

- GitRepository / repo-sync / the umbrella (web + mcp pods) on the cluster — **phase 12**.
- The ADR-001 Traefik 43.0.0 Gateway API install (`hostNetwork: true`, on the freed :80/:443) — **phase 15**; the web→engine attach + the Bearer-auth integration (`api_key: true`) — **phase 15**.
- MetalLB / BGP — **phase 20+** promotion (Cozystack).
- mTLS, monitoring-stack placement — phases 12/15.
- Any engine-chart change or re-publish (template comments stay; no version bump).

## Open Questions

None — all five were answered at review (2026-11-29, `handoff-reported`; recorded in Preconditions): target = the single-node k3s on the host; mode = B (coordinator-run); same-host = yes (ufw active — the bootstrap opens the pod/service CIDR paths); namespace = `chudmax-releases`; engine pre-flight = verified live including the `Host: chudmax-engine:8080` shape.
