# strata-page

The [Strata](https://github.com/kingdonb/Strata) web chat as a front-end without a GPU. It serves the page and
connects to tool servers (MCP); every question goes to an engine that runs elsewhere.

```
helm install strata-page oci://ghcr.io/urmanac/strata-page --version <version> \
  --set engine.url=http://my-engine:8080 \
  --set engine.apiKey.existingSecret=strata-page-keys \
  --set auth.pageKey.existingSecret=strata-page-keys
```

## Keys

There are two, and they should differ. `STRATA_API_KEY` is what the page asks people for; each browser keeps it once
typed. It may hold several keys separated by commas, one per person. `STRATA_ENGINE_API_KEY` is what the page sends to
the engine. The chart does not render without references to both. They are read when the pod starts, so restart it
after a change: `kubectl rollout restart deployment/strata-page`.

Everybody who gets in sees the same tools with the same rights, because the page's own server holds the tool
servers' tokens. Give it tools that only read.

## Sign-in modes

`auth.mode: key` is the only one today. A login proxy in front of the page (`oidc`) is planned.

## The NetworkPolicy

It is a second fence; the key is the first. On many clusters a NetworkPolicy does not hold back connections from the
node itself.
