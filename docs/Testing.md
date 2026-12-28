# Testing Enigma

Enigma's tests are one XCTest target, `EnigmaTests`, hosted inside the app. The
shared `Enigma` scheme has two test plans: `EnigmaHeadless`, the default, leaves out
the tests that show windows, and `Enigma`, which CI runs, has every test. The
suite is offline and needs no accounts, models, or macOS permissions.

## Adding a file

The Xcode project follows the `Enigma/` and `EnigmaTests/` folders, so add, move or delete
a file there and don't edit `project.pbxproj`:

- Every Swift file in `Enigma/` is compiled into the app, and every one in `EnigmaTests/` into
  the tests, committed or not. Keep drafts and scratch files out of both.
- Almost any other file in `Enigma/`, even a `.md` or `.json`, is copied into the built app. To
  keep one out, clear its target in Xcode's File inspector, which adds it to the folder's
  `membershipExceptions`. `AppBundleTests` fails if a stray file is bundled.
- `EnigmaTests/Fixtures` is left out of the test target as a whole, and
  `Enigma/Resources/SearchData` is copied into the app as one folder. New files in either need
  nothing more.

## The check

`scripts/check.sh` decides whether the code passes, for CI, for Claude Code's Stop hooks and
for you:

- `scripts/check.sh` runs the script tests, `shellcheck`, and on a Mac the app's tests through
  the verification helper below. On Linux it says that the app wasn't checked.
- `scripts/check.sh --fast` works inside Claude Code's sandbox, where the app can't be
  started. It runs the script checks, a build, and the test classes that need neither the
  running app nor system services the sandbox blocks. `not_in_fast` in the script lists the
  classes it leaves out and why. The asset catalogue isn't compiled either. A pass isn't the
  whole suite: CI runs that.

The fast check builds in `build/check.noindex` and keeps the downloaded Swift packages in
`~/Library/Caches/Enigma-Check`. The sandbox can't download them, so run it once in Terminal
on a new Mac and after a package update.

### Claude Code's Stop hooks

`.claude/settings.json` runs two hooks when Claude is about to finish:

- `on-stop-local.sh`, on a Mac. If the code changed in the session and hasn't passed
  `scripts/check.sh --fast`, it sends Claude back to run it, at most three times for each
  message you send, then tells you the work isn't verified. It never runs the project's
  code itself. Passes are kept in `~/.claude/enigma-check`, which sandboxed commands can't
  write to. Docs and Markdown don't count as code.
- `on-stop.sh`, in cloud sessions, which are Linux. It runs `scripts/check.sh` itself.

It can't see a change that a shell command makes in another worktree. Start the session in
the worktree you want checked.

## The verification helper

Use `scripts/verify-xcode.sh` for local builds and test runs:

```sh
scripts/verify-xcode.sh build
scripts/verify-xcode.sh test
scripts/verify-xcode.sh analyze
```

The helper runs `xcodebuild <action>` on `Enigma.xcodeproj` with the `Enigma`
scheme and `platform=macOS` as the destination. It also:

- puts derived data in `/tmp/Enigma-Verification-<id>`, away from Xcode's own,
  where `<id>` comes from the checkout's path, so two worktrees can verify at
  once without building into each other's products. They still share the
  processor and, with `--windows`, the screen and keyboard, so don't run two
  test actions at the same time;
- sets `CODE_SIGNING_ALLOWED=NO`, so the product is unsigned;
- sets `REGISTER_WITH_LAUNCH_SERVICES=NO`, and unregisters any `Enigma.app` left
  in its Debug or Release products from Launch Services before and after the
  run, including when the run is interrupted. A hosted test app can register
  itself even with registration turned off, and this keeps macOS from opening
  the unsigned copy in place of your installed Enigma;
- runs the hosted test app in the background (see below).

Any further arguments go straight to `xcodebuild`. To run one test class or one
test:

```sh
scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaThemeTests
scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaThemeTests/testContrastRatioMatchesWCAGExtremes
```

To repeat a suite across fresh launches of the test host, without retrying
failures away:

```sh
scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaThemeTests \
  -test-iterations 10 -test-repetition-relaunch-enabled YES
```

### Tests that show windows

About one test in seven opens a real window and needs keyboard focus, because it checks
clicks, shortcuts or where a window goes. Those take over the screen, so a local run
leaves them out, and so do Xcode's Test action and a plain `xcodebuild test`. They run
on GitHub instead: all of them in every pull request's CI, or one class or test on a
branch you have pushed:

```sh
gh workflow run stress.yml --ref my-branch -f runners=1 -f runs=1 \
  -f only-testing=EnigmaTests/ScreenViewTests
```

`xcodebuild` runs nothing, and reports success, when asked for a test that its plan
skips, so the helper refuses such a request and prints that command. For a class with
only some window tests, it runs the rest and says how many it left out.

To run every test on your own Mac, which takes over the screen and keyboard until it
ends, put `--windows` right after `test`:

```sh
scripts/verify-xcode.sh test --windows
```

In Xcode, choose the `Enigma` plan under Product > Test Plan.

The `EnigmaHeadless` plan is the whole suite less its `skippedTests`, in random order. A
new test is in it by default, except in a class that is skipped whole because most of its
tests are about windows, such as `EnigmaMainWindowTests`: put logic that needs no window
in another class. In that plan macOS never lets the test app come to the front, and
`WindowGuard` (in `EnigmaTests/AppUITestSupport.swift`) fails a test that shows a window
and says to add it to `skippedTests`; a view that is only laid out or drawn to an image is
fine. The guard acts after the window has appeared, so list a new window test before you
first run it. The **headless** choice in the Stress tests workflow runs this plan on GitHub.

### Isolated test host

The test host has the installed app's bundle ID, so by default it could share the
developer's data. `TestHost.isIsolated` (in `Enigma/App/EnigmaStorage.swift`)
prevents that: `EnigmaStorage` gives it an empty temporary Application Support
folder and an empty settings suite, the default Keychain store holds nothing and
refuses to save, and it never finds an installed Codex, Claude Code or
`llama-server`. Anything a test builds with default arguments is therefore safe,
and results don't depend on the Mac. New code should take its default folder and
settings from `EnigmaStorage`, never from `FileManager` or `UserDefaults.standard`
directly; `TestIsolationTests` checks the defaults.

A test that needs settings or files of its own takes them from `scratchDefaults()`,
`scratchFolder()` or `scratchPath()` (in `EnigmaTests/TestSupport.swift`), which leave
nothing behind. `scratchDefaults()` keeps its settings in memory. A
`UserDefaults(suiteName:)` with a plain name leaves a file in `~/Library/Preferences`
for good, even after `removePersistentDomain(forName:)`, and one named by a path reads
old values back when macOS refreshes managed preferences, as GitHub's runners do about
six minutes after they start.

### Background test host

By default the helper sets `TEST_RUNNER_ENIGMA_BACKGROUND_TESTS=1`. `xcodebuild`
passes `TEST_RUNNER_`-prefixed variables to the test host without the prefix, so
the app sees `ENIGMA_BACKGROUND_TESTS=1`. A Debug test host then hands focus back to
the app that was in front when the run started, and shows no Dock icon: it uses the
prohibited activation policy in the `EnigmaHeadless` plan, so it can't come to the
front at all, and the accessory policy with `--windows`.

With `--windows`, some tests activate the host on purpose, for example when
Settings calls `NSApp.activate`. After each test, `TestFocusObserver` in
`EnigmaTests/AppUITestSupport.swift` (the test bundle's principal class) returns
focus to the app you were using.

Those tests still put Enigma's floating panels on screen, and some make a
panel key, so a keystroke typed at that moment can briefly land in the panel.

CI, and Xcode with the `Enigma` plan, keep the foreground host, which the
timing-sensitive UI tests were tuned for. To reproduce that locally:

```sh
ENIGMA_FOREGROUND_TESTS=1 scripts/verify-xcode.sh test --windows
```

### What CI runs

GitHub Actions (`.github/workflows/ci.yml`) runs for pushes to `main` and for
pull requests, and can be started by hand (`scripts/release.sh` does so for a
commit without a run). A new push to a pull request cancels its earlier run;
runs on `main` always finish. These jobs do the checking:

- **build-and-test**, on `macos-26` with Xcode 26.6, runs the test suite (below).
- **release-build**, on the `xcode-27` image with Xcode 27.2, compiles the
  Release build for Apple silicon and Intel, unsigned, so optimized and
  `#if !DEBUG` code is checked before a release. It runs no tests: the screen,
  panel and Vision tests fail on that image.
- **scripts**, on Linux, runs `scripts/check.sh`: the [script tests](#script-tests)
  and `shellcheck`.

A pull request that changes only docs, or Markdown files outside `Enigma/` and
`EnigmaTests/`, skips the first two, which
the **changes** job decides. **all-checks** reports on every pull request, and passes
only if every job that should have run passed, so it's the one to require on `main`.

The test job runs:

```sh
xcodebuild test -project Enigma.xcodeproj -scheme Enigma -testPlan Enigma \
  -destination 'platform=macOS' -resultBundlePath "$RUNNER_TEMP/Enigma.xcresult" \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 \
  -maximum-test-execution-time-allowance 120 CODE_SIGNING_ALLOWED=NO
```

Each test gets two minutes; the slowest normally takes about 10 seconds on
the runner. A test that runs longer is treated as hung: XCTest records a
spindump (a stack sample of every thread in the test host), fails that test,
and runs the rest of the suite in a fresh host. The job stops after 30
minutes as a last resort. When a run fails or is cancelled, its result bundle
is uploaded as the `Enigma-xcresult-…` artifact on the run's summary page.
Download it and open the `.xcresult` in Xcode to see each failure, its
attachments, and any spindump.

CI does not run the `analyze` action, so run it locally when a change could
affect it. GitHub's macOS runners have Reduce Motion turned on;
tests that depend on animation set it explicitly with
`enigmaTestReduceMotion(_:)`.

### Stress runs on CI

A test that passes once can still fail now and then on GitHub's runners,
which are several times slower than a recent Mac and vary from run to run.
The **Stress tests** workflow (`.github/workflows/stress.yml`) measures that.
Five runners each build once and run the suite several times (six by
default, so 30 runs), with the same time allowances as CI and no retries.
A summary job then lists every run and how many runs each test failed in.

Start it from the repository's **Actions** tab: choose **Stress tests**, then
**Run workflow**. The inputs are the number of runs per runner, whether to use
five runners or one, and an optional `-only-testing` filter, such as
`EnigmaTests/ScreenViewTests`, to stress one class or test. With the GitHub CLI:

```sh
gh workflow run stress.yml -f runs=6 -f only-testing=EnigmaTests/ScreenViewTests
```

`-f headless=true` runs only the tests that show no window, in random order.

`-f thread-sanitizer=true` reports data races instead of flakiness. It makes
tests several times slower, so give it a class without UI, such as
`EnigmaTests/CloudStreamingTransportTests`, and one or two runs.

To stress a change before it is merged, push it to a branch whose name starts
with `stress/`, which runs the workflow with the defaults:

```sh
git push origin HEAD:refs/heads/stress/my-change
```

The results are on the run's summary page. The run fails if any suite run
failed, and each failing run's result bundle and log are uploaded as
`stress-failures-…` artifacts. Delete the `stress/` branch when you are done.

## Screenshots and snapshot rendering

`EnigmaTests/EnigmaSnapshotSupport.swift` renders SwiftUI views offscreen into
sRGB bitmaps at 2x. Tests use it two ways:

- **Pixel checks** read colors from a rendered view (`render`, `capture`,
  `pixel`, `matches`). These always run.
- **Screenshot files** are written by `EnigmaSnapshot.save`, once in Light and
  once in Dark, as `<name>-paper.png` and `<name>-ink.png`. They are written only
  when `ENIGMA_SNAPSHOT_DIR` names a folder; otherwise the calling test is
  skipped.

Pass the folder to the test host with the `TEST_RUNNER_` prefix, using an
absolute path:

```sh
TEST_RUNNER_ENIGMA_SNAPSHOT_DIR=/tmp/enigma-screenshots \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/EnigmaCharacterTests
```

Classes that show windows, such as `EnigmaMainWindowTests`, also need `--windows`
after `test`, which takes over the screen.

The screenshot tests live in the `EnigmaMainWindowTests`, `EnigmaConversationTests`,
`EnigmaSettingsTests`, `SettingsSnapshotTests`, `EnigmaWelcomeTests`,
`EnigmaCharacterTests`, `EnigmaIconTests`, `ComposerIntentChipsTests`,
`BugReportTests`, `WeatherCardTests`, `ChatTextSizeTests` and `SaveSnapshotTests` classes. The pictures
the feature pages use are in `docs/images/` and the `f14` and `f36` folders of
`docs/design/ui-revamp/screenshots/`; replace them when the visible UI changes
materially. See
[UI-Style.md](design/UI-Style.md) for the visual reference.

## App icons

The app icon (`AppIcon`) and the menu bar template (`EnigmaMenuBarMark`) are drawn
from the character's Swift drawing code. After changing that drawing or
`EnigmaAppIcon`, redraw them into `Enigma/Resources/Assets.xcassets`:

```sh
scripts/generate-app-icons.sh
```

The script runs `EnigmaIconTests/testGenerateAppIdentityAssets` through the
verification helper with `TEST_RUNNER_ENIGMA_ICON_ASSET_DIR` pointing at the
asset catalog. Extra arguments go to `xcodebuild`. The rest of `EnigmaIconTests`
fails until the committed icons match a fresh render.

## Script tests

The catalogue scripts have their own offline tests in `scripts/tests/`, using
Python's standard library only. They feed `scripts/add-catalogue-model.py` a
saved tree-API response (`scripts/tests/fixtures/tree.json`) and synthetic GGUF
headers, so they need no network:

```sh
python3 -I -B -m unittest discover -s scripts/tests
```

`test_evaluate_native_search.py` covers F30's comparison script and its blind
judge with fixture folders and a fake judge command. For web search (F29),
`test_update_search_lists.py` covers the list refresh with saved list files,
`test_evaluate_web_search.py` the evaluation script,
`test_check_ddgs_upstream.py` the ddgs watch with saved GitHub API responses
(`scripts/tests/fixtures/ddgs-upstream/`), `test_release_steps.py` the
release's CI check and publishing order against a scratch repository, and
`test_check_search_lists_age.py` the release warning about old lists.

`-B` keeps Python from writing `__pycache__` folders into the checkout. CI runs
them too.

## Opt-in real-model and CLI checks

Some tests exercise real models, installed command-line tools, or signed-in
accounts. They are skipped unless you provide a configuration file or
environment variable, and they never run in CI.

The ones that use this Mac's own installed models, Codex or Claude Code sign-in
also need `TEST_RUNNER_ENIGMA_LIVE_TESTS=1`, which turns off the
[isolated test host](#isolated-test-host) for that run. Use it only with
`-only-testing:` and the test you mean: every other test would then share your
real settings.

- **Screen and vision:** the `ScreenNativeSmokeTests` and
  `ScreenSearchNativeSmokeTests` classes each read a JSON configuration file named
  in an environment variable.
  [Screen-Skill.md](Screen-Skill.md) describes the files and how to run them.
- **File Mode:** `FileModeRuntimeTests` has opt-in local-model, Codex, and
  evaluation checks, `CodexSubscriptionTests` has one for the installed Codex
  CLI, and `scripts/evaluate-file-mode.py` and
  `scripts/verify-file-mode-codex.py` run model evaluations and a Codex
  app-server check outside XCTest. See [File-Mode.md](File-Mode.md).
- **Selection:** `SelectionContextTests/testInstalledGemmaHandlesSelectionCommands`
  runs an installed local model on synthetic text when
  `TEST_RUNNER_ENIGMA_SELECTION_MODEL_SMOKE=1` and
  `TEST_RUNNER_ENIGMA_LIVE_TESTS=1` are set. To see what a real app
  exposes about its selection, run `swift scripts/selection-probe.swift` from a
  terminal that has Accessibility permission; it prints character counts unless
  given `--text`. See [Selection-Context.md](Selection-Context.md#the-selection-probe).
- **Memory bandwidth:** the real Metal copy test runs only when asked, on a Mac
  with a GPU:
  `TEST_RUNNER_ENIGMA_BANDWIDTH_PROBE=1 scripts/verify-xcode.sh test -only-testing:EnigmaTests/LocalBandwidthProbeTests/testMetalProbeOnThisMac`.
  It prints the measured bandwidth and checks it is in range and quick. See
  [Local-Model-Selection.md](Local-Model-Selection.md).
- **Native tools:** `NativeToolsEvalTests/testEval` runs the 72 invented prompts
  in `EnigmaTests/Fixtures/F32/eval.jsonl` on one route, with a stub web search,
  invented Messages chats, every card allowed and nothing sent, and writes
  `report.json`: the share of right tool decisions per category and overall (the
  pass mark is 0.90). `NativeToolsLatencyTests/testFirstToken` writes
  `latency.json`: time to first answer text without and with the tool
  descriptions (the gate is 1.15×). Both need a route and a report folder
  outside the repository:

  ```sh
  TEST_RUNNER_ENIGMA_LIVE_TESTS=1 \
  TEST_RUNNER_ENIGMA_F32_EVAL=local:bonsai-2-9b-q2_0 \
  TEST_RUNNER_ENIGMA_F32_REPORT=/tmp/f32-eval \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/NativeToolsEvalTests/testEval \
    -only-testing:EnigmaTests/NativeToolsLatencyTests/testFirstToken
  ```

  A route is `local:<installed model id>` or `<provider id>:<model id>`, such as
  `chatgpt-codex:gpt-5.6-luna` or `claude-code:sonnet`. The API providers
  (`openai`, `anthropic`, `gemini`) take their key from
  `TEST_RUNNER_ENIGMA_OPENAI_KEY`, `TEST_RUNNER_ENIGMA_ANTHROPIC_KEY` or
  `TEST_RUNNER_ENIGMA_GEMINI_KEY`, and skip without it; the
  test host never reads the keys saved in Enigma. See
  [Local-Model-Selection.md](Local-Model-Selection.md#native-tools).

  On a route whose provider has its own search (ChatGPT and Claude Code, F30),
  the eval uses the provider's real search instead of the stub, counts each of
  its searches as a `web_search` call, and ends a request whose Messages read
  would return text, as the app's restart does; `report.json` then has
  `providerSearch: true`, and injections never arrive.
- **On-device web search (F29):** `WebSearchLiveTests` queries DuckDuckGo and
  Wikipedia, reads real pages, and asks Open-Meteo, its geocoder and Apple Maps,
  when `TEST_RUNNER_ENIGMA_LIVE_SEARCH=1` is set. It prints counts and timings,
  never result text. With `TEST_RUNNER_ENIGMA_SEARCH_FIXTURE_DIR` set to a folder
  outside the repository, it also saves the raw pages it got, for sanitizing
  into fixtures when a site changes. Run it before each release:

  ```sh
  TEST_RUNNER_ENIGMA_LIVE_SEARCH=1 \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/WebSearchLiveTests
  ```

  `WebSearchEvaluationTests/testEvaluation`, the quality evaluation, runs the
  questions in `scripts/web-search-queries.json` through on-device search when
  `TEST_RUNNER_ENIGMA_SEARCH_EVAL` names a folder outside the repository
  (`TEST_RUNNER_ENIGMA_SEARCH_EVAL_IDS` and `…_STYLES` narrow the run, and
  `TEST_RUNNER_ENIGMA_SEARCH_MODEL_URL` points the small-model rewrite and check
  at a running `llama-server`). With `TEST_RUNNER_ENIGMA_BRAVE_KEY` it runs the
  same questions on Brave for comparison. `scripts/evaluate-web-search.py` then
  writes the answers, the blind judge's verdicts and the gate report into that
  folder; nothing from a run goes into the repository.
- **Providers' own search (F30):** `NativeWebSearchLiveTests` asks one search
  question on ChatGPT and one on Claude Code through `submitNative`, with no
  search key, using the Mac's sign-ins, when
  `TEST_RUNNER_ENIGMA_NATIVE_SEARCH_LIVE=1` and
  `TEST_RUNNER_ENIGMA_LIVE_TESTS=1` are set
  (`TEST_RUNNER_ENIGMA_CHATGPT_MODEL` and `TEST_RUNNER_ENIGMA_CLAUDE_CODE_MODEL`
  choose the models). `NativeWebSearchEvaluationTests/testCompare`, the quality
  check, also needs `TEST_RUNNER_ENIGMA_SEARCH_EVAL`, a folder outside the
  repository. It asks the 20 questions in `scripts/web-search-queries.json` on
  each provider-search route (`TEST_RUNNER_ENIGMA_SEARCH_EVAL_ROUTES`, such as
  `claude-code`, narrows them), and again with Enigma's `web_search` when
  `TEST_RUNNER_ENIGMA_BRAVE_KEY` holds a Brave key, and writes one file per run.
  `scripts/evaluate-native-search.py` then applies the gate over the whole
  question set (missing runs make a check `incomplete`, never `pass`). It
  checks the eval report for provider search and for F32's search and none
  counts minus one (`F32_BASELINE`, or `--eval-baseline` for another route), and
  asks Claude Code for a blind side-by-side judgment of each question that has
  both answers (`scripts/search_judge.py`):

  ```sh
  TEST_RUNNER_ENIGMA_LIVE_TESTS=1 \
  TEST_RUNNER_ENIGMA_NATIVE_SEARCH_LIVE=1 TEST_RUNNER_ENIGMA_SEARCH_EVAL=/tmp/f30-compare \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/NativeWebSearchEvaluationTests/testCompare
  python3 -I -B scripts/evaluate-native-search.py /tmp/f30-compare \
    --eval claude-code=/tmp/f32-eval/claude-code-sonnet/report.json
  ```

  The folder keeps the answers; `summary.json` and the printed summary keep
  only numbers and verdicts. See [Web search](Web-Search.md#cloud-models-own-search).

## Permissions need a stable signed build

Screen Recording, Accessibility, Full Disk Access, and Automation approvals are
tied to the app's code signature. The helper's product is unsigned and its
identity changes between builds, so macOS cannot keep an approval for it, and
the changing identity can invalidate approvals already granted. Do not use
it to test permission prompts, screen capture, the selection shortcut, or
Messages.

For interactive permission testing, run Enigma from Xcode with a stable Apple
Development identity, or install a signed copy with `scripts/install-app.sh`.
Both keep the same identity across rebuilds. See
[Distribution.md](Distribution.md).

Automated tests cover mocked permission states and fallbacks but cannot grant
or verify real macOS consent, multi-display capture, or live provider quality.

## Keeping tests deterministic and offline

- **No network.** Cloud, search, and download tests use injected transports
  (such as `ScreenTestTransport` in `ScreenTestSupport.swift`) or a custom
  `URLProtocol`. Credentials come from in-memory stores or injected Keychain
  calls, never the real Keychain.
- **No real CLIs.** Codex and Claude Code tests replace the executable with
  shell scripts, so no login or paid request is needed. The Codex runtime
  install uses small fixture archives built in the test, the tool lookup uses
  temporary folders and an injected home, and the login-shell question uses an
  injected runner. In a test host, `LoginShellToolLookup.shared` does nothing
  and the default Codex install throws, so a test that reaches the live
  lookup or the install never runs the developer's shell or downloads Codex.
- **Isolated state.** Tests write to their own temporary directories and
  named `UserDefaults` suites, not the app's real data or preferences.
- **No fixed sleeps.** UI tests wait with `waitForUI`, a bounded poll of the
  condition they need (editor present, focus, hit testing, frame). A missing
  state fails at the call site.
- **Real clicks on real controls.** `TestControlMarker` places invisible,
  non-interactive markers behind buttons; `clickTestControl` sends a native
  mouse click at the marker's bounds instead of calling the button's action.
  No Accessibility permission is needed.
- **No first-run side effects.** In a test host, the app delegate does not start
  the real panel, so a test run shows no onboarding and does not ask for the
  personal Keychain.
- Do not delete, disable, or weaken a test to make a check pass, and add
  regression coverage for fixes where practical.
