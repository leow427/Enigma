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
# runs-started.txt once a run was started, with RELEASE replaced by the release branch's commit.
# `pr merge` merges in $ORIGIN as GitHub does: never a draft, and only the commit it was asked for.
GH = r"""#!/bin/sh
echo "$*" >> "$STUB/gh.log"
release=$(git -C "$ORIGIN" rev-parse -q --verify refs/heads/release/1.2.3 2>/dev/null)
case "$1 $2" in
  "run list") [ -f "$STUB/fail-list" ] && exit 1
    if [ -f "$STUB/started" ]; then cat "$STUB/runs-started.txt"; else cat "$STUB/runs.txt"; fi | sed "s/RELEASE/$release/" ;;
  "workflow run") touch "$STUB/started" ;;
  "run watch") [ ! -f "$STUB/main-moves-in-ci" ] || sh "$STUB/main-moves-in-ci" ;;
  "run view") sed "s/RELEASE/$release/" "$STUB/view.txt" ;;
  "release create") [ -f "$STUB/fail-release" ] && exit 1
    [ ! -f "$STUB/published.zip" ] || { echo "a release with the same tag name already exists" >&2; exit 1; }
    cp "$4" "$STUB/published.zip" ;;
  "release upload") cp "$4" "$STUB/published.zip"; rm -f "$STUB/corrupt" ;;
  "pr close") [ "$4" = --delete-branch ] && git -C "$ORIGIN" update-ref -d refs/heads/release/1.2.3 ;;
  "pr create") [ -f "$STUB/fail-pr" ] && exit 1; echo https://example.com/e/pull/7 ;;
  "pr ready") touch "$STUB/ready" ;;
  "pr merge")
    [ -f "$STUB/ready" ] || { echo "still a draft" >&2; exit 1; }
    [ ! -f "$STUB/refuse-merge" ] || { echo "the base branch policy prohibits the merge" >&2; exit 1; }
    [ ! -f "$STUB/slow-merge" ] || { rm "$STUB/slow-merge"; echo "not mergeable yet" >&2; exit 1; }
    [ ! -f "$STUB/forget-merge" ] || exit 0
    [ "$4 $5 $6" = "--merge --match-head-commit $release" ] || { echo "wrong commit" >&2; exit 1; }
    tree=$(git -C "$ORIGIN" merge-tree --write-tree main "$release") || exit 1
    git -C "$ORIGIN" update-ref refs/heads/main \
      "$(git -C "$ORIGIN" commit-tree "$tree" -p main -p "$release" -m "Merge pull request #7")"
    [ ! -f "$STUB/lose-origin" ] || mv "$ORIGIN" "$ORIGIN.gone"
    [ ! -f "$STUB/drop-connection" ] || exit 1 ;;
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
out=/dev/stdout
while [ "$#" -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
[ -f "$STUB/published.zip" ] || exit 22
{ cat "$STUB/published.zip"; [ ! -f "$STUB/corrupt" ] || echo changed; } > "$out"
[ ! -f "$STUB/main-moves" ] || sh "$STUB/main-moves"
"""


# What a protected main does with a push.
PROTECTED = """#!/bin/sh
[ "$1" != refs/heads/main ] || [ -n "${UNPROTECTED:-}" ] || { echo "Changes must be made through a pull request." >&2; exit 1; }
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
        self.origin = self.root / "origin.git"
        home = self.root / "home"
        home.mkdir()
        self.environment = {
            "PATH": f"{self.stub}:{os.environ['PATH']}", "STUB": str(self.stub), "HOME": str(home),
            "ORIGIN": str(self.origin),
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

    # MARK: Coverage

    @unittest.skipUnless(shutil.which("otool"), "needs macOS")
    def test_an_app_built_with_code_coverage_is_refused(self):
        source = self.root / "app.c"
        source.write_text("int main(void) { return 0; }")
        for name, flags in (("plain", []), ("covered", ["-fprofile-instr-generate", "-fcoverage-mapping"])):
            subprocess.run(["cc", *flags, "-o", str(self.root / name), str(source)], check=True, capture_output=True)
        self.assertEqual(self.sh('refuse_coverage "$1"', "plain"), (0, ""))
        status, output = self.sh('refuse_coverage "$1"', "covered")
        self.assertEqual(status, 1)
        self.assertIn("built with code coverage", output)
        self.assertEqual(self.sh('refuse_coverage "$1"', "missing")[0], 1)

    # MARK: Publishing

    def repositories(self):
        """A bare origin, the owner's checkout on main, and the release's detached worktree with its edits."""
        self.checkout = self.root / "checkout"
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
        (self.origin / "hooks").mkdir(exist_ok=True)
        (self.origin / "hooks/update").write_text(PROTECTED)
        (self.origin / "hooks/update").chmod(0o755)
        (self.stub / "runs.txt").write_text("9 RELEASE in_progress \n")
        (self.stub / "view.txt").write_text("RELEASE completed success\n")
        temporary = self.root / "temporary"
        temporary.mkdir()
        self.worktree = temporary / "source"
        self.git(self.checkout, "worktree", "add", "-q", "--detach", str(self.worktree), self.base)
        (self.worktree / PROJECT).write_text("new\n")
        (self.worktree / "appcast.xml").write_text("new\n")
        self.zip, self.dmg = self.root / "Enigma-1.2.3.zip", self.root / "Enigma-1.2.3.dmg"
        self.zip.write_text("zip")
        self.dmg.write_text("dmg")

    def publish(self, skip_ci_check="false"):
        return self.sh('publish_release "$@"', self.worktree, self.checkout, self.base, "1.2.3", self.zip, self.dmg,
                       "https://example.com/e", PROJECT, skip_ci_check)

    def run_printed(self, command, status=0):
        """Runs a command the script printed as the owner would: in the checkout, with the worktree gone."""
        if self.worktree.exists():
            self.git(self.checkout, "worktree", "remove", "--force", str(self.worktree))
        result = subprocess.run(["sh", "-c", command], env=self.environment, cwd=self.checkout, capture_output=True, text=True)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)

    def origin_main(self):
        return self.git(self.origin, "rev-parse", "main")

    def assert_nothing_is_published(self, output):
        self.assertIn("nothing is published", output)
        self.assertEqual(self.git(self.origin, "tag"), "")
        self.assertNotIn("release create", self.gh_log())
        self.assertNotIn("pr ready", self.gh_log(), "A draft can't be merged by mistake")

    def test_publishes_through_a_pull_request_and_brings_the_checkout_along(self):
        self.repositories()
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        self.assertIn("released 1.2.3", output)
        release = self.git(self.origin, "rev-parse", "v1.2.3")
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%s %P", release), f"Release 1.2.3 {self.base}")
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%P", "main"), f"{self.base} {release}")
        self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")
        self.assertEqual(self.git(self.checkout, "rev-parse", "main"), self.origin_main())
        self.assertEqual(self.git(self.origin, "branch", "--list", "release/*"), "")
        self.assertIn("https://example.com/e/releases/download/v1.2.3/Enigma-1.2.3.zip",
                      (self.stub / "curl.log").read_text())

    def test_the_feed_goes_live_last_and_only_after_the_checks(self):
        self.repositories()
        self.assertEqual(self.publish()[0], 0)
        log = self.gh_log().split("\n")
        steps = ["pr create --draft", "run view", "release create", "pr ready", "pr merge"]
        self.assertEqual(steps, sorted(steps, key=lambda step: [line.startswith(step) for line in log].index(True)))

    def test_failed_checks_publish_nothing_and_say_how_to_go_on(self):
        for runs, view in (("9 RELEASE in_progress ", "RELEASE completed failure"), ("9 RELEASE completed failure", ""),
                           ("", ""), (f"9 {SHA} completed success", f"{SHA} completed success")):
            with self.subTest(runs=runs, view=view):
                self.setUp()
                self.repositories()
                (self.stub / "runs.txt").write_text(runs + "\n")
                (self.stub / "view.txt").write_text(view + "\n")
                status, output = self.publish()
                self.assertEqual(status, 1)
                self.assert_nothing_is_published(output)
                self.assertEqual(self.origin_main(), self.base)
                self.assertNotIn("workflow run", self.gh_log(), "A run of main says nothing about the release")
                self.run_printed(output.split("undo with: ")[-1])
                self.assertEqual(self.git(self.origin, "branch", "--list", "release/*"), "")
                self.assertEqual(self.git(self.checkout, "tag"), "")

    def test_skipping_the_ci_check_does_not_wait(self):
        self.repositories()
        (self.stub / "runs.txt").write_text("")
        status, output = self.publish(skip_ci_check="true")
        self.assertEqual(status, 0, output)
        self.assertNotIn("run view", self.gh_log())

    def test_a_pull_request_that_can_not_be_opened_publishes_nothing_and_can_be_undone(self):
        self.repositories()
        (self.stub / "fail-pr").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assert_nothing_is_published(output)
        self.run_printed(output.split("Undo with: ")[1])
        self.assertEqual(self.git(self.origin, "branch", "--list", "release/*"), "")
        self.assertEqual(self.git(self.checkout, "tag"), "")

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
        """A script that moves origin's main, as merging another pull request would."""
        other = self.root / "other"
        return (f"git clone -q '{self.origin}' '{other}' && git -C '{other}' commit -q --allow-empty -m Other"
                f" && UNPROTECTED=1 git -C '{other}' push -q origin HEAD:main")

    def test_a_moved_main_stops_before_anything_is_published(self):
        for when in ("during the build", "while the checks ran"):
            with self.subTest(when=when):
                self.setUp()
                self.repositories()
                if when == "during the build":
                    subprocess.run(["sh", "-c", self.push_to_main()], env=self.environment, check=True, capture_output=True)
                else:
                    (self.stub / "main-moves-in-ci").write_text(self.push_to_main())
                status, output = self.publish()
                self.assertEqual(status, 1)
                self.assertIn(f"origin/main moved {when}", output)
                self.assert_nothing_is_published(output)
                self.assertEqual(self.git(self.origin, "log", "-1", "--format=%s", "main"), "Other")

    def test_main_moving_during_the_upload_is_never_overwritten(self):
        self.repositories()
        (self.stub / "main-moves").write_text(self.push_to_main())
        status, output = self.publish()
        self.assertEqual(status, 0, output)
        self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")
        self.assertIn("Other", self.git(self.origin, "log", "--format=%s", "main").split("\n"))

    def test_a_slow_or_interrupted_merge_is_settled_by_what_main_has(self):
        for trouble in ("slow-merge", "drop-connection"):
            with self.subTest(trouble=trouble):
                self.setUp()
                self.repositories()
                (self.stub / trouble).touch()
                status, output = self.publish()
                self.assertEqual(status, 0, output)
                self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")

    def test_a_refused_merge_is_not_called_released(self):
        for trouble in ("refuse-merge", "forget-merge"):
            with self.subTest(trouble=trouble):
                self.setUp()
                self.repositories()
                (self.stub / trouble).touch()
                status, output = self.publish()
                self.assertEqual(status, 1)
                self.assertIn("couldn't confirm", output)
                self.assertIn("https://example.com/e/pull/7", output)
                self.assertNotIn("released 1.2.3", output)
                self.assertEqual(self.origin_main(), self.base)
                self.assertNotEqual(self.git(self.origin, "branch", "--list", "release/1.2.3"), "")

    def test_an_interrupted_release_has_already_said_how_to_finish_it(self):
        stop = 'kill -TERM "$PPID"; sleep 1; exit 1'
        for step, name, text in (("release create", "gh", GH.replace('"release create") ', f'"release create") {stop}; ')),
                                 ("download", "curl", f"#!/bin/sh\n{stop}\n"),
                                 ("merge", "gh", GH.replace('"pr merge")', f'"pr merge") {stop}'))):
            with self.subTest(step=step):
                self.setUp()
                self.repositories()
                working = (self.stub / name).read_text()
                (self.stub / name).write_text(text)
                status, output = self.publish()
                self.assertNotEqual(status, 0)
                self.assertEqual(self.origin_main(), self.base)
                (self.stub / name).write_text(working)
                self.run_printed(output.split("finish with: ")[-1].split("\n")[0])
                self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")

    def test_a_merge_that_can_not_be_confirmed_is_not_called_failed(self):
        self.repositories()
        (self.stub / "lose-origin").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("couldn't confirm", output)
        self.assertNotIn("feed is unchanged", output)
        self.assertNotIn("released 1.2.3", output)

    def test_an_interruption_while_the_pull_request_opens_has_already_said_how_to_undo_it(self):
        self.repositories()
        (self.stub / "gh").write_text(GH.replace('"pr create") ', '"pr create") kill -TERM "$PPID"; sleep 1; exit 1; '))
        status, output = self.publish()
        self.assertNotEqual(status, 0)
        self.run_printed(output.split("undo with: ")[1].split("\n")[0])
        self.assertEqual(self.git(self.origin, "branch", "--list", "release/*"), "")
        self.assertEqual(self.git(self.checkout, "tag"), "")

    def test_a_different_download_never_reaches_the_feed(self):
        self.repositories()
        (self.stub / "corrupt").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertIn("differs from the one that was signed", output)
        self.assertEqual(self.origin_main(), self.base)
        self.assertNotIn("pr ready", self.gh_log())
        # Finishing by hand compares the files too, until the printed upload has replaced the bad one.
        self.run_printed(output.split("finish with: ")[-1].split("\n")[0], status=1)
        self.assertEqual(self.origin_main(), self.base)
        self.run_printed(output.split("Replace it with: ")[1].replace(", then: ", " && "))
        self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")

    def test_a_failed_github_release_leaves_a_working_retry(self):
        self.repositories()
        (self.stub / "fail-release").touch()
        status, output = self.publish()
        self.assertEqual(status, 1)
        self.assertEqual(self.origin_main(), self.base)
        (self.stub / "fail-release").unlink()
        self.run_printed(output.split("Retry with: ")[1].split(". Or ")[0])
        self.assertEqual(self.git(self.origin, "show", "main:appcast.xml"), "new")


if __name__ == "__main__":
    unittest.main()
