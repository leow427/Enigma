# Repository Guidelines

## Project Structure & Architecture

Enigma is a native macOS app written in Swift 6. The Xcode project is
`Enigma.xcodeproj`; its shared `Enigma` scheme builds the app and
the `EnigmaTests` XCTest target. The app currently targets macOS 26.0.

- `Enigma/App/` contains application lifecycle, menu-bar/panel, shortcuts,
  settings, and top-level SwiftUI composition.
- `Enigma/Chat/` contains chat state, presentation, Markdown, streaming,
  and request lifecycle code.
- `Enigma/Cloud/`, `LocalInference/`, `Search/`, `Screen/`, `Files/`, and
  `Messages/` implement the corresponding product capabilities. Keep
  feature-specific code with its capability; share only genuinely
  cross-cutting types.
- `Enigma/Resources/` contains `Info.plist`, asset catalogs, and bundled
  notices. Add app resources here and update the Xcode project when needed.
- `EnigmaTests/` contains the XCTest suite. Name tests after the behavior
  or subsystem they cover and use existing test support before adding helpers.
- `Packages/LlamaBridge/` is a local Swift package that wraps the pinned
  llama.cpp XCFramework. Its C++ bridge and public header are deliberately
  isolated from the Swift app target.
- `scripts/` contains the build and test helper, the install and release
  scripts, the search-list and upstream-change tools, the model-catalogue and
  evaluation helpers, and their Python tests (`scripts/tests`).
- `docs/` describes how each feature works now (indexed in `docs/README.md`),
  plus setup, testing, and distribution guides. `docs/design/UI-Style.md` is
  the visual-design reference, `docs/design/ui-revamp/` is the design record,
  and `docs/history/` keeps point-in-time reports. Update the feature doc when
  you change that feature's behavior.
- `to-do.md` lists the open bug fixes and features. Before working on an item,
  read its entry in full and check `docs/superpowers/specs/` and
  `docs/superpowers/plans/` for a spec or plan that names its ID (for example
  `F2`). A plan there records decisions and checked facts; follow it, and say
  so if the code no longer matches it.

Do not commit `DerivedData`, `xcuserdata`, `.DS_Store`, credentials, generated
artifacts, or local model/runtime caches. Preserve the existing `.gitignore`
rules when adding tools or local state.

## Build, Test, and Development Commands

Use the shared scheme and the verification helper for local checks:

```sh
scripts/verify-xcode.sh build
scripts/verify-xcode.sh test
scripts/verify-xcode.sh analyze
```

The helper uses a per-checkout `/tmp/Enigma-Verification-<id>` folder, disables signing, avoids
Launch Services registration, and unregisters any temporary test host before
and after each action. Pass normal `xcodebuild` options after the action; for
example, `scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaThemeTests`.

`test` runs only the tests that show no window, so it leaves the screen and
keyboard alone. Tests that show windows run on GitHub: in every pull request's CI,
or one class at a time with the Stress tests workflow. Do not run them on the
owner's Mac (`test --windows`) unless the owner asks. See
[Tests that show windows](docs/Testing.md#tests-that-show-windows).

Do not use the helper's unsigned product for interactive Screen Recording or
accessibility testing: its changing code identity can invalidate macOS consent.
Run the interactive app from Xcode using a stable Apple Development signing
identity and selected team instead.

To install the current checkout as a signed `/Applications/Enigma.app`, run
`scripts/install-app.sh`. `scripts/install-app.sh --install-hooks` adds local
Git hooks that reinstall it after each commit or pull on `main`. See
`docs/Distribution.md`.

To publish a release that installed copies update to through Sparkle, run
`scripts/release.sh <version>` from a clean, current `main` after adding
`docs/release-notes/<version>.md`. It publishes only a commit whose CI run
passed; `scripts/release.sh --dry-run <version>`
builds and signs it in a temporary worktree and publishes nothing. Only the
owner publishes releases. See `docs/Updates.md`.

For pushes to `main` and pull requests, GitHub Actions runs `xcodebuild test` on
`macos-26`, an unsigned Release build with Xcode 27.2, and the script tests with
`shellcheck`. It does not run the helper's `analyze` action, so run that locally
when it is relevant to the change.

## Agent Workflow

Every code change is built by a worker chat and audited by fresh reviewer
agents. Follow `docs/Agent-Workflow.md`.

## Implementation and Test Expectations

- Follow the existing Swift style and local patterns; use clear, feature-based
  names and comments only for non-obvious intent.
- Keep SwiftUI UI changes consistent with `docs/design/UI-Style.md`, and
  update related screenshots or documentation when the visible behavior
  materially changes.
- Keep native llama.cpp integration within `Packages/LlamaBridge`; do not add
  C++ or binary-framework details to app feature code without a clear boundary.
- While developing and between review rounds, run only the affected test
  classes (`-only-testing:`). Run `scripts/verify-xcode.sh test` once per
  change, right before pushing, plus `build` or `analyze` when relevant. The
  pull request's CI runs the whole suite, including the tests that show
  windows; merge only once it passes. Docs-only changes need no local test run.
- Do not delete, disable, or weaken tests to make a check pass. Add regression
  coverage for fixes where practical, keeping tests deterministic and offline.
- For permission-sensitive Screen, Files, selection, or cloud behavior, retain
  the existing privacy and fallback behavior and exercise failure paths.

## Definition of Done

A change is complete when the requested behavior is implemented, its relevant
tests pass, the final diff contains no unrelated changes, and any limitation is
explicitly reported. For a completed feature, also run the applicable local
verification commands, open a pull request, and merge it once its GitHub Actions
checks pass. Do not claim completion while a change-caused required check is failing.

## Commit, Pull Request, and Repository Safety

- The owner has authorized publishing completed work to `main`, through a pull
  request whose CI has passed: local runs leave out the tests that show windows.
  Only docs-only changes, which CI skips, may be pushed straight to `main`. Do
  not bypass required review or branch protection.
- Keep commits focused and imperative, for example `Add selection revision card`.
  Inspect `git status` and the final diff before committing so untracked local
  design assets or generated output are not included accidentally.
- In pull requests, explain the behavior change, implementation decisions,
  verification performed, and any known limitation. Include screenshots for
  visible UI changes and link relevant issues where applicable.
- After publishing, verify the commit is on `origin/main`, review the required
  CI result, and leave the checkout on the updated `main` branch.
- Never commit secrets, certificates, tokens, or `.env` contents. Do not
  force-push, rewrite history, modify repository protections, or change GitHub
  secrets without explicit authorization.
- Avoid unrelated dependency upgrades. Before adding a dependency, assess its
  maintenance, license, security, and app bundle/runtime impact.
