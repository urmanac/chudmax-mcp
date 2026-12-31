"""RECURRENCE tests: what must hold for answers nobody has seen yet.

The failure of 2026-12-30 came from new data, not from a new commit: no test of known answers could have
caught it before upstream published. So these tests do not pin answers. They state six promises and
try to break each with answers of every wrong shape, made by hand and at random:

  1. A range, an advisory, a version: whatever the text is, the answer is one of three, and it is never
     an error.
  2. What could not be read is never counted as "not covered". The brief says "not urgent" only when
     every advisory was judged.
  3. Each part of the check fails by itself. An advisory that covers the running version is told as
     URGENT whatever else is broken, and a question that failed never starts a workflow.
  4. What runs is what was tested: the brief names a script on the volume that is not main's copy.
  5. A prompt Hermes has saved that is not main's is named, whatever his own files hold, and no secret
     kept beside the prompts is ever said or kept by the brief.
  6. What Hermes wrote himself and did not commit or push to his own repository is named, and an
     answer about it that could not be had is never taken as "all of it is there".

A new source in the script must be added to test_world.SOURCES, or the last test of promise 3 fails.
"""
import json
import os
import random
import shutil
import tempfile
import unittest
import urllib.error
from unittest import mock

from test_world import HERE, SECRET, SOURCES, World, brief, listing, prompt

ANSWERS = {brief.IN, brief.OUT, brief.UNREADABLE}
NOT_URGENT = "no published upstream security advisory covers"
COVERS = {"ghsa_id": "GHSA-covers", "severity": "high", "summary": "it covers what runs",
          "vulnerabilities": [{"vulnerable_version_range": ">= 1.0.0, < 2.0.0", "patched_versions": "2.0.0"}]}

# Ranges that are not comparisons with release versions. Each was either seen in an advisory
# somewhere or is a way a range can be cut, doubled or misspelled.
UNREADABLE_RANGES = (
    "", " ", ",", ">= 2026.8.13, <= 2026.9.24", ">= 2026.8.13", "< 2026.9.24", ">= 0.21.6, <= 2026.9.24",
    ">= 2026.8.13, < 0.23.2", "< 1.0", "< 1", "< 1.0.0.0", "< 1.0.0-rc.1", "< 1.0.0rc1", "< 1.0.0+build",
    "*", "all", "all versions", "1.0.0", "< v", "<", ">=", "< 1.0.0,", ", < 1.0.0", ">= 0.1.0 < 1.0.0",
    ">= 0.1.0; < 1.0.0", ">= 0.1.0 || < 1.0.0", "~> 1.0.0", "^1.0.0", "!= 1.0.0", "== 1.0.0", "=> 1.0.0",
    "< 1.0.x", "< １.０.０", "< 1.0.0\n< 2.0.0", "<= 99999.0.0", "> 1000.0.0", "< -1.0.0", "< 1..0", "< .1.0")
# Things that are not text at all, and things that are not what the check expects in their place.
NOT_TEXT = (None, 0, 1, 1.5, True, [], {}, (), [">= 1.0.0"], {"range": "< 1.0.0"}, b"< 1.0.0", object())


def hostile_answers():
    """Answers of every wrong shape, for any source. Fresh each time: an exception is used once."""
    return (None, "", "<html>busy</html>", 0, 42, True, [], {}, {"message": "API rate limit exceeded"},
            [None], [1, "x"], [{}], [[]], [{"vulnerabilities": 5}], [{"name": 3, "head": None}],
            [{"vulnerabilities": [None, 7, {"vulnerable_version_range": 12}]}], {"tags": None}, {"token": None},
            urllib.error.HTTPError("https://x", 403, "rate limit exceeded", None, None),
            urllib.error.HTTPError("https://x", 500, "server error", None, None),
            urllib.error.URLError("no route to host"), TimeoutError("timed out"), ConnectionResetError(),
            ValueError("bad"), KeyError("k"), TypeError("t"), AttributeError("a"), IndexError("i"),
            UnicodeDecodeError("utf-8", b"\xff", 0, 1, "bad byte"), RuntimeError("anything"))


def random_text(rng):
    return "".join(rng.choice("0123456789..,,  <>==v-*x\n") for _ in range(rng.randint(0, 24)))


def random_thing(rng, depth=0):
    """Something JSON could hold, in the shape of an advisory more often than not."""
    kind = rng.randint(0, 9 if depth < 3 else 4)
    if kind == 0:
        return None
    if kind == 1:
        return rng.choice([0, 1, -3, 2.5, True, False])
    if kind <= 4:
        return rng.choice(UNREADABLE_RANGES + ("< 1.0.0", ">= 1.0.0, < 2.0.0", "<= 1.1.2", "1.1.0", "high", "GHSA-x"))
    if kind <= 6:
        return [random_thing(rng, depth + 1) for _ in range(rng.randint(0, 3))]
    keys = ("ghsa_id", "cve_id", "severity", "summary", "vulnerabilities", "vulnerable_version_range",
            "patched_versions", "package")
    return {k: random_thing(rng, depth + 1) for k in rng.sample(keys, rng.randint(0, len(keys)))}


class Promise1_AnyTextGetsOneOfThreeAnswers(unittest.TestCase):
    def test_a_range_of_any_text(self):
        rng = random.Random(20261230)
        for spec in UNREADABLE_RANGES + NOT_TEXT + tuple(random_text(rng) for _ in range(20000)):
            with self.subTest(spec=spec):
                self.assertIn(brief.judge_range((1, 1, 2), spec), ANSWERS)

    def test_a_running_version_of_any_kind(self):
        for v in NOT_TEXT + ("v1.1.2", "1.1.2"):
            with self.subTest(v=v):
                if not isinstance(v, tuple):
                    self.assertEqual(brief.UNREADABLE, brief.judge_range(v, "< 1.0.0"))
        for text in NOT_TEXT + ("", "v", "1.0", "1.0.0.0", "1.0.0-rc.1", "v2026.9.24", "1000.0.0", "１.０.０",
                                "1.0.0\n2", " 1.0.0 x", "-1.0.0", "1..0", "one.two.three"):
            with self.subTest(text=text):
                self.assertIsNone(brief.ver(text))      # none of them is a version, and none is an error
        self.assertEqual((1, 0, 0), brief.ver(" v1.0.0 "))

    def test_an_advisory_of_any_shape(self):
        rng = random.Random(476)
        for a in NOT_TEXT + tuple(random_thing(rng) for _ in range(5000)):
            with self.subTest(a=a):
                answer, name, detail, unread = brief.judge_advisory((1, 1, 2), a)
                self.assertIn(answer, ANSWERS)
                self.assertIsInstance(name, str)
                self.assertIsInstance(detail, str)
                self.assertIsInstance(unread, list)

    def test_the_three_answers_are_all_true(self):
        # So `if judge_range(...)`, written by mistake, reports an advisory and never hides one.
        self.assertTrue(all(ANSWERS))
        self.assertEqual(3, len(ANSWERS))


class Promise2_UnreadIsNeverNotCovered(unittest.TestCase):
    def test_a_range_that_cannot_be_read_is_unreadable_not_out(self):
        for spec in UNREADABLE_RANGES + NOT_TEXT:
            with self.subTest(spec=spec):
                self.assertEqual(brief.UNREADABLE, brief.judge_range((1, 1, 2), spec))

    def test_ranges_that_can_be_read_are_in_or_out(self):
        for spec, answer in (("< 1.1.3", brief.IN), ("<= 1.1.2", brief.IN), (">= 0.21.6, <= 1.1.2", brief.IN),
                             ("= 1.1.2", brief.IN), (" >=v1.0.0 ,<  2.0.0 ", brief.IN), ("< 1.1.2", brief.OUT),
                             ("> 1.1.2", brief.OUT), (">= 0.21.6, <= 1.0.8", brief.OUT), ("= 1.1.3", brief.OUT),
                             ("<= 999.999.999", brief.IN), (">= 0.0.0", brief.IN)):
            with self.subTest(spec=spec):
                self.assertEqual(answer, brief.judge_range((1, 1, 2), spec))

    def test_an_advisory_with_nothing_readable_is_unreadable(self):
        for vulns in (None, [], [{}], [{"vulnerable_version_range": None}], "< 1.0.0",
                      [{"vulnerable_version_range": r} for r in UNREADABLE_RANGES]):
            with self.subTest(vulns=vulns):
                self.assertEqual(brief.UNREADABLE, brief.judge_advisory((1, 1, 2), {"vulnerabilities": vulns})[0])

    def test_a_covering_range_is_found_among_broken_ones(self):
        vulns = [None, 5, {}, {"vulnerable_version_range": "*"}, {"vulnerable_version_range": "<= 1.1.2"}, "x"]
        self.assertEqual(brief.IN, brief.judge_advisory((1, 1, 2), {"vulnerabilities": vulns})[0])

    def test_not_urgent_is_never_said_over_advisories_that_were_not_all_judged(self):
        unjudged = ({"ghsa_id": "GHSA-dates", "vulnerabilities": [{"vulnerable_version_range": ">= 2026.8.13"}]},
                    {"ghsa_id": "GHSA-none", "vulnerabilities": []}, {"ghsa_id": "GHSA-nothing"}, {}, None, 7, "x")
        for a in unjudged:
            with self.subTest(a=a):
                lines, wake = World(latest="v999.0.0", advisories=[a]).check()
                text = "\n".join(lines)
                self.assertNotIn(NOT_URGENT, text)
                self.assertIn("NOT JUDGED", text)
                self.assertTrue(wake)

    def test_not_urgent_is_never_said_when_the_advisories_could_not_be_had(self):
        for answer in hostile_answers():
            if answer == []:
                continue          # no advisories at all is an answer: none covers the running version
            with self.subTest(answer=answer):
                lines, wake = World(latest="v999.0.0", advisories=answer).check()
                text = "\n".join(lines)
                self.assertNotIn(NOT_URGENT, text)
                self.assertTrue("NOT CHECKED" in text or "NOT JUDGED" in text, text)
                self.assertTrue(wake)

    def test_not_urgent_is_never_said_when_the_running_version_is_not_a_version(self):
        for running in ("v2026.9.24", "v1000.0.0"):
            with self.subTest(running=running), mock.patch.object(
                    brief.subprocess, "run", side_effect=FileNotFoundError("hermes")):
                lines, wake = World(running=running, advisories=[COVERS]).check()
                text = "\n".join(lines)
                self.assertNotIn(NOT_URGENT, text)
                self.assertIn("NOT CHECKED", text)
                self.assertTrue(wake)

    def test_random_advisory_lists(self):
        rng = random.Random(2644)
        for _ in range(400):
            advs = [random_thing(rng) for _ in range(rng.randint(1, 4))]
            lines, wake = World(latest="v999.0.0", advisories=advs).check()
            text = "\n".join(lines)
            self.assertNotIn("FAILED", text, advs)
            if any(brief.judge_advisory((1, 1, 2), a)[0] == brief.UNREADABLE for a in advs):
                self.assertNotIn(NOT_URGENT, text, advs)
                self.assertIn("NOT JUDGED", text, advs)

    def test_more_advisories_than_one_page_are_all_read(self):
        old = {"ghsa_id": "GHSA-old", "vulnerabilities": [{"vulnerable_version_range": "< 0.1.0"}]}
        world = World(advisories=[])
        pages = [[old] * 100, [old] * 100, [COVERS]]
        answer = world.http

        def paged(url, token=None, data=None):
            if "security-advisories" in url:
                return 200, pages[int(url.rsplit("page=", 1)[1]) - 1]
            return answer(url, token, data)
        world.http = paged
        self.assertIn("URGENT", world.text())             # the one that covers is on the third page


class Promise3_EachPartFailsByItself(unittest.TestCase):
    def test_whatever_any_source_answers_the_check_returns_lines(self):
        for source, _ in SOURCES:
            for answer in hostile_answers():
                with self.subTest(source=source, answer=answer):
                    lines, wake = World(**{"latest": "v999.0.0", "advisories": [COVERS], source: answer}).check()
                    self.assertIsInstance(lines, list)
                    self.assertTrue(all(isinstance(l, str) for l in lines))
                    self.assertIsInstance(wake, bool)

    def test_urgent_is_told_whatever_else_is_broken(self):
        for source, _ in SOURCES:
            if source in ("helmrelease", "advisories"):
                continue          # without these two nothing can be compared: the next two tests
            for answer in hostile_answers():
                with self.subTest(source=source, answer=answer):
                    lines, wake = World(latest="v999.0.0", advisories=[COVERS], **{source: answer}).check()
                    self.assertIn("    - GHSA-covers (high), fixed in 2.0.0: it covers what runs", lines)
                    self.assertTrue(wake)

    def test_without_the_manifest_the_brief_says_it_was_told_nothing(self):
        for answer in hostile_answers():
            if isinstance(answer, str):
                continue          # a text without the tag: the check then asks `hermes --version`
            with self.subTest(answer=answer):
                lines, wake = World(advisories=[COVERS], helmrelease=answer).check()
                self.assertEqual(1, len(lines))
                self.assertIn("FAILED and told you nothing today", lines[0])
                self.assertTrue(wake)

    def test_a_failed_part_is_named_and_the_others_still_speak(self):
        broken = urllib.error.HTTPError("https://x", 403, "rate limit exceeded", None, None)
        text = World(latest="v999.0.0", mirrored=["v999.0.0"], advisories=broken).text()
        self.assertIn("- NOT CHECKED today, so nothing here says it is fine: upstream's security advisories: "
                      "HTTPError", text)
        self.assertIn("- running: v1.1.2", text)
        self.assertIn("v999.0.0 is ready", text)
        text = World(latest="v999.0.0", advisories=[COVERS], pulls=broken).text()
        self.assertIn("NOT CHECKED today, so nothing here says it is fine: the open pull requests", text)
        self.assertIn("URGENT", text)

    def test_a_mirror_that_could_not_be_asked_starts_no_workflow(self):
        token = os.path.join(tempfile.mkdtemp(), "actions-token")
        with open(token, "w") as f:
            f.write("t")
        for source in ("token", "tags"):
            for answer in hostile_answers():
                with self.subTest(source=source, answer=answer):
                    world = World(latest="v999.0.0", **{source: answer})
                    text = world.text(dispatch=True, TOKEN_FILE=token)
                    self.assertNotIn("dispatch", world.asked)
                    self.assertIn("- in our mirror: could not be asked today", text)
                    self.assertIn(brief.UPGRADE + "not known today", text)
        world = World(latest="v999.0.0", mirrored=[])      # asked, and the mirror lacks it: this does start one
        self.assertIn("mirror sync started just now", world.text(dispatch=True, TOKEN_FILE=token))
        self.assertIn("dispatch", world.asked)

    def test_a_state_file_of_any_content(self):
        for content in ("", "[]", "5", "null", "{", '"x"', '{"seen_prs": 5, "seen_unread": "x", "seen_drift": 3, '
                        '"upstream_latest": 7, "seen_upgrade": [], "dispatched": {}}'):
            with self.subTest(content=content):
                world = World(latest="v999.0.0", advisories=[COVERS])
                with open(world.state, "w") as f:
                    f.write(content)
                lines, wake = world.check()
                self.assertIn("URGENT", "\n".join(lines))
                self.assertNotIn("FAILED", "\n".join(lines))

    def test_a_part_that_failed_does_not_forget_what_was_told(self):
        dates = {"ghsa_id": "GHSA-dates", "vulnerabilities": [{"vulnerable_version_range": ">= 2026.8.13"}]}
        world = World(advisories=[dates])
        self.assertTrue(world.check()[1])                  # told once
        self.assertEqual(([], False), world.check())
        world.answers["advisories"] = TimeoutError("timed out")
        self.assertTrue(world.check()[1])                  # a day without an answer
        world.answers["advisories"] = [dates]
        self.assertEqual(([], False), world.check())       # and it is not told as new again

    def test_every_source_the_check_asks_is_in_the_table_above(self):
        token = os.path.join(tempfile.mkdtemp(), "actions-token")
        with open(token, "w") as f:
            f.write("t")
        world = World(latest="v999.0.0", mirrored=[])
        world.check(dispatch=True, TOKEN_FILE=token)
        self.assertEqual([], world.unknown)
        self.assertEqual({source for source, _ in SOURCES}, set(world.asked))


class Promise4_WhatRunsIsWhatWasTested(unittest.TestCase):
    def volume(self, change=None, drop=None):
        """A folder like the one on the volume: the scripts of this folder, one changed or absent."""
        folder = tempfile.mkdtemp()
        for item in listing():
            if item["name"].endswith(".py") and item["name"] != drop:
                shutil.copy(os.path.join(HERE, item["name"]), folder)
        if change:
            with open(os.path.join(folder, change), "a") as f:
                f.write("# changed on the volume only\n")
        return folder

    def test_the_same_scripts_say_nothing(self):
        self.assertEqual(([], False), World().check(HERE=self.volume()))

    def test_a_script_that_differs_or_is_absent_is_named_once(self):
        for kw, said in (({"change": "daily_brief.py"}, "daily_brief.py (differs)"),
                         ({"drop": "version_note.py"}, "version_note.py (not here)")):
            with self.subTest(**kw):
                world, folder = World(), self.volume(**kw)
                lines, wake = world.check(HERE=folder)
                self.assertTrue(wake)
                self.assertIn(said, "\n".join(lines))
                self.assertIn("which are the tested ones", "\n".join(lines))
                self.assertEqual(([], False), world.check(HERE=folder))       # the next morning
                # ... and again with any other news about upgrades:
                world.answers["release"] = {"tag_name": "v999.0.0"}
                self.assertIn(said, "\n".join(world.check(HERE=folder)[0]))

    def test_the_tests_and_other_files_on_main_are_not_expected_on_the_volume(self):
        names = [i["name"] for i in listing()]
        self.assertIn("test_upgrade_contract.py", names)
        self.assertIn("README.md", names)
        folder = self.volume()
        for name in os.listdir(folder):
            if name.startswith("test_"):
                os.remove(os.path.join(folder, name))
        self.assertEqual(([], False), World().check(HERE=folder))

    def test_a_listing_without_scripts_is_a_failure_not_a_match(self):
        for answer in ([], [{"name": "README.md", "sha": "x"}]):
            with self.subTest(answer=answer):
                lines, wake = World(scripts=answer).check()
                self.assertIn("NOT CHECKED", "\n".join(lines))
                self.assertTrue(wake)

    def test_the_state_file_holds_what_json_can_hold(self):
        world = World(latest="v999.0.0", advisories=[COVERS])
        world.check(HERE=self.volume(change="daily_brief.py"))
        self.assertEqual(["daily_brief.py (differs)"], world.saved()["seen_drift"])
        json.dumps(world.saved())


class Promise5_APromptThatIsNotMainsIsNamed(unittest.TestCase):
    JOBS = {"daily-brief": prompt("daily-brief")}
    ROUTES = {name: prompt(name) for name in ("flux-image-news", "flux-version-news")}

    def test_mains_prompts_saved_with_or_without_the_last_line_break_say_nothing(self):
        self.assertEqual(([], False), World().check())
        world = World()
        world.hermes({n: p + "\n" for n, p in self.JOBS.items()}, {n: p + "\n" for n, p in self.ROUTES.items()})
        self.assertEqual(([], False), world.check())

    def test_a_prompt_that_differs_or_has_no_job_or_route_is_named_once(self):
        cases = ((({"daily-brief": self.JOBS["daily-brief"] + " And be brief."}, self.ROUTES), "daily-brief (differs)"),
                 ((self.JOBS, {**self.ROUTES, "flux-image-news": ""}), "flux-image-news (differs)"),
                 (({}, self.ROUTES), "daily-brief (no job or route of this name)"),
                 ((self.JOBS, {"flux-image-news": self.ROUTES["flux-image-news"]}),
                  "flux-version-news (no job or route of this name)"))
        for saved, said in cases:
            with self.subTest(said):
                world = World()
                world.hermes(*saved)
                lines, wake = world.check()
                self.assertTrue(wake)
                self.assertIn(said, "\n".join(lines))
                self.assertIn("Nothing installs a prompt", "\n".join(lines))
                self.assertEqual(([], False), world.check())       # the next morning
                world.answers["release"] = {"tag_name": "v999.0.0"}  # ... and again with other news
                self.assertIn(said, "\n".join(world.check()[0]))

    def test_a_prompt_of_his_own_that_main_does_not_have_is_not_named(self):
        world = World()
        world.hermes({**self.JOBS, "his-own-job": "whatever he likes"}, {**self.ROUTES, "his-own-route": "his"})
        self.assertEqual(([], False), world.check())

    def test_a_listing_without_prompts_is_a_failure_not_a_match(self):
        for answer in ([], [{"name": "README.md", "sha": "x"}]):
            with self.subTest(answer=answer):
                lines, wake = World(prompts=answer).check()
                self.assertIn("NOT CHECKED today, so nothing here says it is fine: whether Hermes's prompts",
                              "\n".join(lines))
                self.assertTrue(wake)

    def test_his_files_of_any_content_are_never_taken_as_in_step(self):
        good_jobs = json.dumps({"jobs": [{"name": "daily-brief", "prompt": self.JOBS["daily-brief"]}]})
        good_routes = json.dumps({n: {"prompt": p} for n, p in self.ROUTES.items()})
        wrong = (None, "", "{", "null", "5", '"x"', "[]", "{}", '{"jobs": null}', '{"jobs": {}}', '{"jobs": [null, 5]}',
                 '{"jobs": [{"name": "daily-brief"}]}', '{"jobs": [{"name": "daily-brief", "prompt": 5}]}',
                 '{"jobs": [{"name": 5, "prompt": "x"}]}', '{"flux-image-news": null}', '{"flux-image-news": "x"}',
                 '{"flux-image-news": {"prompt": ["x"]}}', "\x00")
        for which in ("jobs", "routes"):
            for content in wrong:
                with self.subTest(which=which, content=content):
                    world = World()
                    world.hermes(self.JOBS, self.ROUTES)
                    for path, text in ((world.jobs, good_jobs), (world.routes, good_routes)):
                        with open(path, "w") as f:
                            f.write(text)
                    path = world.jobs if which == "jobs" else world.routes
                    if content is None:
                        os.remove(path)
                    else:
                        with open(path, "w") as f:
                            f.write(content)
                    lines, wake = world.check()
                    text = "\n".join(lines)
                    self.assertTrue(wake, "his files did not hold main's prompts, and the brief said nothing")
                    self.assertTrue("NOT CHECKED today" in text or "prompts that are not the ones on" in text, text)

    def test_random_content_in_his_files_never_stops_the_check(self):
        rng = random.Random(20261231)
        for _ in range(400):
            world = World()
            for path in (world.jobs, world.routes):
                with open(path, "w") as f:
                    json.dump(random_thing(rng), f)
            lines, wake = world.check()
            self.assertIsInstance(lines, list)
            self.assertTrue(wake)

    def test_a_routes_secret_is_never_said_and_never_kept(self):
        for saved in ((self.JOBS, self.ROUTES), ({}, {**self.ROUTES, "flux-image-news": "changed"}),
                      (self.JOBS, {"flux-image-news": 5})):
            world = World(latest="v999.0.0", advisories=[COVERS])
            world.hermes(*saved)
            with open(world.routes) as f:
                self.assertIn(SECRET, f.read())               # it is there to be leaked
            text = world.text()
            self.assertNotIn(SECRET, text)
            with open(world.state) as f:
                self.assertNotIn(SECRET, f.read())
        with open(world.routes, "w") as f:                     # and not through an error message either
            f.write('{"flux-image-news": {"secret": "%s", "prompt": "x"' % SECRET)
        self.assertNotIn(SECRET, world.text())

    def test_the_state_file_holds_what_was_named(self):
        world = World()
        world.hermes({}, self.ROUTES)
        world.check()
        self.assertEqual(["daily-brief (no job or route of this name)"], world.saved()["seen_prompts"])


def own(**outstanding):
    """brain.py's answer, with everything committed and pushed unless said otherwise."""
    return {"changes": [], "refused": {}, "bad": [], "left": {}, "unpushed": 0, "files": 7, "listed": True,
            **outstanding}


class Promise6_WhatHeWroteAndDidNotCommitIsNamed(unittest.TestCase):
    OUTSTANDING = (
        ({"changes": [("memories/MEMORY.md", "changed")]}, "not committed, 1 file(s): memories/MEMORY.md (changed)"),
        ({"changes": [(f"notes/{n}.md", "new") for n in range(15)]}, "not committed, 15 file(s): notes/0.md (new)"),
        ({"unpushed": 3}, "committed and not pushed: 3 commit(s)"),
        ({"refused": {"memories/MEMORY.md": "a GitHub token"}}, "refused, and it stops every commit"),
        ({"bad": ["../x"]}, "the list has 1 line(s) that cannot be used"),
    )

    def test_all_of_it_there_or_no_checkout_yet_says_nothing(self):
        for answer in (None, own(), own(left={"skills/a.png": "not text"}, files=0)):
            with self.subTest(answer=answer):
                world = World()
                world.own = answer
                self.assertEqual(([], False), world.check())

    def test_each_thing_that_waits_is_named_once_and_again_with_other_news(self):
        for outstanding, said in self.OUTSTANDING:
            with self.subTest(said):
                world = World()
                world.own = own(**outstanding)
                lines, wake = world.check()
                self.assertTrue(wake)
                self.assertIn(said, "\n".join(lines))
                self.assertIn("tell the human what is waiting", "\n".join(lines))
                self.assertEqual(([], False), world.check())            # the next morning, nothing new
                world.answers["release"] = {"tag_name": "v999.0.0"}       # ... and again with other news
                self.assertIn(said, "\n".join(world.check()[0]))

    def test_it_wakes_again_when_what_waits_changes(self):
        world = World()
        world.own = own(changes=[("memories/MEMORY.md", "changed")])
        self.assertTrue(world.check()[1])
        self.assertFalse(world.check()[1])
        world.own = own(changes=[("memories/MEMORY.md", "changed"), ("memories/USER.md", "new")])
        self.assertTrue(world.check()[1])
        world.own = own()
        self.assertEqual(([], False), world.check())
        world.own = own(changes=[("memories/MEMORY.md", "changed")])      # the same again, after a clean day
        self.assertTrue(world.check()[1])

    def test_an_answer_that_could_not_be_had_is_not_fine(self):
        for answer in (OSError("no volume"), ImportError("No module named 'brain'"), ValueError("x"),
                       RecursionError(), KeyError("x"), "committed", 5, [], ["x"], True,
                       {"changes": 5}, {"changes": [5]}, {"changes": ["x"]}, {"refused": [1]}, {"refused": "x"},
                       {"changes": [("a", "new")], "refused": 5}):
            with self.subTest(answer=answer):
                world = World()
                world.own = answer
                lines, wake = world.check()
                self.assertTrue(wake, "nothing was known about his files, and the brief said nothing")
                self.assertIn("NOT CHECKED today, so nothing here says it is fine: whether what Hermes wrote",
                              "\n".join(lines))

    def test_no_answer_of_any_shape_stops_the_brief_or_hides_what_else_it_knows(self):
        rng = random.Random(20261231)
        for _ in range(300):
            world = World(advisories=[COVERS])
            world.own = random_thing(rng)
            lines, wake = world.check()
            self.assertIn("URGENT", "\n".join(lines))
            self.assertTrue(wake)

    def test_the_brief_asks_brain_py_and_nothing_else(self):
        """The world above stands in for brain.py. This holds the brief to the real one."""
        import brain
        with mock.patch.object(brain, "state", return_value=own(unpushed=2)):
            self.assertEqual(brief.own_files(), ["committed and not pushed: 2 commit(s)"])


if __name__ == "__main__":
    unittest.main()
