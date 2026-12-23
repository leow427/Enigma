# A. Chat controller and routing

Read in full: 8 of 8 files (5,508 lines). Not read: none. Callers and tests were read in part, as named below.

Summary: The code is careful, and most of its length is real behaviour: Stop, acceptance, consent, fallbacks and
restoring a failed turn. About 275 of its lines can go. Nearly half of that is routing in `AutoRouter` that only
tests reach. The rest is parameters every caller sets the same way, plus steps written out two to thirteen times.
The one large merge worth making is `submitCloud` with `submitCloudPreparing`. Splitting
`LocalChatViewModel` into many types would mostly move lines and add wiring, so I recommend one small split.
Tests grow by about 80 lines, because A-6 and A-8 need new ones first.

"VM" means `Enigma/LocalInference/LocalChatViewModel.swift`. Nothing was built or run. Line counts marked
"about" are my count of the lines removed less an estimate of what replaces them.

## Order

All but A-1 edit the VM, so build them one after another, each with its own test run:

1. A-1 (router; one line of the VM)
2. A-2, then A-3 (parameters and leftovers)
3. A-4 (routes)
4. A-5, then A-7 (small helpers)
5. A-6: the table test first, on its own; then the shared steps; then the cloud merge
6. A-8 (the one split)

Findings elsewhere that edit the same lines: E-11 (the native tools switch) is easiest right after A-4.
F-3, F-4 and F-8 change engine calls and `installModel`, so they shouldn't run beside any of these. Do B-4 and
B-11 (sending in the window) after A-4, because A-4 changes `messagesRoute`.

## A-1. Remove the routing that only tests reach
Kind: dead code
Lines: about -130 in the app, about -95 in tests
Where: `Enigma/Chat/AutoRouter.swift`:6, 18-19, 37-40, 49-70, 72-92, 95, 103, 114, 120, 128, 136-143, 151, 165-168,
193-223, 233-242, 266-270, 288-298, 303-314, 332, 347; `Enigma/Cloud/CloudSettingsModel.swift`:592-593; VM:2436, 2452;
`Enigma/App/SendPlanner.swift`:106
Now: `AutoRouter` can route Local and Cloud mode as well as Auto, and can compare what models are able to do
(coding, web search, two reasoning levels). The app uses neither. It only asks in Auto, and every cloud
configuration it builds has the same abilities.
Change:
- Remove `Request.selectedMode`, `decideModel`, `Reason.explicitMode` and `shouldRun`. `decide` becomes "no cloud:
  `localFallback`; otherwise `automaticDecision`", then the existing `usesNetwork` step. VM:2436 tests `cloud != nil`.
- Remove `ReasoningLevel`, `ModelCapabilities`, `localCapabilities`, `CloudConfiguration.capabilities`,
  `Capability.coding` and `.advancedReasoning` with their two messages. Coding and reasoning questions then go
  straight to `cloudDecision`, and a search question without search gives the `.webSearch` limitation.
- Read the local window straight from `request.localModel?.contextWindow ?? ModelContextPolicy.localContextWindow`.
- Use the `ModelContextPolicy.cloud` budget as it comes. Lines 266-270 rebuild it with
  `min(contextWindow, contextWindow)`.
- Remove `modelDisplayName` from `Decision` and `CloudConfiguration`, and the lookup at CloudSettingsModel:592.
- Keep `Decision.reason` (VM:2463 reads `.exceedsLocalContext`) and the other limitations.

Same behaviour because: searching the app for `AutoRouter.decide` and `shouldRun` finds SendPlanner:105 and
VM:2436-2437, both `.auto`. `CloudConfiguration(` is built once, at CloudSettingsModel:593, with no `capabilities`, so
`supportsCoding` is always true, `supportsWebSearch` always false and reasoning always `.advanced`. The local
abilities are read only when the cloud's are missing, so never. The cloud window depends on provider and
model, not on `promptTokens` (`ChatContext.swift`:85-110), so the `min` compares equal numbers. Nothing in the app reads
`modelDisplayName` on either type; the VM's other uses of that name belong to `ActiveRequest`.
Covered by: AutoRouterTests (the coding, reasoning, search, size, summary and offline cases stay),
SendPlannerTests, FileModeUITests' Auto cases, CloudModeTests.
Tests that go with the dead code: `testComplexityStillRequiresAnAvailableReasoningCapableModel`,
`testExplicitModesOverrideAutoRouting`, `testLocalModeNeverRunsAutomaticClassification`,
`testInstallsOnAnOlderRuntimeKeepCodingAndReasoningRouting`, and the Local-mode and web-capable halves of two
others. Rewrite, don't delete: `testContextBeyondTheLocalLimitRoutesToCloud` and
`testSizeIsCountedInTokensAgainstTheRoomTheLocalRouteHas` should use a model with that window, and
LocalVisionTests:113 and 1189 should check that the route follows the model's window instead of reading
`localCapabilities`.
Risk: low. The compiler finds every use, and the live branches don't change.
Touches: the four app files; AutoRouterTests, LocalVisionTests, CloudModelSelectionTests, ChatContextTests,
CloudModeTests, EnigmaMainWindowTests, SelectionContextTests.
E-6 edits line 274 of the router.
Confidence: proven

## A-2. Remove the second automatic-search decision
Kind: dead code
Lines: about -12 in the app, about 0 in tests
Where: VM:1981-1999, 2009, 2015, 2274, 2280-2281, 2424, 2435, 2473, 2477; `Enigma/App/AppShellView.swift`:1920, 1923,
1925, 1995, 2017
Now: `ComposerIntent.resolve` decides whether a question searches by itself. The VM can decide it again, but
every app call passes `allowsAutomaticSearch: false`. Only tests that leave the argument out run the second
decision, so they test a path no user can reach.
Change: Drop `allowsAutomaticSearch` from `submit`, `submitScreen`, `submitCloud`, `submitAuto` and `shouldSearch`.
`shouldSearch` becomes "asked for, or a typed `/maps`". Keep the `/maps` half: a resent question reaches the VM
without the composer. Tests can then use `automaticallySearch` in place of `WebSearchSettings.canSearchAutomatically`,
which only repeats it (section H's file, one line).
Same behaviour because: searching the app for `allowsAutomaticSearch` finds only the lines above. The five calls
in AppShellView and the VM's three own calls all pass `false`.
Covered by: ComposerIntentTests and SearchRoutingTests for the decision; WebSearchTests and ScreenPipelineTests
for the search itself.
Test work: in WebSearchTests (227, 262, 278, 663, 804, 835, 885, 907, 934, 1206, 1241) and ScreenPipelineTests
(11, 28, 43), get the answer from `ComposerIntent.resolve(...).search` and pass it as `searchEnabled:`. Don't
hard-code `false` in the privacy tests. `testAttachedFreshnessPhrasesCannotAuthorizeSearchAcrossRoutes` and
the OCR half of `testAutomaticScreenSearchRefinesOnlyAfterQuestionOptsIn` check that attached text and
screenshots can't start a search, and would check nothing if the answer were written in by hand. About 20
other calls just lose the argument.
Risk: low for the app, medium for the tests, for the reason above.
Touches: LocalChatViewModel.swift, AppShellView.swift, WebSearchTests, ScreenPipelineTests, NativeToolRequestTests,
RequestLifecycleTests. Overlaps B-11.
Confidence: proven

## A-3. Clear small leftovers
Kind: dead code, speed, comments
Lines: about -28 in the app, about +6 in tests
Where and change:
- VM:2855-2872, 2961, 2969, 2985: `search` only wraps `searchReportingProvider` to drop `usedBrave`, and the one
  direct caller (VM:1500) ignores it too. The footer uses `recordBraveSearch`. Keep one `search` that returns the
  results. About -13.
- VM:1501: `refinesQuery: false` is passed only together with `toolRecency`. Replace the parameter with
  `toolRecency == nil`. Included above.
- `Enigma/App/ComposerSubmission.swift`:39-54: `Context` and `plan(_ context:)` have no app caller. Tests call them at
  AppShellStateTests:236, 261, 265 and EnigmaMainWindowTests:3253. Build the same `ComposerIntent.Context`
  (`infersCommands: false`) in the test helper. -16.
- VM:1127-1128: no caller, app or test, passes `hasFiles` or `hasScreenshot` to `nativeToolPlan`. Drop both and the
  guard. -1. Leave the same fields in `NativeToolPlan.Inputs`, which acceptance tests check.
- VM:3492: drop `@Published` from the private `compactions`. The app never shows it; `isCompacting` is read only by
  tests, which poll it. Each background compaction now redraws the window twice for nothing. A kept summary still
  redraws it through `sessions`.
- VM:474: the comment about a model install belongs to `isManagingModels` (486), not `isWritingReply`. Move it.

Same behaviour because: searches for each name in the app returned only the uses listed.
Covered by: WebSearchTests (Brave and tool searches), ComposerSubmissionTests, ChatCompactionTests.
Risk: low. The `@Published` change can only remove redraws.
Touches: LocalChatViewModel.swift, ComposerSubmission.swift, AppShellStateTests, EnigmaMainWindowTests
Confidence: proven

## A-4. Make routes in one place (the answer to V2-22)
Kind: duplication, needless layer
Lines: about -25 in the app, about -10 in tests
Where: ComposerSubmission.swift:84-102; SendPlanner.swift:22-24, 48, 58-64, 74-79; AutoRouter.swift:323-350;
`Enigma/Chat/NativeTools.swift`:22-31; `Enigma/Cloud/FreeModels.swift`:36; VM:1033-1034, 1152, 1248-1249, 1916, 2284-2290,
2431-2433
Now: `SendPlanner` calls `ComposerSubmission.nativeRoute`, which builds the same local and cloud routes
`SendPlanner` already builds for `/compact`. `messagesRoute(prompt:)` takes a prompt that isn't used. Five places
build a local `Route` by hand, three of them only to ask whether the model supports native tools. The choice
of a provider that can call tools is written twice.
Change:
- Add `Route.local(_ modelID:)` and `Route.cloud(_ provider:, modelID:, isAuto: = false)`, and use them at the sites above.
- Add `localRoute` and `cloudRoute` to `SendPlanner`, and one `native(_ route:)` that returns the route if the
  switch is on and the model is capable. `chat` asks it unless the mode is Auto. `messagesRoute()` asks it with the
  cloud route in Cloud mode and the local route otherwise. Delete `ComposerSubmission.nativeRoute`.
- Add `toolProvider(for:) -> (any ToolCallingChatProvider)?` to the VM for lines 1033 and 1248. Each caller keeps
  its own error text.
- Ask the model directly (`catalogDescriptor?.supportsNativeTools`) at VM:1152, 1916 and 2431 and NativeTools:26.

Don't build V2-22's other part, making `makeMessagesToolbox` return `MessagesTools`. MessagesToolCallingTests
injects toolboxes that aren't `MessagesTools` in eleven places, and the native path refuses such a toolbox on
purpose, because it can't take the send gate. The review said existing tests cover that change; they would stop
compiling.
Leave `"llama.cpp"` at VM:929 and 1040. Files and Messages save it in each reply's origin, where the other local
paths save `"local"`. Nothing shows the difference (`ReplyMetaLine.place` checks the mode first), but it is
saved data and one word isn't worth a mixed history.
Same behaviour because: `nativeRoute` has one app caller, SendPlanner:62. Its cases map one to one onto the two
routes above, and `.chat` in Auto returns nil in both versions.
Covered by: SendPlannerTests. Move the cases of `testFlaggedRoutesGoToSubmitNative` and
`testSwitchOffKeepsTodaysRouting` (AppShellStateTests:669-700) onto the planner; the cases for files and captures
go, because those sends no longer have a route to ask for.
Risk: low
Touches: the files named, `Enigma/Chat/ChatDomain.swift`, AppShellView.swift:1944 and 1971, AppShellStateTests.
Overlaps A-1, B-4 and E-11.
Confidence: proven for the move, likely for the line count

## A-5. Change a message through one helper
Kind: duplication
Lines: about -15 in the app, 0 in tests
Where: VM:1603-1609, 1720-1726, 1734-1749, 1763-1773, 1779-1787, 1804-1811, 1815-1817, 1825-1831, 1867-1887,
2748-2756, 3014-3023, 3267-3271, 3839-3843
Now: thirteen places find a chat, then a message in it, then change it through
`sessions[sessionIndex].messages[messageIndex]`. Several write two or three times, and each write publishes `sessions`.
Change: Add `updateMessage(_ id: UUID, in sessionID: UUID? = nil, _ change: (inout ChatMessage) -> Void) -> UUID?`. It
copies the chat, changes the message, writes the chat back once, and returns the chat's ID, or nil if the
message is gone. This is what `showHeldText` (2751-2754) already does by hand. The caller keeps its own guards,
`persistSessions` and spoken announcements. Leave `showHeldText` as it is, since it also moves the chat's time.
Same behaviour because: the same fields get the same values in the same turn of the main actor. Three places
skip the write when nothing should change (1768, 1807, 1882). Those checks must stay before the call, or
they would publish and save for nothing.
Covered by: MapCardTests, WeatherCardTests, MessagesToolCallingTests (receipts), the save-card tests in
`EnigmaTests/Acceptance`, WebSearchTests (sources), SelectionContextTests (revisions).
Risk: low. The one trap is a guard on `activeRequest` lost in the move; receipts and save cards deliberately have none.
Touches: LocalChatViewModel.swift
Confidence: likely

## A-6. Share the send paths' common steps, and merge the two cloud functions (the answer to V1-23)
Kind: duplication
Lines: about -60 in the app, about +120 in tests
Where: VM:2269-2418 (cloud), 914-1001 (files), 1005-1122 (Messages), 1217-1482 (native), 2003-2246 (screen and local),
2552-2574 and 3312-3316 (ending)
Now: V1-23 still holds. `submitCloud` and `submitCloudPreparing` send the same request. They differ only in whether
something must finish first. The history is built three times (2302, 2309, 2356), and the loop that reads the
stream appears four times.

Steps that can be shared:

| Step | Where | How |
| --- | --- | --- |
| Read a cloud stream: activity to the reply, text to the message | 983-989, 1100-1107, 2329-2340, 2404-2411 | One function that takes the stream and an "add text" closure. Files and Messages add text through `appendFileText`, plain cloud through `append` after its ownership check. |
| End a turn that had Messages tools | 1108-1118, 1458-1468 | One function: decline an open card, report a missing permission, finish without a second notice. The two copies are the same. |
| Put search results on the reply | 2170-2173, 2387-2389 | One function. The screen path must still clear `replyPlaces` first, because it can search again. |
| Clear the finished request | 2565-2569, 3312-3316 | One `clearRequest()` that sets the same five properties. |
| Check that a send may start | 916, 1007, 1149, 1220, 1993, 2283, 2427 | Drop `!files.isWorking` where `!isBusy` is beside it, since `isBusy` already includes it. |

Differences that are real and must stay:
- **When the question joins the chat.** Files, Messages and plain cloud: at once. Cloud that searches or compacts:
  once the request is prepared. Native tools: at the first word or tool call on this Mac, or once prepared in the
  cloud. Screen and plain local: at the first word, except that imported text-only models accept once prepared.
  Until then a failure keeps the draft.
- **Order around acceptance.** The synchronous paths store `generationTask` before they call `onAccepted`, because
  the callback may press Stop or start another chat.
- **What is cleared at the start.** `submitAuto` sets `autoRouteDecision` and then calls `submit`, `submitCloud` or
  `submitNative`, so those must not clear it. Files and Messages do.
- **Files** closes the workspace before finishing, marks the chat as having used local files before the question is
  added, and accepts an edit without words as an answer.
- **Messages** marks the chat as holding message text and offers itself for the follow-up.
- **Native** has the provider-search card, one fallback, one restart, and a send ledger shared by its runs. Its
  stream loop marks when the reply started and caps the provider's sources, so it stays separate.
- **Screen** checks consent again before every upload and can fall back to this Mac when offline.
- **`compactNow`** has no question, no reply and its own notices.

Change, in three commits:
1. A table test over Files, Messages, native local, native cloud, plain cloud, preparing cloud, screen and plain local.
   For each: `onAccepted` runs exactly once; Stop before acceptance keeps the draft and adds nothing; Stop after
   it keeps the question; a failure ends as failed; a cancel nobody asked for ends as a failure too.
2. The shared steps in the table above.
3. One cloud function. Build the history once and prepare it synchronously, so its error still shows before any
   request starts. If it must search, or the chat has a summary or needs one, the task prepares and then accepts.
   Otherwise accept after the task is stored, as today. Both end in the same stream step. Keep `self` weak there, as
   the plain path does.

Not worth making: one `accept` helper for every path. It would save four short lines in each of three places,
and needs options for the screen path's picture and text. I also agree with V1-23 that one general pipeline would be worse.
Same behaviour because: the synchronous preparation, the condition at 2310-2311 and both acceptance points stay.
Covered by: none for all paths together: write the table test first. Today's tests for single paths:
RequestLifecycleTests:100, 135, 149, 214, 235, 716, 750, 785; ScreenPipelineTests:129, 274, 340, 579, 787, 806;
NativeToolRequestTests:1108, 1632, 1877, 1986, 2065, 2081, 2653; MessagesToolCallingTests:941, 959; WebSearchTests:1202, 1732.
Risk: medium. A mistake here loses a draft or shows a reply in the wrong chat.
Touches: LocalChatViewModel.swift, one new test class. Overlaps F-3 and F-4.
Confidence: likely. The merged function's length is an estimate.

## A-7. Write two more repeated steps once
Kind: duplication
Lines: about -18 in the app, 0 in tests
Where: VM:350-370, 2579-2598, 2616-2632; VM:2888-2900, 3155-3167
Now: `startTemporaryChat`, `newChat` and `openChat` each reset the same per-chat state by hand: the queue, the two
route decisions, the Messages follow-up and issue, the saved failure, and a failed state. Whoever adds a
new per-chat property has to find all three. Separately, refining a search query and repairing a `/edit` reply
each contain the same code to ask the current route's model one question.
Change:
- `forgetChatState()` for the shared resets. `openChat` still runs it only when the chat changes. Everything else
  stays where it is, including the order after `stopStreaming()`.
- `answerOnce(_ messages:, on route:)`, which returns the stream. The repair also checks that the installed model is
  still the one that answered (3157). Keep that check as a parameter.

Same behaviour because: each property is set to the same value in the same synchronous call. None of the resets
reads another.
Covered by: ChatPersistenceTests, RequestLifecycleTests and EnigmaMainWindowTests for changing chats;
SelectionContextTests for the repair; WebSearchTests for refining.
Risk: low
Touches: LocalChatViewModel.swift. The model call overlaps F-3.
Confidence: likely

## A-8. Move the provider-search permission rules into their own type (the answer to V1-24)
Kind: split
Lines: about +10 in the app, about +60 in tests
Where: VM:524-526, 550, 1612-1660, 1674-1689
Now: whether a cloud provider may search, and whether it may be told the user's area, is decided by five private
functions and three properties inside a 4,000-line class. They can be tested only by running a whole turn.
Change: a `ProviderSearchAccess` type on the main actor, in its own file.
- It owns `declinedLocations`, `nativeWebSearchAvailability` and the enabled providers.
- It needs `toolPermissions` and `locationProvider`. The VM still works out what a chat holds (`lookUpHolding`) and
  passes it in, because that reads the chats.
- It offers: is this route allowed, was the location declined, ask for the search, was it granted, ask for the
  location, mark a model unavailable.

What it buys: these are privacy rules (D87, D89, F30). In one small type they can be read and tested directly,
and a change to them can't disturb the send code.
SwiftUI: no change. None of the three properties is published.
Same behaviour because: the functions move as they are.
Covered by: NativeToolRequestTests covers them through whole turns. Add direct tests for: declined earlier in this
chat, allowed later, no area found, another provider.
Risk: low
Touches: LocalChatViewModel.swift, one new file, one new test class
Confidence: likely

### The other splits that were asked about

I agree with V1-24: don't make these now.

- **Installing, selecting and deleting models** (669-911, 2799-2850, about 295 lines). It would own the installed
  models, the pending choice, the running operation and its failure. It would need from the chat: whether a reply is
  running, the failed state to restore, stopping background work, and starting the queue. The chat would need the installed
  model and whether models may change. So each side would call the other. About 125 places in the app and 520 in
  tests read these properties. As a second `ObservableObject` it would either stop views updating or need its changes
  forwarded, which gives the same redraws as today. Only a profile showing Settings redrawing during replies
  would change this. The name V1-24 suggests, `LocalModelLibrary`, is already taken by the engine.
- **Titles and background compaction** (3481-3589, 3635-3749). Both take turns with the engine, wait for the
  warm-up and the queue, and write to the chats. They share one shape: a task with an ID, whether it is local, and
  a rule for cancelling and waiting. One small "background runs" owner could hold that later, if a third kind of
  background work appears.
- **The message queue**. The queue is already a value type, `MessageQueue`. What is left in the VM (3751-3826)
  is the decision when to send, which is about the request.
- **Tour replies** (3831-3909). They set `sessions`, `activity` and `state`, whose setters are private. Moving them
  would open those setters to the whole app to save 80 lines here.
- **Native tool turns** (1127-1610). Their length is the real differences listed in A-6.

## Looked at and left alone
- `nativeToolsEnabled`: a constant `true` in the app, but 15 test set-ups turn it off to reach the older paths, which
  imported and unreviewed models still use. E-11 asks the owner.
- Private error names in `RequestTrace.swift`:77-263 (about 165 lines). `Mirror` could read most case names, but
  six differ from the case, and today the compiler asks for a fixed, safe word for every new error. That protects
  what reaches the log.
- `ReplyFailure`, `MessageQueue`, `ComposerIntent`: already lean.
- The two `compactedRequest` forms: one adds the shared trace and activity, the other is used where there is none.
- `submitNative`'s three toolbox calls: they look alike, but a shared closure saves about one line.
- `failureToRestore`, `pendingResend`, `mayHaveLeft`: three answers to three questions (what to show again, what to
  put back, what to say left the Mac), not one state stored three times.
- `hasReceivedResponse`: the app doesn't read it from outside, but three tests in SelectionContextTests and one in
  ScreenPipelineTests subscribe to it.
- `isWaitingForResponse`, `isWarmingUp`, `isCompacting`: one line each, read by tests that poll.
- `installModel` and `downloadModel`: similar bodies, but only downloads can be cancelled, wait for a reply and check
  the disk.
- Image consent checked again at each step of the screen path: a deliberate privacy guard.
- `providerSearch` origin and the Brave mark: both feed the reply's footer.

## Possible bugs seen
- An edited question never searches by itself on a model without native tools, because a resend passes the search
  answer as `false`. The comment on `PendingResend` says an edit "decides as typed text does". I didn't run it.
