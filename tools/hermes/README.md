# What Hermes runs for us

The scripts and prompts we wrote for the Hermes on this cluster, published so that others can copy them.

| Job or route | When | Script | Prompt |
|---|---|---|---|
| `daily-brief` (schedule) | 08:00 New York | `daily_brief.py` | `prompts/daily-brief.txt` |
| `flux-image-news` (webhook) | Flux sees a new upstream Hermes release | `upstream_event.py` | `prompts/flux-image-news.txt` |
| `flux-version-news` (webhook) | Flux sees a new version of anything flux-retro tracks | `version_note.py` | none used: it only takes notes for `daily-brief` |

Nothing deploys these. Hermes is configured in its own interface, and what is saved there is what counts;
this directory is a copy to read, review and restore from. When one changes, change both. The tests run on
this copy only, so `daily_brief.py` compares the scripts beside it with the ones here on `main` and names
those that differ or are absent in the brief. It does not compare the prompts.

Scripts are in `/opt/data/scripts/` on the volume. A script gathers facts and prints them; the prompt tells
the model to write them up and add nothing. A script that prints nothing wakes no model. The commands that
make the routes are in [the cluster's README](../../k8s/clusters/chudmax/README.md). Their secrets, the read
key and the Actions token are on the volume and never here.

A row can have two policies: its own, for the range it follows, and `<name>.newest`, for the newest version of
all. When both choose the same version, `version_event.py` lets the row's own policy tell it: news from
`.newest` waits five seconds, and is dropped if the version was told meanwhile.

There are two scripts for `flux-version-news`. `version_note.py` says nothing when a version arrives and
keeps it for the morning brief, which then comes even on a day when nothing else happened. `version_event.py`
sends a message at once, with `prompts/flux-version-news.txt`. Copy both: the first uses the second.

`daily_brief.py` also reads our ticket repository, which is private: set `BRIEF_REMOTE` to your own.

## Tests

`python3 -m unittest discover -s tools/hermes`, also run by the `hermes-scripts-test` workflow on every pull
request and on `main`. There are two kinds for the upgrade check, and they are not the same thing:

| File | Kind | What it is for |
|---|---|---|
| `test_incident_2026_12_30.py` | point in time | Replays upstream's advisory list of one day (`fixtures/`), the day a range in date-style versions stopped the check. It shows that failure is repaired. It says nothing about the next shape upstream publishes. |
| `test_upgrade_contract.py` | recurrence | Four promises, tried against answers of every wrong shape, by hand and at random: any text gets one of three answers and never an error; what could not be read is never "not covered"; each part fails by itself; what runs is what was tested. These keep the kind of failure away. |
| `test_upgrade_check.py` | ordinary day | What the brief says when every source answers as expected, with the HelmRelease as it is in this repo. |

A test of known answers cannot catch a failure that new data causes, and the failure of 2026-12-30 was one. So a
new source in `daily_brief.py` goes into `test_world.SOURCES`, where the recurrence tests feed it every wrong answer;
a test fails until it is there.
