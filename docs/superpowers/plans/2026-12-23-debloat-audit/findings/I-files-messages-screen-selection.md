# I: Files, Messages, Screen and text selection

Read in full: 45 of 45 files. Not read: none.

Summary: This section is healthy. Of its 10,358 lines about 80 can go, and with the shared helpers in I-2 and I-4 (which also touch
other sections) the total is about 109 app lines, while tests grow by about 15. The overlap we feared isn't there: saving a file (F39)
already goes through `WorkspaceService` and `WorkspaceAccess`, so path checks, atomic writes and Undo exist once. The Messages files
each have their own job, and the screen files don't repeat the send paths. What's left is unused members, wrappers only tests call,
and small helpers written several times. `SelectionContextService.swift` gains from a split, which moves lines but removes none.
Counts are read off the files or estimated from the replacement code. Nothing was built or run.

## I-1. Delete members nothing in the app reads
Kind: dead code
Lines: about -24 in the app, -5 in tests
Where: Enigma/Screen/ScreenAttachment.swift:32-34, 41, 57-58, 147, 153-159; Enigma/Screen/ScreenRoutingPolicy.swift:46, 57, 59-61, 72-73;
Enigma/Messages/MessagesSettingsSection.swift:15
Now:
- `ThinkCommand.remainder(in:command:)` has no caller at all.
- `ScreenAttachment.mimeType`, `pixelWidth`, `pixelHeight` and `createdAt` are set and never read.
- `ComposerCommands.captureDraft` and `MessagesSettingsSection.alwaysAllowedHeading` are read only by tests.
- `LocalModel.isLocal`, `CloudModel.isLocal` and `CloudModel.visionProjectorPath` are never read. Neither are `supportsText`, `isLocal`,
  `provider` and `visionProjectorPath` on `LocalModelDescriptor`.
Change: delete them, and the two assignments in `ScreenAttachment.init`. Keep `LocalModelDescriptor.supportsVision`, `ScreenModel`'s own
fields, and `LocalModel.supportsText`, `provider` and `visionProjectorPath`.
Same behaviour because: `git grep` over `Enigma` and `EnigmaTests` finds `remainder(` only at its declaration (the other hit is a number's
`remainder(dividingBy:)`). Every `.mimeType`, `.pixelWidth` and `.pixelHeight` belongs to `PreparedScreenImage`, `MessageImagePart` or an
HTTP response. Every `.createdAt` is on a message, session or change record. Every `.isLocal` is on a `ScreenModel` or a background run.
`visionProjectorPath` is read on `LocalModel` and `ScreenModel` only.
Covered by: the compiler, which rejects any use that was missed. Tests to change: drop the `captureDraft` assertions at
ScreenCaptureTests:16, 727 and ScreenPipelineTests:76, 85, and the heading at ToolPermissionTests:568. Each checks only the deleted code.
Risk: low, nothing reads them
Touches: ScreenAttachment.swift, ScreenRoutingPolicy.swift, MessagesSettingsSection.swift (also D-2), ScreenCaptureTests.swift,
ScreenPipelineTests.swift, ToolPermissionTests.swift
Confidence: likely (build: the compiler settles which type each `.isLocal` and `.provider` is on)

## I-2. One way to make a JSON encoder with fixed formatting
Kind: duplication
Lines: about -21 in the app, 0 in tests
Where: Enigma/Files/AgentFileTools.swift:174, 180, 340, 366; Enigma/Files/WorkspaceAccess.swift:119; Enigma/Messages/MessagesTools.swift:248;
Enigma/Chat/AgentToolLoop.swift:115, 166; Enigma/Chat/ChatContext.swift:321; Enigma/Chat/ChatCompaction.swift:220;
Enigma/Cloud/ClaudeCodeSubscriptionClient.swift:341; Enigma/Cloud/CodexAppServer.swift:470;
Enigma/LocalInference/LlamaServerVisionEngine.swift:804; Enigma/Search/PlacesAndWeatherTools.swift:13; Enigma/Search/WebSearchContext.swift:35
Now: 15 places create a `JSONEncoder` on one line and set `outputFormatting` on the next.
Change: beside `CodexValue` in CodexAppServer.swift, add
`extension JSONEncoder { convenience init(_ formatting: OutputFormatting) { self.init(); outputFormatting = formatting } }`.
Each place becomes `JSONEncoder(.sortedKeys)`, inline where the encoder is used once. Copy each place's options exactly: some sort keys,
some leave slashes alone, some do both.
Same behaviour because: it is the same encoder with the same options, made as often as now. The options matter: they decide the bytes
sent to models, the prompt cache and token counts, so they mustn't be merged into one default.
Covered by: LocalToolStreamingTests, MessagesToolCallingTests, WebSearchTests and FileAgentTests cover much of the output
Risk: low, but copying the wrong options would change what a model reads
Touches: the 12 files above (sections of other auditors too; do it as one change)
Confidence: likely (build)

## I-3. Move text helpers only tests call into the tests
Kind: dead code
Lines: about -26 in the app, +24 in tests
Where: Enigma/Messages/MessagesIntentPolicy.swift:11-22; Enigma/Screen/ScreenAttachment.swift (`isRequested(by:)`);
Enigma/Messages/AppleMessageDate.swift:15-17; Enigma/Files/SaveFileType.swift:144-147
Now: `MessagesIntentPolicy.isRequested(_:)`, `isFollowUp(_:)` and `ThinkCommand.isRequested(by:)` normalize a draft, then ask the real
matcher. The app normalizes once in `ComposerIntent.resolve` and calls the `normalized:` versions. `AppleMessageDate.nanoseconds` builds
test databases. `SaveName.code` returns `codeName(...).name`.
Change: move the five functions, unchanged, into extensions in the test target. Keep the doc comment that says what counts as a request
for thinking, on `isRequested(normalized:)`. Point the comment at SaveFileType:149 to `codeName`.
Same behaviour because: searches for each name find callers only in ComposerIntentTests, MessagesTests, NativeToolsEvalTests and
SaveNameAcceptanceTests. Everything they call is already visible to the tests.
Covered by: those same tests, with no assertion changed
Risk: low
Touches: the four app files, and one or two test support files
Confidence: proven

## I-4. Write the regex "does it match" helper once
Kind: duplication
Lines: about -11 in the app, 0 in tests
Where: Enigma/Messages/MessagesIntentPolicy.swift:51-53; Enigma/Screen/ScreenAttachment.swift:203-205;
Enigma/Search/LocationService.swift:148-150; Enigma/Search/WebSearchPolicy.swift:112-114
Now: four types have the same three-line `matches(_ pattern: NSRegularExpression, _ text: String) -> Bool`.
Change: make one file-level function with that name and signature in WebSearchPolicy.swift and delete the four. Calls inside those types
stay as they are. SearchRouting.swift's `LocationIntent.matches(` becomes `matches(`.
Same behaviour because: the four bodies are identical.
Covered by: ComposerIntentTests and the search routing and location tests
Risk: low
Touches: the four files and Enigma/Search/SearchRouting.swift (Search section)
Confidence: likely (build)

## I-5. Remove three needless layers
Kind: needless layer
Lines: about -13 in the app, 0 in tests
Where: Enigma/Messages/MessagesAccessGate.swift:29-33; Enigma/Files/WorkspaceAccess.swift:128-134;
Enigma/Files/SaveService.swift:231-263, 414-416
Now and change:
- `CoordinatorMessagesGate.init` is what the compiler writes anyway. Delete it (-6).
- `LocalFileCapabilities` is a struct with one shared value and one method. Make it `LocalModel.fileAccess`, returning `.readWrite` when
  `allowsSensitiveTools`, else `.readOnly`. Keep the comment (-2). Callers: AppShellView:1703, LocalChatViewModel:936.
- `SaveService.save` takes the fields of `SaveRequest` one by one, then passes them on to `write`. Take the `SaveRequest` and
  `isTemporary` instead (-5).
Same behaviour because: the generated init has the same labels and order. `.production` is the only `LocalFileCapabilities` ever made, so
the reviewed-model rule (F27) is unchanged. `SaveRequest` already holds every field but `isTemporary`.
Covered by: ToolPermissionTests; `testProductionLocalAccessFollowsTheModelReview`; SaveServiceTests and the Save acceptance tests.
Test calls to reword, with the same assertions: FileAgentTests:94, 96, 99; SaveServiceTests:102; SaveTestFolders:66.
Risk: low
Touches: the three files, AppShellView.swift, LocalChatViewModel.swift, FileAgentTests.swift, SaveServiceTests.swift, SaveTestFolders.swift
Confidence: likely (build)

## I-6. One `streamTools` in the local tool protocol
Kind: needless layer
Lines: about -7 in the app, about -4 in tests
Where: Enigma/Files/AgentFileTools.swift:282-287, 300-319; Enigma/LocalInference/LlamaServerVisionEngine.swift:606-609
Now: `LocalToolInference` requires `streamTools` twice, with and without `temperature`, and defaults bridge the two.
Change: require only the one with `temperature`. Keep the short call as one protocol-extension function that passes 0. Move the default for
a runtime that can't stream onto the full version. Delete the engine's short version.
Same behaviour because: the engine's short version already passes 0, and the loop already passes its own temperature.
Covered by: LocalToolStreamingTests (including its temperature checks), MessagesToolCallingTests and ChatPersistenceTests.
Test fakes to change: each must take `temperature`, or the default would silently replace its scripted stream. They are at
ChatPersistenceTests:596, MessagesToolCallingTests:579, 1358, 1653 and NativeToolRequestTests:2978 and 2984 (these two become one).
Risk: low in the app; a missed fake shows up as failing tests
Touches: AgentFileTools.swift, LlamaServerVisionEngine.swift and the three test files
Confidence: likely (build)

## I-7. Use AppKit's async open panel
Kind: platform covers it
Lines: about -7 in the app, 0 in tests
Where: Enigma/Files/FileModeCoordinator.swift:28-38
Now: `FinderWorkspacePicker.choose` wraps the panel's two completion handlers in a continuation.
Change: `let result = if let window = NSApp.keyWindow { await panel.beginSheetModal(for: window) } else { await panel.begin() }`, then
`return result == .OK ? panel.urls : nil`.
Same behaviour because: these are the async forms of the same two calls. It is still a sheet on the key window, else its own window.
Covered by: none, since tests use fake pickers. Check by hand: attach files, cancel, and Change… for the save folder, with and without a
key window.
Risk: low
Touches: FileModeCoordinator.swift
Confidence: needs a check (build, then the hand check)

## I-8. Put the file-safety comment back on the class it describes
Kind: comments
Lines: 0
Where: Enigma/Files/WorkspaceAccess.swift:136-145
Now: "Scoped descriptors are retained for a task… O_NOFOLLOW…" sits on `WorkspaceFilePermissions`. It describes `WorkspaceAccess`, which
has no comment.
Change: move it down to `final class WorkspaceAccess`.
Same behaviour because: only a comment moves.
Covered by: not needed
Risk: low
Touches: WorkspaceAccess.swift (also I-2, I-5)
Confidence: proven

## I-9. Split the selection file, and move the composer commands out of the screenshot file
Kind: split
Lines: 0 (moves only)
Where: Enigma/App/SelectionContextService.swift (1,098 lines); Enigma/Screen/ScreenAttachment.swift, from `ComposerCommands` to the end
Now: the selection file holds the service (130-505) and about 20 separate types. `ScreenAttachment.swift` also holds `ComposerCommands`
and `ThinkCommand`, which parse every message and have nothing to do with screenshots.
Change: move whole types, not changing a line inside them:
- `SelectionClipboard.swift`, about 190 lines: `SelectionPasteboardSnapshot`, `SelectionClipboardLoan`, `CommandKey`,
  `SelectionCopyTransaction`, `SelectionPasteTransaction`.
- `SelectionPolicies.swift`, about 145 lines: `SelectionModifierTracker`, `SelectionInteractionPolicy`, `SelectionCapturePolicy`.
- `App/ComposerCommands.swift`, about 130 lines: `ComposerCommands` and `ThinkCommand`.
Leave `SelectionInteractionGuard`, which is private to the file, with the service.
What it buys: the code that borrows the clipboard and the per-app rules can each be read alone, and the commands are where people look.
Same behaviour because: the moved types are top-level, and none has a `fileprivate` member or is private to the file.
Covered by: SelectionContextTests, ScreenCaptureTests, ComposerIntentTests. Check the move with `git diff --color-moved`.
Risk: low. The timings and app lists can't be tested here, so nothing inside the types may change.
Touches: both files, three new ones and `project.pbxproj`, which lists every file by hand. Do it after I-1, I-3 and I-4.
Confidence: likely (build)

## Looked at and left alone
- Permission rows in MacPermissionRows and MessagesSettingsSection, and the unused `showScreen`: already D-2. Not counted here.
- Undo, path checks and atomic writes in SaveService: not repeated. It calls `WorkspaceService.save`.
- WorkspaceService's repeated "check it's unchanged, then restore" (576, 586, 623, 647), `absolutePath(location(…))` and excerpt
  trimming: a helper for each costs about as many lines as it saves, in code that guards people's files.
- `WorkspaceService.apply` (about 215 lines): splitting it moves lines, and its order (ask, journal, write, roll back) is easier to check
  in one place.
- `F_GETPATH` decoding, three times in WorkspaceAccess: a helper saves nothing, and each site throws its own error.
- "One waiting question" in FileModeCoordinator, SaveService, MessagesCoordinator (twice) and ToolPermissionCoordinator: sharing it would
  save roughly 15 lines across five consent paths that cancel in slightly different ways. Not worth the risk.
- WorkspaceJournalStore's old one-file records, and `screen.localVisionModelID`: they read data saved by released versions.
- `WorkspaceService.readFile`, `onSearchRead`, `extractionCount` and `loadChanges`: used only by tests, but they need private state.
- `LocalFileAgent.diagnostics`: used by the file-mode evaluation (FileModeRuntimeTests:234, `scripts/evaluate-file-mode.py`).
- `FileModeCoordinator.activate(from:)` ignores its argument. Removing it saves one line and edits dozens of test lines.
- `protectedWrite` and its prompt are cleared as a pair in five places: a helper saves one line. The prompt must still be cleared.
- `MessagesPrivacyPane.contacts` wording: only its URL is used in the app, but the cases share one exhaustive switch and tests cover it.
- Privacy settings URLs, spelled in four files: one table would be about the same length.
- MessagesTools, MessagesDatabase, MessagesContacts and the cards: separate jobs, no repeated queries or matching.
- ScreenComposerCoordinator, ScreenRoutingPolicy and ScreenPromptContext: the overlap with sending is in
  `LocalChatViewModel.submitScreen`, which V1-23 covers.
- Starting other programs (ScreenCaptureService, MacPermission, MessagesSender): each handles output, cancelling and exit differently.
- `SelectionContextService`'s timings, fallbacks and per-app lists: fixed, as the brief says.

## Possible bugs seen
- FileModeCoordinator:355: a cancelled file question cancels whichever question is open, not the one it belongs to, unlike the other
  cards. The cost is at most a wrong "no", never a wrong "yes". Not reproduced.
