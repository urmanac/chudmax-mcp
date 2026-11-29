#!/usr/bin/env bash
# The phase-11 k3s bootstrap (T-0037): single-node k3s ON the engine host.
#
#     sudo ./bootstrap-k3s.sh
#
# Installs k3s WITHOUT its bundled Traefik and servicelb (klipper-lb) so :80
# and :443 stay free for the ADR-001 Traefik Gateway API chart (hostNetwork,
# phase 15); wires the kubeconfig; opens the paths the cluster needs in ufw
# (the pod/service CIDRs are derived LIVE from the installed cluster and
# masked in output — no RFC1918 literal is ever committed); installs helm and
# Flux v2.10.1 (+ the image/source extra controllers). Then run verify.sh for
# the live-fire proof.
#
# Exit codes: 2 = environment (root/ports/tools), 3 = the cluster did not come up.
set -euo pipefail

K3S_CHANNEL="${K3S_CHANNEL:-stable}"
FLUX_VERSION="${FLUX_VERSION:-2.10.1}"
SKIP_FLUX="${SKIP_FLUX:-0}"

die() { printf 'FATAL: %s\n' "$1" >&2; exit "${2:-1}"; }

# Output hygiene: ANY RFC1918 dotted quad (bare address or /CIDR) in printed
# lines — node IPs, pod CIDR, ufw rules — is masked, so the output can be
# pasted into public artifacts as-is. (The bootstrap never handles the
# engine's address at all; verify.sh owns that.)
mask() {
  sed \
    -e 's/\b10\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b172\.\(1[6-9]\|2[0-9]\|3[01]\)\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g' \
    -e 's/\b192\.168\.[0-9]\{1,3\}\.[0-9]\{1,3\}\(\/[0-9]\{1,2\}\)\{0,1\}\b/<RFC1918>/g'
}
log() { printf '%s\n' "$*" | mask; }
run() { set +e; "$@" 2>&1 | mask; local rc=${PIPESTATUS[0]}; set -e; return "$rc"; }

[ "$(id -u)" -eq 0 ] || die "run with sudo — the k3s install and ufw need root" 2
command -v curl >/dev/null 2>&1 || die "curl not found — install it first" 2
command -v ss >/dev/null 2>&1 || die "ss not found (iproute2) — install it first" 2

# --- port pre-checks: :80/:443/:6443 must be free ----------------------------
port_free() { # port_free <port>
  if ss -ltn | awk 'NR>1 {print $4}' | grep -Eq "[:.]${1}\$"; then
    die "port ${1} is already listening — free it first (k3s's apiserver binds :6443; the bundled Traefik/servicelb this install disables would take :80/:443)" 2
  fi
  log "port ${1}: free"
}
port_free 80
port_free 443
port_free 6443

# --- k3s (no bundled Traefik, no servicelb → :80/:443 stay free) --------------
if command -v k3s >/dev/null 2>&1; then
  log "k3s already present — the --disable flags apply at FIRST install; continuing (the inventory checklist records the actual state)"
else
  log "installing k3s (channel ${K3S_CHANNEL}; --disable=traefik --disable=servicelb)"
  if ! curl -sfL https://get.k3s.io | INSTALL_K3S_CHANNEL="$K3S_CHANNEL" sh -s - server --disable=traefik --disable=servicelb 2>&1 | mask; then
    die "the k3s install failed — see the masked output above" 2
  fi
fi
log "rollback: the uninstall script is at /usr/local/bin/k3s-uninstall.sh"

# --- kubeconfig + node ready ---------------------------------------------------
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
ready=""
for _ in $(seq 1 60); do
  ready="$(kubectl get nodes -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)"
  [ "$ready" = "True" ] && break
  sleep 2
done
[ "$ready" = "True" ] || die "the node did not go Ready within the wait — check the k3s logs (journalctl -u k3s)" 3
log "== node receipt =="
run k3s --version | head -n 1
run kubectl get nodes -o wide

# --- the pod/service CIDRs, derived LIVE (no committed literals) ---------------
POD_CIDR="${K3S_POD_CIDR:-$(kubectl get nodes -o jsonpath='{.items[0].spec.podCIDR}' 2>/dev/null || true)}"
svc_ip="$(kubectl get service kubernetes -n default -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
SVC_CIDR="${K3S_SVC_CIDR:-$(printf '%s' "$svc_ip" | awk -F. 'NF==4 {print $1"."$2".0.0/16"}')}"
if [ -z "$POD_CIDR" ] || [ -z "$SVC_CIDR" ]; then die "could not derive the pod/service CIDRs — set K3S_POD_CIDR and K3S_SVC_CIDR explicitly (they are masked in receipts)" 2; fi
log "pod CIDR and service CIDR derived from the live cluster (masked in receipts; override via K3S_POD_CIDR / K3S_SVC_CIDR)"

# --- ufw: open what the cluster needs (the k3s recipe) --------------------------
# The review's fact: ufw is ACTIVE on this host. The pod→host path (which the
# engine port rides) and the service-VIP path both need allowing — the same
# pre-DNAT/post-DNAT duality the phase-6 apiserver rule taught.
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  log "ufw is active — allowing the apiserver port and the pod/service CIDR paths (the engine port rides the pod path; rules masked below)"
  ufw allow 6443/tcp
  ufw allow from "$POD_CIDR" to any
  ufw allow from "$SVC_CIDR" to any
  ufw status | mask
else
  log "ufw absent or inactive — nothing to open; if the verify probes time out later, check the host firewall first"
fi

# --- helm (the phase-3 recipe — a download, not a build) ------------------------
if ! command -v helm >/dev/null 2>&1; then
  log "installing helm v3.16.4"
  curl -fsSL -o /tmp/helm.tgz "https://get.helm.sh/helm-v3.16.4-linux-amd64.tar.gz"
  tar -xf /tmp/helm.tgz -C /tmp
  install -m 0755 /tmp/linux-amd64/helm /usr/local/bin/helm
fi
run helm version

# --- Flux v2.10.1 + the image/source extra controllers (skip-able) --------------
# The named inventory target. NO GitRepository/repo-sync objects are applied —
# that wiring is phase 12's; idle controllers are harmless.
if [ "$SKIP_FLUX" != "1" ]; then
  [ "$(uname -m)" = "x86_64" ] || die "this kit targets the reviewed x86_64 host — install the flux CLI manually for $(uname -m) (https://fluxcd.io/flux/installation/) and re-run" 2
  if ! command -v flux >/dev/null 2>&1; then
    log "installing the flux CLI v${FLUX_VERSION}"
    curl -fsSL -o /tmp/flux.tgz "https://github.com/fluxcd/flux2/releases/download/v${FLUX_VERSION}/flux_${FLUX_VERSION}_linux_amd64.tar.gz"
    tar -xf /tmp/flux.tgz -C /usr/local/bin flux
  fi
  run flux --version
  log "installing Flux v${FLUX_VERSION} (+ source-watcher, image-reflector, image-automation)"
  flux install --version="v${FLUX_VERSION}" \
    --components-extra=source-watcher,image-reflector-controller,image-automation-controller
  run kubectl -n flux-system get deployments
else
  log "SKIP_FLUX=1 — Flux is left for the phase-12 wiring"
fi

# --- the close ------------------------------------------------------------------
log "== bootstrap receipts above are masked (paste-safe) =="
log "next: sudo ENGINE_HOST_IP=<the engine's LAN address> $(cd "$(dirname "$0")" && pwd)/verify.sh"
log "the box rules hold: nothing here edits the engine itself (its env or its install record — phase 14's gate)"
