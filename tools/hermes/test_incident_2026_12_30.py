"""POINT-IN-TIME tests: the morning of 2026-12-30, replayed.

That morning the brief said "Hermes upgrade check FAILED and told you nothing today: TypeError: '>='
not supported between instances of 'tuple' and 'NoneType'". The evening before, upstream had published
GHSA-2x44-5wj9-476c, the first advisory with a range in date-style versions ('>= 2026.8.13, <= 2026.9.24').

These tests use upstream's advisory list as it stood that day (fixtures/upstream-advisories-2026-12-30.json,
trimmed to the fields the check reads). They show that this failure is repaired and what the brief says
on that data. That is all they show: the data is one day's, and the next surprise from upstream will
have another shape. What keeps the kind of failure away is in test_upgrade_contract.py.
"""
import json
import os
import unittest

from test_world import HERE, World

with open(os.path.join(HERE, "fixtures", "upstream-advisories-2026-12-30.json")) as f:
    THAT_DAY = json.load(f)
DATE_RANGE = "'>= 2026.8.13, <= 2026.9.24'"


class TheMorningOf20261230(unittest.TestCase):
    def test_the_data_is_that_days(self):
        ranges = [v["vulnerable_version_range"] for a in THAT_DAY for v in a["vulnerabilities"]]
        self.assertEqual(9, len(THAT_DAY))
        self.assertIn(">= 2026.8.13, <= 2026.9.24", ranges)

    def test_the_check_no_longer_fails_on_it(self):
        text = World(running="v1.1.2", advisories=THAT_DAY).text()
        self.assertNotIn("FAILED", text)
        self.assertNotIn("NOT CHECKED", text)
        self.assertNotIn("TypeError", text)

    def test_what_ran_that_day_was_not_covered(self):
        # v1.1.2 ran. With an upgrade waiting, the brief may say "not urgent": all nine were judged.
        text = World(running="v1.1.2", latest="v999.0.0", advisories=THAT_DAY).text()
        self.assertIn("- not urgent: no published upstream security advisory covers the running version "
                      "(9 advisories checked)", text)
        self.assertNotIn("URGENT:", text)
        self.assertNotIn("NOT JUDGED", text)

    def test_the_date_range_is_told_once_and_not_again(self):
        world = World(running="v1.1.2", advisories=THAT_DAY)
        lines, wake = world.check()
        self.assertTrue(wake)
        self.assertIn("    - GHSA-2x44-5wj9-476c (high): " + DATE_RANGE, lines)
        self.assertIn("judged by its other ranges", "\n".join(lines))
        self.assertEqual(([], False), world.check())      # the next morning: nothing new, nothing said

    def test_the_version_before_the_fix_would_have_been_urgent(self):
        # v1.0.7 is inside '>= 0.21.6, <= 1.0.8', the same advisory's range in release versions.
        lines, wake = World(running="v1.0.7", advisories=THAT_DAY).check()
        self.assertTrue(wake)
        self.assertIn("- URGENT: published security advisories cover the running version:", lines)
        self.assertTrue(any(l.startswith("    - GHSA-2x44-5wj9-476c (high), fixed in 1.1.0: ") for l in lines), lines)


if __name__ == "__main__":
    unittest.main()
