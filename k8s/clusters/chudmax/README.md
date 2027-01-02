# k8s/clusters/chudmax — the GitOps bootstrap root

This directory is the bootstrap root of Headframe's own cluster, `chudmax`. The Flux
Operator's `FluxInstance` syncs `https://github.com/urmanac/chudmax-mcp`, branch `main`,
path `k8s/clusters/chudmax`.

**Status: live since 2026-12-09, in its soak.** The cluster was cut over with the
[cutover runbook](#cutover-runbook) below: the Flux Operator runs the controllers, and
every layer and every HelmRelease reconciles from this tree. A merge to `main` that
touches this tree is a deploy. The soak ([step 5](#step-5-soak)) runs until at least
2026-12-16; its clean-up and the two follow-up pull requests are still to do. The
runbook stays as the record of how the cutover was done, corrected where the run found
it wrong.

## The pattern

Four moving parts, all in `flux-system/` and the repository root:

1. **Install the operator once with Helm**, then let Flux adopt it. A `HelmRelease` with
   the same release name and namespace upgrades the existing release in place. The chart
   comes from an `OCIRepository` that selects the Helm chart layer, which is what lets
   Renovate read it as a Helm chart:

   ```yaml
   apiVersion: source.toolkit.fluxcd.io/v1
   kind: OCIRepository
   metadata: {name: flux-operator, namespace: flux-system}
   spec:
     url: oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator
     ref: {tag: "0.64.1"}
     layerSelector:
       mediaType: application/vnd.cncf.helm.chart.content.v1.tar+gzip
       operation: copy
   ---
   apiVersion: helm.toolkit.fluxcd.io/v2
   kind: HelmRelease
   metadata: {name: flux-operator, namespace: flux-system}
   spec:
     releaseName: flux-operator
     serviceAccountName: flux-operator
     chartRef: {kind: OCIRepository, name: flux-operator}
   ```

2. **A `FluxInstance` pinned exactly, syncing the directory that holds it.** The operator
   renders the controllers and a root `Kustomization` for `sync.path`; that path contains
   the `FluxInstance` and the operator `HelmRelease` themselves, so Flux manages Flux:

   ```yaml
   apiVersion: fluxcd.controlplane.io/v1
   kind: FluxInstance
   metadata: {name: flux, namespace: flux-system}
   spec:
     distribution:
       # renovate: datasource=github-releases depName=fluxcd/flux2
       version: "2.10.1"
       registry: ghcr.io/fluxcd
     sync:
       kind: GitRepository
       url: https://github.com/urmanac/chudmax-mcp
       ref: refs/heads/main
       path: k8s/clusters/chudmax
   ```

3. **Renovate** (`/renovate.json`): the `flux` manager bumps every `OCIRepository` tag; a regex manager bumps the `# renovate:` line above
   `distribution.version`; the operator chart and Flux are grouped into one pull request.

4. **CI as the version-skew guard** (`.github/workflows/clusters-validate.yml`): it
   builds the `FluxInstance` with `flux-operator build instance` against the manifests
   that the pinned operator release ships, so a Flux version the operator cannot install
   fails before merge, then builds every layer and validates the result.

Copying the pattern to a fresh cluster: `helm install` the operator with the same values
as the `HelmRelease`, then `kubectl apply` the `FluxInstance`. Two things in this tree are
specific to this cluster and depend on later layers:

- The `FluxInstance` `spec.kustomize` patch mounts the SPIRE CSI driver (`csi.spiffe.io`)
  into source-watcher. That driver comes from the `spire` release in `infra-controllers`,
  which this same `FluxInstance` syncs. On a cluster without SPIRE, source-watcher stays in
  `ContainerCreating` and the `FluxInstance` stays not-Ready (`Reconciliation in
  progress`) until `infra-controllers` has installed spire; the sync objects are applied
  meanwhile. Either accept that, or apply the `FluxInstance` without the patch first and
  add it once SPIRE is healthy. Seen on a kind cluster: without the patch the
  `FluxInstance` was Ready in seconds; with it and no SPIRE it timed out.
- The operator chart's own ServiceMonitor (`serviceMonitor.create`) stays off. Its
  template does not check that the Prometheus Operator API exists, so the install fails on
  a cluster without those CRDs, and this root applies before `monitoring-controllers`.
  The operator is scraped by `k8s/monitoring/configs/servicemonitor-flux-operator.yaml`,
  which `monitoring-configs` applies after the CRDs exist.

What it holds:

- the Flux Operator itself (an `OCIRepository` plus a `HelmRelease`, so the operator
  upgrades through a reviewed pull request like any other chart);
- the `FluxInstance` that installs the seven Flux controllers and creates the sync;
- one `HelmRelease` per component, adopting the releases that were installed by hand;
- the hand-applied objects (Gateway, routes, NetworkPolicies, SPIFFE IDs, the Canary),
  now in Git.

The adoption changes no running version. Every image and chart version on the cluster
after the cutover equals the version before it.

## The tree

```
k8s/clusters/chudmax/
├── README.md                     # this file: the layout and the cutover runbook
├── kustomization.yaml            # resources: flux-system, crds.yaml, infrastructure.yaml, apps.yaml,
│                                 #   apps-test.yaml, engine.yaml, flux-retro.yaml, cert-manager.yaml
├── flux-system/
│   ├── kustomization.yaml
│   ├── flux-operator.yaml        # OCIRepository + HelmRelease flux-system/flux-operator (chart 0.64.1)
│   └── flux-instance.yaml        # FluxInstance flux-system/flux (Flux 2.10.1)
├── crds.yaml                     # Flux Kustomization crds
├── infrastructure.yaml           # Flux Kustomizations infra-controllers, monitoring-controllers,
│                                 #   infra-configs, monitoring-configs
├── apps.yaml                     # Flux Kustomizations apps, apps-canary
├── apps-test.yaml                # Flux Kustomization apps-test (test instances; nothing depends on it)
├── engine.yaml                   # Flux Kustomization engine (the graphics card; nothing depends on it)
├── flux-retro.yaml               # Flux Kustomization flux-retro
├── cert-manager.yaml             # Flux Kustomizations cert-manager, cert-manager-issuers
├── crds/
│   ├── kustomization.yaml
│   ├── namespaces.yaml           # Namespace chudmax-releases
│   ├── ocirepository-spire-crds.yaml # OCIRepository flux-system/spire-crds
│   └── spire-crds.yaml           # HelmRelease flux-system/spire-crds
├── infrastructure/
│   ├── controllers/
│   │   ├── kustomization.yaml
│   │   ├── spire.yaml            # HelmRelease flux-system/spire
│   │   ├── traefik.yaml          # OCIRepository + HelmRelease flux-system/traefik
│   │   ├── ocirepositories.yaml  # OCIRepositories flagger, loadtester
│   │   ├── flagger.yaml          # HelmRelease flux-system/flagger
│   │   └── loadtester.yaml       # HelmRelease flux-system/loadtester
│   └── configs/
│       ├── kustomization.yaml
│       ├── spire-ids.yaml        # ClusterSPIFFEIDs flux-source-watcher, chudmax-fetcher
│       ├── gateway.yaml          # Gateway flux-system/chudmax-gateway
│       ├── networkpolicy-traefik-ingress.yaml
│       ├── httproute-chudmax-tickets.yaml
│       ├── httproute-flux-webhook-receiver.yaml   # paths from ${WEBHOOK_PATH}, ${FLUX_RETRO_WEBHOOK_PATH}
│       └── image-automation/
│           └── kustomization.yaml    # applies k8s/image-automation/*.yaml by path
├── apps/
│   ├── kustomization.yaml
│   ├── chudmax-engine/           # OCIRepository + HelmRelease chudmax-releases/chudmax-engine
│   ├── chudmax-mcp/              # OCIRepository + HelmRelease chudmax-releases/chudmax-mcp
│   ├── chudmax-web/              # OCIRepository + HelmRelease chudmax-releases/chudmax-web
│   ├── hermes/                   # OCIRepository hermes-agent + HelmRelease chudmax-releases/hermes
│   ├── mecris-house/             # Deployment, Service and NetworkPolicy chudmax-releases/mecris-house
│   ├── strata-page/              # OCIRepository + HelmRelease chudmax-releases/strata-page, and its skills/
│   └── repo-sync/
│       └── kustomization.yaml    # applies k8s/repo-sync/ files by path (see "What this tree does not manage")
├── apps-canary/
│   ├── kustomization.yaml
│   ├── canary-chudmax-web.yaml   # Canary chudmax-releases/chudmax-web
│   └── networkpolicy-chudmax-web-canary-ingress.yaml
├── apps-test/
│   ├── kustomization.yaml
│   └── hermes-test/              # Namespace, HelmRelease hermes-test/hermes-test, egress NetworkPolicy, README.md
├── engine/
│   ├── kustomization.yaml
│   ├── nvidia-device-plugin.yaml # DaemonSet kube-system/nvidia-device-plugin-daemonset: the node offers nvidia.com/gpu: 1
│   └── strata-engine.yaml       # Deployment chudmax-releases/strata-engine and its two volume claims
├── cert-manager/                 # see "cert-manager"
│   ├── controller/
│   │   ├── kustomization.yaml
│   │   ├── namespace.yaml        # Namespace cert-manager
│   │   ├── ocirepository.yaml    # OCIRepository flux-system/cert-manager (mirrored chart)
│   │   └── helmrelease.yaml      # HelmRelease cert-manager/cert-manager
│   └── issuers/
│       ├── kustomization.yaml
│       ├── clusterissuers.yaml   # ClusterIssuers letsencrypt-staging, letsencrypt-production (HTTP-01 on `web`)
│       ├── networkpolicy-acme-solver.yaml
│       ├── certificate-hermes.yaml       # Certificate flux-system/hermes
│       ├── certificate-strata.yaml       # Certificate flux-system/strata
│       └── certificate-smoke-test.yaml   # Certificate flux-system/hermes-staging-smoke-test
└── flux-retro/                   # see "flux-retro and the Podinfo fixture"
    ├── kustomization.yaml
    ├── namespaces.yaml           # Namespaces flux-retro, podinfo
    ├── ocirepository.yaml        # OCIRepository flux-system/flux-retro
    ├── helmrelease.yaml          # HelmRelease flux-retro/flux-retro (route + sign-in)
    ├── helmrelease-view.yaml     # Namespace and HelmRelease flux-retro-view: a read-only second instance
    ├── receiver.yaml             # Receiver flux-retro/flux-retro-images (GitHub says when a build is published)
    ├── podinfo-source.yaml       # GitRepository podinfo/chudmax-mcp-podinfo (branch flux-retro/podinfo)
    ├── podinfo-kustomization.yaml    # ServiceAccount, RoleBinding, Flux Kustomization podinfo/podinfo
    └── podinfo/                  # the fixture's manifests: applied from that branch, not from main
        ├── kustomization.yaml
        ├── deployment.yaml       # Deployment podinfo/podinfo (plain manifests)
        ├── service.yaml
        ├── chart-source.yaml     # OCIRepository podinfo/podinfo-chart
        └── chart-release.yaml    # HelmRelease podinfo/podinfo-chart (runs as podinfo-deployer)
```

Every directory under `crds/`, `infrastructure/`, `apps/`, `apps-canary/`, `apps-test/`, `engine/`, `flux-retro/` and `cert-manager/` builds with
`kustomize build --load-restrictor LoadRestrictionsNone <dir>`; the `clusters-validate`
workflow runs that and the Flux builds on every pull request that touches this tree.

## Layers

The operator creates the root Flux Kustomization `flux-system/flux-system`, which applies
this directory. That applies `flux-system/` (the operator and the FluxInstance) and twelve
layer Kustomizations, all in `flux-system`: the seven of the cutover, and `flux-retro`,
`cert-manager`, `cert-manager-issuers`, `apps-test` and `engine` beside them.

| Kustomization | Path | dependsOn |
|---|---|---|
| `crds` | `./k8s/clusters/chudmax/crds` | — |
| `infra-controllers` | `./k8s/clusters/chudmax/infrastructure/controllers` | `crds` |
| `monitoring-controllers` | `./k8s/monitoring/controllers` | `crds` |
| `infra-configs` | `./k8s/clusters/chudmax/infrastructure/configs` | `infra-controllers` |
| `monitoring-configs` | `./k8s/monitoring/configs` | `monitoring-controllers`, `infra-controllers` |
| `apps` | `./k8s/clusters/chudmax/apps` | `infra-configs` |
| `apps-canary` | `./k8s/clusters/chudmax/apps-canary` | `apps`, `monitoring-configs` |
| `apps-test` | `./k8s/clusters/chudmax/apps-test` | `apps` (and nothing depends on it) |
| `engine` | `./k8s/clusters/chudmax/engine` | `crds` (and nothing depends on it) |
| `flux-retro` | `./k8s/clusters/chudmax/flux-retro` | — (and nothing depends on it) |
| `cert-manager` | `./k8s/clusters/chudmax/cert-manager/controller` | — |
| `cert-manager-issuers` | `./k8s/clusters/chudmax/cert-manager/issuers` | `cert-manager`, `infra-configs` (and nothing depends on it) |

```
flux-system (root) ──► crds ──┬─► infra-controllers ──────► infra-configs ──► apps ──┐
                              └─► monitoring-controllers ─► monitoring-configs ──────┴─► apps-canary
                                                (monitoring-configs also waits for infra-controllers)
```

Every layer has `wait: true`: a layer is Ready only when every object it applied is
healthy, and its dependants wait for that. A failed kube-prometheus-stack upgrade stalls
only `monitoring-configs` and `apps-canary`; app delivery and image updates keep flowing.
`flux-retro` is outside the chain for the same reason: while its release or its fixture is
not healthy, only `flux-retro` is not Ready. So is the cert-manager pair: a chart not yet in
the mirror, or a certificate still waiting for its challenge, leaves only those two not Ready.

Only `infra-configs` has a `postBuild` (`substituteFrom` Secret `chudmax-cluster-vars`, for
`${WEBHOOK_PATH}` and `${FLUX_RETRO_WEBHOOK_PATH}`, one path per Receiver). `monitoring-configs` must **never** get one: its Grafana dashboards
contain `${DS_PROMETHEUS}`, and substitution would empty it. The `apps` and
`apps-canary` layers have none either, so envsubst never touches Hermes values or the
Canary's webhook shell.

## Prune policy

During adoption every layer has `prune: false`. Removing a file from a layer in Git leaves
the object on the cluster.

The root Kustomization `flux-system/flux-system` is different: the operator generates it
from `spec.sync` with `prune: true`. Everything the root applies today (the
`FluxInstance`, the flux-operator `OCIRepository` and `HelmRelease`, and the twelve layer
Kustomizations) carries the prune-disabled annotation, so removing any of them from Git
orphans it. **Anything added at the root level later** (under `flux-system/` or in this
directory's `kustomization.yaml`) must carry `kustomize.toolkit.fluxcd.io/prune: disabled`
or live inside a layer; otherwise removing it from Git deletes it from the cluster.

These objects carry `kustomize.toolkit.fluxcd.io/prune: disabled` permanently, so garbage
collection can never delete them, even after pruning is switched on:

- the FluxInstance `flux`, and the flux-operator OCIRepository and HelmRelease;
- the Namespaces `chudmax-releases`, `monitoring`, `flux-retro`, `podinfo`, `cert-manager` and
  `hermes-test`;
- all twelve layer Kustomizations (removing a layer from Git orphans it instead of
  collecting its inventory);
- the HelmReleases `spire-crds`, `spire`, `traefik`, `kube-prometheus-stack`, `flagger`,
  `hermes` and `cert-manager`;
- the Canary `chudmax-web`.

After the soak a separate, reviewed pull request may switch `prune: true` on
`infra-controllers`, `monitoring-controllers`, `infra-configs`, `monitoring-configs`,
`apps` and `apps-canary` (`crds` stays `false`). **If** that pull request merges, deleting
an unprotected object from Git deletes it from the cluster: the chudmax-engine,
chudmax-mcp, chudmax-web and loadtester HelmReleases (an uninstall) and their
OCIRepositories, routes, NetworkPolicies, ClusterSPIFFEIDs, monitors, the image-automation
objects and the repo-sync objects. Protected objects and the layer Kustomizations are only
ever orphaned. Before that pull request, read `flux get kustomizations -A` and each
layer's inventory (`kubectl -n flux-system get kustomization <name> -o
jsonpath='{.status.inventory.entries[*].id}'`) to confirm nothing unexpected would be
collected.

The `flux-retro` layer has `prune: false` too, though it adopted nothing: removing its
release from Git leaves flux-retro installed until it is uninstalled by hand. The one
exception in the tree is inside it. The Flux Kustomization `podinfo/podinfo` has
`prune: true` from the start, so a manifest deleted from the fixture's branch is deleted
from the `podinfo` namespace.

## The engine, and who has the card

One card, two ways to serve: the Deployment `strata-engine` and an engine started by hand on the
host. Both listen on the node's port 8080, so clients see no difference. Never run both.

**Which side serves** is the pod count, kept in the cluster and not in Git:
`kubectl -n chudmax-releases get deploy strata-engine`. `1/1` is the pod, `0/0` is the host or
nobody. A change of image in Git does not change the count.

**To the host:**

```
kubectl -n chudmax-releases scale deploy/strata-engine --replicas=0
kubectl -n chudmax-releases wait --for=delete pod -l app.kubernetes.io/name=strata-engine \
  --field-selector=status.phase!=Failed,status.phase!=Succeeded --timeout=150s
```

Then start the host engine. If it says that the port is in use, or offers another port, stop: the
pod is still there.

**To the pod:** stop the host engine, then

```
kubectl -n chudmax-releases scale deploy/strata-engine --replicas=1
kubectl -n chudmax-releases rollout status deploy/strata-engine --timeout=20m
```

With the count at 1 and the card in use, the pod waits in its `card-guard` step and takes the card
within seconds of it coming free. So scale to 0 before restarting an engine on the host. The guard
runs when a pod is made, not when its container restarts.

Only `kubectl scale` holds. Checked on 2027-01-01 with the count at 0: two reconciles of this
layer, one with nothing to change and one that wrote the Deployment, left it at 0 and started no
pod. A count set with `edit`, `patch` or `apply` was not tried. Delete the pod to restart it;
`rollout restart` is undone by Flux and restarts it twice. After a reboot the pod comes back by
itself when the count is 1 ([After a reboot](#after-a-reboot)).

**Made by hand before the first start:** a runtime on the host, the model files, one
PersistentVolume and three Secrets. None of them is in Git, because each belongs to the machine or
holds a key. [First start](#first-start) gives them as commands, for this box or for yours. Where a
step was not tried here, it says so.

For the whole picture, drawn seven times for seven readers, see
[the C4 map of the model service](../../../docs/model-service-c4.md).

### First start

For a single-node k3s box with an NVIDIA card and Flux. Do steps 1 and 3 to 6 before the `engine`
layer is applied; step 2 is a check for afterwards. The namespace in every command,
`chudmax-releases`, is this cluster's. The engine's image is `ghcr.io/kingdonb/strata`, published by
a fork of Strata (`kingdonb/Strata`); "the fork" below is that repository.

The namespace must exist before steps 5 and 6. On a fresh cluster it does not: the `crds` layer
makes it, and `engine` waits only for `crds`, so the two arrive one after the other. Make it by
hand first:

```bash
kubectl create namespace chudmax-releases
```

The `crds` layer then takes it over and adds its labels. On this cluster the namespace was there
before Flux too (`crds/namespaces.yaml` says how). **A fresh cluster started this way was not
tried.**

For size: with this model and this context loaded and the engine idle, Strata's monitor showed the
card at 15.8 of 16 GB and system RAM at 40.9 of 76 GB (2027-01-01). These are one box's figures.

**1. The host: the NVIDIA runtime.** The driver must already work on the host (`nvidia-smi` lists
the card). This box runs driver 595.112.13. The image's flavor, `cuda13`, wants 580 or newer, by
the Strata documentation (`docs/DOCKER.md`).

Then the NVIDIA Container Toolkit, from NVIDIA's apt repository, by
[NVIDIA's install guide](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html).
Here it is version `1.20.3-1`: four packages, installed at that version and held. First add
NVIDIA's apt repository as the guide says, and run `sudo apt-get update`. Then, in the form of the
guide:

```bash
V=1.20.3-1
sudo apt-get install -y nvidia-container-toolkit=$V nvidia-container-toolkit-base=$V \
  libnvidia-container-tools=$V libnvidia-container1=$V
sudo apt-mark hold nvidia-container-toolkit nvidia-container-toolkit-base \
  libnvidia-container-tools libnvidia-container1
```

Version 1.20.2 was reported to break rootless containers. That report was not checked for this
page.

Do not run `nvidia-ctk runtime configure` for k3s: it writes containerd files that k3s does not
read. k3s looks for the runtime only when it starts, so restart it once after the install, then
check:

```bash
sudo systemctl restart k3s
sudo grep nvidia /var/lib/rancher/k3s/agent/etc/containerd/config.toml
```

The API is away for the length of the restart; pods keep running. The `grep` is the check from the
k3s documentation: lines that name the `nvidia` runtime mean k3s found it. Here the k3s log then
said `Found nvidia container runtime at /usr/bin/nvidia-container-runtime`.

The RuntimeClass `nvidia`, which both manifests in `engine/` name, comes with k3s. The k3s
documentation says it ships a RuntimeClass for every runtime it supports, so there is nothing to
create and this tree holds no RuntimeClass manifest. Here: k3s v1.37.4.

Boot order. The toolkit's device file, `/var/run/cdi/nvidia.yaml`, lies on a memory filesystem, and
`nvidia-cdi-refresh.service` writes it again at each boot. A systemd drop-in (a small file that adds
to a unit) makes k3s start after it:

```bash
sudo install -d /etc/systemd/system/k3s.service.d
printf '[Unit]\nAfter=nvidia-cdi-refresh.service\n' \
  | sudo tee /etc/systemd/system/k3s.service.d/10-after-nvidia-cdi.conf
sudo systemctl daemon-reload
```

It held across the reboot of 2027-01-01 ([After a reboot](#after-a-reboot)).

Optional, and done here: unattended upgrades no longer touch the NVIDIA driver or the kernel. The
file `/etc/apt/apt.conf.d/52unattended-upgrades-nvidia` holds an
`Unattended-Upgrade::Package-Blacklist` with eight entries:

```
Unattended-Upgrade::Package-Blacklist {
    "nvidia-";
    "libnvidia-";
    "xserver-xorg-video-nvidia-";
    "linux-image-";
    "linux-modules-";
    "linux-main-modules-";
    "linux-headers-";
    "linux-generic";
};
```

The eight entries are this box's. The layout around them is apt's usual form, not a copy of the
file on the box. The reason is a guess that was not tested: a kernel that arrives without its
NVIDIA module would leave the next boot with no card. The cost: those upgrades come by hand, with
a reboot.

**2. The device plugin: a check.** NVIDIA's device plugin is `engine/nvidia-device-plugin.yaml`. It
is in the same layer as the engine, so it arrives with the first apply (step 7). Once it runs:

```bash
kubectl describe node | grep nvidia.com/gpu
```

shows `nvidia.com/gpu: 1`. Here a throwaway pod with `runtimeClassName: nvidia` that ran
`nvidia-smi` also listed the card. To see this before the engine starts, apply the layer first with
only the plugin in `engine/kustomization.yaml`. That is how it went here: the plugin and the engine
were two pull requests.

**3. The model files.** The pod downloads nothing. On the host, one folder with a folder
`nemochonk/` in it:

```
/path/to/your/models/
└── nemochonk/
    ├── NemoChonk-Nano-95B-A7B-Compact.strata   # the model, 35.5 GiB
    ├── NemoChonk-Nano-95B-A7B-Vision.strata    # the picture reader, 1.6 GiB
    ├── NemoChonk-Nano-95B-A7B-DMTP5.strata     # the drafter, 1.0 GiB
    └── tokenizer/
        ├── tekken.json
        ├── tokenizer.json
        ├── chat_template.jinja
        └── generation_config.json
```

The guard refuses to start when one of the three `.strata` files is missing. It does not check the
`tokenizer/` folder.

The files must be readable from inside the pod. The pod runs as root, but the manifest drops every
capability, so the permission bits apply to that root as to any other user. Unless root owns the
files, they and the folders from the mounted one downwards must be readable by others: for example
mode 644 on the files and 755 on the folders. A file the guard cannot read is reported as missing.
This is reasoned from the manifest; it was not tried here.

The source is the Hugging Face repository `strata-engine/NemoChonk-Nano-95B-A7B-Preview-Strata`,
which the Strata README names. Here the files were downloaded by `strata launch` on the host,
before the engine moved into a pod; that install also left `.done` marker files and a folder
`tokenizer-serve` beside them. **A download by hand into this layout was not tried.** The model has
its own licence: read the model card.

**4. The PersistentVolume.** Made by hand, because the path belongs to the machine. Save this with
your own path and `kubectl apply -f` it:

```yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: strata-engine-models
spec:
  capacity:
    storage: 200Gi
  accessModes: [ReadOnlyMany]
  persistentVolumeReclaimPolicy: Retain
  storageClassName: ""
  claimRef:
    namespace: chudmax-releases
    name: strata-engine-models
  hostPath:
    path: /path/to/your/models   # the folder that holds nemochonk/
    type: Directory
```

Undo: `kubectl delete pv strata-engine-models`. With `Retain`, no model file is touched. While the
claim `strata-engine-models` is bound to the volume, Kubernetes holds the delete back until that
claim is gone too.

The other claim, `strata-engine-data`, needs nothing by hand: it names no storage class, so the
cluster's default class provides it. k3s ships one, `local-path`. On a cluster with no default
class that claim stays Pending.

**5. The two Secrets of the engine.** Nothing below prints a key.

The key that clients must send, 16 characters or more (the fork's `docs/FORK_IMAGE.md`). A new one:

```bash
openssl rand -hex 32 | tr -d '\n' | kubectl -n chudmax-releases create secret generic strata-engine-key \
  --from-file=api-key=/dev/stdin
```

Or the key of an engine you already run: run this, then paste the key and press Enter. Nothing is
shown.

```bash
read -rs K && printf '%s' "$K" | kubectl -n chudmax-releases create secret generic strata-engine-key \
  --from-file=api-key=/dev/stdin; unset K
```

Here the key equals the host engine's, so no client changed. Whatever calls the engine must hold
the same key: the chat page's Secret `strata-page-engine`, and Hermes.

The tool servers of the engine's own chat page:

```bash
kubectl -n chudmax-releases create secret generic strata-engine-mcp \
  --from-file=mcp.json=/path/to/your/mcp.json
```

Here that was the host engine's own file, `~/.config/strata/mcp.json`. The file may hold tokens,
which is why it is a Secret. The mount is not optional: without this Secret the pod does not start.
**A file with no servers (`{"mcpServers": {}}`) was not tried.**

**6. The name inside the cluster.** The chart `chudmax-engine` (its source is
`urmanac/chudmax-engine`; its release here is `apps/chudmax-engine/`) makes a Service without a
selector and an EndpointSlice, so that pods reach the engine by one name. Its value `endpoint.host`
is **the node's own address** on your network, because the pod uses the node's network
(`kubectl get node -o wide` shows it as INTERNAL-IP). It comes from the Secret
`chudmax-engine-values` and is never in Git. The release is in the `apps` layer and fails without
the Secret:

```bash
printf 'endpoint:\n  host: %s\n' "<the node's address>" \
  | kubectl -n chudmax-releases create secret generic chudmax-engine-values --from-file=values.yaml=/dev/stdin
```

**This exact command was not run here:** the Secret already existed. It was made in
[step 0a](#step-0a-create-the-three-new-secrets-changes-the-cluster) of the cutover, which reads
the address from a live EndpointSlice, and a fresh box has none. If the host runs a firewall, pods
must be able to reach the node's port 8080; the historical kit
[`k8s/placement/phase-11`](../../placement/phase-11/README.md) records the `ufw` rules of this
box's first install.

**7. The first apply starts the pod.** The Deployment has no `replicas` field, so the count starts
at 1: the merge that brings the Deployment starts the pod. When an engine on the host holds the
card, that is safe, because the guard waits.

### Watching it

```bash
kubectl -n chudmax-releases get pods -l app.kubernetes.io/name=strata-engine
kubectl -n chudmax-releases logs deploy/strata-engine -c engine
kubectl -n chudmax-releases logs deploy/strata-engine -c card-guard
```

The second is the engine's own log. The third is where a waiting pod says why: `the card is in use
(N MiB): waiting until it is free`, then `the card is free (N MiB)`. A missing model file is named
there too.

The pod shows `1/1` once the engine's own health check passes inside the container: that is what
the readiness probe runs. When it serves, `/health` on the node's port 8080 answers ok and names
the model, here `nemochonk-compact`.

Strata's monitor, a full-screen view of the model, the card and the requests, runs inside the pod.
By itself it does not find the pod's key and shows "AUTHORIZATION REQUIRED". Give it the key in an
environment variable. This shows the key nowhere:

```bash
kubectl -n chudmax-releases exec -it deploy/strata-engine -c engine -- \
  sh -c 'STRATA_TELEMETRY_KEY="$(cat "$API_KEY_FILE")" exec strata monitor --credential-env STRATA_TELEMETRY_KEY'
```

`q` leaves the monitor and does not stop the engine. For one snapshot without the full screen, add
`--once` to the `strata monitor` command and drop `-it`. One caution, reported and not checked
again: the monitor's Connect view (view 7) hides the key until `k` is pressed.

### After a reboot

It comes back by itself when the count is 1. This box was rebooted on 2027-01-01 with the pod
serving, and nobody touched the box or the cluster afterwards. What it did that day:

- 3 min 4 s from the moment it stopped answering ping to the pod being Ready. The engine's
  `/health` had stopped answering 7 s before ping did.
- 81 s from the start of the new boot to the pod being Ready.
- k3s became active after the toolkit's device file was written, as the drop-in of step 1 orders it.
- The guard found the card free (2 MiB). The new pod was Ready 55 s after it was made, with no
  restart.

That is one reboot of one box, not a promise for yours.

The old pod does not restart in place. After the boot the kubelet rejected it: phase `Failed`,
reason `UnexpectedAdmissionError`, with a message that no healthy `nvidia.com/gpu` device was
present. The Deployment made a new pod 6 s later. The likely cause, which fits the message and the
timing and is not proven: the kubelet admitted the pod before the device plugin had registered the
card.

The rejected pod stays in the list, shown as `Unknown` by `kubectl get pods`, until it is deleted:

```bash
kubectl -n chudmax-releases get pods -l app.kubernetes.io/name=strata-engine
kubectl -n chudmax-releases delete pod <its name>
```

Expect one such pod after each reboot. It is harmless.

**Not tried:** a reboot while the count is 0 and the host engine serves. Expected, not measured: the
pod stays away, and nobody serves until someone scales to 1 or starts the host engine.

### A new image

The image never updates itself. A new release is a pull request that changes one line of
`engine/strata-engine.yaml`: the `image:` of `card-guard`, tag and digest together. The engine
container reads the same line through a YAML anchor. Flux proposes that pull request, and a
person merges it.

**How the proposal is made.** `ImagePolicy strata-engine-image`
(`infrastructure/configs/image-automation/engine-image.yaml`) selects the newest image of this
box's train, `<upstream version>-mbp.rtx.<N>-cuda13`, with its digest. The Wolf train is
published under the same image name and is never selected. The `image:` line carries the
policy's setter marker, and `ImageUpdateAutomation engine-image-updates` writes the new tag and
digest there on the branch `review/engine-image`, never on `main`; `image-update-pr` opens the
pull request, with a warning that merging restarts the engine. The policy scans every ten
minutes and so does the automation, so the pull request follows a published image by up to
twenty minutes. A pull request opened this way runs no checks by itself: close and reopen it to
run them. The same line can still be changed by hand in a pull request of your own; the
workflow then closes Flux's.

Read the policy's answer:

```sh
kubectl -n flux-system get imagepolicy strata-engine-image -o jsonpath='{.status.latestRef}'
```

`clusters-validate` runs a table of tags through the policy's pattern, in a model of Flux and
not in Flux, and holds the marker to that one line. Flux's rewrite of the line was run once by
hand through the setter code of image-automation-controller v1.3.1: the one line changed, and
the anchor stayed.

Around the merge:

- **The digest.** The fork prints it at the end of the build run that pushes the image (the fork's
  `docs/FORK_IMAGE.md`), and the image's package page on GitHub shows it. With a tag and a digest
  on one line, the digest decides what is pulled; the tag is there for people.
- **Pull the image on the node first.** The strategy is `Recreate`, for the one card: the old pod
  is removed before the new image is pulled, so nothing serves during the pull. The image pulls
  without a login. One way, with the `crictl` that k3s ships (a pointer, not a record of a run
  here): `sudo k3s crictl pull ghcr.io/kingdonb/strata:<tag>@sha256:<digest>`.
- **Then merge, and watch:** `kubectl -n chudmax-releases rollout status deploy/strata-engine
  --timeout=20m`. A change of image does not change the count: with the count at 0, the new image
  waits until someone scales to 1.
- **To restart the pod without a new image, delete it:** `kubectl -n chudmax-releases delete pod -l
  app.kubernetes.io/name=strata-engine`. Never `kubectl rollout restart`: Flux undoes it, and the
  pod restarts twice.

### What to change for your own box

All of these are in `engine/strata-engine.yaml` unless another place is named.

| What | Here | Note |
|---|---|---|
| Namespace | `chudmax-releases` | On the two claims and the Deployment, in the `claimRef` of the PersistentVolume, and in every command of this section. `crds/namespaces.yaml` makes it. |
| Memory request | `40Gi` | This node's. A request larger than the node's free memory leaves the pod Pending: lower it on a smaller node. There is no limit on purpose: the engine plans from the whole machine's memory. |
| Context | `CONTEXT`, `262144` | Tokens of context. |
| Model and family | `FAMILY` `nemochonk`, `MODEL` `Compact`, `MODEL_PATH`, and the three file names in the guard's loop | They go together. This tree holds this one combination. |
| The guard's limit | `500` in the `card-guard` script | The pod waits until the card's used memory is under 500 MiB. If something on your box always holds more than that, the pod waits forever: raise the number. The guard reads the first card only. |
| `PRESET` | `chudmax` | Only the name these settings are saved under in `/data`. |
| Size of the model volume | `200Gi` | The PersistentVolume must offer at least what the claim asks for. |
| The node's address | Secret `chudmax-engine-values` | Yours (step 6). |
| Where Flux reads the layer | `engine.yaml`: `sourceRef`, `path`, `dependsOn` | This repository and this tree. |

**The smallest set of files to take**, as far as the manifests show:

- `engine.yaml`, the Flux Kustomization of the layer.
- `engine/kustomization.yaml`, `engine/nvidia-device-plugin.yaml` and `engine/strata-engine.yaml`.
- A namespace. Here `crds/namespaces.yaml` makes it, in the `crds` layer that `engine` depends on.
  That layer also brings the SPIRE definitions; nothing in `engine/` refers to them.
- Only for a name inside the cluster: the three files of `apps/chudmax-engine/`, with the Secret of
  step 6. Without them the engine still listens on the node's port 8080.

This list is read from the manifests. It is not a record of a run with only these files.

### Limits

- No NetworkPolicy applies to the pod, in either direction, because it is on the node's network.
  The key locks the API. The engine's built-in chat page, on the same port, has no sign-in: on
  2027-01-01 it loaded without a key while the API refused one. Whoever can reach port 8080 on the
  node can chat there, with the tool servers of `mcp.json` and Strata's own tools (install, remove,
  start, stop). `"mcp": {"builtin_strata": false}` in `mcp.json` turns Strata's own off; there is no
  read-only setting. Keep the port on a network you trust.
- The engine image is not signed: no cosign signature, no attestation. It is pinned by digest, it
  is built from the release's signed feed with every package checked, and a published name is
  never replaced.
- The guard is a backstop, not a lock. It runs when a pod is made, not when a container restarts,
  and it does not see a host engine that starts between the guard and the load. The ordered steps
  under "To the host" and "To the pod" are the control.
- The startup budget is 15 minutes (90 checks, 10 s apart). A slower load is killed and starts over.
- Readiness holds back no traffic, because the Service has no selector: during a load, clients get
  a refused connection.
- With `Recreate` the old pod is gone before a new image is pulled. Pull the image on the node
  before a bump.
- One `Failed` pod is left after each reboot, until somebody deletes it.
- Prometheus does not scrape the engine for now: on 2027-01-01 its target was down with a 401,
  though the ServiceMonitor sends the token of `monitoring/chudmax-engine-metrics-auth`.
- Not tried: a fresh cluster with the namespace made by hand, a download of the model files by
  hand, model files that root does not own, an `mcp.json` with no servers, the command of step 6
  as written, and a reboot with the count at 0.
- The times above are from one box and one reboot.

## Secrets (created out of band, never in Git)

No Secret manifest lives under `k8s/clusters/`; the `clusters-validate` workflow fails if
one appears. Names and keys only:

Already on the cluster, referenced by name:

| Namespace / Secret | Keys | Used by |
|---|---|---|
| `chudmax-releases/chudmax-mcp-auth` | `token` | chudmax-mcp server bearer auth |
| `chudmax-releases/chudmax-repo-auth` | `identity`, `identity.pub`, `known_hosts` | GitRepository `chudmax-source` |
| `chudmax-releases/webhook-token` | `token` | Receiver `chudmax-repo` |
| `chudmax-releases/chudmax-web-mcp-values` | `values.yaml` | HelmRelease `chudmax-web` `valuesFrom` |
| `chudmax-releases/hermes-api-key` | `API_SERVER_KEY` | Hermes |
| `chudmax-releases/hermes-telegram` | `TELEGRAM_BOT_TOKEN`, `TELEGRAM_ALLOWED_USERS`, `TELEGRAM_HOME_CHANNEL` | Hermes |
| `flux-system/chudmax-mcp-push-auth` | `identity`, `identity.pub`, `known_hosts` | GitRepository `chudmax-mcp-push` (image automation) |
| `monitoring/chudmax-engine-metrics-auth` | `token` | ServiceMonitor `chudmax-engine` |

New, created by hand. Three are from step 0a of the cutover (`chudmax-engine-values`,
`chudmax-mcp-values`, `chudmax-cluster-vars`); the engine's two are from
[First start](#first-start), step 5:

| Namespace / Secret | Keys | Used by |
|---|---|---|
| `chudmax-releases/chudmax-engine-values` | `values.yaml` (shape: `endpoint:` / `  host: <engine address>`; the address is the node's own, see [First start](#first-start), step 6) | HelmRelease `chudmax-engine` `valuesFrom` (not optional: a missing Secret fails the release and changes nothing) |
| `chudmax-releases/chudmax-mcp-values` | `values.yaml` (shape: `networkPolicy:` / `  egress:` / `    apiServer:` / `      cidrs: [<service CIDR>]`) | HelmRelease `chudmax-mcp` `valuesFrom` (not optional, same reason) |
| `chudmax-releases/hermes-oidc` | `HERMES_DASHBOARD_OIDC_ISSUER`, `HERMES_DASHBOARD_OIDC_CLIENT_ID` (both required); `HERMES_DASHBOARD_OIDC_CLIENT_SECRET`, `HERMES_DASHBOARD_OIDC_SCOPES` (optional: no secret = public client with PKCE) | HelmRelease `hermes`: the Webapp's sign-in through Pocket ID |
| `chudmax-releases/hermes-webapp-proxy` | `HERMES_WEBAPP_TRUSTED_PROXY_BRIDGE` (the node's address on the pod network bridge: the first address of its pod CIDR); an exact IP, never a range | HelmRelease `hermes`: `dashboard.trusted_proxies` |
| `flux-system/hermes-webhook-flux` | `headers` (one line of YAML: `X-Gitlab-Token: <the route's secret>`) | Providers `hermes-webhook` and `hermes-webhook-versions`: the token Hermes's webhook routes `flux-image-news` and `flux-version-news` check |
| `flux-system/chudmax-cluster-vars` | `WEBHOOK_PATH` (Receiver `chudmax-repo`'s `status.webhookPath`), `FLUX_RETRO_WEBHOOK_PATH` (Receiver `flux-retro-images`'s; optional, added with [flux-retro's webhook](#a-webhook-for-new-builds)) | Kustomization `infra-configs` `postBuild.substituteFrom` (the Secret and `WEBHOOK_PATH` are not optional) |
| `chudmax-releases/strata-page-keys` | `STRATA_API_KEY` (one key, or several separated by commas: one per person) | HelmRelease `strata-page`: what the page asks people for |
| `chudmax-releases/strata-page-engine` | `STRATA_ENGINE_API_KEY` | HelmRelease `strata-page`: the engine's key; when the engine's changes, this one follows |
| `chudmax-releases/strata-page-tools` | `mcp.json` | HelmRelease `strata-page`: the tool servers and their tokens |
| `chudmax-releases/mecris-house` | `NEON_DB_URL` (a PostgreSQL address), `DEFAULT_USER_ID` | Deployment `mecris-house`: the database it reads, and whose readings |
| `chudmax-releases/strata-engine-key` | `api-key` | Deployment `strata-engine`: the key clients must send; here it equals the host engine's ([First start](#first-start), step 5) |
| `chudmax-releases/strata-engine-mcp` | `mcp.json` | Deployment `strata-engine`: the tool servers of the engine's own chat page ([First start](#first-start), step 5) |

For the Strata chat page, created by hand **before** its HelmRelease is merged; without them the pod
does not start, and the `apps` layer waits for it. Nothing below prints a key:

1. The page's key: a new one, not the engine's. Read it back once, for the browser.

   ```bash
   openssl rand -hex 32 | tr -d '\n' | kubectl -n chudmax-releases create secret generic strata-page-keys \
     --from-file=STRATA_API_KEY=/dev/stdin
   ```

2. The engine's key: run this, then paste the key and press Enter. Nothing is shown.

   ```bash
   read -rs K && printf '%s' "$K" | kubectl -n chudmax-releases create secret generic strata-page-engine \
     --from-file=STRATA_ENGINE_API_KEY=/dev/stdin; unset K
   ```

3. The tool servers, with the ticket server's token from its own Secret.

   ```bash
   kubectl -n chudmax-releases get secret chudmax-mcp-auth -o json | jq '{mcpServers: {"chudmax-tickets": {
       url: "http://chudmax-mcp-chudmax-mcp.chudmax-releases.svc.cluster.local:8080/mcp",
       headers: {Authorization: ("Bearer " + (.data.token | @base64d | rtrimstr("\n")))}}}}' \
     | kubectl -n chudmax-releases create secret generic strata-page-tools --from-file=mcp.json=/dev/stdin
   ```

For Mecris's readings in the chat page, the first step **before** its manifests are merged; without
the Secret the pod does not start, and the `apps` layer waits for it. A login that can only read is
best. For one, run this in the database, with a password of your own:

```sql
CREATE ROLE mecris_house LOGIN PASSWORD '<password>';
GRANT USAGE ON SCHEMA public TO mecris_house;
GRANT SELECT ON usage_sessions, groq_odometer_readings, groq_monthly_summaries,
  claude_plan_usage_readings, scheduler_election TO mecris_house;
GRANT SELECT (pocket_id_sub, familiar_id) ON users TO mecris_house;
```

1. Before the merge: run this, then paste the database address, Enter, then the user, Enter.
   Nothing is shown.

   ```bash
   read -rs U; read -rs I; kubectl -n chudmax-releases create secret generic mecris-house \
     --from-file=NEON_DB_URL=<(printf '%s' "$U") --from-file=DEFAULT_USER_ID=<(printf '%s' "$I"); unset U I
   ```

2. After the merge, when the pod is ready: add it to the page's tool servers, and restart the page.

   ```bash
   kubectl -n chudmax-releases get secret strata-page-tools -o json \
     | jq '.data["mcp.json"] |= (@base64d | fromjson | .mcpServers["mecris-house"] =
         {url: "http://mecris-house.chudmax-releases.svc.cluster.local:8765/mcp"} | tojson | @base64)' \
     | kubectl replace -f - && kubectl -n chudmax-releases rollout restart deployment/strata-page
   ```

For Hermes's Webapp, created by hand **before** the HelmRelease turns it on: the pod reads both
Secrets at start, and the required keys are not optional, so a missing Secret keeps the new pod
from starting.

1. In Pocket ID, add a client for Hermes: public (no client secret), PKCE on, callback URL
   `https://hermes.urmanac.com/auth/callback` and nothing else, and allowed groups limited to a
   group holding only the people who may use Hermes. Hermes has no allowlist of its own: whoever
   Pocket ID signs in acts as Hermes's one owner, terminal included.
2. The sign-in Secret. The issuer must equal the `issuer` in
   `https://metnoom.urmanac.com/.well-known/openid-configuration` exactly (no trailing slash):

   ```bash
   kubectl -n chudmax-releases create secret generic hermes-oidc \
     --from-literal=HERMES_DASHBOARD_OIDC_ISSUER=https://metnoom.urmanac.com \
     --from-literal=HERMES_DASHBOARD_OIDC_CLIENT_ID=<the Pocket ID client's id>
   ```

3. The trusted-proxy Secret: the node's address on the pod network bridge (the first address of
   the node's pod CIDR). Traefik runs on the host network, and the node reaches a pod through the
   bridge, so that is the source address Hermes sees; the node's own address is not. Read from the
   cluster, never printed or kept in Git:

   ```bash
   cidr=$(kubectl get node chudmax -o jsonpath='{.spec.podCIDR}')
   bridge=$(python3 -c 'import ipaddress,sys; print(next(ipaddress.ip_network(sys.argv[1]).hosts()))' "$cidr")
   kubectl -n chudmax-releases create secret generic hermes-webapp-proxy \
     --from-literal=HERMES_WEBAPP_TRUSTED_PROXY_BRIDGE="$bridge"
   ```

4. Check, printing key names only:

   ```bash
   kubectl -n chudmax-releases get secret hermes-oidc hermes-webapp-proxy \
     -o go-template='{{range .items}}{{.metadata.name}}: {{range $k,$v := .data}}{{$k}} {{end}}{{"\n"}}{{end}}'
   ```

Env from a Secret is read at pod start: after changing either, restart the pod. To confirm the
bridge address is the one in use, look at the peers of the Webapp's open connections from inside
the pod (`/proc/net/tcp`, local port 9120), or on the node run `ip route get <the Hermes pod's
address>`, which names the bridge (`cni0`) and its address as the source.

For Flux's news of upstream Hermes releases, created by hand after the Hermes pod runs with
`platforms.webhook.enabled` (until then the Provider is not ready, and nothing else is affected). One
random token goes to both ends and is never printed: the Provider's Secret, and Hermes's
route, whose `gitlab` scheme compares the `X-Gitlab-Token` header with the route's secret:

```bash
T=$(openssl rand -hex 32)
kubectl -n flux-system create secret generic hermes-webhook-flux \
  --from-literal=headers="X-Gitlab-Token: $T"
printf '%s' "$T" | kubectl -n chudmax-releases exec -i deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'HOME=/opt/data/home hermes webhook subscribe flux-image-news \
    --signature gitlab --secret "$(cat)" --script upstream_event.py --deliver telegram \
    --description "Flux: a new upstream Hermes Agent release" --prompt "<the route prompt>"'
unset T
```

The route then shows in Hermes's own webhook list (`hermes webhook list`, and the Webapp).

The second route, `flux-version-news`, hears of every version flux-retro tracks (Alert
`tracked-versions`). Make it before that Alert is merged, with the token the first one has; until it
exists Hermes answers the Provider with an error and the event is lost. Its scripts,
`version_event.py` and `version_note.py`, are in `/opt/data/scripts` already when Hermes follows `main`
(below). This route sends nothing itself: the news waits for the
morning brief (with `--script version_event.py` each version is a message at once). Then:

```bash
kubectl -n flux-system get secret hermes-webhook-flux -o jsonpath='{.data.headers}' | base64 -d \
  | sed -n 's/^X-Gitlab-Token: *//p' | tr -d '\n' \
  | kubectl -n chudmax-releases exec -i deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'HOME=/opt/data/home hermes webhook subscribe flux-version-news \
    --signature gitlab --secret "$(cat)" --script version_note.py --deliver telegram \
    --description "Flux: a new version of something flux-retro tracks" --prompt "<the route prompt>"'
```

The routes' scripts and prompts are in [`tools/hermes`](../../../tools/hermes/README.md).

Hermes installs those scripts from `main` himself: the job `follow-main` runs `follow_main.py` every
morning before the brief and calls no model. Nobody copies a script after a merge. On a new volume, copy
that one script by hand, run it once, and make the job:

```bash
kubectl -n chudmax-releases exec -i deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'cat > /opt/data/scripts/follow_main.py' < tools/hermes/follow_main.py
kubectl -n chudmax-releases exec deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'HOME=/opt/data/home python3 /opt/data/scripts/follow_main.py'
kubectl -n chudmax-releases exec deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'HOME=/opt/data/home hermes cron create --name follow-main \
    --no-agent --script follow_main.py --deliver telegram --timezone America/New_York "45 7 * * *"'
```

What the job installs, what it leaves alone and what it says are in
[`tools/hermes`](../../../tools/hermes/README.md#the-job-follow_mainpy). A prompt is still saved by hand;
the morning brief names a prompt on `main` that is not the one saved in Hermes.

What Hermes writes himself goes to his own private repository, `urmanac/chudmax-brain`, with `brain.py`,
which the job above delivers ([`tools/hermes`](../../../tools/hermes/README.md#his-tool-for-it-brainpy)).
Three things are done once on a new volume, as the user `hermes`: a write key made in the pod
(`ssh-keygen` into `/opt/data/brain-write/`, GitHub's host keys beside it in `known_hosts`, the public half
added to the repository as its only deploy key, with write access); the checkout; and his skill, which
like a prompt is saved by hand and is his from then on:

```bash
kubectl -n chudmax-releases exec deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'HOME=/opt/data/home python3 /opt/data/scripts/brain.py setup'
kubectl -n chudmax-releases exec -i deploy/hermes -c hermes -- \
  /command/s6-setuidgid hermes sh -c 'mkdir -p /opt/data/skills/chudmax/chudmax-brain &&
    cat > /opt/data/skills/chudmax/chudmax-brain/SKILL.md' < tools/hermes/skills/chudmax-brain/SKILL.md
```

After a lost volume, the checkout made by `setup` holds his files under `volume/`. Nothing copies them
back by itself: which of them to put back is decided file by file.

For the flux-retro layer, created by hand before or after the merge (the layer waits):

| Namespace / Secret | Keys | Used by |
|---|---|---|
| `podinfo/chudmax-mcp-podinfo-auth` | `identity`, `identity.pub`, `known_hosts` | GitRepository `chudmax-mcp-podinfo`: flux-retro and the ImageUpdateAutomation it generates push the fixture's branch with it |
| `flux-retro/flux-retro-webhook-token` | `token` | Receiver `flux-retro-images`: the secret GitHub signs its webhook with (see [A webhook for new builds](#a-webhook-for-new-builds)) |

The engine address, the cluster's service CIDR and the webhook paths stay out of Git.

## How upgrades arrive

- **Flux Operator, Flux, and third-party charts: Renovate pull requests.** Renovate's
  `flux` manager reads the `OCIRepository` `ref.tag` values (flux-operator, chudmax-engine,
  chudmax-mcp, chudmax-web, hermes-agent, traefik, flagger, loadtester, flux-retro, and
  `spire-crds` and `spire`, grouped as `spire`) and image
  tags in HelmRelease values. A regex manager reads the `# renovate:` comment above
  `spec.distribution.version` in `flux-instance.yaml`. The operator chart and the Flux
  version are grouped as `flux`, so they move in one pull request; `clusters-validate`
  builds the FluxInstance against the manifests that operator version ships, and fails if
  it does not ship that Flux version. kube-prometheus-stack (`semver: 69.x` in
  `k8s/monitoring/controllers`) is a range, so Renovate leaves it alone.
- **Our own images: Flux image automation.** `ImageUpdateAutomation chudmax-image-updates`
  writes `k8s/image-automation/values/` and pushes `review/image-updates`; the
  `image-update-pr` workflow opens the review pull request. At cutover no release reads
  those values yet; wiring them into the chudmax-mcp and chudmax-web HelmReleases is a
  follow-up pull request. Renovate is configured to ignore `ghcr.io/urmanac/chudmax/*`.
- **The Hermes Agent image: mirror, then a review pull request.** The chart
  (`urmanac/hermes-agent`) is released only when its own logic changes, so the image moves
  separately. `mirror-sync` copies a new upstream 1.x release into
  `ghcr.io/urmanac/nousresearch/hermes-agent` (weekly, or on dispatch). `ImagePolicy
  hermes-agent-image` selects the newest 1.x there, and `ImageUpdateAutomation
  hermes-image-updates` writes it to the one marker, `image.tag` in
  `apps/hermes/helmrelease.yaml`, on the branch `review/hermes-image`; `image-update-pr`
  opens the pull request. That is the proposal, and there are two ways to accept it: merge it,
  or release the same version from Hermes's row in flux-retro, which commits the same line to
  `main` in the person's name; the workflow then closes the pull request. Either way a person
  decides and is there to watch the rollout. Hold other changes to Hermes until the release is
  Ready: Flux abandons a rollout when a newer revision arrives. Because the tag is set in the
  values, a chart release with another `appVersion` does not move the image.
- **The engine image: a review pull request.** It never updates itself. `ImagePolicy
  strata-engine-image` selects the newest image of the engine's train, and `ImageUpdateAutomation
  engine-image-updates` writes its tag and digest to the one marker, in
  `engine/strata-engine.yaml`, on the branch `review/engine-image`; `image-update-pr` opens the
  pull request. A person merges it, with the image pulled on the node first, and merging
  restarts the engine: see [A new image](#a-new-image).
- **News of a new upstream Hermes release: an ImagePolicy on Docker Hub, an Alert, and
  Hermes's webhook.** `ImageRepository hermes-upstream` reads the tag list of
  `docker.io/nousresearch/hermes-agent` (the one outside registry the cluster reads; nothing
  is pulled from it). `ImagePolicy hermes-upstream-stable` selects the newest `vX.Y.Z`, and
  when it changes, `Alert hermes-upstream-release` posts the event through `Provider
  hermes-webhook` to Hermes's webhook listener (`apps/hermes/webhook.yaml`: a Service on 8644
  and a NetworkPolicy admitting notification-controller alone). Hermes holds no Kubernetes
  credential: the news is delivered to it. `hermes-upstream-canary` selects the newest canary
  build and is read by nothing yet.
- **News of everything else: one Alert on the policies flux-retro makes.** `Alert
  tracked-versions` selects them by label in `flux-system` and `chudmax-releases` and posts to
  Hermes's second route, `flux-version-news`. A row in another namespace needs an entry there.
- **GitHub Actions pins** in `clusters-validate.yml` (full commit SHAs with a `# vX`
  comment): Renovate's `github-actions` manager, limited by a package rule to that one
  workflow. The tool versions in its `env:` block (kustomize, kubeconform, renovate) carry
  sha256 sums next to them and are bumped by hand.
- **What reaches `main` is the deploy**, and it gets there in three ways:

  | Way | Who decides, and when | For |
  |---|---|---|
  | A pull request | a person, each time, by merging | every change that is not a version, and versions somebody wants discussed or checked first |
  | A release in flux-retro | a person, each time, in the dashboard; one commit in their name | versions a person wants to attend |
  | Automated in flux-retro (`image-automation.fluxcd.io/automated: "true"`) | a person, once, by automating the row; afterwards nobody | our own charts, flux-retro, Flux and its operator |

  The Podinfo fixture deploys from its own branch: see
  [flux-retro and the Podinfo fixture](#flux-retro-and-the-podinfo-fixture).

### Renovate is configured, not yet running

`renovate.json` is in place and CI validates it as repository config, but no Renovate
instance runs on `urmanac/chudmax-mcp` yet: there are no Renovate branches or pull
requests. Turning it on is a human step, one of:

- install the Mend Renovate GitHub App for this repository (it reads `renovate.json`
  as is), or
- add a self-hosted Renovate workflow with a pinned Renovate version and a token scoped
  to this repository.

Until one of those runs, upgrades are by hand and "a Renovate pull request" above is the
target. What Renovate will see is checked locally with an extract-only dry run (no
lookups, no token, nothing pushed), run on a copy of the tree outside Git so that
uncommitted files count:

```sh
docker run --rm -v "$PWD:/usr/src/app" -w /usr/src/app -e LOG_LEVEL=debug \
  renovate/renovate:45.22.0 renovate --platform=local --dry-run=extract
```

The extract for this tree finds, with the `flux` manager: the `OCIRepository` tags of
flux-operator `0.64.1`, chudmax-engine `0.1.0`, chudmax-mcp `0.2.0`, chudmax-web
`0.1.0`, hermes-agent `0.2.0`, traefik `43.0.0`, flagger `1.45.0` and loadtester
`0.39.0`; the HelmRepository charts spire `0.30.3` and spire-crds `0.6.1` (OCIRepositories since); and the image
tags in HelmRelease values (hermes-agent `v1.0.0`, traefik `3.8.0`, flagger `1.45.0`,
loadtester `0.39.0`, chudmax web `0.1.0`, the last one disabled by a package rule). With
the regex manager: `fluxcd/flux2` `2.10.1` in `flux-instance.yaml`. kube-prometheus-stack
is skipped as an unversioned reference (its `OCIRepository` uses `semver: "69.x"`). The
flux-retro `OCIRepository` was added after this extract was run; it has the same shape as
the others and the extract has not been repeated. The pins have moved since it was run
(chudmax-engine is `0.1.1` now, for one): the files hold the current versions. Lookups
(which versions exist) need a GitHub token and have not been run locally; the first real
run is the proof.

### Why Renovate, not Dependabot

Dependabot has no Flux support. Its `helm` ecosystem reads only `Chart.yaml`
dependencies, so it cannot see a chart referenced by a Flux `OCIRepository` or
`HelmRepository`, or a `FluxInstance` version (the feature request is
dependabot-core#12482, open). Renovate's `flux` manager treats an `OCIRepository` that
selects the Helm chart layer (`layerSelector.mediaType:
application/vnd.cncf.helm.chart.content.v1.tar+gzip`) as a Helm chart dependency, which is
exactly how the Flux Operator chart is referenced here.

### The exact-pin trade-off

The Flux Operator docs favour ranges evaluated in the cluster (`version: "2.x"` on the
FluxInstance, `semver` on the operator's OCIRepository): patch and CVE releases roll out
without a commit. This tree pins exact versions instead (`2.10.1`, chart `0.64.1`):

- Git says exactly what runs; every upgrade is a reviewable diff and a revertable commit,
  and CI checks it before merge.
- The cost is one pull request per release, and patch fixes wait for a human merge.
- Renovate cannot bump a range reliably, so pinning is also what makes the PR flow work.

## cert-manager

cert-manager issues the Gateway's certificates from Let's Encrypt, starting with
`hermes.urmanac.com` for Hermes's Webapp. It is the upstream chart, mirrored like every other add-on
(`k8s/mirror/flux-mirror.yaml`), installed by helm-controller with its CRDs kept on
uninstall and Gateway API support on.

The ClusterIssuers `letsencrypt-staging` and `letsencrypt-production` solve **HTTP-01
through the Gateway**: for each challenge cert-manager makes a short-lived HTTPRoute on the
`web` listener (:80, forwarded from the internet) for that one name and the path
`/.well-known/acme-challenge/<token>`. Because `web` admits routes from `flux-system` alone,
every Certificate lives in `flux-system`, next to the Gateway that reads its Secret, and no
ReferenceGrant is needed. A name needs a public DNS record pointing at the WAN; inside, the
split-horizon Pi-hole answers with the Gateway's address. HTTP-01 rather than DNS-01 because
no DNS provider credentials are held anywhere.

`networkpolicy-acme-solver.yaml` lets the challenge reach the solver pods: Flux's own
policies in `flux-system` admit only pods of that namespace, and Traefik runs on the host
network.

flux-retro's certificate stays on certbot (`docs/flux-retro-certificate.md`). Its `acme`
route answers only for `flux-retro.urmanac.com`, so the two share `web` without colliding.

### Compared with the reference install

The layout follows a cert-manager install on another cluster: CRDs, then the controller,
then issuers and certificates as a separate layer, a staging and a production issuer, a
smoke-test Certificate, and one Certificate per namespace instead of copied Secrets. Where
this differs:

| Here | There | Why |
|---|---|---|
| HelmRelease of the upstream chart, CRDs from the chart | rendered manifest, CRDs as their own layer | every controller here is a HelmRelease; the version is one pin |
| HTTP-01 through the Gateway | DNS-01 on Route53 | no DNS API credentials here |
| issuers layer `wait: true` | `wait: false` | every layer here waits; nothing depends on this one, so a pending certificate stalls nothing |
| chart and images from the mirror | from the vendor | the mirror rule: add-ons are mirrored, the platform is not |
| no ACME `email` | an address | Let's Encrypt no longer sends expiry mail, and this repository is public |

### Bringing it up

1. Merge; the mirror sync (`mirror-sync`, on dispatch or weekly) copies the chart and the
   five images to `ghcr.io/urmanac`. New GHCR packages start private: make
   `charts/cert-manager` and the five `jetstack/cert-manager-*` packages public. Until then
   the `cert-manager` layer is not Ready, and nothing else is affected.
2. The public DNS record for `hermes.urmanac.com` (WAN address) and the Pi-hole's local
   record (the Gateway's address).
3. The smoke test: `kubectl -n flux-system get certificate hermes-staging-smoke-test`
   reaches `READY True`, from staging. `kubectl get challenges -A` shows any challenge still
   open and why.

## flux-retro and the Podinfo fixture

[flux-retro](https://github.com/kingdonb/flux-retro) is image automation with a dashboard:
annotate a Deployment, and it generates the `ImageRepository`, `ImagePolicy` and
`ImageUpdateAutomation`, puts the setter marker on the right line in Git, and shows what
runs and what is available. It is served through the Gateway on the HTTPS listener
`websecure`, at the name in `flux-retro/helmrelease.yaml`, and it has sign-in: Pocket ID, from
flux-retro 0.2.0. Kubernetes decides what each person may see and change, so a person sees
nothing until a RoleBinding names them or one of their groups. Plain HTTP does not serve it,
and port 443 is not forwarded from the internet: the name must resolve to the node on the
home network. `flux-retro/helmrelease.yaml` names the Secret and the ConfigMap that sign-in
needs, both made by hand. Earlier it ran in LAN mode, with no sign-in and one shared user;
`docs/flux-retro-certificate.md` says why that ended.

It changes Deployments that a Flux Kustomization applies from plain manifests and, from
0.1.0, image tags in the values of a HelmRelease that a Flux Kustomization applies. Either
way it commits to the branch that Kustomization reads. Every workload of ours comes from
`main`. Since 2026-12-13 `main` no longer requires pull requests (its ruleset still forbids
deleting it and force pushes), and from 0.1.0-rc.8 flux-retro holds a key for it, so a
change made in the dashboard to one of our workloads is a commit on `main` that Flux
deploys with no pull request. To try things without touching `main`, the layer brings a
fixture in the `podinfo` namespace: Podinfo twice, as a plain Deployment (`podinfo`) and as
a HelmRelease of the Podinfo chart (`podinfo-chart`).

### Which GitRepository

flux-retro has no setting that names a repository. It follows each workload to the Flux
Kustomization that applied it, and that Kustomization's `sourceRef` to a `GitRepository`.
It commits to **that** source's branch with **that** source's Secret, and so does the
`ImageUpdateAutomation` it generates. When that source has no Secret, it pushes with a
`GitRepository` beside it: same namespace, same repository, same branch, with a Secret.
With several sources for one repository on the cluster, the Kustomization decides:

| GitRepository | Branch | Credentials | For flux-retro |
|---|---|---|---|
| `flux-system/flux-system` | `main` | none (HTTPS) | Everything of ours is applied from it. It cannot push, so flux-retro pushes with `chudmax-mcp-push`. |
| `flux-system/chudmax-mcp-push` | `main` | write key | Not used by any Kustomization. Its own `ImageUpdateAutomation` pushes `review/image-updates` because it says so. flux-retro pushes the branch it checks out, `main`, with its key. |
| `flux-system/chudmax-mcp` | `main` | none (HTTPS) | The old hand-made source, used by nothing and due to be deleted after the soak. |
| `chudmax-releases/chudmax-source` | `main` | read key | Another repository; not a Kustomization source. |
| `podinfo/chudmax-mcp-podinfo` | `flux-retro/podinfo` | write key | The fixture's. `podinfo/podinfo` names it, so Podinfo is changed on its own branch. |

flux-retro may read every Secret in `podinfo` (`gitSecretNamespaces` in the HelmRelease)
and, in `flux-system`, the one Secret `chudmax-mcp-push-auth` (`gitSecrets`). The other
Secrets of `flux-system` stay unreadable to it.

### The branch

`flux-retro/podinfo` is cut from `main` and then belongs to the fixture: flux-retro and
image-automation-controller commit to `k8s/clusters/chudmax/flux-retro/podinfo/` on it
(annotations, markers, tags), and the cluster deploys that directory from it with no pull
request. That is deliberate. The Kustomization runs as the service account
`podinfo-deployer`, which may edit the `podinfo` namespace and nothing else, so a plain
manifest on the branch cannot reach outside it.
No workflow runs on that branch. It is never merged back; the copy of the directory on
`main` is the seed and what CI checks. A change to the seed reaches the cluster when
`main` is merged into the branch (a merge, not a force push: flux-retro's commits stay).

**The fence has a gap.** `edit` on this cluster includes Flux's own kinds. A HelmRelease,
Flux Kustomization or ResourceSet created in `podinfo` without `serviceAccountName` is
carried out by its controller with the controller's own account, which may do anything on
the cluster. The fixture's HelmRelease sets `serviceAccountName: podinfo-deployer`, but
nothing makes a later commit to the branch keep that line. Whoever can push to the branch
can therefore reach the whole cluster: the repository's writers, and the deploy key
flux-retro holds. Closing it needs either a default service account for the Flux
controllers (`cluster.multitenant` in the FluxInstance, which changes every release on the
cluster) or an admission policy on the `podinfo` namespace. Neither is in place, and
multi-tenancy will not be turned on for this cluster. So write access to the branch is
treated as access to the cluster: it stays with the repository's writers and that one key.

The same holds for `main`, more plainly: what is on `main` is the cluster. flux-retro reads
the key that pushes `main`. Reaching the dashboard is no longer enough, because it has
sign-in. Whoever can sign in, and whom Kubernetes lets change a workload, can commit to
`main` what the dashboard offers for it: annotations, setter markers, image tags and chart
versions. Such a commit is in the name of the person who signed in.

### Bringing it up

In this order. Until all of it is done the `flux-retro` layer is not Ready, and nothing
else is affected.

1. **Remove the hand-applied flux-retro 0.0.1**, if it is still on the cluster: its
   objects have the same names as the release's and Helm will not take them over.
   The namespace stays.

   ```sh
   kubectl -n flux-retro delete deployment,service,serviceaccount,secret flux-retro
   kubectl delete clusterrolebinding,clusterrole flux-retro
   kubectl -n flux-system delete rolebinding,role flux-retro-git-secrets
   ```

2. **Merge** the pull request that adds the layer. The Gateway admits the `flux-retro`
   namespace, the release installs, and the dashboard answers at its HTTPS name, with
   sign-in once the Secret that `helmrelease.yaml` names exists. Its setup
   guide still finds no workload it can change: Podinfo is not there yet.

3. **Cut the branch** from the merged `main`:

   ```sh
   git fetch origin && git push origin origin/main:refs/heads/flux-retro/podinfo
   ```

4. **Create the deploy key and its Secret.** A new key, write access, this repository
   only. The host keys are copied from the Secret image automation already uses.

   ```sh
   ssh-keygen -t ed25519 -N '' -C chudmax-mcp-podinfo -f ./chudmax-mcp-podinfo
   gh repo deploy-key add ./chudmax-mcp-podinfo.pub --repo urmanac/chudmax-mcp \
     --allow-write --title chudmax-mcp-podinfo
   kubectl -n flux-system get secret chudmax-mcp-push-auth \
     -o jsonpath='{.data.known_hosts}' | base64 -d > ./known_hosts
   kubectl -n podinfo create secret generic chudmax-mcp-podinfo-auth \
     --from-file=identity=./chudmax-mcp-podinfo \
     --from-file=identity.pub=./chudmax-mcp-podinfo.pub \
     --from-file=known_hosts=./known_hosts
   rm ./chudmax-mcp-podinfo ./chudmax-mcp-podinfo.pub ./known_hosts
   ```

5. Within a minute the source is Ready, Podinfo runs, and the layer is Ready:

   ```sh
   flux get sources git -n podinfo && flux get kustomizations -n podinfo
   kubectl -n podinfo get deployment podinfo podinfo-chart
   ```

### A webhook for new builds

flux-retro itself follows the newest build of its `main` branch (the annotations on its
HelmRelease). Its `ImageRepository` scans every 5 minutes, so a build waited up to that
long to be noticed: measured once, a merge was running 6 minutes 20 seconds later, 3 of
them spent waiting for the scan. Receiver `flux-retro/flux-retro-images` takes that wait
away: GitHub calls it when a package is published, and the scan runs at once. With it,
the next merge was running 2 minutes 25 seconds later, 5 seconds after its build ended.

This is for the one workload that is being developed here. Nothing else on the cluster
has it or needs it; everywhere else the interval is the mechanism, and here it is still
the fallback when a delivery is lost.

It extends the webhook route by one path, under the same rules as the first: an exact
match, substituted from `chudmax-cluster-vars`, never in Git. A Receiver for an image or
an OCI repository is the same idea as the one for the Git repository: the registry says
when there is something new.

By hand, in this order (**changes the cluster**; never print the token or the path):

```sh
# 1. The token GitHub signs with. Keep a copy only long enough to give it to GitHub.
token="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
kubectl -n flux-retro create secret generic flux-retro-webhook-token --from-literal=token="$token"

# 2. The path, which is sha256(token + name + namespace), into the route's variables.
path="/hook/$(printf '%s' "${token}flux-retro-imagesflux-retro" | sha256sum | cut -d' ' -f1)"
kubectl -n flux-system patch secret chudmax-cluster-vars --type merge \
  -p "{\"stringData\":{\"FLUX_RETRO_WEBHOOK_PATH\":\"$path\"}}"
```

While the key is missing the route holds a default path that no Receiver has, so
`infra-configs` still applies and the webhook simply has nowhere to arrive. While the
token Secret is missing the Receiver is not Ready, and the `flux-retro` layer says so;
nothing waits for that layer. Then, on GitHub, in the settings of the repository that
publishes the image: a webhook to `http://<the cluster's public name>` + the path,
content type `application/json`, the token as its secret, and the event **Packages**.
(**Registry packages** is the older name for the same thing; GitHub sends both for every
push, so asking for both only doubles the calls.) GitHub sends a `ping` at once; the
Receiver accepts it.

Check: `kubectl -n flux-retro get receiver flux-retro-images` is Ready, the path check
under [Step 4](#step-4-watch-the-layers-come-up-read-only) prints `match` twice, and the webhook's Recent Deliveries on
GitHub show `200`. To take it away, delete the webhook on GitHub; the Receiver is then
never called.

### A read-only second instance

`flux-retro-view/flux-retro-view` is the same image started with `--read-only`: no
controller, no writes, no Secrets, no Git credentials, and a ClusterRole that is get, list
and watch on the kinds the dashboard shows. It has no sign-in and no route. Its listener
is bound to loopback inside the pod, so it is reached by someone who can already read the
cluster:

```sh
kubectl -n flux-retro-view port-forward deploy/flux-retro-view 9080:9080   # then http://localhost:9080
```

It is there to look at the dashboard without the first instance's sign-in, and it is
built so that a compromise of it gives away nothing the cluster's readers do not have. It
does not show reasons, last commits, push checks or history; the first instance does.
Check what it may do, any time:

```sh
# Anything it may write. Expected: no output.
# (The awk keeps the verbs column only: a resource name such as
# imageupdateautomations has "update" in it.)
kubectl auth can-i --list --as=system:serviceaccount:flux-retro-view:flux-retro-view \
  | grep -v selfsubject | awk -F'[' 'NR>1{print $NF}' | grep -E 'create|update|patch|delete|\*'
kubectl auth can-i get secrets -A --as=system:serviceaccount:flux-retro-view:flux-retro-view   # no
```

### Taking it away

Delete the branch and the deploy key on GitHub, `kubectl delete namespace podinfo`, and
remove `podinfo-source.yaml`, `podinfo-kustomization.yaml`, `podinfo/` and the `podinfo`
Namespace from the layer. To remove flux-retro as well, remove the layer and its line in
`kustomization.yaml`, take `flux-retro` out of the Gateway, then `flux delete
kustomization flux-retro`, `flux -n flux-retro delete helmrelease flux-retro` and delete
the OCIRepository and the namespace.

## Known limitation: removals after adoption

The adopted releases were installed by the Helm CLI with server-side apply, so the field
manager `helm` (operation `Apply`) owns every field it applied. helm-controller applies as
`helm-controller` and forces conflicts: it takes over any field whose value it changes,
but it does not take `helm`'s ownership away from fields it merely leaves out. So after
adoption, **removing** something from Git (a value, an env entry, a label, an annotation,
a volume), or a newer chart dropping it, does not remove it from the cluster while `helm`
still owns it. Changing a value works; deleting one may not.

The live cluster already shows this on `deploy/hermes` and `pvc/hermes` (both `helm` and
`helm-controller` own fields). The releases adopted at cutover (`chudmax-engine`,
`chudmax-mcp`, `traefik`, `spire-crds`, `spire`, `flux-operator`) will end up the same way.

Until this is fixed:

- Treat any removal-type change to an adopted release as unverified: after it applies,
  check the live object (`kubectl get ... -o yaml`) and do not assume Git describes it.
- The fix is a separate, reviewed change, one of: (a) a `FluxInstance` patch that adds
  `--override-manager=helm` to helm-controller together with `driftDetection.mode:
  enabled` on the adopted HelmReleases, so drift correction takes sole ownership (check
  first that it does not fight Flagger on `chudmax-web`); or (b) a one-time runbook step
  that removes the `helm` entries from `metadata.managedFields` on the adopted objects.

## What this tree does not manage

- **k3s add-ons**, including the `kube-system/gateway-api-crd` HelmChart (the Gateway API
  CRDs), which k3s's own Helm controller owns.
- **Secrets** (see above).
- **The engine's host side**: the NVIDIA runtime on the host, the model files and the
  PersistentVolume `strata-engine-models` ([First start](#first-start)).
- **PVC data**: the Hermes volume `hermes` survives uninstalls (`helm.sh/resource-policy:
  keep`) but is not backed up by anything here.
- The old hand-made GitRepository `flux-system/chudmax-mcp`. It stays untouched through the
  cutover and is deleted by hand after the soak.
- For now, the GitRepository `chudmax-releases/chudmax-source`. `apps/repo-sync/` applies
  the ArtifactGenerator, the Receiver and the artifact NetworkPolicy from `k8s/repo-sync/`,
  but holds back `gitrepository.yaml` (the reason is in that kustomization's header); the
  live GitRepository keeps running as it is. `alerts.yaml` is excluded too: its Provider
  Secret does not exist on this cluster.

## Copies and historical kits

The placement kits under `k8s/placement/phase-*` are historical runbooks: they record how
each piece first went live, and `placement-validate` checks them as they are. The cluster
does **not** read them. Where this tree needs the same object (the phase-13 Gateway and
NetworkPolicy, the phase-15b Flagger, loadtester, chudmax-web and Canary manifests) it
holds its **own copy**, with a header naming the kit it came from. Change the copy here;
leave the kit alone.

By-path reuse is kept only for directories that are maintained product surfaces:
`k8s/monitoring/controllers` and `k8s/monitoring/configs` (as Kustomization paths), and
the files in `k8s/repo-sync/` and `k8s/image-automation/` (as kustomize file references).
Moving or renaming one of those files breaks this tree, and CI fails on it.

**`k8s/monitoring/kustomization-flux.yaml` must never be applied on this cluster.** It is
the standalone example for other clusters; it defines Kustomizations with the same names
(`monitoring-controllers`, `monitoring-configs`) against a different source, and the two
would fight.

---

# Cutover runbook

For the human running the migration from `flux install` plus hand-applied objects to this
root. Every command is read-only (`get`, `describe`, `logs`, `diff`, `trace`, `flux get`,
`flux export`) unless it is marked **changes the cluster**. Behaviour that has not been
rehearsed is described as *expected*.

## Before you start

- The pull request that adds this tree has merged to `main`, and on this cluster the
  cutover has already run (see the status above) — the steps below are the record of
  that run, kept runnable for a fresh cluster of the same shape. Nothing on a fresh
  cluster reads `k8s/clusters/chudmax` until step 3b turns on the sync, so the merge
  alone changes nothing there.
- A workstation with the cluster's kubeconfig and these CLIs (versions matter — the
  live run's findings are folded into the steps below):
  - `kubectl` matching the cluster's Kubernetes version;
  - `flux` **v2.10.1**, the pinned distribution version: on this release `flux export`
    has no `-A` flag and no `source all` group (step 0 works around both);
  - `flux-operator` CLI **v0.64.1**, the pinned operator release, so
    `flux-operator build instance` (step 1.1) renders exactly what runs;
  - **`helm` v4** (the live releases were installed by Helm 4 with
    server-side apply, and helm-controller adopts them the same way);
  - `yq` **v4** (the v4 syntax; v3 differs) and `jq`.
- A checkout of `urmanac/chudmax-mcp` at the merged `main`; run commands from its root.
- Snapshots go to `~/chudmax-cutover/`, outside every checkout, so nothing from the
  cluster is ever committed by accident.

## Step 0. Snapshot (read-only)

```sh
mkdir -p ~/chudmax-cutover && cd ~/chudmax-cutover
# `flux export` has no -A and no `source all`: go per namespace and per kind.
for ns in $(kubectl get ns -o jsonpath='{.items[*].metadata.name}'); do
  for k in git oci helm bucket chart; do flux export source $k --all -n $ns; done >> before-sources.yaml
  flux export helmrelease --all -n $ns >> before-hr.yaml
done
# the Receiver / ArtifactGenerator / image-automation CRs have no flux export form
kubectl -n chudmax-releases get receiver,artifactgenerator -o yaml > before-receiver-generator.yaml
kubectl -n flux-system get imagerepositories,imagepolicies,imageupdateautomations -o yaml > before-image-automation.yaml
kubectl -n flux-system get deploy -o yaml > before-flux-deploys.yaml
kubectl get secret -A -l owner=helm \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,STATUS:.metadata.labels.status \
  > before-releases.txt
kubectl get deploy -A -o json --show-managed-fields > before-deploys-managed.json
kubectl -n chudmax-releases get canary chudmax-web -o yaml > before-canary.yaml
kubectl get validatingwebhookconfiguration -o yaml > before-webhooks.yaml
kubectl get pods -A -o wide > before-pods.txt
cd -
```

Check: every file exists and is non-empty (`wc -l ~/chudmax-cutover/*`). A failed
command behind a `>` leaves an empty file and no other sign, so do look. Nothing on the
cluster changed.

## Step 0a. Create the three new Secrets (changes the cluster)

Write the engine values to a file outside the checkout, reading the address from the
live EndpointSlice — never hand-typed (a typo here would rewrite the EndpointSlice at
the adoption upgrade and cut Hermes and the web off from the engine; the variable is
used, never printed):

```sh
ENGINE_HOST=$(kubectl -n chudmax-releases get endpointslice chudmax-engine-chudmax-engine-endpoints \
  -o jsonpath='{.endpoints[0].addresses[0]}')
cat > ~/chudmax-cutover/engine-values.yaml <<EOF
endpoint:
  host: $ENGINE_HOST
EOF
```

Take the chudmax-mcp network values from the live release, so nothing is retyped
(read-only; the file stays outside the checkout):

```sh
helm get values chudmax-mcp -n chudmax-releases -o yaml \
  | yq '{"networkPolicy": {"egress": {"apiServer": {"cidrs": .networkPolicy.egress.apiServer.cidrs}}}}' \
  > ~/chudmax-cutover/mcp-values.yaml
yq '.networkPolicy.egress.apiServer.cidrs | length' ~/chudmax-cutover/mcp-values.yaml   # 1, not 0
```

Then (**changes the cluster**):

```sh
kubectl -n chudmax-releases create secret generic chudmax-engine-values \
  --from-file=values.yaml=$HOME/chudmax-cutover/engine-values.yaml
kubectl -n chudmax-releases create secret generic chudmax-mcp-values \
  --from-file=values.yaml=$HOME/chudmax-cutover/mcp-values.yaml
kubectl -n flux-system create secret generic chudmax-cluster-vars \
  --from-literal=WEBHOOK_PATH="$(kubectl -n chudmax-releases get receiver chudmax-repo -o jsonpath='{.status.webhookPath}')"
```

Check keys only, never values:

```sh
kubectl -n chudmax-releases get secret chudmax-engine-values -o json | jq '.data | keys'   # ["values.yaml"]
kubectl -n chudmax-releases get secret chudmax-mcp-values -o json | jq '.data | keys'      # ["values.yaml"]
kubectl -n flux-system get secret chudmax-cluster-vars -o json | jq '.data | keys'         # ["WEBHOOK_PATH"]; FLUX_RETRO_WEBHOOK_PATH comes later, with flux-retro's webhook
```

Then check the values against what runs, comparing without printing either side. The
engine host is read from the live EndpointSlice — one source of truth, nothing
hand-typed — and the compare below still receipts it; step 4 repeats it after the
adoption in case the address moved between step 0a and step 4:

```sh
[ "$(kubectl -n chudmax-releases get secret chudmax-engine-values -o jsonpath='{.data.values\.yaml}' | base64 -d | yq .endpoint.host)" = \
  "$(kubectl -n chudmax-releases get endpointslice chudmax-engine-chudmax-engine-endpoints -o jsonpath='{.endpoints[0].addresses[0]}')" ] \
  && echo match || echo MISMATCH
[ "$(kubectl -n chudmax-releases get secret chudmax-mcp-values -o jsonpath='{.data.values\.yaml}' | base64 -d | yq -o=json -I=0 .networkPolicy.egress.apiServer.cidrs)" = \
  "$(helm get values chudmax-mcp -n chudmax-releases -o json | jq -c .networkPolicy.egress.apiServer.cidrs)" ] \
  && echo match || echo MISMATCH
```

**Stop** on `MISMATCH`: delete and recreate the Secret, then check again.

Rollback: delete the three Secrets (**changes the cluster**). Nothing reads them yet.

## Step 0b. Remove the demo drift from `deploy/chudmax-web` (changes the cluster; one canary run)

The phase-15b rollback demo left hand edits on `deploy/chudmax-web`: an env var set by
`kubectl set env` and an args / volume / mount patch that points the server at the
ConfigMap `chudmax-web-mcp-config-broken`. Server-side apply does not remove fields owned
by another manager, so this drift would survive the adoption and the first real web
upgrade would canary a template that still mounts the broken config. Remove it first, with
one deliberate canary run.

1. Read the current state (read-only):

   ```sh
   kubectl -n chudmax-releases get deploy chudmax-web -o json --show-managed-fields \
     | jq -r '.metadata.managedFields[].manager'            # expect kubectl-set, kubectl-patch among them
   kubectl -n chudmax-releases get deploy chudmax-web -o json \
     | jq '.spec.template.spec | {env: [.containers[0].env[]?.name],
           volumes: [.volumes[]?.name], mounts: [.containers[0].volumeMounts[]?.name],
           args: .containers[0].args}'
   kubectl -n chudmax-releases get deploy chudmax-web-primary -o json \
     | jq '.spec.template.spec.containers[0].args'          # the known-good chart args
   ```

   Note the index of `CHUDMAX_ROLLOUT` in `env` (`E`), of the volume `mcp-config-broken`
   in `volumes` (`V`) and of its entry in `volumeMounts` (`M`).

   Also check the primary's MCP surface before spending the canary run (read-only): the
   hub registers its servers asynchronously, and an `initialize` timeout at boot drops
   an MCP server for the pod's whole life — the live cutover finding, tracked as #38,
   which stalled this cluster's own pre-rollout smoke check once already:

   ```sh
   curl -fsS --max-time 5 http://chudmax-web-primary.chudmax-releases:8080/v1/mcp/tools \
     | grep -c tickets__   # 7 — the seven tickets tools
   ```

   (Runs on the k3s host or in any pod with curl; ClusterIPs are reachable from the
   node.) If the count is not `7`, restart `deploy/chudmax-web-primary`, wait for
   Ready, and check again before continuing: the pre-rollout smoke compares the
   primary and canary tool surfaces byte-for-byte
   (`apps-canary/canary-chudmax-web.yaml`) and would fail on a pod that booted without
   the tickets server.

2. In **one** JSON patch, remove the env var, the volume and the mount, and replace the
   args with the primary's (**changes the cluster**). One call is one template change, so
   Flagger runs one canary against the final template, not one per edit. The `test`
   operations make the patch fail as a whole, changing nothing, if an index is wrong:

   ```sh
   ARGS=$(kubectl -n chudmax-releases get deploy chudmax-web-primary -o json | jq -c '.spec.template.spec.containers[0].args')
   kubectl -n chudmax-releases patch deploy chudmax-web --type=json -p "[
     {\"op\":\"test\",\"path\":\"/spec/template/spec/containers/0/env/E/name\",\"value\":\"CHUDMAX_ROLLOUT\"},
     {\"op\":\"test\",\"path\":\"/spec/template/spec/volumes/V/name\",\"value\":\"mcp-config-broken\"},
     {\"op\":\"test\",\"path\":\"/spec/template/spec/containers/0/volumeMounts/M/name\",\"value\":\"mcp-config-broken\"},
     {\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/0/env/E\"},
     {\"op\":\"remove\",\"path\":\"/spec/template/spec/volumes/V\"},
     {\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/0/volumeMounts/M\"},
     {\"op\":\"replace\",\"path\":\"/spec/template/spec/containers/0/args\",\"value\":$ARGS}
   ]"
   ```

3. Flagger sees a template change and runs one canary. Watch it (read-only):

   ```sh
   kubectl -n chudmax-releases get canary chudmax-web -w
   ```

   Flagger refreshes `.status.phase` on its reconcile interval: right after the patch
   the Canary can still display the previous run's `Failed` (the phase-15b demo) for up
   to 1 minute before it flips to `Initializing`/`Progressing` — check the phase's
   `lastTransitionTime` or wait for the phase to move before reading it as this run's
   result.

   It must reach `Succeeded`. If it ends `Failed`, **stop**: Flagger keeps serving the
   primary, which has the good config, and the cutover waits until the web release is
   healthy.

4. Check the content (read-only). Field managers are not the check: this patch is itself
   a `kubectl patch`, so `kubectl-patch` stays the owner of `args` until helm-controller
   force-applies them after adoption.

   ```sh
   [ "$(kubectl -n chudmax-releases get deploy chudmax-web -o json | jq -c '.spec.template.spec.containers[0].args')" = \
     "$(kubectl -n chudmax-releases get deploy chudmax-web-primary -o json | jq -c '.spec.template.spec.containers[0].args')" ] \
     && echo args-match
   kubectl -n chudmax-releases get deploy chudmax-web chudmax-web-primary -o json \
     | jq '[.items[].spec.template.spec | (.volumes[]?.name, .containers[0].volumeMounts[]?.name,
            .containers[0].env[]?.name)] | map(select(. == "mcp-config-broken" or . == "CHUDMAX_ROLLOUT")) | length'   # 0
   kubectl get deploy -A -o json | grep -c mcp-config-broken   # 0
   ```

   `CHUDMAX_ROLLOUT` was also on `chudmax-web-primary`; promoting the cleaned template
   removes it there.

5. Re-take the two snapshots that this step changed:

   ```sh
   kubectl -n chudmax-releases get canary chudmax-web -o yaml > ~/chudmax-cutover/before-canary.yaml
   kubectl get deploy -A -o json --show-managed-fields > ~/chudmax-cutover/before-deploys-managed.json
   ```

6. Record the outcome (cleaned, canary `Succeeded`, timestamp) in your cutover notes.

Leave the ConfigMap `chudmax-web-mcp-config-broken` in place for now; it is deleted by hand
after the soak, once nothing references it.

## Step 1. Preflight diffs (read-only)

`kubectl diff --server-side` and `flux diff` are dry runs: they ask the API server what
would change and change nothing.

1. The controllers, as the operator would apply them. `flux-operator` is the field manager
   the operator uses; the distribution artifact is the manifest set of operator 0.64.1:

   ```sh
   flux-operator build instance -f k8s/clusters/chudmax/flux-system/flux-instance.yaml \
     --distribution-artifact oci://ghcr.io/controlplaneio-fluxcd/flux-operator-manifests:v0.64.1 \
     | kubectl diff --server-side --force-conflicts --field-manager=flux-operator -f -
   ```

   `--force-conflicts` is needed: without it the diff stops at the CRDs with a conflict
   on `.spec.versions`, owned by the `flux` manager that `flux install` used.

   Expected: label and annotation additions, the `--events-addr` argument in its
   operator form (same address), the NetworkPolicies unchanged, the source-watcher SPIFFE
   env, volume, mount and argument present on both sides, and the new `flux-system`
   GitRepository and Kustomization. This is approximate: the operator also takes over
   fields owned by other managers, which `kubectl diff` does not simulate.

2. Each layer against the live objects:

   ```sh
   C=k8s/clusters/chudmax
   flux diff kustomization crds                   --path ./$C/crds                         --kustomization-file $C/crds.yaml --ignore-not-found
   flux diff kustomization infra-controllers      --path ./$C/infrastructure/controllers   --kustomization-file $C/infrastructure.yaml --ignore-not-found
   flux diff kustomization monitoring-controllers --path ./k8s/monitoring/controllers      --kustomization-file $C/infrastructure.yaml --ignore-not-found
   flux diff kustomization infra-configs          --path ./$C/infrastructure/configs       --kustomization-file $C/infrastructure.yaml --ignore-not-found
   flux diff kustomization monitoring-configs     --path ./k8s/monitoring/configs          --kustomization-file $C/infrastructure.yaml --ignore-not-found
   flux diff kustomization apps                   --path ./$C/apps                         --kustomization-file $C/apps.yaml --ignore-not-found
   flux diff kustomization apps-canary            --path ./$C/apps-canary                  --kustomization-file $C/apps.yaml --ignore-not-found
   ```

   `--ignore-not-found` is needed because the layer Kustomizations do not exist on the
   cluster yet. `infra-configs` reads `${WEBHOOK_PATH}` and `${FLUX_RETRO_WEBHOOK_PATH}` from the Secret created in step 0a.

   Expected: Flux ownership labels; the prune-disabled annotations; the hermes HelmRelease
   gains `values.config` and `postRenderers`; new objects (HelmReleases `chudmax-engine`,
   `chudmax-mcp`, `traefik`, `spire-crds`, `spire`; OCIRepositories `chudmax-engine`,
   `chudmax-mcp`, `traefik`; HelmRepository `spiffe`). The HelmRelease specs of
   `chudmax-web`, `flagger`, `loadtester` and `kube-prometheus-stack` are unchanged.

   **Stop** if any diff shows a changed spec on a Gateway, HTTPRoute, NetworkPolicy,
   ClusterSPIFFEID, Canary or MetricTemplate, or on the chudmax-mcp or chudmax-web
   release values.

   `flux diff` compares the HelmRelease objects, not what they render. For a release that
   has no HelmRelease yet it only says "created", so it cannot see a change to the
   workload. Item 3 covers that.

3. What each adopted plain-Helm release would render, against the live objects.
   helm-controller adopts a release with no Flux history by running an upgrade, so
   whatever these values render goes live at once. Render each chart at the pinned
   version with the values from Git (plus the values Secret where there is one) and diff
   it server-side as helm-controller would apply it. The rendered files and diffs stay in
   `~/chudmax-cutover/` and may contain the engine address; do not paste them anywhere.

   ```sh
   C=k8s/clusters/chudmax; out=~/chudmax-cutover
   # release namespace chart version HelmRelease-file values-Secret ("-" for none)
   while read -r rel ns chart ver hr vsec; do
     yq 'select(.kind == "HelmRelease") | .spec.values // {}' "$hr" > "$out/$rel-git-values.yaml"
     set -- -f "$out/$rel-git-values.yaml"
     if [ "$vsec" != - ]; then
       kubectl -n "$ns" get secret "$vsec" -o jsonpath='{.data.values\.yaml}' | base64 -d > "$out/$rel-secret-values.yaml"
       set -- -f "$out/$rel-secret-values.yaml" "$@"     # valuesFrom first, inline values win
     fi
     case "$chart" in
       oci://*) helm template "$rel" "$chart" --version "$ver" -n "$ns" --dry-run=server "$@" > "$out/$rel-rendered.yaml" ;;
       *)       helm template "$rel" "$chart" --repo https://spiffe.github.io/helm-charts-hardened/ --version "$ver" -n "$ns" --dry-run=server "$@" > "$out/$rel-rendered.yaml" ;;
     esac
     kubectl diff -n "$ns" --server-side --force-conflicts --field-manager=helm-controller -f "$out/$rel-rendered.yaml" > "$out/$rel-rendered.diff"
     echo "$rel: exit $? ($(wc -l < "$out/$rel-rendered.diff") diff lines)"
   done <<EOF
   chudmax-engine chudmax-releases oci://ghcr.io/urmanac/chudmax-engine 0.1.0 $C/apps/chudmax-engine/helmrelease.yaml chudmax-engine-values
   chudmax-mcp    chudmax-releases oci://ghcr.io/urmanac/chudmax-mcp    0.2.0 $C/apps/chudmax-mcp/helmrelease.yaml    chudmax-mcp-values
   traefik        flux-system      oci://ghcr.io/urmanac/charts/traefik 43.0.0 $C/infrastructure/controllers/traefik.yaml -
   spire-crds     spire-crds       spire-crds                           0.6.1 $C/crds/spire-crds.yaml                 -
   spire          spire-system     spire                                0.30.3 $C/infrastructure/controllers/spire.yaml -
   EOF
   ```

   `kubectl diff` exits 0 for no difference and 1 for a difference. Read every non-empty
   `*-rendered.diff`. Expected: Helm's own labels and annotations, and the `helm.sh/chart`
   label where the chart digest differs. `--dry-run=server` lets the charts' `lookup`
   calls read the cluster (the chudmax-mcp NetworkPolicy adds the API server's endpoint
   IPs that way; without it they show as removed). `-n "$ns"` is needed because the
   chudmax-engine and chudmax-mcp charts render no `metadata.namespace`; without it the
   diff compares against `default` and reports every object as new. Also expected: chart
   hooks show as new objects (test pods, the spire pre- and post-upgrade jobs), and the
   spire webhook's `failurePolicy` shows as `Fail` to `Ignore`, which the chart's own
   post-upgrade hook sets back. In the 2026-12-09 run chudmax-mcp showed no difference at
   all. This is still approximate, so investigate before dismissing anything else. **Stop** on any change
   to a pod template (image, args, env, volumes) or to an EndpointSlice address, Service,
   NetworkPolicy or CRD schema.

## Step 2. Install the Flux Operator once with Helm (changes the cluster)

Extract the values from the HelmRelease so the install and the later adoption agree, then
install (**changes the cluster**):

```sh
yq 'select(.kind == "HelmRelease") | .spec.values' \
  k8s/clusters/chudmax/flux-system/flux-operator.yaml > ~/chudmax-cutover/flux-operator-values.yaml
helm install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
  --version 0.64.1 --namespace flux-system -f ~/chudmax-cutover/flux-operator-values.yaml
```

Check (read-only):

```sh
kubectl -n flux-system rollout status deploy/flux-operator
kubectl get crd fluxinstances.fluxcd.controlplane.io
kubectl -n flux-system get pods      # Flux controller pod ages unchanged
```

Why Helm and not the running helm-controller: the HelmRelease in `flux-operator.yaml` sets
`serviceAccountName: flux-operator`, so helm-controller impersonates that ServiceAccount.
It does not exist until the chart is installed, so helm-controller cannot do the first
install. Helm installs it once; in step 4 helm-controller adopts the release by upgrade,
the same way it adopts the other hand-installed releases.

Rollback (**changes the cluster**): `helm uninstall flux-operator -n flux-system`. The
operator CRDs stay (`helm.sh/resource-policy: keep`); Flux is untouched.

## Step 3a. Hand the controllers to the operator, without sync (changes the cluster)

Apply the FluxInstance without `spec.sync` first, so the controller takeover can be checked
before anything starts reconciling this tree (**changes the cluster**):

```sh
yq 'del(.spec.sync)' k8s/clusters/chudmax/flux-system/flux-instance.yaml | kubectl apply -f -
kubectl -n flux-system wait fluxinstance/flux --for=condition=Ready --timeout=10m
```

Check (read-only):

```sh
# all seven Deployments rolled once and are Ready; images unchanged from before-flux-deploys.yaml
kubectl -n flux-system get deploy \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.template.spec.containers[0].image}{"\n"}{end}'
kubectl -n flux-system get pods
# source-watcher kept its SPIFFE wiring
kubectl -n flux-system get deploy source-watcher -o json | jq '.spec.template.spec |
  {env: [.containers[0].env[] | select(.name == "SPIFFE_ENDPOINT_SOCKET")],
   volumes: [.volumes[] | select(.csi.driver == "csi.spiffe.io") | .name],
   mounts: [.containers[0].volumeMounts[] | select(.name == "spiffe-workload-api")],
   args: [.containers[0].args[] | select(startswith("--authorized-artifact-client-spiffe-id="))]}'
# the fetcher re-synced over TLS after the source-watcher restart
kubectl -n chudmax-releases logs deploy/chudmax-mcp-chudmax-mcp -c fetcher --since=15m
# no sync objects yet; the old GitRepository and the hand-applied objects are untouched
kubectl -n flux-system get gitrepositories,kustomizations
kubectl -n flux-system get deploy source-controller \
  -o jsonpath='{.metadata.labels.app\.kubernetes\.io/managed-by}'   # flux-operator
```

Expected: the seven controllers roll once (the operator adds its labels and renders
`--events-addr` in its own form); the fetcher logs retries during the source-watcher
restart, then a successful sync. Only `chudmax-mcp` and `chudmax-mcp-push` GitRepositories
exist and there are no Kustomizations.

Rollback: see [Back to `flux install`](#back-to-flux-install-last-resort). Nothing else
depends on the operator yet.

## Step 3b. Turn on the sync (changes the cluster)

```sh
kubectl apply -f k8s/clusters/chudmax/flux-system/flux-instance.yaml
```

This adds `spec.sync`. `sync.name` defaults to `flux-system` and is immutable from here.

Check (read-only):

```sh
flux get sources git -n flux-system      # flux-system Ready, revision = main's HEAD
flux get kustomizations -n flux-system   # flux-system reconciling path k8s/clusters/chudmax
```

From now on the root Kustomization applies `flux-system/` too, so the FluxInstance and the
flux-operator HelmRelease are reconciled from Git.

## Step 4. Watch the layers come up (read-only)

```sh
flux get kustomizations -A --watch
```

Wait until `crds`, then `infra-controllers` and `monitoring-controllers`, then
`infra-configs` and `monitoring-configs`, then `apps`, then `apps-canary` are Ready.
Useful throughout:

```sh
flux get hr -A
kubectl get secret -A -l owner=helm \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,STATUS:.metadata.labels.status
```

Each adopted plain-Helm release gains one revision (a Helm upgrade with an unchanged
manifest). Check after each layer:

**root (`flux-system`)**: the root Kustomization applies `flux-system/`, so the operator's
own HelmRelease is adopted here, not in a layer.
- Release `flux-operator` `v2`, HelmRelease `flux-system/flux-operator` Ready.
- The flux-operator pod restarted **once** (expected: the chart's `helm.sh/chart` pod label
  gains a chart digest suffix under helm-controller):
  `kubectl -n flux-system get pods -l app.kubernetes.io/name=flux-operator`.

**crds**
- HelmRelease `flux-system/spire-crds` Ready; release `spire-crds` at `v2` in namespace
  `spire-crds`; `kubectl get crd | grep spire.spiffe.io` unchanged.

**infra-controllers**
- Releases: `traefik` `v5`, `spire` `v2`; `flagger` and `loadtester` revisions unchanged
  (`v1`).
- SPIRE's upgrade hooks ran for the first time on this cluster. The `pre-upgrade` and
  `post-upgrade` hook Jobs (`spire-server-pre-upgrade`, `spire-server-post-upgrade`)
  completed: `kubectl get jobs -A | grep spire-server-` shows them `Complete`, or they are
  gone because the chart's hook-delete policy removed them after success; either way
  release `spire` `v2` is `deployed`. Then:

  ```sh
  kubectl get validatingwebhookconfiguration spire-system-spire-controller-manager-webhook \
    -o jsonpath='{.webhooks[*].failurePolicy}'
  ```

  must print `Fail`. If it prints `Ignore`, [freeze](#freeze), then restore `Fail` by hand
  (**changes the cluster**) and find out why the `post-upgrade` Job failed.
- Traefik pod not restarted (`kubectl -n flux-system get pods -l app.kubernetes.io/name=traefik`).
  If it was, note the brief ingress blip.

**infra-configs**
- Gateway `chudmax-gateway` and both HTTPRoutes Accepted:
  `kubectl -n flux-system get gateway chudmax-gateway`,
  `kubectl get httproute -A`.
- The webhook route path equals the Receiver's path (compare without printing either):

  ```sh
  [ "$(kubectl -n flux-system get httproute flux-webhook-receiver -o jsonpath='{.spec.rules[0].matches[0].path.value}')" = \
    "$(kubectl -n chudmax-releases get receiver chudmax-repo -o jsonpath='{.status.webhookPath}')" ] && echo match
  [ "$(kubectl -n flux-system get httproute flux-webhook-receiver -o jsonpath='{.spec.rules[0].matches[1].path.value}')" = \
    "$(kubectl -n flux-retro get receiver flux-retro-images -o jsonpath='{.status.webhookPath}')" ] && echo match
  ```
- `ImageUpdateAutomation chudmax-image-updates` Ready, its last push commit unchanged:
  `flux get images update -n flux-system`.

**monitoring-controllers / monitoring-configs**
- `kube-prometheus-stack` revision unchanged (`v3`); node-exporter still off
  (`kubectl -n monitoring get ds` shows no node-exporter); the engine scrape target is up
  in Prometheus.

**apps**
- `chudmax-engine` `v2`, and its EndpointSlice still points at the engine (the same
  compare as step 0a, without printing either side):

  ```sh
  [ "$(kubectl -n chudmax-releases get secret chudmax-engine-values -o jsonpath='{.data.values\.yaml}' | base64 -d | yq .endpoint.host)" = \
    "$(kubectl -n chudmax-releases get endpointslice chudmax-engine-chudmax-engine-endpoints -o jsonpath='{.endpoints[0].addresses[0]}')" ] \
    && echo match || echo MISMATCH
  ```
- `chudmax-mcp` `v5`, and **tickets-mcp is still `0.1.1`** (no version change):

  ```sh
  kubectl -n chudmax-releases get deploy chudmax-mcp-chudmax-mcp \
    -o jsonpath='{range .spec.template.spec.containers[*]}{.name}{"\t"}{.image}{"\n"}{end}'
  ```
- `chudmax-web`: no new revision expected and no canary triggered. A `+1` revision with an
  unchanged pod template is **not** a stop condition.
- `hermes`: one new revision; the pod is **not** restarted (chart 0.1.0 does not read
  `config`); the PVC carries the keep policy:

  ```sh
  kubectl -n chudmax-releases get pvc hermes -o jsonpath='{.metadata.annotations.helm\.sh/resource-policy}'   # keep
  ```

**apps-canary**
- The Canary's status equals the snapshot from step 0b (`Succeeded`):
  `kubectl -n chudmax-releases get canary chudmax-web`, compared with
  `~/chudmax-cutover/before-canary.yaml`. Flagger's status may not count as "Ready" for
  `wait`, so check the phase directly; `apps-canary` has no dependants.

**End to end**
- `http://chudmax/mcp` answers (a 401 without the token is correct).
- The web route on `web.chudmax` answers.
- A Telegram message to Hermes gets a reply.
- A push to the data repository triggers the Receiver (`flux get sources git -n chudmax-releases`
  shows the new revision within seconds).

## Step 5. Soak

The soak began on 2026-12-09, when step 4 passed: all eight Kustomizations and all
eleven HelmReleases Ready, one new Helm revision on each adopted release, and no pod
restarted.

Seven days. Daily (read-only):

```sh
flux get all -A --status-selector ready=false
```

The soak ends after seven clean days, with at least one image-automation review pull
request and one Renovate pull request merged and applied. Then, as separate pull requests:
the follow-up that wires the image-automation values into the releases, then the prune
pull request (see [Prune policy](#prune-policy)). After the soak, by hand
(**changes the cluster**): delete the GitRepository `flux-system/chudmax-mcp`; delete the
ConfigMap `chudmax-releases/chudmax-web-mcp-config-broken` only once
`kubectl get deploy -A -o json | grep -c mcp-config-broken` prints `0`; optionally delete the
stale Traefik `v2` release Secret.

---

# Operating the root

## Freeze

Use any time after step 3b to stop all reconciliation. **Order matters.** The operator
re-applies the root Kustomization on every reconcile and takes field ownership from the
`flux` manager, so a bare `flux suspend` on the root is expected to be undone within about
an hour. Disable the operator first.

1. Stop the operator reconciling the FluxInstance (**changes the cluster**):

   ```sh
   kubectl -n flux-system annotate fluxinstance flux fluxcd.controlplane.io/reconcile=disabled --overwrite
   ```

2. Suspend the root, then every Kustomization (**changes the cluster**):

   ```sh
   flux suspend kustomization flux-system -n flux-system
   flux suspend kustomization --all -n flux-system
   ```

3. Verify both held (read-only):

   ```sh
   kubectl -n flux-system get fluxinstance flux -o jsonpath='{.metadata.annotations.fluxcd\.controlplane\.io/reconcile}'   # disabled
   flux get kustomizations -n flux-system      # every row SUSPENDED True
   ```

   If the root reconciled between 1 and 2, it may have removed the annotation (the
   annotation is not in Git); repeat 1 and verify again.

**Unfreeze** in reverse (**changes the cluster**): resume the layers, then the root, then
re-enable the operator.

```sh
for k in crds infra-controllers monitoring-controllers infra-configs monitoring-configs apps apps-canary; do
  flux resume kustomization "$k" -n flux-system
done
flux resume kustomization flux-system -n flux-system
kubectl -n flux-system annotate fluxinstance flux fluxcd.controlplane.io/reconcile-
```

While every layer has `prune: false`, reverting the merge commit on `main` deletes nothing
on the cluster.

## One bad HelmRelease

1. Suspend it (**changes the cluster**): `flux suspend hr <name> -n <namespace>`.
2. If the running release is broken, roll it back from the workstation while it is
   suspended (**changes the cluster**): find the previous revision in
   `kubectl get secret -n <storage namespace> -l owner=helm,name=<release>`, then
   `helm rollback <release> <revision> -n <storage namespace>`. The adopted plain-Helm
   releases keep their pre-adoption revisions in history.
3. Fix forward in Git (revert or correct the change), merge, and only then resume
   (**changes the cluster**): `flux resume hr <name> -n <namespace>`. Resuming before Git
   is fixed would upgrade the release back to the bad spec.

Storage namespaces: `flux-system` for flux-operator, traefik, flagger and loadtester;
`spire-crds` for spire-crds; `spire-system` for spire; `monitoring` for
kube-prometheus-stack; `chudmax-releases` for chudmax-engine, chudmax-mcp, chudmax-web
and hermes.

## Back to `flux install` (last resort)

Rehearse this on a kind cluster before relying on it.

**Never `kubectl delete fluxinstance flux` while reconcile is enabled**: deleting an
enabled FluxInstance uninstalls the Flux controllers.

1. [Freeze](#freeze), and confirm the annotation holds.
2. Confirm the operator logs no reconcile of `flux` after the annotation (read-only):
   `kubectl -n flux-system logs deploy/flux-operator --since=10m | grep -i fluxinstance`.
3. Suspend the operator's own HelmRelease so helm-controller does not reinstall it
   (**changes the cluster**): `flux suspend hr flux-operator -n flux-system`.
4. Follow the operator's documented uninstall-but-keep-Flux procedure
   (**changes the cluster**): with the annotation in place, delete the FluxInstance
   (`kubectl -n flux-system delete fluxinstance flux`), which is expected to leave the
   controllers running; then `helm uninstall flux-operator -n flux-system`.
5. Re-take the controllers with the Flux CLI (**changes the cluster**):

   ```sh
   flux install --version=v2.10.1 \
     --components-extra=source-watcher,image-reflector-controller,image-automation-controller
   ```

   then re-apply the source-watcher SPIFFE wiring by hand (the env var, the CSI volume and
   mount, and the `--authorized-artifact-client-spiffe-id` argument, as in the
   `spec.kustomize.patches` of `flux-system/flux-instance.yaml`).
6. The Kustomizations and the flux-operator HelmRelease stay suspended and every workload
   keeps running. What to do with them next (resume under a new source, or remove the CRs)
   is a separate, deliberate decision; do not delete anything in a hurry.
