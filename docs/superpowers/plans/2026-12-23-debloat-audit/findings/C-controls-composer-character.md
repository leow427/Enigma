# Controls, composer and character

Read in full: 16 of 16 files. Not read: none

Summary: This section is healthy. Every control in EnigmaControls.swift has a real caller, every button kind is used, and every character state, transition and costume is reached. What can go is small: one repeated focus pattern, a menu path that no screen can reach, an unused image option with its asset, and a doubled-up initialiser and enum. That is about 120 lines net in the app (22 of them asset files) and about 26 in tests. Another 204 lines are Xcode previews that never ship; whether to keep them is the owner's choice. The character's drawing and motion code has nothing worth cutting. Nothing was built or run, so all line counts are from reading the code and working out the replacement.

## C-1. Write the keyboard-focus pattern once instead of fourteen times
Kind: duplication
Lines: about -41 in the app, 0 in tests
Where: with its own `@FocusState`, plain button: Enigma/App/EnigmaControls.swift:450-453, 1085-1088, 1173-1176; Enigma/App/EnigmaMainPage.swift:405-408; Enigma/App/SettingsView.swift:472-475, 504-507; Enigma/Chat/AssistantActivityView.swift:81-84, 160-163, 335-338; Enigma/Chat/MapCard.swift:282-285. With a button style: EnigmaControls.swift:303-313; Enigma/App/EnigmaAskCard.swift:424-430; Enigma/App/ComposerIntentChips.swift:31-42; Enigma/App/EnigmaComposer.swift:201-210
Now: Ten views each declare `@FocusState private var isFocused` and repeat `.buttonStyle(.plain).focused($isFocused).focusEffectDisabled().enigmaFocusRing(...)`. Four more modifiers exist only to declare a `@FocusState` and hand its value to a button style.
Change: Two modifiers in EnigmaControls.swift.
1. `enigmaPlainButtonStyle(cornerRadius:outset:)` applies `.buttonStyle(.plain)`, `.focused`, `.focusEffectDisabled()` and `.enigmaFocusRing(isFocused && isEnabled, ...)`, in that order, with its own `@FocusState`, palette and `isEnabled`. Use it at the ten plain sites, in the same place in the chain, and delete their `@FocusState`. Saves about 40, costs about 22.
2. `protocol EnigmaFocusableStyle: ButtonStyle { var isFocused: Bool { get set } }` and one generic modifier that copies the style, sets `isFocused`, and applies `.buttonStyle`, `.focused`, `.focusEffectDisabled()`. It replaces EnigmaButtonStyleModifier, EnigmaAnswerStyleModifier, ComposerIntentChipFocus and EnigmaSendButtonFocus. Saves about 44, costs about 21. Pass the style as a value, not a closure, so SwiftUI can still compare it.
Leave EnigmaIconButtonStyleModifier alone: it puts the hit area between the style and the focus binding.
Same behaviour because: The modifiers and their order are the same, and `@FocusState` still binds to the button itself, which the comment at EnigmaControls.swift:300-302 asks for. The six sites in SettingsView, AssistantActivityView and MapCard show the ring on `isFocused` alone today. Adding `isEnabled` could only matter while one is focused and disabled; the only `.disabled` found above them is the main window's during the welcome (AppShellView.swift:488).
Covered by: EnigmaControlsTests.testFocusedButtonDrawsTheAccentRing for the styled button. None for the plain sites: first write a test that focuses one and checks its ring.
Risk: low to medium, because it touches keyboard focus in many views
Touches: EnigmaControls.swift, EnigmaAskCard.swift, ComposerIntentChips.swift, EnigmaComposer.swift, EnigmaMainPage.swift, SettingsView.swift (also D-4), AssistantActivityView.swift, MapCard.swift
Confidence: likely; Tab through the ten plain buttons once after the change

## C-2. Remove the menu's "open without a host" path
Kind: dead code
Lines: about -28 in the app, +1 in tests
Where: Enigma/App/EnigmaControls.swift:1797-1801, 1861-1876, 1938, 1955-1959, and the comments at 1772-1774 and 1887-1889
Now: Every menu normally draws in the window's `.enigmaMenuHost()`. EnigmaMenu also has a second way to open, inside its own view, with separate focus handling, for a window without a host.
Change: Delete `isOpenInPlace`, `returnsFocusWhenListLeaves`, `inPlaceListFocusRequest`, the overlay and the `zIndex`. `isOpen` becomes `presenter?.presentation?.id == id`; `toggle` starts with `guard isEnabled, let presenter else { return }`; the focus `onChange` calls only `presenter?.refocusList(id)`. Add an `assertionFailure` when the presenter is missing, so a new window without a host is noticed. Add `.enigmaMenuHost()` to SaveSnapshotTests.testSaveReplyMenu.
Same behaviour because: `git grep 'EnigmaMenu('` finds 12 callers in the app. The ones in the main window, the compact panel and the welcome are under AppShellView.swift:535; the Settings ones (SettingsPages, ShortcutEditor, CloudSettingsPage, FileRecoveryRow through LocalModelManagerSection) are under SettingsView.swift:280; BugReportView has its own at line 102. No sheet or popover contains a menu without a host.
Covered by: the menu tests in EnigmaSettingsTests, EnigmaMainWindowTests, EnigmaCompactPanelTests, BugReportTests and EnigmaConversationTests, all with hosts. SaveSnapshotTests:56 is the only test found that opens a menu without one.
Risk: low
Touches: EnigmaControls.swift, SaveSnapshotTests.swift
Confidence: likely. The history before the project rename (a249419) doesn't show why the path was added, but no current screen reaches it.

## C-3. Remove the card title's image option and the Messages icon nothing shows
Kind: dead code
Lines: about -28 in the app (6 Swift, 22 in asset files), about -27 in tests
Where: Enigma/App/EnigmaControls.swift:2151-2152, 2155, 2158, 2167-2169; Enigma/Resources/Assets.xcassets/MessagesTool.imageset/
Now: `EnigmaCardTitle` can draw an asset-catalog image. Its one caller, SaveCards.swift:142, passes an SF Symbol. The `MessagesTool` image it was made for is still in the catalog, with tests that check its line style.
Change: Delete `assetImage` and the asset folder. In EnigmaIconTests delete `toolAssets`, `testToolIconsShareOneLineStyle`, the `attributes(named:in:)` helper only it uses, the `assetImage:` pattern, and `MessagesTool` from the two asset lists. In MessagesTests delete the one assertion at line 1528 that the image exists.
Same behaviour because: `git grep 'EnigmaCardTitle('` finds one caller. `git grep MessagesTool -- Enigma` (leaving out longer names) finds only the asset's own Contents.json. Commit f1ba433 removed the last use, when the ask cards replaced the send approval card.
Covered by: EnigmaIconTests.testEveryAssetNameTheAppUsesLoads still checks every name the app uses
Risk: low. Tell the owner, since tests go with it: they test only the unused icon.
Touches: EnigmaControls.swift, the asset catalog, EnigmaIconTests.swift, MessagesTests.swift
Confidence: proven

## C-4. Use one timeline enum for the character instead of two
Kind: needless layer
Lines: about -12 in the app, about 0 in tests
Where: Enigma/App/EnigmaCharacterStage.swift:39-71, 78-84, 338-342, 495-498
Now: `EnigmaCharacterController.Activity` (rest, ambient, thinking, live) and `EnigmaCharacterPacing` (paused, ambient, thinking, live) have the same four cases. The stage turns an activity into three Booleans, and `resolve` turns those back into a pacing.
Change: Delete `Activity`. The controller publishes an `EnigmaCharacterPacing`, with `.paused` where it says `.rest`. `resolve(windowVisible:reduceMotion:activity:)` returns `.paused` when the window is hidden or Reduce Motion is on, and otherwise the activity.
Same behaviour because: The stage is the only app caller of `resolve`. Its four possible inputs map rest to paused, thinking to thinking, live to live and ambient to ambient, so the result is the same in every case.
Covered by: EnigmaCharacterTests.testTimelinePausesWhenHiddenStillOrAtRest and the stage tests at lines 605-684; EnigmaConversationTests:532; EnigmaMainWindowTests:2016-2026. They need the new names and arguments; keep every assertion.
Risk: low
Touches: EnigmaCharacterStage.swift, EnigmaCharacterTests.swift, EnigmaConversationTests.swift, EnigmaMainWindowTests.swift
Confidence: proven

## C-5. Merge the two picker initialisers and drop the unused option detail
Kind: dead code
Lines: about -11 in the app, 0 in tests
Where: Enigma/App/EnigmaControls.swift:1004, 1011, 1014, 1228-1232, 1980-1998
Now: A picker's `options:` initialiser wraps its list in one section and calls a second `sections:` initialiser made for grouped choices. `EnigmaOption` carries a `detail` line for menus.
Change: Keep only the `options:` initialiser and build `[EnigmaMenuSection.choosing(options, selection: selection)]` there. Drop `choosing`'s `title:` parameter and `EnigmaOption.detail`. Keep `EnigmaMenuItem.detail`, which the file and model menus use.
Same behaviour because: `git grep 'sections: \[('` finds only the call inside EnigmaControls.swift. None of the `EnigmaOption(` calls in the app or tests passes `detail:`. An untitled section draws no caption either way.
Covered by: EnigmaControlsTests:244 (`choosing`) and the picker tests in EnigmaSettingsTests
Risk: low
Touches: EnigmaControls.swift (also C-1, C-2, C-3)
Confidence: proven

## C-6. Owner's choice: remove the Xcode previews of the controls and character
Kind: dead code (debug builds only)
Lines: about -204 in the app, 0 in tests
Where: Enigma/App/EnigmaControls.swift:2184-2276; Enigma/App/EnigmaCharacterStage.swift:665-775
Now: Thirteen `#Preview`s and the five views behind them, all inside `#if DEBUG`.
Change: Delete both blocks. `EnigmaCharacterController.key()` then has no app caller that leaves out its target, but one test does, so leave its default.
Same behaviour because: Release builds don't compile them, and nothing else names those views.
Covered by: not needed. EnigmaCharacterTests.testSaveCharacterScreenshots already draws every state and size, as still pictures. The previews also show motion, which the pictures don't.
Risk: low, but it removes a design tool that the redesign briefs asked for (phases 3 and 5)
Touches: EnigmaControls.swift, EnigmaCharacterStage.swift
Confidence: needs a check: ask the owner whether anyone opens these in Xcode. If so, keep them.

## C-7. Move drop and paste routing out of the message field's file
Kind: split
Lines: 0
Where: Enigma/App/SlashCommandComposer.swift:593-690
Now: The last 98 lines of the text field's file hold `ComposerFocus`, `ComposerPasteboard`, `ComposerDrop` and `ComposerDrops`, which AppShellView also uses, plus the unrelated `enigmaTourDemo` environment value.
Change: Move the three drop and paste types and their two environment values to `ComposerDrops.swift`, and `enigmaTourDemo` to GuidedTour.swift. Leave `ComposerFocus`, which looks for the text field. Make `ComposerPasteboard.imageTypes` internal and use it at line 286, which lists the same three types.
Same behaviour because: The code only moves. The type list is the same in the same order.
Covered by: the compiler, and the existing drop and paste tests
Risk: low
Touches: SlashCommandComposer.swift, GuidedTour.swift (also D), one new file, the Xcode project
Confidence: proven; low value, so do it only alongside other work here

## C-8. Move the icon drawing to the test target
Kind: split
Lines: about -125 in the app, about +125 in tests, so 0 overall
Where: Enigma/App/EnigmaAppIcon.swift (134 lines)
Now: The app ships the code that draws its icon files. The running app uses only `menuBarSide`, at MenuBarController.swift:134.
Change: Move the file to EnigmaTests and keep the 18-point constant in MenuBarController.
Same behaviour because: `git grep` for `EnigmaAppIcon` and `EnigmaMenuBarMarkView` finds no other app use. `scripts/generate-app-icons.sh` already runs through EnigmaIconTests.
Covered by: EnigmaIconTests, which compares the committed icons with a fresh render
Risk: low
Touches: EnigmaAppIcon.swift, MenuBarController.swift, EnigmaIconTests.swift, the Xcode project, docs/Testing.md
Confidence: likely; optional, since the repository gets no smaller

## Looked at and left alone
- Permission rows written three times: D-2 covers two of them. `SettingsPermissionRow` checks its state differently, so it is no clean third.
- The press effect (fade, scale, ring, animation) in five button bodies: a shared modifier costs about the 21 lines it saves.
- The place glyph (● or ○) drawn in four places, the "more rows below" check in three, and the ledge card's edge in two: each shared version saves about 3 lines or fewer.
- `EnigmaMenuList` and `EnigmaPickerList`: they behave differently (stop or wrap at the ends, filtering, sizing).
- `EnigmaRow`'s several initialisers: a comment explains the trailing-closure problem they solve.
- ChatCopy and EnigmaMessageList focus code: they also use focus to set opacity, so C-1 doesn't fit.
- Settings' Advanced disclosure, the activity and sources toggles, and the Settings navigation rows: they look different from the shared controls.
- `EnigmaChatNote`'s marks and `EnigmaStatusLine`'s: near copies with a different info glyph.
- The three window-watching views: different jobs, and `ScreenConsentWindowPrivacy` is a privacy guard.
- Test-only character properties (`fallPhase`, `squashAmount`, `lobeMorph`, `outlineRadius` and similar): one-liners that many tests read.
- `fall(to:)` and `fly(to:)`, the two hide checks, and the costume polygons: about 10 lines in all, not worth touching motion code for.
- Character geometry as data: the shapes depend on the pose, so tables would be no shorter.
- `EnigmaAppearance.windowAppearance`: used only by two test lines; saves one line.
- EnigmaControls.swift stays whole: no new evidence for splitting it.

## Possible bugs seen
None.
