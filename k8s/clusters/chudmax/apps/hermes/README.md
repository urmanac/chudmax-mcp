# Hermes

Nobody runs `helm install` or `helm upgrade` for Hermes. helm-controller owns the release `hermes`
in `chudmax-releases`, and the `apps` layer applies `helmrelease.yaml` and `ocirepository.yaml`
from this directory. A change to Hermes is a change to these files, merged to `main`.

The HelmRelease adopts the release the phase-16 install made by hand: same release name and
storage namespace, so helm-controller upgrades it in place and leaves the PVC alone. The PVC is
Hermes' whole home. Check it with:

    kubectl -n chudmax-releases get helmrelease hermes

## Telegram

`TELEGRAM_BOT_TOKEN` is the whole token BotFather gives, `<bot id>:<secret>`. The server rejects
the part after the colon on its own ("The token ... was rejected by the server").

The bot token and the allowlist live in the Secret `hermes-telegram`, never in Git. Its keys are
listed in the header of `helmrelease.yaml`. With no `TELEGRAM_ALLOWED_USERS`, Hermes refuses
everyone. Telegram connects by polling, so it needs no inbound port or route.

To allow yourself, add your numeric Telegram user id (not the bot's id). Then restart the pod,
because env from a Secret is read only when the pod starts:

    read -r ID
    kubectl -n chudmax-releases patch secret hermes-telegram --type merge \
      -p "{\"stringData\":{\"TELEGRAM_ALLOWED_USERS\":\"$ID\",\"TELEGRAM_HOME_CHANNEL\":\"$ID\"}}"
    kubectl -n chudmax-releases rollout restart deployment/hermes

## Upgrading to Hermes v1.0.0

The release ran image `v0.23.5` and chart 0.1.0 through the Flux cutover, so that the cutover
adopted it with no version change. It then moved to `v0.23.6`, the last 0.23 release, still on
chart 0.1.0. That step already migrates the PVC one way (config schema 54 -> 56, state.db
33 -> 34), and it was taken without a backup, by decision: this Hermes's state is expendable.
The first v1.0.0 boot migrates again (config schema 56 -> 57, state.db 34 -> 35), so that bump
is its own change: chart 0.2.0 and image `v1.0.0` together. This cluster took it without a
backup and without a test instance, by the same decision. Anyone whose Hermes holds state they
want should do the "Before" list.

Before:

- The mirror carries v1.0.0. `k8s/mirror/flux-mirror.yaml` must admit 1.x, and
  `ghcr.io/urmanac/nousresearch/hermes-agent:v1.0.0` must resolve.
- hermes-agent chart 0.2.0 is published.
- Take a backup and copy it off the pod. The `hermes` command drops to the hermes user on its own.
  The zip holds the engine key and `.env`, so it is owner-only from the moment it is written:

      kubectl -n chudmax-releases exec deploy/hermes -- hermes backup -o /tmp/hermes-pre-v1.zip
      (umask 077; kubectl -n chudmax-releases exec deploy/hermes -- cat /tmp/hermes-pre-v1.zip \
        > ./hermes-pre-v1.zip)
      kubectl -n chudmax-releases exec deploy/hermes -- rm /tmp/hermes-pre-v1.zip

The change is one pull request: `ocirepository.yaml` to `0.2.0`, the image tag in
`helmrelease.yaml` to `v1.0.0`, and the `postRenderers` block removed (chart 0.2.0 puts
`helm.sh/resource-policy: keep` on the PVC itself).

On the first boot the pod log should show:

    [config-migrate] Migrating config schema 56 -> 57; backups: ...

After:

- `ENGINE_MODEL=<config.model.default in helmrelease.yaml> k8s/placement/phase-16/verify.sh` on
  the k3s host passes. Chart 0.2.0 turns on the `config:` overlay, so Hermes now reports that model,
  and verify.sh's default `ENGINE_MODEL` no longer matches it.
- `kubectl -n chudmax-releases exec deploy/hermes -- hermes mcp test chudmax-tickets` exits 0.
- The pod log shows `Connected to Telegram (polling mode)`.

Rollback is restoring the backup, not reverting the tag. v0.23.5 on a migrated home is untested.
Restore with the gateway stopped: `hermes import` will not restore `state.db` while a gateway owns
the home, so an import inside the running pod reports "Import incomplete" and leaves the migrated
database in place. Stop Flux from undoing the scale-down, then import from a one-off v0.23.5 pod
that mounts the PVC:

    flux suspend hr hermes -n chudmax-releases
    kubectl -n chudmax-releases scale deploy/hermes --replicas=0
    kubectl -n chudmax-releases apply -f - <<'YAML'
    apiVersion: v1
    kind: Pod
    metadata:
      name: hermes-restore
    spec:
      restartPolicy: Never
      containers:
        - name: restore
          image: ghcr.io/urmanac/nousresearch/hermes-agent:v0.23.5
          command: [sleep, infinity]
          volumeMounts:
            - name: data
              mountPath: /opt/data
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: hermes
    YAML
    kubectl -n chudmax-releases wait pod/hermes-restore --for=condition=Ready --timeout=300s
    kubectl -n chudmax-releases exec -i hermes-restore -- sh -c \
      'umask 077; cat > /tmp/hermes-pre-v1.zip; chown hermes:hermes /tmp/hermes-pre-v1.zip' \
      < ./hermes-pre-v1.zip
    kubectl -n chudmax-releases exec hermes-restore -- hermes import --force /tmp/hermes-pre-v1.zip
    kubectl -n chudmax-releases delete pod hermes-restore

The import must not report "Import incomplete". Then revert the pull request, and once the revert
is on `main`:

    flux resume hr hermes -n chudmax-releases
    kubectl -n chudmax-releases scale deploy/hermes --replicas=1
