# D: Settings, welcome, tour and updates

Read in full: 18 of 18 files. Not read: none. (`Enigma/Screen/MacPermissionRows.swift`, auditor I's, also read in full.)

Summary: This section is already lean: about 90 of 4,834 app lines can go, plus about 45 test lines. The guided tour has almost
nothing left from the longer version: every stop, step, script and pretend-document beat is reached, either in the main route,
through "Show me more", or from Help. The one leftover is the old "Your conversations" target, which lives in the sidebar. The rest
is a few functions only tests call, a permission row written twice, and the same Return button typed out by hand. The update code
has nothing worth removing, and the move into Applications offers only a small shared helper, listed last. Line counts are read off
the files; nothing here was built or run.

## D-1. Remove the welcome's unused functions and properties
Kind: dead code
Lines: about -24 in the app, about -31 in tests
Where: Enigma/App/WelcomeSetup.swift:84-91, 114-120, 176-177, 185; Enigma/App/WelcomeSetupView.swift:15, 18, 22-23, 48, 59
Now:
- `canContinue` (84) was the Continue rule before `modelAction`. Only tests call it. The view uses `modelAction` and `isModelWorkBusy`.
- `characterTransition(from:to:)` (116) is called only by a test. The view moves the character with `.fly` (WelcomeSetupView:79).
- `installFailed(_:)` (177) is `modelFailure != nil` behind a name, with one app caller.
- `WelcomeSetupView.search` and `appearance` are declared and never read. `windowRadius` is an alias used once.
Change: delete the three functions. At WelcomeSetupView:48 pass `chat.modelFailure != nil`. Delete `search` and `appearance`, and drop
the `search:` argument at AppShellView:494. Use `EnigmaWindowChrome.cornerRadius` at line 59. Reword the comment at WelcomeSetup:184-185.
Same behaviour because: a search for each name over `Enigma` and `EnigmaTests` finds only the declarations and the tests below.
In WelcomeSetupView, "search" and "appearance" otherwise match only one sentence of on-screen text (line 361). `searchSettings` is
still used elsewhere in AppShellView (758, 1802), so it stays there. Not observing `search` can only save redraws.
Covered by: `testModelStepHasOneActionThatContinuesExactlyWhenSetupAllowsIt` and the welcome render tests.
Tests to change:
- EnigmaWelcomeTests:170-175 and 205-206 go with the code. The rest of both tests stays.
- EnigmaWelcomeTests:223-235 compares `modelAction` with `canContinue` over every combination. Keep the loop, and compare with
  `skip || (selection != nil && activeID == selected.id && installed == [current])`, so nothing is loosened.
- `testWelcomeNextRequiresVerifiedSelectedInstallationOrExplicitSkip` (LocalModelSelectionTests:1250) tests only `canContinue`. Its
  selection, installed, stale and skip cases are all in that loop. Its `busy` cases test a parameter the app doesn't use.
- Drop `search:` at EnigmaWelcomeTests:607 and LocalModelSelectionTests:1362-1363.
Risk: low, unreachable code
Touches: WelcomeSetup.swift, WelcomeSetupView.swift, AppShellView.swift, EnigmaWelcomeTests.swift, LocalModelSelectionTests.swift
Confidence: proven

## D-2. Give the two identical permission rows one view, and drop `showScreen`
Kind: duplication, dead code
Lines: about -17 in the app, 0 in tests
Where: Enigma/Screen/MacPermissionRows.swift:212, 216-217, 231, 234, 248-258; Enigma/Messages/MessagesSettingsSection.swift:11, 69-85
Now: both files have a private function drawing the same row: title, a subtitle that becomes `nextStep` after Turn on…, info, status and
button. Each also keeps an `asked` set for it. The only difference is that Messages hides the status while Automation's answer is unknown.
`showScreen` is always true: its comment names a use in Selection settings that no longer exists.
Change: in MacPermissionRows.swift add `struct MacPermissionRow: View` with `permission`, `isGranted: Bool?`, `subtitle`, `info` and its own
`@State private var asked`. It shows the status when `isGranted` isn't nil and the button when `isGranted != true`. Both callers use it.
- Messages passes `automation` as it is, but `fullDiskAccess == true` and `contacts == .authorized` as plain Bools, so those two rows
  keep showing "action needed" before the first check, as now.
- Delete both `asked` sets, both functions, `isKnown` and `showScreen`.
- Leave `SettingsPermissionRow` alone: nil means "not checked yet" there and hides the button too, so sharing would flash it.
Same behaviour because: the two bodies match line for line apart from `isKnown`, which `isGranted == nil` replaces. The rows are always
present in their pages, so state held by the row lives as long as state held by the page. `MacPermissionRows(` has one call
(SettingsPages:297) and passes nothing.
Covered by: `testDeniedPermissionsReadAsActionNeeded` covers the wording, and Settings snapshots cover the look. Nothing covers the
subtitle change after Turn on…: write a test for a small static `subtitle(asked:isGranted:)` first.
Risk: low
Touches: MacPermissionRows.swift, MessagesSettingsSection.swift (auditor I's files; overlaps any I finding on these rows)
Confidence: likely (check the Permissions page snapshots)

## D-3. One view for the accent button with ↵ on it
Kind: duplication
Lines: about -18 in the app, 0 in tests
Where: Enigma/App/KeyboardShortcutsHelpView.swift:47-54; Enigma/App/WhatsNew.swift:152-159; Enigma/Files/FileCards.swift:204-211;
Enigma/App/WelcomeSetupView.swift:276-283; Enigma/App/GuidedTour.swift:928-930, 940-943
Now: six places write out the same button: an `HStack(spacing: 10)` of title and `EnigmaKeycap("↵")`, `.enigmaButtonStyle(.primary)` and
`.keyboardShortcut(.defaultAction)`. The keycap and the shortcut have to be kept in step by hand.
Change: add `EnigmaReturnButton` to EnigmaControls.swift with `title`, `var isDefault = true` and `action`. When `isDefault` is false it
drops both the keycap and the shortcut, as the welcome's `primaryButton` does. Use it in the six places. Callers keep their own
`.disabled` and `.enigmaTestMarker`, whose names differ ("Done", "Done reviewing", "Tour next").
Leave LocalModelViews:164 (another style and spacing) and :332 (its title and action both branch) as they are.
Same behaviour because: font, spacing, style and shortcut are the same in all six. `.keyboardShortcut` takes an optional, and the welcome
already passes nil through it.
Covered by: the hosted welcome, tour and sheet tests that press these buttons, and snapshots
Risk: low
Touches: EnigmaControls.swift (C), FileCards.swift (I), KeyboardShortcutsHelpView.swift, WhatsNew.swift, WelcomeSetupView.swift, GuidedTour.swift
Confidence: likely (build, then compare snapshots)

## D-4. Drop hand-written code Swift or a shared view already provides
Kind: needless layer
Lines: about -20 in the app, 0 in tests
Where: Enigma/App/SettingsView.swift:13-16, 515-523; Enigma/App/WelcomeSetupView.swift:379-384; Enigma/App/GuidedTour.swift:852, 857
Now and change:
- `SettingsWindowContent.init(appearance:settings:)` is what the compiler writes anyway. Delete it (-5). The convenience
  `init(appearance:)` is in an extension, so the generated one survives.
- `SettingsPageHeader` copies `title` and `subtitle` out of the destination in its own init. Store `let destination` instead (-6).
- `WelcomeSetupView.note` has the same font, colour and wrapping as `EnigmaNote`. Use `EnigmaNote` and delete it (-7).
- `if !stop.detail.isEmpty` is always true: every case of `Stop.detail` returns text. Unwrap it (-2).
Same behaviour because: `EnigmaNote` adds only a full-width leading frame, and every welcome note already sits in a leading column. Its
extra bottom padding applies only when `enigmaSettingsStyle` is set, which only `SettingsView` does.
`SettingsPageHeader(` has one caller, which passes `destination:`.
Don't extend the `EnigmaNote` part to FileCards:93 or LocalModelViews:207 without checking. LocalModelViews also draws inside Settings,
where that padding would appear. FileCards:324 is 11.5 pt.
Covered by: Settings and welcome snapshots
Risk: low
Touches: SettingsView.swift, WelcomeSetupView.swift (also D-1, D-3), GuidedTour.swift (also D-3)
Confidence: likely (compare welcome snapshots)

## D-5. Remove the tour's old "Your conversations" target
Kind: dead code
Lines: about -4 in the app, 0 in tests
Where: Enigma/App/GuidedTour.swift:1097; Enigma/App/EnigmaSidebar.swift:26, 34, 46, 60, 126, 186
Now: `TourTarget.history` is marked on the sidebar and top bar, and the sidebar scrolls to it when `tourStep == .history`. No stop
points there any more.
Change: remove the case, both `.tourTarget(.history)` lines, `historyAnchor`, its `.id` and the scroll line. Keep `.help` as it is.
Fix the comment at line 60.
Same behaviour because: `tourStep` comes only from `guidedTour.stop?.target` (AppShellView:927). `Stop.target` returns only composer,
files, newChat, model, help or nil. The tour's overlay and perch look up anchors only by `stop.target`, so the history anchor is never read.
A search for `.history` in the main window, welcome and command tests finds no use of the target.
Covered by: the compiler, and the tour placement tests in EnigmaMainWindowTests
Risk: low
Touches: GuidedTour.swift, EnigmaSidebar.swift (B)
Confidence: proven

## D-6. Stop accepting Settings pages by text name
Kind: dead code
Lines: -2 in the app, about -20 in tests
Where: Enigma/App/SettingsView.swift:33-34, 42, 49-55
Now: `SettingsDestination.requested(_:)` also takes a page's raw name, and "discover" for a page that was removed.
Change: keep the typed destination and `SettingsRequest`, and return nil for the rest. Fix the comments at 42 and 49. The first doc line
at 33 describes `SettingsDestination`, not the struct under it, so move it.
Same behaviour because: every app post of `.settingsRequested` and `.settingsDestinationRequested` passes a typed value or nil
(AppShellView 365, 368, 991, 2066, 2072, 2077, 2083; AI_SpotlightApp 16, 148; MenuBarController 160; SettingsPages 21;
SpotlightPanelController 893). Both are in-process notifications. Searches for `onOpenURL`, `CFBundleURLSchemes`, `NSAppleScriptEnabled`
and a string literal passed as `object:` in `Enigma` found nothing.
Covered by: `testDeepLinksSelectTheRequestedDestination`. Remove its "discover" step and keep its "not a destination" step.
`testOldDestinationNamesStillOpenTheirPages` goes with the code.
Risk: low
Touches: SettingsView.swift, EnigmaSettingsTests.swift
Confidence: proven (`git grep CFBundleURL` over the plist and project files also finds nothing)

## D-7. Work out the welcome's model choices once per redraw
Kind: speed
Lines: 0
Where: Enigma/App/WelcomeSetupView.swift:28-35, 316-343
Now: `selected` and `choices` each call `advisor.recommendations(...)`, which runs the model selector again. The `models` view calls it for
`choices`, again for `recommendations`, and again for every row through `selected?.id`. The footer adds more.
Change: in `models`, get `recommendations` first, take `choices` from it, and read `selected` once before the `ForEach`.
Same behaviour because: the inputs can't change during one body evaluation. Keep the empty list until `setup.hasCheckedMac`, but take
`selected` from the full list, as now.
Covered by: `WelcomeSetup.choices` tests and the welcome render tests
Risk: low
Touches: WelcomeSetupView.swift (also D-1, D-4)
Confidence: likely (the repeated calls are proven; how long each takes wasn't measured)

## D-8. One copy of the "reopen after quitting" helper, out of the tour's file
Kind: duplication
Lines: about -3 in the app; a new test adds some
Where: Enigma/App/GuidedTour.swift:569-587; Enigma/App/MoveToApplicationsPrompt.swift:119-139
Now: the same shell script, which waits for this process to exit and then opens an app, is written twice. One copy restarts Enigma for
Screen Recording, and the other opens the copy just moved into Applications. `AppRelaunch` sits in the tour's file, though the
permissions card in AppShellView uses it too and it decides between a restart and a Sparkle install.
Change: move `AppRelaunch` to AppUpdater.swift. Add `static func openAfterQuitting(_ app: URL) throws`, holding the `Process` code.
`reopenAfterQuitting` calls it with `Bundle.main.bundleURL` and terminates only if it didn't throw. `startRelaunchHelper` keeps its own
`do/catch`, log line, alert and `false` result, and only its `Process` lines go.
Must not change: the original is trashed only after the helper has started, and termination comes after that
(MoveToApplicationsPrompt:78-84).
Same behaviour because: the executable, script text and argument order are identical. Only the path passed in differs, and it stays a parameter.
Covered by: `testTheToursRestartLeavesADownloadedUpdateToSparkle` covers the choice, not the script. None covers the script: first expose
its arguments as a static function and test them. Then check a real move by hand with a signed release build, because the prompt never
appears in a debug build.
Risk: medium. A mistake leaves Enigma closed after moving itself. Skip this if nobody will do the hand check; the gain is one copy
of the script, not size.
Touches: GuidedTour.swift, MoveToApplicationsPrompt.swift, AppUpdater.swift, AppUpdaterTests.swift
Confidence: needs a check (the hand check above)

## Looked at and left alone
- **Tour stops, scripts, `Action`, `TourStep.Kind`, `expectations`, `footnote`**: all reached. `code`, `files`, `messages`, `newChat` and
  `modes` are behind "Show me more" and Help. The numbers in `Stop` are saved in people's defaults.
- **`approvalIgnored`, `lastAdvance`, `resumed`, `showsOnlyRail`, `pageWidth`**: each handles a real case explained beside it.
- **WelcomeTypewriter and the tour's typing**: they look alike, but one loops, deletes and moves the character, and the other types once into
  the composer, pauses after `/` and can be skipped. Sharing them would add options, not remove code.
- **`TourPermission` beside `MacPermission`**: three of its four cases forward. Location isn't a `MacPermission`, and Accessibility reads a
  different, published state. Merging saves about 4 lines and could change when a row turns on.
- **`SettingsPermissionRow`, `LocationPermissionRow` and the tour's row**: different unknown states, prompts, sizes and restart wording.
- **Splitting GuidedTour.swift**: long but cohesive, and a split would only move code. D-8 moves the one part that doesn't belong.
- **ApplicationMover, InstallLocation, MoveToApplicationsPrompt**: they don't overlap. One does the file work, one is the pure decision and
  wording, and one shows alerts. The staging, set-aside and put-back steps are each covered by a test.
- **`MoveError`'s unread text**: removing it saves no lines, and could change the error numbers written to the log.
- **`InstallLocation.age` and `ReleaseNote.isNewer`**: both compare versions, but `age` has an "unknown" answer that picks safer wording, and
  counts 0.10 and 0.10.0 as the same.
- **AppUpdater and SparkleUpdaterBackend**: the protocol is what `FakeUpdaterBackend` implements. The Sparkle methods in the hints list are
  delegate callbacks that Sparkle calls.
- **`SingleCopy`**: protects the chat file from two running copies.
- **`TourDocumentWindow.isShowing`**: only a test uses it, but that test checks the window really closes.
- **The sidebar edge line, drawn in three places**: a shared view costs as many lines as it saves.
- **BugReport, BugReportView, EnigmaLog, WhatsNew, SettingsCards, TourDocumentWindow**: nothing beyond the notes above.

## Possible bugs seen
None.
