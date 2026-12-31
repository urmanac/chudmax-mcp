"""python3 -m unittest discover -s tools/hermes

ORDINARY-DAY tests of brain.py: each designed case, once, with examples chosen by hand. They show
that it works today. They do not keep a kind of failure away; test_brain_contract.py does that.
"""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import brain  # noqa: E402
from test_brain_world import World, git  # noqa: E402


class Case(unittest.TestCase):
    def world(self, **kw):
        w = World(**kw)
        self.addCleanup(w.close)
        return w

    def ok(self, result):
        code, said = result
        self.assertEqual(code, 0, said)
        return said

    def refused(self, result):
        code, said = result
        self.assertEqual(code, 1, said)
        return said


class Setup(Case):
    def test_setup_makes_the_checkout_from_the_repository(self):
        w = self.world(checkout=False)
        self.assertIn("Make it once", self.refused(w.run("status")))
        self.assertIn("Made the checkout", self.ok(w.run("setup")))
        self.assertTrue(os.path.isdir(os.path.join(w.checkout, ".git")))
        self.assertIn("The checkout is there", self.ok(w.run("setup")))

    def test_without_a_list_nothing_is_allowed_in(self):
        w = self.world()
        w.write("memories/MEMORY.md", "a note\n")
        said = self.ok(w.run("status"))
        self.assertIn("there is no allowed.txt", said)
        self.assertNotIn("MEMORY.md", said)

    def test_wrong_use_is_exit_2(self):
        w = self.world()
        self.assertEqual(w.run("nonsense")[0], 2)
        self.assertEqual(w.run("commit", "-m", "x")[0], 2)       # no --model


class CommitAndPush(Case):
    def first(self):
        w = self.world()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        return w

    def test_status_names_what_is_not_committed(self):
        w = self.first()
        said = self.ok(w.run("status"))
        self.assertIn("not committed, 2 file(s): allowed.txt (new), memories/MEMORY.md (new)", said)

    def test_a_commit_stays_on_the_volume_until_it_is_pushed(self):
        w = self.first()
        before = w.tip()
        said = self.ok(w.commit("Start", "The first files."))
        self.assertIn("Committed", said)
        self.assertIn("Not pushed yet (1 commit(s))", said)
        self.assertEqual(w.tip(), before)
        self.assertIn("committed and not pushed: 1 commit(s)", self.ok(w.run("status")))

    def test_the_message_says_why_and_who(self):
        w = self.first()
        self.ok(w.commit("Start", "The first files."))
        message = git(w.checkout, "log", "-1", "--format=%an <%ae>%n%B").decode()
        self.assertEqual(message.strip().splitlines(), [
            "Hermes <hermes@chudmax.invalid>", "Start", "", "The first files.", "",
            f"Model: {w.MODEL}", "Harness: Hermes Agent v0.0.0 (a test)"])

    def test_the_message_can_come_from_a_file_or_from_stdin(self):
        w = self.first()
        self.ok(w.run("commit", "--model", w.MODEL, stdin="From stdin\n\nBecause.\n"))
        w.write("memories/MEMORY.md", "another note\n")
        w.write("message.txt", "From a file\n\nBecause.\n", top=w.top)
        self.ok(w.run("commit", "--model", w.MODEL, "-F", os.path.join(w.top, "message.txt")))
        self.assertEqual(git(w.checkout, "log", "--format=%s").decode().split("\n")[:2],
                         ["From a file", "From stdin"])

    def test_a_commit_without_an_explanation_is_refused(self):
        w = self.first()
        for message in ("Only a subject", "Subject\nno empty line\nhere", "\n\nno subject", "S" * 73 + "\n\nwhy"):
            said = self.refused(w.run("commit", "--model", w.MODEL, stdin=message))
            self.assertIn("needs an explanation", said)
        self.assertIn("which model", self.refused(w.run("commit", "--model", "", "-m", "S", "-m", "why")))
        self.assertEqual(git(w.checkout, "rev-list", "--count", "HEAD").strip(), b"1")

    def test_the_first_import_waits_for_the_humans_word(self):
        w = self.first()
        self.ok(w.commit())
        before = w.tip()
        self.assertIn("this is the first import", self.refused(w.run("push")))
        self.assertEqual(w.tip(), before)
        self.assertIn("Pushed 1 commit(s)", self.ok(w.run("push", "--first-import")))
        self.assertEqual(w.sent(), {"allowed.txt": b"memories/\n", "volume/memories/MEMORY.md": b"a note\n"})
        self.assertIn("everything allowed.txt lets in is committed and pushed (1 file(s))",
                      self.ok(w.run("status")))

    def test_later_pushes_need_no_word(self):
        w = self.first()
        self.ok(w.commit())
        self.ok(w.run("push", "--first-import"))
        w.write("memories/MEMORY.md", "a note\nand one more\n")
        w.write("memories/USER.md", "who\n")
        self.assertIn("memories/MEMORY.md (changed), memories/USER.md (new)", self.ok(w.run("status")))
        self.ok(w.commit())
        self.ok(w.run("push"))
        self.assertEqual(w.sent()["volume/memories/MEMORY.md"], b"a note\nand one more\n")
        w.remove("memories/USER.md")
        self.assertIn("memories/USER.md (removed)", self.ok(w.run("status")))
        self.ok(w.commit())
        self.ok(w.run("push"))
        self.assertNotIn("volume/memories/USER.md", w.sent())

    def test_nothing_to_do_is_said_and_is_no_error(self):
        w = self.first()
        self.ok(w.commit())
        self.assertIn("Nothing to commit", self.ok(w.commit()))
        self.ok(w.run("push", "--first-import"))
        self.assertIn("Nothing to push", self.ok(w.run("push")))

    def test_diff_shows_the_lines(self):
        w = self.first()
        self.ok(w.commit())
        self.assertIn("Nothing differs", self.ok(w.run("diff")))
        w.write("memories/MEMORY.md", "a note\nand one more\n")
        said = self.ok(w.run("diff"))
        self.assertIn("+and one more", said)
        self.assertIn("volume/memories/MEMORY.md", said)

    def test_a_push_stops_when_the_repository_moved(self):
        w = self.first()
        self.ok(w.commit())
        self.ok(w.run("push", "--first-import"))
        theirs = w.somebody_else_pushes()
        w.write("memories/MEMORY.md", "mine\n")
        self.ok(w.commit())
        said = self.refused(w.run("push"))
        self.assertIn("has commits this checkout does not have", said)
        self.assertIn("read what changed underneath", said)
        self.assertEqual(w.tip(), theirs)
        git(w.checkout, "rebase", "--quiet", "origin/brain")          # what the message says to do
        self.ok(w.run("push"))
        self.assertEqual(w.sent()["NOTE.md"], b"from elsewhere\n")
        self.assertEqual(w.sent()["volume/memories/MEMORY.md"], b"mine\n")


class TheList(Case):
    def test_a_line_names_a_file_or_a_folder_and_an_exclamation_mark_takes_out(self):
        w = self.world()
        for path in ("memories/MEMORY.md", "memories/MEMORY.md.lock", "skills/a/SKILL.md", "skills/.hub/index",
                     "plans/one.md", "other/not-listed.md", "NOTES.md"):
            w.write(path, "text\n")
        w.allow("# what goes in", "memories/", "skills", "NOTES.md", "", "!*.lock", "!skills/.hub/*")
        self.ok(w.commit())
        self.ok(w.run("push", "--first-import"))
        self.assertEqual(sorted(w.sent()), ["allowed.txt", "volume/NOTES.md", "volume/memories/MEMORY.md",
                                            "volume/skills/a/SKILL.md"])

    def test_what_is_left_out_is_named_and_does_not_stop_a_commit(self):
        w = self.world()
        w.write("notes/text.md", "text\n")
        w.write("notes/picture.png", b"\x89PNG\0\0")
        w.write("notes/latin1.txt", b"caf\xe9\n")
        w.write("notes/big.md", "x" * (brain.LIMIT + 1))
        w.write("notes/state.db", "text, but a database by name\n")
        w.write("sessions/one.json", "{}\n")
        os.symlink(os.path.join(w.root, "notes", "text.md"), os.path.join(w.root, "notes", "link.md"))
        w.allow("notes/", "sessions/")
        said = self.ok(w.run("status"))
        self.assertIn("left out, 6 file(s)", said)
        for why in ("a link: notes/link.md", "never allowed: notes/state.db, sessions/one.json",
                    "not text: notes/latin1.txt, notes/picture.png", "over 1 MB: notes/big.md"):
            self.assertIn(why, said)
        self.ok(w.commit())
        self.ok(w.run("push", "--first-import"))
        self.assertEqual(sorted(w.sent()), ["allowed.txt", "volume/notes/text.md"])

    def test_a_line_that_cannot_be_used_stops_a_commit(self):
        w = self.world()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/", "../outside", "/etc/passwd")
        self.assertIn("lines that cannot be used: '../outside', '/etc/passwd'", self.ok(w.run("status")))
        self.assertIn("lines that cannot be used", self.refused(w.commit()))
        self.assertEqual(git(w.checkout, "rev-list", "--count", "HEAD").strip(), b"1")


class Secrets(Case):
    def test_a_file_with_one_of_the_volumes_secrets_stops_the_commit_and_is_not_repeated(self):
        w = self.world()
        s = w.keep_secrets()
        w.write("memories/MEMORY.md", f"the token is {s['env']}\n")
        w.write("memories/USER.md", "fine\n")
        w.allow("memories/")
        said = self.ok(w.run("status"))
        self.assertIn("memories/MEMORY.md (what looks like one of this volume's own secrets)", said)
        said += self.refused(w.commit()) + self.refused(w.run("diff"))
        self.assertNotIn(s["env"], said)
        self.assertEqual(git(w.checkout, "rev-list", "--count", "HEAD").strip(), b"1")
        w.write("memories/MEMORY.md", "the token is in .env\n")
        self.ok(w.commit())

    def test_the_way_out_is_the_file_or_the_list(self):
        w = self.world()
        s = w.keep_secrets()
        w.write("memories/MEMORY.md", f"the token is {s['route']}\n")
        w.write("memories/USER.md", "fine\n")
        w.allow("memories/", "!memories/MEMORY.md")
        self.ok(w.commit())
        self.ok(w.run("push", "--first-import"))
        self.assertEqual(sorted(w.sent()), ["allowed.txt", "volume/memories/USER.md"])

    def test_a_secret_committed_with_plain_git_is_not_pushed(self):
        w = self.world()
        s = w.keep_secrets()
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        self.ok(w.commit())
        w.write("by-hand.md", f"{s['access']}\n", top=w.checkout)
        git(w.checkout, "add", "-A")
        git(w.checkout, "commit", "--quiet", "-m", "by hand")
        before = w.tip()
        said = self.refused(w.run("push", "--first-import"))
        self.assertIn("by-hand.md (what looks like one of this volume's own secrets)", said)
        self.assertIn("make these commits again", said)
        self.assertEqual(w.tip(), before)


class TheBrief(Case):
    def test_the_brief_gets_its_lines_from_the_real_script(self):
        import daily_brief as brief
        w = self.world(checkout=False)
        with w.places:
            self.assertEqual(brief.own_files(), [])                 # no checkout yet: nothing to say
        self.ok(w.run("setup"))
        w.write("memories/MEMORY.md", "a note\n")
        w.allow("memories/")
        with w.places:
            self.assertEqual(brief.own_files(), [
                "not committed, 2 file(s): allowed.txt (new), memories/MEMORY.md (new)"])
        self.ok(w.commit())
        with w.places:
            self.assertEqual(brief.own_files(), ["committed and not pushed: 1 commit(s)"])
        self.ok(w.run("push", "--first-import"))
        with w.places:
            self.assertEqual(brief.own_files(), [])


if __name__ == "__main__":
    unittest.main()
