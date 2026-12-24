# Working on Enigma

Enigma is a native macOS app in Swift 6. `docs/README.md` lists a page for each feature, and
`docs/design/UI-Style.md` describes how it should look.

## Commands

| To | Run |
| --- | --- |
| Check your work before you call it done | `scripts/check.sh --fast` |
| Check everything once before you push | `scripts/check.sh` |
| Run one test class inside the app | `scripts/verify-xcode.sh test -only-testing:EnigmaTests/<Class>` |

- Never pass `--windows` unless the owner asks. Those tests take over the screen and keyboard of
  the Mac they run on, and every pull request's CI runs them anyway.
- Never test permission prompts, screen capture or the selection shortcut with a build from these
  scripts. It is unsigned, and macOS can drop the permissions the owner granted. Run a signed copy
  from Xcode for that (`docs/Distribution.md`).

## Code

- Read a `to-do.md` item in full before you start it, and any spec or plan in `docs/superpowers/`
  that names its ID, such as `F2`. They hold decisions the owner has already made. If the code no
  longer matches them, say so.
- For a bug you can reproduce, write the test first and see it fail. Otherwise nobody knows
  whether it tests the bug.
- Never delete, skip or loosen a test to get a pass. The owner relies on the checks instead of
  reading every line.
- Keep tests offline, with a fake network, clock and `UserDefaults(suiteName:)`. Anything real
  makes them fail at random, or changes the owner's own settings.
- Never log what people type, read or attach, and save it only where the spec says. Keep every
  permission prompt and on-device fallback. People trust Enigma with their messages and files.
- Use `LlamaServerVisionEngine` for local models. It runs llama.cpp as a separate program, so one
  engine serves every model; don't link llama.cpp or C++ into the app again.
- Put a new feature in its own files, with only a small hook in `ChatViewModel`. It runs every chat
  and is the biggest file in the app, so whatever lands there makes every later change harder.
- If a task needs a big change to one part of `ChatViewModel`, such as local models or web search,
  first move that part into its own type, in its own pull request that changes no behavior.
- Ask before you add or upgrade a dependency, and give its license, upkeep, security record and
  size. It ships inside the app.
- Update the feature's page in `docs/` when its behavior changes, and its screenshots when its
  look does. Those pages describe the app as it is now, and nothing else keeps them right.

## Finishing

- Follow `docs/Agent-Workflow.md` for building and reviewing a change.
- Agents handle GitHub, merging included. Work on a branch, open a pull request, wait for CI, and
  merge it yourself only if every check passed. Never bypass a failed or missing check.
- Ask the owner before merging a change to releases, deploys, secrets, deleting data or the checks
  themselves, and before publishing a release: `main` holds the update feed that installed copies
  read.
- In the pull request say what changed and why, how you checked it, and what you couldn't check.
  Add screenshots if the look changed.
- Read the whole diff and `git status` before you commit. The repository is public, so home paths,
  email addresses and keys must stay out.
- Never force-push, rewrite history, or change GitHub's settings or secrets unless the owner asks.
  Those can't be undone from here.
