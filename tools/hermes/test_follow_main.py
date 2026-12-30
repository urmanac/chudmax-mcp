"""python3 -m unittest discover -s tools/hermes

ORDINARY-DAY tests of follow_main.py: what the job does in each case it was designed for. They
show that it does today what the README says. They are examples chosen by hand, so they say
nothing about a case nobody thought of; test_follow_contract.py is for that.

The last class runs git for real against a repository made here, with no network.
"""
import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import follow_main as follow  # noqa: E402
from test_follow_world import World, run_of  # noqa: E402

A, B, C = b"a = 1\n", b"b = 2\n", b"c = 3\n"
MAIN = {"daily_brief.py": A, "version_note.py": B}


class MainMoves(unittest.TestCase):
    def test_a_volume_that_has_mains_copies_is_a_silent_day(self):
        w = World(MAIN)
        self.assertEqual([], w.run())
        self.assertEqual(MAIN, w.volume())
        self.assertEqual([], w.asked)                    # nothing to install: GitHub is not asked

    def test_a_script_changed_on_main_is_installed_and_said_once(self):
        w = World(MAIN)
        w.run()
        commit = w.push({**MAIN, "daily_brief.py": C})
        text = w.text()
        self.assertEqual(C, w.read("daily_brief.py"))
        self.assertEqual(B, w.read("version_note.py"))
        self.assertIn("installed from main: daily_brief.py (changed)", text)
        self.assertIn(commit[:7], text)
        self.assertEqual([], w.run())
        self.assertEqual([], w.leftovers())

    def test_a_script_new_on_main_is_installed(self):
        w = World(MAIN)
        w.run()
        w.push({**MAIN, "follow_main.py": C})
        self.assertIn("follow_main.py (new)", w.text())
        self.assertEqual(C, w.read("follow_main.py"))

    def test_an_installed_script_keeps_the_mode_the_copy_had(self):
        w = World(MAIN)
        w.run()
        os.chmod(os.path.join(w.dir, "daily_brief.py"), 0o755)
        w.push({**MAIN, "daily_brief.py": C, "new.py": C})
        w.run()
        self.assertEqual(0o755, os.stat(os.path.join(w.dir, "daily_brief.py")).st_mode & 0o777)
        self.assertEqual(0o644, os.stat(os.path.join(w.dir, "new.py")).st_mode & 0o777)

    def test_a_script_taken_off_main_stays_on_the_volume_and_is_named_once(self):
        w = World(MAIN)
        w.run()
        w.push({"daily_brief.py": A})
        self.assertIn("version_note.py is no longer on main", w.text())
        self.assertEqual(B, w.read("version_note.py"))
        self.assertEqual([], w.run())


class ChangedHere(unittest.TestCase):
    def test_a_script_changed_here_is_left_alone_and_named_once(self):
        w = World(MAIN)
        w.run()
        w.write("daily_brief.py", b"his = 1\n")
        w.push({"daily_brief.py": C, "version_note.py": C})
        text = w.text()
        self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))
        self.assertIn("left alone: daily_brief.py", text)
        self.assertIn("--take daily_brief.py", text)
        self.assertEqual(C, w.read("version_note.py"))   # the others still follow
        self.assertEqual([], w.run())

    def test_it_is_named_again_when_main_moves_again(self):
        w = World(MAIN)
        w.run()
        w.write("daily_brief.py", b"his = 1\n")
        self.assertIn("left alone", w.text())
        w.push({**MAIN, "daily_brief.py": C})
        self.assertIn("left alone", w.text())
        self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))

    def test_following_starts_again_when_his_copy_is_mains(self):
        w = World(MAIN)
        w.run()
        w.write("daily_brief.py", b"his = 1\n")
        w.run()
        w.push({**MAIN, "daily_brief.py": b"his = 1\n"})  # his change reached main by pull request
        self.assertEqual([], w.run())
        w.push({**MAIN, "daily_brief.py": C})
        self.assertIn("daily_brief.py (changed)", w.text())
        self.assertEqual(C, w.read("daily_brief.py"))

    def test_a_script_removed_here_is_not_put_back(self):
        w = World(MAIN)
        w.run()
        w.remove("version_note.py")
        self.assertIn("left out: version_note.py", w.text())
        w.push({**MAIN, "version_note.py": C})
        self.assertEqual([], w.run())
        self.assertIsNone(w.read("version_note.py"))

    def test_take_installs_mains_copy_over_his_by_decision(self):
        w = World(MAIN)
        w.run()
        w.write("daily_brief.py", b"his = 1\n")
        w.remove("version_note.py")
        w.run()
        text = w.text("daily_brief.py", "version_note.py", "nothing.py")
        self.assertEqual(MAIN, w.volume())
        self.assertIn("daily_brief.py (taken over the copy here)", text)
        self.assertIn("not taken: main has no script named nothing.py", text)
        w.push({**MAIN, "daily_brief.py": C})             # and it follows again
        w.run()
        self.assertEqual(C, w.read("daily_brief.py"))

    def test_a_volume_never_seen_before_keeps_a_copy_that_differs(self):
        w = World()
        w.push(MAIN)
        w.write("daily_brief.py", b"put here by hand, long ago\n")
        text = w.text()
        self.assertIn("left alone: daily_brief.py", text)
        self.assertIn("version_note.py (new)", text)
        self.assertEqual(b"put here by hand, long ago\n", w.read("daily_brief.py"))


class TheTestsAreTheGate(unittest.TestCase):
    def changed(self, tests):
        w = World(MAIN)
        w.run()
        w.push({**MAIN, "daily_brief.py": C}, tests=tests)
        return w

    def test_failed_tests_install_nothing_and_are_said_once(self):
        w = self.changed("failure")
        text = w.text()
        self.assertEqual(MAIN, w.volume())
        self.assertIn("not installed: daily_brief.py", text)
        self.assertIn("did not pass (failure)", text)
        self.assertEqual([], w.run())
        w.push({**MAIN, "daily_brief.py": B})            # the repair
        self.assertIn("installed from main: daily_brief.py", w.text())
        self.assertEqual(B, w.read("daily_brief.py"))

    def test_running_tests_are_waited_for_then_held_and_installed_the_next_time(self):
        w = self.changed("running")
        text = w.text(wait=60)
        self.assertEqual(60, w.slept)
        self.assertIn("are still running", text)
        self.assertEqual(MAIN, w.volume())
        w.tests("success")
        self.assertIn("installed from main", w.text())
        self.assertEqual(C, w.read("daily_brief.py"))

    def test_tests_that_finish_during_the_wait_are_installed_in_the_same_run(self):
        w = self.changed("running")
        answers = [w.runs[w.commit], {"workflow_runs": [run_of(w.commit)]}]
        with mock.patch.object(w, "http", lambda url: answers.pop(0)):
            self.assertIn("installed from main", w.text(wait=60))
        self.assertEqual(20, w.slept)

    def test_no_run_of_the_tests_and_no_answer_install_nothing(self):
        for tests, words in (("none", "have not run on it"), (OSError("down"), "could not be asked about"),
                             ("cancelled", "did not pass (cancelled)")):
            with self.subTest(tests=tests):
                w = self.changed(tests)
                self.assertIn(words, w.text())
                self.assertEqual(MAIN, w.volume())

    def test_a_script_this_python_cannot_compile_holds_the_whole_commit(self):
        w = World(MAIN)
        w.run()
        w.push({"daily_brief.py": b"def (:\n", "version_note.py": C})
        text = w.text()
        self.assertIn("cannot compile main's daily_brief.py", text)
        self.assertEqual(MAIN, w.volume())

    def test_take_waits_for_the_tests_too(self):
        w = self.changed("failure")
        w.write("daily_brief.py", b"his = 1\n")
        w.run("daily_brief.py")
        self.assertEqual(b"his = 1\n", w.read("daily_brief.py"))


class MainCannotBeFetched(unittest.TestCase):
    def test_it_is_said_once_and_nothing_changes(self):
        w = World(MAIN)
        w.run()
        w.write("daily_brief.py", b"his = 1\n")
        self.assertIn("left alone", w.text())
        w.fetch = follow.Unreachable("git fetch: could not resolve host")
        self.assertIn("main could not be fetched (git fetch: could not resolve host)", w.text())
        self.assertEqual([], w.run())
        w.fetch = None
        self.assertEqual([], w.run())                    # and his file is not named a second time
        w.fetch = follow.Unreachable("again")
        self.assertIn("could not be fetched", w.text())


class TheCommand(unittest.TestCase):
    def call(self, argv, w):
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.multiple(follow, HERE=w.dir, STATE=w.state, WAIT=0, main_now=w.main_now, http=w.http), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = follow.main(argv)
        return code, out.getvalue(), err.getvalue()

    def test_a_silent_day_prints_nothing_and_ends_with_0(self):
        self.assertEqual((0, "", ""), self.call([], World(MAIN)))

    def test_news_is_printed_and_ends_with_0(self):
        w = World(MAIN)
        w.push({**MAIN, "new.py": C})
        code, out, _ = self.call([], w)
        self.assertEqual(0, code)
        self.assertTrue(out.startswith("The scripts Hermes follows from urmanac/chudmax-mcp (tools/hermes), main at "))

    def test_an_unexpected_error_ends_with_1_so_that_hermes_reports_it(self):
        w = World(MAIN)
        w.fetch = RuntimeError("nobody planned for this")
        code, out, err = self.call([], w)
        self.assertEqual((1, ""), (code, out))
        self.assertIn("nobody planned for this", err)

    def test_other_arguments_are_refused(self):
        for argv in (["--force"], ["--take"], ["daily_brief.py"]):
            self.assertEqual(2, self.call(argv, World(MAIN))[0])

    def test_two_runs_at_once_do_not_work_side_by_side(self):
        import fcntl
        w = World(MAIN)
        w.push({**MAIN, "new.py": C})
        os.makedirs(os.path.dirname(w.state))
        with open(w.state + ".lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual((0, "", ""), self.call([], w))
        self.assertIsNone(w.read("new.py"))


class RealGit(unittest.TestCase):
    """main_now against a repository made here. file:// makes git speak as it does to a server."""

    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.origin = os.path.join(self.root, "origin")
        self.git("init", "--quiet", "-b", "main", self.origin, cwd=self.root)
        self.commit({"tools/hermes/daily_brief.py": A, "tools/hermes/test_daily.py": B,
                     "tools/hermes/README.md": b"read me\n", "tools/hermes/prompts/daily-brief.txt": b"hi\n",
                     "tools/hermes/fixtures/x.py": C, "tools/other.py": C, "top.py": C})
        patch = mock.patch.multiple(follow, CLONE=os.path.join(self.root, "clones", "mcp.git"),
                                    URL="file://" + self.origin)
        patch.start()
        self.addCleanup(patch.stop)

    def git(self, *args, cwd=None):
        env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *args],
                              cwd=cwd or self.origin, env=env, check=True, capture_output=True, text=True).stdout

    def commit(self, files, remove=()):
        for path, data in files.items():
            full = os.path.join(self.origin, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "wb") as f:
                f.write(data)
        for path in remove:
            self.git("rm", "--quiet", "-r", path)
        self.git("add", "-A")
        self.git("commit", "--quiet", "--allow-empty", "-m", "c")
        return self.git("rev-parse", "HEAD").strip()

    def test_only_the_scripts_of_the_folder_and_all_from_mains_newest_commit(self):
        first = self.git("rev-parse", "HEAD").strip()
        self.assertEqual((first, {"daily_brief.py": A}), follow.main_now())
        second = self.commit({"tools/hermes/daily_brief.py": B, "tools/hermes/follow_main.py": C})
        self.assertEqual((second, {"daily_brief.py": B, "follow_main.py": C}), follow.main_now())

    def test_a_rewritten_main_is_followed_too(self):
        follow.main_now()
        self.git("reset", "--quiet", "--hard", "HEAD")
        self.git("commit", "--quiet", "--amend", "--allow-empty", "-m", "rewritten")
        self.assertEqual(self.git("rev-parse", "HEAD").strip(), follow.main_now()[0])

    def test_another_branch_is_not_main(self):
        self.git("checkout", "--quiet", "-b", "feature")
        self.commit({"tools/hermes/daily_brief.py": C})
        self.assertEqual({"daily_brief.py": A}, follow.main_now()[1])

    def test_no_folder_no_scripts_or_no_repository_is_unreachable_not_empty(self):
        self.commit({}, remove=["tools/hermes/daily_brief.py"])
        with self.assertRaisesRegex(follow.Unreachable, "main has no scripts"):
            follow.main_now()
        self.commit({}, remove=["tools"])
        with self.assertRaisesRegex(follow.Unreachable, "main has no scripts"):
            follow.main_now()
        with mock.patch.object(follow, "URL", "file://" + os.path.join(self.root, "nowhere")), \
                self.assertRaisesRegex(follow.Unreachable, "git fetch"):
            follow.main_now()

    def test_a_whole_run_from_fetch_to_install(self):
        volume, state = os.path.join(self.root, "volume"), os.path.join(self.root, "record", "s.json")
        os.makedirs(volume)
        commit = self.git("rev-parse", "HEAD").strip()
        with mock.patch.multiple(follow, HERE=volume, STATE=state,
                                 http=lambda url: {"workflow_runs": [run_of(commit)]}):
            self.assertIn("daily_brief.py (new)", "\n".join(follow.follow()))
            self.assertEqual([], follow.follow())
        self.assertEqual(["daily_brief.py"], os.listdir(volume))


if __name__ == "__main__":
    unittest.main()
