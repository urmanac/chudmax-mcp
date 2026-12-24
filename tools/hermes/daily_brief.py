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
UPGRADE = "- the upgrade: "        # upstream_event.py looks for the line that starts like this
VERSION = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")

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
    v1.0.7); those have the same shape and are not versions, so a four-digit major is refused."""
    m = VERSION.match((text or "").strip())
    v = tuple(int(x) for x in m.groups()) if m else None
    return v if v and v[0] < 1000 else None


def in_range(v, spec):
    """Is version tuple v inside a GitHub advisory range such as '>= 0.21.6, < 0.23.2'?"""
    ops = {"<": lambda a, b: a < b, "<=": lambda a, b: a <= b, ">": lambda a, b: a > b,
           ">=": lambda a, b: a >= b, "=": lambda a, b: a == b}
    for part in spec.split(","):
        m = re.match(r"\s*(<=|>=|<|>|=)\s*v?(\d+\.\d+\.\d+)\s*$", part)
        if not m:
            return False          # a range this cannot read is not a match; it is printed anyway
        if not ops[m.group(1)](v, ver(m.group(2))):
            return False
    return True


def rv_newer(latest, running):
    """Is release tag `latest` a newer version than `running`?"""
    a, b = ver(latest), ver(running)
    return bool(a and b and a > b)


def upgrade_check(force_wake=False):
    """Returns (lines to print, wake) about Hermes's own upgrade path. Never raises."""
    try:
        lines, wake = _upgrade_check()
        return lines, wake or (force_wake and bool(lines))
    except (urllib.error.URLError, OSError, ValueError, KeyError, TypeError) as e:
        return [f"Hermes upgrade check FAILED and told you nothing today: {type(e).__name__}: {e}"], True


def _upgrade_check():
    try:
        state = json.load(open(STATE))
    except (OSError, ValueError):
        state = {}

    # What runs: the tag chudmax-mcp's main sets. Before that tag existed, Hermes's own version.
    _, hr = http(f"https://raw.githubusercontent.com/{DEPLOY_REPO}/main/{HELMRELEASE}")
    m = re.search(r"^\s*repository:\s*ghcr\.io/" + re.escape(MIRROR_IMAGE)
                  + r"\s*\n\s*tag:\s*(v\d+\.\d+\.\d+)\b", hr, re.M)
    if m:
        running, how = m.group(1), "the tag on chudmax-mcp main"
    else:
        out = subprocess.run(["hermes", "--version"], capture_output=True, text=True).stdout
        m = re.search(r"v?(\d+\.\d+\.\d+)", out)
        running, how = ("v" + m.group(1) if m else None), "hermes --version; main sets no tag yet"

    # The newest upstream release: this script asks upstream itself, as it has from the start, and
    # also takes what Flux last told the webhook (T-0053). Whichever is newer wins, so the brief
    # keeps working if either source goes quiet.
    asked, rel = None, {}
    try:
        _, rel = http(f"https://api.github.com/repos/{UPSTREAM_REPO}/releases/latest")
        tag = rel.get("tag_name")
        if ver(tag):
            http(f"https://hub.docker.com/v2/repositories/{UPSTREAM_IMAGE}/tags/{tag}")
            asked = tag         # released, and its image is on Docker Hub
    except (urllib.error.URLError, ValueError):
        pass
    told = state.get("upstream_latest") if ver(state.get("upstream_latest")) else None
    latest, source = running, "nothing newer seen"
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
            except urllib.error.HTTPError:
                rel = {}

    _, tok = http(f"https://ghcr.io/token?scope=repository:{MIRROR_IMAGE}:pull")
    _, tags = http(f"https://ghcr.io/v2/{MIRROR_IMAGE}/tags/list", token=tok["token"])
    mirrored = latest in tags.get("tags", [])

    _, pulls = http(f"https://api.github.com/repos/{DEPLOY_REPO}/pulls?state=open&per_page=100")
    now = datetime.now(timezone.utc)
    review = []
    for pr in pulls:
        if pr["head"]["ref"].startswith("review/"):
            age = (now - datetime.fromisoformat(pr["created_at"].replace("Z", "+00:00"))).days
            review.append((pr["number"], pr["head"]["ref"], pr["title"], age, pr["html_url"]))

    _, advs = http(f"https://api.github.com/repos/{UPSTREAM_REPO}/security-advisories?per_page=50")
    rv = ver(running)
    hits = []
    for a in advs:
        for v in a.get("vulnerabilities") or []:
            if rv and in_range(rv, v.get("vulnerable_version_range") or ""):
                hits.append(f"{a.get('cve_id') or a['ghsa_id']} ({a['severity']}), fixed in "
                            f"{v.get('patched_versions') or 'no release yet'}: {a['summary'][:160]}")

    pending = rv_newer(latest, running)
    urgent = bool(hits)

    dispatched = None
    if pending and not mirrored and os.environ.get("BRIEF_NO_DISPATCH") != "1":
        if not os.path.isfile(TOKEN_FILE):
            dispatched = "not started: no token on the volume (the weekly sync will bring it)"
        elif state.get("dispatched") == latest:
            dispatched = "already started for this release on an earlier run"
        else:
            token = open(TOKEN_FILE).read().strip()
            try:
                http(f"https://api.github.com/repos/{DEPLOY_REPO}/actions/workflows/mirror-sync.yml/"
                     "dispatches", token=token, data={"ref": "main"})
                dispatched, state["dispatched"] = "started just now", latest
            except urllib.error.HTTPError as e:
                dispatched = f"could not be started: HTTP {e.code}"

    new_prs = [n for n, *_ in review if n not in state.get("seen_prs", [])]
    wake = urgent or (pending and state.get("seen_upgrade") != latest) or bool(new_prs)

    lines = []
    if pending or review or urgent:
        lines.append("Hermes's own upgrade path:")
        lines.append(f"- running: {running} ({how}); upstream's latest release: {latest}"
                     + f" ({source})")
        if urgent:
            lines.append("- URGENT: published security advisories cover the running version:")
            lines += [f"    - {h}" for h in hits]
        elif pending:
            lines.append("- not urgent: no published upstream security advisory covers the running "
                         f"version ({len(advs)} advisories checked). Do not claim a security fix.")
        if pending:
            lines.append(f"- in our mirror: {'yes' if mirrored else 'no'}"
                         + (f"; mirror sync {dispatched}" if dispatched else ""))
            notes = re.sub(r"<!--.*?-->", "", rel.get("body") or "", flags=re.S)
            notes = re.sub(r"^(\||#+ ).*$", "", notes, flags=re.M)
            notes = re.sub(r"\n{2,}", "\n", notes).strip()[:900]
            if notes:
                lines.append(f"- upstream's release notes for {latest} (excerpt):")
                lines += [f"    {l}" for l in notes.splitlines()]
            else:
                lines.append(f"- upstream has published no release notes for {latest} yet.")
        hermes_prs = [r for r in review if r[1] == "review/hermes-image"]
        others = [r for r in review if r[1] != "review/hermes-image"]
        if pending and not mirrored:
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

    if wake or lines:
        state["seen_upgrade"] = latest if pending else state.get("seen_upgrade")
        state["seen_prs"] = [n for n, *_ in review]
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
