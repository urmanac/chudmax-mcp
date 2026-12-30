#!/usr/bin/env python3
"""follow_main.py - Hermes installs the scripts of this folder from main himself (T-0059).

Run by Hermes as a scheduled job that calls no model (`hermes cron create --no-agent --script`),
shortly before the morning brief. What it prints is sent as it is; when it prints nothing, nothing
is sent. It asks for no key: the repository is public.

Each run:

- fetches the newest commit of main, and reads this folder's scripts from that one commit;
- compares each with the copy beside this file;
- installs the ones that are new or changed on main, and only when the tests passed on that
  commit (the hermes-scripts-test workflow, asked of GitHub). Tests that failed, are still
  running, or cannot be asked about all mean: not installed today.

It never overwrites, and never puts back, a copy that somebody changed or removed on the volume.
It can tell because it keeps a record of what it installed: a copy that is neither main's nor the
one in the record is taken as changed here. It is left alone and named once. To take main's copy
over such a file, by decision:  python3 follow_main.py --take NAME.py

It installs scripts only: no tests, no prompts. It deletes nothing. It follows itself, too.

It says each thing once: a file left alone, a commit held back, a fetch that failed. The brief's
own check (daily_brief.py, "The scripts Hermes runs for us") is the check on this job: it names,
every time something changes, the scripts that are not main's.

An error this script did not expect ends it with exit 1, and Hermes reports that by itself.

Environment, all optional: FOLLOW_DIR (where the scripts are; default: beside this file),
FOLLOW_STATE (the record), FOLLOW_CLONE (the bare clone it fetches into), FOLLOW_URL,
FOLLOW_WAIT (seconds to wait for tests that are still running; default 180).
"""
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.request

REPO = "urmanac/chudmax-mcp"
BRANCH = "main"
FOLDER = "tools/hermes"
WORKFLOW = "hermes-scripts-test.yml"       # the tests of these scripts; the only gate there is
HERE = os.environ.get("FOLLOW_DIR") or os.path.dirname(os.path.abspath(__file__))
STATE = os.environ.get("FOLLOW_STATE", "/opt/data/repo-read/follow-state.json")
CLONE = os.environ.get("FOLLOW_CLONE", "/opt/data/repos/chudmax-mcp.git")
URL = os.environ.get("FOLLOW_URL", f"https://github.com/{REPO}.git")
WAIT = int(os.environ.get("FOLLOW_WAIT", "180"))
PAUSE = 20                                 # seconds between two questions about a running test

SCRIPT = re.compile(r"[A-Za-z0-9_]+\.py")     # used with fullmatch: `$` would let "x.py\n" through
COMMIT = re.compile(r"[0-9a-f]{40}")
PASSED, FAILED, UNKNOWN = "passed", "failed", "unknown"
UNREADABLE = "unreadable"                  # a copy that is there and cannot be read: nobody's blob


class Unreachable(Exception):
    """main could not be read today. Nothing is changed when this is raised."""


def is_script(name):
    return bool(SCRIPT.fullmatch(name)) and not name.startswith("test_")


def blob(data):
    """git's name for these bytes."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def here(name):
    """git's name for the copy on the volume; None when there is none."""
    try:
        with open(os.path.join(HERE, name), "rb") as f:
            return blob(f.read())
    except FileNotFoundError:
        return None
    except OSError:
        return UNREADABLE


def git(*args):
    # Hermes's own git settings (a helper, a rewritten address) must not change this fetch.
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    try:
        r = subprocess.run(["git", "--git-dir", CLONE, *args], capture_output=True, env=env, timeout=300)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Unreachable(f"git {args[0]}: {type(e).__name__}")
    if r.returncode != 0:
        why = r.stderr.decode("utf-8", "replace").strip().splitlines()
        raise Unreachable(f"git {args[0]}: {why[-1][:200] if why else 'exit ' + str(r.returncode)}")
    return r.stdout


def main_now():
    """(commit, {name: bytes}): the scripts of FOLDER at main's newest commit. All of them come
    from that one commit."""
    if not os.path.isdir(CLONE):
        os.makedirs(os.path.dirname(os.path.abspath(CLONE)), exist_ok=True)
        git("init", "--quiet", "--bare", CLONE)
    git("fetch", "--quiet", "--no-tags", "--depth", "1", URL, f"+refs/heads/{BRANCH}:refs/follow/{BRANCH}")
    commit = git("rev-parse", "--verify", f"refs/follow/{BRANCH}^{{commit}}").decode().strip()
    if not COMMIT.fullmatch(commit):
        raise Unreachable("git did not name a commit")
    scripts = {}
    for entry in git("ls-tree", "-z", commit, FOLDER + "/").split(b"\0"):
        meta, _, path = entry.partition(b"\t")
        parts = meta.split()
        name = os.path.basename(path.decode("utf-8", "replace"))
        if len(parts) == 3 and parts[1] == b"blob" and is_script(name):
            data = git("cat-file", "blob", parts[2].decode())
            if blob(data) != parts[2].decode():
                raise Unreachable(f"{name} is not the file main names")
            scripts[name] = data
    if not scripts:
        raise Unreachable(f"main has no scripts in {FOLDER}")
    return commit, scripts


def http(url):
    req = urllib.request.Request(url, headers={"User-Agent": "follow-main",
                                               "Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def tests_of(commit):
    """(PASSED | FAILED | UNKNOWN, words, worth asking again): did the tests pass on this commit of
    main? PASSED only when GitHub names at least one run of the workflow for this very commit,
    pushed to main, and every such run finished with success. Any other answer is not a pass."""
    try:
        answer = http(f"https://api.github.com/repos/{REPO}/actions/workflows/{WORKFLOW}/runs"
                      f"?head_sha={commit}&branch={BRANCH}&event=push&per_page=50")
    except Exception as e:
        return UNKNOWN, f"could not be asked about ({type(e).__name__})", False
    runs = answer.get("workflow_runs") if isinstance(answer, dict) else None
    if not isinstance(runs, list) or not all(isinstance(r, dict) for r in runs):
        return UNKNOWN, "could not be asked about (GitHub's answer could not be read)", False
    mine = [r for r in runs if r.get("head_sha") == commit and r.get("head_branch") == BRANCH
            and r.get("event") == "push"]
    if not mine:
        return UNKNOWN, "have not run on it", True
    if any(r.get("status") != "completed" for r in mine):
        return UNKNOWN, "are still running", True
    bad = [r.get("conclusion") for r in mine if r.get("conclusion") != "success"]
    if bad:
        word = bad[0] if isinstance(bad[0], str) and re.fullmatch(r"[a-z_]{1,30}", bad[0]) else "not success"
        return FAILED, f"did not pass ({word})", False
    return PASSED, "passed", False


def tests_when_done(commit):
    """tests_of, asked again for up to WAIT seconds while the tests have not finished."""
    waited = 0
    while True:
        verdict, words, again = tests_of(commit)
        if not again or waited >= WAIT:
            return verdict, words
        time.sleep(PAUSE)
        waited += PAUSE


def load():
    """(record, told): {name: the blob this job installed or found equal to main's}, and the
    things already said. A record that cannot be read is an empty one: then every copy that
    differs from main's is left alone, which is the safe side."""
    try:
        with open(STATE) as f:
            state = json.load(f)
    except (OSError, ValueError):
        state = {}
    if not isinstance(state, dict):
        state = {}
    record, told = state.get("installed"), state.get("told")
    record = record if isinstance(record, dict) else {}
    told = told if isinstance(told, list) else []
    return record, {t for t in told if isinstance(t, str)}


def save(record, told, commit):
    put(STATE, json.dumps({"installed": record, "told": sorted(told), "commit": commit,
                           "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}, indent=1).encode(), 0o644)


def put(path, data, mode):
    """The whole file or none of it: written beside, then moved into place."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix="." + os.path.basename(path) + ".")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def install(name, data, expect):
    """Puts main's copy in place if the copy there is still `expect`; says whether it did. The
    copy is read again here, as late as it can be, so that a change made while this job ran is
    not lost."""
    path = os.path.join(HERE, name)
    if here(name) != expect:
        return False
    try:
        mode = os.stat(path).st_mode & 0o777
    except OSError:
        mode = 0o644
    put(path, data, mode)
    return True


def follow(take=()):
    """One run. Returns the lines to send; an empty list is a silent day."""
    os.makedirs(os.path.dirname(os.path.abspath(STATE)), exist_ok=True)
    record, told = load()
    said, standing = [], set()

    def once(key, line):
        standing.add(key)
        if key not in told:
            said.append(line)

    try:
        commit, scripts = main_now()
    except Unreachable as e:
        once("fetch", f"- main could not be fetched ({e}). Nothing was changed. This is said once, "
                      "until a fetch works again.")
        save(record, told | standing, None)
        return head(None, said)

    wanted = {}                                 # name: (the copy expected on the volume, why)
    for name in sorted(scripts):
        mine, theirs, known = here(name), blob(scripts[name]), record.get(name)
        if mine == theirs:
            record[name] = theirs
        elif name in take:
            wanted[name] = (mine, "taken over the copy here")
        elif mine is None and known is None:
            wanted[name] = (mine, "new")
        elif mine is None:
            once(f"removed:{name}", f"- left out: {name} is on main and was removed here. It is not put "
                                    f"back. To take main's: python3 follow_main.py --take {name}")
        elif mine == known:
            wanted[name] = (mine, "changed")
        else:
            once(f"his:{name}:{mine}:{theirs}",
                 f"- left alone: {name} here is not main's copy and is not one this job installed, so it "
                 f"counts as changed here. Main's copy is not installed over it. To take main's: "
                 f"python3 follow_main.py --take {name}")
    for name in sorted(set(take) - set(scripts)):
        said.append(f"- not taken: main has no script named {name}.")
    for name in sorted(set(record) - set(scripts)):
        # The record keeps the name: a script removed here stays removed if main brings it back.
        if here(name) is not None:
            once(f"gone:{name}", f"- {name} is no longer on main. The copy here is left where it is.")

    if wanted:
        names = ", ".join(wanted)
        broken = [n for n in wanted if not compiles(n, scripts[n])]
        verdict, words = tests_when_done(commit)
        if verdict != PASSED:
            once(f"held:{commit}:{verdict}:{words}",
                 f"- not installed: {names}. The tests ({WORKFLOW}) {words} for this commit. The copies "
                 "here stay; the next run asks again.")
        elif broken:
            once(f"broken:{commit}", f"- not installed: {names}. This Python cannot compile main's "
                                     f"{', '.join(broken)}, though the tests passed. The copies here stay.")
        else:
            done, lost = [], []
            for name, (expect, why) in wanted.items():
                try:
                    ok = install(name, scripts[name], expect)
                except OSError as e:
                    once(f"write:{name}:{commit}", f"- {name} could not be written ({type(e).__name__}).")
                    continue
                if ok:
                    record[name] = blob(scripts[name])
                    done.append(f"{name} ({why})")
                else:
                    lost.append(name)
            if done:
                said.append(f"- installed from main: {', '.join(done)}. The tests passed on this commit.")
            if lost:
                said.append(f"- {', '.join(lost)} changed here while this ran, and was left as it is.")
    save(record, standing, commit)
    return head(commit, said)


def compiles(name, data):
    try:
        compile(data, name, "exec")
        return True
    except (SyntaxError, ValueError):
        return False


def head(commit, said):
    if not said:
        return []
    at = f", main at {commit[:7]}" if commit else ""
    return [f"The scripts Hermes follows from {REPO} ({FOLDER}){at}:"] + said


def main(argv):
    take = ()
    if argv[:1] == ["--take"] and len(argv) > 1:
        take = tuple(argv[1:])
    elif argv:
        sys.stderr.write("usage: follow_main.py [--take NAME.py ...]\n")
        return 2
    os.makedirs(os.path.dirname(os.path.abspath(STATE)), exist_ok=True)
    with open(STATE + ".lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return 0                            # another run is at work
        try:
            lines = follow(take)
        except Exception as e:
            sys.stderr.write(f"follow_main.py stopped at an error it did not expect: {type(e).__name__}: {e}\n")
            return 1
    if lines:
        print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
