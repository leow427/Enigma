"""Offline tests for scripts/release-steps.sh, against scratch repositories and a stub `gh` and `curl`.

Run with: python3 -I -B -m unittest discover -s scripts/tests
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

STEPS = Path(__file__).resolve().parents[1] / "release-steps.sh"
SHA = "a" * 40
PROJECT = "Enigma.xcodeproj/project.pbxproj"

# Logs its arguments, then answers from files the test wrote. `run list` prints runs.txt, or
# runs-started.txt once a run was started.
GH = r"""#!/bin/sh
echo "$*" >> "$STUB/gh.log"
case "$1 $2" in
  "run list") [ -f "$STUB/fail-list" ] && exit 1
    if [ -f "$STUB/started" ]; then cat "$STUB/runs-started.txt"; else cat "$STUB/runs.txt"; fi ;;
  "workflow run") touch "$STUB/started" ;;
  "run watch") ;;
  "run view") cat "$STUB/view.txt" ;;
  "release create") [ -f "$STUB/fail-release" ] && exit 1; cp "$4" "$STUB/published.zip" ;;
  *) echo "unexpected gh $*" >&2; exit 9 ;;
esac
"""
# $STUB/statuses.txt has Apple's answers, one a check; staple fails while $STUB/staple-fails counts down.
XCRUN = r"""#!/bin/sh
echo "$*" >> "$STUB/xcrun.log"
case "$1 $2" in
  "notarytool submit") echo '{"id": "abc"}' ;;
  "notarytool info") status=$(head -n 1 "$STUB/statuses.txt"); sed -i '' 1d "$STUB/statuses.txt"
    [ "$status" = offline ] && { echo "no connection" >&2; exit 1; }
    echo "{\"status\": \"$status\"}" ;;
  "notarytool log") echo "Apple's log" ;;
  "stapler staple") [ ! -f "$STUB/staple-fails" ] || { rm "$STUB/staple-fails"; echo "no ticket yet"; exit 65; } ;;
  "stapler validate") ;;
  *) exit 9 ;;
esac
"""
CURL = r"""#!/bin/sh
echo "$*" >> "$STUB/curl.log"
while [ "$#" -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
cp "$STUB/published.zip" "$out"
[ ! -f "$STUB/corrupt" ] || echo changed >> "$out"
[ ! -f "$STUB/main-moves" ] || sh "$STUB/main-moves"
"""


class ReleaseStepsTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.root)
        self.stub = self.root / "stub"
        self.stub.mkdir()
        for name, text in (("gh", GH), ("curl", CURL), ("xcrun", XCRUN)):
            (self.stub / name).write_text(text)
            (self.stub / name).chmod(0o755)
        home = self.root / "home"
        home.mkdir()
        self.environment = {
            "PATH": f"{self.stub}:{os.environ['PATH']}", "STUB": str(self.stub), "HOME": str(home),
            "RELEASE_POLL_SECONDS": "0", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
            "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.com",
            "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.com",
        }

    def sh(self, script, *arguments):
        result = subprocess.run(["sh", "-c", f'set -eu; . "$0"; {script}', str(STEPS), *map(str, arguments)],
                                env=self.environment, capture_output=True, text=True, cwd=self.root)
        return result.returncode, result.stdout + result.stderr

    def git(self, folder, *arguments):
        return subprocess.run(["git", "-C", str(folder), *arguments], env=self.environment, check=True,
                              capture_output=True, text=True).stdout.strip()

    def gh_log(self):
        log = self.stub / "gh.log"
        return log.read_text() if log.exists() else ""

    # MARK: Notarizing

    def notarize(self, *statuses):
        (self.stub / "statuses.txt").write_text("".join(f"{status}\n" for status in statuses))
        return self.sh('temporary=$PWD; notary_profile=p; notarize "$1" || { echo "refused: $submission_status"; exit 3; }; staple "$1"',
                       "Enigma.dmg")

    @unittest.skipUnless(shutil.which("plutil"), "needs macOS")
    def test_an_accepted_file_is_stapled(self):
        (self.stub / "staple-fails").touch()
        status, output = self.notarize("In Progress", "offline", "Accepted")
        self.assertEqual(status, 0, output)
        self.assertIn("notarized (submission abc)", output)
        log = (self.stub / "xcrun.log").read_text()
        self.assertIn("notarytool submit Enigma.dmg", log)
        self.assertEqual(log.count("stapler staple Enigma.dmg"), 2, "Apple's ticket can lag")
        self.assertIn("stapler validate Enigma.dmg", log)

    @unittest.skipUnless(shutil.which("plutil"), "needs macOS")
    def test_a_refused_file_prints_apples_log_and_is_not_stapled(self):
        status, output = self.notarize("Invalid")
        self.assertEqual(status, 3)
        self.assertIn("Apple's log", output)
        self.assertIn("refused: Invalid", output)
        self.assertNotIn("stapler", (self.stub / "xcrun.log").read_text())

    # MARK: CI

    def find(self, runs, started=""):
        (self.stub / "runs.txt").write_text(runs)
        (self.stub / "runs-started.txt").write_text(started)
        return self.sh('find_or_start_ci "$1"; echo "run=$ci_run"', SHA)

    def test_a_passing_run_is_used(self):
        self.assertEqual(self.find(f"7 {SHA} completed success\n"), (0, "run=7\n"))
        self.assertNotIn("workflow run", self.gh_log())

    def test_a_running_one_is_used(self):
        self.assertEqual(self.find(f"8 {SHA} in_progress \n7 {SHA} completed failure\n"), (0, "run=8\n"))

    def test_a_failed_run_stops_the_release(self):
        status, output = self.find(f"8 {SHA} completed failure\n7 {SHA} completed success\n")
        self.assertEqual(status, 1)
        self.assertIn("CI failed", output)
        self.assertNotIn("workflow run", self.gh_log())

    def test_a_cancelled_run_says_nothing(self):
        self.assertEqual(self.find(f"8 {SHA} completed cancelled\n7 {SHA} completed success\n"), (0, "run=7\n"))

    def test_no_run_starts_one(self):
        status, output = self.find("", started=f"9 {SHA} queued \n")
        self.assertEqual(status, 0, output)
        self.assertIn("run=9", output)
        self.assertIn("workflow run ci.yml --ref main", self.gh_log())

    def test_a_run_of_another_commit_is_not_accepted(self):
        status, output = self.find(f"7 {'b' * 40} completed success\n", started=f"9 {'b' * 40} queued \n")
        self.assertEqual(status, 1)
        self.assertIn("main may have moved", output)

    def test_an_unreachable_github_stops_the_release(self):
        (self.stub / "fail-list").touch()
        status, output = self.find("")
        self.assertEqual(status, 1)
        self.assertIn("--skip-ci-check", output)
        self.assertNotIn("workflow run", self.gh_log())

    def test_publishing_needs_a_success_of_the_same_commit(self):
        for view, expected in ((f"{SHA} completed success", 0), (f"{SHA} completed failure", 1),
                               (f"{SHA} completed cancelled", 1), (f"{'b' * 40} completed success", 1),
                               (f"{SHA} in_progress ", 1), ("", 1)):
            (self.stub / "view.txt").write_text(view + "\n")
            status, output = self.sh('require_ci_success 7 "$1"', SHA)
            self.assertEqual(status, expected, f"{view}: {output}")

    # MARK: Publishing

    def repositories(self):
        """A bare origin, the owner's checkout on main, and the release's detached worktree with its edits."""
        self.origin, self.checkout = self.root / "origin.git", self.root / "checkout"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.origin)], env=self.environment, check=True)
        subprocess.run(["git", "clone", "-q", str(self.origin), str(self.checkout)], env=self.environment, check=True,
                       capture_output=True)
        self.git(self.checkout, "checkout", "-q", "-B", "main")
        for name in (PROJECT, "appcast.xml", "docs/release-notes/1.2.3.md", "other.txt"):
            path = self.checkout / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("old\n")
        self.git(self.checkout, "add", ".")
        self.git(self.checkout, "commit", "-q", "-m", "Base")
        self.git(self.checkout, "push", "-q", "origin", "main")
        self.base = self.git(self.checkout, "rev-parse", "HEAD")
        temporary = self.root / "temporary"
        temporary.mkdir()
        self.worktree = temporary / "source"
        self.git(self.checkout, "worktree", "add", "-q", "--detach", str(self.worktree), self.base)
        (self.worktree / PROJECT).write_text("new\n")
        (self.worktree / "appcast.xml").write_text("new\n")
        self.zip, self.dmg = self.root / "Enigma-1.2.3.zip", self.root / "Enigma-1.2.3.dmg"
        self.zip.write_text("zip")
        self.dmg.write_text("dmg")

    def publish(self):
        return self.sh('publish_release "$@"', self.worktree, self.checkout, self.base, "1.2.3", self.zip, self.dmg,
                       "https://example.com/e", PROJECT)

    def origin_main(self):
        return self.git(self.origin, "rev-parse", "main")

    def test_publishes_and_brings_the_checkout_along(self):
        self.repositories()
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        self.assertIn("released 1.2.3", output)
        released = self.origin_main()
        self.assertEqual(self.git(self.origin, "rev-parse", "v1.2.3"), released)
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%s %P", "main"), f"Release 1.2.3 {self.base}")
        self.assertEqual(self.git(self.checkout, "rev-parse", "main"), released)
        self.assertIn("https://example.com/e/releases/download/v1.2.3/Enigma-1.2.3.zip",
                      (self.stub / "curl.log").read_text())

    def test_what_the_owner_does_in_the_checkout_stays_out(self):
        self.repositories()
        (self.checkout / "stray.txt").write_text("stray\n")
        (self.checkout / "other.txt").write_text("edited\n")
        self.git(self.checkout, "add", ".")
        self.git(self.checkout, "checkout", "-q", "-b", "work")
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        self.assertIn("this checkout was left as it is", output)
        self.assertEqual(self.git(self.origin, "diff", "--name-only", self.base, "main").split("\n"),
                         [PROJECT, "appcast.xml"])
        self.assertEqual(self.git(self.checkout, "rev-parse", "--abbrev-ref", "HEAD"), "work")
        self.assertEqual((self.checkout / "other.txt").read_text(), "edited\n")

    def push_to_main(self):
        """A script that moves origin's main, as someone else's push would."""
        other = self.root / "other"
        return (f"git clone -q '{self.origin}' '{other}' && git -C '{other}' commit -q --allow-empty -m Other"
                f" && git -C '{other}' push -q origin HEAD:main")

    def test_a_moved_main_stops_before_anything_is_published(self):
        self.repositories()
        subprocess.run(["sh", "-c", self.push_to_main()], env=self.environment, check=True, capture_output=True)
        moved = self.origin_main()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("origin/main moved", output)
        self.assertEqual(self.origin_main(), moved)
        self.assertEqual(self.git(self.origin, "tag"), "")
        self.assertNotIn("release create", self.gh_log())

    def test_main_moving_during_the_upload_is_never_overwritten(self):
        self.repositories()
        (self.stub / "main-moves").write_text(self.push_to_main())
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("pushing main failed", output)
        self.assertNotIn("released 1.2.3", output)
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%s", "main"), "Other")

    def test_a_main_that_is_not_the_release_commit_is_not_called_released(self):
        self.repositories()
        hook = self.origin / "hooks/post-receive"
        hook.parent.mkdir(exist_ok=True)
        hook.write_text(f"#!/bin/sh\ngit update-ref refs/heads/main {self.base}\n")
        hook.chmod(0o755)
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("origin/main is not the release commit", output)
        self.assertNotIn("released 1.2.3", output)

    def test_an_interrupted_release_has_already_said_how_to_finish_it(self):
        self.repositories()
        interrupted = GH.replace('"release create") ', '"release create") kill -TERM "$PPID"; sleep 1; exit 1; ')
        (self.stub / "gh").write_text(interrupted)
        status, output = self.publish()
        self.assertNotEqual(status, 0)
        self.assertEqual(self.origin_main(), self.base)
        finish = output.split("finish with: ")[1].split("\n")[0]
        for part in ("refs/tags/v1.2.3", "gh release create v1.2.3", ":refs/heads/main"):
            self.assertIn(part, finish)

    def test_a_different_download_never_reaches_the_feed(self):
        self.repositories()
        (self.stub / "corrupt").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("differs from the one that was signed", output)
        self.assertEqual(self.origin_main(), self.base)

    def test_a_failed_github_release_leaves_a_working_retry(self):
        self.repositories()
        (self.stub / "fail-release").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertEqual(self.origin_main(), self.base)
        # The printed command still works once the worktree is gone.
        self.git(self.checkout, "worktree", "remove", "--force", str(self.worktree))
        push = next(part for part in output.replace(". ", " && ").split(" && ") if part.endswith(":refs/heads/main"))
        self.git(self.checkout, *push.split()[1:])
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%s", "main"), "Release 1.2.3")


if __name__ == "__main__":
    unittest.main()
