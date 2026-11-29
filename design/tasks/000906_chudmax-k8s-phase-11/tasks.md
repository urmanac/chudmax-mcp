# Implementation Tasks: chudmax k8s phase 11 reach the host

## A. The placement kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-11/`)
- [ ] `README.md` — what phase 11 is; the operating mode (the coordinator runs on the host; the CI sandbox cannot reach the LAN — `verified-here`); run order (bootstrap → verify → inventory); env contract (`ENGINE_HOST_IP` required with die-with-usage, `ENGINE_PORT` default 8080, `KUBECONFIG`/k3s-config handling); hygiene rules (env-gated address, masked output, no RFC1918 literals); the k3s-uninstall rollback note; forward notes (phase 15: Bearer auth on `/v1/*` + `/metrics` from the observed `api_key: true`, the ADR-001 Traefik hostNetwork install on the freed :80/:443; phase 20+: MetalLB/BGP)
- [ ] `bootstrap-k3s.sh` — :80/:443/:6443 free-checks with legible per-port failure; k3s install `--disable=traefik --disable=servicelb` (existing-k3s message; uninstall-script path printed); kubeconfig wiring (`KUBECONFIG` honored, else `/etc/rancher/k3s/k3s.yaml`); helm install if missing (the phase-3 recipe); Flux v2.10.1 + `--components-extra=source-watcher,image-reflector-controller,image-automation-controller` (skip-able via `SKIP_FLUX=1`; no GitRepository/repo-sync objects — phase 12); the firewall-ownership reminder
- [ ] `verify.sh` — the env gate (die with usage when `ENGINE_HOST_IP` unset; no default/fallback literal); access receipt; direct pre-flight curl (200 + the Strata body); anonymous `helm pull` of the published chart; `helm upgrade --install chudmax-engine oci://ghcr.io/urmanac/chudmax-engine --version 0.1.0 -n chudmax-releases --create-namespace --set endpoint.host=$ENGINE_HOST_IP`; EndpointSlice-ready retry assert; `helm test`; PROBE A (service-name curl pod, create→wait→logs, never `--rm -i`) and PROBE B (address-literal curl pod) asserting 200 + `"status": "ok"` + `"service": "strata"`; the failure ladder (node-side curl, Host-variant pod probes; 403 = engine-env finding to escalate, refused/timeout = network finding) with nonzero exit + diagnostics; **the mask filter on ALL printed output** (address → `<ENGINE-HOST-IP>`)
- [ ] `inventory-checklist.md` — the sections with exact commands + fill-in fields: k3s version/kernel/arch; CNI (flannel) + the kube-router netpol enforcement state honestly; Flux v2.10.1 + the three extra components; controllers (Traefik/servicelb ABSENT by the disables; local-path, metrics-server, coredns present); LoadBalancer state (none; MetalLB deferred 20+); the :80/:443/:6443 free-check receipts; host-firewall answer (full specifics private); the engine PROBE A/B receipts

## B. CI validation (`.github/workflows/placement-validate.yml`)
- [ ] Workflow with the house shape (header comment, paths-scoped push-main/PR on `k8s/placement/**` + the workflow file): `bash -n` on both scripts; shellcheck on both scripts; a no-env `verify.sh` run asserting the fail-fast usage die (the cluster-free plumbing proof); `helm template` against the published OCI chart in both variants (endpoint set → the EndpointSlice renders; default → Service-only, asserted negative) + kubeconform v0.6.7 `-strict` on the renders; the RFC1918 hygiene grep over `k8s/placement/**` and the workflow file
- [ ] CI green on the PR; merge to `main`

## C. Text flips (ride the same PR — text only, no `templates/` edits, no chart re-publish)
- [ ] `k8s/umbrella/chudmax/kind-smoke.sh` honest framing + `k8s/umbrella/chudmax/README.md` + `values.yaml` comments: the phase-11 pointers now name `k8s/placement/phase-11/` as the live-fire receipt source (forward-pointing until the run; the receipts then land in the spec task dir)

## D. The live-fire run (coordinator-executed, after the merge)
- [ ] Bootstrap on the host: port checks pass, k3s up (single node Ready, version receipted), helm + flux receipts (v2.10.1, the three extra components)
- [ ] `verify.sh` PASS: PROBE A + PROBE B → 200 + the Strata body; `helm test` green — the receipt records the route that won (Service-name and IP-literal shapes, the same-host DNAT narrative)
- [ ] If the ladder fires: the rung results + the finding class recorded (engine-env 403 → escalated to the human with the exact fix; network → routing/firewall finding for the operator); rerun to PASS
- [ ] The inventory checklist filled; the sanitized receipt lands in this task dir with labels; the full-fidelity copy (address, firewall specifics, kubeconfig location) goes to the private deployment record (owner-maintained)

## E. Close out
- [ ] Receipts verified complete (bootstrap, verify, inventory) and public-safe; `mark_task_complete`
