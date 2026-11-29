# Design: chudmax k8s phase 11 reach the host

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

Phase 11 is the first live-fire cluster phase: install the published engine pointer chart on the human-named cluster with the real address as installer-supplied values, run the same `helm test` hook phase 6 rehearsed on kind, and walk the platform inventory. No new logic — the chart is done and published (`oci://ghcr.io/urmanac/chudmax-engine:0.1.0`). Requirements in `requirements.md`; the phase-11 row lives in `kubernetes/phases.md` on the private source-of-truth repo; the approved fast-path target is the unnamed local k3s instance (2026-11-26 note, `handoff-reported`).

## The constraint that shapes the design

**The implementing sandbox cannot reach the LAN** (`verified-here`, 2026-11-29): it sits on a TEST-NET (192.0.2.0/24) with no route to 10.17.x.x — `curl` to the card's address exits 7 immediately, and no kubeconfig exists in the sandbox. Two operating modes follow; the runbook is written mode-agnostic so receipts are comparable:

- **Mode A — agent-run** (the card's intent, "grants access"): only if the human arranges a sandbox-reachable path to the k3s apiserver (relay/tunnel/proxy — the same way git origins are proxied today). The agent runs helm/kubectl from the sandbox and records receipts directly.
- **Mode B — human-run** (the guaranteed fallback, and the likely mode): the agent authors the runbook + receipt templates; the human executes from a LAN-attached seat and pastes outputs back; the agent reviews, labels and files the receipts.

Design rule: **the pod is the probe.** The sandbox/operator seat never needs to reach the engine directly for the proof — only the apiserver — because the hook pod dials the endpoint from inside the cluster. Direct engine curls are diagnostics (ladder rung 1), not the proof.

## Shape (live-fire path)

```
 k3s node (the lab, LAN)                    GPU host (the engine box, untouched)
 ┌─────────────────────────────────┐        ┌────────────────────────────┐
 │  helm release: chudmax-engine   │        │  the engine (Strata)       │
 │   ns: chudmax-releases          │        │   :8080 /health 200        │
 │   ┌───────────────────────────┐ │        └──────────▲─────────────────┘
 │   │ Service: no selector      │ │                   │
 │   │   ClusterIP :8080         │ │  kube-proxy DNAT  │ endpoint.port 8080
 │   │   targetPort: http (named)│ │───────────────────┘ (the card's address,
 │   │ EndpointSlice: addr=<card>│ │                    never printed here)
 │   └───────────────────────────┘ │
 │   test hook pod (curl) ─────────┼──► Service ──► EndpointSlice ──► engine
 │      /health → 200 = THE PROOF  │     (Host header: the Service DNS name)
 └─────────────────────────────────┘
```

Notes on the path:

- **No LoadBalancer, no ingress, no MetalLB** — a pod dials a ClusterIP; kube-proxy DNATs to the EndpointSlice's external IP. The k3s note's "without MetalLB" changes nothing for this phase. The hostNetwork Traefik Gateway API config is **inventory** (phase 15's exposure path), not phase-11 machinery.
- **The Host header** travels unchanged through DNAT (phase-6 lesson): the hook's curl sends `chudmax-engine:8080` — the exact shape the phase-6 mock receipt proved Strata admits. If the real engine 403s anyway, that is a **finding about the engine's env** (its `STRATA_ALLOWED_HOSTS`), not about the network — the ladder separates them.
- **Same-host caveat** (open question 3): if the k3s node IS the GPU host, the DNAT targets the node's own LAN IP — a hairpin kind never rehearsed. kube-router/flannel normally handle it; the ladder's node-side curl is the disambiguator (node reaches the engine but a pod does not ⇒ hairpin/masquerade issue on that CNI).

## The runbook (mode-agnostic; placeholders in `<ANGLE_BRACKETS>`, sanitized on recording)

```
# 0. Access receipt (sanitized — no server URLs)
kubectl version --short=true ; kubectl config current-context ; kubectl get nodes -o wide

# 1. Pre-flight (operator seat or node): is the engine up, independent of k8s?
curl -fsS --max-time 5 http://<CARD-ADDRESS>:8080/health        # expect 200 (IP-literal Host is admitted)

# 2. Anonymous chart pull (re-proves phase-10 publicness)
helm pull oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0

# 3. Install — the address enters here, never echoed, never committed
helm install chudmax-engine oci://ghcr.io/urmanac/chudmax-engine \
  --version 0.1.0 --namespace chudmax-releases --create-namespace \
  --set endpoint.host=<CARD-ADDRESS> --set endpoint.port=8080

# 4. Pointer wired?
kubectl -n chudmax-releases get service,endpointslice -o wide   # endpoint ready=true (redact addr on record)

# 5. THE PROOF
helm test chudmax-engine -n chudmax-releases                    # hook curls /health through the Service → 200

# 6. Inventory walk (the template below) — kubectl/flux/helm queries, outputs pasted sanitized
```

## The probe ladder (only if step 5 ≠ 200; the receipt records the rung that won)

1. **Rung 1 — engine up?** operator-seat or node curl direct to the card address → 200? (No ⇒ engine/firewall problem; phase 11 waits on the engine. The box is not edited.)
2. **Rung 2 — node reaches it?** on the k3s node: `curl` the card address (No ⇒ node→LAN firewall/switching finding for the human).
3. **Rung 3 — pod reaches the IP?** a debug pod (`kubectl run` + `kubectl logs`, never `--rm -i` — the attach race loses fast curls) curling `http://<CARD-ADDRESS>:8080/health` directly, then with `-H 'Host: chudmax-engine'`: 200 ⇒ kube-proxy/Service layer is the problem; 403 ⇒ network fine, the engine's Host guard wants the Service name admitted (an engine-env finding, recorded); refused/timeout ⇒ pod→LAN blocked.
4. Every rung's status code is recorded; **the receipt names the route that won**, mirroring the kind-smoke receipt's convention.

## The inventory template (the card's third gate)

Filled once, receipted sanitized; the full-fidelity copy goes to the private deployment record. Sections, each one a `kubectl`/`flux`/`helm` query in the runbook:

| Section | What it records | Why later phases care |
|---|---|---|
| Identity | human-given cluster name, context, `kubectl version`, nodes + **arch** | multi-arch pulls are proven; phase-12 pins reference this |
| CNI | which CNI, NetworkPolicy enforced? | phase-12 policies shape (the mcp chart's `apiServer.mode: auto` resolves either way) |
| Flux | installed? version? components? (**absence is a fact**) | phase 12 installs/upgrades against this exact base |
| Controllers | Traefik version, Gateway API CRDs + GatewayClass state, servicelb/klipper-lb, local-path, metrics-server, coredns | phase 15's hostNetwork Gateway exposure; the mirror's traefik chart pin |
| LoadBalancer | MetalLB absent (per the note); what exists instead | phase 20+ promotion context |
| Storage | storage classes | any PVC needs, later |
| Engine | the run's reachability facts (rung results, hook status) | the receipt of record for "reach the host" |

## Values and kubeconfig hygiene

- The address enters via `--set endpoint.host=<CARD-ADDRESS>` (or an untracked values file on the operator seat) — **never committed to any repo**, never echoed into receipts; `helm get values` shows it only inside the cluster's trust boundary. Public receipts reference "the card's address".
- The kubeconfig lives where the human puts it (their seat, or a sandbox path if Mode A is arranged); it is never copied into any repo; receipts strip server URLs (`kubectl version` output is safe; `kubectl cluster-info` is not — don't paste it raw).
- Screenshots, if any, are cropped of addresses/URLs before landing in the task dir.

## Key decisions

1. **Engine chart only — no umbrella.** The phase's goal is one pod reaching the engine; the hook pod is that pod. The umbrella brings web + mcp whose fetcher waits on an ExternalArtifact that only exists after phase-12's repo-sync wiring — scope creep with zero proof value. Phase 12 installs the stack.
2. **Install from the published OCI chart, not a checkout** — the live-fire doubles as the strongest phase-10 receipt (anonymous `helm pull` → install → test, end to end). Version pinned `0.1.0`.
3. **`chudmax-releases` namespace, release name `chudmax-engine`** — the repo-sync README's release-namespace convention plus the umbrella's `fullnameOverride` name, so the Service's in-cluster name is identical whichever surface later installs it (`chudmax-engine.chudmax-releases.svc:8080`).
4. **The runbook is mode-agnostic; the pod is the probe.** Mode A vs B changes only who types; the command sequence, assertions and receipt shapes are byte-identical, so the inventory and ladder findings are comparable regardless of seat.
5. **The ladder separates guard from network before anything is "fixed"** — the phase-6 Host-guard mask lesson applied to live fire: 403 is a reached-engine finding (record it, do not "fix" the network that is not broken); refused/timeout is a route finding.
6. **No box edits** — the cross-cutting rule holds: the engine host is read (pre-flight curl) never written; the install-record edit is phase 14's, the route decision is phase 15's.
7. **Receipts: sanitized here, full-fidelity privately.** This task dir carries the labels-vocabulary receipts with addresses/URLs redacted; the owner maintains the full-fidelity deployment record (real address, kubeconfig location, inventory specifics) in the private source-of-truth repo.
8. **Doc ripple is one small optional PR, chart-templates untouched** — the kind-smoke honest framing and umbrella README pointers flip to receipted reality without touching any `templates/` file, so no chart re-publish is triggered.

## Sequencing

1. Human gates 1–2 (name, kubeconfig) — the block; gate 3 rides the run.
2. Runbook + inventory template authored (agent; can start immediately — placeholders only).
3. Live-fire: pre-flight → install → pointer check → `helm test` → (ladder if needed) → receipt.
4. Inventory walk → receipt.
5. Optional doc-flip PR; close-out (`mark_task_complete` after the receipts are recorded).

## Notes for future agents (learnings)

- **Sandbox network position** (`verified-here`, 2026-11-29): TEST-NET 192.0.2.0/24, no LAN route, no kubeconfig — any "the agent reaches the cluster" assumption needs a human-arranged path first. Probe before promising.
- **The pointer path needs nothing from the platform** — no LB, no ingress, no CRDs. If a live-fire install fails on platform grounds, suspect helm/kubectl plumbing (kubeconfig, versions) before the platform.
- **The phase-6 probe lessons transfer verbatim**: explicit Host headers on IP-literal probes; `kubectl run --rm -i` loses fast containers' stdout (create, wait, then `kubectl logs`); `curl -sS -w '%{http_code}'` so failures are visible in logs.
- **The engine is Strata** (`handoff-reported`, monitoring card): `GET /health` exists, the guard admits IP-literal Hosts, and the hook's Service-DNS Host shape passed against the phase-6 mock. A live 403 names `STRATA_ALLOWED_HOSTS` — an engine-env finding, recorded not patched (the box is untouched).
- **Same-host hairpin is the one unrehearsed shape** — if k3s shares the engine box, watch for it in the ladder (rung 2 vs rung 3 divergence).
- **Receipt redaction is part of the runbook, not an afterthought** — strip addresses/URLs before pasting; the sanitized/full-fidelity split matches every prior phase's public-mirror convention.
- **Labels vocabulary** (`chudmax/AGENTS.md`): `verified-here` / `handoff-reported` / `speculation` — the live-fire run converts this spec's `speculation` items (hairpin, real-engine guard behavior) into evidence.
- **helm is not preinstalled in the sandbox** (kubectl is) — the phase-3 recipe installs it (get.helm.sh tarball; `tar -C /usr/local --strip-components=1` then move the binary into `/usr/local/bin`).
