# k8s/placement/phase-14 — the ticket-server cutover (the box's one change)

T-0037 phase 14: the host engine (Strata) registers `chudmax-tickets` **by
`url`** at the phase-13 stable Gateway address — `http://chudmax/mcp`, bearer
auth via the `Authorization` header, the token from Secret `chudmax-mcp-auth`.
The plan's ONE deliberate box change: **the human's config edit + one engine
restart**. Afterwards the host clone and its git-pull line leave the ticket
path entirely (the engine's tickets come from the cluster's Flux-synced
artifact) — **closing T-0024 (freshness) and T-0027 (scheduled sync)**. Spec:
helix-specs `design/tasks/000945_chudmax-k8s-phase-14/`.

**The verified facts this kit stands on (do not re-speculate):**

1. **The fork's hub accepts a server by `url`** (`verified-here`, MR !18,
   Strata 0.1.70): `serve/mcp.py` (HttpTransport) supports Streamable HTTP
   with `url` + `headers` (`Authorization: Bearer <token>`), accepts plain
   `application/json` without `Mcp-Session-Id`, and handles 202 empty-body
   notifications. **No engine code change exists in this phase.**
2. **The durable edit target is the MODEL INSTALL RECORD** (the T-0023 lesson,
   verified live 2026-12-02): the launch file
   `~/.local/state/strata/launch/<preset>.json` is **REBUILT by `strata launch`
   from the model's install record on EVERY run** — an edit there survives
   nothing. The install records
   (`~/.local/share/strata/install/strata-<model>.json`; the active ones are
   listed in `~/.config/strata/settings.json` under `installs`) persist across
   launches, and `strata_cli/launch/adopt.py` preserves the
   `mcp_servers`/`mcpServers`/`mcp` keys across re-adopts (`verified-here`,
   Strata 0.1.70). The record holds the bearer header after the edit —
   **chmod 600 it**.
3. **tickets-mcp v0.1.1 fixes the keep-alive desync** (PR #16): the 401 path
   closes the HTTP/1.1 connection, so a body-carrying unauthorized POST no
   longer poisons Traefik's pooled backend connections (the phase-13
   401→501 finding). **v0.1.1 is published on GHCR (cosign-signed, anonymous
   pulls verified) and live-verified on the scratch cluster: upgraded with
   `--reset-then-reuse-values`, 401-with-body → immediate next 200
   confirmed (2026-12-02).**
4. **The phase-13 exposure is receipted and live** (2026-11-29): route
   `chudmax-tickets` Accepted/ResolvedRefs on Gateway `chudmax-gateway`;
   `Host: chudmax` + `/mcp` + bearer → 200 through the node IP.

**The operating mode (the phase-11/12/13 precedent):** the coordinator runs
this kit on the k3s host, the human performs the one edit + restart, receipts
are pasted back sanitized. The scripts' printed output is **masked — the node
IP and any RFC1918 address print as `<RFC1918>`/`<NODE-IP>`, and ANY
`Bearer <value>` prints as `Bearer <MASKED>`** — pasting is safe by
construction. Still: never type a raw address or token into any file, commit,
or screenshot; the snippet file (below) carries the real token and is **never
pasted**. The install record carries the token too after the edit —
`chmod 600` it (enforced by `verify.sh`).

## The run order

```bash
# 1. the upgrade + the desync proof + the edit prep (rerunnable)
./cutover.sh

# 2. THE HUMAN'S ONE EDIT: merge the snippet into the MODEL INSTALL RECORD
#    (~/.local/share/strata/install/strata-<model>.json — NEVER the launch
#    file, which 'strata launch' rebuilds from the record), chmod 600 the
#    record, make sure `chudmax` resolves (the /etc/hosts line if not),
#    restart the engine — cutover.sh prints the exact instructions

# 3. the post-cutover proof (rerunnable)
./verify.sh
```

## The object graph (the one new edge)

```
the engine host (Strata — the k3s node itself)
  │  NEW: the MODEL INSTALL RECORD
  │       (~/.local/share/strata/install/strata-<model>.json; the active installs
  │       are listed in ~/.config/strata/settings.json under 'installs')
  │       mcp_servers.chudmax-tickets = { url: http://chudmax/mcp,
  │                                      headers: { Authorization: Bearer <the Secret's token> } }
  │       (the launch file is REBUILT from the record by 'strata launch' —
  │        the record is the durable home; chmod 600 after the edit)
  ▼
http://chudmax/mcp  (the phase-13 stable address — the node IP :80, UNCHANGED)
  ──► Traefik (hostNetwork :80 — the phase-12 install)
        Gateway chudmax-gateway (allowedRoutes In [flux-system, chudmax-releases])
          ├── HTTPRoute flux-webhook-receiver (flux-system — untouched)
          └── HTTPRoute chudmax-tickets (chudmax-releases — untouched)
                Host: chudmax + PathPrefix /mcp → Service chudmax-mcp-chudmax-mcp :8080
                  (the release at chart/image 0.1.1 — the keep-alive fix aboard)
```

Before: the engine read tickets through a host clone kept fresh by a
hand-run/scheduled `git pull` (the T-0024/T-0027 arrangement). After: the
engine dials the cluster's server, which reads the Flux-synced artifact —
freshness and schedule become the cluster's problem (the 1m interval + the
webhook). The host clone and the pull line leave the ticket path; their
retirement and the two ticket close-outs ride the coordinator's private-repo
merges (the usual T-0037 discipline — this public kit carries names only).

## The entry shape (the human's edit)

The snippet `cutover.sh` writes (0600, the real token inside, in the human's
home — default `~/chudmax-phase14-snippet.json`, override with
`SNIPPET_PATH=`):

```json
{
  "chudmax-tickets": {
    "url": "http://chudmax/mcp",
    "headers": { "Authorization": "Bearer <the token from Secret chudmax-mcp-auth>" }
  }
}
```

Merge it into the MODEL INSTALL RECORD of the model you run —
`~/.local/share/strata/install/strata-<model>.json` — under whichever of the
three preserved key spellings the record already uses — `mcp_servers`,
`mcpServers`, or `mcp` (create `mcp_servers` if absent). **The launch-file
trap (the T-0023 lesson, verified live):** `strata launch` REBUILDS
`~/.local/state/strata/launch/<preset>.json` from the install record on every
run — editing the launch file directly survives nothing. **chmod 600 the
record after the edit:** it now holds the `Authorization: Bearer` header (the
Secret's value); `verify.sh` enforces the perms.

No `transport` field is needed (HttpTransport is the native Streamable-HTTP
client), no session-id handshake (plain `application/json` accepted), 202
empty-body notifications handled. The URL is the hostname form — the
node-IP-with-`Host:`-header shape is a fallback only if name resolution cannot
be fixed.

## The values-mode decision (the upgrade's one sharp edge)

`cutover.sh` upgrades with **`--reset-then-reuse-values` — NEVER
`--reuse-values`.** The trap, live-verified on the scratch cluster
(2026-12-02): plain `--reuse-values` preserves the ENTIRE previous release's
values **including the OLD chart's default `image.tag` and
`server.image.tag`** — the chart version moves to 0.1.1 while the pods stay on
0.1.0 and still return the desync 501. `--reset-then-reuse-values` takes the
0.1.1 chart's defaults (the 0.1.1 image tags — the fix actually aboard) and
re-applies only the user-supplied values: `server.auth.enabled=true`,
`server.auth.secretName=chudmax-mcp-auth`, any networkPolicy overrides.

Because the chart version string alone lies, **the IMAGE ASSERTION is the
mechanical gate**: after the rollout, `cutover.sh` reads the Deployment's
container images and refuses to proceed unless EVERY one carries `:0.1.1`
(a deliberate digest pin is the documented exception — verify it by hand).
No `fullnameOverride` is set by this kit — the live Service name
(`chudmax-mcp-chudmax-mcp`) must not change; the script re-receipts it after
the upgrade and dies legibly (with the phase-13 `expose.sh` re-run
instruction) if the `sync-install.sh` convergence ever renamed it.

## The desync proof (the upgrade's gate)

One probe pod (Secret-mounted token — the value never prints) makes a **single
curl invocation with `--next` sections** — the connection cache persists
across sections, every option re-specified per section — so the three requests
ride **ONE pooled HTTP/1.1 connection** through the Gateway:

| Leg | Request | Expected (0.1.1) | On 0.1.0 |
|---|---|---|---|
| 1 | bearer + JSON body | **200** | 200 |
| 2 | headerless + JSON body | **401** (the connection closes — the fix) | 401 |
| 3 | bearer + JSON body, the IMMEDIATE NEXT request | **200** | **501** (the poisoned pool) |

A third-leg 501 dies the run — the fix is not aboard, and the engine's
keep-alive client would hit exactly this behavior. The v0.1.0 empty-body
workaround (phase-13's kit) is retired here and annotated in the phase-13
README; phase-14's probes use real JSON bodies throughout.

## The name-resolution inventory item

The cutover URL needs `chudmax` resolvable **on the engine host** (the k3s
node itself). The phase-13 receipts prove the LAN workstation resolves it;
this host is the remaining check. `cutover.sh` resolves it and — when missing —
prints the exact `/etc/hosts` line (the node IP masked in output). The edit is
the human's; the script never touches `/etc/hosts`. Either resolution source
works (an `/etc/hosts` line or the LAN resolver).

## The env contract

| Variable | Default | Meaning |
|---|---|---|
| `SOURCE_NS` | `chudmax-releases` | the release namespace (phase-11's) |
| `FLUX_NS` | `flux-system` | the Gateway + Traefik home (phase-12's) |
| `MCP_SERVICE_NAME` | `chudmax-mcp-chudmax-mcp` | the LIVE Service name — the preflight verifies it on :8080 |
| `MCP_AUTH_SECRET` | `chudmax-mcp-auth` | the bearer-token Secret (key `token`) |
| `MCP_HOSTNAME` | `chudmax` | the route's hostname gate + the cutover URL's host |
| `MCP_PORT` | `8080` | the server's Service port |
| `ROUTE` / `GATEWAY` | `chudmax-tickets` / `chudmax-gateway` | the phase-13 objects (receipted names) |
| `CHART_REF` / `CHART_VERSION` | `oci://ghcr.io/urmanac/chudmax-mcp` / `0.1.1` | the published package |
| `RELEASE` | `chudmax-mcp` | the helm release |
| `SNIPPET_PATH` | `~/chudmax-phase14-snippet.json` | the ready-to-merge entry (0600) |
| `INSTALL_RECORD` | auto-detected | verify.sh: the install record's path (set when the engine runs as another user) |
| `NODE_IP` | derived | the node's InternalIP (the dialable address); override to pin |

Exit codes: 2 = environment/secrets, 3 = gate/convergence, 4 = a receipt
failed. Both scripts fail fast with no cluster (tools → kubeconfig →
reachability, seconds, no hang).

## The gotchas (each one receipted somewhere)

- **The launch-file trap (the T-0023 lesson, verified live):** `strata launch`
  rebuilds `~/.local/state/strata/launch/<preset>.json` from the model install
  record on EVERY run — never edit the launch file; the install record is the
  durable home of the entry (and the rebuild is how the entry reaches the hub
  after the restart).
- **The bearer-header perms invariant:** the install record holds the
  `Authorization: Bearer` header after the edit — `chmod 600` it (the kit
  chmod's already-carrying records on the way in); `verify.sh` dies on a
  group/other-readable record.
- **The values-mode trap:** `--reuse-values` on a chart-default change keeps
  the old images (the 501 lesson). The image assertion is the gate.
- **The Service-name trap:** any `sync-install.sh` re-run (the
  `fullnameOverride` pin) renames the Service — the route's backendRef points
  at a ghost; re-run phase-13's `expose.sh` with the matching
  `MCP_SERVICE_NAME`.
- **The one-connection trap:** the desync proof only means something on ONE
  pooled connection (`curl --next`); separate invocations open separate
  connections and prove nothing.
- **The wait contract:** HTTPRoute waits check Accepted/ResolvedRefs (route) +
  Programmed (Gateway) — a route-side `Programmed` wait never returns.

## Honest framing

This kit proves (all through the real Gateway): the release actually on 0.1.1
(the image assertion), the desync fix (200/401/200 on one pooled connection),
the phase-13 boundary re-proven at 0.1.1 with bodies (404/401/200/404), the
webhook coexistence, the exactly-two route inventory, and pod-move survival at
0.1.1; plus the model install record carrying the entry (shape-verified,
chmod 600). **NOT proven by the scripts:** the engine actually CALLING through the
hub after the restart — that is the human's tool-call receipt (verify.sh
prints the instructions; `repo_facts`' origin should report the CLUSTER's
artifact revision, not the host clone's HEAD — the T-0024/T-0027 proof point).
Also not proven here (unchanged facts): node-loss survival (the MetalLB/BGP
trade, phase 20+), TLS on :443 (phase 15), mTLS (phase 17).
