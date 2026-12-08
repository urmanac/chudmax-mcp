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
