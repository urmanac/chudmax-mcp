# k8s/placement/phase-11 — reach the host (the live-fire kit)

T-0037 phase 11: a pod reaches the engine at the host's LAN address **through
the engine Service** (`oci://ghcr.io/urmanac/chudmax-engine:0.1.0` — the
selectorless Service + installer-supplied EndpointSlice phase 6 rehearsed on
kind). Spec: helix-specs `design/tasks/000906_chudmax-k8s-phase-11/`.

**The operating mode:** the CI sandbox cannot reach the private LAN, so the
**coordinator runs this kit on the host** (over SSH) and pastes the receipts
back. The scripts are the runbook; their output is **masked — any RFC1918
address/CIDR prints as `<RFC1918>`, the engine address as `<ENGINE-HOST-IP>`**
— so pasting is safe by construction. Still: never type the raw address into
any file, commit, or screenshot.

## The run order

```bash
# 1. bootstrap (once): k3s + kubeconfig + ufw paths + helm + Flux
sudo ./bootstrap-k3s.sh          # SKIP_FLUX=1 ./bootstrap-k3s.sh to defer Flux

# 2. the live-fire proof (rerunnable — ladder iterations included)
sudo ENGINE_HOST_IP=<the engine's LAN address> ./verify.sh

# 3. the platform inventory: run the commands in inventory-checklist.md,
#    fill the fields; the sanitized answers become the receipt
```

## The env contract

| Variable | Who sets it | Meaning |
|---|---|---|
| `ENGINE_HOST_IP` | the coordinator, at run time | the engine's LAN address — required by `verify.sh` (dies with usage when unset; no default, no baked literal) |
| `ENGINE_PORT` | optional | the engine's port at that host (default `8080`) |
| `KUBECONFIG` | optional | honored as-is; defaults to `/etc/rancher/k3s/k3s.yaml` |
| `K3S_CHANNEL` | optional | the k3s install channel (default `stable`; the version is receipted at run time) |
| `K3S_POD_CIDR` / `K3S_SVC_CIDR` | optional | overrides for the ufw CIDRs — otherwise derived LIVE from the installed cluster (the node's podCIDR; the `kubernetes` Service ClusterIP's network) |
| `SKIP_FLUX` | optional | `1` defers the Flux install to phase 12's wiring |

## What the bootstrap does

1. Root check; **:80/:443/:6443 free-checks** (legible per-port failure).
2. k3s `server` with `--disable=traefik --disable=servicelb` — the bundled
   Traefik/klipper-lb stay off so **:80/:443 stay free** for the ADR-001
   Traefik 43.0.0 Gateway API chart (`hostNetwork: true` — phase 15's install,
   not this phase's). Rollback: `/usr/local/bin/k3s-uninstall.sh`.
3. Kubeconfig wiring; node-Ready wait; the version receipts.
4. **ufw** (active on this host): `allow 6443/tcp` (the apiserver, for
   external kubectl) + `allow from <pod-CIDR> to any` + `allow from
   <service-CIDR> to any` — the pod→host path the engine port rides, and the
   service-VIP path: the same pre-DNAT/post-DNAT duality the phase-6
   apiserver rule taught. The CIDRs are derived from the live cluster and
   masked in output.
5. helm v3.16.4 if missing (the phase-3 recipe — a download, not a build).
6. Flux v2.10.1 + `source-watcher,image-reflector-controller,
   image-automation-controller` (the named inventory target; NO
   GitRepository/repo-sync objects — phase 12's wiring).

## What verify.sh proves

- The **pre-flight**: the engine answers `/health` directly (independent of
  k8s). If it fails, phase 11 waits on the engine — the box is not edited here.
- The **pointer**: the EndpointSlice endpoint goes ready on the Service.
- `helm test` (the chart's own hook) + **PROBE A** (an in-cluster curl pod →
  `http://chudmax-engine:8080/health`) + **PROBE B** (the same pod shape
  against the address literal) — 200 **and** the Strata body
  (`"status": "ok"`, `"service": "strata"`).
- On any failure, the **ladder** prints the finding class (timeout/refused →
  network; 403 → engine guard) and exits nonzero.

Verified-live facts this kit relies on (2026-11-29 receipts): the engine is
Strata on `0.0.0.0:8080`; `GET /health` → 200 unauthenticated; **both Host
shapes admitted** — the IP literal and `Host: chudmax-engine:8080` — so a 403
would be a NEW finding (escalate, never "fix" as a network problem).

**Naming:** the engine chart's helper renders `<release>-chudmax-engine` when
`fullnameOverride` is empty (verified live: a standalone release named
`chudmax-engine` renders the Service as `chudmax-engine-chudmax-engine` — the
cordinator's first live-fire run proved the route through exactly that name).
`verify.sh` pins `--set fullnameOverride=$RELEASE`, so the Service is the
stable `chudmax-engine` name — the same name the umbrella's
`engine.fullnameOverride` guarantees, so downstream consumers (phase 15's web
attach, the engine ServiceMonitor) target one name on either install surface.
Re-running `verify.sh` after a first bare install simply converges the release
to that name (the upgrade deletes the doubled-name objects it no longer
renders).

**Forward notes:** the observed `api_key: true` means **`/v1/*` and `/metrics`
require Bearer auth** — phase 15's web attach and the engine ServiceMonitor
relabeling need it. k3s's flannel does not enforce NetworkPolicy itself; the
embedded kube-router netpol controller does — the inventory records what is
actually enforced (receipted live on the scratch k3s; the phase-12 kit's
inventory-checklist.md carries the answers). MetalLB: deferred
to phase 20+ BGP. **The Flux artifact path + the webhook way-in are phase
12's kit** (`k8s/placement/phase-12/`): the sources, the authenticated mcp
release, the Traefik Gateway leg (this bootstrap's freed :80/:443 ride
THERE, not in a later phase), and the sync proofs.

## Honest framing (also printed by verify.sh)

This kit proves **pod → selectorless Service → EndpointSlice → same-host
engine** reachability. NOT proven here: the web→engine data path (phase 15),
the Flux artifact path (phase 12 — `k8s/placement/phase-12/` is its kit), any
LoadBalancer/ingress (none exists by design until phase 20+), and anything
about the engine's authenticated routes.
