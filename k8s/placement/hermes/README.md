# Hermes as a HelmRelease

Nobody runs `helm install` or `helm upgrade` for Hermes. helm-controller owns the release; a change
is a change to `helmrelease.yaml`, applied to the cluster.

    kubectl apply -f k8s/placement/hermes/

The first apply adopts the release phase 16 installed by hand (`hermes` in `chudmax-releases`): same
release name and storage namespace, so helm-controller upgrades it in place and the PVC (the agent's
whole home) is untouched. Check it with:

    kubectl -n chudmax-releases get helmrelease hermes

## Telegram

`TELEGRAM_BOT_TOKEN` is the whole token BotFather gives, `<bot id>:<secret>`. The part after the
colon alone is rejected ("The token ... was rejected by the server").

The bot token and the allowlist live in the Secret `hermes-telegram` (keys in the header of
`helmrelease.yaml`), never in git. With no `TELEGRAM_ALLOWED_USERS`, Hermes refuses everyone.

To allow yourself, add your numeric Telegram user id (not the bot's id) and restart the pod, since
env from a Secret is read at start:

    read -r ID
    kubectl -n chudmax-releases patch secret hermes-telegram --type merge \
      -p "{\"stringData\":{\"TELEGRAM_ALLOWED_USERS\":\"$ID\",\"TELEGRAM_HOME_CHANNEL\":\"$ID\"}}"
    kubectl -n chudmax-releases rollout restart deployment/hermes
