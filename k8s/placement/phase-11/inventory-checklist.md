# The phase-11 platform inventory checklist

The card's third human gate: walk the platform inventory and record it. Run
each command on the k3s host, fill the field. The filled copy goes into the
spec task dir **sanitized** (the scripts' mask rules apply: no RFC1918
address/CIDR, no kubeconfig content, no server URLs — write `<RFC1918>` where
an address would go); the full-fidelity answers live in the private
deployment record.

## Identity
- [ ] k3s version (from the bootstrap receipt / `k3s --version`):
- [ ] kernel (`uname -r`):
- [ ] node arch (`uname -m`; expected `x86_64`):
- [ ] `kubectl get nodes -o wide` receipt (READY? internal IP masked):

## CNI — honestly
- [ ] CNI: `kubectl get pods -n kube-system` (flannel expected — k3s default):
- [ ] NetworkPolicy enforcement: flannel itself does NOT enforce; k3s's
      embedded kube-router netpol controller does — verify it is running
      (`kubectl get pods -n kube-system | grep -i "kp-router\|kube-router"` or
      the netpol controller's presence) and record YES/NO/PARTIAL:
- [ ] Does a default-deny policy actually block a test pod? (the honest check:
      `kubectl apply -f` a default-deny policy in a scratch namespace, run a
      curl pod, record the behavior, delete the scratch namespace):

## Flux
- [ ] Installed? (`kubectl -n flux-system get deployments` — or "absent" if
      SKIP_FLUX=1 was used):
- [ ] Version (`flux --version` / the deployment images' tags):
- [ ] The three extra components present: source-watcher /
      image-reflector-controller / image-automation-controller:
- [ ] GitRepository/repo-sync objects: expected ABSENT (phase 12 wires them):

## Controllers
- [ ] Traefik: expected **ABSENT** (`--disable=traefik`; the ADR-001 chart
      installs in phase 15):
- [ ] servicelb/klipper-lb: expected **ABSENT** (`--disable=servicelb`):
- [ ] local-path-provisioner present:
- [ ] metrics-server present:
- [ ] coredns present:

## LoadBalancer
- [ ] Any LoadBalancer Services (`kubectl get svc -A | grep LoadBalancer`) —
      expected none (MetalLB deferred to phase 20+ BGP):

## Ports (the bootstrap receipts)
- [ ] :80/:443/:6443 free-check results:
- [ ] The engine's port listening on the host (the pre-flight receipt):
- [ ] `ss -ltn` state for those ports after the bootstrap:

## Host firewall (the coordinator's answer; full specifics private)
- [ ] ufw active? (`ufw status | head -3`):
- [ ] The phase-11 rules present (the pod/service CIDR paths + :6443 — masked
      in the receipt):
- [ ] Any other firewall layer (nftables rules, selinux) worth noting:

## Engine (the verify receipts)
- [ ] Pre-flight: direct `/health` → 200 + the Strata body:
- [ ] PROBE A (service name): 200 + body:
- [ ] PROBE B (address literal): 200 + body:
- [ ] `helm test`: passed:
- [ ] The route narrative (which probes won; any ladder rungs used):

## Forward notes (phase 12/15/20 read these)
- [ ] The engine's `/v1/*` + `/metrics` Bearer requirement (`api_key: true`):
- [ ] The freed :80/:443 (phase 15's ADR-001 Traefik hostNetwork install):
- [ ] The pod/service CIDRs actually derived (masked; the ufw rules rode them):
- [ ] Anything surprising (recorded with the `speculation` label until re-run):
