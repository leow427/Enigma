# Agent workflow

A worker chat (Opus, medium effort) builds each change and picks the review it needs. One task
per chat. `AGENTS.md` has the rules for the code itself.

## Building

1. Read your task and any spec it names. If they disagree, or the code doesn't match them, stop
   and ask the owner. Never edit a spec; propose changes in your report.
2. For a feature, write down what "done" means, then acceptance tests for it in
   `EnigmaTests/Acceptance/`. When the owner asks to see them first, wait for their yes before you
   write feature code. After that they are the owner's: changing one needs their permission.
3. Build test-first: watch each test fail, then pass. Run only the affected test classes while you
   work.
4. Add a new test that shows a window to `skippedTests` in `EnigmaHeadless.xctestplan` before you
   first run it, or it appears on the owner's screen. To see such tests run, push a draft pull
   request before the review, or run one class on GitHub with the command the helper prints.
5. Use the `verify` skill to see the change work in the app.
6. Get it reviewed, as below.
7. Run `scripts/check.sh` once, then make one commit and open a pull request, with no attribution
   lines. If the sandbox won't start the app's tests, run it with `--fast` and let CI do the rest.
   Fix any CI failure you caused. Merge it yourself only if every check passed, and never bypass
   a failed or missing one. Ask the owner first if it touches releases, deploys, secrets, deleting
   data or the checks themselves.
8. Report to the owner: the pull request and its CI result, the reviews, anything outside the
   task, and anything left for them.

With a draft pull request, make one commit before the review and one per round of fixes. Don't use
`git stash`, `checkout`, `restore`, `reset`, `clean` or `rebase`: they can throw away work that
isn't committed, including another agent's. Change branches with `git switch`, and undo your own
edits by editing.

`.claude/settings.json` refuses most of those, along with publishing, deleting the app's
data, and changing the checks themselves. If it refuses something the task needs, tell the owner
what and why. Don't look for another way to do it.

For the interface, use the spec's exact wording, reuse `EnigmaControls.swift`, and give every
control a VoiceOver label.

## Reviewing

Use the least review that fits the risk, and at most three passes for a task, counting both kinds.
Test runs and the Stop hook's reminders don't count.

| The change | The review |
| --- | --- |
| Docs, a CI fix, or something small and obvious | None. The checks are enough |
| Most changes | `/code-review` |
| Touches privacy, permissions, people's data, updates or concurrency, or is large | `/code-review`, then the reviewer to test its serious or doubtful findings and look for what it missed |

`/code-review` and the reviewer are the only AI reviews. Don't start a second one to repeat what
the first already covered.

- **The reviewer** is a fresh agent each time: `model: "opus"`, `effort: "xhigh"`. Give it
  `docs/reviewer.md`, `REVIEW.md`, the task, the base commit and any findings to test, but not
  your own summary.
- **After each pass**, tell the owner what needs fixing, a sentence or two each, before or while
  you fix it. If you think a finding is wrong, have the reviewer test it or ask the owner. Don't
  skip it quietly.
- **Stop** when the findings were small enough to fix and test yourself. Run another pass only
  after real problems. If a serious one is still open after the third, ask the owner before you
  commit.

## Sharing the Mac

Several agents can work at once, but test runs share the processor and, from
the same checkout, the build folder. Workers and reviewers alike:

- Run one test action at a time across all agents. Before starting one, check
  `pgrep -f "xcodebuild test"`; if a run is going, wait for it to finish.
- To work alongside another agent, use your own worktree, outside
  `~/Documents` (for example under `/private/tmp/`), so builds and test
  folders stay apart. The one-run-at-a-time rule still applies.
- Never quit an Enigma or `xcodebuild` process you didn't start. A test copy
  of Enigma running from `/tmp/Enigma-Verification-*` may be another agent's.
