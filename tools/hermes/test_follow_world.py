"""A volume, a main and a GitHub for follow_main.py: no network, no git. Not a test itself; the
test files share it. Its name starts with test_ so that it is not taken for one of Hermes's scripts."""
import os
import random
import sys
import tempfile
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import follow_main as follow  # noqa: E402


def run_of(commit, conclusion="success", status="completed", branch="main", event="push"):
    """One run of the tests, as GitHub lists it."""
    return {"head_sha": commit, "head_branch": branch, "event": event, "status": status,
            "conclusion": conclusion if status == "completed" else None}


class World:
    """The scripts' folder on the volume, the record beside it, main's newest commit, and what
    GitHub says about the tests on each commit."""

    def __init__(self, scripts=None, seed=0):
        self.rng = random.Random(seed)
        self.root = tempfile.mkdtemp()
        self.dir = os.path.join(self.root, "scripts")
        self.state = os.path.join(self.root, "record", "follow-state.json")
        os.makedirs(self.dir)
        self.commit, self.scripts = None, {}
        self.runs = {}            # commit: what GitHub answers about it (or an exception to raise)
        self.fetch = None         # an exception: main cannot be fetched
        self.slept = 0
        self.asked = []
        if scripts is not None:
            self.push(scripts)
            for name, data in scripts.items():
                self.write(name, data)

    # main and GitHub
    def push(self, scripts, tests="success"):
        """A new commit on main with these scripts. tests: a conclusion, "running", "none" (no run
        yet), or the whole answer GitHub gives."""
        self.commit = "%040x" % self.rng.getrandbits(160)
        self.scripts = dict(scripts)
        self.tests(tests)
        return self.commit

    def tests(self, tests):
        c = self.commit
        self.runs[c] = ({"workflow_runs": [run_of(c, status="in_progress")]} if tests == "running" else
                        {"workflow_runs": []} if tests == "none" else
                        {"workflow_runs": [run_of(c, tests)]} if isinstance(tests, str) else tests)

    def main_now(self):
        if self.fetch:
            raise self.fetch
        return self.commit, dict(self.scripts)

    def http(self, url):
        self.asked.append(url)
        answer = next((a for c, a in self.runs.items() if c in url), {"workflow_runs": []})
        if isinstance(answer, BaseException):
            raise answer
        return answer

    # the volume
    def write(self, name, data):
        with open(os.path.join(self.dir, name), "wb") as f:
            f.write(data)

    def read(self, name):
        try:
            with open(os.path.join(self.dir, name), "rb") as f:
                return f.read()
        except FileNotFoundError:
            return None

    def remove(self, name):
        os.remove(os.path.join(self.dir, name))

    def volume(self):
        return {n: self.read(n) for n in sorted(os.listdir(self.dir)) if not n.startswith(".")}

    def leftovers(self):
        return [n for n in os.listdir(self.dir) if n.startswith(".")]

    # the job
    def run(self, *take, wait=0):
        def sleep(seconds):
            self.slept += seconds
        with mock.patch.multiple(follow, HERE=self.dir, STATE=self.state, WAIT=wait,
                                 main_now=self.main_now, http=self.http), \
                mock.patch.object(follow.time, "sleep", sleep):
            return follow.follow(take)

    def text(self, *take, **kw):
        return "\n".join(self.run(*take, **kw))
