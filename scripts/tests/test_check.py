"""Offline tests for scripts/check.sh, in a scratch checkout with fake build tools."""
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
PLAN = '{ "testTargets" : [ { "skippedTests" : [\n  "WindowTests",\n  "MixedTests\\/testOpens()"\n] } ] }\n'
# Says each class it was asked for passed, except those named in $UNRUN.
XCTEST = """#!/bin/sh
echo "$2" | tr , '\\n' | while read -r class; do
  case " $UNRUN " in *" $class "*) ;; *) echo "Test Suite '$class' passed at now." ;; esac
done
"""


class CheckTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = pathlib.Path(folder.name)
        self.checkout = self.home / "checkout"
        self.tools = self.home / "tools"
        script = (ROOT / "scripts/check.sh").read_text()
        self.left_out = script.split('not_in_fast="')[1].split('"')[0].split()
        self.write("scripts/check.sh", script)
        self.write("scripts/verify-xcode.sh", '#!/bin/sh\necho "$@" > verified\n')
        self.write("scripts/tests/test_sample.py", "import unittest\nclass T(unittest.TestCase):\n"
                                                   "    def test(self): self.assertTrue(True)\n")
        self.write("EnigmaHeadless.xctestplan", PLAN)
        classes = [*self.left_out, "WindowTests", "MixedTests", "PlainTests", "OtherTests"]
        self.write("EnigmaTests/All.swift", "".join(f"final class {name}: XCTestCase {{}}\n" for name in classes))
        self.write("Enigma.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{}")
        self.tool("shellcheck", "#!/bin/sh\n")
        self.tool("xcodebuild", "#!/bin/sh\necho \"$@\" > built\n")
        self.tool("xcode-select", f"#!/bin/sh\necho '{self.home}/xcode'\n")
        self.write("../xcode/Platforms/MacOSX.platform/Developer/Library/Xcode/Agents/xctest", XCTEST)

    def write(self, path, text):
        file = self.checkout / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        file.chmod(0o755)

    def tool(self, name, text):
        self.write(f"../tools/{name}", text)

    def check(self, *arguments, system="Darwin", **environment):
        self.tool("uname", f"#!/bin/sh\necho {system}\n")
        return subprocess.run(["bash", self.checkout / "scripts/check.sh", *arguments], capture_output=True, text=True,
                              env={**os.environ, "HOME": str(self.home), "PATH": f"{self.tools}:{os.environ['PATH']}",
                                   **environment})

    def test_linux_checks_the_scripts_and_says_the_app_was_not_checked(self):
        for arguments in ([], ["--fast"]):
            result = self.check(*arguments, system="Linux")
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("pass  test_sample", result.stdout)
            self.assertIn("skip  app: not built or tested", result.stdout)
        self.assertFalse((self.checkout / "built").exists())
        self.assertEqual(self.check("--app-only", system="Linux").returncode, 1)

    def test_a_failing_script_test_or_shell_script_fails_the_check(self):
        self.write("scripts/tests/test_sample.py", "import unittest\nclass T(unittest.TestCase):\n"
                                                   "    def test(self): self.fail('broken on purpose')\n")
        self.tool("shellcheck", "#!/bin/sh\necho bad quoting; exit 1\n")
        result = self.check(system="Linux")
        self.assertEqual(result.returncode, 1)
        for text in ("FAIL  test_sample", "broken on purpose", "FAIL  shell-scripts", "bad quoting"):
            self.assertIn(text, result.stdout)

    def test_a_mac_runs_the_whole_suite_unless_asked_for_the_fast_check(self):
        self.assertEqual(self.check().returncode, 0)
        self.assertEqual((self.checkout / "verified").read_text(), "test\n")
        result = self.check("--app-only", "--windows")
        self.assertEqual((self.checkout / "verified").read_text(), "test --windows\n")
        self.assertNotIn("test_sample", result.stdout)
        self.write("scripts/verify-xcode.sh", "#!/bin/sh\necho 'A.swift:1: error: wrong'; exit 65\n")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("A.swift:1: error: wrong", result.stdout)

    def test_fast_runs_every_class_that_shows_no_window_and_is_not_left_out(self):
        result = self.check("--fast")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(f"2 of {len(self.left_out) + 4} test classes", result.stdout)
        self.assertTrue(result.stdout.endswith("All checks passed (fast).\n"), "The local Stop hook looks for it")
        self.assertFalse((self.checkout / "verified").exists())

    def test_fast_fails_when_a_class_does_not_run_or_the_build_breaks(self):
        result = self.check("--fast", UNRUN="PlainTests")
        self.assertEqual(result.returncode, 1)
        self.assertIn("PlainTests didn't run.", result.stdout)
        self.tool("xcodebuild", "#!/bin/sh\necho 'B.swift:2: error: no such thing'; exit 65\n")
        result = self.check("--fast")
        self.assertEqual(result.returncode, 1)
        self.assertIn("B.swift:2: error: no such thing", result.stdout)
        self.assertNotIn("app-tests-0", result.stdout)
        self.assertNotIn("All checks passed", result.stdout)

    def test_a_left_out_class_must_still_exist(self):
        self.write("EnigmaTests/All.swift", "final class PlainTests: XCTestCase {}\n")
        result = self.check("--fast")
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"no longer exist: {sorted(self.left_out)[0]}", result.stdout)

    def test_unknown_options_are_refused(self):
        for arguments in (["--quick"], ["--fast", "extra"]):
            self.assertEqual(self.check(*arguments).returncode, 64)


if __name__ == "__main__":
    unittest.main()
