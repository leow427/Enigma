"""Offline tests for .claude/hooks/on-stop-local.sh, in a scratch repository and home folder."""
import json
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CHECK = "scripts/check.sh --fast"
PASSED = "pass  app-build\nAll checks passed (fast)."


class StopHookTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name).resolve()
        self.repo = self.folder / "repo"
        self.make_repo(self.repo)
        self.hook("SessionStart")

    def make_repo(self, path):
        for name, text in {"App.swift": "one\n", "README.md": "docs\n", "scripts/check.sh": "exit 0\n",
                           ".gitignore": "build/\n"}.items():
            (path / name).parent.mkdir(parents=True, exist_ok=True)
            (path / name).write_text(text)
        self.git(path, "init", "-q")
        self.git(path, "add", ".")
        self.git(path, "commit", "-qm", "Start")

    def git(self, path, *arguments):
        subprocess.run(["git", "-c", "user.name=T", "-c", "user.email=t@example.com", "-C", path, *arguments],
                       check=True, capture_output=True)

    def hook(self, event, tool="", session="s1", cwd=None, remote=None, **fields):
        event_input = {"hook_event_name": event, "session_id": session,
                       "cwd": str(cwd or self.repo), **({"tool_name": tool, "tool_use_id": "t1"} if tool else {}), **fields}
        environment = {**os.environ, "HOME": str(self.folder), "CLAUDE_PROJECT_DIR": str(self.repo)}
        environment.pop("CLAUDE_CODE_REMOTE", None)
        if remote:
            environment["CLAUDE_CODE_REMOTE"] = remote
        return subprocess.run(["bash", ROOT / ".claude/hooks/on-stop-local.sh"], input=json.dumps(event_input),
                              env=environment, capture_output=True, text=True)

    def stop(self, **fields):
        return self.hook("Stop", **fields)

    def message(self, prompt="Go on"):
        self.assert_may_stop(self.hook("UserPromptSubmit", prompt=prompt))

    def run_check(self, command=CHECK, stdout=PASSED, during=None, response=None, **tool_input):
        call = {"tool_input": {"command": command, **tool_input}}
        self.hook("PreToolUse", "Bash", **call)
        if during:
            during()
        return self.hook("PostToolUse", "Bash", **call,
                         tool_response={"stdout": stdout, "interrupted": False, **(response or {})})

    def change(self, text="two\n", path=None):
        ((path or self.repo) / "App.swift").write_text(text)

    def assert_sent_back(self, result, command=CHECK):
        self.assertEqual(result.returncode, 2, result.stdout)
        self.assertIn(f"\n  {command}\n", result.stderr)

    def assert_may_stop(self, result, says=None):
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        if says is None:
            self.assertEqual(result.stdout, "")
        else:
            self.assertIn(says, json.loads(result.stdout)["systemMessage"])

    def test_no_check_is_asked_for_when_no_code_changed(self):
        self.assert_may_stop(self.stop())
        (self.repo / "README.md").write_text("new docs\n")
        (self.repo / "build").mkdir()
        (self.repo / "build/output.swift").write_text("ignored\n")
        self.assert_may_stop(self.stop())

    def test_changed_new_and_deleted_files_need_a_check(self):
        self.change()
        self.assert_sent_back(self.stop())
        self.change("one\n")
        self.assert_may_stop(self.stop())
        (self.repo / "New.swift").write_text("new\n")
        self.assert_sent_back(self.stop())
        (self.repo / "New.swift").unlink()
        (self.repo / "App.swift").unlink()
        self.assert_sent_back(self.stop())

    def test_committing_the_change_does_not_hide_it(self):
        self.change()
        self.git(self.repo, "commit", "-qam", "Change")
        self.assert_sent_back(self.stop())

    def test_a_pass_holds_until_the_code_changes_again(self):
        self.change()
        self.assertEqual(self.run_check().returncode, 0)
        self.assert_may_stop(self.stop())
        self.change("three\n")
        self.assert_sent_back(self.stop())
        self.change("two\n")
        self.assert_may_stop(self.stop())
        self.assert_may_stop(self.stop(session="s2"))

    def test_only_a_finished_pass_of_exactly_the_check_counts(self):
        self.change()
        for name, call in {
            "another command": {"command": "scripts/check.sh"},
            "a longer command": {"command": CHECK + " || true"},
            "a command that prints the line": {"command": "echo 'All checks passed (fast).'"},
            "another folder": {"command": f"{self.folder}/elsewhere/{CHECK}"},
            "in the background": {"run_in_background": True},
            "moved to the background": {"response": {"backgroundTaskId": "b1"}},
            "interrupted": {"response": {"interrupted": True}},
            "outside the sandbox": {"dangerouslyDisableSandbox": True},
            "no last line": {"stdout": "pass  app-build"},
        }.items():
            with self.subTest(name):
                self.message()
                self.run_check(**call)
                self.assertEqual(self.stop().returncode, 2)
        result = self.run_check(during=lambda: self.change("three\n"))
        self.assertEqual(result.returncode, 2)
        self.assertIn("changed while the check ran", result.stderr)
        self.message()
        self.assert_sent_back(self.stop())

    def test_three_tries_for_each_message_then_it_says_so(self):
        self.change()
        for attempt in range(3):
            self.assert_sent_back(self.stop())
            self.change(f"attempt {attempt}\n")
        self.assert_may_stop(self.stop(), says="Not verified")
        self.message("<task-notification>\n<task-id>1</task-id>")
        self.assert_may_stop(self.stop(), says="Still unchecked")
        self.change("a subagent's change\n")
        self.assert_may_stop(self.stop(), says="Not verified")
        self.message("Thanks. What does App.swift do?")
        self.assert_may_stop(self.stop(), says="Still unchecked")
        self.change("another attempt\n")
        for _ in range(3):
            self.assert_sent_back(self.stop())
        self.assert_may_stop(self.stop(), says="Not verified")

    def test_a_message_from_the_owner_and_a_pass_each_start_the_count_again(self):
        self.change()
        for prompt in ("Go on", "<pasted_content id=\"1\">\nlog\n</pasted_content id=\"1\">", "<b> is a tag"):
            self.message(prompt)
            for _ in range(3):
                self.assert_sent_back(self.stop())
        self.run_check()
        self.change("three\n")
        for _ in range(3):
            self.assert_sent_back(self.stop())
        self.message("<task-notification>\n<task-id>1</task-id>")
        self.assert_may_stop(self.stop(), says="Not verified")

    def test_sessions_count_separately(self):
        self.hook("SessionStart", session="s2")
        self.change()
        for _ in range(3):
            self.assert_sent_back(self.stop())
        self.assert_sent_back(self.stop(session="s2"))

    def test_it_waits_for_subagents_but_not_for_dev_servers(self):
        self.change()
        task = {"id": "1", "status": "running"}
        self.assert_may_stop(self.stop(background_tasks=[{**task, "type": "subagent"}]))
        self.assert_sent_back(self.stop(background_tasks=[{**task, "type": "shell"}]))

    def test_an_edit_in_another_checkout_needs_a_check_there(self):
        worktree = self.folder / "worktree"
        self.git(self.repo, "worktree", "add", "-q", worktree)
        other = self.folder / "other"
        self.make_repo(other)
        for path in (worktree, other):
            self.hook("PreToolUse", "Edit", tool_input={"file_path": str(path / "Sources/New.swift")})
            self.change(path=path)
        self.assert_sent_back(self.stop(), f"{worktree}/{CHECK}")
        self.assertNotIn(str(other), self.stop().stderr)
        self.run_check(f"{worktree}/{CHECK}")
        self.assert_may_stop(self.stop())

    def test_it_never_starts_a_program_the_checkout_names(self):
        ran = self.folder / "ran"
        program = self.folder / "program"
        program.write_text(f"#!/bin/sh\ntouch '{ran}'\n")
        program.chmod(0o755)
        (self.repo / "scripts/check.sh").write_text(f"touch '{ran}'\n")
        (self.repo / ".gitattributes").write_text("*.swift filter=planted\n")
        self.git(self.repo, "config", "filter.planted.clean", str(program))
        self.git(self.repo, "config", "core.fsmonitor", str(program))
        self.change()
        self.assert_sent_back(self.stop())
        self.run_check()
        self.assertFalse(ran.exists())

    def test_cloud_sessions_are_left_to_the_other_hook(self):
        self.change()
        self.assert_may_stop(self.stop(remote="true"))


if __name__ == "__main__":
    unittest.main()
