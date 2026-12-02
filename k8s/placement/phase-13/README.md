# k8s/placement/phase-13 — a stable address (the node-IP exposure kit)

T-0037 phase 13: the tickets-mcp surface rides the phase-12 Gateway at the
**k3s node IP** — **no MetalLB** (deferred to phase 20+, and **BGP mode only**;
L2/ARP is not the path at any phase). Spec: helix-specs
`design/tasks/000902_chudmax-k8s-phase-13-a/`.

**The card's update (2026-11-26):** for the k3s smoke/play-testing cluster,
skip MetalLB/the floating IP entirely — expose the Traefik Gateway API via
`hostNetwork: true` on the k3s node IP (the phase-12 install already binds
:80). On Cozystack later, the platform's LoadBalancer/MetalLB path wires via
overlay. **Security invariant (2026-11-25):** the exposed Gateway address
carries tickets-mcp only **with `server.auth.enabled=true`** (the phase-4b
bearer token) — no unauthenticated exposure. The webhook route (token-verified
server-side by the Receiver) is the one pre-existing surface from phase 12.

**The operating mode (the phase-11/12 precedent):** the coordinator runs this
kit on the k3s host and pastes the receipts back. The scripts' printed output
is **masked — the node IP and any RFC1918 address print as `<RFC1918>` /
`<NODE-IP>`** — so pasting is safe by construction. Still: never type a raw
address, the webhook token, or the bearer token into any file, commit, or
screenshot.

## The run order

```bash
# 1. the wiring (rerunnable — the gates refuse half-wired states)
./expose.sh

# 2. the proofs (rerunnable)
./verify.sh
```

## The object graph

```
callers (in-LAN: node IP :80; outside: the exported router address)
  ──► Traefik (hostNetwork :80 — the phase-12 install, UNCHANGED)
        Gateway chudmax-gateway (flux-system, listener web :80,
          allowedRoutes: Selector — In [flux-system, chudmax-releases])
          ├── HTTPRoute flux-webhook-receiver (flux-system — phase-12, UNTOUCHED)
          │     /hook/<hash> → Service webhook-receiver :80 (→ notification-controller :9292)
          └── HTTPRoute chudmax-tickets (chudmax-releases — THIS PHASE)
                Host: <MCP_HOSTNAME> (default chudmax) + PathPrefix /mcp
                  → Service chudmax-mcp-chudmax-mcp :8080 (→ the server pod,
                    bearer-gated; admitted by the additive
                    NetworkPolicy chudmax-mcp-traefik-ingress)
```

## The env contract

| Variable | Default | Meaning |
|---|---|---|
| `SOURCE_NS` | `chudmax-releases` | the release namespace (phase-11's) |
| `FLUX_NS` | `flux-system` | the Gateway + Traefik home (phase-12's) |
| `MCP_SERVICE_NAME` | `chudmax-mcp-chudmax-mcp` | the LIVE Service name — the preflight verifies it exists on :8080 |
| `MCP_AUTH_SECRET` | `chudmax-mcp-auth` | the bearer-token Secret (key `token`) |
| `MCP_HOSTNAME` | `chudmax` | the route's hostname gate (a bare RFC 1123 label) |
| `MCP_PORT` | `8080` | the server's Service port |
| `NODE_IP` | derived | the node's InternalIP (the dialable address); override to pin what a caller dials |

## The naming facts (the live-cluster review catches)

- **The live Service is `chudmax-mcp-chudmax-mcp`** (release `chudmax-mcp` +
  chart `chudmax-mcp`, no `fullnameOverride` on the live install — the chart's
  fullname helper has no release-contains-chart collapse). The merged
  `sync-install.sh` pins `fullnameOverride=chudmax-mcp`, so **re-running it
  renames the Service to `chudmax-mcp`** — after any mcp release re-install,
  re-run `expose.sh` with the matching `MCP_SERVICE_NAME` (the preflight dies
  legibly with the namespace's Service list otherwise).
- **The live webhook route is `flux-webhook-receiver`** (the phase-12 kit's
  template ships `chudmax-webhook-receiver` — the receipted per-install naming
  deviation). The route-inventory receipt asserts by **count + namespace**
  (exactly two routes attach to `chudmax-gateway`: one in `flux-system`, one
  in `chudmax-releases`), never by name.

## The auth invariant (the mechanical gate)

`expose.sh` refuses to attach the route unless the release is receipted
authenticated — the Deployment's args carry `--bearer-token-file` AND Secret
`MCP_AUTH_SECRET` exists (die legibly otherwise). `verify.sh` re-checks the
same gate. The boundary is then proven live through the Gateway:
headerless `POST /mcp` (with `Host: <MCP_HOSTNAME>`) → **401**;
bearer-bearing → **200**. No Secret means no Ready pod (the chart's fail-closed
mount) AND no route (the gate) — the exposure cannot go live open.

## The hostname gate (defense-in-depth beside the bearer auth)

The tickets route carries `hostnames: [<MCP_HOSTNAME>]` — only
`Host: <MCP_HOSTNAME>` requests match; raw WAN-IP / unknown-Host requests get
**Traefik's 404 without ever reaching tickets-mcp**. This matters because :80
is WAN-forwarded (the router NAT for the webhook) — the gate keeps drive-by
scans off the server entirely. The webhook route stays hostless (its GitLab
config sends the exported address as Host — changing it would break phase 12
for no gain). **Phase-14 note:** the cutover URL becomes
`http://<MCP_HOSTNAME>/mcp` — `<MCP_HOSTNAME>` must resolve on the engine host
(the k3s node itself: an `/etc/hosts` line or the LAN resolver); that edit is
phase 14's box-change inventory — its kit lives at `k8s/placement/phase-14/`.

## The policy (the one network path that needs opening)

The chart's own ingress NetworkPolicy (`chudmax-mcp-chudmax-mcp-ingress`)
admits **same-namespace pods only** on :8080 — Traefik lives in `flux-system`,
so on an enforcing CNI (kube-router here — the phase-12 inventory found
**ingress default-deny DOES hold**; the scratch finding excused only
pod→host-IP egress — and Cilium on Cozystack) the route's backend would be
silently blocked. The kit's `networkpolicy-traefik-ingress.yaml` is a
standalone **additive-allow** policy admitting the Traefik pods to :8080 (the
phase-12 `chudmax-artifact-ingress` precedent). The Traefik pod itself is
hostNetwork — CNI policies do not constrain its own ingress/egress (the
outside webhook leg already works). The preflight receipts the Traefik pod's
actual labels — the policy must match what runs, not what a chart says.

## The Gateway-shape gotcha

Re-running phase-12's `webhook-ingress.sh` re-applies its `gateway.yaml` and
reverts `allowedRoutes` to `Same` — the tickets route then detaches (the
webhook stays: `Same` admits flux-system). After phase 13, `expose.sh` owns
the Gateway shape; re-running it converges back.

## The upstream finding (v0.1.0 keep-alive framing — recorded, worked around here)

**tickets-mcp:0.1.0's 401-before-drain poisons Traefik's pooled backend
connections.** In `ticket_mcp.py` (v0.1.0), an unauthorized POST returns HTTP
401 **before draining the Content-Length bytes** and **without
`Connection: close`**. Behind Traefik (which pools HTTP/1.1 keep-alive backend
connections), a body-carrying unauthorized `POST /mcp` leaves unread body
bytes on the pooled TCP stream — the **very next** request on that pooled
connection fails with **HTTP 501 Unsupported method** (after which Python
closes the connection and later requests recover: 200). Reproduced
deterministically through the Gateway (`verified-here`, 2026-11-29): auth
POST → 200, unauth POST with a JSON body → 401, the immediate next auth POST →
501, the next → 200.

**The workaround in this kit (for v0.1.0):** every headerless 401 probe
(expose.sh's smoke, verify.sh's HTTP-B legs) POSTs an **empty body**
(`--data ''`) — fail-closed 401 is still proven, with no unread bytes left on
the pool. The 404 gate legs keep their JSON bodies (a no-route 404 opens no
backend connection, so nothing is poisoned).

**The v0.1.1 patch item (upstream — `ticket_mcp.py` lives in the private
source repo, published byte-exact; NOT patched here):** on the 401 path,
either drain Content-Length before responding or set
`self.close_connection = True` (send `Connection: close`) so the poisoned
framing never survives on a pooled connection. Until that patch ships, ANY
Traefik-fronted unauthenticated-401 probe against tickets-mcp must send an
empty body.

**Update (phase 14):** the patch SHIPPED — tickets-mcp v0.1.1 (PR #16) closes
the connection on 401. The empty-body workaround above applies only while the
release is on 0.1.0; at 0.1.1+ real bodies are safe (the phase-14 kit
(`k8s/placement/phase-14/`) proves 401-with-body → the immediate next 200
through the Gateway).

## Honest framing (also printed by verify.sh)

This kit proves **the tickets surface through the node-IP Gateway**: the three
hostname receipts (404 unknown-Host / 401 headerless / 200 bearer), the
webhook coexistence, the exactly-two route inventory, and **pod-move
survival** (the address is the node IP — Traefik and mcp pods restart without
changing it). **NOT proven here:** node-loss survival — the single node IS the
address; MetalLB/**BGP** (phase 20+) is what buys multi-node address
stability; TLS on :443 (phase 15); the webhook's with-token 200 (phase-12's
receipt — this kit re-proves its fail-closed 400); mTLS (phase 17).
