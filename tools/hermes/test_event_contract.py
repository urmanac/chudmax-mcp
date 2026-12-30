"""python3 -m unittest discover -s tools/hermes

RECURRENCE tests of the three scripts that Hermes's webhook routes run: upstream_event.py,
version_event.py, version_note.py. One promise, the one the brief broke on 2026-12-30 for another
source: what arrives is somebody else's JSON, and no shape of it is an error. Whatever the event
and whatever is in the script's own state file, the script ends with 0 and prints nothing or one
{"facts": text}. Tried against wrong shapes written by hand and against random ones.

These keep the kind of failure away. They do not show what a good event says: test_version_event.py
and test_upstream_event.py do.
"""
import contextlib
import io
import json
import os
import random
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import upstream_event  # noqa: E402
import version_event  # noqa: E402
import version_note  # noqa: E402
from test_world import World, brief  # noqa: E402

IMG = "ghcr.io/urmanac/charts/traefik"
GOOD = {"involvedObject": {"kind": "ImagePolicy", "namespace": "flux-system", "name": upstream_event.POLICY},
        "message": f"Latest image tag for {IMG} resolved to v1.2.0 (previously {IMG}:v1.1.2)"}
NOT_THE_EXPECTED_KIND = (None, True, 0, 5, 3.5, "", "text", [], ["x"], [[]], {}, {"kind": "ImagePolicy"},
                         [{"kind": "ImagePolicy"}])


def wrong_events():
    """Events with one thing, or everything, of another kind than expected."""
    yield from NOT_THE_EXPECTED_KIND                        # the whole event
    for thing in NOT_THE_EXPECTED_KIND:
        yield {**GOOD, "involvedObject": thing}
        yield {**GOOD, "message": thing}
        yield {"involvedObject": thing, "message": thing}
        for field in ("kind", "name", "namespace"):
            yield {**GOOD, "involvedObject": {**GOOD["involvedObject"], field: thing}}
    yield {"message": GOOD["message"]}
    yield {"involvedObject": GOOD["involvedObject"]}
    for message in ("resolved to v", "resolved to v1.2", "resolved to v1.2.0.0", "resolved to v１.２.０",
                    "resolved to v99999999999999999999.0.0", "resolved to v2026.9.24",
                    f"Latest image tag for {IMG} resolved to  (previously {IMG}:)",
                    f"Latest image tag for {IMG} resolved to ١.٢.٣ (previously {IMG}:١.٢.٠)",
                    f"Latest image tag for {IMG} resolved to 1.2.3 (previously {IMG}:\x00)",
                    "resolved to v1.2.0\nresolved to v9.9.9", "\x00", "💥" * 50):
        yield {**GOOD, "message": message}


def wrong_texts():
    """What can arrive in place of JSON."""
    return ("", " ", "{", "[", "null", "NaN", "Infinity", "-", "{'a': 1}", "\x00", "\ufeff{}",
            "[" * 5000 + "]" * 5000, '{"a":' * 3000 + "1" + "}" * 3000, json.dumps(GOOD) + json.dumps(GOOD))


def random_thing(rng, depth=0):
    kind = rng.randrange(8 if depth < 3 else 5)
    if kind == 0:
        return rng.choice([None, True, False, 0, 1, -1, 2.5])
    if kind in (1, 2):
        return rng.choice(["ImagePolicy", upstream_event.POLICY, "traefik.newest", "flux-system", "",
                           GOOD["message"], "resolved to v1.2.0", "resolved to v0.0.1", IMG, "v1.2.0"])
    if kind in (3, 4):
        return rng.choice([GOOD["involvedObject"], GOOD["message"], GOOD])
    if kind == 5:
        return [random_thing(rng, depth + 1) for _ in range(rng.randrange(4))]
    keys = ["involvedObject", "message", "kind", "name", "namespace", "upstream_latest", IMG]
    return {rng.choice(keys): random_thing(rng, depth + 1) for _ in range(rng.randrange(5))}


STATES = (None, "", "{", "null", "[]", '"x"', "5", '{"upstream_latest": 5}', '{"upstream_latest": ["v1.0.0"]}',
          '{"upstream_latest": "not a version"}', '{"%s": 5}' % IMG, '{"%s": null}' % IMG,
          '{"seen_prs": 1, "seen_unread": "x", "seen_drift": {}}')


class AnyEventEndsWithZero(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.n = 0

    def send(self, script, text, state=None):
        """(exit code, printed) of one script for one event text, with this text in its state file."""
        self.n += 1
        world = World(running="v1.1.2")
        paths = {"brief": world.state, "version": os.path.join(self.folder, f"v{self.n}.json"),
                 "news": os.path.join(self.folder, f"n{self.n}.jsonl")}
        if state is not None:
            for key in ("brief", "version"):
                with open(paths[key], "w") as f:
                    f.write(state)
        out = io.StringIO()
        with mock.patch.multiple(brief, http=world.http, STATE=world.state), \
                mock.patch.multiple(version_event, STATE=paths["version"], WAIT=0), \
                mock.patch.object(version_note, "NEWS", paths["news"]), \
                mock.patch.dict(os.environ, {"BRIEF_NO_DISPATCH": "1"}), \
                mock.patch.object(sys, "stdin", io.StringIO(text)), contextlib.redirect_stdout(out):
            code = script.main()
        return code, out.getvalue()

    def check(self, script, text, state=None):
        code, printed = self.send(script, text, state)
        self.assertEqual(0, code)
        if printed:
            said = json.loads(printed)
            self.assertEqual(["facts"], list(said))
            self.assertIsInstance(said["facts"], str)
        return printed

    def test_events_of_the_wrong_shape(self):
        for script in (upstream_event, version_event, version_note):
            for payload in wrong_events():
                with self.subTest(script=script.__name__, event=payload):
                    self.check(script, json.dumps(payload))

    def test_text_that_is_not_an_event(self):
        for script in (upstream_event, version_event, version_note):
            for text in wrong_texts():
                with self.subTest(script=script.__name__, text=text[:30]):
                    self.assertEqual("", self.check(script, text))

    def test_a_state_file_of_any_shape_under_a_good_event(self):
        for script in (upstream_event, version_event, version_note):
            for state in STATES:
                with self.subTest(script=script.__name__, state=state):
                    printed = self.check(script, json.dumps(GOOD), state)
                    if script is not version_note:           # a spoiled state file does not hide the news
                        self.assertIn("v1.2.0", printed)

    def test_random_events_and_random_state(self):
        rng = random.Random(20261230)
        told = 0
        for i in range(1500):
            script = (upstream_event, version_event, version_note)[i % 3]
            payload = random_thing(rng)
            state = json.dumps(random_thing(rng)) if rng.random() < 0.3 else None
            try:
                told += bool(self.check(script, json.dumps(payload), state))
            except Exception as e:
                self.fail(f"{script.__name__} on {payload!r} with state {state!r}: {type(e).__name__}: {e}")
        self.assertGreater(told, 5)                          # some random events were real news


if __name__ == "__main__":
    unittest.main()
