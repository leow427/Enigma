# Cloud accounts, providers, screenshots

28 state machines: 3 with a bug, 9 fragile, 6 to tidy, 10 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F6-07](#f6-07--free-models-form-which-error-it-shows) Free models form: which error it shows (bug)
- [F6-13](#f6-13--free-models-trying-one-after-another-for-a-reply) Free models: trying one after another for a reply (bug)
- [F6-23](#f6-23--drafts-set-aside-for-restore-draft) Drafts set aside for "Restore draft" (bug)
- [F6-01](#f6-01--model-list-of-the-provider-in-use) Model list of the provider in use (fragile)
- [F6-02](#f6-02--chatgpt-sign-in-with-the-codex-download) ChatGPT sign-in, with the Codex download (fragile)
- [F6-03](#f6-03--chatgpt-account-status) ChatGPT account status (fragile)
- [F6-05](#f6-05--claude-code-account-status-and-chosen-program) Claude Code account status and chosen program (fragile)
- [F6-06](#f6-06--api-key-and-its-connection-check) API key and its connection check (fragile)
- [F6-08](#f6-08--chosen-model-and-following-its-newest-version) Chosen model, and following its newest version (fragile)
- [F6-22](#f6-22--taking-or-attaching-a-picture-and-reading-its-text) Taking or attaching a picture and reading its text (fragile)
- [F6-25](#f6-25--permission-to-send-pictures-to-the-cloud) Permission to send pictures to the cloud (fragile)
- [F6-26](#f6-26--macos-permission-rows) macOS permission rows (fragile)
- [F6-04](#f6-04--claude-code-install-and-sign-in-in-terminal) Claude Code install and sign-in in Terminal (tidy)
- [F6-09](#f6-09--daily-check-of-the-free-models) Daily check of the free models (tidy)
- [F6-10](#f6-10--model-menu-the-other-providers-lists) Model menu: the other providers' lists (tidy)
- [F6-19](#f6-19--one-claude-code-reply) One Claude Code reply (tidy)
- [F6-20](#f6-20--the-providers-own-web-search-allowed-unavailable-area-declined) The provider's own web search: allowed, unavailable, area declined (tidy)
- [F6-28](#f6-28--typing-a-model-id-by-hand) Typing a model ID by hand (tidy)
- [F6-11](#f6-11--saved-model-lists) Saved model lists (leave as is)
- [F6-12](#f6-12--free-model-limits) Free model limits (leave as is)
- [F6-14](#f6-14--one-streaming-request-with-retries) One streaming request, with retries (leave as is)
- [F6-15](#f6-15--reading-server-sent-events) Reading server-sent events (leave as is)
- [F6-16](#f6-16--building-one-step-of-a-reply-from-its-stream) Building one step of a reply from its stream (leave as is)
- [F6-17](#f6-17--tool-loop-steps-of-one-reply) Tool loop: steps of one reply (leave as is)
- [F6-18](#f6-18--codex-tool-turn-stop-and-one-call-at-a-time) Codex tool turn: stop, and one call at a time (leave as is)
- [F6-21](#f6-21--network-connection-open-or-closed) Network connection: open or closed (leave as is)
- [F6-24](#f6-24--screen-capture-service) Screen capture service (leave as is)
- [F6-27](#f6-27--permission-cleanup-after-an-update-signed-differently) Permission cleanup after an update signed differently (leave as is)

### F6-07 · Free models form: which error it shows

**Bug** · FreeModelsConnectionControls · view-state, distributed

The Gemini key form keeps its own copy of the last check error beside the shared one.

**Kept in**

- `key` (`CloudConnectionControls.swift:184`): the pasted text
- `error` (`CloudConnectionControls.swift:185`): a save, remove or check error, copied
- `connectionStates` (`CloudSettingsModel.swift:96`): the real last check

**States**

- No error: error nil
- Check failed: error equals the shared failure, so it is shown once
- Save or remove failed: error set, no shared failure
- Stale error: error still holds a failure the shared state no longer has

**Moves**

- any → Check failed: Save, then the check fails (`CloudConnectionControls.swift:342`)
- any → Save or remove failed: the Keychain refuses (`CloudConnectionControls.swift:340`)
- Check failed → No error: Check again succeeds (`CloudConnectionControls.swift:304`)
- any → No error: Remove key (`CloudConnectionControls.swift:302`)
- Check failed → Stale error: the same key is tested or replaced from the API keys line (`CloudSettingsModel.swift:862`)

**Wrong states that can happen**

- **An old key error under a key that works**
  - How: 1. In Free models, save a key while offline, or a bad one: the failure is copied into error (342). 2. It is hidden while it equals the shared failure (245). 3. On the same page, open API keys and press Test for Gemini, or Replace… with a good key: the shared failure goes (CSM 862 or 729). 4. Now error differs from "no failure", so the old text appears under "Your Gemini key". Check again is offered only when there is a shared failure (303), so it is gone. The section keeps its state while its lines open and close.
  - You would see: Settings says the key was rejected, or that the Mac is offline, right after the key was shown to work. It stays until the page is left or the key is removed.
  - Code: `CloudConnectionControls.swift:342`, `CloudConnectionControls.swift:216`, `CloudConnectionControls.swift:245`, `CloudSettingsPage.swift:18`, `CloudSettingsPage.swift:176`, `CloudSettingsModel.swift:862`, `CloudSettingsModel.swift:729`, `CloudConnectionControls.swift:220`, `CloudConnectionControls.swift:303`

**Why this rating:** A traced, lasting wrong message about a working key, with no button left to clear it.

**Check:** CloudConnectionControls 245: error != failure is true once the shared failure clears. The local copy is set at 342 and 304 only. Stale line under a working key.

**Tests today:** EnigmaTests/FreeModelsTests.swift: testARejectedKeyIsSavedButShownAsAProblem - the failure itself; EnigmaTests/FreeModelsTests.swift: testPastingAKeySavesSelectsAndListsFreeModels - success; EnigmaTests/FreeModelsTests.swift: testAKeyThatCannotBeSavedStaysInTheField - a save error; none - no test fixes the key from the other line

**Suggestion:** Keep only save and remove errors in error, and clear it when the shared state changes. Read check failures straight from connectionState(for: .gemini). The error in APIKeyRow (CloudSettingsPage 126) has the same shape but can only hold a remove error.

### F6-13 · Free models: trying one after another for a reply

**Bug** · FreeModelPool.run · flag-cluster, optional-as-state, timing

A request goes through the free models until one answers, and may change the saved choice.

**Kept in**

- `left` (`FreeModelPool.swift:75`): the first model passed over, and why
- `missing` (`FreeModelPool.swift:77`): models Google no longer has
- `started` (`FreeModelPool.swift:94`): this model has begun to answer
- `state` (`FreeModelPool.swift:137`): waiting, arrived or gave up: decides once whether a silent model is busy

**States**

- Trying the chosen model: left nil, started false
- Moved on: daily limit: left.reason dailyLimit
- Moved on: busy or missing: left.reason busy or missing
- Answering: started true
- None left: the loop ends

**Moves**

- Trying the chosen model → Moved on: daily limit: it is known to be out (`FreeModelPool.swift:81`)
- Trying the chosen model → Moved on: daily limit: it reports its daily limit (`FreeModelPool.swift:107`)
- Trying the chosen model → Moved on: busy or missing: busy, silent or a server error (`FreeModelPool.swift:109`)
- any → Answering: the first event arrives (`FreeModelPool.swift:99`)
- Moved on: daily limit → Answering: the choice is saved (`FreeModelPool.swift:98`)
- any → None left: every model was tried (`FreeModelPool.swift:124`)

**Wrong states that can happen**

- **A model that was only busy is dropped from the saved choice for good**
  - How: left keeps only the first reason. 1. The chosen 3.6 Flash is out for the day (81 or 107). 2. The next one, 3.5 Flash-Lite, is only busy (109, 112): left still says "daily limit". 3. 3.8 Flash answers, so onSwitch saves 3.8 Flash (98, CSM 209). docs/Free-Models.md says a busy model is skipped for this request only.
  - You would see: The lasting choice becomes 3.8 Flash, which the code puts last because it took 8 to 91 seconds to say anything. Every later message uses it until the person picks another model. The notice names only 3.6 Flash.
  - Code: `FreeModelPool.swift:81`, `FreeModelPool.swift:107`, `FreeModelPool.swift:109`, `FreeModelPool.swift:112`, `FreeModelPool.swift:98`, `CloudSettingsModel.swift:203`, `CloudSettingsModel.swift:209`, `FreeModels.swift:8`, `FreeModels.swift:10`

**Checked and ruled out**

- Text, then "busy": One locked value decides whether an event or the deadline came first.

**Why this rating:** Two ordinary events in one request (a daily limit, then a busy model) save the wrong lasting choice, against the written rule.

**Check:** FreeModelPool 75-114 keeps only the first reason (left = left ?? ...), and 98 saves whichever model answers. docs/Free-Models.md says a busy model is skipped for that request only. Default order puts slow 3.8 Flash last.

**Reproduced:** yes. With the first model out for the day and the second only busy, the last model in the list was saved as the lasting choice.

**Tests today:** EnigmaTests/FreeModelsTests.swift: testDailyLimitSwitchesSavesAndRetries - daily limit alone; EnigmaTests/FreeModelsTests.swift: testPerMinuteLimitRetriesWithoutSaving - busy alone; EnigmaTests/FreeModelsTests.swift: testExhaustedChoiceIsSkipped - already out; EnigmaTests/FreeModelsTests.swift: testThePoolTriesEachModelOnce - each once; none - no test has a daily limit followed by a busy model

**Suggestion:** Keep the reason for every model passed over. Save the first model after the chosen one that is not out for the day, even when a later one answered this request.

### F6-23 · Drafts set aside for "Restore draft"

**Bug** · ScreenComposerCoordinator, with ComposerSender and AppShellView · distributed, flag-cluster

What was taken out of the composer by a new chat or a failed send, and how long it is kept.

**Kept in**

- `draft` (`ScreenComposerCoordinator.swift:7`): the text field, which still holds a message being sent
- `heldDrafts` (`ScreenComposerCoordinator.swift:9`): what was set aside
- `outlastsSends` (`ScreenComposerCoordinator.swift:182`): kept until restored, or only until the next send
- `sentDraft` (`ComposerSender.swift:20`): the draft that was just sent
- `pendingUserMessage` (`ChatViewModel.swift:426`): a message sent and not yet in the chat

**States**

- Nothing held: heldDrafts empty
- Held until the next send: outlastsSends false
- Held until restored: outlastsSends true
- Sent, waiting to be accepted: pendingUserMessage set; the field looks empty but draft still has the text

**Moves**

- Nothing held → Held until the next send: New chat with a draft (`ScreenComposerCoordinator.swift:191`)
- Nothing held → Held until restored: a sent message fails (`ScreenComposerCoordinator.swift:207`)
- Held until restored → Nothing held: Restore draft (`ScreenComposerCoordinator.swift:212`)
- Held until the next send → Nothing held: the next message is accepted (`ScreenComposerCoordinator.swift:231`)
- any → Sent, waiting to be accepted: Send (`ComposerSender.swift:295`)
- Sent, waiting to be accepted → Nothing held: the message reaches the chat (`ComposerSender.swift:176`)

**Wrong states that can happen**

- **A message that was sent is offered again as unsent**
  - How: 1. Message A failed and is held until restored. 2. Send B. While its model loads or a card is open, the field looks empty but draft is still B. 3. Press Restore draft: it is only off during a capture (ASV 155). It sees text in draft and sets B aside with A's "until restored" (SCC 213-214). 4. B is accepted. forgetHeldDraft keeps it (231).
  - You would see: "Your unsent message was set aside. Restore draft" appears for a message that was sent. Restoring and sending it sends it twice.
  - Code: `ComposerSender.swift:105`, `ComposerSender.swift:291`, `AppShellView.swift:147`, `AppShellView.swift:155`, `ScreenComposerCoordinator.swift:213`, `ScreenComposerCoordinator.swift:214`, `ComposerSender.swift:177`, `ScreenComposerCoordinator.swift:231`
- **A failed message is deleted**
  - How: 1. New chat sets draft D aside, until the next send. 2. Send B, then press Restore draft while B waits: B is set aside with "until the next send" (214). 3. B fails. holdFailed finds an equal entry and stops, because equality ignores how long it is kept (183, 206). 4. The next accepted message removes it (231). docs/Chat.md says a failed message is held until restored.
  - You would see: The text of a message that failed to send is lost after the next message.
  - Code: `ScreenComposerCoordinator.swift:191`, `ScreenComposerCoordinator.swift:214`, `AppShellView.swift:620`, `AppShellView.swift:284`, `ScreenComposerCoordinator.swift:183`, `ScreenComposerCoordinator.swift:206`, `ComposerSender.swift:177`, `ScreenComposerCoordinator.swift:231`

**Why this rating:** Both wrong states follow from pressing one visible button while a message is on its way. One can send a message twice and the other loses text.

**Check:** Read ScreenComposerCoordinator 176-231, ComposerSender 174-178 and AppShellView 147-155. Restore draft is off only while the screen is busy, so it can be pressed while a sent message waits; that message is then held with the other draft's lifetime (214). Either offered again after it was accepted, or dropped after it failed.

**Reproduced:** yes. After the sent question was accepted and answered, it was still offered as "Your unsent message was set aside".

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testANewChatSetsTheDraftAsideAndRestoringLosesNothing - restore; EnigmaTests/ScreenCaptureTests.swift: testAFailedMessageWaitsWithItsScreenshotUntilItIsRestored - a failed message; EnigmaTests/ScreenCaptureTests.swift: testAScreenshotSetAsideWhileItsTextIsReadIsReadAgainWhenRestored - mid-read; EnigmaTests/ComposerSenderTests.swift: testAcceptanceForgetsTheDraftSetAside - acceptance; none - no test presses Restore while a message waits

**Suggestion:** Treat a draft that was just sent as an empty field in restoreHeldDraft, or turn Restore off while a message waits. Give each held draft enum Keep { untilNextSend, untilRestored }, and let holdFailed raise an equal entry to untilRestored.

### F6-01 · Model list of the provider in use

**Fragile** · CloudSettingsModel · generation-token, flag-cluster, optional-as-state

Whether the models of the chosen cloud provider are not loaded, loading, shown, empty or failed.

**Kept in**

- `preferredProvider` (`CloudSettingsModel.swift:34`): whose list this is; changing it starts over
- `models` (`CloudSettingsModel.swift:89`): the list on screen
- `hasLoadedModelList` (`CloudSettingsModel.swift:90`): tells "empty" from "not loaded"
- `discoveryError` (`CloudSettingsModel.swift:94`): why the last load failed
- `isDiscovering` (`CloudSettingsModel.swift:95`): a load is running
- `discoveryID` (`CloudSettingsModel.swift:135`): the load whose answer counts
- `clearingLists` (`CloudSettingsModel.swift:137`): an old saved list is being deleted first

**States**

- Not loaded: models empty, hasLoadedModelList false, no error
- Loading: isDiscovering true; an older list may still show
- Loaded: models not empty, hasLoadedModelList true
- Loaded but empty: models empty, hasLoadedModelList true
- Failed, old list kept: discoveryError set, models not empty
- Failed, nothing to show: discoveryError set, models empty

**Moves**

- any → Not loaded: another provider is chosen (`CloudSettingsModel.swift:38`)
- any → Loading: the page opens, Refresh, or a mode change (`CloudSettingsModel.swift:764`)
- Loading → Loaded: the list arrives and is still wanted (`CloudSettingsModel.swift:775`)
- Loading → Failed, old list kept: the load fails; the last saved list is shown (`CloudSettingsModel.swift:780`)
- Loading → Failed, nothing to show: the error means the account cannot be used (`CloudSettingsModel.swift:780`)
- any → Not loaded: the key was added, replaced or removed (`CloudSettingsModel.swift:740`)
- Not loaded → Loaded: a saved list is found on this Mac (`CloudSettingsModel.swift:750`)
- any → Loaded: the daily refresh brings a list (`CloudSettingsModel.swift:841`)
- any → Not loaded: ChatGPT ends the sign-in (`CloudSettingsModel.swift:438`)
- any → Not loaded: the person signs out of ChatGPT (`CloudSettingsModel.swift:696`)

**Wrong states that can happen**

- **isDiscovering is true for a provider that is not loading**
  - How: Choosing another provider clears the list but not discoveryID or isDiscovering. Free models never start a load of their own, so nothing takes over the old one.
  - You would see: After switching from a slow provider to Free models, Settings says "refreshing" and the Refresh button is off until the old provider answers. It then clears itself.
  - Code: `CloudSettingsModel.swift:38`, `CloudSettingsModel.swift:45`, `CloudSettingsModel.swift:761`, `CloudSettingsModel.swift:766`, `CloudSettingsForm.swift:97`, `CloudSettingsPage.swift:109`
- **A usable key, no list, no error, and nothing loading**
  - How: Replace… on the key in use drops the list and starts no load. Loads start only when the page opens or the provider changes.
  - You would see: The model menu disappears and the row says "Refresh models to find compatible chat choices…" until the person presses Refresh or reopens the page. Sending still works.
  - Code: `CloudSettingsPage.swift:167`, `CloudSettingsModel.swift:740`, `CloudSettingsPage.swift:31`, `CloudSettingsForm.swift:108`, `CloudSettingsForm.swift:93`, `CloudSettingsPage.swift:75`
- **"No verified text-chat models were found" for a list that was only cleared**
  - How: The daily refresh does not check whether its fetch was overtaken. If the key changes while it runs, the catalogue hands back the emptied cache and the refresh shows it as a real, empty answer.
  - You would see: Rare: Settings says no models were found after a key change, until Refresh. Needs a key change during the seconds the daily refresh runs.
  - Code: `CloudSettingsModel.swift:820`, `CloudSettingsModel.swift:735`, `CloudModelCatalog.swift:113`, `CloudModelCatalog.swift:114`, `CloudSettingsModel.swift:841`, `CloudSettingsModel.swift:361`

**Why this rating:** Correct only because every place that changes the provider, key or account remembers which of seven variables to reset. Three places already miss one; each clears itself or needs one press of Refresh.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testProviderChangeDuringDiscoveryDoesNotReplaceOtherProvidersPreference - a late list is dropped; EnigmaTests/CloudModelSelectionTests.swift: testANewKeyForgetsTheOldKeysModels - key change clears the list; EnigmaTests/CloudModelSelectionTests.swift: testAFailedRefreshKeepsTheListAndARejectedKeyClearsIt - both failure states; EnigmaTests/CloudModelSelectionTests.swift: testAnOldListIsShownWhenTheRefreshFails - failed with the old list; EnigmaTests/SubscriptionModelRefreshTests.swift: testQuietRefreshUpdatesTheListAndKeepsTheCacheWhenItFails - the daily refresh

**Suggestion:** One enum held by the settings model: notLoaded, loading(id, showing), loaded(models), failed(message, showing). Changing provider or key sets notLoaded in one place, which also drops the running load. Let a key change for the provider in use start a load.

### F6-02 · ChatGPT sign-in, with the Codex download

**Fragile** · CloudSettingsModel · flag-cluster, task-handle, derived-ladder

One press of "Sign in": find Codex, download it if missing, sign in through the browser, then load the models.

**Kept in**

- `isSigningIn` (`CloudSettingsModel.swift:99`): the whole attempt is running
- `loginTask` (`CloudSettingsModel.swift:126`): the running attempt, to cancel it
- `isDownloadingCodex` (`CloudSettingsModel.swift:110`): the download part
- `codexDownloadProgress` (`CloudSettingsModel.swift:111`): 1 or more also means "installing"
- `isCodexAvailable` (`CloudSettingsModel.swift:101`): whether a download is needed
- `accountError` (`CloudSettingsModel.swift:100`): why the last attempt or check failed

**States**

- Idle: isSigningIn false
- Looking for Codex: isSigningIn true, isDownloadingCodex false, before the browser opens
- Downloading Codex: isDownloadingCodex true, progress below 1
- Installing Codex: isDownloadingCodex true, progress 1
- Waiting for the browser: isSigningIn true, isDownloadingCodex false
- Signed in, loading models: isSigningIn true and an account is set
- Failed: isSigningIn false, accountError set

**Moves**

- Idle → Looking for Codex: Sign in (`CloudSettingsModel.swift:646`)
- Looking for Codex → Downloading Codex: no Codex was found (`CloudSettingsModel.swift:655`)
- Downloading Codex → Installing Codex: progress reaches 100% (`CloudConnectionControls.swift:29`)
- Installing Codex → Waiting for the browser: Codex is ready (`CloudSettingsModel.swift:667`)
- Waiting for the browser → Signed in, loading models: the browser sign-in finishes (`CloudSettingsModel.swift:675`)
- any → Idle: Cancel (`CloudSettingsModel.swift:687`)
- any → Failed: a step fails (`CloudSettingsModel.swift:682`)
- any → Idle: the attempt ends (`CloudSettingsModel.swift:650`)

**Wrong states that can happen**

- **Connected and still signing in**
  - How: The account is set before the first model list is loaded, and isSigningIn stays on during that load. Views check "connected" first, so they offer Sign out, but signing out is refused while isSigningIn is on.
  - You would see: While the models load just after signing in, Sign out looks active and does nothing when pressed.
  - Code: `CloudSettingsModel.swift:675`, `CloudSettingsModel.swift:678`, `CloudSettingsModel.swift:650`, `CloudConnectionControls.swift:66`, `CloudConnectionControls.swift:131`, `CloudSettingsModel.swift:690`

**Not settled by reading**

- Signed in, with an old error showing. An automatic account check that began before Sign in was pressed looks at isSigningIn only before it asks Codex. If its answer fails during the sign-in, it writes accountError after the sign-in cleared it, and success never clears it again. It needs that one question to Codex to fail while the later sign-in works. A test with a Codex stand-in whose first account answer fails late would settle it. Effect if so: The ChatGPT line would show a problem although it is connected, until the next check.

**Why this rating:** Three variables and a progress number spell one phase, and three separate ladders in the view must read them in the same order. The overlap of "connected" and "signing in" already shows a dead button.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testSignInWithoutCodexDownloadsItThenContinuesIntoBrowserSignIn - the full path; EnigmaTests/CodexSubscriptionTests.swift: testCancellingOrFailingTheCodexDownloadNeverStartsSignInAndCanRetry - cancel and failure; EnigmaTests/CodexSubscriptionTests.swift: testSignInWithCodexPresentSkipsTheDownload - the short path; EnigmaTests/CodexSubscriptionTests.swift: testCancellingLoginCancelsServerSideBrowserFlow - cancel in the browser step

**Suggestion:** enum ChatGPTSignIn { idle, findingCodex, downloading(Double), installing, inBrowser, failed(String) }. End it when the account is set and load the models after that. The view then switches over one value.

### F6-03 · ChatGPT account status

**Fragile** · CloudSettingsModel · distributed, persisted, optional-as-state, flag-cluster, task-handle

Whether Enigma believes the ChatGPT plan is signed in, and what the last check said.

**Kept in**

- `chatGPTAccount` (`CloudSettingsModel.swift:98`): the account Codex named
- `hasChatGPTSignInEnded` (`CloudSettingsModel.swift:131`): ChatGPT refused the saved sign-in; memory only
- `signedInToChatGPT` (`CloudSettingsModel.swift:133`): when the person last signed in here
- `chatGPTRefresh` (`CloudSettingsModel.swift:128`): the check that is running
- `isCheckingChatGPT` (`CloudSettingsModel.swift:106`): the Check button was pressed
- `chatGPTCheck` (`CloudSettingsModel.swift:107`): what that check said
- `accountError` (`CloudSettingsModel.swift:100`): why a check failed
- `hasPreparedTools` (`CloudSettingsModel.swift:129`): the tool connection was warmed up for this sign-in
- `signedIn` (`CloudPreferencesStore.swift:21`): the last definite answer, saved between launches

**States**

- Remembered: no account object, saved flag true
- Signed in: account set, saved flag true
- Not signed in: no account, saved flag false
- Refused by ChatGPT: hasChatGPTSignInEnded true, no account, saved flag false
- Checking: chatGPTRefresh set; isCheckingChatGPT too when the button was pressed

**Moves**

- any → Checking: a view opens or the mode changes (`CloudSettingsModel.swift:596`)
- any → Checking: the Check button (`CloudSettingsModel.swift:635`)
- Checking → Signed in: Codex names an account (`CloudSettingsModel.swift:620`)
- Checking → Not signed in: Codex names none, or is not installed (`CloudSettingsModel.swift:614`)
- Signed in → Refused by ChatGPT: a reply is refused for its sign-in (`CloudSettingsModel.swift:435`)
- Refused by ChatGPT → Signed in: the person signs in again (`CloudSettingsModel.swift:673`)
- Signed in → Not signed in: Sign out (`CloudSettingsModel.swift:693`)

**Wrong states that can happen**

- **The daily refresh treats a refused sign-in as signed in**
  - How: It asks Codex itself and does not look at hasChatGPTSignInEnded.
  - You would see: Nothing visible: the background refresh may fail quietly or save a list that is not shown as connected.
  - Code: `SubscriptionModelRefresh.swift:101`, `CloudSettingsModel.swift:131`

**Not settled by reading**

- Refused by ChatGPT, yet shown as signed in after a relaunch. The refusal is kept only in memory. At the next launch the check trusts the account Codex still names and saves "signed in" again. The code comment says Codex goes on naming a refused account. Whether it still does after its own process restarts is up to Codex, not this code. To settle it: with an ended sign-in, quit and reopen Enigma and look at the ChatGPT row. Effect if so: Settings would say "connected" again, and the next message would fail for the same reason as before. Signing in again fixes it.

**Checked and ruled out**

- An answer about an older sign-in ends a newer one: The time the refused request began is compared with the last sign-in.

**Why this rating:** One fact, "signed in", is spread over an account object, a saved flag, an in-memory refusal and a sign-in time. They agree only because every change goes through setChatGPTAccount and the refusal flag is checked in one line.

**Check:** Hand check: relaunch with an ended ChatGPT sign-in.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testAnEndedSignInOffersToSignInAgain - refusal and the older-request case; not a relaunch; EnigmaTests/CodexSubscriptionTests.swift: testAFailedAccountCheckKeepsTheSignIn - a failed check changes nothing; EnigmaTests/CodexSubscriptionTests.swift: testCheckSignInReportsEveryOutcomeAndClearsRunningFlag - the Check button; EnigmaTests/CodexSubscriptionTests.swift: testSettingsRestoreAccountAndSignOutWithoutTouchingAPIKeys - restore and sign out

**Suggestion:** One saved enum per plan: unknown, signedIn(account), notSignedIn, refused(since). Save "refused" too, so a relaunch keeps it. Share the type with Claude Code (F6-05), which is a hand-kept near copy.

### F6-05 · Claude Code account status and chosen program

**Fragile** · CloudSettingsModel · distributed, persisted, optional-as-state, flag-cluster, task-handle

Whether the Claude plan is signed in, and which claude file Enigma runs.

**Kept in**

- `claudeCodeAccount` (`CloudSettingsModel.swift:102`): the account Claude Code named
- `claudeCodeRefresh` (`CloudSettingsModel.swift:134`): the check that is running
- `isCheckingClaudeCode` (`CloudSettingsModel.swift:108`): Check, or a chosen file being tried
- `claudeCodeCheck` (`CloudSettingsModel.swift:109`): what the check said
- `claudeCodeError` (`CloudSettingsModel.swift:105`): why a check failed
- `isClaudeCodeAvailable` (`CloudSettingsModel.swift:103`): a claude program was found
- `signedIn` (`CloudPreferencesStore.swift:21`): the last definite answer, saved
- `setChosenClaudeCodePath` (`CloudPreferencesStore.swift:217`): the saved file the person chose

**States**

- Not installed: isClaudeCodeAvailable false
- Remembered: no account object, saved flag true
- Signed in: account set
- Not signed in: no account, saved flag false
- Checking: claudeCodeRefresh set or isCheckingClaudeCode true
- Trying a chosen file: isCheckingClaudeCode true, the new path already saved

**Moves**

- any → Checking: a view opens or the mode changes (`CloudSettingsModel.swift:451`)
- any → Checking: the Check button (`CloudSettingsModel.swift:494`)
- Checking → Signed in: Claude Code names an account (`CloudSettingsModel.swift:470`)
- Checking → Not signed in: it names none, or refuses (`CloudSettingsModel.swift:476`)
- Checking → Not installed: no program was found (`CloudSettingsModel.swift:465`)
- any → Trying a chosen file: a file is chosen (`CloudSettingsModel.swift:525`)
- Trying a chosen file → Signed in: the file answers as Claude Code (`CloudSettingsModel.swift:537`)
- Trying a chosen file → Not installed: the file does not answer; the last one comes back (`CloudSettingsModel.swift:532`)

**Wrong states that can happen**

- **An unverified file is the saved choice**
  - How: The new path is saved before it is tried, and put back only after the try fails. Quitting in between keeps it.
  - You would see: After a relaunch Claude Code may read as not working until another file is chosen. Needs a quit within the few seconds of the check.
  - Code: `CloudSettingsModel.swift:525`, `CloudSettingsModel.swift:529`, `CloudSettingsModel.swift:532`
- **A reply says "not logged in" while Settings says signed in**
  - How: A refused Claude reply only fails that reply. ChatGPT has a notice for this; Claude has none.
  - You would see: Settings and the model menu keep Claude as connected until the next check, which runs when Settings opens or the mode changes.
  - Code: `CloudToolCalling.swift:916`, `CloudToolCalling.swift:917`, `CloudSettingsModel.swift:442`, `CloudSettingsModel.swift:416`

**Why this rating:** A hand-kept near copy of the ChatGPT account (F6-03) that has already drifted: it has no "refused" state. The chosen-file step also decides by comparing an error text.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testCheckSignInReportsEveryOutcomeAndClearsRunningFlag - every check result; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testChoosingClaudeCodeSavesOnlyAnExecutableFile - the file rule; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testChoosingAFileThatIsNotClaudeCodeKeepsTheLastChoice - going back; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testAHungSignInCheckTimesOutAndCanBeCancelled - a stuck check

**Suggestion:** Share one PlanAccount type with ChatGPT. Try the file first and save its path only when it answered. Return a typed result instead of comparing message text.

### F6-06 · API key and its connection check

**Fragile** · CloudSettingsModel · leaky-enum, generation-token, distributed, persisted

For each of OpenAI, Anthropic and Gemini: is there a key, and did the last test of it work.

**Kept in**

- `knownKeys` (`CloudSettingsModel.swift:77`): whether each key exists, remembered from the Keychain
- `connectionStates` (`CloudSettingsModel.swift:96`): the last test per provider
- `connectionTests` (`CloudSettingsModel.swift:97`): the test whose answer counts
- `clearingLists` (`CloudSettingsModel.swift:137`): old lists being deleted after a key change

**States**

- No key: not in the Keychain, state idle
- Key saved, not tested: in the Keychain, state idle
- Testing: state testing, a token in connectionTests
- Reachable: state connected(count)
- Failed: state failed(message)

**Moves**

- any → Key saved, not tested: a key is saved (`CloudSettingsModel.swift:729`)
- any → No key: the key is removed (`CloudSettingsModel.swift:723`)
- any → Testing: Test (`CloudSettingsModel.swift:856`)
- Testing → Reachable: the list arrives (`CloudSettingsModel.swift:862`)
- Testing → Failed: the request fails (`CloudSettingsModel.swift:866`)
- any → No key: Enigma comes to the front and the key was deleted elsewhere (`CloudSettingsModel.swift:227`)

**Wrong states that can happen**

- **Reachable, with no key**
  - How: Coming back to Enigma forgets only whether a key exists, not the last test result. The status line shows a test result without asking whether there is still a key.
  - You would see: After deleting the key in Keychain Access, the row offers "Add key…" and still says "API reachable". Very unusual.
  - Code: `CloudSettingsModel.swift:227`, `CloudSettingsModel.swift:96`, `CloudSettingsForm.swift:63`, `CloudSettingsPage.swift:142`, `CloudSettingsPage.swift:150`

**Not settled by reading**

- "Compatible chat models: 0" for a good key. Unlike the other loads, a test does not wait for the old list to be deleted. If it starts first, the catalogue treats its answer as overtaken and returns the emptied list. The delete is started first, so normally it wins; two key changes at once could change that. A test with a catalogue that is slow to clear would settle it. Effect if so: The row would say the key works but has no models. Pressing Test again fixes it.

**Checked and ruled out**

- The result of a test for the old key shown for a new one: A key change drops the token, and both ends of the test compare it.

**Why this rating:** The enum is good, but the key itself, the token and the pending delete live beside it, and one path forgets to line them up.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testSavingAndRemovingAKeyRedrawsEvenForAProviderNotInUse - key changes; EnigmaTests/CloudModelSelectionTests.swift: testWhetherThereIsAKeyIsAskedOnce - the remembered answer; EnigmaTests/CloudModelSelectionTests.swift: testRemoveIsOfferedOnlyForASavedKey - no key; EnigmaTests/EnigmaSettingsTests.swift: testAPIKeySavesToTheKeychainAndRemoves - save and remove; EnigmaTests/EnigmaSettingsTests.swift: testFailedConnectionTestShowsTheSameMessage - failed; EnigmaTests/EnigmaSettingsTests.swift: testConnectionStatusCoversEveryState - what each state says

**Suggestion:** Keep the enum and add noKey and the test id to it: testing(id). Clear results together with knownKeys, or show them only when a key exists. Wait for clearingLists in testConnection as the other loads do.

### F6-08 · Chosen model, and following its newest version

**Fragile** · CloudPreferencesStore and CloudSettingsModel · persisted, distributed, flag-cluster

Whether the model was chosen, typed by hand, or moved to a newer version that has or has not answered yet.

**Kept in**

- `preferredModelID` (`CloudSettingsModel.swift:52`): the model in use; setting it also saves it
- `isApplyingAutomaticModel` (`CloudSettingsModel.swift:138`): show it without saving
- `preferredModel` (`CloudPreferencesStore.swift:23`): the saved choice
- `typedModel` (`CloudPreferencesStore.swift:26`): the choice was typed, so it stays put
- `modelMove` (`CloudPreferencesStore.swift:27`): a move to a newer version and where it came from
- `refusedMoves` (`CloudPreferencesStore.swift:28`): versions the provider refused
- `refusedMovesForgotten` (`CloudPreferencesStore.swift:29`): when refusals were last forgotten
- `isAnnounced` (`CloudPreferencesStore.swift:10`): the move was said in a reply
- `isConfirmed` (`CloudPreferencesStore.swift:11`): the newer model has answered

**States**

- No choice: no saved model; the default shows
- Chosen from the list: saved model, not typed, no move
- Typed by hand: typedModel equals the saved model
- Moved, not proven: modelMove saved, isConfirmed false
- Moved and answered: modelMove gone once said and answered
- Refused, gone back: the newer version is in refusedMoves

**Moves**

- any → Chosen from the list: a model is picked (`CloudSettingsModel.swift:232`)
- any → Typed by hand: an ID is typed (`CloudSettingsModel.swift:289`)
- Chosen from the list → Moved, not proven: a list holds a newer version (`CloudPreferencesStore.swift:115`)
- Moved, not proven → Moved and answered: the newer model answers (`CloudPreferencesStore.swift:142`)
- Moved, not proven → Refused, gone back: the provider refuses it (`CloudPreferencesStore.swift:149`)
- Refused, gone back → Chosen from the list: the daily refresh forgets refusals (`CloudPreferencesStore.swift:165`)
- any → No choice: an empty ID is typed (`CloudSettingsModel.swift:290`)

**Wrong states that can happen**

- **Picked from the model menu, still treated as typed**
  - How: Picking the model that is already shown returns before the "typed" mark is removed. The menu in Settings does remove it.
  - You would see: The model does not follow newer versions although the person picked it from the list. The same early return keeps ChatGPT on "automatic" when its current default is picked.
  - Code: `CloudSettingsModel.swift:238`, `CloudSettingsModel.swift:233`, `CloudSettingsPage.swift:76`
- **A default saved as if the person chose it**
  - How: Switching to Claude sets the model from the default, and setting it always saves it.
  - You would see: Almost nothing: Claude names already follow the newest model. It also makes mayUse answer yes from then on.
  - Code: `CloudSettingsModel.swift:42`, `CloudSettingsModel.swift:55`, `CloudSettingsModel.swift:849`

**Why this rating:** The meaning of the saved model depends on four neighbouring keys and on whether the setter was wrapped in a "do not save" flag. A new caller that sets preferredModelID saves a choice without meaning to.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testAChoiceFollowsItsLineAndATypedIDStays - chosen and typed; EnigmaTests/CloudModelSelectionTests.swift: testAMoveIsSaidOnce - the announcement; EnigmaTests/CloudModelSelectionTests.swift: testARefusedVersionGoesBackAndAnswersOnce - refusal; EnigmaTests/CloudModelSelectionTests.swift: testRefusedVersionsAreTriedAgainAtTheNextDailyRefresh - forgetting; EnigmaTests/CloudModelSelectionTests.swift: testAnEarlierVersionThatFailsTooKeepsTheMove - a failure of both; EnigmaTests/CodexSubscriptionTests.swift: testChatGPTFollowsCodexDefaultUntilThePersonChooses - no choice

**Suggestion:** One saved value per provider: automatic, chosen(id, move?), typed(id). Make preferredModelID read-only outside, with choose, type and show methods, so saving is never a side effect of showing.

### F6-22 · Taking or attaching a picture and reading its text

**Fragile** · ScreenComposerCoordinator · flag-cluster, generation-token, distributed, leaky-enum

From capture or drop, through reading the text on this Mac, to a picture ready to send.

**Kept in**

- `attachment` (`ScreenComposerCoordinator.swift:11`): the picture
- `isCapturing` (`ScreenComposerCoordinator.swift:13`): the capture is running
- `isReading` (`ScreenComposerCoordinator.swift:14`): loading an image or reading its text
- `error` (`ScreenComposerCoordinator.swift:16`): what went wrong
- `permissionProblem` (`ScreenComposerCoordinator.swift:20`): the error is about Screen Recording
- `revision` (`ScreenComposerCoordinator.swift:23`): the job whose answer counts
- `lastCaptureWasDesktop` (`ScreenComposerCoordinator.swift:24`): what Retake takes
- `lingeringRead` (`ScreenComposerCoordinator.swift:28`): a slow read still running
- `status` (`ScreenAttachment.swift:35`): reading, local text or vision
- `isCapturingScreen` (`SpotlightPanelController.swift:223`): the windows are hidden meanwhile

**States**

- Nothing attached: attachment nil, nothing running
- Capturing: isCapturing true, windows hidden
- Loading an image: isReading true, attachment nil
- Reading its text: isReading true, status reading
- Ready: attachment set, status localOCR or vision
- Failed: error set
- Needs permission: error and permissionProblem set

**Moves**

- any → Capturing: a capture starts (`ScreenComposerCoordinator.swift:47`)
- Capturing → Reading its text: the picture arrives (`ScreenComposerCoordinator.swift:59`)
- any → Loading an image: an image is dropped or pasted (`ScreenComposerCoordinator.swift:90`)
- Loading an image → Reading its text: it was decoded (`ScreenComposerCoordinator.swift:96`)
- Reading its text → Ready: the text is read or given up on (`ScreenComposerCoordinator.swift:116`)
- Capturing → Failed: the capture fails (`ScreenComposerCoordinator.swift:67`)
- Capturing → Needs permission: Screen Recording is off (`ScreenComposerCoordinator.swift:69`)
- any → Nothing attached: Remove, a send or a new chat (`ScreenComposerCoordinator.swift:171`)
- Nothing attached → Reading its text: a draft set aside mid-read is restored (`ScreenComposerCoordinator.swift:223`)

**Wrong states that can happen**

- **A capture's error shows in the next chat**
  - How: The capture has no "is this still wanted" check in its error path, though attaching an image has one. During a stuck full-screen capture the windows are hidden, but the menu bar still has New Chat, which clears the composer. Up to 10 seconds later the capture times out and writes its error.
  - You would see: The new, empty chat says the capture took too long. Rare, and the message can be dismissed.
  - Code: `MenuBarController.swift:153`, `AppShellView.swift:567`, `ScreenComposerCoordinator.swift:171`, `ScreenCaptureService.swift:95`, `ScreenComposerCoordinator.swift:67`, `ScreenComposerCoordinator.swift:99`
- **An image that is still loading is dropped without a word**
  - How: While it loads, attachment is nil. Switching to another chat then clears the composer picture because there is "none", which also cancels the load. With a finished picture the switch keeps it, as docs/Chat.md says.
  - You would see: A dropped or pasted image does not appear if the person switches chat within the moment it takes to load. It has to be dropped again.
  - Code: `ScreenComposerCoordinator.swift:90`, `ScreenComposerCoordinator.swift:93`, `AppShellView.swift:781`, `AppShellView.swift:782`, `ScreenComposerCoordinator.swift:171`, `ScreenComposerCoordinator.swift:95`

**Checked and ruled out**

- Status "reading" with nothing reading: Only a cancelled read leaves it so, and no caller cancels. A draft set aside mid-read is read again when restored.

**Why this rating:** Two flags, a token, an optional and a status on the picture spell one phase. Each path must remember the token check, and the capture error path does not.

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testRemovingAttachmentDuringOCRDiscardsLateResultAndAutomaticSubmission - late answer; EnigmaTests/ScreenCaptureTests.swift: testCancellationPreservesDraftAndPreviousAttachment - Escape; EnigmaTests/ScreenCaptureTests.swift: testAStuckDesktopCaptureEndsAndBringsThePanelBack - timeout; EnigmaTests/ScreenCaptureTests.swift: testSlowOCRStopsBlockingTheTurnAtTheCapAndLetsVisionReadTheImage - slow read; EnigmaTests/ScreenCaptureTests.swift: testAttachingAnImageShowsReadingAndANewImageReplacesTheOld - attaching; EnigmaTests/ScreenCaptureTests.swift: testOverlappingCaptureIsRejectedAndCancellationBalancesPanelNotifications - one at a time

**Suggestion:** enum Work { idle, capturing(id), loading(id), reading(id) } beside the attachment and one Problem enum. Check the id in one helper used by both error paths. Let the chat switch ask "is anything attached or loading".

### F6-25 · Permission to send pictures to the cloud

**Fragile** · ScreenSettings, ComposerSender and AppShellView · persisted, flag-cluster, distributed, derived-ladder

Never asked, asking, allowed or declined.

**Kept in**

- `allowCloudScreenshots` (`ScreenSettings.swift:10`): the answer, saved
- `hasExplainedCloudPermission` (`ScreenSettings.swift:16`): the question was answered, saved
- `routingDecision` (`ScreenAttachment.swift:36`): what the last send decided about this picture
- `screenUploadConsent` (`AppShellView.swift:37`): the question is on screen

**States**

- Never asked: both false
- Asking: screenUploadConsent set
- Allowed: both true
- Declined: answered true, allowed false

**Moves**

- Never asked → Asking: a send needs the picture (`ComposerSender.swift:366`)
- Asking → Allowed: Allow (`ScreenSettings.swift:34`)
- Asking → Declined: Don't allow (`ScreenSettings.swift:33`)
- any → Allowed: the switch in Settings goes on (`ScreenSettings.swift:13`)
- Allowed → Declined: the switch goes off; a running upload stops (`AppShellView.swift:787`)

**Checked and ruled out**

- Allowed but never asked: Turning the switch on also saves "answered", and the route checks both.
- An answer for one picture used for another: The picture, provider and mode are compared when the answer comes.

**Why this rating:** Safe today. But "may pictures go" is worked out in three places from two booleans, and old error cards are cleared by comparing their text.

**Tests today:** EnigmaTests/ScreenRoutingTests.swift: testCloudPermissionAndOfflineFallback - the decision; EnigmaTests/ScreenRoutingTests.swift: testCloudScreenshotPermissionDefaultsOffAndPersistsExplicitAnswer - saving; EnigmaTests/ScreenViewTests.swift: testRealComposerConsentNamesCaptureAndProviderAndDenialKeepsDraft - asking; EnigmaTests/ScreenViewTests.swift: testRealComposerNeverApprovesAReplacedCaptureOrDestination - a changed picture; EnigmaTests/ScreenPipelineTests.swift: testRevokedPermissionPreservesDraftAndNeverCallsProvider - switched off

**Suggestion:** One saved enum: notAsked, allowed, declined, passed to the route as it is. Make the composer error an enum so the "uploads are off" card can be cleared by case.

### F6-26 · macOS permission rows

**Fragile** · MacPermissionState · flag-cluster, view-state, distributed

For each permission: on, off, off after "Turn on…", or unknown.

**Kept in**

- `granted` (`MacPermissionRows.swift:212`): what macOS says; missing means unknown
- `asked` (`MacPermissionRows.swift:214`): Turn on… was pressed
- `isVisible` (`MacPermissionRows.swift:247`): the window can be seen, so check again

**States**

- On: granted true
- Off: granted false, not asked
- Off, next step shown: granted false and asked
- Unknown: no entry: Automation while Messages is closed

**Moves**

- Off → Off, next step shown: Turn on… (`MacPermissionRows.swift:229`)
- any → On: Enigma or another app comes to the front and macOS says yes (`MacPermissionRows.swift:226`)
- any → Off: the same check says no (`MacPermissionRows.swift:226`)
- Unknown → On: the Automation question is answered (`MacPermissionRows.swift:138`)

**Wrong states that can happen**

- **Messages that the person opened is quit**
  - How: Whether Messages was open is noted before the question. If the person opens it while the question is on screen, it is still quit afterwards.
  - You would see: Messages closes once, right after the question. Rare.
  - Code: `MacPermissionRows.swift:124`, `MacPermissionRows.swift:133`, `MacPermissionRows.swift:135`, `MacPermissionRows.swift:136`

**Not settled by reading**

- Screen Recording is switched on but shows as off, and Turn on… switches it off again. The capture code knows "allowed, but Enigma must reopen" (SCS 125). The row has no such state: it knows only yes or no. If macOS still says no until a reopen, the row keeps Turn on…, and pressing it first runs a reset that removes the entry. To settle it, on a signed copy: turn Screen Recording on, choose Later, go back to Settings and press Turn on…. Effect if so: The person would lose the switch they just turned on and have to do it again. The row does say to choose Quit & Reopen.

**Why this rating:** The rows rest on a yes or no that cannot say "on after a reopen", though the app has a word for it elsewhere.

**Check:** Hand check on a signed copy.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testDeniedPermissionsReadAsActionNeeded - off; EnigmaTests/EnigmaSettingsTests.swift: testAMissingPermissionCanBeTurnedOnWhereItMatters - Turn on…; EnigmaTests/EnigmaSettingsTests.swift: testTurningOnAutomationKeepsAWorkingPermission - Automation; EnigmaTests/EnigmaSettingsTests.swift: testEachPermissionResetsItsOwnService - the reset

**Suggestion:** enum State { on, off, waiting(nextStep), needsReopen, unknown } per permission. After Turn on… for Screen Recording, offer Quit & Reopen instead of a second reset.

### F6-04 · Claude Code install and sign-in in Terminal

**Tidy** · CloudSettingsModel · flag-cluster, task-handle, timing

Enigma opens a Terminal script and asks Claude Code every two seconds whether the sign-in is done.

**Kept in**

- `isWaitingForClaudeCodeSignIn` (`CloudSettingsModel.swift:104`): waiting for Terminal
- `isInstallingClaudeCode` (`CloudSettingsModel.swift:112`): the script also installs
- `claudeCodeSignInTask` (`CloudSettingsModel.swift:127`): the wait, to cancel it
- `claudeCodeError` (`CloudSettingsModel.swift:105`): how the last attempt failed
- `isClaudeCodeAvailable` (`CloudSettingsModel.swift:103`): the install finished

**States**

- Idle: isWaitingForClaudeCodeSignIn false
- Waiting for the install: waiting true, installing true
- Waiting for the sign-in: waiting true, installing false
- Failed or timed out: waiting false, claudeCodeError set

**Moves**

- Idle → Waiting for the sign-in: Sign in (`CloudSettingsModel.swift:556`)
- Idle → Waiting for the install: Install (`CloudSettingsModel.swift:557`)
- Idle → Failed or timed out: Terminal could not be opened (`CloudSettingsModel.swift:548`)
- any → Idle: an account appears (`CloudSettingsModel.swift:570`)
- any → Failed or timed out: the login has no subscription (`CloudSettingsModel.swift:577`)
- any → Failed or timed out: the attempts run out (`CloudSettingsModel.swift:583`)
- any → Idle: Cancel (`CloudSettingsModel.swift:589`)

**Wrong states that can happen**

- **Cancelled, yet Claude becomes the provider in use**
  - How: There is no cancellation check between a successful answer and choosing the provider. The Cancel press has to land in the moment between the answer arriving and Enigma acting on it, since a cancelled question fails by itself.
  - You would see: Claude is selected although Cancel was pressed. Very unlikely, and easy to change back.
  - Code: `CloudSettingsModel.swift:566`, `CloudSettingsModel.swift:570`, `CloudSettingsModel.swift:573`, `CloudSettingsModel.swift:589`

**Checked and ruled out**

- Installing without waiting: Both flags are set together and cleared together.

**Why this rating:** Small and in one function. The two flags are always set and cleared together, so one value would say the same.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testSignInOpensTerminalScriptAndSelectsClaudeOnceStatusReportsLogin - the sign-in path; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testInstallRunsTheOfficialInstallerThenWaitsForSignIn - the install path; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testCancellingTheInstallWaitStopsWaitingAndTerminalFailureIsReported - cancel and failure; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testSigningInWithConsoleBillingSaysSoInsteadOfWaiting - no subscription

**Suggestion:** enum TerminalStep { idle, installing, signingIn, failed(String) }, plus a cancellation check after the account answer.

### F6-09 · Daily check of the free models

**Tidy** · CloudSettingsModel and FreeModelCatalog · persisted, timing, distributed

Once a day Enigma tries the newest Gemini version of each line and uses it while it answers quickly.

**Kept in**

- `quick` (`FreeModels.swift:27`): by line, the newest version that was quick
- `freeModelsBefore` (`CloudPreferencesStore.swift:176`): what to go back to
- `freeModelsChecked` (`CloudPreferencesStore.swift:31`): when the check last started

**States**

- Not checked today: no recent date
- Checking: date saved, waiting for the answers
- Newer version in use: quick holds it, freeModelsBefore holds the old one
- Gone back: quick empty for the line, the earlier choice saved again

**Moves**

- Not checked today → Checking: the daily refresh (`CloudSettingsModel.swift:316`)
- Checking → Newer version in use: it starts answering in time (`CloudSettingsModel.swift:322`)
- Checking → Gone back: the version in use is too slow or gone (`CloudSettingsModel.swift:324`)
- Newer version in use → Gone back: the saved choice is put back (`CloudSettingsModel.swift:331`)

**Wrong states that can happen**

- **The model in use is no longer offered, for a few seconds**
  - How: The first line drops its version (329) and then the loop waits for the second line (321). The model on screen changes only after the loop (340).
  - You would see: A message sent in those seconds, at most once a day, fails with "this model cannot be used". Sending it again works.
  - Code: `CloudSettingsModel.swift:329`, `CloudSettingsModel.swift:321`, `CloudSettingsModel.swift:340`, `FreeModelPool.swift:69`, `FreeModelPool.swift:70`
- **Checked today, though the check never finished**
  - How: The date is saved before the check, on purpose: a check costs one of a few free requests.
  - You would see: A newer model is picked up a day later.
  - Code: `CloudSettingsModel.swift:316`, `CloudPreferencesStore.swift:182`

**Why this rating:** Small, runs once a day, and the wrong moment lasts seconds.

**Tests today:** EnigmaTests/FreeModelsTests.swift: testANewerFreeModelIsUsedWhileItAnswersQuickly - moving and going back; EnigmaTests/FreeModelsTests.swift: testAQuickAnswerIsTextInTime - what counts as quick; EnigmaTests/SubscriptionModelRefreshTests.swift: testProvidersWithAKeyRefreshAndThenFreeModelsAreChecked - when it runs

**Suggestion:** Work out both lines first, then save quick, the choices and the shown model together with no wait in between.

### F6-10 · Model menu: the other providers' lists

**Tidy** · CloudSettingsModel · distributed, flag-cluster

The model menu keeps the last lists of connected providers that are not in use.

**Kept in**

- `otherModels` (`CloudSettingsModel.swift:92`): the lists
- `hasCheckedOtherAccounts` (`CloudSettingsModel.swift:93`): the unchecked plans were asked once

**States**

- Not read: otherModels empty
- Read, plans not asked: lists set, hasCheckedOtherAccounts false
- Read, plans asked: lists set, hasCheckedOtherAccounts true

**Moves**

- Not read → Read, plans not asked: the menu opens (`CloudSettingsModel.swift:270`)
- Read, plans not asked → Read, plans asked: signed-in plans are checked once (`CloudSettingsModel.swift:272`)
- any → Read, plans asked: a model of another provider is picked (`CloudSettingsModel.swift:241`)

**Wrong states that can happen**

- **Models of a signed-out provider are offered**
  - How: For a provider not in use, the menu shows the kept list without asking whether it is still connected, and signing out does not touch it.
  - You would see: The old models show for a moment when the menu opens, until its reload finishes.
  - Code: `CloudSettingsModel.swift:253`, `CloudSettingsModel.swift:693`, `AppShellView.swift:576`, `CloudSettingsModel.swift:270`

**Why this rating:** One small cache that heals itself each time the menu opens.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testThePickerListsEveryConnectedProvidersSavedModels - the lists

**Suggestion:** Ask hasCloudAccess for these providers in pickerModels too, as it already does for the one in use.

### F6-19 · One Claude Code reply

**Tidy** · ClaudeCodeSubscriptionClient.reply · flag-cluster, parser-mode

Reads Claude Code's output: text, retries, its tool list, searches and the end.

**Kept in**

- `process` (`CloudToolCalling.swift:825`): the running program
- `completed` (`CloudToolCalling.swift:853`): the result arrived
- `streamedText` (`CloudToolCalling.swift:854`): some text was streamed
- `reconnecting` (`CloudToolCalling.swift:855`): Claude Code is trying again
- `step` (`CloudToolCalling.swift:857`): the current paragraph
- `toolsChecked` (`CloudToolCalling.swift:860`): WebSearch is known to be offered
- `heldText` (`CloudToolCalling.swift:861`): text waiting for that check
- `discoveredSources` (`NativeWebSearch.swift:124`): pages found
- `answer` (`NativeWebSearch.swift:125`): the text, for its links
- `searched` (`NativeWebSearch.swift:127`): a search returned

**States**

- Checking its tools: toolsChecked false
- Thinking or searching: nothing streamed yet
- Writing: streamedText true
- Reconnecting: reconnecting true
- Finished: completed true
- Failed: an error ends the stream

**Moves**

- Checking its tools → Thinking or searching: the tool list has WebSearch (`CloudToolCalling.swift:891`)
- Checking its tools → Failed: it has none; the turn runs again with Enigma search (`CloudToolCalling.swift:889`)
- any → Reconnecting: a retry is reported (`CloudToolCalling.swift:880`)
- Reconnecting → Writing: text comes again (`CloudToolCalling.swift:877`)
- any → Finished: the result arrives (`CloudToolCalling.swift:913`)
- any → Failed: it reports an error (`CloudToolCalling.swift:916`)
- any → Failed: the program ends without a result (`CloudToolCalling.swift:925`)

**Wrong states that can happen**

- **Held text is lost**
  - How: If the program dies before its tool list, the held text is dropped with the error.
  - You would see: None in practice: the tool list comes before any text.
  - Code: `CloudToolCalling.swift:861`, `CloudToolCalling.swift:864`, `CloudToolCalling.swift:923`

**Checked and ruled out**

- The phase says "reconnecting" while text is written: The first text or response start clears it.

**Why this rating:** It works and is well tested. But six local flags are kept by hand here and again in the Codex client, so a fix to one is easily missed in the other.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testReconnectingEndsBeforeTheModelsNextThinking - reconnecting; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testClaudeCodeTextWithoutInitToolsIsReleasedAtTheResult - held text; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testPlainChatThatEndsWithoutAResultReportsHowItEnded - no result; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testTextAroundAToolCallIsSeparateParagraphsAndARetryShows - paragraphs; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testClaudeCodeFailureAfterSearchKeepsSources - failure after a search

**Suggestion:** A small shared value for both plan clients that holds reconnecting, the paragraph and the sources, with methods for text, retry and response start.

### F6-20 · The provider's own web search: allowed, unavailable, area declined

**Tidy** · ProviderSearchAccess · distributed, optional-as-state

Remembers which models cannot search and which chats said no to sharing the area.

**Kept in**

- `nativeWebSearchAvailability` (`ProviderSearchAccess.swift:10`): models whose search failed this run
- `declinedLocations` (`ProviderSearchAccess.swift:13`): chat and provider pairs that said no
- `unavailable` (`NativeWebSearch.swift:110`): the pairs behind the first

**States**

- May search: not in unavailable
- Search unavailable: in unavailable until relaunch
- Area not asked: not in declinedLocations
- Area declined: in declinedLocations

**Moves**

- May search → Search unavailable: the provider says the model cannot search (`ProviderSearchAccess.swift:93`)
- Area not asked → Area declined: Don't allow (`ProviderSearchAccess.swift:51`)
- Area declined → Area not asked: a later Allow (`ProviderSearchAccess.swift:51`)

**Checked and ruled out**

- "Declined" saved although the person never answered: authorize also returns false when another card is open or this was already declined in the turn. The area is asked for before the turn starts its tools, after the search card has been answered, so no other card is open. Stop throws before the answer is saved.

**Why this rating:** Two unrelated memories, both small. "Not allowed" and "could not ask" share one false, which is safe only because of when it is called.

**Tests today:** EnigmaTests/ProviderSearchAccessTests.swift: testADeclinedAreaStaysDeclinedInTheChat - declined; EnigmaTests/ProviderSearchAccessTests.swift: testAllowingLaterClearsTheDecline - allowed later; EnigmaTests/ProviderSearchAccessTests.swift: testStopWhileAskingForTheAreaDeclinesNothing - stop; EnigmaTests/ProviderSearchAccessTests.swift: testADeclineIsForOneProvider - per provider; EnigmaTests/ProviderSearchAccessTests.swift: testAModelMarkedUnavailableMayNotSearch - unavailable

**Suggestion:** Let authorize return allowed, declined or notAsked, and save only a real "declined".

### F6-28 · Typing a model ID by hand

**Tidy** · CloudModelRows · view-state

The field's own text, against the model in use.

**Kept in**

- `typedModelID` (`CloudSettingsPage.swift:42`): the text in the field
- `preferredModelID` (`CloudSettingsModel.swift:52`): the model it is copied from

**States**

- Same as the model in use: texts equal
- Half typed: texts differ

**Moves**

- Same as the model in use → Half typed: typing (`CloudSettingsPage.swift:99`)
- Half typed → Same as the model in use: Return, or leaving the field (`CloudSettingsPage.swift:68`)
- Half typed → Same as the model in use: the model changes elsewhere (`CloudSettingsPage.swift:102`)

**Wrong states that can happen**

- **Half-typed text is wiped**
  - How: Any change of the model in use copies it into the field, also one made in the background, such as a move to a newer version or a free-model switch.
  - You would see: The text being typed is replaced. Rare, since the change must come during typing.
  - Code: `CloudSettingsPage.swift:102`, `CloudSettingsModel.swift:209`, `CloudSettingsModel.swift:775`, `CloudSettingsModel.swift:773`

**Why this rating:** One text field, and only what was being typed is lost.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testAnIDTypedForAnotherAccountIsLeftOut - another account; EnigmaTests/CloudModelSelectionTests.swift: testManualSelectionFeedbackAndPersistenceAreIndependentOfDiscovery - saving

**Suggestion:** Copy the model into the field only while the field is not being edited.

### F6-11 · Saved model lists

**Leave as is** · CloudModelCatalog (actor) · generation-token, persisted

The lists on disk, with a counter per provider so an overtaken fetch is not saved.

**Kept in**

- `generations` (`CloudModelCatalog.swift:25`): counts every save and delete per provider
- `listed` (`CloudDomain.swift:136`): a copy of Codex's list for code outside the actor

**States**

- None: no entry
- Fresh: entry younger than the limit
- Old: entry past the limit, used only when a refresh fails
- Fetch under way: a caller holds the counter it started with

**Moves**

- None → Fetch under way: models(for:) (`CloudModelCatalog.swift:77`)
- Fetch under way → Fresh: the counter is unchanged (`CloudModelCatalog.swift:117`)
- Fetch under way → None: overtaken: the fetched list is dropped (`CloudModelCatalog.swift:113`)
- any → None: sign-out or key change (`CloudModelCatalog.swift:134`)

**Checked and ruled out**

- A stale list saved over a newer one or after sign-out: The counter is compared inside the actor, with no wait between the comparison and the save.

**Why this rating:** A clear counter, in one actor, with tests for both races.

**Tests today:** EnigmaTests/SubscriptionModelRefreshTests.swift: testAnOlderRefreshFinishingLastDoesNotReplaceANewerList - two fetches; EnigmaTests/SubscriptionModelRefreshTests.swift: testASignOutDuringARefreshIsNotUndone - sign-out; EnigmaTests/CloudModelSelectionTests.swift: testAFetchedListSurvivesACacheThatCannotBeWritten - a full disk

**Suggestion:** Keep it. It would help callers if an overtaken fetch returned "overtaken" instead of the current cache, which can be empty (see F6-01 and F6-06).

### F6-12 · Free model limits

**Leave as is** · FreeModelUsage · timing, optional-as-state

When each free model that ran out comes back.

**Kept in**

- `resets` (`FreeModels.swift:86`): model ID to the time it comes back

**States**

- Available: no entry, or its time has passed
- Out: entry in the future

**Moves**

- Available → Out: Google says the daily limit is reached (`FreeModels.swift:90`)
- Out → Available: the time passes (`FreeModels.swift:99`)
- Out → Available: the Gemini key changes (`FreeModels.swift:95`)

**Wrong states that can happen**

- **A new key's model marked as used up by the old key**
  - How: A request sent with the old key can report its limit after the key change emptied the list.
  - You would see: The new key skips that model until the old reset time or a relaunch. Needs a key change during a request.
  - Code: `FreeModelPool.swift:96`, `FreeModelPool.swift:106`, `CloudSettingsModel.swift:731`, `FreeModels.swift:90`

**Why this rating:** One dictionary behind one lock, with the time as the state. The one wrong case needs a key change in the middle of a request.

**Tests today:** EnigmaTests/FreeModelsTests.swift: testExhaustionExpiresAtResetTime - coming back; EnigmaTests/FreeModelsTests.swift: testExhaustionWithoutResetTimeLastsAnHour - no time given; EnigmaTests/FreeModelsTests.swift: testAllOutReportsTheEarliestResetUntilItPasses - all out

**Suggestion:** Keep it.

### F6-14 · One streaming request, with retries

**Leave as is** · CloudToolLoop.streamPost and post · flag-cluster, optional-as-state, timing

Sends a request and tries again after a brief failure, but only while nothing has arrived.

**Kept in**

- `attempt` (`CloudToolCalling.swift:174`): how many tries
- `hasStarted` (`CloudToolCalling.swift:175`): an event reached the reply
- `hasResponse` (`CloudToolCalling.swift:175`): the server answered
- `response` (`CloudToolCalling.swift:210`): the status line, once it is in
- `errorData` (`CloudToolCalling.swift:211`): the body of a refusal
- `task` (`CloudNetworking.swift:122`): the network task, to know whether anything was sent

**States**

- Waiting for an answer: response nil
- Refused, reading why: response not 2xx
- Streaming: hasStarted true
- Waiting to try again: asleep between attempts
- Ended: stream finished or failed

**Moves**

- Waiting for an answer → Streaming: the first event (`CloudToolCalling.swift:178`)
- Waiting for an answer → Refused, reading why: a status that is not 2xx (`CloudToolCalling.swift:222`)
- Refused, reading why → Waiting to try again: a brief failure, nothing shown yet (`CloudToolCalling.swift:188`)
- Waiting to try again → Waiting for an answer: the wait ends (`CloudToolCalling.swift:177`)
- any → Ended: no retry left, or something was shown (`CloudToolCalling.swift:186`)

**Checked and ruled out**

- A reply started twice: A retry needs hasStarted to be false.
- Data before the status: It fails as an invalid response.

**Why this rating:** Local variables in two short functions, each with a guard. Tests cover each way out.

**Tests today:** EnigmaTests/CloudToolStreamingTests.swift: testABriefFailureIsTriedAgain - retry; EnigmaTests/CloudToolStreamingTests.swift: testOtherFailuresAreNotTriedAgain - no retry; EnigmaTests/CloudToolStreamingTests.swift: testStoppingDuringTheWaitEndsAtOnce - stop while waiting

**Suggestion:** Keep it.

### F6-15 · Reading server-sent events

**Leave as is** · ServerSentEventParser · parser-mode

Turns bytes into events, whatever the chunks.

**Kept in**

- `buffer` (`ServerSentEvents.swift:9`): bytes of an unfinished line
- `eventName` (`ServerSentEvents.swift:10`): the name of the event being read
- `dataLines` (`ServerSentEvents.swift:11`): its data so far

**States**

- Between events: all empty
- Inside a line: buffer not empty
- Inside an event: dataLines or eventName set

**Moves**

- any → Inside a line: bytes without a line end (`ServerSentEvents.swift:14`)
- Inside a line → Inside an event: a data line ends (`ServerSentEvents.swift:59`)
- Inside an event → Between events: a blank line (`ServerSentEvents.swift:46`)
- any → Between events: the stream ends (`ServerSentEvents.swift:35`)

**Checked and ruled out**

- An event cut off by the end is used: The last event is dropped unless it is whole JSON or the end mark.

**Why this rating:** The usual form for this parser: small, and only its own functions touch it.

**Tests today:** EnigmaTests/CloudModeTests.swift: testSSEParserHandlesChunkBoundariesCommentsAndMultipleDataLines - chunks; EnigmaTests/CloudStreamingTransportTests.swift: testParserDropsAnEventCutOffByTheEnd - early end; EnigmaTests/CloudStreamingTransportTests.swift: testParserWaitsForSplitUnicodeAndBlankLineDelimiter - split text

**Suggestion:** Keep it.

### F6-16 · Building one step of a reply from its stream

**Leave as is** · OpenAIToolStreamAssembler, AnthropicToolStreamAssembler, GeminiToolStreamAssembler · parser-mode, flag-cluster, optional-as-state

Collects the text and tool calls of one model step. OpenAI, Anthropic and Gemini each have their own version.

**Kept in**

- `items` (`CloudToolStreaming.swift:22`): OpenAI: finished items
- `openCalls` (`CloudToolStreaming.swift:23`): OpenAI: calls begun, not finished
- `response` (`CloudToolStreaming.swift:25`): OpenAI: set at the end
- `blocks` (`CloudToolStreaming.swift:74`): Anthropic: blocks so far
- `partialJSON` (`CloudToolStreaming.swift:75`): Anthropic: call arguments so far
- `open` (`CloudToolStreaming.swift:76`): Anthropic: blocks begun, not stopped
- `hasBrokenCall` (`CloudToolStreaming.swift:78`): Anthropic: arguments that never became JSON
- `stopReason` (`CloudToolStreaming.swift:79`): Anthropic: why it ended
- `stopped` (`CloudToolStreaming.swift:80`): Anthropic: the end arrived
- `content` (`CloudToolStreaming.swift:151`): Gemini: the content so far
- `parts` (`CloudToolStreaming.swift:152`): Gemini: its parts
- `finishReason` (`CloudToolStreaming.swift:153`): Gemini: set at the end

**States**

- Receiving: no end mark yet
- Inside a call: openCalls, or open with partialJSON, not empty
- Ended: response, stopped or finishReason set
- Ended early by the provider: the end mark says length or refused
- Cut off: the stream stopped with no end mark

**Moves**

- Receiving → Inside a call: OpenAI adds a call (`CloudToolStreaming.swift:43`)
- Inside a call → Receiving: OpenAI finishes it (`CloudToolStreaming.swift:47`)
- Receiving → Inside a call: Anthropic starts a block (`CloudToolStreaming.swift:93`)
- Inside a call → Receiving: Anthropic stops the block (`CloudToolStreaming.swift:124`)
- any → Ended: OpenAI completes (`CloudToolStreaming.swift:50`)
- any → Ended: Anthropic stops the message (`CloudToolStreaming.swift:128`)
- any → Ended: Gemini gives a finish reason (`CloudToolStreaming.swift:179`)
- any → Cut off: finish() without an end mark (`CloudToolStreaming.swift:64`)

**Not settled by reading**

- One OpenAI call runs twice. Unlike Anthropic, a repeated "item done" for the same position is added again, and both copies would run. It needs OpenAI to repeat that event within one stream. OpenAI promising, or a recorded stream showing, that it never repeats would settle it. Effect if so: A tool such as a message card could be asked for twice. Sends still need their own approval.

**Checked and ruled out**

- A half-received call is run: Calls are handed out only by finish(). It fails without an end mark, and with an open or broken call, unless the provider ended early, and then no call runs.
- Anthropic events out of order are accepted: A piece or a stop for a block that is not open is refused, and so is a repeated start.

**Why this rating:** Each parser is one small value used by one step, and no call leaves it before the end is certain. Every provider has tests for early ends.

**Tests today:** EnigmaTests/CloudToolStreamingTests.swift: testStreamCutMidCallRunsNothing - cut inside a call; EnigmaTests/CloudToolStreamingTests.swift: testACallThatIsNeverFinishedRunsNothingEvenIfTheResponseCompletes - OpenAI open call; EnigmaTests/CloudToolStreamingTests.swift: testACallThatIsNeverStoppedRunsNothingEvenIfTheMessageStops - Anthropic open call; EnigmaTests/CloudToolStreamingTests.swift: testArgumentsThatNeverFormJSONRunNothing - broken arguments; EnigmaTests/CloudToolStreamingTests.swift: testStreamWithoutACompletionEventIsADroppedReply - OpenAI; EnigmaTests/CloudToolStreamingTests.swift: testStreamWithoutMessageStopIsADroppedReply - Anthropic; EnigmaTests/CloudToolStreamingTests.swift: testStreamWithoutAFinishReasonIsADroppedReply - Gemini; EnigmaTests/CloudToolStreamingTests.swift: testEveryEndingOnEveryAPIWithAndWithoutTools - all endings

**Suggestion:** Keep the form. For safety, refuse a second finished item with the same position in the OpenAI version, as the Anthropic version does.

### F6-17 · Tool loop: steps of one reply

**Leave as is** · CloudToolLoop.run · flag-cluster, call-order

Runs model steps and tool calls until a step makes no call.

**Kept in**

- `emittedText` (`CloudToolCalling.swift:67`): some text is on screen
- `offersTools` (`CloudToolCalling.swift:70`): this step may call tools
- `started` (`CloudToolCalling.swift:115`): this step has shown text
- `heldWhitespace` (`CloudToolCalling.swift:116`): spaces held back until more text comes
- `earlier` (`CloudToolCalling.swift:306`): search results that may be shortened
- `latest` (`CloudToolCalling.swift:307`): the newest results, kept whole

**States**

- First step: index 0
- Later step: index above 0, tools offered
- Answer only: offersTools false
- Running calls: inside the call loop
- Ended: a step without calls, or an early end

**Moves**

- First step → Running calls: the step makes calls (`CloudToolCalling.swift:94`)
- Running calls → Later step: the results are delivered (`CloudToolCalling.swift:106`)
- Later step → Answer only: no room left (`CloudToolCalling.swift:73`)
- Later step → Answer only: the last step (`CloudToolCalling.swift:76`)
- any → Ended: no calls, or cut off (`CloudToolCalling.swift:90`)
- Answer only → Ended: it calls a tool anyway (`CloudToolCalling.swift:92`)

**Checked and ruled out**

- Calls of a cut-off step are run: An early end returns before the calls.
- The wrong search result is shortened: delivered() must be called before the results are added to the request. All three providers do so.

**Why this rating:** A plain loop with local variables. The one order rule is kept in all three places.

**Tests today:** EnigmaTests/ToolStepBudgetTests.swift: testAnswersWithoutToolsWhenShrinkingIsNotEnough - the answer-only step; EnigmaTests/CloudToolStreamingTests.swift: testEventsArriveInOrder - the order; EnigmaTests/CloudToolStreamingTests.swift: testAnEarlyEndAfterToolsKeepsWhatTheReplySaid - early end

**Suggestion:** Keep it.

### F6-18 · Codex tool turn: stop, and one call at a time

**Leave as is** · CodexToolMode.Stop and CodexToolMode.Calls · optional-as-state, task-handle

Remembers the first thing that ends the turn, and queues calls so only one card is open.

**Kept in**

- `recorded` (`CloudToolCalling.swift:666`): the first stop, restart or limit
- `last` (`CloudToolCalling.swift:681`): the call that the next one waits for

**States**

- Running: recorded nil
- Call under way: last is unfinished
- Stopped: recorded holds a permission stop or the step limit
- Restart: recorded holds ProviderSearchRestart

**Moves**

- Running → Call under way: Codex asks for a tool (`CloudToolCalling.swift:688`)
- Call under way → Stopped: a permission stop (`CloudToolCalling.swift:715`)
- Call under way → Restart: message text was held back (`CloudToolCalling.swift:716`)
- Call under way → Stopped: too many calls (`CloudToolCalling.swift:707`)

**Checked and ruled out**

- A call runs after the turn was stopped: Each call checks for a stop first, and calls run one at a time.
- A later stop replaces the first: Only the first is kept.

**Why this rating:** Two very small types, each with one job. The three meanings of the stored error are read through named properties.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testCodexMessagesStopStillInterruptsTheTurn - stop; EnigmaTests/CodexSubscriptionTests.swift: testCodexRestartDeliversNothing - restart; EnigmaTests/CodexSubscriptionTests.swift: testAppServerAnswersMoreThan256CallsInATurnAndRunsAReplayOnce - many calls

**Suggestion:** Keep it.

### F6-21 · Network connection: open or closed

**Leave as is** · URLSessionCloudTransport · optional-as-state

close() ends every request and refuses new ones.

**Kept in**

- `running` (`CloudNetworking.swift:11`): the requests under way; nil once closed

**States**

- Open: a dictionary, maybe empty
- Closed: nil

**Moves**

- Open → Closed: close() (`CloudNetworking.swift:24`)

**Checked and ruled out**

- A request starts on a closed session and quits the app: Registering a request and closing use the same lock. A request that finds nil is cancelled first.

**Why this rating:** One optional behind one lock, with a comment and tests.

**Tests today:** EnigmaTests/CloudToolStreamingTests.swift: testAClosedTransportRefusesARequestInsteadOfCrashing - closed; EnigmaTests/CloudToolStreamingTests.swift: testClosingEndsEveryRequestHoweverRecent - closing; EnigmaTests/CloudToolStreamingTests.swift: testATransportThatOwnsItsSessionEndsItWhenItGoes - the end

**Suggestion:** Keep it.

### F6-24 · Screen capture service

**Leave as is** · ScreenCaptureService · flag-cluster, call-order, continuation

One capture at a time, with permission checked before the windows hide.

**Kept in**

- `isCapturing` (`ScreenCaptureService.swift:46`): a capture is running
- `hasPreparedCapture` (`ScreenCaptureService.swift:47`): permission was just checked

**States**

- Idle: both false
- Prepared: hasPreparedCapture true
- Capturing: isCapturing true

**Moves**

- Idle → Prepared: prepareForCapture() (`ScreenCaptureService.swift:54`)
- Prepared → Capturing: capture() or captureDesktop() (`ScreenCaptureService.swift:65`)
- Capturing → Idle: it ends (`ScreenCaptureService.swift:66`)

**Checked and ruled out**

- Prepared, and never captured: The one caller prepares and captures in the same function, with no wait between.

**Why this rating:** Private, small and used from one function. Capture works without prepare too.

**Tests today:** EnigmaTests/ScreenCaptureTests.swift: testDesktopCaptureWaitsForPanelAndPreflightsPermission - prepare; EnigmaTests/ScreenCaptureTests.swift: testPermissionDeniedAndGrantedButRestartRequired - permission; EnigmaTests/ScreenCaptureTests.swift: testNoFileMeansCancellationAndFailureDeletesFile - Escape

**Suggestion:** Keep it.

### F6-27 · Permission cleanup after an update signed differently

**Leave as is** · PermissionUpdateCleanup · persisted

Once per signer, clears old entries that do not work.

**Kept in**

- `signerKey` (`MacPermissionRows.swift:161`): the signer the cleanup last ran for

**States**

- Not run for this signer: saved signer differs
- Done: saved signer matches

**Moves**

- Not run for this signer → Done: the first launch after the update (`MacPermissionRows.swift:168`)

**Wrong states that can happen**

- **Marked as done with old entries left**
  - How: The signer is saved before the entries are cleared. Quitting in between leaves some.
  - You would see: Almost none: Turn on… clears the entry again by itself.
  - Code: `MacPermissionRows.swift:168`, `MacPermissionRows.swift:173`, `MacPermissionRows.swift:70`

**Why this rating:** One saved value, and the gap repairs itself. Saving it first also avoids clearing twice.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testUpdateCleanupClearsOnlyStalePermissionsOncePerSigner - once per signer

**Suggestion:** Keep it.
