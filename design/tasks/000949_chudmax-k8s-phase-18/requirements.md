# Requirements: Wire Live Flux Image Automation + Handover Runbook (Phase 18)

## Background

T-0037 phase 18 is the **final handover**: the Flux image-automation objects
designed and CI-rehearsed in phase 8 (`k8s/image-automation/`) go LIVE on the
scratch k3s cluster, and the release process is documented as a runbook and
rehearsed end-to-end so chudmax/Hermes can carry one real release. Multi-node
Cozystack + MetalLB BGP stay explicitly deferred to phase 20+.

Verified live facts (2026-12-02): Flux v2.10.1 runs in `flux-system` with all 7
controllers **including** `image-reflector-controller` and
`image-automation-controller`; the three house images are public on GHCR so
anonymous scans resolve (`ghcr.io/urmanac/chudmax/{fetcher,tickets-mcp,web}`);
`GitRepository chudmax-source` (`chudmax-releases`) carries a **READ-ONLY SSH
deploy key** (Secret `chudmax-repo-auth`) that must not be compromised.

## User stories

1. **As the release automation (Flux bot):** when a semver tag is pushed to any
   house image, I scan it (≤5m interval), resolve the policy, and commit the
   resolved tags onto `review/image-updates` of `urmanac/chudmax-mcp` —
   **NEVER `main`** — using a dedicated write-scoped credential, without
   touching `chudmax-source`'s read-only deploy key.
2. **As the release-carrying agent (chudmax/Hermes):** I follow the runbook to
   turn a review-branch commit into a release — open the MR, get it merged,
   run the release upgrade consuming the marked values file, hand to the
   Flagger canary (phase 15b) — producing receipts at every step.
3. **As the coordinator:** I provision the push credential out-of-band, run
   `install.sh`/`verify.sh` live on the k3s host, and paste SANITIZED receipts
   (RFC1918 → `<RFC1918>`, `Bearer <value>` → `Bearer <MASKED>`, tokens never
   printed, secrets as character counts).
4. **As the reviewer:** CI proves the kit's plumbing (shellcheck, fail-fast
   env gate, RFC1918/Bearer hygiene, manifest + render asserts) on every
   push/PR — no cluster needed.

## Acceptance criteria

- `k8s/placement/phase-18/` exists: `README.md` (complete handover runbook +
  personas workflow), `install.sh`, `verify.sh`, and `receipts.md` (committed
  after the live-fire).
- The image-automation module carries the **finalized production wiring**:
  `ImageUpdateAutomation chudmax-image-updates` sourced from a NEW push
  `GitRepository` + NEW write-scoped Secret (HTTPS-token form), `update.path`
  over the marked values file, `git.push.branch: review/image-updates`;
  `chudmax-source` and its `chudmax-repo-auth` Secret are untouched.
- A small marked values file (`k8s/image-automation/values-image-policy.yaml`)
  carries one repository/tag pair per house image using the Flux `:name`/`:tag`
  marker forms — consumed by the release upgrade via `-f`; no chart surgery.
- `verify.sh` proves: ImageRepository scan (`tagCount ≥ 1`), ImagePolicy
  resolution (`status.latestRef`), ImageUpdateAutomation Ready +
  `lastPushCommit`, the review-branch tip == `lastPushCommit` via an
  **anonymous** `git ls-remote` (public repo — no token in verify), and the
  boundary untouched (Gateway + both HTTPRoutes; `chudmax-source` receipted by
  name/keys only).
- A `phase-18` job in `.github/workflows/placement-validate.yml`: `bash -n` +
  shellcheck, the no-cluster env gate (the die messages accepted), RFC1918 +
  Bearer hygiene greps, manifest asserts (markers present, push branch ==
  `review/image-updates`, sourceRef == the push GitRepository), and a
  helm-render assert that the marked values file drives the tags.
- **Pause-before-PR:** the implementation PR opens only after the coordinator's
  live-fire receipts land in `receipts.md`; the rehearsed release (review
  branch → MR → 15b Flagger canary promotion) closes T-0037.

## Non-goals

- No multi-node Cozystack, no MetalLB BGP (phase 20+).
- No Flagger install / canary turn-on (phase 15b owns it; the runbook documents the leg).
- No `kustomization-flux` turn-on (15b owns the Flux reconciliation turn-on).
- No change to the live releases' helm-CLI operating model, the Gateway routes
  (`flux-webhook-receiver`, `chudmax-tickets`, `chudmax-web`), Prometheus
  monitoring, Hermes, or host Strata :8080.

## Open Questions

1. **Marker home / MR remote:** we recommend the marked values file in
   `urmanac/chudmax-mcp`, so the review MR lands on **GitHub** (`chudmax-mcp`).
   The alternative is the private GitLab repo's `kubernetes/` tree (matching
   the old `update.path` pin), which would need a GitLab write-scoped deploy
   key and keeps the review private. Confirm GitHub/chudmax-mcp?
2. **Push credential form:** we recommend a GitHub **fine-grained PAT**
   (contents read/write, scoped to `urmanac/chudmax-mcp` only) delivered as an
   env var to `install.sh` and stored as the Secret. Alternative: a
   write-enabled deploy key. Which will you provision?
3. **The web leg:** `chudmax-web` has **no live pods** (phase-15a receipted it
   as a no-op). Wire web's markers anyway (complete loop, dormant consumer) or
   defer web's marker wiring to phase 15b when its deployment surface lands?
4. **MR authorship in the rehearsed release:** does chudmax/Hermes open the MR
   with its own approved GitHub credential (needing provisioning), or does the
   coordinator open/merge while the agent carries the remaining release legs?
