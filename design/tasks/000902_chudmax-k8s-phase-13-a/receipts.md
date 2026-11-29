# The phase-13 live-fire receipts (sanitized — paste-safe)

Every claim here is `verified-here` (the coordinator's live-fire run on the
named k3s, 2026-11-29). Strictly sanitized: zero RFC1918/WAN addresses, zero
token values, zero unredacted webhook-path hashes — the kit's mask rules held
end-to-end. The committed copy rides the PR in the kit
(`k8s/placement/phase-13/receipts.md`); the full-fidelity record lives in the
private deployment record.

## The wiring receipts (expose.sh, after the condition fix)

- Release deployment: `chudmax-mcp-chudmax-mcp` (the live Service name
  confirmed — `MCP_SERVICE_NAME` default matched).
- **AUTH GATE passed** (`--bearer-token-file` in the args; Secret
  `chudmax-mcp-auth` present — the invariant's mechanical gate held).
- **SERVICE GATE passed** (Service `chudmax-mcp-chudmax-mcp` on :8080).
- Traefik pod `traefik-d55b578fc-clkk9` — the label
  `app.kubernetes.io/name=traefik` matches the policy's podSelector.
- `gateway.gateway.networking.k8s.io/chudmax-gateway configured`
  (allowedRoutes `In [flux-system, chudmax-releases]`; **attachedRoutes: 2;
  the Gateway's Programmed=True**).
- `networkpolicy.networking.k8s.io/chudmax-mcp-traefik-ingress created`.
- `httproute.gateway.networking.k8s.io/chudmax-tickets created`
  (Host: `chudmax`, `/mcp` → `chudmax-mcp-chudmax-mcp:8080`;
  **Accepted=True, ResolvedRefs=True**).
- Smoke call through the Gateway: **HTTP-WITH-BEARER:200,
  HTTP-HEADERLESS:401** (fail-closed, the auth invariant holds).

## The proof receipts (verify.sh, after all three fixes)

- AUTH GATE re-checked: passed.
- The hostname + auth boundary through the node IP :80:
  | Receipt | Result |
  |---|---|
  | HTTP-A — raw-IP `POST /mcp` | **404 (Traefik's — the hostname gate)** |
  | HTTP-A2 — `Host: wrong.invalid` `POST /mcp` | **404** |
  | HTTP-B — `Host: chudmax` headerless (empty body) | **401 (fail-closed)** |
  | HTTP-C — `Host: chudmax` bearer | **200 + TICKETS-BODY:yes** |
  | HTTP-D — `Host: chudmax` `GET /` | **404 (no catch-all)** |
- Webhook coexistence: **HTTP-W:400** (still attached, still fail-closed).
- Route inventory: **exactly two routes** attach to `chudmax-gateway` —
  `chudmax-releases/chudmax-tickets` + `flux-system/flux-webhook-receiver`.
- Pod-move survival drills (the address is the node IP — it must not move):
  - pre-drill: Traefik `/ping` answered on loopback :9000;
  - drill 1/2 — deleted Traefik pod `traefik-d55b578fc-clkk9` → replaced by
    `traefik-d55b578fc-26l7h`: **HTTP-B:401, HTTP-C:200 — PASSED** (0 manual
    fixes);
  - drill 2/2 — deleted `chudmax-mcp-chudmax-mcp-6648767cb9-56plt` → replaced
    by `chudmax-mcp-chudmax-mcp-6648767cb9-n7fdb`: **HTTP-B:401, HTTP-C:200 —
    PASSED** (0 manual fixes).
- External LAN client check (workstation → `http://chudmax/mcp`): raw IP →
  404, headerless `Host: chudmax` → 401, bearer → 200 (repo_facts origin
  revision `main@sha1:6912d443…`).
- The engine's :8080 and NockNock's :8081 stayed HTTP 200 untouched
  throughout both pod-move drills.

## The three live-fire findings (two script bugs — fixed; one upstream)

1. **The route-condition bug (both scripts).** The HTTPRoute wait checked
   `.status.parents[0].conditions[?(@.type=="Programmed")]` — in Gateway API
   v1, `Programmed` is a **Gateway** condition; an HTTPRoute's parent
   conditions are **Accepted** and **ResolvedRefs** (Traefik sets both on the
   route, never Programmed — the wait could never return). Fixed: both
   scripts now wait on/check **Accepted=True (+ ResolvedRefs=True)** on
   `httproute/chudmax-tickets` **and Programmed=True on
   `gateway/chudmax-gateway`**.
2. **The probe-Pod args bug (verify.sh).** The probe Pod wrote `args: |` (a
   string) — a Pod container's `args` is a LIST of strings, so kubectl apply
   rejected the manifest. Fixed: `args:` + `- |` (the block scalar inside the
   list item; `indent()`'s 10-space output is the block content).
3. **The upstream keep-alive framing bug (tickets-mcp:0.1.0 — recorded,
   worked around here; patched upstream, not here).** In `ticket_mcp.py`
   (v0.1.0), `do_POST` returns 401 on an unauthorized POST **before draining
   Content-Length** and **without `Connection: close`** — behind Traefik's
   HTTP/1.1 keep-alive backend pooling, a body-carrying unauthorized POST
   leaves unread bytes on the pooled stream and the **next** request on that
   connection fails with **HTTP 501 Unsupported method** (then Python closes
   and later requests recover). Reproduced deterministically through the
   Gateway: auth POST → 200, unauth POST with a JSON body → 401, immediate
   next auth POST → 501, next → 200. **The workaround (for v0.1.0):** the
   headerless 401 probes send an empty body (`--data ''`). **The v0.1.1 patch
   item (upstream `ticket_mcp.py`):** drain Content-Length on 401 or set
   `self.close_connection = True` / send `Connection: close`.

## Honest framing

**Proven** (all `verified-here`, 2026-11-29): the tickets surface through the
node-IP Gateway — hostname-gated (raw-IP/unknown-Host → 404 from Traefik;
`Host: chudmax` headerless → 401; bearer → 200 + the tickets body), the
webhook coexistence (fail-closed 400), exactly-two route inventory, and
pod-move survival (both pods, the address unchanged, 0 manual fixes); the
external LAN client check rides the same address. **NOT proven here:**
node-loss survival (the single node IS the address — the MetalLB/BGP trade,
phase 20+); TLS on :443 (phase 15); the webhook's with-token 200 (phase-12's
receipt); mTLS (phase 17); the Cozystack LoadBalancer overlay (phase 20+).
