# Implementation Tasks: chudmax k8s phase 11 reach the host

## A. The placement kit (`urmanac/chudmax-mcp` → `k8s/placement/phase-11/`)
- [x] `README.md` (**DONE** — mode/run-order/env-contract/hygiene/rollback + the forward notes; the verified-live facts recorded: both Host shapes admitted, `/v1/*` + `/metrics` Bearer-required)
- [x] `bootstrap-k3s.sh` (**DONE** — root + :80/:443/:6443 free-checks; k3s `--disable=traefik --disable=servicelb`; kubeconfig + node-Ready wait; **the ufw step opens the pod/service CIDRs DERIVED LIVE from the installed cluster** (env-overridable, no RFC1918 literals — k3s's defaults are what the review named) + `allow 6443/tcp`; helm v3.16.4 if missing; Flux v2.10.1 + the three extra components, skip-able via `SKIP_FLUX=1`; output masked by the generic RFC1918 filter)
- [x] `verify.sh` (**DONE** — the env gate dies with usage, exit 2; access receipt; direct pre-flight (the Strata body); anonymous `helm pull`; `helm upgrade --install` into `chudmax-releases`; EndpointSlice-ready retry; `helm test`; PROBE A (service name) + PROBE B (address literal) asserting 200 + `"status": "ok"` + `"service": "strata"`; the ladder (finding classes: 000/timeout → ufw paths, refused → not listening, 403 → escalate — expected dead per the review's verified-live Host receipt); **the mask filter on all output** (the address + the generic RFC1918 catch-all))
- [x] `inventory-checklist.md` (**DONE** — identity/CNI-honesty (flannel + the kube-router netpol truth + a default-deny behavioral check)/Flux/controllers/LB/ports/host-firewall/engine receipts + the forward-notes section)

## B. CI validation (`.github/workflows/placement-validate.yml`)
- [x] Workflow (**DONE** — the house shape; paths-scoped; bash -n + shellcheck v0.10.0 + the no-env fail-fast die + helm template vs the published OCI chart in both variants + kubeconform v0.6.7 `-strict` + the RFC1918 hygiene grep; every check **validated locally first**: shellcheck clean after one SC2015 fix, the no-env die exit 2 receipted, both template variants 5/5 kubeconform-strict valid, the anonymous OCI pull digest receipted)
- [ ] CI green on the PR; merge to `main` (**PR #13 OPEN: https://github.com/urmanac/chudmax-mcp/pull/13 — carries both commits (the kit `2336024` + the fullnameOverride fix `c113ebd`); awaiting CI**; the coordinator's live-fire receipts are already recorded — receipts.md)

## C. Text flips (ride the same PR — text only, no `templates/` edits, no chart re-publish)
- [x] (**DONE**) `k8s/umbrella/chudmax/kind-smoke.sh` honest framing (header + the run receipt) + `k8s/umbrella/chudmax/README.md` (the engine bullet) + `values.yaml` (the endpoint comment): the phase-11 pointers now name `k8s/placement/phase-11/` as the live-fire receipt source; kind-smoke re-parsed (`bash -n` OK); the remaining "phase 11" mentions in the repo are the new kit-pointing texts + the monitoring alert's unrelated model-placement numbering (left alone)

## D. The live-fire run (coordinator-executed — DONE, ahead of the merge: the coordinator executed the kit's runbook commands on the host and pasted the receipts; see receipts.md)
- [x] Bootstrap on the host (**DONE** — k3s `v1.37.2+k3s1`, containerd `2.3.7-k3s1`, Ubuntu 26.04.1, kernel 7.0.0-44-generic x86_64, 1 node Ready; the two disables held: traefik/servicelb ABSENT; ufw active and opened for the pod/service CIDRs + :6443 **and :80/:443**; flux-system ABSENT as designed; Gateway API CRDs already present — a phase-15 gift; zero LoadBalancer Services)
- [x] The live-fire proof (**DONE** — the published chart installed at digest `bd1f1f88…`; EndpointSlice → `<ENGINE-HOST-IP>:8080`; `helm test --logs` Succeeded in 4s with the real Strata body; PROBE A (the rendered Service name) 200; PROBE B (the address literal) 200 — **the same-host DNAT hairpin passed on the FIRST attempt, zero ladder rungs**)
- [x] The ladder (**NOT NEEDED** — every probe won first-try; the ladder's verdict mechanism stays in the kit for future reruns; its 403 branch was already expected dead from the review's verified-live Host receipt)
- [x] The inventory checklist filled (**DONE** — recorded in receipts.md §1, including the HONEST NetworkPolicy finding: default-deny-egress did NOT block pod→host-IP egress under the default flannel/kube-router shape — phase 12/17 must not assume isolation toward host-network services)
- [x] The naming receipt (**DONE** — a standalone release named `chudmax-engine` renders the DOUBLED fullname `chudmax-engine-chudmax-engine` (the chart helper has no contains-shortcut); verify.sh now pins `fullnameOverride` so reruns converge to the stable `chudmax-engine` name — commit `c113ebd`)

## E. Close out
- [x] Receipts recorded in this task dir (`receipts.md`, sanitized + labeled `verified-here`, zero RFC1918 IPs — grep-verified)
- [ ] `mark_task_complete` after the PR opens, CI goes green, and the merge lands
