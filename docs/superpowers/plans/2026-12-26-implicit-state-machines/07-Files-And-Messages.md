# Files, saving, iMessage

22 state machines: 3 with a bug, 7 fragile, 5 to tidy, 7 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F7-11](#f7-11--a-saved-files-card-from-saved-to-undone) A saved file's card, from saved to undone (bug)
- [F7-17](#f7-17--one-imessage-from-asked-to-sent) One iMessage, from asked to sent (bug)
- [F7-22](#f7-22--the-file-problem-line-shared-by-the-composer-and-settings) The file problem line, shared by the composer and Settings (bug)
- [F7-01](#f7-01--a-file-task-from-send-to-finished) A file task, from Send to finished (fragile)
- [F7-03](#f7-03--a-protected-edit-handed-over-to-codex) A protected edit handed over to Codex (fragile)
- [F7-05](#f7-05--the-list-of-saved-changes-and-what-a-temporary-chat-leaves-behind) The list of saved changes, and what a temporary chat leaves behind (fragile)
- [F7-07](#f7-07--one-edit-check-ask-record-write-roll-back) One edit: check, ask, record, write, roll back (fragile)
- [F7-08](#f7-08--what-the-model-has-read-so-that-it-may-write-it) What the model has read, so that it may write it (fragile)
- [F7-14](#f7-14--the-two-messages-questions-whom-do-you-mean-and-may-i-send-this) The two Messages questions: whom do you mean, and may I send this (fragile)
- [F7-18](#f7-18--the-local-file-tasks-loop) The local file task's loop (fragile)
- [F7-04](#f7-04--the-question-before-deleting-a-file-or-changing-a-settings-file) The question before deleting a file or changing a settings file (tidy)
- [F7-09](#f7-09--this-save-made-the-folder-passed-through-a-variable) "This save made the folder", passed through a variable (tidy)
- [F7-15](#f7-15--the-one-time-notice-before-messages-go-to-a-cloud-company) The one-time notice before Messages go to a cloud company (tidy)
- [F7-16](#f7-16--the-messages-problem-line-a-hint-or-a-real-problem-told-apart-by-its-words) The Messages problem line: a hint or a real problem, told apart by its words (tidy)
- [F7-19](#f7-19--installing-the-engine-for-imported-models) Installing the engine for imported models (tidy)
- [F7-02](#f7-02--choosing-and-attaching-files) Choosing and attaching files (leave as is)
- [F7-06](#f7-06--a-tasks-record-on-disk) A task's record on disk (leave as is)
- [F7-10](#f7-10--the-question-before-a-model-creates-a-protected-file) The question before a model creates a protected file (leave as is)
- [F7-12](#f7-12--where-saved-files-go) Where saved files go (leave as is)
- [F7-13](#f7-13--the-save-code-button-and-its-check-mark) The Save code button and its check mark (leave as is)
- [F7-20](#f7-20--reading-a-local-models-streamed-answer) Reading a local model's streamed answer (leave as is)
- [F7-21](#f7-21--the-highlighted-row-in-the-which-one-do-you-mean-card) The highlighted row in the "Which one do you mean?" card (leave as is)

### F7-11 · A saved file's card, from saved to undone

**Bug** · SaveCard, changed by the ChatViewModel extension in SaveService.swift · distributed, flag-cluster, optional-as-state

The card under a reply says what happened to a file: saved, failed, removed or restored. No field says which. It has to be read from the title text, the buttons left, and two optionals. The file's real state is in the coordinator's list of changes, which the card never watches.

**Kept in**

- `title` (`SaveCards.swift:12`): "Saved X", "Removed X" or "Restored the earlier X"
- `details` (`SaveCards.swift:14`): where, and any problem
- `actions` (`SaveCards.swift:15`): the buttons left; none after an Undo
- `file` (`SaveCards.swift:16`): the saved file; still set after an Undo
- `failed` (`SaveCards.swift:18`): the save to try again
- `changes` (`FileModeCoordinator.swift:44`): whether the save can still be undone
- `saveCards` (`ChatDomain.swift:142`): the reply's cards, for this session only
- `pendingSaveCards` (`ChatViewModel.swift:549`): cards made before their reply is in the chat

**States**

- No card: nothing saved yet
- Saved: file set, actions has Undo, its record is in changes
- Undone: file set, actions empty, title "Removed" or "Restored"
- Undo failed: file set, actions has Undo, a problem in details
- Copies gone: file set, no Undo, "already undone" in details
- Failed: failed set, file nil
- Failed, another folder may help: failed set, actions == [.chooseFolder]

**Moves**

- No card → Saved: a save works (`SaveService.swift:423`)
- No card → Failed: a save fails (`SaveService.swift:426`)
- Saved → Undone: Undo on the card (`SaveService.swift:399`)
- Saved → Undo failed: Undo on the card, but the file has changed (`SaveService.swift:395`)
- Saved → Copies gone: Undo on the card after it was undone somewhere else (`SaveService.swift:404`)
- Failed, another folder may help → Saved: Choose Folder (`SaveService.swift:384`)
- No card → Failed, another folder may help: the folder was refused (`SaveCards.swift:31`)

**Wrong states that can happen**

- **The file was removed with Undo above the composer or in Settings, and the card still says "Saved"**
  - How: Each save is listed as a change of this chat (FileModeCoordinator 203), so the line above the composer offers Undo for it (FileCards 119). docs/Saving-Files.md 21 sends people there. That Undo removes the file and the change (248) and tells no card. The card keeps "Saved X" with Open, Show in Finder and Undo. Only a click on its own Undo corrects it, and then only partly (SaveService 403-405).
  - You would see: The card says "Saved Cats.docx" for a file that is no longer there. Open and Show in Finder have nothing to open.
  - Code: `SaveService.swift:268`, `FileModeCoordinator.swift:203`, `FileCards.swift:119`, `FileModeCoordinator.swift:248`, `SaveCards.swift:21`, `SaveCards.swift:23`, `SaveService.swift:403`, `Saving-Files.md:21`
- **The reply is saved as "Saved X in Y." after the file was undone**
  - How: A model saves a file (423). While the reply still runs, the person clicks Undo on its card. That is allowed: the button is only off while a file task runs (AppShellView 1508), and a save does not count as one. The undone card keeps its file (391, 399-401). The reply then ends without text, and nameSavedFiles() counts every card that has a file (1710), so it writes "Saved X in Y." as the reply and saves the chat (1712-1713).
  - You would see: The chat says a file was saved that is gone. After a restart the card is gone too, so only the false sentence is left, and later requests give it to the model.
  - Code: `SaveService.swift:423`, `AppShellView.swift:1508`, `SaveService.swift:391`, `SaveService.swift:399`, `SaveService.swift:407`, `ChatViewModel.swift:3164`, `ChatViewModel.swift:1710`, `ChatViewModel.swift:1712`, `ChatViewModel.swift:1713`

**Checked and ruled out**

- A card for a reply that is not in the chat yet is lost: It waits in pendingSaveCards and is put on the reply when it lands.

**Why this rating:** Undo has three places in the app, and only one of them updates the card. The first case takes two ordinary clicks. The second one needs an Undo in the few seconds before a silent reply ends, but it leaves a false sentence in the saved chat.

**Check:** FileModeCoordinator 237-255 removes the change and tells no card; FileCards 119 and Settings both call it. nameSavedFiles (1710) counts an undone card because it keeps its file. First case is two ordinary clicks.

**Reproduced:** yes. The file was gone, and the card still said "Saved calc.py" with Open, Show in Finder and Undo.

**Tests today:** EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testUndoRemovesTheFileAndTheCardsButtons - Undo on the card; EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testUndoOfAChangedFileKeepsItAndSaysWhyOnTheCard - an Undo that is refused; EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testDeniedAccessOffersAnotherFolderAndRetriesThere - Choose Folder; EnigmaTests/SaveServiceTests.swift: testAReplyThatOnlySavedAFileIsStillInTheNextRequest - the "Saved X in Y." text; EnigmaTests/SaveServiceTests.swift: testStopJustAfterARegeneratedSaveRestoresTheEarlierFile - Stop just after a save

**Suggestion:** enum State { case saved(SavedFile), undone(SavedFile), copiesGone(SavedFile), failed(SaveRequest, offersFolder: Bool) }, with title and buttons worked out from it. Move a card to .undone wherever its record leaves files.changes through an Undo, not only in its own button. nameSavedFiles() should count only .saved. Neither wrong case has a test.

### F7-17 · One iMessage, from asked to sent

**Bug** · MessagesTools and ChatViewModel · distributed, leaky-enum, persisted

Asked, approved, going out, and then sent, unclear or failed. Four places keep a part of it: the request's ledger (may it be sent again), the receipt on the reply (what the person sees), the question's turn kind (may it be edited or regenerated), and an ID that says the request has sent something. The last two are set when the person clicks Send, not when anything was sent.

**Kept in**

- `outcome` (`MessagesTools.swift:64`): what the receipt shows
- `sent` (`MessagesTools.swift:79`): sends claimed in this request
- `answers` (`MessagesTools.swift:93`): who a name meant, in this request
- `messageReceipts` (`ChatDomain.swift:140`): the reply's receipts, for this session only
- `turnKind` (`ChatDomain.swift:146`): .messages locks the question and warns about earlier edits
- `approvedSendRequestID` (`ChatViewModel.swift:1589`): the request sent something, so an empty reply is fine

**States**

- Asked: the card is open; nothing claimed
- Declined: outcome .declined
- Going out: claimed, outcome .sending
- Sent: claimed, outcome .sent or .handedOver
- Unclear: claimed, outcome .uncertain
- Failed: released, outcome .failed, or no receipt when macOS refused
- Repeat: outcome .duplicate

**Moves**

- Asked → Declined: Don't send (`MessagesTools.swift:511`)
- Asked → Going out: Send: the question is marked first (`ChatViewModel.swift:1601`)
- Going out → Going out: the send is claimed and shown (`MessagesTools.swift:518`)
- Going out → Sent: Messages took it (`MessagesTools.swift:540`)
- Going out → Unclear: no answer in time, or stopped midway (`MessagesTools.swift:527`)
- Going out → Failed: it certainly was not sent: the claim is released (`MessagesTools.swift:529`)
- Sent → Repeat: the model asks for the same text to the same person again (`MessagesTools.swift:506`)

**Wrong states that can happen**

- **Nothing was sent, but the chat is treated as if it had been: the regenerated reply's old version is already deleted and the question is locked**
  - How: Steps: the person regenerates or edits a plain message. Its old reply and everything after it are only hidden, so that a failure can bring them back (docs/Chat.md 227-229). The model calls send_message before writing any text. The person clicks Send (MessagesTools 509). At once, before anything is sent, markSentMessages() runs (ChatViewModel 1552): it deletes the old messages for good (1598, 2408), marks the question as a Messages turn (1601) and saves the chat (1602). Then the send fails: macOS refuses Automation, which it asks about at the very first send (docs/Messages.md 311; MessagesSender 82-83). The ledger releases the send (529), the receipt is removed (533) and the request ends with an error. Nothing sets the question back, and there is nothing left to restore (3173, 2425). I looked for a guard: isReplyEmpty (2943) does tell failed sends from real ones, but by then the old messages are gone.
  - You would see: The old answer and every later message in that chat are lost, although nothing was sent. The message has no pencil and no Regenerate, so the person has to send it again as a new message. Without a regenerate, only the second half happens: a plain message whose send failed cannot be edited or tried again, and earlier messages warn about "sent iMessages" that do not exist.
  - Code: `MessagesTools.swift:509`, `ChatViewModel.swift:1550`, `ChatViewModel.swift:1552`, `ChatViewModel.swift:1598`, `ChatViewModel.swift:1601`, `ChatViewModel.swift:1602`, `ChatViewModel.swift:2408`, `MessagesTools.swift:525`, `MessagesSender.swift:83`, `MessagesTools.swift:529`, `MessagesTools.swift:533`, `ChatViewModel.swift:2425`, `EnigmaConversationLogic.swift:49`, `EnigmaConversationLogic.swift:108`, `EnigmaConversationLogic.swift:117`, `Chat.md:227`

**Not settled by reading**

- Stop on the ChatGPT route while the card is open leaves "You chose not to send this.". Stop is not meant to count as an answer (comment at 510). Stop closes the card at once (ChatViewModel 2442), and the tool then checks whether its own task was cancelled (511). On the other routes it was. On the ChatGPT route the tool runs in a task of the app server, which is cancelled only later, by a clean-up that runs in yet another task (CodexSubscriptionClient 385-386, CodexAppServer 308). I could not work out which comes first. A test would settle it: Stop a turn on the fake Codex transport with the send card open, then look at the reply's receipts. Effect if so: A line on the stopped reply says the person chose not to send, when they pressed Stop. Nothing is sent either way.

**Checked and ruled out**

- The same text goes to the same person twice: The send is claimed in the ledger before it starts, a repeat is refused, and a restarted request keeps the ledger. The claim is released only when the send certainly failed.
- "Sending…" stays for good: Every way out of the send reports an outcome or removes the receipt, and the osascript runner answers once on each path.
- A receipt is lost because its reply is not in the chat: The reply is added before the first tool call runs, and the receipt finds it by ID in any chat.

**Why this rating:** The part that protects against sending twice is sound. The wrong state is the opposite one: approved counts as sent. It is most likely at someone's very first send, when macOS asks about Automation.

**Check:** Read ChatViewModel 1548-1603 and 2935-2944, MessagesTools 493-546, MessagesSender 68-90. The click on Send runs markSentMessages, which deletes the hidden old reply and everything after it and saves, before anything is sent. A failed send (Automation refused, or a number not on iMessage) then has nothing to restore. Line 2943 shows a failed send was meant to restore: it tests mayBeSent, but pendingResend is already nil by then. docs/Chat.md 227-229 promises the opposite. Worst finding: it deletes saved messages.

**Reproduced:** yes. macOS refused the send, nothing went out, and a chat of four messages became the edited question and a blank reply. Run through the app's own local tool loop and a scripted cloud provider. A control edit that failed without a send put all four back.

**Tests today:** EnigmaTests/MessagesTests.swift: testEachSendReportsWhatBecameOfIt - the receipts, with a refused permission too; EnigmaTests/MessagesTests.swift: testTwoApprovalsOfOneMessageSendItOnce - the ledger; EnigmaTests/MessagesTests.swift: testASendWithoutAnAnswerIsUncertainAndNotRepeated - an unclear send; EnigmaTests/MessagesTests.swift: testASendThatCertainlyFailedCanBeTriedAgain - the release after a failure, in the tool only; EnigmaTests/MessagesTests.swift: testAnAmbiguousNameIsChosenOnceAndNoneOfTheseGoesBackToTheModel - remembered choices; EnigmaTests/NativeToolRequestTests.swift: testAnEditThatSentAnIMessageStaysEvenWithoutText - an edit whose send worked; EnigmaTests/NativeToolRequestTests.swift: testRestartDoesNotSendTwice - a restarted request; EnigmaTests/MessagesToolCallingTests.swift: testAReplyShowsWhatBecameOfItsSendEvenAfterStop - a receipt after Stop; EnigmaTests/MessagesToolCallingTests.swift: testAReceiptReachesItsReplyAfterAnotherChatOpens - a receipt after leaving the chat

**Suggestion:** Let the receipts decide, since Outcome.mayBeSent (MessagesTools 52) already says it. Drop the commit at approval and at .sending. When a request ends or is stopped, keep the new turn if any receipt mayBeSent, and otherwise restore the old one. Lock the question by the same test. First write the failing test: an edit whose approved send is refused with -1743 must put the old messages back.

### F7-22 · The file problem line, shared by the composer and Settings

**Bug** · FileModeCoordinator, shown by AppShellView, FileModeDialogs and FileRecoveryRow · distributed, view-state, optional-as-state

One text holds the last file problem. The composer, the review sheet and the row in Settings all show it, and each clears or hides it in its own way. So a problem belongs to nobody in particular.

**Kept in**

- `error` (`FileModeCoordinator.swift:40`): the last problem with files
- `review` (`FileModeCoordinator.swift:49`): the change open in the main window's sheet
- `selectedChange` (`LocalFileToolsViews.swift:41`): the change open in Settings' sheet
- `showsError` (`LocalFileToolsViews.swift:42`): the Settings row may show the problem
- `isDeletingAll` (`LocalFileToolsViews.swift:43`): the Delete All question is open

**States**

- No problem: error nil
- A problem with attaching or sending: error set by the composer
- A problem in the main window's review: error set, review set
- A problem in Settings: error set, selectedChange set or showsError true

**Moves**

- No problem → A problem with attaching or sending: attach() refused (`FileModeCoordinator.swift:110`)
- No problem → A problem in the main window's review: Undo fails (`FileModeCoordinator.swift:253`)
- No problem → A problem in Settings: Undo in Settings fails (`FileModeCoordinator.swift:253`)
- No problem → A problem in Settings: the copies cannot be read (`FileModeCoordinator.swift:233`)
- A problem in Settings → No problem: the next file action (`FileModeCoordinator.swift:230`)
- A problem with attaching or sending → No problem: another chat opens (`FileModeCoordinator.swift:153`)

**Wrong states that can happen**

- **A problem from Settings also appears over the composer in the main window**
  - How: Settings and the main window use the same coordinator (SettingsView 347, AppShellView 110). The person opens a saved change in Settings and clicks Undo (LocalFileToolsViews 87). A file has changed since, so error is set (253). The sheet in Settings shows it (80), and so does the main window, because any error opens the file card there (AppShellView 207, FileCards 84-85). The card has no close button. The save card already works around this: "Said here, not in the composer as well" (SaveService 396-397).
  - You would see: "A file has changed since this task, so nothing was undone…" stands over the message field of whatever chat is open, possibly about files from another chat. It stays until the next file action or another chat.
  - Code: `SettingsView.swift:347`, `AppShellView.swift:110`, `LocalFileToolsViews.swift:87`, `FileModeCoordinator.swift:253`, `LocalFileToolsViews.swift:80`, `AppShellView.swift:207`, `FileCards.swift:84`, `SaveService.swift:397`
- **Undo in Settings for a change already undone in the main window says that the copies cannot be read**
  - How: The sheet in Settings keeps its own copy of the change (67). The main window undoes it (248) and the record is deleted. Undo in the sheet then finds no record (232), sets the "can't be read" problem (233) and returns (241). The sheet closes, since the change is off the list (88), and the problem stays in the main window.
  - You would see: A line that says the saved copies are damaged, when the change had simply been undone already.
  - Code: `LocalFileToolsViews.swift:67`, `FileModeCoordinator.swift:248`, `FileModeCoordinator.swift:232`, `FileModeCoordinator.swift:233`, `FileModeCoordinator.swift:241`, `LocalFileToolsViews.swift:88`
- **A later problem from the composer appears on the Settings row**
  - How: showsError becomes true after a failed review or delete (68, 97) and nothing sets it back but the next review or delete. The row then shows any later error (51).
  - You would see: With Settings left open, the Saved file changes row shows a problem about attaching files.
  - Code: `LocalFileToolsViews.swift:68`, `LocalFileToolsViews.swift:97`, `LocalFileToolsViews.swift:51`

**Why this rating:** Easy to reach: one failed Undo in Settings is enough. The harm is small, a text in the wrong window that cannot be closed. No file is touched.

**Check:** One error text for three places. AppShellView 207 shows any files.error. Small, stays until the next file action or another chat.

**Tests today:** EnigmaTests/WorkspaceTests.swift: testAFailedUndoNamesTheWayToTheOriginalWhichIsExact - the wording of the problem, not where it shows

**Suggestion:** Let undo(), load() and deleteRecords() return their problem (or throw it) and let each view keep its own. files.error is then only for attaching and sending. In undo(), treat a record that is gone and no longer listed as "already undone".

### F7-01 · A file task, from Send to finished

**Fragile** · FileModeCoordinator · distributed, flag-cluster, generation-token

One request that may read and change the attached files. Whether it is running, stopping or over is split between three variables in the coordinator and one in the workspace actor. isWorking also means two other things: an Undo is running, or saved copies are being deleted.

**Kept in**

- `isWorking` (`FileModeCoordinator.swift:39`): a task, an Undo or a delete of saved copies is running
- `activeTaskID` (`FileModeCoordinator.swift:54`): which task may still report a protected edit; nil after Stop
- `activeWorkspace` (`FileModeCoordinator.swift:78`): the running task's workspace
- `active` (`WorkspaceService.swift:115`): whether that workspace may still read and write

**States**

- Idle: isWorking false, activeWorkspace nil, activeTaskID nil
- Running: isWorking true, activeWorkspace and activeTaskID set, active true
- Stopping: isWorking true, activeWorkspace set, activeTaskID nil, active false or about to be
- Undoing or deleting copies: isWorking true, activeWorkspace nil

**Moves**

- Idle → Running: begin() (`FileModeCoordinator.swift:172`)
- Running → Stopping: revoke(), from Stop (`FileModeCoordinator.swift:216`)
- Stopping → Stopping: the workspace learns of it in a separate task (`FileModeCoordinator.swift:218`)
- Running → Idle: finish(workspace:), which always runs at the end of the request (`FileModeCoordinator.swift:208`)
- Stopping → Idle: the same finish() (`FileModeCoordinator.swift:208`)
- Idle → Undoing or deleting copies: undo() (`FileModeCoordinator.swift:239`)
- Idle → Undoing or deleting copies: deleteRecords() (`FileModeCoordinator.swift:260`)
- Undoing or deleting copies → Idle: the defer in undo() (`FileModeCoordinator.swift:240`)

**Checked and ruled out**

- A save finishes and clears the state of a file task that is still running: finish() only clears when the workspace is the active one. Saving a file has a workspace of its own.
- isWorking stays true after the request ended: The request catches every error and then always awaits finish().
- A write after Stop, before the workspace has heard of it: The Stop also cancels the request, and the workspace checks both the flag and the cancellation before every write. One write that is already under way may land. It is in the record and can be undone.
- A second task or an attach starts while the first is stopping: begin(), activate() and remove() all refuse while isWorking is true, and the composer is held by the same flag.

**Why this rating:** Correct today. It depends on every caller of begin() also calling finish(), and on isWorking being read as "busy with anything" everywhere.

**Tests today:** EnigmaTests/FileAgentTests.swift: testCancellationKeepsEarlierSuccessfulEditAndRejectsLaterMutation - a stop between two edits; EnigmaTests/FileAgentTests.swift: testCancellationAfterInferenceRejectsReturnedMutation - an edit that arrives after a stop; EnigmaTests/WorkspaceTests.swift: testRevocationRejectsLateReadsAndWrites - the workspace after revoke(); EnigmaTests/FileModeUITests.swift: testLocalModeEditsThroughProductionGrantAndSupportsUndo - the whole path and its Undo

**Suggestion:** enum Activity { case idle, task(id: UUID, WorkspaceService), stopping(WorkspaceService), undoing, deletingCopies }. isWorking becomes activity != .idle.

### F7-03 · A protected edit handed over to Codex

**Fragile** · FileModeCoordinator and AppShellView · optional-as-state, distributed, generation-token

A local model tried to change a protected file. The task ends, and the person is offered Codex with the same request and files. The offer is held in three optionals that belong together, and its question card in a fourth flag in the window.

**Kept in**

- `protectedWrite` (`FileModeCoordinator.swift:51`): the offer, or a note that a local edit went ahead
- `protectedWritePrompt` (`FileModeCoordinator.swift:52`): the request to put back in the field
- `submittedSelection` (`FileModeCoordinator.swift:53`): the files that request had
- `activeTaskID` (`FileModeCoordinator.swift:54`): lets only the running task make an offer
- `selectionRevision` (`FileModeCoordinator.swift:73`): drops an offer after the files changed
- `isFileCloudConsentPresented` (`AppShellView.swift:29`): the question card is open

**States**

- No offer: protectedWrite nil
- Offered: protectedWrite == .cloudRequired, prompt and submittedSelection set
- Asking: Offered, and isFileCloudConsentPresented true
- Went ahead locally: protectedWrite == .localFallback

**Moves**

- No offer → Offered: the policy reports a protected edit and Codex is available (`FileModeCoordinator.swift:317`)
- No offer → Went ahead locally: the same report, with Codex unavailable (`WorkspaceWritePolicy.swift:168`)
- Offered → Asking: Use Codex (`AppShellView.swift:211`)
- Asking → Offered: Cancel (`AppShellView.swift:397`)
- Asking → No offer: Use Codex on the card: the request and files go back in the composer (`FileModeCoordinator.swift:331`)
- Offered → No offer: a new task, other files or another chat (`FileModeCoordinator.swift:173`)
- Asking → No offer: the files it asked about are gone (`AppShellView.swift:681`)

**Checked and ruled out**

- The reply says "Choose Use Codex" but the offer is gone, because files were attached during the task: Attaching is refused while a task runs, from the button and from a drop.
- An offer with no request text to put back: Both are set in one step and cleared in one step. The only caller passes the request text.
- submittedSelection left over from an earlier task decides what Codex is asked about: It is only read while the offer is .cloudRequired. attach() leaves it set but clears the offer.

**Why this rating:** Five places clear the offer and its prompt by hand (FileModeCoordinator 125, 137, 151, 173, 331), and only some clear the files too. A new one can easily miss a part.

**Tests today:** EnigmaTests/FileModeUITests.swift: testProtectedEditOffersCloudDraftWithoutSendingOrChangingFiles - the offer; EnigmaTests/FileModeUITests.swift: testAProtectedEditAsksAboutCodexAndRestoresItsRequest - the card, Cancel, and the restored request; EnigmaTests/FileModeUITests.swift: testProtectedLocalFallbackIsVisibleAndUndoableWhenCloudIsUnavailable - the local fallback; EnigmaTests/WorkspaceWritePolicyTests.swift: testProtectedLocalEditWaitsForCloudPermissionWithoutWriting - nothing is written

**Suggestion:** enum ProtectedEdit { case none, offered(CodexOffer), wentAhead(paths, reason) } with struct CodexOffer { paths, modelID, prompt, selection }. One assignment clears everything.

### F7-05 · The list of saved changes, and what a temporary chat leaves behind

**Fragile** · FileModeCoordinator · distributed, flag-cluster, task-handle

Which finished tasks can still be reviewed and undone. A temporary chat's records must go with it, unless the chat is kept. Because a task can end after its chat was closed or kept, the coordinator remembers those chats in three sets.

**Kept in**

- `changes` (`FileModeCoordinator.swift:44`): the records shown
- `unreadableChanges` (`FileModeCoordinator.swift:46`): how many could not be read
- `loading` (`FileModeCoordinator.swift:65`): the read at launch
- `lock` (`FileModeCoordinator.swift:66`): held so another copy of Enigma does not tidy
- `discardedChats` (`FileModeCoordinator.swift:68`): temporary chats that are gone
- `keptChats` (`FileModeCoordinator.swift:70`): temporary chats that were kept
- `notKept` (`FileModeCoordinator.swift:72`): records whose "kept" mark could not be written yet

**States**

- Loading: loading running, changes may be incomplete
- Listed: in changes
- Listed, temporary: in changes with isTemporary true
- Kept, not yet on disk: in changes, isTemporary false, id in notKept
- Gone: not in changes and not on disk

**Moves**

- Loading → Listed: the read at launch ends (`FileModeCoordinator.swift:96`)
- Gone → Listed: a task or a save finishes with changes (`FileModeCoordinator.swift:203`)
- Listed, temporary → Gone: the chat ends (`FileModeCoordinator.swift:283`)
- Listed, temporary → Listed: the chat is kept (`FileModeCoordinator.swift:291`)
- Listed, temporary → Kept, not yet on disk: marking it as kept failed (`FileModeCoordinator.swift:301`)
- Kept, not yet on disk → Listed: tried again at quit (`FileModeCoordinator.swift:308`)
- Listed → Gone: Undo (`FileModeCoordinator.swift:248`)
- Listed → Gone: saved copies deleted (`FileModeCoordinator.swift:269`)

**Wrong states that can happen**

- **Quitting in the middle of a temporary chat's task leaves its private copies on disk, and they are listed at the next launch**
  - How: applicationWillTerminate (156) discards the chat, but the record is unfinished and not in the list yet, so nothing deletes it. The tidy at launch keeps unfinished records on purpose. This is a written decision: docs/File-Mode.md 317-318 says the copies stay until the person deletes them.
  - You would see: Copies of files from a private chat stay until they are deleted in Settings. The docs say so.
  - Code: `ApplicationDelegate.swift:156`, `FileModeCoordinator.swift:279`, `WorkspaceJournalStore.swift:264`, `File-Mode.md:317`

**Checked and ruled out**

- A task that ends after its temporary chat was closed puts its record back in the list: finish() looks the chat up in discardedChats, deletes the record and does not list it.
- The read at launch lists a task that is still running, or one already undone: It leaves out known records and checks that each still exists.

**Why this rating:** It works because finish(), discardChanges() and keepChanges() each check the same sets. The order in finish() matters. The one reachable odd case is documented and chosen.

**Tests today:** EnigmaTests/WorkspaceTests.swift: testATemporaryChatsRecordGoesWithIt - a closed chat; EnigmaTests/WorkspaceTests.swift: testATemporaryChatThatIsKeptKeepsItsRecord - a kept chat; EnigmaTests/WorkspaceTests.swift: testAKeptChatsRecordThatCouldntBeMarkedIsMarkedBeforeQuitting - the retry at quit; EnigmaTests/WorkspaceTests.swift: testLoadingTheListLeavesOutTheTaskThatIsRunning - the read at launch; EnigmaTests/FileModeUITests.swift: testATemporaryChatsSavedCopiesGoWithItUnlessItIsKept - both, through the app

**Suggestion:** Replace discardedChats and keptChats with [UUID: Fate], enum Fate { case discarded, kept }, so that a chat cannot be both.

### F7-07 · One edit: check, ask, record, write, roll back

**Fragile** · WorkspaceService · call-order, flag-cluster, persisted

One tool call that changes files. The actor can take other calls at each await, so a flag keeps a second edit out while the first one asks. The settings files already answered for are kept in two sets.

**Kept in**

- `mutationInProgress` (`WorkspaceService.swift:116`): an edit is under way
- `active` (`WorkspaceService.swift:115`): false after Stop, the end, or a failed rollback
- `journal` (`WorkspaceService.swift:112`): the record in memory
- `stored` (`WorkspaceService.swift:111`): the record on disk
- `approvedSettings` (`WorkspaceService.swift:125`): settings files allowed in this task
- `refusedSettings` (`WorkspaceService.swift:127`): settings files refused in this task

**States**

- Ready: active, mutationInProgress false
- Checking or asking: mutationInProgress true, nothing recorded
- Recorded: journal and disk name the new contents, files not all written
- Done: files, journal and observed hashes agree
- Broken: a rollback failed: active false, record kept
- Closed: active false

**Moves**

- Ready → Checking or asking: apply() (`WorkspaceService.swift:395`)
- Checking or asking → Ready: refused, declined or invalid (`WorkspaceService.swift:396`)
- Checking or asking → Recorded: the record is saved (`WorkspaceService.swift:565`)
- Recorded → Done: every file is written (`WorkspaceService.swift:578`)
- Recorded → Ready: a write failed and the others were put back (`WorkspaceService.swift:591`)
- Recorded → Broken: putting one back failed too (`WorkspaceService.swift:593`)
- Ready → Closed: finish() or revoke() (`WorkspaceService.swift:157`)

**Wrong states that can happen**

- **A Finder tag or a permission changed while the card is open is overwritten**
  - How: The old file is read with its tags and permissions (412). The card waits (522). Before writing, the file is read again, but only its contents are compared (577), and the write puts back the tags and permissions read first (578). The check inside the replace uses the second read, so it passes too.
  - You would see: A tag the person added during those seconds is gone after the edit, and after Undo.
  - Code: `WorkspaceService.swift:412`, `WorkspaceService.swift:522`, `WorkspaceService.swift:576`, `WorkspaceService.swift:577`, `WorkspaceService.swift:578`

**Not settled by reading**

- Two edits sent together by Codex in a file task: the second one arrives while the first one's card is open. The app server starts a task for each call (CodexAppServer 330). In chat, those calls go through a queue (CodexSubscriptionClient 266-268) made for this very case (CloudToolCalling 678-679). In a file task they go straight to the tools (CodexSubscriptionClient 262), with no queue. If the first edit waits on a card, the second one finds mutationInProgress true (394) and fails as a conflict. That part is certain from the code. What I could not settle is whether the real Codex ever sends a second tool call before the first is answered in a file task. To settle it, ask the real Codex to delete two files in one request and see whether both calls arrive before the first answer, or read how Codex runs its dynamic tools. The effect can be shown offline with ToolCallingCodexTransport(together: true) in MessagesToolCallingTests, given file tools. Effect if so: Two deletes asked for: one card appears, and the second file stays. The model is told "A file changed outside this task. Your newer work was kept", which is not true, so the reply may blame another app. Nothing is lost.

**Checked and ruled out**

- An edit goes on after Stop, once its card is answered: checkActive() runs after every await and before each write.
- The record in memory differs from the one on disk after a failure: Each failure path puts the old record back in both. If putting files back fails, the new record is kept on purpose, so that Undo can finish the job.

**Why this rating:** The write path itself holds up well. The weak spot is outside it: whether two edits can overlap depends on who calls, and the Codex file route is the only one without a queue.

**Check:** The tag overwrite (577-578 compares data only) is certain and small. Overlapping Codex calls: the file handler skips the queue the chat handler has; whether real Codex overlaps them is unsettled.

**Tests today:** EnigmaTests/WorkspaceTests.swift: testSnapshotPrecedesWriteAndUndoRestoresModifiedDeletedCreatedAndMovedFiles - record before write, and Undo; EnigmaTests/WorkspaceTests.swift: testFailedPartialEditRollsBackEntireOperation - rollback; EnigmaTests/WorkspaceTests.swift: testFailedRollbackPreservesConcurrentEditAndDurableRecoveryCopies - a failed rollback; EnigmaTests/WorkspaceWritePolicyTests.swift: testSettingsThatRunCodeAskOnceEach - the two sets; EnigmaTests/WorkspaceWritePolicyTests.swift: testRevocationWhileCheckingCloudCannotFallThroughToAWrite - Stop during a check; EnigmaTests/MessagesToolCallingTests.swift: testCodexRunsCallsSentTogetherOneAtATime - the queue, for chat tools only

**Suggestion:** Put the Codex file handler through CodexToolMode.Calls().run, as the chat handler is. In apply(), throw an error of its own for "another edit is still running" instead of .conflict. Before writing, take tags and permissions from the second read when the edit does not set them.

### F7-08 · What the model has read, so that it may write it

**Fragile** · WorkspaceService · flag-cluster, optional-as-state

A whole-file write needs the whole file read first, a local patch must quote text the model has seen, and an edit is refused if the file changed since the last read. That knowledge sits in four dictionaries keyed by path.

**Kept in**

- `observedHashes` (`WorkspaceService.swift:117`): the contents last seen
- `observedExcerpts` (`WorkspaceService.swift:118`): the last eight pieces shown
- `observedRanges` (`WorkspaceService.swift:119`): which characters were shown
- `canonicalReadPaths` (`WorkspaceService.swift:120`): the path asked for, to the real path

**States**

- Unread: no hash for the path
- Partly read: hash set, ranges do not cover the file
- Fully read: hash set, ranges cover the file
- Stale: the hash differs from the file on disk

**Moves**

- Unread → Partly read: a read or a search hit (`WorkspaceService.swift:244`)
- Partly read → Partly read: another piece is shown (`WorkspaceService.swift:198`)
- Partly read → Fully read: the pieces cover the file (`WorkspaceService.swift:361`)
- Fully read → Unread: a read finds other contents: pieces and ranges are dropped (`WorkspaceService.swift:243`)
- Fully read → Stale: another app saves; the next edit is refused (`WorkspaceService.swift:406`)
- Fully read → Fully read: the task's own write updates the hash and the ranges (`WorkspaceService.swift:602`)

**Checked and ruled out**

- Pieces or ranges from old contents let a write through: A changed hash clears both (243), and an edit compares the hash first (406).
- A write after a search hit alone: A search adds pieces but no ranges, so a whole-file write is still refused.
- Another name for the same file hides a change: Everything is keyed by the real path.
- After the task's own write, old pieces still count as seen: Pieces are not cleared after a write (598-603), but a patch must also match the file as it is now, so an old piece can only match text that is still there.

**Why this rating:** Every case I traced is safe. But four dictionaries must be updated in step in three places (read, search, write), and this is the rule that protects unread text from being overwritten.

**Tests today:** EnigmaTests/WorkspaceTests.swift: testReplacingAWholeFileNeedsAllOfItRead - whole-file writes; EnigmaTests/WorkspaceTests.swift: testPartialReadsAndEditsDoNotCountAsAFullRead - partial reads; EnigmaTests/WorkspaceTests.swift: testFirstWriteRejectsConcurrentChangesSinceRead - a change after the read; EnigmaTests/WorkspaceTests.swift: testReadAliasesCannotHideConcurrentChangesFromFirstWrite - two names for one file; EnigmaTests/WorkspaceTests.swift: testLocalPatchMustUseAnObservedExcerptInsteadOfGuessingUnseenText - patches; EnigmaTests/WorkspaceTests.swift: testSearchResultsAreObservedTextForLocalPatches - search hits; EnigmaTests/FileAgentTests.swift: testAnUnreadShortFileIsRefusedOnceWithItsTextThenReplaced - the refusal that shows the text

**Suggestion:** One dictionary, [String: Observation], with struct Observation { hash, excerpts, ranges }. A new hash makes a new Observation, so nothing old can stay.

### F7-14 · The two Messages questions: whom do you mean, and may I send this

**Fragile** · MessagesCoordinator · continuation, timing, generation-token

Two cards with one stored continuation each. They share the time they opened and the function that closes them. One is guarded by an ID of its own, the other by its card's ID.

**Kept in**

- `pendingSend` (`MessagesCoordinator.swift:14`): the message to approve
- `continuation` (`MessagesCoordinator.swift:22`): the send that waits
- `questionID` (`MessagesCoordinator.swift:24`): so a late cancel only closes its own send card
- `pendingChoice` (`MessagesCoordinator.swift:16`): the people to choose from
- `choiceContinuation` (`MessagesCoordinator.swift:17`): the look-up that waits
- `opened` (`MessagesCoordinator.swift:25`): a yes does not count in the first half second; shared by both

**States**

- Nothing asked: all nil
- Choosing a person: pendingChoice and choiceContinuation set
- Approving a send: pendingSend, continuation and questionID set

**Moves**

- Nothing asked → Choosing a person: choose() (`MessagesCoordinator.swift:68`)
- Choosing a person → Nothing asked: a pick, or None of these (`MessagesCoordinator.swift:91`)
- Nothing asked → Approving a send: confirm() (`MessagesCoordinator.swift:42`)
- Approving a send → Nothing asked: Send or Don't send (`MessagesCoordinator.swift:105`)
- Approving a send → Nothing asked: Stop, a new chat or a cancelled request (`MessagesCoordinator.swift:97`)
- Choosing a person → Nothing asked: the same (`MessagesCoordinator.swift:96`)

**Checked and ruled out**

- Both cards open at once, so closing one closes the other and the wait is measured from the wrong card: The code allows it: each function only checks its own continuation (38, 65), and the cancel of a send calls decline(), which closes a choice too (49, 96). But a request asks one thing at a time, and every route runs its tool calls one after the other. A second request cannot start while one runs.
- A message is sent by a click meant for the card before it: The click must name this approval and come at least half a second after the card opened.
- A stopped request's late clean-up closes the next request's card: The cancel compares IDs, and the end of a request only declines if it is still the current one.
- A continuation never resumed, or resumed twice: Both are taken out before they are resumed. Stop calls decline().

**Why this rating:** Safe only because tool calls run one at a time on every route, which is decided in other files. This card sends real messages, so its safety should not depend on that.

**Tests today:** EnigmaTests/MessagesTests.swift: testALateCancellationLeavesTheNextCardOpen - late cancels; EnigmaTests/MessagesTests.swift: testAClickMeantForAnotherSendCardNeverSends - clicks on another card; EnigmaTests/MessagesTests.swift: testAPickCountsOnlyForItsOwnCardAndNotAtOnce - picks; EnigmaTests/MessagesTests.swift: testStopAndNewChatsCloseTheChoice - Stop and new chats; EnigmaTests/MessagesTests.swift: testCancellingTheRequestDeclines - an ordinary cancel; EnigmaTests/MessagesToolCallingTests.swift: testAStoppedRequestsCleanupLeavesTheNextSendCardOpen - clean-up after a stop

**Suggestion:** enum Asking { case nothing, choosing(id, MessagesRecipientChoice, CheckedContinuation<Int?, Never>, CardOpening), sending(id, MessagesSendApproval, CheckedContinuation<Bool, Never>, CardOpening) }. Then only one can be open, and each has its own clock.

### F7-18 · The local file task's loop

**Fragile** · LocalFileAgent.run in AgentFileTools.swift · parser-mode, flag-cluster

A local model reads and edits in up to 16 steps. Six local variables decide whether a call is a repeat, whether a failed edit is still open, and whether the model gets another try.

**Kept in**

- `successfulMutations` (`AgentFileTools.swift:326`): edits done, so that they are not run twice
- `repeatedResults` (`AgentFileTools.swift:327`): how often the same call gave the same answer
- `unresolvedWrites` (`AgentFileTools.swift:328`): files whose last edit failed
- `recoveries` (`AgentFileTools.swift:329`): extra tries used
- `toolErrors` (`AgentFileTools.swift:330`): failed calls so far
- `canRecoverCompletion` (`AgentFileTools.swift:331`): the last failure may get another try

**States**

- Working: unresolvedWrites empty
- An edit is open: unresolvedWrites not empty
- Recovering: recoveries above 0, an extra message was added
- Finished: no more calls and unresolvedWrites empty
- Given up: a limit was reached and an error is thrown

**Moves**

- Working → An edit is open: an edit fails (`AgentFileTools.swift:429`)
- An edit is open → Working: a later edit of the same file works (`AgentFileTools.swift:420`)
- An edit is open → Recovering: the model stops too early (`AgentFileTools.swift:352`)
- Working → Recovering: a reply is cut off (`AgentFileTools.swift:342`)
- Working → Finished: the model stops and the files match the record (`AgentFileTools.swift:361`)
- An edit is open → Given up: it stops again (`AgentFileTools.swift:359`)
- Working → Given up: the same call and answer a third time (`AgentFileTools.swift:441`)

**Wrong states that can happen**

- **An edit is reported as done although a later edit took it back**
  - How: The model changes A to B (394 remembers the call), then B back to A, then A to B again. The third call has the same signature as the first (385), so it is not run. verifyChanges() passes, because the file is just as the second edit left it (389). The model is told "This exact edit already succeeded" (390).
  - You would see: The file says A, and the reply may say it was changed to B. The answer does ask the model to check with a read, and the person can see the change in Review. Going back and forth like this in one task is rare.
  - Code: `AgentFileTools.swift:385`, `AgentFileTools.swift:389`, `AgentFileTools.swift:390`, `AgentFileTools.swift:394`

**Checked and ruled out**

- A task ends as a success with a failed edit still open: Finishing needs unresolvedWrites to be empty.
- The loop never ends: Steps, recoveries, errors and repeats each have a limit.

**Why this rating:** The limits hold. The list of done edits is the weak part: it never forgets, even when a later edit changes the same file.

**Tests today:** EnigmaTests/FileAgentTests.swift: testDuplicateAppendIsNotReplayedAcrossDifferentIDsAndJSONOrdering - repeats; EnigmaTests/FileAgentTests.swift: testRepeatedUnchangedReadsStopWithBoundedFailure - the repeat limit; EnigmaTests/FileAgentTests.swift: testIncompleteRecoveryNeverReplaysEarlierAppend - a cut-off reply; EnigmaTests/FileAgentTests.swift: testIncompleteRecoveryHasATotalBoundAndLeavesNoChanges - the recovery limit; EnigmaTests/FileAgentTests.swift: testFailedEditCannotBeReportedAsSuccessfulCompletion - a failed edit; EnigmaTests/FileAgentTests.swift: testPrematureCompletionAfterInvalidArgumentsGetsBoundedRecovery - stopping too early

**Suggestion:** Keep done edits by file, and forget a file's earlier ones when a different edit of it works: [String: Set<Data>], cleared for that path at line 394.

### F7-04 · The question before deleting a file or changing a settings file

**Tidy** · FileModeCoordinator · continuation, timing, generation-token

The task waits on a stored continuation while a card asks. The card, the continuation, an ID for late cancels and the time it opened are four variables that must change together.

**Kept in**

- `confirmation` (`FileModeCoordinator.swift:48`): the question on the card
- `confirmationContinuation` (`FileModeCoordinator.swift:76`): the waiting task
- `confirmationID` (`FileModeCoordinator.swift:75`): so a late cancel only closes its own question
- `confirmationOpening` (`FileModeCoordinator.swift:77`): Allow does not count in the first half second

**States**

- Nothing asked: confirmation nil, continuation nil
- Asked, too soon to allow: confirmation and continuation set, acceptsGrants false
- Asked: confirmation and continuation set, acceptsGrants true

**Moves**

- Nothing asked → Asked, too soon to allow: confirm() (`FileModeCoordinator.swift:347`)
- Asked, too soon to allow → Asked: half a second passes (`ToolPermissionCoordinator.swift:181`)
- Asked → Nothing asked: the person answers (`FileModeCoordinator.swift:368`)
- Asked → Nothing asked: the request is cancelled (`FileModeCoordinator.swift:356`)
- Asked → Nothing asked: Stop, the end of the task or another chat (`FileModeCoordinator.swift:371`)

**Checked and ruled out**

- The continuation is never resumed, or resumed twice: It is taken out and set to nil before it is resumed, in one main-actor step. Stop, finish and cancel all go through the same function.
- A click or a cancel meant for one question answers the next: A click carries the question it saw and must match. A cancel carries an ID. Allow is ignored for half a second.
- Two questions in a row about the same path look equal, so the first click could count for the second: The questions are compared by value, so they do look equal. The half-second rule still stops a double-click, and the same file is never asked about twice in one step.

**Why this rating:** Correct and well tested. The same pattern is written by hand in five places (see F7-10, F7-14 and ToolPermissionCoordinator), each with small differences: this one matches clicks by value, the others by ID.

**Tests today:** EnigmaTests/FileModeUITests.swift: testAClickMeantForOneFilesCardNeverApprovesTheNext - clicks; EnigmaTests/FileModeUITests.swift: testACancelledRequestLeavesALaterQuestionOpen - late cancels; EnigmaTests/FileModeUITests.swift: testACancelledRequestEndsItsOwnQuestion - an ordinary cancel

**Suggestion:** One shared @MainActor type, PendingAsk<Question, Answer>, holding Optional<(id, question, continuation, openedAt)>, used by all five.

### F7-09 · "This save made the folder", passed through a variable

**Tidy** · WorkspaceService · call-order

save() sets a flag on the actor, calls apply(), and apply() reads it to note that Undo may remove the folder. It is an argument in disguise.

**Kept in**

- `madeFolder` (`WorkspaceService.swift:114`): the folder of the next record was made by Enigma

**States**

- Ordinary: madeFolder false
- Saving into a folder Enigma made: madeFolder true

**Moves**

- Ordinary → Saving into a folder Enigma made: save() with a subfolder (`WorkspaceService.swift:379`)
- Saving into a folder Enigma made → Ordinary: the defer in save() (`WorkspaceService.swift:380`)
- Saving into a folder Enigma made → Saving into a folder Enigma made: apply() reads it after its awaits (`WorkspaceService.swift:545`)

**Checked and ruled out**

- Another edit runs while the flag is set and is recorded as having made the folder: Every save makes a workspace of its own and calls it once at a time. File tasks never call save().

**Why this rating:** Safe because no workspace gets two calls of this kind. Nothing in the type says so.

**Tests today:** EnigmaTests/SaveServiceTests.swift: testUndoOfTwoSavesInANewSubfolderRemovesItWithTheLast - two saves in one new folder; EnigmaTests/Acceptance/SaveServiceAcceptanceTests.swift: testOneSubfolderIsMadeForThePersonAloneAndUndoRemovesItOnceEmpty - one save

**Suggestion:** Give apply() a parameter, createdFolder: Bool = false, and delete the variable.

### F7-15 · The one-time notice before Messages go to a cloud company

**Tidy** · MessagesCoordinator · flag-cluster, persisted, timing

The first /messages request to a cloud company waits for a yes. The company, the request and the time the card opened are three variables; the yes is kept in settings.

**Kept in**

- `cloudDisclosure` (`MessagesCoordinator.swift:20`): the company the card names
- `disclosedPrompt` (`MessagesCoordinator.swift:21`): the request that waits
- `disclosureOpened` (`MessagesCoordinator.swift:26`): a yes does not count in the first half second
- `disclosedProvidersKey` (`MessagesCoordinator.swift:28`): the companies already allowed

**States**

- Not needed: the company is in disclosedProvidersKey
- Asked: cloudDisclosure and disclosedPrompt set
- Not asked: cloudDisclosure nil and the company not allowed yet

**Moves**

- Not asked → Asked: a /messages request is sent (`MessagesCoordinator.swift:115`)
- Asked → Not needed: Continue (`MessagesCoordinator.swift:133`)
- Asked → Not asked: Cancel (`MessagesCoordinator.swift:129`)
- Asked → Not asked: another chat, a new draft, or a request starts (`AppShellView.swift:410`)

**Checked and ruled out**

- A yes for one company sends the messages to another: The answer names the company on the card. The send then looks again at the company chosen now, and asks about that one if it is new.
- A card with no request behind it: Both are set and cleared together.

**Why this rating:** Correct. Three variables that are always set and cleared together would read better as one.

**Tests today:** EnigmaTests/MessagesTests.swift: testCloudDisclosureIsRememberedPerProviderOnlyWhenAllowed - remembering a yes; EnigmaTests/MessagesTests.swift: testAClickMeantForOneProvidersCardNeverAllowsTheNext - clicks on another card

**Suggestion:** struct Disclosure { let provider: CloudProviderID; let prompt: String; var opened: CardOpening } in one optional.

### F7-16 · The Messages problem line: a hint or a real problem, told apart by its words

**Tidy** · MessagesCoordinator · optional-as-state

One optional shows both "type something first" hints, which go away by themselves, and real problems, which stay. The only way to tell them apart is to compare the sentence.

**Kept in**

- `issue` (`MessagesCoordinator.swift:18`): the line shown, if any
- `pane` (`MessagesCoordinator.swift:7`): set for a missing permission

**States**

- Nothing: issue nil
- Hint: issue set, pane nil, and the message is one of three known sentences
- Problem: issue set, pane nil, any other message
- Missing permission: issue set, pane set

**Moves**

- Nothing → Hint: a send with nothing to send, or an attach while busy (`MessagesCoordinator.swift:141`)
- Nothing → Problem: a request cannot start (`MessagesCoordinator.swift:138`)
- Nothing → Missing permission: macOS refused during a request (`ChatViewModel.swift:1114`)
- Hint → Nothing: the next send or attach (`MessagesCoordinator.swift:145`)
- Problem → Nothing: the person closes it (`AppShellView.swift:205`)
- Missing permission → Nothing: another chat opens (`ChatViewModel.swift:2487`)

**Checked and ruled out**

- A real problem is taken back as if it were a hint: The three hint sentences are constants, and nothing else reports them.
- A hint stays because its words were changed in one place: The same constants are used to show and to withdraw.

**Why this rating:** It works because both sides use the same constants.

**Tests today:** EnigmaTests/MessagesToolCallingTests.swift: testNewChatOrAnotherChatClearsTheSettingsCard - another chat; EnigmaTests/MessagesToolCallingTests.swift: testAutomationDenialDuringARequestShowsTheSettingsCard - a missing permission

**Suggestion:** enum MessagesIssue { case hint(Hint), problem(String), permission(MessagesPrivacyPane, String) }. withdraw() then matches the case.

### F7-19 · Installing the engine for imported models

**Tidy** · LocalFileToolsInstallation · flag-cluster, derived-ladder, task-handle, distributed

Not checked, missing, installing, failed or ready, spread over five published variables. The import button can start the same install by another road that this object does not know about.

**Kept in**

- `isInstalling` (`LocalFileRuntimeSetup.swift:61`): an install started here is running
- `progress` (`LocalFileRuntimeSetup.swift:62`): how far it is
- `error` (`LocalFileRuntimeSetup.swift:63`): why the last one failed
- `didInstall` (`LocalFileRuntimeSetup.swift:64`): one worked since launch
- `checked` (`LocalFileRuntimeSetup.swift:66`): what the last look at the disk found, and for which model
- `task` (`LocalFileRuntimeSetup.swift:67`): the running install

**States**

- Not checked: didInstall false, checked nil or for another model
- Missing: checked.isReady false, isInstalling false
- Installing: isInstalling true, task set
- Failed: error set, isInstalling false
- Ready: didInstall true or checked.isReady true

**Moves**

- Not checked → Missing: check() finds none (`LocalFileRuntimeSetup.swift:85`)
- Not checked → Ready: check() finds one (`LocalFileRuntimeSetup.swift:85`)
- Missing → Installing: Install (`LocalFileRuntimeSetup.swift:90`)
- Installing → Ready: it worked (`LocalFileRuntimeSetup.swift:101`)
- Installing → Failed: it did not (`LocalFileRuntimeSetup.swift:103`)
- Installing → Missing: Cancel (`LocalFileRuntimeSetup.swift:102`)
- Failed → Installing: Install again (`LocalFileRuntimeSetup.swift:92`)

**Wrong states that can happen**

- **An error and "ready" on the same row**
  - How: An install fails (103). The person then chooses a downloaded model that has its own engine, so the check says ready (85). The row shows the error whenever there is one (17) and "ready" beside it (22). The error only goes when another install starts (92), and there is no Install button any more.
  - You would see: A problem line under a row that says it is ready, until another install starts or the app restarts.
  - Code: `LocalFileRuntimeSetup.swift:103`, `LocalFileRuntimeSetup.swift:85`, `LocalFileToolsViews.swift:17`, `LocalFileToolsViews.swift:22`, `LocalFileRuntimeSetup.swift:92`
- **The row offers Install while an import is already downloading the same engine**
  - How: "Install and Import" downloads it through ChatViewModel (202, 729), not through this object. The row beside that button only looks at this object (24-29), so it still offers Install. A click starts a second download of the same 13 MB. Both end by replacing the same folder (46-47).
  - You would see: Two downloads of one thing, and a row that says it is missing while it is on its way. The import has a progress bar of its own. Harmless apart from the wait.
  - Code: `LocalModelManagerSection.swift:202`, `ChatViewModel.swift:729`, `LocalModelManagerSection.swift:192`, `LocalFileToolsViews.swift:28`, `LocalFileToolsViews.swift:29`, `LocalFileRuntimeSetup.swift:89`, `LocalFileRuntimeSetup.swift:46`

**Checked and ruled out**

- An old check overwrites a newer one: The view cancels the old check when the model changes, and check() looks for that before it stores.
- Cancel shows an error: The download turns a cancelled transfer into a CancellationError, which is ignored here.

**Why this rating:** Both odd states can be reached, but they only look wrong. Nothing breaks.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testFileToolsInstallationReportsProgressFailureAndCancellation - progress, failure and Cancel

**Suggestion:** enum Phase { case unknown, missing, installing(Double), failed(String), ready }. Let the import call this object's start() and wait for it, so there is one install.

### F7-02 · Choosing and attaching files

**Leave as is** · FileModeCoordinator · generation-token, flag-cluster

The file picker, and the attached files it adds to. A revision ID notices that the chat or the selection changed while the picker was open.

**Kept in**

- `isPicking` (`FileModeCoordinator.swift:38`): the picker is open
- `selection` (`FileModeCoordinator.swift:37`): the attached files; nil means none
- `selectionRevision` (`FileModeCoordinator.swift:73`): changes with every new selection
- `notice` (`FileModeCoordinator.swift:42`): a note about the last attach

**States**

- Nothing attached: selection nil, isPicking false
- Choosing: isPicking true
- Attached: selection set, isPicking false

**Moves**

- Nothing attached → Choosing: activate() (`FileModeCoordinator.swift:106`)
- Choosing → Attached: files picked, revision unchanged (`FileModeCoordinator.swift:110`)
- Choosing → Nothing attached: cancelled, or the chat changed meanwhile (`FileModeCoordinator.swift:109`)
- Attached → Nothing attached: the last file is removed (`FileModeCoordinator.swift:140`)
- Attached → Nothing attached: sent with a request (`FileModeCoordinator.swift:185`)
- Attached → Attached: another chat opens (`FileModeCoordinator.swift:149`)

**Checked and ruled out**

- Files picked for one chat land in another: Opening a chat changes the revision, and a result with an old revision is dropped.
- Two pickers at once: activate() returns while isPicking is true.

**Why this rating:** Three plain variables, one guard and one revision. Every path was traced and holds.

**Tests today:** EnigmaTests/FileModeUITests.swift: testPickerCancelPreservesExistingAttachmentAndNeverActivatesOnItsOwn - cancel; EnigmaTests/FileModeUITests.swift: testMoreThanSixteenAttachmentsShowTheLimitAndKeepTheSelection - too many files; EnigmaTests/FileModeUITests.swift: testMenuActivationPresentsPickerAndAllowsFileAndFolderSelection - the ordinary path

**Suggestion:** Fine as it is. The selection is real data that the chat saves, so an enum would only wrap it.

### F7-06 · A task's record on disk

**Leave as is** · WorkspaceJournalStore, driven by WorkspaceService · persisted

What Undo reads. A record is a folder with one file per content and an index.json written last. Its phase is which of those files exist, plus two flags in the index.

**Kept in**

- `finished` (`WorkspaceJournalStore.swift:59`): false until the task ends
- `temporary` (`WorkspaceJournalStore.swift:58`): belongs to a temporary chat
- `changes` (`WorkspaceJournalStore.swift:61`): what the index names
- `stored` (`WorkspaceService.swift:111`): the contents already on disk; nil means no record

**States**

- No record: no folder; stored nil
- Contents only: a folder with no index.json: worth nothing
- Unfinished: index.json with finished false
- Finished: index.json with finished true
- Finished, temporary: both flags true
- Old format: one .json file beside the folders
- Being rewritten: a folder ending in .tmp

**Moves**

- No record → Contents only: the first contents are written (`WorkspaceJournalStore.swift:106`)
- Contents only → Unfinished: the index is written (`WorkspaceJournalStore.swift:122`)
- Unfinished → Unfinished: each later edit, before its files are touched (`WorkspaceService.swift:565`)
- Unfinished → Finished: the task ends (`WorkspaceService.swift:159`)
- Finished, temporary → Finished: the chat is kept (`WorkspaceJournalStore.swift:163`)
- Finished → Contents only: delete: the index goes first (`WorkspaceJournalStore.swift:155`)
- Contents only → No record: swept at launch once an hour old (`WorkspaceJournalStore.swift:259`)
- Finished, temporary → No record: swept at launch (`WorkspaceJournalStore.swift:265`)
- Old format → Being rewritten: launch (`WorkspaceJournalStore.swift:282`)
- Being rewritten → Finished: checked, then moved into place (`WorkspaceJournalStore.swift:285`)

**Checked and ruled out**

- A crash after a file was changed but before the record names it: The record is saved before the first write of each edit.
- A crash halfway through an edit leaves files that Undo refuses: Undo accepts each file as it was before, as it is after, or as it was after the edit before this one.
- A crash while the old format is rewritten loses the only copy: The old file goes only after the new form has been read back and is in place.
- A crash between deleting the index and the contents: A folder without an index counts as nothing, and is swept later.

**Why this rating:** I traced a crash at each step of save, delete, keep and rewrite. Each one leaves either a usable record or nothing.

**Tests today:** EnigmaTests/WorkspaceTests.swift: testUndoAfterAnInterruptedSecondEditRestoresTheOriginal - a crash during a second edit; EnigmaTests/WorkspaceTests.swift: testAnInterruptedRewriteLosesNothing - a crash during the rewrite; EnigmaTests/WorkspaceTests.swift: testAFolderWithoutAnIndexIsNoRecordAndGoesOnceItIsOld - contents without an index; EnigmaTests/WorkspaceTests.swift: testATemporaryChatsRecordGoesAtTheNextLaunchUnlessItsTaskWasCutShort - the tidy at launch; EnigmaTests/WorkspaceTests.swift: testAnotherCopyLeavesAnOpenOnesTemporaryRecords - two copies of Enigma; EnigmaTests/WorkspaceTests.swift: testDamagedContentsAreNeverRestored - damaged contents

**Suggestion:** Fine as it is. Files on disk have to encode the phase by what exists, and the comments say how.

### F7-10 · The question before a model creates a protected file

**Leave as is** · SaveService · continuation, timing

As F7-04, for a new file saved by a model: a card, a stored continuation and the time it opened.

**Kept in**

- `approval` (`SaveService.swift:213`): the question on the card
- `waiting` (`SaveService.swift:214`): the waiting save
- `opening` (`SaveService.swift:215`): Create does not count in the first half second

**States**

- Nothing asked: approval nil, waiting nil
- Asked: approval and waiting set

**Moves**

- Nothing asked → Asked: mayCreate() (`SaveService.swift:307`)
- Asked → Nothing asked: the person answers (`SaveService.swift:318`)
- Asked → Nothing asked: the request is cancelled: counts as no (`SaveService.swift:309`)

**Checked and ruled out**

- A card with no waiting save, or a save waiting with no card: Both are set in one main-actor step and cleared in another.
- A click or a late cancel answers another card: Both carry the card's ID.

**Why this rating:** Small and correct. Every path goes through answer().

**Tests today:** EnigmaTests/Acceptance/SaveToolAcceptanceTests.swift: testAProtectedNewFileWaitsForCreate - Create; EnigmaTests/Acceptance/SaveToolAcceptanceTests.swift: testDontCreateWritesNothingAndTellsTheModel - Don't Create; EnigmaTests/Acceptance/SaveToolAcceptanceTests.swift: testStopWhileAskingWritesNothing - Stop

**Suggestion:** Fine by itself. If the shared PendingAsk type from F7-04 is made, use it here too.

### F7-12 · Where saved files go

**Leave as is** · SaveFolder · persisted, optional-as-state

The standard folder, a chosen one, or a chosen one that has gone missing. The third state is worked out each time from the saved bookmark.

**Kept in**

- `chosen` (`SaveService.swift:68`): the chosen folder; nil means the standard one
- `isChoosing` (`SaveService.swift:69`): the folder picker is open
- `bookmarkKey` (`SaveService.swift:57`): where the choice is kept

**States**

- Standard: chosen nil
- Chosen: chosen set and still in its place
- Chosen but missing: chosen set, but its bookmark no longer leads to the same path

**Moves**

- Standard → Chosen: Change… (`SaveService.swift:97`)
- Chosen → Standard: Use default (`SaveService.swift:103`)
- Chosen → Chosen but missing: the folder is moved or deleted; seen at the next look (`SaveService.swift:79`)
- Chosen but missing → Chosen but missing: a save goes to the standard folder, and Settings says so (`SaveService.swift:85`)

**Checked and ruled out**

- The saved choice and the one in memory differ: Both are written in the same main-actor step, in both directions.
- A choice that can no longer be decoded: It reads as nil, so files go to the standard folder.

**Why this rating:** Whether the folder is still there can only be known by looking, so working it out is right.

**Tests today:** EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testAChosenFolderIsUsedAndRememberedUntilTheDefaultIsRestored - choose and restore; EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testAChosenFolderThatIsGoneFallsBackAndSaysSo - a missing folder; EnigmaTests/Acceptance/SaveCardAcceptanceTests.swift: testCancellingTheChoiceKeepsTheFolder - cancel

**Suggestion:** Fine as it is. A stored "missing" flag could itself go out of date.

### F7-13 · The Save code button and its check mark

**Leave as is** · SaveCodeButton · view-state, timing

Idle, saving, then a check mark for a moment.

**Kept in**

- `isSaving` (`SaveCards.swift:84`): a save is running
- `saved` (`SaveCards.swift:85`): the check mark shows
- `reset` (`SaveCards.swift:86`): the wait before it goes

**States**

- Idle: isSaving false, saved false
- Saving: isSaving true
- Saved: saved true, reset running

**Moves**

- Idle → Saving: a click (`SaveCards.swift:92`)
- Saving → Saved: the save worked (`SaveCards.swift:97`)
- Saving → Idle: the save failed; the card says why (`SaveCards.swift:96`)
- Saved → Idle: the wait ends (`SaveCards.swift:101`)
- Saved → Idle: the button goes away (`SaveCards.swift:107`)

**Checked and ruled out**

- An old wait removes a newer check mark: The old one is cancelled first, and checks for that after its sleep.
- The button goes away during a save and comes back with a stale check mark: A view that comes back starts with fresh state, and the wait clears the mark in any case.

**Why this rating:** Three small variables in one view, all handled in one place.

**Tests today:** EnigmaTests/Acceptance/SaveButtonsAcceptanceTests.swift: testSaveCodeSavesAtOnceAndItsCardOpensShowsAndUndoes - the save itself, not the timing

**Suggestion:** Fine as it is.

### F7-20 · Reading a local model's streamed answer

**Leave as is** · LocalToolStreamAssembler · parser-mode, optional-as-state

Collects text and tool calls until the server says why it stopped. A nil reason means the stream is not finished.

**Kept in**

- `finishReason` (`LocalFileInference.swift:89`): why the server stopped; nil until it does
- `content` (`LocalFileInference.swift:87`): the text so far
- `calls` (`LocalFileInference.swift:88`): the tool calls so far, by index

**States**

- Streaming: finishReason nil
- Complete: finishReason "stop" or "tool_calls"
- Cut off: finishReason "length"
- Unusable: any other reason

**Moves**

- Streaming → Complete: a chunk with a reason (`LocalFileInference.swift:105`)
- Streaming → Cut off: the same, with "length" (`LocalFileInference.swift:105`)
- Complete → Complete: finish() returns the message (`LocalFileInference.swift:139`)
- Cut off → Unusable: finish() refuses a tool call that was cut off (`LocalFileInference.swift:129`)

**Checked and ruled out**

- A half-received tool call is run: finish() throws when the stream never ended and when the limit was reached with a call open.
- Text arrives after the reason: It would be added, which is harmless. The server sends the reason last.

**Why this rating:** A small value with one way in and one way out. finish() checks everything.

**Tests today:** EnigmaTests/FileAgentTests.swift: testStructuredLlamaPayloadAndTruncatedResponseRejection - a cut-off call; EnigmaTests/MessagesToolCallingTests.swift: testAStreamedAnswerAtItsLimitSaysSoOnlyWithText - the length limit; EnigmaTests/MessagesToolCallingTests.swift: testRunStreamingFailsWhenAStepEndsWithoutAMessage - a stream that never ends

**Suggestion:** Fine as it is. The parser is a short-lived local value, so nothing else can see it half done.

### F7-21 · The highlighted row in the "Which one do you mean?" card

**Leave as is** · MessagesRecipientCard · view-state

Keys and the pointer both move the highlight. The card remembers where the pointer rested, so that rows sliding under it do not change what Return picks.

**Kept in**

- `highlighted` (`MessagesCards.swift:149`): the row Return picks
- `restingPointer` (`MessagesCards.swift:152`): where the pointer was at the last key
- `isFocused` (`MessagesCards.swift:154`): the list has the keys
- `hasMoreBelow` (`MessagesCards.swift:153`): the strip under the rows shows

**States**

- Moved by keys: the pointer is still at restingPointer
- Moved by the pointer: the pointer has left restingPointer

**Moves**

- Moved by the pointer → Moved by keys: an arrow key (`MessagesCards.swift:220`)
- Moved by keys → Moved by the pointer: the pointer really moves onto a row (`MessagesCards.swift:258`)

**Checked and ruled out**

- Return picks a row that no longer exists: Each choice gets a new card, so the highlight starts at 0, and keys stay inside the list. A choice always has options.
- Return picks another row than the one highlighted: The highlight can only move on a key or a real pointer move. The pick is then named by the card's ID, and it sends nothing.

**Why this rating:** A normal list highlight. The one odd variable has a comment that says why it is there.

**Tests today:** none found.

**Suggestion:** Fine as it is.
