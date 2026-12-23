# Recheck of debloat steps 11-17 against b21e734 (redesign + steps 1-10)

The Settings redesign (#117) landed between steps 8 and 9, so the findings for steps 11 to 17 were compared with the
new code. Read-only, by search and reading. Where this page and a finding differ, this page is right.

Counts (52 findings): 44 still apply, 7 apply with changes (B-7, C-1, D-4, E-8, H-8, I-5, J-4), 1 already done (D-2),
0 dropped whole (one part each of D-4, E-8 and H-8 drops out).

## Order and side by side

- J-3 is done (synchronized folders in project.pbxproj), so B-11, G-11, E-9, H-3, H-9 and I-9 need no project-file edit.
- The protocol changes J-4 waited for (F-2 to F-4) are in; `unload` already has a shared default.
- I-5 would have to edit owner-approved acceptance tests (see below), so that part is left out.
- Not side by side: 11 and 13 (EnigmaComposer: B-10, C-1); 11 and 17 (ApplicationDelegate, EnigmaSettingsTests);
  12 and 15 (AppShellView: B-11, I-5); 13 and 15 (EnigmaMessageList: E-4/E-5, E-9);
  14 and 15 (I-2 edits CodexAppServer and ClaudeCodeSubscriptionClient).
- 16 rewrites shared test files that 14 and 15 also touch (SubscriptionModelRefreshTests, SaveTestFolders is off limits,
  PassageRankerTests, EnigmaSettingsTests): run it after them.
- The README's step order itself can stay.

## Step 11

- B-3 still applies. `Enigma/App/AppShellView.swift`:361-365, 986-987, 2060-2083. The redesign kept the destinations.
  D-6 is already in, so the finding's note about fitting with it is moot.
- B-4 still applies. AppShellView.swift:1938-1953, 1964-1983; ComposerSubmission.swift:70-72.
- B-5 still applies. AppShellView.swift:322-324, 446, 1108-1126, 1495-1498, 1715-1718, 2014-2025;
  EnigmaCompactPanel.swift:157-190; ShortcutStore.swift:40-52. Do not fold `SettingsRoutes.pictures`
  (SettingsLogic.swift:302-315) into the shared screenshot property: it is a different rule.
- B-6 still applies. SpotlightPanelController.swift:195, 362-364, 462, 470-472, 575, 599-601, 640-642, 678, 711-713, 735-737.
- B-7 applies with changes. AI_SpotlightApp.swift:24-36, 69-71, 133-137; ApplicationDelegate.swift:208. The size is now
  `SettingsView.windowSize` (:60), and new tests use `hostingView` (EnigmaSettingsTests.swift:126, 1842): they need
  `NSHostingView` instead. The bug-report-window bug is still there.
- B-8 still applies. EnigmaMainWindowLogic.swift:532-603; KeyboardShortcutsHelpView.swift:153; EnigmaMainWindowTests:582-591.
- B-9 still applies. AppCommand.swift:3-12; MenuBarController.swift:139, 195; AppCommandTests:85-90.
- B-10 still applies. EnigmaComposer.swift:9-41; EnigmaCompactPanel.swift:259-292; AppShellView.swift:1081-1097, 1252-1271;
  ComposerIntentTests:341, 353.

## Step 12

- B-11 still applies. AppShellView.swift (2,096 lines): 340-392, 1735-1750, 1800-2056. The headless plan still skips the
  window tests that cover it. Needs B-3, B-4, B-5 and B-10 first.

## Step 13

- C-1 applies with changes. 11 plain-button sites now, not 10: EnigmaControls.swift:~450, ~1095, ~1183;
  EnigmaMainPage.swift:405; SettingsView.swift:404 (`SettingsNavigationItem`, replaces the two old Settings sites);
  new ModelsSettingsPage.swift:94 (`WhoAnswersChoice`); new ShortcutEditor.swift:230 (also checks `isEnabled`);
  AssistantActivityView.swift:81, 160, 335; MapCard.swift:282. Two do not fit a shared style:
  SettingsPages.swift:138 (ring drawn inside the label) and SettingsRows.swift:416 (ring over the whole line).
  The four style modifiers are unchanged. `showsFocusRing` in EnigmaSettingsTests (~1544) can help the test.
- C-2 still applies. EnigmaControls.swift:1806-1968. Every `EnigmaMenu` caller has a host; the redesign's new render
  tests without one open no menu, so only SaveSnapshotTests:56 needs the host.
- C-4 still applies. EnigmaCharacterStage.swift:39-84, 338-342, 495-498.
- D-2 already done by the redesign. `Enigma/Screen/MacPermissionRows.swift` has one `MacPermissionRow` and
  `MacPermissionState`; no `SettingsPermissionRow`, `showScreen` or `isKnown` remains in app or tests.
- D-3 still applies. KeyboardShortcutsHelpView.swift:47-54; WhatsNew.swift:152-159; FileCards.swift:204-211;
  WelcomeSetupView.swift:276-280; GuidedTour.swift:928-943.
- D-4 applies with changes. Keep: SettingsView.swift:17-20 init; WelcomeSetupView.swift:376-381 `note`;
  GuidedTour.swift:852 empty check. Drop: `SettingsPageHeader` no longer exists. `EnigmaNote` now differs in font size
  under Settings style (13 against 12), so check that before using it in FileCards or LocalModelViews.
- D-7 still applies. WelcomeSetupView.swift:28-35, 316-343.
- E-3 still applies. EnigmaSidebar.swift:23-54; SettingsView.swift:128, 268-273; GuidedTour.swift:740-749;
  AssistantActivityView.swift:258-269.
- E-4 still applies. EnigmaMessageList.swift:512-526, ~672.
- E-5 still applies. ChatCopy.swift:325-344; EnigmaMessageList.swift:634-670; SaveCards.swift:89 (only `isActive` user,
  and it passes no `isEmphasized`).
- E-8 applies with changes. Drop the `ToolStepBudget` part: ToolStepBudgetTests.swift:13-44, 188-189 assert the three
  decision cases by name, so a Bool would loosen them (the finding says no test names them). Keep the rest:
  ChatContext.swift:~85-110; ToolPermissions.swift:121-127; WeatherCard.swift:116-136.
- E-10 still applies. WeatherSky.swift:126, 142-144.

## Step 14

- G-3 still applies. ClaudeCodeSubscriptionClient.swift:~572-640; CloudToolCalling.swift:812-936.
- G-5 still applies. CodexRuntimeInstaller.swift:514-557; ResumableArtifactTransfer.swift:5-34.
- G-6 still applies. CodexRuntimeInstaller.swift:188-200, 341-358.
- G-7 still applies. CloudSettingsModel.swift:314, 915, 926, 935-1077; ClaudeCodeSubscriptionClient.swift:528-530.
- G-8 still applies. CloudDomain.swift:~108-136 (the redesign changed message strings only).
- G-11 still applies. CloudSettingsModel.swift:6, 15-222, 224, 1144. No project edit.
- F-7 still applies. LlamaServerVisionEngine.swift:1047-1083; CodexRuntimeInstaller.swift:477-512. Keep the engine
  wrapper's `timeout:grace:` signature (LocalVisionTests:754). Do it with G-5.

## Step 15

- E-2 still applies. AgentToolLoop.swift:104-122, ~214; AgentFileTools.swift:308-319, ~405-416. No test calls File
  Mode's `prepare` directly; check its trimming is pinned first.
- E-7 still applies. AssistantActivity.swift:178-193; AppShellView.swift:754; WebSearchTests:1620, 1633.
- E-9 still applies. EnigmaMessageList.swift:772-1059. `EnigmaChatNote` is used only by AppShellView and EnigmaMainPage.
- H-2 still applies. OnDeviceSearch.swift:446-560. Write the missing timeout, junk and skipped assertions first.
- H-3 still applies. WeatherLookup.swift:702, 1126; SearchAssist.swift:39; WebSearchContext.swift:23;
  WebSearchTool.swift:40; ArticleExtractor.swift:116; GoogleNewsSearch.swift:49-56.
- H-5 still applies. OnDeviceSearch.swift:615-627; SearchSiteRunner.swift:83-95.
- H-6 still applies. OnDeviceSearch.swift:780-786; PassageRanker.swift:78-80. Move the four calls in
  PassageRankerTests:93-102; add a `text/plain` search test first.
- H-7 still applies. LocationService.swift:112-124, 300-310.
- H-8 applies with changes. Drop the `Part.all` item: the redesign rewrote WebSearchSettingsSection and it has no parts.
  The other six remain: WikipediaSearch.swift:36, 66-73, 113; WikidataFacts.swift:70, 367; PlaceSearch.swift:89;
  WeatherLookup.swift:711, 933; OnDeviceSearch.swift:22, 357, 429; ResultRanking.swift:17, 186-193, 212;
  SourceQuality.swift:360.
- H-9 still applies. LocationService.swift and WeatherLookup.swift. No project edit.
- I-2 still applies. Still 15 encoder set-ups with `outputFormatting`; line numbers moved.
- I-4 still applies. MessagesIntentPolicy.swift:41; ScreenAttachment.swift:184; LocationService.swift:148;
  WebSearchPolicy.swift:108; SearchRouting.swift:20-34.
- I-5 applies with changes. MessagesAccessGate.swift:29-33; WorkspaceAccess.swift:130-135 (callers AppShellView:1699,
  LocalChatViewModel:924); SaveService.swift:231. The finding misses two direct `save` calls, in
  Acceptance/SaveCardAcceptanceTests:145 and SaveServiceAcceptanceTests:293; with SaveTestFolders:66 they are all
  owner-approved acceptance tests ("don't change one"). Decided: keep `SaveService.save` as it is and leave that part out.
  Not caused by the redesign.
- I-7 still applies. FileModeCoordinator.swift:28-38. Hand check as written.
- I-9 still applies. SelectionContextService.swift (1,098 lines); ScreenAttachment.swift:108 onwards. No project edit.

## Step 16

- J-4 applies with changes. Now 30 engine fakes. ScriptedLocalEngine.swift and its `LocalVisionServing` extension
  already give `unload`, `prepare`, `benchmark` and more, so about 28 empty `unload` copies can simply go. Add only the
  `install`, `selectModel`, `installedModels`, `download` and empty `stream` defaults. "No model" fakes:
  EnigmaSettingsTests:1648, FileModeUITests:914, and those in LocalModelSelectionTests and EnigmaWelcomeTests.
- J-5 still applies. Named helpers: AppUITestSupport:313, EnigmaSettingsTests:1769, EnigmaWelcomeTests:526,
  LocalModelSelectionTests:1113, WebSearchTests:2215, CloudToolInstallTests:668, SubscriptionModelRefreshTests:734.
- J-6 still applies. E.g. LocalBandwidthProbeTests:126; EnigmaSettingsTests:1754; CloudToolInstallTests:697;
  gates ChatCompactionTests:1078, ChatPersistenceTests:548, MessagesToolCallingTests:1603,
  ResumableArtifactTransferTests:494.
- J-7 still applies. CloudModeTests:442, 469 against ScreenTestSupport:4, 31; EnigmaSettingsTests:1662-1678.
- J-8 still applies. 45 `NSEvent.keyEvent(` calls, 21 in EnigmaMainWindowTests. Leave the one in
  Acceptance/SaveButtonsAcceptanceTests:155.
- J-9 still applies. Keyable window classes: BugReportTests:314, ChatCopyTests:612, EnigmaConversationTests:2337,
  EnigmaMainWindowTests:2883, EnigmaSettingsTests:1644, EnigmaWelcomeTests:853 (an NSWindow, not a panel).
- J-10 still applies. ScreenViewTests:956, 1406, 1425, 1509.
- J-11 still applies. MapCardTests:79; WeatherCardTests:351; CloudModeTests:429; LocalInferenceTests:662;
  RequestLifecycleTests:635; RequestTraceTests:147; ArticleExtractorTests:82; LocalToolStreamingTests:950;
  shared one AppUITestSupport:72; sleeps AppCommandTests:730-867.

## Step 17

- B-1 still applies. GlobalHotKeyMonitor.swift:185-259; SelectionShortcut.swift:85-157; ApplicationDelegate.swift:7-11,
  135-147. Renaming must also update ShortcutEditor.swift:109, ShortcutStore.swift:162-165 and EnigmaSettingsTests:510.
  The finding's doc line numbers are stale (the redesign rewrote those pages).
- B-1 is wrong that two actions can't share a shortcut: Reset, or switching off "Use one shortcut for both", can leave
  both on the same one, and then the order the monitors run in matters. So step 17 uses one monitor for both actions,
  which checks them in the order macOS called the old four.

## Code the redesign left unused

- `CloudSettingsForm.canRemoveAPIKey(for:in:)`, `Enigma/Cloud/CloudSettingsForm.swift`:37. `grep -rnw canRemoveAPIKey
  Enigma EnigmaTests scripts docs` finds only the declaration and EnigmaSettingsTests:1047. At 7cfdd14 the app called it
  (CloudSettingsPage.swift:157). Removing it means removing that test assertion, so check first whether the new
  remove-key button should still be guarded the same way.

Search used: every declared name in `Enigma/**/*.swift` that appears once in app code (comments stripped). It would
miss a name shared with other code, so this list may not be complete.
