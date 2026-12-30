"""The upgrade check against canned answers: no network. What it says on an ordinary day."""
import unittest

from test_world import World, brief, real_manifest


class UpgradeCheck(unittest.TestCase):
    def check(self, latest, mirrored, pulls=()):
        # The real HelmRelease from this repo: the check must find the tag in the manifest as it is.
        world = World(latest=latest, mirrored=mirrored, pulls=pulls, helmrelease=real_manifest())
        lines = world.check()[0]
        self.assertEqual([], world.unknown)
        return lines

    def upgrade(self, lines):
        return [l for l in lines if l.startswith(brief.UPGRADE)]

    def test_in_the_mirror(self):
        lines = self.check("v999.0.0", ["v999.0.0"])
        self.assertIn("the tag on chudmax-mcp main", "\n".join(lines))
        self.assertIn("v999.0.0 is ready", self.upgrade(lines)[0])
        self.assertIn("has not opened yet", "\n".join(lines))

    def test_the_pull_request_is_linked(self):
        pr = {"number": 7, "head": {"ref": "review/hermes-image"}, "title": "t", "html_url": "https://x/7",
              "created_at": "2026-12-23T00:00:00Z"}
        text = "\n".join(self.check("v999.0.0", ["v999.0.0"], [pr]))
        self.assertIn("https://x/7", text)
        self.assertNotIn("NOT the Hermes upgrade", text)

    def test_not_in_the_mirror(self):
        self.assertIn("not possible yet", self.upgrade(self.check("v999.0.0", []))[0])

    def test_nothing_newer(self):
        self.assertEqual([], self.check("v0.0.1", []))

    def test_not_urgent_is_said_when_every_advisory_was_read_and_none_covers(self):
        world = World(latest="v999.0.0", advisories=[
            {"ghsa_id": "GHSA-a", "severity": "high", "summary": "s",
             "vulnerabilities": [{"vulnerable_version_range": "< 1.0.0", "patched_versions": "1.0.0"}]}])
        self.assertIn("- not urgent: no published upstream security advisory covers the running version "
                      "(1 advisories checked). Do not claim a security fix.", world.text())

    def test_urgent_names_the_advisory_and_its_fix(self):
        world = World(running="v1.0.7", advisories=[
            {"ghsa_id": "GHSA-a", "cve_id": "CVE-1", "severity": "high", "summary": "s",
             "vulnerabilities": [{"vulnerable_version_range": ">= 0.21.6, <= 1.0.8", "patched_versions": "1.1.0"}]}])
        lines, wake = world.check()
        self.assertTrue(wake)
        self.assertIn("    - CVE-1 (high), fixed in 1.1.0: s", lines)


if __name__ == "__main__":
    unittest.main()
