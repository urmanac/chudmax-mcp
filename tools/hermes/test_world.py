"""Canned answers for every address the upgrade check asks: no network. Not a test itself; the test
files share it. Its name starts with test_ so that it is not taken for one of Hermes's scripts."""
import hashlib
import json
import os
import sys
import tempfile
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import daily_brief as brief  # noqa: E402

ROOT = os.path.join(HERE, "..", "..")

# Every source the check asks, with the part of the address that names it. The first match wins.
SOURCES = (("helmrelease", "raw.githubusercontent"), ("prompts", "/prompts?"), ("scripts", "/contents/"),
           ("advisories", "security-advisories"), ("release", "/releases/"), ("hub", "hub.docker"),
           ("token", "/token?"), ("tags", "/tags/list"), ("dispatch", "/dispatches"), ("pulls", "/pulls"))


def manifest(tag):
    """The lines of Hermes's HelmRelease that the check reads, with this image tag."""
    return f"    image:\n      repository: ghcr.io/{brief.MIRROR_IMAGE}\n      tag: {tag}\n"


def real_manifest():
    with open(os.path.join(ROOT, brief.HELMRELEASE)) as f:
        return f.read()


SECRET = "the-secret-of-a-route"      # must never show in what the brief says or keeps


def prompt(name):
    """main's prompt of this name, as Hermes saves it."""
    with open(os.path.join(HERE, "prompts", name + ".txt")) as f:
        return f.read().rstrip("\n")


def listing(folder=HERE):
    """What GitHub lists for the scripts' folder: each file's name and git's name for its bytes."""
    out = []
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if os.path.isfile(path):
            with open(path, "rb") as f:
                data = f.read()
            out.append({"name": name, "type": "file",
                        "sha": hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()})
    return out


class World:
    """One state of everything outside: what runs, what upstream released, what the mirror has,
    the open pull requests, the advisories, and the scripts on main. An answer that is an
    exception is raised in place of an answer."""

    def __init__(self, running="v1.1.2", latest=None, mirrored=(), pulls=(), advisories=(), **other):
        latest = latest or running

        def as_given(answer):     # a tuple is only this file's way to write an empty list
            return list(answer) if isinstance(answer, tuple) else answer
        self.answers = {"helmrelease": manifest(running), "scripts": listing(),
                        "prompts": listing(os.path.join(HERE, "prompts")), "advisories": as_given(advisories),
                        "release": {"tag_name": latest}, "hub": {}, "token": {"token": "t"},
                        "tags": {"tags": list(mirrored)}, "dispatch": {}, "pulls": as_given(pulls)}
        self.answers.update(other)
        self.asked = []           # the sources, in the order they were asked
        self.own = None           # brain.py's answer about his own files; None: he has no checkout
        self.unknown = []         # addresses no source here knows: a test should find this empty
        self.folder = tempfile.mkdtemp()
        self.state = os.path.join(self.folder, "state.json")
        # Hermes's own files, with main's prompts saved in them as he saves one: without the last line break
        self.jobs, self.routes = os.path.join(self.folder, "jobs.json"), os.path.join(self.folder, "routes.json")
        self.hermes({"daily-brief": prompt("daily-brief")},
                    {name: prompt(name) for name in ("flux-image-news", "flux-version-news")})

    def hermes(self, jobs, routes):
        """Saves these prompts as Hermes keeps them: {job name: prompt}, {route name: prompt}."""
        with open(self.jobs, "w") as f:
            json.dump({"jobs": [{"id": "x", "name": n, "prompt": p, "script": "s.py"} for n, p in jobs.items()],
                       "updated_at": "2026-12-30T00:00:00Z"}, f)
        with open(self.routes, "w") as f:
            json.dump({n: {"prompt": p, "script": "s.py", "secret": SECRET, "signature": "gitlab"}
                       for n, p in routes.items()}, f)

    def http(self, url, token=None, data=None):
        for source, part in SOURCES:
            if part in url:
                self.asked.append(source)
                answer = self.answers[source]
                if isinstance(answer, BaseException):
                    raise answer
                return 200, answer
        self.unknown.append(url)
        raise AssertionError("an address without a canned answer: " + url)

    def places(self):
        """What to put in place of the brief's network and files, for mock.patch.multiple(brief, ...)."""
        return {"http": self.http, "STATE": self.state, "JOBS": self.jobs, "ROUTES": self.routes,
                "own_state": self.own_state}

    def own_state(self):
        """What brain.py answers about Hermes's own files: self.own, or it raises it."""
        if isinstance(self.own, BaseException):
            raise self.own
        return self.own

    def check(self, dispatch=False, **patches):
        """One run of the upgrade check in this world: (lines, wake). The state file is kept
        between runs, as on the volume."""
        env = {} if dispatch else {"BRIEF_NO_DISPATCH": "1"}
        with mock.patch.multiple(brief, **{**self.places(), **patches}), \
                mock.patch.dict(os.environ, env):
            if dispatch:
                os.environ.pop("BRIEF_NO_DISPATCH", None)
            return brief.upgrade_check()

    def text(self, **kw):
        return "\n".join(self.check(**kw)[0])

    def saved(self):
        with open(self.state) as f:
            return json.load(f)
