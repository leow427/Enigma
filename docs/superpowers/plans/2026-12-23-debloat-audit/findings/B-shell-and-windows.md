# B. Shell and windows
Read in full: 20 of 20 files. Not read: none
Summary: This section is mostly lean. Nearly every guard in the panel controller and shortcut code traces to a macOS quirk or a
fixed bug, and I found little dead code. About 190 of 7,006 app lines can go with no change in behaviour, the largest part by merging
two near-identical shortcut monitors. The section's real maintenance cost is `AppShellView`: about 285 of its 2,100 lines decide and
start sends, and every test that reaches them needs a window, so the local headless run skips them. Moving that code out (B-11) adds
about 30 lines and is the change most worth having. Line counts for unbuilt code are estimates from drafts; nothing was compiled.

## B-1. Use one monitor for shortcuts made of modifiers alone
Kind: duplication
Lines: about -60 in the app, 0 in tests
Where: Enigma/App/GlobalHotKeyMonitor.swift:196-265; Enigma/App/SelectionShortcut.swift:86-153; Enigma/App/ApplicationDelegate.swift:7-11, 135-147, 176-179
Now: `PanelShortcutMonitor` (two modifiers together) and `SelectionShortcutMonitor` (one tapped twice) have the same fields and almost
the same `start` and `stop`: a global and a local `.flagsChanged` monitor, an app-activation observer, and a restart when Accessibility
changes. Because either action can use either kind, the app delegate runs four of them, with eight event monitors.
Change: write one `ModifierShortcutMonitor(action:handler:)` that owns both detectors, `PanelShortcutChord` and `OptionDoubleTap`, and
leave the detectors as they are. Create one for `.summon` and one for `.selection`. For each event:
- Read the binding once; treat it as nil during secure input or while recording.
- For a `.chord` binding run the chord code, otherwise call `chord.synchronize(modifiers:)`.
- For a `.doubleTap` binding run the double-tap code, otherwise call `doubleTap.reset()`.
On activation, reset the double tap, refresh `SelectionAccessibilityAccess`, then restart if trust changed. Keep the
`guard local == nil` in `start`, the fresh chord detector in `stop`, the different input counts (only the double tap counts scrolling),
the three saved-setting keys, and a `reset()` that touches only the double tap, which the summon handler calls.
Same behaviour because: each branch does what its monitor does today when the binding is of the other kind. An action has one binding,
so only one branch can fire, and `ShortcutStore.conflict` stops two actions sharing one. The order in which the two actions see an
event changes, but a detector resets on another modifier's key, so the order can't change the result.
Covered by: the detectors by AppCommandTests (`testShowHideChord…`, five tests) and SelectionContextTests (`testDoubleOption…`,
`testOnlyACompleteSoloTap…`, `testChordsClicksTyping…`). The monitors' wiring: none. Give `receive` the binding, modifiers, key code and
time as plain values, and write a test that each kind fires only for its own binding, first.
Risk: medium. It is the app's main way in, and event monitors can't be tested offline. Try all four combinations by hand in a signed
copy, plus granting Accessibility while Enigma runs.
Touches: the three files above, ShortcutStore.swift and ShortcutEditor.swift (the keys), docs/Selection-Context.md:380-385,
docs/Welcome-and-Settings.md:352
Confidence: likely; needs the hand check

## B-2. Remove parameters and declarations nothing uses
Kind: dead code
Lines: about -26 in the app, 0 in tests
Where and change:
- AppShellView.swift:90, 92, 122: `localEngine` and `cloudProviders`. Use `localChat ?? .shared`. (-2)
- SpotlightPanelController.swift:762-765: `toggle()`. `summon()` replaced it. (-5)
- SpotlightPanelController.swift:225-226: `readUnfinishedWork` and the property that only calls it. Make it one
  `let unfinishedWork: @MainActor () -> UnfinishedWork`, called at ApplicationDelegate.swift:125. (-1)
- SelectionShortcut.swift:6, 8, 10: `symbol`, `Identifiable` and `id` on `SelectionModifier`. (-2)
- GlobalHotKeyMonitor.swift:13-25, 34, 47, 66, 83, 328: the error texts and payloads of `GlobalHotKeyError`, and the monitor's `name`,
  used only in those texts. Keep the two cases, in this order. (-11)
- ShellPresentation.swift:32-35, 39, 46-47: `beginSelectionComposer`'s `showsSidebar`. It is applied, then overwritten with `false` on
  the next line. `applyStartPreferences` is then used once, so inline it in `startNewChat`. (-5)
Same behaviour because:
- `git grep 'localEngine:'` finds only the declaration, and `cloudProviders` is read only when `localEngine` is given.
- I checked every `.toggle()` in `Enigma/`: none is on the panel controller. The three in tests are ScreenCaptureTests.swift:352 and
  EnigmaSettingsTests.swift:1675, 1678.
- `git grep` finds no `SelectionModifier` use of `.symbol` or `.id`.
- The hot-key error goes only to `EnigmaLog.event(_:error:)`, whose text for it is the error's domain and code
  (RequestTrace.swift:94). Settings shows `ShortcutEditor.failureNote` instead.
Covered by: AppShellStateTests, AppCommandTests (`testAShortcutThatFailsToRegisterSaysSo`, `testABackupThatFailsToRegisterSaysSo`). Change
the three `toggle()` test calls to `summon()`, which acts the same for a controller given its own content, and which is the path the
Settings test says it tests. Three `GlobalHotKeyMonitor(…, name: "test")` calls and ten `beginSelectionComposer` calls lose an argument.
Risk: low
Touches: the files above, AppShellStateTests, AppCommandTests, EnigmaCompactPanelTests, EnigmaSettingsTests, ScreenCaptureTests. Overlaps B-1.
Confidence: proven

## B-3. Open Settings through one function
Kind: duplication
Lines: about -15 in the app
Where: Enigma/App/AppShellView.swift:363-368, 989-992, 2064-2086
Now: six places call `shell.prepareForSettings()` and then post `.settingsRequested` with a page; three of them are functions of their own.
Change: `openSettings(_ page: SettingsView.SettingsDestination? = nil)` does both. Remove `openConnectionSettings` and `openScreenPage`.
Keep `openModelSettings`, whose Cloud case sends a `SettingsRequest`. Callers that pass it as a closure write `{ openSettings() }`.
Same behaviour because: the same two calls run in the same order with the same object. Keep posting the `SettingsDestination` itself,
not a `SettingsRequest`, since two tests check its type.
Covered by: EnigmaMainWindowTests `testWithNothingSetUpTheMainPageAsksWhereToThink`, `testTheUploadsOffCardOpensTheScreenSettings`
Risk: low
Touches: AppShellView.swift. Fits with D-6, which edits how Settings reads the object.
Confidence: proven

## B-4. Decide a Messages send in one place
Kind: duplication
Lines: about -4 in the app
Where: Enigma/App/AppShellView.swift:1943-1956, 1968-1988
Now: a message typed in the field and a queued one each work out the native route, check whether the one-time cloud notice was
answered, and choose `submitNative` or `submitMessages`. This privacy check exists twice and must stay the same in both.
Change: add `sendMessages(_:onAccepted:) -> Bool`, which does all three and returns false when the notice must be answered first. On
false, the field calls `requestDisclosure` and the queue reports `queuedMessagesDisclosureMessage`, as now.
Same behaviour because: the notice is asked only when there is no native route, so the two copies' different order can't matter. Every
other argument is the same.
Covered by: EnigmaMainWindowTests `testAQueuedMessagesRequestNeverSkipsTheCloudDisclosure`, `testFlaggedMessagesTypedInTheFieldGoThroughTheGatedToolLoop`;
AppShellStateTests `testCloudMessagesNoticeSkippedOnFlaggedRoutes`
Risk: low. It guards consent, so read the diff closely.
Touches: AppShellView.swift. Do it before B-11.
Confidence: proven

## B-5. Merge small repeats in the window's views
Kind: duplication
Lines: about -11 in the app
Where and change:
- AppShellView.swift:1118-1129: Cloud and Auto set the same three values. Set them once, then Auto's two extra ones. (-4)
- AppShellView.swift:323-325, 1492-1495, 1719-1722: `canAttach` is `composerIsEnabled` outside the tour, and `composerIsEnabled` is
  `canAnswerFailure` outside the welcome. Build each from the last, so a new kind of work is added once. (-2)
- AppShellView.swift:449, 2018, 2029: `allowCloudScreenshots && hasExplainedCloudPermission` is written three times. Make it one property
  on `ScreenSettings`; keep both checks. (0)
- EnigmaCompactPanel.swift:157, 160, 190: `showsStatus` and `isFirst` always have the same value. Keep one. (0)
- ShortcutStore.swift:47-52: move `init?(keyDown:)` to an extension, and Swift writes the four-value `init` itself. (-5)
Same behaviour because: each pair has the same terms, checked one by one. The status values are plain reads, so their order doesn't matter.
Covered by: EnigmaMainWindowTests route status and queue tests, FileModeUITests, ScreenViewTests, AppCommandTests shortcut tests
Risk: low
Touches: the four files above and ScreenSettings.swift (I)
Confidence: proven

## B-6. Work out whether the panel is compact, and show the window in one place
Kind: needless layer | duplication
Lines: about -7 in the app
Where: Enigma/App/SpotlightPanelController.swift:195, 463, 576, 600, 679; and 363-365, 470-473, 640-643, 710-714, 736-738
Now: `isSelectionComposer` is stored beside `selectionNormalFrame`, though the two always change together. Five places repeat
`hiddenAt = nil`, `orderFrontRegardless()`, `makeKey()`.
Change: `var isSelectionComposer: Bool { selectionNormalFrame != nil }`, and drop the check for it at 600. Add a private `bringForward()`
with those three lines. Leave the fades, layout and `.panelPresented` posts where they are.
Same behaviour because: the pair is set at 462-463 and cleared at 575-576 and 678-679, with nothing between. They differed only while
the panel could grow in place to show an answer, a step commit 798b620 removed. The three lines keep their order at each call.
Covered by: EnigmaCompactPanelTests, AppShellStateTests (ChatReturnTests), ScreenCaptureTests `testPanelIsRemovedDuringCaptureAndRestoresItsContentAndFrame`
Risk: low
Touches: SpotlightPanelController.swift
Confidence: proven

## B-7. Drop the Settings window's one-value look type
Kind: needless layer
Lines: about -18 in the app, -8 in tests
Where: Enigma/App/AI_SpotlightApp.swift:24-36, 66, 69-71, 102, 118, 132-136; Enigma/App/ApplicationDelegate.swift:208
Now: `SettingsWindowChrome` carries one appearance name plus a constant color from `EnigmaAppearance`, and `apply` turns the name into an
`NSAppearance`. `EnigmaAppearance.windowAppearance` already does that, but only tests use it. `hostingView(_:)` only calls `NSHostingView(rootView:)`.
Change: `apply(_ appearance: EnigmaAppearance)` calls `window.lockAppearance(appearance.windowAppearance)` and sets
`EnigmaAppearance.windowBackground`. Delete the type and `hostingView`. Keep `SettingsWindow` and its lock.
Same behaviour because: it passes the same values to the same two calls at the same moments.
Covered by: EnigmaSettingsTests `testSettingsWindowFollowsTheAppearanceLive`, and the appearance test above it, which checks names and
colors. `testWindowChromeFollowsTheAppearance` goes with the type; those two make its checks.
Risk: low
Touches: AI_SpotlightApp.swift, ApplicationDelegate.swift, EnigmaSettingsTests.swift
Confidence: proven

## B-8. Write Help's shortcuts the way they are shown
Kind: needless layer
Lines: about -15 in the app, -10 in tests
Where: Enigma/App/EnigmaMainWindowLogic.swift:532-548, 596-603; Enigma/App/KeyboardShortcutsHelpView.swift:153, 156
Now: `compactKeys` joins `⌘ A` into `⌘A` at each draw. Shortcuts from Settings already arrive joined, so only the six "Editing text" rows change.
Change: store those six as shown (`⌘A`, `⇧⌘Z`) and delete `compactKeys`. VoiceOver reads the spaced form today, so give `Shortcut` an
optional `spoken` and set it to the spaced form for those rows.
Same behaviour because: I ran the rule over each literal by hand. `⇧ Return`, `⌘ Return`, `Tab / Return`, `↑ / ↓` and `⌥ twice` keep
their spaces, and `KeyBinding.display` never has one.
Covered by: replace the ten `compactKeys` checks in EnigmaMainWindowTests `testHelpWritesModifierShortcutsTogether` with one on the exact
`editing` rows, spoken forms included
Risk: low
Touches: EnigmaMainWindowLogic.swift, KeyboardShortcutsHelpView.swift (D), EnigmaMainWindowTests.swift
Confidence: proven

## B-9. Put the menu bar's titles in the menu
Kind: needless layer
Lines: about -10 in the app
Where: Enigma/App/AppCommand.swift:3-12; Enigma/App/MenuBarController.swift:103-135, 197
Now: `AppCommand` is a list of eight strings that only `MenuBarController` reads. Its test checks the list, not the menu.
Change: pass the titles to `makeItem`, and delete the enum. "Restart to Update" is used twice, so make it a constant.
Same behaviour because: `git grep -w AppCommand` finds only MenuBarController.swift and one test.
Covered by: rewrite AppCommandTests `testMenuCommandsHaveExpectedOrderAndTitles` to read `makeMenu().items`, which is a stronger check
Risk: low
Touches: AppCommand.swift (only notification names remain), MenuBarController.swift, AppCommandTests.swift, docs/Welcome-and-Settings.md:357
Confidence: proven

## B-10. Give both composers one set of controls
Kind: duplication
Lines: about -24 in the app, -4 in tests
Where: Enigma/App/EnigmaComposer.swift:9-41; Enigma/App/EnigmaCompactPanel.swift:259-292; Enigma/App/AppShellView.swift:1084-1105, 1255-1274
Now: the window's composer and the panel's declare the same 19 values, and `AppShellView` fills them in twice. `submit` and `send` are
the same closure in both.
Change: a `ComposerControls` struct holds the shared values, with one `submit` for the field and the buttons. `AppShellView` builds it in
one function that takes `isEnabled`, the one shared value that differs. Each composer keeps its own extras (queue button, `/`, context
ring; chip, placeholder). Keep `files` a separate `@ObservedObject` in each view.
Same behaviour because: the views, their types and their places in the tree don't change, so neither does identity, focus or animation.
The bindings are the same bindings. Neither view is skipped when unchanged today, since both take closures.
Covered by: ComposerIntentTests (both composers), EnigmaCompactPanelTests, EnigmaMainWindowTests send, stop and queue tests
Risk: medium. It touches the most used control, though the compiler finds most mistakes.
Touches: the three files above and ComposerIntentTests.swift. EnigmaComposer.swift is auditor C's.
Confidence: likely; needs a build and the window tests

## B-11. Move sending out of the window's view
Kind: split
Lines: about +30 in the app; AppShellView.swift shrinks by about 285
Where: Enigma/App/AppShellView.swift:395-402, 1766-1830, 1842-2025, 2040-2059
Now: `AppShellView` lays out the window, watches about 30 events, drives the tour and the character, and also decides and starts every
send: typed, queued, Messages, screenshots, `/compact`, and "try again".
What it buys: EnigmaHeadless.xctestplan skips EnigmaMainWindowTests, EnigmaCompactPanelTests, ScreenViewTests and EnigmaConversationTests,
because sending can only be tested through a window. With its own type, which draft goes where, what clears it and what a refusal leaves
behind can be tested in the fast local run. The view is then left with showing things.
Change: a `@MainActor struct ComposerSender`, built by a computed property as `sendPlanner` is, holding the existing objects (chat,
screen, files, messages, cloud and screen settings, connectivity) and bindings to `shell`, `sentDraft`, `lastAttempt`,
`dismissedInferences` and `screenUploadConsent`. Move the functions as they are; `SendPlanner` still picks the route. The welcome and
tour checks at the top of `submitDraft` stay in the view.
Same behaviour because: every `@State` stays declared in the view, and every object is still observed there. There is no new observable
object, `onChange` or view, so identity, animation and what triggers a redraw stay the same. One trap: after a capture,
`submitDraft` runs again seconds later, so the sender must read the mode, draft and dismissed chips through bindings and objects at that
moment, never from copies made when it was built.
Covered by: EnigmaMainWindowTests (`testSendStartsARequestAndStopEndsIt`, the queue tests, `testSendingOnlyACommandAsksForTheQuestion`),
EnigmaCompactPanelTests (`testASendThatStartsNoRequestStaysInThePanel`), ScreenViewTests. Write one headless test for each
`ComposerSubmission` case after the move, and keep the window tests.
Risk: medium. It moves the app's most important path, so make it a pull request that only moves code.
Touches: AppShellView.swift, a new ComposerSender.swift, a new test file, the Xcode project. Do it after B-3, B-4, B-5 and B-10, and
not while V1-23 (auditor A's view model) is being built.
Confidence: likely; needs the window tests on GitHub
Not worth moving with it: the draft and screenshot already live in `ScreenComposerCoordinator`, and the tour in `GuidedTour`. What is
left of the tour here (1371-1465) is mostly calls on the shell and chat, so another type would only forward them.

## B-12. Give unrelated types their own files
Kind: split
Lines: 0
Where: Enigma/App/SpotlightPanelController.swift:121-183, 964-1003; Enigma/App/EnigmaMainWindowLogic.swift:519-613, 630-673; Enigma/App/AI_SpotlightApp.swift:38-152
Now: when a new chat starts, and the System Settings window rule, sit in the panel controller's file. Help's texts and VoiceOver's
announcements sit in the main window's. The Settings window sits in the app's entry file.
Change: move them as they are to ChatReturnPolicy.swift, SystemSettingsWindowOrder.swift, KeyboardShortcutsHelpView.swift,
SpokenStatus.swift and SettingsWindowController.swift. It buys only finding things faster, so do it while passing or not at all.
Same behaviour because: nothing changes but the file. None of these types is private.
Covered by: the compiler
Risk: low
Touches: the files above and the Xcode project. Do it after B-7 and B-8.
Confidence: proven

## Looked at and left alone
- `isSelectionComposer` and `isQuestionPanel` exist in both the controller and `ShellPresentation`. The window has to change size before
  the page changes layout, and notifications keep that order. Sharing one value would change when each redraws.
- Notifications instead of direct calls: the review rejected an event bus and a container, and all 26 names in AppCommand.swift are both sent and heard.
- Ordering the panel out for captures and pastes, rather than fading it: macOS 26 can bring a faded window back transparent, and an
  active panel keeps the keyboard. Both are explained in the code.
- `moveDeadline`, `cancelFade` and `fadeGeneration`: they cover a sleeping display and a window summoned again during a fade.
- Handling Escape in `keyDown`, `sendEvent` and `performKeyEquivalent`: each catches a different focus (51b0091, B17).
- The Carbon hot keys: there is no newer system API, and `ShortcutHotKeys` handles failures the owner asked to have shown.
- `OptionDoubleTap`'s `.first` result and `flagsChanged`: only tests use them, but they pin where a tap starts and ends.
- `legacySelectionBinding` and its two keys: released versions wrote them, 0.13.3 among them.
- `ShortcutStore.shared` having its own test settings: its comment is out of date, but changing it would alter the opt-in live tests.
- `if shell.isSelectionComposer` before `revealSelectionProblem()`, which checks it again: calling it anyway writes to view state and may redraw.
- The chain of `welcomeShell`, `commandObservedShell` and so on: it is split so Swift can type-check it, and the order of the handlers matters.
- `conversationTranscript` being rebuilt for each redraw: worked out only where needed, and the review's V7 already measured this path.
- `EnigmaRouteStatusLine` and the main page's status line: similar, but they differ in glyph, button and alignment.
- `EnigmaMainColumn`'s and `ReportBugButton`'s hand-written `init`: private state with a starting value needs one.
- `SendPlanner.localRoute` and `ComposerSubmission.nativeRoute` build the same routes: V2-22, for auditor A. So is
  `ComposerSubmission.plan(_: Context)`, which I saw only tests call.

## Possible bugs seen
- The bug report window is a `SettingsWindowController`, so it has Settings' minimum size (820 wide) while opening at 520 × 580. Dragging
  its edge should make it jump to that size, and its height is then saved as the Settings window's (AI_SpotlightApp.swift:99, 107-112;
  ApplicationDelegate.swift:218). Read in the code, not tried.
