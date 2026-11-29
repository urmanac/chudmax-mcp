# Implementation Tasks: chudmax k8s phase 11 reach the host

## A. Human gates (the block — confirm before the run)
- [ ] Gate 1: the human names the first cluster and confirms the target (the approved k3s-lab candidate per the 2026-11-26 note, or another)
- [ ] Gate 2: the human grants access — a kubeconfig working from the chosen operator seat (sandbox path if Mode A is arranged, else the human's LAN seat = Mode B); the operating mode is recorded on the receipt
- [ ] Gate 3: the human acknowledges the inventory template (design §Inventory) — the walk executes during the run

## B. Runbook + templates (agent; placeholders only, startable before the gates)
- [ ] Author the phase-11 runbook (design §The runbook: access receipt → pre-flight → anonymous `helm pull` → install with `--set endpoint.host=<CARD-ADDRESS>` → EndpointSlice/endpoint-ready check → `helm test`), mode-agnostic, addresses as placeholders
- [ ] Author the inventory template with one query per section (identity, CNI, Flux, controllers, LoadBalancer, storage, engine reachability) and its sanitization rules (strip server URLs/addresses before recording)
- [ ] Record the receipts' shape in this task dir: install receipt, test receipt, ladder receipt (if any), inventory receipt — each labeled (`verified-here`/`handoff-reported`/`speculation`), sanitized

## C. Live-fire run (after the gates)
- [ ] Access receipt: `kubectl version` + current-context + `get nodes -o wide` from the operator seat (sanitized)
- [ ] Pre-flight: direct `curl /health` to the card's address → 200 (if not, phase 11 waits on the engine — the box is never edited)
- [ ] Anonymous `helm pull oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0` (re-proves phase-10 publicness)
- [ ] `helm install chudmax-engine … --namespace chudmax-releases --create-namespace --set endpoint.host=<CARD-ADDRESS>` — the address enters only here; never echoed, never committed
- [ ] Assert the pointer is wired: EndpointSlice present with the endpoint ready (`kubectl -n chudmax-releases get service,endpointslice -o wide`, redacted)
- [ ] `helm test chudmax-engine -n chudmax-releases` → the hook's `/health` curl → **200** (the phase's proof)
- [ ] If not 200: run the ladder (engine direct → node-side → in-cluster debug pod with explicit Host variants; `kubectl run` + `kubectl logs`, never `--rm -i`); record the rung that won and the finding (403 = engine guard env, refused/timeout = network) — the receipt names the route that won

## D. Inventory walk (the card's third gate)
- [ ] Fill the inventory template from the live cluster: k8s version, node(s) + arch, CNI + policy enforcement, Flux presence/version (absence recorded as a fact), Traefik version + Gateway API CRDs/GatewayClass state, servicelb/klipper-lb, local-path, metrics-server, coredns, LoadBalancer state (MetalLB absent per the note), storage classes
- [ ] Record whether the k3s node shares the host with the engine (the hairpin question — affects the receipt's route description)

## E. Receipts and ripple
- [ ] Sanitized receipts filed in this task dir; the full-fidelity copy (address, kubeconfig location, inventory specifics) flagged for the private deployment record (owner-maintained)
- [ ] Optional (review's call) small doc-flip PR in `chudmax-mcp`: the kind-smoke honest framing + umbrella README pointers flip to receipted reality — text only, **no `templates/` edits, no chart re-publish**
- [ ] `mark_task_complete` after the live-fire + inventory receipts are recorded
