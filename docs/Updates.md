# Updates

Installed copies of Enigma find, download and install new versions by
themselves through [Sparkle](https://sparkle-project.org) 2. The owner publishes
a release with one script, `scripts/release.sh`. The design is in
[superpowers/specs/2026-10-18-sparkle-updates-design.md](superpowers/specs/2026-10-18-sparkle-updates-design.md).

## What users see

- **A daily check.** Once a day Enigma fetches the update feed,
  `appcast.xml` on `main`, from
  `https://raw.githubusercontent.com/leow427/Enigma/main/appcast.xml`. It
  doesn't ask first whether to check. A failed background check is silent and is
  tried again the next day.
- **Quiet downloads.** With automatic download on, a new version downloads in
  the background and installs when Enigma quits.
- **Menu-bar items.** The Enigma menu has **Check for Updates…**, greyed out
  while Sparkle is busy or an update waits to install.
  Once an update has downloaded, **Restart to Update to X** appears above it
  and installs and relaunches straight away. If Sparkle found an update but
  could not download it by itself (automatic download is off, or installing
  needs an administrator), the same slot shows **Update to X Available…**,
  which opens Sparkle's update window. That item disappears once the user
  dismisses or skips the update; a downloaded update stays until it installs.
- **Update available.** While an update waits (either menu item above), the
  menu bar icon carries a small dot, drawn into its template image so it
  follows the menu bar's light and dark appearance, and its tooltip and
  VoiceOver label say "Enigma, update available". (A second dot, lower on the
  icon, says a reply or a question waits in the hidden window; see [Chat](Chat.md).) In the main window, a quiet
  **Update available** item (secondary text with a small accent dot) sits at
  the top right, beside the sidebar too, and does what the menu item does
  (`AppUpdater.performPendingUpdate`). For a downloaded update it reads
  **Restart to update**. Both go once the update installs or is
  dismissed. The compact panel doesn't show it, and nothing else alerts,
  sounds or notifies beyond what Sparkle shows. `MenuBarController` follows
  `AppUpdater.pendingUpdate`; `EnigmaTopBar` draws the item.
- **Asking first.** Restarting asks only when something would be lost: a reply
  being written, a change to your files such as an Undo, a model download or install, a temporary chat, an unsent,
  set-aside or queued message, or a sent one open in its editor (`UnfinishedWork`).
  The tour's own example chat doesn't count. **Restart now** in the tour and **Reopen
  Enigma** on the Screen Recording card ask about the same things (`AppRelaunch`). **Later** keeps the update, which also
  installs when Enigma quits. An ordinary Quit doesn't ask.
- **One copy.** A second copy of Enigma, for example one still in Downloads, shows
  the running one and quits before it opens or writes any chats (`SingleCopy`),
  because each copy writes the whole chat file. If the running one can't be shown,
  as when it was moved after it opened, an alert says to quit it first. Xcode's own builds don't count as
  a running copy; `ENIGMA_ALLOWS_SECOND_COPY=1` lets a Debug build run beside one.
- **Gentle reminders.** Sparkle shows a scheduled update alert itself only
  near launch or after the user has been idle. At other times Enigma offers
  the update in the menu instead of interrupting.
- **Settings → About.** One switch turns the daily check on or off.
  Another turns automatic download and install on or off; it is unavailable
  while checks are off. Beside the character are the version and build, when
  Enigma last checked, and a **Check now** button. Once an update has
  downloaded, it says "X is ready. Restart to update." instead, and the button
  is off, since Sparkle doesn't look for another one until that installs.
- **What's new?** After Enigma launches on a newer build than last time, an
  outlined **What's new?** button sits at the top right of the main window
  (VoiceOver: "What's new in Enigma X"). It opens the release notes, rendered
  as Markdown, for every version since the last one seen, newest first, so a
  skipped version's notes are there too. Once opened, the button is gone for
  good for that version; until then it stays across launches. Enigma
  remembers the last build and version seen (`whatsNew.lastSeenBuild.v1` and
  `whatsNew.lastSeenVersion.v1` in `UserDefaults`). A fresh install shows
  nothing. Someone updating from a version before this feature has no saved
  build; a finished welcome setup marks them as an existing user, and they
  see the running version's notes only (if they leave it unopened, the next
  update shows both versions' notes). Starting the selection panel or
  replaying the welcome setup closes the sheet, as it does Help. The notes
  come from `docs/release-notes/`, which the app bundles as its
  `release-notes` folder, so they work offline and for copies installed with
  `scripts/install-app.sh`.
  `WhatsNew` in `Enigma/App/WhatsNew.swift` holds the logic.

![What's new? in the top bar, with the sidebar shown (top) and hidden](images/top-bar-whats-new-paper.png)

![Update available in the top bar, with the sidebar shown (top) and hidden beside What's new?](images/top-bar-update-available-paper.png)

![The What's new sheet with the 0.13.4 notes](images/whats-new-paper.png)

Updates keep the bundle identifier and the signing identity, so Screen
Recording, Accessibility, Full Disk Access, Automation and Keychain approvals
carry over. Chats, models and credentials are not touched. The one exception
was 0.13.1, the first Developer ID release in the feed, which changed the
signing identity once; see [Developer ID and notarization](#developer-id-and-notarization).

Builds from Xcode (Debug) refuse background checks, so a development build
never replaces itself. **Check for Updates…** still works in Debug for
testing.

## Moving into Applications

Sparkle can only replace Enigma where it is installed. A quarantined download
opened from outside Applications runs from an App Translocation copy, a
random read-only path, and can never update. So at launch Enigma checks where
it runs and offers to move itself:

- **When it asks.** When Enigma is translocated, or runs from anywhere outside
  `/Applications` and `~/Applications` (subfolders count as inside). It never
  asks in Debug builds or in the hosted unit tests. Only Debug is excluded, so
  a Release build run from DerivedData (Profile or Archive in Xcode) does
  offer the move; choose **Not Now** or **Don't ask again** there.
- **Move offer.** **Move to Applications** copies Enigma to
  `/Applications/Enigma.app` (always named `Enigma.app`, even if the download
  was `Enigma 2.app`), moves the download to the Trash, and reopens the new
  copy once the old process has quit.
- **Home-folder fallback.** A standard account cannot write to
  `/Applications`, so Enigma moves to `~/Applications/Enigma.app` instead,
  creating the folder if needed. Sparkle updates there without an
  administrator password. There is no administrator path.
- **Reopen in place.** If Enigma is translocated but its original already
  sits in an Applications folder (for example, moved there with `mv`), the
  offer is **Reopen**: Enigma clears the download flag on the original and
  reopens it, without copying.
- **Replace confirmation.** If Applications already has an Enigma, a second
  alert names its version (and warns when it is newer). If that copy is running, the
  alert says that it will quit, and that a temporary chat or an unsent message will be
  lost. **Replace** quits that
  copy if it is running, sets it aside, and moves it to the Trash once the new
  one is in its place. If anything fails, the old copy goes back; **Cancel** keeps
  everything as it was.
- **Quarantine removal.** A copy moved by anything other than Finder keeps
  `com.apple.quarantine` and would be translocated again. Enigma removes the
  attribute from the new copy before touching an old one; the user has already approved this
  build, and the code signature is unchanged, so permissions carry over.
- **Not Now and Don't ask again.** **Not Now** keeps Enigma running where it
  is, and the offer returns at the next launch. Checking **Don't ask again**,
  with either button, stores `true` under the `UserDefaults` key
  `installLocation.dontAskToMove`, and Enigma never asks again.
- **Failures.** If any step fails, an alert gives the reason and suggests
  dragging Enigma into Applications in Finder; Enigma keeps running where it
  is. A staged copy is removed, and an existing copy is only touched once the
  new one is ready to take its place.
- **A move cut short.** Enigma stages the new copy as a hidden
  `.Enigma-<UUID>.app` beside its destination. If a crash or a power cut stops
  the move, the next launch from that folder removes it once it's a day old.

Three files implement it: `Enigma/App/InstallLocation.swift` (the decision,
version comparison and alert wording; no AppKit or file access),
`Enigma/App/ApplicationMover.swift` (copy, replace, quarantine removal,
trashing the original) and `Enigma/App/MoveToApplicationsPrompt.swift` (the
translocation check, the alerts and the relaunch). `ApplicationDelegate`
runs it before Sparkle starts, so nothing else starts in a process that is
about to quit. The design is in
[superpowers/specs/2026-10-19-move-to-applications-design.md](superpowers/specs/2026-10-19-move-to-applications-design.md).

## What is sent

The check is an HTTPS request for the feed. Sparkle's User-Agent names the app
and its version. System profiling (`SUEnableSystemProfiling`) is off, so
nothing about the Mac is sent. The update itself downloads from the GitHub
release.

## How it is built

- `Enigma/App/AppUpdater.swift` holds the state the menu bar and Settings read.
  It has no Sparkle types.
- `Enigma/App/SparkleUpdaterBackend.swift` is the only file that imports
  Sparkle. It owns an `SPUStandardUpdaterController` and reports to
  `AppUpdater.shared`. `ApplicationDelegate` starts it after launch, after the
  test-host early return, so hosted unit tests never start Sparkle.
- `Info.plist` sets `SUFeedURL` from the `ENIGMA_UPDATE_FEED_URL` build
  setting, `SUPublicEDKey`, `SUEnableAutomaticChecks`, `SUAutomaticallyUpdate`
  and `SUScheduledCheckInterval` (86400 seconds). The version comes from
  `MARKETING_VERSION` and the build number from `CURRENT_PROJECT_VERSION`.
  Sparkle compares the build number, so it must be a plain integer that grows
  with every release.
- The feed URL is an app-target build setting rather than an `.xcconfig` value,
  because `//` starts a comment in `.xcconfig` files. A test build can point
  elsewhere with `xcodebuild … ENIGMA_UPDATE_FEED_URL=<url>`.
- `docs/release-notes/` is a folder reference in the app target's resources,
  so every file there lands in `Enigma.app/Contents/Resources/release-notes/`
  without listing each one. `WhatsNew` reads the `X.Y.Z.md` files at launch; in the XCTest
  host, `WhatsNew.shared` is inert, because the host shares the installed
  app's defaults.

Tests: `AppBundleTests` (Info.plist keys, versions, the embedded framework),
`AppUpdaterTests` (state, the menu items, Debug checks) and
`EnigmaSettingsTests.testUpdateSwitchesAndCheckNowReachTheUpdater`. They use a
fake backend and stay offline. `InstallLocationTests` (the move decision,
version comparison and alert wording) and `ApplicationMoverTests` (install,
replace, quarantine removal and discarding the original, in a temporary
folder with a fake Trash) cover moving into Applications. `WhatsNewTests`
(which notes show, when they're remembered, loading the bundled folder),
`EnigmaMainWindowTests.testWhatsNewSitsTopRightWithOrWithoutTheSidebarAndGoesOnceOpened`
and `testUnderReduceMotionOpeningWhatsNewMovesTheComposerAtOnce`,
the `.notice` cases in `EnigmaControlsTests` and the sheet's closing in
`ShellPresentationTests` cover What's new?.

## One-time setup: the update signing key

Every update archive is signed with an EdDSA (Ed25519) key. Installed copies
trust only archives signed with the key whose public half is `SUPublicEDKey` in
`Info.plist`, and check that before unpacking one
(`SUVerifyUpdateBeforeExtraction`). Sparkle reads the setting from the installed
copy, so it protects every update after the one that brings it.

1. Resolve the packages (any build does this). Sparkle's tools are in the
   DerivedData folder under
   `SourcePackages/artifacts/sparkle/Sparkle/bin/`.
2. Run `generate_keys` once. It stores the private key in the login keychain
   and prints the public key, which goes into `SUPublicEDKey`.
3. Back up the private key: `generate_keys -x <file>`, store the file in a
   password manager, then delete it.
4. To release from another Mac, restore it with `generate_keys -f <file>`.

Losing the private key no longer strands installed copies once they run a
Developer ID release. Sparkle lets one update change either the EdDSA key or
the Apple code signing certificate, never both. So a release signed with the
same Developer ID and a new key, with the new public key in `SUPublicEDKey`,
moves them to the new key. Because copies check an archive before unpacking it,
that release's update must be the Developer ID-signed DMG: a zip carries no code
signature of its own, so they would refuse it. Copies older than the first Developer ID release
would still need a manual download.

The first `release.sh` run on a Mac asks for keychain access to the key when
`generate_appcast` signs the archive. Choose **Always Allow** so later releases
do not stop at the prompt.

## One-time setup: Developer ID and notarization

Releases need two more things in the login keychain of the Mac that releases:

1. **A Developer ID Application certificate** for team `5JXMXR2W9L`: Xcode →
   Settings → Accounts → the team → **Manage Certificates…** → **+** →
   **Developer ID Application**. Back it up: in Keychain Access, export the
   certificate with its private key as a `.p12`, store it in a password
   manager, then delete the file. To release from another Mac, import the
   `.p12` there. `release.sh` stops if the keychain has none, or more than one
   valid one; after a renewal, remove the old certificate.
2. **A notarization profile** named `enigma`: make an app-specific password
   at account.apple.com (Sign-In and Security → App-Specific Passwords), then
   run `xcrun notarytool store-credentials enigma`. Leave the App Store Connect
   API key path empty, and enter the Apple ID, the password and the team ID.
   `release.sh` checks the profile with `notarytool history` before it builds.

The first signing with the Developer ID key may ask whether `codesign` can use
it. Choose **Always Allow**.

## Releasing

1. Write `docs/release-notes/<version>.md` in Markdown and merge it into `main`.
   The app bundles every file there for its What's new? sheet, which shows
   them with the chat's Markdown renderer, so keep to headings, paragraphs
   and lists. The first line must be `# Enigma <version>`; the script checks.
2. Go through the [release checklist](#release-checklist).
3. Optionally rehearse: `scripts/release.sh --dry-run <version>`.
4. Run `scripts/release.sh <version>` from a clean `main` that is level with
   `origin/main`.

The script builds, commits and tags in a temporary worktree of that commit, so
the checkout can be used normally meanwhile; at the end it is fast-forwarded
if it is on `main`. Its DerivedData and copies of the archives stay in
`~/Library/Caches/Enigma-Release/`. It stops at the first failure:

1. **Preflight.** The version is `X.Y.Z` and newer than the current
   `MARKETING_VERSION`, the release notes exist and start with
   `# Enigma <version>`, the tag `v<version>` doesn't
   exist locally or on `origin`, no `release/<version>` branch is left on
   `origin` from an earlier try, `gh` is signed in, and Sparkle's tools resolve.
   It also checks the branch is `main`, the tree is clean, and `HEAD` equals
   `origin/main` after a fetch. The keychain must hold exactly one valid
   Developer ID Application certificate for the project's `DEVELOPMENT_TEAM`,
   and `notarytool` must sign in with the `enigma` profile. It warns, without
   stopping, when the bundled search lists were last checked for newer versions
   more than 60 days ago.

   It also looks up the commit's CI run. A failed one stops the release. If
   there is none, it starts one. The build goes on meanwhile, and the run must
   have passed before step 7. A dry run only warns.

   `--skip-ci-check` waits for no CI run, here or in step 7, and says so. It is
   only for a GitHub outage. While `main` is protected, GitHub still refuses the
   last step until the checks have passed, so the release is on GitHub but
   installed copies aren't offered it yet.
2. **Bump.** `MARKETING_VERSION` becomes `<version>` and
   `CURRENT_PROJECT_VERSION` goes up by one, in both app configurations.
3. **Build and verify.** It runs `xcodebuild archive` (Release,
   `-allowProvisioningUpdates`) and checks the built version and that the app
   bundles this version's release notes (a dry run copies them into its
   worktree first, so they needn't be committed yet). It checks that the
   debug symbols belong to the app and keeps them on this Mac as
   `~/Library/Caches/Enigma-Release/Enigma-<version>-dSYMs.zip`: without them,
   a crash report from that version shows only addresses. It refuses an app
   built with code coverage, which only tests need. The archive is signed
   for development, and its Sparkle helpers are only ad-hoc signed, unlike in
   an Organizer export. So the script re-signs everything with the Developer
   ID certificate, the hardened runtime and a secure timestamp. It follows
   [Sparkle's documented order](https://sparkle-project.org/documentation/sandboxing/#code-signing):
   `Installer.xpc`, `Downloader.xpc` (keeping its entitlements), `Autoupdate`,
   `Updater.app`, `Sparkle.framework`. Then it signs `Enigma.app`,
   keeping its entitlements. It then checks several things:
   - `codesign --verify --deep --strict` passes.
   - Every one of those items is signed by the Developer ID certificate, with
     the runtime flag and a secure timestamp.
   - The app's entitlements equal `Enigma.entitlements`, with no
     `get-task-allow`.

   It also
   compares the designated requirement with the previous GitHub release's app,
   taken from its zip, or for 0.9.x from its DMG mounted read-only. A changed
   requirement means every user would silently lose their permissions, so the
   script stops, unless `--accept-new-identity` was given (see
   [Developer ID and notarization](#developer-id-and-notarization)). That
   flag fails when the requirement hasn't changed, so it can't be left on.
4. **Notarize.** It zips the app and sends it to Apple's notary service with
   `notarytool submit`. Then it asks `notarytool info` for the result every 30
   seconds, so a dropped connection costs one check, and gives up after four
   hours. A team's first submissions can take that long; the first one took
   20–30 minutes. It stops unless the result is `Accepted`, printing Apple's
   log. Then `stapler staple` attaches the ticket to the
   app, `stapler validate` checks it, and `spctl --assess` must report
   `source=Notarized Developer ID`. If a later step fails, the signed app is
   kept in `~/Library/Caches/Enigma-Release/pending/<version>/`.
5. **Package.** `ditto -c -k --sequesterRsrc --keepParent` makes
   `Enigma-<version>.zip` from the stapled app, for updates. A signed
   `Enigma-<version>.dmg` is made from the same app, for first installs, and is
   notarized and stapled the same way, so a release waits on Apple twice.
6. **Appcast.** Sparkle's `generate_appcast` signs the zip with the keychain
   key and adds an item to `appcast.xml`. The options are
   `--embed-release-notes --maximum-deltas 0 --maximum-versions 0` and a
   download prefix of
   `https://github.com/leow427/Enigma/releases/download/v<version>/`. The
   script then checks the new item's `sparkle:version`,
   `sparkle:shortVersionString`, enclosure URL and `sparkle:edSignature`.
7. **Publish**, once CI has passed, in an order that never leaves the live
   feed pointing at a missing file. `main` takes changes only through a pull
   request, so the release commit goes through one too:
   1. commit `Release <version>` and tag `v<version>` in the worktree;
   2. push the commit to `release/<version>`, open a draft pull request, and
      wait for its checks. It stays a draft, which nobody can merge, until the
      files are online;
   3. push the tag;
   4. `gh release create --prerelease` with the zip, the DMG and the release
      notes;
   5. download the published zip and check that it is byte for byte the one
      that was signed;
   6. mark the pull request ready, merge it with a merge commit, and check that
      `main` has the new feed. From this point on, the raw feed serves the new
      item.

Every release is published as a GitHub pre-release while Enigma is in early
development, so the repository has no "Latest" release. Updates don't depend
on one: the feed is read from `main` and each enclosure URL names its tag. To
publish full releases later, drop `--prerelease` from `release.sh`.

The script checks that `origin/main` hasn't moved before it opens the pull
request, and again once the checks have passed, so don't merge anything else
during a release. A failure while building leaves the repository as it was. If a
later step fails, the script prints the commands that finish or undo the
release; the tag keeps the release commit. The finishing commands compare the
published zip with the signed one too.

If the checks failed because of a flaky test and nothing was merged into `main`
meanwhile, re-run them and finish with those commands: the build and its
notarization needn't be repeated. If the script can't confirm the merge, look at
the pull request on GitHub before anything else. If it was merged, the release is
live, and deleting its files would break the update for installed copies. If it
wasn't, merge it there once its checks pass.

The previous release used for the signature check is the newest one that isn't
a draft. Pre-releases count, since every release is one.

`--dry-run` runs steps 1–6 in a temporary detached worktree of `HEAD`. It
copies the zip, the DMG, the debug symbols, `appcast.xml` and `project.pbxproj` to
`~/Library/Caches/Enigma-Release/dry-run/<version>/`, prints the appcast diff,
and removes the worktree. In a dry run, the branch, clean-tree and
`origin/main` checks only warn, so it can be rehearsed from a feature branch.
Every other check still fails hard. A dry run does send the build to Apple's
notary service, which keeps it private, but it commits, tags, pushes and
publishes nothing. For the [manual check](#manual-end-to-end-check),
`ENIGMA_RELEASE_TEST_FEED_URL=<url> scripts/release.sh --dry-run <version>`
builds an app that checks a test feed instead. A real release refuses this
variable.

Releases are zips from 0.10.0 on; 0.9.x shipped as DMGs without an updater.
From 0.13.3 on, each release also carries `Enigma-<version>.dmg` for first
installs (Sparkle still updates from the zip). Friends install the newest
release by hand once: open the DMG, drag `Enigma.app` onto the Applications
shortcut beside it, and open it from Applications. The window layout is set by
Finder during the release, which needs Automation permission for the terminal
running `release.sh`; without it the DMG works with Finder's default layout. Notarized releases
open after macOS's usual "downloaded from the Internet" confirmation. Releases
before the first Developer ID release need **Open Anyway** in System
Settings → Privacy & Security the first time.

### Release checklist

These need the network, an account or a model, so CI can't run them. Note the
version each last passed on when you run it.

| Check | How | Last passed on |
| --- | --- | --- |
| Search lists | `python3 -I scripts/update-search-lists.py --update-pins`, review the old and new commits it prints, then commit. See [Web Search](Web-Search.md#maintenance) | 2026-12-26, after 0.13.5 |
| Web search | `TEST_RUNNER_ENIGMA_LIVE_SEARCH=1` with `WebSearchLiveTests`; see [Testing](Testing.md) | 0.13.5 |
| ChatGPT and Claude Code | Send one message, and one that searches the web, with each | |
| Local model | One message and one screenshot, on an installed model | |
| Sparkle | Compare the version in `Package.resolved` with the [newest release](https://github.com/sparkle-project/Sparkle/releases); Dependabot doesn't watch it. After changing it, change the version in `Enigma/Resources/ThirdPartyNotices.txt` and run the [manual check](#manual-end-to-end-check) | |

## Resolved during implementation

| Question | Outcome |
| --- | --- |
| Do Markdown release notes embed? | Yes. With `--embed-release-notes`, `Enigma-<version>.md` becomes `<description sparkle:format="markdown">` with the Markdown in CDATA, so no conversion is needed. |
| Does `--maximum-deltas 0` make deltas? | No. The 0.10.0 dry run wrote one item and no delta files or `sparkle:deltas`. |
| Does `generate_appcast` keep older items whose archives are not in the folder? | Yes. A dry run of 0.10.1 against a feed already holding 0.10.0 (build 2) kept that item and added 0.10.1 (build 3): "Wrote 1 new update, updated 0 existing updates, and removed 0 old updates". `--maximum-versions 0` keeps every item. |
| Does the free-team Release archive carry `get-task-allow`? | No. The archived app's entitlements are just the three in `Enigma.entitlements`. It is signed "Apple Development" with the hardened runtime. `release.sh` now fails if that changes. |
| Are Sparkle's helpers signed in the archive? | No: `Installer.xpc`, `Downloader.xpc`, `Autoupdate` and `Updater.app` come out of `xcodebuild archive` ad-hoc signed. `release.sh` re-signs them, as described in step 3. |
| Does 0.10.0 keep v0.9.1's designated requirement? | Yes, compared against the app in the v0.9.1 DMG. |
| Exact Sparkle 2.10.0 Swift spellings | `updater(_:mayPerform:) throws`, `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`, `updater(_:didFinishUpdateCycleFor:error:)`, `standardUserDriverShouldHandleShowingScheduledUpdate(_:andInImmediateFocus:)`, `standardUserDriverWillHandleShowingUpdate(_:forUpdate:state:)`, `standardUserDriverDidReceiveUserAttention(forUpdate:)`, `standardUserDriverWillFinishUpdateSession()`. |
| Does a local `http://127.0.0.1` test feed work? | Yes; Sparkle fetched the feed and update over it (see the manual check below). |
| Does renewing the certificate change the designated requirement? | Not with Developer ID, whose requirement names the team and not one certificate (two rows down). `release.sh` stops if it ever changes. |
| Does the paid membership change the team ID? | No. Team `5JXMXR2W9L` became the paid team (2026-10-29); the Apple Development certificate and `install-app.sh` copies are unchanged. |
| What is a Developer ID release's designated requirement? | `identifier "com.leow427.AISpotlight" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = "5JXMXR2W9L"`: the team, not one certificate (0.13.0 dry run, 2026-10-30). |
| Does the archive embed a provisioning profile? | No; the entitlements need none, so Developer ID needs no profile. |
| How long does notarization take? | The team's first submission took 20–30 minutes; the next one under 5. Inside a sandboxed shell `notarytool wait` lost its connection, so `release.sh` polls `notarytool info`. |

## Manual end-to-end check

The owner ran this once before 0.10.0 went to friends. It needs a real signed
install, because of the macOS permission prompts. Run it again after changing
Sparkle, with the versions of that release:

1. Build a signed 0.10.0 with `ENIGMA_UPDATE_FEED_URL` pointing at a local
   test feed served from the Mac, and install it to `/Applications`. Grant
   Screen Recording and Accessibility.
2. Produce a 0.10.1 with `scripts/release.sh --dry-run 0.10.1`, and put its
   zip and `appcast.xml` in the test feed folder.
3. Confirm all of these: the update downloads automatically, the **Restart to
   Update to 0.10.1** item appears, it installs and relaunches, Settings shows
   the new version, and Screen Recording and Accessibility are still granted.
4. Replace the zip with a tampered copy (one byte changed). Confirm that
   Sparkle rejects it and 0.10.0 keeps running.

Result (2026-10-18, run with a 0.10.0 zip quarantined like a Safari
download, served from `http://127.0.0.1:8000`):

- **First open:** right-click → Open offered only Done / Move to Trash;
  System Settings → Privacy & Security → **Open Anyway** was needed, as
  expected for a build that is not notarized.
- **Install location matters:** moved into `/Applications` from Terminal,
  the quarantined app ran from an App Translocation copy and fetched nothing.
  Dragged from Downloads into Applications in Finder, it ran in place and
  checked at launch. Friends should drag the app into Applications in Finder
  before opening it; since the move to Applications was added, Enigma
  offers to move itself there when they don't (see
  [Moving into Applications](#moving-into-applications)).
- **First launch:** Sparkle does not check on an app's first launch; it
  records the check time and waits a day.
- **Automatic update:** passed. The local `http` feed works. Enigma fetched
  the appcast and the 0.10.1 zip, showed **Restart to Update to 0.10.1**, and
  relaunched as 0.10.1 (3) with a valid signature. **Check for Updates…**
  then reported it was up to date. Screen Recording (and audio) access was
  still granted after the update; Accessibility was not checked separately.
- **Tampered update:** passed. Sparkle downloaded the zip with one byte
  changed, refused to install it with an error, and 0.10.0 (2) kept running.

### Manual check: moving into Applications

Run on 2026-10-19 by the owner with a signed Release build of 0.9.1, zipped
and quarantined like a Safari download, while `/Applications` held a copy
reporting 1.0 (so the replace step showed the newer-copy wording). The owner
reported that it worked. The steps:

1. Open it from Downloads. The move offer appears; accept. Enigma reopens from
   `/Applications/Enigma.app`, is not translocated (`ps` shows the real path),
   and the download is in the Trash.
2. With a newer copy already in `/Applications`, the replace confirmation
   names both versions.
3. Move a quarantined copy into `/Applications` with `mv` and open it. The
   reopen offer appears, and after **Reopen** it runs in place.
4. **Not Now** returns at the next launch; **Don't ask again** stops it.

## Developer ID and notarization

Releases up to 0.12.0 were signed "Apple Development" by the free Personal
Team, so a downloaded copy needed **Open Anyway**. Since 0.13.1 (0.13.0 was
signed the same way, but was pulled from the feed within the hour),
`release.sh` signs with the team's Developer ID Application certificate,
notarizes and staples (steps 3 and 4 above), so Gatekeeper opens a download
after its usual confirmation. Debug runs and `scripts/install-app.sh` copies
keep the Apple Development signature; they aren't downloaded, so Gatekeeper
doesn't check them.

**The first Developer ID release changed the signing identity, once.** Its
designated requirement no longer names the Apple Development certificate, so
it was released with `scripts/release.sh --accept-new-identity <version>`.
Sparkle installs it because the EdDSA key is unchanged. macOS ties some
approvals to the signature, so anyone who updates from 0.12.0 or older has to:

- grant Screen Recording, Accessibility and Full Disk Access again in System
  Settings → Privacy & Security (Automation for Messages, Contacts and
  Location ask again when used);
- see a Keychain prompt for each saved cloud key or sign-in the first time
  Enigma reads it (the items live in the login keychain,
  `KeychainCredentialStore`); **Always Allow** keeps it.

The notes for 0.13.1 say so. The requirement now names the team ID rather than
one certificate, so a renewed Developer ID certificate keeps everyone's
approvals, and later releases run without the flag. If the identity ever has to
change again, do a dry run with the flag first, and say it in the notes.

The two signatures have different designated requirements. Swapping
`/Applications/Enigma.app` between a copy from `scripts/install-app.sh`
(Apple Development) and a downloaded or Sparkle-installed release (Developer
ID) makes macOS ask for every permission again, each time. An
`install-app.sh` copy still checks the feed, so it installs a release whose
build number is higher. For the same reason, the
[manual end-to-end check](#manual-end-to-end-check) now needs both builds signed the same way: install a Developer ID
build first (for example from a dry run's zip), not an `install-app.sh` copy.

Releasing from GitHub Actions is now possible, but it would put the Developer
ID certificate and a notarization credential in repository secrets, so
releases stay on the owner's Mac.
