"""New versions wait for the morning brief: version_note.py writes them down, daily_brief.py tells them."""
import json
import os
import subprocess
import sys
import tempfile
import unittest

from test_version_event import event

HERE = os.path.dirname(os.path.abspath(__file__))


class VersionBrief(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = lambda *p: os.path.join(tmp.name, *p)
        self.env = dict(os.environ, VERSION_STATE=self.path("v", "state.json"), VERSION_WAIT="0",
                        VERSION_NEWS=self.path("v", "news.jsonl"), BRIEF_KEY_DIR=self.path("keys"),
                        BRIEF_REPO=self.path("clone.git"), BRIEF_REMOTE=self.path("origin"),
                        BRIEF_STATE=self.path("brief.json"), BRIEF_NO_UPGRADE="1")
        # A repo with one old commit: nothing happened in the window.
        old = dict(self.env, GIT_AUTHOR_DATE="2026-01-01T00:00:00Z", GIT_COMMITTER_DATE="2026-01-01T00:00:00Z")
        subprocess.run(["git", "init", "-q", "-b", "main", self.path("origin")], check=True)
        subprocess.run(["git", "-C", self.path("origin"), "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "old"],
                       check=True, env=old)

    def run_script(self, name, text="", **env):
        r = subprocess.run([sys.executable, os.path.join(HERE, name)], input=text, text=True,
                           env=dict(self.env, **env), capture_output=True)
        self.assertEqual(0, r.returncode, r.stderr)
        return r.stdout

    def note(self, **kw):
        self.assertEqual("", self.run_script("version_note.py", json.dumps(event(**kw))))

    def test_a_quiet_day_is_silent(self):
        self.assertEqual({"wakeAgent": False}, json.loads(self.run_script("daily_brief.py")))

    def test_versions_wake_the_brief_once(self):
        self.note()
        self.note(name="traefik.chart.newest")       # the same version again
        self.note(new="v2.0.0", old="v1.0.0", image="ghcr.io/a/b")
        out = self.run_script("daily_brief.py")
        self.assertNotIn("wakeAgent", out)
        self.assertIn("since the last brief (2)", out)
        self.assertEqual(1, out.count("43.1.0 -> 43.3.1"))
        self.assertIn("v1.0.0 -> v2.0.0", out)
        self.assertIn("wakeAgent", self.run_script("daily_brief.py"))
        with open(self.path("v", "news.jsonl.told")) as f:
            self.assertEqual(2, len(f.readlines()))

    def test_a_trial_run_keeps_the_news(self):
        self.note()
        self.assertIn("43.3.1", self.run_script("daily_brief.py", BRIEF_STATE="/dev/null"))
        self.assertIn("43.3.1", self.run_script("daily_brief.py"))

    def test_what_is_not_news_is_not_noted(self):
        self.note(old=None)
        self.assertIn("wakeAgent", self.run_script("daily_brief.py"))


if __name__ == "__main__":
    unittest.main()
