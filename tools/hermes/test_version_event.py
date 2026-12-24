"""python3 -m unittest discover -s tools/hermes"""
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "version_event.py")
IMG = "ghcr.io/urmanac/charts/traefik"


def event(new="43.3.1", old="43.1.0", name="traefik.chart", kind="ImagePolicy", image=IMG):
    was = f" (previously {image}:{old})" if old else ""
    return {"involvedObject": {"kind": kind, "namespace": "flux-system", "name": name},
            "message": f"Latest image tag for {image} resolved to {new}{was}"}


class VersionEvent(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.env = dict(os.environ, VERSION_STATE=os.path.join(self.dir.name, "state.json"),
                        VERSION_WAIT="0")

    def tearDown(self):
        self.dir.cleanup()

    def run_script(self, payload):
        text = payload if isinstance(payload, str) else json.dumps(payload)
        r = subprocess.run([sys.executable, SCRIPT], input=text, env=self.env,
                           capture_output=True, text=True, check=True)
        return json.loads(r.stdout)["facts"] if r.stdout else None

    def test_a_new_version_is_told(self):
        out = self.run_script(event())
        self.assertIn(f"{IMG}: 43.1.0 -> 43.3.1", out)
        self.assertIn("flux-system/traefik.chart", out)
        self.assertIn("minor version", out)

    def test_the_same_release_is_told_once(self):
        self.assertTrue(self.run_script(event()))
        self.assertIsNone(self.run_script(event(name="traefik.chart.newest")))
        self.assertTrue(self.run_script(event(new="43.4.0", old="43.3.1")))

    def test_newest_says_it_may_be_out_of_range(self):
        self.assertIn("may be outside the range", self.run_script(event(name="traefik.chart.newest")))

    def start(self, payload):
        p = subprocess.Popen([sys.executable, SCRIPT], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             env=dict(self.env, VERSION_WAIT="2"), text=True)
        p.stdin.write(json.dumps(payload))
        p.stdin.close()
        self.addCleanup(p.stdout.close)
        self.addCleanup(p.wait)
        return p

    def test_the_range_speaks_first_when_both_policies_choose_a_version(self):
        # flux-retro 0.3.3, December 24: the .newest event came first and was the one told.
        newest = self.start(event(name="flux-retro.chart.newest"))
        time.sleep(0.5)
        ranged = self.start(event(name="flux-retro.chart"))
        self.assertIn("inside the range", ranged.stdout.read())
        self.assertEqual("", newest.stdout.read())
        self.assertEqual((0, 0), (ranged.wait(), newest.wait()))

    def test_newest_alone_is_told_after_the_wait(self):
        newest = self.start(event(new="44.0.0", name="traefik.chart.newest"))
        self.assertIn("may be outside the range", newest.stdout.read())

    def test_makes_the_folder_of_its_state(self):
        self.env["VERSION_STATE"] = os.path.join(self.dir.name, "not", "there", "state.json")
        self.assertIn("43.1.0 -> 43.3.1", self.run_script(event()))
        self.assertEqual("", self.run_script(event()))

    def test_major(self):
        self.assertIn("major version", self.run_script(event(new="v44.0.0", old="v43.3.1")))

    def test_a_registry_with_a_port(self):
        self.assertIn("v1.0.0 -> v1.1.0",
                      self.run_script(event(new="v1.1.0", old="v1.0.0", image="reg.example:5000/a/b")))

    def test_a_tag_that_is_not_a_version(self):
        out = self.run_script(event(new="main-abc-2", old="main-abb-1"))
        self.assertIn("main-abb-1 -> main-abc-2", out)
        self.assertNotIn("by its number", out)

    def test_not_news(self):
        for e in (event(old=None), event(new="43.1.0", old="43.3.1"), event(kind="HelmRelease"),
                  {"message": "x"}, [], "not json", ""):
            self.assertIsNone(self.run_script(e), e)


if __name__ == "__main__":
    unittest.main()
