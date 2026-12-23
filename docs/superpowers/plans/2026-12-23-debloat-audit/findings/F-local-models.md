# F. Local models: llama-server engine, downloads, catalogue, model settings
Read in full: 19 of 19 files. Not read: none

Summary: The section is healthy. The transfer, storage, hardware and context-window files are lean, and most of their odd-looking code guards released installs or gigabyte downloads. What can go is mostly left from earlier designs: an Ollama format nothing uses, protocol defaults only test fakes reach, and a second model descriptor that wraps the first. About 230 lines (F-1 to F-8) can leave the app without a decision from the owner, for about 45 more in tests. F-1 is also E-1. Three owner choices (F-9 to F-11) could remove about 180 more. All counts are estimates from reading; nothing was built or run.

## F-1. Remove the Ollama format from the local client
Kind: dead code
Lines: about -33 in the app, -4 in tests
Where: Enigma/LocalInference/LocalMultimodalClient.swift:3-7, 15-21, 41, 81, 89-95, 109-118, 122-124; Enigma/Chat/MultimodalContent.swift:51, 81-82, 95-101
Now: The client can speak llama-server's format or Ollama's own, with a separate request body, reply parser and line splitter for Ollama.
Change: Delete `API`, the `api` property, `Format.ollama` and every Ollama branch, leaving the llama-server side as plain code. Drop `api:` from the engine's four uses (LlamaServerVisionEngine.swift:357, 436, 493, 764).
Same behaviour because: A word search for `ollama`, `openAICompatible` and `LocalMultimodalClient` shows the app builds the client in those four places only, always with `.openAICompatible`. Only ScreenProviderTests uses `.ollama`.
Covered by: ScreenProviderTests, LocalVisionTests, LocalToolStreamingTests. Rewrite `testLocalAdaptersRejectRemoteEndpointsAndTextOnlyModels` on `/v1/chat/completions`, keeping its remote-address, image and text-only checks.
Risk: low. Only unreachable branches go.
Touches: LocalMultimodalClient.swift, MultimodalContent.swift, LlamaServerVisionEngine.swift, ScreenProviderTests.swift. Same finding as E-1, so count it once. Do before F-6.
Confidence: proven

## F-2. Move the model library's fallback methods into the test engine
Kind: needless layer
Lines: about -27 in the app, +18 in tests
Where: Enigma/LocalInference/LocalModelEngine.swift:61-64, 104-119; Enigma/LocalInference/LocalModelLibrary.swift:27-32
Now: `LocalModelEngine` asks for two `download` methods and has defaults for `checkLibrary`, `startNewLibrary`, `deleteModel` and the `beforeCommit` download. `LocalModelLibrary`, the only real type, implements all of them.
Change: Remove the shorter `download(_:progress:)` from the app protocol and from `LocalModelLibrary`, and delete the extension. In EnigmaTests/ScriptedLocalEngine.swift, declare the shorter `download` and add the four defaults there.
Same behaviour because: The protocol has two conformers, `LocalModelLibrary` and the test protocol `ScriptedLocalEngine`. The app calls only the `beforeCommit` form (LocalChatViewModel.swift:775). The search found no test calling the short form on `LocalModelLibrary`. The default error "cannot be deleted by the current local engine" appears only in the extension, so nobody can see it today.
Covered by: the compiler, plus LocalModelSelectionTests, LocalInferenceTests and EnigmaSettingsTests, whose fakes use these defaults.
Risk: low. Real downloads keep the same call path.
Touches: LocalModelEngine.swift, LocalModelLibrary.swift, ScriptedLocalEngine.swift
Confidence: proven for the app; the test side needs a compile

## F-3. Give the local server one `prepare` and one `stream`
Kind: needless layer
Lines: about -30 in the app, +15 in tests
Where: Enigma/LocalInference/LlamaServerVisionEngine.swift:6-48, 316-322, 385-412
Now: `LocalVisionServing` has four `stream` and two `prepare` forms. The engine forwards each to one private method. The extension also has a chain of defaults in which a fake that lacks the longer form silently loses the temperature, reply limit or cut-off callback.
Change: Require one `prepare(messages:image:model:maximumTokens:)` and one `stream(messages:image:model:maximumTokens:temperature:onCutOff:)`, with an optional limit. Keep `warm`, `unload` and `benchmark`. Make the engine's private methods the requirements. Keep at most one short convenience for each, with a different argument list from the requirement: one that matches it could call itself forever. Move the defaults for `prepare`, `warm`, `unload` and `benchmark` to test support.
Same behaviour because: The engine is the only real conformer, and its short forms only fill in `nil`, 0.7 or an empty closure. The app's calls are LocalChatViewModel.swift:2096, 2114, 2118, 2256, 2893-2894, 3160-3161 and 3469-3471, and LocalModelSearchAssistant. Each must keep the temperature and limit it passes now.
Covered by: LocalToolStreamingTests (limits, temperature and prompt reuse), LocalVisionTests, ScreenPipelineTests, ChatCompactionTests
Risk: medium. Four fakes change: ScriptedLocalEngine, WarmingVision, NativeSmokeVision and PipelineVision. MainWindowTestEngine overrides the short forms, so check that its override is still called.
Touches: LlamaServerVisionEngine.swift, LocalChatViewModel.swift (A), ScriptedLocalEngine.swift, NativeToolRequestTests.swift, ScreenNativeSmokeTests.swift, ScreenPipelineTests.swift, EnigmaMainWindowTests.swift
Confidence: likely; needs a compile

## F-4. Give tool steps one streaming method
Kind: needless layer
Lines: about -22 in the app, +16 in tests
Where: Enigma/Files/AgentFileTools.swift:279-320; Enigma/LocalInference/LlamaServerVisionEngine.swift:606-609
Now: `LocalToolInference` has two `streamTools` forms. One default drops the temperature. Another answers a step whole through `completeTools`, for "a runtime that can't stream". The engine streams, so only fakes reach either.
Change: Keep the form with `temperature` as the only requirement. Pass `temperature: 0` in LocalChatViewModel.swift:3712, the one app call without it. Move the whole-step default, `unload` and `warmTools` defaults to test support. Keep `completeTools`, which file tasks and summaries use.
Same behaviour because: LlamaServerVisionEngine is the only conformer in the app, and its short form passes 0. AgentToolLoop.swift:179 already passes a temperature.
Covered by: LocalToolStreamingTests, MessagesToolCallingTests, NativeToolRequestTests, ChatPersistenceTests (titles)
Risk: low to medium. The app change is small, but many fakes conform.
Touches: AgentFileTools.swift (I), LlamaServerVisionEngine.swift, LocalChatViewModel.swift (A), one test support file, and the fakes that implement the short form (ChatPersistenceTests, MessagesToolCallingTests, NativeToolRequestTests)
Confidence: likely; needs a compile

## F-5. Fold the second model descriptor into the first
Kind: needless layer
Lines: about -45 in the app, about 0 in tests
Where: Enigma/LocalInference/LocalModelManifest.swift:85-91, 118, 226-244, 305-308, 327, 344-348, 537-575; LocalModelInstallationStore.swift:349-364
Now: `download` checks a `LocalModelDescriptor`, turns it into a `LocalVisionModelDescriptor`, then calls `downloadVision` with both. That method checks again, reads the hardware again and has fallbacks for a missing catalogue descriptor.
Change: Add a `modelArtifact` property to `LocalModelDescriptor`. Move these checks from the second type into its `validate()`: both artifacts valid, Hugging Face host, the account list, the pinned revision, the optional `vision` folder, matching repository and revision, different URLs, and memory above both files together. Merge `downloadVision` into `download`, keeping `runtime.validate()`. Use the descriptor directly in `installPackage` and `bytesOnHand`. Delete the second type.
Same behaviour because: The search for `downloadVision` finds one app caller, line 226, which always passes the catalogue descriptor, so the `?? 8192` and revision fallbacks can't run. The second memory guard can't fail there: `canInstall` is true only if the model fits or `permitsMemoryOverride` is true, and the guard accepts either. The type's `bundled`, `downloadByteCount` and `requiresUpdate` are used only by tests.
Covered by: LocalVisionTests' download, resume, cancel, rollback and disk tests, which call `downloadVision` 11 times. Move them to `download` through the file's `catalogDescriptor(_:)` helper (line 760), with `Self.fixtureMac` as the hardware. First add a test that each moved check still refuses a bad package.
Risk: medium. This is download code. The store selects a new catalogue model but not one without a descriptor (LocalModelInstallationStore.swift:193-194). So the two checks after a successful `downloadVision` that the old model stays selected (lines 391 and 411) must change to what `download` does. That is an edit to a test's expectation, so show it to the owner.
Smaller, safer step: delete only `bundled`, `downloadByteCount`, `requiresUpdate` and the repeated `artifact.validate()` at line 562, for about -14, and build the test lists from `BundledLocalModels.models`.
Touches: LocalModelManifest.swift, LocalModelInstallationStore.swift, LocalVisionTests.swift
Confidence: likely; proven for the smaller step

## F-6. Write the engine's repeated steps once
Kind: duplication
Lines: about -25 in the app, 0 in tests
Where: Enigma/LocalInference/LlamaServerVisionEngine.swift:327-335, 418-426, 531-538, 631-637 (taking the server); 357, 436, 493, 764 (the client); 555-563, 648-656 (counting a tool prompt)
Now: Four requests open with the same steps: wait for the warm-up, stop if cancelled, unload a busy server, cancel the idle timer and take the server. Four places build the same client. Two render and count a tool prompt.
Change: (a) Add a `client` property to `LocalModelRuntimeSession`. (b) Add one private method for the opening steps that returns the new ID. (c) Add one private method that returns the prompt's token count, with the error's last words as a parameter.
Same behaviour because: The steps match line for line, with these differences to keep. `generateTools` doesn't clear `cachedPrefix` in its opening. `benchmark` and `warm` don't wait for a warm-up, so leave them out of (b). `generate` and `generateTools` finish their stream on cancellation rather than throw. The messages end "for this file task" and "for this request", and `completeTools` uses the default `task:`.
Covered by: LocalToolStreamingTests and LocalVisionTests (cancel, replace, idle unload and prompt reuse)
Risk: (a) low. (b) medium, because the order across `await` decides who owns the server. The method must run on the same actor with no extra `await` between the last check and `activeID = id`. (c) low.
Touches: LlamaServerVisionEngine.swift. Do (a) after F-1. E-2 shares token counting between the two tool loops, not this code.
Confidence: likely

## F-7. Share the code that runs a setup tool and collects its output
Kind: duplication
Lines: about -25 in the app, 0 in tests
Where: Enigma/LocalInference/LlamaServerVisionEngine.swift:1120-1156; Enigma/Cloud/CodexRuntimeInstaller.swift:477-512
Now: The engine install and the Codex install each have a `run` that starts a process, sends its output to a file, applies a time limit, handles cancellation and reads the file back.
Change: Add one helper beside `Process.terminateThenKill` in CommandLineToolLocator.swift. It takes the folder, environment, limit and grace period, and returns the status, output and whether time ran out. Each installer keeps a short wrapper with its own error.
Same behaviour because: Both have the same shape. Keep as parameters the limits (30 and 60 seconds), the grace periods (3 and 2 seconds) and the environment. The engine's version throws one message for any failure, while Codex reports a timeout separately. Two small differences would go: Codex also sets an empty standard input and the working folder, and the engine's cancel sends only a polite stop. With the helper, a tool that ignores that stop is killed, so a cancelled install can't hang.
Covered by: LocalVisionTests:750 (a tool that ignores the stop), its download tests, and the Codex installer tests
Risk: medium. Both installs depend on it.
Touches: LlamaServerVisionEngine.swift, CodexRuntimeInstaller.swift (G), CommandLineToolLocator.swift (G). Overlaps G-5, which changes the Codex timeout flag: do them together.
Confidence: likely

## F-8. Clear small leftovers
Kind: dead code, duplication
Lines: about -22 in the app, 0 in tests
Where and change:
- LocalModelManifest.swift:127-133: delete `multimodalMemory`. Only LocalModelSelectionTests:1399 uses it, so put the number in that fixture. -7.
- LocalChatViewModel.swift:712-745: drop the `vision` parameter of `installModel` and its four uses. The two app calls and every test call leave it out. -5. Keep `importID(for:vision:installed:)`, which a test calls with `vision: true`.
- LocalModelBenchmark.swift:46-58: write the shared part of the two `isApplicable` checks once (version, Mac, power mode, age and valid numbers). -3.
- LlamaServerVisionEngine.swift:1018 on: build the loopback address once for `isListening` and `availablePort`. -4.
- LocalModelManifest.swift:31, LocalModelManagerSection.swift:151, BundledLocalModels.swift:53: drop `advertisedMemoryRange`. The catalogue always sets it to nil, and only catalogue models reach that line of the screen. -3.
Same behaviour because: Word searches found only the uses named. `advertisedMemoryRange` is an optional key in saved records, so old records still decode without the property. `requiresUpdate` doesn't compare it.
Covered by: LocalModelEstimateTests, LocalModelSelectionTests, LocalInferenceTests (imports), and LocalModelCatalogueTests, which decodes an old record holding this key (line 409)
Risk: low
Touches: the files named; LocalChatViewModel.swift belongs to A
Confidence: proven, except the loopback address, which is likely. If F-11's signed catalogue stays, a future one could no longer show a memory range.

## F-9. Owner decision: drop model profiles no release ever offered
Kind: dead code
Lines: about -20 in the app, about -5 in tests
Where: Enigma/LocalInference/LocalMultimodalProfile.swift:30-33, 42-44, 48-52, 61-65, 76-80, 94, 144-150, 171-174; LocalModelManifest.swift:45-48
Now: The list still holds Qwen3-VL 4B, 8B and 32B, Gemma 4 E2B, Ministral 3B, MiniCPM-V 4 and 4.5, and a rule that guesses Qwen3-VL for records with no profile.
Change: Delete those seven cases, `legacyQwen` and the `qwen3vl` maker rule. Give the test fixture that relies on them a profile that stays.
Same behaviour because: I listed the profiles in the bundled catalogue of all ten releases, v0.9.0 to v0.13.3. None uses these seven, and v0.9.0 already saved a profile with each model.
Covered by: LocalModelCatalogueTests (old records and retired models), LocalModelEstimateTests
Risk: medium. The catalogue had some of them for a few days before v0.9.0. If a development install still holds one, its saved record would become unreadable and the model would leave the list. The owner should check for one first.
Keep: SmolVLM2, MiniCPM-o 4.5, and every other Gemma, Ministral and Qwen case. Releases offered them, so people may have them installed.
Touches: LocalMultimodalProfile.swift, LocalModelManifest.swift, LocalModelEstimateTests.swift, LocalModelSelectionTests.swift
Confidence: proven for releases; development installs need the owner's check

## F-10. Owner decision: keep or drop picking between sizes of one model
Kind: needless layer
Lines: about -60 in the app, and several hundred in tests
Where: Enigma/LocalInference/LocalModelSelection.swift:18-41, 162-176, 220-226, and the non-ternary half of `estimate`
Now: The rules rank several sizes of one family, prefer 4-bit files and estimate ordinary and mixture-of-experts models. The catalogue has three families with one ternary file each, so for new downloads these branches never decide anything.
Change: If the catalogue will stay at one file per family, delete the ranking inside a family. Keep the speed estimates, which installed older models may still use.
Same behaviour because: LocalModelCatalogueTests pins three models, one per family. The feature's page keeps the wider rules on purpose, for a later catalogue, and EnigmaTests/WiderCatalogue.swift (315 lines) exists to test them.
Covered by: `testPicksForEveryMemorySize`, `testCatalogueIsTheThreeBonsaiModels`
Risk: medium. It is easy to cut something an older install uses, and a wider catalogue would need it written again.
Touches: LocalModelSelection.swift, LocalModelSelectionTests.swift, LocalModelCatalogueTests.swift, WiderCatalogue.swift, docs/Local-Model-Selection.md
Confidence: needs a check: the owner's plans, then each branch against the retired models

## F-11. Owner decision: keep or drop signed catalogue updates
Kind: dead code
Lines: about -100 in the app, about -90 in tests
Where: Enigma/LocalInference/LocalCatalogUpdates.swift (all 89 lines); LocalModelAdvisor.swift:18, 34, 43, 59, 116-119; Enigma/App/AppShellView.swift:615; LocalModelManagerSection.swift:121
Now: The app can fetch a signed model list once a month, but only if Info.plist has an address and a key. It has neither, so it always uses the built-in list.
Change: Delete the file, the `trust` setting and the refresh calls, or leave it all for the day a list is hosted.
Same behaviour because: `LocalModelCatalogURL` and `LocalModelCatalogPublicKey` don't appear in Info.plist, the Xcode project or `scripts/`. `configured` is therefore nil and `catalog()` returns the built-in list at its first guard.
Covered by: four tests in LocalModelSelectionTests (lines 650, 667, 973, 1002). They go with the code; `testSignedCatalogueVerifiesWithAndWithoutSensitiveTools` also checks that an unreviewed package gets no sensitive tools, so keep that part.
Risk: low for the app today. The cost is losing a finished, tested feature that the docs describe as built and not switched on.
Touches: the files above, LocalModelSelectionTests.swift, docs/Local-Model-Selection.md
Confidence: proven that it can't run today

## F-12. Move two self-contained groups into their own files
Kind: split
Lines: 0
Where: LlamaServerVisionEngine.swift:1018-1187 (loopback networking, the engine download, leftover servers); LocalModelManifest.swift:357-535 (file lock, partial download, verified file)
Now: The engine file is 1,187 lines and the manifest file is 575. Each ends with types that don't depend on the main one.
Change: Move them unchanged to `LocalVisionRuntime.swift` and `VerifiedModelArtifact.swift`. Leave the engine actor whole.
Same behaviour because: The code only moves. Anything marked `private` or `fileprivate` needs a check first.
Covered by: the compiler
Risk: low
Touches: the two files, two new ones and the Xcode project. Do last, after F-5 to F-7.
Confidence: likely

## Looked at and left alone
- `completeTools` and `streamTools` as one method: they cancel, time out and report errors differently.
- The store's similar managed-file checks for install, delete and backup: they differ in small ways, and a mistake could delete gigabytes to save about 15 lines.
- The store's hand-written record decoding: it keeps records it can't read unchanged.
- The single-record library, old staging names and `BundledLocalModels.retired`: released versions wrote that data.
- The SmolVLM message for `smolvlm-2b-q4:vision`: v0.9.0's source has that ID.
- Gemma image batches, cache layouts and the older profiles: installed older models use them.
- `minimumMemory` and `recommendedMemory`: required keys in saved records.
- `modelSupportsAudio`: false for all three models, but the catalogue script and its test write it. About 7 lines, not worth the churn.
- Advisor, Selection, Benchmark and BandwidthProbe: separate jobs (state, rules, saved results, one measurement) with no real overlap beyond F-8.
- LocalModelLibrary: thin, but it keeps file work off the main actor.
- ResumableArtifactTransfer: every branch covers a real way a download can stop. G-5 reuses its activity token.
- LocalHardwareProfile, LocalBandwidthProbe and LocalContextWindow: already lean.
- The fallback when the server has no tokenizer: an older or separately installed llama-server may lack it.
- The two progress texts: their wording differs.
- "Vision" in type names: renaming alone removes nothing.
- The evaluation hooks (`fileDiagnostics`, `fileContextOverride`, `plainTimings`): the live evaluations use them.

## Possible bugs seen
- None confirmed. One weak spot: cancelling an engine install sends its helper tool only a polite stop, and the forced stop waits for the 30-second limit (LlamaServerVisionEngine.swift:1132-1154). F-7 would fix it.
