# Web search, places, location

17 state machines: 2 with a bug, 4 fragile, 2 to tidy, 9 fine as they are. Lines are from commit `f8eeca8`. Back to the [summary](README.md).

- [F9-01](#f9-01--the-hidden-reading-web-view-made-warmed-up-used-thrown-away) The hidden reading web view: made, warmed up, used, thrown away (bug)
- [F9-07](#f9-07--location-access-and-what-settings-says-about-it) Location access, and what Settings says about it (bug)
- [F9-04](#f9-04--one-sealed-page-load) One sealed page load (fragile)
- [F9-06](#f9-06--one-request-for-the-macs-location) One request for the Mac's location (fragile)
- [F9-11](#f9-11--one-web-search-from-start-to-finish) One web search from start to finish (fragile)
- [F9-15](#f9-15--which-engine-searches-is-a-brave-key-saved) Which engine searches: is a Brave key saved? (fragile)
- [F9-08](#f9-08--duckduckgos-health-fine-one-query-sitting-out-or-resting) DuckDuckGo's health: fine, one query sitting out, or resting (tidy)
- [F9-16](#f9-16--adding-replacing-and-removing-the-brave-key-in-settings) Adding, replacing and removing the Brave key in Settings (tidy)
- [F9-02](#f9-02--taking-turns-with-the-one-web-view) Taking turns with the one web view (leave as is)
- [F9-03](#f9-03--reading-one-page-inside-the-view) Reading one page inside the view (leave as is)
- [F9-05](#f9-05--loading-the-block-everything-rule-list) Loading the block-everything rule list (leave as is)
- [F9-09](#f9-09--one-web-request-from-headers-to-answer) One web request, from headers to answer (leave as is)
- [F9-10](#f9-10--waiting-for-an-answer-that-cannot-be-cancelled) Waiting for an answer that cannot be cancelled (leave as is)
- [F9-12](#f9-12--the-reading-window) The reading window (leave as is)
- [F9-13](#f9-13--the-blocked-sites-lists-the-page-reader-uses) The blocked-sites lists the page reader uses (leave as is)
- [F9-14](#f9-14--one-apple-maps-search-and-its-3-s-limit) One Apple Maps search and its 3 s limit (leave as is)
- [F9-17](#f9-17--reading-the-google-news-feed) Reading the Google News feed (leave as is)

### F9-01 · The hidden reading web view: made, warmed up, used, thrown away

**Bug** · ArticleExtractor · distributed, task-handle, timing

One hidden web view reads every page. A new one is "warmed up" with a blank page so that its helper process is already running before a real page's 0.8 s limit starts. Whether the view is cold, warming or ready is spread over the view itself, a flag inside it, and two tasks that do not say which view they belong to.

**Kept in**

- `view` (`ArticleExtractor.swift:160`): the current web view, or nil
- `idleTask` (`ArticleExtractor.swift:163`): the 60 s countdown to releasing the view
- `warmTask` (`ArticleExtractor.swift:164`): a warm-up is queued or running, for whichever view was current when it was made
- `busy` (`ArticleExtractor.swift:161`): a page or a warm-up holds the view
- `hasLoaded` (`ArticleExtractor.swift:478`): a load once finished in this view, so its process is taken to be running

**States**

- No view: view == nil
- Cold: view set, hasLoaded == false, warmTask == nil
- Warming: view set, hasLoaded == false, warmTask != nil
- Ready: view set, hasLoaded == true, busy == false
- In use: busy == true
- Ready, counting down to release: Ready, and idleTask != nil

**Moves**

- No view → Cold: warmUp() or a page makes a view (`ArticleExtractor.swift:209`)
- Cold → Warming: warmUp() starts the warm-up task (`ArticleExtractor.swift:199`)
- Warming → Ready: the blank page finishes loading (`ArticleExtractor.swift:554`)
- Ready → In use: a page gets its turn and takes the current view (`ArticleExtractor.swift:252`)
- In use → Ready, counting down to release: the turn ends with nobody waiting (`ArticleExtractor.swift:247`)
- In use → No view: a page times out, is cancelled or its script fails: the view is thrown away (`ArticleExtractor.swift:262`)
- No view → Warming: the same failure starts a warm-up of a fresh view (`ArticleExtractor.swift:263`)
- Ready, counting down to release → No view: 60 s pass unused (`ArticleExtractor.swift:359`)

**Wrong states that can happen**

- **A waiting page is given the cold view before its warm-up ran**
  - How: Page A fails (its 0.8 s limit, a script failure, or a cancel). The catch throws the view away (262) and calls warmUp (263), which makes a new cold view (196) and only creates a task (199). That task has not run yet, so it is not in the waiting list. The defer then runs endTurn (246) in the same main-actor step and hands the turn to waiting page B (311) without ever setting busy to false. The warm-up gets to waitForTurn later, finds busy true and queues behind B (283, 292). B takes the new view with hasLoaded false (252) and its time limit starts at once (325). The guards at 215 and 220 only protect the warm-up, not B. If B fails too, warmUp makes a third view, but warmTask still belongs to the second one, so the guard at 198 skips it. The old warm-up then goes first (size 0), sees that its view is gone (220) and returns, so the next page also starts cold.
  - You would see: A page that follows a slow one has to start the web process inside its own 0.8 s limit. If it misses the limit, the answer gets only that page's search snippet instead of its text, and one slow page can take others with it. The comment at 258-260 promises the opposite: "a fresh one warms up for the next page". The order is certain. How often the next page really misses its limit on a user's Mac is not measured (0.4-0.9 s for a fresh process was measured on the CI runner, line 169).
  - Code: `ArticleExtractor.swift:262`, `ArticleExtractor.swift:263`, `ArticleExtractor.swift:199`, `ArticleExtractor.swift:246`, `ArticleExtractor.swift:311`, `ArticleExtractor.swift:283`, `ArticleExtractor.swift:252`, `ArticleExtractor.swift:325`, `ArticleExtractor.swift:198`, `ArticleExtractor.swift:220`, `OnDeviceSearch.swift:20`, `OnDeviceSearch.swift:763`
- **hasLoaded true, but the web process has died while the view was idle**
  - How: macOS ends the web process while no page is loading. webViewWebContentProcessDidTerminate only calls finishLoad (569), which does nothing when onLoad is nil. hasLoaded is never set back, so the next search's warmUp is skipped (198). It needs macOS to end the process inside the 60 s idle time, which is rare.
  - You would see: The first page of the next search pays for the process start inside its 0.8 s limit. At worst it falls back to its snippet.
  - Code: `ArticleExtractor.swift:569`, `ArticleExtractor.swift:478`, `ArticleExtractor.swift:198`

**Checked and ruled out**

- The idle countdown releases a view that is in use: It checks busy when it fires (358), and the end of every turn starts the countdown again (218, 247).

**Why this rating:** The first wrong state follows from the order of the lines, every time a page fails while another waits (up to six pages are read at once). The cost is a lost page now and then, not a wrong answer or a crash, so it is a small bug.

**Check:** Read the turn code: endTurn (246) resumes the next page in the same main-actor step as warmUp (263), before the warm-up task has run. Small: costs a page its text, falls back to the snippet.

**Tests today:** EnigmaTests/ArticleExtractorTests.swift: testExtractionTimesOut - a timed-out view is replaced and warmed, but with no page waiting; EnigmaTests/ArticleExtractorTests.swift: testWarmUpLoadsOneBlankPageOncePerView - one blank load per view; EnigmaTests/ArticleExtractorTests.swift: testIdleRelease - released after 60 s, warmed-up views too; EnigmaTests/ArticleExtractorTests.swift: testCancelledExtractionThrowsAndViewRecovers - the next page works after a cancel (10 s limit, so a cold start would not show); EnigmaTests/ArticleExtractorTests.swift: testNoStopFollowsACompletedWarmUp - the warm-up's own limit does not stop a later page

**Suggestion:** Let the failing page warm the fresh view before it gives up its turn, or put the warm-up in the waiting list at once so endTurn picks it (size 0 goes first). Keep the phase on the view: enum Readiness { case cold, warming(Task<Void, Never>), ready }, and set it back to .cold when the process dies.

### F9-07 · Location access, and what Settings says about it

**Bug** · LocationService · distributed, optional-as-state

Settings shows location in two places. The Privacy page reads macOS's current answer. The Abilities page shows a sentence that was written when the last nearby question ended. The two are separate variables, so one can be out of date.

**Kept in**

- `authorization` (`LocationService.swift:76`): macOS's answer, kept current
- `status` (`LocationService.swift:74`): the sentence in Settings, Abilities; changed only by a request
- `isEnabled` (`LocationService.swift:68`): the switch in Enigma's own Settings
- `manager` (`LocationService.swift:88`): nil until first needed, and until then authorization is a guess

**States**

- Not asked yet: authorization == .notDetermined
- Allowed: authorization == .authorizedAlways
- Denied: authorization is .denied or .restricted
- Switched off in Enigma: isEnabled == false

**Moves**

- Not asked yet → Allowed: the user answers macOS's prompt (`LocationService.swift:218`)
- Denied → Allowed: the user switches Enigma on in System Settings (`LocationService.swift:218`)
- Not asked yet → Denied: the user refuses (`LocationService.swift:218`)
- Not asked yet → Allowed: the Privacy page or the tour asks macOS again (`LocationService.swift:137`)
- Allowed → Switched off in Enigma: the switch in Settings (`LocationService.swift:70`)

**Wrong states that can happen**

- **Access is on, but Settings still says the location is unavailable**
  - How: A nearby question fails because access is denied (181), and status becomes "Your location is unavailable. Include a city or area in your question, or enable location access in Settings." (328). The user turns access on. The callback updates authorization (218) and returns, because no request is running (219). refreshAuthorization, which the Privacy page calls when it appears, does not touch status either (137). Nothing else writes status except a new request (179, 327, 328).
  - You would see: Settings, Abilities, Search the web keeps telling the user to turn on location access that is already on, while the Privacy page says "on". It stays until the next nearby question or a relaunch.
  - Code: `LocationService.swift:181`, `LocationService.swift:328`, `LocationService.swift:218`, `LocationService.swift:219`, `LocationService.swift:137`, `WebSearchSettingsSection.swift:78`, `PrivacySettingsPage.swift:79`
- **Access is denied, but the Abilities page shows the switch on and no problem**
  - How: The switch shows only isEnabled (WebSearchSettingsSection 79). If the user refused access in the tour, no request has run, so status is still its first text (74).
  - You would see: The switch looks on and the line says "Location is requested only for nearby questions." The user finds out only when a nearby question fails.
  - Code: `WebSearchSettingsSection.swift:79`, `WebSearchSettingsSection.swift:78`, `LocationService.swift:74`, `LocationService.swift:218`

**Why this rating:** Every step was traced and needs nothing unusual. It is a wrong sentence in Settings, not lost data, but it sends the user to fix something that is already fixed.

**Check:** status is written only by a request (179, 327, 328); nothing resets it when access changes. Wrong sentence in Settings.

**Tests today:** EnigmaTests/WebSearchTests.swift: testTurnOnLocationAsksMacOSThenOpensItsPane - authorization and the Turn on button, not the sentence; EnigmaTests/WebSearchTests.swift: testLocationIsRoundedAndDisabledServiceDoesNotRequestPermission - the switch

**Suggestion:** Work the sentence out instead of storing it: from isEnabled, authorization and a small lastResult enum. As a first step, reset status in locationManagerDidChangeAuthorization and refreshAuthorization when access changed. Test first: deny, ask, allow, then expect the sentence to change.

### F9-04 · One sealed page load

**Fragile** · SealedWebView · optional-as-state, call-order, continuation

The web view may follow exactly one navigation: the one Enigma starts. Which load is current, whether it may still navigate and who is waiting for it are three separate variables that WebKit's callbacks read and clear.

**Kept in**

- `rulesInstalled` (`ArticleExtractor.swift:473`): the block-everything rules are in, which must come first
- `allowsNextNavigation` (`ArticleExtractor.swift:474`): the one allowed navigation has not been used
- `navigation` (`ArticleExtractor.swift:475`): the load whose callbacks count
- `onLoad` (`ArticleExtractor.swift:476`): who is waiting for the load
- `continuation` (`ArticleExtractor.swift:454`): the warm-up waiting for its blank page

**States**

- No rules yet: rulesInstalled == false
- Asked to load: onLoad set, allowsNextNavigation == true
- Loading: onLoad set, allowsNextNavigation == false
- Settled: onLoad == nil, navigation kept

**Moves**

- No rules yet → Settled: install(_:) (`ArticleExtractor.swift:503`)
- Settled → Asked to load: load(_:completion:) (`ArticleExtractor.swift:510`)
- Asked to load → Loading: WebKit asks and the navigation is allowed (`ArticleExtractor.swift:548`)
- Loading → Settled: the page finished (`ArticleExtractor.swift:555`)
- Loading → Settled: the page failed (`ArticleExtractor.swift:560`)
- Asked to load → Settled: the load failed before it began (`ArticleExtractor.swift:565`)
- Loading → Settled: the web process ended (`ArticleExtractor.swift:569`)
- Loading → Settled: the view is closed (`ArticleExtractor.swift:530`)

**Not settled by reading**

- A blank page that hit its 2 s limit still uses up the next page's one permission. After 2 s the warm-up calls stopLoading (229) and ends its turn, but keeps the view, with onLoad set and allowsNextNavigation possibly still true. The next page sets it to true again (510). If WebKit asks about the old blank page only then, line 548 spends the permission on it, and the real page is refused (549). The policy question carries no navigation, so nothing here can tell the two apart. What would settle it: whether WebKit still asks decidePolicyFor for a load that was stopped before its process started. Effect if so: That one page would fail and give only its snippet. It needs a web process that takes over 2 s to start. Settled since, in a test with WebKit alone: it does still ask, and the real page was refused every time. The fix closes a view whose blank page WebKit hasn't asked about yet.

**Checked and ruled out**

- A page loads before the blocking rules are installed: load() stops the app if the rules are missing (508). Both callers install them first (221, 253).
- A callback from an older load ends the current one: Each callback compares its navigation with the current one (553, 559, 564). The process-ended callback has no navigation, but then the current load is dead as well.

**Why this rating:** Correct today because one user at a time holds the view and failed views are thrown away. The blank page's limit is the one path that keeps a view whose load was cut off.

**Check:** One open question left (does WebKit ask about a stopped blank page). Needs a >2 s process start.

**Tests today:** EnigmaTests/ArticleExtractorTests.swift: testOnlyTheFirstMainFrameLoadIsAllowed - the yes/no rule alone; EnigmaTests/ArticleExtractorTests.swift: testMetaRefreshDoesNotNavigate - later navigations are refused; EnigmaTests/ArticleExtractorTests.swift: testWarmUpLoadsOneBlankPageOncePerView - a warmed view still refuses them

**Suggestion:** Throw the view away when the blank page hits its limit, as every other cut-off load does. Then hold the load as one value: enum Load { case none, asked(WKNavigation?, completion), loading(WKNavigation, completion) }.

### F9-06 · One request for the Mac's location

**Fragile** · LocationService · flag-cluster, continuation, generation-token, timing

Questions asked together share one request. It may wait for macOS's prompt, then for a position, then briefly for a better one, then for the address. No variable names the phase: it follows from which of eight variables are set when a Core Location callback or a timer arrives.

**Kept in**

- `requestID` (`LocationService.swift:94`): the request under way; nil means none
- `waiting` (`LocationService.swift:92`): the questions waiting, by ID
- `awaitingAuthorization` (`LocationService.swift:90`): waiting for macOS's prompt
- `timeout` (`LocationService.swift:95`): the limit of the current phase: 60 s, 20 s or 2 s
- `best` (`LocationService.swift:97`): a rough position that is still waiting for a better one
- `settle` (`LocationService.swift:98`): the 2 s wait for a better one
- `lookup` (`LocationService.swift:100`): the address lookup; set means a position was chosen

**States**

- Idle: requestID == nil, everything else empty
- Waiting for macOS's prompt: requestID set, awaitingAuthorization == true
- Finding a position: requestID set, awaitingAuthorization == false, best == nil, lookup == nil
- Waiting for a better position: best and settle set, lookup == nil
- Looking up the address: lookup set, timeout is the address limit

**Moves**

- Idle → Waiting for macOS's prompt: macOS has no answer yet (`LocationService.swift:185`)
- Idle → Finding a position: access is allowed (`LocationService.swift:188`)
- Idle → Idle: access is denied (`LocationService.swift:181`)
- Waiting for macOS's prompt → Finding a position: the user allows it (`LocationService.swift:223`)
- Waiting for macOS's prompt → Idle: the user refuses (`LocationService.swift:221`)
- Finding a position → Looking up the address: a recent position within 100 m arrives (`LocationService.swift:235`)
- Finding a position → Waiting for a better position: only a rough position arrives (`LocationService.swift:240`)
- Waiting for a better position → Looking up the address: 2 s pass, or the 20 s limit (`LocationService.swift:241`)
- Finding a position → Idle: 20 s pass with nothing (`LocationService.swift:204`)
- Finding a position → Idle: Core Location reports an error (`LocationService.swift:308`)
- Looking up the address → Idle: the address arrives (`LocationService.swift:259`)
- Looking up the address → Idle: 2 s pass without an address (`LocationService.swift:254`)
- Finding a position → Idle: the last waiting question is stopped (`LocationService.swift:170`)
- Finding a position → Idle: location is switched off in Settings (`LocationService.swift:71`)

**Wrong states that can happen**

- **A timer from an earlier phase acts in a later one**
  - How: after() only checks that the request is the same (211), and all phases share one requestID. use() cancels the older timers (249, 253), but cancelling does nothing to a sleep that has already ended and is waiting for the main actor. So if a good position arrives in the same instant as the 20 s limit, the limit still runs. best is nil, because a good position goes straight to use() (235), so it ends the request as a failure (204). In the same way the 2 s wait can replace a good position with the rough one (241).
  - You would see: "Your location is unavailable" although it was found, or a rougher position. The two events must fall within one main-actor turn, so it is very rare.
  - Code: `LocationService.swift:211`, `LocationService.swift:204`, `LocationService.swift:235`, `LocationService.swift:249`, `LocationService.swift:253`, `LocationService.swift:241`

**Not settled by reading**

- An error throws away a rough position that would have been an answer. When the time runs out, a waiting rough position is used (204). When Core Location reports an error, the request fails even if best is set (306-308). To settle: whether Core Location sends an error such as "network" in the 2 s after a rough position. Effect if so: A nearby question fails, although a rough position was in hand.

**Checked and ruled out**

- awaitingAuthorization true with no request: finish() clears it with the rest (323), and it is set only inside startRequest, after requestID (177, 185).
- An old request's address or position ends a new one: The address compares requestID after its await (258). finish() sets requestID to nil before anything else can run (315). Positions are ignored once an address lookup is under way (232).
- A question waits for ever: Every phase has a limit (186, 196, 254), and finish() answers every waiting question (330).

**Why this rating:** It works because five callbacks and three timers each check the right two or three variables. Adding a phase means getting every one of those checks right again, and one of them (the timers) already misses a case.

**Check:** Timer race is real but needs both events in one main-actor turn.

**Tests today:** EnigmaTests/WebSearchTests.swift: testFirstLocationRequestWaitsForThePromptsAnswer - prompt, then the position, then an error; EnigmaTests/WebSearchTests.swift: testUnansweredPromptTimesOutAndKeepsItsAnswerForTheNextQuestion - the prompt's limit; EnigmaTests/WebSearchTests.swift: testAGoodFixAnswersAtOnceAndOnlyTheRoundedPointIsLookedUp - a good position; EnigmaTests/WebSearchTests.swift: testACoarseFixWaitsBrieflyForABetterOne - the 2 s wait; EnigmaTests/WebSearchTests.swift: testTheTimeLimitUsesACoarseFixThatWasWaiting - the limit with a rough position; EnigmaTests/WebSearchTests.swift: testASlowAddressLeavesTheCoordinates - the address limit; EnigmaTests/WebSearchTests.swift: testQuestionsAskedTogetherShareOneRequest - stopping one of two; EnigmaTests/WebSearchTests.swift: testDeniedLocationFailsAtOnceWithoutAsking - denied; EnigmaTests/WebSearchTests.swift: testCancelledLocationCannotLeakIntoReplacementRequest - stop, then ask again

**Suggestion:** One-line fix now: guard !Task.isCancelled in after(). Then hold the phase: enum Phase { case idle, prompt, finding, settling(best: CLLocation), address(ApproximateLocation) }, with one timer that is replaced on every change.

### F9-11 · One web search from start to finish

**Fragile** · OnDeviceSearchProvider.searchWeb · call-order, task-handle, derived-ladder

A 200-line function goes through planning, asking the sites, asking again without a date, ranking, reading, collecting the side lookups, checking and maybe retrying. Local variables that are filled in along the way are the only sign of the phase.

**Kept in**

- `wikipediaTask` (`OnDeviceSearch.swift:272`): the Wikipedia lookup; nil means not asked
- `factsTask` (`OnDeviceSearch.swift:281`): the Wikidata lookup; nil means not asked
- `newsTask` (`OnDeviceSearch.swift:296`): the Google News lookup; nil means not asked
- `dateFilter` (`OnDeviceSearch.swift:318`): set to nil once the search was widened to any date
- `runs` (`OnDeviceSearch.swift:319`): what the sites answered so far
- `sources` (`OnDeviceSearch.swift:365`): the pages read
- `wikipedia` (`OnDeviceSearch.swift:368`): the article, if it can be used
- `excerpts` (`OnDeviceSearch.swift:391`): facts and headlines
- `assembled` (`OnDeviceSearch.swift:413`): the ordered evidence; replaced after a retry

**States**

- Planning: before plan is set
- Asking the sites: the three tasks run, runs is being filled
- Asking again for any date: dateFilter was set and is now nil
- Reading: toRead is set, outcomes is not
- Collecting the side lookups: outcomes is set, excerpts is being filled
- Checking and retrying once: assembled is set and an assistant is there
- Answering: the return, or the "nothing left" error

**Moves**

- Planning → Asking the sites: the queries are ready (`OnDeviceSearch.swift:319`)
- Asking the sites → Asking again for any date: hardly anything that recent (`OnDeviceSearch.swift:339`)
- Asking the sites → Reading: results are ranked (`OnDeviceSearch.swift:362`)
- Reading → Collecting the side lookups: the reading window ends (`OnDeviceSearch.swift:369`)
- Collecting the side lookups → Answering: every site failed and nothing else can help (`OnDeviceSearch.swift:382`)
- Collecting the side lookups → Checking and retrying once: a small model checks whether it is enough (`OnDeviceSearch.swift:418`)
- Checking and retrying once → Answering: new pages are added (`OnDeviceSearch.swift:436`)
- Collecting the side lookups → Answering: evidence is returned (`OnDeviceSearch.swift:462`)

**Wrong states that can happen**

- **"Ran out of time" and "found nothing" look the same for Wikidata**
  - How: The time limit and an empty answer both arrive as nil (289, 293, 395) and are written down as "noResults" (396).
  - You would see: Only the evaluation trace is wrong; the app records no trace. The user sees nothing.
  - Code: `OnDeviceSearch.swift:293`, `OnDeviceSearch.swift:395`, `OnDeviceSearch.swift:396`

**Checked and ruled out**

- A side lookup keeps running after the search ended: Nothing between the three tasks (272-310) and the defer that cancels them (311-315) can throw or wait. The defer covers every later way out.
- The search goes on after Stop: Each step that waits is followed by a check for cancellation (262, 329, 341, 358, 363, 381, 410, 421, 433), and the waits themselves pass a cancel on (591).
- The retry asks for recent pages only, after the search had already been widened: The retry uses the same dateFilter variable, which is nil by then (339, 420).

**Why this rating:** It is correct, but only because the order of the steps, ten cancellation checks and two separate "did everything fail" rules (382, 446) all line up. A new step in the middle can easily miss one.

**Check:** Read searchWeb in full; order and cancellation checks as described.

**Tests today:** EnigmaTests/OnDeviceSearchTests.swift: testStopCancelsEverything - stop while reading; EnigmaTests/OnDeviceSearchTests.swift: testNewsIsFilteredByDateUnlessLittleIsThatRecent - asking again; EnigmaTests/OnDeviceSearchTests.swift: testAllSitesFailedIsUnavailable - the first failure rule; EnigmaTests/OnDeviceSearchTests.swift: testSiteOutageWithUnrelatedWikipediaReportsTheOutage - the second failure rule; EnigmaTests/OnDeviceSearchTests.swift: testStopCancelsTheWikipediaLookup - a side lookup; EnigmaTests/SearchAssistTests.swift: testNotEnoughRetriesOnceWithTheMissingWordsAndAddsTheNewPages - the retry; EnigmaTests/SearchAssistTests.swift: testHangingWikidataDelaysOnlyByTheGrace - slow facts; EnigmaTests/SearchAssistTests.swift: testStoppingWhileGoogleNewsAnswersEndsTheSearch - stop while collecting

**Suggestion:** Split it into functions that hand on a value: plan() -> Plan, ask(Plan) -> Found, read(Found) -> Pages, collect(Pages) -> Evidence. Keep the side lookups in one SideLookups struct with a cancel() method. No enum is needed.

### F9-15 · Which engine searches: is a Brave key saved?

**Fragile** · WebSearchSettings · persisted, distributed

Brave runs web searches while its key is in the Keychain. A flag copied from the Keychain at launch decides, and the chat and Settings both read the flag.

**Kept in**

- `hasAPIKey` (`WebSearchSettings.swift:26`): a copy of "the Keychain holds a Brave key"

**States**

- No key: search on this Mac: hasAPIKey == false
- Key saved: Brave searches: hasAPIKey == true
- Key gone, not noticed yet: hasAPIKey == true, nothing in the Keychain

**Moves**

- No key: search on this Mac → Key saved: Brave searches: a key is saved in Settings (`WebSearchSettings.swift:103`)
- Key saved: Brave searches → No key: search on this Mac: the key is removed in Settings (`WebSearchSettings.swift:108`)
- Key saved: Brave searches → Key gone, not noticed yet: the key is deleted in Keychain Access (`WebSearchSettings.swift:26`)
- Key gone, not noticed yet → No key: search on this Mac: the next search finds no key and searches on this Mac (`ChatViewModel.swift:2835`)

**Wrong states that can happen**

- **The flag says there is a key, but it is gone**
  - How: The key is deleted outside Enigma. The next search gets missingAPIKey, reads the Keychain again and searches on this Mac instead (2831-2836).
  - You would see: Nothing: the search still works, and Settings is right afterwards.
  - Code: `ChatViewModel.swift:2831`, `ChatViewModel.swift:2835`, `ChatViewModel.swift:2836`

**Not settled by reading**

- The flag says there is no key, but there is one. At launch any Keychain error, or a locked Keychain, counts as "no key" (47; KeychainCredentialStore 36, 37). The flag is read again only after Brave reported a missing key (2835), which cannot happen while the flag is false (2849). So it stays wrong until a relaunch or a new save. To settle: whether the Keychain can be locked or fail when Enigma starts, for example at login. Effect if so: Searches would quietly go to DuckDuckGo although the user set up Brave, and Settings would offer "Add key…".

**Why this rating:** One direction repairs itself. The other has no way back until a relaunch, and an error is treated like an answer.

**Check:** Locked keychain at login launch not tested.

**Tests today:** EnigmaTests/WebSearchTests.swift: testBraveMissingKeyFallsBackToOnDevice - a key deleted outside; EnigmaTests/WebSearchTests.swift: testBraveFailuresNameBraveAndMissingKeyRefreshesState - the flag is corrected; EnigmaTests/WebSearchTests.swift: testBraveRunsOnlyWithASavedKey - the choice of engine; EnigmaTests/EnigmaSettingsTests.swift: testFailedBraveKeySaveShowsTheError - a failed save leaves it false

**Suggestion:** Read the Keychain again when Settings' search section appears, and do not turn an error into false: keep enum KeyState { case none, saved, unreadable }.

### F9-08 · DuckDuckGo's health: fine, one query sitting out, or resting

**Tidy** · EngineHealth · timing, flag-cluster, derived-ladder

After signs of being blocked, Enigma leaves a search site alone for 1, 5, 15 and then 60 minutes. A single challenge makes only that query sit out for a minute. Searches are also spaced a second apart. Four dictionaries hold this, and the runner has to ask about them in the right order.

**Kept in**

- `failures` (`SearchEngine.swift:181`): how far up the ladder the next rest goes
- `coolingUntil` (`SearchEngine.swift:182`): when the rest ends; kept after it has ended
- `lastSearch` (`SearchEngine.swift:183`): the last booked search, which may be in the future
- `rateLimitStrike` (`SearchEngine.swift:186`): the query that was challenged last, and until when it sits out

**States**

- Fine: no entry in failures, coolingUntil or rateLimitStrike
- One query sitting out: rateLimitStrike set, now < skipUntil
- One challenge remembered: rateLimitStrike set, now >= skipUntil
- Resting: now < coolingUntil
- Rest over, ladder remembered: now >= coolingUntil, failures > 0

**Moves**

- Fine → One query sitting out: a query is challenged (`SearchEngine.swift:214`)
- One query sitting out → Resting: a different query is challenged too (`SearchEngine.swift:212`)
- One challenge remembered → Resting: a different query is challenged later (`SearchEngine.swift:212`)
- Fine → Resting: a block or an unknown page (`SearchEngine.swift:202`)
- Rest over, ladder remembered → Resting: another block: the next, longer rest (`SearchEngine.swift:203`)
- Rest over, ladder remembered → Fine: a search works (`SearchEngine.swift:226`)
- One query sitting out → Fine: another query works (`SearchEngine.swift:228`)

**Wrong states that can happen**

- **A challenge from hours ago counts as "just now"**
  - How: The remembered challenge has no end date (210). If no search has worked since, the next challenge of any other query starts a rest, however much later it comes. This was decided on purpose (D43 and D46 in the F29 overnight decisions).
  - You would see: Web search says that sites are limiting requests, for a minute, after one new challenge instead of two. Accepted by design.
  - Code: `SearchEngine.swift:210`, `SearchEngine.swift:212`
- **A slot is booked for a search that was never sent**
  - How: The slot is booked first (54, 243). If the search is stopped during the wait (56), or its site starts resting (58), nothing gives the slot back.
  - You would see: The next search waits up to a second longer for each such booking. Hardly noticeable.
  - Code: `SearchSiteRunner.swift:54`, `SearchEngine.swift:243`, `SearchSiteRunner.swift:56`, `SearchSiteRunner.swift:58`
- **A search that was already on its way ends a rest that another one just started**
  - How: Two queries of one search run at the same time. One is blocked and starts the rest (77). The other then returns results, and recordSuccess clears everything (71, 226-228).
  - You would see: None that matters: the site did just answer.
  - Code: `SearchSiteRunner.swift:77`, `SearchSiteRunner.swift:71`, `SearchEngine.swift:227`

**Checked and ruled out**

- The runner sends a query while the site rests: It asks before booking and again after waiting (50, 53, 58, 59). Another search can only slip in between separate calls to the actor when there was no wait, which costs one extra request.

**Why this rating:** The rules are deliberate and well tested. The four dictionaries and the double check in the runner are just hard to read as one thing.

**Tests today:** EnigmaTests/SearchSiteRunnerTests.swift: testCoolingDownSiteIsSkipped - resting; EnigmaTests/SearchSiteRunnerTests.swift: testTwoRateLimitsInARowCoolDown - two challenges; EnigmaTests/SearchSiteRunnerTests.swift: testSameChallengedQueryIsSkippedForAMinute - sitting out; EnigmaTests/SearchSiteRunnerTests.swift: testChallengedQueryNotSentAfterPacingWait - the check after waiting; EnigmaTests/SearchSiteRunnerTests.swift: testPacingWaitThenCooldownSkipsTheSite - the other check after waiting; EnigmaTests/SearchSiteRunnerTests.swift: testSkippedQueryBooksNoPacingSlot - no slot for a skipped query; EnigmaTests/SearchEngineTests.swift: testCooldownLadder - the four steps; EnigmaTests/SearchEngineTests.swift: testDifferentQueryChallengeClearsTheStrike - after a rest

**Suggestion:** One value per site, and one question: struct SiteHealth { var ladderStep; var state: enum { fine, challenged(query, until), resting(until) }; var nextSlot }, and func admit(query) -> .go(after: Duration) | .skip, which the runner calls before and after the wait.

### F9-16 · Adding, replacing and removing the Brave key in Settings

**Tidy** · WebSearchSettingsSection · view-state

The Brave line in Settings shows a saved state, an open key field and an error. They come from two view variables and the saved-key flag.

**Kept in**

- `isAddingKey` (`WebSearchSettingsSection.swift:9`): the key field is open
- `error` (`WebSearchSettingsSection.swift:10`): why removing the key failed
- `hasAPIKey` (`WebSearchSettings.swift:26`): a key is saved

**States**

- No key: hasAPIKey == false, isAddingKey == false
- Typing a key: isAddingKey == true
- Key saved: hasAPIKey == true, isAddingKey == false
- Removing failed: hasAPIKey == true, error set

**Moves**

- No key → Typing a key: Add key… (`WebSearchSettingsSection.swift:59`)
- Typing a key → Key saved: Save works and the field closes (`WebSearchSettingsSection.swift:67`)
- Key saved → Typing a key: Replace… (`WebSearchSettingsSection.swift:59`)
- Key saved → No key: Remove works (`WebSearchSettingsSection.swift:55`)
- Key saved → Removing failed: the Keychain refuses (`WebSearchSettingsSection.swift:55`)

**Wrong states that can happen**

- **A new key was saved, but the old "could not remove" error still shows**
  - How: Removing fails and sets error (55). The user picks Replace… (59) and saves a new key. The field reports its own errors and only closes itself (67), so error is never cleared. It needs the Keychain to refuse a delete, which is rare.
  - You would see: A red problem line stays next to "key saved" until the page is left or Remove works.
  - Code: `WebSearchSettingsSection.swift:55`, `WebSearchSettingsSection.swift:59`, `WebSearchSettingsSection.swift:67`, `WebSearchSettingsSection.swift:48`

**Why this rating:** Two variables in one small view. The leftover error needs a rare Keychain failure first.

**Tests today:** EnigmaTests/EnigmaSettingsTests.swift: testFailedBraveKeySaveShowsTheError - a failed save; no test for a failed remove

**Suggestion:** Set error = nil when Replace… is pressed or the save works. An enum is not needed.

### F9-02 · Taking turns with the one web view

**Leave as is** · ArticleExtractor · continuation, flag-cluster

Pages and warm-ups use the view one at a time, the shortest page first. The turn is a flag plus a list of stored continuations.

**Kept in**

- `busy` (`ArticleExtractor.swift:161`): somebody holds the turn
- `waiters` (`ArticleExtractor.swift:162`): the pages waiting, each with its continuation

**States**

- Free: busy == false, waiters empty
- Held: busy == true, waiters empty
- Held with a queue: busy == true, waiters not empty

**Moves**

- Free → Held: waitForTurn finds it free (`ArticleExtractor.swift:283`)
- Held → Held with a queue: another page asks (`ArticleExtractor.swift:292`)
- Held with a queue → Held: the turn is handed to the shortest waiting page (`ArticleExtractor.swift:311`)
- Held with a queue → Held: a waiting page is cancelled (`ArticleExtractor.swift:302`)
- Held → Free: the turn ends with nobody waiting (`ArticleExtractor.swift:308`)

**Wrong states that can happen**

- **The turn goes to a page that was already cancelled**
  - How: The cancel handler hops to the main actor (296), so endTurn can pick the page first. The page checks for cancellation right after its turn starts (249) and its defer passes the turn on.
  - You would see: Nothing: the turn moves on at once.
  - Code: `ArticleExtractor.swift:296`, `ArticleExtractor.swift:311`, `ArticleExtractor.swift:249`

**Checked and ruled out**

- Somebody waits while busy is false: endTurn picks the next waiter and clears it, or sets busy to false, in one main-actor step (305-312). Every holder ends its turn in a defer (216, 245).

**Why this rating:** All of it is private, on the main actor, and every way out ends the turn.

**Tests today:** EnigmaTests/ArticleExtractorTests.swift: testExtractionsTakeTurns - two pages at once both finish; EnigmaTests/ArticleExtractorTests.swift: testTheShortestWaitingPageGoesFirst - order of the queue

**Suggestion:** Fine as it is. A small AsyncTurnstile type would name it if a second user of the pattern appears.

### F9-03 · Reading one page inside the view

**Leave as is** · ExtractionJob · continuation, timing

One page's read ends with whichever comes first: a failed load, the script's answer, the time limit or a cancel. A small class holds the continuation and makes sure only the first one counts.

**Kept in**

- `continuation` (`ArticleExtractor.swift:438`): the waiting caller
- `timeoutTask` (`ArticleExtractor.swift:439`): the time limit
- `isFinished` (`ArticleExtractor.swift:440`): an ending was already chosen

**States**

- Loading: continuation set, isFinished == false, the page has not loaded
- Script running: continuation set, isFinished == false, evaluate() was called
- Finished: isFinished == true, continuation == nil

**Moves**

- Loading → Script running: the page finished loading (`ArticleExtractor.swift:336`)
- Loading → Finished: the load failed (`ArticleExtractor.swift:333`)
- Script running → Finished: the script answered (`ArticleExtractor.swift:338`)
- Script running → Finished: the script threw (`ArticleExtractor.swift:340`)
- Loading → Finished: the time limit passed (`ArticleExtractor.swift:328`)
- Script running → Finished: the caller was cancelled (`ArticleExtractor.swift:348`)

**Checked and ruled out**

- The continuation is resumed twice: finish() returns when isFinished is true (443) and everything runs on the main actor.
- The time limit fires after the page already finished and stops a later page's load: If the limit had already woken up, it does call stopLoading without checking isFinished (327). But it is queued on the main actor before the finished page's caller resumes and gives up the turn, so no later page has started loading yet.

**Why this rating:** One guard in one place, private to the file.

**Tests today:** EnigmaTests/ArticleExtractorTests.swift: testExtractionTimesOut - the time limit; EnigmaTests/ArticleExtractorTests.swift: testCancelledExtractionThrowsAndViewRecovers - cancel; EnigmaTests/ArticleExtractorTests.swift: testAScriptExceptionKeepsTheView - the script throws

**Suggestion:** Fine as it is. A guard on job.isFinished before line 327 would make the late limit harmless without relying on the order of the queue.

### F9-05 · Loading the block-everything rule list

**Leave as is** · ArticleExtractor · task-handle

The rules that stop pages from fetching anything are loaded once per launch, and a failed load is forgotten so the next page tries again. The stored task is the state.

**Kept in**

- `ruleListTask` (`ArticleExtractor.swift:370`): the load under way or done; nil means try

**States**

- Not loaded: ruleListTask == nil
- Loading: ruleListTask set, not finished
- Loaded: ruleListTask set, value is a list

**Moves**

- Not loaded → Loading: the first page or warm-up asks (`ArticleExtractor.swift:393`)
- Loading → Loaded: WebKit returns the list (`ArticleExtractor.swift:394`)
- Loading → Not loaded: WebKit gave nothing (`ArticleExtractor.swift:395`)

**Checked and ruled out**

- A failed load is remembered and no page can be read until a relaunch: A nil result clears the task, and only if it is still the same task (395).

**Why this rating:** A shared task is the usual way to load something once. One function touches it.

**Tests today:** EnigmaTests/ArticleExtractorTests.swift: testRuleListIsVersionedAndKeptAcrossLaunches - stored and found again

**Suggestion:** Fine as it is.

### F9-09 · One web request, from headers to answer

**Leave as is** · Transfer · flag-cluster, continuation, optional-as-state

URLSession calls back several times for one request. The object has to know whether it ended the request on purpose, because an end on purpose and a failure arrive the same way.

**Kept in**

- `response` (`SearchHTTPClient.swift:81`): the headers, once they arrive
- `body` (`SearchHTTPClient.swift:82`): what was read so far
- `truncated` (`SearchHTTPClient.swift:83`): the size limit was reached
- `stopped` (`SearchHTTPClient.swift:85`): Enigma ended the request itself
- `continuation` (`SearchHTTPClient.swift:89`): the waiting caller
- `result` (`SearchHTTPClient.swift:90`): the answer, once complete

**States**

- Waiting for headers: response == nil, result == nil
- Reading: response set, stopped == false
- Stopped on purpose: stopped == true, result == nil
- Done: result set

**Moves**

- Waiting for headers → Reading: readable headers arrive (`SearchHTTPClient.swift:116`)
- Waiting for headers → Stopped on purpose: an error page, a redirect or a file it will not read (`SearchHTTPClient.swift:112`)
- Reading → Stopped on purpose: the size limit is reached (`SearchHTTPClient.swift:125`)
- Reading → Done: the request completes (`SearchHTTPClient.swift:151`)
- Stopped on purpose → Done: the cancel it asked for arrives and counts as success (`SearchHTTPClient.swift:139`)

**Wrong states that can happen**

- **A stop by the user looks like a normal answer**
  - How: If the user stops the search after Enigma ended the request itself, stopped is true and the answer counts as success (137). Every caller checks for cancellation afterwards.
  - You would see: None.
  - Code: `SearchHTTPClient.swift:137`, `SearchHTTPClient.swift:125`

**Checked and ruled out**

- The request completes before anyone waits: send() stores the continuation before it resumes the task (67, 68). A task cancelled before that still answers through result (96-99).
- The continuation is resumed twice or never: URLSession completes each task once, and the lock swaps the continuation out (150-154).

**Why this rating:** Small, private, and one object per request. The callbacks come one at a time.

**Tests today:** EnigmaTests/SearchHTTPClientTests.swift: testClientStopsAtByteLimit - the size limit; EnigmaTests/SearchHTTPClientTests.swift: testClientStopsAtTheHeadersOfWhatItWontRead - stopping at the headers; EnigmaTests/SearchHTTPClientTests.swift: testClientCancels - a real cancel; EnigmaTests/SearchHTTPClientTests.swift: testClientDoesNotFollowRedirects - redirects

**Suggestion:** Fine as it is.

### F9-10 · Waiting for an answer that cannot be cancelled

**Leave as is** · OneAnswer · continuation, optional-as-state

Looking up a host name and asking Apple for an address may never answer once they are cancelled. This helper resumes the caller with the answer or the cancellation, whichever comes first, even if it comes before the caller waits.

**Kept in**

- `continuation` (`PageReader.swift:449`): the waiting caller
- `early` (`PageReader.swift:450`): the first result, also kept as "already answered"

**States**

- Nobody waiting yet: both nil
- Waiting: continuation set, early == nil
- Answered: early set, continuation == nil

**Moves**

- Nobody waiting yet → Waiting: set(_:) (`PageReader.swift:455`)
- Nobody waiting yet → Answered: a cancel comes first (`PageReader.swift:464`)
- Waiting → Answered: the first result (`PageReader.swift:468`)
- Answered → Answered: set(_:) after an early result: the caller is resumed at once (`PageReader.swift:458`)

**Checked and ruled out**

- Two results resume the caller twice: The lock takes the continuation out before it is resumed (467), and later results find none (463).

**Why this rating:** A small lock-protected type with two methods. This is the right shape for it.

**Tests today:** EnigmaTests/PageReaderTests.swift: testSystemResolverReturnsOnCancellation - a lookup that never answers; EnigmaTests/WebSearchTests.swift: testACancelledAddressLookupEnds - an address lookup that never answers

**Suggestion:** Fine as it is. Apple Maps' place search should use it too (F9-14).

### F9-12 · The reading window

**Leave as is** · OnDeviceSearchProvider.read · timing, generation-token

Up to six pages are read at once. Reading ends when five pages passed, when three passed and nothing came for 0.7 s, when 3 s are over, or when the list runs out. Counters and events in one loop decide.

**Kept in**

- `outcomes` (`OnDeviceSearch.swift:709`): what came of each page
- `passed` (`OnDeviceSearch.swift:710`): pages that passed; also the number a quiet-time timer is compared with
- `running` (`OnDeviceSearch.swift:710`): reads under way
- `next` (`OnDeviceSearch.swift:710`): the next page in the list

**States**

- Reading: running > 0, passed < 3
- Enough, waiting briefly for more: passed is 3 or 4, a quiet-time timer is running
- Over: the loop has ended and the group is cancelled

**Moves**

- Reading → Enough, waiting briefly for more: the third page passes (`OnDeviceSearch.swift:726`)
- Enough, waiting briefly for more → Enough, waiting briefly for more: a fourth page passes and the old timer no longer counts (`OnDeviceSearch.swift:718`)
- Enough, waiting briefly for more → Over: 0.7 s without another page (`OnDeviceSearch.swift:719`)
- Reading → Over: five pages passed (`OnDeviceSearch.swift:724`)
- Reading → Over: no reads are left (`OnDeviceSearch.swift:737`)
- Reading → Over: 3 s are over (`OnDeviceSearch.swift:719`)

**Checked and ruled out**

- A quiet-time timer from an earlier page ends the reading too soon: Each timer carries the number of pages at its start, and older ones are ignored (718).
- A page that will not stop holds up the search after the window: The group waits for every read (739-741), but the fetch, the name lookup and the extraction all answer a cancel at once.

**Why this rating:** Everything is local to one function, and ReadEvent already names what can happen.

**Tests today:** EnigmaTests/OnDeviceSearchTests.swift: testEarlyStopAfterEnoughPassingPages - five pages; EnigmaTests/OnDeviceSearchTests.swift: testASlowPageIsLeftBehindOnceThreePass - three pages and quiet; EnigmaTests/OnDeviceSearchTests.swift: testHangingPageEndsAtWindow - a page that hangs; EnigmaTests/OnDeviceSearchTests.swift: testHangingExtractionEndsAtWindow - an extraction that hangs; EnigmaTests/OnDeviceSearchTests.swift: testFailedPageIsReplacedFromQueue - the next page steps in

**Suggestion:** Fine as it is.

### F9-13 · The blocked-sites lists the page reader uses

**Leave as is** · BlockedCheck · optional-as-state, call-order

The page reader is made before the lists are loaded, so it asks a small box that each search fills. An empty box means that everything is blocked.

**Kept in**

- `quality` (`OnDeviceSearch.swift:942`): the lists of the latest search; nil means refuse every page

**States**

- Not loaded: quality == nil: every page is refused
- Loaded: quality set

**Moves**

- Not loaded → Loaded: a search loads the lists (`OnDeviceSearch.swift:143`)
- Loaded → Loaded: the next search loads them again (`OnDeviceSearch.swift:143`)

**Wrong states that can happen**

- **One search uses the lists of another**
  - How: There is one box for all searches (138). If the user blocks a site while a search is running and a second one starts, the first also gets the newer lists.
  - You would see: None that matters: the newer lists are what the user wants.
  - Code: `OnDeviceSearch.swift:138`, `OnDeviceSearch.swift:143`

**Checked and ruled out**

- Pages are read before the lists are loaded: searchWeb loads the lists (254) before it reads anything (362). If the loading fails, the search ends there. An empty box refuses pages, so a mistake would lose pages and not let a blocked one through.

**Why this rating:** The empty state fails in the safe direction.

**Tests today:** EnigmaTests/OnDeviceSearchTests.swift: testRefusedPageLosesItsSnippet - a refused page; EnigmaTests/PageReaderTests.swift: testRedirectToBlockedSiteDropsPage - the reader's use of the check

**Suggestion:** Fine as it is.

### F9-14 · One Apple Maps search and its 3 s limit

**Leave as is** · MapKitPlaceSearch · timing, continuation, call-order

A places search looks within 5 km, then 20 km, then anywhere, and keeps the best list so far. After 3 s it is cancelled. The limit only takes effect once Apple's search lets go, which nothing in the code says or checks.

**Kept in**

- `kept` (`PlaceSearch.swift:61`): the best list so far, used if a wider search fails or is late
- `search` (`PlaceSearch.swift:119`): Apple's search, which is cancelled when time is up
- `first` (`LookupTimeLimit.swift:15`): whichever ended first, the search or the limit

**States**

- Searching nearby: span is 5 km, kept is empty
- Searching wider: kept has one or two places
- Out of time, waiting for Apple Maps to let go: the limit ended first, the group still waits for the search
- Answered: places() returned or threw

**Moves**

- Searching nearby → Searching wider: fewer than three places (`PlaceSearch.swift:68`)
- Searching nearby → Answered: three or more places (`PlaceSearch.swift:75`)
- Searching wider → Out of time, waiting for Apple Maps to let go: 3 s pass (`LookupTimeLimit.swift:14`)
- Out of time, waiting for Apple Maps to let go → Answered: the cancelled search ends (`PlaceSearch.swift:125`)

**Not settled by reading**

- Time is up, but Apple's search never answers after its cancel. LookupTimeLimit.run uses a task group, which does not return until the cancelled search has ended (8-14). The search ends only if MKLocalSearch calls back after cancel() (123, 125). Two of its sister requests do not: LocationService says "a cancelled request never calls back" (277) and works around it with OneAnswer, and MapCard says the same and uses its own timer (122), added after a review found that a stalled lookup hung Open in Maps (D159). The places search has no such workaround, and the CP6 plan says that MapKit stopping promptly "isn't measured". A look at MapKit's code on this Mac shows that cancel() itself does not call back, but also that, unlike the address request, a late answer is not thrown away, so an answer with an error is likely. To settle: start a real MKLocalSearch, cancel it while isSearching is true, and see whether start() returns. Effect if so: If it never answers, the reply hangs on finding places, and Stop cannot end that tool call either, because it waits in the same group.

**Checked and ruled out**

- A slow wider search throws away places already found: Whatever kept holds is returned when the wider search fails or is late (71-75).

**Why this rating:** changed from fragile when checked.

**Check:** SETTLED by experiment on macOS 27.0: a cancelled MKLocalSearch throws within 3 ms (4 of 4 while searching), so the 3 s limit holds. No hang.

**Tests today:** EnigmaTests/PlacesAndWeatherTests.swift: testLookupsTimeOut - the limit, with a stand-in that obeys a cancel; EnigmaTests/PlacesAndWeatherTests.swift: testRegionWidensWhenFewerThanThree - the three steps

**Suggestion:** Whatever the check shows, give live() the same protection as the address lookup: startWithCompletionHandler and OneAnswer, resumed with CancellationError in onCancel. Then the limit always holds.

### F9-17 · Reading the Google News feed

**Leave as is** · RSSItems · parser-mode, optional-as-state

The XML parser reports tags and text one by one. The object remembers whether it is inside a headline and inside which of its fields.

**Kept in**

- `current` (`GoogleNewsSearch.swift:126`): the headline being read; nil outside one
- `element` (`GoogleNewsSearch.swift:127`): the field being read; nil between fields
- `text` (`GoogleNewsSearch.swift:128`): the field's text so far
- `sawChannel` (`GoogleNewsSearch.swift:125`): this really is a feed
- `items` (`GoogleNewsSearch.swift:124`): finished headlines

**States**

- Outside a headline: current == nil
- In a headline, between fields: current set, element == nil
- In a field: current set, element set

**Moves**

- Outside a headline → In a headline, between fields: <item> (`GoogleNewsSearch.swift:134`)
- In a headline, between fields → In a field: <title>, <source> or <pubDate> (`GoogleNewsSearch.swift:137`)
- In a field → In a headline, between fields: the field's closing tag (`GoogleNewsSearch.swift:153`)
- In a headline, between fields → Outside a headline: </item> (`GoogleNewsSearch.swift:156`)

**Wrong states that can happen**

- **A feed that breaks off counts as complete**
  - How: If the XML ends early, the finished headlines are used (78). That is on purpose.
  - You would see: Fewer headlines, all of them whole.
  - Code: `GoogleNewsSearch.swift:78`, `GoogleNewsSearch.swift:155`

**Checked and ruled out**

- A field is open but no headline is: element is set only while current is set (135). </item> cannot come before the field's own closing tag in valid XML, and the parser stops at invalid XML.

**Why this rating:** This is how XMLParser has to be used. It is 35 private lines.

**Tests today:** EnigmaTests/SearchFactsAndNewsTests.swift: testNewsFeedParsesNewestFirstWithPublisherAndDate - a whole feed; EnigmaTests/SearchFactsAndNewsTests.swift: testNewsSearchFailureGivesNil - not a feed

**Suggestion:** Fine as it is.
