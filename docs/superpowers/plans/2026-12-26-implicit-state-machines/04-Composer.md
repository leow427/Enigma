# Composer, menus and controls

17 state machines: 4 with a bug, 5 fragile, 5 to tidy, 3 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F4-01](#f4-01--a-sent-draft-waiting-to-land-in-the-chat) A sent draft waiting to land in the chat (bug)
- [F4-02](#f4-02--a-typed-screen-capture-read-then-send) A typed /screen: capture, read, then send (bug)
- [F4-03](#f4-03--recognized-commands-turned-off-for-a-draft) Recognized commands turned off for a draft (bug)
- [F4-04](#f4-04--an-open-menu-and-its-list) An open menu and its list (bug)
- [F4-05](#f4-05--which-row-is-highlighted-and-a-pointer-at-rest) Which row is highlighted, and a pointer at rest (fragile)
- [F4-07](#f4-07--what-escape-closes) What Escape closes (fragile)
- [F4-08](#f4-08--keyboard-focus-of-the-message-field) Keyboard focus of the message field (fragile)
- [F4-12](#f4-12--what-the-composer-lets-you-do-now) What the composer lets you do now (fragile)
- [F4-13](#f4-13--asking-before-a-picture-goes-to-the-cloud) Asking before a picture goes to the cloud (fragile)
- [F4-06](#f4-06--typing-in-the-model-picker) Typing in the model picker (tidy)
- [F4-09](#f4-09--the-slash-command-list) The slash-command list (tidy)
- [F4-10](#f4-10--draft-text-composed-text-and-undo-in-the-message-field) Draft text, composed text and undo in the message field (tidy)
- [F4-11](#f4-11--a-file-dragged-over-the-composer) A file dragged over the composer (tidy)
- [F4-14](#f4-14--when-a-question-cards-allow-wakes-up) When a question card's Allow wakes up (tidy)
- [F4-15](#f4-15--dragging-the-window-by-its-background) Dragging the window by its background (leave as is)
- [F4-16](#f4-16--the-composer-moving-between-the-page-and-the-chat) The composer moving between the page and the chat (leave as is)
- [F4-17](#f4-17--how-tall-the-compact-panel-asks-to-be) How tall the compact panel asks to be (leave as is)

### F4-01 · A sent draft waiting to land in the chat

**Bug** · ComposerSender, AppShellView, ChatViewModel · distributed, optional-as-state, derived-ladder

After Return the message is shown at once, but it is accepted only when the request is under way. Until then the draft still holds the sent text and the field pretends to be blank. Whether it is "sent" is worked out by comparing text and a message ID, in several places.

**Kept in**

- `sentDraft` (`AppShellView.swift:72`): the text just sent and the ID of its waiting message
- `pendingUserMessage` (`ChatViewModel.swift:426`): the message on show that is not in the chat yet
- `draft` (`ScreenComposerCoordinator.swift:7`): what the field holds; keeps the sent text until acceptance
- `isDraftSent` (`ComposerSender.swift:285`): works out "the draft is the sent one" by equal text
- `visibleDraft` (`ComposerSender.swift:291`): what the field shows: blank while isDraftSent
- `lastAttempt` (`AppShellView.swift:74`): what was last sent, for Try again and for keeping a failed message

**States**

- Writing: no sentDraft match, or no pendingUserMessage
- Sent, waiting, field blank: pendingUserMessage.id == sentDraft.messageID and draft == sentDraft.text
- Sent, waiting, next message being typed: same IDs, draft differs from sentDraft.text
- Sent, waiting, field not blank: pendingUserMessage set, sentDraft never set (a /messages send)

**Moves**

- Writing → Sent, waiting, field blank: a chat send remembers the draft (`ComposerSender.swift:105`)
- Writing → Sent, waiting, field blank: a screenshot send remembers the draft (`ComposerSender.swift:238`)
- Writing → Sent, waiting, field not blank: a /messages send on a native-tools route (`ComposerSender.swift:196`)
- Sent, waiting, field blank → Sent, waiting, next message being typed: typing (`AppShellView.swift:1441`)
- Sent, waiting, field blank → Writing: accepted: the draft is cleared if it still equals the sent text (`ComposerSender.swift:176`)
- Sent, waiting, next message being typed → Writing: accepted: the newer text stays (`ComposerSubmission.swift:78`)
- Sent, waiting, field blank → Writing: the request failed or was stopped, so the text shows again (`ChatViewModel.swift:3179`)

**Wrong states that can happen**

- **The next message being typed happens to equal the sent text**
  - How: Send "hi" while the model loads. The draft stays "hi" and the field shows blank. Type "h", then "i", on the way to "hi there". The binding stores "hi", so isDraftSent is true again and visibleDraft is "". updateNSView sees the editor differ from "" and calls replaceDraft with "". Nothing records that the person has typed since. No guard was found: only the text and the message ID are compared.
  - You would see: What was just typed vanishes, and its undo steps go too. "hi there" ends up as " there". A message that repeats the sent text exactly cannot be typed or queued until the first one lands.
  - Code: `ComposerSender.swift:105`, `ChatViewModel.swift:1309`, `ComposerSender.swift:287`, `ComposerSender.swift:291`, `AppShellView.swift:1438`, `AppShellView.swift:1441`, `SlashCommandComposer.swift:541`, `SlashCommandComposer.swift:544`, `SlashCommandComposer.swift:377`
- **A message is waiting, but the draft was never remembered as sent**
  - How: Type "/messages who texted me?" with a model that has native tools (on by default) and press Return. submitDraft goes to .messages, then submitMessages, then submitNative, which sets pendingUserMessage. Nothing on that path calls rememberSentDraft. The message is accepted only at the model's first text or tool call, and in the cloud possibly after a permission card. Meanwhile the field still shows the text. A second Return passes queuesDraft and canQueue, so the same request joins the queue. Acceptance then finds an empty draft, and the queue sends the copy.
  - You would see: After Return the text stays in the field although the question is already in the chat, and a Queue button appears. Pressing Return again asks the same Messages question twice.
  - Code: `ComposerSender.swift:90`, `ComposerSender.swift:183`, `ComposerSender.swift:196`, `ChatViewModel.swift:1309`, `ChatViewModel.swift:1328`, `ComposerSender.swift:300`, `ComposerSender.swift:307`, `ComposerSubmission.swift:87`, `ComposerSender.swift:53`

**Checked and ruled out**

- A stale sentDraft from an earlier send hides a new draft: isDraftSent also needs pendingUserMessage to have the same ID (287), and that is cleared at every ending.

**Why this rating:** Both wrong states follow from ordinary typing while a model loads or thinks. The first loses typed text. The second can send a Messages question twice.

**Check:** Traced both. (a) isDraftSent compares text only (287), so typing back to the sent text blanks the field (541-544) and clears undo. Realistic: send a question, then retype it longer while the model loads. (b) .messages (90, 180-203) never calls rememberSentDraft, unlike .chat (105), .screenAttachment (238) and sendDraftHere (271); the send stays visible and Return queues it again.

**Reproduced:** yes, both parts. (a) Typing "yes" again showed "y", "ye", then an empty field, and the text was gone. (b) Return twice on `/messages who texted me?` queued it a second time; the same double Return on an ordinary question didn't.

**Tests today:** EnigmaTests/ComposerSenderTests.swift: testAcceptanceClearsOnlyTheDraftThatWasSent - blank field, a second Return, and a different next message on the plain path only; EnigmaTests/EnigmaMainWindowTests.swift: testTypingDuringAReplyQueuesMessagesThatSendInTurn - queueing with different text; EnigmaTests/EnigmaMainWindowTests.swift: testTypingOverASentDraftBringsBackItsRecognizedCommands - typing different text over a sent draft; EnigmaTests/EnigmaMainWindowTests.swift: testFlaggedMessagesTypedInTheFieldGoThroughTheGatedToolLoop - the /messages route, but not the field while it waits

**Suggestion:** Keep one value beside the draft: enum DraftPhase { case writing; case sent(messageID: UUID, text: String) }. The field's binding sets .writing on any edit, and visibleDraft asks the phase, never the text. Set .sent in one place for every route that leaves a pendingUserMessage, .messages included.

### F4-02 · A typed /screen: capture, read, then send

**Bug** · ComposerSender, ScreenComposerCoordinator · distributed, generation-token, flag-cluster

Return on /screen starts a capture, reads its text on this Mac, and then sends by itself. The phases live in the screenshot coordinator, and the promise to send afterwards lives in a local flag and an unnamed Task in the sender.

**Kept in**

- `finishesSend` (`ComposerSender.swift:64`): false when the send goes on after a capture
- `isCapturing` (`ScreenComposerCoordinator.swift:13`): the screen is being captured
- `isReading` (`ScreenComposerCoordinator.swift:14`): the picture's text is being read
- `revision` (`ScreenComposerCoordinator.swift:23`): changes when the picture is replaced or removed, which drops the capture
- `attachment` (`ScreenComposerCoordinator.swift:11`): the picture, set before its text is read

**States**

- Idle: isCapturing and isReading false
- Capturing: isCapturing true, attachment nil or the old one
- Reading: isReading true, attachment set
- Sending by itself: capture returned a prompt

**Moves**

- Idle → Capturing: Return on /screen or /snapshot (`ComposerSender.swift:95`)
- Capturing → Reading: the picture is attached (`ScreenComposerCoordinator.swift:59`)
- Reading → Sending by itself: the text is read and the draft is unchanged (`ScreenComposerCoordinator.swift:63`)
- Sending by itself → Idle: submitAgain sends in the open chat (`ComposerSender.swift:97`)
- Capturing → Idle: cancelled, or the picture was dropped (`ScreenComposerCoordinator.swift:51`)
- Reading → Idle: the picture was removed or a new chat began (`ScreenComposerCoordinator.swift:171`)
- Reading → Idle: the draft was changed meanwhile (`ScreenComposerCoordinator.swift:61`)

**Wrong states that can happen**

- **The capture finishes in a different chat from the one it was typed in**
  - How: In chat A type "/screen what is this" and press Return. The capture ends and the window is back while the text is read (up to 3 seconds). Click chat B, or press the shortcut for the next chat. Both check only the chat's own isBusy, which leaves the screenshot out. The chat-change handler removes the picture only when there is none yet or when files are attached, so revision does not change. The draft goes along with the window, so the draft check passes too. submitAgain then sends in chat B. The submit guards look at the welcome, cards and an unfinished command, not at the chat.
  - You would see: The question and the picture (or its text) are sent into the chat the person just opened, with that chat's history.
  - Code: `ComposerSender.swift:97`, `ChatViewModel.swift:2503`, `ChatViewModel.swift:2522`, `ChatViewModel.swift:2531`, `AppShellView.swift:781`, `ScreenComposerCoordinator.swift:60`, `ScreenComposerCoordinator.swift:61`, `AppShellView.swift:1716`, `ScreenComposerCoordinator.swift:31`

**Checked and ruled out**

- A new chat starts while the picture is read: New chat, the selection shortcut and the ghost button all call clearDraft, which changes revision, so readText returns false.
- Two captures at once: capture and attach both return while isBusy.

**Why this rating:** The steps are plain, though the window is short: the time to read the picture. A capture dropped by a chat switch before the picture is attached is handled, so the two halves disagree.

**Check:** Traced: isBusy in the chat leaves the capture out, chatSwitchBlock too, and the chat-change handler keeps an attached picture. Window is up to 3 s. Low odds, but a screenshot goes to the wrong chat.

**Tests today:** EnigmaTests/ComposerSenderTests.swift: testATypedCaptureSendsItsQuestionWithThePicture - the normal path; EnigmaTests/ComposerSenderTests.swift: testAModeChosenDuringTheCaptureIsTheOneUsed - mode change meanwhile; EnigmaTests/ComposerSenderTests.swift: testADraftChangedDuringTheCaptureIsKept - draft change meanwhile; EnigmaTests/ComposerSenderTests.swift: testACaptureDoesNotSendPastWhatOpenedMeanwhile - welcome, card or tour meanwhile; no test switches chats

**Suggestion:** Remember localChat.selectedSessionID before the await and send only if it is the same: otherwise leave the question and picture in the field. Longer term, make the coordinator's phase one enum: idle, capturing(id), reading(id).

### F4-03 · Recognized commands turned off for a draft

**Bug** · AppShellView, ComposerSender · distributed, call-order

Clicking a chip turns a recognized command off "for this draft". No draft ID says which draft that was. It is forgotten only when a view update sees a blank draft, or when typing starts over a sent one.

**Kept in**

- `dismissedInferences` (`AppShellView.swift:65`): commands turned off for the present draft
- `draft` (`ScreenComposerCoordinator.swift:7`): the draft they belong to
- `heldDrafts` (`ScreenComposerCoordinator.swift:9`): drafts set aside, without their dismissed commands

**States**

- Nothing turned off: dismissedInferences empty
- Turned off for this draft: dismissedInferences not empty

**Moves**

- Nothing turned off → Turned off for this draft: click a chip (`AppShellView.swift:1700`)
- Turned off for this draft → Nothing turned off: a view update sees a blank draft (`AppShellView.swift:694`)
- Turned off for this draft → Nothing turned off: typing over a sent draft (`AppShellView.swift:1440`)

**Wrong states that can happen**

- **Commands turned off for one draft apply to another**
  - How: Have a draft set aside, as New chat does. Type a different draft, and click its chip to turn it off. Press Restore draft. restoreHeldDraft sets the draft to "" and then to the held text in the same turn. onChange compares the value before the turn with the value after it, so it never sees the blank one. The set stays as it was. Only routes without native tools show chips, so this needs such a model.
  - You would see: The restored draft shows no chip for a command it would normally get, and is sent without it, for example without a web search.
  - Code: `ScreenComposerCoordinator.swift:216`, `ScreenComposerCoordinator.swift:217`, `ScreenComposerCoordinator.swift:198`, `AppShellView.swift:691`, `AppShellView.swift:693`, `AppShellView.swift:1700`, `ComposerSender.swift:331`

**Checked and ruled out**

- A queued message loses its turned-off commands: queueMessage stores them with the text.

**Why this rating:** It really happens, but it is small: it needs a held draft, a turned-off chip and a model without its own tools.

**Check:** Minor. onChange only sees the value before and after the turn.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testTypingOverASentDraftBringsBackItsRecognizedCommands - the sent-draft case; EnigmaTests/EnigmaMainWindowTests.swift: testADismissedRecognizedCommandStaysOffForTheQueuedMessage - the queue; EnigmaTests/EnigmaMainWindowTests.swift: testRestoreDraftBringsBackWhatANewChatClearedUntilTheNextSend - restoring, but not the chips

**Suggestion:** Store the draft as one value, struct Draft { text, dismissed }, and hold and restore it whole. Or clear dismissedInferences in the Restore draft button.

### F4-04 · An open menu and its list

**Bug** · EnigmaMenuPresenter, EnigmaMenu, ShellPresentation · distributed, optional-as-state, view-state, timing

One menu can be open per window. Its life is spread over the presenter (which menu, which lists are in the window, whose focus to hand back), the trigger, and for the model picker a Bool in the shell that a shortcut toggles.

**Kept in**

- `presentation` (`EnigmaControls.swift:1381`): the open menu, or nil
- `shownLists` (`EnigmaControls.swift:1394`): menus whose list is still in the window
- `focusReturns` (`EnigmaControls.swift:1395`): focus to hand back once a list has left
- `listFocusRequest` (`EnigmaControls.swift:1383`): asks the open list to take focus again
- `contentHeight` (`EnigmaControls.swift:1389`): measured rows of the open menu
- `focusReturnRequest` (`EnigmaControls.swift:1872`): asks the trigger to hand focus on
- `id` (`EnigmaControls.swift:1869`): which menu this trigger is
- `isPresented` (`EnigmaControls.swift:1857`): the outside switch for the picker
- `isModePalettePresented` (`ShellPresentation.swift:20`): the shell's copy of "the picker is open"

**States**

- Closed: presentation nil, no list shown
- Open: presentation.id is the trigger's id
- Closing: presentation nil, list still fading: id in shownLists, focus waiting in focusReturns

**Moves**

- Closed → Open: click, Space or Return on the trigger (`EnigmaControls.swift:2010`)
- Closed → Open: the picker shortcut sets the Bool (`EnigmaControls.swift:1936`)
- Open → Closing: Escape, a pick, or a click outside (`EnigmaControls.swift:1443`)
- Closing → Closed: the list left, focus is handed back (`EnigmaControls.swift:1461`)
- Open → Closed: the trigger was disabled (`EnigmaControls.swift:1942`)
- Open → Closed: the trigger went away (`EnigmaControls.swift:1946`)
- Open → Open: another trigger opens its menu over it (`EnigmaControls.swift:1402`)

**Wrong states that can happen**

- **The shell says the picker is open while another menu, or none, is open**
  - How: Open the picker with its shortcut. Then activate another trigger without the mouse, for example Save reply with VoiceOver. The backdrop stops only clicks, the page behind is not hidden from accessibility, and the trigger has its own accessibility action. present replaces the open menu and never runs the old onDismiss. That closure is the only thing that would set isModePalettePresented to false. The next press of the shortcut toggles it to false, setOpen(false) sees the menu is not open, and returns.
  - You would see: The character stays away from the window, and the next press of the picker shortcut does nothing. The one after that works. Hiding the window also clears it.
  - Code: `AppShellView.swift:573`, `EnigmaControls.swift:1531`, `EnigmaControls.swift:1926`, `SaveCards.swift:119`, `EnigmaControls.swift:2010`, `EnigmaControls.swift:1402`, `EnigmaControls.swift:1979`, `EnigmaControls.swift:1992`, `AppShellView.swift:488`

**Not settled by reading**

- The same menu opens again while its old list is still fading. shownLists is a Set, so the old list leaving can remove the new list's entry, and it runs the waiting focus return while the menu is open. Holding the picker shortcut toggles it at the key-repeat rate, and nothing ignores repeats. To settle: hold the shortcut, or toggle twice within 0.1 s, and log listAppeared, listDisappeared and the first responder. Effect if so: The picker would be open with the keyboard still in the message field.
- A row is picked twice while the list fades. After a pick the list keeps focus for its 0.1 s fade, and activateHighlighted does not ask whether the menu is still open. To settle: send two Return presses in a row and count the action. Effect if so: The action would run twice, such as two save panels.

**Checked and ruled out**

- One trigger closes another trigger's menu: dismiss and update compare the id.

**Why this rating:** The replaced picker leaves the shell's Bool wrong. It needs the keyboard or VoiceOver and costs one dead key press, so it is minor. The rest is careful but depends on the order of view callbacks.

**Check:** Minor. present() replaces without onDismiss (1402); needs VoiceOver or keyboard.

**Tests today:** EnigmaTests/EnigmaControlsTests.swift: testMenuChoicesMarkTheSelectionAndSetIt - one menu's dismissal leaves another open; EnigmaTests/EnigmaSettingsTests.swift: testPresenterKeepsAnOpenMenuInStepAndHandsFocusBack - update and focus return; no test presents over an open menu; EnigmaTests/EnigmaMainWindowTests.swift: testThePickerIsWorkedFromTheKeyboard - focus goes back to the field; EnigmaTests/EnigmaMainWindowTests.swift: testOpenMenuClosesWhenTheWelcomeDisablesTheWindow - disabled trigger

**Suggestion:** In present, first close what is open: if let current = presentation, current.id != presentation.id { current.onDismiss?() }. Give each opening its own UUID, so a fading list can never be mistaken for the new one.

### F4-05 · Which row is highlighted, and a pointer at rest

**Fragile** · EnigmaMenuList, EnigmaPickerList, EnigmaSlashSuggestions · view-state, derived-ladder

Four lists let the keyboard and the pointer both move a highlight. Rows can also move under a pointer that is not moving, so three of them remember where the pointer rested. The shared menu list does not.

**Kept in**

- `highlighted` (`EnigmaControls.swift:1659`): the row Return would pick, in every ordinary menu
- `highlighted` (`EnigmaModelPicker.swift:34`): the same in the model picker
- `restingPointer` (`EnigmaModelPicker.swift:40`): where the pointer was when the picker's rows moved
- `restingPointer` (`SlashCommandComposer.swift:116`): the same in the command list
- `selected` (`SlashCommandComposer.swift:181`): the row Return would pick, in the command list
- `restingPointer` (`MessagesCards.swift:152`): the same in the list of people to pick from

**States**

- Set by the keyboard: highlighted from onAppear or an arrow key
- Set by the pointer: highlighted from onHover
- Pointer at rest: mouseLocation == restingPointer, so hover is ignored

**Moves**

- Set by the pointer → Set by the keyboard: arrow key in a menu (`EnigmaControls.swift:1793`)
- Set by the keyboard → Set by the pointer: hover in a menu, always (`EnigmaControls.swift:1784`)
- Set by the keyboard → Pointer at rest: arrow key in the picker (`EnigmaModelPicker.swift:383`)
- Pointer at rest → Set by the pointer: the pointer really moves, in the picker (`EnigmaModelPicker.swift:330`)
- Pointer at rest → Set by the pointer: the pointer really moves, in the command list (`SlashCommandComposer.swift:152`)

**Wrong states that can happen**

- **The highlight is on a row that cannot be picked**
  - How: onHover sits outside the row's disabled modifier, so a greyed row can become highlighted. The fill is not drawn for it, and activateHighlighted looks only at rows that can be picked.
  - You would see: With the pointer over a greyed row no row looks chosen, and Return does nothing. Arrow keys then start again from an end.
  - Code: `EnigmaControls.swift:1782`, `EnigmaControls.swift:1784`, `EnigmaControls.swift:1774`, `EnigmaControls.swift:1806`, `EnigmaControls.swift:1792`

**Not settled by reading**

- In an ordinary menu, a still pointer takes the highlight from the keyboard. EnigmaMenuList takes every hover. It scrolls on each arrow key, so rows can slide under a still pointer, and a menu opened with Space can appear under it. The other lists guard against exactly this. What is not proved is that SwiftUI reports a hover when the row moves and the pointer does not. To settle: open a long menu, rest the pointer on it, and press the down arrow past the last visible row. Effect if so: The highlight would jump back to the row under the pointer, and Return would pick that one.

**Why this rating:** The rule about a resting pointer is written out in three places and missing from the fourth, so each list behaves a little differently.

**Check:** Hover-under-still-pointer not proven for the shared list, but three sister lists carry the guard.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testThePickerIsWorkedFromTheKeyboard - keys in the picker, no pointer

**Suggestion:** One small type used by every list: struct ListHighlight { var row; private var resting: CGPoint; mutating func rowsMoved(); mutating func hover(_ row) }.

### F4-07 · What Escape closes

**Fragile** · SpotlightPanel, EnigmaEscapeDismissal, EnigmaMenuPresenter, SlashCommandTextView · derived-ladder, distributed, optional-as-state

Escape should close the newest open thing and hide the window only when nothing is open. No one value says what is open. It is worked out in turn by the text view, the panel, the menu presenter, and a global list of "things Escape closes".

**Kept in**

- `dismiss` (`EnigmaControls.swift:1579`): what Escape would do for this view; nil once used
- `isQuestion` (`EnigmaControls.swift:1580`): questions go before what holds them
- `order` (`EnigmaControls.swift:1581`): which opened last
- `window` (`EnigmaControls.swift:1578`): whose Escape it answers
- `isFiltering` (`EnigmaControls.swift:1387`): Escape clears the picker's query first
- `commands` (`SlashCommandComposer.swift:180`): an open command list takes Escape first
- `isSelectionDetailsPresented` (`ShellPresentation.swift:17`): the compact panel's details

**States**

- Command list open: commands not empty and the field has focus
- Menu open: a presenter in this window has a presentation
- Question or details open: an EnigmaEscapeDismissal in this window has dismiss set
- Nothing open: none of these

**Moves**

- Command list open → Nothing open: Escape in the text view (`SlashCommandComposer.swift:254`)
- Menu open → Nothing open: Escape closes the menu, or clears the query first (`EnigmaControls.swift:1421`)
- Question or details open → Nothing open: Escape runs its safe answer (`EnigmaControls.swift:1600`)
- Nothing open → Question or details open: a card or the details appear (`EnigmaControls.swift:1621`)
- Nothing open → Nothing open: Escape hides the window (`SpotlightPanelController.swift:935`)

**Not settled by reading**

- A card or the details are on screen, but their Escape is used up. dismiss is set only in onAppear and cleared when used. If SwiftUI keeps the same view, as when the details are reopened during their fade, onAppear may not run again. To settle: press Escape on the details, click the button again at once, and press Escape. Effect if so: Escape would hide the whole window instead of closing the details.
- Escape while an input method is composing hides the window. sendEvent leaves Escape to an editable text view, so the input method should get it first. But performKeyEquivalent does not ask about marked text: with no command list it goes straight to handleEscape. To settle: whether AppKit calls performKeyEquivalent for a plain Escape before keyDown. Try Escape while composing Japanese in the field. Effect if so: The window would hide while the person only meant to cancel the composition.

**Checked and ruled out**

- Escape answers a question with nothing: Every EnigmaAskCard in the app passes a safe answer.

**Why this rating:** It works today because each new thing remembers to register, and because onAppear and onDisappear pair up. A new overlay that forgets lets Escape hide the window.

**Check:** Two hand checks left: Escape while composing Japanese; reopening details during the fade.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testEscapeKeyPressClosesTheMenuAndCommandListBeforeHidingThePanel - menu, list, window; EnigmaTests/EnigmaMainWindowTests.swift: testEscapeHidesThePanelWhateverHasFocus - nothing open; EnigmaTests/EnigmaCompactPanelTests.swift: testAQuestionInTheDetailsTakesEscapeFirstAndGoesWithThem - question before details; EnigmaTests/EnigmaCompactPanelTests.swift: testEscapeClosesTheDetailsFirstAndThePanelStays - details

**Suggestion:** Keep one ordered stack per window of what Escape closes, with menus and the command list pushed on it too. In performKeyEquivalent, return super when the editor has marked text.

### F4-08 · Keyboard focus of the message field

**Fragile** · CommandTextEditor, ShellPresentation · distributed, timing, view-state

SwiftUI's isComposerFocused and AppKit's first responder both say whether the field has focus. Each is copied to the other a turn later, so for a moment they disagree, and which one wins depends on what runs first.

**Kept in**

- `isComposerFocused` (`ShellPresentation.swift:24`): what the app wants, and what it believes
- `isFocused` (`SlashCommandComposer.swift:466`): the field's binding to it
- `focusChanged` (`SlashCommandComposer.swift:271`): reports the real focus a turn later

**States**

- Unfocused: both false
- Focused: both true
- Focus wanted: binding true, the field is not first responder
- Focus not reported yet: the field is first responder, binding still false

**Moves**

- Unfocused → Focus not reported yet: click in the field (`SlashCommandComposer.swift:403`)
- Focus not reported yet → Focused: the report arrives (`SlashCommandComposer.swift:526`)
- Unfocused → Focus wanted: the app asks for focus (`SlashCommandComposer.swift:550`)
- Focus wanted → Focused: a turn later (`SlashCommandComposer.swift:553`)
- Focused → Unfocused: another view takes focus (`SlashCommandComposer.swift:410`)
- Focused → Unfocused: the app lets go (`SlashCommandComposer.swift:556`)

**Not settled by reading**

- The field is first responder but the binding is still false when the view updates. updateNSView then takes the focus away at 556. The two late reports run in order, true and then false, so it can stay unfocused. The comment on ComposerDrops says this happened when the field updated too often. During a reply the window updates many times a second. To settle: whether a view update can run between becomeFirstResponder and the queued report. Click into the field repeatedly during a streaming reply with a log at 556. Effect if so: A click in the field would not take, and typed keys would be lost.

**Checked and ruled out**

- Focus is wanted while the field is disabled: The request needs isEnabled, and the late step checks isEditable again.

**Why this rating:** It works because updates in that gap are kept rare on purpose, by making ComposerDrops always equal. A new changing input to the field could bring the fault back.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testComposerKeepsFocusDuringAReplyItCanQueueFrom - the wanted value only; EnigmaTests/AppShellStateTests.swift: testFocusElsewhereMeansAnotherFieldBesideTheComposer - the check for another field; EnigmaTests/EnigmaMainWindowTests.swift: testAReplyEndingLeavesTheFieldBeingTypedInFocused - another field keeps focus

**Suggestion:** Have the coordinator remember the last value the app asked for, and take focus away only when the binding went from true to false, not whenever it is false.

### F4-12 · What the composer lets you do now

**Fragile** · AppShellView, ComposerSender, ComposerSubmission · derived-ladder

May I type, send, queue, attach, or try again? Each answer is worked out from the same facts (reply running, capture, file picker, open question, model work) in its own property, with its own subset.

**Kept in**

- `composerCanType` (`AppShellView.swift:1459`): the window's field takes typing
- `composerIsEnabled` (`AppShellView.swift:1452`): the panel's field takes typing
- `canSendDraft` (`AppShellView.swift:1469`): Send is on
- `canAttach` (`AppShellView.swift:1648`): drops and pastes are taken
- `isAttachDisabled` (`AppShellView.swift:1078`): the Attach button is off
- `canAnswerFailure` (`AppShellView.swift:308`): a failure's answers are on
- `canRegenerate` (`AppShellView.swift:1572`): regenerate is on
- `queuesDraft` (`ComposerSender.swift:300`): Send queues instead
- `canQueueDraft` (`ComposerSender.swift:306`): this draft may be queued
- `canSubmit` (`ComposerSender.swift:356`): the mode has something to answer with

**States**

- Ready: nothing running
- Replying: activeRequest set: type and queue only
- Capturing or reading: screen.isBusy: nothing may start
- Asked first: asksBeforeSending: the field is held
- Model at work: modelOperation blocks the chat

**Moves**

- Ready → Replying: Send (`ComposerSender.swift:102`)
- Ready → Capturing or reading: /screen, a drop or a paste (`ComposerSender.swift:95`)
- Ready → Asked first: the cloud notice about Messages (`ComposerSender.swift:184`)
- Replying → Ready: the request ends (`AppShellView.swift:753`)

**Wrong states that can happen**

- **Attach looks on, but does nothing**
  - How: While a picture is captured or read, screen.isBusy is true. isAttachDisabled leaves it out, so the button is on. activateFileMode checks it and returns without a word. A drop at the same moment says "Wait for Enigma to finish".
  - You would see: A click on + does nothing for up to about 3 seconds.
  - Code: `AppShellView.swift:1078`, `EnigmaComposer.swift:112`, `AppShellView.swift:1079`, `AppShellView.swift:1636`, `AppShellView.swift:309`

**Checked and ruled out**

- Return starts a second request during a reply: submitDraft queues or returns, whatever the buttons show.

**Why this rating:** Every new reason to wait has to be added to about nine places, and one is already missing from the Attach button. The harm today is one dead click.

**Check:** isAttachDisabled (1078) lacks screen.isBusy; activateFileMode (1636) returns silently.

**Tests today:** EnigmaTests/UnshownShellTests.swift: testWhatHoldsTheFieldAndAttaching - the field and drops; EnigmaTests/AppShellStateTests.swift: testNothingIsSentWithoutAPromptOrAReadyModel - submission rules; EnigmaTests/MessageQueueTests.swift: testOnlyTextBelowTheCapCanBeQueuedAndNeverACapture - queue rules

**Suggestion:** Work out one value first: enum ComposerHold { case none, replying, capturing, picking, asking, modelBusy }. Then each control is a one-line question about it.

### F4-13 · Asking before a picture goes to the cloud

**Fragile** · ComposerSender, AppShellView · optional-as-state, distributed

Whether the sheet is open is an optional in the shell. The sheet hangs on the picture's card, and the answer counts only if the picture, provider and mode are still the same.

**Kept in**

- `screenUploadConsent` (`AppShellView.swift:37`): the open question, or nil
- `attachment` (`ScreenComposerCoordinator.swift:11`): the picture; its card holds the sheet
- `selectedMode` (`ShellPresentation.swift:19`): the answer is void in Local

**States**

- Not asked: screenUploadConsent nil
- Asking: screenUploadConsent set and the card on screen

**Moves**

- Not asked → Asking: a send that needs permission (`ComposerSender.swift:366`)
- Asking → Not asked: either answer (`ComposerSender.swift:371`)
- Not asked → Not asked: Allow sends again after the check (`ComposerSender.swift:378`)

**Not settled by reading**

- The question is still set after its card has gone. With the sheet open, New chat in the menu bar or the selection shortcut empties the composer. Neither checks for an open sheet. The card that holds the sheet goes away, and no code sets the optional to nil. What is not known is whether SwiftUI does it when the view holding the sheet is removed. To settle: open the sheet, post newChatRequested, and read the value. Effect if so: If it stays set, a send from the panel that fails would show nothing (254), and the next picture's card would open with the old question.

**Checked and ruled out**

- An answer about one picture lets another go: The answer checks the picture, the provider and the mode, and the send then checks again.

**Why this rating:** The answer itself is well guarded. The open question depends on a view staying on screen to be cleared.

**Tests today:** EnigmaTests/ComposerSenderTests.swift: testAPictureWaitsForTheAnswerAboutUploads - both answers; EnigmaTests/ComposerSenderTests.swift: testAnswerAboutUploadsNeverCoversAnotherPictureOrProvider - changed picture or provider; EnigmaTests/ComposerSenderTests.swift: testTheAnswerAboutUploadsKeepsHowTheDraftIsRead - sending again

**Suggestion:** Clear it where the picture goes: .onChange(of: screen.attachment?.id) { screenUploadConsent = nil }. Or hang the sheet on the window, not the card.

### F4-06 · Typing in the model picker

**Tidy** · EnigmaPickerList, EnigmaMenuPresenter · view-state, parser-mode, distributed

The picker is a list and a search field at once. An empty query means digits pick a mode, Space picks a row and Escape closes. With something typed, the same keys search or clear. The presenter keeps its own copy of "something is typed" for Escape.

**Kept in**

- `query` (`EnigmaModelPicker.swift:33`): what was typed; empty means choosing
- `highlighted` (`EnigmaModelPicker.swift:34`): the row Return picks
- `modelsHeight` (`EnigmaModelPicker.swift:36`): kept as it was while filtering
- `isFiltering` (`EnigmaControls.swift:1387`): the presenter's copy of "query is not empty"
- `clearRequest` (`EnigmaControls.swift:1385`): Escape's request to clear the query

**States**

- Choosing: query empty, isFiltering false
- Searching: query not empty, isFiltering true

**Moves**

- Choosing → Searching: a letter, in a later turn (`EnigmaModelPicker.swift:374`)
- Searching → Choosing: the last letter is deleted (`EnigmaModelPicker.swift:361`)
- Searching → Choosing: Escape, through the presenter (`EnigmaModelPicker.swift:131`)
- Choosing → Choosing: a digit picks a mode and closes (`EnigmaModelPicker.swift:368`)

**Not settled by reading**

- A digit meant for the search picks a mode. type() reads query at once, but the letter before it is added in a Task. If two key presses are handled before that Task runs, "o" then "1" finds an empty query and picks the first mode. To settle: whether AppKit can hand over two waiting key events with no main-queue turn between them, for example after a stall. Effect if so: Typing "o1" quickly on a busy Mac would switch to Auto and close the picker.

**Checked and ruled out**

- isFiltering disagrees with query: setQuery changes both together, and present resets the copy for a new list.

**Why this rating:** Small and in one view, apart from the presenter's copy.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testThePickerIsWorkedFromTheKeyboard - typing, deleting, Escape and digits, one at a time; EnigmaTests/EnigmaMainWindowTests.swift: testThePickerFiltersByModelAndHeading - matching

**Suggestion:** Decide inside the Task: Task { handle(text) }, where handle reads query. Then the order of keys is the order of decisions.

### F4-09 · The slash-command list

**Tidy** · CommandCompletionModel · flag-cluster, derived-ladder

The list is open when commands is not empty. Which part of the draft it is about is in active, and whether it shows also depends on focus and on the field being enabled.

**Kept in**

- `commands` (`SlashCommandComposer.swift:180`): the matching commands; empty means closed
- `active` (`SlashCommandComposer.swift:185`): the token being completed
- `selected` (`SlashCommandComposer.swift:181`): the highlighted row
- `availableCommands` (`SlashCommandComposer.swift:184`): what may be offered now

**States**

- Closed: commands empty, active nil
- Open: commands not empty, active set, field focused and enabled
- Open but hidden: commands not empty, field unfocused or disabled

**Moves**

- Closed → Open: typing or moving the caret into a token (`SlashCommandComposer.swift:194`)
- Open → Closed: Escape (`SlashCommandComposer.swift:254`)
- Open → Closed: Tab, Return or a click completes it (`SlashCommandComposer.swift:225`)
- Open → Closed: the field loses focus, a turn later (`SlashCommandComposer.swift:413`)
- Closed → Open but hidden: the draft or the offered commands change while unfocused (`SlashCommandComposer.swift:523`)

**Wrong states that can happen**

- **Escape closed the list, and it opens again for the same word**
  - How: Escape is not remembered. Any caret move or letter calls refresh, which opens it again while the caret is in the token.
  - You would see: After Escape, an arrow key inside "/se" brings the list back. Most people would accept that.
  - Code: `SlashCommandComposer.swift:254`, `SlashCommandComposer.swift:588`, `SlashCommandComposer.swift:194`

**Checked and ruled out**

- selected is past the end of commands when Return is pressed: refresh resets selected whenever the completion changes, and handle returns first when commands is empty. Hover sets an index from the same list.
- A command is completed into text that has changed: accept works the completion out again and compares.

**Why this rating:** All changes go through one small class, and every use checks again. An enum would only read better.

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testKeyboardCompletionDismissalAndNewlines - keys and Escape; EnigmaTests/ScreenCaptureTests.swift: testCompletionUsesCaretAndReplacesWholeToken - completing; EnigmaTests/ScreenCaptureTests.swift: testRemovingSearchAvailabilityRejectsStaleCompletion - offered commands change

**Suggestion:** enum List { case closed; case open(SlashCommand.Completion, selected: Int) }, with commands worked out from it.

### F4-10 · Draft text, composed text and undo in the message field

**Tidy** · SlashCommandTextView, CommandTextEditor · call-order, optional-as-state

The text view can hold finished text, text an input method is still composing, or a grey suggestion nobody typed. The draft leaves the suggestion out. Replacing the draft from outside is only safe with the delegate off and undo cleared.

**Kept in**

- `suggestion` (`SlashCommandComposer.swift:354`): the part that is only a suggestion
- `compositionChanged` (`SlashCommandComposer.swift:273`): reports composed text; off while replacing
- `undo` (`SlashCommandComposer.swift:566`): the field's own undo steps
- `rejectsEdits` (`SlashCommandComposer.swift:564`): the tour's field takes keys but no edits

**States**

- Plain: no marked text
- Composing: marked text, suggestion nil
- Suggesting: marked text, suggestion set
- Being replaced: delegate nil, compositionChanged nil, allowsUndo false

**Moves**

- Plain → Composing: an input method starts (`SlashCommandComposer.swift:341`)
- Composing → Suggesting: AppKit tags part of it as a suggestion (`SlashCommandComposer.swift:346`)
- Composing → Being replaced: the app sets another draft (`SlashCommandComposer.swift:543`)
- Being replaced → Plain: the delegate is put back (`SlashCommandComposer.swift:546`)

**Checked and ruled out**

- replaceDraft runs with the delegate still set: Its one caller clears the delegate just before. Nothing in replaceDraft itself makes sure of that.
- A suggestion range outlives its marked text: draft uses it only while there is marked text and only if it fits.

**Why this rating:** Correct and well tested, but the safe order is known only to the one caller.

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testTextBeingComposedIsPartOfTheDraft - composing, then a replaced draft; EnigmaTests/ScreenCaptureTests.swift: testASuggestionIsNotPartOfTheDraft - suggestion; EnigmaTests/ScreenCaptureTests.swift: testUndoAfterTheAppRewritesTheDraft - undo

**Suggestion:** Move "delegate = nil … delegate = old" into replaceDraft, so it cannot be called wrongly.

### F4-11 · A file dragged over the composer

**Tidy** · AppShellView, SlashCommandTextView · distributed

One Bool lights the edge while a drag could be dropped. Two drop targets write it: SwiftUI's for the window, and the text view's own.

**Kept in**

- `isDropTargeted` (`AppShellView.swift:31`): the edge is lit
- `dropTargetChanged` (`SlashCommandComposer.swift:282`): the text view's way to set it
- `canAttach` (`SlashCommandComposer.swift:275`): whether a drop would be taken now

**States**

- No drag: isDropTargeted false
- Over a target: isDropTargeted true

**Moves**

- No drag → Over a target: the drag enters the field (`SlashCommandComposer.swift:306`)
- No drag → Over a target: the drag enters the window (`AppShellView.swift:738`)
- Over a target → No drag: it leaves the field (`SlashCommandComposer.swift:317`)
- Over a target → No drag: it ends or is refused (`SlashCommandComposer.swift:328`)

**Wrong states that can happen**

- **The edge is lit but a drop would be refused, or the other way round**
  - How: The light is set only on entering. draggingUpdated asks canAttach again but changes only the pointer. So if a reply starts or ends while the file is held over the field, the two differ until the drag leaves.
  - You would see: The edge and the pointer badge disagree for a moment. Nothing is attached wrongly.
  - Code: `SlashCommandComposer.swift:306`, `SlashCommandComposer.swift:312`, `SlashCommandComposer.swift:313`

**Checked and ruled out**

- The edge stays lit after the drag is over: Leaving, dropping and ending each clear it.

**Why this rating:** Only looks are affected, and only when the chat changes during a drag.

**Tests today:** EnigmaTests/UnshownShellTests.swift: testWhatHoldsTheFieldAndAttaching - when attaching is allowed; no test drags

**Suggestion:** In draggingUpdated call dropTargetChanged with the answer it is about to return.

### F4-14 · When a question card's Allow wakes up

**Tidy** · EnigmaAnswerRow, CardOpening · timing, distributed

A card's allowing answers are off for its first half second, so a double-click on one card cannot answer the next. The view counts it in isAwake, and the coordinators count it again in CardOpening. A new card only sleeps if SwiftUI sees it as a new view.

**Kept in**

- `isAwake` (`EnigmaAskCard.swift:117`): allowing counts on this card
- `openedAt` (`ToolPermissionCoordinator.swift:178`): when the coordinator's question opened
- `confirmationID` (`FileModeCoordinator.swift:75`): which file question it is; not used by the view

**States**

- Asleep: isAwake false
- Awake: isAwake true

**Moves**

- Asleep → Awake: half a second after it appears (`EnigmaAskCard.swift:133`)
- Awake → Asleep: another card appears with a new id (`AppShellView.swift:253`)

**Not settled by reading**

- A new question opens on a card that is already awake. Every card uses its request's id except the file one, which uses the path. Two questions about the same path, such as changing and then deleting it, have the same id. If the second comes during the first card's 0.12 s fade, SwiftUI may keep the view and its isAwake. To settle: ask twice for one path with nothing between, and look at the button. Effect if so: Allow would look ready at once, but the coordinator still refuses it for half a second, so nothing is approved by accident. Escape might hide the window (see F4-07).

**Checked and ruled out**

- A double-click approves the next card: Coordinators that grant something check the time themselves.

**Why this rating:** The part that matters is checked twice. The path used as an id is the odd one out.

**Tests today:** EnigmaTests/ToolPermissionTests.swift: testAGrantRightAfterACardOpensIsIgnoredButADeclineCounts - the coordinator's delay; EnigmaTests/FileModeUITests.swift: testAClickMeantForOneFilesCardNeverApprovesTheNext - two file questions; the view's own delay is zero in tests, so isAwake is never tested

**Suggestion:** Expose confirmationID and use .id(files.confirmationID) in AppShellView, as the other cards do.

### F4-15 · Dragging the window by its background

**Leave as is** · EnigmaWindowDragArea.DragView · optional-as-state, flag-cluster

A press is remembered in start, and hasMoved turns it into a drag. The panel hears about the beginning and the end by notification.

**Kept in**

- `start` (`EnigmaControls.swift:235`): where the press began, or nil
- `hasMoved` (`EnigmaControls.swift:236`): the press became a drag

**States**

- Idle: start nil
- Pressed: start set, hasMoved false
- Dragging: start set, hasMoved true

**Moves**

- Idle → Pressed: mouse down (`EnigmaControls.swift:244`)
- Pressed → Dragging: the pointer moved; Began is posted (`EnigmaControls.swift:255`)
- Dragging → Idle: mouse up; Ended is posted (`EnigmaControls.swift:271`)
- Pressed → Idle: mouse up without moving (`EnigmaControls.swift:270`)

**Not settled by reading**

- Began was posted and Ended never is. mouseUp returns early if the view has no window, as when the panel turns into the window during a drag. To settle: whether the view can leave its window with the button down. Effect if so: The panel would keep its old resting place and jump back at its next change of height. The next press resets the rest.

**Why this rating:** Three short methods in one private class, and a new press always starts clean. Began only finishes a running move, so nothing is held between the two.

**Tests today:** EnigmaTests/EnigmaCompactPanelTests.swift: testDraggedPanelKeepsItsPlaceThroughAutomaticResizing - Began and Ended; EnigmaTests/EnigmaCompactPanelTests.swift: testMainWindowMovesWhenDraggedByItsBackground - dragging; EnigmaTests/EnigmaCompactPanelTests.swift: testClickingTheBackgroundDoesNotMoveOrResetThePanel - a press only

**Suggestion:** Fine as it is. If touched: enum Drag { case idle, pressed(start), moving(start) }.

### F4-16 · The composer moving between the page and the chat

**Leave as is** · EnigmaMainColumn · view-state

docked copies isEmpty so that the move can be animated. For one update the two differ. The measured heights feed the layout.

**Kept in**

- `docked` (`EnigmaMainPage.swift:55`): the composer is at the bottom
- `infoHeight` (`EnigmaMainPage.swift:56`): measured greeting
- `composerHeight` (`EnigmaMainPage.swift:57`): measured composer
- `accessoriesHeight` (`EnigmaMainPage.swift:58`): measured notices and cards

**States**

- On the page: docked false
- Docked: docked true

**Moves**

- On the page → Docked: the chat has something in it (`EnigmaMainPage.swift:116`)
- Docked → On the page: a new chat (`EnigmaMainPage.swift:144`)
- On the page → Docked: the view appears with a chat (`EnigmaMainPage.swift:117`)

**Checked and ruled out**

- docked disagrees with isEmpty for longer than one update: onChange follows every change, and onAppear corrects one that was missed.

**Why this rating:** One copy, kept right in two lines, and it is needed for the animation.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testMainPageDropsExamplesThenTheCharacterAsTheWindowShrinks - the layout rules; EnigmaTests/EnigmaMainWindowTests.swift: testFrameFitsTheMinimumAndDefaultPanelWithAndWithoutTheSidebar - both places

**Suggestion:** Fine as it is.

### F4-17 · How tall the compact panel asks to be

**Leave as is** · EnigmaCompactPanel, EnigmaCompactSelectionLine · view-state, optional-as-state, derived-ladder

The panel reports its height, the part that is only for an open list or menu, and its height at rest. "Open" is told from .zero frames and from an opened selection's id.

**Kept in**

- `suggestions` (`EnigmaCompactPanel.swift:37`): the command list's frame; .zero means closed
- `input` (`EnigmaCompactPanel.swift:38`): the input row's frame
- `selectionHeight` (`EnigmaCompactPanel.swift:39`): the first line's height
- `detailsHeight` (`EnigmaCompactPanel.swift:40`): the open details
- `openedSelectionHeight` (`EnigmaCompactPanel.swift:42`): what an opened selection adds
- `openedID` (`EnigmaCompactPanel.swift:145`): which selection is opened
- `height` (`EnigmaCompactPanel.swift:146`): the line's height now
- `closedHeight` (`EnigmaCompactPanel.swift:148`): its height when closed

**States**

- At rest: suggestions .zero, menu closed, details 0, nothing opened
- Making room: a list or menu is open
- Details open: detailsHeight above 0
- Selection opened: openedID is an attached context

**Moves**

- At rest → Making room: the command list opens (`EnigmaCompactPanel.swift:102`)
- At rest → Details open: the details appear (`EnigmaCompactPanel.swift:87`)
- At rest → Selection opened: click the selection (`EnigmaCompactPanel.swift:197`)
- Selection opened → At rest: click it again (`EnigmaCompactPanel.swift:197`)

**Checked and ruled out**

- closedHeight is out of date while a selection is opened: It would need a second selection to come or go meanwhile. attachedContexts holds one at most.
- The next panel opens at the height of an opened selection: What it adds is taken off the height at rest.

**Why this rating:** Everything is measured again on each layout, and the one assumption (a single selection) holds.

**Tests today:** EnigmaTests/EnigmaCompactPanelTests.swift: testHeightIsReportedAndMakesRoomForTheDetailsCommandsAndMenu - rooms; EnigmaTests/EnigmaCompactPanelTests.swift: testAnOpenedSelectionDoesNotMakeTheNextPanelTaller - opened selection; EnigmaTests/EnigmaCompactPanelTests.swift: testLowOnTheScreenListsOpenAboveAndThePanelReturnsToItsPlace - lists above

**Suggestion:** Fine as it is.
