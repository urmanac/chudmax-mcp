# The phase-11 live-fire receipts (the coordinator's run)

> Sanitized verbatim from the coordinator's Mode-B run on the real k3s host
> (pasted, no edits to meaning; every address masked). Labels: **`verified-here`**
> (the coordinator's own run on the real cluster, 2026-11-28). **Zero RFC1918
> IPs** — the scripts' mask convention (`<RFC1918>` / `<ENGINE-HOST-IP>`) applies.

## 1. Cluster & bootstrap receipt

- **Kubernetes:** k3s `v1.37.2+k3s1` (containerd `2.3.7-k3s1`); Ubuntu 26.04.1
  LTS; kernel `7.0.0-44-generic` (x86_64/amd64); **1 node Ready** (address
  `<RFC1918>`).
- **Flags:** `--disable=traefik --disable=servicelb`; **ufw active** and opened
  for the pod CIDR + the service CIDR (both `<RFC1918>`) + `:6443` **and
  `:80`/`:443`** (the coordinator opened the two web ports too — beyond the
  kit's recipe; the ADR-001 claim in phase 15 is therefore already wired).
- **Pre-installed controllers:** coredns, local-path-provisioner (StorageClass
  `local-path` default, `Delete` / `WaitForFirstConsumer`), metrics-server,
  and **Gateway API CRDs already present** (v1/v1beta1: gatewayclasses,
  gateways, httproutes, grpcroutes, tlsroutes, tcproutes, udproutes,
  referencegrants, backendtlspolicies, listenersets) — phase 15's ADR-001
  Traefik install needs no CRD fetch.
- **Absent as designed:** traefik ABSENT; servicelb/klipper-lb ABSENT;
  flux-system ABSENT (phase 12 installs Flux v2.10.1); **zero LoadBalancer
  Services**.
- **The honest NetworkPolicy finding (phase 12/17 — read before trusting
  isolation):** a `default-deny-egress` NetworkPolicy (`podSelector: {}`,
  `policyTypes: [Egress]`) applied in scratch namespace `phase11-netpol-test`
  did **NOT** block pod→host-IP egress — the pod's curl to the host LAN IP
  `:8080/health` still returned HTTP 200 (exit 0). NetworkPolicy is **not
  enforced on pod→host-IP egress** under this k3s's default flannel/kube-router
  shape. Do not assume policy isolation toward host-network services on this
  CNI.

## 2. The engine live-fire proof (namespace `chudmax-releases`)

- **Installed:** `oci://ghcr.io/urmanac/chudmax-engine:0.1.0`
  (digest `sha256:bd1f1f88c87c63bc0841511e7b11d3edef88b6122e996f1a334f4b05b3aa1389`
  — the same digest the sandbox's anonymous pull receipted) with
  `endpoint.host=<ENGINE-HOST-IP>` `endpoint.port=8080`.
- **The pointer:** EndpointSlice `chudmax-engine-chudmax-engine-endpoints` →
  `<ENGINE-HOST-IP>:8080`; Service ClusterIP `<RFC1918>:8080`.
  **Naming receipt:** the standalone install rendered the **doubled fullname**
  (`chudmax-engine-chudmax-engine`) — the chart's helper has no
  contains-shortcut. The kit's `verify.sh` now pins `fullnameOverride` so
  reruns converge to the stable `chudmax-engine` name (the umbrella's
  convention); the route proof below is naming-independent.
- **`helm test chudmax-engine -n chudmax-releases --logs`: Succeeded (4s)** —
  the hook's `/health` curl returned the real Strata body:
  `{"status": "ok", "max_context": 81920, "model": "inkling-2-mini-sq-10", "family": "inkling2", "images": true, "api_key": true, "image_generation": false, "loaded": true, "service": "strata"}`
- **PROBE A** (`http://chudmax-engine-chudmax-engine:8080/health` — the
  rendered Service name): **HTTP 200** with the Strata JSON.
- **PROBE B** (`http://<ENGINE-HOST-IP>:8080/health` — the address literal):
  **HTTP 200** with the Strata JSON.
- **The same-host DNAT hairpin succeeded on the FIRST attempt — zero ladder
  rungs needed.** The shape kind never rehearsed is now `verified-here`
  evidence: pod → ClusterIP → EndpointSlice → the node's own LAN IP → the
  engine, with the ufw paths open.

## The honest framing (as printed by the kit; held by this receipt)

PROVEN: **pod → selectorless Service → EndpointSlice → the same-host engine**
reachability — `/health` 200 + the Strata body, via the chart's helm-test hook
AND both probe pods, on the real k3s lab. NOT proven here: the web→engine data
path (phase 15); the Flux artifact path (phase 12); any LoadBalancer/ingress
(none exists by design — MetalLB deferred to phase 20+); anything about the
engine's authenticated routes (`api_key: true` — `/v1/*` and `/metrics` are
Bearer-gated; phase 15's input).

## The phase-11 verdict

**Phase 11's gate is passed**: the first cluster exists (named, bootstrapped,
receipted), the engine pointer is installed with real installer-supplied
values, and a pod reaches the host through the engine Service. Phases 12–17
proceed on this lab (Flux wiring next, phase 12); promotion to Cozystack /
BGP-MetalLB remains phase 20+'s re-run of the same hook.
