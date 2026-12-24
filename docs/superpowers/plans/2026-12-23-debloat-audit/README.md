# Debloat audit and cleanup plan (2026-12-23)

Goal, from the owner: a smaller, more maintainable code base. A little faster is welcome but isn't the point. No quality,
feature or speed is lost, and the app behaves as it does now.

Ten auditors each read one section at commit 092ef38 (`BRIEF.md` has their rules, `sections/` their files, `findings/`
their reports). The main session then read every report, re-ran the searches behind about 40 dead-code claims, and compared
the riskiest merges with the code. The audit changed, built and ran nothing. Line counts are estimates.

## Outcome (2026-12-24)

All 17 steps are built, in pull requests #106, #107, #109, #110, #112, #113, #115, #116, #118 to #125, and the one that adds this note.

| | Estimated | Measured |
| --- | --- | --- |
| App (Swift) | about -1,700, owner decisions included | -1,434 |
| Swift tests | about -1,500, owner decisions included | +2,871 |
| Saved web pages for tests | about -2,500, owner decisions included | -2,531 |
| Xcode project file | about -1,250 | -1,299 |
| App binary | not estimated | 36.2 MB to 26.7 MB |

The tests grew because most steps first pinned the old behaviour with new tests. The numbers leave out the Settings redesign
(#117), which merged in between and added about 1,400 app lines, and two small changes made on the way (#111, #114).

Step 17 differs from B-1: two actions can end up on one shortcut, so one monitor checks both in the old order.

## Result

Enigma is already lean. Every auditor said so on its own, and the review two days earlier removed much of the real repetition.

| | Lines now | Can go | Share |
| --- | --- | --- | --- |
| App (Swift) | 63,801 | about 1,380 | 2% |
| Swift tests | 74,399 | about 900 net | 1% |
| Saved web pages for tests | | about 2,050 | |
| Xcode project file | 1,734 | about 1,250 | 72% |

The owner decisions below add about 320 in the app and 1,075 in tests. The larger gain is in structure:

- Sending a message can be tested without opening a window (B-11), and all eight send paths share one table of tests (A-6).
- Adding or moving a file no longer means editing the project file in four places (J-3).
- The local engine has one way to prepare and one way to stream, so a fake can't silently lose a setting (F-3, F-4).
- Tests share their fakes and helpers instead of copying them (J-4 to J-11).

## Owner decisions

The owner approved the plan and said yes to all four on 2026-12-23.

| # | Question | Lines | Recommendation |
| --- | --- | --- | --- |
| 1 | C-6: delete the Xcode previews of the controls and character? They never ship | -204 app | Yes, unless someone uses them |
| 2 | F-11: delete signed model-list updates? Built, but it has no address or key, so it can't run | -100 app, -90 tests | Yes. App updates already bring new models |
| 3 | G-4 and part of J-14: delete what's left of the deferred OpenAI and Anthropic web search? | -13 app, -470 tests | Yes, unless it's still planned. Git keeps it |
| 4 | J-13: delete the one-off probes that recorded the tool-calling fixtures? | -515 tests | Yes. That work is merged |

## Pull requests, in order

One at a time, since many share files. Each follows `docs/Agent-Workflow.md`. IDs point to `findings/`.

| PR | What it does | Findings | Risk |
| --- | --- | --- | --- |
| 1 | Turn off test-coverage code in shipped builds, and make the release script refuse it | J-1 | Low |
| 2 | Delete saved pages and probes nothing uses; share the Python helpers | J-2, J-12, J-13, J-14 (the seven fixtures) | Low |
| 3 | Let Xcode follow the folders | J-3 | Medium |
| 4 | Dead code in the window, controls, Settings and tour | B-2, C-3, C-5, D-1, D-6, C-6 | Low |
| 5 | Dead code in the chat, models, cloud, search and files | E-1 (same as F-1), E-6, F-5 (small step only), F-8, G-1, G-2, G-4, G-9, G-10, H-1, H-4, I-1, I-3, I-8, F-11 | Low |
| 6 | Chat controller: remove routing and search decisions only tests reach | A-1, A-2, A-3 | Low |
| 7 | Chat controller: one place for routes and repeated steps | A-4, A-5, A-7 | Low |
| 8 | Test every send path in one table, then share their steps and merge the two cloud functions | A-6 | Medium |
| 9 | Give the rules on provider search and location their own type | A-8 | Low |
| 10 | Local engine: one `prepare`, one `stream`, shared opening steps | F-2, F-3, F-4 (covers I-6), F-6 | Medium |
| 11 | Window: merge repeats, one set of composer controls | B-3 to B-10 | Medium |
| 12 | Move sending out of `AppShellView`. Moves code only | B-11 | Medium |
| 13 | Shared controls, cards and rows | C-1, C-2, C-4, D-2, D-3, D-4, D-7, E-3, E-4, E-5, E-8, E-10 | Low to medium |
| 14 | Cloud: one Claude Code stream, tidier settings and installers | G-3, G-5, G-6, G-7, G-8, G-11, F-7 | Medium |
| 15 | Search, files and conversation: shared helpers and file moves | E-2, E-7, E-9, H-2, H-3, H-5 to H-9, I-2, I-4, I-5, I-7, I-9 | Low |
| 16 | Tests: shared fakes, helpers and card windows | J-4 to J-11 | Low |
| 17 | One monitor for modifier-only shortcuts | B-1 | Medium |

Order that matters:

- PR 3 before anything that adds or moves files, with no other branch open.
- PRs 6 to 9 edit `LocalChatViewModel.swift`. PR 10 does too, so it follows them.
- PR 12 needs PR 7 (routes) and PR 11, and must not run beside PR 8.
- PR 16 follows PR 10, which changes the engine protocol the fakes conform to.
- Any finding that says "write a test first" gets that test, seen passing on the old code, before the change.

## Checks by hand

These can't be tested automatically, so the owner tries them in a signed copy:

- PR 13: press Tab through the plain buttons and check that the focus ring shows.
- PR 14: a Claude plan reply, with and without a web search, and Stop.
- PR 15: attach files, cancel, and change the save folder.
- PR 17: every shortcut kind for both actions, and granting Accessibility while Enigma runs.

## Left out on purpose

- **Splitting `LocalChatViewModel` into many types.** Its parts call each other, so it would mostly move lines and add wiring (A).
- **D-8**, sharing the relaunch script: saves 3 lines, and a mistake leaves the app closed after it moves itself.
- **F-5 in full**: it changes download code and two test expectations. PR 5 takes only the safe part.
- **F-9**, profiles no release offered: 20 lines, against the risk of an older development install losing its model.
- **F-10**, choosing between sizes of one model: a wider catalogue would need it written again.
- **E-11**, the native tools switch: many tests would change for 10 to 15 lines.
- **The evaluators in J-14**: still the way to measure search quality.
- **B-12, C-7, C-8 and F-12**: they only move code. Do them in passing or not at all.

## Bugs found on the way

Fixes change behaviour, so they stay out of the pull requests above.

- **Fixed: the bug report window shared the Settings window's size rules.** It now has its own. It took Settings'
  minimum size, and resizing it saved its height as Settings' (`AI_SpotlightApp.swift`:99-112, `ApplicationDelegate.swift`:200-222).
- **Fixed: the tour's "Start fresh anytime" stop had no ring when the sidebar showed.** D-5 called the old `.tourTarget(.history)` mark dead,
  but it replaced the New chat button's own mark inside it. It went in a pull request of its own, because people see the difference.
- **Fixed: an edited question never searched by itself** on a model without native tools (A). It now does when a typed one would.
- **Fixed: cancelling a file question cancelled whichever one was open** (`FileModeCoordinator.swift`:355). It now ends only its own.
- **Cancelling an engine install can wait up to 30 seconds** if its helper tool ignores the polite stop (F). F-7 fixes it.

## Checked by the main session

- Dead-code names searched again across the app and tests: none of the claims was wrong.
- Read against the code: A-1, A-2, A-6, B-1, F-5, G-3. The differences the reports say to keep are the real ones.
- H-3: a formatter with the `en_US_POSIX` locale writes 2026, not 2569, on a Buddhist-calendar Mac, so sharing the set-up is safe.
- J-2: none of the six pages is named in any test or script, and the seventh is identical to the page built from its neighbour.
- J-1: proven in PR 1. Turning coverage off in both test plans removes every coverage section from a Release build and takes the
  app binary from 36.2 MB to 26.7 MB.
- Counted once: E-1 and F-1; F-4 and I-6.
