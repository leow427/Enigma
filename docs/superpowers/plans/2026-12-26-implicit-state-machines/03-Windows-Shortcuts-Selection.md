# Windows, panel, shortcuts, selected text

29 state machines: 3 with a bug, 13 fragile, 5 to tidy, 8 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F3-04](#f3-04--window-cut-to-fit-a-small-display) Window cut to fit a small display (bug)
- [F3-13](#f3-13--where-replace-text-goes-and-why-it-could-not) Where Replace text goes, and why it could not (bug)
- [F3-16](#f3-16--recording-a-new-shortcut) Recording a new shortcut (bug)
- [F3-01](#f3-01--compact-panel-or-full-window) Compact panel or full window (fragile)
- [F3-03](#f3-03--window-size-for-the-welcome-and-the-tour) Window size for the welcome and the tour (fragile)
- [F3-05](#f3-05--shown-hidden-or-away-too-long) Shown, hidden, or away too long (fragile)
- [F3-06](#f3-06--menu-bar-dot-for-a-waiting-reply) Menu bar dot for a waiting reply (fragile)
- [F3-09](#f3-09--window-stepping-aside-for-a-paste) Window stepping aside for a paste (fragile)
- [F3-12](#f3-12--reading-the-selection) Reading the selection (fragile)
- [F3-15](#f3-15--whether-accessibility-is-allowed) Whether Accessibility is allowed (fragile)
- [F3-17](#f3-17--modifiers-pressed-together-) Modifiers pressed together (⌥⌃) (fragile)
- [F3-19](#f3-19--registering-shortcut-keys-with-macos) Registering shortcut keys with macOS (fragile)
- [F3-23](#f3-23--who-has-the-keyboard-inside-the-window) Who has the keyboard inside the window (fragile)
- [F3-24](#f3-24--the-small-panels-details) The small panel’s details (fragile)
- [F3-25](#f3-25--a-question-about-the-draft-before-it-is-sent) A question about the draft before it is sent (fragile)
- [F3-29](#f3-29--a-sent-message-being-edited) A sent message being edited (fragile)
- [F3-30](#f3-30--where-the-next-message-would-go-as-shown) Where the next message would go, as shown (fragile)
- [F3-02](#f3-02--window-moving-on-its-spring) Window moving on its spring (tidy)
- [F3-07](#f3-07--hiding-enigma-for-a-screenshot) Hiding Enigma for a screenshot (tidy)
- [F3-18](#f3-18--one-modifier-tapped-twice-) One modifier tapped twice (⌥⌥) (tidy)
- [F3-28](#f3-28--one-tour-stop-opened-from-help) One tour stop opened from Help (tidy)
- [F3-31](#f3-31--one-requests-line-in-the-log) One request’s line in the log (tidy)
- [F3-08](#f3-08--window-fading-aside-for-the-tours-document) Window fading aside for the tour’s document (leave as is)
- [F3-10](#f3-10--giving-the-keyboard-back) Giving the keyboard back (leave as is)
- [F3-11](#f3-11--letting-system-settings-come-in-front) Letting System Settings come in front (leave as is)
- [F3-14](#f3-14--borrowing-the-clipboard) Borrowing the clipboard (leave as is)
- [F3-20](#f3-20--launch-and-quit) Launch and quit (leave as is)
- [F3-21](#f3-21--bug-report-window-and-its-kept-words) Bug report window and its kept words (leave as is)
- [F3-22](#f3-22--settings-windows-locked-look) Settings window’s locked look (leave as is)
- [F3-26](#f3-26--a-draft-that-was-sent-but-not-yet-accepted) A draft that was sent but not yet accepted (leave as is)
- [F3-27](#f3-27--signing-in-as-the-answer-to-where-should-i-think) Signing in as the answer to "where should I think?" (leave as is)

### F3-04 · Window cut to fit a small display

**Bug** · SpotlightPanelController · optional-as-state, distributed

A window too big for a display is cut to fit, and should get its size back on a bigger one. cutSize remembers that the size it has now is not the one the person chose.

**Kept in**

- `cutSize` (`SpotlightPanelController.swift:859`): the size it was cut to; nil means the size is the person’s own
- `selectionNormalFrame` (`SpotlightPanelController.swift:196`): holds the window’s size while it is the compact panel

**States**

- The person’s size: cutSize nil
- Cut: cutSize equals the window’s size

**Moves**

- The person’s size → Cut: show() on a small display (`SpotlightPanelController.swift:869`)
- Cut → The person’s size: show() on a big display: chosenSize reads the saved size (`SpotlightPanelController.swift:862`)

**Wrong states that can happen**

- **The window is cut, but cutSize is nil (the panel opened as a window)**
  - How: 1. The window has a saved size bigger than a second, smaller display. 2. Ask about a selection on the small display: presentCompactPanel keeps the big frame (466). 3. Send: openSelectionChatInWindow cuts the window to the small display (580, 582) and never sets cutSize; only line 869 does. 4. Hide, go back to the big display and summon: chosenSize sees no cut (862) and keeps the small size (867). No guard in between: 869 then records nil again, because the size fits.
  - You would see: On the big display the window stays at the small size until Enigma is restarted or the window is resized by hand.
  - Code: `SpotlightPanelController.swift:466`, `SpotlightPanelController.swift:580`, `SpotlightPanelController.swift:582`, `SpotlightPanelController.swift:862`, `SpotlightPanelController.swift:867`, `SpotlightPanelController.swift:869`
- **The window is cut, but cutSize is nil (show() while compact)**
  - How: 1. show() on a small display cuts the window and sets cutSize (869). 2. Open the selection panel (466) and hide it. 3. Summon within five minutes: selectionNormalFrame is set, so openForSummon calls show() (396-397). 4. show() measures the compact panel, which fits, so 869 sets cutSize to nil. 5. The panel then opens as a window at the cut size, as above.
  - You would see: The same: the window stays small on the next big display.
  - Code: `SpotlightPanelController.swift:869`, `SpotlightPanelController.swift:466`, `SpotlightPanelController.swift:397`, `SpotlightPanelController.swift:580`

**Why this rating:** Laptop and external display is a common setup, and the code sets out to handle it. Small in effect: the size is wrong, nothing is lost.

**Check:** 573-586 cuts the window without setting cutSize, so chosenSize (862) keeps the cut size. Small.

**Tests today:** EnigmaTests/AppCommandTests.swift: testTheChosenSizeReturnsAfterASmallDisplay - only show() and hide(), never the compact panel; EnigmaTests/SelectionContextTests.swift: testSelectionPanelOpensInTheWindowAtItsNormalSizeOnItsScreen - the cut itself, not the way back

**Suggestion:** Keep the size the person wants, not the one it was cut to: `var wantedSize: NSSize` changed only by a resize, and fit it to the display each time a frame is set. At the least, set cutSize in openSelectionChatInWindow too and leave it alone in centerOnActiveDisplay while compact.

### F3-13 · Where Replace text goes, and why it could not

**Bug** · SelectionContextService and ChatViewModel · optional-as-state, distributed

The remembered app and text, plus three separate messages about it. A paste that worked clears the target but not the messages an earlier, refused one left.

**Kept in**

- `target` (`SelectionContextService.swift:42`): the app and text; nil means nothing to paste into
- `capturedBounds` (`SelectionContextService.swift:43`): where the text was on screen
- `notice` (`SelectionContextService.swift:38`): why nothing was read, or why an automatic paste was refused
- `replacementProblem` (`SelectionContextService.swift:41`): why a paste asked for on the card failed
- `contextNotice` (`ChatViewModel.swift:83`): a second line about the same refusal

**States**

- No target: target nil
- Ready: target set, notice nil
- Refused, card shown: target set, notice and contextNotice set
- Pasted: target nil, revision .sent

**Moves**

- No target → Ready: remember (`SelectionContextService.swift:182`)
- Ready → Pasted: replace: sent (`SelectionContextService.swift:268`)
- Ready → Refused, card shown: an automatic paste is refused (`SelectionContextService.swift:231`)
- Refused, card shown → Pasted: Replace text on the card (`AppShellView.swift:1556`)
- Pasted → No target: new chat or capture: discardTarget clears notice too (`SelectionContextService.swift:61`)

**Wrong states that can happen**

- **The text was pasted, but the window still says it was not**
  - How: 1. Automatic replace is on. Send /edit, then switch to a third app before the reply ends. 2. The paste is refused: notice = "You had moved to another app, so nothing was pasted into X." (231, 304). The card turns manual and contextNotice says "Automatic replacement was not sent…" (ChatViewModel 2999-3001). 3. Summon Enigma and press Replace text (ASV 1556). It is not automatic, the target is still there, and it is sent (266-268). 4. Nothing clears notice there: only discardTarget (61) and beginWithoutSelection do. contextNotice stays until the next send. 5. Summon Enigma again: both lines show (ASV 134, 186), beside a card marked as replaced.
  - You would see: Two lines say nothing was pasted when it was. The person may paste a second time by hand. The first line stays until a new chat, a new capture, or the selection is removed.
  - Code: `SelectionContextService.swift:231`, `SelectionContextService.swift:304`, `ChatViewModel.swift:2999`, `ChatViewModel.swift:3001`, `AppShellView.swift:1556`, `SelectionContextService.swift:267`, `SelectionContextService.swift:268`, `SelectionContextService.swift:61`, `AppShellView.swift:186`, `AppShellView.swift:134`

**Checked and ruled out**

- A target from another chat: A new chat, a ghost chat, another saved chat and a removed selection all discard it, and replace checks the context’s ID (222).
- A target whose app has quit: hasTarget and replace both ask the running app (60, 226).

**Why this rating:** Traced from the setting to the screen. It needs automatic replace on and one refused paste, which the docs describe as a normal event.

**Check:** Two leftovers: SelectionContextService 266-269 clears target but not notice after a good paste; ChatViewModel 3001 sets contextNotice when the automatic paste fails and a later manual paste (2994-2995) does not clear it. Small: a stale line.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testAFailedAutomaticReplacementReportsItWasNotSent - the notice is set; the test clears it by hand; EnigmaTests/SelectionContextTests.swift: testAutomaticReplacementLeavesTheWindowHiddenUnlessItFails - the window only; EnigmaTests/SelectionContextTests.swift: testACaptureThatAttachedNothingLeavesReplaceTextWorking - the target stays

**Suggestion:** In replace’s `.sent` case set `notice = nil`, and in applySelectionRevision clear contextNotice when sent. Better: put the reason on the revision (`case refused(String)`) so it goes when the revision does, and keep `notice` for captures.

### F3-16 · Recording a new shortcut

**Bug** · ShortcutRecorder and ShortcutStore · flag-cluster, distributed, optional-as-state

While a shortcut is recorded, key presses go to the recorder and every shortcut is off. Keys, keys held together and double taps are told apart by two leftovers: what is held, and the last tap.

**Kept in**

- `recording` (`ShortcutEditor.swift:12`): the action being recorded; nil means not recording
- `message` (`ShortcutEditor.swift:13`): why the last press was refused
- `warning` (`ShortcutEditor.swift:15`): a clash with macOS, shown after saving
- `monitor` (`ShortcutEditor.swift:17`): watching keys
- `window` (`ShortcutEditor.swift:19`): where it is recorded
- `windowObservers` (`ShortcutEditor.swift:20`): stop when that window goes
- `held` (`ShortcutEditor.swift:22`): the modifiers seen since all were last up
- `lastTap` (`ShortcutEditor.swift:23`): the first tap of a double tap
- `isRecording` (`ShortcutStore.swift:202`): turns every shortcut off

**States**

- Not recording: recording nil, monitor nil, isRecording false
- Waiting: recording set, held empty
- Modifiers down: held not empty
- Tapped once: lastTap set
- Refused: message set, still recording

**Moves**

- Not recording → Waiting: start (`ShortcutEditor.swift:34`)
- Waiting → Modifiers down: modifiers change (`ShortcutEditor.swift:78`)
- Modifiers down → Refused: a key that is taken (`ShortcutEditor.swift:96`)
- Modifiers down → Tapped once: one modifier let go (`ShortcutEditor.swift:87`)
- Modifiers down → Not recording: saved, then stop (`ShortcutEditor.swift:99`)
- Waiting → Not recording: Esc, Delete, or the window loses the keyboard (`ShortcutEditor.swift:54`)

**Wrong states that can happen**

- **A refused key press goes on to be saved as a modifier-only shortcut**
  - How: 1. Settings, Shortcuts, record "Open or hide Enigma". 2. Hold ⌃⌘: held becomes ⌃⌘ (78). 3. Press S. ⌃⌘S is the sidebar’s (ShortcutStore 149), so finish() refuses it and returns while still recording (95-97). It clears lastTap but not held. 4. Let go. When the last modifier is up, held still has two (79-82), so finish() runs again with ⌃⌘ alone (83). 5. conflict() finds no clash for it (ShortcutStore 256-270), and it is saved (99). No key press clears held, and only the two global actions reach this (77). ⇧⌘C and ⌥⇧Space do the same.
  - You would see: The message "⌃⌘S is already Show or hide the sidebar. Try another." flashes, and the shortcut silently becomes ⌃⌘. From then on tapping ⌃⌘ in any app opens or hides Enigma, and the old shortcut is gone.
  - Code: `ShortcutEditor.swift:78`, `ShortcutEditor.swift:95`, `ShortcutEditor.swift:97`, `ShortcutEditor.swift:79`, `ShortcutEditor.swift:82`, `ShortcutEditor.swift:83`, `ShortcutEditor.swift:99`, `ShortcutStore.swift:149`, `ShortcutStore.swift:256`, `ShortcutEditor.swift:77`
- **Two quick capital letters are saved as ⇧⇧**
  - How: Typing ⇧A is refused for lacking ⌘, ⌃ or ⌥ (71-72), but held keeps ⇧. Letting go counts as a first tap (87). ⇧B within half a second counts as the second (84-85).
  - You would see: The shortcut becomes a double tap of Shift.
  - Code: `ShortcutEditor.swift:72`, `ShortcutEditor.swift:87`, `ShortcutEditor.swift:84`, `ShortcutEditor.swift:85`

**Checked and ruled out**

- isRecording stays true after recording ends: stop() clears both. It runs when the window loses the keyboard or closes (41-45), when a line opens or closes, and when the page goes (165-166).

**Why this rating:** Both steps are ordinary use: trying a shortcut that is taken. It overwrites a setting with one the person did not choose.

**Check:** Read ShortcutEditor 61-103 and ShortcutStore.conflict 256-270. A refused key press never clears held, so letting go of the modifiers saves them as a global chord. Strongest F3 bug.

**Reproduced:** yes. ⌥⇧Space was refused, and letting go of ⌥⇧ changed the summon shortcut from ⌃⌥ to ⌥⇧.

**Tests today:** EnigmaTests/AppCommandTests.swift: testRecordingStopsWhenItsWindowLosesFocusOrCloses - the way out; EnigmaTests/AppCommandTests.swift: testAShortcutThatIsTakenIsRefused - the clash rule, not the recorder; EnigmaTests/AppCommandTests.swift: testGlobalKeysAreOffWhileAShortcutIsRecorded - isRecording

**Suggestion:** A key press spoils the modifiers until all are up, as PanelShortcutChord’s .cancelled does: enum Press { case none, holding(ModifierFlags), tapped(ModifierFlags, at: TimeInterval), spoiled }. Smallest fix: `var spoiled = false`, set on keyDown, checked and cleared when flags are empty. Clearing held alone is not enough: of three modifiers, letting go of one reports the other two, and held fills again. Nothing tests receive() today.

### F3-01 · Compact panel or full window

**Fragile** · SpotlightPanelController and ShellPresentation · distributed, optional-as-state, flag-cluster

One window is either the small panel or the full window. AppKit code decides from a saved frame that is or is not nil; SwiftUI decides from its own Bool. Notifications keep the two in step.

**Kept in**

- `selectionNormalFrame` (`SpotlightPanelController.swift:196`): non-nil means the window is the compact panel, and holds the frame to go back to
- `isQuestionPanel` (`SpotlightPanelController.swift:199`): the panel is a new question, not a selection
- `selectionComposer` (`SpotlightPanelController.swift:202`): last height the content reported
- `selectionRestingTop` (`SpotlightPanelController.swift:205`): where the panel rests; only meaningful while compact
- `selectionAppliedFrame` (`SpotlightPanelController.swift:207`): last frame set by a report, to spot a move by hand
- `isSelectionComposer` (`ShellPresentation.swift:10`): the view’s own copy of compact or not
- `asksNewQuestion` (`ShellPresentation.swift:13`): the view’s copy of isQuestionPanel; left over after the panel closes
- `isSettlingIntoWindow` (`ShellPresentation.swift:16`): the window is still growing
- `compactOpensOverlaysAbove` (`AppShellView.swift:63`): lists open above the field; follows the panel’s place

**States**

- Window: selectionNormalFrame nil, isSelectionComposer false, isSettlingIntoWindow false
- Selection panel: selectionNormalFrame set, isQuestionPanel false, isSelectionComposer true, asksNewQuestion false
- Question panel: selectionNormalFrame set, isQuestionPanel true, isSelectionComposer true, asksNewQuestion true
- Growing into the window: selectionNormalFrame nil, isSelectionComposer false, isSettlingIntoWindow true

**Moves**

- Window → Selection panel: presentSelectionContext, then .selectionContextRequested in the view (`SpotlightPanelController.swift:456`)
- Window → Question panel: presentQuestionPanel, then .questionPanelRequested in the view (`SpotlightPanelController.swift:407`)
- Selection panel → Growing into the window: openSelectionChatInWindow, then .selectionChatOpenedInWindow (`SpotlightPanelController.swift:576`)
- Question panel → Growing into the window: openSelectionChatInWindow (`SpotlightPanelController.swift:581`)
- Growing into the window → Window: .selectionPanelSettled (`AppShellView.swift:524`)
- Selection panel → Window: restoreNormalPanel, then .selectionPanelRestored (`SpotlightPanelController.swift:683`)
- Selection panel → Window: the view leaves first, then asks for the reset (`AppShellView.swift:777`)

**Wrong states that can happen**

- **compactOpensOverlaysAbove is about a place the panel has left**
  - How: Drag the selection panel low (603 posts its room). Hide it, then choose Open in the menu bar within five minutes. show() centres it (871) and posts only .panelPresented (717), not .selectionPanelPlaced.
  - You would see: Lists open above the field although there is room below, until the panel is dragged or opened again. Cosmetic.
  - Code: `SpotlightPanelController.swift:603`, `SpotlightPanelController.swift:871`, `SpotlightPanelController.swift:717`, `AppShellView.swift:536`

**Checked and ruled out**

- The controller is compact and the view is not, or the other way round: Every change in the controller posts a notification that the view follows, and the two places where the view leaves first (613, 777) post the reset. During the welcome the view ignores the panel (550, 556), but the controller refuses it too (396, 454).

**Why this rating:** It holds because about seven places remember to post the matching notification. A new way in or out of the panel that forgets one leaves the two halves disagreeing.

**Check:** show() posts panelPresented but not selectionPanelPlaced after centring. Cosmetic.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testNewChatLeavesSelectionPanelAndRestoresPreferences - the view’s half; EnigmaTests/EnigmaCompactPanelTests.swift: testSavedChatReplacingTheTemporaryOneResetsThePanel - both halves together; EnigmaTests/EnigmaCompactPanelTests.swift: testASelectionTakesOverFromANewQuestion - question to selection; EnigmaTests/SelectionContextTests.swift: testSelectionPanelHideSettlesTheMoveAndNewChatRestoresNormalSize - the controller’s half

**Suggestion:** enum PanelShape { case window; case compact(Compact) } with struct Compact { kind: .selection or .question; normalFrame; restingTop; appliedFrame }, owned by the controller and published to the view, so the view has no copy of its own. Post .selectionPanelPlaced from centerOnActiveDisplay while compact.

### F3-03 · Window size for the welcome and the tour

**Fragile** · SpotlightPanelController and GuidedTour · distributed, optional-as-state

The welcome, the tour and the permissions stop each give the window a size, and the old size waits in normalSize. The tour object holds two more pieces of the same state, set from here.

**Kept in**

- `normalSize` (`SpotlightPanelController.swift:194`): non-nil means a special size is on, and holds the size to go back to
- `welcomeObservation` (`SpotlightPanelController.swift:193`): drives the changes
- `pageWidth` (`GuidedTour.swift:55`): page width while the window grows and shrinks; nil outside the tour
- `showsOnlyRail` (`GuidedTour.swift:92`): the window is only the card at the screen’s edge

**States**

- Normal: normalSize nil, pageWidth nil, showsOnlyRail false
- Welcome: normalSize set, pageWidth nil
- Tour: normalSize set, pageWidth set, showsOnlyRail false
- Permissions card: normalSize set, showsOnlyRail true
- Shrinking back: normalSize nil, pageWidth still set

**Moves**

- Normal → Welcome: welcome shown (`SpotlightPanelController.swift:804`)
- Welcome → Tour: tour starts; the page width is taken at once (`SpotlightPanelController.swift:332`)
- Tour → Permissions card: permissions stop (`SpotlightPanelController.swift:832`)
- Permissions card → Tour: next stop, once the window has grown back (`SpotlightPanelController.swift:838`)
- Tour → Shrinking back: tour ends (`SpotlightPanelController.swift:797`)
- Shrinking back → Normal: move settled (`SpotlightPanelController.swift:835`)

**Checked and ruled out**

- normalSize holds the compact panel’s size: restoreNormalPanel runs first when normalSize is nil (801).
- The welcome is up but normalSize is still nil: True for one turn, because the pipeline waits for the next turn (336). A panel opened in that turn is put back by 801.
- The tour’s size is saved as the person’s own: windowDidEndLiveResize refuses while normalSize is set (782).

**Why this rating:** Each step of the switch in setWelcomeSizing must set two values on another object, some now and some when the move ends. It works today and is well tested.

**Tests today:** EnigmaTests/AppCommandTests.swift: testLeavingTheTourFromAnyStopRestoresTheWindow - every way out; EnigmaTests/AppCommandTests.swift: testPermissionsStopShrinksTheWindowToItsCardAtTheRightEdge - the card; EnigmaTests/AppCommandTests.swift: testWelcomeTemporarilyEnlargesPanelThroughTourWithoutSavingItsSize - nothing is saved; EnigmaTests/EnigmaMainWindowTests.swift: testLeavingThePermissionsStopGrowsBackWithoutSqueezingThePage - the page width

**Suggestion:** enum WindowSizing { case normal, welcome(back: NSSize), tour(back: NSSize, page: CGFloat), card(back: NSSize, page: CGFloat), shrinking(page: CGFloat) } owned by the controller; the tour reads its width from it.

### F3-05 · Shown, hidden, or away too long

**Fragile** · SpotlightPanelController · optional-as-state, distributed, derived-ladder, timing

Whether coming back opens the old chat or a new one. It depends on hiddenAt, on what AppKit says about the window, and on when the chat was last used. The window also leaves the screen for a capture, a paste and the tour, and those are not recorded in hiddenAt.

**Kept in**

- `hiddenAt` (`SpotlightPanelController.swift:231`): when the person hid it; nil while shown
- `isCapturingScreen` (`SpotlightPanelController.swift:223`): off screen only for a screenshot
- `isVisible` (`SpotlightPanelController.swift:232`): AppKit’s visibility, less a capture
- `isInFront` (`SpotlightPanelController.swift:235`): visible and not left behind System Settings
- `lastRequestActivityAt` (`ChatViewModel.swift:140`): a request ending counts as use

**States**

- Shown: hiddenAt nil, panel visible
- Hidden by the person: hiddenAt set, panel not visible
- Away: hiddenAt more than five minutes ago, the chat unused since, nothing unsent or running
- Stepped aside: hiddenAt nil, panel not visible: a capture, a paste or the tour

**Moves**

- Shown → Hidden by the person: hide() (`SpotlightPanelController.swift:757`)
- Shown → Hidden by the person: ⌘H (`SpotlightPanelController.swift:746`)
- Hidden by the person → Shown: bringForward (`SpotlightPanelController.swift:651`)
- Away → Shown: show() asks for a new chat first (`SpotlightPanelController.swift:711`)
- Shown → Stepped aside: a paste begins (`SpotlightPanelController.swift:354`)
- Stepped aside → Hidden by the person: the paste was sent (`SpotlightPanelController.swift:366`)

**Not settled by reading**

- The panel is visible while hiddenAt is still set. bringForward is the only code that shows it, and it clears hiddenAt. But ⌘H calls hide() from didHideNotification (746), and Settings later calls NSApp.unhide (AI_SpotlightApp 128). Whether macOS brings back a window that was ordered out while the app was hidden is not settled by the code. To settle: in a signed copy press ⌘H, choose Settings… in the menu bar, and see if the chat window comes back too. Effect if so: The summon shortcut would hide the window, and the next one could open a new chat because the old hiddenAt is kept (757).

**Checked and ruled out**

- A second hide restarts the five minutes: hide() keeps the first time (757).
- A capture or a paste counts as time away: Neither sets hiddenAt, and returnsToANewChat needs it (695).

**Why this rating:** Right today because bringForward is the only way back. Anything else that orders the window in would leave hiddenAt behind.

**Check:** Hand check: Settings after Cmd-H.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testComingBackAfterFiveMinutesStartsANewChatBeforeTheWindowShows - the rule; EnigmaTests/AppShellStateTests.swift: testHidingAgainKeepsTheFirstHiddenTime - the double hide; EnigmaTests/AppShellStateTests.swift: testAFailedReplacementBringingTheWindowBackEndsTheTimeAway - the paste; EnigmaTests/AppCommandTests.swift: testHidingTheAppCountsAsHidingThePanel - ⌘H, by a posted notification

**Suggestion:** enum Presence { case shown, hidden(since: Date), aside(Reason) } with Reason = capture, paste, tour, set only by hide, bringForward and the three step-asides.

### F3-06 · Menu bar dot for a waiting reply

**Fragile** · WaitingReply, SpotlightPanelController and ChatViewModel · distributed

The dot says a reply is ready in the hidden window. It clears whenever the window is shown, whatever the window then shows. The five-minute rule may already have swapped the chat for a new one.

**Kept in**

- `isWaiting` (`MenuBarController.swift:9`): the dot is on
- `observations` (`MenuBarController.swift:10`): what turns it on and off
- `hiddenAt` (`SpotlightPanelController.swift:231`): the other half: decides which chat opens

**States**

- Nothing waits: isWaiting false
- A reply waits: isWaiting true, window hidden

**Moves**

- Nothing waits → A reply waits: a request ends, or a card asks, while the window is hidden (`MenuBarController.swift:15`)
- A reply waits → Nothing waits: .panelPresented (`MenuBarController.swift:18`)

**Wrong states that can happen**

- **The dot said "reply ready", and opening Enigma shows an empty chat**
  - How: 1. Ask something and hide the window: hiddenAt is set (757). 2. The reply ends while hidden: waitingMoments fires (497) and the dot goes on (MenuBarController 15). 3. Come back more than five minutes after it ended: startsNewChat is true, because the last use is the end of the reply (181) and nothing is unsent or running (180). 4. show() asks for a new chat (711), or the summon shortcut opens an empty question panel (400). The view starts it (ASV 569, 1042). 5. .panelPresented clears the dot (717 or 475, then MenuBarController 18). I looked for a guard on isWaiting in show(), openForSummon and ChatReturnPolicy: there is none.
  - You would see: The icon promises a reply and the person gets a blank page. A saved chat is still in Recents. In a ghost or private selection chat the reply is gone for good, because starting a new chat discards it (ChatViewModel 379-380).
  - Code: `SpotlightPanelController.swift:757`, `ChatViewModel.swift:497`, `MenuBarController.swift:15`, `SpotlightPanelController.swift:181`, `SpotlightPanelController.swift:711`, `SpotlightPanelController.swift:400`, `AppShellView.swift:569`, `AppShellView.swift:1042`, `SpotlightPanelController.swift:717`, `MenuBarController.swift:18`, `ChatViewModel.swift:380`

**Checked and ruled out**

- The dot is on while the window is shown: isShown is asked at the moment (15), and every way back posts .panelPresented (371, 475, 717, 741).

**Why this rating:** changed from bug when checked.

**Check:** Traced openForSummon 391-401, show 699-718, dot in MenuBarController 12-20. The five-minute rule and the dot are each documented (docs/Chat.md 384, 411-428) but they conflict: the dot says a reply waits and coming back opens an empty chat. A temporary chat's reply is gone. Owner has to choose, so counted as a decision, not a bug.

**Tests today:** EnigmaTests/AppUpdaterTests.swift: testStatusIconCarriesADotWhileAReplyWaits - the dot alone; EnigmaTests/AppShellStateTests.swift: testAReplyThatFinishedWhileHiddenCountsAsUse - the rule alone, four minutes after

**Suggestion:** Treat a waiting reply as something to come back to: give ChatReturnState a `hasWaitingReply` and return false from startsNewChat while it is set.

### F3-09 · Window stepping aside for a paste

**Fragile** · SpotlightPanelController and SelectionContextService · distributed

Replace text hides the window, pastes into the other app, then either keeps the window hidden or brings it back. The start and the end each ask again whether the tour is running.

**Kept in**

- `isWorking` (`SelectionContextService.swift:37`): a paste or a capture is running
- `hiddenAt` (`SpotlightPanelController.swift:231`): set again once the paste was sent

**States**

- No paste: isWorking false
- Aside for a real paste: isWorking true, panel ordered out, hiddenAt nil
- Aside for the tour’s paste: the window fades; the tour’s document takes the text

**Moves**

- No paste → Aside for a real paste: .selectionReplacementBegan (`SpotlightPanelController.swift:354`)
- No paste → Aside for the tour’s paste: .selectionReplacementBegan at the selection stop (`SpotlightPanelController.swift:351`)
- Aside for a real paste → No paste: sent: hidden like Escape (`SpotlightPanelController.swift:366`)
- Aside for a real paste → No paste: not sent: back in front (`SpotlightPanelController.swift:369`)
- Aside for the tour’s paste → No paste: .selectionReplacementEnded (`SpotlightPanelController.swift:360`)

**Checked and ruled out**

- The start took the tour’s path and the end took the other one: If the tour ends during its paste, it brings the window back itself (tourComeBack, 614). The end then finds the window visible and leaves it (366).
- A window summoned during the paste is hidden again: hide() runs only when the window is not visible (366).

**Why this rating:** The end works out what the start did from the tour’s current stop and the window’s visibility, not from anything the start recorded.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testAutomaticReplacementLeavesTheWindowHiddenUnlessItFails - sent, failed, summoned in between; EnigmaTests/SelectionContextTests.swift: testReplacementReleasesPanelAndRestoresTheSameChatWindow - a manual one

**Suggestion:** Record it at the start: `.aside(.paste(isTour: Bool))` in F3-05, and let the end switch on that.

### F3-12 · Reading the selection

**Fragile** · SpotlightPanelController and SelectionContextService · task-handle, flag-cluster, distributed

From the shortcut to the panel: read the text, maybe copy it, and stop if the person does anything else. The controller has a task, the service has a flag it shares with pasting, and a guard object watches the input.

**Kept in**

- `selectionInvocation` (`SpotlightPanelController.swift:374`): a capture is running, for the controller
- `isWorking` (`SelectionContextService.swift:37`): a capture or a paste is running
- `emptyPanelNotice` (`SelectionContextService.swift:45`): what to say if nothing is attached
- `interrupted` (`SelectionContextService.swift:687`): the person did something else
- `copied` (`SelectionContextService.swift:689`): the person copied something themselves
- `global` (`SelectionContextService.swift:690`): watching other apps’ input
- `local` (`SelectionContextService.swift:691`): watching Enigma’s input
- `modifiers` (`SelectionContextService.swift:693`): the keys held before
- `previous` (`SelectionPolicies.swift:6`): the keys held at the last event

**States**

- Idle: selectionInvocation nil, isWorking false
- Reading: isWorking true, interrupted false
- Interrupted: isWorking true, interrupted true; finishing only to put the clipboard back
- Presenting: capture returned, selectionInvocation still set

**Moves**

- Idle → Reading: summonSelectionContext (`SpotlightPanelController.swift:425`)
- Reading → Interrupted: a key, click, scroll or new modifier (`SelectionContextService.swift:715`)
- Reading → Presenting: text attached (`SelectionContextService.swift:156`)
- Interrupted → Idle: capture returns .cancelled (`SelectionContextService.swift:105`)
- Presenting → Idle: the panel is shown (`SpotlightPanelController.swift:429`)

**Wrong states that can happen**

- **Text was captured, but no panel can take it**
  - How: During the welcome, or any tour stop but the selection one, press the selection shortcut in another app with text selected. Only the selection stop is caught at the start (417). The capture runs and replaces the remembered target (143, 154). presentSelectionContext then returns without a word, because the window has a special size (454).
  - You would see: The shortcut does nothing. Some apps have been sent a ⌘C for it.
  - Code: `SpotlightPanelController.swift:417`, `SelectionContextService.swift:143`, `SelectionContextService.swift:154`, `SpotlightPanelController.swift:454`

**Checked and ruled out**

- A capture and a paste at the same time: Both check isWorking first (80, 222).
- A finished capture replaces a window the person opened meanwhile: Opening it takes a key or a click, which sets interrupted, and the capture then returns .cancelled (135).

**Why this rating:** Three objects each hold part of "a capture is running". The refusal comes after the work and not before it.

**Check:** 418 has no normalSize check; 454 refuses after the capture has already run (and may have sent Cmd-C). Only during the welcome or another tour stop.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testReleasingModifiersDoesNotInterruptACaptureButPressingDoes - the guard’s rule; EnigmaTests/SelectionContextTests.swift: testSelectionShortcutKeepsAChatInUseUnlessItCapturedSomething - what follows; EnigmaTests/SelectionContextTests.swift: testCopyStopsWhenTheUserMovesOnButStillRestoresTheClipboard - interrupted

**Suggestion:** enum SelectionWork { case idle, capturing(Task<Void, Never>), replacing } in the service. Check `normalSize == nil` at the top of summonSelectionContext, beside the capture check.

### F3-15 · Whether Accessibility is allowed

**Fragile** · SelectionAccessibilityAccess and ModifierShortcutMonitor · distributed

macOS sends no notice when this permission changes. Two objects each keep a copy and refresh it at chosen moments; the capture asks macOS directly.

**Kept in**

- `isGranted` (`SelectionContextService.swift:728`): the copy the cards read
- `accessibilityGranted` (`ModifierShortcutMonitor.swift:39`): the copy that says whether the monitors need adding again

**States**

- Not allowed: both false
- Allowed: both true
- Just changed: macOS says one thing, a copy says another

**Moves**

- Not allowed → Allowed: another app comes to the front (`ModifierShortcutMonitor.swift:97`)
- Not allowed → Allowed: the window is shown (`AppShellView.swift:586`)
- Allowed → Not allowed: the next refresh after it is turned off (`SelectionContextService.swift:748`)

**Not settled by reading**

- Allowed, but the shortcuts’ monitors were added before that. applicationActivated adds them again only when an app comes to the front (94-99). Enigma’s panel does not activate the app, so clicking it is not enough. Until the person leaves System Settings the old monitors stay. A test comment says monitors must be added again, but only a signed copy can show whether macOS delivers events to the old ones. Effect if so: Right after allowing it, the shortcut may do nothing while System Settings is still in front.

**Checked and ruled out**

- A card says it is missing when it is not: Refreshed on every switch of app, when the window is shown and when Enigma becomes active (ASV 586, 596).

**Why this rating:** Correct only if every place that shows it also refreshes it.

**Check:** 94-101 is the only re-add. Hand check on a signed copy.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testAccessibilityStateRefreshReflectsGrantAndRevocationWithoutPrompting - the copy; EnigmaTests/ModifierShortcutMonitorTests.swift: testAChangedPermissionStartsOver - the monitors

**Suggestion:** Let the monitor follow SelectionAccessibilityAccess.$isGranted instead of keeping its own copy. Then any refresh, such as the permission card’s, also restarts the monitors.

### F3-17 · Modifiers pressed together (⌥⌃)

**Fragile** · PanelShortcutChord and ModifierShortcutMonitor · leaky-enum, generation-token

Tells a clean press of two or more modifiers from any other use of them. The phase is an enum, but which modifiers it waits for is set late, and a count of all input is compared at the end.

**Kept in**

- `phase` (`GlobalHotKeyMonitor.swift:138`): idle, partial, armed or cancelled
- `startCounter` (`GlobalHotKeyMonitor.swift:139`): the input count at the first modifier
- `chord` (`GlobalHotKeyMonitor.swift:141`): the modifiers it waits for; ⌥⌃ until the first event
- `summonChord` (`ModifierShortcutMonitor.swift:35`): one for opening Enigma
- `selectionChord` (`ModifierShortcutMonitor.swift:36`): one for the selection
- `global` (`ModifierShortcutMonitor.swift:41`): running or not
- `local` (`ModifierShortcutMonitor.swift:42`): running or not; start() checks only this

**States**

- Idle: phase .idle
- Partly down: phase .partial
- Armed: phase .armed
- Spoiled: phase .cancelled until all are up
- Not set up: chord still ⌥⌃ though Settings has another

**Moves**

- Idle → Partly down: the first modifier (`GlobalHotKeyMonitor.swift:169`)
- Partly down → Armed: all of them are down (`GlobalHotKeyMonitor.swift:169`)
- Armed → Spoiled: one is let go: fires if nothing else was pressed (`GlobalHotKeyMonitor.swift:173`)
- Partly down → Spoiled: another modifier (`GlobalHotKeyMonitor.swift:163`)
- Spoiled → Idle: all up (`GlobalHotKeyMonitor.swift:159`)
- Not set up → Spoiled: the first event after start sets the chord, with a key already down (`ModifierShortcutMonitor.swift:128`)

**Wrong states that can happen**

- **The monitor runs, but the chord is not the one in Settings**
  - How: 1. Settings has ⇧⌘, say, for opening Enigma. 2. At launch, or after Accessibility is turned on, start() makes chords with ⌥⌃ (MM 58-63, 147; GH 141). 3. The first modifier event is ⌘ of ⇧⌘. completes() sees another chord, sets it, and synchronizes with ⌘ already down (126-128), so the phase is .cancelled (GH 152). 4. ⇧ comes and both go up: nothing fires. If any other modifier was used first, that event set the chord and this does not happen.
  - You would see: The first press of a shortcut the person chose can be ignored after a launch. The second works.
  - Code: `GlobalHotKeyMonitor.swift:141`, `ModifierShortcutMonitor.swift:62`, `ModifierShortcutMonitor.swift:126`, `ModifierShortcutMonitor.swift:128`, `GlobalHotKeyMonitor.swift:152`

**Why this rating:** changed from bug when checked.

**Check:** Known and pinned by a test. Minor.

**Tests today:** EnigmaTests/ModifierShortcutMonitorTests.swift: testAChordOtherThanTheDefaultMissesItsFirstPressAfterStarting - pins the missed press; EnigmaTests/ModifierShortcutMonitorTests.swift: testAChordChangedInTheMiddleOfAPressWaitsUntilEverythingIsReleased - a change midway; EnigmaTests/ModifierShortcutMonitorTests.swift: testKeysAndClicksCancelBothKindsButScrollingOnlyTheDoubleTap - the count

**Suggestion:** Give makeChord the binding from the store in start(), so the chord is right from the first event. Make `chord` a constant and build a new PanelShortcutChord when it changes. The test then has to expect the first press to fire.

### F3-19 · Registering shortcut keys with macOS

**Fragile** · ShortcutHotKeys, GlobalHotKeyMonitor and ShortcutStore · distributed, flag-cluster, persisted

A shortcut with a key has to be registered with macOS, which can refuse. The saved choice, the last one that worked, the note in Settings and the live registration are four separate things.

**Kept in**

- `monitors` (`GlobalHotKeyMonitor.swift:192`): what is registered now
- `observation` (`GlobalHotKeyMonitor.swift:193`): registers again on every change
- `registered` (`GlobalHotKeyMonitor.swift:196`): the last one that worked, for each action
- `eventHandler` (`GlobalHotKeyMonitor.swift:27`): one registration’s handler
- `hotKey` (`GlobalHotKeyMonitor.swift:28`): one registration; nil means not registered
- `overrides` (`ShortcutStore.swift:192`): the saved choice; missing means the default, nil means none
- `selectionSameAsSummon` (`ShortcutStore.swift:194`): the selection has no shortcut of its own
- `failedActions` (`ShortcutStore.swift:204`): which actions show "Couldn’t set this shortcut"

**States**

- Works: registered has the binding, no note
- New one refused, old one back: registered has the old binding, note on
- Nothing registered: registered nil, note on
- Paused for recording: isRecording true, monitors empty
- None: binding nil

**Moves**

- Works → New one refused, old one back: macOS refuses; the old one is saved again (`GlobalHotKeyMonitor.swift:235`)
- Works → Paused for recording: isRecording (`GlobalHotKeyMonitor.swift:218`)
- Paused for recording → Works: recording ends (`GlobalHotKeyMonitor.swift:230`)
- Works → Nothing registered: refused with no old one, as at launch (`GlobalHotKeyMonitor.swift:237`)
- New one refused, old one back → Works: a new choice clears the note (`ShortcutStore.swift:230`)

**Wrong states that can happen**

- **The shortcut works, but Settings says it could not be set**
  - How: 1. At launch another app holds the key: the note goes on (232), and with no earlier one registered is nil (237). 2. That app quits. 3. Record any shortcut, or cancel recording: everything registers again (204-206) and this one now works (229-230). 4. Nothing on that path removes the note. The backup’s own is removed (221). It cannot simply be removed here, because after a refusal the old one registers again too and the note must stay.
  - You would see: A wrong note under a shortcut that works, until it is set again or Enigma restarts. Rare.
  - Code: `GlobalHotKeyMonitor.swift:232`, `GlobalHotKeyMonitor.swift:237`, `GlobalHotKeyMonitor.swift:229`, `GlobalHotKeyMonitor.swift:230`, `GlobalHotKeyMonitor.swift:221`, `ShortcutStore.swift:204`

**Checked and ruled out**

- The saved shortcut is one that never worked: A refused choice is replaced by the last one that worked (234-235). One refused at launch stays saved, with the note.

**Why this rating:** One note means two things: "this does not work" and "your last choice did not work, the old one does". The rare wrong case above follows from that.

**Check:** Success branch 229-230 never removes the note. Rare.

**Tests today:** EnigmaTests/AppCommandTests.swift: testAShortcutThatFailsToRegisterSaysSo - refused, old one back; EnigmaTests/AppCommandTests.swift: testAFailedChangeFromTheDefaultKeepsTheDefault - the same from the default; EnigmaTests/AppCommandTests.swift: testABackupThatFailsToRegisterSaysSo - the backup, which does recover

**Suggestion:** enum Registration { case none, active(KeyBinding), refused(KeyBinding), keptAfterRefusing(active: KeyBinding, refused: KeyBinding) } for each action, set only by register(). The note is worked out from it.

### F3-23 · Who has the keyboard inside the window

**Fragile** · ShellPresentation and the message field · view-state, distributed

AppKit decides which field takes the keys. The view keeps its own wish, and the message field makes one follow the other, a turn later.

**Kept in**

- `isComposerFocused` (`ShellPresentation.swift:24`): the message field should have the keyboard

**States**

- In the message field: isComposerFocused true, the field is first responder
- Elsewhere: isComposerFocused false
- Wanted: isComposerFocused true, the field is disabled or not there yet

**Moves**

- Elsewhere → In the message field: the window is shown (`AppShellView.swift:587`)
- In the message field → Elsewhere: Settings opens (`ShellPresentation.swift:100`)
- Wanted → In the message field: a request ends (`ShellPresentation.swift:111`)
- In the message field → Elsewhere: the welcome is shown (`ShellPresentation.swift:115`)

**Checked and ruled out**

- The field takes the keyboard from another field: requestBusyChanged leaves it alone when another text field has it (110).
- The wish is true, but nothing takes the keys: The field reports back when it gains or loses the keyboard, and takes it once it can (SlashCommandComposer 526, 550).

**Why this rating:** More than ten places set the wish by hand. Each new card or sheet has to remember to give the keyboard back.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testComposerFocusReturnsWhenARequestEnds - the rule; EnigmaTests/AppShellStateTests.swift: testAReplyEndingLeavesFocusInAnotherField - another field; EnigmaTests/EnigmaMainWindowTests.swift: testEditorTakesFocusWhenThePanelIsPresented - for real

**Suggestion:** Keep the Bool, but move the rule into one place: have cards and sheets that take the keyboard report it, and work out the field’s focus from "nothing else wants it".

### F3-24 · The small panel’s details

**Fragile** · ShellPresentation and AppShellView · view-state, derived-ladder

The panel’s cards sit behind a button. They open on a problem and close when there is nothing to show. Whether there is anything is a list of 15 conditions that must match the cards drawn elsewhere.

**Kept in**

- `isSelectionDetailsPresented` (`ShellPresentation.swift:17`): the details are open
- `detailsHoldSomething` (`AppShellView.swift:1245`): the list of reasons; a copy of what composerAccessories draws

**States**

- Closed, nothing to see: false, detailsHoldSomething false
- Closed, button marked: false, detailsHoldSomething true
- Open: true, detailsHoldSomething true

**Moves**

- Closed, button marked → Open: the button (`AppShellView.swift:1207`)
- Closed, nothing to see → Open: something goes wrong: revealSelectionProblem (`ShellPresentation.swift:88`)
- Open → Closed, nothing to see: the last card goes (`AppShellView.swift:685`)
- Open → Closed, button marked: Escape (`AppShellView.swift:1225`)

**Wrong states that can happen**

- **Open and empty**
  - How: 1. Accessibility is off, and the panel is a new question, not a selection. 2. Return with no model ready opens the details on the status line (ComposerSender 259-262). 3. The model arrives, so the status line goes. 4. The list still counts missing Accessibility (1247), in any panel. The card for it is drawn only in a selection chat (172). So the list stays true, and the handler that closes the details (684-686) never runs.
  - You would see: An empty box stays under the field until Escape. Cosmetic.
  - Code: `ComposerSender.swift:259`, `ComposerSender.swift:262`, `AppShellView.swift:1247`, `AppShellView.swift:172`, `AppShellView.swift:685`

**Checked and ruled out**

- A card is drawn, but the button does not say so: I compared the list (1245-1253) with the cards in composerAccessories (125-222). Each card the panel can draw has its condition in the list.

**Why this rating:** The list is kept by hand beside the cards, and the two already differ in one harmless case. A new card left out of the list would be drawn where no one is told to look.

**Check:** 1247 counts missing Accessibility in every panel; the card at 172 needs isSelectionChat. Open and empty box. Cosmetic.

**Tests today:** EnigmaTests/EnigmaCompactPanelTests.swift: testTheDetailsButtonShowsOnlyWhileTheyHoldSomething - the list; EnigmaTests/EnigmaCompactPanelTests.swift: testReturnWithNoModelOpensTheDetailsOnWhatIsMissing - opening; EnigmaTests/EnigmaCompactPanelTests.swift: testEscapeClosesTheDetailsFirstAndThePanelStays - closing

**Suggestion:** Build one array of cards, `var accessories: [Accessory]`. Draw from it, and let `!accessories.isEmpty` be the button’s condition.

### F3-25 · A question about the draft before it is sent

**Fragile** · AppShellView, MessagesCoordinator and FileModeCoordinator · view-state, distributed

Two cards ask before a draft leaves: message text going to a cloud provider, and files going to Codex. While one is open the field is held. Six events must close it.

**Kept in**

- `isFileCloudConsentPresented` (`AppShellView.swift:29`): the Codex question is wanted
- `codexQuestion` (`AppShellView.swift:371`): wanted, and the files are still there
- `asksBeforeSending` (`AppShellView.swift:386`): either question is open

**States**

- No question: cloudDisclosure nil, isFileCloudConsentPresented false
- Asking about messages: messages.cloudDisclosure set
- Asking about files: isFileCloudConsentPresented true and files.codexSelection set

**Moves**

- No question → Asking about files: Use Codex (`AppShellView.swift:211`)
- Asking about files → No question: answered (`AppShellView.swift:397`)
- Asking about files → No question: the draft changed (`AppShellView.swift:677`)
- Asking about files → No question: the files went (`AppShellView.swift:681`)
- Asking about messages → No question: another chat or a request (`AppShellView.swift:752`)

**Checked and ruled out**

- The field is held by a question no one can see: Closing the panel’s details takes the question back (689), and so does another chat (752), a request (754) or losing the files (681).
- An old yes sends new files: The flag is cleared when the files go, so new ones need a new question (680-682).

**Why this rating:** Privacy depends on six separate onChange handlers. All six are there today.

**Tests today:** EnigmaTests/EnigmaCompactPanelTests.swift: testAQuestionInTheDetailsTakesEscapeFirstAndGoesWithThem - closing the details; EnigmaTests/UnshownShellTests.swift: testAnsweringTheNoticeSendsOrKeepsTheMessage - messages; EnigmaTests/UnshownShellTests.swift: testWhatHoldsTheFieldAndAttaching - the hold

**Suggestion:** enum DraftQuestion { case messages(CloudProviderID, draft: String), files(WorkspaceSelection, draft: String) } as one optional. It holds what it asked about, so it is void when that no longer matches.

### F3-29 · A sent message being edited

**Fragile** · AppShellView and EnigmaMessageList · view-state, distributed

The editor is inside one message. The window needs to know one is open, so the message sends it up as a preference, and the window keeps a copy.

**Kept in**

- `isEditingMessage` (`AppShellView.swift:46`): the copy
- `editedRevisions` (`AppShellView.swift:51`): the same for revision cards
- `editedText` (`EnigmaMessageList.swift:266`): the real one, inside the message

**States**

- Not editing: editedText nil everywhere, isEditingMessage false
- Editing: one editedText set, isEditingMessage true
- Left over: the list is gone, isEditingMessage still true

**Moves**

- Not editing → Editing: the pencil (`EnigmaMessageList.swift:332`)
- Editing → Not editing: Cancel (`EnigmaMessageList.swift:395`)
- Editing → Not editing: the copy follows (`AppShellView.swift:1513`)

**Not settled by reading**

- The copy is true with no list on screen. The handler is attached to the list itself (1513). The main page removes the list for an empty chat (EnigmaMainPage 84-85), and the small panel removes the whole page (442-446). SwiftUI may not call the handler for a view that has gone. To settle: a hosted test that opens the editor, starts a new chat, and reads whether Help offers its stops. Effect if so: In the new empty chat Help would not offer its tour stops (1389), and a restart would ask about unsent words (182). It would clear when a list is shown again.

**Why this rating:** The copy depends on SwiftUI reporting a view that has just left. No test covers it.

**Check:** Unsettled: needs a hosted test.

**Tests today:** none found.

**Suggestion:** Attach both onPreferenceChange handlers outside the `if`, on the window’s frame, where the preference falls back to its default when the list goes. Or keep the edited message’s ID in ShellPresentation and clear it when the chat changes.

### F3-30 · Where the next message would go, as shown

**Fragile** · EnigmaMainWindowLogic, AppShellView and ChatViewModel · derived-ladder, distributed

Same machine as **F1-20**, seen from this side. Counted there.

The status line, the route mark, the picker, the character and the Send button each work out the route from the mode, the models, the provider and Auto’s last decision. The last decision is kept until the next send.

**Kept in**

- `autoRouteDecision` (`ChatViewModel.swift:114`): Auto’s last decision; nil means none in this chat
- `selectedMode` (`ShellPresentation.swift:19`): the mode
- `hasRoute` (`EnigmaMainWindowLogic.swift:137`): whether Auto could run now, asked only after the old decision
- `autoDecisionMode` (`EnigmaMainWindowLogic.swift:198`): the old decision wins over what is ready now

**States**

- Ready: no limitation, a route exists
- Refused: autoRouteDecision.limitation set, no route
- Something missing: no decision, no model and no provider
- Running: activeRequest set

**Moves**

- Ready → Refused: a send Auto could not place (`ChatViewModel.swift:2344`)
- Refused → Ready: the next send decides again (`ChatViewModel.swift:2344`)
- Refused → Ready: another mode (`AppShellView.swift:845`)
- Refused → Ready: another chat (`ChatViewModel.swift:2484`)

**Wrong states that can happen**

- **It says Auto has no way to run after one was added**
  - How: 1. Auto, a provider connected, no local model, in a chat that used files on this Mac. 2. Send: Auto may not use the cloud and there is no model, so the decision has a limitation and no route (2334-2338, 2344). 3. Install a model in the same chat. Nothing clears the decision: it is set to nil only at 947, 1062, 2369 and 2484. 4. The status line looks at the old limitation (143) before it asks whether a route exists (146), and hasRouteProblem does the same (ASV 1300). Send itself works.
  - You would see: The line still says "Choose Cloud to send it" and the character looks troubled, until the next message. Rare.
  - Code: `ChatViewModel.swift:2338`, `ChatViewModel.swift:2344`, `ChatViewModel.swift:2369`, `ChatViewModel.swift:2484`, `EnigmaMainWindowLogic.swift:143`, `EnigmaMainWindowLogic.swift:146`, `AppShellView.swift:1300`

**Why this rating:** At least five places work out the same thing. The one stale case is only text, and rare.

**Check:** Same stale decision as F1-20; merge.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testAutoStatusAndRunningRequests - the line; EnigmaTests/EnigmaMainWindowTests.swift: testRouteIndicatorShowsWhereTheNextRequestRuns - the mark; EnigmaTests/EnigmaMainWindowTests.swift: testCharacterStateFollowsTheWindow - the character

**Suggestion:** Clear the decision when the installed model or the connected provider changes. Then make one `enum NextRoute { case ready(Route), refused(Limitation), missing(What), busy(...) }` that all five read.

### F3-02 · Window moving on its spring

**Tidy** · SpotlightPanelController · task-handle, timing, optional-as-state

Moving the window from one frame to another. Seven variables describe one move, and moveTarget being non-nil is what says one is running.

**Kept in**

- `moveLink` (`SpotlightPanelController.swift:210`): steps the move on each screen refresh
- `moveDeadline` (`SpotlightPanelController.swift:212`): ends it if the screen is not refreshing
- `moveStart` (`SpotlightPanelController.swift:213`): start frame
- `moveBegan` (`SpotlightPanelController.swift:215`): nil until the first step
- `moveDuration` (`SpotlightPanelController.swift:216`): length
- `moveTarget` (`SpotlightPanelController.swift:217`): non-nil means a move is running
- `moveCompletion` (`SpotlightPanelController.swift:219`): what to do at the end

**States**

- Still: moveTarget nil, moveLink nil, moveDeadline nil
- Started, not drawn: moveTarget set, moveBegan nil
- Moving: moveTarget and moveBegan set

**Moves**

- Still → Started, not drawn: move(to:) (`SpotlightPanelController.swift:530`)
- Started, not drawn → Moving: first stepMove (`SpotlightPanelController.swift:547`)
- Moving → Still: finishMove, from the last step, the deadline, or anything that interrupts (`SpotlightPanelController.swift:561`)

**Checked and ruled out**

- A second move drops the first one’s completion: move(to:) overwrites moveCompletion (528) without running it. Only setWelcomeSizing passes one (843), and its next call always sets the values the dropped one would have.
- An at-once move while an old one still steps: The Reduce Motion branch (518-523) does not stop a running move. Every hide, capture and replacement calls finishMove first, so it needs Reduce Motion to be switched on inside the half second of a move.

**Why this rating:** Contained in one file and always ended by finishMove.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testReducedMotionOpensInTheWindowImmediatelyAndOnlyOnce - the at-once branch; EnigmaTests/EnigmaCompactPanelTests.swift: testPanelMovesIntoTheWindowOnTheScreenChangeSpring - the curve

**Suggestion:** private struct Move { let link, deadline, start, target, duration, completion; var began } and one `var move: Move?`. Call finishMove() at the top of move(to:).

### F3-07 · Hiding Enigma for a screenshot

**Tidy** · SpotlightPanelController and ScreenComposerCoordinator · flag-cluster, distributed

Before a capture all of Enigma’s windows leave the screen, and afterwards the same ones come back.

**Kept in**

- `isCapturingScreen` (`SpotlightPanelController.swift:223`): a capture is running
- `captureHiddenWindows` (`SpotlightPanelController.swift:224`): the other windows to put back

**States**

- Not capturing: isCapturingScreen false, captureHiddenWindows empty
- Capturing: isCapturingScreen true

**Moves**

- Not capturing → Capturing: .screenCaptureBegan (`SpotlightPanelController.swift:723`)
- Capturing → Not capturing: .screenCaptureEnded (`SpotlightPanelController.swift:737`)

**Checked and ruled out**

- Capturing never ends: The coordinator posts the end from a defer right after the start (ScreenComposerCoordinator 159-160), so a cancel or an error ends it too.
- Something else opens or hides the window during a capture: summon, openForSummon, summonSelectionContext, show, Settings, the bug report and Replay welcome all check the flag. hide() does not, but the window is already off screen, and the end brings it forward.

**Why this rating:** Two variables that always change together, with one owner. The guard is repeated in eight places.

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testPanelIsRemovedDuringCaptureAndRestoresItsContentAndFrame - both moves; EnigmaTests/ScreenCaptureTests.swift: testOverlappingCaptureIsRejectedAndCancellationBalancesPanelNotifications - cancel and overlap; EnigmaTests/AppShellStateTests.swift: testTheEndOfAScreenCaptureEndsTheTimeAway - hiddenAt

**Suggestion:** var capture: [NSWindow]? where non-nil means capturing. It also fits as `.aside(.capture(windows))` in F3-05.

### F3-18 · One modifier tapped twice (⌥⌥)

**Tidy** · OptionDoubleTap and ModifierShortcutMonitor · optional-as-state, timing, generation-token

Two short taps of one key, with nothing between. The phase is read from which of three optionals are set.

**Kept in**

- `modifier` (`SelectionShortcut.swift:35`): the key it waits for
- `interval` (`SelectionShortcut.swift:36`): the longest gap
- `pressedAt` (`SelectionShortcut.swift:37`): set while the key is down
- `releasedAt` (`SelectionShortcut.swift:38`): set after a first tap
- `pressedKey` (`SelectionShortcut.swift:39`): which side was pressed
- `startCounter` (`SelectionShortcut.swift:42`): the input count at the first press
- `summonDoubleTap` (`ModifierShortcutMonitor.swift:37`): one for opening Enigma
- `selectionDoubleTap` (`ModifierShortcutMonitor.swift:38`): one for the selection
- `activationObserver` (`ModifierShortcutMonitor.swift:40`): switching apps starts over

**States**

- Idle: all three nil
- First press: pressedAt and pressedKey set, releasedAt nil
- Tapped once: releasedAt set, pressedAt nil
- Second press: all three set

**Moves**

- Idle → First press: key down (`SelectionShortcut.swift:65`)
- First press → Tapped once: key up within 0.25 s (`SelectionShortcut.swift:77`)
- Tapped once → Second press: key down again (`SelectionShortcut.swift:65`)
- Second press → Idle: key up in time: fires (`SelectionShortcut.swift:75`)
- Tapped once → Idle: another key, click, scroll or app (`SelectionShortcut.swift:62`)

**Checked and ruled out**

- pressedAt set without pressedKey, or the reverse: They are set together (65-66) and cleared together (51, 72-73).
- The interval or the key is an old one: Both are read again for every event (MM 138-143).

**Why this rating:** Correct and closely tested. The states would be plainer with names.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testOnlyACompleteSoloTapCountsAsAFirstTap - every start and end; EnigmaTests/ModifierShortcutMonitorTests.swift: testADoubleTapChangedBetweenItsTapsStartsOver - a change midway; EnigmaTests/ModifierShortcutMonitorTests.swift: testAnotherAppComingForwardResetsOnlyDoubleTaps - switching apps

**Suggestion:** enum Phase { case idle, down(at, key, previousUp: TimeInterval?), tapped(at) }

### F3-28 · One tour stop opened from Help

**Tidy** · AppShellView · optional-as-state, timing

Help is a sheet, and the tour cannot move the window until the sheet has gone. The chosen stop waits, then the chat and mode to go back to are kept until it ends.

**Kept in**

- `requestedStop` (`AppShellView.swift:48`): chosen, sheet still closing
- `beforeStop` (`AppShellView.swift:50`): where to go back to

**States**

- None: both nil
- Chosen: requestedStop set
- Running: beforeStop set, the tour is active

**Moves**

- None → Chosen: Show in Help (`AppShellView.swift:792`)
- Chosen → Running: the sheet has gone (`AppShellView.swift:1403`)
- Running → None: finishGuidedTour goes back (`AppShellView.swift:1415`)
- Running → None: ⌘N: a new chat, not the old one (`AppShellView.swift:566`)

**Wrong states that can happen**

- **The stop is chosen and never shown**
  - How: The wait gives up after a second, and canShowStops is asked again (1402). A request that started meanwhile, such as a queued message, makes it return without a word.
  - You would see: Nothing happens after pressing Show. Very rare.
  - Code: `AppShellView.swift:1399`, `AppShellView.swift:1402`

**Checked and ruled out**

- beforeStop left over for a later full tour: Every end of the tour goes through finishGuidedTour, which clears it (1414-1415).

**Why this rating:** Short and contained. The wait for the sheet is a poll, because macOS 26 reports it too early.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testAStopFromHelpReturnsToTheOpenChatAndMode - the whole trip

**Suggestion:** enum HelpStop { case none, waitingForSheet(Stop), showing(back: (UUID?, ChatMode)) }

### F3-31 · One request’s line in the log

**Tidy** · RequestTrace and ChatViewModel · call-order, optional-as-state

Times are marked as a request goes along, and one line is written at the end. The chat keeps the trace a little longer after a failure, so the failure is not logged again as a refusal.

**Kept in**

- `marks` (`RequestTrace.swift:37`): what has happened so far
- `problem` (`RequestTrace.swift:34`): ended badly without an error; replaces ok
- `isCompact` (`RequestTrace.swift:32`): a /compact, not a message
- `trace` (`ChatViewModel.swift:109`): the running request’s; nil means none

**States**

- No request: trace nil
- Running: trace set, its ID is the active request’s
- Failed, being shown: trace set, line written, activeRequest nil

**Moves**

- No request → Running: beginGeneration (`ChatViewModel.swift:2914`)
- Running → No request: ok or stopped (`ChatViewModel.swift:2951`)
- Running → Failed, being shown: failed (`ChatViewModel.swift:3176`)
- Failed, being shown → No request: the failure is on screen (`ChatViewModel.swift:3182`)

**Checked and ruled out**

- The line is written twice: endTrace needs the active request with the same ID (2948), and it is cleared in the same turn (3176).
- A late mark goes on the next request: The later marks check the request’s ID first (1425, 3417).

**Why this rating:** It only affects the log. finish() could be called twice, and nothing in the type stops that.

**Tests today:** EnigmaTests/RequestTraceTests.swift: testAStoppedRequestIsLoggedOnceEvenWhenItsTaskEndsLater - once; EnigmaTests/RequestTraceTests.swift: testTheLineSaysHowTheRequestReallyEnded - the endings; EnigmaTests/RequestTraceTests.swift: testARefusalIsNotARequest - a refusal

**Suggestion:** Put the trace inside ActiveRequest, so they begin and end together, and pass a `wasRequest` to the failure instead of keeping the trace for it.

### F3-08 · Window fading aside for the tour’s document

**Leave as is** · SpotlightPanelController · generation-token, timing

The window fades out, then leaves the screen when the fade ends. A counter stops an old fade from taking away a window shown again since.

**Kept in**

- `fadeGeneration` (`SpotlightPanelController.swift:221`): changes with every fade, so an old completion does nothing

**States**

- Opaque: alphaValue 1, visible
- Fading out: alphaValue heading to 0, completion holds this generation
- Aside: not visible, alphaValue back to 1
- Fading in: alphaValue heading to 1

**Moves**

- Opaque → Fading out: fadeOut (`SpotlightPanelController.swift:621`)
- Fading out → Aside: the fade’s completion (`SpotlightPanelController.swift:631`)
- Aside → Fading in: fadeIn (`SpotlightPanelController.swift:638`)
- Fading out → Opaque: cancelFade when shown again (`SpotlightPanelController.swift:658`)

**Checked and ruled out**

- An old fade hides a window shown since: The completion compares its generation (630), and fadeIn and cancelFade both change it.

**Why this rating:** Three short functions with one counter.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testTourSelectionStopRunsTheRealPanelOverThePretendDocument - aside and back

**Suggestion:** Leave it. A counter is the usual way to cancel an AppKit animation’s completion. TourDocumentWindow has the same pattern; a shared helper would be the only gain.

### F3-10 · Giving the keyboard back

**Leave as is** · SpotlightPanelController · derived-ladder, timing

Settings makes Enigma the active app. Once its last window goes, Enigma hides itself so the app behind gets the keyboard. Nothing records this; it is worked out from AppKit on the next turn.

**Kept in**

- `isCapturingScreen` (`SpotlightPanelController.swift:223`): a capture hides windows too, and must not count
- `hideApp` (`SpotlightPanelController.swift:189`): hands the keyboard back

**States**

- Not holding the keyboard: NSApp.isActive false, or a window is open
- Holding it with nothing open: NSApp.isActive true, no visible window that can take keys

**Moves**

- Holding it with nothing open → Not holding the keyboard: a window hides or closes; checked next turn (`SpotlightPanelController.swift:771`)

**Checked and ruled out**

- It hides Enigma while a new window is opening: The check waits one turn, and asks AppKit then (767-770).

**Why this rating:** It keeps no copy, so nothing can go stale.

**Tests today:** EnigmaTests/KeyboardHandBackTests.swift: testAfterSettingsInEitherOrderAndEnigmaStillComesBack - both orders; EnigmaTests/KeyboardHandBackTests.swift: testItWaitsWhileAnotherWindowIsOpenOrAScreenshotIsTaken - when it must not

**Suggestion:** Leave it. Reading the real windows when needed is safer than counting them.

### F3-11 · Letting System Settings come in front

**Leave as is** · SystemSettingsWindowOrder · optional-as-state, distributed

While System Settings is the active app, Enigma’s windows drop to the normal level, and go back up afterwards.

**Kept in**

- `lowered` (`SpotlightPanelController.swift:981`): the lowered windows and their old levels; empty means not lowered
- `observer` (`SpotlightPanelController.swift:982`): started or not

**States**

- Floating: lowered empty
- Lowered: lowered holds each window

**Moves**

- Floating → Lowered: System Settings becomes active (`SpotlightPanelController.swift:1003`)
- Lowered → Floating: any other app becomes active (`SpotlightPanelController.swift:1008`)

**Checked and ruled out**

- A window is lowered twice and forgets its first level: A window already in the list is skipped (1002).
- The panel is visible but covered, and the shortcut hides it: isInFront also looks at the level and the key window (235).

**Why this rating:** One list, one function, and every switch of app puts it right.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testSystemSettingsIsTheOnlyAppInFrontOfEnigma - both moves; EnigmaTests/EnigmaSettingsTests.swift: testSummonBringsForwardAPanelBehindSystemSettings - the shortcut

**Suggestion:** Leave it. The list is the state.

### F3-14 · Borrowing the clipboard

**Leave as is** · SelectionClipboardLoan, SelectionCopyTransaction and SelectionPasteTransaction · call-order, timing, optional-as-state

Copying or pasting for the person saves the clipboard, uses it, and puts it back unless someone else wrote to it meanwhile. The clipboard’s own change count is the real state.

**Kept in**

- `restore` (`SelectionClipboard.swift:46`): a loan is open, and how to end it at quit
- `ownedCount` (`SelectionClipboard.swift:174`): the change count of Enigma’s own write
- `base` (`SelectionClipboard.swift:121`): the change count before the ⌘C

**States**

- No loan: restore nil
- Lent for a copy: restore set, change count at or just above base
- Lent for a paste: restore set, change count equals ownedCount
- Taken over: change count beyond what Enigma did: never restored

**Moves**

- No loan → Lent for a copy: SelectionCopyTransaction.perform (`SelectionClipboard.swift:123`)
- No loan → Lent for a paste: SelectionPasteTransaction.perform (`SelectionClipboard.swift:175`)
- Lent for a copy → No loan: restore if still ours (`SelectionClipboard.swift:153`)
- Lent for a paste → No loan: restore if still ours (`SelectionClipboard.swift:178`)
- Lent for a paste → No loan: quit: restoreNow (`ApplicationDelegate.swift:157`)

**Not settled by reading**

- A slow app pastes the clipboard after it was put back. The wait is a fixed 600 ms (264). Nothing says when the app has read it. The docs list this as a limit. Only a hand test with a slow app would settle how often it happens. Effect if so: The person’s old clipboard is pasted in place of the revision.

**Checked and ruled out**

- Two loans at once: isWorking lets only one capture or paste run, and end() checks its ID (54).

**Why this rating:** The order is written once, in two short functions, and tested step by step.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testCopyReadsTheSelectionAndRestoresEveryClipboardItem - the round trip; EnigmaTests/SelectionContextTests.swift: testUnobservablePasteIsSentOnlyOnceAndNewClipboardCopyWins - taken over; EnigmaTests/SelectionContextTests.swift: testQuittingDuringAPasteOrCopyPutsTheClipboardBack - quit

**Suggestion:** Leave it. The change count is AppKit’s, and the code compares it rather than keeping a flag of its own.

### F3-20 · Launch and quit

**Leave as is** · ApplicationDelegate · call-order, optional-as-state

Launch can stop early to offer moving to Applications, or to give way to a copy already running. panelController being nil is how later code knows.

**Kept in**

- `panelController` (`ApplicationDelegate.swift:7`): nil means launch stopped early
- `menuBarController` (`ApplicationDelegate.swift:6`): made with it
- `modifierShortcuts` (`ApplicationDelegate.swift:8`): running shortcuts
- `shortcutHotKeys` (`ApplicationDelegate.swift:9`): running shortcuts
- `settingsWindowController` (`ApplicationDelegate.swift:10`): made when first opened
- `subscriptionRefreshTask` (`ApplicationDelegate.swift:14`): the daily refresh

**States**

- Stopped early: panelController nil
- Running: panelController and the rest set
- Quitting: applicationWillTerminate

**Moves**

- Stopped early → Running: launch goes on (`ApplicationDelegate.swift:139`)
- Running → Quitting: quit (`ApplicationDelegate.swift:153`)

**Checked and ruled out**

- Quitting saves over the chats of the copy that is running: saveBeforeQuit needs a panel (156), so a launch that stopped early saves nothing.
- Opened again before the panel exists: The call is on an optional and does nothing (149).

**Why this rating:** It runs once, top to bottom, in one function.

**Tests today:** EnigmaTests/AppCommandTests.swift: testOpeningTheAppAgainShowsTheWindow - opening again

**Suggestion:** Leave it. If launch grows another early exit, put the running parts in one `struct Running` and keep `var running: Running?`.

### F3-21 · Bug report window and its kept words

**Leave as is** · ApplicationDelegate and BugReportView · optional-as-state, distributed

An open form keeps its words. A closed one is made again from a kept draft. AppKit’s visible and minimized flags say which it is.

**Kept in**

- `bugReportWindowController` (`ApplicationDelegate.swift:11`): the latest form’s window; stays set after closing
- `bugReportDraft` (`ApplicationDelegate.swift:13`): words to start the next form with; nil after a report was sent

**States**

- No form: controller nil, or its window neither visible nor in the Dock
- Open: window visible
- In the Dock: window minimized
- Closed with words: not visible, draft set

**Moves**

- No form → Open: openBugReport makes a new one (`ApplicationDelegate.swift:186`)
- Open → Closed with words: closed; every change was already kept (`BugReportView.swift:105`)
- Closed with words → Open: a new form with the draft (`ApplicationDelegate.swift:196`)
- Open → No form: sent: the draft goes (`BugReportView.swift:202`)

**Not settled by reading**

- A second form while the first still exists. With the app hidden by ⌘H, the window is likely neither visible nor minimized, so 185-187 makes a second. The words are the same, and the first controller is let go, so its window probably goes too. To settle: open the form, press ⌘H, choose Report a Bug again, and count the windows. Effect if so: At worst a stray second form with the same words.

**Why this rating:** The words are kept on every change, so even the odd case loses nothing.

**Tests today:** EnigmaTests/AppCommandTests.swift: testAReopenedBugReportKeepsItsWords - closed and opened again; EnigmaTests/AppCommandTests.swift: testAnOpenBugReportDoesNotKeepItsOwner - lifetimes

**Suggestion:** Leave it. AppKit knows if the window is open, and the draft is the only thing worth keeping.

### F3-22 · Settings window’s locked look

**Leave as is** · SettingsWindow · flag-cluster, optional-as-state

After the first call the window ignores the look SwiftUI gives it. A separate Bool is needed because nil is a real look: follow the Mac.

**Kept in**

- `isAppearanceLocked` (`AI_SpotlightApp.swift:28`): locked or not
- `lockedAppearance` (`AI_SpotlightApp.swift:29`): the look; nil means follow the Mac

**States**

- Unlocked: isAppearanceLocked false
- Locked: isAppearanceLocked true

**Moves**

- Unlocked → Locked: lockAppearance (`AI_SpotlightApp.swift:33`)

**Checked and ruled out**

- A look is stored but not locked: Both are set in one function (31-35).

**Why this rating:** Four lines, one way in, never unlocked.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testSettingsWindowFollowsTheAppearanceLive - the look wins

**Suggestion:** Leave it. A double optional would say the same less clearly.

### F3-26 · A draft that was sent but not yet accepted

**Leave as is** · AppShellView and ComposerSender · optional-as-state, distributed

Same machine as **F4-01**, seen from this side. Counted there.

After Send the field looks empty, but the words are kept until the chat accepts the message. If that fails they come back.

**Kept in**

- `sentDraft` (`AppShellView.swift:72`): the words, and the message they became
- `lastAttempt` (`AppShellView.swift:74`): what Try again would send
- `dismissedInferences` (`AppShellView.swift:65`): commands turned off for this draft

**States**

- Typing: sentDraft nil, or about an older message
- Sent, waiting: sentDraft’s ID is the pending message’s and the words are the same
- Typing over a sent draft: the ID matches, the words differ

**Moves**

- Typing → Sent, waiting: send (`ComposerSender.swift:295`)
- Sent, waiting → Typing: accepted or failed: the pending message is gone (`ComposerSender.swift:287`)
- Sent, waiting → Typing over a sent draft: typing (`AppShellView.swift:1440`)

**Checked and ruled out**

- An old sentDraft blanks a new draft: It counts only while its message is the pending one and the words are the same (286-287).

**Why this rating:** Old values do no harm, because they are always compared before use.

**Check:** Same variables as F4-01; merge.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testTypingOverASentDraftBringsBackItsRecognizedCommands - typing over; EnigmaTests/ScreenCaptureTests.swift: testAFailedMessageWaitsWithItsScreenshotUntilItIsRestored - failed

**Suggestion:** Leave it here. It belongs with the sending lifecycle in ComposerSender (F4).

### F3-27 · Signing in as the answer to "where should I think?"

**Leave as is** · AppShellView · view-state

Sign in… was pressed, and the first provider to connect should then be used, unless the person chose something else meanwhile.

**Kept in**

- `choseProvider` (`AppShellView.swift:68`): waiting for a provider to connect

**States**

- Not waiting: choseProvider false
- Waiting for a provider: choseProvider true

**Moves**

- Not waiting → Waiting for a provider: Sign in… (`AppShellView.swift:1130`)
- Waiting for a provider → Not waiting: a provider connects (`AppShellView.swift:1139`)
- Waiting for a provider → Not waiting: another mode (`AppShellView.swift:643`)
- Waiting for a provider → Not waiting: a model download starts (`AppShellView.swift:644`)

**Checked and ruled out**

- A provider connected much later changes the mode: The flag stays if Settings is closed without signing in, but any newer choice clears it, and Auto or Cloud is never changed (1145).

**Why this rating:** One flag with a clear meaning, and the comment says when it ends.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: the tests from line 2008 press Sign in… and connect, or choose a model first

**Suggestion:** Leave it.
