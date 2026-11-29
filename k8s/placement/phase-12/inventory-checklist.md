# The phase-12 platform inventory checklist

Run each command on the k3s host, re-confirm the **receipted** answer (the
review walked this inventory live on a scratch k3s v1.37.2+k3s1 — `verified-here`),
fill the field. Deviations from the receipted answers are **findings**: record
them, do not "fix" them silently. The filled copy goes into the spec task dir
**sanitized** (the kit's mask rules: no RFC1918 address/CIDR, no kubeconfig
content, no token values — write `<RFC1918>` where an address would go); the
full-fidelity answers live in the private deployment record.

## Identity
- [ ] k3s version — receipted `v1.37.2+k3s1` (`k3s --version`):
- [ ] kernel (`uname -r`):
- [ ] node arch (`uname -m`; expected `x86_64`):
- [ ] `kubectl get nodes -o wide` receipt (READY? internal IP masked):

## CNI — honestly
- [ ] CNI: `kubectl get pods -n kube-system` (flannel expected — k3s default):
- [ ] NetworkPolicy enforcement — receipted: flannel does NOT enforce; k3s's
      embedded kube-router netpol controller does:
- [ ] The scratch finding (receipted): a default-deny-**egress** NetworkPolicy
      did NOT block pod→host-IP egress on this CNI — re-confirm on the target
      cluster (a scratch ns, a default-deny policy, a curl pod to the host's
      :8080, then delete the ns):
- [ ] Ingress default-deny DOES hold (the :9090 allowance exists for that
      reason) — re-confirmed by the artifact path working:

## Flux (the phase's first question: which version + which controllers)
- [ ] Version — receipted **v2.10.1** (`flux --version` / the deployment images):
- [ ] All 7 controllers 1/1 Ready in `flux-system`
      (`kubectl -n flux-system get deployments`) — receipted:
      helm-controller v1.7.2, image-automation-controller v1.3.1,
      image-reflector-controller v1.3.1, kustomize-controller v1.10.2,
      notification-controller v1.10.1, source-controller v1.10.2,
      **source-watcher v2.3.1** (the ArtifactGenerator route is therefore
      confirmed — the `spec.ignore` fallback stays unbuilt):
- [ ] The image controllers: present and IDLE (no ImageRepository/ImagePolicy/
      ImageUpdateAutomation objects — the wiring is a later phase):
- [ ] GitRepository objects: `chudmax-source` (the data source, release ns) +
      `chudmax-mcp` (the fleet source, flux-system, no auth, idle until
      phase 15):

## NetworkPolicies (the phase's second question: what comes with it)
- [ ] The shipped set in `flux-system` (`kubectl -n flux-system get netpol`) —
      receipted: **`allow-egress`** (podSelector: {}), **`allow-scraping`**
      (podSelector: {}, :8080), **`allow-webhooks`** (podSelector
      `app=notification-controller`, :9292):
- [ ] The :9090 artifact allowance applied — `chudmax-artifact-ingress` in
      `flux-system` (the kit applies it as pinned; no placeholder edit — its
      `chudmax-releases` matches this install):
- [ ] The webhook admission — the shipped `allow-webhooks` policy admits
      Traefik → `webhook-receiver` :80 (→ :9292) with **no new policy**;
      proven by the real POST receipt below:
- [ ] The mcp pod's egress — the chart's defaults (mode `auto` → the plain
      ipBlock fallback on k3s; no Cilium CRDs here):

## The Traefik install (the webhook leg)
- [ ] Chart — receipted: `oci://ghcr.io/urmanac/charts/traefik` **43.0.0** (the
      mirror; not traefik.github.io):
- [ ] Image — receipted: `ghcr.io/urmanac/library/traefik:3.8.0`
      (`image.tag='3.8.0'` — NO `v` prefix; the chart's `v3.8.0` appVersion
      default would miss the mirror):
- [ ] The entrypoints — receipted: `ports.traefik.port=9000` +
      `ports.traefik.hostIP=127.0.0.1` (ping on loopback — `/ping` works,
      :8080 untouched); `ports.web.port=80`; `ports.websecure.port=443`
      (chart defaults are 8080/8000/8443 — all three explicit):
- [ ] The pod set — receipted: `hostNetwork=true` (TOP-LEVEL key in this
      chart), `deployment.dnsPolicy=ClusterFirstWithHostNet` (nested),
      `updateStrategy.type=Recreate` (TOP-LEVEL key),
      `podSecurityContext.runAsUser=0` + `runAsNonRoot=false`,
      `securityContext.capabilities={drop: [ALL], add: [NET_BIND_SERVICE]}`:
- [ ] `service.spec.type=ClusterIP` (43.0.0's schema rejects `service.type`):
- [ ] The metrics labels — `metrics.prometheus.addServicesLabels=true` +
      `addRoutersLabels=true` (phase 15's templates expect them):
- [ ] The live receipt (from webhook-ingress.sh): the pod 1/1 Running on the
      mirrored tag; GatewayClass `traefik` Accepted=True; :80 answers a
      Traefik 404; the engine's :8080 `/health` stays 200:

## The webhook path (the phase-12 decision, implemented)
- [ ] The Gateway `chudmax-gateway` (flux-system, HTTP :80, same-namespace
      routes) — Programmed:
- [ ] The HTTPRoute `chudmax-webhook-receiver` — backendRef **Service
      `webhook-receiver` port 80 in `flux-system`** (NOT
      `notification-controller` :80/:9090); the path = the Receiver's
      `.status.webhookPath` (a hash, paste-safe):
- [ ] The webhookPath (masked of nothing — it is a hash, not the token):
- [ ] The router DMZ/NAT forward (WAN:`<port>` → host :80) — the human's leg:
- [ ] The GitLab webhook receipt (URL = `<exported address><webhookPath>`,
      "Push Hook", the secret token — the token value NEVER recorded):

## The sync receipts (the phase's proof)
- [ ] The interval leg — a merge → `list_tickets` within a minute (the
      observed delta, from verify-sync.sh's receipt):
- [ ] The webhook leg — a merge → Push Hook → visible within seconds (the
      lastHandledReconcileAt receipt + the delta):
- [ ] The no-op check — a non-main push: lastHandledReconcileAt moves, the
      artifact revision does NOT, the server keeps answering:
- [ ] The auth receipt — the probe POSTs carry the Bearer token (HTTP 200
      authenticated; a headerless POST would 401 — fail-closed):

## Host firewall
- [ ] ufw active? (`ufw status | head -3`):
- [ ] The phase-11 rules still present (the pod/service CIDR paths + :6443 —
      masked):
- [ ] The exported port's path (the router forward's host-side target —
      masked):

## Forward notes (phases 13/14/15/17/20 read these)
- [ ] The auth rule held end-to-end: the server was born authenticated
      (`server.auth.enabled=true`, Secret `chudmax-mcp-auth`) — the phase-13
      exposure inherits it (it must never go live open):
- [ ] The :9090 allowance is a `flux-system` object — on platform-owned
      flux-systems (Cozystack, phase 20+) the platform carries it:
- [ ] The fleet GitRepository `chudmax-mcp` is idle (no consuming
      Kustomization until phase 15):
- [ ] Anything surprising (recorded with the `speculation` label until
      re-verified):
