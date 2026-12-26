# Chat core: sending, queue, saved chats, failures

26 state machines: 5 with a bug, 8 fragile, 8 to tidy, 5 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F1-05](#f1-05--regenerating-or-editing-a-message) Regenerating or editing a message (bug)
- [F1-13](#f1-13--the-context-rings-number) The context ring's number (bug)
- [F1-18](#f1-18--cards-that-arrive-before-their-reply-is-in-the-chat) Cards that arrive before their reply is in the chat (bug)
- [F1-19](#f1-19--the-one-time-line-above-the-next-reply) The one-time line above the next reply (bug)
- [F1-20](#f1-20--autos-last-decision-shown-until-something-replaces-it) Auto's last decision, shown until something replaces it (bug)
- [F1-01](#f1-01--one-reply-request-from-send-to-its-end) One reply request, from Send to its end (fragile)
- [F1-03](#f1-03--switching-the-local-model-now-or-after-the-reply) Switching the local model, now or after the reply (fragile)
- [F1-07](#f1-07--the-queue-of-messages-typed-during-a-reply) The queue of messages typed during a reply (fragile)
- [F1-08](#f1-08--a-temporary-chat-and-a-chat-about-a-selection) A temporary chat, and a chat about a selection (fragile)
- [F1-09](#f1-09--rewriting-selected-text-request-card-paste) Rewriting selected text: request, card, paste (fragile)
- [F1-15](#f1-15--summarizing-a-long-chat-in-the-background) Summarizing a long chat in the background (fragile)
- [F1-17](#f1-17--may-the-card-say-nothing-was-sent) May the card say "Nothing was sent"? (fragile)
- [F1-22](#f1-22--what-private-text-a-chat-holds-and-where-it-may-go) What private text a chat holds, and where it may go (fragile)
- [F1-02](#f1-02--the-failure-card) The failure card (tidy)
- [F1-04](#f1-04--installing-deleting-and-checking-a-local-model) Installing, deleting and checking a local model (tidy)
- [F1-11](#f1-11--a-cloud-tool-turn-that-may-start-again) A cloud tool turn that may start again (tidy)
- [F1-12](#f1-12--a-screenshot-or-imported-model-question-with-one-retry-on-this-mac) A screenshot or imported-model question, with one retry on this Mac (tidy)
- [F1-14](#f1-14--loading-the-local-model-while-the-user-types) Loading the local model while the user types (tidy)
- [F1-16](#f1-16--a-chats-title-placeholder-being-written-written) A chat's title: placeholder, being written, written (tidy)
- [F1-21](#f1-21--did-the-last-question-use-messages) Did the last question use Messages? (tidy)
- [F1-26](#f1-26--the-tours-scripted-reply) The tour's scripted reply (tidy)
- [F1-06](#f1-06--holding-streamed-text-for-the-next-screen-update) Holding streamed text for the next screen update (leave as is)
- [F1-10](#f1-10--what-the-selection-tools-proposed-in-this-reply) What the selection tools proposed in this reply (leave as is)
- [F1-23](#f1-23--a-chat-from-no-chat-to-saved-to-gone) A chat, from no chat to saved to gone (leave as is)
- [F1-24](#f1-24--writing-the-chat-history) Writing the chat history (leave as is)
- [F1-25](#f1-25--the-copy-of-a-history-that-could-not-be-read) The copy of a history that could not be read (leave as is)

### F1-05 · Regenerating or editing a message

**Bug** · ChatViewModel · optional-as-state, persisted, distributed

The old question and everything after it are hidden, not removed, until the new reply starts. Then they go for good (commit). If it never starts, they come back (restore). While this is open, the saved file is written with the old chat on purpose.

**Kept in**

- `pendingResend` (`ChatViewModel.swift:202`): set while the old messages are only hidden; holds the old chat
- `returnedEdit` (`ChatViewModel.swift:209`): an edited text handed back because its reply never started

**States**

- None: both nil
- Open: pendingResend set; memory holds old and new, the file holds the old chat
- Committed: pendingResend nil, old messages removed; the file still needs a save
- Restored with the edit handed back: pendingResend nil, returnedEdit set

**Moves**

- None → Open: Regenerate, or Save on an edit (`ChatViewModel.swift:2392`)
- Open → Restored with the edit handed back: the send started nothing (`ChatViewModel.swift:2397`)
- Open → Committed: first text of the new reply (`ChatViewModel.swift:2605`)
- Open → Committed: the reply saved a file (`ChatViewModel.swift:1720`)
- Open → Committed: the reply is only a card (`ChatViewModel.swift:3172`)
- Open → Committed: the reply sent an iMessage (`ChatViewModel.swift:1598`)
- Open → Committed: the reply proposed an edit (`ChatViewModel.swift:1823`)
- Open → Restored with the edit handed back: Stop before any text (`ChatViewModel.swift:2449`)
- Open → Restored with the edit handed back: failure before any text (`ChatViewModel.swift:3173`)
- Restored with the edit handed back → None: the editor takes the text, or another chat opens (`ChatViewModel.swift:214`)

**Wrong states that can happen**

- **committed in memory, but the saved file still holds the old chat**
  - How: Steps: 1) edit or regenerate a message with a model that has tools. 2) At the model's first tool call the new question and empty reply join the chat (1482-1483). That save writes the OLD chat, because the resend is open (2679-2680). 3) The model calls save_file. The card shows and commits the resend (1720), but neither commitResend (2403-2421) nor showSaveCard (1718-1731) asks for a save. 4) Before the model writes any text, the user presses Stop, or the request fails. Restore does nothing now, and flush() finds nothing waiting (2458 or 3183; 178). Only the success path saves here (1713). 5) Quitting writes only what is waiting (202-206). A reply that is only a weather card has the same gap: it commits at 3172 and nothing saves after it. Any later save in any chat repairs the file.
  - You would see: After quitting and reopening, the old question and the messages after it are back, and the edited question is gone.
  - Code: `ChatViewModel.swift:1482`, `ChatViewModel.swift:2679`, `ChatViewModel.swift:2680`, `ChatViewModel.swift:1720`, `ChatViewModel.swift:2404`, `ChatViewModel.swift:2458`, `ChatViewModel.swift:3172`, `ChatViewModel.swift:3183`, `ChatSessionStore.swift:178`, `ChatSessionStore.swift:202`

**Checked and ruled out**

- pendingResend set with no request running: resend() clears it in the same call when nothing started, and Stop and finish always commit or restore.
- the resend belongs to a chat that is not open: Chats cannot be switched while busy, and New chat stops first.

**Why this rating:** A traced way to lose an edit on relaunch. It needs a file save (or a card-only reply) followed by Stop or an error, then a quit with nothing else saved, so it is rare. Six places commit, and each has to remember its own save.

**Check:** Read 1716-1731, 2403-2421, 2577-2594, 3164-3183 and ChatSessionStore 162-207. commitResend never asks for a save; showSaveCard and receiveActivity only update memory; Stop's flush and the quit's flush find nothing pending. A card-only weather reply has the same gap on the success path (3172). Loses an edit on relaunch; rare.

**Reproduced:** yes. The window showed the edited question; the file on disk still held the old question and its old answer after the save at quit.

**Tests today:** EnigmaTests/RequestLifecycleTests.swift: testRegenerateKeepsTheOldReplyUntilItsFirstTokenThenReplacesIt - the text path, file included; EnigmaTests/RequestLifecycleTests.swift: testEditingAMessageRewindsTheChatToItOnlyOnceTheNewReplyStarts - edit, Stop, and the saved file; EnigmaTests/SaveServiceTests.swift: testStopJustAfterARegeneratedSaveRestoresTheEarlierFile - Stop before the card shows, not after; EnigmaTests/NativeToolRequestTests.swift: testAReplyThatIsOnlyACardIsAnAnswer - card-only commit, memory only; EnigmaTests/NativeToolRequestTests.swift: testAnEditThatSentAnIMessageStaysEvenWithoutText - commit by a sent message

**Suggestion:** End commitResend with `persistSessions(changed: resend.saved.id)`, so no caller has to remember. Test: regenerate, save a file, Stop, flush, and read the file back.

### F1-13 · The context ring's number

**Bug** · ChatViewModel · optional-as-state, distributed

`contextUsage` should belong to the open chat, but it carries no chat ID. It is cleared only when the chat changes, with an exception for "no chat yet".

**Kept in**

- `contextUsage` (`ChatViewModel.swift:85`): the open chat's share of its limit; nil when not known

**States**

- Not known: nil
- Known for the open chat: set by the last prepared request

**Moves**

- Not known → Known for the open chat: a request was prepared (`ChatViewModel.swift:3498`)
- Known for the open chat → Known for the open chat: /compact finished (`ChatViewModel.swift:3283`)
- Known for the open chat → Known for the open chat: a background summary was kept (`ChatViewModel.swift:3392`)
- Known for the open chat → Not known: another chat opens (`ChatViewModel.swift:64`)

**Wrong states that can happen**

- **a number that belongs to a question that was dropped**
  - How: Steps: 1) New chat, so no session is selected (2476). 2) Ask about a screenshot. The request is prepared and its usage shown (2138), but the question joins the chat, and makes it, only at the first word (2146-2147). 3) Press Stop, or lose the connection, before the first word. No chat was made, and the usage stays. The empty page hides the ring (1256). 4) Open a saved chat. The clear at line 64 is skipped, because the chat before it was nil. Normally the ring stays away until that chat's next send.
  - You would see: The ring over the saved chat shows how full the dropped question was, until the next send there.
  - Code: `ChatViewModel.swift:2476`, `ChatViewModel.swift:2138`, `ChatViewModel.swift:2146`, `ChatViewModel.swift:64`, `ChatViewModel.swift:2512`, `AppShellView.swift:1256`

**Why this rating:** Small and it corrects itself at the next send, but the number is about another chat. The nil exception at line 64 exists so that a new chat keeps its first number.

**Check:** 64 skips the clear when the old ID was nil; 2138 shows usage before the question makes a chat. Small and corrects itself.

**Tests today:** EnigmaTests/ChatCompactionTests.swift: testContextUsageUpdatesAfterSend - set by a send, cleared by New chat; EnigmaTests/ChatCompactionTests.swift: testCompactionResultForAnotherChatIsDiscarded - not set by another chat's summary

**Suggestion:** Keep the chat with the number, `(chat: UUID?, usage: ContextUsage)`, and show it only when they match. Or clear it in openChat, where `ensureSelectedSession` never goes.

### F1-18 · Cards that arrive before their reply is in the chat

**Bug** · ChatViewModel · optional-as-state, call-order

Weather and saved-file cards wait in dictionaries until their reply lands; places wait until the reply ends.

**Kept in**

- `replyPlaces` (`ChatViewModel.swift:545`): places for the map card, until the reply ends
- `pendingWeatherCards` (`ChatViewModel.swift:547`): weather cards for a reply not in the chat yet
- `pendingSaveCards` (`ChatViewModel.swift:549`): saved-file cards for a reply not in the chat yet

**States**

- Waiting: an entry for a reply that is not in the chat
- On the reply: the entry is gone, the message has the card
- Dropped: cleared by the next request

**Moves**

- Waiting → On the reply: the reply lands (`ChatViewModel.swift:2587`)
- Waiting → On the reply: the reply lands (files) (`ChatViewModel.swift:2588`)
- Waiting → On the reply: the reply ends (places) (`ChatViewModel.swift:3163`)
- Waiting → On the reply: Stop (places) (`ChatViewModel.swift:2448`)
- Waiting → Dropped: the next request starts (`ChatViewModel.swift:2907`)

**Wrong states that can happen**

- **a reply that saved a file but has no text**
  - How: nameSavedFiles writes "Saved x in y" so the reply is not blank, but only after a normal end (3164). After save_file, press Stop, or let the request fail, before the first word: the reply keeps its card and stays empty. Cards are not saved with the chat.
  - You would see: After reopening, the reply is blank and nothing says a file was made. Until then the card is there. The next question is also sent without this exchange.
  - Code: `ChatViewModel.swift:3164`, `ChatViewModel.swift:3146`, `ChatViewModel.swift:2451`, `ChatViewModel.swift:1709`, `ChatDomain.swift:148`

**Checked and ruled out**

- a card on the wrong reply: Entries are keyed by reply ID, and a new request clears all three.

**Why this rating:** changed from tidy when checked.

**Check:** Raised from tidy: nameSavedFiles' own comment (1706) says why a card-only reply needs text, and Stop or a failure skips it. After a relaunch the reply is blank and the file is unmentioned. Small; owner may have meant it.

**Reproduced:** yes. The reply read back from disk was empty, with no card.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testRestartDropsTheFirstRunsPlaces - places after a restart; EnigmaTests/NativeToolRequestTests.swift: testRestartDropsTheFirstRunsWeatherCards - weather after a restart; EnigmaTests/RequestLifecycleTests.swift: testAReplyThatOnlySavedAFileSaysSo - normal end only

**Suggestion:** Keep the dictionaries. Call nameSavedFiles on Stop and on failure too, before the reply is released.

### F1-19 · The one-time line above the next reply

**Bug** · ChatViewModel · optional-as-state, call-order, distributed

`nextReplyNotice` is set just before a send and used up when the request begins. If the send starts nothing, someone has to take it back.

**Kept in**

- `nextReplyNotice` (`ChatViewModel.swift:89`): set: the next reply gets this line, whatever it is

**States**

- None: nil
- Armed: set, waiting for the next request

**Moves**

- None → Armed: free models are out, so this Mac answers (`ComposerSender.swift:116`)
- None → Armed: a screenshot stays on this Mac (`ComposerSender.swift:230`)
- None → Armed: Auto keeps a chat with files here (`ChatViewModel.swift:2340`)
- None → Armed: a long chat goes to the cloud (`ChatViewModel.swift:2349`)
- Armed → None: the request begins and shows it (`ChatViewModel.swift:2930`)
- Armed → None: the send was refused with a card (`ChatViewModel.swift:123`)
- Armed → None: an Auto send started nothing (`ChatViewModel.swift:2347`)

**Wrong states that can happen**

- **armed after a send that never started, then shown on another reply**
  - How: Steps: 1) Cloud mode with Free models, all out of usage, a local model with tools installed, no Full Disk Access. 2) Edit an earlier message to start with /messages. Edits go through submitChat (136), which arms "Free models are out ... Answered on this Mac." (116) and calls submitNative (120). 3) The plan asks for Messages (AssistantToolbox 77), access is missing, and submitNative returns without a failure (1232-1235). Nothing clears the line: only Auto has the clean-up at 2347, and a new chat does not clear it either (2482-2490). 4) Choose another provider and send. That reply takes the line (2928). A test covers the Auto case only.
  - You would see: A reply from a cloud provider says "Answered on this Mac". Rare, but it is a false privacy statement.
  - Code: `ComposerSender.swift:136`, `ComposerSender.swift:116`, `ComposerSender.swift:120`, `AssistantToolbox.swift:77`, `ChatViewModel.swift:1235`, `ChatViewModel.swift:2347`, `ChatViewModel.swift:2928`

**Why this rating:** Traced to the end, though it needs four unusual conditions together. The same clean-up was written for Auto and is missing for Cloud.

**Check:** submitNative returns at 1235 with nextReplyNotice still set (ComposerSender 116). Only submitAuto has the clean-up (2347). False privacy line, four conditions together.

**Tests today:** EnigmaTests/LocalInferenceTests.swift: testNextReplyNoticeShowsOnTheLocalReplyOnce - shown once; EnigmaTests/NativeToolRequestTests.swift: testANoticeIsDroppedWhenTheSendNeverStarts - the Auto path only

**Suggestion:** Pass the notice as an argument of the send (`submitNative(..., notice:)`), so it cannot outlive it. The smallest fix is the same `defer` in submitChat: if no request is active afterwards, set it to nil.

### F1-20 · Auto's last decision, shown until something replaces it

**Bug** · ChatViewModel · optional-as-state, derived-ladder, distributed

`autoRouteDecision` keeps the last answer to "where should this go". The window reads it as if it were about now: a limit is shown as the current problem, and a chosen route hides "no model".

**Kept in**

- `autoRouteDecision` (`ChatViewModel.swift:114`): Auto's last decision; a route, or a limit and no route
- `screenRouteDecision` (`ChatViewModel.swift:115`): the same for the last screenshot; every send clears or sets it

**States**

- None: nil
- Went somewhere: route set
- Could not go: route nil, limitation set

**Moves**

- None → Went somewhere: an Auto send (`ChatViewModel.swift:2344`)
- Went somewhere → Could not go: an Auto send that nothing can take (`ChatViewModel.swift:2338`)
- Could not go → None: a file task (`ChatViewModel.swift:947`)
- Could not go → None: the older /messages path (`ChatViewModel.swift:1062`)
- Could not go → None: the mode changes (`ChatViewModel.swift:2369`)
- Could not go → None: another chat opens (`ChatViewModel.swift:2484`)

**Wrong states that can happen**

- **the decision names a model that is gone**
  - How: Steps: 1) Auto, one local model, no cloud account. Send a message: the decision is that model (2344). 2) Delete the model in Settings (892-900). Nothing clears the decision. 3) Back in the chat, the status ladder returns nil at 142 because a route was chosen, before it reaches "Choose a local model or connect Cloud" (159). Send is off, because nothing can run (100 in ComposerSubmission, 357).
  - You would see: Send is greyed out, the chip still says "● local", and nothing says why, until a new chat or another mode.
  - Code: `ChatViewModel.swift:2344`, `ChatViewModel.swift:892`, `ChatViewModel.swift:2685`, `EnigmaMainWindowLogic.swift:142`, `EnigmaMainWindowLogic.swift:159`, `EnigmaMainWindowLogic.swift:198`, `ComposerSender.swift:357`
- **a limit that is no longer true**
  - How: Steps: 1) Auto with a cloud account and no local model, in a chat whose message text may not go to that company. Send: the limit is noLocalModel (2334-2344), shown as "Choose a local model or connect Cloud before using Auto." with a button (143-144). 2) Use the button and install a model. finishInstallation does not clear the decision (2684-2690). The ladder reads the limit before it checks for a model (146).
  - You would see: After installing the model it asked for, the user is still told to choose one, and the character looks troubled, until the next send.
  - Code: `ChatViewModel.swift:2335`, `ChatViewModel.swift:2344`, `EnigmaMainWindowLogic.swift:143`, `EnigmaMainWindowLogic.swift:146`, `ChatViewModel.swift:2685`, `AppShellView.swift:1300`
- **a limit that comes back after a later question was answered**
  - How: Steps: 1) In Auto, a message is too long for every model: limit largerContext (AutoRouter 173). 2) Send a typed /messages question, or a screenshot, instead. Those go straight to submitNative (196) and submitScreen (231), not through submitAuto, and neither clears the decision. submitNative clears only the screenshot's (1231). 3) The reply ends and the old limit shows again. A test pins that these paths keep the decision, because submitAuto calls them; it does not cover the direct calls.
  - You would see: "This message exceeds the available model input budget" shows under a question that was just answered.
  - Code: `AutoRouter.swift:173`, `ComposerSender.swift:196`, `ComposerSender.swift:231`, `ChatViewModel.swift:1231`, `ChatViewModel.swift:1979`, `EnigmaMainWindowLogic.swift:143`

**Why this rating:** Three ordinary ways to show a line, or hide one, about a situation that has passed. Four of the clearing sites had to be written by hand, and model changes and two send paths were missed.

**Check:** autoRouteDecision is cleared only at 947, 1062, 2369, 2484. After deleting the only model the ladder returns nil at EnigmaMainWindowLogic 142, so Send is grey with no reason. Case 3 is pinned by SendPathTests.testOnlyFilesAndMessagesClearTheAutoDecision. F3-30 is the same machine.

**Tests today:** EnigmaTests/SendPathTests.swift: testOnlyFilesAndMessagesClearTheAutoDecision - pins which paths clear it; EnigmaTests/EnigmaMainWindowTests.swift: testAutoStatusAndRunningRequests - the ladder, with matching inputs only; EnigmaTests/ScreenViewTests.swift: testAutoLimitationInThePanelOpensTheDetailsWithTheProblem - a fresh limit

**Suggestion:** Keep only what the window needs, `autoLimit: (draft: String, limitation)?`, and set it to nil when a request begins or the models or accounts change. Let the chip and "no model" be worked out from what is installed now.

### F1-01 · One reply request, from Send to its end

**Fragile** · ChatViewModel · leaky-enum, generation-token, task-handle, derived-ladder, distributed

The main lifecycle of the app. `state` looks like the whole answer, but the real one is spread over the request's ID, its task, `state`, the activity shown above the reply, and whether the question has joined the chat. `isChatActive` has to read six things to say "busy".

**Kept in**

- `activeRequest` (`ChatViewModel.swift:92`): which request owns the chat; its id is compared after every await
- `state` (`ChatViewModel.swift:116`): the phase the window draws; also used for a model switch and the tour
- `generationTask` (`ChatViewModel.swift:559`): the running task, for Stop
- `activity` (`ChatViewModel.swift:87`): the finer phase shown above the reply
- `activityMessageID` (`ChatViewModel.swift:91`): the reply in the chat, nil until the question was accepted
- `pendingUserMessage` (`ChatViewModel.swift:426`): a question shown but not yet in the chat
- `hasReceivedResponse` (`ChatViewModel.swift:427`): the first word has arrived
- `trace` (`ChatViewModel.swift:109`): timings for the log; its isCompact is the only mark of a /compact request
- `requestSource` (`ChatViewModel.swift:160`): the selection and draft this request carries, for its search query
- `requestLocationContext` (`ChatViewModel.swift:533`): the location line of the running request
- `braveSearchRequest` (`ChatViewModel.swift:2853`): request ID once Brave answered one of its searches
- `approvedSendRequestID` (`ChatViewModel.swift:1589`): request ID once an iMessage was approved, so no text is still an answer

**States**

- Idle: activeRequest nil, generationTask nil, state .idle
- Preparing, question not in the chat: activeRequest set, activityMessageID nil, pendingUserMessage usually set
- Preparing, question in the chat: activeRequest set, activityMessageID set, hasReceivedResponse false
- Searching: state .refiningSearch or .searching, or only activity.phase on the tool path
- Streaming: state .streaming, hasReceivedResponse true
- Recovering an edit: task still running after the last word, waiting on a second model call (line 3127)
- Compacting on request: activeRequest set and trace.isCompact true
- Failed: state .failed, activeRequest nil

**Moves**

- Idle → Preparing, question not in the chat: beginGeneration sets the request (`ChatViewModel.swift:2913`)
- Preparing, question not in the chat → Preparing, question in the chat: append of the empty reply sets activityMessageID (`ChatViewModel.swift:2581`)
- Preparing, question not in the chat → Preparing, question in the chat: native turns accept once (`ChatViewModel.swift:1482`)
- Preparing, question in the chat → Searching: a screenshot turn searches (`ChatViewModel.swift:2084`)
- Preparing, question not in the chat → Searching: a cloud turn that searches first (`ChatViewModel.swift:2262`)
- Searching → Preparing, question not in the chat: results are in, the request is prepared again (`ChatViewModel.swift:2092`)
- Preparing, question in the chat → Streaming: first piece of text (`ChatViewModel.swift:2600`)
- Streaming → Preparing, question in the chat: restartNativeReply empties the reply and starts again (`ChatViewModel.swift:1778`)
- Streaming → Recovering an edit: finishGeneration asks the model once more for a revision (`ChatViewModel.swift:3127`)
- Idle → Compacting on request: /compact (`ChatViewModel.swift:3267`)
- Streaming → Idle: finishGeneration releases the request (`ChatViewModel.swift:3176`)
- Streaming → Failed: finishGeneration with an error (`ChatViewModel.swift:3181`)
- Streaming → Idle: Stop (`ChatViewModel.swift:2451`)

**Wrong states that can happen**

- **state is busy while activeRequest is nil**
  - How: This is by design: loading a picked model and the tour script both borrow .preparing, .searching and .streaming. `chatSwitchBlock` then has to work out which of them it is.
  - You would see: Nothing wrong is shown today. The same enum means three different things.
  - Code: `ChatViewModel.swift:862`, `ChatViewModel.swift:3716`, `ChatViewModel.swift:2531`, `ChatViewModel.swift:2534`
- **state .streaming while the activity says searching or waiting for approval**
  - How: A tool call after some text changes only `activity`; the first word set `state` and nothing moves it back. Readers combine both.
  - You would see: No visible harm found: the line above the reply comes from the activity.
  - Code: `ChatViewModel.swift:2600`, `ChatViewModel.swift:2866`, `AppShellView.swift:722`

**Not settled by reading**

- /compact ends on a cancellation the user did not ask for. compactNow treats every CancellationError as Stop and shows nothing (3289). For an imported local model, preparing goes through the server, which throws CancellationError when another call takes it over (300, 327). Other local work is stopped first and `isBusy` blocks warm-ups, so I found no caller that could do it. A test that makes `visionEngine.prepare` throw CancellationError during /compact would settle what the user sees. Effect if so: The "Summarizing" line would go away with no message.

**Checked and ruled out**

- activeRequest set but generationTask nil: Every submit sets both with no await between them, and Stop and finish clear both together. The comment at 2293 says why the order matters.
- an old request finishing over a newer one: finishGeneration, receiveActivity, appendFileText and acceptNative all compare the request ID first.

**Why this rating:** Correct today because nearly 40 checks compare the request ID after an await, and because six exit fields are cleared by hand in two places (2450-2456 and 3176-3181). A new field or a new await can miss one.

**Check:** The core lifecycle. Six exit fields cleared by hand in two places (2450-2456, 3176-3181).

**Tests today:** EnigmaTests/RequestLifecycleTests.swift: testLocalReplacementIgnoresQueuedTokensFailuresAndCompletion - late events of a replaced local request; EnigmaTests/RequestLifecycleTests.swift: testCloudReplacementIgnoresQueuedTokensFailuresAndCompletion - the same for cloud; EnigmaTests/RequestLifecycleTests.swift: testAcceptanceCallbackCanReplaceCloudRequestWithoutLosingNewHandle - Stop or replace inside the accept callback; EnigmaTests/SendPathTests.swift: testEverySendIsAcceptedOnceAndAnswered - every send path, start to end; EnigmaTests/SendPathTests.swift: testStopBeforeAcceptanceKeepsTheDraftAndAddsNothing - Stop before the question joins; EnigmaTests/SendPathTests.swift: testAStoppedReplyNeverReachesAnotherChat - a stopped reply speaking late

**Suggestion:** Hold one value: `enum ChatWork { case idle, reply(Request), compacting(Request), loadingModel(id), tour(Task) }`, where `Request` owns id, task, activity, message ID, trace and the per-request extras, so ending it is one assignment. Drop `isWaitingForResponse` (443): nothing in the app reads it.

### F1-03 · Switching the local model, now or after the reply

**Fragile** · ChatViewModel · optional-as-state, flag-cluster, call-order

A model picked during a reply waits in `pendingModelID` and loads later. While it loads, the chat pretends to be .preparing, and a failure card on screen is put aside and brought back.

**Kept in**

- `pendingModelID` (`ChatViewModel.swift:81`): a pick waiting for the chat to be free
- `failureToRestore` (`ChatViewModel.swift:113`): the failure put aside during the load
- `isRestoringFailure` (`ChatViewModel.swift:111`): stops the log from counting the restored failure as a new one
- `state` (`ChatViewModel.swift:116`): .preparing while the model loads, with no request

**States**

- Settled: pendingModelID nil, no load running
- Waiting: pendingModelID set
- Loading: state .preparing, activeRequest nil, an untracked Task runs
- Loading with a failure put aside: as Loading, failureToRestore set

**Moves**

- Settled → Waiting: a pick while the chat is busy (`ChatViewModel.swift:847`)
- Settled → Loading: a pick while the chat is free (`ChatViewModel.swift:862`)
- Waiting → Loading: applyPendingModelSelection after a reply (`ChatViewModel.swift:3187`)
- Waiting → Loading: after Stop (`ChatViewModel.swift:2459`)
- Waiting → Loading: any queue drain (`ChatViewModel.swift:3651`)
- Waiting → Loading with a failure put aside: the reply it waited for had failed (`ChatViewModel.swift:852`)
- Loading → Settled: the model loaded (`ChatViewModel.swift:870`)
- Loading → Settled: the load failed (`ChatViewModel.swift:872`)
- Loading with a failure put aside → Loading: another chat opens and drops the failure (`ChatViewModel.swift:2489`)

**Checked and ruled out**

- a pick waits and nothing applies it: After Stop during a file task, Stop cannot apply it (files are still working), finishGeneration returns early and drainQueueSoon does nothing for an empty queue. Only the window applies it, when isBusy turns false (764). The window view lives as long as the app, so it does run.
- a pick made while a model downloads is dropped without a word: selectModel ignores it (847), but every button that picks is disabled then.
- a failure from one chat comes back in another: forgetChatState drops the kept one before the load ends.

**Why this rating:** It works because four separate places remember to try the waiting pick, and one of them is in a view. The load itself has no name: it borrows a request phase.

**Tests today:** EnigmaTests/LocalInferenceTests.swift: testAModelPickedDuringAReplyLoadsOnceTheReplyEnds - the waiting pick; EnigmaTests/LocalInferenceTests.swift: testAModelPickedDuringALoadOrAFailedReplyStillLoads - a pick during a load, and the kept failure; EnigmaTests/LocalInferenceTests.swift: testAModelPickedWhileTheChatIsHeldLoadsAtTheNextDrain - Stop with something else holding the chat; EnigmaTests/ChatCompactionTests.swift: testAFailureKeptOverAModelPickStaysWithItsChat - leaving the chat during the load

**Suggestion:** `enum ModelPick { case none, waiting(id), loading(id, keptFailure: ReplyFailure?) }`, applied from one `chatBecameFree()` that every exit calls.

### F1-07 · The queue of messages typed during a reply

**Fragile** · ChatViewModel · flag-cluster, distributed, call-order

Messages wait and go one at a time. The queue struct knows "held", but which message is on its way, and whether it reached the chat, is kept outside it. The window owns the sending closure and one of the two triggers that empty it.

**Kept in**

- `messageQueue` (`ChatViewModel.swift:447`): the waiting messages
- `messages` (`MessageQueue.swift:24`): in order
- `isHeld` (`MessageQueue.swift:26`): nothing sends until Send now
- `queuedInFlight` (`ChatViewModel.swift:452`): the message being sent, and whether its question joined the chat
- `queuedMessageSender` (`ChatViewModel.swift:450`): the window's send closure; nil when there is no window

**States**

- Empty: no messages, isHeld false
- Waiting for the reply: messages, not held
- One on its way, not accepted: queuedInFlight set, accepted false
- One on its way, accepted: queuedInFlight set, accepted true
- Held: isHeld true

**Moves**

- Empty → Waiting for the reply: a message is typed during a reply (`ChatViewModel.swift:3624`)
- Waiting for the reply → One on its way, not accepted: a drain (`ChatViewModel.swift:3667`)
- One on its way, not accepted → One on its way, accepted: the question joined the chat (`ChatViewModel.swift:3670`)
- One on its way, accepted → Waiting for the reply: the reply ended well (`ChatViewModel.swift:3184`)
- One on its way, not accepted → Held: the send started nothing (`ChatViewModel.swift:3677`)
- One on its way, not accepted → Held: failure or Stop puts it back in front (`ChatViewModel.swift:3684`)
- Held → One on its way, not accepted: Send now (`ChatViewModel.swift:3638`)
- Held → Empty: another chat opens (`ChatViewModel.swift:3690`)

**Checked and ruled out**

- held while empty: hold(), cancel(), take() and clear() all keep the rule.
- the same message sent twice by the two triggers: The window's onChange and drainQueueSoon can both run, but taking a message and starting it have no await between them.
- a message lost between take and send: Every way out puts it back in front unless its question reached the chat.

**Why this rating:** Correct, but the rule "each message is in the queue, in flight, or in the chat" is kept by hand in five places, and one trigger is in the view.

**Tests today:** EnigmaTests/MessageQueueTests.swift: testAMessageThatNeverReachedTheChatReturnsToTheHead - the struct; EnigmaTests/RequestLifecycleTests.swift: testStoppingAQueuedMessageBeforeItReachesTheChatReturnsItToTheHead - Stop in flight; EnigmaTests/RequestLifecycleTests.swift: testSendNowWhileSomethingElseHoldsTheChatSendsItOnceThatEnds - Send now while held elsewhere; EnigmaTests/ComposerSenderTests.swift: testAQueuedMessageThatCantGoWaits - the window side

**Suggestion:** Move the in-flight message into MessageQueue: `enum Delivery { case waiting, sending(QueuedMessage, reachedChat: Bool), held }`.

### F1-08 · A temporary chat, and a chat about a selection

**Fragile** · ChatViewModel · optional-as-state, flag-cluster, distributed

Two session IDs and a note together say whether the open chat is never saved, is about selected text, and has moved from the panel to the window. Whether a chat is written to disk depends on them.

**Kept in**

- `temporarySessionID` (`ChatViewModel.swift:164`): this chat is never saved
- `selectionSessionID` (`ChatViewModel.swift:168`): this chat is about the captured selection
- `openedSelectionChat` (`ChatViewModel.swift:178`): it just moved to the window, saved or private
- `attachedContexts` (`ChatViewModel.swift:150`): the selection itself, in memory only

**States**

- Ordinary chat: all nil
- Ghost chat: temporarySessionID only
- Selection chat in the panel: both IDs the same, openedSelectionChat nil
- Selection chat in the window, private: both IDs, openedSelectionChat private
- Selection chat in the window, saved: selectionSessionID only

**Moves**

- Ordinary chat → Selection chat in the panel: the selection shortcut (`ChatViewModel.swift:361`)
- Ordinary chat → Ghost chat: the ghost button (`ChatViewModel.swift:350`)
- Selection chat in the panel → Selection chat in the window, saved: sending, or Open in window (`ChatViewModel.swift:409`)
- Selection chat in the panel → Selection chat in the window, private: the same, with private chats on (`ChatViewModel.swift:406`)
- Selection chat in the window, saved → Ordinary chat: leaving it (`ChatViewModel.swift:390`)
- Ghost chat → Ordinary chat: leaving it erases the chat (`ChatViewModel.swift:380`)

**Wrong states that can happen**

- **opening in the window while a second question runs leaves the chat without a title**
  - How: The title for a chat that was temporary is only made when no request runs (420). titleInBackground then sees two finished replies and gives up (3555).
  - You would see: The chat keeps its first question as its title.
  - Code: `ChatViewModel.swift:420`, `ChatViewModel.swift:3555`

**Checked and ruled out**

- a temporary chat that is not the open chat: Opening another chat or a new one always discards it first.
- a temporary chat written to disk: Every save filters it out, and persistSessions returns early for it.

**Why this rating:** The promise "never saved" rests on one optional being right, and discarding is spread over five callers. The states are only in comments.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testOpeningInTheWindowSavesOnlyWhenNotPrivateAndNeverRetroactively - the move to the window; EnigmaTests/SelectionContextTests.swift: testTemporaryChatKeepsTenSavedChatsAndFollowupContext - leaving it; EnigmaTests/ChatPersistenceTests.swift: testGhostChatIsTemporaryAndGoesWhenYouLeaveIt - the ghost chat; EnigmaTests/RequestLifecycleTests.swift: testTemporaryChatAndRetentionSurvivePendingArchiveWrites - nothing reaches the disk

**Suggestion:** `enum SpecialChat { case ghost(UUID), selection(UUID, contexts, place: .panel | .window(isPrivate: Bool)) }`, one optional.

### F1-09 · Rewriting selected text: request, card, paste

**Fragile** · ChatViewModel · distributed, flag-cluster, task-handle, timing

A /edit request becomes a revision card, or is pasted by itself. The steps are split over the request note, the revision's status and automatic flag, a paste-in-progress flag, a task, and the captured target in SelectionContextService.

**Kept in**

- `selectionEditRequest` (`ChatViewModel.swift:158`): this request may become a revision, and may paste by itself
- `selectionRevisions` (`ChatViewModel.swift:151`): the cards, by reply
- `status` (`ConversationContext.swift:216`): ready, applying, sent, failed
- `automatic` (`ConversationContext.swift:215`): paste by itself; also hides the card
- `isApplyingSelection` (`ChatViewModel.swift:152`): a paste is running, so the chat is busy
- `replacementTask` (`ChatViewModel.swift:161`): the automatic paste; never set back to nil when it ends
- `selectionSettingsObservation` (`ChatViewModel.swift:162`): turns automatic off everywhere when the setting is turned off

**States**

- No edit: nothing set
- Asked: selectionEditRequest set
- Card waiting: revision ready, automatic false
- About to paste by itself: revision ready, automatic true, card hidden
- Pasting: isApplyingSelection true, status applying
- Pasted: status sent
- Paste failed: status failed, or ready with automatic turned off

**Moves**

- No edit → Asked: beginGeneration for /edit (`ChatViewModel.swift:2923`)
- Asked → Card waiting: the reply holds a revision (`ChatViewModel.swift:3153`)
- Asked → About to paste by itself: the same, with automatic on (`ChatViewModel.swift:3156`)
- No edit → Card waiting: a proposal from a tool (`ChatViewModel.swift:1814`)
- No edit → About to paste by itself: a typed /edit answered with a tool (`ChatViewModel.swift:1817`)
- About to paste by itself → Pasting: the task runs (`ChatViewModel.swift:2989`)
- Card waiting → Pasting: Replace text (`ChatViewModel.swift:2990`)
- Pasting → Pasted: the text was pasted (`ChatViewModel.swift:2994`)
- Pasting → Paste failed: it could not be pasted (`ChatViewModel.swift:2999`)
- About to paste by itself → Card waiting: the setting is turned off (`ChatViewModel.swift:660`)
- Asked → No edit: the selection is removed (`ChatViewModel.swift:333`)

**Wrong states that can happen**

- **replacementTask set although nothing runs**
  - How: Only discarding the chat sets it to nil. Every reader only cancels it, which does nothing to a finished task.
  - Code: `ChatViewModel.swift:3156`, `ChatViewModel.swift:332`, `ChatViewModel.swift:376`, `ChatViewModel.swift:658`

**Not settled by reading**

- ready, automatic, and nothing left to paste it. applySelectionRevision gives up without a trace if a new request already runs (2985). The view hides an automatic card (1534), so the text would be unreachable. The paste is queued before the request is released, and a queued message is sent only when the window next updates, so the paste should always go first. That order is not written down anywhere. A hosted test that queues a message during an automatic /edit would settle it. Effect if so: The reply would say "Revision ready" with no card and nothing pasted.

**Checked and ruled out**

- isApplyingSelection stuck on: A defer clears it.
- a paste after the user turned automatic off: Checked again just before the paste.

**Why this rating:** It holds because of the order in which tasks are queued and because three places cancel the paste. "Hidden" and "will paste" are one Bool.

**Check:** Hosted test would settle the queue-versus-paste order.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testAutomaticCloudRevisionAppliesOnlyPayloadAndHidesTheCard - the automatic path; EnigmaTests/SelectionContextTests.swift: testAFailedRevisionKeepsItsTextInACard - a failed paste shows the card; EnigmaTests/SelectionContextTests.swift: testEnablingAutomaticModeMidResponseDoesNotApplyThatResponse - the setting changed midway; EnigmaTests/SelectionContextTests.swift: testRemovedSelectionCannotProduceAnAutomaticRevision - the selection removed midway; EnigmaTests/NativeToolRequestTests.swift: testATypedEditPastesOnItsOwnWhenTheSettingIsOn - the tool path

**Suggestion:** `enum Status { case waiting(problem: String?), pastingByItself, pasting, sent }` with no separate `automatic`. If the automatic paste cannot start, fall back to `.waiting` so the card shows.

### F1-15 · Summarizing a long chat in the background

**Fragile** · ChatViewModel · task-handle, generation-token, timing, distributed

After a reply that nearly fills the chat, a summary runs. The next send in that chat waits up to 30 seconds for it. A send elsewhere, or a model change, cancels it. The state is an entry in a dictionary, a timeout, and a set that remembers which request's wait came to nothing.

**Kept in**

- `compactions` (`ChatViewModel.swift:3358`): the running summary, by chat
- `skipsSummary` (`ChatViewModel.swift:3412`): requests whose wait failed, so they drop old turns instead

**States**

- None: no entry for the chat
- Running: entry, no request waits
- A send waits for it: entry, and the send's activity says summarizing
- Wait failed: the request is in skipsSummary

**Moves**

- None → Running: a reply ended with the chat 90% full (`ChatViewModel.swift:3403`)
- Running → A send waits for it: the next send (`ChatViewModel.swift:3447`)
- A send waits for it → None: it was kept (`ChatViewModel.swift:3391`)
- A send waits for it → Wait failed: 30 seconds passed, or it failed (`ChatViewModel.swift:3423`)
- Wait failed → None: the request drops old turns (`ChatViewModel.swift:3219`)
- Running → None: another chat's send, or a model change (`ChatViewModel.swift:3429`)
- Running → None: the chat is deleted (`ChatViewModel.swift:2544`)

**Wrong states that can happen**

- **an ID left in skipsSummary**
  - How: If the request fails or is stopped between the wait (3423) and its preparation (3219), nobody removes the ID. IDs are never used again.
  - You would see: Nothing: a few bytes until the app quits.
  - Code: `ChatViewModel.swift:3423`, `ChatViewModel.swift:3219`

**Checked and ruled out**

- a summary kept for a chat that changed meanwhile: Kept only if the chat still starts with what was summarized.
- two summaries at once in one chat: The entry is checked first and removed only by its own run.

**Why this rating:** Three kinds of local work share one server (this, titles, warm-ups), and each start must remember to stop the others. The timeouts and hand-overs are well tested.

**Tests today:** EnigmaTests/ChatCompactionTests.swift: testSendWaitsForRunningCompactionWithStatus - the wait; EnigmaTests/ChatCompactionTests.swift: testSendAfterTimeoutDropsTurns - the timeout; EnigmaTests/ChatCompactionTests.swift: testSendInAnotherChatCancelsTheRunHoldingTheEngine - another chat's send; EnigmaTests/ChatCompactionTests.swift: testStopWhileWaitingForCompactionCancelsBoth - Stop while waiting; EnigmaTests/ChatCompactionTests.swift: testCompactionResultAfterEditIsDiscarded - the chat changed

**Suggestion:** Return the wait's result to the caller and pass it on, so skipsSummary goes. Put local background work behind one owner: `enum LocalBackgroundWork { case none, title(Run), summary(chat, Run), warmUp(Run) }`.

### F1-17 · May the card say "Nothing was sent"?

**Fragile** · ChatViewModel · flag-cluster, distributed

Whether words may have left this Mac is tracked in three places: the running request, each question in the chat, and any message that never reached its chat. The failure card's privacy sentence depends on it.

**Kept in**

- `mayHaveLeft` (`ChatViewModel.swift:130`): the running request may have sent words already
- `questionsKeptHere` (`ChatViewModel.swift:133`): questions known to have stayed
- `unsentMayHaveLeft` (`ChatViewModel.swift:136`): some message that never joined a chat may have left; stays true

**States**

- Known to have stayed: mayHaveLeft false, and the question is in questionsKeptHere
- May have left: mayHaveLeft true, or the question is not in the set
- An unsent message may have left: unsentMayHaveLeft true

**Moves**

- Known to have stayed → May have left: a request begins with what an earlier try did (`ChatViewModel.swift:2906`)
- Known to have stayed → May have left: a provider run is replaced by another (`ChatViewModel.swift:1771`)
- Known to have stayed → May have left: an online try falls back to this Mac (`ChatViewModel.swift:2167`)
- Known to have stayed → May have left: the request ends and may have sent words (`ChatViewModel.swift:3107`)
- Known to have stayed → An unsent message may have left: the same, before the question joined (`ChatViewModel.swift:3108`)
- May have left → Known to have stayed: a new question starts clean (`ChatViewModel.swift:2590`)

**Wrong states that can happen**

- **the card stays silent although nothing left**
  - How: unsentMayHaveLeft is never cleared, so after one such message every later draft counts as "may have left". The comment says this is meant.
  - You would see: The card leaves out a comforting sentence. It never says anything false.
  - Code: `ChatViewModel.swift:3108`, `ChatViewModel.swift:3094`

**Checked and ruled out**

- the card says nothing was sent although words left: I followed every send path: each either notes it as it ends or counts as "may have left". Questions from before this launch are never in the set.

**Why this rating:** It is a privacy sentence, and it is right only because every path that sends calls the right line before it ends. A new send path can forget.

**Tests today:** EnigmaTests/RequestLifecycleTests.swift: testAQuestionThatMayHaveLeftIsNeverSaidToHaveStayed - retries across routes; EnigmaTests/RequestLifecycleTests.swift: testAMessageSentInBetweenDoesNotVouchForAnEarlierOne - mixed messages; EnigmaTests/ReplyFailureTests.swift: testOnlyAFirstTryCanProveNothingLeft - the wording

**Suggestion:** `enum Exposure { case stayed, mayHaveLeft }` stored on the message in memory, with "may have left" as the default, so a forgotten line errs on the safe side.

### F1-22 · What private text a chat holds, and where it may go

**Fragile** · ChatViewModel · distributed, persisted, flag-cluster

Saved flags on the chat and in-memory sets in the permission store both say whether message text, contact details or file text entered a chat. Questions about searching and sending depend on the two agreeing.

**Kept in**

- `holdsMessageText` (`ChatDomain.swift:170`): saved: text from Messages is in here
- `holdsContactDetails` (`ChatDomain.swift:173`): saved: names or numbers are in here
- `usedLocalFiles` (`ChatDomain.swift:176`): saved: true, false, or nil for not known
- `sessionsWithMessageText` (`ToolPermissions.swift:156`): the same in memory, read by every check
- `sessionsWithContactDetails` (`ToolPermissions.swift:158`): the same in memory
- `messageTextDestinations` (`ToolPermissions.swift:161`): companies that may get all of it; never saved

**States**

- Nothing private: all false or nil
- Message text, may go to some companies: flag true, destinations not empty
- Message text, stays on this Mac: flag true, destinations empty; also after every relaunch
- Contact details only: holdsContactDetails true
- File text: usedLocalFiles true, or nil with an attachment

**Moves**

- Nothing private → Message text, may go to some companies: /messages to a cloud model (`ChatViewModel.swift:1065`)
- Nothing private → Message text, stays on this Mac: a tool returns text on this Mac (`ChatViewModel.swift:1894`)
- Nothing private → Contact details only: a tool returns a name (`ChatViewModel.swift:1895`)
- Nothing private → File text: a file task on this Mac (`ChatViewModel.swift:951`)
- Message text, stays on this Mac → Message text, may go to some companies: the share card is allowed (`ToolPermissions.swift:180`)
- Message text, may go to some companies → Message text, stays on this Mac: a later read kept here (`ToolPermissions.swift:214`)
- Message text, may go to some companies → Message text, stays on this Mac: relaunch (`ChatViewModel.swift:641`)

**Checked and ruled out**

- the saved flag is true but the store does not know: The store is filled from the saved chats at launch, before anything can send.
- the store knows but the flag is not saved: saveToolMarks runs as soon as a tool returns text, before a reply can quote it, and the /messages path marks both.

**Why this rating:** This guards private text, and it is right only because every new source of text calls both sides. Forgetting one fails open after a relaunch.

**Check:** Privacy: two stores that must agree.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testALookupAfterContactDetailsAsksAndStillDoesAfterARelaunch - saved contact details; EnigmaTests/NativeToolRequestTests.swift: testAChatThatUsedFilesAsksOnceBeforeItsFirstLookup - files; EnigmaTests/NativeToolRequestTests.swift: testCloudTurnAsksBeforeSendingMessageTextAllowedOnlyOnThisMac - where text may go; EnigmaTests/FileModeUITests.swift: testAChatSavedBeforeTheMarkStaysHereOnlyIfItHadFiles - the nil case

**Suggestion:** Give the store the chat's own `struct PrivateContent { messageText: Set<ToolDestination>?, contacts, files }` as the one source, and save the chat from it. Then marking is one call.

### F1-02 · The failure card

**Tidy** · ChatViewModel · leaky-enum, optional-as-state

A failed send shows a card. The fact is in `state` as a string, the card's content is in `failure`, and what it was about is coded by which of its optional fields are set.

**Kept in**

- `failure` (`ChatViewModel.swift:127`): what the card says; must exist exactly while state is .failed
- `state` (`ChatViewModel.swift:116`): .failed(text)
- `trip` (`ReplyFailure.swift:57`): how far the message got; nil when unknown
- `place` (`ReplyFailure.swift:60`): where the words are now; nil when nothing can be said
- `questionID` (`ReplyFailure.swift:66`): the question in the chat to ask again
- `isDraft` (`ReplyFailure.swift:69`): the failed message is still in the composer
- `replyID` (`ReplyFailure.swift:71`): the reply the card sits in
- `ranHere` (`ReplyFailure.swift:73`): try again stays on this Mac

**States**

- No failure: state not .failed, failure nil
- About a question in the chat: questionID set
- About the draft: isDraft true, questionID nil
- About an edit or a queued message: both unset
- Kept behind a model switch: failureToRestore holds it (see F1-03)

**Moves**

- No failure → About a question in the chat: fail() (`ChatViewModel.swift:3057`)
- About a question in the chat → No failure: any other state clears the card (didSet) (`ChatViewModel.swift:123`)
- About the draft → No failure: the card is dismissed (`ChatViewModel.swift:3063`)
- About the draft → No failure: another chat opens (`ChatViewModel.swift:2488`)

**Wrong states that can happen**

- **the same refusal twice in a row looks like no change**
  - How: Cloud mode, a model without tools, a chat with message text: Send refuses at once (2219-2220) and sets .failed with the same text. The window reacts only to a change of `state` (619), and SpokenStatus also ignores an equal one (626). A test lists this as quiet on purpose. The compact panel has its own way round it (248-264).
  - You would see: In the window, a second press of Send gives VoiceOver nothing. The card is still on screen.
  - Code: `ChatViewModel.swift:2220`, `ChatViewModel.swift:3058`, `AppShellView.swift:619`, `EnigmaMainWindowLogic.swift:626`

**Checked and ruled out**

- state .failed with failure nil, or the reverse: fail() sets both in a row, and the didSet clears the card for every other state.
- questionID set and isDraft true: failedRequest() returns only one of them.

**Why this rating:** Every change goes through fail() and one didSet, so the parts stay together. Only the meaning of "both unset" lives in a comment.

**Tests today:** EnigmaTests/ReplyFailureTests.swift: testAnswersFitWhatIsMissing - what the card offers; EnigmaTests/RequestLifecycleTests.swift: testAFailureKnowsItsMessageAndWhetherItMayHaveLeft - what the card is about; EnigmaTests/RequestLifecycleTests.swift: testAQueuedMessagesFailureIsNotAboutTheDraft - the "both unset" case; EnigmaTests/EnigmaMainWindowTests.swift: testVoiceOverHearsWhatHappensAwayFromItsFocus - lists failed to failed as quiet

**Suggestion:** `case failed(ReplyFailure)` in State, and `enum Subject { case question(UUID, reply: UUID?), draft, elsewhere }` in ReplyFailure. A failure ID would let a repeat be announced.

### F1-04 · Installing, deleting and checking a local model

**Tidy** · ChatViewModel · leaky-enum, task-handle

`modelOperation` is a good enum, but a task handle, a failure text, a flag about that failure and a leftover notice sit beside it.

**Kept in**

- `modelOperation` (`ChatViewModel.swift:141`): the phase: downloading, waiting, installing, deleting, benchmarking
- `installationTask` (`ChatViewModel.swift:560`): the running work, for Cancel
- `modelFailure` (`ChatViewModel.swift:144`): why the last one failed
- `needsNewModelList` (`ChatViewModel.swift:146`): that failure is an unreadable list, so offer to start a new one
- `benchmarkNotice` (`ChatViewModel.swift:147`): what the last speed check said
- `downloadedModelName` (`ChatViewModel.swift:79`): the name for the progress line, kept after it ends

**States**

- Nothing running: modelOperation nil, installationTask nil
- Downloading: .downloading; chat still works
- Waiting for the reply to end: .waitingToInstall
- Installing, deleting or checking: .installing, .deleting or .benchmarking; chat is held
- Failed: nothing running, modelFailure set
- List unreadable: Failed, and needsNewModelList true

**Moves**

- Nothing running → Downloading: Install in the model list (`ChatViewModel.swift:759`)
- Downloading → Waiting for the reply to end: the package is ready but a reply runs (`ChatViewModel.swift:2705`)
- Waiting for the reply to end → Installing, deleting or checking: the chat is free (`ChatViewModel.swift:2710`)
- Nothing running → Installing, deleting or checking: an import (`ChatViewModel.swift:713`)
- Nothing running → Installing, deleting or checking: Delete (`ChatViewModel.swift:892`)
- Nothing running → Installing, deleting or checking: Check performance (`ChatViewModel.swift:808`)
- Installing, deleting or checking → Nothing running: finishInstallation (`ChatViewModel.swift:2685`)
- Installing, deleting or checking → Failed: failInstallation (`ChatViewModel.swift:2719`)
- List unreadable → Nothing running: Start a new list (`ChatViewModel.swift:677`)
- Failed → Nothing running: the next operation clears it (`ChatViewModel.swift:2733`)

**Wrong states that can happen**

- **an unreadable list is not mentioned because another failure is showing**
  - How: refreshInstalledModel shows it only when modelFailure is nil. The next operation checks the list itself and then says so, so it is a delay, not a loss.
  - You would see: For a moment the app looks as if no models are installed.
  - Code: `ChatViewModel.swift:670`, `ChatViewModel.swift:2723`, `ChatViewModel.swift:762`

**Checked and ruled out**

- operation set with no task, or a task with no operation: Each start sets both with no await between, and finishInstallation clears both.
- needsNewModelList true with no failure shown: They are set and cleared together.
- an install starts while the old list is being set aside: "Start a new list" runs in a task nothing tracks (678), so the other buttons stay on. But both go through the same actor, and this call is queued first; an install checks the list before it does anything.

**Why this rating:** One enum already carries the phase, and two functions end every operation. The leftovers are small.

**Tests today:** EnigmaTests/LocalModelSelectionTests.swift: testInstallationBenchmarksBeforeAllowingChatAndKeepsSelectionOnSlowResult - install then check; EnigmaTests/LocalModelSelectionTests.swift: testBenchmarkFailureAndCancellationKeepVerifiedInstallationUsable - cancel and failure; EnigmaTests/LocalInferenceTests.swift: testCloudAndLocalChatRunWhileAModelDownloads - chat during a download; EnigmaTests/LocalVisionTests.swift: testNothingIsDownloadedIntoAnUnreadableLibrary - the unreadable list

**Suggestion:** `enum ModelWork { case idle(last: Outcome?), running(ModelOperation, Task<Void, Never>, name: String?) }` with `Outcome.failed(text, isUnreadableList: Bool)`.

### F1-11 · A cloud tool turn that may start again

**Tidy** · ChatViewModel.submitNative · flag-cluster, call-order

One cloud turn can run up to three times: once more with Enigma's search if the provider's is unavailable, and once more after asking whether the provider may search in a chat with message text. Local flags in a loop track it.

**Kept in**

- `searchApproved` (`ChatViewModel.swift:1356`): the provider may search in this chat
- `locationDeclined` (`ChatViewModel.swift:1378`): no tool may use the location
- `fellBack` (`ChatViewModel.swift:1391`): the search fallback was used up; `restarted` on the same line is the other
- `started` (`ChatViewModel.swift:1413`): text or a tool call has arrived, so no more fallback
- `started` (`ChatViewModel.swift:3817`): the lock behind it

**States**

- First run: fellBack false, restarted false
- Run with Enigma's search: fellBack true
- Run after asking about the search: restarted true, searchApproved as answered
- Reply started: started marked

**Moves**

- First run → Reply started: first text (`ChatViewModel.swift:1428`)
- First run → Reply started: first tool call (`ChatViewModel.swift:1414`)
- First run → Run with Enigma's search: search unavailable before the reply (`ChatViewModel.swift:1442`)
- First run → Run after asking about the search: message text is about to enter the request (`ChatViewModel.swift:1446`)
- Run after asking about the search → Run with Enigma's search: then the search is unavailable (`ChatViewModel.swift:1461`)

**Checked and ruled out**

- it starts again for ever: Each reason works once.
- it starts again after the user allowed the search: Allowed, the gate no longer asks for a restart.
- a restarted turn sends the same iMessage twice: One ledger is shared by every run.

**Why this rating:** All of it is inside one function and well tested. The loop is about 80 lines with several local flags, so it is hard to read.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testUnavailableBeforeReplyFallsBackOnce - fallback once; EnigmaTests/NativeToolRequestTests.swift: testUnavailableAfterReplyStartsDoesNotFallBack - not after the reply starts; EnigmaTests/NativeToolRequestTests.swift: testRestartAsksThenSearchesWithTheProvider - restart, allowed; EnigmaTests/NativeToolRequestTests.swift: testRestartDeclinedHasNoSearch - restart, declined; EnigmaTests/NativeToolRequestTests.swift: testRestartThenUnavailableFallsBack - both in one turn; EnigmaTests/NativeToolRequestTests.swift: testRestartDoesNotSendTwice - the shared ledger

**Suggestion:** Give the search a value, `enum SearchPermission { case enigma, provider(approved: Bool), none }`, and a pure `nextRun(after: error)` that returns the next plan or nil.

### F1-12 · A screenshot or imported-model question, with one retry on this Mac

**Tidy** · ChatViewModel.submitScreen · optional-as-state, call-order

The question joins the chat only at the first word, and a cloud try that turns out to be offline may run again on this Mac before that. Locals in one long task hold which try this is and whether the question was accepted.

**Kept in**

- `acceptedSession` (`ChatViewModel.swift:1986`): nil until the question joined the chat; also blocks the retry
- `target` (`ChatViewModel.swift:1996`): the model of this try
- `searchQuery` (`ChatViewModel.swift:2007`): the query the model wrote, kept for the retry
- `searchResults` (`ChatViewModel.swift:2009`): nil until the search ran, kept for the retry

**States**

- Preparing: acceptedSession nil, searchResults nil
- Searched: searchResults set
- Accepted: acceptedSession set
- Second try on this Mac: target is local after a cloud try

**Moves**

- Preparing → Searched: the search returned (`ChatViewModel.swift:2087`)
- Preparing → Accepted: an imported text model is ready (`ChatViewModel.swift:2130`)
- Searched → Accepted: the first word (`ChatViewModel.swift:2147`)
- Preparing → Second try on this Mac: offline before the first word (`ChatViewModel.swift:2164`)

**Checked and ruled out**

- a retry after part of the reply is in the chat: The retry needs acceptedSession nil.
- a second search for the retry: The results are kept.
- a retry that repeats for ever: The second try is local, and only a cloud try may retry.

**Why this rating:** Contained in one function, and each rule has a guard. The accept rule differs by model (2128), which is easy to miss.

**Tests today:** EnigmaTests/SendPathTests.swift: testStopBeforeAcceptanceKeepsTheDraftAndAddsNothing - Stop before the first word; EnigmaTests/LocalInferenceTests.swift: testAQuestionToAnImportedModelJoinsTheChatOnceItIsPrepared - the other accept rule

**Suggestion:** Pull one try into a function that returns `answered` or `offlineBeforeReply`, and let the loop read those two.

### F1-14 · Loading the local model while the user types

**Tidy** · ChatViewModel · task-handle, timing, optional-as-state

A warm-up reads the prompt's start into the local server. One runs at a time, not too often, not again for a model that failed, and the last keystroke during one is looked at when it ends.

**Kept in**

- `warmUpTask` (`ChatViewModel.swift:509`): a warm-up is running
- `lastWarmUp` (`ChatViewModel.swift:512`): when, which model, which typed commands
- `unwarmableModelID` (`ChatViewModel.swift:514`): this model failed; wait for a send
- `draftDuringWarmUp` (`ChatViewModel.swift:516`): typed while one ran

**States**

- Cold: lastWarmUp nil or old
- Warming: warmUpTask set
- Warming, and look again: draftDuringWarmUp set too
- Warm: lastWarmUp recent, same model and commands
- Given up on this model: unwarmableModelID set

**Moves**

- Cold → Warming: typing (`ChatViewModel.swift:1200`)
- Warming → Warming, and look again: more typing (`ChatViewModel.swift:1158`)
- Warming → Warm: it ended well (`ChatViewModel.swift:1204`)
- Warming → Given up on this model: it failed (`ChatViewModel.swift:1205`)
- Warming, and look again → Warming: the later draft needs another start (`ChatViewModel.swift:1209`)
- Given up on this model → Cold: the next send (`ChatViewModel.swift:1241`)
- Warm → Cold: a title used the server (`ChatViewModel.swift:3611`)

**Checked and ruled out**

- a good model marked as failed because the warm-up was interrupted: An interrupted warm-up says it is fine.
- a later draft that is never looked at: It is only kept while the task runs, and the task looks at it as it ends.

**Why this rating:** Four private fields used by three functions. A mistake costs speed, not correctness.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testACommandTypedDuringAWarmUpWarmsAgainWhenItEnds - look again; EnigmaTests/NativeToolRequestTests.swift: testAFailedWarmUpStopsWarmingThatModelUntilTheNextSend - given up, then reset; EnigmaTests/NativeToolRequestTests.swift: testAnotherModelIsWarmedAtOnce - another model; EnigmaTests/NativeToolRequestTests.swift: testNoWarmUpWhereTheTurnWouldNotRunLocalTools - when not to

**Suggestion:** Move the four into a `WarmUp` type with `enum Phase { case cold, warming(later: Draft?), warm(at, key), failed(modelID) }`.

### F1-16 · A chat's title: placeholder, being written, written

**Tidy** · ChatViewModel · persisted, task-handle, optional-as-state, generation-token

Whether a chat still needs a title is never stored. It is worked out by comparing the title with the start of the first question, and "New Chat" is a magic word for "no question yet".

**Kept in**

- `title` (`ChatDomain.swift:163`): "New Chat", the first question's start, or a real title
- `titleRun` (`ChatViewModel.swift:3513`): the title being written; one at a time
- `untitledTemporaryChat` (`ChatViewModel.swift:3515`): a temporary chat that is titled if it is ever saved

**States**

- No question yet: title == "New Chat"
- Placeholder: title == the first question's first 48 characters
- Being written: titleRun set for the chat
- Titled: anything else

**Moves**

- No question yet → Placeholder: the first question (`ChatDomain.swift:201`)
- Placeholder → Being written: the first good reply (`ChatViewModel.swift:3603`)
- Being written → Titled: the model's title fits (`ChatDomain.swift:217`)
- Being written → Placeholder: a new send cancels it (`ChatViewModel.swift:2903`)
- Being written → Placeholder: the chat is deleted (`ChatViewModel.swift:2545`)
- Placeholder → Placeholder: an edited first question (`ChatViewModel.swift:2418`)

**Wrong states that can happen**

- **a chat that never gets a title**
  - How: If a summary runs on this Mac when the first reply ends, or the user sends again before the title is ready, it is not tried again: later there is more than one finished reply.
  - You would see: The chat keeps its first question as its title. This looks intended.
  - Code: `ChatViewModel.swift:3568`, `ChatViewModel.swift:2903`, `ChatViewModel.swift:3555`
- **a first question whose text is "New Chat"**
  - How: The title then equals the magic word, so the next question becomes the title.
  - You would see: Harmless.
  - Code: `ChatDomain.swift:200`, `ChatDomain.swift:207`

**Checked and ruled out**

- a finished title replaced: Only a title that still equals the first question is replaced.

**Why this rating:** The rule is short and tested, and a wrong answer only costs a nicer title.

**Tests today:** EnigmaTests/ChatPersistenceTests.swift: testGeneratedTitleReplacesOnlyTheAutoTitleOnce - only once; EnigmaTests/ChatPersistenceTests.swift: testANewSendCancelsTheTitleCall - cancel; EnigmaTests/ChatPersistenceTests.swift: testTemporaryChatOpenedAsAnOrdinaryChatIsTitled - the saved-later case; EnigmaTests/NativeToolRequestTests.swift: testNoLocalTitleWhileTheFirstExchangeIsCompacting - a summary runs; EnigmaTests/RequestLifecycleTests.swift: testEditingTheFirstMessageKeepsAChosenTitle - edits

**Suggestion:** Leave the saved form. In code, a computed `titleStage: .none, .placeholder, .final` on ChatSession would replace the three comparisons.

### F1-21 · Did the last question use Messages?

**Tidy** · ChatViewModel · optional-as-state

The ID of the chat whose last accepted question used Messages. It lets "send her a message" carry on without typing /messages again.

**Kept in**

- `messagesFollowUpSessionID` (`ChatViewModel.swift:73`): set: a follow-up may use Messages

**States**

- No follow-up: nil, or another chat's ID
- A follow-up may use Messages: equals the open chat

**Moves**

- No follow-up → A follow-up may use Messages: the older /messages path (`ChatViewModel.swift:1102`)
- A follow-up may use Messages → No follow-up: any tool turn is accepted (`ChatViewModel.swift:1484`)
- A follow-up may use Messages → No follow-up: a screenshot or imported-model question (`ChatViewModel.swift:2123`)
- A follow-up may use Messages → No follow-up: a plain cloud question (`ChatViewModel.swift:2305`)
- A follow-up may use Messages → No follow-up: a file task (`ChatViewModel.swift:989`)
- A follow-up may use Messages → No follow-up: another chat opens (`ChatViewModel.swift:2486`)

**Wrong states that can happen**

- **the last question used Messages but the ID is nil**
  - How: A typed /messages on a model with tools goes through acceptNative, which clears it (1484). The comment at 70 says it marks any request that used Messages. A model with tools needs no hint, so it matters only if the user then switches to a model without tools.
  - You would see: After such a switch, "send her a message" is not recognized. The user types /messages.
  - Code: `ChatViewModel.swift:1484`, `ChatViewModel.swift:1102`, `ChatViewModel.swift:70`

**Why this rating:** One optional, five places that clear it, and a mistake costs one typed word.

**Tests today:** EnigmaTests/SendPathTests.swift: testOnlyMessagesOffersItselfForTheFollowUp - every send path

**Suggestion:** Work it out from the last user message's `turnKind == .messages`, which `ComposerSender.searches(edit:of:)` already does, and drop the field.

### F1-26 · The tour's scripted reply

**Tidy** · ChatViewModel · task-handle, distributed

The tour plays a fake reply by driving the real `state` through searching and streaming, with its own task. The tour's own step is kept in GuidedTour, and the two must stop together.

**Kept in**

- `tourReply` (`ChatViewModel.swift:57`): the script is playing
- `state` (`ChatViewModel.swift:116`): borrowed for the script

**States**

- Not playing: tourReply nil
- Playing its steps: tourReply set, state .searching
- Playing its words: tourReply set, state .streaming

**Moves**

- Not playing → Playing its steps: a tour step sends its example (`ChatViewModel.swift:3716`)
- Playing its steps → Playing its words: the steps are over (`ChatViewModel.swift:3740`)
- Playing its words → Not playing: the script ends (`ChatViewModel.swift:3761`)
- Playing its steps → Not playing: the tour moves on (`AppShellView.swift:827`)
- Playing its steps → Not playing: New chat (`ChatViewModel.swift:2466`)

**Checked and ruled out**

- a temporary chat starts while the script plays, and the script goes on: startTemporaryChat does not cancel the script (353-367), so the chat would stay busy until it ended. But the summon and selection shortcuts are caught during the tour, by the selection stop itself (417) or because the tour enlarged the window (454, 397).
- the script finishing after it was cancelled: It checks for the cancel after every sleep.
- a real request and the script at once: The script does not start while the chat is active, and the script itself makes the chat active.

**Why this rating:** Safe today. It is separate from the real path but shares `state`, which is the only reason `state` can be busy with no request besides a model load.

**Tests today:** EnigmaTests/EnigmaWelcomeTests.swift: testATourExamplePlaysWhileAModelInstalls - during an install; EnigmaTests/EnigmaWelcomeTests.swift: testEndingTheTourMidSummonOpensNothing - leaving midway

**Suggestion:** Make it a case of F1-01's enum, `tour(Task)`, and let startTemporaryChat cancel it like newChat does.

### F1-06 · Holding streamed text for the next screen update

**Leave as is** · ChatViewModel · timing, task-handle, call-order

Text arrives faster than the window can draw. Pieces are held and shown at most 30 times a second, and anything that ends or reads the reply must first show what is held.

**Kept in**

- `heldText` (`ChatViewModel.swift:434`): text received but not shown
- `heldTextTask` (`ChatViewModel.swift:435`): the timer for the next update
- `lastTextShownAt` (`ChatViewModel.swift:436`): when text was last shown
- `textInterval` (`ChatViewModel.swift:438`): 33 ms, changed only in tests

**States**

- Nothing held: heldText nil, heldTextTask nil
- Held, timer running: both set

**Moves**

- Nothing held → Nothing held: a piece after the interval shows at once (`ChatViewModel.swift:2616`)
- Nothing held → Held, timer running: a piece within the interval (`ChatViewModel.swift:2618`)
- Held, timer running → Nothing held: the timer, or anything that needs the text (`ChatViewModel.swift:2631`)
- Held, timer running → Nothing held: a restarted reply throws it away (`ChatViewModel.swift:2647`)

**Checked and ruled out**

- text held with no timer: A piece either shows at once or starts the timer in the same call.
- text left out when a reply ends, stops, or the app quits: Finish, Stop, quit and losing focus all call showHeldText first.

**Why this rating:** Small, private, and every exit is covered by tests.

**Tests today:** EnigmaTests/RequestLifecycleTests.swift: testFastLocalStreamIsPacedAndStopDoesNotWaitForArchive - pacing and Stop; EnigmaTests/RequestLifecycleTests.swift: testHeldTextIsShownBeforeAnythingThatFollowsIt - order with other events

**Suggestion:** Fine as it is. If it moves, it could become its own small type with `add`, `show` and `discard`.

### F1-10 · What the selection tools proposed in this reply

**Leave as is** · ChatViewModel · optional-as-state, generation-token, parser-mode

The running request's proposed edit and translation, kept until it ends. Its presence means "this request has a selection".

**Kept in**

- `nativeProposals` (`ChatViewModel.swift:519`): the request, reply and proposals; nil on other requests
- `edit` (`ChatViewModel.swift:3782`): the proposed edit, latest wins
- `endsWithTranslation` (`ChatViewModel.swift:3784`): the next text needs a new paragraph

**States**

- No selection: nil
- Nothing proposed yet: set, edit nil
- Edit proposed: edit set
- Just wrote a translation: endsWithTranslation true

**Moves**

- No selection → Nothing proposed yet: a turn with a selection starts (`ChatViewModel.swift:1287`)
- Nothing proposed yet → Edit proposed: propose_edit (`ChatViewModel.swift:1788`)
- Nothing proposed yet → Just wrote a translation: propose_translation (`ChatViewModel.swift:1795`)
- Just wrote a translation → Nothing proposed yet: the reply starts again (`ChatViewModel.swift:1776`)
- Edit proposed → No selection: the reply ends and the card is made (`ChatViewModel.swift:3148`)

**Checked and ruled out**

- proposals of an old request used by a new one: Every use compares the request ID, and a new request clears them.

**Why this rating:** One value with the request ID inside, cleared at both ends.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testSelectionProposalBecomesRevision - edit to card; EnigmaTests/NativeToolRequestTests.swift: testTranslationShowsBeforeTheModelsNextStep - translation shown at once; EnigmaTests/NativeToolRequestTests.swift: testAProposalSurvivesALaterErrorAndDoesNotPasteItself - failure after a proposal

**Suggestion:** Fine as it is. It would move into the `Request` value of F1-01.

### F1-23 · A chat, from no chat to saved to gone

**Leave as is** · ChatViewModel · optional-as-state, derived-ladder

A new chat is no chat at all. One is made when first used, stays out of the file until it has a message, and falls off the end after ten.

**Kept in**

- `selectedSessionID` (`ChatViewModel.swift:60`): nil: a new chat that does not exist yet
- `sessions` (`ChatViewModel.swift:55`): every chat, saved or not
- `messages` (`ChatDomain.swift:164`): empty: not saved, not in Recents

**States**

- No chat yet: selectedSessionID nil
- In memory only: in sessions, no messages
- Saved: has a message and is not temporary
- Gone: deleted, left while empty, or past the tenth

**Moves**

- No chat yet → In memory only: first use (`ChatViewModel.swift:2571`)
- In memory only → Saved: the first message (`ChatViewModel.swift:2593`)
- In memory only → Gone: left while empty (`ChatViewModel.swift:2498`)
- Saved → Gone: ten newer chats (`ChatViewModel.swift:2668`)
- Saved → Gone: Delete (`ChatViewModel.swift:2547`)
- Saved → No chat yet: New chat (`ChatViewModel.swift:2476`)

**Checked and ruled out**

- a selected ID with no such chat: The open chat is always kept, and deleting it opens a new one first.
- an empty chat saved to disk: Every save filters it out.

**Why this rating:** `isUnsaved` is the one test and every save uses it. An enum would have to be kept in step with the list.

**Tests today:** EnigmaTests/LocalInferenceTests.swift: testNewChatDuringAReplyStopsItAndKeepsItsChat - New chat during a reply; EnigmaTests/RequestLifecycleTests.swift: testTheOpenChatIsKeptWhenEveryOtherLooksNewer - what is dropped; EnigmaTests/ChatStateTests.swift: testLeavingAChatForgetsWhatItShowed - what leaving clears

**Suggestion:** Fine as it is.

### F1-24 · Writing the chat history

**Leave as is** · ChatSessionWriter · task-handle, timing

One write at a time, one waiting snapshot, and a half-second delay for streamed text. Three optionals hold it.

**Kept in**

- `pendingSnapshot` (`ChatSessionStore.swift:125`): something to write; asked for the chats only when written
- `delayedSave` (`ChatSessionStore.swift:126`): a write is due within half a second
- `writeTask` (`ChatSessionStore.swift:127`): a write is running

**States**

- Nothing to write: all nil
- Due: pendingSnapshot and delayedSave set
- Writing: writeTask set
- Writing, and more to write: writeTask and pendingSnapshot set

**Moves**

- Nothing to write → Due: streamed text (`ChatSessionStore.swift:167`)
- Due → Writing: the delay ends, or flush() (`ChatSessionStore.swift:188`)
- Writing → Writing, and more to write: a new change (`ChatSessionStore.swift:164`)
- Writing, and more to write → Writing: the write ends (`ChatSessionStore.swift:193`)
- Writing → Nothing to write: the write ends (`ChatSessionStore.swift:191`)
- Writing, and more to write → Nothing to write: quit (`ChatSessionStore.swift:203`)

**Checked and ruled out**

- something to write that nothing will write: While a write runs, its end writes the rest. Otherwise schedule() starts the timer or writes at once.
- an older write landing after a newer one: One serial queue, and the quit write waits for it.
- a quit that loses the last change: The quit write takes the newest snapshot on the main thread.

**Why this rating:** Small, private, and tested with a fake clock.

**Tests today:** EnigmaTests/ChatPersistenceTests.swift: testCoalescesOneThousandUpdatesBeforeTakingSnapshot - the delay; EnigmaTests/ChatPersistenceTests.swift: testQueuedSnapshotsAndCancelledDelayCannotOverwriteNewerArchiveOrClear - order; EnigmaTests/ChatPersistenceTests.swift: testFlushSynchronouslyWritesTheNewestStateBeforeReturning - quit

**Suggestion:** Fine as it is.

### F1-25 · The copy of a history that could not be read

**Leave as is** · ChatSessionStore · persisted, timing

Two files and one date are the state: when chats.json cannot be read in full, a second copy is kept for a week, and deleting a chat also takes it out of that copy.

**Kept in**

- `fileURL` (`ChatSessionStore.swift:18`): chats.json
- `unreadableCopyURL` (`ChatSessionStore.swift:20`): chats-unreadable.json; its date is when it was kept

**States**

- No copy: the second file does not exist
- Copy kept: it exists, dated less than a week ago
- Expired: older than a week

**Moves**

- No copy → Copy kept: some or all chats could not be read (`ChatSessionStore.swift:57`)
- Copy kept → Expired: a week passes, seen at the next launch (`ChatSessionStore.swift:64`)
- Expired → No copy: removed at launch (`ChatSessionStore.swift:65`)
- Copy kept → Copy kept: a chat is deleted from it (`ChatSessionStore.swift:80`)
- Copy kept → No copy: nothing else is left in it (`ChatSessionStore.swift:78`)

**Checked and ruled out**

- a later save changing the kept copy too: The copy can be a second link to the same file, but saves replace chats.json instead of writing into it, and so does a delete.
- a kept copy that never expires: Its date is set when it is kept and set back after a delete.

**Why this rating:** The form on disk is the natural one, and all of it is in one file of about 60 lines.

**Tests today:** EnigmaTests/ChatPersistenceTests.swift: testAHistoryThatCannotBeReadOnceIsStillThereNextTime - kept; EnigmaTests/ChatPersistenceTests.swift: testAReadableOrMissingHistoryLeavesNoCopy - not kept; EnigmaTests/LocalInferenceTests.swift: testDeletingAChatRemovesItFromTheUnreadableCopyToo - deleting

**Suggestion:** Fine as it is.
