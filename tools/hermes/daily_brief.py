#!/usr/bin/env python3
"""daily_brief.py - the data for Hermes's 8am brief (T-0051).

Run by Hermes's scheduler as the job's --script. It keeps a bare clone of the chudmax repo on
Hermes's volume, fetches main with a read-only deploy key, and compares main now with main as it
stood 24 hours ago (the first-parent tip at that time, so commits merged in the window are counted
whatever their own dates):

- the commits that landed on main in between;
- every ticket in tickets.md whose **Status:** changed, or that is new.

It also fetches every other branch and reports work in progress: each unmerged branch with a commit
made in the window, its commits that are not on main, and any ticket status it proposes (tickets.md
on the branch against main). Those statuses are proposals until the branch merges.

It also checks Hermes's own upgrade path (T-0052), from public sources and with no Kubernetes access:
the image tag on chudmax-mcp's main, our mirror's tags, upstream's published security advisories,
and the open review/ pull requests on chudmax-mcp. It asks upstream for the newest release itself,
and also hears of it from Flux (T-0053): Flux watches upstream with an ImagePolicy and posts the news
to Hermes's webhook, whose script (upstream_event.py) writes it into the state file this one reads.
The newer of the two wins. A release the
mirror lacks starts the mirror-sync workflow, if a token for that is on the volume. An upgrade is
URGENT when a published advisory covers the version that runs.

The upgrade check never counts what it could not find out as nothing found. An advisory range is IN,
OUT or UNREADABLE (upstream also writes ranges in date-style versions, which cannot be compared with
a release version); an advisory with no readable range is told as NOT JUDGED, and "not urgent" is
said only when every advisory was judged. Each source is asked by itself: one that fails is told as
NOT CHECKED and the others still say what they know. It also compares the scripts beside it with
the copies on chudmax-mcp's main, where their tests run, and names those that differ or are absent.
It does the same for the prompts: main's prompts/NAME.txt against the prompt saved in Hermes's job
or route called NAME. Nothing installs a prompt, so this line is the only thing that says when one
was changed on main and not saved in Hermes, or the other way round.
And it asks brain.py whether what Hermes wrote himself is in his own repository
(urmanac/chudmax-brain): files not committed, commits not pushed, a file that is refused. It names
them when the list of them changes, and says nothing when all of it is there or he has no checkout
yet. It reads only, and commits nothing.
What was told once (an unreadable range, a script that differs) is told again only together with
other news about upgrades; what failed today wakes the brief every day until it works.

It also tells the new versions Flux found since the last brief, which version_note.py wrote down as
they came. They wake the brief by themselves, also when nothing happened in the repo. Once printed they
move to a second file, `<name>.told`, so each is told once and none is lost if the brief is not delivered.

Nothing landed, no status moved, no branch moved, no version news and nothing new about upgrades: the last line
printed is {"wakeAgent": false}, and the scheduler skips the model entirely. Otherwise it prints the
facts for the model to write up. A pending upgrade wakes the model by itself only the first time it
is seen (or a new review pull request is), and every day while it is urgent; on other days it rides
along with whatever else woke the brief.
A failure exits non-zero, which the scheduler reports as an error.

Paths, all on Hermes's volume:
  /opt/data/repo-read/id_ed25519, known_hosts   the key (made in the pod) and gitlab.com's host keys
  /opt/data/repos/chudmax.git                   the bare clone
  /opt/data/repo-read/brief-state.json          what the upgrade check has already told the human
  /opt/data/repo-read/version-news.jsonl        new versions not told yet; .told has the older ones
  /opt/data/repo-read/actions-token             optional: a fine-grained GitHub token, Actions write
                                                on urmanac/chudmax-mcp only, to start mirror-sync
Override with BRIEF_KEY_DIR, BRIEF_REPO, BRIEF_REMOTE, BRIEF_HOURS, BRIEF_STATE, VERSION_NEWS (tests
use a local repo); with BRIEF_STATE=/dev/null, a trial run, the version news stays for the next brief; BRIEF_NO_UPGRADE=1 skips the upgrade check, BRIEF_NO_DISPATCH=1 never starts a workflow.
"""
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone

KEY_DIR = os.environ.get("BRIEF_KEY_DIR", "/opt/data/repo-read")
REPO = os.environ.get("BRIEF_REPO", "/opt/data/repos/chudmax.git")
REMOTE = os.environ.get("BRIEF_REMOTE", "git@gitlab.com:kingdonb/chudmax.git")
HOURS = int(os.environ.get("BRIEF_HOURS", "24"))

STATE = os.environ.get("BRIEF_STATE", os.path.join(KEY_DIR, "brief-state.json"))
NEWS = os.environ.get("VERSION_NEWS", os.path.join(KEY_DIR, "version-news.jsonl"))
TOKEN_FILE = os.path.join(KEY_DIR, "actions-token")
DEPLOY_REPO = "urmanac/chudmax-mcp"
UPSTREAM_REPO = "NousResearch/hermes-agent"
UPSTREAM_IMAGE = "nousresearch/hermes-agent"
MIRROR_IMAGE = "urmanac/nousresearch/hermes-agent"
HELMRELEASE = "k8s/clusters/chudmax/apps/hermes/helmrelease.yaml"
SCRIPTS_PATH = "tools/hermes"       # where these scripts are in DEPLOY_REPO
OWN_REPO = "urmanac/chudmax-brain"  # what Hermes writes himself; brain.py is how
# Hermes's own files, where he keeps his scheduled jobs and his webhook routes with their prompts.
JOBS = os.environ.get("BRIEF_JOBS", "/opt/data/cron/jobs.json")
ROUTES = os.environ.get("BRIEF_ROUTES", "/opt/data/webhook_subscriptions.json")
HERE = os.path.dirname(os.path.abspath(__file__))
UPGRADE = "- the upgrade: "        # upstream_event.py looks for the line that starts like this
VERSION = re.compile(r"^v?([0-9]+)\.([0-9]+)\.([0-9]+)$")     # 0-9 only: \d also takes other scripts' digits

TICKET = re.compile(r"^## (T-\d{4}) - (.+?)\s*$")
STATUS = re.compile(r"^\*\*Status:\*\*\s*(.+?)\s*$")


def git(*args, check=True):
    env = dict(os.environ)
    if os.path.isfile(os.path.join(KEY_DIR, "id_ed25519")):
        env["GIT_SSH_COMMAND"] = (
            f"ssh -i {KEY_DIR}/id_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes"
            f" -o StrictHostKeyChecking=yes -o UserKnownHostsFile={KEY_DIR}/known_hosts")
    r = subprocess.run(["git", *args], capture_output=True, text=True, env=env)
    if check and r.returncode != 0:
        sys.stderr.write(f"git {' '.join(args)} failed: {r.stderr.strip()}\n")
        sys.exit(1)
    return r.stdout


def tickets(rev):
    """{id: (title, status)} from tickets.md at rev; {} when rev is None or has no tickets.md."""
    if not rev:
        return {}
    r = subprocess.run(["git", "--git-dir", REPO, "show", f"{rev}:tickets.md"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return {}
    out, cur = {}, None
    for line in r.stdout.splitlines():
        m = TICKET.match(line)
        if m:
            cur = m.group(1)
            out[cur] = (m.group(2), None)
            continue
        m = STATUS.match(line)
        if m and cur and out[cur][1] is None:
            out[cur] = (out[cur][0], m.group(1))
    return out


def http(url, token=None, data=None):
    """GET (or POST when data is given); returns (status, parsed JSON or text)."""
    headers = {"User-Agent": "daily-brief", "Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    body = json.dumps(data).encode() if data is not None else None
    req = urllib.request.Request(url, data=body, headers=headers)
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read().decode("utf-8", "replace")
        try:
            return r.status, json.loads(raw)
        except ValueError:
            return r.status, raw


def ver(text):
    """A release version as a tuple, or None. Upstream also tags releases by date (v2026.9.24 is
    v1.0.7); those have the same shape and are not versions, so a four-digit major is refused.
    None for anything that is not a string, too: a caller must be ready for None."""
    m = VERSION.match(text.strip()) if isinstance(text, str) else None
    v = tuple(int(x) for x in m.groups()) if m else None
    return v if v and v[0] < 1000 else None


# The three answers of judge_range and judge_advisory. All three are true on purpose: code that
# writes `if judge_range(...)` by mistake reports too much, never "safe".
IN, OUT, UNREADABLE = "in", "out", "unreadable"
BOUND = re.compile(r"^\s*(<=|>=|<|>|=)\s*(\S+)\s*$")
OPS = {"<": lambda a, b: a < b, "<=": lambda a, b: a <= b, ">": lambda a, b: a > b,
       ">=": lambda a, b: a >= b, "=": lambda a, b: a == b}


def judge_range(v, spec):
    """Where version tuple v stands against a GitHub advisory range such as '>= 0.21.6, < 0.23.2':
    IN or OUT, or UNREADABLE when any part of it is not a comparison with a release version (no
    range at all, a date-style bound such as 2026.8.13, a pre-release, a wildcard, anything else).
    An unreadable range is never guessed to be OUT. Never raises, whatever v and spec are."""
    if not isinstance(v, tuple) or not isinstance(spec, str) or not spec.strip():
        return UNREADABLE
    inside = True
    for part in spec.split(","):
        m = BOUND.match(part)
        bound = ver(m.group(2)) if m else None
        if bound is None:
            return UNREADABLE
        inside = inside and OPS[m.group(1)](v, bound)
    return IN if inside else OUT


def judge_advisory(rv, a):
    """(answer, name, detail, ranges that could not be read) for one entry of GitHub's advisory
    list against running version tuple rv. IN: one of its ranges covers rv; detail says where it
    is fixed. OUT: at least one range could be read and none covers rv. UNREADABLE: nothing in it
    could be compared, so nobody knows. Never raises, whatever a is."""
    if not isinstance(a, dict):
        return UNREADABLE, "an entry that is not an advisory", repr(a)[:120], []
    name = f"{a.get('cve_id') or a.get('ghsa_id') or 'an advisory without an id'} " \
           f"({a.get('severity') or 'severity not given'})"
    summary = str(a.get("summary") or "no summary")[:160]
    vulns = a.get("vulnerabilities")
    vulns = [v if isinstance(v, dict) else {} for v in vulns] if isinstance(vulns, list) else []
    judged = [(judge_range(rv, v.get("vulnerable_version_range")), v) for v in vulns]
    unread = [repr(v.get("vulnerable_version_range")) for answer, v in judged if answer == UNREADABLE]
    for answer, v in judged:
        if answer == IN:
            return IN, name, f"fixed in {v.get('patched_versions') or 'no release yet'}: {summary}", unread
    if any(answer == OUT for answer, _ in judged):
        return OUT, name, summary, unread
    return UNREADABLE, name, f"its ranges: {', '.join(unread) or 'none given'}: {summary}", unread


def rv_newer(latest, running):
    """Is release tag `latest` a newer version than `running`?"""
    a, b = ver(latest), ver(running)
    return bool(a and b and a > b)


def upgrade_check(force_wake=False):
    """Returns (lines to print, wake) about Hermes's own upgrade path. Never raises: whatever goes
    wrong inside, the brief says that it was told nothing, and wakes."""
    try:
        lines, wake = _upgrade_check()
        return lines, wake or (force_wake and bool(lines))
    except Exception as e:      # not a list of kinds: the promise is "never", and an unlisted kind broke it
        return [f"Hermes upgrade check FAILED and told you nothing today: {type(e).__name__}: {e}"], True


def running_version():
    """(tag, how it is known). The tag chudmax-mcp's main sets; before that tag existed, Hermes's
    own version. The tag is None when neither says."""
    _, hr = http(f"https://raw.githubusercontent.com/{DEPLOY_REPO}/main/{HELMRELEASE}")
    if not isinstance(hr, str):
        raise ValueError(f"{HELMRELEASE} on main did not come as text")
    m = re.search(r"^\s*repository:\s*ghcr\.io/" + re.escape(MIRROR_IMAGE)
                  + r"\s*\n\s*tag:\s*(v\d+\.\d+\.\d+)\b", hr, re.M)
    if m:
        return m.group(1), "the tag on chudmax-mcp main"
    out = subprocess.run(["hermes", "--version"], capture_output=True, text=True).stdout
    m = re.search(r"v?(\d+\.\d+\.\d+)", out)
    return ("v" + m.group(1) if m else None), "hermes --version; main sets no tag yet"


def newest_release(running, state):
    """(tag, where it is known from, the release as GitHub describes it). This script asks upstream
    itself, as it has from the start, and also takes what Flux last told the webhook (T-0053).
    Whichever is newer wins, so the brief keeps working if either source goes quiet."""
    asked, rel, quiet = None, {}, ""
    try:
        _, rel = http(f"https://api.github.com/repos/{UPSTREAM_REPO}/releases/latest")
        rel = rel if isinstance(rel, dict) else {}
        tag = rel.get("tag_name")
        if ver(tag):
            http(f"https://hub.docker.com/v2/repositories/{UPSTREAM_IMAGE}/tags/{tag}")
            asked = tag         # released, and its image is on Docker Hub
        else:
            quiet = f"; upstream's latest release is named {tag!r}, which is not a version"
    except (OSError, ValueError) as e:
        quiet = f"; upstream itself could not be asked today ({type(e).__name__})"
    told = state.get("upstream_latest") if ver(state.get("upstream_latest")) else None
    latest, source = running, "nothing newer seen" + quiet
    if asked and rv_newer(asked, latest):
        latest, source = asked, "upstream's latest release"
    if told and rv_newer(told, latest):
        latest, source = told, "as Flux last reported it"
    if told and told == asked:
        source = "upstream's latest release, and Flux reported the same"
    if rel.get("tag_name") != latest:
        rel = {}
        if rv_newer(latest, running):
            try:        # the release notes, for the excerpt only
                _, rel = http(f"https://api.github.com/repos/{UPSTREAM_REPO}/releases/tags/{latest}")
                rel = rel if isinstance(rel, dict) else {}
            except (OSError, ValueError):
                rel = {}
    return latest, source, rel


def in_mirror(tag):
    """Does our mirror have this tag? Raises when it did not say: "no" starts the mirror sync, so
    it must be the mirror's own answer."""
    _, tok = http(f"https://ghcr.io/token?scope=repository:{MIRROR_IMAGE}:pull")
    if not isinstance(tok, dict) or not isinstance(tok.get("token"), str) or not tok["token"]:
        raise ValueError("the registry gave no token")
    _, tags = http(f"https://ghcr.io/v2/{MIRROR_IMAGE}/tags/list", token=tok["token"])
    if not isinstance(tags, dict) or not isinstance(tags.get("tags"), list):
        raise ValueError("the registry gave no list of tags")
    return tag in tags["tags"]


def review_pulls():
    """The open review/ pull requests on DEPLOY_REPO: (number, branch, title, days open, link)."""
    _, pulls = http(f"https://api.github.com/repos/{DEPLOY_REPO}/pulls?state=open&per_page=100")
    if not isinstance(pulls, list):
        raise ValueError("the answer was not a list of pull requests")
    now = datetime.now(timezone.utc)
    review = []
    for pr in pulls:
        if pr["head"]["ref"].startswith("review/"):
            age = (now - datetime.fromisoformat(pr["created_at"].replace("Z", "+00:00"))).days
            review.append((pr["number"], pr["head"]["ref"], pr["title"], age, pr["html_url"]))
    return review


def check_advisories(rv):
    """Upstream's published advisories against running version tuple rv: (those that cover it,
    those nobody could compare, single ranges left out of an advisory that was judged by its other
    ranges, how many advisories there were). Raises when there is no list to judge: the caller
    then says that nothing was checked, which is not the same as nothing found."""
    if rv is None:
        raise ValueError("the running version could not be read, so there was nothing to compare with")
    advs = []
    for page in range(1, 11):
        _, got = http(f"https://api.github.com/repos/{UPSTREAM_REPO}/security-advisories"
                      f"?per_page=100&page={page}")
        if not isinstance(got, list):
            raise ValueError(f"the answer was not a list of advisories: {repr(got)[:120]}")
        advs += got
        if len(got) < 100:
            break
    else:
        raise ValueError("more than 1000 advisories: not all were read")
    hits, unjudged, skipped = [], [], []
    for a in advs:
        answer, name, detail, unread = judge_advisory(rv, a)
        if answer == IN:
            hits.append(f"{name}, {detail}")
        elif answer == UNREADABLE:
            unjudged.append(f"{name}, {detail}")
        if answer != UNREADABLE:
            skipped += [f"{name}: {r}" for r in unread]
    return hits, unjudged, skipped, len(advs)


def script_drift():
    """The scripts beside this one that are not the copies on DEPLOY_REPO's main, where the tests
    run: ['name (differs)', 'name (not here)']. Hermes installs them from main himself
    (follow_main.py), and that job can be stopped, be held back by the tests, or leave alone a
    copy that was changed here. This line is the check on it: without it a fix can be merged and
    tested and still not be what runs."""
    _, listing = http(f"https://api.github.com/repos/{DEPLOY_REPO}/contents/{SCRIPTS_PATH}?ref=main")
    names = {i["name"]: i["sha"] for i in listing
             if i["name"].endswith(".py") and not i["name"].startswith("test_")}
    if not names:
        raise ValueError(f"main lists no scripts in {SCRIPTS_PATH}")
    out = []
    for name, sha in sorted(names.items()):
        try:
            with open(os.path.join(HERE, name), "rb") as f:
                data = f.read()
        except FileNotFoundError:
            out.append(f"{name} (not here)")
            continue
        if blob(data) != sha:
            out.append(f"{name} (differs)")
    return out


def blob(data):
    """git's name for these bytes."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def saved_prompts():
    """{name: prompt} of Hermes's scheduled jobs and webhook routes, as he has them saved. Only
    names and prompts are taken: the routes' secrets are in the same file, and stay there."""
    with open(JOBS) as f:
        jobs = json.load(f)
    with open(ROUTES) as f:
        routes = json.load(f)
    jobs = jobs.get("jobs") if isinstance(jobs, dict) else jobs
    named = [(j.get("name"), j.get("prompt")) for j in jobs if isinstance(j, dict)]
    named += [(name, r.get("prompt")) for name, r in routes.items() if isinstance(r, dict)]
    return {name: text for name, text in named if isinstance(name, str) and isinstance(text, str)}


def prompt_drift():
    """The prompts on DEPLOY_REPO's main (prompts/NAME.txt) that are not the prompt saved in
    Hermes's job or route called NAME: ['name (differs)', 'name (no job or route of this name)'].
    A prompt of his that main does not have is his own, and is not named."""
    _, listing = http(f"https://api.github.com/repos/{DEPLOY_REPO}/contents/{SCRIPTS_PATH}/prompts?ref=main")
    names = {i["name"][:-4]: i["sha"] for i in listing if i["name"].endswith(".txt")}
    if not names:
        raise ValueError(f"main lists no prompts in {SCRIPTS_PATH}/prompts")
    saved = saved_prompts()
    out = []
    for name, sha in sorted(names.items()):
        text = saved.get(name)
        if text is None:
            out.append(f"{name} (no job or route of this name)")
        elif sha not in (blob(text.encode()), blob(text.encode() + b"\n")):   # the file ends with a line break
            out.append(f"{name} (differs)")
    return out


def own_state():
    import brain            # here and not at the top: the brief still runs if brain.py is not there
    return brain.state()


def own_files():
    """What Hermes wrote himself and his own repository does not have yet, as sentences: files not
    committed, commits not pushed, a file that is refused. Empty when all of it is there, and
    when he has no checkout yet. brain.py knows; this only asks it, and changes nothing."""
    now = own_state()
    if now is None:
        return []
    out = []
    if now.get("refused"):
        out.append("refused, and it stops every commit until it is out of the file or out of the list: "
                   + ", ".join(f"{p} (looks like {what})" for p, what in sorted(now["refused"].items())))
    if now.get("bad"):
        out.append(f"the list has {len(now['bad'])} line(s) that cannot be used, which stops every commit")
    if now.get("changes"):
        names = [f"{p} ({how})" for p, how in now["changes"]]
        out.append(f"not committed, {len(names)} file(s): " + ", ".join(names[:12])
                   + (f" and {len(names) - 12} more" if len(names) > 12 else ""))
    if now.get("unpushed"):
        out.append(f"committed and not pushed: {now['unpushed']} commit(s)")
    return out


def _upgrade_check():
    try:
        state = json.load(open(STATE))
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict):
        state = {}

    def seen(key):
        return state[key] if isinstance(state.get(key), list) else []

    # Each part below fails by itself: what it could not find out is said in the brief, and the
    # other parts still tell what they know. Nothing that failed counts as "nothing found".
    failed = []

    def part(what, find):
        try:
            return find()
        except Exception as e:
            failed.append(f"{what}: {type(e).__name__}: {str(e)[:200]}")
            return None

    running, how = running_version()
    if not ver(running):
        failed.append(f"the version that runs: {running!r} is not a release version ({how})")

    newest = part("upstream's newest release", lambda: newest_release(running, state))
    latest, source, rel = newest or (running, "could not be asked today", {})
    pending = rv_newer(latest, running)
    mirrored = part("whether our mirror has the release", lambda: in_mirror(latest)) if pending else None
    review = part(f"the open pull requests on {DEPLOY_REPO}", review_pulls)
    advisories = part("upstream's security advisories", lambda: check_advisories(ver(running)))
    hits, unjudged, skipped, checked = advisories or ([], [], [], 0)
    drift = part(f"whether these scripts are the copies on {DEPLOY_REPO} main", script_drift)
    prompts = part(f"whether Hermes's prompts are the ones on {DEPLOY_REPO} main", prompt_drift)
    own = part("whether what Hermes wrote himself is in his own repository", own_files)
    urgent = bool(hits)

    dispatched = None
    if pending and mirrored is False and os.environ.get("BRIEF_NO_DISPATCH") != "1":
        if not os.path.isfile(TOKEN_FILE):
            dispatched = "not started: no token on the volume (the weekly sync will bring it)"
        elif state.get("dispatched") == latest:
            dispatched = "already started for this release on an earlier run"
        else:
            try:
                token = open(TOKEN_FILE).read().strip()
                http(f"https://api.github.com/repos/{DEPLOY_REPO}/actions/workflows/mirror-sync.yml/"
                     "dispatches", token=token, data={"ref": "main"})
                dispatched, state["dispatched"] = "started just now", latest
            except urllib.error.HTTPError as e:
                dispatched = f"could not be started: HTTP {e.code}"
            except (OSError, ValueError) as e:
                dispatched = f"could not be started: {type(e).__name__}"

    # An advisory or a range that could not be read is told once by itself, and after that only
    # together with other news about upgrades: it stays in upstream's list for good.
    new_prs = [n for n, *_ in review or [] if n not in seen("seen_prs")]
    new_unread = [u for u in unjudged + skipped if u not in seen("seen_unread")]
    new_drift = (bool(drift) and drift != state.get("seen_drift")
                 or bool(prompts) and prompts != state.get("seen_prompts")
                 or bool(own) and own != state.get("seen_own"))
    wake = (urgent or (pending and state.get("seen_upgrade") != latest) or bool(new_prs)
            or bool(failed) or bool(new_unread) or new_drift)

    lines = []
    if pending or review or urgent or failed or new_unread:
        lines.append("Hermes's own upgrade path:")
        lines.append(f"- running: {running} ({how}); upstream's latest release: {latest}"
                     + f" ({source})")
        lines += [f"- NOT CHECKED today, so nothing here says it is fine: {f}" for f in failed]
        if urgent:
            lines.append("- URGENT: published security advisories cover the running version:")
            lines += [f"    - {h}" for h in hits]
        if unjudged:
            lines.append(f"- NOT JUDGED: {len(unjudged)} published upstream security advisory(ies) could not be "
                         "compared with the running version, so nobody knows whether they cover it. Say so, "
                         "and name them for the human to read:")
            lines += [f"    - {u}" for u in unjudged]
        if pending and advisories and not urgent and not unjudged:
            lines.append("- not urgent: no published upstream security advisory covers the running "
                         f"version ({checked} advisories checked). Do not claim a security fix.")
        if skipped:
            lines.append(f"- {len(skipped)} range(s) in upstream's advisories could not be read and were left "
                         "out; each of these advisories was judged by its other ranges:")
            lines += [f"    - {s}" for s in skipped]
        if pending:
            lines.append("- in our mirror: "
                         + ("could not be asked today" if mirrored is None else "yes" if mirrored else "no")
                         + (f"; mirror sync {dispatched}" if dispatched else ""))
            notes = re.sub(r"<!--.*?-->", "", str(rel.get("body") or ""), flags=re.S)
            notes = re.sub(r"^(\||#+ ).*$", "", notes, flags=re.M)
            notes = re.sub(r"\n{2,}", "\n", notes).strip()[:900]
            if notes:
                lines.append(f"- upstream's release notes for {latest} (excerpt):")
                lines += [f"    {l}" for l in notes.splitlines()]
            else:
                lines.append(f"- upstream has published no release notes for {latest} yet.")
        hermes_prs = [r for r in review or [] if r[1] == "review/hermes-image"]
        others = [r for r in review or [] if r[1] != "review/hermes-image"]
        if pending and mirrored is None:
            lines.append(UPGRADE + "not known today: our mirror could not be asked whether it has the release.")
        elif pending and not mirrored:
            lines.append(UPGRADE + "not possible yet. When the release is in our mirror a pull request "
                         "opens by itself, and the version can also be released from flux-retro.")
        elif pending:
            lines.append(UPGRADE + f"{latest} is ready for the human to accept, in either of two ways "
                         "that make the same change: merge the pull request, or release it on Hermes's "
                         "row in flux-retro (the pull request then closes by itself).")
            lines += [f"    - #{n}, open {age} day(s): {title} {url}" for n, _, title, age, url in hermes_prs]
            if not hermes_prs:
                lines.append("    - the pull request has not opened yet; it follows the mirror by minutes")
        if others:
            lines.append(f"- open image-update pull requests on {DEPLOY_REPO}, NOT the Hermes "
                         "upgrade (our own images), waiting for a merge or a close:")
            lines += [f"    - #{n} {ref}, open {age} day(s): {title} {url}" for n, ref, title, age, url in others]
    if (drift or prompts) and (new_drift or lines):
        lines += ([""] if lines else []) + ["The scripts Hermes runs for us:"]
        if drift:
            lines.append(
                f"- not the copies on {DEPLOY_REPO} main ({SCRIPTS_PATH}), which are the tested ones: "
                f"{', '.join(drift)}. Hermes's job follow-main installs main's scripts each morning, and "
                "did not install these: they were changed or removed here, the tests did not pass on "
                "main, or the job did not run. Tell the human.")
        if prompts:
            lines.append(
                f"- prompts that are not the ones on {DEPLOY_REPO} main ({SCRIPTS_PATH}/prompts): "
                f"{', '.join(prompts)}. Nothing installs a prompt. Tell the human: save main's prompt "
                "in Hermes, or bring main up to date.")
    if own and (new_drift or lines):
        lines += ([""] if lines else []) + [f"What Hermes wrote himself, against his own repository ({OWN_REPO}):"]
        lines += [f"- {o}" for o in own]
        lines.append("- tell the human what is waiting. Hermes commits and pushes it with his skill "
                     "chudmax-brain when asked, in a conversation; this brief changes nothing.")

    if wake or lines:
        state["seen_upgrade"] = latest if pending else state.get("seen_upgrade")
        # What a part could not find out today leaves what was seen before as it was.
        if review is not None:
            state["seen_prs"] = [n for n, *_ in review]
        if advisories is not None:
            state["seen_unread"] = unjudged + skipped
        if drift is not None:
            state["seen_drift"] = drift
        if prompts is not None:
            state["seen_prompts"] = prompts
        if own is not None:
            state["seen_own"] = own
        if os.environ.get("BRIEF_STATE") != "/dev/null":
            try:
                with open(STATE, "w") as f:
                    json.dump(state, f)
            except OSError:
                pass
    return lines, wake


def version_news():
    """The facts version_note.py wrote since the last brief, oldest first; moves them to NEWS.told."""
    try:
        f = open(NEWS, "r+")
    except FileNotFoundError:
        return []
    with f:
        fcntl.flock(f, fcntl.LOCK_EX)
        text = f.read()
        if text and os.environ.get("BRIEF_STATE") != "/dev/null":
            with open(NEWS + ".told", "a") as told:
                told.write(text)
            f.seek(0)
            f.truncate()
    return [json.loads(line)["facts"] for line in text.splitlines()]


def main():
    if not os.path.isdir(REPO):
        os.makedirs(os.path.dirname(REPO), exist_ok=True)
        git("clone", "--bare", "--quiet", REMOTE, REPO)
    # Every branch, pruned, so a merged-and-deleted branch drops out. A bare repo has no checkout
    # to protect, so refs/heads can be mirrored directly.
    git("--git-dir", REPO, "fetch", "--quiet", "--prune", "origin", "+refs/heads/*:refs/heads/*")

    since = datetime.now(timezone.utc) - timedelta(hours=HOURS)
    head = git("--git-dir", REPO, "rev-parse", "main").strip()
    base = git("--git-dir", REPO, "rev-list", "-1", "--first-parent",
               f"--before={since.isoformat()}", "main").strip() or None

    span = f"{base}..main" if base else "main"
    commits = git("--git-dir", REPO, "log", "--format=%h %an: %s", span).splitlines()

    before, after = tickets(base), tickets(head)
    moved = []
    for tid, (title, status) in after.items():
        old = before.get(tid)
        if old is None:
            moved.append(f"- {tid} (new, {status or 'no status'}): {title}")
        elif old[1] != status:
            moved.append(f"- {tid}: {old[1]} -> {status}: {title}")

    branches = []
    cutoff = int(since.timestamp())
    refs = git("--git-dir", REPO, "for-each-ref", "--format=%(refname:short)", "refs/heads/")
    for name in sorted(refs.split()):
        if name == "main":
            continue
        ahead = git("--git-dir", REPO, "log", "--format=%ct %h %an: %s", f"main..{name}").splitlines()
        if not any(int(c.split(" ", 1)[0]) >= cutoff for c in ahead):
            continue      # merged, or no commit made in the window
        proposed = []
        for tid, (title, status) in tickets(name).items():
            cur = after.get(tid)
            if cur is None:
                proposed.append(f"    - {tid} (new, {status or 'no status'}): {title}")
            elif cur[1] != status:
                proposed.append(f"    - {tid}: {cur[1]} -> {status}: {title}")
        branches.append((name, [c.split(" ", 1)[1] for c in ahead], proposed))

    upgrade, upgrade_wakes = ([], False)
    if os.environ.get("BRIEF_NO_UPGRADE") != "1":
        upgrade, upgrade_wakes = upgrade_check()

    versions = version_news()

    if not commits and not moved and not branches and not upgrade_wakes and not versions:
        print(json.dumps({"wakeAgent": False}))
        return 0

    print(f"chudmax repo, main, the last {HOURS} hours "
          f"({base[:8] if base else 'start'}..{head[:8]}):")
    print()
    print(f"Tickets whose status changed or that are new ({len(moved)}):")
    print("\n".join(moved) if moved else "- none")
    print()
    print(f"Commits that landed on main ({len(commits)}):")
    print("\n".join(f"- {c}" for c in commits) if commits else "- none")
    print()
    print(f"Work in progress: unmerged branches with a commit in the last {HOURS} hours "
          f"({len(branches)}). Their ticket statuses are proposals, not on main yet:")
    if not branches:
        print("- none")
    for name, ahead, proposed in branches:
        print(f"- {name}: {len(ahead)} commit(s) not on main")
        print("\n".join(f"    - {c}" for c in ahead))
        if proposed:
            print("  proposed ticket changes:")
            print("\n".join(proposed))
    if upgrade:
        print()
        print("\n".join(upgrade))
    if versions:
        print()
        print(f"New versions Flux found since the last brief ({len(versions)}):")
        print("\n".join(versions))
    return 0


if __name__ == "__main__":
    sys.exit(main())
