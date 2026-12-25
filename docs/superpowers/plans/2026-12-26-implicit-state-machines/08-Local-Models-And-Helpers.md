# Local models, Codex and Claude Code helpers

24 state machines: 1 with a bug, 9 fragile, 6 to tidy, 8 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F8-02](#f8-02--which-codex-program-is-in-use-and-whether-a-newer-one-should-take-over) Which Codex program is in use, and whether a newer one should take over (bug)
- [F8-01](#f8-01--connection-to-the-codex-app-server) Connection to the Codex app server (fragile)
- [F8-07](#f8-07--enigmas-own-copy-of-codex-on-disk) Enigma's own copy of Codex on disk (fragile)
- [F8-09](#f8-09--one-claude-code-process) One Claude Code process (fragile)
- [F8-12](#f8-12--a-newer-model-on-trial) A newer model on trial (fragile)
- [F8-13](#f8-13--who-has-the-local-model-server) Who has the local model server (fragile)
- [F8-14](#f8-14--what-the-model-has-already-read-warm-up) What the model has already read (warm-up) (fragile)
- [F8-15](#f8-15--one-file-download-and-its-retries) One file download and its retries (fragile)
- [F8-17](#f8-17--a-model-package-on-disk-from-download-to-delete) A model package on disk, from download to delete (fragile)
- [F8-19](#f8-19--the-check-of-this-mac) The check of this Mac (fragile)
- [F8-05](#f8-05--one-chatgpt-turn-over-codex) One ChatGPT turn over Codex (tidy)
- [F8-08](#f8-08--the-life-of-a-helper-program) The life of a helper program (tidy)
- [F8-10](#f8-10--where-the-shell-says-a-tool-is) Where the shell says a tool is (tidy)
- [F8-18](#f8-18--the-installed-models-and-the-chosen-one) The installed models and the chosen one (tidy)
- [F8-20](#f8-20--the-question-about-a-larger-chat-memory) The question about a larger chat memory (tidy)
- [F8-24](#f8-24--what-a-model-download-says-it-is-doing) What a model download says it is doing (tidy)
- [F8-03](#f8-03--requests-waiting-for-an-answer-from-codex) Requests waiting for an answer from Codex (leave as is)
- [F8-04](#f8-04--tool-calls-codex-makes-during-a-turn) Tool calls Codex makes during a turn (leave as is)
- [F8-06](#f8-06--chatgpt-sign-in-in-the-browser) ChatGPT sign-in in the browser (leave as is)
- [F8-11](#f8-11--the-daily-checks-clock) The daily check's clock (leave as is)
- [F8-16](#f8-16--is-this-connection-too-slow) Is this connection too slow (leave as is)
- [F8-21](#f8-21--questions-the-models-page-asks) Questions the Models page asks (leave as is)
- [F8-22](#f8-22--reading-a-local-reply-as-it-arrives) Reading a local reply as it arrives (leave as is)
- [F8-23](#f8-23--reading-claude-codes-output) Reading Claude Code's output (leave as is)

### F8-02 · Which Codex program is in use, and whether a newer one should take over

**Bug** · actor CodexAppServer, driven by SubscriptionModelRefresh · flag-cluster, derived-ladder, distributed

A running Codex keeps the version it was started from. When a newer one is installed, the app server should switch to it, but only while nothing is running. The state is a flag, a file path and four collections that must all be empty.

**Kept in**

- `restartsWhenIdle` (`CodexAppServer.swift:211`): a restart was asked for
- `launchedExecutable` (`CodexAppServer.swift:213`): the file the running program was started from
- `fileModeVerifiedExecutable` (`CodexAppServer.swift:210`): the file whose tool format was last checked
- `isStarting` (`CodexAppServer.swift:217`): part of "is it idle"
- `pending` (`CodexAppServer.swift:218`): part of "is it idle"
- `observers` (`CodexAppServer.swift:220`): part of "is it idle"
- `fileHandlers` (`CodexAppServer.swift:205`): part of "is it idle"

**States**

- Current: restartsWhenIdle == false and executable() == launchedExecutable
- Restart wanted, busy: restartsWhenIdle == true or the found path differs, and one of the four collections is not empty
- Restarting: idle check passed, close() called; the next request starts the new one
- Replaced in place, not noticed: the path is the same but the file behind it is newer

**Moves**

- Current → Restart wanted, busy: the daily check installed a Codex (`CodexAppServer.swift:354`)
- Restart wanted, busy → Restarting: a later request finds nothing running (`CodexAppServer.swift:368`)
- Restarting → Current: next start (`CodexAppServer.swift:430`)
- Current → Replaced in place, not noticed: the person upgrades their own Codex at the same path (`CodexAppServer.swift:373`)

**Wrong states that can happen**

- **the running program is an older version than the file at its path, and Enigma says it is current**
  - How: For someone who uses their own Codex (Homebrew or npm) and has no built-in one. 1. The lookup returns the path as found, without following links, for example /opt/homebrew/bin/codex. 2. A ChatGPT request starts it and stores that path. 3. The person upgrades Codex; the path stays the same. 4. The check only compares paths, so it says nothing changed. 5. The daily check installs nothing, since the system Codex is not older than the pin, so no restart is asked for. 6. The daily check asks whether the running Codex is current, gets yes, and saves the old program's model list for another day. The code comments say this is exactly what the check is for. Nothing else ends the chat connection, however long Enigma runs.
  - You would see: New ChatGPT models from the upgrade do not appear until Enigma is restarted or Codex crashes. Enigma sits in the menu bar, so that can be weeks.
  - Code: `CommandLineToolLocator.swift:41`, `CommandLineToolLocator.swift:39`, `CodexAppServer.swift:430`, `CodexAppServer.swift:373`, `CodexAppServer.swift:380`, `CodexRuntimeInstaller.swift:265`, `SubscriptionModelRefresh.swift:79`, `SubscriptionModelRefresh.swift:81`, `SubscriptionModelRefresh.swift:82`, `CodexSubscriptionClient.swift:118`
- **the tool format check is skipped for a file that has changed**
  - How: Same cause: prepareFileMode remembers the path, not the version, and only a restart clears it.
  - You would see: A tool turn could fail later instead of saying at once that this Codex cannot do it. Only after the connection was also restarted by a sign-in or a crash.
  - Code: `CodexAppServer.swift:275`, `CodexAppServer.swift:297`, `CodexAppServer.swift:367`

**Checked and ruled out**

- a finished turn leaves a tool handler or listener behind, so the restart never comes: Each turn removes both in a cleanup that runs whether it finished, failed or was stopped, and close() clears them.

**Why this rating:** Upgrading your own Codex while Enigma runs is ordinary, and the old model list then stays, day after day.

**Check:** Read CodexAppServer 353-381, 409-430, CommandLineToolLocator 39-43, SubscriptionModelRefresh 69-84, CodexRuntimeInstaller 261-268. Only paths are compared, and the lookup returns the unresolved link. Only people with their own Codex and no built-in copy.

**Tests today:** EnigmaTests/SubscriptionModelRefreshTests.swift: testAppServerSwitchesToANewCodexOnlyWhenIdle - asked-for restart; EnigmaTests/SubscriptionModelRefreshTests.swift: testAppServerSwitchesWhenTheLookupFindsANewCodex - a different path only; EnigmaTests/SubscriptionModelRefreshTests.swift: testAppServerWaitsForUnansweredRequestsAndFileHandlersBeforeSwitching - what counts as busy; EnigmaTests/SubscriptionModelRefreshTests.swift: testFileModeChecksANewCodexAgain - a different path only; EnigmaTests/SubscriptionModelRefreshTests.swift: testAnOldCodexStillStreamingIsNotAskedForTheListAndTheRunRetries - the daily check

**Suggestion:** Store what the file was, not only where: the resolved path plus its modification date or inode, in one struct used by both launchedExecutable and fileModeVerifiedExecutable. Add a test that replaces the file at the same path.

### F8-01 · Connection to the Codex app server

**Fragile** · actor CodexAppServer · optional-as-state, task-handle, generation-token, flag-cluster

One long-lived Codex program answers every ChatGPT request over its input and output pipes. It is off, starting, ready, or closed, and that has to be read from ten separate fields. There are two of these: one for chat and one for turns with tools and files.

**Kept in**

- `process` (`CodexAppServer.swift:197`): the running program; nil when closed
- `input` (`CodexAppServer.swift:198`): writer to its standard input
- `readerTask` (`CodexAppServer.swift:199`): reads its output
- `startupTask` (`CodexAppServer.swift:200`): set from the first request until the connection closes, so also means "started"
- `startupID` (`CodexAppServer.swift:201`): which start this is
- `generation` (`CodexAppServer.swift:202`): which program an event belongs to
- `buffer` (`CodexAppServer.swift:203`): half a line of output
- `userAgent` (`CodexAppServer.swift:215`): what the program calls itself
- `isStarting` (`CodexAppServer.swift:217`): the startup task has not finished
- `isClosed` (`CodexAppServer.swift:569`): the writer has given up

**States**

- Off: process == nil, startupTask == nil
- Starting: startupTask set, isStarting == true; process is set once launch() has run
- Ready: startupTask set and finished, isStarting == false, process running
- Dead, not noticed yet: process no longer running, but the end of its output has not arrived, so startupTask is still set

**Moves**

- Off → Starting: first request (`CodexAppServer.swift:398`)
- Starting → Ready: initialize was answered (`CodexAppServer.swift:402`)
- Starting → Off: launch or initialize failed (`CodexAppServer.swift:404`)
- Ready → Off: output ended (`CodexAppServer.swift:536`)
- Ready → Off: a write failed (`CodexAppServer.swift:492`)
- Ready → Off: unreadable or too much output (`CodexAppServer.swift:499`)
- Ready → Off: sign-in or sign-out finished (`CodexAppServer.swift:344`)
- Ready → Off: a newer Codex should take over and nothing is running (`CodexAppServer.swift:368`)

**Wrong states that can happen**

- **a program is running while startupTask is nil and isStarting is false**
  - How: Only in a window of microseconds. start() creates the startup task (387) and waits. If disconnect() is already queued on the actor, it runs before the task's first line, and close() clears startupTask. The task then still runs launch() (388), because nothing checks that startupID is still its own. The next request finds startupTask nil (384) and launches a second program over the first. Only a sign-in or sign-out calls disconnect() in the app.
  - You would see: A request on the first program would wait 60 seconds and then say Codex took too long. The first program ends once its input is let go. Nobody is likely to have seen it.
  - Code: `CodexAppServer.swift:384`, `CodexAppServer.swift:387`, `CodexAppServer.swift:388`, `CodexAppServer.swift:344`, `CodexAppServer.swift:547`, `CodexAppServer.swift:429`, `CodexSubscriptionClient.swift:15`, `CodexSubscriptionClient.swift:91`

**Not settled by reading**

- the program has ended but the connection still counts as started. write() throws "disconnected" when the program is not running (484) but does not close the connection. That waits for the end of the output (534). If something Codex started still holds that pipe, the end never comes and every later request fails. A test with a fake Codex that leaves a child holding standard output would settle it. Effect if so: Every ChatGPT request would fail with "disconnected" until Enigma is restarted.

**Checked and ruled out**

- an event of an old program changes the new one: Every event carries the generation of its program and is dropped when that has changed.

**Why this rating:** It holds because close() clears every field in one place and every event checks the generation. The start is the one step that does not check whether it is still wanted.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testAppServerInitializesAndCorrelatesARealPipeResponse - start and answer; EnigmaTests/CodexSubscriptionTests.swift: testAppServerEOFDisconnectsAnUnansweredRequest - ready to off; EnigmaTests/SubscriptionModelRefreshTests.swift: testARestartRequestedDuringStartupWaitsAndBothRequestsSucceed - restart while starting; EnigmaTests/SubscriptionModelRefreshTests.swift: testACodexThatStopsReadingCannotBlockTimeoutsOrDisconnect - a blocked writer; EnigmaTests/SubscriptionModelRefreshTests.swift: testACodexThatClosesItsInputDisconnectsInsteadOfTimingOut - failed write

**Suggestion:** enum Connection { case off, starting(id, Task), ready(Running) } where Running holds the process, writer, reader, generation and user agent. Check the id at the top of the startup task, and close when a write finds the program gone.

### F8-07 · Enigma's own copy of Codex on disk

**Fragile** · CodexRuntime (files in Application Support, two UserDefaults keys, one lock) · persisted, derived-ladder, timing, distributed

Whether the pinned Codex is missing, being installed, whole, damaged, or beaten by another version is read from folder names and which files are in them. A failed quiet install then waits a day.

**Kept in**

- `folderName` (`CodexRuntimeInstaller.swift:96`): the pinned version's folder
- `installedExecutable` (`CodexRuntimeInstaller.swift:99`): pinned and whole: both programs are there
- `isPinnedDamaged` (`CodexRuntimeInstaller.swift:106`): codex is there but its helper is not
- `olderVersionFolders` (`CodexRuntimeInstaller.swift:136`): older copies
- `hasUsableNewerVersion` (`CodexRuntimeInstaller.swift:168`): a newer copy from another build
- `staging` (`CodexRuntimeInstaller.swift:419`): an install in progress, or one that was cut off
- `quietInstall` (`CodexRuntimeInstaller.swift:185`): a background install is running in this process
- `version` (`CodexRuntimeInstaller.swift:177`): the version that last failed
- `date` (`CodexRuntimeInstaller.swift:178`): when it failed

**States**

- None: no usable folder
- Older only: an older folder with bin/codex
- Pinned, damaged: bin/codex without bin/codex-code-mode-host
- Newer only: a newer folder from another build
- Installing: .staging-<id> exists; quietInstall == true when it is a background install
- Failed, waiting a day: both keys saved for this version
- Pinned, whole: both programs in the pinned folder

**Moves**

- None → Installing: Sign in with no Codex on this Mac (`CloudSettingsModel.swift:658`)
- Older only → Installing: launch (`CodexRuntimeInstaller.swift:216`)
- Pinned, damaged → Installing: launch or the daily check (`CodexRuntimeInstaller.swift:382`)
- Installing → Pinned, whole: the checked folder is moved into place (`CodexRuntimeInstaller.swift:475`)
- Installing → Failed, waiting a day: the package was bad (`CodexRuntimeInstaller.swift:388`)
- Failed, waiting a day → Installing: a day later (`CodexRuntimeInstaller.swift:193`)
- Installing → None: cut off by a crash: the staging folder goes a day later (`CodexRuntimeInstaller.swift:403`)
- Pinned, whole → Pinned, whole: next launch removes older copies (`CodexRuntimeInstaller.swift:214`)

**Wrong states that can happen**

- **two installs of the same version run at once in one Enigma**
  - How: quietInstall only guards background installs. 1. The pinned copy is damaged, which counts as no Codex (CodexAppServer 126). 2. Launch starts a background install. 3. The person presses Sign in, finds no Codex, and starts another install that does not look at quietInstall. Both download the package. The later one finds the first's copy and uses it.
  - You would see: About 136 MB is downloaded twice. The result is right. It needs a damaged copy, so it is rare.
  - Code: `CodexRuntimeInstaller.swift:185`, `CodexRuntimeInstaller.swift:209`, `CodexRuntimeInstaller.swift:216`, `CodexRuntimeInstaller.swift:224`, `CloudSettingsModel.swift:654`, `CloudSettingsModel.swift:658`, `CodexRuntimeInstaller.swift:412`, `CodexRuntimeInstaller.swift:472`

**Not settled by reading**

- one install removes the copy another just put in place. Between the check (472) and the removal (473) another install can move its copy in. The removed copy is replaced at once by an identical one (475). It needs two installs to reach the same few lines together. Effect if so: None expected: the files are the same and at the same path.

**Why this rating:** launchStep, dailyStep, the lookup order and install() each work out the phase from the same files on their own. A new phase, as "damaged" was, has to be added to all four.

**Tests today:** EnigmaTests/CloudToolInstallTests.swift: testLaunchStepCleansUpOnlyOnceThePinnedVersionIsInstalled - launch decision; EnigmaTests/CloudToolInstallTests.swift: testLaunchUpgradesQuietlyBacksOffAfterAFailureAndKeepsTheOlderCopy - failure and retry; EnigmaTests/CloudToolInstallTests.swift: testInstallKeepsACopyAnotherInstanceAlreadyMovedIntoPlace - second install; EnigmaTests/CloudToolInstallTests.swift: testInstallReplacesADamagedCopy - damaged; EnigmaTests/CloudToolInstallTests.swift: testInstallRemovesOnlyStaleStagingBeforeDownloading - cut-off install; EnigmaTests/SubscriptionModelRefreshTests.swift: testADailyInstallWaitsForAQuietInstallAlreadyRunning - background lock

**Suggestion:** One function that reads the folder once and returns enum BuiltInCodex { missing, damaged, older([..]), newer, whole }, used by all four. Let the sign-in install join a running background install.

### F8-09 · One Claude Code process

**Fragile** · ClaudeCodeProcess · flag-cluster, optional-as-state, persisted

Claude Code is started for each question or sign-in check. Its input can be open or closed, its error output open or closed, and the program running or ended, each on its own.

**Kept in**

- `process` (`ClaudeCodeSubscriptionClient.swift:270`): running or ended
- `errorClosed` (`ClaudeCodeSubscriptionClient.swift:275`): its error output has ended
- `errorTail` (`ClaudeCodeSubscriptionClient.swift:274`): the last errors it printed
- `writer` (`ClaudeCodeSubscriptionClient.swift:279`): its input; nil once closed or when there is none
- `lock` (`ClaudeCodeSubscriptionClient.swift:273`): guards the error output
- `writeLock` (`ClaudeCodeSubscriptionClient.swift:278`): guards the input
- `file` (`ClaudeCodeSubscriptionClient.swift:190`): the system prompt in a file while it runs

**States**

- Running, input open: writer set, process running
- Running, input closed: writer == nil, process running
- Ended, errors still arriving: process ended, errorClosed == false
- Ended: process ended, errorClosed == true

**Moves**

- Running, input open → Running, input closed: closeInput() (`ClaudeCodeSubscriptionClient.swift:351`)
- Running, input open → Ended, errors still arriving: the program exits (`ClaudeCodeSubscriptionClient.swift:306`)
- Ended, errors still arriving → Ended: its error output closes (`ClaudeCodeSubscriptionClient.swift:303`)
- Running, input closed → Ended: the reply is over, so it is ended (`CloudToolCalling.swift:946`)
- Running, input open → Ended: Stop during a write ends it (`ClaudeCodeSubscriptionClient.swift:339`)

**Wrong states that can happen**

- **a prompt file is deleted before Claude Code has read it**
  - How: Only when a second copy of Enigma is opened at the wrong moment, from another folder. Its launch deletes older prompt files (79) before it checks for a running copy (85), and when it then quits it deletes them all (158). A question the first copy started just before loses its file if Claude Code has not read it yet.
  - You would see: That one question would fail with Claude Code's own error. Sending it again works.
  - Code: `ApplicationDelegate.swift:79`, `ApplicationDelegate.swift:85`, `MoveToApplicationsPrompt.swift:225`, `ApplicationDelegate.swift:158`, `ClaudeCodeSubscriptionClient.swift:202`, `ClaudeCodeSubscriptionClient.swift:207`, `ClaudeCodeSubscriptionClient.swift:195`

**Not settled by reading**

- the program has ended and its answer arrived, but the sign-in check still fails as "took too long". account() has the whole answer (555) but then waits up to 5 seconds for the program to end and its error output to close (557, 379). If "claude auth status" leaves a child that holds the error output, for example an updater, that never happens and the check throws. Running it with a child that keeps standard error open would settle it. Effect if so: Settings would say Claude Code did not respond in time although the person is signed in.

**Why this rating:** Which of the three has closed, and in what order to wait for them, is known only to the callers.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testToolModeWriteToAnExitedCLIReportsItsExit - write after exit; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testClosedInputReportsTheCLIsExitWhenItFollows - closed input; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testAHungSignInCheckTimesOutAndCanBeCancelled - time limit; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testStopEndsAWriteTheCLIIsNotReading - blocked write; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testPromptFilesLeftByACrashGoAtLaunchAndTheRestAtQuit - prompt files

**Suggestion:** In account(), decode the answer first and wait for the exit only when it cannot be read. At quit, delete only the files this copy made.

### F8-12 · A newer model on trial

**Fragile** · NewestModelProvider, over CloudPreferencesStore · persisted, flag-cluster, distributed

When a provider lists a newer version of the chosen model, Enigma moves the choice to it. Until it has answered once, a refusal sends the question to the old model and moves the choice back. The state is two flags and a list, saved in settings.

**Kept in**

- `isAnnounced` (`CloudPreferencesStore.swift:10`): the person was told
- `isConfirmed` (`CloudPreferencesStore.swift:11`): the newer model has answered
- `modelMove` (`CloudPreferencesStore.swift:27`): the move, or nothing
- `refusedMoves` (`CloudPreferencesStore.swift:28`): moves undone since the last daily check
- `began` (`SubscriptionModelRefresh.swift:236`): this reply has started

**States**

- No move: no saved move
- On trial: isConfirmed == false
- Proven, not said: isConfirmed == true, isAnnounced == false
- Settled: both true: the saved move is deleted
- Refused: in refusedMoves, the choice is back on the old model

**Moves**

- No move → On trial: the list has a newer version (`CloudPreferencesStore.swift:116`)
- On trial → Proven, not said: first text or tool call, when another notice took the line (`SubscriptionModelRefresh.swift:171`)
- On trial → Settled: first text or tool call after the notice (`CloudPreferencesStore.swift:127`)
- On trial → Refused: the newer one was refused and the older one answered (`SubscriptionModelRefresh.swift:180`)
- Refused → No move: next daily check (`CloudPreferencesStore.swift:165`)
- Proven, not said → Settled: next request says it (`CloudPreferencesStore.swift:135`)

**Not settled by reading**

- a proven model is treated as still on trial. streamFiles checks isConfirmed (199) but run() does not (169). A move stays "proven, not said" while another notice takes its place, as the long-chat notice does on each message in Auto. run() is then only reached if that provider also has a refused move that day (141). So it needs two newer versions in one day, the first refused, plus such notices, plus a later error 400. No test covers it. Effect if so: One bad request would move the choice back to the older model and say the newer one did not work.

**Checked and ruled out**

- a reply that already started is sent again to the old model: hasBegun is set at the first text or tool call, and the fallback asks for it.

**Why this rating:** The two ways to send a request check different things, and "proven" is spread over two flags whose meaning lives in another file.

**Tests today:** EnigmaTests/CloudModelSelectionTests.swift: testAMoveIsSaidOnce - notice; EnigmaTests/CloudModelSelectionTests.swift: testARefusedVersionGoesBackAndAnswersOnce - refused; EnigmaTests/CloudModelSelectionTests.swift: testRefusedVersionsAreTriedAgainAtTheNextDailyRefresh - forgotten; EnigmaTests/CloudModelSelectionTests.swift: testAnEarlierVersionThatFailsTooKeepsTheMove - both fail; EnigmaTests/CloudModelSelectionTests.swift: testAToolThatRanIsNotRunAgain - started by a tool

**Suggestion:** enum Trial { case unproven, proven } with "said" kept apart, and one function "moveOnTrial(for: request)" that both run() and streamFiles() use.

### F8-13 · Who has the local model server

**Fragile** · actor LlamaServerVisionEngine · optional-as-state, generation-token, task-handle, timing

One llama.cpp server runs at a time and stays loaded for 60 seconds after its last use. Whether it is off, loading, busy, streaming or idle is read from which of four IDs is set.

**Kept in**

- `runtime` (`LlamaServerVisionEngine.swift:77`): the server process, once started
- `activeID` (`LlamaServerVisionEngine.swift:78`): the request that has the server
- `streamingID` (`LlamaServerVisionEngine.swift:80`): that request, once its reply is being written
- `idleTask` (`LlamaServerVisionEngine.swift:82`): the countdown to unloading
- `idleID` (`LlamaServerVisionEngine.swift:83`): which countdown counts
- `timedOutID` (`LlamaServerVisionEngine.swift:120`): a performance check that was stopped for taking too long
- `tokenizerUnavailable` (`LlamaServerVisionEngine.swift:81`): what this server cannot do; cleared for each new one
- `terminationObserver` (`LlamaServerVisionEngine.swift:905`): kills the server when Enigma quits

**States**

- Off: runtime == nil, activeID == nil
- Loading: activeID set; runtime nil, then set but not answering yet
- Busy: activeID set, streamingID == nil, server answers
- Streaming: streamingID == activeID
- Idle, loaded: activeID == nil, runtime set, idleID and idleTask set
- Left behind: Enigma crashed; the server still runs without it

**Moves**

- Off → Loading: a request takes the server (`LlamaServerVisionEngine.swift:690`)
- Loading → Busy: the server answers (`LlamaServerVisionEngine.swift:822`)
- Busy → Streaming: the reply starts (`LlamaServerVisionEngine.swift:556`)
- Streaming → Idle, loaded: the reply ends or is stopped (`LlamaServerVisionEngine.swift:167`)
- Idle, loaded → Busy: the next request (`LlamaServerVisionEngine.swift:690`)
- Idle, loaded → Idle, loaded: the person types: the countdown starts again (`LlamaServerVisionEngine.swift:626`)
- Idle, loaded → Off: 60 seconds passed (`LlamaServerVisionEngine.swift:153`)
- Loading → Off: stopped or failed while loading (`LlamaServerVisionEngine.swift:175`)
- Busy → Off: the performance check took too long (`LlamaServerVisionEngine.swift:192`)
- Left behind → Off: the next launch kills it (`ApplicationDelegate.swift:72`)

**Wrong states that can happen**

- **an old countdown unloads the server right after it was extended**
  - How: Each countdown is told apart by an ID, but warm() starts the new one with the same ID as the old (626). If the old one has just ended its wait and is queued on the actor when the person types, cancelling it is too late, and its ID still matches (152). The window is microseconds at the 60-second mark.
  - You would see: The model loads again before the next reply, which takes some seconds longer.
  - Code: `LlamaServerVisionEngine.swift:624`, `LlamaServerVisionEngine.swift:625`, `LlamaServerVisionEngine.swift:626`, `LlamaServerVisionEngine.swift:749`, `LlamaServerVisionEngine.swift:750`, `LlamaServerVisionEngine.swift:152`
- **a server runs with no Enigma**
  - How: macOS does not end a child with its parent, so a crash leaves it. The next launch finds it by its folder and by having no parent.
  - You would see: Several gigabytes of memory stay in use until Enigma is opened again.
  - Code: `LlamaServerVisionEngine.swift:1076`, `LlamaServerVisionEngine.swift:1081`, `ApplicationDelegate.swift:72`

**Not settled by reading**

- two servers are in memory at once. close() asks the old server to end and is not waited for before the next one starts (771, 796). It is killed after 2 seconds at the latest. How long llama-server takes to end with a large model loaded would settle it; a measurement on a 16 GB Mac would do. Effect if so: When switching between large models, memory could run short for up to 2 seconds, and macOS could stop the new server.

**Checked and ruled out**

- a request takes the server from a reply that is still being written: takeServer() does end whatever has the server (687). ChatViewModel cancels a title and waits for a summary before it sends, and the engine cannot see that rule.
- a step after a wait goes on although the server was taken or unloaded: Every step checks activeID again after each wait.

**Why this rating:** It is right because each path sets the same four or five fields. The end of a request is written out by hand in more than one place next to release().

**Tests today:** EnigmaTests/LocalVisionTests.swift: testResidentRuntimeOldIdleDeadlineCannotInterruptFollowup - old countdown; EnigmaTests/LocalVisionTests.swift: testResidentRuntimeCancellationAndIdleCleanupReleaseTheChild - stop and idle; EnigmaTests/LocalVisionTests.swift: testAServerThatEndsWhileLoadingIsStartedOnceMore - failed load; EnigmaTests/LocalVisionTests.swift: testAPerformanceCheckThatTakesTooLongSaysSo - time limit; EnigmaTests/LocalVisionTests.swift: testOnlyAdoptedServersInEnigmasFolderAreOrphans - left behind; EnigmaTests/LocalToolStreamingTests.swift: testARequestReplacesOneThatIsStillRunning - replacement; EnigmaTests/LocalToolStreamingTests.swift: testARequestEndsTheIdleCountdownItFound - countdown; EnigmaTests/LocalToolStreamingTests.swift: testAStoppedPlainStreamKeepsTheServer - stop; EnigmaTests/LocalToolStreamingTests.swift: testCancellingBeforeTheStreamStartsStopsTheServer - stop while loading

**Suggestion:** enum Server { case off, loading(id), busy(id, Runtime), streaming(id, Runtime), idle(id, Task, Runtime) } with one function that ends a request. As a small fix, give warm() a new UUID at line 626.

### F8-14 · What the model has already read (warm-up)

**Fragile** · actor LlamaServerVisionEngine and ChatViewModel · task-handle, optional-as-state, distributed, timing

While the person types, Enigma loads the model and lets it read the start of the prompt, so the reply starts sooner. The engine remembers what was read, and ChatViewModel remembers separately when it last asked.

**Kept in**

- `warmUp` (`LlamaServerVisionEngine.swift:84`): a warm-up that is running
- `cachedPrefix` (`LlamaServerVisionEngine.swift:87`): what the server has read; nil when unknown
- `warmUpTask` (`ChatViewModel.swift:509`): the same warm-up, seen from the chat
- `lastWarmUp` (`ChatViewModel.swift:512`): when it last asked, for which model
- `unwarmableModelID` (`ChatViewModel.swift:514`): a model whose warm-up failed
- `draftDuringWarmUp` (`ChatViewModel.swift:516`): typing that came during a warm-up

**States**

- Cold: cachedPrefix == nil, warmUp == nil
- Warming: warmUp set
- Warm: cachedPrefix equals the next prompt's start
- Warm for something else: cachedPrefix is another prompt's start
- Do not try: unwarmableModelID is the model

**Moves**

- Cold → Warming: the person types (`LlamaServerVisionEngine.swift:635`)
- Warming → Warm: the server has read it (`LlamaServerVisionEngine.swift:661`)
- Warming → Do not try: it could not load (`ChatViewModel.swift:1205`)
- Warm → Warm for something else: a tool turn with another start (`LlamaServerVisionEngine.swift:557`)
- Warm → Cold: a request that says nothing about its start (`LlamaServerVisionEngine.swift:691`)
- Warm for something else → Warming: the person types (`LlamaServerVisionEngine.swift:634`)

**Wrong states that can happen**

- **it says "read" although the server had only begun to read**
  - How: A tool turn sets cachedPrefix (557) before it sends the prompt (567). If the person presses Stop while the prompt is being read, stop() keeps the server and the claim. The next warm-up sees the claim and does nothing (623).
  - You would see: The next reply starts a little slower than it needs to: the unread part is read then.
  - Code: `LlamaServerVisionEngine.swift:556`, `LlamaServerVisionEngine.swift:557`, `LlamaServerVisionEngine.swift:567`, `LlamaServerVisionEngine.swift:175`, `LlamaServerVisionEngine.swift:165`, `LlamaServerVisionEngine.swift:623`, `LlamaServerVisionEngine.swift:628`
- **the chat counts a warm-up that never happened**
  - How: warm() answers true when the server is busy, though it did nothing (622). ChatViewModel has already noted the time (1200) and skips typing for the next 10 seconds (1168). After a title this is put right (3611). After a summary written in the background on this Mac it is not (3404 to 3408).
  - You would see: If the person types while a summary is written and then sends within those seconds, the reply starts slower.
  - Code: `LlamaServerVisionEngine.swift:622`, `ChatViewModel.swift:1200`, `ChatViewModel.swift:1167`, `ChatViewModel.swift:1168`, `ChatViewModel.swift:3405`, `ChatViewModel.swift:3407`, `ChatViewModel.swift:3611`

**Checked and ruled out**

- a request ends the warm-up it needed: A request waits for a running warm-up, and stopping the request stops both.

**Why this rating:** Two objects each keep half of "is it warm", and the engine's answer of true means three things: warmed, already warm, or did not try.

**Tests today:** EnigmaTests/LocalToolStreamingTests.swift: testWarmUpLoadsTheServerAndReadsTheTurnsPrefix - warming; EnigmaTests/LocalToolStreamingTests.swift: testWarmingTheSamePrefixTwiceReadsItOnce - already warm; EnigmaTests/LocalToolStreamingTests.swift: testWarmUpRereadsALoadedServerWhosePrefixChanged - something else; EnigmaTests/LocalToolStreamingTests.swift: testATurnSentDuringAWarmUpWaitsForItInsteadOfRestartingTheServer - send during it; EnigmaTests/LocalToolStreamingTests.swift: testStoppingATurnThatWaitsForAWarmUpStopsBoth - stop; EnigmaTests/LocalToolStreamingTests.swift: testAWarmUpThatCannotLoadSaysSo - failure; EnigmaTests/LocalToolStreamingTests.swift: testATooLongToolTurnLeavesThePromptCacheAsItWas - refused turn

**Suggestion:** Let warm() return enum { warmed, alreadyWarm, busy, failed }, and note the time only for the first two. Set cachedPrefix once the first piece of the reply arrives.

### F8-15 · One file download and its retries

**Fragile** · ResumableArtifactTransfer and ArtifactTransferDelegate · continuation, flag-cluster, timing

A file is fetched in attempts. Each attempt continues from the bytes on disk, and a loop decides whether to try again, wait or give up. The attempt's state is spread over about ten fields shared by a lock.

**Kept in**

- `written` (`ResumableArtifactTransfer.swift:334`): bytes on disk
- `offset` (`ResumableArtifactTransfer.swift:335`): where this attempt began
- `accepted` (`ResumableArtifactTransfer.swift:336`): the server's answer fits
- `failure` (`ResumableArtifactTransfer.swift:337`): why Enigma itself ended the attempt
- `cancelled` (`ResumableArtifactTransfer.swift:338`): the person cancelled
- `task` (`ResumableArtifactTransfer.swift:339`): the running attempt
- `continuation` (`ResumableArtifactTransfer.swift:340`): the loop, waiting for the attempt
- `unknownLengthStart` (`ResumableArtifactTransfer.swift:346`): set when the server did not say how long its answer is
- `attemptsWithoutProgress` (`ResumableArtifactTransfer.swift:183`): decides the wait
- `failedConnections` (`ResumableArtifactTransfer.swift:184`): decides giving up
- `refusals` (`ResumableArtifactTransfer.swift:185`): decides giving up
- `highWaterMark` (`ResumableArtifactTransfer.swift:190`): the furthest the file has reached

**States**

- Asking: task set, accepted == false, failure == nil
- Receiving: accepted == true, failure == nil
- Ending: failure or cancelled set, continuation still set
- Waiting to retry: no task; the loop sleeps
- Whole: written == expectedByteCount
- Given up: a counter reached its limit

**Moves**

- Asking → Receiving: the answer fits (`ResumableArtifactTransfer.swift:410`)
- Asking → Ending: the answer does not fit (`ResumableArtifactTransfer.swift:413`)
- Receiving → Ending: too slow: try another connection (`ResumableArtifactTransfer.swift:435`)
- Receiving → Whole: the last byte (`ResumableArtifactTransfer.swift:201`)
- Ending → Asking: it was only slow (`ResumableArtifactTransfer.swift:215`)
- Ending → Waiting to retry: a lost connection (`ResumableArtifactTransfer.swift:232`)
- Waiting to retry → Asking: the wait is over (`ResumableArtifactTransfer.swift:197`)
- Ending → Given up: too many tries without a new byte (`ResumableArtifactTransfer.swift:220`)

**Not settled by reading**

- bytes that are not the model stay at the start of the file. When an answer has no stated length and ends normally but short, its bytes are cut off again (462). When it ends with a lost connection they stay, since only a normal end is checked. The next attempt continues after them, and the finished file fails its checksum. PartialDownload retries from the start only if there were bytes before this install (428). A web page is refused earlier by its type (253), so it needs a proxy that sends something else, in pieces, and then drops. A test server that does so would settle the code; how often networks do is not known. Effect if so: After gigabytes the install says the file is damaged and has to be started again.

**Checked and ruled out**

- the waiting loop is resumed twice or never: The continuation is taken out under the lock at the one place an attempt ends, and a cancel that comes before the start is remembered.
- a server that always starts over keeps the loop going forever: Only bytes past the furthest point count as progress.

**Why this rating:** The rules hold and are well tested, but "why did this attempt end" is split between failure, cancelled, accepted and the system's error, and the order they are read in decides the outcome.

**Tests today:** EnigmaTests/ResumableArtifactTransferTests.swift: testDroppedConnectionResumesWithRangeRequestOnTheOriginalURL - resume; EnigmaTests/ResumableArtifactTransferTests.swift: testServerIgnoringRangeRestartsTheFileFromZero - start over; EnigmaTests/ResumableArtifactTransferTests.swift: testServerThatAlwaysIgnoresRangeAndDropsExhaustsTheBudget - give up; EnigmaTests/ResumableArtifactTransferTests.swift: testProgressResetsTheRetryBudget - counters; EnigmaTests/ResumableArtifactTransferTests.swift: testAPageOfUnknownLengthNeverStaysInTheFile - normal end only; EnigmaTests/ResumableArtifactTransferTests.swift: testCancellationDuringBackoffThrowsPromptly - cancel while waiting; EnigmaTests/ResumableArtifactTransferTests.swift: testARefusedResumeStartsOverOnce - refused

**Suggestion:** enum Attempt { asking, receiving(lengthKnown), ended(Reason) } in the delegate. Cut an answer of unknown length back on every end, or retry a checksum failure once from the start.

### F8-17 · A model package on disk, from download to delete

**Fragile** · LocalModelCatalog and LocalModelInstallationStore · persisted, distributed, call-order

How far an install or a delete got is told by file names: partial, in a staging folder, in its final name, or set aside for deletion. The installed list, one small file, is what makes a package count.

**Kept in**

- `prefix` (`LocalModelManifest.swift:380`): .partial-<checksum>: part of a file, kept for a week
- `stagingPrefix` (`LocalModelInstallationStore.swift:92`): .download-<id>: a package being put together
- `path` (`LocalModelInstallationStore.swift:163`): .installing-<id>: an import being copied
- `fileName` (`LocalModelInstallationStore.swift:151`): model-<id>: the final name
- `deletionPrefix` (`LocalModelInstallationStore.swift:387`): .deleting-<id>-<name>: set aside
- `recordURL` (`LocalModelInstallationStore.swift:80`): the installed list
- `libraryLock` (`LocalModelInstallationStore.swift:87`): one change at a time in this process
- `lock` (`LocalModelManifest.swift:394`): held while a file downloads, dropped by macOS on a crash

**States**

- Not here: no file
- Partly downloaded: .partial-<checksum>
- Being put together: .download-<id> with a lock
- In place, not listed: model-<id> exists, no record names it
- Installed: the list names it
- Being deleted: .deleting-<id>-<name>

**Moves**

- Not here → Partly downloaded: download starts (`LocalModelManifest.swift:257`)
- Partly downloaded → Being put together: whole and checked (`LocalModelManifest.swift:335`)
- Being put together → In place, not listed: moved to its final name (`LocalModelInstallationStore.swift:184`)
- In place, not listed → Installed: the list is saved (`LocalModelInstallationStore.swift:198`)
- In place, not listed → Being put together: saving failed: moved back (`LocalModelInstallationStore.swift:201`)
- Partly downloaded → Not here: cancelled, or a week old (`LocalModelManifest.swift:451`)
- Installed → Being deleted: Delete (`LocalModelInstallationStore.swift:311`)
- Being deleted → Not here: the list is saved, then the files go (`LocalModelInstallationStore.swift:337`)
- Being deleted → Installed: cut off before the list was saved: undone at a launch a day later (`LocalModelInstallationStore.swift:448`)

**Wrong states that can happen**

- **files stay in place although no record names them**
  - How: Two ways. 1. Enigma is killed between moving the files and saving the list, or, on an update, between saving the list and removing the old files. That takes well under a second. 2. The list cannot be read and the person chooses "Start a new list": the message says the files stay. The launch clean-up leaves these names alone on purpose (389 to 392).
  - You would see: Gigabytes stay on the disk, and no screen in Enigma shows or removes them.
  - Code: `LocalModelInstallationStore.swift:184`, `LocalModelInstallationStore.swift:198`, `LocalModelInstallationStore.swift:216`, `LocalModelInstallationStore.swift:126`, `ChatViewModel.swift:675`, `LocalModelInstallationStore.swift:391`
- **a model disappears from the list and comes back a day later**
  - How: Only if Enigma is killed in the middle of a delete. The list still names the model, but its file has the "being deleted" name. The first launch more than a day later gives it its name back.
  - You would see: A model the person deleted is there again. Nothing is lost.
  - Code: `LocalModelInstallationStore.swift:311`, `LocalModelInstallationStore.swift:326`, `LocalModelInstallationStore.swift:422`, `LocalModelInstallationStore.swift:448`

**Checked and ruled out**

- two copies of Enigma write one partial file: The second one does not get the lock and downloads into its own staging folder.
- the launch clean-up removes a package that is being put together: It needs the folder's lock, and leaves new folders alone for a minute.

**Why this rating:** Seven name patterns in two files have to agree with the clean-up in a third place. Each new kind of leftover needs its own rule there.

**Tests today:** EnigmaTests/LocalModelInstallationStoreTests.swift: testAbandonedStagingIsRemovedAndEverythingElseStays - clean-up; EnigmaTests/LocalModelInstallationStoreTests.swift: testAnInterruptedDeleteIsUndoneAndAnUnreadableLibraryKeepsIt - cut-off delete; EnigmaTests/LocalModelInstallationStoreTests.swift: testCopyMoveAndMetadataFailuresLeaveExistingLibraryByteForByteIntact - failed install; EnigmaTests/LocalModelInstallationStoreTests.swift: testAFailedMoveInstallPutsTheFilesBack - moved back; EnigmaTests/LocalModelInstallationStoreTests.swift: testDeletionFailuresRestoreTheCompleteLibrary - failed delete; EnigmaTests/LocalModelInstallationStoreTests.swift: testCleanupFailureAfterCommitLeavesTheNewModelUsable - after the list is saved; EnigmaTests/LocalVisionTests.swift: testTwoInstallsNeverShareAPartial - lock; EnigmaTests/LocalVisionTests.swift: testAPartialSurvivesFailuresThatArentItsOwn - kept partial; EnigmaTests/LocalVisionTests.swift: testCancellingGuidedDownloadRemovesPartialPackage - cancel

**Suggestion:** One enum of leftover kinds that both makes the names and decides their age and lock rule. A list in Settings of model files that no record names, with a way to remove them, would close the first case.

### F8-19 · The check of this Mac

**Fragile** · LocalModelAdvisor (main actor) · flag-cluster, optional-as-state

Enigma measures memory, disk and speed to recommend models. A check can be asked for again while one runs, and it then runs once more. Callers that ask during a check are not made to wait.

**Kept in**

- `hardware` (`LocalModelAdvisor.swift:9`): the numbers; nil until the first check ends
- `isDetecting` (`LocalModelAdvisor.swift:13`): a check runs
- `initialized` (`LocalModelAdvisor.swift:20`): start() was called
- `detectsAgain` (`LocalModelAdvisor.swift:21`): another was asked for meanwhile
- `remeasuresAgain` (`LocalModelAdvisor.swift:23`): and it should measure the speed too
- `failedBandwidthTests` (`LocalModelAdvisor.swift:28`): Macs whose speed test failed since launch
- `isOnboardingPresented` (`LocalModelAdvisor.swift:14`): the model sheet is open
- `hasCheckedMac` (`WelcomeSetup.swift:20`): setup's own "a check has ended"

**States**

- Not checked: hardware == nil, isDetecting == false
- First check: hardware == nil, isDetecting == true
- Checked: hardware set, isDetecting == false
- Checking again: hardware set and old, isDetecting == true
- One more wanted: isDetecting and detectsAgain

**Moves**

- Not checked → First check: the main window or the Models page opens (`LocalModelAdvisor.swift:54`)
- First check → Checked: done (`LocalModelAdvisor.swift:104`)
- Checked → Checking again: asked for (`LocalModelAdvisor.swift:72`)
- Checking again → One more wanted: asked for meanwhile (`LocalModelAdvisor.swift:68`)
- One more wanted → Checking again: the running one ended (`LocalModelAdvisor.swift:109`)

**Not settled by reading**

- "not checked yet" is shown as "no suitable model found". Without numbers there are no recommendations (118, 119), and the Models page and the model sheet read that as "none fits". Launch shows the main window, which starts the first check, so the page or the sheet has to be opened before that check ends. replayOnboarding() is not made to wait for it. Timing the first check on a slow Mac after launch would settle whether a person can be that quick. Effect if so: The page would say no model fits this Mac, and correct itself when the check ends.
- a download is allowed on old numbers. confirmDownload() asks for a fresh check, but during a running one it goes on at once with the old numbers. The download itself checks memory and disk again, so nothing should break. If the first check had not ended, it would say the model no longer fits; the buttons are not shown before then. A test that calls it during a held check would settle it. Effect if so: At worst a wrong message, or a refusal a moment later.

**Why this rating:** "await detectHardware()" looks as if the numbers are fresh afterwards, and that is not so during a check. WelcomeSetup had to add its own waiting loop for it (WelcomeSetup 66).

**Tests today:** EnigmaTests/LocalInferenceTests.swift: testACheckAskedForDuringAnotherRunsAfterIt - one more; EnigmaTests/LocalInferenceTests.swift: testARemeasureAskedForDuringACheckIsKept - and the speed; EnigmaTests/LocalBandwidthProbeTests.swift: testBandwidthIsMeasuredOncePerFingerprintAndPowerMode - speed test; EnigmaTests/LocalBandwidthProbeTests.swift: testFailedProbeLeavesBandwidthNil - failed speed test; EnigmaTests/LocalModelSelectionTests.swift: testDownloadConfirmationRechecksCurrentResources - before a download

**Suggestion:** enum Check { never, running(Task, last: Hardware?), done(Hardware) }. Callers await the running task, and the pages show "Checking this Mac" until there are numbers.

### F8-05 · One ChatGPT turn over Codex

**Tidy** · CodexSubscriptionClient.stream · optional-as-state, flag-cluster, call-order

A reply goes through: check the account, listen, start a thread, start a turn, stream, finish. How far it got is held in optionals, and the cleanup reads them to decide what to undo.

**Kept in**

- `threadID` (`CodexSubscriptionClient.swift:196`): a thread exists on Codex
- `turnID` (`CodexSubscriptionClient.swift:197`): a turn is known to run
- `completed` (`CodexSubscriptionClient.swift:198`): Codex said the turn is done
- `toolStop` (`CodexSubscriptionClient.swift:199`): a tool or a card ended the turn
- `streamedText` (`CodexSubscriptionClient.swift:203`): some text was shown
- `reconnecting` (`CodexSubscriptionClient.swift:204`): Codex is trying again
- `step` (`CodexSubscriptionClient.swift:206`): the current paragraph
- `stepItemID` (`CodexSubscriptionClient.swift:207`): the message it belongs to

**States**

- Preparing: threadID == nil
- Thread open, no turn: threadID set, turnID == nil
- Turn running: turnID set, completed == false; reconnecting is a part of it
- Stopped by a tool: toolStop.error set
- Done: completed == true

**Moves**

- Preparing → Thread open, no turn: thread/start answered (`CodexSubscriptionClient.swift:260`)
- Thread open, no turn → Turn running: turn/start answered (`CodexSubscriptionClient.swift:305`)
- Turn running → Turn running: Codex lost its connection (`CodexSubscriptionClient.swift:349`)
- Turn running → Done: turn/completed (`CodexSubscriptionClient.swift:344`)
- Turn running → Stopped by a tool: a permission stop ends the loop (`CodexSubscriptionClient.swift:281`)
- Turn running → Preparing: error or Stop: the turn is interrupted and the thread left (`CodexSubscriptionClient.swift:388`)

**Wrong states that can happen**

- **the turn is cleaned up on a Codex that was started after it**
  - How: If Codex crashes mid-reply, the connection closes and the stream throws. The cleanup then sends turn/interrupt, and any request starts Codex when none is running. The new one knows neither the turn nor the thread, and both errors are ignored.
  - You would see: Nothing the person sees. A new Codex starts a little early.
  - Code: `CodexAppServer.swift:553`, `CodexSubscriptionClient.swift:388`, `CodexSubscriptionClient.swift:392`, `CodexAppServer.swift:236`

**Not settled by reading**

- a turn runs on Codex while turnID is nil. turn/start is not cancelled by Stop, so Enigma normally learns the turn and interrupts it. But if its answer takes over 60 seconds, the request times out, turnID stays nil and only "unsubscribe" is sent (392). Whether Codex then ends the turn by itself is not in this code. Codex's documentation for thread/unsubscribe would settle it. Effect if so: Codex would go on writing a reply nobody sees, using the person's plan.

**Why this rating:** The cleanup reads three variables to work out how far the turn got. One enum would say it and carry the IDs.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testStopInterruptsEvenWhenTurnStartResponseIsStillPending - Stop before the turn is known; EnigmaTests/CodexSubscriptionTests.swift: testReconnectingEndsBeforeCodexsNextThinking - reconnecting; EnigmaTests/CodexSubscriptionTests.swift: testPartialTextIsPreservedWhenCodexReportsFailure - failure; EnigmaTests/CodexSubscriptionTests.swift: testCodexMessagesStopStillInterruptsTheTurn - stopped by a tool; EnigmaTests/CodexSubscriptionTests.swift: testCodexRestartDeliversNothing - held-back result

**Suggestion:** enum Progress { case preparing, thread(id), turn(thread, id), done(thread) }, set in the loop and read once by the cleanup.

### F8-08 · The life of a helper program

**Tidy** · HelperProcess · flag-cluster, timing, call-order

Codex, Claude Code, the model server, tar and the person's shell all run through this one class. It is not started, running, asked to stop, or ended.

**Kept in**

- `pid` (`HelperProcess.swift:26`): 0 before it starts
- `isRunning` (`HelperProcess.swift:27`): running
- `ending` (`HelperProcess.swift:29`): how it ended; 0 before that too
- `state` (`HelperProcess.swift:31`): the lock over the three
- `terminationHandler` (`HelperProcess.swift:23`): called once at the end; must be set before run()
- `timedOut` (`HelperProcess.swift:158`): a setup tool was stopped for taking too long

**States**

- Not started: pid == 0, isRunning == false, ending == 0
- Running: isRunning == true
- Asked to stop: still isRunning == true; a detached task will kill it after 2 seconds
- Ended: isRunning == false, ending as waitpid gave it

**Moves**

- Not started → Running: run() (`HelperProcess.swift:42`)
- Running → Asked to stop: terminateThenKill() (`HelperProcess.swift:133`)
- Asked to stop → Ended: it obeys, or is killed (`HelperProcess.swift:136`)
- Running → Ended: it exits by itself (`HelperProcess.swift:62`)
- Running → Asked to stop: a setup tool reached its time limit (`HelperProcess.swift:161`)

**Wrong states that can happen**

- **"not started" and "ended well" look the same**
  - How: Before run(), isRunning is false and the status is 0, which is also what a clean exit gives. Every caller today starts the program before it asks.
  - You would see: None today. A caller that asked too early would read success.
  - Code: `HelperProcess.swift:27`, `HelperProcess.swift:29`, `HelperProcess.swift:36`

**Checked and ruled out**

- a stop that arrives before the start is lost: signal() does nothing before the start, but runTool checks for a cancel right after run() and the other users start and stop on one actor or in an init.
- a signal reaches another program that got the same number: The exit is collected and the signal sent under the same lock.

**Why this rating:** Correct and small, but three values stand for one state, and one state ("asked to stop") has no name at all.

**Tests today:** EnigmaTests/HelperProcessTests.swift: testAProgramThatCannotStartSaysWhy - failed start; EnigmaTests/HelperProcessTests.swift: testQuickHelpersAreAllNoticed - very short runs; EnigmaTests/CloudToolInstallTests.swift: testASetupToolsOutputEnvironmentAndTimeLimit - time limit; EnigmaTests/CloudToolInstallTests.swift: testCancellingASetupToolIsNotATimeout - cancel; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testAChildThatIgnoresTerminationIsKilled - kill

**Suggestion:** enum State { case idle, running(pid_t), ended(Int32) } in the lock, with terminationStatus optional until it has ended.

### F8-10 · Where the shell says a tool is

**Tidy** · LoginShellToolLookup · optional-as-state, task-handle, generation-token

For Codex and Claude Code, Enigma asks the person's shell once. The answer is not asked, being asked, not found or a path, held as an optional inside an optional plus a second dictionary.

**Kept in**

- `answers` (`CommandLineToolLocator.swift:102`): no entry: not known; nil: not found; a string: found
- `lookups` (`CommandLineToolLocator.swift:103`): a shell that is running now
- `lock` (`CommandLineToolLocator.swift:101`): guards both
- `continuation` (`CommandLineToolLocator.swift:201`): one shell run's single end: exited or timed out

**States**

- Not known: no entry in either dictionary
- Asking: an entry in lookups
- Not found: answers[tool] == .some(nil)
- Found: answers[tool] is a path

**Moves**

- Not known → Asking: resolve() (`CommandLineToolLocator.swift:145`)
- Asking → Found: the shell printed a path (`CommandLineToolLocator.swift:150`)
- Asking → Not found: the shell exited without one (`CommandLineToolLocator.swift:150`)
- Asking → Not known: it timed out (`CommandLineToolLocator.swift:152`)
- Not found → Not known: Check again (`CommandLineToolLocator.swift:128`)

**Wrong states that can happen**

- **"Check again" gets an answer from before the install**
  - How: If a lookup is already running, there is nothing to forget yet, and the check joins it. It may have started before the person installed the tool.
  - You would see: It says the tool is not found once more. The next Check again is right. The lookup lasts at most 5 seconds.
  - Code: `CommandLineToolLocator.swift:128`, `CommandLineToolLocator.swift:139`, `CloudSettingsModel.swift:173`, `CloudSettingsModel.swift:174`

**Not settled by reading**

- an old "not found" is written back after it was forgotten. Two callers can wait for one lookup. If the second wakes up after "Check again" forgot the answer, it saves "not found" again (150); only the lookup's own entry is protected from a late waiter (152). That is a gap of microseconds. A test with two waiters and a gate between them would settle it. Effect if so: The check would say not found without asking.

**Why this rating:** Four plain states are packed into [String: String?] and a second dictionary, so the code needs ".some(.none)" and String?? to tell them apart.

**Tests today:** EnigmaTests/CloudToolInstallTests.swift: testLoginShellAnswerIsParsedAndCachedForTheSession - found; EnigmaTests/CloudToolInstallTests.swift: testLoginShellTimeoutIsRetriedButADefiniteNotFoundIsCached - timed out and not found; EnigmaTests/CloudToolInstallTests.swift: testForgettingNotFoundAsksAgainButKeepsAFoundPath - forget

**Suggestion:** One dictionary of enum Answer { asking(id, Task), notFound, found(String) }. Save an answer only while the entry is still that lookup. Let Check again start a new one.

### F8-18 · The installed models and the chosen one

**Tidy** · LocalModelInstallationStore · persisted, optional-as-state

The list holds the models and the ID of the one in use. A model counts only if its files can be read at that moment, so "chosen" and "usable" can differ.

**Kept in**

- `selectedModelID` (`LocalModelInstallationStore.swift:75`): the one in use
- `models` (`LocalModelInstallationStore.swift:76`): the records
- `unread` (`LocalModelInstallationStore.swift:28`): a record this version cannot read
- `needsNewModelList` (`ChatViewModel.swift:146`): the list itself cannot be read

**States**

- None: no list, or an empty one
- Chosen and usable: selectedModelID names a record whose files are there
- Chosen, not usable: it names a record that is unread or whose file is gone
- List unreadable: loadLibrary() throws

**Moves**

- None → Chosen and usable: first install (`LocalModelInstallationStore.swift:195`)
- Chosen and usable → Chosen and usable: another one is picked (`LocalModelInstallationStore.swift:257`)
- Chosen and usable → Chosen, not usable: its file is removed in Finder (`LocalModelInstallationStore.swift:521`)
- Chosen, not usable → Chosen and usable: the person picks one (`LocalModelInstallationStore.swift:257`)
- Chosen and usable → None: the last one is deleted (`LocalModelInstallationStore.swift:323`)
- List unreadable → None: Start a new list (`LocalModelInstallationStore.swift:126`)

**Wrong states that can happen**

- **other models are installed, but none counts as chosen**
  - How: Someone deletes the chosen model's file in Finder, or opens an older Enigma that cannot read that record. installedModel() gives nothing (239, 520), while installedModels() still lists the others (245). Only Delete picks a new one by itself (323).
  - You would see: Questions for this Mac ask for a model although Settings lists some. Picking one fixes it.
  - Code: `LocalModelInstallationStore.swift:238`, `LocalModelInstallationStore.swift:239`, `LocalModelInstallationStore.swift:520`, `LocalModelInstallationStore.swift:521`, `LocalModelInstallationStore.swift:245`, `LocalModelInstallationStore.swift:323`

**Checked and ruled out**

- an unreadable list is taken for "no models" and written over: Install, select and delete all load it first and throw, and the chat checks it separately and says so.

**Why this rating:** The pair of functions gives up to four meanings in two optionals, and callers must ask a third function to see the last one.

**Tests today:** EnigmaTests/LocalModelInstallationStoreTests.swift: testOneUnreadableRecordHidesOnlyItself - unread record; EnigmaTests/LocalModelInstallationStoreTests.swift: testAnUnreadableListIsSetAsideOnlyWhenAsked - unreadable list; EnigmaTests/LocalModelInstallationStoreTests.swift: testCorruptMetadataCannotBeSilentlyReplacedWithANewLibrary - not written over; EnigmaTests/LocalModelInstallationStoreTests.swift: testDeletingSelectedModelRemovesItsBytesAndSelectsTheRemainingModel - delete; EnigmaTests/LocalInferenceTests.swift: testAModelGoneByTheTimeAQuestionIsPreparedAsksForAnother - gone while asking

**Suggestion:** One read that returns enum Library { empty, unreadable, models([LocalModel], chosen: Chosen) } with Chosen { usable, missing(name) }.

### F8-20 · The question about a larger chat memory

**Tidy** · LocalContextSizeRow and LocalContextWindowChoice · derived-ladder, view-state, persisted

A larger size may need an answer first. Which size runs, and what the row shows, follows from the saved size, the saved answers, a picked size that waits, the model and this Mac's memory.

**Kept in**

- `preference` (`LocalModelManagerSection.swift:234`): the saved size, for every model
- `accepted` (`LocalModelManagerSection.swift:235`): the models it was accepted for
- `pending` (`LocalModelManagerSection.swift:236`): a size just picked that waits for Use It
- `unanswered` (`LocalModelManagerSection.swift:282`): the saved size waits for an answer for this model

**States**

- Applied: pending == nil, unanswered == nil, the size is allowed
- Asking about a new pick: pending set
- Asking about the saved size: pending == nil, unanswered set
- Ruled out: the saved size cannot run on this model; Automatic does

**Moves**

- Applied → Asking about a new pick: a large size is picked (`LocalModelManagerSection.swift:306`)
- Asking about a new pick → Applied: Use It (`LocalModelManagerSection.swift:320`)
- Asking about a new pick → Applied: Cancel (`LocalModelManagerSection.swift:261`)
- Applied → Asking about the saved size: another model is chosen (`LocalModelManagerSection.swift:284`)
- Asking about a new pick → Applied: another model is chosen (`LocalModelManagerSection.swift:278`)

**Checked and ruled out**

- the row says one size and the model runs another, with no word about it: The row and the runtime use the same two functions, and the row explains both cases where they differ from the saved size.
- a question about one model is answered for another: The waiting pick is dropped when the model changes, and answers are saved per model.

**Why this rating:** The row works out the four cases from two optionals and a third check, and runtimeSize() repeats the same rule.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testContextSizeWarnsBeforeAnUncomfortableSize - new pick; EnigmaTests/EnigmaSettingsTests.swift: testContextSizeAsksAgainForAModelNotYetAnswered - saved size; EnigmaTests/EnigmaSettingsTests.swift: testContextSizeUseItForAModelNotYetAnswered - accepted; EnigmaTests/EnigmaSettingsTests.swift: testContextSizeExplainsARuledOutPreset - ruled out; EnigmaTests/LocalModelEstimateTests.swift: testUnansweredWarningRunsAtAutomatic - what runs

**Suggestion:** LocalContextWindowChoice.status(...) -> enum { applied(size), needsAnswer(size), ruledOut }, used by the row and by runtimeSize().

### F8-24 · What a model download says it is doing

**Tidy** · ModelDownloadProgress, shown by LocalModelViews · leaky-enum

The phase is an enum with three cases, but a fourth, "installing", is read from the fraction having reached 1, in two places.

**Kept in**

- `Phase` (`LocalModelManifest.swift:145`): downloading, waiting, verifying
- `phase` (`LocalModelManifest.swift:150`): the current one
- `fractionCompleted` (`LocalModelManifest.swift:152`): 1 also means "installing"

**States**

- Downloading: phase == .downloading, below 1
- Waiting to try again: phase == .waitingForNetwork, below 1
- Verifying a part: phase == .verifying, below 1
- Verifying and installing: fraction == 1, whatever the phase

**Moves**

- Downloading → Waiting to try again: a lost connection (`ResumableArtifactTransfer.swift:366`)
- Waiting to try again → Downloading: bytes arrive again (`ResumableArtifactTransfer.swift:434`)
- Downloading → Verifying and installing: the last byte of the last file (`LocalModelViews.swift:198`)

**Checked and ruled out**

- it says "installing" while it waits for the network: A file whose bytes are all there is not tried again.

**Why this rating:** Two texts repeat the same hidden rule.

**Tests today:** EnigmaTests/LocalInferenceTests.swift: testDownloadTextNamesItsPhase - every wording

**Suggestion:** Add case installing and set it where the last file has been checked.

### F8-03 · Requests waiting for an answer from Codex

**Leave as is** · actor CodexAppServer · continuation, timing

Each request has a number, a waiting caller and a time limit, kept in two dictionaries.

**Kept in**

- `pending` (`CodexAppServer.swift:218`): the waiting caller, by number
- `timeouts` (`CodexAppServer.swift:219`): its time limit, by number
- `nextID` (`CodexAppServer.swift:204`): the last number given

**States**

- Waiting: the number is in pending and timeouts
- Ended: the number is in neither

**Moves**

- Ended → Waiting: a request is sent (`CodexAppServer.swift:462`)
- Waiting → Ended: answered (`CodexAppServer.swift:521`)
- Waiting → Ended: 60 seconds passed (`CodexAppServer.swift:466`)
- Waiting → Ended: the caller was cancelled (`CodexAppServer.swift:476`)
- Waiting → Ended: the connection closed (`CodexAppServer.swift:552`)

**Checked and ruled out**

- a caller is resumed twice, or never: finish() removes the caller as it resumes it, and close() finishes every one. Registering happens without giving up the actor, so a cancel cannot arrive before it.

**Why this rating:** Both dictionaries change in only two places, always together.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testAppServerTimesOutAnUnansweredRequestAfterInitialization - time limit; EnigmaTests/CodexSubscriptionTests.swift: testAppServerEOFDisconnectsAnUnansweredRequest - connection closed

**Suggestion:** Optional: one dictionary of a small struct with the caller and its time limit.

### F8-04 · Tool calls Codex makes during a turn

**Leave as is** · actor CodexAppServer · task-handle, distributed

Codex asks Enigma to run a tool. Each call is remembered for the whole turn so a repeat is not run twice. An answer is only sent while the turn still has its handler.

**Kept in**

- `fileHandlers` (`CodexAppServer.swift:205`): which threads may call tools
- `fileCalls` (`CodexAppServer.swift:207`): every call of the running turns
- `unfinishedFileCalls` (`CodexAppServer.swift:208`): calls without an answer yet

**States**

- Not known: no entry in fileCalls
- Running: in fileCalls and unfinishedFileCalls
- Answered, remembered: in fileCalls only
- Dropped: handler removed: the call is cancelled and never answered

**Moves**

- Not known → Running: Codex asks for a tool (`CodexAppServer.swift:331`)
- Running → Answered, remembered: the tool finished (`CodexAppServer.swift:335`)
- Running → Dropped: the turn ended or was stopped (`CodexAppServer.swift:308`)
- Answered, remembered → Dropped: the turn ended (`CodexAppServer.swift:308`)

**Checked and ruled out**

- one call runs twice: The key is thread plus call ID, and a repeat waits for the first call's task.
- a late answer reaches a later turn or a new Codex: The answer is sent only if the program is the same and the thread still has a handler.

**Why this rating:** Contained in one actor and well covered. The two collections say "running" and "seen", which one dictionary of an enum could also say.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testAppServerAnswersMoreThan256CallsInATurnAndRunsAReplayOnce - replay; EnigmaTests/CodexSubscriptionTests.swift: testAppServerDropsTheAnswerOfACallWhoseHandlerWasRemoved - dropped

**Suggestion:** Optional: [key: .running(Task) or .answered(Task)] in place of a dictionary and a set.

### F8-06 · ChatGPT sign-in in the browser

**Leave as is** · CodexSubscriptionClient.signIn · flag-cluster, call-order

Codex gives a link, the browser opens it, and Codex says later that the sign-in is done. Leaving early cancels it on Codex.

**Kept in**

- `completed` (`CodexSubscriptionClient.swift:72`): Codex reported this sign-in as done, well or badly
- `id` (`CodexSubscriptionClient.swift:71`): the sign-in this is about
- `notifications` (`CodexSubscriptionClient.swift:66`): listening starts before the link is asked for

**States**

- Asking for a link: no login ID yet
- Waiting for the browser: login ID known, completed == false
- Done: completed == true

**Moves**

- Asking for a link → Waiting for the browser: account/login/start answered (`CodexSubscriptionClient.swift:71`)
- Waiting for the browser → Done: account/login/completed (`CodexSubscriptionClient.swift:86`)
- Waiting for the browser → Asking for a link: cancelled or the browser did not open: cancel is sent (`CodexSubscriptionClient.swift:75`)

**Checked and ruled out**

- the sign-in finishes before Enigma listens for it: The listener is opened before the request.
- a finished sign-in is cancelled afterwards: completed is set before anything else can throw.

**Why this rating:** Short, local and tested. It waits without a time limit until the person presses Cancel, which also holds back a Codex restart; that is a choice.

**Tests today:** EnigmaTests/CodexSubscriptionTests.swift: testBrowserLoginUsesSupportedOAuthAndHandlesEarlyCompletion - early completion; EnigmaTests/CodexSubscriptionTests.swift: testFailedLoginAndUnsafeBrowserURLAreRejected - failure; EnigmaTests/CodexSubscriptionTests.swift: testCancellingLoginCancelsServerSideBrowserFlow - cancel

**Suggestion:** None.

### F8-11 · The daily check's clock

**Leave as is** · DailySchedule.run · timing

A loop that runs its work two minutes after launch, then a day after each success and an hour after a failure.

**Kept in**

- `due` (`SubscriptionModelRefresh.swift:20`): when the next run is due; a local variable

**States**

- Waiting: due is ahead
- Running: due has passed; work() is awaited
- Waiting to retry: due is an hour ahead after a failure

**Moves**

- Waiting → Running: due has passed (`SubscriptionModelRefresh.swift:29`)
- Running → Waiting: it worked (`SubscriptionModelRefresh.swift:30`)
- Running → Waiting to retry: it failed (`SubscriptionModelRefresh.swift:30`)
- Waiting → Waiting: the clock was set back (`SubscriptionModelRefresh.swift:24`)

**Checked and ruled out**

- two runs at once, or a burst after sleep: One loop, and the next time is counted from the end of a run.

**Why this rating:** One local variable in one loop, with every branch tested.

**Tests today:** EnigmaTests/SubscriptionModelRefreshTests.swift: testFirstRunFollowsTheLaunchDelayAndTheNextComesTwentyFourHoursLater - normal; EnigmaTests/SubscriptionModelRefreshTests.swift: testARunMissedDuringSleepHappensOnceAfterWake - sleep; EnigmaTests/SubscriptionModelRefreshTests.swift: testAClockSetBackDoesNotPostponeTheNextRunBeyondADay - clock; EnigmaTests/SubscriptionModelRefreshTests.swift: testAFailedRunIsRetriedAfterAnHourNotInABurst - retry

**Suggestion:** None.

### F8-16 · Is this connection too slow

**Leave as is** · TransferSpeedWatch · optional-as-state, timing

Every 30 seconds the speed is measured. A slow connection is replaced, and if that does not help twice, it is left alone.

**Kept in**

- `windowStart` (`ResumableArtifactTransfer.swift:99`): when this measurement began
- `windowBytes` (`ResumableArtifactTransfer.swift:100`): bytes on disk then
- `best` (`ResumableArtifactTransfer.swift:101`): the best speed so far
- `lastReconnect` (`ResumableArtifactTransfer.swift:102`): when it was last replaced
- `speedBefore` (`ResumableArtifactTransfer.swift:104`): set while it is being seen whether replacing helped
- `unhelpful` (`ResumableArtifactTransfer.swift:105`): times it did not; 2 means stop

**States**

- Not measuring: windowStart == nil
- Measuring: windowStart set, speedBefore == nil
- Seeing whether it helped: speedBefore set
- Leave it: unhelpful == 2

**Moves**

- Not measuring → Measuring: bytes arrive (`ResumableArtifactTransfer.swift:111`)
- Measuring → Seeing whether it helped: slow: replaced (`ResumableArtifactTransfer.swift:133`)
- Seeing whether it helped → Measuring: the next full measurement (`ResumableArtifactTransfer.swift:125`)
- Measuring → Leave it: the server starts files over (`ResumableArtifactTransfer.swift:116`)

**Checked and ruled out**

- it replaces connections without end: Two that did not help stop it, and there are at least two minutes between them.

**Why this rating:** A small value type with one owner. Only the use of 2 in unhelpful to mean "stopped" is hidden.

**Tests today:** EnigmaTests/ResumableArtifactTransferTests.swift: testASlowConnectionIsReplacedOnlyWhileThatHelps - all states; EnigmaTests/ResumableArtifactTransferTests.swift: testASlowConnectionIsNotReplacedOnceTheServerStartedOver - stop

**Suggestion:** None.

### F8-21 · Questions the Models page asks

**Leave as is** · LocalModelManagerSection · view-state, optional-as-state

The page can show a file picker, a question about installing the engine for a picked file, or a question about deleting a model.

**Kept in**

- `isImporterPresented` (`LocalModelManagerSection.swift:10`): the file picker is open
- `pendingImport` (`LocalModelManagerSection.swift:13`): a picked file waits for an answer
- `pendingDeletion` (`LocalModelManagerSection.swift:11`): a model waits for "Delete"

**States**

- Nothing open: all three are empty
- Picking a file: isImporterPresented == true
- Asking about the engine: pendingImport set
- Asking about a delete: pendingDeletion set

**Moves**

- Nothing open → Picking a file: Choose a file (`LocalModelManagerSection.swift:193`)
- Picking a file → Asking about the engine: the engine is missing (`LocalModelManagerSection.swift:42`)
- Asking about the engine → Nothing open: answered (`LocalModelManagerSection.swift:200`)
- Nothing open → Asking about a delete: Delete (`LocalModelManagerSection.swift:174`)

**Checked and ruled out**

- two of them are open at once: Each is modal in the window, so its button cannot be reached while another is up.

**Why this rating:** Three separate system prompts that SwiftUI wants bound one by one.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testUseAndDeleteReachTheEngineAndDeleteAsksFirst - delete question

**Suggestion:** None.

### F8-22 · Reading a local reply as it arrives

**Leave as is** · LocalMultimodalClient.stream · parser-mode

The reader waits for the server's status, then for text, and must see an end mark. A reply that stops without one is a failure.

**Kept in**

- `status` (`LocalMultimodalClient.swift:71`): nil until the server answers
- `complete` (`LocalMultimodalClient.swift:72`): the end mark was seen
- `parser` (`LocalMultimodalClient.swift:70`): an event that is only half here

**States**

- No answer yet: status == nil
- Receiving: status == 200, complete == false
- Finished: complete == true
- Refused: any other status

**Moves**

- No answer yet → Receiving: status 200 (`LocalMultimodalClient.swift:89`)
- Receiving → Finished: a stop reason or [DONE] (`LocalMultimodalClient.swift:81`)
- No answer yet → Refused: another status (`LocalMultimodalClient.swift:91`)

**Checked and ruled out**

- a reply that broke off is shown as finished: Without an end mark it throws.

**Why this rating:** Three local variables in one function.

**Tests today:** EnigmaTests/LocalVisionTests.swift: testResidentRuntimeReusesModelForTextImagesAndPlanningThenSwitchesAndUnloads - whole replies

**Suggestion:** None.

### F8-23 · Reading Claude Code's output

**Leave as is** · ClaudeCodeStreamParser · parser-mode

Output comes in pieces. The reader keeps an unfinished line, and remembers which tool calls were web searches so only their results become sources.

**Kept in**

- `buffer` (`ClaudeCodeSubscriptionClient.swift:429`): a line that is not whole yet
- `searchIDs` (`ClaudeCodeSubscriptionClient.swift:431`): web searches that were started

**States**

- Between lines: buffer is empty
- Inside a line: buffer holds its start
- A search is known: its ID is in searchIDs

**Moves**

- Between lines → Inside a line: a piece without a line end (`ClaudeCodeSubscriptionClient.swift:434`)
- Inside a line → Between lines: the line end (`ClaudeCodeSubscriptionClient.swift:439`)
- Between lines → A search is known: a web search starts (`ClaudeCodeSubscriptionClient.swift:452`)

**Checked and ruled out**

- another tool's result is shown as a web source: Only results whose ID is a known search are read.

**Why this rating:** A small value type with one method. A search ID is never removed, which is harmless in a parser that lives for one reply.

**Tests today:** EnigmaTests/ClaudeCodeSubscriptionTests.swift: testParserStreamsTextDeltasAcrossChunkBoundariesAndIgnoresThinking - half lines; EnigmaTests/ClaudeCodeSubscriptionTests.swift: testParserSearchEventsFromFixture - searches

**Suggestion:** None.
