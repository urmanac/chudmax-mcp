# What Hermes runs for us

The scripts and prompts we wrote for the Hermes on this cluster, published so that others can copy them.

| Job or route | When | Script | Prompt |
|---|---|---|---|
| `daily-brief` (schedule) | 08:00 New York | `daily_brief.py` | `prompts/daily-brief.txt` |
| `flux-image-news` (webhook) | Flux sees a new upstream Hermes release | `upstream_event.py` | `prompts/flux-image-news.txt` |
| `flux-version-news` (webhook) | Flux sees a new version of anything flux-retro tracks | `version_note.py` | none used: it only takes notes for `daily-brief` |
| `follow-main` (schedule) | 07:45 New York | `follow_main.py` | none: no model is called, and what the script prints is the message |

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

Hermes fetches `tools/hermes` from `main` of this repository himself, on his own schedule: the job
`follow-main` runs `follow_main.py` and calls no model, a quarter of an hour before the morning brief. This
repository is public, so he needs no key for it. No tag and no release are involved.
[How the job decides](#the-job-follow_mainpy) is below.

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
- **The tests here are the only gate, and the job is what makes them one.** The `hermes-scripts-test`
  workflow runs them on every pull request and on every commit of `main`. `main` does not require pull
  requests, so a commit can be on `main` before its tests ran, or with tests that failed. The job installs
  from a commit only when that workflow passed on it. A script that is wrong and passes the tests is
  wrong in the next morning's brief.
- **A script Hermes changed in place is not overwritten.** The job leaves it and names it once, and so does
  the brief. For his change to reach `main` it has to come by pull request, which he cannot open: he has
  no write access here. His own repository is where he shows it.
- **Following `main` is an agreement, not a lock.** Hermes can keep his own version of a script, or stop
  the job (`hermes cron pause follow-main`) and take nothing more from here. That is intended: it is his
  volume. The brief then says that the volume is not in step, and that is all it does.
- **Prompts are not delivered.** A prompt is part of a job or a route, which Hermes keeps in his own
  files together with the routes' secrets. The job installs scripts only. A prompt changed here is still
  saved in Hermes's own interface by hand. The brief says when that was not done: it compares each
  `prompts/NAME.txt` on `main` with the prompt saved in his job or route called `NAME`, and names the ones
  that differ or have no job or route. It reads names and prompts from his files and nothing else.
- **The brief says whether the volume is in step.** `daily_brief.py` compares the scripts beside it with
  the ones on `main` and names those that differ or are absent, and does the same for the prompts.
- **These files need no backup.** `main` is it.

### The job: `follow_main.py`

Each run fetches the newest commit of `main` with git, reads this directory's scripts from that one commit
(`*.py` whose name does not start with `test_`), and compares each with the copy on the volume. It keeps a
record of what it installed (`/opt/data/repo-read/follow-state.json`). That record is how it tells a copy
of ours from a copy somebody changed:

| The copy on the volume | What the job does |
|---|---|
| is `main`'s | nothing |
| is the one the job installed, and `main` has a newer one | installs `main`'s, if the tests passed on that commit |
| is absent, and the job never installed it | installs it, if the tests passed on that commit |
| is neither `main`'s nor one the job installed | leaves it alone, and names it once |
| was installed by the job and has been removed | does not put it back, and names it once |
| is of a script that `main` no longer has | leaves it where it is, and names it once |

- **"The tests passed"** means: GitHub lists a run of `hermes-scripts-test` for that very commit, pushed to
  `main`, and every such run finished with success. Failed, cancelled, still running after three minutes,
  no run, or no answer from GitHub all mean "not installed today". The copies on the volume stay, and the
  next run asks again.
- **All scripts of one run come from one commit**, and all of them wait together when the tests did not pass.
- **It says each thing once**, and nothing on a day when nothing changed. A message goes out when it
  installed something, left a file alone, held a commit back, or could not fetch `main`. Hermes sends what
  the script prints as it is. If the script fails with an error it did not expect, Hermes reports that himself.
- **To take `main`'s copy over a changed or removed one**, by decision: `python3 follow_main.py --take NAME.py`
  in `/opt/data/scripts`, as the user `hermes`. The tests still have to have passed.
- **It deletes nothing**, installs no tests and no prompts, and follows itself: a new `follow_main.py` on
  `main` replaces the one that fetched it.
- **Without its record** every copy that differs from `main`'s counts as changed here and is left alone. That
  is the safe side. The one thing it cannot tell then is a script that was removed from one that is new:
  it installs it.
- **The brief is the check on the job.** If the job stops or is paused, the volume falls behind `main`, and
  `daily_brief.py` names the scripts that differ, by its own road (GitHub's listing, no git).

To start on a volume, copy `follow_main.py` into `/opt/data/scripts`, run it once, and make the job (the
command is in [the cluster's README](../../k8s/clusters/chudmax/README.md)). On an empty volume that one
run installs every script. On a volume with older copies it leaves each one alone and names it; take them
with `--take`. That first copy is the only one made by hand.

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

### His tool for it: `brain.py`

`brain.py` is one of the scripts here, so the job above delivers it and the tests here are its gate. What
it works on is his, and is in no public place: the list of what is allowed in is a file in his own
repository.

| Command | What it does |
|---|---|
| `python3 brain.py setup` | makes the checkout `/opt/data/repos/chudmax-brain`, once, with his write key |
| `python3 brain.py status` | what differs from the last commit, what is not pushed, what was left out |
| `python3 brain.py diff` | the same, line by line |
| `python3 brain.py commit --model NAME -m "Subject" -m "Why."` | commits everything that differs |
| `python3 brain.py push` | sends the commits |

- **It works on copies.** The files the list allows are copied into the checkout, under `volume/`, and
  committed there. Git never writes one of his files, and the script changes nothing on the volume outside
  the checkout. A rebase cannot rewrite a file he is using. Putting a file back from the repository is a
  copy made on purpose, by him.
- **The list is `allowed.txt`, at the top of the checkout.** One file or folder of the volume on a line; a
  line that starts with `!` takes names out again (`!*.lock`). Nothing goes in that no line names, and no
  line can name the whole volume. The list is his to edit, and it is committed like anything else.
- **Some places are never copied, whatever the list says:** where the keys, the tokens and the routes'
  secrets are kept, the conversation history, the databases, other checkouts. Only text of at most 1 MB
  is copied, and no link is followed. What is left out is named in `status`.
- **A file that holds a secret stops the commit**, and nothing is committed until the secret is out of
  the file or the file is out of the list. A secret is a known shape of key or token, or one of the
  volume's own secrets: the script reads them from where they are kept, compares, and never prints one.
  There is no way to tell it to commit anyway.
- **That check is a net and not a proof.** A secret of a shape it does not know, kept in none of the places
  it reads, passes. The list is the first protection, and the human reads the first import.
- **A push checks again everything it would send**, also what was committed with plain git, and also a
  file that a later commit removed. It never forces. If the repository has commits the checkout does not
  have, it stops and says to rebase and to read what changed underneath.
- **The first push of files needs `--first-import`**, which is the human's word after reading them.
- **A commit needs an explanation:** a subject line, an empty line, and why. The script adds two lines that
  say who wrote it, `Model:` (from `--model`) and `Harness:` (from `hermes --version`).
- **The brief is the check on it.** `daily_brief.py` asks `brain.py` each morning and names files that are
  not committed, commits that are not pushed, and a file that was refused. It says so when that list
  changes, and nothing when all of it is there. The brief commits nothing.
- **How Hermes is told to use it** is a skill, [`skills/chudmax-brain/SKILL.md`](skills/chudmax-brain/SKILL.md).
  Like a prompt, a skill is not delivered: it is saved in his skills folder once, by hand, and is his from
  then on. He can change it, and it is one of the files he commits.

### Where this stands

| Part | State on 2026-12-30 |
|---|---|
| The brief names scripts that are not `main`'s copies | live |
| `hermes-scripts-test` runs the tests | live |
| The job that fetches `main` (`follow_main.py`, job `follow-main`) | live for scripts |
| Prompts | not delivered: saved in Hermes's own interface by hand after a merge that changes one |
| The brief names prompts that are not `main`'s | live |
| Which script a route runs | not compared: `version_note.py` or `version_event.py` is Hermes's choice to make |
| `urmanac/chudmax-brain` | exists; Hermes has a write key for it, made in his pod |
| `brain.py`, and the brief's check of his own files | built and tested here |
| The skill, the list and the first import | the skill is written; the list is proposed to him; the first import waits for the human to read it |
| Putting the volume back from the repository | not built: a copy by hand, file by file |

## Tests

`python3 -m unittest discover -s tools/hermes`, also run by the `hermes-scripts-test` workflow on every pull
request and on every commit of `main`. The tests are of three kinds, and they are not the same thing:

| Kind | Files | What it is for |
|---|---|---|
| point in time | `test_incident_2026_12_30.py` | Replays upstream's advisory list of one day (`fixtures/`), the day a range in date-style versions stopped the check. It shows that failure is repaired. It says nothing about the next shape upstream publishes. |
| ordinary day | `test_upgrade_check.py`, `test_follow_main.py`, `test_brain.py`, `test_upstream_event.py`, `test_version_event.py`, `test_version_brief.py` | What a script does in each case it was designed for, with every source answering as expected. Examples chosen by hand: they show today's design works, and nothing about a case nobody thought of. |
| recurrence | `test_upgrade_contract.py`, `test_follow_contract.py`, `test_brain_contract.py`, `test_event_contract.py` | Promises, tried against answers of every wrong shape, by hand and at random. These keep a kind of failure away. |

The promises:

- **The upgrade check** (`test_upgrade_contract.py`): any text gets one of three answers and never an error;
  what could not be read is never "not covered"; each part fails by itself; what runs is what was tested;
  a prompt Hermes has saved that is not `main`'s is named whatever his own files hold, and a route's secret
  kept beside the prompts is never said or kept; what Hermes wrote and did not commit or push is named,
  and an answer about it that could not be had is never taken as "all of it is there".
- **The job that follows `main`** (`test_follow_contract.py`): what was changed or removed on the volume is
  never overwritten and never put back; nothing is installed from a commit whose tests did not pass, and no
  answer of GitHub's but one counts as a pass; nothing outside the job stops it; left to itself the volume
  becomes `main`'s and a thing is said once; the gate is real (the workflow runs on every commit of `main`,
  and every script has a test). The first two are checked after every run in thousands of random
  histories of `main` moving, files changing on the volume and GitHub answering anything.
- **His own repository** (`test_brain_contract.py`): only what the list lets in is committed, and never a
  place that is never allowed; no secret reaches the repository by any way in, and none is printed; the
  volume is never changed; a commit of the repository is never lost, because nothing is forced; the first
  import waits for the human's word; nothing in the list or on the volume stops the script or leads it
  outside the volume. They run against real git and a repository in a temporary folder: every kind of
  secret through every way in (a listed file, the list, a file put into the checkout, the message, a
  commit made with plain git), lists of every wrong shape, links that lead out, and random histories in
  which the promises are checked after every step.
- **The routes' scripts** (`test_event_contract.py`): an event of any shape, with a state file of any shape,
  ends the script with 0 and prints nothing or one `{"facts": ...}`.

A test of known answers cannot catch a failure that new data causes, and the failure of 2026-12-30 was one. So a
new source in `daily_brief.py` goes into `test_world.SOURCES`, where the recurrence tests feed it every wrong answer;
a test fails until it is there. A new script without a test fails `test_follow_contract.py`.
