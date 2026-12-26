# Chat views, reply rendering, tool permissions

21 state machines: 3 with a bug, 5 fragile, 8 to tidy, 5 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F2-07](#f2-07--never-use-this-site-on-a-source-row) Never use this site, on a source row (bug)
- [F2-10](#f2-10--which-lines-of-a-reply-are-code-for-repairs) Which lines of a reply are code, for repairs (bug)
- [F2-14](#f2-14--editing-a-sent-message) Editing a sent message (bug)
- [F2-01](#f2-01--a-tool-asking-for-permission) A tool asking for permission (fragile)
- [F2-02](#f2-02--what-private-text-a-chat-holds-and-where-it-may-go) What private text a chat holds, and where it may go (fragile)
- [F2-09](#f2-09--reading-a-replys-markdown-while-it-streams) Reading a reply's Markdown while it streams (fragile)
- [F2-13](#f2-13--following-the-end-of-the-chat) Following the end of the chat (fragile)
- [F2-15](#f2-15--putting-a-revised-text-back) Putting a revised text back (fragile)
- [F2-05](#f2-05--opening-places-in-apple-maps) Opening places in Apple Maps (tidy)
- [F2-06](#f2-06--the-steps-of-a-reply) The steps of a reply (tidy)
- [F2-08](#f2-08--the-check-mark-after-copy) The check mark after Copy (tidy)
- [F2-11](#f2-11--colouring-code-line-by-line) Colouring code line by line (tidy)
- [F2-16](#f2-16--what-the-revision-card-shows) What the revision card shows (tidy)
- [F2-19](#f2-19--whether-a-chats-summary-still-counts) Whether a chat's summary still counts (tidy)
- [F2-20](#f2-20--whose-search-a-cloud-turn-uses) Whose search a cloud turn uses (tidy)
- [F2-21](#f2-21--what-state-a-replys-row-is-in) What state a reply's row is in (tidy)
- [F2-03](#f2-03--a-clicked-link-that-asks-first) A clicked link that asks first (leave as is)
- [F2-04](#f2-04--looking-up-a-place-with-a-time-limit) Looking up a place with a time limit (leave as is)
- [F2-12](#f2-12--colours-kept-for-a-streamed-code-block) Colours kept for a streamed code block (leave as is)
- [F2-17](#f2-17--room-left-for-tool-results-in-a-turn) Room left for tool results in a turn (leave as is)
- [F2-18](#f2-18--one-step-of-the-local-tool-loop) One step of the local tool loop (leave as is)

### F2-07 · Never use this site, on a source row

**Bug** · ActivitySourceRow · distributed, optional-as-state, view-state

Each source row remembers on its own that it blocked a site. The real answer is in WebSearchSettings, and the row never reads it.

**Kept in**

- `blockedDomain` (`AssistantActivityView.swift:295`): the site this row blocked; nil means not blocked by this row
- `blockedSites` (`WebSearchSettings.swift:34`): the real list of blocked sites
- `sourcesExpanded` (`EnigmaMessageList.swift:510`): whether the list, and so the row's memory, exists

**States**

- Offered: blockedDomain == nil: the menu offers "Never use"
- Blocked by this row: blockedDomain set: "blocked" and Undo show

**Moves**

- Offered → Blocked by this row: "Never use …" in the row's menu (`AssistantActivityView.swift:359`)
- Blocked by this row → Offered: Undo (`AssistantActivityView.swift:305`)
- Blocked by this row → Offered: the source list is closed and opened again: the row is new (`EnigmaMessageList.swift:585`)

**Wrong states that can happen**

- **A row says "blocked" while the site is allowed**
  - How: 1. Block a site from row A (358-361). 2. Row B, from the same site in this list or another reply's open list, still offers it, because it looks only at its own blockedDomain (347); block it there too, and block() changes nothing as the site is listed already (settings 54). 3. Undo on A removes the site (304, settings 78). B still says "blocked". Removing the site in Settings after step 1 does the same to row A.
  - You would see: The person believes a site is blocked, and later searches use it.
  - Code: `AssistantActivityView.swift:347`, `AssistantActivityView.swift:359`, `AssistantActivityView.swift:317`, `AssistantActivityView.swift:304`, `WebSearchSettings.swift:54`, `WebSearchSettings.swift:78`
- **A blocked site is offered again, with no Undo**
  - How: Block a site, close the source list and open it again: the row is built anew with blockedDomain nil (295). Nothing reads the settings.
  - You would see: The row looks as if nothing had been blocked.
  - Code: `AssistantActivityView.swift:295`, `AssistantActivityView.swift:347`, `EnigmaMessageList.swift:585`
- **Undo removes a block that was there before**
  - How: A site already blocked in Settings is still offered on an old reply's row (347). Choosing it changes nothing (settings 54), but Undo then removes the older block (304).
  - You would see: A site blocked long ago is allowed again.
  - Code: `AssistantActivityView.swift:347`, `WebSearchSettings.swift:54`, `AssistantActivityView.swift:304`, `WebSearchSettings.swift:78`

**Why this rating:** The row can say the opposite of the setting. It takes two rows from one site, or a trip to Settings, so it is a small bug, but the fix is one line.

**Check:** Row state never reads WebSearchSettings. Undo can remove an older block. Small.

**Tests today:** EnigmaTests/WebSearchTests.swift: testBlockThenUndoRestores - the settings only, not the row; EnigmaTests/WebSearchTests.swift: testNoBlockActionForAppleMapsOrOpenMeteo - which rows offer it

**Suggestion:** Drop blockedDomain and derive it: let isBlocked = blocking.settings.isBlocked(source.url), with the settings observed.

### F2-10 · Which lines of a reply are code, for repairs

**Bug** · ChatResponseNormalizer.LineState · parser-mode, flag-cluster, distributed

Before parsing, Enigma repairs stray backslashes line by line, except in code. Whether a line is code is kept in two optionals. Their rules differ from Markdown's own, and from the second tracker in the same file.

**Kept in**

- `fence` (`ChatMarkdown.swift:7`): inside a ``` or ~~~ block
- `inlineFence` (`ChatMarkdown.swift:8`): inside a `code span` that crosses lines
- `repair` (`ChatMarkdown.swift:273`): the reader's stored copy of this state
- `fence` (`ChatMarkdown.swift:274`): the second tracker, with Markdown's rule

**States**

- Text: fence == nil, inlineFence == nil
- In a code block: fence set
- In a code span: inlineFence set

**Moves**

- Text → In a code block: a line starts with three or more backticks or tildes (`ChatMarkdown.swift:39`)
- In a code block → Text: a closing line (`ChatMarkdown.swift:34`)
- Text → In a code span: a line has a backtick with no partner (`ChatMarkdown.swift:50`)
- In a code span → Text: the partner, or an empty line (`ChatMarkdown.swift:28`)

**Wrong states that can happen**

- **In a code span while really in a code block**
  - How: 1. A line of text has one lone backtick, as in "Press the ` key": inlineFence = 1 (50). 2. The next line is "```swift". The inlineFence check runs first and returns (25-29), so the block is not noticed. 3. The first empty line in the code clears inlineFence (28). 4. The code after it is treated as text: `C:\temp` or a JavaScript `/\d+/` gets its backslashes doubled (54-56); only lines indented by four spaces or a tab escape that (41). 5. The closing ``` opens a block instead (39).
  - You would see: The code shows, and Copy code copies, doubled backslashes. The text after it is not repaired.
  - Code: `ChatMarkdown.swift:50`, `ChatMarkdown.swift:25`, `ChatMarkdown.swift:28`, `ChatMarkdown.swift:54`, `ChatMarkdown.swift:39`
- **In a code block while really in text**
  - How: A line such as "```npm install```" opens a block here (37-39). Markdown, and updateFence at 390, say it is a code span. Every line until the next closing ``` is then left unrepaired.
  - You would see: Later text can show stray backslashes, as in \*\*bold\*\*.
  - Code: `ChatMarkdown.swift:37`, `ChatMarkdown.swift:39`, `ChatMarkdown.swift:390`

**Why this rating:** Both wrong states follow directly from the text, with no timing. The inputs are rare, but the first one puts wrong code on the clipboard.

**Check:** REPRODUCED by running the app's own ChatResponseNormalizer: C:\temp became C:\\temp and /\d+/ became /\\d+/ after a lone backtick on the line before the block; text after a one-line triple-backtick span was left unrepaired.

**Reproduced:** yes, by running the app's own `ChatResponseNormalizer`: `C:\temp\new` came out as `C:\\temp\\new` inside the code block.

**Tests today:** EnigmaTests/ChatContextTests.swift: testPreservesCodePathsAndAmbiguousEscapes - blocks and spans on their own, not a lone backtick before a block; EnigmaTests/ChatContextTests.swift: testNormalizationIsIdempotentAndStreamingSafe - growing text

**Suggestion:** Use one tracker for both: enum LineMode { case text, block(char, count, indent), span(width) }, test for a block before a span, and copy the no-backticks-in-the-info-string rule from updateFence.

### F2-14 · Editing a sent message

**Bug** · EnigmaUserMessage · view-state, optional-as-state, distributed

A message is shown or open in an editor, and the typed text lives only in that row. A failed resend hands its text back through the view model.

**Kept in**

- `editedText` (`EnigmaMessageList.swift:266`): the text being typed; nil means shown as sent
- `focusesEditor` (`EnigmaMessageList.swift:270`): whether the editor takes the keys
- `isEditorFocused` (`EnigmaMessageList.swift:268`): the field has focus
- `returnedText` (`EnigmaMessageList.swift:260`): text handed back by a failed resend
- `returnedEdit` (`ChatViewModel.swift:209`): the view model's side of that
- `pendingResend` (`ChatViewModel.swift:202`): the resend that may hand it back
- `isEditingMessage` (`AppShellView.swift:46`): the window's copy: some editor is open

**States**

- Shown: editedText == nil
- Editing: editedText set
- Sent, may come back: pendingResend holds the text
- Handed back: returnedEdit set, until the row takes it

**Moves**

- Shown → Editing: the pencil (`EnigmaMessageList.swift:332`)
- Editing → Shown: Cancel or Escape (`EnigmaMessageList.swift:395`)
- Editing → Sent, may come back: Send (`EnigmaMessageList.swift:409`)
- Sent, may come back → Handed back: the reply never started: restoreResend() (`ChatViewModel.swift:2427`)
- Handed back → Editing: the row takes the text (`EnigmaMessageList.swift:349`)
- Editing → Shown: the message can no longer be edited (`EnigmaMessageList.swift:354`)

**Wrong states that can happen**

- **An open editor is closed, and its text lost, by a summary made in the background**
  - How: 1. A reply ends with the chat 90% full, and compactInBackground starts (3189, 3366). It does not look at open editors (3368). 2. Meanwhile the pencil works, as a background summary does not make the chat busy (460, 464). The person opens an earlier message and types. 3. The summary is kept (3391, 3489). 4. Every message it covers stops being editable (108), so the row gets no edit action (208) and clears the text (354). Closing is on purpose; losing the words without a sign is not said anywhere.
  - You would see: The editor closes while the person types, and what they typed is gone.
  - Code: `ChatViewModel.swift:3189`, `ChatViewModel.swift:3368`, `ChatViewModel.swift:464`, `ChatViewModel.swift:3391`, `ChatViewModel.swift:3489`, `EnigmaConversationLogic.swift:108`, `EnigmaMessageList.swift:126`, `EnigmaMessageList.swift:208`, `EnigmaMessageList.swift:354`
- **Two editors open, and sending the first drops the second's text**
  - How: Nothing closes an open editor when another pencil is pressed (330-333). Sending the earlier message hides everything after it (2387, 2392), and the later row goes with its text.
  - You would see: The later edit is gone, even if the resend fails and the chat comes back.
  - Code: `EnigmaMessageList.swift:331`, `EnigmaMessageList.swift:332`, `ChatViewModel.swift:2387`, `ChatViewModel.swift:2392`

**Checked and ruled out**

- The field writes back after Send and opens the editor again: The binding ignores a write once editedText is nil.

**Why this rating:** Typed words can vanish without a click by the person. It needs a chat near its limit, and the time a summary takes after a reply is just when someone may go back to edit.

**Check:** Traced: compactInBackground does not look at open editors; keep() makes covered messages uneditable; onChange(edit == nil) clears editedText. Loses typed text.

**Tests today:** EnigmaTests/ChatCopyTests.swift: testThePencilEditsInPlaceAndCancelOrEscapeChangesNothing - open, cancel, send, hand back, and closing when no longer editable; not that typed text survives; EnigmaTests/RequestLifecycleTests.swift: testEditingAMessageRewindsTheChatToItOnlyOnceTheNewReplyStarts - the view model's side; EnigmaTests/EnigmaConversationTests.swift: testThePencilEditsTheMessagesRegenerateCouldReplay - which messages can be edited

**Suggestion:** Keep one edit in the view model, (messageID, text), in place of per-row text and returnedEdit. Then hold a background summary while it is set, or put the text in the composer when the message is covered.

### F2-01 · A tool asking for permission

**Fragile** · ToolPermissionCoordinator · continuation, flag-cluster, timing, distributed

One permission card at a time. A tool waits on a stored continuation while the card shows, grants do not count for the first half second, and a refusal lasts for the reply. No type names these phases; they are read from four variables, and the card view keeps its own second half-second timer.

**Kept in**

- `pending` (`ToolPermissionCoordinator.swift:121`): the question on screen; nil means no card
- `continuation` (`ToolPermissionCoordinator.swift:122`): the tool that waits; nil means nobody waits
- `opened` (`ToolPermissionCoordinator.swift:123`): when the card opened, for the half-second guard
- `declinedInTurn` (`ToolPermissionCoordinator.swift:125`): what was refused in this reply, per chat
- `openedAt` (`ToolPermissionCoordinator.swift:178`): the start of the half second
- `isAwake` (`EnigmaAskCard.swift:117`): the view's own copy of "may be allowed now"

**States**

- Idle: pending == nil, continuation == nil
- Just opened: pending and continuation set, less than 500 ms since openedAt; only a refusal counts
- Waiting: pending and continuation set, 500 ms passed
- Refused for this reply: key in declinedInTurn[session]; asked again only next turn

**Moves**

- Idle → Just opened: authorize() for something not granted (`ToolPermissionCoordinator.swift:145`)
- Just opened → Waiting: 500 ms pass (`ToolPermissionCoordinator.swift:181`)
- Waiting → Idle: a button on the card: answer() then resolve() (`ToolPermissionCoordinator.swift:159`)
- Waiting → Idle: the request is cancelled: resolve(.deny) (`ToolPermissionCoordinator.swift:149`)
- Waiting → Refused for this reply: Don't allow, for a permission that stays declined (`ToolPermissionCoordinator.swift:150`)
- Refused for this reply → Idle: the next request starts: startTurn() (`ChatViewModel.swift:2901`)

**Checked and ruled out**

- pending set with no continuation, or the other way round: Both are set in one block with no await (145-147) and cleared in one block (165-167).
- A second tool asks while a card is open: It is refused without a card (141). The loops run calls one at a time, so this is only a safety net.
- A late cancel, or a click meant for the last card, answers a newer card: resolve() checks the request id, and answer() is sent with the id of the card that was clicked.
- A link card covers this card; when it goes, the second half of a double-click allows the tool: openedAt keeps ageing while the card is hidden, so the coordinator's guard is already spent. Only the view's own timer stops the click: the row is built again with isAwake false.

**Why this rating:** Correct today, but one safety rule (no grant by double-click) lives in two timers that do not know about each other, and in one case only the view's timer protects the person. Changing the card's look could remove it.

**Check:** Read in full. Half-second rule is in CardOpening and in the view's isAwake.

**Tests today:** EnigmaTests/ToolPermissionTests.swift: testCancellationWhileCardOpenDenies - cancel answers no; EnigmaTests/ToolPermissionTests.swift: testSecondRequestWhileOneIsOpenIsDenied - one card at a time; EnigmaTests/ToolPermissionTests.swift: testAClickMeantForOneCardNeverAnswersTheNext - id check; EnigmaTests/ToolPermissionTests.swift: testAGrantRightAfterACardOpensIsIgnoredButADeclineCounts - the half second; EnigmaTests/ToolPermissionTests.swift: testDontAllowLastsForTheReply - refusal lasts for the reply; EnigmaTests/ReplyLinksTests.swift: testALinkNeverAnswersTheCardAToolWaitsOn - link card over a tool card

**Suggestion:** private enum Phase { case idle; case asking(ToolPermissionRequest, CheckedContinuation<ToolPermissionAnswer, Never>, since: Instant) }, with the card reading "may allow" from the coordinator. Restart `since` when the card is shown again.

### F2-02 · What private text a chat holds, and where it may go

**Fragile** · ToolGrantStore, ChatSession, ChatViewModel · distributed, persisted, flag-cluster

A chat moves from holding nothing private, to holding contact details, message text or file text, and message text is tied to the companies it was allowed for. That is spread over five collections in the grant store, three saved flags on the chat, and a set in ProviderSearchAccess.

**Kept in**

- `alwaysGrants` (`ToolPermissions.swift:154`): lasting answers, saved in settings
- `conversationGrants` (`ToolPermissions.swift:155`): answers for one chat, in memory
- `sessionsWithMessageText` (`ToolPermissions.swift:156`): chats that hold message text, in memory
- `sessionsWithContactDetails` (`ToolPermissions.swift:158`): chats that hold names or numbers, in memory
- `messageTextDestinations` (`ToolPermissions.swift:161`): companies all of a chat's message text may go to
- `holdsMessageText` (`ChatDomain.swift:170`): the saved copy of the message-text mark
- `holdsContactDetails` (`ChatDomain.swift:173`): the saved copy of the contact mark
- `mayHoldLocalFileText` (`ChatDomain.swift:195`): files were used, read from the chat itself
- `declinedLocations` (`ProviderSearchAccess.swift:13`): chat and provider pairs refused the area

**States**

- Nothing private: no mark in either place
- Contact details: sessionsWithContactDetails has the chat
- Message text, allowed for some companies: sessionsWithMessageText has the chat, messageTextDestinations not empty
- Message text, this Mac only: sessionsWithMessageText has the chat, messageTextDestinations empty or nil

**Moves**

- Nothing private → Message text, allowed for some companies: a cloud tool returns message text, or a typed /messages in the cloud (`ToolPermissions.swift:211`)
- Message text, allowed for some companies → Message text, this Mac only: message text is read by a local model (`ToolPermissions.swift:214`)
- Message text, this Mac only → Message text, allowed for some companies: the share card is allowed (`ToolPermissions.swift:180`)
- Nothing private → Contact details: a tool returns contact details (`ToolPermissions.swift:228`)
- Message text, allowed for some companies → Message text, this Mac only: relaunch: marked again from the saved flag, with no company (`ChatViewModel.swift:641`)
- Message text, this Mac only → Nothing private: the chat is deleted, dropped or closed: endSession() (`ToolPermissions.swift:201`)

**Wrong states that can happen**

- **A removed chat still listed in declinedLocations**
  - How: endSession() clears only the store. ProviderSearchAccess keeps its entry until the app quits. Chat ids are never reused.
  - You would see: Nothing the person would see.
  - Code: `ChatViewModel.swift:1900`, `ToolPermissions.swift:201`, `ProviderSearchAccess.swift:13`

**Checked and ruled out**

- The store has a mark the saved chat lacks, so nothing asks after a relaunch: Both gates save the flag as soon as a tool returns text (saveToolMarks), and markMessageText(in:) sets both places.
- A chat is removed but its grants stay: All five places that remove a chat also call endToolSessions. Nothing makes a sixth one do it.

**Why this rating:** The answer to "may this chat go there?" is safe today, and falls back to asking. But some checks read the store only (mayLookUp, messageTextMayGo) and others read the store or the saved flag (chatHoldsMessageText), so they agree only because every writer sets both.

**Tests today:** EnigmaTests/ToolPermissionTests.swift: testMessageTextDestinationsOnlyNarrowUntilASharedAllow - companies only narrow; EnigmaTests/ToolPermissionTests.swift: testEndSessionClearsConversationGrantsAndMark - end of a chat; EnigmaTests/NativeToolRequestTests.swift: testMessageTextMarkSurvivesRelaunch - the saved flag; EnigmaTests/NativeToolRequestTests.swift: testCloudTurnAsksBeforeSendingMessageTextAllowedOnlyOnThisMac - the share card; EnigmaTests/MessagesAskTests.swift: testAnAllowedChatIsReadAgainWithoutAskingAndTheMarkIsSaved - the saved mark; EnigmaTests/ProviderSearchAccessTests.swift: testADeclineIsForOneChat - declined area per chat

**Suggestion:** One value per chat in one place: enum Holding { case nothing, contactDetails, messageText(allowedFor: Set<ToolDestination>) }, saved with the chat, and one removeChat(id) that ends everything.

### F2-09 · Reading a reply's Markdown while it streams

**Fragile** · ChatMarkdownStream · parser-mode, flag-cluster

The reader keeps the part of the reply it has finished with, and its place and mode in the rest. It has an incremental mode and a "read everything each time" mode it never leaves until a reset.

**Kept in**

- `settled` (`ChatMarkdown.swift:261`): the text already parsed for good; also the only sign that the reply was replaced
- `settledBlocks` (`ChatMarkdown.swift:262`): its blocks
- `settledIdentity` (`ChatMarkdown.swift:263`): the numbering so far
- `scan` (`ChatMarkdown.swift:264`): place and line state after settled
- `parsesWholeText` (`ChatMarkdown.swift:265`): the fallback mode
- `lastParsedLength` (`ChatMarkdown.swift:267`): for tests only
- `offset` (`ChatMarkdown.swift:272`): how far the scan has read
- `fence` (`ChatMarkdown.swift:274`): inside a code block
- `boundary` (`ChatMarkdown.swift:277`): where the settled part may grow to
- `stream` (`ChatMarkdownView.swift:134`): one reader per reply view

**States**

- Incremental: parsesWholeText == false, boundary == nil
- Boundary found: boundary set, used up in the same call
- Whole text: parsesWholeText == true

**Moves**

- Incremental → Boundary found: an empty line, then an unindented line outside code (`ChatMarkdown.swift:335`)
- Boundary found → Incremental: the chunk is parsed and kept (`ChatMarkdown.swift:295`)
- Incremental → Whole text: a link definition or an HTML block (`ChatMarkdown.swift:333`)
- Incremental → Whole text: a piece cannot be parsed (`ChatMarkdown.swift:313`)
- Whole text → Incremental: the reply no longer starts with settled: reset() (`ChatMarkdown.swift:281`)

**Not settled by reading**

- The reply is replaced while settled is still empty, so the old place and code-block state are used on new text. reset() runs only when the text does not start with settled (281), and every text starts with "". scan.offset then skips the start of the new text (329). A reply is replaced only by restartNativeReply, which first empties it, and EnigmaReplyView removes the Markdown view while the text is empty (528), which throws the reader away. It could go wrong only if the emptying and the new text reach the view in one update, for example in a hidden window. A test that calls blocks("one\n") and then blocks("```\na\n\nb\n```\n") on one reader would show the wrong blocks; whether SwiftUI ever skips the empty state needs a live check. Effect if so: A code block could be split in two until the reply ends.

**Checked and ruled out**

- Two settled parts disagree with a full parse: A test compares every prefix of many documents with a full parse.

**Why this rating:** Correct for text that only grows. That a replaced text is noticed depends on a view elsewhere being removed at the right moment.

**Check:** reset() only when text stops starting with settled, and everything starts with an empty settled. Reachability through SwiftUI not proven.

**Tests today:** EnigmaTests/ChatContextTests.swift: testStreamingBlocksMatchParsingTheWholeReplyAtEveryPrefix - growing text only; EnigmaTests/ChatContextTests.swift: testStreamingParsesOnlyTheUnsettledEndOfALongReply - cost

**Suggestion:** Keep the text already scanned, not only settled, and reset when the new text does not start with it. Then enum Mode { case incremental(Scan), wholeText }.

### F2-13 · Following the end of the chat

**Fragile** · ConversationScrollObserver.ObserverView · flag-cluster, timing, distributed

The list follows a growing reply until the reader scrolls away, and again once they come back or send. Seven flags, a delayed scroll, and a published copy for the button hold that between them.

**Kept in**

- `followsLatest` (`ConversationScrollObserver.swift:81`): the reader is at the end, or asked to be
- `isLiveScrolling` (`ConversationScrollObserver.swift:79`): a scroll gesture is under way
- `isSettlingDocumentLayout` (`ConversationScrollObserver.swift:78`): a size change is still settling, so moves are not the reader's
- `isAdjustingScroll` (`ConversationScrollObserver.swift:77`): our own scroll is running
- `hasPositionedInitially` (`ConversationScrollObserver.swift:80`): the first scroll to the end is done
- `pendingScroll` (`ConversationScrollObserver.swift:73`): a scroll 30 ms from now
- `seenSends` (`ConversationScrollObserver.swift:55`): sends already shown
- `contentRevision` (`ConversationScrollObserver.swift:52`): the content last seen
- `observedScroll` (`ConversationScrollObserver.swift:74`): the scroll view watched; nil when detached
- `farthestFromEnd` (`ConversationScrollObserver.swift:84`): how far away this gesture got
- `previousClipBounds` (`ConversationScrollObserver.swift:75`): to tell a move from a size change
- `previousDocumentSize` (`ConversationScrollObserver.swift:76`): the same
- `isAway` (`ConversationScrollObserver.swift:9`): the published copy, for the button
- `observer` (`ConversationScrollObserver.swift:10`): the way back from the button

**States**

- Detached: observedScroll == nil
- Following: followsLatest, no pendingScroll
- Following, scroll due: followsLatest, pendingScroll set
- Settling: isSettlingDocumentLayout
- Gesture: isLiveScrolling, followsLatest false
- Reading away: followsLatest false, no gesture

**Moves**

- Detached → Following: the view joins a window: connect() (`ConversationScrollObserver.swift:96`)
- Following → Settling: the chat or the list changes size (`ConversationScrollObserver.swift:174`)
- Settling → Following, scroll due: the scroll is planned (`ConversationScrollObserver.swift:220`)
- Following, scroll due → Following: 30 ms pass (`ConversationScrollObserver.swift:236`)
- Following → Gesture: a scroll gesture starts (`ConversationScrollObserver.swift:180`)
- Gesture → Following: it ends at the end of the chat (`ConversationScrollObserver.swift:188`)
- Gesture → Reading away: it ends elsewhere (`ConversationScrollObserver.swift:188`)
- Following → Reading away: a key or a wheel click moves the text (`ConversationScrollObserver.swift:212`)
- Reading away → Following, scroll due: a message is sent (`ConversationScrollObserver.swift:61`)
- Reading away → Following: the arrow button or Command-Down (`ConversationScrollObserver.swift:148`)

**Wrong states that can happen**

- **isSettlingDocumentLayout left true after the layout has settled**
  - How: A reply grows (174), and within 30 ms the reader starts a gesture that ends away from the end. beginScrolling cancels the planned scroll (183), the only place that clears the flag (240), and does not clear it itself. Until the next size change, a move by VoiceOver or code is then ignored at 205.
  - You would see: Scrolling back to the end with VoiceOver might not start following again. The next text that arrives puts it right.
  - Code: `ConversationScrollObserver.swift:174`, `ConversationScrollObserver.swift:183`, `ConversationScrollObserver.swift:240`, `ConversationScrollObserver.swift:205`

**Not settled by reading**

- Following while a trackpad gesture still coasts. A send clears isLiveScrolling and follows (61-62), but the gesture's last events still come. boundsChanged sees recent wheel input, so it is not taken for layout (204-205), sets followsLatest false (212) and cancels the scroll (213). It needs a send within the coasting time. A live check with a trackpad, flick up then Return at once, would settle it. Effect if so: The message just sent would stay out of view.

**Checked and ruled out**

- Our own scroll is read as the reader's: isAdjustingScroll is set and cleared around it with no await.

**Why this rating:** It works and is well tested, but the rules live in which flags each of ten callbacks sets or forgets. A small change to one is easy to get wrong.

**Check:** Trackpad coasting after Return needs a live check.

**Tests today:** EnigmaTests/ScreenViewTests.swift: testRemovingWaitingRowKeepsFollowingButLiveScrollStillReleases - settling and gestures; EnigmaTests/ScreenViewTests.swift: testGoingBackToTheEndFollowsAgain - the button; EnigmaTests/ScreenViewTests.swift: testOnlyANewSendBringsTheReaderBackToTheEnd - sends; EnigmaTests/ScreenViewTests.swift: testConversationScrollPreservesReadingPositionAcrossLayoutAndStreaming - reading away; EnigmaTests/EnigmaConversationTests.swift: testSendingAfterScrollingUpBringsTheMessageIntoViewWithAndWithoutReduceMotion - sends in the window

**Suggestion:** enum Mode { case detached, following(due: DispatchWorkItem?, settling: Bool), gesture(farthest: CGFloat), away }, with every callback going through one move(to:).

### F2-15 · Putting a revised text back

**Fragile** · SelectionRevision, ChatViewModel · leaky-enum, distributed, task-handle

A Status enum says ready, applying, sent or failed, but whether the card shows, whether it pastes by itself, why it failed, and that a paste is running are kept beside it.

**Kept in**

- `status` (`ConversationContext.swift:216`): ready, applying, sent, failed
- `automatic` (`ConversationContext.swift:215`): pastes by itself, and hides the card
- `problem` (`ConversationContext.swift:218`): why it failed
- `selectionRevisions` (`ChatViewModel.swift:151`): one per reply
- `isApplyingSelection` (`ChatViewModel.swift:152`): a paste is running
- `replacementTask` (`ChatViewModel.swift:161`): the automatic paste
- `selectionEditRequest` (`ChatViewModel.swift:158`): the request that may end in a revision

**States**

- Automatic, waiting: automatic, status ready, card hidden
- Ready: not automatic, status ready
- Applying: status applying, isApplyingSelection
- Sent: status sent
- Failed: status failed, problem may say why

**Moves**

- Automatic, waiting → Applying: the paste task runs (`ChatViewModel.swift:2990`)
- Ready → Applying: Replace text (`ChatViewModel.swift:2990`)
- Applying → Sent: the paste went out (`ChatViewModel.swift:2994`)
- Applying → Failed: it did not (`ChatViewModel.swift:2994`)
- Applying → Ready: an automatic paste failed: shown as a fresh card (`ChatViewModel.swift:3000`)
- Automatic, waiting → Ready: automatic replacing is turned off (`ChatViewModel.swift:660`)

**Wrong states that can happen**

- **status ready with problem still set**
  - How: An automatic paste fails: problem is set (2995), then status goes back to ready (3000).
  - You would see: Nothing: the card shows the problem only when failed.
  - Code: `ChatViewModel.swift:2995`, `ChatViewModel.swift:3000`, `SelectionCards.swift:119`

**Checked and ruled out**

- Automatic and ready, with no paste coming: the card stays hidden: If applySelectionRevision returned at its first guard (2985), nothing would clear `automatic`, and the window hides automatic cards (AppShellView 1534). Today it does not: finishGeneration makes the task (3156) and clears activeRequest (3176) with no await between, and the next queued message is started by a task made later (3119). Stop does not cancel this task. Only that order prevents it.

**Why this rating:** The enum looks complete but is not: "hidden and waiting to paste" is a state it does not name, and only task order keeps it from getting stuck.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testAutomaticCloudRevisionAppliesOnlyPayloadAndHidesTheCard - automatic; EnigmaTests/SelectionContextTests.swift: testAFailedAutomaticReplacementReportsItWasNotSent - failure; EnigmaTests/SelectionContextTests.swift: testAFailedRevisionKeepsItsTextInACard - failed request; EnigmaTests/SelectionContextTests.swift: testEnablingAutomaticModeMidResponseDoesNotApplyThatResponse - the setting

**Suggestion:** enum Status { case pastesByItself, ready, applying, sent, failed(String?) }, and have applySelectionRevision fall back to .ready whenever it returns early.

### F2-05 · Opening places in Apple Maps

**Tidy** · MapCardOpening · flag-cluster

While one Open in Maps is looking places up, other clicks on the same card are ignored.

**Kept in**

- `isRunning` (`MapCard.swift:161`): true while a click is being handled
- `opening` (`MapCard.swift:194`): one per map card

**States**

- Ready: isRunning == false
- Opening: isRunning == true

**Moves**

- Ready → Opening: Open in Maps or a pin is clicked (`MapCard.swift:165`)
- Opening → Ready: the work returns (`MapCard.swift:166`)

**Wrong states that can happen**

- **Clicks are ignored with nothing shown**
  - How: Click a pin, then click again within the two-second lookup: run() returns at 164. isRunning is not published, so the button does not dim.
  - You would see: A click seems to do nothing for up to two seconds.
  - Code: `MapCard.swift:164`, `MapCard.swift:161`, `MapCard.swift:92`

**Not settled by reading**

- isRunning stays true for good. The lookups have a time limit, but openInMaps and openMaps are awaited without one (101, 103). If MapKit never returned, the flag would stay true. A test on a real Mac with Maps blocked would settle it. Effect if so: The map card's buttons would do nothing until the card is drawn anew.

**Why this rating:** Harmless, but the busy state is invisible to the person.

**Tests today:** EnigmaTests/MapCardTests.swift: testOpeningIgnoresClicksWhileRunning - second click ignored

**Suggestion:** Make it @Observable (or a @State Bool) and dim the button while it is true.

### F2-06 · The steps of a reply

**Tidy** · AssistantActivity · leaky-enum, optional-as-state

A Phase enum says what the request is doing, but seven fields beside it carry the rest: the step it ended in, the steps passed, the sources, which sources count, and a finished-long-ago mode shown by an empty list.

**Kept in**

- `phase` (`AssistantActivity.swift:71`): what the request does now, or how it ended
- `phases` (`AssistantActivity.swift:72`): each step once; empty means "a saved reply, no steps"
- `currentStep` (`AssistantActivity.swift:75`): the step it is in or ended in
- `sources` (`AssistantActivity.swift:76`): sources found so far
- `selectedSourceIDs` (`AssistantActivity.swift:77`): nil until the used sources are known, then a filter
- `notice` (`AssistantActivity.swift:78`): a line over the reply
- `answeredBy` (`AssistantActivity.swift:79`): another model that answered
- `used` (`AssistantActivity.swift:81`): tools that worked
- `searches` (`AssistantActivity.swift:83`): what was sent, kept across a restart

**States**

- Running: phase not terminal
- Running, sources chosen: phase not terminal, selectedSourceIDs != nil
- Ended: phase completed, cancelled or failed; currentStep keeps the step it ended in
- Saved reply: phase completed and phases == []

**Moves**

- Running → Running: a new step (`AssistantActivity.swift:132`)
- Running → Running, sources chosen: .sourcesSelected (`AssistantActivity.swift:143`)
- Running → Ended: .phase(completed, cancelled or failed) (`AssistantActivity.swift:132`)
- Running → Running: the request runs again: a new value that keeps searches (`ChatViewModel.swift:1780`)
- Ended → Saved reply: built from saved sources (`AssistantActivity.swift:168`)

**Wrong states that can happen**

- **Reading sources, with a count from an earlier search**
  - How: A second search in one turn passes on only the step, not its pages (2818), while sources still holds the first search's pages (114). The new pages come with the next .sourcesSelected (1629).
  - You would see: "Reading sources (3)…" can show the first search's number for a moment.
  - Code: `ChatViewModel.swift:2818`, `AssistantActivity.swift:114`, `ChatViewModel.swift:1629`

**Checked and ruled out**

- A step arrives after the reply ended: apply() returns at 128 once the phase is terminal. Notices, tools used and searches sent are let through on purpose.
- A source is listed but was not selected: selectedSourceIDs filters every later source (136) and sources is emptied when a selection arrives (142). So the row text "not used in the answer" can never show.

**Why this rating:** One struct, one mutating function, and good tests. Two of the sentinels (an empty list, a nil set) would read better as cases.

**Tests today:** EnigmaTests/WebSearchTests.swift: testActivityDeduplicatesSourcesAndPreservesBudgetSelection - selection; EnigmaTests/EnigmaConversationTests.swift: testTheStepARequestEndedInShowsHowItEnded - how it ended; EnigmaTests/EnigmaConversationTests.swift: testAFinishedRequestsLineStaysOnlyWithSomethingToSay - saved replies; EnigmaTests/NativeToolRequestTests.swift: testARestartedReplyKeepsTheSearchesAlreadySent - restart

**Suggestion:** enum Stage { case running(step), ended(Outcome, during: step), saved }. Remove sourceDetail's dead text, or the filter that makes it dead.

### F2-08 · The check mark after Copy

**Tidy** · ChatCopyButton · timing, task-handle

A copy button shows a check mark for 1.5 seconds. A Bool and a stored task hold that together. The revision card does the same thing in another way, with a counter.

**Kept in**

- `copied` (`ChatCopy.swift:308`): the check mark shows
- `reset` (`ChatCopy.swift:309`): the task that takes it away
- `keyboardCopies` (`ChatCopy.swift:305`): counts copies made from the keyboard
- `copied` (`SelectionCards.swift:25`): the revision card's version: a counter

**States**

- Resting: copied == false
- Confirmed: copied == true, reset running

**Moves**

- Resting → Confirmed: a click that copied, or a keyboard copy (`ChatCopy.swift:338`)
- Confirmed → Confirmed: copied again: the time starts over (`ChatCopy.swift:339`)
- Confirmed → Resting: 1.5 s pass (`ChatCopy.swift:342`)
- Confirmed → Resting: the button goes away (`ChatCopy.swift:329`)

**Checked and ruled out**

- The check mark stays for good, or an old task clears a new one: confirm() cancels the last task first, a cancelled task changes nothing (342), and going away clears both.

**Why this rating:** Correct. The same lifecycle is written twice, in two styles.

**Tests today:** EnigmaTests/ChatCopyTests.swift: testCopyCodeButtonCopiesTheTerminalCommandsAndShowsACheckMarkBriefly - the whole cycle; EnigmaTests/EnigmaConversationTests.swift: testRevisionCardCopiesAndComparesWithTheOriginal - the card's Copy

**Suggestion:** Use the card's form in both: @State copies = 0 with .task(id: copies). It needs no stored task and no onDisappear.

### F2-11 · Colouring code line by line

**Tidy** · CodeHighlighter · parser-mode, flag-cluster

What a line's colours depend on from the line before: an open string or comment, a continued command, a here-document, an HTML tag. In a shell line, five more local flags say what the next word is.

**Kept in**

- `open` (`CodeHighlighter.swift:46`): inside a comment or string that has not ended
- `continuesCommand` (`CodeHighlighter.swift:48`): the last line ended in a backslash
- `continuedExpectsCommand` (`CodeHighlighter.swift:50`): what the next word would have been
- `hereDocument` (`CodeHighlighter.swift:52`): inside a here-document, until this word
- `insideTag` (`CodeHighlighter.swift:54`): inside an HTML tag
- `braceDepth` (`CodeHighlighter.swift:56`): open CSS braces
- `hasPrompts` (`CodeHighlighter.swift:44`): a terminal session with output
- `expectsCommand` (`CodeHighlighter.swift:240`): the next word is a command
- `expectsTarget` (`CodeHighlighter.swift:242`): the next word is a file or an end word
- `opensHereDocument` (`CodeHighlighter.swift:243`): that word ends a here-document
- `assigns` (`CodeHighlighter.swift:245`): after export or local
- `substitutions` (`CodeHighlighter.swift:247`): what to go back to after each $( )
- `index` (`CodeHighlighter.swift:382`): the scanner's place
- `continues` (`ChatCopy.swift:25`): the same continuation rule, written again for Copy

**States**

- Plain line: nothing carried over
- In a string or comment: open != nil
- Continued command: continuesCommand == true
- Here-document: hereDocument != nil
- Output: hasPrompts and no prompt on the line

**Moves**

- Plain line → In a string or comment: a quote with no partner (`CodeHighlighter.swift:251`)
- Plain line → Continued command: a trailing backslash (`CodeHighlighter.swift:276`)
- Plain line → Here-document: <<WORD (`CodeHighlighter.swift:339`)
- Here-document → Plain line: the end word on its own line (`CodeHighlighter.swift:261`)
- Continued command → Plain line: a line without a trailing backslash (`CodeHighlighter.swift:276`)

**Wrong states that can happen**

- **continuesCommand true through a here-document**
  - How: "cat <<EOF \": 276 sets continuesCommand, 339 sets hereDocument. The document's lines return at 264, before 276 can clear it. The first line after the end word is read as a continuation (265).
  - You would see: The next command is not coloured. The text is right.
  - Code: `CodeHighlighter.swift:276`, `CodeHighlighter.swift:339`, `CodeHighlighter.swift:264`, `CodeHighlighter.swift:265`
- **expectsTarget still true after its target**
  - How: "> $FILE next": the $ branch (288-307) does not clear expectsTarget, so "next" is coloured as a path (334).
  - You would see: One word has the wrong colour.
  - Code: `CodeHighlighter.swift:288`, `CodeHighlighter.swift:314`, `CodeHighlighter.swift:334`
- **A comment that ends in a backslash counts as continued**
  - How: 276 looks at the raw line before the comment is read. In a session with prompts the next output line is coloured as a command, and Copy keeps it (ChatCopy 34, 27-29).
  - You would see: One line of output could be copied with the command. Very rare.
  - Code: `CodeHighlighter.swift:276`, `CodeHighlighter.swift:282`, `ChatCopy.swift:34`, `ChatCopy.swift:28`

**Why this rating:** Wrong states change colours in rare lines, and in one very rare case a copied line.

**Tests today:** EnigmaTests/CodeHighlighterTests.swift: testHereDocumentBodyStaysPlainUntilItsEndWord - here-documents; EnigmaTests/CodeHighlighterTests.swift: testContinuationKeepsWhetherTheNextWordIsACommand - continuation; EnigmaTests/CodeHighlighterTests.swift: testShellStringsCarryAcrossLines - strings; EnigmaTests/ChatCopyTests.swift: testTerminalCommandKeepsItsBackslashContinuationLinesAsTheyAre - the copy side

**Suggestion:** One enum Carry { case none, string(close), hereDocument(end), continued(expectsCommand) }, since only one can hold at a time, and one enum for the next word: command, target, endWord, argument.

### F2-16 · What the revision card shows

**Tidy** · SelectionRevisionCard · view-state, flag-cluster

The card shows the proposed text, the original, or an editor, held in two Bools that must not both be true. Which words are marked is a separate value that carries the text it belongs to.

**Kept in**

- `editing` (`SelectionCards.swift:22`): the editor is open
- `showsOriginal` (`SelectionCards.swift:23`): the original shows instead
- `marks` (`SelectionCards.swift:24`): the changed words, with the text they are for
- `original` (`SelectionCards.swift:15`): nil once the selection is gone

**States**

- Proposed text: both false
- Original: showsOriginal
- Editor: editing

**Moves**

- Proposed text → Original: Show original (`SelectionCards.swift:152`)
- Original → Proposed text: Show edit (`SelectionCards.swift:152`)
- Original → Editor: Edit (`SelectionCards.swift:135`)
- Editor → Proposed text: Done (`SelectionCards.swift:135`)
- Editor → Proposed text: Replace text, or it was sent (`SelectionCards.swift:159`)

**Checked and ruled out**

- editing and showsOriginal both true: Edit clears showsOriginal, and Show original is hidden while editing.
- showsOriginal true with no original: an empty card with no way back: It would draw "" (88) and hide the button (151). The selection can be removed only in the compact panel (AppShellView 1208), which is not open while a reply's card shows: the panel turns into the window when the request starts, and a new selection starts a new chat (366, 378).
- Marks from an older text: marks remembers its text and is ignored for another (212).

**Why this rating:** Two Bools for three modes. A Remove button for the selection in the main window would make the empty card reachable.

**Tests today:** EnigmaTests/EnigmaConversationTests.swift: testRevisionCardEditsAndReplacesThroughTheSameClosures - editor and replace; EnigmaTests/EnigmaConversationTests.swift: testRevisionCardCopiesAndComparesWithTheOriginal - original

**Suggestion:** @State private var shows = Shown.proposal, with enum Shown { case proposal, original, editor }, and show the original only while there is one.

### F2-19 · Whether a chat's summary still counts

**Tidy** · ChatSummary, ChatCompactor · derived-ladder, distributed, persisted

A summary counts only while the last message it covers is in the chat. No flag says so: each reader looks for that message again and treats "not found" as "no summary".

**Kept in**

- `throughMessageID` (`ChatCompaction.swift:8`): the last message covered
- `summarizedThrough` (`EnigmaConversationLogic.swift:91`): the transcript's copy of it

**States**

- No summary: summary == nil
- In force: the covered message is in the chat
- Orphaned: summary set, its message is gone

**Moves**

- No summary → In force: a compaction is kept (`ChatViewModel.swift:3489`)
- In force → In force: a later compaction folds it in (`ChatCompaction.swift:135`)
- In force → No summary: a covered message is replaced: commitResend() (`ChatViewModel.swift:2411`)

**Not settled by reading**

- A person's own message is taken for the summary turn. The trimmer knows a summary turn by its words (286-288): the fixed first line, and the reply "Understood.". A pasted first line answered with exactly that word would match. It would only be dropped last instead of first. Effect if so: Nothing the person would notice.

**Checked and ruled out**

- Orphaned summary: Only commitResend removes messages from a chat for good, and it clears the summary. keep() also refuses one whose message is gone. The readers handle it anyway.

**Why this rating:** Four places repeat "is it still in the chat?" (compact, applying, canSummarize, the transcript), and they agree today.

**Tests today:** EnigmaTests/ChatCompactionTests.swift: testCompactionResultAfterEditIsDiscarded - edits; EnigmaTests/ChatCompactionTests.swift: testRecompactionFoldsInTheSavedSummary - folding; EnigmaTests/ChatCompactionTests.swift: testSummaryTurnIsDroppedLast - the summary turn; EnigmaTests/EnigmaConversationTests.swift: testThePencilEditsTheMessagesRegenerateCouldReplay - the transcript's reading

**Suggestion:** Add one func summaryInForce(_ session) -> (summary, coveredCount)? and use it in all four. canCompact's `existing != nil` half has no caller in the app.

### F2-20 · Whose search a cloud turn uses

**Tidy** · NativeToolPlan, ChatViewModel · distributed, flag-cluster, derived-ladder

A cloud turn starts with the provider's search or Enigma's, may ask first, and may run again once for each of two reasons. The plan's inputs and six locals in the view model hold where it is.

**Kept in**

- `providerSearch` (`AssistantToolbox.swift:22`): the provider may search
- `searchDeclined` (`AssistantToolbox.swift:25`): the person said no: no search at all
- `inputs` (`AssistantToolbox.swift:36`): what the plan is made again from; nil for turns with files or a picture
- `searchApproved` (`ChatViewModel.swift:1356`): the person allowed it, now or before
- `fellBack` (`ChatViewModel.swift:1391`): already run again without the provider's search
- `started` (`ChatViewModel.swift:1413`): this run has shown text or called a tool

**States**

- Provider search, not approved: searchBackend == .provider, searchApproved false
- Provider search, approved: searchBackend == .provider, searchApproved true
- Enigma's search: searchBackend == .enigma
- No search: searchBackend == nil

**Moves**

- Provider search, not approved → Provider search, approved: the card is allowed (`ChatViewModel.swift:1360`)
- Provider search, not approved → No search: the card is refused (`ChatViewModel.swift:1363`)
- Provider search, not approved → Provider search, approved: message text turned up: run again after asking (`ChatViewModel.swift:1457`)
- Provider search, not approved → No search: the same, refused (`ChatViewModel.swift:1459`)
- Provider search, approved → Enigma's search: the provider cannot search, and the reply has not started (`ChatViewModel.swift:1461`)

**Checked and ruled out**

- The turn restarts for message text a second time, and fails: After one restart the search is either allowed or gone, and the gate restarts only when it is neither (1557).
- Falls back after the reply has begun, and writes it twice: started is checked first.

**Why this rating:** Correct and heavily tested. "At most once each" rests on two Bools and a third place that decides whether the gate restarts.

**Tests today:** EnigmaTests/NativeToolPlanTests.swift: testRemadeWithoutProviderSearch - the plan; EnigmaTests/NativeToolPlanTests.swift: testWithoutSearch - refused; EnigmaTests/NativeToolRequestTests.swift: testUnavailableBeforeReplyFallsBackOnce - fallback; EnigmaTests/NativeToolRequestTests.swift: testRestartThenUnavailableFallsBack - both; EnigmaTests/NativeToolRequestTests.swift: testRestartDeclinedHasNoSearch - refused on restart

**Suggestion:** enum TurnSearch { case provider(approved: Bool), enigma, none(declined: Bool) } on the plan, with one next(after: error, started:) that returns the next run or nil.

### F2-21 · What state a reply's row is in

**Tidy** · ConversationTranscript, EnigmaReplyView · derived-ladder, distributed

A row is preparing, streaming, finished, failed or saved. That is worked out from the messages, the running activity and a Bool, in the transcript and again in the view.

**Kept in**

- `message` (`EnigmaConversationLogic.swift:35`): nil while the request prepares
- `activity` (`EnigmaConversationLogic.swift:37`): the request's, or a saved reply's
- `isLatest` (`EnigmaConversationLogic.swift:39`): the character sits here
- `isInProgress` (`EnigmaConversationLogic.swift:41`): the running reply
- `question` (`EnigmaConversationLogic.swift:96`): the message this reply answers
- `inSummary` (`EnigmaConversationLogic.swift:99`): still inside the summarized part
- `questionInSummary` (`EnigmaConversationLogic.swift:100`): the question was
- `actedLater` (`EnigmaConversationLogic.swift:150`): a later turn changed files or sent messages
- `failure` (`EnigmaMessageList.swift:503`): the card in place of the status line

**States**

- Preparing: message == nil, activity set
- Streaming: message set, isInProgress
- Finished: message set, not isInProgress, no failure
- Failed: failure set
- Saved: message set, activity built from saved sources or nil

**Moves**

- Preparing → Streaming: the reply is added to the chat (`ChatViewModel.swift:2591`)
- Streaming → Finished: the request ends (`ChatViewModel.swift:3176`)
- Streaming → Failed: the request fails (`ChatViewModel.swift:3057`)
- Finished → Saved: relaunch: activity comes from saved sources (`EnigmaConversationLogic.swift:115`)

**Checked and ruled out**

- In progress on a row that is not the running reply: Only the last row can be in progress, and activity and activeRequest are set and cleared together.
- The character's place and the rows disagree about whether a reply is preparing: The same test, "activity is set and the last message is not a reply", is written three times and must stay the same.

**Why this rating:** A pure function of its inputs, so it cannot get stuck. The rule is only repeated.

**Tests today:** EnigmaTests/EnigmaConversationTests.swift: testTranscriptPutsTheCharacterBesideTheLatestReplyAndKeepsItsSlotAsTheReplyArrives - preparing to streaming; EnigmaTests/EnigmaConversationTests.swift: testEveryPlainChatReplyCanBeRegenerated - regenerate; EnigmaTests/EnigmaConversationTests.swift: testAFailedReplyShowsItsCardAndTriesAgain - failure

**Suggestion:** Give Reply an enum Stage { case preparing(activity), streaming(message, activity), finished(message, activity?) } and share one isPreparing(messages:activity:).

### F2-03 · A clicked link that asks first

**Leave as is** · ReplyLinks · optional-as-state, timing

In a chat that holds message text a link waits on a card. Whether a card is open is the optional `pending`, plus the time it opened.

**Kept in**

- `pending` (`ReplyLinks.swift:15`): the link on the card; nil means no card
- `opened` (`ReplyLinks.swift:19`): start of the half second in which Open does not count
- `asksFirst` (`ReplyLinks.swift:17`): whether this chat's links ask

**States**

- No card: pending == nil
- Just opened: pending set, under 500 ms
- Waiting: pending set, 500 ms passed

**Moves**

- No card → Just opened: a link is clicked: holds() (`ReplyLinks.swift:26`)
- Waiting → Just opened: another link is clicked: it takes the card (`ReplyLinks.swift:26`)
- Waiting → No card: Open or Don't open (`ReplyLinks.swift:35`)
- Waiting → No card: another chat is opened: close() (`ChatViewModel.swift:67`)

**Checked and ruled out**

- An answer for the first link opens the second: Each click makes a new id, and answer() checks it.

**Why this rating:** Two variables, four short functions, all in one small type, and every path is tested.

**Tests today:** EnigmaTests/ReplyLinksTests.swift: testOpenOpensTheAddressShownAndNothingElseDoes - ids; EnigmaTests/ReplyLinksTests.swift: testTheSecondHalfOfADoubleClickCannotOpenALink - the half second; EnigmaTests/ReplyLinksTests.swift: testLeavingTheChatClosesTheCardWithoutOpening - closing

**Suggestion:** Fine as it is: one optional holds the state, and the type is 30 lines.

### F2-04 · Looking up a place with a time limit

**Leave as is** · MapCardOpener.lookUp · continuation, timing

A map lookup races a two-second timer. Whichever comes first resumes the one waiting continuation.

**Kept in**

- `claimed` (`MapCard.swift:148`): true once the answer or the timer has won
- `timer` (`MapCard.swift:130`): the two-second limit

**States**

- Looking up: claimed == false
- Answered: claimed == true, by the callback
- Timed out: claimed == true, by the timer

**Moves**

- Looking up → Answered: MapKit calls back (`MapCard.swift:137`)
- Looking up → Timed out: two seconds pass (`MapCard.swift:132`)

**Checked and ruled out**

- The continuation is resumed twice, or never: claim() lets only the first one through, both run on the main actor, and the timer always fires.

**Why this rating:** A small, standard pattern in one function.

**Tests today:** EnigmaTests/MapCardTests.swift: testLookUpGivesUpWhenMapKitNeverAnswers - the time limit

**Suggestion:** Fine as it is. A one-shot guard is the usual shape for a callback that races a timer.

### F2-12 · Colours kept for a streamed code block

**Leave as is** · CodeHighlightCache · optional-as-state, parser-mode

The cache keeps the lines it has coloured and the state after them, and starts again when the text or language changes.

**Kept in**

- `key` (`CodeHighlighter.swift:494`): language, prompts and palette; nil before first use
- `source` (`CodeHighlighter.swift:496`): lines read
- `text` (`CodeHighlighter.swift:497`): their colours
- `state` (`CodeHighlighter.swift:498`): the line state after them
- `highlights` (`ChatMarkdownView.swift:173`): one cache per block view

**States**

- Empty: key == nil
- Reading on: key matches and the code starts with source
- Starting again: key or text differs

**Moves**

- Empty → Reading on: the first call (`CodeHighlighter.swift:505`)
- Reading on → Starting again: another palette or language, a first prompt line, or other text (`CodeHighlighter.swift:505`)

**Checked and ruled out**

- Old colours on new code: The check compares all of source with the new code (505), and the unfinished last line is never kept.

**Why this rating:** A plain cache with one reset rule in one function. Its check covers everything it has read, which ChatMarkdownStream's does not.

**Tests today:** EnigmaTests/CodeHighlighterTests.swift: testStreamedCodeHighlightsOnlyTheLinesItHasNotSeen - reading on; EnigmaTests/CodeHighlighterTests.swift: testCacheStartsAgainWhenTheCodeNoLongerExtendsWhatItRead - other text; EnigmaTests/CodeHighlighterTests.swift: testCacheStartsAgainWhenTheCodeOrLanguageChanges - reset

**Suggestion:** Fine as it is.

### F2-17 · Room left for tool results in a turn

**Leave as is** · ToolStepBudget · optional-as-state, call-order

A tool turn measures its request, sizes results to the room left, shrinks old results, and finally takes the tools away. A second counter does the same for tools the CLIs run themselves.

**Kept in**

- `state` (`ToolStepBudget.swift:22`): the last measurement; nil means unlimited
- `calls` (`ToolStepBudget.swift:51`): calls made by a CLI in this turn

**States**

- Not measured: state == nil: results may be any size up to their cap
- Room left: state set, a smallest result fits
- Full: state set, nothing fits: answer without tools
- Told to answer: calls 25 to 28
- Stopped: calls over 28

**Moves**

- Not measured → Room left: the loop measures before its first step (`ToolStepBudget.swift:26`)
- Room left → Room left: a result is added (`ToolStepBudget.swift:31`)
- Room left → Full: even shrunk results leave no room (`ToolStepBudget.swift:70`)
- Room left → Told to answer: the 25th call (`ToolStepBudget.swift:56`)
- Told to answer → Stopped: the 29th call (`ToolStepBudget.swift:56`)

**Wrong states that can happen**

- **A turn that runs again starts with calls already counted**
  - How: A provider-search restart keeps the same budget (1466), and nothing sets calls back to 0.
  - You would see: A CLI turn that restarts has fewer than 24 calls left. Hardly noticeable.
  - Code: `ChatViewModel.swift:1294`, `ChatViewModel.swift:1466`, `ToolStepBudget.swift:55`

**Checked and ruled out**

- A tool runs before anything was measured, so its result has no limit: All four loops measure before their first step: local, API, Claude Code and Codex. The type does not enforce it, and the cap still applies.
- Two calls at once are sized against the same room: Codex calls go through a one-at-a-time actor, and Claude Code's are answered inside the reading loop.

**Why this rating:** Small, locked and tested. "nil means unlimited" is the only thing to remember.

**Tests today:** EnigmaTests/ToolStepBudgetTests.swift: testAnswersWithoutToolsWhenShrinkingIsNotEnough - full; EnigmaTests/ToolStepBudgetTests.swift: testStillOverBudgetShrinksTheNewestToo - shrinking; EnigmaTests/ToolStepBudgetTests.swift: testCLIRoutesSizeResultsFromEstimate - CLI routes; EnigmaTests/NativeToolRequestTests.swift: testFallbackRunKeepsTheTurnsBudget - run again

**Suggestion:** Fine as it is. Taking the first measurement in init would remove the nil.

### F2-18 · One step of the local tool loop

**Leave as is** · LocalToolAgent.runStreaming · derived-ladder, flag-cluster

Each step streams text and ends in an answer, a tool call, a cut-off or an error. The loop works that out from three locals once the stream ends.

**Kept in**

- `finished` (`AgentToolLoop.swift:189`): the whole message; nil means the stream broke off
- `wasCutOff` (`AgentToolLoop.swift:190`): the reply hit its limit
- `emittedText` (`AgentToolLoop.swift:183`): an earlier step already showed text
- `searches` (`AgentToolLoop.swift:182`): where search results sit, for shrinking
- `offersTools` (`AgentToolLoop.swift:186`): this step may call tools

**States**

- Streaming: finished == nil
- Answered: finished with no tool call
- Calling a tool: finished with a call
- Broken off: the stream ended, finished == nil

**Moves**

- Streaming → Answered: the message has no call (`AgentToolLoop.swift:211`)
- Streaming → Calling a tool: the message has a call (`AgentToolLoop.swift:217`)
- Calling a tool → Streaming: the result is added, next step (`AgentToolLoop.swift:226`)
- Streaming → Broken off: no message came (`AgentToolLoop.swift:207`)

**Checked and ruled out**

- A tool is run from a stream that was cut short: A call runs only from a finished message, and cancellation is checked before and after.
- A tool call on a step without tools: It throws the step limit.

**Why this rating:** Locals in one function, checked in one place, top to bottom.

**Tests today:** EnigmaTests/LocalToolStreamingTests.swift: testLocalStreamCutMidCallRunsNothing - cut mid-call; EnigmaTests/LocalToolStreamingTests.swift: testLengthAfterTextEndsTheAnswerAndKeepsTheServer - cut-off text

**Suggestion:** Fine as it is. The ladder reads in order and nothing outlives the step.
