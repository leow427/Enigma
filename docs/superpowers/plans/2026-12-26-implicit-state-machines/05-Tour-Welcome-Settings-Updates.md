# Tour, welcome, character, settings, updates, bug reports

19 state machines: 4 with a bug, 3 fragile, 5 to tidy, 7 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F5-02](#f5-02--restarting-enigma-and-what-that-would-lose) Restarting Enigma, and what that would lose (bug)
- [F5-05](#f5-05--first-run-setup-and-replay) First-run setup and Replay (bug)
- [F5-07](#f5-07--the-guided-tour-stop-step-and-beat) The guided tour: stop, step and beat (bug)
- [F5-21](#f5-21--sending-a-bug-report) Sending a bug report (bug)
- [F5-03](#f5-03--moving-enigma-to-applications) Moving Enigma to Applications (fragile)
- [F5-09](#f5-09--window-size-and-side-strip-for-setup-and-the-tour) Window size and side strip for setup and the tour (fragile)
- [F5-10](#f5-10--the-selection-stop-across-two-windows) The selection stop across two windows (fragile)
- [F5-14](#f5-14--where-the-character-is-and-its-moves) Where the character is, and its moves (fragile)
- [F5-01](#f5-01--update-offer) Update offer (tidy)
- [F5-11](#f5-11--one-tour-stop-opened-from-help) One tour stop opened from Help (tidy)
- [F5-12](#f5-12--permission-buttons-on-the-tours-card) Permission buttons on the tour's card (tidy)
- [F5-16](#f5-16--changing-the-characters-outfit) Changing the character's outfit (tidy)
- [F5-17](#f5-17--how-the-character-moves-still-falling-dragged-thrown) How the character moves: still, falling, dragged, thrown (tidy)
- [F5-20](#f5-20--landing-on-a-found-setting) Landing on a found setting (tidy)
- [F5-04](#f5-04--keeping-one-copy-running) Keeping one copy running (leave as is)
- [F5-06](#f5-06--setups-model-step) Setup's model step (leave as is)
- [F5-08](#f5-08--the-tour-invite) The tour invite (leave as is)
- [F5-13](#f5-13--whats-new) What's new (leave as is)
- [F5-15](#f5-15--how-often-the-character-redraws) How often the character redraws (leave as is)
- [F5-18](#f5-18--idle-rest-and-lobe-changes) Idle rest and lobe changes (leave as is)
- [F5-19](#f5-19--setups-typing-example) Setup's typing example (leave as is)

### F5-02 · Restarting Enigma, and what that would lose

**Bug** · AppUpdater, SpotlightPanelController, AppShellView, AppRelaunch · distributed, derived-ladder

Four places can restart Enigma: the top bar, the menu bar, the Screen Recording card and the tour. Each decides for itself whether to ask first. "Unfinished work" is worked out from flags in several objects, and one of those flags (an open message editor) is added at only one of the four places.

**Kept in**

- `isReplying` (`AppUpdater.swift:27`): a reply is being written
- `isInstallingModel` (`AppUpdater.swift:28`): a model download or install is running
- `isTemporaryChat` (`AppUpdater.swift:29`): a temporary chat with messages is open
- `hasUnsentMessage` (`AppUpdater.swift:30`): draft, set-aside draft or queue
- `confirmsRestart` (`AppUpdater.swift:86`): closure set at launch that asks
- `unfinishedWork` (`SpotlightPanelController.swift:227`): builds the list for updates
- `isEditingMessage` (`AppShellView.swift:46`): a sent message is open in its editor; known only to the window
- `bugReportDraft` (`ApplicationDelegate.swift:13`): unsent bug report, kept only in memory

**States**

- Nothing to lose: UnfinishedWork().losses == nil
- Something to lose, asked: confirmsRestart shows the alert
- Something to lose, not asked: asks: false, or work the list does not count
- Restarting: NSApp.terminate, or Sparkle's block

**Moves**

- Something to lose, asked → Restarting: Restart in the alert (`AppUpdater.swift:124`)
- Nothing to lose → Restarting: confirmsRestart returns true at once (`AppUpdater.swift:51`)
- Something to lose, asked → Restarting: Reopen on the Screen Recording card, which does count an open editor (`AppShellView.swift:183`)
- Something to lose, not asked → Restarting: Restart now in the tour (`GuidedTour.swift:1063`)
- Something to lose, not asked → Restarting: the tour lets a waiting update do it, without asking (`GuidedTour.swift:574`)

**Wrong states that can happen**

- **A model is downloading and the tour restarts Enigma without asking**
  - How: Steps: in setup press Install model (WelcomeSetupView 298). Continue is offered during the download (237-238). Press Show me around (248). At the permissions stop press Turn on… for Screen Recording (GuidedTour 1067), then Restart now (1063). AppRelaunch.restart asks nothing (573-574) and quits (585). No guard looks at the download. Nothing restarts it at the next launch.
  - You would see: The download stops with no warning. Setup's last page had said "Your model is still downloading. You can chat as soon as it's ready." After the restart the tour goes on, but no model ever arrives until Install is pressed again. The part already downloaded is kept for a week.
  - Code: `WelcomeSetupView.swift:298`, `WelcomeSetupView.swift:237`, `WelcomeSetup.swift:155`, `WelcomeSetupView.swift:248`, `GuidedTour.swift:1067`, `GuidedTour.swift:1063`, `GuidedTour.swift:574`, `GuidedTour.swift:585`, `LocalModelManifest.swift:272`
- **A sent message is open in its editor and "Restart to update" does not ask**
  - How: Steps: press the pencil on a sent message and change it (EnigmaMessageList 332; the text lives only in that view). With an update ready, press Restart to update in the top bar (AppShellView 1011) or the menu bar (MenuBarController 173). That asks unfinishedWork() (ApplicationDelegate 122), which counts drafts, queue, reply, download and temporary chat (SpotlightPanelController 145-147) but not the editor. The Screen Recording card adds it by hand (AppShellView 182), so it was meant to count.
  - You would see: Enigma restarts at once and the edited text is gone.
  - Code: `EnigmaMessageList.swift:332`, `EnigmaMessageList.swift:352`, `AppShellView.swift:1513`, `AppShellView.swift:1011`, `MenuBarController.swift:173`, `ApplicationDelegate.swift:122`, `SpotlightPanelController.swift:145`, `SpotlightPanelController.swift:147`, `AppShellView.swift:182`
- **A half-written bug report is open and an update restart does not ask**
  - How: The draft is kept only in the app delegate's memory and UnfinishedWork has no field for it. The docs do say it is kept only until Enigma quits, so this is minor.
  - You would see: The typed report is gone after the restart.
  - Code: `ApplicationDelegate.swift:13`, `ApplicationDelegate.swift:122`, `SpotlightPanelController.swift:145`

**Not settled by reading**

- Reopen helper is waiting but Enigma did not quit. The helper starts before terminate. If macOS refuses to quit because a sheet is open, the helper keeps waiting. Settle by running a signed build with a sheet open; from the tour and the card no sheet should be up. Effect if so: Enigma would reopen by itself after the next ordinary quit.

**Why this rating:** Two everyday paths lose work that the other restart paths ask about. The rule exists, but each caller has to remember it.

**Check:** GuidedTour 1063 and 573-574 restart with no question; SpotlightPanelController 145-147 counts drafts and the queue but not an open message editor, which AppShellView 182 adds by hand for one card only. Loses a download's progress in the tour, or an edit.

**Tests today:** EnigmaTests/AppUpdaterTests.swift: testOnlyWorkThatWouldBeLostIsNamed - drafts and set-aside drafts; EnigmaTests/AppUpdaterTests.swift: testAReplyATemporaryChatAndAQueuedMessageAreAskedAbout - reply, temporary chat, queue; EnigmaTests/AppUpdaterTests.swift: testAModelBeingInstalledIsAskedAboutAndACheckIsNot - model work; EnigmaTests/AppUpdaterTests.swift: testTheToursRestartLeavesADownloadedUpdateToSparkle - the tour restart, not what it loses

**Suggestion:** One restart(reason:) that always builds UnfinishedWork in one place, with isEditingMessage in it. For the tour, leave out its own demo chat (it is a temporary chat, so it would always ask) but keep the download.

### F5-05 · First-run setup and Replay

**Bug** · WelcomeSetup · persisted, flag-cluster, leaky-enum

Whether setup is on screen and at which step, with two saved keys that decide the next launch. Step is an enum, but "showing", "started" and "finished before" are separate flags. The tour is a second full-window flow with its own state, and nothing stops both being on.

**Kept in**

- `completedKey` (`WelcomeSetup.swift:8`): saved: setup is done
- `progressKey` (`WelcomeSetup.swift:9`): saved: the step to resume at
- `isPresented` (`WelcomeSetup.swift:11`): setup covers the window
- `step` (`WelcomeSetup.swift:12`): the step; saved only while presented
- `started` (`WelcomeSetup.swift:16`): start() runs once a launch
- `wasCompletedBeforeLaunch` (`WelcomeSetup.swift:18`): gates the tour invite
- `stop` (`GuidedTour.swift:37`): the tour's stop, which can be set at the same time

**States**

- Fresh: neither key saved
- Halfway: progress saved, completed not
- Done: completed saved, no progress
- Showing: isPresented true
- Replaying: isPresented true, completed saved
- Replay left halfway: completed and progress both saved

**Moves**

- Fresh → Showing: first launch (`WelcomeSetup.swift:40`)
- Halfway → Showing: next launch resumes at the saved step (`WelcomeSetup.swift:41`)
- Fresh → Done: an existing user is marked as done (`WelcomeSetup.swift:36`)
- Showing → Done: Skip the tour or Show me around (`WelcomeSetup.swift:51`)
- Done → Replaying: Replay in Settings (`WelcomeSetup.swift:46`)
- Replaying → Replay left halfway: quit during Replay; the step was saved (`WelcomeSetup.swift:13`)
- Replay left halfway → Done: next launch ignores the step (`WelcomeSetup.swift:32`)

**Wrong states that can happen**

- **Setup and the tour both on (isPresented true, GuidedTour.stop set)**
  - How: Steps: run the tour. Open Settings from the menu bar (ApplicationDelegate 175-178 has no tour check). Press Replay; it is off only while a model is busy (SettingsPages 72). replayWelcomeSetup shows setup and leaves the tour running (168-172). The tour's own last card tells people to do this (GuidedTour 632). The window size follows the tour first (SpotlightPanelController 325).
  - You would see: On the last card, setup opens beside an empty strip, and Skip the tour brings the old tour card back. At the permissions stop the window stays a narrow card, so setup is cut off and hard to use. Show me around or ⌘N gets out.
  - Code: `ApplicationDelegate.swift:169`, `ApplicationDelegate.swift:171`, `SettingsPages.swift:72`, `GuidedTour.swift:632`, `SpotlightPanelController.swift:325`, `AppShellView.swift:472`, `AppShellView.swift:887`, `WelcomeSetupView.swift:246`, `AppShellView.swift:495`
- **completed and progress both saved**
  - How: Replay saves the step (46-47, 13); quitting then leaves both keys. start() looks at completed first (32).
  - You would see: Nothing: setup does not come back, and the leftover key is ignored.
  - Code: `WelcomeSetup.swift:46`, `WelcomeSetup.swift:47`, `WelcomeSetup.swift:13`, `WelcomeSetup.swift:32`

**Checked and ruled out**

- Halfway, with a model already installed, taken for an existing user: start() marks existing users only when no step was saved.
- The step is saved while setup is not showing: didSet checks isPresented, and every change of step comes from the setup view or replay().

**Why this rating:** Replay during the tour is a normal thing to press, since the tour itself suggests it, and it leaves two full-window flows on at once. It mostly looks wrong; it loses nothing.

**Check:** ApplicationDelegate 168-172 checks models and capture, not the tour. Display only.

**Tests today:** EnigmaTests/LocalModelSelectionTests.swift: testWelcomeResumesIncompleteSetupAndCompletionPersists - halfway and done; EnigmaTests/LocalModelSelectionTests.swift: testWelcomeMigrationAndReplayPreserveExistingPreferences - existing users and Replay; EnigmaTests/EnigmaWelcomeTests.swift: testSetupInterruptedBeforeTheUpdateResumesWithoutAnInvite - halfway across an update; EnigmaTests/EnigmaWelcomeTests.swift: testExistingUsersCountAsSetUpBeforeLaunch - existing users; EnigmaTests/EnigmaWelcomeTests.swift: testBackAndContinueStayWithinTheFourSteps - steps; EnigmaTests/AppCommandTests.swift: testWelcomeTemporarilyEnlargesPanelThroughTourWithoutSavingItsSize - setup then tour, never the other way round

**Suggestion:** End the tour in replayWelcomeSetup before replay(). Longer term, one enum Onboarding { case none, setup(Step), tour(Stop) } would make the overlap impossible.

### F5-07 · The guided tour: stop, step and beat

**Bug** · GuidedTour · leaky-enum, persisted, task-handle, timing, distributed

Stop and Beat are enums, but they hold only part of the state. The route, step number, two tasks, a press timer, a saved key, the window's demo chat and the "hidden since" clock hold the rest. A new-chat request from anywhere ends the tour.

**Kept in**

- `stop` (`GuidedTour.swift:37`): nil means no tour
- `route` (`GuidedTour.swift:39`): which stops this run goes through; not saved
- `stepIndex` (`GuidedTour.swift:40`): step inside the stop
- `beat` (`GuidedTour.swift:41`): typing, ready, playing or finished
- `draft` (`GuidedTour.swift:43`): what the tour types
- `resumed` (`GuidedTour.swift:51`): picked up after a restart
- `typing` (`GuidedTour.swift:63`): types the question
- `playing` (`GuidedTour.swift:64`): plays the selection and key presses
- `lastAdvance` (`GuidedTour.swift:65`): ignores a second press within 0.25 s
- `progressKey` (`GuidedTour.swift:14`): saved: the stop to resume at
- `tourReply` (`ChatViewModel.swift:57`): the scripted reply, in the chat
- `hiddenAt` (`SpotlightPanelController.swift:231`): when the window was hidden; decides whether showing it starts a new chat

**States**

- Off: stop nil, no saved key
- Typing: beat .typing, typing task running
- Waiting for Return: beat .ready
- Playing: beat .playing; what ends it is a task, a chat reply or a card, depending on the step
- Stop done: beat .finished
- Hidden at permissions: stop .permissions, window hidden, hiddenAt set
- Quit halfway: saved key present, no tour yet this launch

**Moves**

- Off → Typing: begin (`GuidedTour.swift:112`)
- Typing → Waiting for Return: typing ends (`GuidedTour.swift:330`)
- Waiting for Return → Playing: Return or Next (`GuidedTour.swift:202`)
- Playing → Stop done: stepFinished (`GuidedTour.swift:242`)
- Stop done → Typing: next stop (`GuidedTour.swift:247`)
- Playing → Waiting for Return: the approval came too soon to count (`GuidedTour.swift:235`)
- Waiting for Return → Hidden at permissions: Esc at the permissions stop (`SpotlightPanelController.swift:754`)
- Hidden at permissions → Waiting for Return: shown within five minutes (`SpotlightPanelController.swift:716`)
- Hidden at permissions → Off: shown after more than five minutes (`SpotlightPanelController.swift:711`)
- Quit halfway → Typing: next launch (`GuidedTour.swift:154`)
- Stop done → Off: Start chatting, End tour, Esc elsewhere, or ⌘N (`GuidedTour.swift:258`)

**Wrong states that can happen**

- **The person comes back to the permissions stop and the tour has ended itself**
  - How: Steps: take the tour. The selection stop leaves its demo chat open, with messages (GuidedTour 1109-1114). At the permissions stop press Esc: hide() keeps the tour on purpose (SpotlightPanelController 754) and sets hiddenAt (757). Come back after more than five minutes with ⌥⌃ or the menu bar. show() sees a used chat with nothing unsent (710, 180-181) and posts newChatRequested (711). The tour treats that as ⌘N and asks to finish (GuidedTour 80). finishGuidedTour ends it and deletes the saved stop (AppShellView 1411, GuidedTour 258). Nothing in show() checks the tour. The check at 397 is only about the compact panel.
  - You would see: After taking a while in System Settings, the person finds an empty chat. The permissions card and the last card are gone. The docs promise the same stop. Replay in Settings is the only way back.
  - Code: `GuidedTour.swift:1109`, `SpotlightPanelController.swift:754`, `SpotlightPanelController.swift:757`, `SpotlightPanelController.swift:710`, `SpotlightPanelController.swift:711`, `SpotlightPanelController.swift:181`, `GuidedTour.swift:80`, `AppShellView.swift:842`, `AppShellView.swift:1411`, `GuidedTour.swift:258`
- **A saved stop whose route is lost**
  - How: Quit on the last card of Show me more. The key says .done, the route is not saved, and the main route holds .done too, so it resumes on that one (163).
  - You would see: The last card offers Show me more again, and Back goes to Permissions. Harmless.
  - Code: `GuidedTour.swift:117`, `GuidedTour.swift:163`, `GuidedTour.swift:166`
- **scene set to .replaced after the tour ended**
  - How: Press End tour during the pretend paste. replaceInDocument sleeps and then sets the phase without a check (285).
  - You would see: Nothing: the pretend document is closing, and go() resets the scene.
  - Code: `GuidedTour.swift:284`, `GuidedTour.swift:285`, `GuidedTour.swift:169`

**Checked and ruled out**

- beat .playing with nothing left to finish it: No path found. Each step that plays ends through stepFinished or approvalIgnored: the window falls back when there is no card or revision (AppShellView 1374, 1380) or the chat is busy (GuidedTour 1108), and Stop does not touch the scripted reply.
- A task from the last stop changes the new stop: go() and end() cancel both tasks, and each checks for that before it writes. The window cancels the scripted reply when the stop changes.

**Why this rating:** The tour waits at the permissions stop so people can leave Enigma, but the five-minute rule for chats ends it. Two correct rules in different files disagree.

**Check:** Traced hide (749-757), show (710-711), GuidedTour 75-83 and end (255-268). No check for the tour in returnsToANewChat. The tour waits at the permissions stop so people can leave, and the five-minute rule then ends it and deletes the saved stop.

**Tests today:** EnigmaTests/AppCommandTests.swift: testHidingTheWindowOrANewChatLeavesTheTour - hiding at permissions keeps it, but not after five minutes; EnigmaTests/AppCommandTests.swift: testARestartMidTourResumesAtTheSavedStop - the saved stop; EnigmaTests/AppCommandTests.swift: testLeavingTheTourFromAnyStopRestoresTheWindow - ending; EnigmaTests/EnigmaWelcomeTests.swift: testASecondPressWithinTheDebounceIsIgnoredAndOneAfterItAdvances - the press timer; EnigmaTests/EnigmaWelcomeTests.swift: testEndingTheTourMidSummonOpensNothing - cancelled task; EnigmaTests/EnigmaWelcomeTests.swift: testTheTourHasFourStopsAndMoreWhenAsked - routes; EnigmaTests/EnigmaMainWindowTests.swift: testLeavingAStopMidReplyStopsTheReply - scripted reply; EnigmaTests/EnigmaMainWindowTests.swift: testLeavingDuringAReplysLastPhaseKeepsTheChatFree - scripted reply; EnigmaTests/EnigmaMainWindowTests.swift: testApprovingWithNothingPendingFinishesTheStep - fallback; EnigmaTests/AppShellStateTests.swift: testComingBackAfterFiveMinutesStartsANewChatBeforeTheWindowShows - the rule without a tour

**Suggestion:** In returnsToANewChat, return false while GuidedTour.shared.isActive. Later: enum Tour { case off, on(route: [Stop], at: Int, step: Int, beat: Beat) }, saving the route kind with the stop.

### F5-21 · Sending a bug report

**Bug** · BugReportView · flag-cluster, task-handle, view-state

Editing, sending, failed, emailed and sent are held by a task, two flags and a notice. The flags are never cleared, so the form keeps acting on the last result after the person starts something new.

**Kept in**

- `report` (`BugReportView.swift:17`): the form
- `notice` (`BugReportView.swift:18`): the message under the form
- `logText` (`BugReportView.swift:19`): the logs that go with it
- `sending` (`BugReportView.swift:20`): the request; nil when none
- `sent` (`BugReportView.swift:21`): it arrived; never cleared
- `sendFailed` (`BugReportView.swift:22`): the last try failed; cleared only by a success
- `bugReportDraft` (`ApplicationDelegate.swift:13`): what a reopened form starts with

**States**

- Editing: sending nil, sent false, sendFailed false
- Sending: sending set
- Failed: sendFailed true
- Sending again: sending set and sendFailed true
- Emailed: a notice only; sent stays false
- Sent: sent true

**Moves**

- Editing → Sending: Send Report (`BugReportView.swift:195`)
- Sending → Sent: it arrived (`BugReportView.swift:200`)
- Sending → Failed: no answer or refused (`BugReportView.swift:201`)
- Failed → Sending again: Send Report again (`BugReportView.swift:195`)
- Failed → Emailed: Email Instead (`BugReportView.swift:211`)
- Sending → Editing: Cancel; the form closes (`BugReportView.swift:187`)

**Wrong states that can happen**

- **sent true while a different report is being written**
  - How: Steps: send a report and leave the window open (200). Later choose Report a Bug: the same window comes forward (ApplicationDelegate 185-188). Type about a new problem. Send Report stays off because sent is true (180), and changes are no longer kept as a draft (105). The fields are not disabled.
  - You would see: The person writes a second report and cannot send it. No reason is given. Closing the window loses what they typed.
  - Code: `BugReportView.swift:200`, `BugReportView.swift:180`, `BugReportView.swift:105`, `BugReportView.swift:202`, `ApplicationDelegate.swift:185`, `BugReportView.swift:112`
- **Sending again and still marked as failed**
  - How: send() clears the notice but not sendFailed (194), so the form still counts as going by email (71) and Email Instead stays on (171-174).
  - You would see: While the retry runs, the person can also press Email Instead, so the developer can get the report twice.
  - Code: `BugReportView.swift:194`, `BugReportView.swift:71`, `BugReportView.swift:171`
- **The text says email, but Send Report posts to the web form**
  - How: After a failure emails is true, so the line at the top (83) and the preview (154) describe an email, while Send Report is still on and uses the web form (193, 196).
  - You would see: The preview no longer says "via Formspree" and says the email address is included, though Send Report still goes through Formspree without it.
  - Code: `BugReportView.swift:71`, `BugReportView.swift:83`, `BugReportView.swift:154`, `BugReportView.swift:193`

**Why this rating:** Small, but the first case loses typed words after a normal sequence, and the others show text that does not match what the button does.

**Check:** BugReportView 105, 180, 200: sent stays true after the text changes. A second report in the same window cannot be sent and is lost on close. Small.

**Tests today:** EnigmaTests/BugReportTests.swift: testFailedSendOffersEmailAndASentReportCantBeSentTwice - fail, then success, in separate forms; EnigmaTests/BugReportTests.swift: testAKeptDraftHasTheWordsWithoutTheLogs - the draft; EnigmaTests/BugReportTests.swift: testSendSucceedsOnlyOnA2xx - what counts as sent

**Suggestion:** enum Delivery { case editing, sending(Task<Void, Never>), failed, emailed, sent(BugReport) }. When the report changes after .sent, go back to .editing.

### F5-03 · Moving Enigma to Applications

**Fragile** · MoveToApplicationsPrompt, ApplicationMover, InstallLocation · persisted, call-order, timing

A launch-time sequence of alerts, file copies and a relaunch helper. Its phases exist only as which files are on disk and one saved "don't ask" key, so the next launch works them out again from the app's location.

**Kept in**

- `dontAskAgainKey` (`InstallLocation.swift:29`): saved: never offer again
- `originalToDiscard` (`MoveToApplicationsPrompt.swift:54`): what to put in the Trash once the helper runs
- `replacingExisting` (`MoveToApplicationsPrompt.swift:63`): the person agreed to replace the copy there
- `staging` (`ApplicationMover.swift:106`): hidden full copy, .Enigma-<id>.app
- `aside` (`ApplicationMover.swift:134`): hidden folder that holds the old copy
- `old` (`ApplicationMover.swift:135`): the old copy while the new one goes in

**States**

- Not moved: running outside Applications, key not set
- Never ask: key set
- Copying: .Enigma-<id>.app exists beside the destination
- Swapping: old copy is in the hidden folder, no Enigma.app
- Installed, old copy aside: Enigma.app is new, old copy still in the hidden folder
- Waiting to reopen: helper runs, this copy is quitting
- Moved: running from Applications

**Moves**

- Not moved → Never ask: Don't ask again ticked, with either button (`MoveToApplicationsPrompt.swift:48`)
- Not moved → Copying: Move (`ApplicationMover.swift:109`)
- Copying → Not moved: copy or quarantine fails, staged copy removed (`ApplicationMover.swift:126`)
- Copying → Moved: nothing was there: one rename (`ApplicationMover.swift:117`)
- Copying → Swapping: old copy moved aside (`ApplicationMover.swift:140`)
- Swapping → Installed, old copy aside: new copy renamed in (`ApplicationMover.swift:145`)
- Swapping → Not moved: rename fails, old copy put back (`ApplicationMover.swift:147`)
- Installed, old copy aside → Waiting to reopen: old copy trashed, then the helper starts (`MoveToApplicationsPrompt.swift:80`)
- Waiting to reopen → Moved: quit, then the helper opens the new copy (`MoveToApplicationsPrompt.swift:84`)

**Wrong states that can happen**

- **Hidden .Enigma-<id>.app left behind with no move running**
  - How: Force quit, crash or power loss while the copy runs (109). Cleanup is only in the catch (126). Nothing at launch looks for .Enigma- items; a search finds the name only at lines 106 and 134.
  - You would see: A hidden copy of the whole app stays in Applications for good. Nothing else goes wrong: the next launch offers the move again.
  - Code: `ApplicationMover.swift:106`, `ApplicationMover.swift:109`, `ApplicationMover.swift:126`
- **Don't ask again is saved although the move failed**
  - How: The key is saved before the move is tried (47-49). If install throws, the alert shows (74) and the next launch returns .stay (InstallLocation 34). This is a documented choice.
  - You would see: Enigma keeps running from Downloads, cannot update, and never offers again.
  - Code: `MoveToApplicationsPrompt.swift:48`, `MoveToApplicationsPrompt.swift:74`, `InstallLocation.swift:34`

**Not settled by reading**

- No Enigma.app at all, old copy hidden. Only if the app is killed between the two renames at 140 and 145, which take moments. The code cannot rule it out; only a kill at that point would show it. Effect if so: Enigma would seem to have vanished from Applications. The downloaded copy still opens and would offer to move again.

**Checked and ruled out**

- New copy installed, but the helper could not start: startRelaunchHelper needs /bin/sh to fail to start. Then an alert shows and this copy runs on; the next launch asks again.

**Why this rating:** The order of steps is careful and well tested, but it holds only because every step comes in this order, and an interrupted copy is never cleaned up.

**Tests today:** EnigmaTests/ApplicationMoverTests.swift: testInstallReplacesExistingCopyAfterQuittingAndTrashing - the full swap; EnigmaTests/ApplicationMoverTests.swift: testARenameThatFailsPutsTheOldCopyBack - rollback; EnigmaTests/ApplicationMoverTests.swift: testTrashFailureKeepsExistingCopy - rollback after the swap; EnigmaTests/ApplicationMoverTests.swift: testAQuarantineFailureLeavesTheOldCopyAlone - early failure; EnigmaTests/ApplicationMoverTests.swift: testCopyFailureLeavesNoStagingItem - cleanup on error, not on a kill; EnigmaTests/InstallLocationTests.swift: testDontAskAgainStays - the saved key; EnigmaTests/InstallLocationTests.swift: testTranslocatedWithOriginalInApplicationsReopensInPlace - reopen in place

**Suggestion:** Keep the order. At launch, remove old .Enigma-*.app items beside the app, as removeAbandonedStaging does for models.

### F5-09 · Window size and side strip for setup and the tour

**Fragile** · SpotlightPanelController, GuidedTour · distributed, timing, optional-as-state

Same machine as **F3-03**, seen from this side. Counted there.

The window grows for setup, grows more for the tour, shrinks to a card for permissions, and goes back. The target size is an enum, but the size to go back to, the page width, "only the strip" and a move's completion block are separate and live in two classes.

**Kept in**

- `normalSize` (`SpotlightPanelController.swift:194`): size to go back to; nil means normal
- `moveTarget` (`SpotlightPanelController.swift:217`): a move is running
- `moveCompletion` (`SpotlightPanelController.swift:219`): what to do when it ends
- `welcomeObservation` (`SpotlightPanelController.swift:193`): watches setup and tour
- `pageWidth` (`GuidedTour.swift:55`): page width held during the change
- `showsOnlyRail` (`GuidedTour.swift:92`): the window is only the card

**States**

- Normal: normalSize nil, pageWidth nil
- Setup: normalSize set, pageWidth nil
- Tour: normalSize and pageWidth set
- Card only: showsOnlyRail true
- Changing: moveTarget set, completion waiting

**Moves**

- Normal → Setup: setup shows (`SpotlightPanelController.swift:804`)
- Setup → Tour: the tour starts (`SpotlightPanelController.swift:332`)
- Tour → Card only: permissions stop (`SpotlightPanelController.swift:832`)
- Card only → Tour: next stop, once the move ends (`SpotlightPanelController.swift:838`)
- Tour → Changing: the tour ends (`SpotlightPanelController.swift:797`)
- Changing → Normal: the move ends (`SpotlightPanelController.swift:835`)

**Wrong states that can happen**

- **Card-sized window while setup shows**
  - How: Replay at the permissions stop; the size rule puts the tour first (325). This is the overlap in F5-05.
  - You would see: Setup is cut off in a narrow window.
  - Code: `SpotlightPanelController.swift:325`, `ApplicationDelegate.swift:171`

**Checked and ruled out**

- showsOnlyRail stays true after the tour: Each later size change brings its own completion that clears it, and the compact panel finishes a running move first (574, 681).
- Minimum size left at the card's width: Every move sets the normal minimum again.

**Why this rating:** Correct today because each new size sets every field and every interrupted move is finished first. A new way to resize the window could miss one.

**Check:** Same variables as F3-03; merge.

**Tests today:** EnigmaTests/AppCommandTests.swift: testPermissionsStopShrinksTheWindowToItsCardAtTheRightEdge - card; EnigmaTests/AppCommandTests.swift: testARestartAtThePermissionsStopOpensAsTheCard - resume; EnigmaTests/AppCommandTests.swift: testWelcomeTemporarilyEnlargesPanelThroughTourWithoutSavingItsSize - size restored; EnigmaTests/EnigmaMainWindowTests.swift: testLeavingThePermissionsStopGrowsBackWithoutSqueezingThePage - growing back

**Suggestion:** Keep WelcomeSizing as stored state with its data: case normal, setup(back: NSSize), tour(back: NSSize, page: CGFloat), card(back: NSSize, page: CGFloat).

### F5-10 · The selection stop across two windows

**Fragile** · TourDocumentWindow, SpotlightPanelController, GuidedTour · distributed, generation-token, timing, leaky-enum

At this stop Enigma's window fades out, a pretend document fades in, and the real panel opens over it. Which windows show depends on the stop, the scene's phase, the panel's mode and two separate fade counters.

**Kept in**

- `window` (`TourDocumentWindow.swift:14`): the pretend document
- `selection` (`TourDocumentWindow.swift:18`): where its selected line is
- `fades` (`TourDocumentWindow.swift:20`): an old fade-out cannot hide a reopened window
- `Phase` (`GuidedTour.swift:406`): how far the scene is
- `keys` (`GuidedTour.swift:413`): key presses shown
- `fadeGeneration` (`SpotlightPanelController.swift:221`): the same guard for Enigma's window
- `selectionNormalFrame` (`SpotlightPanelController.swift:196`): set while the window is the compact panel

**States**

- Document only: Enigma's window out, phase below .panel
- Panel over document: selectionNormalFrame set, phase .panel
- Chat in the window: phase .sent, window normal
- Pretend paste: window faded out, waiting for the end notice
- Over: document closed

**Moves**

- Over → Document only: the stop opens (`GuidedTour.swift:174`)
- Document only → Panel over document: ⌥⌥ or Return (`GuidedTour.swift:364`)
- Panel over document → Chat in the window: the question is sent (`AppShellView.swift:1367`)
- Chat in the window → Pretend paste: Replace text (`SpotlightPanelController.swift:351`)
- Pretend paste → Chat in the window: the paste ends (`SpotlightPanelController.swift:360`)
- Chat in the window → Over: next stop or end (`GuidedTour.swift:296`)

**Wrong states that can happen**

- **Enigma's main window over the document before the panel step**
  - How: The stop before this one teaches ⌥⌃. Press it here: the window is out, so summon() goes to show() (379, 397). show() has no check for this stop. The window's own tour card shows because it is not the compact panel (AppShellView 495), while the document still shows its card (TourDocumentWindow 140).
  - You would see: The full window covers the document, with two copies of the tour card. Next still works from either. A second ⌥⌃ ends the tour.
  - Code: `SpotlightPanelController.swift:379`, `SpotlightPanelController.swift:397`, `SpotlightPanelController.swift:716`, `AppShellView.swift:495`, `TourDocumentWindow.swift:140`

**Not settled by reading**

- The panel step runs but no panel opens. selectionOnScreen is nil if the document is hidden or its line was never measured, and the step still finishes (363-372). No path to a hidden document at this step was found. A test that closes the document first would settle it. Effect if so: The tour would type into a window nobody can see.

**Checked and ruled out**

- An old fade-out hides a window shown again: Both windows compare the counter in the completion.

**Why this rating:** It works because about ten notifications arrive in the right order across three objects. The one way out of order is only untidy.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testTourSelectionStopRunsTheRealPanelOverThePretendDocument - the whole stop; EnigmaTests/AppCommandTests.swift: testLeavingTheTourFromAnyStopRestoresTheWindow - leaving it; EnigmaTests/EnigmaWelcomeTests.swift: testEndingTheTourMidSummonOpensNothing - leaving mid-step

**Suggestion:** In summon(), when the stop is .selection, take the tour's step or do nothing, as summonSelectionContext already does (417).

### F5-14 · Where the character is, and its moves

**Fragile** · EnigmaCharacterController · flag-cluster, timing, generation-token, optional-as-state

Whether the character is drawn, where it is heading and whether it is waiting for a place that is not laid out yet. Seven private values and two delayed checks stand for about five states.

**Kept in**

- `activeSlot` (`EnigmaCharacterStage.swift:107`): where it is or is going
- `isPresent` (`EnigmaCharacterStage.swift:112`): it is drawn
- `pendingTransition` (`EnigmaCharacterStage.swift:113`): a move that has not started
- `assemblesOnArrival` (`EnigmaCharacterStage.swift:115`): grow in on arrival
- `laidOutSlots` (`EnigmaCharacterStage.swift:124`): places in the last frame
- `hideCheckScheduled` (`EnigmaCharacterStage.swift:125`): a hide check is queued
- `moveCount` (`EnigmaCharacterStage.swift:127`): which move a check belongs to
- `stalledMoveCheckScheduled` (`EnigmaCharacterStage.swift:128`): a stalled-move check is queued

**States**

- No place: activeSlot nil
- Waiting, not drawn: activeSlot set, isPresent false
- Drawn at its place: isPresent true, no pending move
- Waiting, drawn at the old place: isPresent true, pendingTransition set
- Hidden: isPresent false, its place has gone

**Moves**

- No place → Waiting, not drawn: move(to:) (`EnigmaCharacterStage.swift:146`)
- Waiting, not drawn → Drawn at its place: its place is laid out (`EnigmaCharacterStage.swift:277`)
- Drawn at its place → Waiting, drawn at the old place: move(to:) (`EnigmaCharacterStage.swift:147`)
- Waiting, drawn at the old place → Drawn at its place: the new place is laid out (`EnigmaCharacterStage.swift:275`)
- Waiting, drawn at the old place → Hidden: 0.6 s pass (`EnigmaCharacterStage.swift:317`)
- Drawn at its place → Hidden: its place is still gone a turn later (`EnigmaCharacterStage.swift:292`)
- Hidden → Drawn at its place: its place comes back (`EnigmaCharacterStage.swift:263`)
- Drawn at its place → Waiting, not drawn: the stage leaves the window (`EnigmaCharacterStage.swift:226`)

**Not settled by reading**

- Drawn at the old place for good, with a move that never lands. While redraws are paused (Reduce Motion, or at rest), send two moves within 0.6 s to places that never appear. The second frame does not queue its own check (306), and the first check sees a newer move and gives up (315). No later frame comes to queue another. Settle with a test like the stalled-move one: one frame per move, a short grace, then no more frames. Effect if so: The character would stay drawn over a spot it has left, until something else redraws.

**Checked and ruled out**

- assemblesOnArrival left over from an older arrival: sync() clears it on every arrival.
- A hide check hides a character that has just been moved: The check looks again at the pending move and the place.

**Why this rating:** Tests cover the usual orders, but the two delayed checks and the move counter have to agree, and they rely on another frame coming.

**Check:** A unit test would settle the stuck move.

**Tests today:** EnigmaTests/EnigmaCharacterTests.swift: testControllerPlacesThenFallsBetweenSlots - moves and hiding; EnigmaTests/EnigmaCharacterTests.swift: testAssembleSentBeforeTheSlotIsLaidOutPlaysOnArrival - grow in; EnigmaTests/EnigmaCharacterTests.swift: testReplayGrowsInAgainAfterTheStageLeaves - stage leaves; EnigmaTests/EnigmaCharacterTests.swift: testStageDrawsAgainWhenItsSlotReturnsWhilePaused - paused redraw; EnigmaTests/EnigmaConversationTests.swift: testAMoveWhoseSlotNeverArrivesHidesTheCharacterAndALateSlotIsTakenAtOnce - stalled moves, with frames still coming

**Suggestion:** enum Presence { case none, waiting(Slot, grows: Bool), drawn(Slot), moving(to: Slot, Transition, since: Int) }. When a stale check gives up while a move is still pending, queue a new one.

### F5-01 · Update offer

**Tidy** · AppUpdater · optional-as-state, leaky-enum

Which update Enigma is offering, and the block that installs it. The stage is an enum, but the install block sits beside it in a separate optional, so "ready" is really two values that must be set and cleared together.

**Kept in**

- `Stage` (`AppUpdater.swift:5`): ready to install, or only available
- `pendingUpdate` (`AppUpdater.swift:79`): the offer on screen; nil means none
- `installPendingUpdate` (`AppUpdater.swift:84`): the block that installs a ready update
- `hasStarted` (`AppUpdater.swift:83`): start() runs once
- `canCheckForUpdates` (`AppUpdater.swift:78`): copied from Sparkle

**States**

- No offer: pendingUpdate nil, installPendingUpdate nil
- Available: pendingUpdate.stage == .available, block nil
- Ready to install: stage == .readyToInstall, block set
- Installing: both cleared, Sparkle is about to quit Enigma; looks the same as No offer

**Moves**

- No offer → Available: Sparkle leaves a scheduled update to Enigma (`SparkleUpdaterBackend.swift:109`)
- No offer → Ready to install: Sparkle has downloaded the update (`SparkleUpdaterBackend.swift:74`)
- Available → Ready to install: backendUpdateReady (`AppUpdater.swift:143`)
- Available → No offer: Sparkle session ends (`AppUpdater.swift:156`)
- Available → Available: performPendingUpdate hands back to Sparkle (`AppUpdater.swift:130`)
- Ready to install → Ready to install: Later in the alert (`AppUpdater.swift:124`)
- Ready to install → Installing: performPendingUpdate (`AppUpdater.swift:126`)

**Not settled by reading**

- Installing, but Enigma did not quit. The offer is cleared before the block runs. Sparkle's helper asks Enigma to quit once and then waits for it to end. macOS can refuse to quit an app with a sheet open, and the menu bar item works while the What's new or Help sheet is up. AppKit says SwiftUI sheets may or may not block quitting, so this needs a signed build: open What's new, then choose Restart to Update in the menu bar. Effect if so: The offer would vanish, Enigma would stay open, and it would reopen itself after the next normal quit.

**Checked and ruled out**

- stage ready, block nil: Both are set together and cleared together, with no await between them.
- An available update replaces a ready one: backendUpdateAvailable returns early when one is ready.

**Why this rating:** Small and contained in one class, with good tests. Only the clear-before-quit order leaves a gap.

**Tests today:** EnigmaTests/AppUpdaterTests.swift: testReadyUpdateInstallsExactlyOnce - the block runs once; EnigmaTests/AppUpdaterTests.swift: testAvailableUpdateHandsBackToSparkle - available goes to Sparkle; EnigmaTests/AppUpdaterTests.swift: testSessionEndClearsAnAvailableUpdate - session end; EnigmaTests/AppUpdaterTests.swift: testSessionEndKeepsAReadyUpdate - ready survives; EnigmaTests/AppUpdaterTests.swift: testARestartThatWouldLoseWorkAsksFirst - Later keeps the offer

**Suggestion:** enum Offer { case none, available(version: String), ready(version: String, install: @MainActor () -> Void), installing(version: String) }

### F5-11 · One tour stop opened from Help

**Tidy** · AppShellView · optional-as-state, timing

Same machine as **F3-28**, seen from this side. Counted there.

Help stores the chosen stop, waits for its sheet to go, then stores the chat and mode to return to. Two optionals carry the state.

**Kept in**

- `requestedStop` (`AppShellView.swift:48`): chosen in Help, waiting for the sheet to close
- `beforeStop` (`AppShellView.swift:50`): chat and mode to go back to
- `route` (`GuidedTour.swift:39`): two stops long for a stop on its own, so it is not saved

**States**

- Nothing chosen: both nil
- Waiting for the sheet: requestedStop set
- Showing the stop: beforeStop set, tour active

**Moves**

- Nothing chosen → Waiting for the sheet: a stop is chosen in Help (`AppShellView.swift:792`)
- Waiting for the sheet → Showing the stop: the sheet has gone (`AppShellView.swift:1404`)
- Waiting for the sheet → Nothing chosen: something unsent or running by then (`AppShellView.swift:1402`)
- Showing the stop → Nothing chosen: the stop ends; chat and mode come back (`AppShellView.swift:1415`)
- Showing the stop → Nothing chosen: ⌘N: the chat is left on purpose (`AppShellView.swift:566`)

**Checked and ruled out**

- beforeStop set with no tour: It is set just before show() with no await between, and both ways out clear it.
- The stop starts while the sheet is still attached: It waits up to a second for the sheet, which closes in far less.

**Why this rating:** Small, but two optionals and a polling loop stand for one three-step flow.

**Check:** Same variables as F3-28; merge.

**Tests today:** EnigmaTests/EnigmaMainWindowTests.swift: testAStopFromHelpReturnsToTheOpenChatAndMode - the round trip

**Suggestion:** enum HelpStop { case none, waiting(Stop), showing(session: UUID?, mode: ChatMode) }

### F5-12 · Permission buttons on the tour's card

**Tidy** · GuidedTourPermissions · view-state, derived-ladder

Each permission row shows Turn on…, Restart now or "on". That is worked out from what macOS says plus "was Turn on… pressed", which lives in the view.

**Kept in**

- `granted` (`GuidedTour.swift:1016`): what macOS allows now
- `askedForScreen` (`GuidedTour.swift:1017`): Turn on… was pressed for Screen Recording
- `isWindowVisible` (`GuidedTour.swift:1018`): checks run only while visible

**States**

- Off: not granted, not asked
- Asked, needs a restart: askedForScreen true, not granted
- On: granted

**Moves**

- Off → Asked, needs a restart: Turn on… (`GuidedTour.swift:1067`)
- Off → On: the once-a-second check sees it (`GuidedTour.swift:1078`)
- Asked, needs a restart → On: the check sees it, normally after a restart (`GuidedTour.swift:1078`)

**Wrong states that can happen**

- **Asked, but the row says Turn on… again**
  - How: Press Turn on… for Screen Recording, then Back, then Next. The card is made again, so askedForScreen starts false (1017).
  - You would see: Restart now is gone until Turn on… is pressed again.
  - Code: `GuidedTour.swift:1017`, `GuidedTour.swift:1048`, `GuidedTour.swift:1067`, `GuidedTour.swift:252`

**Why this rating:** A small slip in a small view. Settings keeps the same idea in MacPermissionState, so there are two copies of it.

**Tests today:** EnigmaTests/AppCommandTests.swift: testPermissionsStopShrinksTheWindowToItsCardAtTheRightEdge - the stop, not the buttons

**Suggestion:** Use MacPermissionState here too, held by the tour rather than the card.

### F5-16 · Changing the character's outfit

**Tidy** · EnigmaCharacterController · flag-cluster, timing

A new outfit is asked for, smoke starts on the next frame, and the outfit swaps once the smoke is thick. Wanted, worn, "pending" and a swap time carry it.

**Kept in**

- `costume` (`EnigmaCharacterStage.swift:90`): the outfit wanted
- `wornCostume` (`EnigmaCharacterStage.swift:94`): the outfit drawn
- `outfitSwapAt` (`EnigmaCharacterStage.swift:95`): when the swap happens
- `outfitSwapPending` (`EnigmaCharacterStage.swift:96`): smoke starts on the next frame

**States**

- Settled: wornCostume == costume, no pending, no time
- Asked: outfitSwapPending true
- In smoke: outfitSwapAt set

**Moves**

- Settled → Asked: costume changes while drawn (`EnigmaCharacterStage.swift:173`)
- Settled → Settled: costume changes while not drawn or with Reduce Motion (`EnigmaCharacterStage.swift:176`)
- Asked → In smoke: next frame (`EnigmaCharacterStage.swift:207`)
- In smoke → Settled: the time comes, or it is no longer drawn (`EnigmaCharacterStage.swift:215`)

**Wrong states that can happen**

- **Pending and swap time both set**
  - How: Change the outfit again during the smoke.
  - You would see: A second puff. It ends on the latest outfit.
  - Code: `EnigmaCharacterStage.swift:173`, `EnigmaCharacterStage.swift:205`

**Checked and ruled out**

- The wrong outfit stays on: Every path copies the current costume, so a second change during the smoke ends on the latest one. No frame comes while it is paused, but changeOutfit() wakes it.

**Why this rating:** Small and safe. One optional enum would say it better than a flag and a time.

**Tests today:** EnigmaTests/WeatherCardTests.swift: testChangingOutfitPuffsAndHops - the swap; EnigmaTests/WeatherCardTests.swift: testUnderReduceMotionTheOutfitChangesAtOnce - no smoke; EnigmaTests/EnigmaConversationTests.swift: testAWeatherCardDressesTheCharacterUntilTheNextMessage - on and off in a chat

**Suggestion:** private enum Swap { case none, nextFrame, at(TimeInterval) }

### F5-17 · How the character moves: still, falling, dragged, thrown

**Tidy** · EnigmaCharacterModel · leaky-enum, optional-as-state, timing

FallPhase is an enum, but it covers only a fall. Whether the character is falling, held or thrown is spread over two optionals and a timer.

**Kept in**

- `FallPhase` (`EnigmaCharacterModel.swift:315`): crouch or air
- `fall` (`EnigmaCharacterModel.swift:397`): set while falling
- `drag` (`EnigmaCharacterModel.swift:398`): set while held
- `throwTimer` (`EnigmaCharacterModel.swift:399`): above zero while it springs back
- `slot` (`EnigmaCharacterModel.swift:368`): where it belongs
- `reduceMotion` (`EnigmaCharacterModel.swift:354`): turning it on drops a fall

**States**

- Resting or gliding: fall nil, drag nil, throwTimer 0
- Crouching: fall.phase == .crouch
- In the air: fall.phase == .air
- Held: drag set
- Thrown: throwTimer > 0

**Moves**

- Resting or gliding → Crouching: a lower place, a fly or a new outfit (`EnigmaCharacterModel.swift:492`)
- Crouching → In the air: the crouch ends (`EnigmaCharacterModel.swift:809`)
- In the air → Resting or gliding: it lands (`EnigmaCharacterModel.swift:846`)
- Resting or gliding → Held: a drag starts (`EnigmaCharacterModel.swift:616`)
- Held → Thrown: let go after a real drag (`EnigmaCharacterModel.swift:649`)
- Held → Resting or gliding: a short drag is a poke (`EnigmaCharacterModel.swift:638`)
- Held → Resting or gliding: cancelDrag (`EnigmaCharacterModel.swift:655`)
- Thrown → Resting or gliding: the timer runs out (`EnigmaCharacterModel.swift:697`)

**Not settled by reading**

- Held, with no hand on it. The drag handle is removed while the model picker is open (Stage 545) and the gesture is switched off if Reduce Motion turns on (563). cancelDrag runs only when the stage or the place goes (228, 293, 318). If SwiftUI does not end the gesture in those cases, drag stays set. A test in the repo already says SwiftUI may never end such a drag. Settle by opening the picker with ⌘K while dragging in a real window. Effect if so: The character would hang where it was dropped, redrawing at full speed, until it is grabbed again.

**Checked and ruled out**

- Falling and held at once: Starting a drag clears the fall, and every way to start a fall checks for a drag.

**Why this rating:** The guards are complete inside the model. One enum would remove the need for them.

**Tests today:** EnigmaTests/EnigmaCharacterTests.swift: testFallToALowerSlotLandsSoonAndSettlesExactlyOnIt - fall; EnigmaTests/EnigmaCharacterTests.swift: testThrowCarriesItsReleaseVelocityAndSpringsBack - throw; EnigmaTests/EnigmaCharacterTests.swift: testSlotChangeDuringADragKeepsTheThrow - move while held; EnigmaTests/EnigmaCharacterTests.swift: testShortDragIsAPokeNotAThrow - poke; EnigmaTests/EnigmaCharacterTests.swift: testADragEndsWithItsStage - stage leaves; EnigmaTests/EnigmaCharacterTests.swift: testADragEndsWithItsSlot - place leaves

**Suggestion:** enum Motion { case resting, falling(Fall), held(Drag), thrown(left: Double) }. Also call cancelDrag when isAway turns on.

### F5-20 · Landing on a found setting

**Tidy** · SettingsView · optional-as-state, timing

Search picks a line, the page opens, the line reports that it is there, the page scrolls to it, it lights up, then the landing is over. Two optionals and a notification carry that.

**Kept in**

- `landing` (`SettingsView.swift:119`): the line being looked for
- `landed` (`SettingsView.swift:121`): the landing that was reached
- `place` (`SettingsView.swift:116`): page and open row
- `isShown` (`SettingsRows.swift:50`): the line is lit

**States**

- None: landing nil
- Looking: landing set, landed is not its id
- Lit: landed == landing.id

**Moves**

- None → Looking: a found setting is chosen (`SettingsView.swift:198`)
- Looking → Lit: the line appears on the page (`SettingsView.swift:320`)
- Lit → None: the light has faded (`SettingsView.swift:313`)

**Not settled by reading**

- Looking for ever. If the line is not on the page, nothing clears landing. "This Mac" shows only once the hardware is known, for one. A test checks every entry, but in one setup only. Settle by running that test with no model, a ChatGPT account and no hardware result. Effect if so: Rows opened by hand would stop scrolling into view, and the line could light up much later.

**Checked and ruled out**

- An older landing's timer clears a newer one: It compares the id first.

**Why this rating:** Contained in one view, and only a missing line can leave it hanging.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testEveryRowTheSearchOffersIsOnItsPage - every entry, one setup; EnigmaTests/EnigmaSettingsTests.swift: testChoosingAFoundRowOpensItsPageAndRowAndLightsIt - the whole flow; EnigmaTests/EnigmaSettingsTests.swift: testDeepLinksSelectTheRequestedDestination - links from elsewhere

**Suggestion:** enum Landing { case none, looking(SettingsLanding), lit(SettingsLanding) }, and give up looking after about a second.

### F5-04 · Keeping one copy running

**Leave as is** · SingleCopy · timing, call-order

At launch, a second copy waits up to two seconds for the other to quit, then shows that one and quits itself.

**Kept in**

- `deadline` (`MoveToApplicationsPrompt.swift:211`): two seconds for a copy that is quitting
- `isTerminated` (`MoveToApplicationsPrompt.swift:184`): whether the other copy has gone
- `panelController` (`ApplicationDelegate.swift:7`): nil means launch stopped before the app was set up

**States**

- Alone: copyToKeep returns nil
- Waiting: another copy is running, before the deadline
- Yielding: deadline passed, opening the other copy; panelController stays nil

**Moves**

- Waiting → Alone: the other copy ends (`MoveToApplicationsPrompt.swift:230`)
- Waiting → Yielding: deadline passes (`MoveToApplicationsPrompt.swift:218`)
- Yielding → Yielding: the other copy cannot be shown, so an alert says so (`MoveToApplicationsPrompt.swift:224`)

**Checked and ruled out**

- Both copies yield to each other: copyToKeep orders by launch time and then process ID, so only the later one yields.
- The yielding copy saves chats as it quits: applicationWillTerminate checks that a panel was made.

**Why this rating:** Short, straight-line and local to one function.

**Tests today:** EnigmaTests/InstallLocationTests.swift: testOnlyTheCopyOpenedFirstKeepsRunning - which copy stays

**Suggestion:** Fine as it is: a loop with a deadline reads better than an enum here.

### F5-06 · Setup's model step

**Leave as is** · WelcomeSetupView, WelcomeSetup · derived-ladder, view-state

What the model step's one button does. It is worked out on each draw from the choice, "skip", the installed models, the running operation and whether this Mac has been checked.

**Kept in**

- `selectedID` (`WelcomeSetupView.swift:18`): the chosen model; nil means the first one
- `skipLocal` (`WelcomeSetupView.swift:19`): the person chose no local model
- `hasCheckedMac` (`WelcomeSetup.swift:20`): this Mac was measured for this setup

**States**

- Checking this Mac: hasCheckedMac false, or the advisor is detecting
- Choose: checked, modelAction nil
- Install, update or use: modelAction set
- Downloading, may continue: continuesDuringDownload(operation)
- Ready to continue: modelAction == .proceed

**Moves**

- Checking this Mac → Install, update or use: the check ends (`WelcomeSetup.swift:70`)
- Install, update or use → Downloading, may continue: Install model (`WelcomeSetupView.swift:298`)
- Install, update or use → Ready to continue: Skip local models (`WelcomeSetupView.swift:341`)
- Downloading, may continue → Ready to continue: the model is installed and in use (`WelcomeSetup.swift:172`)
- Ready to continue → Checking this Mac: Replay (`WelcomeSetup.swift:45`)

**Wrong states that can happen**

- **hasCheckedMac true for an older setup run**
  - How: Leave the step while the check runs, then Replay (45). The older check can still end and set it true (69-70).
  - You would see: Nothing: the Mac was measured seconds ago.
  - Code: `WelcomeSetup.swift:45`, `WelcomeSetup.swift:70`

**Checked and ruled out**

- A model and "skip" both shown as chosen: Both values can be set, but skipLocal wins in modelAction (168) and in the row's mark (332), and choosing a model clears it (334).

**Why this rating:** The ladder is already one pure function that returns an enum, and it has tests.

**Tests today:** EnigmaTests/EnigmaWelcomeTests.swift: testModelStepHasOneActionThatContinuesExactlyWhenSetupAllowsIt - the ladder; EnigmaTests/EnigmaWelcomeTests.swift: testTheModelStepChecksThisMacOncePerSetupBeforeRecommending - the check; EnigmaTests/EnigmaWelcomeTests.swift: testCancellingTheMacCheckStopsWaitingForLaunchsCheck - leaving the step; EnigmaTests/EnigmaWelcomeTests.swift: testReturnNeverStartsADownloadButInstallDoes - Return

**Suggestion:** Fine: WelcomeSetup.modelAction is the single place that decides. selectedID and skipLocal could become one enum Choice { case automatic, model(String), none }.

### F5-08 · The tour invite

**Leave as is** · GuidedTour · persisted, flag-cluster

Whether existing users see the one-time invite. It mixes one saved key, one in-memory flag and "setup was done before this launch".

**Kept in**

- `inviteKey` (`GuidedTour.swift:61`): saved: answered or no longer needed
- `inviteDismissed` (`GuidedTour.swift:62`): hides it at once this launch
- `wasCompletedBeforeLaunch` (`WelcomeSetup.swift:18`): true only for people already set up

**States**

- Not for this person: setup was finished in this launch
- Offered: key not saved, not dismissed
- Answered: key saved

**Moves**

- Offered → Answered: Take the tour or No thanks (`GuidedTour.swift:145`)
- Offered → Answered: the tour starts some other way (`GuidedTour.swift:109`)
- Not for this person → Answered: setup finishes (`WelcomeSetup.swift:55`)

**Checked and ruled out**

- Key saved but the invite still on screen: Every place that saves the key for someone who can see it also sets inviteDismissed; finishing setup hides it through isPresented and wasCompletedBeforeLaunch or the key.

**Why this rating:** Three clear values read by one pure function.

**Tests today:** EnigmaTests/EnigmaWelcomeTests.swift: testInviteShowsOnceToExistingUsersOnly - who sees it; EnigmaTests/EnigmaWelcomeTests.swift: testFinishingSetupOrTakingTheTourRetiresTheInvite - when it goes

**Suggestion:** Fine: a saved "answered" flag is all it needs.

### F5-13 · What's new

**Leave as is** · WhatsNew · persisted

Whether the What's new button shows, worked out once at launch from the last build and version seen and from whether setup was finished.

**Kept in**

- `lastSeenBuildKey` (`WhatsNew.swift:45`): saved build; "0" means shown but not opened
- `lastSeenVersionKey` (`WhatsNew.swift:46`): saved version
- `showsButton` (`WhatsNew.swift:52`): the button is up

**States**

- Fresh install: no saved build, setup not done
- Seen: saved build is this one or newer
- Unread notes: saved build older, notes exist
- First notes for an older user: build saved as "0"

**Moves**

- Fresh install → Seen: first launch (`WhatsNew.swift:84`)
- First notes for an older user → First notes for an older user: launch without opening them (`WhatsNew.swift:90`)
- Unread notes → Seen: the notes open (`WhatsNew.swift:103`)
- Seen → Unread notes: a newer build launches (`WhatsNew.swift:81`)

**Checked and ruled out**

- Version saved without a build, or the reverse: remember() always writes both.
- A quit before opening loses the notes: Nothing is saved while the button is up, or build "0" is, so the next launch shows it again.

**Why this rating:** One initializer decides everything, and the tests cover each saved case.

**Tests today:** EnigmaTests/WhatsNewTests.swift: testAFreshInstallShowsNothingAndRemembersItsBuild - fresh; EnigmaTests/WhatsNewTests.swift: testAnExistingUserWithNoSavedBuildSeesOnlyTheCurrentVersion - build "0"; EnigmaTests/WhatsNewTests.swift: testAnExistingUsersUnopenedNotesCarryIntoTheNextUpdate - unopened; EnigmaTests/WhatsNewTests.swift: testOpeningRetiresTheButtonForThatVersion - opened; EnigmaTests/WhatsNewTests.swift: testTheSameOrAnOlderBuildShowsNothingAndKeepsTheNewerOneSeen - downgrade

**Suggestion:** Fine: the two saved values are the state, and one place reads them.

### F5-15 · How often the character redraws

**Leave as is** · EnigmaCharacterController · derived-ladder, timing

Paused, slow, thinking or every frame. The pace is worked out from the model after each frame and applied a moment later, since views cannot publish while they draw.

**Kept in**

- `activity` (`EnigmaCharacterStage.swift:108`): the pace in use
- `activityRefreshScheduled` (`EnigmaCharacterStage.swift:122`): a change is queued
- `savesPower` (`EnigmaCharacterStage.swift:99`): Low Power Mode
- `isWindowVisible` (`EnigmaCharacterStage.swift:481`): the window can be seen

**States**

- Paused: activity .paused, or hidden, or Reduce Motion
- Slow: .ambient
- Thinking: .thinking
- Every frame: .live

**Moves**

- Paused → Every frame: anything calls wake() (`EnigmaCharacterStage.swift:334`)
- Every frame → Slow: the queued refresh runs (`EnigmaCharacterStage.swift:346`)
- Slow → Paused: the idle loop has come to rest (`EnigmaCharacterStage.swift:328`)
- Every frame → Thinking: only thinking is left (`EnigmaCharacterStage.swift:329`)

**Checked and ruled out**

- Paused while something still has to move: Every event that starts motion calls wake(), and the refresh works the pace out again when it runs.
- The refresh is stuck as queued: The task always clears the flag; if the controller has gone, so has the flag.

**Why this rating:** One enum, one function that decides, one place that applies it.

**Tests today:** EnigmaTests/EnigmaCharacterTests.swift: testTimelineRestsWhileNothingIsDrawn - paused; EnigmaTests/EnigmaCharacterTests.swift: testIgnoredEventsDoNotWakeTheTimeline - no needless wakes; EnigmaTests/EnigmaCharacterTests.swift: testTimelinePausesWhenHiddenStillOrAtRest - the pace rule

**Suggestion:** Fine: the pace is derived, not remembered.

### F5-18 · Idle rest and lobe changes

**Leave as is** · EnigmaCharacterModel · timing

Two small clocks: how long it has been quiet, which eases the idle loop to a stop, and how long since the lobes last changed while thinking.

**Kept in**

- `quietTime` (`EnigmaCharacterModel.swift:402`): seconds since anything happened
- `idleMotion` (`EnigmaCharacterModel.swift:406`): 1 moving, 0 at rest
- `lobes` (`EnigmaCharacterModel.swift:389`): lobe count now
- `nextLobes` (`EnigmaCharacterModel.swift:390`): lobe count it is changing to
- `lobeTimer` (`EnigmaCharacterModel.swift:391`): time since the last change
- `morph` (`EnigmaCharacterModel.swift:378`): how far the change is
- `errorTint` (`EnigmaCharacterModel.swift:400`): fades the error color

**States**

- Lively: idleMotion 1
- Easing to rest: idleMotion between 1 and 0
- At rest: idleMotion 0
- Changing lobes: morph.target == 1

**Moves**

- Lively → Easing to rest: quiet for long enough (`EnigmaCharacterModel.swift:669`)
- Easing to rest → Lively: something happens (`EnigmaCharacterModel.swift:671`)
- Lively → Changing lobes: thinking for long enough (`EnigmaCharacterModel.swift:756`)
- Changing lobes → Lively: the change is nearly done (`EnigmaCharacterModel.swift:748`)

**Checked and ruled out**

- Stuck with the wrong number of lobes after thinking: When not thinking and not changing, it goes back to the resting number.

**Why this rating:** Numbers in a simulation. An enum would only repeat them.

**Tests today:** EnigmaTests/EnigmaCharacterTests.swift: testIdleLoopRestsWhenNothingHappens - rest; EnigmaTests/EnigmaCharacterTests.swift: testThinkingCyclesThroughThreeFourSixAndSevenLobes - lobes

**Suggestion:** Fine: these are eased values, not modes.

### F5-19 · Setup's typing example

**Leave as is** · WelcomeTypewriter · view-state, timing

Types an example, blinks, deletes it and goes on to the next. The state is where the loop has got to.

**Kept in**

- `shown` (`WelcomeTypewriter.swift:25`): the text so far
- `cursorOn` (`WelcomeTypewriter.swift:26`): the cursor blink
- `isWindowVisible` (`WelcomeTypewriter.swift:27`): starts and stops the loop

**States**

- Stopped: the window is hidden
- Typing: inside the first loop
- Blinking: inside the second loop
- Deleting: inside the third loop

**Moves**

- Stopped → Typing: the window shows (`WelcomeTypewriter.swift:72`)
- Typing → Blinking: the example is complete (`WelcomeTypewriter.swift:102`)
- Blinking → Deleting: after a pause (`WelcomeTypewriter.swift:106`)
- Deleting → Typing: the next example (`WelcomeTypewriter.swift:111`)

**Checked and ruled out**

- Two loops typing at once: task(id:) cancels the old loop, whose next sleep throws, and a new one clears the text first.

**Why this rating:** One async function that reads top to bottom.

**Tests today:** none found.

**Suggestion:** Fine: this is what async code is good at.
