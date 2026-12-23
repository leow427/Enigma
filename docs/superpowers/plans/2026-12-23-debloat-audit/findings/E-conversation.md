# E: Conversation
Read in full: 26 of 26 files (plus `Enigma/App/EnigmaAskCard.swift`, which section C owns). Not read: none
Summary: This section is healthy and mostly lean. The biggest single piece of dead weight is support for Ollama's own API, which the app can no longer reach. After that there is a little code used only by tests, one icon button written twice, and token counting repeated between the two local tool loops. The cards, the permission code and the scroll code look repetitive but differ for real reasons. About 138 lines can go from the app (E-1 to E-8), and the tests stay about the same size. Nothing here was built or run: line counts are estimates from reading.

## E-1. Remove support for Ollama's own API
Kind: dead code
Lines: about -32 in the app, -4 in tests
Where: `Enigma/LocalInference/LocalMultimodalClient.swift`:3, 5, 7, 15, 17-21, 41, 81, 89-95, 109-118, 122-124; `Enigma/Chat/MultimodalContent.swift`:51, 81-82, 95-101
Now: `LocalMultimodalClient` has an `API` enum with `openAICompatible` and `ollama`. The Ollama half has its own request body, its own reply parsing and its own line splitting. `MultimodalSerialization.Format` has a matching `ollama` case.
Change: Delete the enum, the `api` property and every Ollama branch, keeping the `openAICompatible` side of each as plain code. Delete `Format.ollama` and its two branches. Drop the guard at line 41, which can then never fail. Drop `api: .openAICompatible` from the four callers in `LlamaServerVisionEngine.swift` (357, 436, 493, 764). Correct the comment on line 3.
Same behaviour because: All four places the app builds this client pass `.openAICompatible`. A case-insensitive search for "ollama" in `Enigma`, `docs/*.md`, `README.md` and `scripts` finds only these two source files. No saved setting or model record picks the API.
Covered by: `ScreenProviderTests`. In `testEveryProviderSerializesTheSameNeutralImageOnlyOnCurrentTurn` only the `.ollama` case goes (lines 10, 30). `testLocalAdaptersRejectRemoteEndpointsAndTextOnlyModels` (162-172) must stay: point it at `/v1/chat/completions` and check for the `image_url` part, keeping its remote-address and text-only checks. Line 146 drops `api:`.
Risk: low, because only unreachable branches go.
Touches: the three source files above and `EnigmaTests/ScreenProviderTests.swift`. Overlaps section F, which owns `LocalMultimodalClient`.
Confidence: proven

## E-2. Share the token counting and result wrapper between the two local tool loops
Kind: duplication
Lines: about -12 in the app, 0 in tests
Where: `Enigma/Chat/AgentToolLoop.swift`:104-122, 214-218; `Enigma/Files/AgentFileTools.swift`:338-349, 442-446
Now: The chat loop and the File Mode loop each encode their tools to sorted JSON, pick 2,048 or 1,024 output tokens, add 64 to the overhead, count messages with the same closure, and wrap a tool result as `{"success", "result"}`.
Change: On `LocalToolAgent` add `budget(_ messages:model:system:tools:)`, which takes the finished system text and the tool definitions; a static `count(_ messages:)`; and `resultMessage(_ result:callID:)`. Call them from both loops. Each caller keeps building its own system text, because only the chat loop adds `ThinkCommand.guidance` to it, and each keeps its own `reserving:` value. Do not merge the loops: that was already rejected.
Same behaviour because: the repeated expressions are the same in both files, and the two inputs that differ stay with the callers.
Covered by: `MessagesToolCallingTests` (1712 and 1741 check the chat loop's budget) and the File Mode agent tests. Check first that a test pins File Mode's trimming; if none does, write one for `LocalFileAgent.prepare`.
Risk: low, though a wrong count would show up only in long chats.
Touches: the two files above. Overlaps section I.
Confidence: likely (File Mode's test cover needs a check)

## E-3. One vertical hairline instead of four
Kind: duplication
Lines: about -15 in the app, 0 in tests
Where: `Enigma/Chat/AssistantActivityView.swift`:257-269; `Enigma/App/EnigmaSidebar.swift`:23-24, 53-56; `Enigma/App/SettingsView.swift`:235-236, 355-358; `Enigma/App/GuidedTour.swift`:740-741, 746-748
Now: Each draws a one-pixel vertical line and reads the contrast and display scale settings just for that.
Change: Move `EnigmaVerticalHairline` beside `EnigmaHairline` in `EnigmaControls.swift`, make it internal, and add `var edge = EnigmaEdge.hairline`. The other three use `EnigmaVerticalHairline(edge: .border)`. Settings keeps `.ignoresSafeArea()` on the outside. Remove the `contrast` and `displayScale` properties those views no longer need.
Same behaviour because: colour, width and hidden-from-VoiceOver are the same expressions, and `contrast` and `displayScale` have no other use in the sidebar, Settings or tour rail views. Leave the line in `WeatherCard.swift`:218: it ignores increased contrast, so it is not the same.
Covered by: none directly. Compare before and after renders of the sidebar, Settings and tour in light, dark and increased contrast.
Risk: low
Touches: the four files above and `EnigmaControls.swift`. Overlaps sections B, C and D.
Confidence: likely (needs a compile and a render comparison)

## E-4. Drop the hand-written init on the reply view
Kind: needless layer
Lines: about -16 in the app, 0 in tests
Where: `Enigma/Chat/EnigmaMessageList.swift`:512-526
Now: `EnigmaReplyView` spells out an init that repeats every property, in the same order and with the same defaults.
Change: Delete it and use the one Swift writes. Keep the `Revision == EmptyView` init at 672, which tests use.
Same behaviour because: the properties already carry those defaults, and `revision` is already marked `@ViewBuilder`. Its private properties all have starting values, as in other views here that rely on Swift's init from other files.
Covered by: `ChatCopyTests` (430) and `EnigmaConversationTests` build this view.
Risk: low. If it is wrong it fails to compile.
Touches: `EnigmaMessageList.swift`. Do it with E-5 or E-9.
Confidence: needs a check (compile it with the CI version of Xcode too)

## E-5. Build the copy button on the shared icon button
Kind: duplication
Lines: about -12 in the app, 0 in tests
Where: `Enigma/Chat/ChatCopy.swift`:327-346; `Enigma/Chat/EnigmaMessageList.swift`:660-661
Now: `ChatCopyButton` repeats `ChatIconButton`'s font, style, hit area, focus, opacity, animation, tooltip, label and test marker. `SaveCodeButton` already uses `ChatIconButton`.
Change: Make the copy button's body `ChatIconButton(symbol:label:isEmphasized:width:height:isActive: copied, action: copy)`, followed by its own `.onChange` and `.onDisappear`. In `ChatIconButton`, pass `copied: isActive` to `ChatCopyButton.opacity` in place of `false`. Do not pass `isEmphasized || copied`: that would add a fade when the check mark appears.
Same behaviour because: size 11.5 and regular weight are the defaults, and the modifiers are the same in the same order. The only other user of `isActive` is `SaveCodeButton`, which is always emphasized, so its opacity stays 1.
Covered by: `ChatCopyTests` (299, 354, 398-430)
Risk: low
Touches: the two files above. Overlaps section I only if the check mark timer is shared as well, which saves little.
Confidence: likely (needs a compile and a render comparison)

## E-6. Remove declarations that only tests use
Kind: dead code
Lines: about -24 in the app, +4 in tests
Where and change:
- `Enigma/Chat/ChatContext.swift`:120-124, `CloudModel.contextBudget`. Its two tests (`ChatContextTests`:115, `CloudModelSelectionTests`:460) call `ModelContextPolicy.cloud(provider:modelID:)`, which is all it does.
- `Enigma/Chat/ChatContext.swift`:331-333, `CloudContext.inputTokenCount`, which only forwards to `ContextEstimate.cloudTokens`. Point line 371 and `Enigma/Chat/AutoRouter.swift`:274 at that. The assertion at `ChatContextTests`:212-213 goes with it: it checks only the forwarding.
- `Enigma/Chat/EnigmaConversationLogic.swift`:46, the `canRegenerate` property on `Reply`. Nothing uses it; the static function of the same name stays.
- `Enigma/Chat/EnigmaConversationLogic.swift`:160-168, the `latestReplySlot` property. The app uses the static function. Four assertions in `EnigmaConversationTests` (57, 66, 76, 95) compare the two, so move the property into a test extension and keep them.
- `Enigma/Chat/ConversationContext.swift`:33-36, `SelectionIntentPolicy.command(for:)`. The app calls `command(normalized:)`. `ComposerIntentTests` (95, 100, 106) pass `WebSearchPolicy.questionText(p)` instead.
- `Enigma/Chat/ConversationContext.swift`:7, the cases `screenshot`, `webpage` and `image`. The app makes only `selectedText` and `file`, and the type is never saved.
Same behaviour because: searches of `Enigma` and `EnigmaTests` found no app caller beyond those listed.
Covered by: the tests named above
Risk: low
Touches: the files above. Overlaps section A (`AutoRouter.swift`) and J.
Confidence: proven

## E-7. Replace the source-blocking closures with the settings object
Kind: needless layer
Lines: about -7 in the app, 0 in tests
Where: `Enigma/Chat/AssistantActivity.swift`:176-193
Now: `SourceBlocking` holds three closures, and an extension fills them from `WebSearchSettings`. Nothing ever fills them any other way.
Change: Give the struct one property, `let settings: WebSearchSettings`, and make `domain(_:)`, `block(_:)` and `unblock(_:)` main-actor methods with the same bodies. `SourceBlocking(settings:)` still works, so callers do not change.
Same behaviour because: the app (`AppShellView.swift`:758) and the tests (`WebSearchTests`:1608, 1621) all use `init(settings:)`.
Covered by: `WebSearchTests.testNeverUseLabel`, `testBlockThenUndoRestores`
Risk: low
Touches: `AssistantActivity.swift`
Confidence: likely (needs a compile)

## E-8. Small repeats worth folding into nearby work
Kind: duplication
Lines: about -20 in the app, 0 in tests
Where and change:
- `Enigma/Chat/ChatContext.swift`:85-110: three `ContextBudget` values differ only in output and overhead tokens. Pick those two in a `switch`, then build the budget once. About -8.
- `Enigma/Chat/ToolPermissions.swift`:121-127: `ToolAlwaysGrant` writes out the init Swift would write. Move the other init (129 on) into an extension and delete this one. About -5. No check changes.
- `Enigma/Chat/WeatherCard.swift`:116-134: the two forecast cases repeat the same stack and padding. Use one helper that takes the figures and the hours. About -5.
- `Enigma/Chat/ToolStepBudget.swift`:4, 60-71: `decide` returns three answers, but both callers ask only whether tools are still offered. Return a `Bool` and update `AgentToolLoop.swift`:142-149 and `Enigma/Cloud/CloudToolCalling.swift`:83. About -2.
Same behaviour because: the values and conditions are unchanged. No test names `ToolStepDecision`.
Covered by: `ChatContextTests`, `CloudModelSelectionTests`, `ToolPermissionTests`, `MessagesToolCallingTests`. For the weather card, compare renders.
Risk: low
Touches: the files above. The last one overlaps section G.
Confidence: likely (needs a compile)

## E-9. Move the scroll follower and the chat note out of the message list file
Kind: split
Lines: 0
Where: `Enigma/Chat/EnigmaMessageList.swift`:768-817 and 819-1059
Now: One 1,059-line file holds the message rows and about 240 lines of AppKit code that follows the end of the chat. It also holds `EnigmaChatNote`, which the list never uses.
Change: Move `ChatEnd`, `ChatEndButton` and `ConversationScrollObserver` together to `Enigma/Chat/ConversationScrollObserver.swift`; they share file-private members. `ChatEndButton` is private and used by the list, so it becomes internal. Move `EnigmaChatNote` to its own file: only `AppShellView.swift` and `EnigmaMainPage.swift` use it. Change no logic. The Xcode project lists files one by one, so add both there.
What it buys: the scroll code was tuned over several fixes (e9ddb76, e2fa357, 9162d22). In its own file, a change to a row cannot touch it by accident, and a change to it stands out in review.
Same behaviour because: the code only moves.
Covered by: `ScreenViewTests` (145-222) for scrolling
Risk: low
Touches: `EnigmaMessageList.swift`, two new files, the Xcode project
Confidence: likely (needs a compile)

## E-10. Stop making raindrops and snowflakes for skies that have none
Kind: speed
Lines: 0
Where: `Enigma/Chat/WeatherSky.swift`:126, 142
Now: Every frame, 24 times a second, the sky makes 150 drops and 130 flakes even when it is clear.
Change: Make `flakes` inside `if sky == .snow`. Make `drops` only for rain, storm or snow. Snow must still make them, because the flakes come after them in the same random sequence. Leave stars, clouds and banks: later shapes depend on them.
Same behaviour because: nothing after the flakes draws from the sequence, so every shape that is drawn gets the same numbers.
Covered by: none. Compare a fixed-time render of each sky before and after.
Risk: low
Touches: `WeatherSky.swift`
Confidence: likely (gain not measured)

## E-11. Decide whether the native tools switch is still needed
Kind: dead code
Lines: about -10 to -15 in the app; tests change but do not shrink
Where: `Enigma/Chat/NativeTools.swift`:7-8 and the `nativeToolsEnabled` parameters in `LocalChatViewModel.swift`, `SendPlanner.swift`, `ComposerSubmission.swift` and `AppShellView.swift`
Now: `NativeTools.isEnabled` is always true, so the app never passes `false`. About 15 tests do, to reach the path for models that cannot call tools.
Change: Remove the switch, and have those tests use a model without tool support instead.
Same behaviour because: the app only ever runs with `true`. The path for models without tools is live and must stay.
Covered by: the same tests, once changed. Each must be shown to reach the same path as before.
Risk: medium, because many tests change for a small gain
Touches: the files above and several test files. Overlaps section A.
Confidence: needs a check (that a model without tool support reaches the same path in each test)

## Looked at and left alone
- `MapCard`, `WeatherCard`, `SelectionCards`, `ToolPermissionCard`, `EnigmaAskCard`: permission and choice cards already share `EnigmaAskCard`. The rest differ in fonts, spacing, labels and drawing.
- `EnigmaPlaceLine` and `EnigmaSmallPlace`: they differ in five sizes and in the test marker.
- `ToolPermissions`, `ToolPermissionCoordinator`, `AssistantToolbox`: they hold rules, asking and running, and do not repeat each other's checks.
- `ToolGrantStore.scratchDefaults`: looks like `EnigmaStorage.defaults`, but that one is not isolated during opt-in live tests, which would then read the owner's real grants.
- `ChatContextPreparer.prepare` and `prepareAsync`: the same rule, but one counts instantly and the other asks a server, so they search differently.
- `ChatCompactor.compact` without `prepareSummary`: only tests use it. Moving it to a test extension takes about 7 lines from the app and adds 7 to the tests.
- `EnigmaMessageRowKey`, `lastParsedLength`, `lastHighlightedLength`: they keep streaming fast, or prove that it is.
- `ChatSessionWriter.waitForPendingWrites`: only tests use it, in over 100 places, and it keeps them reliable.
- Scrolling and streaming logic: tuned by past fixes, with no simpler form found.
- User bubble styling, repeated four times: the padding, outline and frame order vary, so a shared modifier saves only a few lines.
- `MessageContentPart` and `MessageImagePart`: three cloud clients use them, and they carry the image checks.
- For section G: two `CloudToolLoop.run` overloads (`CloudToolCalling.swift`, from 52 and 121) are called only by tests.
