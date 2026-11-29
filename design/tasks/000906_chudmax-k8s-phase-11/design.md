# Design: chudmax k8s phase 11 reach the host

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

Phase 11 is the first live-fire cluster phase. The chart is done and published (`oci://ghcr.io/urmanac/chudmax-engine:0.1.0`, phase 10); the phase's engineering work is a **public-safe placement kit** in `urmanac/chudmax-mcp` (`k8s/placement/phase-11/`) that the **coordinator runs on the host** — because the CI sandbox cannot reach the private LAN (`verified-here`, probed 2026-11-29: curl exit 7, no kubeconfig, the sandbox sits on a TEST-NET fabric). The kit installs the pointer chart with the real address as an env-gated run-time value and proves a pod reaches the engine through the Service. Requirements in `requirements.md`; the phase-11 row lives in `kubernetes/phases.md` on the private source-of-truth repo.

## The operating mode (confirmed, `handoff-reported` 2026-11-29)

- The agent authors the kit + its CI validation; the kit merges to `main`.
- The coordinator executes on the host: `bootstrap-k3s.sh` → `verify.sh` → the inventory checklist.
- Receipts come back **already masked** (the verify script's output filter), land in this task dir sanitized, with the full-fidelity copy in the private deployment record.
- **The pod is the probe**: the proof never depends on the operator seat reaching the engine — only the kubeconfig path to the apiserver, which on a single-node k3s install is local to the host.

## Shape (live-fire path — the same-host case)

```
 the x86_64 host (one machine: k3s node AND the engine box)
 ┌──────────────────────────────────────────────────────────────┐
 │  k3s (single node; flannel; NO traefik, NO servicelb)        │
 │   ┌────────────────────────────────────┐                     │
 │   │ helm release: chudmax-engine       │   the engine (Strata)
 │   │   ns: chudmax-releases             │   0.0.0.0:8080
 │   │   Service: no selector, ClusterIP  │   GET /health → 200 (unauth)
 │   │     :8080, targetPort: http        │   body: {"status":"ok",
 │   │   EndpointSlice: addr=<node's LAN IP, the card's address>  │
 │   └────────────────────────────────────┘          "api_key":true,
 │              │ kube-proxy DNAT → the node's own IP:8080     │
 │              ▼   (the same-host hairpin kind never rehearsed)│
 │   PROBE A pod: curl http://chudmax-engine:8080/health        │
 │                → 200 + "service":"strata"   ← THE PROOF      │
 │   PROBE B pod: curl http://<addr-literal>:8080/health        │
 │                → 200        (the raw routing receipt)        │
 └──────────────────────────────────────────────────────────────┘
   :80/:443/:6443 free at bootstrap → ADR-001 Traefik Gateway API
   (hostNetwork) installs here in phase 15; MetalLB deferred to 20+
```

Same-host routing notes the kit is designed around:

- kube-proxy DNATs the ClusterIP to the EndpointSlice address — **the node's own LAN IP**, a local destination, so the hairpin is ordinary local delivery; the classic frictions are the host **firewall's INPUT chain on :8080 from the pod CIDR** (flannel interfaces) and **rp_filter** on the flannel paths. PROBE B (IP-literal, direct) vs PROBE A (Service name) distinguishes kube-proxy-layer problems from raw pod→host routing problems; the node-side curl distinguishes pod-side from host-side.
- The Host header travels through DNAT unchanged (the phase-6 lesson): PROBE A sends `Host: chudmax-engine:8080` (short service name — the shape the phase-6 mock receipt proved Strata admits); PROBE B sends the IP literal (the shape the coordinator's direct curl and the monitoring note both verified as admitted). A 403 on either is an **engine-env finding** (its `STRATA_ALLOWED_HOSTS`), escalated to the human — never "fixed" as if it were network.

## The kit (`k8s/placement/phase-11/`)

```
k8s/placement/phase-11/
  README.md               the guide: mode, run order, env contract, hygiene,
                          rollback (k3s uninstall script), forward notes
  bootstrap-k3s.sh        the host bootstrap (run once, by the coordinator)
  verify.sh               the live-fire proof (rerunnable; masked output)
  inventory-checklist.md  the inventory commands + fill-in fields
.github/workflows/placement-validate.yml   the CI (no cluster; plumbing proofs)
```

### `bootstrap-k3s.sh`

1. **Port pre-checks**: `ss -ltn` must show :80, :443, :6443 free — fail legibly per port naming the conflict, else print the receipt.
2. **k3s install**: `curl -sfL https://get.k3s.io | sh -s - server --disable=traefik --disable=servicelb` (current stable channel; the version is receipted; if a k3s binary already exists, print that the disables apply at first install and continue). Print the uninstall-script path (the rollback story).
3. **Kubeconfig**: point at `/etc/rancher/k3s/k3s.yaml` (or honor a preset `KUBECONFIG`); `kubectl get nodes` → Ready is the receipt.
4. **helm** (if missing): the phase-3 recipe — the get.helm.sh tarball, `--strip-components=1` into `/usr/local/bin` (a download, not a build).
5. **Flux v2.10.1** (skip-able, `SKIP_FLUX=1`): the flux CLI pinned `v2.10.1` (github release tarball) + `flux install -v v2.10.1 --components-extra=source-watcher,image-reflector-controller,image-automation-controller` — the phase-5 rehearsal's exact install shape, now for real. GitRepository/repo-sync objects are NOT applied (phase 12); idle controllers are harmless.
6. **Firewall reminder**: print the honest note — the host's firewall is the operator's domain; the checks that matter live in the verify ladder.

### `verify.sh` (rerunnable — the ladder's iteration loop)

```
0. env gate: ENGINE_HOST_IP required (die with usage; no default, no fallback
   literal); ENGINE_PORT=${ENGINE_PORT:-8080}; KUBECONFIG honored or k3s default
1. access receipt: kubectl version/current-context/nodes (masked output)
2. pre-flight: direct curl to the address → 200 + the Strata body
   (engine-up proof independent of k8s; if down, phase 11 waits on the engine)
3. anonymous `helm pull oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0`
   (the phase-10 publicness receipt, re-proven live)
4. `helm upgrade --install chudmax-engine … -n chudmax-releases
   --create-namespace --set endpoint.host="$ENGINE_HOST_IP"`  (upgrade --install
   makes reruns and ladder iterations non-destructive)
5. pointer assert: retry loop — the EndpointSlice exists, the endpoint reports
   ready (masked)
6. `helm test chudmax-engine -n chudmax-releases` (the chart's own hook)
7. PROBE A: a curl pod → http://chudmax-engine:8080/health
   (create → wait → `kubectl logs`; never `--rm -i` — the attach race loses
   fast curls) → 200 + `"status": "ok"` + `"service": "strata"`
8. PROBE B: same pod shape → the address literal (IP-literal Host, the
   verified-admitted shape) → 200 (the raw routing receipt)
9. on any failure: the ladder — node-side curl; PROBE B variants with explicit
   Host headers; each rung's status recorded (403 = reached-but-guarded →
   engine-env finding, escalate; refused/timeout = network → routing/firewall
   finding, escalate) — then exit nonzero with diagnostics
ALL output: piped through the mask filter (the address → `<ENGINE-HOST-IP>`)
   before printing — receipts are public-safe by construction
```

### `inventory-checklist.md` (the card's third gate)

| Section | Command/field | Why later phases care |
|---|---|---|
| Identity | k3s version receipted by bootstrap; kernel; node arch (x86_64) | phase-12 pins reference this |
| CNI | flannel (k3s default) + **the embedded kube-router netpol controller's enforcement state — honestly** (flannel itself does not enforce) | phase-12 policy shape; the mcp chart's `apiServer.mode: auto` resolves either way |
| Flux | v2.10.1 + the three extra components (post-install `flux get kustomizations`-shaped receipts) | phase 12 wires GitRepository/repo-sync against this exact base |
| Controllers | Traefik **ABSENT** (the disable), servicelb **ABSENT**, local-path-provisioner, metrics-server, coredns | phase 15 installs ADR-001 Traefik; no LB exists by design |
| LoadBalancer | none (klipper-lb disabled; MetalLB deferred to phase 20+ BGP) | the promotion context |
| Ports | :80/:443/:6443 free-check receipts | phase 15's hostNetwork Gateway claim on :80/:443 |
| Host firewall | the operator's answer (ufw/nftables state re :8080 from the pod CIDR) — full specifics private | explains any ladder timeout |
| Engine | PROBE A/B receipts, the body assertion, the Host-shape findings | the receipt of record for "reach the host" |

## Values and kubeconfig hygiene

- The address enters **only** via `ENGINE_HOST_IP` at run time (die-with-usage when unset — no default, no baked literal: the phase-6 hygiene-grep rule, "compute at runtime or die with diagnostics"). `ENGINE_PORT` defaults 8080.
- The verify script's **mask filter** rewrites the address to `<ENGINE-HOST-IP>` in every printed/tee'd line — `kubectl get endpointslice -o wide`, probe logs, everything. What a receipt may carry: versions, names, pass/fail, the route narrative, masked endpoints. What it may not: any RFC1918 dotted quad, any kubeconfig content, any server URL.
- The kubeconfig lives on the host (or wherever the coordinator keeps it); it is never copied into any repo; the kit reads `KUBECONFIG` or the k3s default path.

## Key decisions

1. **Engine chart only — no umbrella.** One pod must reach the engine; the hook + probe pods are those pods. The umbrella brings web + mcp whose fetcher waits on an ExternalArtifact only phase 12 creates — scope creep with zero proof value.
2. **The kit is the deliverable; the coordinator is the hands.** The sandbox's TEST-NET isolation makes agent-run live-fire impossible without infrastructure the human hasn't offered; the coordinator's guidance settles the split. The runbook and the receipt shapes stay identical to what an agent-run would have produced (mode-agnostic by construction).
3. **Same-host hairpin is THE scenario — designed for, not feared.** k3s on the engine box means the EndpointSlice names the node's own IP. The two-probe receipt (Service name + IP literal) plus the node-side rung separates kube-proxy, raw-routing, and guard findings cleanly. This is the one shape kind never rehearsed — the run converts the `speculation` into evidence.
4. **Env-gated address + masked output = public-safe by construction.** `ENGINE_HOST_IP` with a die-with-usage gate (no fallback literal — the kind-smoke lesson) and a mask filter on all output mean the kit's receipts can be pasted into the public task dir without a manual redaction pass that might slip.
5. **`helm upgrade --install`, release `chudmax-engine`, ns `chudmax-releases`** — rerunnable (the ladder iterates), and the in-cluster name matches the umbrella's `fullnameOverride` (`chudmax-engine`), so later surfaces keep the same Service name.
6. **The k3s disables are phase-15 provisioning, not phase-11 scope.** `--disable=traefik --disable=servicelb` keeps :80/:443 free for the ADR-001 Traefik 43.0.0 Gateway API (`hostNetwork: true`) install — a later phase claims them; the inventory receipts the free ports. No MetalLB until 20+ BGP.
7. **The engine's `api_key: true` is a recorded forward input, never patched here.** `/health` unauthenticated (the phase's proof needs no secret); `/v1/*` and `/metrics` Bearer-required (phase 15's web attach + ServiceMonitor relabeling input). The box is not edited by the agent — the k3s install is the coordinator's own approved action; the phase-14 install-record edit remains its own gate.
8. **Flux v2.10.1 + extras installs in the bootstrap (skip-able); the proof is Flux-independent.** The named inventory target becomes the cluster's state; phase 12's wiring (GitRepository, repo-sync, the umbrella) starts from controllers already up. Idle controllers are harmless.
9. **CNI honesty in the inventory.** Flannel (k3s default) does not enforce NetworkPolicy itself; k3s's embedded kube-router netpol controller is the enforcement path. The inventory records what is ACTUALLY enforced — the phase-12 policy design reads this before trusting any policy shape.
10. **One PR, text-only ripple, no re-publish.** The kit + `placement-validate.yml` + the small text flips (kind-smoke's honest framing and the umbrella README/values pointers now name `k8s/placement/phase-11/` as the live-fire receipt source) land together; no chart `templates/` change, so no chart re-publish.

## Sequencing

1. The kit + CI (agent): scripts, checklist, README, workflow — the PR merges to `main`.
2. The coordinator runs on the host: bootstrap → verify (PASS, or ladder findings escalated) → inventory.
3. Receipts land in this task dir (sanitized, labeled) + the private deployment record (full-fidelity).
4. `mark_task_complete` after the receipts.

## Implementation notes (2026-11-29, the implementation session)

- **All five review answers landed in the kit.** The operative deltas from the approved design: (a) **ufw is active on the host** — the bootstrap adds `allow 6443/tcp` + `allow from <pod-CIDR> to any` + `allow from <service-CIDR> to any` (the k3s-documented recipe; the CIDR literals are derived LIVE — the node's `podCIDR` and the `kubernetes` Service ClusterIP's /16 network — so no RFC1918 literal is committed while the review's named defaults still apply); (b) the Service-name Host shape is **verified-live admitted** (the review ran `Host: chudmax-engine:8080` → 200) — the ladder's 403 branch is expected dead and labeled as such; (c) namespace/release confirmed; (d) mode B confirmed — the coordinator runs from the LAN workstation.
- **The ladder's verdict mechanism is proven, not assumed:** tested locally — `curl -fsS -w 'HTTP:%{http_code}'` on an HTTP error STILL writes the write-out (`HTTP:404` observed, exit 22) — so the probe pods' logs carry the status code on guarded/refused paths too, and the finding classes (000/timeout vs refused vs 403) are real distinctions, not guesses.
- **Shellcheck clean required one fix:** `[ -n A ] && [ -n B ] || die` (SC2015) → an explicit `if [ -z ] || [ -z ]; then die; fi`. Shellcheck v0.10.0 (the koalaman static binary, the CI shape) now exits clean on both scripts.
- **The sandbox is non-root (uid 1000)** — helm/kubeconform installed to `/tmp` for the local validation (the CI runner installs to `/usr/local/bin` fine); the bootstrap targets the host where the coordinator runs it with sudo.
- **Fresh anonymous-pull receipt (2026-11-29, from the sandbox):** `helm pull`/`helm template` off `oci://ghcr.io/urmanac/chudmax-engine:0.1.0` succeeded with no login — digest `bd1f1f88c87c63bc0841511e7b11d3edef88b6122e996f1a334f4b05b3aa1389` — phase-10's publicness holds from a second vantage point.
- **The generic RFC1918 masker beats per-variable masking:** the verify script masks `ENGINE_HOST_IP` explicitly AND any RFC1918 dotted quad (bare or /CIDR) in every printed line — node IPs, endpoint IPs, ufw rules all come out `<RFC1918>`; the receipts are paste-safe by construction. The bootstrap uses the same generic filter (it never handles the engine's address).
- **The monitor's "phase 11+" alert text is a DIFFERENT phase numbering** (model placement on the engine — the monitoring card's own sequence): left untouched; only the pointer-address texts were flipped.

## Implementation notes — the live-fire receipts (2026-11-28, the coordinator's run)

- **The phase's gate is passed**: the full receipt lives in this dir's `receipts.md` (sanitized, `verified-here`). Headlines: the same-host DNAT hairpin **passed on the first attempt with zero ladder rungs** — the shape kind never rehearsed is now evidence; PROBE A (the rendered Service name) and PROBE B (the address literal) both 200 with the real Strata body; `helm test --logs` Succeeded in 4s.
- **The naming discovery (a kit fix rode it):** the engine chart's helper renders `<release>-<chartname>` with NO contains-shortcut — a standalone release named `chudmax-engine` rendered the Service as `chudmax-engine-chudmax-engine` (the coordinator's PROBE A dialed exactly that name — and passed). `verify.sh` now pins `--set fullnameOverride=$RELEASE` so reruns converge to the stable `chudmax-engine` name — the umbrella's `engine.fullnameOverride` convention — and the upgrade deletes the doubled-name objects on convergence (commit `c113ebd`). Future agents: on ANY standalone install of this chart, set `fullnameOverride` or expect the doubled name.
- **The honest NetworkPolicy finding (phase 12/17 — the run's most load-bearing discovery):** a `default-deny-egress` NetworkPolicy (podSelector: {}, policyTypes [Egress]) in a scratch namespace did NOT block pod→host-IP egress (the curl to the host LAN IP :8080 still returned 200). Do not assume NetworkPolicy isolation toward host-network services on this k3s/flannel/kube-router shape; the phase-12 policy design must re-prove isolation behaviorally, not assume it.
- **Inventory facts now evidence:** Gateway API CRDs (v1/v1beta1 incl. listenersets) were ALREADY on the host (phase 15's Traefik install needs no CRD fetch); the coordinator's ufw recipe also opened :80/:443 (phase 15's claim is pre-wired); flux-system absent as designed; zero LoadBalancer Services; StorageClass local-path default (Delete / WaitForFirstConsumer).
- **The engine body receipt (forward input for phase 15):** `max_context: 81920`, `model: inkling-2-mini-sq-10`, `family: inkling2`, `images: true`, `api_key: true`, `image_generation: false`, `loaded: true`, `service: strata` — the model identity and the Bearer gating are now receipted facts, not assumptions.

## Notes for future agents (learnings)

- **Sandbox network position** (`verified-here`, 2026-11-29): TEST-NET fabric, no route to the engine's LAN, no kubeconfig — the placement-kit split (agent authors, coordinator runs) is the standing pattern for every LAN-touching phase (12–17 included, until a reachable path is offered).
- **Confirmed engine facts** (`handoff-reported`, 2026-11-29): Strata on `0.0.0.0:8080`; `GET /health` → 200 unauthenticated, body `{"status": "ok", "api_key": true, "loaded": true, "service": "strata"}`; **`/v1/*` + `/metrics` require Bearer** (phase 15's ServiceMonitor + web-attach input — do not rediscover this).
- **The same-host hairpin** is the scenario to watch: host-firewall INPUT on the engine port from the pod CIDR, rp_filter on flannel paths, kube-proxy local-DNAT. PROBE A (service name) vs PROBE B (IP literal) vs the node-side curl is the diagnostic triangle.
- **Phase-6 probe lessons transfer verbatim**: explicit Host headers on IP-literal probes; `kubectl run --rm -i` loses fast containers' stdout (create, wait, then `kubectl logs`); `curl -sS -w '%{http_code}'` so failures are visible in logs.
- **Masking is part of the script, not a review step** — the mask filter makes receipts paste-safe; manual redaction eventually slips.
- **k3s specifics**: `--disable=traefik --disable=servicelb` applies at first install; the uninstall script is the rollback; the kubeconfig default is `/etc/rancher/k3s/k3s.yaml`; `k3s kubectl` exists as a shim but the kit honors `KUBECONFIG` + plain kubectl.
- **House CI patterns to copy**: `bash -n` + kubeconform v0.6.7 (yannh tarball) + `azure/setup-helm@v4` (v3.16.4) + the RFC1918 hygiene grep; workflows carry explanatory header comments and paths-scoped triggers.
- **helm is not preinstalled in the sandbox** (kubectl is) — the phase-3 recipe installs it (get.helm.sh tarball; `tar -C /usr/local --strip-components=1` then move the binary into `/usr/local/bin`).
- **Labels vocabulary** (`chudmax/AGENTS.md`): `verified-here` / `handoff-reported` / `speculation` — the coordinator's run converts this spec's `speculation` items (hairpin behavior, the Service-name Host shape against the real engine) into evidence.
