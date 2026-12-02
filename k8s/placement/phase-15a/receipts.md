# k8s/placement/phase-15a — receipts (sanitized)

The coordinator live-fires the kit on the k3s host and pastes the receipts
here. The scripts' printed output is masked by construction (RFC1918 →
`<RFC1918>`, any `Bearer <value>` → `Bearer <MASKED>`, the metrics token only
ever receipts as a character count) — paste the SCRIPT output as-is; never
paste raw tool output from outside the scripts, never bodies, never tokens.

## install.sh (date: <fill>, by: coordinator)

- [ ] preflight receipts (helm-controller, GitRepository chudmax-mcp, Traefik
      pods, engine Service label/port + EndpointSlice, token source)
- [ ] the controllers profile applied; OCIRepository + HelmRelease Ready
- [ ] the node-exporter-off patch receipt (the :9100 catch)
- [ ] Secret `monitoring/chudmax-engine-metrics-auth` ensured (token never printed)
- [ ] the eight configs applied (metrictemplates.yaml deferred to 15b)
- [ ] the ServiceMonitor chudmax-engine auth patch receipt
- [ ] the negative asserts (no alertmanager/grafana objects, node-exporter absent)
- [ ] the pods listing (masked)

```
<the sanitized install.sh output>
```

## verify.sh (date: <fill>, by: coordinator)

- [ ] stack receipts (HelmRelease Ready, Prometheus Ready, negative asserts)
- [ ] boundary receipts (GitRepository Ready, both HTTPRoutes
      Accepted/ResolvedRefs, Gateway Programmed)
- [ ] auth wiring receipts (the Bearer block → Secret name; token char count)
- [ ] live targets: flux pool up, gateway-traefik pool up, chudmax-engine pool up
- [ ] series ingested: gotk_resource_info, traefik_service_requests_total,
      vllm:*, strata:* (each ≥ 1)
- [ ] the chudmax.* alert groups loaded

```
<the sanitized verify.sh output>
```

## Notes / deviations observed during live-fire

- <fill — anything the receipts show that the spec did not predict>
