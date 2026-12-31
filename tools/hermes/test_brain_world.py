"""A volume, a checkout and a repository for brain.py, with real git and no network: the
repository is a bare one in a temporary folder. Not a test itself; the test files share it. Its
name starts with test_ so that it is not taken for one of Hermes's scripts."""
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import brain  # noqa: E402

ENV = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0",
           GIT_AUTHOR_NAME="somebody", GIT_AUTHOR_EMAIL="somebody@example.invalid",
           GIT_COMMITTER_NAME="somebody", GIT_COMMITTER_EMAIL="somebody@example.invalid")


def git(where, *args, data=None):
    r = subprocess.run(["git", "-C", where, *args], input=data, capture_output=True, env=ENV)
    if r.returncode != 0:
        raise AssertionError(f"git {' '.join(args)}: {r.stderr.decode()}")
    return r.stdout


def shaped():
    """One text of each shape brain.py knows as a key or token. They are put together here, so
    that this file holds none of them."""
    a, n = "Ab1" * 20, "1234567890"
    return {
        "a private key": "-----BEGIN OPENSSH " + "PRIVATE KEY-----\n" + a,
        "a GitHub token": "gh" + "p_" + a[:36],
        "a GitLab token": "gl" + "pat-" + a[:24],
        "an API key": "s" + "k-" + a[:40],
        "a Slack token": "xo" + "xb-" + n + "-" + a[:20],
        "an AWS key": "AK" + "IA" + "ABCDEFGHIJKLMNOP",
        "a Google key": "AI" + "za" + a[:35],
        "a Telegram bot token": n[:9] + ":" + a[:35],
        "a signed token": "ey" + "J" + a[:20] + "." + "ey" + "J" + a[:20] + "." + a[:20],
    }


class World:
    """root: the volume. checkout: root/repos/chudmax-brain. remote: the repository, which starts
    with one empty commit on the branch brain, as the real one did."""

    MODEL = "a-model-1"

    def __init__(self, checkout=True):
        self.top = tempfile.mkdtemp()
        self.root = os.path.join(self.top, "volume")
        self.remote = os.path.join(self.top, "remote.git")
        self.checkout = os.path.join(self.root, "repos", "chudmax-brain")
        os.makedirs(os.path.join(self.root, "brain-write"))
        subprocess.run(["git", "init", "--quiet", "--bare", "--initial-branch", brain.BRANCH, self.remote],
                       check=True, env=ENV)
        seed = self.clone("seed")
        git(seed, "commit", "--quiet", "--allow-empty", "-m", "the empty first commit")
        git(seed, "push", "--quiet", "origin", f"HEAD:refs/heads/{brain.BRANCH}")
        self.places = mock.patch.multiple(
            brain, ROOT=self.root, CHECKOUT=self.checkout, KEYS=os.path.join(self.root, "brain-write"),
            URL=self.remote, HARNESS="Hermes Agent v0.0.0 (a test)")
        self.secrets = []
        if checkout:
            code, said = self.run("setup")
            assert code == 0, said

    def close(self):
        shutil.rmtree(self.top, ignore_errors=True)

    def clone(self, name):
        """Another checkout of the repository: somebody else who writes it."""
        where = os.path.join(self.top, name)
        if not os.path.isdir(where):
            subprocess.run(["git", "clone", "--quiet", self.remote, where], check=True, env=ENV,
                           capture_output=True)
        return where

    # the volume
    def write(self, path, data, top=None):
        full = os.path.join(top or self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as f:
            f.write(data if isinstance(data, bytes) else data.encode())

    def remove(self, path):
        os.unlink(os.path.join(self.root, path))

    def allow(self, *lines):
        self.write(brain.LIST, "\n".join(lines) + "\n", top=self.checkout)

    def keep_secrets(self):
        """Puts secrets where a volume keeps them, and returns them."""
        s = {"env": "Zx9" * 9, "route": "r0ute-Secret!", "access": "Qw7" * 11, "config": "Cf5" * 8,
             "key": "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtz"}
        self.write(".env", f"# the settings\nNAME=hermes\nTELEGRAM_BOT_TOKEN={s['env']}\n")
        self.write("webhook_subscriptions.json", json.dumps(
            {"a-route": {"prompt": "say hello", "secret": s["route"], "script": "x.py"}}))
        self.write("auth.json", json.dumps({"providers": {"one": {"access_token": s["access"]}}}))
        self.write("config.yaml", f"model: a-model\nmcp:\n  api_key: \"{s['config']}\"\n")
        self.write("brain-write/id_ed25519", "-----BEGIN OPENSSH " + f"PRIVATE KEY-----\n{s['key']}\n")
        self.secrets = sorted(s.values())
        return s

    def volume(self):
        """Everything on the volume outside the checkout: {path: bytes, or the link's target}."""
        out = {}
        for folder, dirs, files in os.walk(self.root):
            if folder == os.path.join(self.root, "repos"):
                dirs[:] = [d for d in dirs if d != "chudmax-brain"]
                files = [f for f in files if f != "chudmax-brain.lock"]
            for name in files + [d for d in dirs if os.path.islink(os.path.join(folder, d))]:
                full = os.path.join(folder, name)
                rel = os.path.relpath(full, self.root)
                if os.path.islink(full):
                    out[rel] = "-> " + os.readlink(full)
                else:
                    with open(full, "rb") as f:
                        out[rel] = f.read()
        return out

    # brain.py
    def run(self, *argv, stdin=""):
        """(exit code, everything it printed)."""
        out = io.StringIO()
        with self.places, contextlib.redirect_stdout(out), contextlib.redirect_stderr(out), \
                mock.patch("sys.stdin", io.StringIO(stdin)):
            try:
                code = brain.main(list(argv))
            except SystemExit as e:             # argparse, on wrong use
                code = e.code
        return code, out.getvalue()

    def commit(self, subject="A change", why="Because it changed."):
        return self.run("commit", "--model", self.MODEL, "-m", subject, "-m", why)

    # the repository
    def tip(self):
        return git(self.remote, "rev-parse", brain.BRANCH).decode().strip()

    def sent(self):
        """{path: bytes} at the repository's newest commit."""
        out = {}
        for entry in git(self.remote, "ls-tree", "-r", "-z", brain.BRANCH).split(b"\0"):
            meta, _, path = entry.partition(b"\t")
            if path:
                out[path.decode()] = git(self.remote, "cat-file", "blob", meta.split()[2].decode())
        return out

    def ever_sent(self):
        """Every file and every message the repository holds, in any commit: bytes, joined."""
        out = [git(self.remote, "log", "--all", "--format=%B")]
        for line in git(self.remote, "rev-list", "--all", "--objects").decode().splitlines():
            sha = line.split(" ", 1)[0]
            if git(self.remote, "cat-file", "-t", sha).strip() == b"blob":
                out.append(git(self.remote, "cat-file", "blob", sha))
        return b"\n".join(out)

    def somebody_else_pushes(self, name="NOTE.md", data="from elsewhere\n"):
        other = self.clone("other")
        git(other, "pull", "--quiet", "origin", brain.BRANCH)
        self.write(name, data, top=other)
        git(other, "add", "-A")
        git(other, "commit", "--quiet", "-m", "a commit from elsewhere")
        git(other, "push", "--quiet", "origin", f"HEAD:refs/heads/{brain.BRANCH}")
        return self.tip()
