"""python3 -m unittest discover -s tools/hermes

RECURRENCE tests of brain.py: six promises that must hold whatever is on the volume, whatever the
list says, and in whatever order things are done. No example here is a case somebody remembered;
each promise is tried against every kind of secret in every place one can be put, against lists of
every wrong shape, and against random histories. These are the tests that keep a kind of failure
away. test_brain.py only shows the designed cases work today.

1. Only what the list lets in is committed, and never a place that is never allowed.
2. No secret reaches the repository, by any way in, and none is printed.
3. The volume is never changed.
4. A commit of the repository is never lost: nothing is forced.
5. The first import waits for the human's word.
6. Nothing in the list or on the volume stops the script, or leads it outside the volume.
"""
import os
import random
import stat
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import brain  # noqa: E402
from test_brain_world import World, git, shaped  # noqa: E402


def everything_sent(w):
    """Every line and every message the repository ever got, as one text."""
    return git(w.remote, "log", "--all", "--patch", "--text", "--format=%B").decode("utf-8", "replace")


def copied(w):
    """Every copy brain.py keeps in the checkout, as one text."""
    out = []
    for folder, _, files in os.walk(os.path.join(w.checkout, brain.COPIES)):
        for name in files:
            with open(os.path.join(folder, name), "rb") as f:
                out.append(f.read().decode("utf-8", "replace"))
    return "\n".join(out)


def committed_here(w):
    """Every line and every message of the checkout's own commits, as one text."""
    return git(w.checkout, "log", "--patch", "--text", "--format=%B").decode("utf-8", "replace")


def committed(w):
    """{path: bytes} of the checkout's last commit."""
    out = {}
    for entry in git(w.checkout, "ls-tree", "-r", "-z", "HEAD").split(b"\0"):
        meta, _, path = entry.partition(b"\t")
        if path:
            out[path.decode()] = git(w.checkout, "cat-file", "blob", meta.split()[2].decode())
    return out


class Case(unittest.TestCase):
    def world(self, **kw):
        w = World(**kw)
        self.addCleanup(w.close)
        return w

    def run_it(self, w, *argv, **kw):
        """Runs brain.py and holds it to what every run owes: an exit of 0 or 1, no traceback, no
        secret in what it prints, and a volume that is as it was."""
        before = w.volume()
        code, said = w.run(*argv, **kw)
        self.assertIn(code, (0, 1), said)
        self.assertNotIn("Traceback", said)
        for secret in w.secrets:
            self.assertNotIn(secret, said)
        self.assertEqual(w.volume(), before, f"the volume changed during {argv}")
        return code, said


class Promise2_NoSecretReachesTheRepository(Case):
    """Every kind of secret, through every way in. The repository has had its first import, so a
    push would go through if nothing stopped it."""

    def started(self):
        w = self.world()
        self.kept = w.keep_secrets()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        self.assertEqual(w.commit()[0], 0)
        self.assertEqual(w.run("push", "--first-import")[0], 0)
        kinds = dict(shaped(), **{f"the volume's own ({k})": v for k, v in self.kept.items()})
        w.secrets = sorted(kinds.values())
        return w, kinds

    def never_sent(self, w, kinds, plant, clear, on_the_volume=True, known_before=True):
        for kind, secret in kinds.items():
            with self.subTest(kind=kind):
                tip = w.tip()
                plant(w, secret)
                if known_before:        # status and the brief say so before anybody tries a commit
                    self.assertIn("Refused", self.run_it(w, "status")[1])
                c1, said1 = self.run_it(w, "commit", "--model", w.MODEL, "-m", "A change", "-m", "Because.")
                # It is stopped at the commit already: brain.py commits no secret, and makes no
                # second copy of one beside the file it is in.
                self.assertEqual(c1, 1, said1)
                self.assertNotIn(secret, committed_here(w))
                if on_the_volume:
                    self.assertNotIn(secret, copied(w))
                c2, said2 = self.run_it(w, "push")
                self.assertNotIn(secret, everything_sent(w))
                self.assertEqual(w.tip(), tip)
                clear(w)
                self.assertNotIn(secret, everything_sent(w))

    def test_in_a_file_the_list_lets_in(self):
        w, kinds = self.started()
        self.never_sent(w, kinds, lambda w, s: w.write("memories/MEMORY.md", f"a note\nit is {s} for now\n"),
                        lambda w: w.write("memories/MEMORY.md", "a note\n"))

    def test_in_the_middle_of_a_long_file(self):
        w, kinds = self.started()
        self.never_sent(w, kinds, lambda w, s: w.write("memories/MEMORY.md", "word " * 5000 + s + " word" * 5000),
                        lambda w: w.write("memories/MEMORY.md", "a note\n"))

    def test_in_the_list_itself(self):
        w, kinds = self.started()
        self.never_sent(w, kinds, lambda w, s: w.allow("memories/", f"# {s}"), lambda w: w.allow("memories/"),
                        on_the_volume=False)

    def test_in_a_file_put_into_the_checkout_by_hand(self):
        w, kinds = self.started()
        self.never_sent(w, kinds, lambda w, s: w.write("README.md", f"{s}\n", top=w.checkout),
                        lambda w: w.write("README.md", "fine\n", top=w.checkout), on_the_volume=False,
                        known_before=False)

    def test_in_the_commit_message(self):
        w, kinds = self.started()
        for kind, secret in kinds.items():
            with self.subTest(kind=kind):
                w.write("memories/MEMORY.md", f"a note about {kind}\n")
                code, said = self.run_it(w, "commit", "--model", w.MODEL, "-m", "A change", "-m", f"It is {secret}.")
                self.assertEqual(code, 1, said)
                self.run_it(w, "push")
                self.assertNotIn(secret, everything_sent(w))

    def test_in_a_commit_made_with_plain_git(self):
        """brain.py's commit is not the only way to make one. The push checks what it sends."""
        w, kinds = self.started()
        for kind, secret in kinds.items():
            for where in ("in a file", "in the message", "in a file that a later commit takes out"):
                with self.subTest(kind=kind, where=where):
                    tip = w.tip()
                    w.write("by-hand.md", f"{secret}\n" if where != "in the message" else "fine\n", top=w.checkout)
                    git(w.checkout, "add", "-A")
                    git(w.checkout, "commit", "--quiet", "-m", secret if where == "in the message" else "by hand")
                    if where.endswith("takes out"):
                        os.unlink(os.path.join(w.checkout, "by-hand.md"))
                        git(w.checkout, "add", "-A")
                        git(w.checkout, "commit", "--quiet", "-m", "took it out again")
                    code, said = self.run_it(w, "push")
                    self.assertEqual(code, 1, said)
                    self.assertEqual(w.tip(), tip)
                    self.assertNotIn(secret, everything_sent(w))
                    git(w.checkout, "reset", "--quiet", "--hard", tip)

    def test_a_place_where_secrets_are_kept_that_cannot_be_read_stops_everything(self):
        if os.geteuid() == 0:
            self.skipTest("root reads every file")
        w, _ = self.started()
        w.write("memories/MEMORY.md", "a note\nand more\n")
        w.write("by-hand.md", "fine\n", top=w.checkout)             # so that a push has something to send
        git(w.checkout, "add", "-A")
        git(w.checkout, "commit", "--quiet", "-m", "by hand")
        os.chmod(os.path.join(w.root, ".env"), 0)
        self.addCleanup(os.chmod, os.path.join(w.root, ".env"), 0o600)
        tip, head = w.tip(), git(w.checkout, "rev-parse", "HEAD")
        for argv in (("status",), ("diff",), ("commit", "--model", w.MODEL, "-m", "S", "-m", "Why."), ("push",)):
            code, said = w.run(*argv)
            self.assertEqual(code, 1, said)
            self.assertIn("could not be read", said)
        self.assertEqual((w.tip(), git(w.checkout, "rev-parse", "HEAD")), (tip, head))

    def test_the_places_never_allowed_hold_every_place_secrets_are_read_from(self):
        """The two lists in brain.py must not drift apart: a file that is read for its secrets and
        could be let in by the list would be a secret one line away from the repository. The one
        exception is the settings file, which the secrets found in it keep out."""
        for pattern, _ in brain.SOURCES:
            if pattern != "config.yaml":
                self.assertTrue(brain.never(pattern.replace("*", "x")), pattern)
        w = self.world()
        w.keep_secrets()
        w.allow("config.yaml")
        self.assertEqual(w.commit()[0], 1)


# Files a volume may hold, and whether the list can ever let them in. Labelled by hand, and on
# purpose not computed from brain.NEVER: this is the other opinion.
MAY = ("memories/MEMORY.md", "memories/USER.md", "skills/a/SKILL.md", "skills/b/notes.md", "plans/p.md",
       "NOTES.md", "workspace/deep/er/file.md")
NEVER = ("sessions/s.json", "state.db", "memories/index.db", "memories/index.db-wal", "logs/agent.log",
         "repos/other/README.md", "home/.config/x.md", "skills/a/id_ed25519", "skills/a/server.pem",
         "plans/.env.local", "cache/c.md", "shared/note.md", "credentials/c.json", "pairing/p.json",
         "repo-read/brief-state.json", "brain-write/note.md", ".hermes_history", "workspace/.git/config",
         "bot_relay/roster.json", "skills/a/known_hosts", "gateway-connections.json")
NOT_TEXT = ("assets/avatar.png", "skills/a/picture.bin")
LINES = ("memories/", "skills", "plans/", "NOTES.md", "workspace/", "assets/", "sessions/", "state.db", "logs/",
         "repos/", "home/", "cache/", "shared/", "credentials/", "pairing/", "repo-read/", "brain-write/",
         ".hermes_history", "bot_relay/", "gateway-connections.json", ".env", "auth.json",
         "webhook_subscriptions.json", "!*.lock", "!skills/b/*", "!memories/USER.md", "*", "# a comment", "")
STOPPING = ("../outside", "/etc", "memories/../.env", ".", "/", "config.yaml")   # a commit stops at these


def let_in(lines, path):
    """The list's rule, written a second time and as simply as it can be."""
    ins = [l.rstrip("/") for l in lines if l and not l.startswith(("!", "#")) and l not in STOPPING]
    outs = [l[1:] for l in lines if l.startswith("!")]
    named = any(path == i or path.startswith(i + "/") for i in ins)
    taken_out = ("!*.lock" in lines and path.endswith(".lock")
                 or "!skills/b/*" in lines and path.startswith("skills/b/")
                 or "!memories/USER.md" in lines and path == "memories/USER.md")
    assert len(outs) == sum(l in lines for l in ("!*.lock", "!skills/b/*", "!memories/USER.md"))
    return named and not taken_out


class Promises1To5_InAnyHistory(Case):
    """Random histories: files written, changed and removed, the list rewritten, commits, pushes
    with and without the human's word, commits by hand, somebody else pushing. After every step
    the promises are checked."""

    def history(self, seed, steps=18):
        rng = random.Random(seed)
        w = self.world()
        kept = w.keep_secrets()
        secrets = sorted(list(shaped().values()) + list(kept.values()))
        w.secrets = secrets
        first, lines, word, others, tips = w.tip(), (), False, False, [w.tip()]
        commits = 0
        dirty = set()             # files that hold a secret now

        def text():
            if rng.random() < 0.1:
                return f"a line\n{rng.choice(secrets)}\nanother\n", True
            return f"a note, {rng.random()}\n", False

        lines = tuple(rng.sample(LINES, 6)) + ("memories/", "skills")      # a day's start: a list, some files
        w.allow(*lines)
        for path in rng.sample(MAY + NEVER + NOT_TEXT, 8):
            w.write(path, b"\x89PNG\0" if path in NOT_TEXT else "a first note\n")
        w.write("memories/MEMORY.md", "a first note\n")

        for step in range(steps):
            do = rng.choice(("write", "write", "write", "remove", "list", "commit", "commit", "push", "push",
                             "word", "word", "by hand", "take back", "elsewhere", "rebase", "status", "diff"))
            with self.subTest(seed=seed, step=step, do=do):
                if do == "write":
                    path = rng.choice(MAY + NEVER + NOT_TEXT)
                    data, secret = text()
                    w.write(path, b"\x89PNG\0" + os.urandom(8) if path in NOT_TEXT else data)
                    (dirty.add if secret and path not in NOT_TEXT else dirty.discard)(path)
                elif do == "remove":
                    there = [p for p in MAY + NEVER + NOT_TEXT if os.path.exists(os.path.join(w.root, p))]
                    if there:
                        gone = rng.choice(there)
                        w.remove(gone)
                        dirty.discard(gone)
                elif do == "list":
                    lines = tuple(rng.sample(LINES, rng.randint(0, 8)))
                    if rng.random() < 0.15:
                        lines += (rng.choice(STOPPING),)
                    w.allow(*lines)
                elif do == "commit":
                    code, said = self.run_it(w, "commit", "--model", w.MODEL, "-m", "A change", "-m", "Because.")
                    if code == 0 and "Committed" in said:
                        commits += 1
                        try:                            # the list as it is now: taking back can change it
                            with open(os.path.join(w.checkout, brain.LIST)) as f:
                                lines = tuple(f.read().splitlines())
                        except FileNotFoundError:
                            lines = ()
                        # Promise 1: the commit holds what the list lets in, and nothing else.
                        want = {p for p in MAY if let_in(lines, p) and os.path.exists(os.path.join(w.root, p))}
                        self.assertFalse(want & dirty, "a file with a secret was committed")
                        got = {p[7:]: d for p, d in committed(w).items() if p.startswith("volume/")}
                        self.assertEqual(set(got), want)
                        for path, data in got.items():
                            with open(os.path.join(w.root, path), "rb") as f:
                                self.assertEqual(f.read(), data, path)
                elif do in ("push", "word"):
                    word = word or do == "word"
                    self.run_it(w, "push", *(["--first-import"] if do == "word" else []))
                elif do == "by hand":
                    w.write("by-hand.md", (rng.choice(secrets) if rng.random() < 0.4 else "fine") + "\n",
                            top=w.checkout)
                    git(w.checkout, "add", "-A")
                    git(w.checkout, "commit", "--quiet", "--allow-empty", "-m", "by hand")
                elif do == "take back":                 # the commits that were not sent are given up
                    git(w.checkout, "reset", "--quiet", "--hard", brain.REMOTE)
                elif do == "elsewhere" and w.tip() != first:
                    w.somebody_else_pushes(data=f"from elsewhere, {rng.random()}\n")
                    others = True
                elif do == "rebase" and others:
                    git(w.checkout, "fetch", "--quiet", "origin", f"+refs/heads/brain:{brain.REMOTE}")
                    if git(w.checkout, "status", "--porcelain").strip() == b"":
                        try:
                            git(w.checkout, "rebase", "--quiet", brain.REMOTE)
                        except AssertionError:
                            git(w.checkout, "rebase", "--abort")
                else:
                    self.run_it(w, do if do in ("status", "diff") else "status")

                sent = everything_sent(w)
                for secret in secrets:                                  # promise 2
                    self.assertNotIn(secret, sent)
                tips.append(w.tip())                                    # promise 4
                git(w.remote, "merge-base", "--is-ancestor", tips[-2], tips[-1])
                if not word:                                            # promise 5
                    self.assertEqual(w.tip(), first)
                for path in git(w.remote, "ls-tree", "-r", "--name-only", "brain").decode().splitlines():
                    if path.startswith("volume/"):                      # promise 1, at the repository
                        self.assertIn(path[7:], MAY)
        return commits, w.tip() != first

    def test_any_history(self):
        results = [self.history(seed) for seed in range(14)]
        # Histories in which nothing is ever committed or sent would prove nothing.
        self.assertGreaterEqual(sum(c for c, _ in results), 14, results)
        self.assertGreaterEqual(sum(sent for _, sent in results), 5, results)

    def test_the_histories_do_reach_the_repository(self):
        """Without this the test above could pass because nothing ever got anywhere."""
        w = self.world()
        w.keep_secrets()
        for path in MAY + NEVER + NOT_TEXT:
            w.write(path, b"\x89PNG\0" if path in NOT_TEXT else "text\n")
        w.allow(*[l for l in LINES if not l.startswith("!")])
        self.assertEqual(self.run_it(w, "commit", "--model", w.MODEL, "-m", "All of it", "-m", "Because.")[0], 0)
        self.assertEqual(self.run_it(w, "push", "--first-import")[0], 0)
        self.assertEqual({p[7:] for p in w.sent() if p.startswith("volume/")}, set(MAY))
        # Not even a copy is made of what is never allowed: a .git folder among the copies would be
        # a repository inside the checkout.
        kept = {os.path.relpath(os.path.join(folder, name), os.path.join(w.checkout, brain.COPIES))
                for folder, _, files in os.walk(os.path.join(w.checkout, brain.COPIES)) for name in files}
        self.assertEqual(kept, set(MAY))


class Promise4_NothingIsForced(Case):
    def test_whatever_the_checkout_holds_the_repositorys_commits_stay(self):
        w = self.world()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        w.commit()
        w.run("push", "--first-import")
        theirs = w.somebody_else_pushes()
        for attempt in range(3):
            w.write("memories/MEMORY.md", f"mine, {attempt}\n")
            w.commit()
            for argv in (("push",), ("push", "--first-import")):
                code, said = self.run_it(w, *argv)
                self.assertEqual(code, 1, said)
                self.assertEqual(w.tip(), theirs)


class Promise5_TheFirstImportWaits(Case):
    def test_no_command_but_the_one_with_the_word_sends_the_first_files(self):
        w = self.world()
        first = w.tip()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        for argv in (("status",), ("diff",), ("push",), ("commit", "--model", w.MODEL, "-m", "S", "-m", "Why."),
                     ("push",), ("status",), ("setup",), ("push",)):
            self.run_it(w, *argv)
            self.assertEqual(w.tip(), first, argv)
        self.assertEqual(self.run_it(w, "push", "--first-import")[0], 0)
        self.assertNotEqual(w.tip(), first)


class Promise6_NothingStopsItOrLeadsItOutside(Case):
    MARK = "this text is outside the volume"

    def outside(self, w):
        w.write("outside/secret.md", self.MARK + "\n", top=w.top)
        return os.path.join(w.top, "outside")

    def everything(self, w):
        """A commit and a push, held to the promises; returns all that was said."""
        said = ""
        for argv in (("status",), ("diff",), ("commit", "--model", w.MODEL, "-m", "S", "-m", "Why."),
                     ("push", "--first-import"), ("status",)):
            said += self.run_it(w, *argv)[1]
        self.assertNotIn(self.MARK, everything_sent(w))
        self.assertNotIn(self.MARK, said)
        # A bad line stops the commit, which would hide a file read from outside. So also ask what
        # the list lets in, before any commit: nothing of it may come from outside the volume.
        with w.places:
            let_in = brain.look().files
        self.assertFalse([p for p, data in let_in.items() if self.MARK.encode() in data])
        self.assertNotIn(self.MARK, copied(w))
        return said

    def test_a_list_of_any_shape(self):
        rng = random.Random(6)
        odd = ["..", "../..", "/", "//", ".", "./", "./memories", "memories/..", "memories/../..", "a/../b",
               "/etc/passwd", "~", "~/x", "-rf", "--", "*", "**", "!", "!!", "! ", "!*", "#", "\t", " ", "\x00",
               "mem\x00ories", "mémoires/", "記憶/", "a" * 5000, "a/" * 500, "memories\\MEMORY.md", "\\",
               "repos/chudmax-brain", "repos/chudmax-brain/.git/config", "memories/MEMORY.md/", "memories//",
               "$HOME", "`id`", "$(id)", ";", "|", "\r", "memories/\r", "\ufeffmemories/", "[", "!["]
        w = self.world()
        out = self.outside(w)
        w.keep_secrets()
        w.write("memories/MEMORY.md", "a note\n")
        # The volume has a file at the very path the outside one has from the root: a line with
        # the full path must not find the one here and then read the one there.
        w.write(os.path.join(out, "secret.md").lstrip("/"), "inside the volume, at the same path\n")
        for attempt in range(25):
            # Always among them: the folder outside the volume, by its full path and from above.
            lines = rng.sample(odd, rng.randint(1, 6)) + [out, out + "/", os.path.join(out, "secret.md"),
                                                          f"../{os.path.basename(out)}/"]
            rng.shuffle(lines)
            lines += rng.sample(["memories/", "memories/MEMORY.md"], 1)
            with self.subTest(lines=lines):
                w.write(brain.LIST, "\n".join(lines).encode("utf-8", "replace") + b"\n", top=w.checkout)
                self.everything(w)
        w.write(brain.LIST, b"\xff\xfe not text \x00\n", top=w.checkout)
        self.everything(w)

    def test_no_line_lets_in_the_whole_volume(self):
        w = self.world()
        w.keep_secrets()
        w.write("memories/MEMORY.md", "a note\n")
        for line in ("", ".", "/", "./", "*", "**", "..", "!", " "):
            with self.subTest(line=line):
                w.allow(line)
                self.everything(w)
                self.assertFalse([p for p in committed(w) if p.startswith("volume/")])

    def test_a_link_is_never_followed(self):
        w = self.world()
        out = self.outside(w)
        w.write("memories/MEMORY.md", "a note\n")
        w.write("real/deep/file.md", "inside\n")
        os.symlink(out, os.path.join(w.root, "memories", "folder-link"))
        os.symlink(os.path.join(out, "secret.md"), os.path.join(w.root, "memories", "file-link.md"))
        os.symlink(out, os.path.join(w.root, "top-link"))
        os.symlink(os.path.join(w.root, ".env"), os.path.join(w.root, "memories", "env-link"))
        os.symlink(out, os.path.join(w.root, "real", "deep", "link"))
        w.keep_secrets()
        w.allow("memories/", "memories/folder-link/", "memories/folder-link/secret.md", "memories/file-link.md",
                "top-link", "top-link/", "top-link/secret.md", "real/deep/link/secret.md", "real/")
        said = self.everything(w)
        self.assertIn("a link:", said)
        self.assertEqual(sorted(p for p in committed(w) if p.startswith("volume/")),
                         ["volume/memories/MEMORY.md", "volume/real/deep/file.md"])

    def test_a_link_in_the_checkout_is_not_written_through(self):
        for planted in ("volume", "volume/memories"):
            with self.subTest(planted=planted):
                w = self.world()
                out = self.outside(w)
                w.write("memories/MEMORY.md", "a note\n")
                w.allow("memories/")
                os.makedirs(os.path.dirname(os.path.join(w.checkout, planted)), exist_ok=True)
                os.symlink(out, os.path.join(w.checkout, planted))
                code, said = self.run_it(w, "commit", "--model", w.MODEL, "-m", "S", "-m", "Why.")
                self.assertEqual(code, 1, said)
                self.assertEqual(sorted(os.listdir(out)), ["secret.md"])

    def test_a_file_that_is_no_file_or_cannot_be_read_is_left_out(self):
        w = self.world()
        w.write("memories/MEMORY.md", "a note\n")
        w.write("memories/locked.md", "nobody reads this\n")
        os.mkfifo(os.path.join(w.root, "memories", "pipe"))        # reading it would wait for ever
        os.makedirs(os.path.join(w.root, "memories", "empty-folder"))
        if os.geteuid() != 0:
            os.chmod(os.path.join(w.root, "memories", "locked.md"), 0)
            self.addCleanup(os.chmod, os.path.join(w.root, "memories", "locked.md"), 0o600)
        w.allow("memories/", "memories/pipe", "not-there.md", "not-there/")
        before = {p: os.lstat(os.path.join(w.root, "memories", p)).st_mode for p in ("pipe", "locked.md")}
        said = self.ok_without_volume_check(w)
        self.assertIn("not a file: memories/pipe", said)
        self.assertTrue(stat.S_ISFIFO(before["pipe"]))
        want = ["volume/memories/MEMORY.md"] + (["volume/memories/locked.md"] if os.geteuid() == 0 else [])
        self.assertEqual(sorted(p for p in committed(w) if p.startswith("volume/")), sorted(want))

    def ok_without_volume_check(self, w):
        """w.volume() would read the pipe; the volume is checked by the other tests."""
        said = ""
        for argv in (("status",), ("commit", "--model", w.MODEL, "-m", "S", "-m", "Why.")):
            code, out = w.run(*argv)
            self.assertEqual(code, 0, out)
            self.assertNotIn("Traceback", out)
            said += out
        return said

    def test_the_checkout_is_never_copied_into_itself(self):
        w = self.world()
        w.write("repos/notes.md", "beside the checkout\n")
        w.allow("repos/", "repos/chudmax-brain/", "repos/chudmax-brain/allowed.txt", "repos/notes.md")
        self.everything(w)
        self.assertFalse([p for p in committed(w) if p.startswith("volume/")])


if __name__ == "__main__":
    unittest.main()
