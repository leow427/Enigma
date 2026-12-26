# Lifecycles that span files

18 state machines: 13 with a bug, 1 fragile, 4 to tidy, 0 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [X1-01](#x1-01--whether-a-question-sent-again-may-search) Whether a question sent again may search (bug)
- [X1-02](#x1-02--may-the-failure-card-say-the-message-stayed-here-two-more-ways-it-is-wrong) May the failure card say the message stayed here (two more ways it is wrong) (bug)
- [X1-03](#x1-03--what-a-restarted-cloud-reply-keeps) What a restarted cloud reply keeps (bug)
- [X1-04](#x1-04--a-screenshot-already-sent-still-counted-as-the-next-drafts) A screenshot already sent, still counted as the next draft's (bug)
- [X1-05](#x1-05--which-models-rules-read-the-draft-and-which-model-answers-it) Which model's rules read the draft, and which model answers it (bug)
- [X2-01](#x2-01--what-would-be-lost-if-this-chat-were-replaced) What would be lost if this chat were replaced (bug)
- [X2-02](#x2-02--a-sheet-on-the-chat-window-while-something-else-wants-the-window) A sheet on the chat window while something else wants the window (bug)
- [X2-03](#x2-03--which-field-gets-the-keys-when-enigma-comes-back) Which field gets the keys when Enigma comes back (bug)
- [X2-04](#x2-04--ghost-mode-across-a-tour-stop) Ghost mode across a tour stop (bug)
- [X2-05](#x2-05--is-a-card-asking-something) Is a card asking something? (bug)
- [X3-01](#x3-01--a-daily-limit-switch-that-lands-after-the-person-picked-another-free-model) A daily-limit switch that lands after the person picked another free model (bug)
- [X3-02](#x3-02--replacing-the-copy-of-enigma-that-is-running) Replacing the copy of Enigma that is running (bug)
- [X3-07](#x3-07--now-using-the-newest-version-said-once-and-then-forgotten) "Now using the newest version", said once and then forgotten (bug)
- [X3-04](#x3-04--a-question-waiting-inside-a-claude-code-tool-call-with-a-time-limit-on-one-side-only) A question waiting inside a Claude Code tool call, with a time limit on one side only (fragile)
- [X1-06](#x1-06--work-on-files-counted-as-a-reply) Work on files counted as a reply (tidy)
- [X3-03](#x3-03--one-chatgpt-sign-in-held-by-two-codex-programs) One ChatGPT sign-in, held by two Codex programs (tidy)
- [X3-05](#x3-05--this-provider-cant-search-kept-after-the-account-changes) "This provider can't search", kept after the account changes (tidy)
- [X3-06](#x3-06--a-sign-in-that-finishes-later-chooses-the-provider) A sign-in that finishes later chooses the provider (tidy)

### X1-01 · Whether a question sent again may search

**Bug** · ChatViewModel.resend, with ComposerSender and NativeToolPlan · optional-as-state, distributed

Regenerate and Try again share one path, which works out "did this turn search?" from the old reply's saved sources. No sources is read as "it chose not to search". It can also mean "it never got that far" or "its search failed". extends F1-05.

**Kept in**

- `searched` (`ChatViewModel.swift:197`): false when the old reply has no sources; nil only for an edit
- `pendingResend` (`ChatViewModel.swift:202`): carries that answer into the new request
- `searchSources` (`ChatDomain.swift:120`): the old reply's sources; missing or empty has three meanings
- `searchDeclined` (`AssistantToolbox.swift:25`): set when the new request must offer no search

**States**

- The old reply searched: searchSources not empty
- The old reply finished without searching: searchSources empty, the reply has text
- The old reply never got the chance: searchSources empty, the reply is blank or cut short
- The old reply searched and the search failed: searchSources empty, activity.searches not empty

**Moves**

- The old reply never got the chance → The old reply finished without searching: Try again on the failure card reads no sources as "didn't search" (`ChatViewModel.swift:2389`)
- The old reply searched and the search failed → The old reply finished without searching: Regenerate does the same (`ChatViewModel.swift:2389`)
- The old reply finished without searching → Search taken out of the new request: submitNative remakes the plan without search (`ChatViewModel.swift:1285`)

**Wrong states that can happen**

- **a cloud question that failed before any answer is sent again with search taken away**
  - How: Steps: 1) Cloud mode, a model with tools, automatic search on. Ask "What's the latest news today?". The plan offers search. 2) The question and an empty reply join the chat before anything is sent (1407, 1482-1483). 3) The connection is down, or the provider is busy or too slow. The card says so and offers Try again and "Answer on this Mac", with this question's ID (3085-3087). 4) Press either (AppShellView 331, 338). resend finds no sources, so `searched` is false (2389-2392). 5) submitChat adds no /search (ComposerSender 119, 136), and submitNative drops search, places and weather (1285, AssistantToolbox 54-58, 81, 88). I looked for a guard that treats a blank or failed reply apart: there is none, and nothing on the message records what was asked for. A typed /search is lost in the same way, since the command isn't in the saved text.
  - You would see: The second try answers from memory, with old news or "I can't look that up", and nothing says that search was off. Every further Try again or Regenerate does the same. Only editing the message, or typing it again, searches.
  - Code: `ChatViewModel.swift:1407`, `ChatViewModel.swift:1482`, `ChatViewModel.swift:3086`, `AppShellView.swift:331`, `AppShellView.swift:338`, `ComposerSender.swift:136`, `ComposerSender.swift:119`, `ChatViewModel.swift:2389`, `ChatViewModel.swift:2392`, `ChatViewModel.swift:1285`, `AssistantToolbox.swift:56`, `AssistantToolbox.swift:81`
- **a reply stopped while it was still thinking is regenerated with search taken away**
  - How: Steps: 1) as above, but press Stop during Thinking. The blank reply stays in the chat, with Regenerate on it (EnigmaConversationLogic 117). 2) Regenerate, or Command-R (AppShellView 1592-1603), takes the same path. On this Mac the question joins the chat at the first word or tool call (1331, 1334), so Stop after "Let me look that up" does it too.
  - You would see: The same: the new reply never searches.
  - Code: `ChatViewModel.swift:1334`, `EnigmaConversationLogic.swift:117`, `AppShellView.swift:1603`, `ChatViewModel.swift:2389`, `ChatViewModel.swift:1285`
- **a reply whose search failed is regenerated with search taken away**
  - How: Steps: 1) the model calls web_search and the search fails (blocked, rate limited, no results). The tool returns the error as text and reports no sources (WebSearchTool 95, 99-100). 2) The model finishes: "I couldn't search just now." 3) Press Regenerate a minute later. `searched` reads the sources, not activity.searches, which does record the search (ChatViewModel 2862-2864), so it is false.
  - You would see: docs/Chat.md says a regenerated reply searches again if the old one searched, and that a reply can have searched and have no sources (222, 307). This one did, and the new reply can't search at all.
  - Code: `WebSearchTool.swift:100`, `WebSearchTool.swift:95`, `ChatViewModel.swift:2863`, `ChatViewModel.swift:2390`, `ChatViewModel.swift:1285`

**Why this rating:** Being offline or rate limited, then pressing Try again, is the normal way to use that button. The answer looks fine but is out of date, and nothing on screen says why. docs/Chat.md 331 says Try again "sends the same message on the same route".

**Check:** Read ChatViewModel 2381-2400, 1283-1285, 1407, 1482, 3080-3090, AssistantToolbox 54-91 and AppShellView 326-343. A blank, stopped or failed reply has no sources, so resend sets searched to false and withoutSearch() takes search, places and weather away. Try again after being offline is the everyday case. The rule is only right for a reply that finished.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testNativeTurnKindsAndARegenerateAddsNoSearch - a finished reply that didn't search is regenerated without search (must stay so); EnigmaTests/WebSearchTests.swift: testRegeneratingRepeatsTheOldRepliesSearch - a finished reply with sources searches again; EnigmaTests/ComposerSenderTests.swift: testACloudFailureIsTriedAgainThereOrHere - Try again after a cloud failure, but not with a question that would search

**Suggestion:** Make `searched` nil ("decide as a new message does") unless the old reply finished: `let finished = reply has text && activity phase isn't failed or cancelled`; and count activity.searches as well as searchSources. For a typed /search, keep a session-only `askedToSearch` on the user message, as turnKind is kept. For a model without tools, resolve the text again as an edit does (ComposerSender 134). Use the same `finished` test for the 0.7 temperature (1276-1279).

### X1-02 · May the failure card say the message stayed here (two more ways it is wrong)

**Bug** · ChatViewModel, ReplyFailure.Context, AssistantActivity · leaky-enum, call-order, optional-as-state

extends F1-17. The card's privacy sentence also depends on `activity.notice`, a line of text used for two different things, and on the order of two calls in stopStreaming.

**Kept in**

- `notice` (`AssistantActivity.swift:78`): the line above a reply; any text here also counts as "another model may have had the words"
- `mayHaveSentElsewhere` (`ReplyFailure.swift:44`): worked out from notice, the steps and mayHaveLeft
- `unsentMayHaveLeft` (`ChatViewModel.swift:136`): true for the rest of the launch once set
- `trace` (`ChatViewModel.swift:109`): also says whether the request is /compact; cleared by endTrace

**States**

- Nothing can have left: no notice, only thinking steps, mayHaveLeft false
- May have left: notice set, or a search or summary step, or mayHaveLeft true

**Moves**

- Nothing can have left → May have left: beginGeneration puts the one-time line on the reply, before anything is sent (`ChatViewModel.swift:2929`)
- Nothing can have left → May have left: the free pool or a refused new model says which model answers instead (`AssistantActivity.swift:123`)
- Nothing can have left → May have left: Stop during /compact marks every later draft (`ChatViewModel.swift:3108`)

**Wrong states that can happen**

- **the first try can't connect, but the card talks about a lost connection**
  - How: Steps: 1) Enigma has just moved to a newer version of the chosen cloud model. 2) Send a message with no connection. beginGeneration puts "Now using X, the newest version of Y." on the activity before anything is sent (2928-2929). 3) The try fails as offline. The context reads any notice as proof that another model may have had the words (ReplyFailure 52), so nothingSent is nil (90) and the offline case falls to the lost-connection one (174, 180-181). 4) noteWhatMayHaveLeft then also takes the chat's questions out of questionsKeptHere (3104-3107), so Try again stays silent too. The lines about free models being out, about files staying here and about a long chat go the same way (ComposerSender 116, 230; ChatViewModel 2340, 2349).
  - You would see: "The connection to Anthropic was lost. No reply arrived." instead of "Couldn't reach Anthropic. Your message didn't leave this Mac." With the free models used up, a failure of the model on this Mac leaves out "Nothing was sent." docs/Chat.md 324-325 promises the sentence for a first try with no connection.
  - Code: `ChatViewModel.swift:2928`, `ChatViewModel.swift:2929`, `ReplyFailure.swift:52`, `ReplyFailure.swift:90`, `ReplyFailure.swift:174`, `ReplyFailure.swift:181`, `ReplyFailure.swift:154`, `ChatViewModel.swift:3104`, `ChatViewModel.swift:3107`
- **stopping /compact counts as an unsent message that may have left**
  - How: Steps: 1) /compact, on any route, then Stop. 2) stopStreaming calls endTrace first (2445), which clears trace (2951). 3) noteWhatMayHaveLeft runs next (2446). isCompactRequest reads trace (3242), so it is false by now, and line 3108 sets unsentMayHaveLeft. On a local /compact the check at 3104 doesn't stop it either, because the summary step counts as more than the model (AssistantActivity 104-106, ChatViewModel 3270). finishGeneration has the right order (3170, then 3175). Nothing ever clears the flag, and every new message in any chat starts from it (2906, 3094).
  - You would see: For the rest of the launch, in every chat, a new message that fails no longer says "Nothing was sent." or "Your message didn't leave this Mac.", and with no connection the card says the connection was lost. The person is told less than Enigma knows, never that something stayed when it left.
  - Code: `ChatViewModel.swift:2445`, `ChatViewModel.swift:2951`, `ChatViewModel.swift:2446`, `ChatViewModel.swift:3242`, `ChatViewModel.swift:3108`, `ChatViewModel.swift:3270`, `ChatViewModel.swift:3094`, `ChatViewModel.swift:2906`, `ChatViewModel.swift:3170`, `ChatViewModel.swift:3175`

**Why this rating:** Small. The card never claims too much, but it loses the sentence that people trust Enigma for, and in the first case it describes the wrong failure.

**Check:** stopStreaming calls endTrace (which clears trace, 2951) before noteWhatMayHaveLeft reads isCompactRequest (3242), so unsentMayHaveLeft is set for the rest of the launch. The first case is the same as the second half of X3-07.

**Tests today:** EnigmaTests/ReplyFailureTests.swift: testOfflineSaysTheMessageStayedOnlyWhenNothingWasSentBefore - pins that a free-pool notice hides the sentence (right for that notice); EnigmaTests/RequestLifecycleTests.swift: testAMessageSentInBetweenDoesNotVouchForAnEarlierOne - the per-launch flag; no test stops /compact

**Suggestion:** Two one-line fixes. In stopStreaming call noteWhatMayHaveLeft() before endTrace(.stopped). In AssistantActivity keep a separate fact, `private(set) var triedAnotherModel = false`, set in apply(.notice) from the provider streams, and give the line set at the start its own event or setter; ReplyFailure 52 then reads the fact, not the text.

### X1-03 · What a restarted cloud reply keeps

**Bug** · ChatViewModel.restartNativeReply, with CloudPreferencesStore and the resend · distributed, call-order

extends F1-19, F8-12 and F1-11. A ChatGPT or Claude Code reply can start again once or twice. restartNativeReply replaces the activity and blanks the reply, but the one-time line was already used up and the old turn may already be gone.

**Kept in**

- `activity` (`ChatViewModel.swift:87`): replaced on a restart; only the searches are carried over
- `isAnnounced` (`CloudPreferencesStore.swift:10`): saved as true the moment the line is taken
- `nextReplyNotice` (`ChatViewModel.swift:89`): cleared the moment the line is taken
- `pendingResend` (`ChatViewModel.swift:202`): nil once the first run wrote a word

**States**

- First run: activity has the line; the old turn may still come back
- Running again: new activity without the line; the reply is blank again

**Moves**

- First run → Running again: the provider's search is unavailable (`ChatViewModel.swift:1441`)
- First run → Running again: message text was read while the provider's search is on (`ChatViewModel.swift:1445`)
- Running again → First run's reply cleared: restartNativeReply (`ChatViewModel.swift:1765`)

**Wrong states that can happen**

- **the one-time line is used up, but the reply that lands doesn't show it**
  - How: Steps: 1) ChatGPT or Claude Code, with its own search on, and a newer model just adopted, or Auto sending a long chat to the cloud. 2) beginGeneration takes the line and marks it as said (2928-2930, CloudPreferencesStore 135-136). 3) The provider's search turns out to be unavailable (1441), or the model reads Messages (3838, 1445). 4) restartNativeReply makes a new activity and keeps only the searches (1780); the reply's copy follows on the next line. The view draws the line from the activity (EnigmaMessageList 517). Nothing puts it back.
  - You would see: "Now using X, the newest version of Y." or "Answered in the cloud: ..." shows for a moment, then goes and never comes back. docs/Cloud-Model-Selection.md 141 says the first reply says it.
  - Code: `ChatViewModel.swift:2928`, `CloudPreferencesStore.swift:135`, `ChatViewModel.swift:1441`, `ChatViewModel.swift:1445`, `ChatViewModel.swift:1780`, `ChatViewModel.swift:1781`, `EnigmaMessageList.swift:517`
- **/compact uses up the line, though it has no reply to show it on**
  - How: Steps: 1) a newer model was just adopted for the chosen provider. 2) The first thing sent on it is /compact. compactNow calls beginGeneration (3265), which takes the line for any request (2928). 3) /compact writes no reply (3241-3242), so there is no row to draw it. A send that is stopped or fails before it joins the chat loses it the same way.
  - You would see: The person is never told that the model changed.
  - Code: `ChatViewModel.swift:3265`, `ChatViewModel.swift:2928`, `ChatViewModel.swift:3242`, `CloudPreferencesStore.swift:136`
- **the old turn is gone and the new reply is blank**
  - How: Steps: 1) ChatGPT or Claude Code with its own search on. Edit an earlier message, or regenerate a reply that searched, so that the answer needs Messages. 2) The model writes "Let me check...". That first word drops the old question and everything after it (2603-2605). 3) It reads a chat. The run starts again and the new reply is blanked (1765). 4) A card asks whether the provider may search (1457). Press Stop. restoreResend has nothing to put back (2425).
  - You would see: Everything after the edited message is gone, and the reply in its place is empty. An ordinary Stop would have left at least the words already written. docs/Chat.md does say that the old reply goes once the new one starts, and that a restart clears the text so far (289), so this is rare and half meant.
  - Code: `ChatViewModel.swift:2603`, `ChatViewModel.swift:2605`, `ChatViewModel.swift:1445`, `ChatViewModel.swift:1765`, `ChatViewModel.swift:1457`, `ChatViewModel.swift:2449`, `ChatViewModel.swift:2425`

**Why this rating:** Small. Nothing false is shown, and the third case needs four things together. But the first two silently use up a message that is meant to be said once.

**Check:** 1780 keeps only the searches; 2928 takes the line for /compact too. The third case is partly documented and rare.

**Tests today:** EnigmaTests/NativeToolRequestTests.swift: testARestartedReplyKeepsTheSearchesAlreadySent - searches are carried over; the line isn't checked; EnigmaTests/NativeToolRequestTests.swift: testAReplySaysTheModelMovedAndGoesBackWhenItsRefused - the line, without a restart; EnigmaTests/NativeToolRequestTests.swift: testStopWhileRestartCardShowsEndsTheTurn - Stop on the second card, but not on an edit or a regenerate

**Suggestion:** Carry the line over as the searches are: `AssistantActivity(id:keeping:notice:)`. Take the saved "now using" line only when the reply joins the chat (append(message), where the activity is copied), not in beginGeneration, so /compact and failed starts leave it. For the third case, commit the resend only once a run can no longer be restarted, or keep it as it is and write it down.

### X1-04 · A screenshot already sent, still counted as the next draft's

**Bug** · ComposerSender, with ScreenComposerCoordinator and AppShellView · distributed, derived-ladder

extends F4-01 and F4-12. After a screenshot question is sent, the text field and the picture's card already look empty, but the picture itself stays in the composer until the first word of the reply. The rule for queuing still sees it there.

**Kept in**

- `attachment` (`ScreenComposerCoordinator.swift:11`): the picture; removed only when the question is accepted
- `sentDraft` (`AppShellView.swift:72`): the text that was sent; knows nothing of the picture
- `pendingUserMessage` (`ChatViewModel.swift:426`): the question waiting for the first word; hides the picture's card

**States**

- Picture on the next draft: attachment set, no pendingUserMessage
- Picture already sent, waiting: attachment set, pendingUserMessage set, its card hidden
- Accepted: attachment nil

**Moves**

- Picture on the next draft → Picture already sent, waiting: Send (`ComposerSender.swift:231`)
- Picture already sent, waiting → Accepted: the reply's first word (`ChatViewModel.swift:2147`)

**Wrong states that can happen**

- **a new text-only draft is refused by the queue because of the picture that was already sent**
  - How: Steps: 1) take a screenshot, type a question, press Return. Locally the question waits for the first word (ChatViewModel 2126-2127, 2146-2147), which comes after the model has loaded and read the picture. 2) The field is blank (ComposerSender 286-291) and the picture's card is hidden (AppShellView 189). 3) Type a follow-up. canQueueDraft passes `screen.attachment != nil` (309), so canQueue is false (ComposerSubmission 87). 4) Return does nothing: submitDraft returns without a word (53). The Queue button is there but grey (EnigmaComposer 157-158, 170), and its tooltip still says "Queue this message · Return". The picture goes only on acceptance (235).
  - You would see: For as long as the model takes to start, often many seconds, a follow-up can't be queued and nothing says why. It works again at the first word. Nothing is lost.
  - Code: `ComposerSender.swift:231`, `ChatViewModel.swift:2147`, `ComposerSender.swift:291`, `AppShellView.swift:189`, `ComposerSender.swift:309`, `ComposerSubmission.swift:87`, `ComposerSender.swift:53`, `EnigmaComposer.swift:170`, `EnigmaComposer.swift:172`, `ComposerSender.swift:235`

**Why this rating:** Small but easy to meet: it happens after a screenshot question to any model that sees pictures, for as long as the reply takes to start. docs/Chat.md 98-101 keeps back only a draft that has the picture itself.

**Check:** 309 counts screen.attachment although AppShellView 189 hides it as already sent. Small: nothing is lost.

**Tests today:** EnigmaTests/ComposerSenderTests.swift: testADraftWithAPictureIsNotQueued - a picture taken for the next draft (must stay refused)

**Suggestion:** Store the picture's ID with the sent draft (`sentDraft: (text, messageID, screenshotID)`) and count the attachment only when it isn't that one: `hasAttachments: draftScreenshot != nil || files.selection != nil`. AppShellView 189 can then use the same value. This fits the one "sent draft" value that F4-01 asks for.

### X1-05 · Which model's rules read the draft, and which model answers it

**Bug** · ComposerSender and SendPlanner · derived-ladder, distributed

Two places work out who will answer. ComposerSender asks the model of the chosen mode, to decide whether to recognize searches and Messages requests in the wording. SendPlanner may then send the draft to this Mac instead, when the free models are used up or "Answer on this Mac" is pressed. New; not in the list of known machines.

**Kept in**

- `nativeTools` (`ComposerIntent.swift:26`): true means the model chooses its own tools, so nothing is recognized
- `composerChoosesTools` (`ComposerSender.swift:330`): worked out from the chosen mode
- `freeModelsOutNotice` (`SendPlanner.swift:18`): not nil sends the draft to this Mac instead

**States**

- One model reads and answers: the chosen mode's model answers
- Read for a cloud model, answered here: nativeTools true, plan is .local with a model without tools

**Moves**

- One model reads and answers → Read for a cloud model, answered here: every free model is used up (`SendPlanner.swift:34`)
- One model reads and answers → Read for a cloud model, answered here: "Answer on this Mac" for a draft (`ComposerSender.swift:270`)

**Wrong states that can happen**

- **nothing was recognized, yet the model that answers can't choose tools itself**
  - How: Steps: 1) Cloud with Free models, automatic search on, and an imported local model (no tools). 2) All free models are used up. 3) Type "What's the latest news today?". composerChoosesTools asks about the free model, which has tools (331-332, CloudModelCapabilities 206-208), so search isn't recognized and no chip shows (ComposerIntent 97). 4) answeringMode picks this Mac (SendPlanner 33-34), and the imported model gets the plain path (54). 5) submitChat calls submit with searchEnabled false (122), and shouldSearch adds nothing (1922). A request about Messages is missed in the same way (ComposerIntent 74-75).
  - You would see: The reply comes from memory under the line "Answered on this Mac". The same words in Local mode show a search chip and do search. docs/Web-Search.md promises automatic search on models without tools.
  - Code: `ComposerSender.swift:331`, `CloudModelCapabilities.swift:207`, `ComposerIntent.swift:97`, `SendPlanner.swift:33`, `SendPlanner.swift:54`, `ComposerSender.swift:122`, `ChatViewModel.swift:1922`, `ComposerIntent.swift:74`

**Why this rating:** Small. It needs an imported model and used-up free models. The catalogue's three models all have tools and are not affected. Auto handles its own case (ChatViewModel 2351).

**Check:** 331 asks about shell.selectedMode; SendPlanner 33 may answer on this Mac. Needs an imported model without tools.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testEverySendUsesThisMacWhileFreeModelsAreOut - the route for both kinds of local model, not what was recognized

**Suggestion:** Let the planner say who answers, and ask it first: `sendPlanner.answeringModel` gives the mode after the fallback, and composerChoosesTools uses that in place of shell.selectedMode. sendDraftHere should resolve the draft again with `.local`.

### X2-01 · What would be lost if this chat were replaced

**Bug** · ChatReturnState, plus additions by hand in AppShellView · distributed, derived-ladder

extends F2-14, F3-05, F5-02 and F5-05. Four places decide for themselves whether the open chat may be replaced: coming back after five minutes, an update restart, a Help stop, and the tour from the invite or Replay. Each counts a different set of things. An open message editor is counted by Help and by the Screen Recording card only, and the invite and Replay count nothing.

**Kept in**

- `hasUnsentWork` (`SpotlightPanelController.swift:130`): what the five-minute rule and the selection shortcut look at; no open editor
- `unfinishedWork` (`SpotlightPanelController.swift:144`): what an update restart asks about; no open editor
- `hiddenAt` (`SpotlightPanelController.swift:231`): when the time away began
- `isEditingMessage` (`AppShellView.swift:46`): a sent message is open in its editor; only the view knows
- `editedText` (`EnigmaMessageList.swift:266`): the words typed in that editor; they live only in the row
- `canShowStops` (`AppShellView.swift:1387`): what a Help stop looks at; the fullest list

**States**

- nothing to lose: hasUnsentWork false, isEditingMessage false, no temporary chat with messages
- unsent draft: draft or attachment set, hasUnsentWork true
- editing a sent message: isEditingMessage true, hasUnsentWork still false
- temporary chat with messages: isTemporaryChat and messages not empty

**Moves**

- nothing to lose → editing a sent message: the pencil beside a sent message (`EnigmaMessageList.swift:332`)
- editing a sent message → nothing to lose: coming back after five minutes starts a new chat (`SpotlightPanelController.swift:711`)
- unsent draft → nothing to lose: the tour types its example over the draft (`AppShellView.swift:822`)
- temporary chat with messages → nothing to lose: the tour ends and opens a new chat (`AppShellView.swift:1412`)

**Wrong states that can happen**

- **A message is open in its editor, and coming back starts a new chat**
  - How: 1. Press the pencil on a sent message and type (EnigmaMessageList 332). 2. Hide Enigma with the summon shortcut, Command-H or Privacy Hide, which sets hiddenAt (757). Escape would only close the editor. 3. Come back after more than five minutes. hasUnsentWork does not look at the editor (160-161), so the guard at 180 passes and show() asks for a new chat (710-711). The list is rebuilt for the new chat (AppShellView 1512), and the typed words live only in the old row. AppShellView 182 and 1389 both add the editor by hand next to this same state, so the gap is known elsewhere. The list in docs/Chat.md does not name the editor either.
  - You would see: The rewritten message is gone without a word. The chat itself is still in Recents, with the old message.
  - Code: `EnigmaMessageList.swift:332`, `EnigmaMessageList.swift:266`, `SpotlightPanelController.swift:757`, `SpotlightPanelController.swift:160`, `SpotlightPanelController.swift:180`, `SpotlightPanelController.swift:711`, `AppShellView.swift:569`, `AppShellView.swift:1512`, `AppShellView.swift:182`, `AppShellView.swift:1389`
- **A draft is typed, and the tour starts from the invite or from Replay**
  - How: 1. In an empty chat, type a message. 2. Press the invite's button to take the tour (963, then GuidedTour 144-147), or Settings, Replay, then Show me around (WelcomeSetupView 248, WelcomeSetup 57). Neither looks at the draft. 3. The first stop types its example, and the window copies it over the draft (GuidedTour 325, AppShellView 822). Sending the example and ending the tour clear the field (1353, 1413). setDraftAside is not called on this path, so there is no Restore draft. Attached files go when the example starts its own chat (GuidedTour 1109, ChatViewModel 358). The same tour from Help refuses while there is a draft (1389).
  - You would see: The typed message and any attached files are gone, with no Restore draft.
  - Code: `AppShellView.swift:963`, `GuidedTour.swift:147`, `ApplicationDelegate.swift:171`, `WelcomeSetupView.swift:248`, `WelcomeSetup.swift:57`, `GuidedTour.swift:325`, `AppShellView.swift:822`, `AppShellView.swift:1353`, `AppShellView.swift:1413`, `GuidedTour.swift:1109`, `ChatViewModel.swift:358`, `AppShellView.swift:1389`
- **The tour plays inside the person's own temporary chat and then discards it**
  - How: 1. Turn on ghost mode and have a conversation. 2. Settings, Replay (ApplicationDelegate 169 checks only model work and capture), then Show me around. 3. The example starts a temporary chat only if there is none (GuidedTour 1109), so it is added to the person's chat. 4. Ending the tour calls newChat (1412), which discards the temporary chat (ChatViewModel 2472). An update restart asks about this same chat (146) and Help refuses (1390).
  - You would see: The tour's example shows up in a private chat, and the whole chat is gone when the tour ends. It was never saved, so it can't be opened again.
  - Code: `ApplicationDelegate.swift:169`, `GuidedTour.swift:1109`, `AppShellView.swift:1412`, `ChatViewModel.swift:2472`, `SpotlightPanelController.swift:146`, `AppShellView.swift:1390`

**Checked and ruled out**

- A Help stop replaces a draft, an open editor or a temporary chat with messages: canShowStops counts all three, and is asked again once the sheet has closed (1402).

**Why this rating:** Typed words and a whole temporary chat can be lost without a question, while other places ask about the same things.

**Check:** Read SpotlightPanelController 144-182, AppShellView 182, 822, 1389, 1409-1420 and GuidedTour 1105-1114. The open editor is counted in two places by hand and not by the five-minute rule; the invite and Replay count nothing.

**Tests today:** EnigmaTests/ComposerSenderTests.swift: testACaptureDoesNotSendPastWhatOpenedMeanwhile - its tour case relies on the tour's question replacing the draft, and does not ask whether the draft comes back; EnigmaTests/AppShellStateTests.swift: testNothingToLeaveOrUnsentWorkKeepsTheChat - sets hasUnsentWork by hand, so it can't see that the editor is left out; EnigmaTests/EnigmaMainWindowTests.swift: testAStopFromHelpReturnsToTheOpenChatAndMode - Help only; no test starts the full tour or Replay with a draft or a temporary chat and checks what is left

**Suggestion:** One value that says what the open chat would lose, with the open editor in it, used by the five-minute rule, the restarts, Help, the invite and Replay. Before the full tour, set the draft aside as New chat does.

### X2-02 · A sheet on the chat window while something else wants the window

**Bug** · nobody; each opener keeps its own flag · distributed, flag-cluster

extends F3-01, F3-12 and F5-01. The model-choice sheet and the file review hang on the same window that turns into the small panel. The summon shortcut and Help wait for a sheet. The selection shortcut does not, and the shell closes only Help and What's New.

**Kept in**

- `isOnboardingPresented` (`LocalModelAdvisor.swift:14`): the model-choice sheet is open
- `review` (`FileModeCoordinator.swift:49`): the file review sheet is open
- `isHelpPresented` (`ShellPresentation.swift:21`): the Help sheet is open
- `isWhatsNewPresented` (`ShellPresentation.swift:23`): the What's New sheet is open
- `selectionNormalFrame` (`SpotlightPanelController.swift:196`): the window is the small panel

**States**

- window, no sheet: all four empty, selectionNormalFrame nil
- window with a sheet: one of the four set, selectionNormalFrame nil
- panel, no sheet: all four empty, selectionNormalFrame set
- panel with a sheet: isOnboardingPresented or review set, selectionNormalFrame set; never wanted

**Moves**

- window, no sheet → window with a sheet: Choose model (`AppShellView.swift:1150`)
- window, no sheet → window with a sheet: Review changes (`FileModeControls.swift:11`)
- window with a sheet → panel with a sheet: the selection shortcut in another app (`SpotlightPanelController.swift:468`)
- window with a sheet → panel, no sheet: the same, when the sheet is Help or What's New (`ShellPresentation.swift:39`)

**Wrong states that can happen**

- **The small panel opens with the model-choice sheet or the file review still attached**
  - How: 1. Open the model-choice sheet (AppShellView 1150 or 1181, then LocalModelAdvisor 187). 2. Go to another app, select text and press the selection shortcut. 3. summonSelectionContext checks only a capture and a running summon (418), and presentSelectionContext only the welcome or tour size (454). 4. The window shrinks to the panel's frame (468) and the open chat is replaced by a selection chat (549-553). beginSelectionComposer closes only Help and What's New (39-40). openForSummon does look for a sheet (397). The file review does the same over a saved chat.
  - You would see: A large sheet hangs on a thin panel. The question about the selected text can't be typed until the sheet is closed.
  - Code: `AppShellView.swift:1150`, `LocalModelAdvisor.swift:187`, `AppShellView.swift:744`, `SpotlightPanelController.swift:418`, `SpotlightPanelController.swift:454`, `SpotlightPanelController.swift:468`, `AppShellView.swift:553`, `ShellPresentation.swift:39`, `SpotlightPanelController.swift:397`, `FileModeControls.swift:11`

**Not settled by reading**

- Quit from the menu bar does nothing because a sheet is open in a hidden window. macOS can refuse to quit an app with a sheet open, and hiding the window does not close the sheet. No code in the app sets this either way. To settle, in a signed build: open the model-choice sheet, hide Enigma with the summon shortcut, then choose Quit in the menu bar. The same check settles the open questions in F5-01 and F5-02. Effect if so: Quit would seem broken, with nothing on screen to say why.
- Escape does nothing in the model-choice sheet or the file review. extends F4-07. Help, What's New and Report a bug each handle Escape themselves (KeyboardShortcutsHelpView 57, WhatsNew 161, BugReportView 103). These two have no Escape handler and no cancel button (LocalModelViews 323, FileCards 204). Whether SwiftUI closes a sheet on Escape by itself on macOS is not settled by the code. To settle: open each and press Escape. Effect if so: Escape would work in some sheets and not in others.

**Checked and ruled out**

- The new-question panel opens with a sheet attached: openForSummon shows the window instead when a sheet is attached.
- A Help stop starts while its sheet is still attached: showRequestedStop waits for every sheet to go first.

**Why this rating:** Reachable with ordinary steps, but rare, and closing the sheet puts it right.

**Check:** 418 checks a capture and a running summon only; openForSummon at 397 checks attachedSheet. Closing the sheet puts it right.

**Tests today:** EnigmaTests/SelectionContextTests.swift: testSelectionShortcutKeepsAChatInUseUnlessItCapturedSomething - every capture and chat state, but no attached sheet

**Suggestion:** Let the selection shortcut close or respect an attached sheet in one place, the panel controller, as openForSummon already does.

### X2-03 · Which field gets the keys when Enigma comes back

**Bug** · ShellPresentation.isComposerFocused, set from many places · distributed, view-state

extends F3-23 and F4-08. Coming back always gives the keys to the message field. When a reply ends, the same question has another answer: leave them in the field the person is using.

**Kept in**

- `isComposerFocused` (`ShellPresentation.swift:24`): the window's wish that the message field has the keys
- `isEditorFocused` (`EnigmaMessageList.swift:268`): the message editor has the keys
- `isElsewhere` (`SlashCommandComposer.swift:607`): another field in the chat window has the keys

**States**

- typing in the message field: isComposerFocused true
- typing in a message editor: isComposerFocused false, isEditorFocused true
- nobody: isComposerFocused false and no field has the keys

**Moves**

- typing in the message field → typing in a message editor: the pencil (`EnigmaMessageList.swift:386`)
- typing in a message editor → typing in the message field: the window is shown again (`AppShellView.swift:587`)
- typing in the message field → nobody: Settings or Report a bug from a button in the window (`ShellPresentation.swift:100`)

**Wrong states that can happen**

- **A message editor is open, but the next words go into the draft**
  - How: 1. Press the pencil and type. 2. Hide Enigma and summon it again within five minutes. 3. show() posts panelPresented (717), which sets isComposerFocused true with no check (587), and the message field takes the keys (SlashCommandComposer 550-553). requestBusyChanged guards against exactly this and says why: the next keys would go into the draft, and Return would send it (106-110).
  - You would see: The editor stays open, but what is typed next lands in the message field, and Return sends it as a new message.
  - Code: `EnigmaMessageList.swift:386`, `SpotlightPanelController.swift:717`, `AppShellView.swift:587`, `SlashCommandComposer.swift:553`, `ShellPresentation.swift:110`

**Not settled by reading**

- After Settings or Report a bug closes, nothing in the chat window has the keys. The buttons in the window set the wish to false first (1741, 1747, 1058). No code sets it back when that window closes; panelPresented is not posted, because the chat window never left. Command-comma and the menu bar leave the wish alone. To settle: open Settings from the sidebar, close it, and type without clicking. Effect if so: The person would have to click the message field, but only after opening Settings one of the two ways.

**Why this rating:** changed from fragile when checked.

**Check:** Raised from fragile: 587 sets the wish with no check, and Return then sends the words as a new message, which ShellPresentation 106-110 names as the thing to avoid.

**Tests today:** EnigmaTests/AppShellStateTests.swift: testAReplyEndingLeavesFocusInAnotherField - the rule for a reply, on the struct only; EnigmaTests/AppShellStateTests.swift: testOpeningSettingsReleasesComposerFocus - the wish goes; nothing checks that it returns; EnigmaTests/EnigmaMainWindowTests.swift: testEditorTakesFocusWhenThePanelIsPresented - with no editor open

**Suggestion:** Have panelPresented ask ComposerFocus.isElsewhere, as the end of a reply does.

### X2-04 · Ghost mode across a tour stop

**Bug** · AppShellView.beforeStop · distributed, optional-as-state

extends F3-28. A Help stop remembers the chat and the mode to go back to. An empty temporary chat is allowed through, but is remembered as no chat, so ghost mode is not brought back.

**Kept in**

- `beforeStop` (`AppShellView.swift:50`): the chat and mode to return to; nil chat means either a new chat or a ghost chat
- `temporarySessionID` (`ChatViewModel.swift:164`): the open temporary chat
- `stop` (`GuidedTour.swift:37`): the tour stop on screen

**States**

- empty ghost chat: temporarySessionID set, no messages
- stop from Help, came from a ghost chat: stop set, beforeStop.session nil
- ordinary new chat: temporarySessionID nil, no chat selected

**Moves**

- empty ghost chat → stop from Help, came from a ghost chat: Show in Help (`AppShellView.swift:1403`)
- stop from Help, came from a ghost chat → ordinary new chat: the stop ends (`AppShellView.swift:1412`)

**Wrong states that can happen**

- **The person turned on ghost mode, and the chat they return to is saved**
  - How: 1. Press the ghost button (1054). 2. Open Help and press Show on any stop. canShowStops allows an empty temporary chat (1390), and beforeStop keeps nil for it (1403). 3. End the stop. finishGuidedTour opens a new chat (1412), which discards the temporary one (ChatViewModel 2472), and puts back only the mode (1416-1417). 4. The next question makes an ordinary, saved chat (2566-2575). beginQuestion, in the same file, does keep an empty ghost chat (1038-1042). Taking the tour from the invite in an empty ghost chat ends the same way.
  - You would see: The next question is saved in Recents, though the person had asked for a chat that is not. The ghost button's highlight and the 'temporary, not saved' tag do go, so a careful person can see it. The docs say leaving a stop returns to the chat and mode you were in.
  - Code: `AppShellView.swift:1054`, `AppShellView.swift:1390`, `AppShellView.swift:1403`, `AppShellView.swift:1412`, `AppShellView.swift:1416`, `ChatViewModel.swift:2472`, `ChatViewModel.swift:2571`, `AppShellView.swift:1042`

**Checked and ruled out**

- A saved chat is not returned to: Its id is kept and selected again.

**Why this rating:** Small, but it is a privacy choice that is undone without a word.

**Check:** 1390 lets an empty ghost chat through and 1403 stores nil for it, so 1412-1417 come back to an ordinary chat.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testAStopFromHelpReturnsToTheOpenChatAndMode - a saved chat only

**Suggestion:** Remember 'ghost chat' as its own case in beforeStop and start a new ghost chat at the end, or refuse the stop as for one with messages.

### X2-05 · Is a card asking something?

**Bug** · AppShellView, with one list in ChatViewModel · derived-ladder, distributed

Seven places work this out: what is drawn, what is spoken, the character, Send, the panel's details, the menu bar's dot, and the shortcuts. They agree on every card that a request waits for. They differ on the link card.

**Kept in**

- `openAsk` (`AppShellView.swift:358`): the card that is spoken and animated
- `isCharacterAsking` (`AppShellView.swift:380`): the character stands on a card
- `asksBeforeSending` (`AppShellView.swift:386`): a card asks about the draft
- `pending` (`ReplyLinks.swift:15`): the link card
- `waitingMoments` (`ChatViewModel.swift:496`): what lights the menu bar's dot

**States**

- no card: openAsk nil
- a request waits: one of the five request cards; the chat is busy
- a question about the draft: asksBeforeSending true
- a link card: replyLinks.pending set; the chat may be idle

**Moves**

- no card → a link card: a link pressed in a chat with text from Messages (`ReplyLinks.swift:26`)
- a link card → no card: an answer (`ReplyLinks.swift:35`)
- a link card → no card: another chat opens (`ChatViewModel.swift:67`)

**Wrong states that can happen**

- **Command-R writes the last reply again while a link card is asking**
  - How: 1. In a chat with text from Messages, press a link in a reply; the card opens (197). 2. Press Command-R. The guard asks only about the draft's questions (1593), though its comment says the key does nothing over a card's question (1590-1591). The chat is idle, so the reply is asked for again. Command-Return uses openAsk and does stop (1545).
  - You would see: The reply behind the question is replaced by accident. Nothing is opened or sent to the link.
  - Code: `AppShellView.swift:197`, `AppShellView.swift:1590`, `AppShellView.swift:1593`, `AppShellView.swift:1545`

**Checked and ruled out**

- A request card waits and Command-R starts another request: The chat is busy while a request card waits, and resend needs canRegenerate.
- A card is drawn that is never spoken, or the other way round: Every card in 197-261 has its line in openAsk. A request card that arrives behind a link card is spoken once the link is answered.

**Why this rating:** changed from tidy when checked.

**Check:** Raised from tidy: 1593 asks only about the draft's questions, against its own comment at 1589-1591. 1545 checks openAsk.

**Tests today:** EnigmaTests/ReplyLinksTests.swift: testALinkNeverAnswersTheCardAToolWaitsOn - a link card in front of a waiting tool card; EnigmaTests/EnigmaConversationTests.swift: Command-R while a reply is written and after a failure; none with a link card

**Suggestion:** Guard Command-R with openAsk == nil, as Command-Return does.

### X3-01 · A daily-limit switch that lands after the person picked another free model

**Bug** · FreeModelPool and CloudSettingsModel · distributed, persisted, timing

Extends F6-13. When a free model is out for the day, the pool tries the next one and, once that answers, saves it as the choice. The save goes through a notification that carries only the new model, not the one it replaces. So it can land on top of a choice made while the pool was waiting.

**Kept in**

- `onSwitch` (`FreeModelPool.swift:18`): says "the choice is now this model", with no word about what it was
- `left` (`FreeModelPool.swift:75`): the model the request started from and why it was left; never sent with the switch
- `freeSwitchObserver` (`CloudSettingsModel.swift:72`): receives the switch and saves it
- `preferredModelID` (`CloudSettingsModel.swift:52`): the saved choice, written by the person and by the pool

**States**

- The choice is the model the request started on: preferredModelID == request.route.modelID
- Out for the day, the next model not heard yet: left.reason == .dailyLimit, started == false
- The person picked another free model meanwhile: preferredModelID is a third model; the pool does not know
- Switched: preferredModelID == the model that answered

**Moves**

- The choice is the model the request started on → Out for the day, the next model not heard yet: the model is known to be out, or says so (`FreeModelPool.swift:81`)
- Out for the day, the next model not heard yet → Switched: the first text or tool call of the next model (`FreeModelPool.swift:98`)
- Out for the day, the next model not heard yet → The person picked another free model meanwhile: a pick in the model menu (`CloudSettingsModel.swift:237`)
- The person picked another free model meanwhile → Switched: the first text or tool call of the next model (`CloudSettingsModel.swift:209`)

**Wrong states that can happen**

- **The pool's switch replaces a newer pick**
  - How: Steps: 1) Cloud mode, Free models, model A chosen; A is out for the day. Send. left becomes (A, dailyLimit) (81 or 107) and the pool asks model B. 2) B may say nothing for up to 12 seconds, or 90 with /think (21, 23), because only text or a tool call counts as a first event (96, CloudToolCalling 82 and 95). 3) In that time open the model menu and pick free model C. The menu works during a reply (EnigmaMainWindowLogic 318-319) and C is enabled, since only models that are out are disabled (401). chooseModel saves C (CloudSettingsModel 237-246, 232). 4) B answers. The pool posts B (98, 41) and the observer saves B (209). I looked for a guard: it checks only that the provider is still Free models (208).
  - You would see: The model the person just picked is dropped and the menu goes back to B. The line above the reply says "Switched to B: A reached its free daily limit", which does not mention the lost pick. Every later message uses B until they pick again.
  - Code: `FreeModelPool.swift:81`, `FreeModelPool.swift:21`, `FreeModelPool.swift:23`, `FreeModelPool.swift:96`, `EnigmaMainWindowLogic.swift:319`, `EnigmaMainWindowLogic.swift:401`, `AppShellView.swift:1180`, `CloudSettingsModel.swift:237`, `CloudSettingsModel.swift:232`, `FreeModelPool.swift:98`, `FreeModelPool.swift:41`, `CloudSettingsModel.swift:208`, `CloudSettingsModel.swift:209`

**Checked and ruled out**

- The switch is saved under another provider: The observer stops when the provider is no longer Free models.
- An Auto request changes the choice: The pool does not post for an Auto request.

**Why this rating:** Traced end to end, but small: it needs a daily limit and a pick made within seconds, and one more pick puts it right. It matters because the app undoes a choice the person made on purpose.

**Check:** CloudSettingsModel 208-209 checks the provider only; the menu is enabled during a reply.

**Tests today:** EnigmaTests/FreeModelsTests.swift: testSettingsFollowAPoolSwitch - the switch is saved; no test picks a model in between

**Suggestion:** Send both models with the notice, `struct FreeSwitch { let from, to: String }`, and save `to` only while `from` is still the chosen model.

### X3-02 · Replacing the copy of Enigma that is running

**Bug** · MoveToApplicationsPrompt and ApplicationMover · call-order, distributed, timing

Extends F5-02 and F5-03. When a downloaded copy replaces the one in Applications, it first quits that copy if it is running. The other ways to restart ask when work would be lost. This one cannot see the other copy's work, and its question does not say that Enigma is open or will quit.

**Kept in**

- `replacingExisting` (`MoveToApplicationsPrompt.swift:63`): the person agreed to replace a file; says nothing about a running app
- `quitRunningCopy` (`ApplicationMover.swift:36`): quits the other copy, then ends it by force
- `deadline` (`ApplicationMover.swift:64`): five seconds between the two
- `confirmsRestart` (`AppUpdater.swift:86`): the question every update restart asks; the running copy has it, but it is not asked

**States**

- No copy running: no app of the same ID at the destination
- Running with nothing to lose: the other copy's UnfinishedWork.losses == nil
- Running with unfinished work: the other copy's UnfinishedWork.losses != nil; not visible from here
- Asked to quit: terminate() sent, deadline not reached
- Ended by force: forceTerminate() after the deadline

**Moves**

- Running with unfinished work → Asked to quit: Move to Applications, then Replace (`ApplicationMover.swift:62`)
- Running with nothing to lose → Asked to quit: the same (`ApplicationMover.swift:62`)
- Asked to quit → No copy running: it quits in time (`ApplicationMover.swift:65`)
- Asked to quit → Ended by force: five seconds pass (`ApplicationMover.swift:69`)

**Wrong states that can happen**

- **Unfinished work is lost without a question**
  - How: Steps: 1) Enigma in Applications is open with a temporary chat, an unsent message, a reply being written or a model download. 2) Open a newer copy from Downloads. The move offer runs before the check for a second copy (ApplicationDelegate 84, 85), so that check never sends the person back to the open one. 3) Choose Move to Applications, then Replace (MoveToApplicationsPrompt 50, 65). 4) install quits the running copy (ApplicationMover 123, 62). I looked for a guard: the running copy asks nothing on a quit (there is no applicationShouldTerminate, and confirmsRestart is asked only before a restart that Enigma does itself), and the Replace text only says the old copy goes to the Trash (InstallLocation 122). docs/Updates.md says restarting asks when something would be lost, and lists the same four things.
  - You would see: The temporary chat, the unsent message or the download is gone, with no warning that the open Enigma would close. Saved chats are written first, since it is a normal quit.
  - Code: `ApplicationDelegate.swift:84`, `ApplicationDelegate.swift:85`, `MoveToApplicationsPrompt.swift:50`, `MoveToApplicationsPrompt.swift:65`, `ApplicationMover.swift:123`, `ApplicationMover.swift:62`, `InstallLocation.swift:122`, `AppUpdater.swift:39`, `ApplicationDelegate.swift:122`

**Not settled by reading**

- The running copy is ended by force before it saves. If an alert or a sheet is open in the running copy, macOS may refuse the quit. After five seconds it is ended by force (69), and the save at quit (ApplicationDelegate 156) never runs. Settle it with a signed build: open a sheet in the installed copy, replace it, and look for "Enigma quit" in the log. Effect if so: The last words of a reply, and any chat change not yet written, would be lost.

**Checked and ruled out**

- Two copies write the chat file: The new copy only opens chats after the prompt and the second-copy check, and it quits before that when it moves. The helper opens the installed copy after this one has gone.

**Why this rating:** The same loss as F5-02 by a fifth path. Installing an update by hand while Enigma is open is an ordinary thing to do. The loss is only of things a plain Quit would lose too.

**Check:** ApplicationMover 62 quits the running copy; no text says it is open. Small; an ordinary quit asks nothing either.

**Tests today:** EnigmaTests/ApplicationMoverTests.swift: testInstallReplacesExistingCopyAfterQuittingAndTrashing - only that it quits, then trashes

**Suggestion:** Before Replace, look for a running copy at the destination. If there is one, say "Enigma is open and will quit. A temporary chat or an unsent message will be lost." That needs no message between the two copies.

### X3-07 · "Now using the newest version", said once and then forgotten

**Bug** · CloudPreferencesStore, ChatViewModel and ReplyFailure · persisted, leaky-enum, call-order

Extends F8-12 and F1-17. After a daily refresh moves the choice to a newer model, the first reply on it says so. The saved mark "said" is set when the request begins, not when a reply shows it. While the request runs, the same line also counts as proof that another model may have had the words.

**Kept in**

- `isAnnounced` (`CloudPreferencesStore.swift:10`): saved: the line was handed to a request
- `isConfirmed` (`CloudPreferencesStore.swift:11`): saved: the newer model has answered
- `activity` (`ChatViewModel.swift:87`): holds the line until a reply exists; dropped when the request fails
- `mayHaveSentElsewhere` (`ReplyFailure.swift:44`): true for any line at all, whatever it says

**States**

- Moved, not said: isAnnounced == false
- Handed to a request: isAnnounced == true, the line only in activity
- Shown: the line is on a reply
- Lost: isAnnounced == true, no reply has the line

**Moves**

- Moved, not said → Handed to a request: a request on the newer model begins (`ChatViewModel.swift:2928`)
- Handed to a request → Shown: the reply is added to the chat (`ChatViewModel.swift:2582`)
- Handed to a request → Lost: the request fails before a reply (`ChatViewModel.swift:3177`)
- Handed to a request → Lost: Stop before the first word (`ChatViewModel.swift:2452`)

**Wrong states that can happen**

- **Moved to a newer model, and no reply ever says so**
  - How: Steps: 1) The daily refresh moves the choice and saves the move (CloudPreferencesStore 116). 2) Send. beginGeneration takes the line and saves isAnnounced = true (ChatViewModel 2928, CloudPreferencesStore 135-136). 3) The request fails before any text (offline, a limit), or Stop is pressed. No reply was added, so the line lived only in activity, which is cleared (3177, 2452). 4) Try again. takeMoveNotice returns nil (134) and the newer model answers without a word. I looked for a place that puts the line back: only a refusal of the model does anything, and it goes back to the old model.
  - You would see: The person is never told that their model changed. docs/Cloud-Model-Selection.md says the first reply on it says so, and that this line is how you find out that a newer version may cost more.
  - Code: `CloudPreferencesStore.swift:116`, `ChatViewModel.swift:2928`, `CloudPreferencesStore.swift:135`, `CloudPreferencesStore.swift:136`, `ChatViewModel.swift:3177`, `ChatViewModel.swift:2452`, `CloudPreferencesStore.swift:134`
- **Offline, but the card says the connection was lost**
  - How: Steps: 1) and 2) as above, with an API key provider and no internet. 3) The request fails with .offline; the line is in activity, so mayHaveSentElsewhere is true (ReplyFailure 52, passed in at ChatViewModel 3071). 4) nothingSent is nil (90), so the .offline words are skipped (174) and the next case is used (180). The rule is meant for a line that says another model was tried (43, and the test's own example). The lines "stays on this Mac" and "free models are out" count too.
  - You would see: The card says "The connection to OpenAI was lost. No reply arrived." instead of "Couldn't reach OpenAI. Your message didn't leave this Mac." The person is left to wonder whether it was sent. Later failures of unsent messages stay vague too until a relaunch, since that is remembered (3108).
  - Code: `ChatViewModel.swift:2929`, `ChatViewModel.swift:3071`, `ReplyFailure.swift:52`, `ReplyFailure.swift:90`, `ReplyFailure.swift:174`, `ReplyFailure.swift:180`, `ChatViewModel.swift:3108`

**Checked and ruled out**

- The line is said twice: It is saved as said before it is shown.

**Why this rating:** Both are ordinary: a failed or stopped first message on the day a model moves. The person misses a notice, or is given the wrong reason for a failure. Neither falsely says that nothing was sent.

**Check:** takeMoveNotice saves isAnnounced at 2928 before any reply exists; ReplyFailure 52 counts any notice as may have been sent.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testAMoveIsSaidOnce - the store only; EnigmaTests/NativeToolRequestTests.swift: testAReplySaysTheModelMovedAndGoesBackWhenItsRefused - a first request that works; EnigmaTests/ReplyFailureTests.swift: testOfflineSaysTheMessageStayedOnlyWhenNothingWasSentBefore - only a line about a busy model

**Suggestion:** Mark the move as said when the reply with the line is added (ChatViewModel 2582). Give the line a kind, `enum ReplyNotice { case answeredElsewhere(String), about(String) }`, and let only the first count as "may have been sent".

### X3-04 · A question waiting inside a Claude Code tool call, with a time limit on one side only

**Fragile** · ClaudeCodeToolClient loop, MessagesCoordinator and ToolPermissionCoordinator · timing, continuation, distributed

New across F2, F7 and F8. With Claude Code, a tool that asks the person something keeps the Claude program waiting. Claude is told to wait 15 minutes for a tool. Enigma's card waits for ever, and Enigma reads nothing from Claude meanwhile.

**Kept in**

- `MCP_TOOL_TIMEOUT` (`ClaudeCodeSubscriptionClient.swift:170`): Claude's limit for one tool call, 900000 ms
- `continuation` (`MessagesCoordinator.swift:22`): the send card's wait, with no limit
- `continuation` (`ToolPermissionCoordinator.swift:122`): the permission card's wait, with no limit

**States**

- Both wait: card open, less than 15 minutes
- Only Enigma waits: card open, Claude has given the call up
- Answered: the continuation is resumed

**Moves**

- Both wait → Answered: the person answers (`MessagesCoordinator.swift:59`)
- Both wait → Only Enigma waits: 15 minutes pass (`ClaudeCodeSubscriptionClient.swift:170`)
- Only Enigma waits → Answered: the person answers late (`MessagesCoordinator.swift:59`)

**Not settled by reading**

- Send works on a card Claude has given up on. The loop waits for the tool before it reads another line (CloudToolCalling 903), so it cannot notice that Claude stopped waiting, and nothing in the code handles a cancelled call. The card stays open and Send still sends (MessagesTools 509, 525). What Claude does after its limit is not in this code. Settle it by running the real program with a limit of a few seconds and a tool that answers later, and reading what it writes. Effect if so: The message would be sent and the receipt would say so, while Claude's text under it might say it failed or timed out.

**Checked and ruled out**

- Claude tries again and the same text goes twice: The request's ledger refuses a text it has already sent to the same people.
- Stop leaves the card open: Stop closes the card, and the wait is also ended when the task is cancelled.

**Why this rating:** A card can easily wait 15 minutes, since Enigma hides and shows only a dot. The two sides agree only by one number in an environment variable, and no test checks it for a tool turn.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testPlainChatLaunchArgumentsAndStandardInputAreExact - only that a plain chat does not set the limit

**Suggestion:** Give the cards the same limit, a little shorter than Claude's: `withTimeout(.minutes(14))` around the wait, ending as "not answered", so Enigma always answers first. Test that a tool turn sets the limit.

### X1-06 · Work on files counted as a reply

**Tidy** · ChatViewModel.isWritingReply, FileModeCoordinator.isWorking · derived-ladder

Settles a lead in seams.md. isWritingReply is true for any file work, so an Undo, or deleting saved copies, counts as a reply. The composer's Stop button asks a different question (activeRequest).

**Kept in**

- `isWritingReply` (`ChatViewModel.swift:472`): a request that isn't /compact, or any file work
- `isWorking` (`FileModeCoordinator.swift:39`): true for a file task, an Undo and a delete of saved copies
- `activeRequest` (`ChatViewModel.swift:92`): what the Stop button goes by

**States**

- A reply runs: activeRequest set
- Only file work runs: activeRequest nil, files.isWorking true

**Moves**

- Idle → Only file work runs: Undo (`FileModeCoordinator.swift:239`)
- Idle → Only file work runs: delete saved copies (`FileModeCoordinator.swift:260`)

**Wrong states that can happen**

- **the app says a reply is running when there is none**
  - How: Undo sets isWorking (239), so isWritingReply is true (472). The sidebar's tooltip then says "Stop the reply to switch chats" (2532), and the question before an update restart says "The reply being written will stop." (SpotlightPanelController 145, AppUpdater 41). The composer shows no Stop button, because activeRequest is nil (AppShellView 1084).
  - You would see: Wrong words for as long as the Undo takes, usually well under a second.
  - Code: `FileModeCoordinator.swift:239`, `ChatViewModel.swift:472`, `ChatViewModel.swift:2532`, `SpotlightPanelController.swift:145`, `AppUpdater.swift:41`, `AppShellView.swift:1084`

**Why this rating:** The wait itself is right; only the words are wrong, and only for a moment.

**Tests today:** none found.

**Suggestion:** Use `activeRequest != nil && !isCompactRequest` for the words, and let file work fall to the next line, "You can switch chats once Enigma is done".

### X3-03 · One ChatGPT sign-in, held by two Codex programs

**Tidy** · CodexSubscriptionClient, CodexAppServer and CloudSettingsModel · distributed, call-order

New across F6 and F8. Plain requests use one Codex program and turns with tools or files use a second one. Signing in or out is done in the first. The second is then cut off, so that it cannot keep the old account.

**Kept in**

- `authenticationChanged` (`CodexSubscriptionClient.swift:37`): cuts off the second program after a sign-in or sign-out
- `fileCodex` (`ChatViewModel.swift:527`): the second program; tool turns run on it
- `signInEndedObserver` (`CloudSettingsModel.swift:75`): either program can report that the sign-in ended

**States**

- Both signed in: both programs run on the same saved sign-in
- Signed out in the first, a reply still running in the second: account/logout answered, disconnect() not yet run
- Second cut off: CodexAppServer.fileMode has no process; the next turn starts one
- Sign-in refused: .chatGPTSignInEnded posted by either

**Moves**

- Both signed in → Signed out in the first, a reply still running in the second: Sign out (`CodexSubscriptionClient.swift:99`)
- Signed out in the first, a reply still running in the second → Second cut off: the same call goes on (`CodexSubscriptionClient.swift:100`)
- Both signed in → Second cut off: a new sign-in (`CodexSubscriptionClient.swift:91`)
- Both signed in → Sign-in refused: ChatGPT refuses a request (`CodexSubscriptionClient.swift:31`)

**Wrong states that can happen**

- **Sign out during a ChatGPT reply shows a lost connection**
  - How: Steps: 1) Send a message to ChatGPT that has tools; it runs on the second program (ChatViewModel 1135). 2) While it writes, open the ChatGPT line and press Sign out. The button is never off (CloudConnectionControls 131), and signOutOfChatGPT only checks for a sign-in under way (CloudSettingsModel 690). 3) signOut logs out, then disconnects the second program (CodexSubscriptionClient 99-100, 15), which ends every open reply with .disconnected (CodexAppServer 344, 553). 4) The card is made from that error (ReplyFailure 114-116).
  - You would see: The reply stops and the card says "The connection to ChatGPT was lost. If this keeps happening, update Codex.", with Try again. The real reason is that the person signed out, and Codex needs no update.
  - Code: `ChatViewModel.swift:1135`, `CloudConnectionControls.swift:131`, `CloudSettingsModel.swift:690`, `CodexSubscriptionClient.swift:99`, `CodexSubscriptionClient.swift:100`, `CodexSubscriptionClient.swift:15`, `CodexAppServer.swift:344`, `CodexAppServer.swift:553`, `ReplyFailure.swift:258`

**Not settled by reading**

- One program renews the sign-in and the other is then refused. Both programs run for hours and hold the same sign-in. If one renews it and the old one stops working, the other could be refused, and Enigma would then show the person as signed out (CloudSettingsModel 218-222, 433). This depends on how Codex shares a renewed sign-in between two programs, which is not in this code. Settle it by reading Codex's source, or by keeping both programs open past a renewal and using each. Effect if so: ChatGPT would ask for a new sign-in for no reason.

**Checked and ruled out**

- The second program keeps using the old account: Both signIn and signOut cut it off, and the next turn starts it again and checks the account first.

**Why this rating:** The part that matters, no use of the old account, is right and has a test. What is wrong is the reason on one card.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testSignInAndSignOutInvalidateTheSeparateFileModeConnection - the second program is told both times

**Suggestion:** Stop a running ChatGPT reply before signing out, or give disconnect() its own reason, `.signedOut`, so the card can say "You signed out of ChatGPT."

### X3-05 · "This provider can't search", kept after the account changes

**Tidy** · ProviderSearchAccess and CloudSettingsModel · flag-cluster, distributed

Extends F6-20. If ChatGPT or Claude Code says web search is not allowed, Enigma remembers it for that model until it quits, and uses its own search. The reason is often the account (a plan or a workspace rule), but the memory is not tied to the account.

**Kept in**

- `nativeWebSearchAvailability` (`ProviderSearchAccess.swift:10`): provider and model pairs that could not search
- `chatGPTAccount` (`CloudSettingsModel.swift:98`): the account the answer was about; never compared

**States**

- May search: the pair is not in the set
- Unavailable for this run: the pair is in the set

**Moves**

- May search → Unavailable for this run: the provider refuses web search (`ChatViewModel.swift:1439`)
- Unavailable for this run → May search: only a relaunch, which starts an empty set (`ProviderSearchAccess.swift:10`)

**Wrong states that can happen**

- **Marked unavailable for an account that may search**
  - How: Steps: 1) Signed in to ChatGPT with a work account whose rules allow no web search. Ask something that searches: the request ends with webSearchUnavailable (CodexSubscriptionClient 237) and the pair is marked (ChatViewModel 1439). 2) Sign out and sign in with a personal account. Neither step tells ProviderSearchAccess (CloudSettingsModel 672-678, 692-697). 3) Ask again with the same model: isAllowed is false (ProviderSearchAccess 69).
  - You would see: Searches keep running from this Mac on Enigma's search sites instead of on ChatGPT, until Enigma is quit. docs/Web-Search.md 365-366 says it is remembered until Enigma quits, but not that this covers a new account. A changed API key is not affected, since only ChatGPT and Claude Code use their own search.
  - Code: `CodexSubscriptionClient.swift:237`, `ChatViewModel.swift:1439`, `CloudSettingsModel.swift:677`, `CloudSettingsModel.swift:693`, `ProviderSearchAccess.swift:69`

**Why this rating:** Answers still come and still have sources. It affects only people who change accounts in one run.

**Tests today:** EnigmaTests/ProviderSearchAccessTests.swift: testAModelMarkedUnavailableMayNotSearch - marking, not clearing

**Suggestion:** Clear a provider's pairs when its account changes, in the same place that clears its model list.

### X3-06 · A sign-in that finishes later chooses the provider

**Tidy** · CloudSettingsModel · task-handle, persisted, timing

Extends F6-02 and F6-04. ChatGPT and Claude Code sign-ins finish in a browser or in Terminal, minutes later. Each ends by making its provider the one in use. Neither looks at what the person chose since.

**Kept in**

- `loginTask` (`CloudSettingsModel.swift:126`): the ChatGPT sign-in under way
- `claudeCodeSignInTask` (`CloudSettingsModel.swift:127`): the Claude Code sign-in under way
- `preferredProvider` (`CloudSettingsModel.swift:34`): the provider in use, saved at once

**States**

- No sign-in: both tasks nil
- Waiting for one: one task set
- Waiting for both: both set; nothing stops it
- Signed in and chosen: preferredProvider is the one that finished last

**Moves**

- No sign-in → Waiting for one: Sign in to Claude (`CloudSettingsModel.swift:558`)
- No sign-in → Waiting for one: Sign in to ChatGPT (`CloudSettingsModel.swift:649`)
- Waiting for one → Signed in and chosen: Claude Code reports a login (`CloudSettingsModel.swift:573`)
- Waiting for one → Signed in and chosen: ChatGPT sign-in completes (`CloudSettingsModel.swift:677`)

**Wrong states that can happen**

- **A finished sign-in replaces a provider picked after it began**
  - How: Steps: 1) Press Install Claude Code or Sign in. Enigma asks every two seconds, for up to 15 minutes after Install. 2) Meanwhile pick a Gemini model in the menu and chat; chooseModel saves Gemini (237-246). 3) Finish the login in Terminal. The next check sets preferredProvider to Claude (573). ChatGPT does the same (677). With both under way, the last one to finish wins, since each checks only itself (543, 645).
  - You would see: The next message goes to Anthropic or OpenAI, not to the company picked last. The composer shows the new provider, and docs/Claude-Code-Setup.md 19-20 says a sign-in selects Claude. Most people who just signed in want that.
  - Code: `CloudSettingsModel.swift:543`, `CloudSettingsModel.swift:562`, `CloudSettingsModel.swift:237`, `CloudSettingsModel.swift:573`, `CloudSettingsModel.swift:645`, `CloudSettingsModel.swift:677`

**Why this rating:** The switch is documented and visible. Only the pick made in between is not thought of.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testSignInOpensTerminalScriptAndSelectsClaudeOnceStatusReportsLogin - the switch itself; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testInstallRunsTheOfficialInstallerThenWaitsForSignIn - the longer wait

**Suggestion:** Remember the provider in use when the sign-in began, and switch only if it is still the same.
