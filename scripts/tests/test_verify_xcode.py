"""Offline tests for scripts/verify-xcode.sh, with a fake xcodebuild that records its arguments."""
import os
import pathlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[2]


class VerifyXcodeTests(unittest.TestCase):
    def run_script(self, *arguments):
        """The script's result, and xcodebuild's arguments, or None if it never ran."""
        with tempfile.TemporaryDirectory() as folder:
            record = pathlib.Path(folder, "arguments")
            fake = pathlib.Path(folder, "xcodebuild")
            fake.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$@\" > '{record}'\n")
            fake.chmod(0o755)
            environment = {**os.environ, "PATH": f"{folder}:{os.environ['PATH']}"}
            result = subprocess.run([ROOT / "scripts/verify-xcode.sh", *arguments],
                                    env=environment, capture_output=True, text=True)
            return result, record.read_text().splitlines() if record.exists() else None

    def test_a_plain_run_uses_the_default_plan(self):
        result, passed = self.run_script("test", "-only-testing:EnigmaTests/EnigmaThemeTests")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertNotIn("-testPlan", passed)
        self.assertEqual(passed[-1], "-only-testing:EnigmaTests/EnigmaThemeTests")

    def test_windows_runs_every_test(self):
        result, passed = self.run_script("test", "--windows", "-only-testing:EnigmaTests/ScreenViewTests")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(passed[-3:], ["-testPlan", "Enigma", "-only-testing:EnigmaTests/ScreenViewTests"])
        self.assertEqual(self.run_script("build", "--windows")[0].returncode, 64)

    def test_a_window_test_is_refused_instead_of_passing_unrun(self):
        for arguments in (
            ["-only-testing:EnigmaTests/ScreenViewTests"],
            ["-only-testing", "EnigmaTests/ScreenViewTests"],
            ["-only-testing:EnigmaTests/ScreenViewTests/testAnything"],
            ["-only-testing:EnigmaTests/ChatCopyTests/testRegenerateShowsUnderEveryReply"],
            ["-only-testing:EnigmaTests/ChatCopyTests/testRegenerateShowsUnderEveryReply()"],
            ["-only-testing:EnigmaTests/EnigmaThemeTests", "-only-testing:EnigmaTests/ChatReturnTests"],
        ):
            with self.subTest(arguments):
                result, passed = self.run_script("test", *arguments)
                self.assertEqual(result.returncode, 64)
                self.assertIsNone(passed)
                self.assertIn("gh workflow run stress.yml", result.stderr)

    def test_a_class_with_some_window_tests_runs_the_rest_and_says_so(self):
        result, passed = self.run_script("test", "-only-testing:EnigmaTests/ChatCopyTests")
        self.assertEqual(result.returncode, 0)
        self.assertIsNotNone(passed)
        self.assertRegex(result.stderr, r"left out of ChatCopyTests because they show windows: [1-9]")

    def test_the_default_plan_shows_no_windows_and_ci_names_the_full_one(self):
        scheme = ET.parse(ROOT / "Enigma.xcodeproj/xcshareddata/xcschemes/Enigma.xcscheme")
        plans = {plan.get("reference"): plan.get("default") for plan in scheme.iter("TestPlanReference")}
        self.assertEqual(plans, {"container:Enigma.xctestplan": None, "container:EnigmaHeadless.xctestplan": "YES"})
        self.assertIn("-testPlan Enigma\n", (ROOT / ".github/workflows/ci.yml").read_text())


if __name__ == "__main__":
    unittest.main()
