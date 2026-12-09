# Requirements: NetworkPolicy Fencing for chudmax-web-primary and hermes-agent

## Background

The 2026-12-09 cluster audit (task T-0049) verified two NetworkPolicy gaps in
`urmanac/chudmax-mcp`. Production is a single-node k3s cluster: flannel data
plane, embedded kube-router netpol controller enforcing NetworkPolicy (ingress
default-deny holds once any policy selects a pod — receipted in
`k8s/placement/phase-12/`).

**Gap 1 — both `chudmax-web` policies select zero pods at rest.**
`allow-monitoring-scrape-web` (`k8s/monitoring/configs/networkpolicy-allow-monitoring-scrape.yaml`)
and `chudmax-web-canary-ingress`
(`k8s/clusters/chudmax/apps-canary/networkpolicy-chudmax-web-canary-ingress.yaml`)
both podSelect `app.kubernetes.io/name: chudmax-web`. At rest Flagger scales
the `chudmax-web` Deployment to 0 and runs `chudmax-web-primary` (pod labels
`app.kubernetes.io/name: chudmax-web-primary`, `app.kubernetes.io/instance:
chudmax-web`), so both policies select ZERO pods and the unauthenticated web
pod on :8080 is open to all pod ingress. The apps-canary header comment also
misstates the monitoring policy as admitting "only namespace monitoring" when
it actually admits four peer types.

**Gap 2 — hermes has no NetworkPolicy.**
No policy selects `app.kubernetes.io/name: hermes-agent`, so the
network-accessible API server on :8642 (with the unsandboxed local terminal
backend) is reachable from every pod in the cluster.

## User Stories

1. **As a security auditor**, both `chudmax-web` policies select the primary
   (at-rest) AND the canary pods, so the web pod's ingress is default-deny
   plus only the legitimate admissions — at rest and during a rollout.
2. **As a security auditor**, `hermes-agent` pods deny all pod-to-pod ingress
   on :8642 while kubelet probes, egress (Telegram polling, engine calls,
   tickets-mcp calls), and operator access via kubectl stay working.
3. **As a platform operator**, the fleet still builds and validates: every
   kustomization under `k8s/clusters/chudmax/` builds, kubeconform passes
   strict, and the CI hygiene greps hold.
4. **As an on-call operator**, the canary-ingress header comment states
   exactly what the union of policies admits, so the next audit does not
   re-derive it from manifests.

## Acceptance Criteria

- [ ] `allow-monitoring-scrape-web` podSelector matches primary and canary
      pods (matchExpressions `app.kubernetes.io/name In [chudmax-web,
      chudmax-web-primary]`); its four ingress rules are unchanged.
- [ ] `chudmax-web-canary-ingress` podSelector uses the same matchExpressions;
      the header comment correctly describes the monitoring-layer policy's
      four peer types; the flux-system admission rule is unchanged.
- [ ] New `k8s/clusters/chudmax/apps/hermes/networkpolicy.yaml`: default-deny
      ingress for `app.kubernetes.io/name: hermes-agent` in
      `chudmax-releases` (`policyTypes: [Ingress]`, `ingress: []`), with
      header comments noting that kubelet probes from the host node still
      succeed and that egress stays unrestricted (Telegram polling, engine
      :8080, tickets-mcp).
- [ ] The new file is listed in
      `k8s/clusters/chudmax/apps/hermes/kustomization.yaml` resources.
- [ ] `kustomize build` succeeds for every kustomization directory under
      `k8s/clusters/chudmax/` and for `k8s/monitoring/configs`.
- [ ] `kubeconform -strict -summary` passes on all built outputs.
- [ ] CI hygiene holds: no RFC1918 literals, no bearer-literal values, no
      `kind: Secret` manifests, no `T-00xx` ticket ids anywhere under
      `k8s/clusters/` (comments included), model names only under
      `k8s/clusters/chudmax/apps/hermes/`.
- [ ] Work happens on a feature branch only (never pushed to `main`), within
      the strict file scope below.

## Scope / Non-Goals

Files in scope (exactly four):
- `k8s/monitoring/configs/networkpolicy-allow-monitoring-scrape.yaml`
  (web policy only)
- `k8s/clusters/chudmax/apps-canary/networkpolicy-chudmax-web-canary-ingress.yaml`
- `k8s/clusters/chudmax/apps/hermes/networkpolicy.yaml` (new)
- `k8s/clusters/chudmax/apps/hermes/kustomization.yaml` (one resource line)

Not touched: `apps/hermes/helmrelease.yaml`, `apps/hermes/ocirepository.yaml`,
`apps/hermes/README.md`, `prometheusrules.yaml`, `metrictemplates.yaml`,
`servicemonitor-chudmax-web.yaml`, `infrastructure.yaml`, `apps.yaml`, the
`k8s/placement/` kits, and the `allow-monitoring-scrape-traefik` policy (Traefik
is not Flagger-managed; its selector is correct as-is).

## Open Questions

1. **hermes deny strictness vs the chart's test hook.** Strict `ingress: []`
   (per the audit) also denies the chart's same-namespace `helm test` hook pod,
   which curls `hermes:8642` — but only on an explicit `helm test hermes`
   (helm-controller never runs test hooks, and the repo's verify paths run on
   the host or via kubectl exec). Spec default: strict empty ingress, with the
   hook documented as the known casualty. Confirm, or request a
   same-namespace :8642 allowance.
2. **Selector shape.** The request allowed either matchExpressions
   (`app.kubernetes.io/name In [chudmax-web, chudmax-web-primary]`) or
   `app.kubernetes.io/instance: chudmax-web`. Design picks the explicit
   name-In list (see design.md D1); say the word if you prefer the
   instance-label form.
3. **Post-apply live verification.** The implementing session has no cluster
   access; the checks after Flux syncs (web pods Ready, scrape targets UP,
   Gateway traffic flows, hermes probes pass, egress paths work) are for the
   coordinator on the k3s host. Confirm that split.
