"""The upgrade check against canned answers: no network."""
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import daily_brief as brief  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")


class UpgradeCheck(unittest.TestCase):
    def check(self, latest, mirrored):
        with open(os.path.join(ROOT, brief.HELMRELEASE)) as f:
            hr = f.read()

        def http(url, token=None, data=None):
            for part, answer in (("raw.githubusercontent", hr), ("releases/", {"tag_name": latest}),
                                 ("hub.docker", {}), ("/token?", {"token": "t"}),
                                 ("/tags/list", {"tags": mirrored}), ("/pulls", []), ("advisories", [])):
                if part in url:
                    return 200, answer
            raise AssertionError(url)
        with mock.patch.object(brief, "http", http), mock.patch.object(brief, "STATE", "/nonexistent/s"), \
                mock.patch.dict(os.environ, BRIEF_NO_DISPATCH="1"):
            return brief.upgrade_check()[0]

    def upgrade(self, lines):
        return [l for l in lines if l.startswith(brief.UPGRADE)]

    def test_in_the_mirror(self):
        lines = self.check("v999.0.0", ["v999.0.0"])
        self.assertIn("the tag on chudmax-mcp main", "\n".join(lines))
        self.assertIn("release v999.0.0 on Hermes's row in flux-retro", self.upgrade(lines)[0])

    def test_not_in_the_mirror(self):
        self.assertIn("not possible yet", self.upgrade(self.check("v999.0.0", []))[0])

    def test_nothing_newer(self):
        self.assertEqual([], self.check("v0.0.1", []))


if __name__ == "__main__":
    unittest.main()
