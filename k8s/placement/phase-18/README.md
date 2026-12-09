# k8s/placement/phase-18 — the live image automation + the handover runbook

T-0037 phase 18 (the FINAL handover): the Flux image-automation objects
designed and CI-rehearsed in phase 8 (`k8s/image-automation/`) go LIVE on the
scratch k3s cluster, and the release process is documented as the runbook
below — rehearsed end-to-end so chudmax/Hermes carries ONE real release:
automated tag → review commit → MR → release upgrade → (15b) Flagger canary
promotion. Multi-node Cozystack + MetalLB BGP stay explicitly deferred to
phase 20+. Spec: helix-specs `design/tasks/000949_chudmax-k8s-phase-18/`.

**LIVE-FIRE STATUS (2026-12-02): PASSED — 100%.** The kit ran live against
`main@0f4d9a49` on the single-node k3s cluster; receipts:
[`receipts.md`](receipts.md).

```
tag push (ghcr.io/urmanac/chudmax/*)
  → ImageRepository scan        (flux-system, 5m, anonymous — the packages are public)
  → ImagePolicy semver          ('>=0.1.0 <1.0.0', prereleases excluded)
  → ImageUpdateAutomation       (Setters over the :name/:tag markers in values-image-policy.yaml)
  → bot commit on review/image-updates of urmanac/chudmax-mcp   (NEVER main)
  → chudmax/Hermes opens the MR → the coordinator merges
  → the release upgrade (helm upgrade … -f values-image-policy.yaml)
  → the Flagger canary promotion (the phase-15b kit) → T-0037 closes
```

## The credential design (why there are two GitRepositories)

| Object | Namespace | Credential | Write surface |
|---|---|---|---|
| `GitRepository chudmax-source` | `chudmax-releases` | the read-only SSH deploy key (Secret `chudmax-repo-auth`) | none (fetch only) — the DATA path, untouched by this kit |
| `GitRepository chudmax-mcp-push` | `flux-system` | the dedicated push Secret `chudmax-mcp-push-auth` | `urmanac/chudmax-mcp` review/* ONLY — protected `main` is the platform fence |

The committed push manifest carries the SSH URL (`ssh://git@github.com/urmanac/chudmax-mcp.git`) — the
preferred zero-PAT path: a write-enabled deploy key whose effective write
surface is the review branch (GitHub's branch protection on `main` physically
rejects the rest — the rehearsal's `main-protect-hook.sh` receipt proved the
shape). The HTTPS-token form is the documented alternative: `install.sh`
rewrites the URL at apply time when it wires the Secret from `PUSH_TOKEN`
(the phase-12 `GITREPO_URL_MODE` idiom, receipted as a runtime delta).

**The credential provisioning (the coordinator's one-time milestone):**

- SSH form (preferred): generate a fresh deploy key
  (`ssh-keygen -t ed25519 -f chudmax-push-key -C chudmax-image-automation`),
  add the PUBLIC half on GitHub → urmanac/chudmax-mcp → Deploy keys with
  **write access**, then `PUSH_SSH_KEY_FILE=/path/to/chudmax-push-key ./install.sh`
  (known_hosts: pinned automatically via `ssh-keyscan`, or
  `PUSH_KNOWN_HOSTS_FILE`).
- HTTPS form: a fine-grained PAT scoped to urmanac/chudmax-mcp
  (contents: read/write), then `PUSH_TOKEN=... ./install.sh`.
- Either way the value never prints, never rides argv, never enters the repo;
  an already-present Secret wins (the kit is rerunnable and never overwrites
  a standing credential).

## The run order

```bash
PUSH_SSH_KEY_FILE=... ./install.sh    # preflight → credential → apply → wait Ready → receipts
./verify.sh                           # the live-fire receipts (scan/policy/automation/review branch/boundary)
```

Rerunnable both. The coordinator runs them on the k3s host from this branch,
then pastes the output SANITIZED into `receipts.md` — the masking is by
construction (RFC1918 → `<RFC1918>`, any `Bearer <value>` → `Bearer <MASKED>`,
the push credential only ever receipts as a key-name list), but the rule
stands: codes + facts only, never raw tool output from outside these scripts,
never bodies, never tokens.

## The env contract (both scripts honor the same vars)

| Variable | Default | Meaning |
|---|---|---|
| `FLUX_NS` | `flux-system` | the image objects' + push GitRepository's namespace (same-ns `sourceRef`) |
| `SOURCE_NS` | `chudmax-releases` | the read-only data path's namespace (receipted, never touched) |
| `SECRET_NAME` | `chudmax-mcp-push-auth` | the push Secret (keys: identity/identity.pub/known_hosts OR username/password) |
| `PUSH_SSH_KEY_FILE` | (unset) | the write-enabled deploy key's private half (`.pub` beside it, or derived) |
| `PUSH_KNOWN_HOSTS_FILE` | (unset) | a pre-pinned known_hosts (else `ssh-keyscan github.com`) |
| `PUSH_TOKEN` / `PUSH_USER` | (unset) / `chudmax-flux-bot` | the HTTPS alternative (a fine-grained PAT) |
| `PUBLIC_URL` | `https://github.com/urmanac/chudmax-mcp.git` | the anonymous ls-remote target (verify.sh) + the HTTPS form's URL |
| `REVIEW_BRANCH` | `review/image-updates` | the automation's push branch (NEVER main) |
| `GATEWAY` / `ROUTE_TICKETS` / `ROUTE_WEBHOOK` | `chudmax-gateway` / `chudmax-tickets` / `flux-webhook-receiver` | the boundary receipt's objects |
| `WAIT_TIMEOUT` | `420` | install.sh's Ready-wait budget (s) — the first 5m scan tick lives here |

Exit codes (the phase-14 convention): **2** = environment/secrets, **3** =
gate/convergence, **4** = a receipt failed. Both scripts fail fast with no
cluster (tools → kubeconfig → reachability, seconds, no hang) — the CI
accepts the die messages `(kubectl not found|no kubeconfig found)`.

## What install.sh actually does

```
preflight (kubectl + kubeconfig + reachability fail-fast, no hang)
  gate: image-reflector-controller + image-automation-controller present
        (the phase-12 bootstrap carried both; this kit installs NO controllers)
the push credential: existing Secret wins → PUSH_SSH_KEY_FILE (identity +
  identity.pub + ssh-keyscan-pinned known_hosts) → PUSH_TOKEN (username/password)
apply: the push GitRepository (URL per the credential's form) + the module
  (3× ImageRepository, 3× ImagePolicy, the egress allow, the ImageUpdateAutomation)
wait Ready: the push GitRepository + the 7 image objects
receipts: names only — incl. chudmax-repo-auth receipted UNTOUCHED
```

## What verify.sh proves (the receipts)

1. **The controllers:** both image controllers Running — the automation's runtime.
2. **The scans:** 3× ImageRepository Ready with `lastScanResult.tagCount ≥ 1`
   (the anonymous GHCR scans resolve).
3. **The resolutions:** 3× ImagePolicy Ready with `status.latestRef` — a plain
   semver tag (the range excludes prereleases).
4. **The automation:** Ready + `lastAutomationRunTime` (+ `lastPushCommit`
   once a changed tag has been pushed).
5. **The review branch (credential-free):** anonymous
   `git ls-remote … refs/heads/review/image-updates`; when a push has run,
   the tip MUST equal `lastPushCommit` — the automation's commit is LIVE and
   `main` never moved. (Branch absent + no push yet = a loud note, not a
   failure — push a tag and re-run.)
6. **The boundary:** Gateway `chudmax-gateway` Programmed, HTTPRoutes
   `chudmax-tickets` + `flux-webhook-receiver` Accepted/ResolvedRefs,
   `chudmax-source` Ready with `chudmax-repo-auth` receipted by name/keys —
   the read-only data path untouched.

**Honest framing:** the scripts prove the SCAN → RESOLVE → COMMIT chain and
an intact boundary. They do NOT prove the MR leg (a human/agent act on
GitHub), the release rollout (the release persona's helm upgrade), or the
Flagger canary (the phase-15b kit's surface) — the runbook covers those; the
rehearsed release's receipts are the coordinator's paste-back.

## THE PERSONAS RUNBOOK — one real release, carried end-to-end

**Persona A — the bot (no person).** Unattended, forever: the 5m scan sees a
new stable tag inside the range → the policy resolves it → the automation
rewrites `values-image-policy.yaml`'s marked lines and commits to
`review/image-updates` (author `chudmax-flux-bot`). Since Flux v2.10.1
(`GitAllBranchReferences=true`), an existing remote review branch is checked
out and APPENDED to; each run OVERWRITES the branch with the latest
resolution. `main` never moves. If nothing changed, nothing commits.

**Persona B — chudmax/Hermes (the release carrier).** The agent's loop, per release:

```bash
# 1. DETECT — the automation's state (no credentials needed to look):
kubectl -n flux-system get imageupdateautomation chudmax-image-updates \
  -o jsonpath='{.status.lastPushCommit}{"\n"}'
git ls-remote https://github.com/urmanac/chudmax-mcp.git refs/heads/review/image-updates

# 2. INSPECT — fetch the review branch and read the diff (the one file the
#    automation is allowed to touch):
git fetch https://github.com/urmanac/chudmax-mcp.git review/image-updates
git diff main...FETCH_HEAD -- k8s/image-automation/values/values-image-policy.yaml

# 3. OPEN THE MR — review/image-updates → main (the agent's approved GitHub
#    credential, or the coordinator's per the PR policy). Title the MR with
#    the resolved tags; the diff IS the release note.

# 4. MERGE — the human gate (the coordinator approves, or has delegated it).

# 5. RELEASE — the established upgrade contract (the phase-12 receipt's exact
#    sets — omitting any would reset that value to the chart default) PLUS the
#    marked values file (the merged commit's tags ARE the render input):
helm upgrade --install chudmax-mcp oci://ghcr.io/urmanac/chudmax-mcp \
  --version <the installed chart version — the phase-12 receipt records 0.1.0> \
  --namespace chudmax-releases \
  --set fullnameOverride=chudmax-mcp \
  --set server.auth.enabled=true --set server.auth.secretName=chudmax-mcp-auth \
  --set networkPolicy.egress.apiServer.cidrs=<the recorded service-cidr pin — RUN-TIME ONLY, never committed> \
  -f k8s/image-automation/values/values-image-policy.yaml

# 6. WATCH + VERIFY + RECEIPT:
kubectl -n chudmax-releases rollout status deploy/chudmax-mcp
./verify.sh    # the receipts (scan/policy/automation/review branch/boundary)
```

Then the Flagger leg (the phase-15b kit's surface, once Flagger is live): the
canary analysis runs on the rolled release; promotion completes the release —
that is the act that closes T-0037. The runbook receipt for the release leg:
the review-branch SHA, the MR URL, the merged SHA, the helm upgrade's chart
version + the rendered tags, the rollout receipt, and (15b) the canary's
promotion receipt — all sanitized.

**Persona C — the coordinator (the human gate).** Provisions the push
credential (above); runs `install.sh`/`verify.sh` and pastes SANITIZED
receipts into `receipts.md`; approves/merges the MRs (or delegates to the
agent under its own policy); owns the final PR (the pause-before-PR protocol:
the implementing agent pushes this branch and PAUSES — the PR opens only
after the live-fire receipts land).

## Rollback / incident paths

- **Stop the automation** (in-cluster or in-git): `flux suspend image update
  chudmax-image-updates` (or `spec.suspend: true` in the manifest) — the bot
  stops committing; the review branch freezes.
- **Pin the tags back:** narrow the ImagePolicy's range (e.g. `range: 0.1.0`)
  — the next automation run rewrites the values file BACK to the pinned tag
  (the Flux docs' revert pattern). A major-version step requires a human edit
  of the range first — that is the gate.
- **The platform fence:** every direct push of the automation credential to
  `main` is rejected by GitHub's protected-branch rules — the rehearsal
  receipted the same shape with the hook; treat any such rejection notice as
  an audit event, not an error to work around.

## What this phase deliberately does NOT do

- **No Flagger install / canary turn-on** — the phase-15b kit owns it; the
  runbook documents the leg.
- **No `kustomization-flux` turn-on** — 15b owns the Flux reconciliation
  turn-on; this kit stays kubectl/helm-driven (the phase-11..16 operating mode).
- **No webhook wiring** — GHCR offers no push webhooks, so the 5m scan
  interval is the trigger; the repo-sync Receiver + the
  `flux-webhook-receiver` route stay untouched.
- **No digest pinning** — `digestReflectionPolicy` stays the phase-8 deferral
  (cosign signing makes digests meaningful first).
- **No multi-node Cozystack, no MetalLB BGP** — explicitly deferred to
  phase 20+.
