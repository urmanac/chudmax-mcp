"""python3 -m unittest discover -s tools/hermes"""
import json
import os
import subprocess
import sys
import tempfile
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
        self.env = dict(os.environ, VERSION_STATE=os.path.join(self.dir.name, "state.json"))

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
