# G. Cloud
Read in full: 23 of 23 files. Not read: none
Summary: The section is healthy. The December review removed most of the real repetition, and the API-key clients already share one tool loop, one retrying POST and one stream reader. What is left is one large duplicate (Claude Code's plain and tool streams), a few overloads and branches only tests reach, and small repeats in the settings model and the Codex installer. About 200 of 7,863 lines (2.5%) can go from the app, and about 15 from the tests. Nothing here was built or run; the evidence is reading and `git grep` over Enigma, EnigmaTests and EnigmaUITests. The three API-key routes offer little: their differences are the providers' wire formats.

Net of all findings: about -198 in the app, about -13 in tests.

## G-1. Drop the two test-only `executableURL` overloads
Kind: dead code
Lines: about -19 in the app, 0 in tests
Where: Enigma/Cloud/CodexAppServer.swift:109-118, Enigma/Cloud/ClaudeCodeSubscriptionClient.swift:101-109
Now: Each runtime has `executableURL()` (nil in an isolated test host) and a second `executableURL(environment:home:…)` whose parameters all have defaults and which only calls `search(…).executableURL()`.
Change: Delete the second one in both. In the tests, write `.search(environment:home:…).executableURL()`, as CloudToolInstallTests:403-407 already does.
Same behaviour because: `git grep '(CodexRuntimeConfiguration|ClaudeCodeRuntime)\.executableURL\('` finds only no-argument calls in the app. Calls with arguments are only in CloudToolInstallTests:362, 408, 411, 504 and ClaudeCodeSubscriptionTests:708. The no-argument version, with its test-host guard, stays.
Covered by: the five tests above, unchanged in what they check; TestIsolationTests:33-34.
Risk: low, the compiler finds every caller.
Touches: CodexAppServer.swift, ClaudeCodeSubscriptionClient.swift, CloudToolInstallTests.swift, ClaudeCodeSubscriptionTests.swift
Confidence: proven

## G-2. Move the two short `CloudToolLoop.run` overloads into the tests
Kind: dead code
Lines: about -25 in the app, +20 in tests
Where: Enigma/Cloud/CloudToolCalling.swift:53-64 and 120-131
Now: `run` has three versions. The app calls only the one with a `budget` (:359, :454, :558). The version without a budget and the "whole text" version exist for tests.
Change: Move both to an `extension CloudToolLoop` in a test file. Put the first one's comment about how text is shown on the remaining `run`. Keep `budget` optional, as the moved helper passes nil.
Same behaviour because: `git grep 'CloudToolLoop\.run\('` finds the short versions only in CloudToolStreamingTests:740 and MessagesToolCallingTests:282, 1107, 1125, 1144. The code moves unchanged.
Covered by: those tests.
Risk: low
Touches: CloudToolCalling.swift, one test file
Confidence: proven

## G-3. Use one stream function for Claude Code, with or without tools
Kind: duplication
Lines: about -45 in the app, 0 in tests
Where: Enigma/Cloud/ClaudeCodeSubscriptionClient.swift:581-642, Enigma/Cloud/CloudToolCalling.swift:844-959
Now: The plain stream repeats the tool stream's process handling, parser loop, reconnecting state, "not logged in" mapping, missing-result error and clean-up. Codex already has one function with an optional toolbox (CodexSubscriptionClient:175).
Change: Give the tool version `toolbox: (any AgentToolbox)?` and make both protocol methods call it. With no toolbox it must:
- launch with `chatArguments` and `standardInput(prompt:image:)`, not interactive, and send neither control message;
- treat `providerSearch` as nil, so no text is held and no sources are collected;
- show each token as it is, not through `StepText`, which holds back outer whitespace;
- ignore `.controlRequest`.
Same behaviour because: The remaining branches match line for line (`.token`, `.retrying`, `.responseStarted`, `.completed`, `.failed`, the exit error). `closeInput()` does nothing for a plain process, because `writer` is only set when interactive (:307-310), and `.inputClosed` is only thrown by `send`, which plain chat never calls.
Covered by: ClaudeCodeSubscriptionTests:98 (plain tokens and input), 121 and 155 (screenshot), 200, 313 and 366 (Stop), 218 (both modes in one test), 338, 348, and 240-1272 for tools and search. Write one test first: a plain reply whose tokens have leading and trailing whitespace arrives unchanged.
Risk: medium. It is the main path for Claude plan users, and the four differences above are easy to lose. Unlike the API-key routes, it can be tried by hand with a signed-in Claude Code.
Touches: ClaudeCodeSubscriptionClient.swift, CloudToolCalling.swift, ClaudeCodeSubscriptionTests.swift
Confidence: likely; needs the new test and a hand check

## G-4. Remove the provider-citation path nothing feeds
Kind: dead code
Lines: about -13 in the app, about -20 in tests
Where: Enigma/Cloud/NativeWebSearch.swift:20-25, 127, 137-140, 145-155; comments at 4 and 123
Now: `NativeWebSearchSources.cited(_:)`, `citedSources`, the `linksAreCitations: false` branch and `selectSources`' separate `cited:` and `linked:` inputs were built for OpenAI's and Anthropic's own search (F30), which was deferred. The comments still say four routes and four clients; there are two.
Change: `selectSources(linked: [URL], discovered:)` and `selection()` with no argument: the answer's links titled from the results, or the results when there are none. Correct the two comments.
Same behaviour because: `git grep '\.cited\('` finds only NativeWebSearchTests:150. All four `selection` calls in the app pass `true` (CloudToolCalling:939, 950; CodexSubscriptionClient:338, 346). With `citedSources` always empty, that branch is exactly the new function.
Covered by: NativeWebSearchTests:73-158, rewritten to feed links instead of citations. Keep every check on order, duplicates, unsafe links, site names and the limit of eight; only the checks on `cited` itself go.
Risk: low in code. The owner should confirm: search through OpenAI and Anthropic API keys was deferred, not cancelled, and would need about these 13 lines back.
Touches: NativeWebSearch.swift, CloudToolCalling.swift, CodexSubscriptionClient.swift, NativeWebSearchTests.swift
Confidence: proven (unused); needs the owner's answer

## G-5. Share one Mac-activity token, and use `Mutex` for the two flags
Kind: duplication, platform covers it
Lines: about -34 in the app, 0 in tests
Where: Enigma/Cloud/CodexRuntimeInstaller.swift:158, 492, 514-557; Enigma/LocalInference/ResumableArtifactTransfer.swift:9-34
Now: `BackgroundActivityToken` copies `ProcessActivityToken` in the other file. `QuietInstallFlag` and `TimeoutFlag` are hand-written lock classes around one Bool.
Change: Give `DownloadActivity` a private factory `processInfo(options:)` that uses `ProcessActivityToken`. Define `.system` and `.background` with it in ResumableArtifactTransfer.swift and delete the copy. Replace the two flags with `Mutex(false)` from `Synchronization`, which nine app files already import.
Same behaviour because: The two token classes do the same thing (end once, and on deinit), and the options stay as they are: `[.userInitiated, .idleSystemSleepDisabled]` and `.background`. `Mutex` gives the same exclusion as `NSLock`.
Covered by: SubscriptionModelRefreshTests:303 (uses `quietInstall.begin()` and `end()` directly, so its two calls change form). Nothing covers the timeout flag, whose change is mechanical.
Risk: low. If the compiler refuses a local `Mutex` captured by the timeout task, keep `TimeoutFlag` (7 of the lines).
Touches: CodexRuntimeInstaller.swift, ResumableArtifactTransfer.swift (LocalInference auditor's file), SubscriptionModelRefreshTests.swift; do with G-6
Confidence: likely; needs a compile

## G-6. Write the quiet Codex upgrade once
Kind: duplication
Lines: about -8 in the app, 0 in tests
Where: Enigma/Cloud/CodexRuntimeInstaller.swift:188-200 and 341-356
Now: The launch and daily checks each hold the same steps: retry rule, `quietInstall` begin and end, upgrade, clear the two failure keys, or record the failure.
Change: `private static func quietUpgrade(in:defaults:now:upgrade:) async -> Bool`. The launch check ignores the result; the daily one returns `(step, step == .nothing ? false : await quietUpgrade(…))`.
Same behaviour because: Same calls in the same order, on the same keys. The daily check already returns `false` when nothing is due, when it is waiting, when another install is running, and on failure.
Covered by: CloudToolInstallTests:435, 447, 494; SubscriptionModelRefreshTests:247-328.
Risk: low
Touches: CodexRuntimeInstaller.swift; do with G-5
Confidence: proven

## G-7. Tidy the repeats in CloudSettingsModel
Kind: duplication, dead code, needless layer
Lines: about -22 in the app, 0 in tests
Where: Enigma/Cloud/CloudSettingsModel.swift:314, 903-908, 914-919, 923, 966-968, 991-998, 1029-1032, 1036-1046, 1064-1067, 693, 700; Enigma/Cloud/ClaudeCodeSubscriptionClient.swift:537-539
Now and change:
- `credentialRevision` is written twice and never read (-3). Delete it.
- Saving and removing a key end with the same five lines (-5). Move them into `forgetModelList`, which only those two call, and rename it `keyChanged(for:)`. Run them before its early `return`.
- Four places set `models`, `hasLoadedModelList` and `discoveryError`, then pick the default (-3). Use one `show(_ models:)`. Leave `loadCachedModels` (:936) alone: it doesn't clear the error.
- `mayUseChatGPT()` and `mayUseClaudeCode()` only forward to `mayUse(_:)` (-7). Make that one internal and call it.
- `runtimeSignInScript()` and `runtimeInstallScript()` only forward (-4). Call `$0.runtime.signInScript()` and `$0.runtime.installScript()`.
Same behaviour because: `git grep credentialRevision` finds only its declaration and two writes. It is `@Published`, so writing it redraws, but `connectionStates[provider] = .idle` in the same call is `@Published` too and does the same. `discoverModels` has already cleared `discoveryError` when it shows its list. The rest are moves.
Covered by: CloudModelSelectionTests:37, 154, 368; SubscriptionModelRefreshTests:140-240 (method names change); ClaudeCodeSubscriptionTests:517, 584; FreeModelsTests:532, 553.
Risk: low
Touches: CloudSettingsModel.swift, ClaudeCodeSubscriptionClient.swift, SubscriptionModelRefresh.swift:100 and 117, SubscriptionModelRefreshTests.swift
Confidence: proven

## G-8. Let Swift write `CloudModel`'s initializer
Kind: platform covers it
Lines: about -10 in the app, 0 in tests
Where: Enigma/Cloud/CloudDomain.swift:108-118 and 124-136
Now: An 11-line `init` copies the parameters into the properties. It exists only because `init(from:)` in the struct body turns off Swift's own.
Change: Move `init(from:)` into an extension in the same file and delete the written `init`.
Same behaviour because: The synthesized one has the same names, order and defaults (`nil`, `false`, `nil`, `nil`). `init(from:)` is unchanged, so old caches decode as before.
Covered by: every test that builds a `CloudModel`; CodexSubscriptionTests:395 for old caches.
Risk: low, checked by the compiler
Touches: CloudDomain.swift
Confidence: likely; needs a compile

## G-9. Remove two parser branches for errors that can't reach them
Kind: dead code
Lines: about -7 in the app, about -1 in tests
Where: Enigma/Cloud/CloudToolCalling.swift:513-515 (Anthropic), 597-603 and 622 (Gemini); Enigma/Cloud/CloudToolStreaming.swift:201
Now: `toolTurn` checks for an `error` key, and Gemini's also for a missing candidate, from when replies came whole. The stream assemblers now build that dictionary themselves, never with an `error`, and Gemini's always with a candidate. Gemini's second return value is thrown away.
Change: Drop both `error` checks. Pass Gemini's candidate straight in and return only the turn. **Keep OpenAI's check (:396)**: its dictionary is OpenAI's own final `response` object, which has an `error` field.
Same behaviour because: The only app callers are CloudToolStreaming:142 and 201. The dictionaries are built at :140-141 and :199-201. Error events already throw earlier, in `consume`.
Covered by: CloudToolStreamingTests:254 and 386 (the second passes the candidate and compares `assembler.modelContent` with its own `content`), and the fixture tests around them.
Risk: low. The Anthropic route can only be checked with fixtures, but its change is only a deletion.
Touches: CloudToolCalling.swift, CloudToolStreaming.swift, CloudToolStreamingTests.swift
Confidence: proven

## G-10. Clear small leftovers
Kind: dead code, needless layer
Lines: about -15 in the app, about -12 in tests
Where and change:
- CloudModelCapabilities.swift:175-177, 203, 205, 213: `modelsWithoutFunctionCalling` has been empty since it was added (2244ce2), and `lacking:` is passed only by NativeToolsTests:85-91. Remove both, and the test's use at :47 (-5, tests -8).
- CloudDomain.swift:81: `supportsNativeWebSearch` is used only by NativeWebSearchTests:29-34. Its first check already compares the whole set (-2, tests -4).
- CloudDomain.swift:91-92: `selectableProviders` is `allCases` under another name (-3). Its users are CloudSettingsModel:460, 472, CloudSettingsPage:64 and FreeModelsTests:593.
- CodexSubscriptionClient.swift:277, 418, 431: `isolatedTools` always equals `toolbox != nil`. MessagesToolCallingTests:432 passes `true` without a toolbox and should pass its own (-2).
- CodexSubscriptionClient.swift:171-173: replace the middle `stream` overload with `toolbox: … = nil` on the full one (-3).
Leave `PATH` in the two `environment` dictionaries: it is always overwritten before use, but it is a safe default for two lines.
Same behaviour because: Each value is constant or derived at every app call, by `git grep` of each name.
Covered by: NativeToolsTests, NativeWebSearchTests:26, MessagesToolCallingTests:425, ChatContextTests:353, FileAgentTests:133.
Risk: low
Touches: the files named, SubscriptionModelRefresh.swift:200 and 205 unchanged
Confidence: proven

## G-11. Give the saved cloud choices their own file
Kind: split
Lines: 0
Where: Enigma/Cloud/CloudSettingsModel.swift:4-221 and 1131-1155
Now: The 1,155-line file starts with `CloudModelMove` and `CloudPreferencesStore`, 218 lines that only read and write defaults, and ends with `CodexInstallFailure`, which describes installer errors.
Change: Move the first two to CloudPreferencesStore.swift and the last to CodexRuntimeInstaller.swift. Leave the settings model itself whole.
What it buys: The provider clients, `NewestModelProvider` and the free pool use the store without the settings model, so its one-off migrations could be read and changed without opening the model. The file drops to about 910 lines.
Same behaviour because: It only moves code. Check for `private` or `fileprivate` members used across the new boundary.
Covered by: CodexSubscriptionTests:493, 566, 583, 602; CloudModelSelectionTests.
Risk: low
Touches: CloudSettingsModel.swift, CodexRuntimeInstaller.swift, one new file, and Enigma.xcodeproj, which lists each source file (4 lines); do after G-5 to G-7
Confidence: likely; needs a compile

## Looked at and left alone
- The route and API-key checks opening all six API-key streams: a shared helper saves about 4 lines, and Gemini's plain chat prepares the request before it checks the key, so the first error shown could change.
- The per-provider request bodies, `shrink` and `deliver` blocks: real wire-format differences, and one tool loop was already rejected.
- Repeated OpenAI reasoning and Gemini `generationConfig` lines: 2 to 3 lines each, no net saving.
- `Metadata.takesImages`: true on every OpenAI row today, but removing it saves 3 lines and the way to mark a text-only model.
- `reviewedModelIDs` (hint, tests only, 13 lines): five test files use it to check every listed model, and it reads private tables. Moving it would expose them.
- `FreeModelCatalog.showsApple`, `applePCC`, `isApplePCCAvailable`: waiting for Apple's entitlement.
- `CloudPreferencesStore` migrations and `NetworkDiskCache` clean-up: released versions wrote that data.
- Keychain `account:` methods: the Brave search key uses them.
- `CodexPipeWriter` and `ClaudeCodeProcess` writing, and one shared process class: they block and cancel differently, and V4 rejected it.
- 8 MB line splitting in CodexAppServer, ClaudeCodeStreamParser and ServerSentEventParser: a shared type saves about 5 lines and the errors differ.
- Search-page parsing in the two plan clients (ClaudeCodeSubscriptionClient:495, CodexSubscriptionClient:389): five equal lines each, about -3 after a helper.
- ChatGPT and Claude Code account checks and sign-in in CloudSettingsModel: they look alike, but one is a browser sign-in over RPC and the other a Terminal script, with different guards.
- `laterNetworkError` and `laterCloudError`: different levels (URLError and CloudProviderError), both tested.
- `SubscriptionModelRefresh.streamFiles`: like `run`, but it must not retry a File Mode turn.
- CloudSettingsForm's small helpers: tested, and only 3 to 8 lines.
- Version comparison in CodexRuntime and InstallLocation: about -8, but it ties the updater to the Codex installer.
- `CloudProviderRegistry`'s short initializer: dozens of tests use it.

## Possible bugs seen
None.
