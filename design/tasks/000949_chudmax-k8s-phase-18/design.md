# Design: Wire Live Flux Image Automation + Handover Runbook (Phase 18)

## The pipeline

```
tag push (ghcr.io/urmanac/chudmax/*)
  → ImageRepository scan        (flux-system, 5m, anonymous — images are public)
  → ImagePolicy semver          ('>=0.1.0 <1.0.0', prereleases excluded)
  → ImageUpdateAutomation       (Setters over the :name/:tag markers)
  → bot commit on review/image-updates of urmanac/chudmax-mcp   (NEVER main)
  → chudmax/Hermes opens MR → coordinator merges
  → release upgrade (helm upgrade -f values-image-policy.yaml)
  → Flagger canary promotion (phase 15b) → T-0037 closes
```

## Key decisions

**D1 — Credential isolation (the headline).** A NEW `GitRepository
chudmax-mcp-push` (same public chudmax-mcp URL, `ref.branch: main`,
`secretRef` → NEW Secret `chudmax-mcp-push-auth`, HTTPS-token keys
`username`/`password`) lives in `flux-system` and becomes the
`ImageUpdateAutomation`'s `sourceRef`. The write surface is a
coordinator-provisioned fine-grained GitHub token scoped to
`urmanac/chudmax-mcp`; **protected `main` is the platform fence** — the
rehearsal's `main-protect-hook.sh` receipt already proved this shape.
`GitRepository chudmax-source` and its read-only SSH Secret
`chudmax-repo-auth` (`chudmax-releases`, the data path) are NOT touched —
different namespace, different credential, different purpose.

**D2 — Marker home: urmanac/chudmax-mcp.** The Flux docs (2026-10-23 revision)
confirm the `:name`/`:tag` marker variants rewrite separate
`repository:`/`tag:` lines — exactly the mcp chart's values shape
(`image.{repository,tag}` for the fetcher, `server.image.{repository,tag}` for
tickets-mcp). So `k8s/image-automation/values-image-policy.yaml` is a plain
helm values file: one marked repository/tag pair per image, both (a) the
Setters target (`update.path: ./k8s/image-automation`) and (b) the release
upgrade's `-f` values file — a merged bump is exactly what the next helm
upgrade renders. The alternative (the private GitLab repo's `kubernetes/`
tree, the old `update.path` pin) was declined: that repo is the DATA
source-of-truth (its manifest contract narrows to data files), and the 15b
Flux turn-on reconciles chudmax-mcp — the public repo is where review happens
and where the cluster looks.

**D3 — Module-finalized manifests (the 15a precedent).** The phase-8
speculation pins land DIRECTLY in `k8s/image-automation/` so nothing can
revert them: `imageupdateautomation.yaml`'s `sourceRef` → `chudmax-mcp-push`
and `update.path` → `./k8s/image-automation`; the values file + the push
GitRepository manifest join the module. `install.sh` applies the module
manifests (`-n flux-system`; image objects resolve `sourceRef` same-ns) and
receipts — it never forks them. The existing `NetworkPolicy
allow-image-controllers-egress` (additive 0.0.0.0/0 allow for the two
controllers) applies as the working shape; narrowing to 443 stays an optional
follow-up behind a verification step.

**D4 — Credential-free verify.** The repo is public, so `verify.sh` proves the
review branch with an ANONYMOUS `git ls-remote
https://github.com/urmanac/chudmax-mcp.git refs/heads/review/image-updates`
and compares the tip with `ImageUpdateAutomation.status.lastPushCommit`. No
token handling in verify.sh; the push token only rides `install.sh`'s Secret
upsert (env → stdin-rendered manifest, never argv, never printed — the 15a/16
secret discipline).

**D5 — The kit idiom (phase-15a/16).** Rerunnable `install.sh` + `verify.sh`;
exit codes 2 (tools/env/secrets) / 3 (gate/convergence) / 4 (receipt failed);
fail-fast with no cluster (CI accepts the `(kubectl not found|no kubeconfig
found)` die); output masked by construction (RFC1918 → `<RFC1918>`, Bearer →
`Bearer <MASKED>`, secrets as character counts). The coordinator runs both on
the k3s host and pastes sanitized receipts into `receipts.md`; the PR opens
only after.

**D6 — CI job `phase-18`** in `placement-validate.yml` (the per-phase job
pattern): `bash -n` + shellcheck; the no-cluster env gate; the RFC1918 +
Bearer hygiene greps over the kit + the workflow; manifest asserts (the three
policies' `:name`/`:tag` markers present in the values file, `git.push.branch
== review/image-updates`, `sourceRef.name == chudmax-mcp-push`); and a
helm-render assert binding the values file to the chart's real keys
(`helm template` the published mcp chart `-f` the marked values file → the
rendered Deployment carries the policy tags; kubeconform strict).

**D7 — The runbook personas.** A (the bot): commits to `review/image-updates`
only; `main` never moves. B (chudmax/Hermes, the release carrier): watches the
review branch, opens the MR, runs the release upgrade consuming the marked
values file, watches the 15b canary, receipts each step. C (the human
coordinator): provisions the push credential, approves/merges (or delegates),
runs the live-fire, owns the final PR. The runbook also documents the
incident/rollback paths (`flux suspend image update`; pin the semver range
down — the docs' revert pattern) and the explicit phase-20+ deferrals
(multi-node Cozystack + MetalLB BGP).

## Implementation Notes (the phase-18 build record)

- **The reviewer's two notes, absorbed:** (1) `install.sh` supports BOTH
  credential forms — SSH deploy key (`PUSH_SSH_KEY_FILE` →
  identity/identity.pub + ssh-keyscan-pinned known_hosts; the committed
  manifest keeps the SSH URL) OR HTTPS token (`PUSH_TOKEN` →
  username/password; the URL swap is a receipted runtime delta via the
  phase-12 `GITREPO_URL_MODE` idiom); an existing Secret wins and is never
  overwritten. SSH is the preferred zero-PAT path. (2) The `phase-18` CI job
  is cleanly appended at the workflow's tail — phase-15b/17 jobs merge to
  main shortly, so a tail-touching conflict at PR time is expected; resolve
  by keeping BOTH jobs.
- **The live tags (the phase-12 receipt):** fetcher 0.1.0 + tickets-mcp 0.1.0
  (chart `oci://ghcr.io/urmanac/chudmax-mcp` 0.1.0, plus the recorded
  service-cidrs pin — run-time only, never committed). The marked values file
  seeds 0.1.0 everywhere — the first policy resolution (0.1.1 IS published,
  digest `sha256:14b33b82…`) produces the first REAL review-branch bump.
- **The render contract, proven locally both ways:** chart 0.1.1 renders with
  the file's tags (the file beats the chart's 0.1.1 defaults) and with a
  scratch 9.9.9 override (the marked keys are REAL values keys). Note: the
  tickets-mcp image line renders QUOTED — the greps are substring-based, safe.
- **kubeconform:** 8/8 module manifests valid with the datreeio CRD catalog;
  14/14 render resources valid.
- **shellcheck clean** — the fixes worth remembering: a go-template with
  `$vars` inside single quotes trips SC2016 (use the escaped double-quote
  form); the unused `run()` helper in verify.sh was removed (SC2317);
  `A && B || C` replaced with if/else (SC2015); the automation receipt reads
  its OWN Ready condition (a stale-variable bug caught in review).
- **The no-cluster fail-fast proven locally:** both scripts die rc=2 with the
  accepted messages before any cluster call.
- `k8s/image-automation/` is clean of RFC1918 literals → the phase-18 job's
  hygiene grep covers the kit + the module + the workflow.
- The module README carries a PHASE 18 FINALIZATION note superseding the
  old same-named-Secret mapping row.

## Merge state (2026-12-02, PR #22 merged)

- The coordinator pushed two refinements to the branch before merging
  (`40a5625` + the boundary fix inside it): (1) the install.sh shellcheck
  fixes my local round had applied but not committed (the go-template
  escaped-double-quote form + the ${SSH_URL}/${PUBLIC_URL} sed) — a reminder
  to commit script fixes in the same commit as their proof; (2) a LIVE-TOPOLOGY
  catch in verify.sh: **HTTPRoute `chudmax-tickets` lives in
  `chudmax-releases` (SOURCE_NS), only `flux-webhook-receiver` is in
  `flux-system`** — the boundary receipt now queries each route in its own
  namespace. My local proofs could not catch that (no cluster); the
  coordinator's live knowledge did.
- The merge also carried the phase-15b kit (Flagger + loadtester HelmReleases,
  the chudmax-web HelmRelease + Canary, sanitized Leg 1+2 receipts) and the
  phase-17 kit (SPIFFE mTLS + receipts), plus `docs/RELEASING.md` (the
  cross-repo release/promotion policy: tags from green main, cosign OIDC,
  Keep-a-Changelog, the prerelease-vs-Latest gate) and `CHANGELOG.md`.
- The mcp chart moved on main (the phase-17 mTLS values keys) — the runbook's
  release-upgrade contract stays "the ESTABLISHED sets + `-f` the values
  file"; the release persona re-derives the exact sets from the current
  receipt chain at run time.
- Still pending (the coordinator's live-fire): the phase-18 receipts
  (`k8s/placement/phase-18/receipts.md`) — they land as a post-merge docs
  commit when the live-fire output returns.

## Learnings / notes for future agents

- The live releases are **helm-CLI-installed** (phase-11's
  `helm upgrade --install`); there are NO HelmRelease manifests for the
  mcp/engine releases in the repo — a git-side values bump deploys when the
  release persona re-runs the upgrade with `-f`, until 15b's Flux turn-on.
- mcp chart values keys: top-level `image.{repository,tag}` (fetcher) and
  `server.image.{repository,tag}` (tickets-mcp), tags currently `"0.1.1"`; the
  umbrella aliases the mcp subchart (`fullnameOverride: chudmax-mcp`) and owns
  the web image (its exact values group verified at implementation against
  `k8s/umbrella/chudmax/values.yaml` + the umbrella README pins table).
- Flux v2.10.1 marker forms verified against
  fluxcd.io/flux/guides/image-update/: full-ref, `:name`, `:tag`, `:digest`
  (digest needs `digestReflectionPolicy` — deferred per the phase-8 note).
- `GitAllBranchReferences=true` (the v2.10.1 default): once
  `review/image-updates` exists remotely the controller checks it out and
  appends; the force-push overwrite keeps the review tip = the latest
  resolution while `main` never moves.
- The web image has NO live pods (phase-15a receipted "chudmax-web (no pods
  live, no-op)") — web's markers are wired but its deployment leg is a 15b
  surface.
- CI jobs in `placement-validate.yml` are per-phase (`validate`, `phase-12`,
  …, `phase-15a`, `phase-16`); the `phase-18` job joins the tail.
- The repo-sync Receiver + `flux-webhook-receiver` route stay untouched; GHCR
  has no push webhooks, so the 5m scan interval is the trigger (no Receiver
  change).
- The phase kit operating mode: the coordinator runs the scripts on the k3s
  host, receipts are pasted back SANITIZED; codes + facts only, never raw
  output from outside the scripts.
