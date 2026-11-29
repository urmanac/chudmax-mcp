# Design: chudmax k8s phase 13: a stable node-IP address

> **Public mirror** — the full-fidelity record (including deployment specifics) lives in the private source-of-truth repo.

Phase 13 adds **no new infrastructure**: the address already exists (the phase-12 Traefik binds the node's :80 via `hostNetwork: true`), the Gateway already carries the webhook route, and the server already runs authenticated (the phase-12 `server.auth.enabled=true` install). The phase widens the Gateway's route admission, attaches the tickets-mcp route, and receipts the exposure + survival facts. Requirements are in `requirements.md` in this directory.

## The decision record (the card's 2026-11-26 update)

- **No MetalLB on the k3s smoke/play-testing cluster.** No floating IP, no second controller, no AddressPool. The stable address is **the k3s node IP** — a hostNetwork Traefik binds :80 on the node's interfaces, so the Gateway's real address is the node's, and it survives pod moves by construction.
- **MetalLB is deferred to phase 20+ and BGP mode only.** The plan's L2/ARP variant is explicitly not the chosen path — on a home LAN, ARP-mode MetalLB addresses the same single-host reality this phase already covers, while BGP is what a promoted multi-node platform (Cozystack) needs for real address stability.
- **Cozystack's path stays clean:** nothing in this kit hardcodes k3s specifics that would block the overlay — the Gateway/route objects are platform-neutral; at phase 20+ Cozystack's LoadBalancer/MetalLB replaces the hostNetwork exposure via overlay (the Gateway's parent Service becomes the LB Service), and the route shape carries over unchanged.

## The shape

```
callers (in-LAN: node IP :80; outside: the exported router address)
  ──► Traefik (hostNetwork :80 — the phase-12 install, unchanged)
        Gateway chudmax-gateway (flux-system, listener web :80, allowedRoutes widened)
          ├── HTTPRoute chudmax-webhook-receiver (flux-system — phase-12, UNTOUCHED)
          │     /hook/<hash> → Service webhook-receiver :80 (→ notification-controller :9292)
          └── HTTPRoute chudmax-tickets (chudmax-releases — THIS PHASE)
                /mcp → Service chudmax-mcp :8080 (→ the server pod, bearer-gated)
```

The server's MCP surface is `POST /mcp` (one JSON object per POST; GET → 405). The server itself accepts any path — the route's `PathPrefix /mcp` is what keeps the exposed surface narrow, not the server.

## Key decisions

1. **The address is the node IP via the phase-12 install — nothing new to run.** Phase 12 already receipted: `hostNetwork: true`, :80/:443 bound, GatewayClass Accepted, Gateway Programmed, the engine's :8080 untouched. Phase 13's job is admission + route + proof. The Gateway's `status.addresses` may report the ClusterIP-shaped Service address (a Traefik + ClusterIP-Service cosmetic) — the dialable fact is what the receipts prove (real calls through the node IP); the cosmetic is recorded, not chased.
2. **The route lives in `chudmax-releases`, the Gateway's `allowedRoutes` widens to a namespace Selector.** Widening `Same` → `from: Selector` (`kubernetes.io/metadata.name: chudmax-releases`) admits the route while staying tighter than `From: All`. The route's backendRef is same-namespace (Service `chudmax-mcp` :8080) → **no ReferenceGrant** anywhere; the cross-namespace piece (route → Gateway) is governed by allowedRoutes, which is exactly what we widen. Runtime fallback if Traefik's provider ignores the Selector shape: `From: All` (recorded as the fallback; the route-inventory receipt keeps the surface honest either way). Phase 15's web routes (the umbrella releases into `chudmax-releases`) are admitted by the same widening — the pull-forward is free.
3. **Path multiplexing on the one :80 listener — no hostnames.** `/hook/<hash>` and `/mcp` do not overlap; both routes are hostless on the same listener (the exported address has no DNS story; the webhook's GitLab config sends the exported address as Host). TLS + hostname hardening is phase 15's; adding host matches now would break the phase-12 webhook for no gain.
4. **The auth invariant is enforced mechanically in `expose.sh`.** Before applying anything, the script receipts the release is authenticated: the Deployment's args carry `--bearer-token-file` AND Secret `chudmax-mcp-auth` exists (the chart's fail-closed mounting means no Secret → no Ready pod, but the explicit gate refuses to attach the route even to a half-wired release). `verify.sh` re-checks the same gate and proves the boundary live through the Gateway: headerless `POST /mcp` → **401**, bearer-bearing `POST /mcp` → **200**. The probe rides the phase-12 pattern: the probe pod **mounts the Secret** and reads the token inside the pod — the value never enters args, env-printed logs, or output.
5. **Survival receipts are honest about the smoke cluster.** Pod move: delete the Traefik pod and the mcp pod in turn — the node IP is constant, both routes re-attach (Traefik's provider reconciles; Recreate avoids the :80 upgrade deadlock). Node loss: **not survivable on a single node — by design, recorded as the accepted trade**; that is precisely the MetalLB/BGP story deferred to phase 20+. The verify script prints this framing so no future reader mistakes the receipts for a multi-node claim.
6. **Route-inventory receipt = the invariant's proof of "nothing else exposed".** `verify.sh` enumerates every HTTPRoute attaching to `chudmax-gateway` and asserts exactly two (webhook + tickets), plus `GET /` → 404 (no catch-all) and no new listener. Any third route is a finding, not a note.
7. **Masking and operating mode carry over** from phases 11/12: env-gated or live-derived addresses, the mask filter on all output (`<RFC1918>`), the webhook and bearer tokens never print, receipts paste-safe by construction.

## Gotchas the kit documents

- **Order dependency:** re-running the phase-12 `webhook-ingress.sh` re-applies its `gateway.yaml` and would revert `allowedRoutes` to `Same` — the tickets route then detaches. After phase 13, `expose.sh` is the Gateway shape's owner; re-running it converges back. The phase-12 kit is not edited.
- **`Programmed=True` is the attachment receipt** — waited for explicitly (the phase-12 pattern), never assumed from the apply's success.

## Notes for future agents (learnings)

- **Phase-12 receipts are this phase's inputs:** Traefik's exact value contract (mirrored chart 43.0.0, image tag `3.8.0` no `v` prefix, `hostNetwork`/`updateStrategy` TOP-LEVEL keys, `deployment.dnsPolicy` nested, ping on loopback :9000) — phase 13 changes **none** of the Traefik values; it only widens the Gateway and adds a route.
- **The Service/route names are pinned:** release `chudmax-mcp` (`fullnameOverride`) → Service `chudmax-mcp` :8080 in `chudmax-releases`; auth Secret `chudmax-mcp-auth` (key `token`). The route target is the **Service port 8080** (name `http`), not a pod port.
- **Gateway API mechanics used here:** route→Gateway attachment is allowedRoutes-governed (Selector on the namespace label works); route→backend cross-namespace would need a ReferenceGrant — avoided by same-namespace placement. kubeconform validates Gateway/HTTPRoute v1 via the datreeio CRDs-catalog (the phase-12 CI pattern).
- **The invariant rule for every future exposure:** no route attaches to this Gateway carrying an unauthenticated application surface; the webhook exception is token-verified server-side. Phase 15's web routes inherit this question (the canary's routes are to the web harness — its own auth story is phase 15's to answer).
- **The phase-20+ overlay story:** Cozystack's LoadBalancer/MetalLB (BGP) replaces the hostNetwork exposure; the kit's Gateway/route objects carry over; the Traefik Service becomes the LB front. Nothing here (no static IP literal, no k3s-only object) blocks it.
