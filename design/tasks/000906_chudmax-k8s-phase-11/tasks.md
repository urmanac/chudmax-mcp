# Implementation Tasks: chudmax k8s phase 11 reach the host

## A. The placement kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-11/`)
- [x] `README.md` (**DONE** — mode/run-order/env-contract/hygiene/rollback + the forward notes; the verified-live facts recorded: both Host shapes admitted, `/v1/*` + `/metrics` Bearer-required)
- [x] `bootstrap-k3s.sh` (**DONE** — root + :80/:443/:6443 free-checks; k3s `--disable=traefik --disable=servicelb`; kubeconfig + node-Ready wait; **the ufw step opens the pod/service CIDRs DERIVED LIVE from the installed cluster** (env-overridable, no RFC1918 literals — k3s's defaults are what the review named) + `allow 6443/tcp`; helm v3.16.4 if missing; Flux v2.10.1 + the three extra components, skip-able via `SKIP_FLUX=1`; output masked by the generic RFC1918 filter)
- [x] `verify.sh` (**DONE** — the env gate dies with usage, exit 2; access receipt; direct pre-flight (the Strata body); anonymous `helm pull`; `helm upgrade --install` into `chudmax-releases`; EndpointSlice-ready retry; `helm test`; PROBE A (service name) + PROBE B (address literal) asserting 200 + `"status": "ok"` + `"service": "strata"`; the ladder (finding classes: 000/timeout → ufw paths, refused → not listening, 403 → escalate — expected dead per the review's verified-live Host receipt); **the mask filter on all output** (the address + the generic RFC1918 catch-all))
- [x] `inventory-checklist.md` (**DONE** — identity/CNI-honesty (flannel + the kube-router netpol truth + a default-deny behavioral check)/Flux/controllers/LB/ports/host-firewall/engine receipts + the forward-notes section)

## B. CI validation (`.github/workflows/placement-validate.yml`)
- [x] Workflow (**DONE** — the house shape; paths-scoped; bash -n + shellcheck v0.10.0 + the no-env fail-fast die + helm template vs the published OCI chart in both variants + kubeconform v0.6.7 `-strict` + the RFC1918 hygiene grep; every check **validated locally first**: shellcheck clean after one SC2015 fix, the no-env die exit 2 receipted, both template variants 5/5 kubeconform-strict valid, the anonymous OCI pull digest receipted)
- [ ] CI green on the PR; merge to `main` (**PR opened — awaiting CI**; the live-fire run starts after the merge)

## C. Text flips (ride the same PR — text only, no `templates/` edits, no chart re-publish)
- [x] (**DONE**) `k8s/umbrella/chudmax/kind-smoke.sh` honest framing (header + the run receipt) + `k8s/umbrella/chudmax/README.md` (the engine bullet) + `values.yaml` (the endpoint comment): the phase-11 pointers now name `k8s/placement/phase-11/` as the live-fire receipt source; kind-smoke re-parsed (`bash -n` OK); the remaining "phase 11" mentions in the repo are the new kit-pointing texts + the monitoring alert's unrelated model-placement numbering (left alone)

## D. The live-fire run (coordinator-executed, after the merge)
- [ ] Bootstrap on the host: port checks pass, k3s up (single node Ready, version receipted), helm + flux receipts (v2.10.1, the three extra components)
- [ ] `verify.sh` PASS: PROBE A + PROBE B → 200 + the Strata body; `helm test` green — the receipt records the route that won (Service-name and IP-literal shapes, the same-host DNAT narrative)
- [ ] If the ladder fires: the rung results + the finding class recorded (engine-env 403 → escalated to the human with the exact fix; network → routing/firewall finding for the operator); rerun to PASS
- [ ] The inventory checklist filled; the sanitized receipt lands in this task dir with labels; the full-fidelity copy (address, firewall specifics, kubeconfig location) goes to the private deployment record (owner-maintained)

## E. Close out
- [ ] Receipts verified complete (bootstrap, verify, inventory) and public-safe; `mark_task_complete`
