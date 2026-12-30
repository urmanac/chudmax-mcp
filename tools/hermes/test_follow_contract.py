"""python3 -m unittest discover -s tools/hermes

RECURRENCE tests of follow_main.py: five promises that must hold whatever main, Hermes and GitHub
do, in whatever order. No example here is a case somebody remembered; each promise is tried
against answers of every wrong shape and against many random histories. These are the tests that
keep a kind of failure away. test_follow_main.py only shows the designed cases work today.

1. What was changed or removed on the volume is never overwritten and never put back.
2. Nothing is installed from a commit whose tests did not pass; no answer of GitHub's but one
   counts as a pass.
3. Nothing outside the job's control stops it: not GitHub's answer, not its own record, not a
   file on the volume.
4. Left to itself, the volume becomes main's, and a thing is said once.
5. The gate is real: the workflow the job asks about runs these tests on every commit of main,
   and every script has a test.
"""
import os
import random
import re
import sys
import unittest
from unittest import mock  # noqa: F401

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import follow_main as follow  # noqa: E402
from test_follow_world import World, run_of  # noqa: E402

NAMES = ("daily_brief.py", "follow_main.py", "upstream_event.py", "version_note.py")
SHA = "0123456789abcdef0123456789abcdef01234567"


def not_a_pass(commit=SHA):
    """Answers of GitHub's that must not count as "the tests passed on this commit"."""
    good = run_of(commit)
    yield from (None, [], "", 0, True, "success", {}, {"workflow_runs": None}, {"workflow_runs": {}},
                {"workflow_runs": "success"}, {"workflow_runs": []}, {"total_count": 1},
                {"workflow_runs": [None]}, {"workflow_runs": [good, None]}, {"workflow_runs": [good, "x"]},
                {"message": "API rate limit exceeded"}, [good], OSError("no network"), ValueError("not JSON"),
                RecursionError(), KeyError("x"))
    for change in ({"head_sha": "f" * 40}, {"head_sha": commit[:7]}, {"head_sha": commit.upper()},
                   {"head_sha": None}, {"head_branch": "feature"}, {"head_branch": None},
                   {"head_branch": "refs/heads/main"}, {"event": "pull_request"}, {"event": "workflow_dispatch"},
                   {"event": None}, {"status": "in_progress"}, {"status": "queued"}, {"status": None},
                   {"status": "Completed"}, {"status": True}, {"conclusion": "failure"},
                   {"conclusion": "cancelled"}, {"conclusion": "skipped"}, {"conclusion": "neutral"},
                   {"conclusion": "timed_out"}, {"conclusion": None}, {"conclusion": True},
                   {"conclusion": "SUCCESS"}, {"conclusion": "success "}, {"conclusion": ["success"]},
                   {"conclusion": 1}, {"conclusion": {"success": True}}):
        yield {"workflow_runs": [{**good, **change}]}
    for other in ("failure", "cancelled"):                  # one run passed and another did not
        yield {"workflow_runs": [good, run_of(commit, other)]}
        yield {"workflow_runs": [run_of(commit, other), good]}
    yield {"workflow_runs": [good, run_of(commit, status="in_progress")]}


def random_thing(rng, depth=0):
    kind = rng.randrange(9 if depth < 3 else 6)
    if kind == 0:
        return None
    if kind == 1:
        return rng.choice([True, False, 0, 1, -1, 3.5])
    if kind in (2, 3):
        return rng.choice(["", "success", "completed", "main", "push", SHA, "x", "passed"])
    if kind in (4, 5):
        return rng.choice(["workflow_runs", "conclusion", "status", "head_sha", "installed", "told"])
    if kind == 6:
        return [random_thing(rng, depth + 1) for _ in range(rng.randrange(4))]
    keys = ["workflow_runs", "head_sha", "head_branch", "event", "status", "conclusion", "installed", "told",
            "daily_brief.py"]
    return {rng.choice(keys): random_thing(rng, depth + 1) for _ in range(rng.randrange(5))}


class Promise2_OnlyOneAnswerIsAPass(unittest.TestCase):
    def ask(self, answer, commit=SHA):
        def http(url):
            if isinstance(answer, BaseException):
                raise answer
            return answer
        with unittest.mock.patch.object(follow, "http", http):
            return follow.tests_of(commit)

    def test_the_one_answer_that_is_a_pass(self):
        self.assertEqual((follow.PASSED, "passed", False), self.ask({"workflow_runs": [run_of(SHA)]}))
        self.assertEqual(follow.PASSED, self.ask({"workflow_runs": [run_of(SHA), run_of(SHA)]})[0])
        # runs of other commits and other events beside it do not spoil it
        self.assertEqual(follow.PASSED, self.ask({"workflow_runs": [
            run_of(SHA), run_of("f" * 40, "failure"), run_of(SHA, "failure", event="pull_request")]})[0])

    def test_no_other_answer_is_a_pass_and_none_is_an_error(self):
        for answer in not_a_pass():
            with self.subTest(answer=answer):
                verdict, words, again = self.ask(answer)
                self.assertIn(verdict, (follow.FAILED, follow.UNKNOWN))
                self.assertIsInstance(words, str)

    def test_a_random_answer_is_a_pass_only_if_it_is_that_one_answer(self):
        rng = random.Random(20261230)
        passes = 0
        for _ in range(3000):
            answer = random_thing(rng)
            verdict = self.ask(answer)[0]
            runs = answer.get("workflow_runs") if isinstance(answer, dict) else None
            mine = [r for r in runs if isinstance(r, dict) and r.get("head_sha") == SHA
                    and r.get("head_branch") == "main" and r.get("event") == "push"] \
                if isinstance(runs, list) else []
            is_pass = bool(mine) and all(isinstance(r, dict) for r in runs) and all(
                r.get("status") == "completed" and r.get("conclusion") == "success" for r in mine)
            self.assertEqual(is_pass, verdict == follow.PASSED, answer)
            passes += is_pass
        self.assertLess(passes, 50)                         # random answers almost never pass

    def test_nothing_is_installed_on_any_answer_that_is_not_a_pass(self):
        for answer in not_a_pass():
            with self.subTest(answer=answer):
                w = World({"daily_brief.py": b"a = 1\n"})
                w.run()
                w.push({"daily_brief.py": b"a = 2\n", "new.py": b"n = 1\n"}, tests="success")
                w.runs[w.commit] = self.for_commit(answer, w.commit)
                text = w.text()
                self.assertEqual({"daily_brief.py": b"a = 1\n"}, w.volume())
                self.assertIn("not installed: daily_brief.py, new.py", text)
                self.assertEqual([], w.run())               # and it is said once

    @staticmethod
    def for_commit(answer, commit):
        """The same wrong answer, about this commit."""
        def swap(x):
            if isinstance(x, str):
                return x.replace(SHA, commit).replace(SHA.upper(), commit.upper()).replace(SHA[:7], commit[:7]) \
                    if SHA[:7] in x or SHA.upper() in x else x
            if isinstance(x, list):
                return [swap(i) for i in x]
            if isinstance(x, dict):
                return {k: swap(v) for k, v in x.items()}
            return x
        return swap(answer)


class History:
    """A random history of main, of Hermes's hand on the volume, and of GitHub, with a model of
    what must be true after every run of the job."""

    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.w = World(seed=seed)
        self.n = 0
        self.on_main = {}          # name: every content main ever had under that name
        self.tested = set()        # (name, content) of commits whose tests passed
        self.removed = set()       # names he removed, while the job's record knows them
        self.passes = False

    def text(self):
        self.n += 1
        return b"v = %d\n" % self.n

    def main_moves(self):
        rng, scripts = self.rng, dict(self.w.scripts)
        for name in NAMES:
            roll = rng.random()
            if roll < 0.35 or not self.w.commit:
                scripts[name] = self.text()
            elif roll < 0.42:
                scripts.pop(name, None)
        if not scripts:
            scripts[NAMES[0]] = self.text()
        tests = rng.choice(["success", "success", "success", "failure", "running", "none", "cancelled",
                            OSError("down"), "garbage"])
        if tests == "garbage":
            tests = random_thing(rng)
        self.w.push(scripts, tests=tests)
        answer = self.w.runs[self.w.commit]
        self.passes = answer == {"workflow_runs": [run_of(self.w.commit)]}
        for name, data in scripts.items():
            self.on_main.setdefault(name, set()).add(data)
            if self.passes:
                self.tested.add((name, data))

    def hermes_acts(self):
        rng, w = self.rng, self.w
        name = rng.choice(NAMES + ("his_own.py",))
        roll = rng.random()
        if roll < 0.5:
            w.write(name, b"# his\n" + self.text())
            self.removed.discard(name)
        elif roll < 0.75 and w.read(name) is not None:
            w.remove(name)
            if name in self.record():
                self.removed.add(name)
        elif name in w.scripts:
            w.write(name, w.scripts[name])                   # he takes main's copy by hand
            self.removed.discard(name)

    def record(self):
        with unittest.mock.patch.object(follow, "STATE", self.w.state):
            return follow.load()[0]

    def record_is_lost(self):
        roll = self.rng.random()
        if roll < 0.5 and os.path.exists(self.w.state):
            os.remove(self.w.state)
        else:
            os.makedirs(os.path.dirname(self.w.state), exist_ok=True)
            with open(self.w.state, "w") as f:
                f.write(self.rng.choice(["", "[]", "{", "null", '"x"', '{"installed": [1], "told": {}}',
                                         '{"installed": {"daily_brief.py": 5}, "told": [1, null]}']))
        self.removed.clear()       # without its record the job cannot tell a removed script from a new one


class Promise1And2_InAnyHistory(unittest.TestCase):
    def test_his_changes_survive_and_only_tested_commits_are_installed(self):
        installed = kept = held = 0
        for seed in range(150):
            h = History(seed)
            h.main_moves()
            for step in range(25):
                roll = h.rng.random()
                if roll < 0.35:
                    h.main_moves()
                elif roll < 0.7:
                    h.hermes_acts()
                elif roll < 0.75:
                    h.record_is_lost()
                elif roll < 0.8:
                    h.w.fetch = None if h.w.fetch else follow.Unreachable("down")
                before = h.w.volume()
                where = f"seed {seed} step {step}"
                lines = h.w.run()                            # promise 3: it does not raise
                after = h.w.volume()
                self.assertEqual([], h.w.leftovers(), where)
                for name in set(before) | set(after):
                    was, now = before.get(name), after.get(name)
                    his = was is not None and was not in h.on_main.get(name, ())
                    if his:
                        kept += 1
                        self.assertEqual(was, now, f"{where}: his {name} was changed")
                    if name in h.removed:
                        self.assertIsNone(now, f"{where}: {name} was put back")
                    if now != was:
                        installed += 1
                        self.assertIsNotNone(now, f"{where}: {name} was deleted")
                        self.assertEqual(h.w.scripts.get(name), now, f"{where}: {name} is not main's newest")
                        self.assertTrue(h.passes and not h.w.fetch, f"{where}: installed without a pass")
                        self.assertIn((name, now), h.tested, where)
                        self.assertIn(name, "\n".join(lines), f"{where}: installed and not said")
                if after == before and h.passes is False:
                    held += 1
        # the histories did reach the cases the promises are about
        self.assertGreater(installed, 300)
        self.assertGreater(kept, 1000)
        self.assertGreater(held, 500)


class Promise3_NothingOutsideStopsIt(unittest.TestCase):
    def test_a_record_of_any_shape(self):
        rng = random.Random(7)
        for i in range(300):
            w = World({"daily_brief.py": b"a = 1\n"})
            os.makedirs(os.path.dirname(w.state), exist_ok=True)
            with open(w.state, "w") as f:
                f.write(follow.json.dumps(random_thing(rng)) if i % 5 else "not JSON {")
            w.write("daily_brief.py", b"his = 1\n")
            w.push({"daily_brief.py": b"a = 2\n"})
            w.run()
            self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))

    def test_a_record_that_names_his_copy_wrongly_does_not_make_it_ours(self):
        # only an exact match with what the record holds lets a copy be replaced
        for held in ("", "0" * 40, None, 5, ["x"], follow.blob(b"his = 1\n")[:-1]):
            w = World({"daily_brief.py": b"a = 1\n"})
            os.makedirs(os.path.dirname(w.state), exist_ok=True)
            with open(w.state, "w") as f:
                follow.json.dump({"installed": {"daily_brief.py": held}}, f)
            w.write("daily_brief.py", b"his = 1\n")
            w.push({"daily_brief.py": b"a = 2\n"})
            w.run()
            self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))

    def test_a_folder_or_an_unreadable_file_where_a_script_should_be(self):
        w = World({"daily_brief.py": b"a = 1\n", "version_note.py": b"b = 1\n"})
        w.run()
        w.remove("daily_brief.py")
        os.mkdir(os.path.join(w.dir, "daily_brief.py"))
        w.push({"daily_brief.py": b"a = 2\n", "version_note.py": b"b = 2\n"})
        text = w.text()
        self.assertIn("left alone: daily_brief.py", text)
        self.assertTrue(os.path.isdir(os.path.join(w.dir, "daily_brief.py")))
        self.assertEqual(b"b = 2\n", w.read("version_note.py"))

    def test_a_volume_that_cannot_be_written_is_said_and_is_not_an_error(self):
        if os.geteuid() == 0:
            self.skipTest("root writes anywhere")
        w = World({"daily_brief.py": b"a = 1\n"})
        w.run()
        w.push({"daily_brief.py": b"a = 2\n"})
        os.chmod(w.dir, 0o555)
        try:
            self.assertIn("daily_brief.py could not be written", w.text())
        finally:
            os.chmod(w.dir, 0o755)
        self.assertEqual(b"a = 1\n", w.read("daily_brief.py"))
        self.assertIn("installed from main", w.text())       # and the next run installs it

    def test_a_copy_changed_while_the_job_runs_is_not_lost(self):
        w = World({"daily_brief.py": b"a = 1\n"})
        w.run()
        w.push({"daily_brief.py": b"a = 2\n"})
        real = w.http

        def http(url):                                       # he saves his change while GitHub is asked
            w.write("daily_brief.py", b"his = 1\n")
            return real(url)
        with unittest.mock.patch.object(w, "http", http):
            text = w.text()
        self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))
        self.assertIn("changed here while this ran", text)

    def test_names_main_could_carry_that_are_not_scripts(self):
        for name in ("test_x.py", "README.md", "x.txt", "../x.py", "a/b.py", ".x.py", "x.py.bak", "x .py",
                     "x.py\n", "", ".py", "x.PY", "é.py"):
            self.assertFalse(follow.is_script(name), name)
        for name in NAMES:
            self.assertTrue(follow.is_script(name), name)


class Promise4_LeftToItselfTheVolumeBecomesMains(unittest.TestCase):
    def test_after_a_pass_the_volume_is_mains_and_the_next_run_is_silent(self):
        for seed in range(60):
            h = History(seed)
            for _ in range(8):
                h.main_moves()
                h.w.run()
                if h.passes:
                    for name, data in h.w.scripts.items():
                        self.assertEqual(data, h.w.read(name), f"seed {seed}: {name}")
                self.assertEqual([], h.w.run(), f"seed {seed}: said twice")

    def test_every_standing_thing_is_said_once_however_often_the_job_runs(self):
        for seed in range(60):
            h = History(seed)
            h.main_moves()
            for _ in range(6):
                h.rng.choice([h.main_moves, h.hermes_acts, h.hermes_acts])()
                h.w.run()
                for _ in range(3):
                    self.assertEqual([], h.w.run(), f"seed {seed}")
                # a day without main in between is said once, and makes nothing be said again
                h.w.fetch = follow.Unreachable("down")
                self.assertEqual(2, len(h.w.run()), f"seed {seed}")
                self.assertEqual([], h.w.run(), f"seed {seed}")
                h.w.fetch = None
                self.assertEqual([], h.w.run(), f"seed {seed}: said again after a failed fetch")


class Promise5_TheGateIsReal(unittest.TestCase):
    ROOT = os.path.join(HERE, "..", "..")

    def workflow(self):
        with open(os.path.join(self.ROOT, ".github", "workflows", follow.WORKFLOW)) as f:
            return f.read()

    def test_the_workflow_the_job_asks_about_runs_these_tests_on_every_commit_of_main(self):
        text = self.workflow()
        self.assertRegex(text, r"(?m)^on:\n  push:\n    branches: \[main\]\n")
        # a paths filter would leave commits of main without a run, and the job would hold them back for good
        self.assertNotRegex(text, r"(?m)^\s*paths(-ignore)?:")
        self.assertNotRegex(text, r"(?m)^\s*(if|continue-on-error):")
        self.assertIn(f"python3 -m unittest discover -s {follow.FOLDER}", text)
        self.assertEqual((follow.REPO, follow.BRANCH), ("urmanac/chudmax-mcp", "main"))

    def test_every_script_has_a_test_that_loads_it(self):
        tests = ""
        for name in sorted(os.listdir(HERE)):
            if name.startswith("test_") and name.endswith(".py") and name != os.path.basename(__file__):
                with open(os.path.join(HERE, name)) as f:
                    tests += f.read()
        for name in sorted(os.listdir(HERE)):
            if follow.is_script(name):
                module = name[:-3]
                self.assertRegex(tests, rf'(?m)^\s*import {module}\b|"{re.escape(name)}"\)',
                                 f"{name} has no test: the gate would let it through unread")

    def test_the_job_and_the_brief_agree_on_what_a_script_is(self):
        import daily_brief as brief
        self.assertEqual(brief.SCRIPTS_PATH, follow.FOLDER)
        self.assertEqual(brief.DEPLOY_REPO, follow.REPO)
        for name in os.listdir(HERE):
            briefs = name.endswith(".py") and not name.startswith("test_")
            self.assertEqual(briefs, follow.is_script(name), name)


if __name__ == "__main__":
    unittest.main()
