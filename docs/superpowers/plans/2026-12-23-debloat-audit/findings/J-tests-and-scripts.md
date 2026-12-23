# J: Tests, fixtures, scripts, CI and the Xcode project

Read in full: every script, all ten `scripts/tests/test_*.py`, the workflows, both test plans, the scheme, the four fixture READMEs, the shared
Swift test helpers, AppCommandTests and NativeToolsProbeTests. The project file was read except its 313 per-file source entries, which a
script compared with the tracked files.
Read in part: ScreenViewTests, EnigmaMainWindowTests, and the fakes at the end of about 15 other test files.
Searched only: every other test class. Scripts listed every fake type, repeated helper and fixed wait, and compared all test bodies.
Not read: `scripts/tests/test_update_search_lists.py` around lines 310-330, most of `web-search-queries.json`, Info.plist, the entitlements,
ThirdPartyNotices, most asset `Contents.json` files, EnigmaExtract.js, and the rest of the large test classes (such as NativeToolRequestTests,
SelectionContextTests, WebSearchTests and MessagesToolCallingTests).

Summary: The checks are in good shape, and the scripts are compact and tested. The bulk is saved web pages no test opens, a project file that
lists every source file four times, and small fakes copied between test files. About 4,290 lines can go: 2,050 of fixtures, 1,250 of project
file, 945 of Swift test code and 45 of Python. No app code changes, and one repeated test goes. A further 965 lines depend on two owner
decisions (J-13, J-14) and aren't in that total. The coverage code in the installed app most likely comes from the test plans, and a published
release would get it the same way (J-1). Nothing was built or run. Line counts for J-2, J-4, J-5's defaults and J-8's sites were counted by
script; the rest are estimates from the code read.

## J-1. Turn off coverage in the test plans, so the shipped app isn't instrumented
Kind: speed
Lines: 0 in the app, +2 in the test plans
Where: Enigma.xctestplan:11-18; EnigmaHeadless.xctestplan (`defaultOptions`); scripts/install-app.sh; scripts/release.sh (`xcodebuild archive`)
Now: neither plan has a `codeCoverage` key. As far as I know, Xcode then gathers coverage, and writes `"codeCoverage" : false` only when it is
switched off. The setting reaches builds made through the `Enigma` scheme. `install-app.sh` builds Release through that scheme, which fits the
`__LLVM_COV` and `__llvm_prf` sections found in the installed copy. `release.sh` archives Release through the same scheme, overrides nothing
and doesn't check for those sections, so a published release would probably carry them too. The repository has one more sign: `scripts/check.sh:133`
sets `LLVM_PROFILE_FILE` for the test binaries, which matters only for instrumented code.
Change: add `"codeCoverage" : false` to `defaultOptions` in both plans. Optionally, have `release.sh` stop if the archived binary has either
section, with a case in test_release_steps.py (about +10 lines).
Same behaviour because: coverage only counts which lines ran. No script, workflow or document reads a coverage report.
Covered by: none. Check by building Release before and after and running `otool -l` on the binary.
Risk: low. The app should get smaller and slightly faster.
Touches: Enigma.xctestplan, EnigmaHeadless.xctestplan, optionally scripts/release.sh and scripts/tests/test_release_steps.py. `LLVM_PROFILE_FILE`
in the protected `scripts/check.sh` then does nothing; leave it to the owner.
Confidence: needs a check. The cause is inferred from the files and general Xcode behaviour. Run `otool -l` on the last published release too.

## J-2. Delete saved search pages no test opens, and build one from another
Kind: dead code
Lines: 0 in the app, about -2,050 in tests (fixture data)
Where: EnigmaTests/Fixtures/Search/: startpage-home.html (648), duckduckgo-nonsense-query.html (599), startpage-challenge.html (155),
mojeek-captcha.html (28), mojeek-forbidden.html and wikipedia-search.json (one line each); duckduckgo-changed.html (625)
Now: the first six are named only in their README and old plans. The owner dropped Mojeek and Startpage on 2026-10-29. The changed page is
`duckduckgo-results.html` with `body` renamed to `main` inside every class; doing that in a script gave the identical file.
Change: delete the six and their README rows. Add a small `SearchFixture` helper that makes the changed page, and use it at SearchEngineTests:167
and SearchSiteRunnerTests:287.
Same behaviour because: `git grep` finds none of the six names in Swift, Python, shell or workflow files. No test lists that folder or builds
these names. Both tests that use the changed page get the same bytes.
Covered by: SearchEngineTests.testDuckDuckGoChangedLayoutIsUnrecognized, SearchSiteRunnerTests.testUnrecognizedPageIsLoggedWithoutQuery
Risk: low. The pages stay in git history.
Touches: Fixtures/Search and its README, SearchTestSupport.swift, SearchEngineTests.swift, SearchSiteRunnerTests.swift
Confidence: proven

## J-3. Let Xcode follow the folders instead of listing every file
Kind: platform covers it
Lines: about -1,250 in the project file
Where: Enigma.xcodeproj/project.pbxproj: 9-335, 347-678, 698-1107, 1208-1542
Now: the 1,734-line project names each file as a build file, a reference, a group member and a source entry. Adding or moving a file means
editing all four, and branches conflict there.
Change: use synchronized folders for `Enigma` and `EnigmaTests` (Xcode 16 and later; CI has 26.6). Set exceptions for Info.plist, the
entitlements, `Search/Engines/UPSTREAM.json` and `EnigmaTests/Fixtures`, none of which is bundled now. Keep the `SearchData` and
`release-notes` folder references, the notices and the licence as they are.
Same behaviour because: a script found every tracked Swift file already in the project, so the same files compile. Leave the build settings
alone: `release.sh` needs each version setting exactly twice.
Covered by: the build and full suite, `EnigmaIconTests`, and scripts/tests/test_release_steps.py. Also compare the file list inside the built app
before and after.
Risk: medium. A missed exception could add or drop a bundled file. Do it alone, with no other branch open. Later, any Swift file left in those
folders gets compiled.
Touches: project.pbxproj. Do it before or after, never during, any finding that adds or removes files. The message in the protected `scripts/check.sh`
asking whether a file is in the project would be out of date.
Confidence: likely; needs a build and the comparison above

## J-4. Give the fake model engines shared defaults
Kind: duplication
Lines: 0 in the app, about -180 in tests
Where: EnigmaTests/ScriptedLocalEngine.swift, and 29 fake engines (1,033 lines) across the test files
Now: the fakes repeat empty `install` (24 times), `selectModel` (20) and `unload` (25), an `installedModels` that only wraps the one model
(19), stub downloads (21) and an empty `stream` (10): 168 lines. Four "no model" engines are nearly the same: LocalModelSelectionTests:1076,
EnigmaSettingsTests:1690, EnigmaWelcomeTests:619 and FileModeUITests:914.
Change: add those defaults to the `ScriptedLocalEngine` extension (about 12 lines), delete the copies, and use one `EmptyEngine` for the four.
Keep every override that records, waits, fails on purpose or returns a model a test reads.
Same behaviour because: the defaults do what the deleted methods did. The default download throws, so a test that needed one fails visibly.
Covered by: LocalModelSelectionTests, EnigmaSettingsTests, EnigmaWelcomeTests, FileModeUITests, LocalInferenceTests
Risk: low. A fake with a misspelt override would silently use the default, so check each fake that keeps one.
Touches: ScriptedLocalEngine.swift and the files with fakes. Do F-2, F-3 and F-4 first; they change the same protocol.
Confidence: likely; needs a compile

## J-5. One helper for scratch settings and one for scratch folders
Kind: duplication
Lines: 0 in the app, about -160 in tests
Where: 54 identical three-line set-ups in 18 files (AppCommandTests 20, CodexSubscriptionTests 10, ClaudeCodeSubscriptionTests 5). Settings
helpers: EnigmaSettingsTests:1399, EnigmaWelcomeTests:535, LocalModelSelectionTests:1187, CloudToolInstallTests:670,
SubscriptionModelRefreshTests:735, WebSearchTests:2205, CloudModelSelectionTests:486, 757. Nine folder helpers, such as
SubscriptionModelRefreshTests:727 and LocalBandwidthProbeTests:119.
Now: each writes a unique name, makes the settings or folder, and usually removes it. Some sites never do, such as ChatPersistenceTests:361
and LocalVisionTests:1680.
Change: add `scratchDefaults()` and `scratchFolder()` to an `XCTestCase` extension in AppUITestSupport.swift, both cleaning up at teardown.
Same behaviour because: every call still gets its own unique, empty store or folder. Leave sites that need the suite name (LocalVisionTests:135,
143 and AppCommandTests' panel size test), a folder that doesn't exist yet, or a resolved path.
Covered by: the tests that use them, and TestIsolationTests
Risk: low
Touches: AppUITestSupport.swift and about 20 test files
Confidence: likely; needs a compile

## J-6. One lock box and one gate for tests
Kind: duplication
Lines: 0 in the app, about -200 in tests
Where: boxes: SubscriptionModelRefreshTests:780, 790; LocalBandwidthProbeTests:126; EnigmaSettingsTests:1729, 1796; CloudToolInstallTests:697;
NativeToolPartsTests:195-216; MessagesToolCallingTests:1071, 1598, 1620; LocalInferenceTests:828; CloudModeTests:511; FreeModelsTests:701 and
others. Gates: ChatCompactionTests:1049, MessagesToolCallingTests:1539, ChatPersistenceTests:548, ResumableArtifactTransferTests:494
Now: two general boxes and about 22 single-purpose ones each wrap a value in a lock. The four gate actors have the same 13 lines, apart from
one method name.
Change: share one `LockedBox<Value>` (`value` and `update`) and one `Gate`. For local variables, `Mutex` already works, as at
ChatPersistenceTests:205.
Same behaviour because: each copy only guards a value or releases waiters once. Keep boxes with their own rules, such as the clocks,
`QuickAnswers` and `ScriptedFreeProvider`.
Covered by: the tests that use them
Risk: low. Changes must go through `update`: reading and then setting `value` would allow a race.
Touches: a shared support file and about 15 test files
Confidence: likely; needs a compile

## J-7. Share the fake key stores and "no network" transports
Kind: duplication
Lines: 0 in the app, about -150 in tests
Where: CloudModeTests:442-509; ScreenTestSupport.swift; FreeModelsTests:751, 780; RequestLifecycleTests:1494, 1500; SubscriptionModelRefreshTests:879;
CodexSubscriptionTests:1243; MessagesToolCallingTests:60; CloudStreamingTransportTests:296; CloudModelSelectionTests:835; search keys at
ScreenViewTests:1742, LocalModelSelectionTests:1381, EnigmaWelcomeTests:633, ScreenPipelineTests:1069, EnigmaMainWindowTests:3032
Now: `MockCredentialStore` and `MockCloudTransport` copy `ScreenTestCredentialStore` and `ScreenTestTransport` line for line. Several fixed-key
stores, empty search-key stores and three "no network" transports do the same job.
Change: keep one of each in the support files. Pass the key, or the failure message, as a parameter.
Same behaviour because: the first two pairs match exactly, and the rest return the same fixed answers. Keep the fakes that check something:
`CodexTestCredentials`, `NoCredentials`, `PresenceOnlyCredentials`, `CountingCredentials`, `FailingCloudCredentials`, `FailingSearchCredentials`.
Covered by: CloudModeTests, FreeModelsTests, ScreenProviderTests and the other files above
Risk: low
Touches: ScreenTestSupport.swift, AppUITestSupport.swift and the files above
Confidence: proven for the CloudModeTests pair, likely for the rest

## J-8. One helper for key presses
Kind: duplication
Lines: 0 in the app, about -75 in tests
Where: 43 `NSEvent.keyEvent(` calls (128 lines) in 11 files, 21 of them in EnigmaMainWindowTests, where 14 are the same Return press
Change: add `keyEvent(_:code:modifiers:in:)` and `pressReturn(in:)` to AppUITestSupport.swift.
Same behaviour because: the event has the same fields. Leave the three calls whose two character values differ (FileModeUITests:244,
EnigmaCompactPanelTests:898, ScreenCaptureTests:802). Keep each test's way of sending it (`sendEvent`, `keyDown`, `performKeyEquivalent`) and
any timestamp it sets on purpose.
Covered by: the tests that press keys
Risk: low. Many run only on GitHub, so read that run before merging.
Touches: AppUITestSupport.swift and up to 11 test files
Confidence: likely; needs a compile

## J-9. Share the card window and small-chat set-up
Kind: duplication
Lines: 0 in the app, about -75 in tests
Where: EnigmaConversationTests:2299-2339 and ChatCopyTests:582-614; MapCardTests:51, 466 and WeatherCardTests:336, 655; key windows at
EnigmaMainWindowTests:2885 and BugReportTests:314; SelectionContextTests:1405 and WebSearchTests:2250
Now: `CardHost` and `CopyHost` differ only in the menu host, a pasteboard, 100 points of height and two key presses. The map and weather tests
have the same small chat and offscreen window at other sizes. The last two rewrite the shared `composerEditor(in:)`.
Change: one `CardHost` with optional pasteboard and size, one offscreen host with a size, one `makeSmallChat`, and one keyable panel class.
Same behaviour because: each caller passes the size, pasteboard and engine it has now.
Covered by: EnigmaConversationTests, ChatCopyTests, MapCardTests, WeatherCardTests
Risk: low. The copy tests would gain the menu host unless it stays an option; make it one.
Touches: AppUITestSupport.swift and the files above
Confidence: likely; needs a compile and a GitHub run, since window tests don't run locally

## J-10. Drop one repeated test and merge two that overlap
Kind: duplication
Lines: 0 in the app, about -56 in tests
Where: EnigmaTests/ScreenViewTests.swift:1406-1422, 1509-1532; 956 and 1425
Now: `testRealComposerScreenRecordingDenialKeepsCompactDraft` is the first part of `testCompactPanelScreenRecordingDenialKeepsDraftAndOffersSettings`:
same set-up, steps and every assertion. The two `...CaptureShowsRetakeAndRemoveAndExcludesRemovedImageFromNextRequest` tests share 37 of about 47 lines.
Change: delete the first. Merge the capture pair into one test that keeps every check from both.
Same behaviour because: the first test's checks all remain in the named second one. For the merge, keep from :956 the attachment's source, the
text read off the screen before and after Remove, the missing preview and the empty engine requests. Keep from :1425 the controls inside the
bounds, the "Compact panel" marker, the selected passage and the changed composer after sending.
Covered by: the two tests that remain
Risk: low for the deletion. Medium for the merge: list both sets of assertions in the pull request.
Touches: ScreenViewTests.swift
Confidence: proven for the deletion (-16), likely for the merge (-40)

## J-11. One waiting helper that says what it waited for
Kind: duplication
Lines: 0 in the app, about -50 in tests
Where: `waitUntil` or `waitFor` copies: MapCardTests:79, WeatherCardTests:351, CloudModeTests:429, LocalInferenceTests:662,
RequestLifecycleTests:635, RequestTraceTests:147, ArticleExtractorTests:82, LocalToolStreamingTests near 700. Fixed sleeps: AppCommandTests:721-867
Now: eight private copies poll for a condition. The article one says nothing on a timeout, and the shared `waitUntil` can't say what it was
waiting for. The hot-key tests sleep 0.1 to 0.2 s and then check something that becomes true.
Change: give the shared `waitUntil` a description, and use it for the copies and for those hot-key checks.
Same behaviour because: the condition is the same, and a timeout still fails, now with a name. Keep every sleep that proves something does
NOT happen; polling can't prove that.
Covered by: the tests themselves
Risk: low. `LocalInferenceTests:662` yields instead of sleeping, so run it several times.
Touches: AppUITestSupport.swift and the files above
Confidence: likely; needs a compile

## J-12. Reuse the Python helpers that already exist
Kind: duplication
Lines: about -45 in scripts and their tests
Where: scripts/evaluate-web-search.py (`claude_judge`, `judge_prompt`, `format_sources`, `gate_checks`); scripts/search_judge.py; the `load` helper
in six files under scripts/tests
Now: `claude_judge` copies `search_judge.command_judge` with a 600 s limit instead of 300 s. `gate_checks` writes the same comparison six times.
Six test files have the same five-line script loader.
Change: call `command_judge(command, timeout=600)` and the shared prompt code, add an `at_least` helper beside `at_most`, and share one loader.
Same behaviour because: the command, prompt text and time limit stay the same.
Covered by: test_evaluate_web_search.py, test_evaluate_native_search.py
Risk: low. Compare the prompt text before and after. If the evaluator is retired (J-14), skip its part.
Touches: evaluate-web-search.py and six files in scripts/tests
Confidence: likely; run the Python tests

## J-13. Owner's decision: retire the finished tool-calling probes
Kind: dead code
Lines: 0 in the app, about -515 in tests (not in the total)
Where: EnigmaTests/NativeToolsProbeTests.swift (535 lines); docs/Testing.md:353-354; EnigmaTests/Fixtures/F32/README.md:4, 25
Now: these live probes recorded the F32 fixtures. F32 merged on 2026-10-29. They run only with a special variable, so every normal run skips
them; some need API keys, and they name older models.
Change: delete them and correct the two documents. First move `isInside(_:_:)` to a shared helper: NativeToolsTests, NativeToolsEvalTests and
NativeWebSearchEvaluationTests use it.
Same behaviour because: normal runs lose no check. What's lost is the ready-made way to record those fixtures again.
Covered by: NativeToolsTests keeps testing `isInside`
Risk: low, but it deletes opt-in tests, so the owner should say yes
Touches: the files above, NativeToolsTests.swift, NativeToolsEvalTests.swift, NativeWebSearchEvaluationTests.swift, the project file
Confidence: proven that nothing else uses them

## J-14. Owner's decision: fixtures and evaluators kept for later
Kind: dead code
Lines: -450 of fixtures (not in the total); the evaluators weren't costed
Where: EnigmaTests/Fixtures/CloudSearch/: the four `anthropic-*` and three `openai-*` files; scripts/evaluate-web-search.py,
scripts/evaluate-native-search.py, scripts/search_judge.py and their tests
Now: no test opens the seven fixtures. They were written for OpenAI and Anthropic search with the user's own key, which the owner deferred on
2026-10-29 and kept "as the design for later". The evaluators measured F29 and F30, both merged, and are still documented tools.
Change: if that search work is off the table, delete the seven files and their README rows. Keep the evaluators if search quality will be
measured again. Otherwise retire them with their tests.
Same behaviour because: `git grep` finds the fixture names only in the README and plans.
Covered by: nothing opens them
Risk: low
Touches: Fixtures/CloudSearch and its README; the scripts, if chosen
Confidence: proven that the fixtures are unused

## Looked at and left alone
- 12 fake Codex connections (about 500 lines): each scripts a different exchange. Sharing the common parts would save about 30 lines and make
  each test harder to follow.
- Other similar test pairs in WebSearchTests, SelectionContextTests, AppShellStateTests, SubscriptionModelRefreshTests, CodexSubscriptionTests,
  MessagesToolCallingTests and OnDeviceSearchTests: they share set-up, but each checks its own behaviour under its own name.
- Waits of 0.3 to 6 s in the tour tests: they prove nothing happens, and the tour has no fake clock. Shorter waits would weaken them.
- 0.2 to 0.5 s waits in SearchAssistTests, SubscriptionModelRefreshTests and FileModeUITests: those I read let real tasks settle, or outlast a
  real click guard, before a check. A fake clock can't replace them.
- `forced.txt` in the anthropic, openai and gemini F32 fixtures equals `call.txt`: each records its own request, and tests name both.
- `EnigmaTests/Acceptance`: approved by the owner before the feature was built.
- A set-up helper for the 54 main-window tests: it would save 24 to 50 lines, and the two lines are clear as they are.
- Repeated steps in ci.yml and stress.yml, and the repository-root line in five scripts: sharing them saves little.
- The matching Debug and Release settings in the project: `release.sh` needs each version setting twice.
- `scripts/check.sh` (protected) also repeats the unregister step in verify-xcode.sh. Not worth asking the owner to change.
- The `MessagesTool` icon and its tests: covered by C-3.

## Notes for other work
- Two comments in EnigmaMainWindowTests sit above the wrong test. The one about the text to Sam (near 1613) and the one about Recents (near 1672)
  describe other tests; the second belongs to `testNoTourChatReachesRecents` (1712). Move them.

## Possible bugs seen
- None in the app. If J-1's check confirms it, published copies carry coverage code they don't need.
