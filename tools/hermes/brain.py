#!/usr/bin/env python3
"""brain.py - Hermes keeps what he writes himself in a repository of his own (T-0059).

The volume is the store, and Hermes owns it. The repository (urmanac/chudmax-brain, private,
branch brain) is his outlet: only he writes it, with a key that opens nothing else. This script
is how. It works on copies: the allowed files are copied into a checkout and committed there, so
git never writes one of his files, and nothing here ever changes the volume outside the checkout.

    python3 brain.py status     what differs from the last commit, and what is not pushed
    python3 brain.py diff       the same, line by line
    python3 brain.py commit --model NAME -m "Subject" -m "Why, in sentences."
    python3 brain.py push       sends the commits; refuses if the repository moved meanwhile
    python3 brain.py setup      makes the checkout, once

What is allowed in is a list, allowed.txt, at the top of the checkout. It is his to edit, and is
committed like anything else. One line names a file or a folder of the volume (memories/); a line
that starts with ! takes names out again (!*.lock). Nothing is allowed that no line names.

Four things hold whatever the list says, and the list cannot switch them off:

- Some places are never copied: keys, tokens, the routes' secrets, the conversation history, the
  databases, the checkout itself (NEVER, below).
- Only text of at most 1 MB is copied; a link is not followed. What is left out is named.
- A file that holds a secret stops the commit, and nothing is committed until it is out of the
  file or out of the list. A secret is: a known shape of key or token (SHAPES), or one of this
  volume's own secrets, which are read from where they are kept (SOURCES) and never printed.
  This is a net and not a proof: a secret of an unknown shape, kept in none of those places,
  passes. The list is the first protection, and the human reads the first import.
- A push checks every file and message it would send, again, also those committed with plain git.
  It never forces. If the repository has commits the checkout has not, it stops: rebase, and read
  what changed underneath before pushing, with or without a conflict.

The first push of files needs --first-import, which is the human's word after reading them.

A commit needs an explanation: a subject line, an empty line, and why. The script adds who wrote
it: the model (--model) and the harness.

Exit: 0 done or nothing to do, 1 refused (the reason is printed), 2 wrong use.

Environment, all optional: BRAIN_ROOT (the volume), BRAIN_CHECKOUT, BRAIN_KEYS (the folder of the
write key and known_hosts), BRAIN_URL, BRAIN_HARNESS (the harness line, else `hermes --version`).
"""
import argparse
import fcntl
import fnmatch
import glob
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import tempfile

REPO = "urmanac/chudmax-brain"
BRANCH = "brain"
ROOT = os.environ.get("BRAIN_ROOT", "/opt/data")
CHECKOUT = os.environ.get("BRAIN_CHECKOUT", os.path.join(ROOT, "repos", "chudmax-brain"))
KEYS = os.environ.get("BRAIN_KEYS", os.path.join(ROOT, "brain-write"))
URL = os.environ.get("BRAIN_URL", f"git@github.com:{REPO}.git")
HARNESS = os.environ.get("BRAIN_HARNESS")
NAME, EMAIL = "Hermes", "hermes@chudmax.invalid"       # the committer; who wrote it is in the message
LIST = "allowed.txt"
COPIES = "volume"                           # the folder of the checkout that holds the copies
LIMIT = 1_000_000                           # bytes; his own text is far below it
REMOTE = f"refs/remotes/origin/{BRANCH}"

# Never copied, whatever the list says. Matched against the path from the volume's top; a pattern
# without a slash is also matched against the file's own name, wherever it is.
NEVER = (".env*", "auth.json", "*.db", "*.db-wal", "*.db-shm", "*.sqlite*", ".hermes_history",
         "webhook_subscriptions.json", "gateway-connections.json", "cloud_install_accounts.json",
         "*id_ed25519*", "*id_rsa*", "*id_ecdsa*", "*.pem", "*.key", "known_hosts",
         "brain-write/*", "repo-read/*", "credentials/*", "shared/*", "pairing/*", "bot_relay/*",
         "sessions/*", "logs/*", "repos/*", "home/*", "cache/*", ".cache/*")

# Where this volume keeps its secrets: (files, deep). Read to know them, and for nothing else.
# deep: every long word with letters and digits in the file counts, not only named values.
SOURCES = ((".env*", True), ("auth.json", True), ("shared/*", True), ("credentials/*", True),
           ("pairing/*", True), ("bot_relay/*", True), ("brain-write/*", True),
           ("repo-read/id_*", True), ("repo-read/actions-token", True),
           ("webhook_subscriptions.json", False), ("gateway-connections.json", False),
           ("cloud_install_accounts.json", False), ("config.yaml", False))
PUBLIC = ("*.pub", "*.lock", "known_hosts")           # in those folders, and no secret

SHAPES = tuple((what, re.compile(shape)) for what, shape in (
    ("a private key", r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"),
    ("a GitHub token", r"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})"),
    ("a GitLab token", r"\bglpat-[A-Za-z0-9_\-]{20,}"),
    ("an API key", r"\bsk-[A-Za-z0-9_\-]{20,}"),
    ("a Slack token", r"\bxox[abprs]-[A-Za-z0-9\-]{10,}"),
    ("an AWS key", r"\bAKIA[0-9A-Z]{16}\b"),
    ("a Google key", r"\bAIza[0-9A-Za-z_\-]{35}"),
    ("a Telegram bot token", r"\b[0-9]{8,10}:[A-Za-z0-9_\-]{35}\b"),
    ("a signed token", r"\beyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"),
))
SECRET_NAME = re.compile(r"key|token|secret|passw|credential|authorization|bearer|cookie", re.I)
ALWAYS = re.compile(r"secret|passw", re.I)
NAMED = re.compile(r"""^\s*["']?([A-Za-z0-9_.\-]+)["']?\s*[:=]\s*(.*?)\s*,?\s*$""")
BEARER = re.compile(r"[Bb]earer\s+([A-Za-z0-9_\-.=+/~]{16,})")
WORD = re.compile(r"[A-Za-z0-9_\-+/.~]{32,}")


class Stop(Exception):
    """A refusal, in words for whoever ran this. Nothing is half done when it is raised."""


def blob(data):
    """git's name for these bytes."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def matches(path, patterns):
    name = path.rsplit("/", 1)[-1]
    return any(fnmatch.fnmatchcase(path, p) or ("/" not in p and fnmatch.fnmatchcase(name, p))
               for p in patterns)


def never(path):
    return ".git" in path.split("/") or matches(path, NEVER)


# --- the volume's own secrets ---------------------------------------------------------------

def worth(name, value):
    """Is the value saved under this name a secret worth looking for?"""
    if len(value) < 8 or any(c.isspace() for c in value) or "://" in value:
        return False
    if ALWAYS.search(name):
        return True
    return len(value) >= 16 and any(c.isdigit() for c in value) and any(c.isalpha() for c in value)


def secrets_in(text, deep):
    found = set()

    def walk(node, name=""):
        if isinstance(node, dict):
            for k, v in node.items():
                walk(v, str(k))
        elif isinstance(node, list):
            for v in node:
                walk(v, name)
        elif isinstance(node, str) and SECRET_NAME.search(name) and worth(name, node):
            found.add(node)

    try:
        walk(json.loads(text))
    except (ValueError, RecursionError):
        pass
    for line in text.splitlines():
        m = NAMED.match(line)
        if m and not line.lstrip().startswith("#") and SECRET_NAME.search(m.group(1)):
            value = m.group(2).strip("\"'")
            value = value[7:].strip() if value[:7].lower() == "bearer " else value
            if worth(m.group(1), value):
                found.add(value)
    found.update(BEARER.findall(text))
    if deep:
        found.update(w for w in WORD.findall(text)
                     if any(c.isdigit() for c in w) and any(c.isalpha() for c in w))
    return found


def known_secrets():
    """Every secret this volume keeps in the places of SOURCES. They are compared with and never
    printed. A place that is there and cannot be read stops the work: nothing could be called
    free of its secrets."""
    found = set()
    for pattern, deep in SOURCES:
        for path in sorted(glob.glob(os.path.join(glob.escape(ROOT), pattern))):
            rel = os.path.relpath(path, ROOT)
            if matches(rel, PUBLIC) or not os.path.isfile(path):
                continue
            try:
                with open(path, "rb") as f:
                    text = f.read().decode("utf-8", "replace")
            except FileNotFoundError:
                continue
            except OSError as e:
                raise Stop(f"{rel} could not be read ({type(e).__name__}), so nothing can be checked "
                           "for the secrets in it. Nothing was done.")
            found |= secrets_in(text, deep)
    return found


def finding(text, secrets):
    """What in this text is a secret, in words that do not repeat it; None when nothing is."""
    for what, shape in SHAPES:
        if shape.search(text):
            return what
    if any(s in text for s in secrets):
        return "one of this volume's own secrets"
    return None


def as_text(data):
    """The bytes as text, or None when they are not text."""
    if b"\0" in data:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


# --- the list, and what it lets in ----------------------------------------------------------

def rules(text):
    """(paths let in, patterns taken out, lines that cannot be used)."""
    ins, outs, bad = [], [], []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("!"):
            (outs if line[1:].strip() else bad).append(line[1:].strip() or line)
            continue
        path = line.rstrip("/")
        # A path from the root starts with an empty part, so it is refused here as well.
        if "\\" in path or "\0" in path or any(part in ("", ".", "..") for part in path.split("/")):
            bad.append(line[:80])
        else:
            ins.append(path)
    return ins, outs, bad


def under(path):
    """[(file at or under ROOT/path, as a path from ROOT; why it cannot be taken, or None)].
    No link is followed, at any depth: a path that leads through one is named and not read."""
    here = ROOT
    for part in path.split("/"):
        here = os.path.join(here, part)
        if os.path.islink(here):
            return [(path, "a link")]
    if not os.path.isdir(here):
        return [(path, None)] if os.path.lexists(here) else []
    out = []
    for folder, dirs, files in os.walk(here, followlinks=False):
        dirs.sort()
        out += [(os.path.relpath(os.path.join(folder, f), ROOT).replace(os.sep, "/"), None)
                for f in sorted(files)]
    return out


class Look:
    """What the list lets in today: files {path: bytes}; left {path: why it is left out};
    refused {path: the kind of secret in it}; bad: the list's lines that cannot be used."""

    def __init__(self):
        self.files, self.left, self.refused, self.bad, self.listed = {}, {}, {}, [], False


def look(listing=None):
    """Reads the volume and changes nothing. listing: a list to try, in place of the checkout's."""
    seen = Look()
    seen.listed = listing is not None
    if listing is None:
        try:
            with open(os.path.join(CHECKOUT, LIST), "rb") as f:
                listing = f.read().decode("utf-8", "replace")
            seen.listed = True
        except FileNotFoundError:
            listing = ""
    ins, outs, seen.bad = rules(listing)
    secrets = known_secrets()
    for start in ins:
        for path, why in under(start):
            if path in seen.files or path in seen.left or path in seen.refused or matches(path, outs):
                continue
            if why or never(path):
                seen.left[path] = why or "never allowed"
                continue
            full = os.path.join(ROOT, path)
            try:
                info = os.lstat(full)
                if not stat.S_ISREG(info.st_mode):
                    seen.left[path] = "a link" if stat.S_ISLNK(info.st_mode) else "not a file"
                    continue
                if info.st_size > LIMIT:
                    seen.left[path] = "over 1 MB"
                    continue
                with open(full, "rb") as f:
                    data = f.read(LIMIT + 1)
            except OSError:
                seen.left[path] = "could not be read"
                continue
            text = as_text(data)
            if len(data) > LIMIT or text is None:
                seen.left[path] = "over 1 MB" if len(data) > LIMIT else "not text"
                continue
            what = finding(text, secrets)
            if what:
                seen.refused[path] = what
            else:
                seen.files[path] = data
    what = finding(listing, secrets)
    if what:
        seen.refused[LIST] = what
    return seen


# --- git ----------------------------------------------------------------------------------

def git(*args, data=None, check=True, where=None):
    ssh = (f"ssh -i '{os.path.join(KEYS, 'id_ed25519')}' -o IdentitiesOnly=yes -o BatchMode=yes "
           f"-o UserKnownHostsFile='{os.path.join(KEYS, 'known_hosts')}' -o StrictHostKeyChecking=yes")
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_SSH_COMMAND=ssh, GIT_AUTHOR_NAME=NAME, GIT_AUTHOR_EMAIL=EMAIL,
               GIT_COMMITTER_NAME=NAME, GIT_COMMITTER_EMAIL=EMAIL)
    try:
        r = subprocess.run(["git", "-C", where or CHECKOUT, "-c", "core.quotepath=off", *args],
                           input=data, capture_output=True, env=env, timeout=300)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Stop(f"git {args[0]} did not run ({type(e).__name__}).")
    if check and r.returncode != 0:
        why = r.stderr.decode("utf-8", "replace").strip().splitlines()
        raise Stop(f"git {args[0]} failed: {why[-1][:200] if why else 'exit ' + str(r.returncode)}")
    return r


def started():
    return os.path.isdir(os.path.join(CHECKOUT, ".git"))


def need_checkout():
    if not started():
        raise Stop(f"There is no checkout at {CHECKOUT} yet. Make it once: python3 brain.py setup")


def head_tree():
    """{path: blob} of the last commit."""
    out = {}
    for entry in git("ls-tree", "-r", "-z", "HEAD").stdout.split(b"\0"):
        meta, _, path = entry.partition(b"\t")
        if path:
            out[path.decode("utf-8", "replace")] = meta.split()[2].decode()
    return out


def differences(seen):
    """[(path on the volume, 'new' | 'changed' | 'removed')]: what the list lets in, against the
    last commit. The list itself is among them."""
    have = head_tree()
    want = {f"{COPIES}/{path}": blob(data) for path, data in seen.files.items()}
    try:
        with open(os.path.join(CHECKOUT, LIST), "rb") as f:
            want[LIST] = blob(f.read())
    except FileNotFoundError:
        pass
    mine = {p: b for p, b in have.items() if p == LIST or p.startswith(COPIES + "/")}
    out = [(p, "new" if p not in mine else "changed") for p in want if mine.get(p) != want[p]]
    out += [(p, "removed") for p in mine if p not in want]
    return sorted((p[len(COPIES) + 1:] if p != LIST else p, how) for p, how in out)


def unpushed():
    """How many commits the checkout has that the repository, as last seen, has not."""
    if git("rev-parse", "--verify", "--quiet", REMOTE, check=False).returncode != 0:
        return int(git("rev-list", "--count", "HEAD").stdout)
    return int(git("rev-list", "--count", f"{REMOTE}..HEAD").stdout)


def put(path, data):
    """The whole file or none of it."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".brain.")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def stage(seen):
    """Makes the checkout's copies what the list lets in today, and puts all of it in git's index.
    Writes inside the checkout only."""
    top = os.path.join(CHECKOUT, COPIES)
    if os.path.islink(top):
        raise Stop(f"{top} is a link. The copies are not written through a link.")
    os.makedirs(top, exist_ok=True)
    inside = os.path.realpath(top)
    for folder, dirs, files in os.walk(top, followlinks=False):
        for name in files:
            full = os.path.join(folder, name)
            if os.path.relpath(full, top).replace(os.sep, "/") not in seen.files:
                os.unlink(full)
    for path, data in seen.files.items():
        full = os.path.join(top, path)
        folder = os.path.realpath(os.path.dirname(full))
        if folder != inside and not folder.startswith(inside + os.sep):
            raise Stop(f"{path} would be written outside the checkout.")
        try:
            with open(full, "rb") as f:
                same = f.read() == data
        except OSError:
            same = False
        if not same:
            put(full, data)
    git("add", "-A", ".")
    check_staged()


def check_staged():
    """The gate of a commit: everything that would be committed, wherever it came from."""
    secrets = known_secrets()
    names = git("diff", "--cached", "--name-only", "--diff-filter=d", "-z").stdout.split(b"\0")
    bad = {}
    for name in [n.decode("utf-8", "replace") for n in names if n]:
        data = git("cat-file", "blob", f":{name}").stdout
        what = judge(name, data, secrets)
        if what:
            bad[name] = what
    if bad:
        git("reset", "--quiet")
        raise Stop(refusal(bad))


def judge(name, data, secrets):
    """Why this file of the repository may not be committed or sent; None when it may."""
    if name.startswith(COPIES + "/") and never(name[len(COPIES) + 1:]):
        return "a place that is never allowed"
    text = as_text(data)
    if text is None or len(data) > LIMIT:
        return "not text, or over 1 MB"
    what = finding(text, secrets)
    return f"what looks like {what}" if what else None


def refusal(bad):
    names = "; ".join(f"{p} ({what})" for p, what in sorted(bad.items()))
    return (f"Refused, and nothing was committed or sent: {names}. Take it out of the file, or take the "
            f"file out of {LIST}.")


# --- the commands ---------------------------------------------------------------------------

def state():
    """For the brief and for status: None when there is no checkout yet, else
    {'changes': [(path, how)], 'refused': {path: what}, 'bad': [lines], 'left': {path: why},
     'unpushed': n, 'files': n, 'listed': bool}. Changes nothing."""
    if not started():
        return None
    seen = look()
    return {"changes": differences(seen), "refused": seen.refused, "bad": seen.bad, "left": seen.left,
            "unpushed": unpushed(), "files": len(seen.files), "listed": seen.listed}


def some(names, most=12):
    names = list(names)
    return ", ".join(names[:most]) + (f" and {len(names) - most} more" if len(names) > most else "")


def status():
    now = state()
    if now is None:
        need_checkout()
    lines = []
    if not now["listed"]:
        lines.append(f"- there is no {LIST} in the checkout yet, so nothing is allowed in. Write it at "
                     f"{os.path.join(CHECKOUT, LIST)}: one file or folder of the volume on a line.")
    if now["bad"]:
        lines.append(f"- {LIST} has lines that cannot be used: {some(repr(b) for b in now['bad'])}")
    if now["refused"]:
        lines.append("- " + refusal({p: f"what looks like {w}" for p, w in now["refused"].items()}))
    if now["changes"]:
        lines.append(f"- not committed, {len(now['changes'])} file(s): "
                     + some(f"{p} ({how})" for p, how in now["changes"]))
    if now["unpushed"]:
        lines.append(f"- committed and not pushed: {now['unpushed']} commit(s).")
    if now["left"]:
        kinds = {}
        for path, why in sorted(now["left"].items()):
            kinds.setdefault(why, []).append(path)
        lines.append(f"- left out, {len(now['left'])} file(s) the list names and this script does not copy: "
                     + "; ".join(f"{why}: {some(paths, 4)}" for why, paths in sorted(kinds.items())))
    head = f"What Hermes wrote, against his repository {REPO} (branch {BRANCH}):"
    if not (now["changes"] or now["unpushed"] or now["refused"] or now["bad"]) and now["listed"]:
        lines.insert(0, f"- everything {LIST} lets in is committed and pushed ({now['files']} file(s)).")
    return [head] + lines


def diff():
    need_checkout()
    seen = look()
    stop_if_refused(seen)
    stage(seen)
    return git("diff", "--cached", "--stat", "--patch").stdout.decode("utf-8", "replace").splitlines() \
        or ["Nothing differs from the last commit."]


def stop_if_refused(seen):
    if seen.refused:
        raise Stop(refusal({p: f"what looks like {w}" for p, w in seen.refused.items()}))
    if seen.bad:
        raise Stop(f"{LIST} has lines that cannot be used: {some(repr(b) for b in seen.bad)}. "
                   "Nothing was committed.")


def harness():
    if HARNESS:
        return HARNESS
    try:
        out = subprocess.run(["hermes", "--version"], capture_output=True, timeout=30).stdout.decode()
        m = re.match(r"Hermes Agent v[0-9A-Za-z.\-]+(?: \([0-9.]+\))?", out)
        return m.group(0) if m else "Hermes Agent"
    except (OSError, subprocess.TimeoutExpired, UnicodeDecodeError):
        return "Hermes Agent"


def commit(message, model):
    need_checkout()
    lines = message.strip().splitlines()
    if (len(lines) < 3 or not lines[0].strip() or len(lines[0]) > 72 or lines[1].strip()
            or not any(l.strip() for l in lines[2:])):
        raise Stop("A commit here needs an explanation: a subject line of at most 72 characters, an "
                   "empty line, and then why, in sentences. Nothing was committed.")
    if not model or len(model) > 80 or not model.isprintable():
        raise Stop("Say which model wrote this: --model NAME. Nothing was committed.")
    seen = look()
    stop_if_refused(seen)
    text = "\n".join(lines) + f"\n\nModel: {model}\nHarness: {harness()}\n"
    what = finding(text, known_secrets())
    if what:
        raise Stop(f"Refused: the message holds what looks like {what}. Nothing was committed.")
    stage(seen)
    if git("diff", "--cached", "--quiet", check=False).returncode == 0:
        return ["Nothing to commit: the last commit already has what the list lets in."]
    git("commit", "--quiet", "--no-verify", "-F", "-", data=text.encode())
    sha = git("rev-parse", "--short", "HEAD").stdout.decode().strip()
    return [f"Committed {sha}: {lines[0]}", f"Not pushed yet ({unpushed()} commit(s)): python3 brain.py push"]


def outgoing(remote):
    """Everything a push would send, checked again: {name: why not}."""
    secrets = known_secrets()
    bad = {}
    what = finding(git("log", "--format=%B", f"{remote}..HEAD").stdout.decode("utf-8", "replace"), secrets)
    if what:
        bad["a commit message"] = f"what looks like {what}"
    listed = [line.partition(" ")[::2] for line in
              git("rev-list", "--objects", f"{remote}..HEAD").stdout.decode("utf-8", "replace").splitlines()]
    kinds = git("cat-file", "--batch-check=%(objecttype)",
                data="".join(sha + "\n" for sha, _ in listed).encode()).stdout.decode().splitlines()
    for (sha, name), kind in zip(listed, kinds):
        if kind != "blob":
            continue
        why = judge(name, git("cat-file", "blob", sha).stdout, secrets)
        if why:
            bad[name or sha[:7]] = why
    return bad


def push(first=False):
    need_checkout()
    git("fetch", "--quiet", "origin", f"+refs/heads/{BRANCH}:{REMOTE}")
    remote = git("rev-parse", REMOTE).stdout.decode().strip()
    head = git("rev-parse", "HEAD").stdout.decode().strip()
    if head == remote:
        return ["Nothing to push: the repository has every commit of the checkout."]
    if git("merge-base", "--is-ancestor", remote, head, check=False).returncode != 0:
        raise Stop(f"Not pushed: {REPO} has commits this checkout does not have. Nothing is forced. In "
                   f"{CHECKOUT}: git rebase {REMOTE[5:]}, then read what changed underneath before "
                   "pushing again, whether or not git names a conflict.")
    bad = outgoing(remote)
    if bad:
        names = "; ".join(f"{p} ({what})" for p, what in sorted(bad.items()))
        raise Stop(f"Not pushed: the commits hold {names}. A later commit that takes it out is not enough, "
                   "the earlier one would be sent too: make these commits again without it.")
    if not git("ls-tree", remote).stdout.strip() and not first:
        raise Stop("Not pushed: this is the first import. The human reads it before it leaves the volume "
                   f"(in {CHECKOUT}: git show --stat HEAD). Then, at their word: "
                   "python3 brain.py push --first-import")
    git("push", "--quiet", "origin", f"HEAD:refs/heads/{BRANCH}")
    git("update-ref", REMOTE, head)
    count = git("rev-list", "--count", f"{remote}..{head}").stdout.decode().strip()
    return [f"Pushed {count} commit(s). {REPO} is at {head[:7]}."]


def setup():
    if started():
        return [f"The checkout is there: {CHECKOUT}"]
    if os.path.lexists(CHECKOUT):
        raise Stop(f"{CHECKOUT} is there and is not a checkout. Nothing was done.")
    os.makedirs(os.path.dirname(CHECKOUT), exist_ok=True)
    git("clone", "--quiet", "--branch", BRANCH, URL, CHECKOUT, where=os.path.dirname(CHECKOUT))
    return [f"Made the checkout {CHECKOUT} from {REPO} (branch {BRANCH}).",
            f"What is allowed in is the list {os.path.join(CHECKOUT, LIST)}."]


def main(argv):
    p = argparse.ArgumentParser(prog="brain.py", description="Hermes's own repository: see the docstring.")
    sub = p.add_subparsers(dest="do", required=True)
    for name in ("status", "diff", "setup"):
        sub.add_parser(name)
    c = sub.add_parser("commit")
    c.add_argument("--model", required=True)
    c.add_argument("-m", dest="message", action="append")
    c.add_argument("-F", dest="file")
    sub.add_parser("push").add_argument("--first-import", action="store_true")
    args = p.parse_args(argv)
    try:
        if args.do == "status":
            lines = status()
        else:
            os.makedirs(os.path.dirname(CHECKOUT), exist_ok=True)
            with open(CHECKOUT + ".lock", "w") as lock:
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except OSError:
                    raise Stop("Another run of brain.py is at work. Nothing was done.")
                if args.do == "commit":
                    if args.message:
                        message = "\n\n".join(args.message)
                    elif args.file:
                        with open(args.file, encoding="utf-8", errors="replace") as f:
                            message = f.read()
                    else:
                        message = sys.stdin.read()
                    lines = commit(message, args.model)
                else:
                    lines = {"diff": diff, "setup": setup, "push": lambda: push(args.first_import)}[args.do]()
    except Stop as e:
        print(e)
        return 1
    except OSError as e:
        print(f"brain.py stopped: {type(e).__name__}: {e}")
        return 1
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
