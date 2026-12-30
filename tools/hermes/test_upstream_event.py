"""python3 -m unittest discover -s tools/hermes

ORDINARY-DAY tests of upstream_event.py, the script of the route flux-image-news: which events are
news of a new upstream release, and what the script tells and keeps. Examples chosen by hand.
test_event_contract.py tries the script against events of every wrong shape.
"""
import contextlib
import io
import json
import os
import sys
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import upstream_event  # noqa: E402
from test_world import World, brief  # noqa: E402


def event(tag="v1.2.0", name=upstream_event.POLICY, kind="ImagePolicy", message=None):
    image = "docker.io/nousresearch/hermes-agent"
    return {"involvedObject": {"kind": kind, "namespace": "flux-system", "name": name},
            "message": message or f"Latest image tag for {image} resolved to {tag} (previously {image}:v1.1.2)"}


def send(world, payload):
    """One event to the script in this world: (exit code, what it printed, parsed when it is JSON)."""
    text = payload if isinstance(payload, str) else json.dumps(payload)
    out = io.StringIO()
    with mock.patch.multiple(brief, http=world.http, STATE=world.state), \
            mock.patch.dict(os.environ, {"BRIEF_NO_DISPATCH": "1"}), \
            mock.patch.object(sys, "stdin", io.StringIO(text)), contextlib.redirect_stdout(out):
        code = upstream_event.main()
    printed = out.getvalue()
    return code, (json.loads(printed) if printed else None)


class UpstreamEvent(unittest.TestCase):
    def test_a_release_newer_than_what_runs_is_told_with_the_upgrade_check(self):
        world = World(running="v1.1.2", latest="v1.1.2")
        code, said = send(world, event("v1.2.0"))
        self.assertEqual(0, code)
        self.assertEqual(["facts"], list(said))
        self.assertIn("Flux reports a new upstream Hermes Agent release: v1.2.0.", said["facts"])
        self.assertIn(brief.UPGRADE, said["facts"])
        self.assertEqual("v1.2.0", world.saved()["upstream_latest"])
        self.assertIn("as Flux last reported it", said["facts"])     # upstream itself still says v1.1.2

    def test_the_release_that_already_runs_is_kept_and_not_told(self):
        world = World(running="v1.2.0")
        self.assertEqual((0, None), send(world, event("v1.2.0")))
        self.assertEqual("v1.2.0", world.saved()["upstream_latest"])

    def test_an_older_release_than_the_one_known_is_not_news(self):
        world = World(running="v1.1.2")
        send(world, event("v1.3.0"))
        self.assertEqual((0, None), send(world, event("v1.2.0")))
        self.assertEqual("v1.3.0", world.saved()["upstream_latest"])

    def test_the_same_release_again_is_told_again(self):
        world = World(running="v1.1.2")
        send(world, event("v1.2.0"))
        self.assertIsNotNone(send(world, event("v1.2.0"))[1])

    def test_events_that_are_not_this_news_say_and_keep_nothing(self):
        for what, payload in (("another policy", event(name="traefik.chart")),
                              ("another kind", event(kind="HelmRelease")),
                              ("no tag in the message", event(message="reconciliation finished")),
                              ("a date-style tag", event("v2026.9.24")),
                              ("not JSON", "resolved to v1.2.0"),
                              ("nothing", "")):
            with self.subTest(what):
                world = World(running="v1.1.2")
                self.assertEqual((0, None), send(world, payload))
                self.assertFalse(os.path.exists(world.state))
                self.assertEqual([], world.asked)


if __name__ == "__main__":
    unittest.main()
