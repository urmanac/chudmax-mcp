# What Hermes runs for us

The scripts and prompts we wrote for the Hermes on this cluster, published so that others can copy them.

| Job or route | When | Script | Prompt |
|---|---|---|---|
| `daily-brief` (schedule) | 08:00 New York | `daily_brief.py` | `prompts/daily-brief.txt` |
| `flux-image-news` (webhook) | Flux sees a new upstream Hermes release | `upstream_event.py` | `prompts/flux-image-news.txt` |
| `flux-version-news` (webhook) | Flux sees a new version of anything flux-retro tracks | `version_event.py` | `prompts/flux-version-news.txt` |

Nothing deploys these. Hermes is configured in its own interface, and what is saved there is what counts;
this directory is a copy to read, review and restore from. When one changes, change both.

Scripts are in `/opt/data/scripts/` on the volume. A script gathers facts and prints them; the prompt tells
the model to write them up and add nothing. A script that prints nothing wakes no model. The commands that
make the routes are in [the cluster's README](../../k8s/clusters/chudmax/README.md). Their secrets, the read
key and the Actions token are on the volume and never here.

A row can have two policies: its own, for the range it follows, and `<name>.newest`, for the newest version of
all. When both choose the same version, `version_event.py` lets the row's own policy tell it: news from
`.newest` waits five seconds, and is dropped if the version was told meanwhile.

`daily_brief.py` also reads our ticket repository, which is private: set `BRIEF_REMOTE` to your own.

Tests: `python3 -m unittest discover -s tools/hermes`
