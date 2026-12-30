# What Hermes runs for us

The scripts and prompts we wrote for the Hermes on this cluster, published so that others can copy them.

| Job or route | When | Script | Prompt |
|---|---|---|---|
| `daily-brief` (schedule) | 08:00 New York | `daily_brief.py` | `prompts/daily-brief.txt` |
| `flux-image-news` (webhook) | Flux sees a new upstream Hermes release | `upstream_event.py` | `prompts/flux-image-news.txt` |
| `flux-version-news` (webhook) | Flux sees a new version of anything flux-retro tracks | `version_note.py` | none used: it only takes notes for `daily-brief` |

What is saved in Hermes is what counts: a script or a prompt that has not reached his volume does not run,
whatever this directory says. How it gets there, and what that means for a change here, is in
[Two kinds of files on Hermes's volume](#two-kinds-of-files-on-hermess-volume) below.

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

## Two kinds of files on Hermes's volume

Hermes's volume is a state store, and Hermes owns it; Git does not. Two kinds of files are on it. Each has
one source of truth, and Git has a different part for each:

| | Who writes it | Source of truth | Git's part |
|---|---|---|---|
| The scripts and prompts in this directory | we do, by pull request | `main` of this repository, `tools/hermes` | the source: Hermes installs from it |
| What Hermes writes himself | Hermes | his volume | the record: he commits it to a repository of his own |

Decided on 2026-12-30. What exists of it is under [Where this stands](#where-this-stands).

### The scripts and prompts: `main` is the source

Hermes fetches `tools/hermes` from `main` of this repository himself, on his own schedule: a scheduled job
that runs a script and calls no model, before the morning brief. This repository is public, so he needs
no key for it. No tag and no release are involved.

What follows from that:

- **A merge to `main` that touches this directory is a deploy to Hermes.** Nobody copies anything afterwards.
  It is the rule the cluster tree has ([docs/RELEASING.md](../../docs/RELEASING.md), "The Deployment Side"),
  with one difference: it arrives when Hermes next fetches, not when Flux syncs.
- **Whoever can write `main` can change what runs on Hermes's volume**, next to his keys and tokens. `main`
  does not require pull requests, and flux-retro holds a key for it
  ([the cluster's README](../../k8s/clusters/chudmax/README.md)). So flux-retro is in a position to
  change what Hermes runs, which nobody set out to give it. This is known, and accepted for now
  (2026-12-30). Review a change here as a change to something that runs.
- **Everything here is public.** No address, name or key that is private goes into a script or a prompt;
  those stay on the volume.
- **The tests here are the only gate.** The `hermes-scripts-test` workflow runs them on every pull request
  and on `main`. A script that is wrong on `main` is wrong in the next morning's brief.
- **A script Hermes changed in place is not overwritten.** The job leaves it and the brief names it. For
  his change to reach `main` it has to come by pull request, which he cannot open: he has no write
  access here. His own repository is where he shows it.
- **Following `main` is an agreement, not a lock.** Hermes can keep his own version of a script, or stop
  the job and take nothing more from here. That is intended: it is his volume. The brief then says that
  the volume is not in step, and that is all it does.
- **The brief says whether the volume is in step.** `daily_brief.py` compares the scripts beside it with
  the ones on `main` and names those that differ or are absent.
- **These files need no backup.** `main` is it.

### What Hermes writes: a repository of his own

Hermes also writes files of his own on the volume, and nobody else edits them. They get an outlet:
`urmanac/chudmax-brain`, a private repository whose default branch is `brain`, written by Hermes alone.

- **The volume stays the source; the repository is his record.** After he changes one of his files he
  looks at the difference, commits it with an explanation and with the model and the harness named, and
  pushes. If the branch moved under him, he rebases and reads what changed before he accepts the result,
  whether Git reported a conflict or not.
- **What goes in is listed by name.** Keys, tokens, the secrets of his webhook routes and his conversations
  never do. The repository is private all the same, as a second fence.
- **GitHub Actions is turned off there.** In a private repository the minutes are paid for.
- **This repository says that the pattern exists, and never what is in his files.**
- **What is in neither repository is on the volume only**, and goes with it.

### Where this stands

| Part | State on 2026-12-30 |
|---|---|
| The brief names scripts that are not `main`'s copies | live |
| `hermes-scripts-test` runs the tests | live |
| The job that fetches `main` | not built: until it is, a script is copied to `/opt/data/scripts/` by hand after the merge, and a prompt is saved in Hermes's own interface |
| The brief compares prompts and the routes' scripts | not built |
| `urmanac/chudmax-brain` | exists, empty; Hermes has no key for it yet |
| Hermes commits and pushes his own changes | not started |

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
