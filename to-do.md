# To-do

> **Note for agents:** This file has three lists: **Release blockers for 1.0**,
> **Bug fixes** and **Features**. Each list is ranked by priority, most
> important first. Bug fixes generally come before features. Release blockers
> use IDs R1, R2, …; bug fixes use B1, B2, …; features use F1, F2, …. Keep that
> split, the ranking and the IDs when you add, reorder or finish items. Remove
> an item, or tick it off, once it is done and on `main`, and update any
> cross-references to it. Open features come first, in the order to build them;
> finished ones follow. Don't reuse an ID: F18, F19 and F20 were dropped on
> 2026-12-24, because the catalogue is down to three models with one version
> each. R2 (asking Anthropic and OpenAI about the sign-ins) and R4 (trying their
> API keys) were dropped the same day (owner).
>
> Features next in line are written out in full: **Today** (current
> behaviour, with the files and symbols involved), **Wanted** (behaviour as
> checkable outcomes, including the owner's decisions), **Files** (what to
> change, add and leave alone), **Tests**, **Docs**, **Depends on / blocks**
> and **Out of scope**. Later features stay brief until they are next; expand
> them the same way, checking every file and symbol against `main`. The
> step-by-step implementation plan goes in `docs/superpowers/plans/` when an
> item is picked up, not here. Name the plan after the item
> (`<date>-f2-message-queue.md`), say which item it drives in its first
> line, and add a **Plan:** line linking it under the item's heading. Before
> starting an item, look for that line and for any plan or spec that names
> the item.

## Release blockers for 1.0

Enigma is an early beta (reviewed 2026-12-24). These stand between it and a full
release, in order. Many need the owner or other people rather than code. More
features don't bring 1.0 closer.

### Start now

#### R1. Give it to people who aren't the owner

Nearly everything known about Enigma comes from one Mac. Start with 10 to 20
people the owner knows, on different Macs, and keep going through every step
below.

- Watch a few of them install it and finish setup without help. Note where they
  stop.
- Include Macs with 8 and 16 GB of memory. The local models were measured only on
  a 24 GB M5 Pro, and how long the 4B takes to start answering on 8 GB is
  unknown. Ask those testers for the numbers beside **Speed on this Mac**.
- Ask what they tried that didn't work, and what they stopped using.

**Done when:** testers on 8, 16 and 24 GB Macs have set it up alone and used it
for ordinary work, and what they reported is in the lists below.

### Before a public beta

#### R3. Do the checks that need the running app

An agent does these instead of the owner (owner, 2026-12-24). It ran what it could
that day against `main`, in the app's test host and on GitHub's Macs. It didn't use
the signed app, its permissions or the owner's accounts.

**Checked:**

- [x] Settings in Light and Dark: every page and every opened row looked at, with
  accounts and without. Nothing cut off, overlapping or hard to read.
- [x] Attach files, cancel, and change the save folder: the tests for these pass,
  with a stand-in for macOS's file picker.
- [x] A long chat on a real local model: Bonsai 2 9B summarized a chat of 43,000
  characters and still knew three facts from its start. That it starts in the
  background by itself is tested only with a stand-in model (F35).
- [x] The system prompt (F5) on Bonsai 2 9B and 2.5 27B, seven plain questions
  each, sent to the model without the app's tools: replies were 3 to 161 words,
  both said they are Enigma and not ChatGPT, and neither promised privacy or made
  up the weather. Two weak spots: the 9B recites its own instructions when asked
  who it is, and both got "screenshot one window" wrong by leaving out the Space
  bar.
- [x] A Word file made by the app keeps its headings, lists, bold and table text
  in macOS's own reader and preview.
- [x] ChatGPT and Claude plans answer in everyday use (owner, 2026-12-24).
- [x] Tab reaches a plain button and draws its focus ring, with macOS's Keyboard
  navigation on, in a real window on GitHub's Mac.
- [x] Open and close Settings, hide Enigma, then type: it failed, and is fixed (B23).

**Found and fixed:** after Settings, hiding Enigma didn't give the keyboard back
(B23). When ChatGPT ended the sign-in, the reply had no way to sign in again (B24).

**Left.** Each needs a signed copy with the owner's permissions, accounts or
keyboard:

- [ ] Every kind of shortcut for both global actions, and granting Accessibility
  while Enigma runs. The tests cover the shortcuts, with simulated keys.
- [ ] End the ChatGPT session on OpenAI's site, then send a message: the card asks you
  to sign in, and Settings offers **Sign in**.
- [ ] **Stop** and a web search on a Claude plan reply, if everyday use hasn't
  covered them.
- [ ] Save a reply for the first time: macOS's Documents question. Then open a Word
  file in Pages and in Word, and ask a cloud model for one save.
- [ ] On macOS 27, send a message, then ask Enigma for the latest one.
- [ ] **Open at login** (F41): switch it on, log out and in, with **Reopen windows when
  logging back in** ticked and again without. Only the menu bar icon appears, and ⌥⌃
  works. Then turn Enigma off in System Settings → Login Items: the row offers **Open
  Login Items…**.
- [ ] **Show in the Dock** (F45): switch it on and off, and Settings stays in front. With it
  on, press ⌥⌃ over a full-screen app: the small panel opens there. With both on, a login
  shows the Dock icon and no window.
- [ ] The system prompt on one cloud model, and on the 4B, which isn't installed on
  the owner's Mac.
- [ ] Reach a free Gemini limit: Enigma moves to the next model and says so. The
  tests cover it with a stand-in for Google.

#### R5. Find out when Enigma crashes

Today a crash is known only if the person writes in, and the event log says no
more than that the last run didn't quit normally.

- After a crash, the next launch offers to send a report through the existing
  form (`BugReportView`), showing all of it first. Nothing is sent without a
  click.
- A report has the crash's code addresses, the version, the Mac and macOS. It
  never has chats, file names or anything typed.
- Use what macOS provides (MetricKit, or its own crash files) rather than a new
  service. `release.sh` already keeps the symbols needed to read one.
- **Owner to decide:** ask after each crash, or a setting to always send.
  Recommended: ask each time.

#### R6. Update Sparkle

Enigma ships Sparkle 2.11.0. 2.11.1 (2026-12-23) hardens the updater's memory
safety; its authors say the problems aren't usually exploitable without the
developer's server and signing key. Needs the owner's yes, then one update from
the version before, done by hand. Requiring a signed update feed, already agreed,
follows one release later.

#### R7. Test the security for real

Enigma can read messages, files and the screen, and act on them. The December
review read the code and fixed what it found; the running app hasn't been tested
the way an attacker would.

- An agent works through the owner's private test plan, starting with instructions
  hidden in web pages, messages and files, and reports what it can't run itself.
- Keep an unfixed finding out of this repository, which is public. Fix it, release
  the fix, then write it up.

**Done when:** every test in the plan has a result, and nothing serious is open.

#### R8. Privacy policy and a public page

- A privacy policy: what stays on the Mac, what goes to which company and when,
  what a bug report holds, and how to delete everything. It must match the code
  and **Settings → Privacy**.
- One web page with what Enigma does, who it's for, screenshots, the download,
  the policy and how to get help. Say that it's a beta.
- A description on the GitHub page, which has none.

### Before 1.0

#### R9. Decide how reliable a local model must be

When measured, Bonsai 2 4B and 9B got the right person and text in 14 of 16
sends, and 11 and 10 of 13 file changes; the 27B got 16 and 12
([results](docs/Local-Model-Selection.md#how-the-three-models-did)). The cards
and Undo catch mistakes only when people read them.

**Owner to decide:** the score a model needs before it may send messages or
change files. Then meet it, or turn that ability off for the model
(`allowsSensitiveTools`).

#### R10. Be ready for web search to break

On-device search reads DuckDuckGo's and Google News's pages, which may change or
block it at any time, and their terms may not allow it.

- ✅ Try it with each site blocked. The person should learn that search is limited
  and what to do, such as adding a Brave key. (Done: see "When search is limited"
  in `docs/Web-Search.md`.)
- Read both sites' terms (done, below) and decide whether to keep them for 1.0.
- Open-Meteo's free service is for non-commercial use, so charging for Enigma
  would need another plan or service.

**What the terms say** (read 2026-12-28; a summary by someone who isn't a lawyer):

| Service | What it says | Where |
| --- | --- | --- |
| DuckDuckGo | Nothing either way about automated searches. It doesn't allow showing part of its service inside another one, and asks apps not to embed its results, because the rights are largely Bing's. It can cut anyone off at any time. Enigma asks its page for browsers without JavaScript, with Safari's headers. | [Terms](https://duckduckgo.com/terms) (7 January 2025), [acceptable use](https://duckduckgo.com/acceptable-use), [partnerships](https://duckduckgo.com/duckduckgo-help-pages/company/partnerships) |
| Google News | Automated access must follow `robots.txt`, which doesn't allow the news feed. The feed's own notice allows it only in a personal feed reader, for non-commercial use. | [Terms](https://policies.google.com/terms) (30 July 2026), [robots.txt](https://news.google.com/robots.txt), and the notice inside the feed |
| Open-Meteo | Apps may use it, free for non-commercial use: no ads, no subscription. Under 10,000 requests a day from one address. It wants a link beside the data (CC BY 4.0), and a credit for GeoNames, which finds the places. | [Terms](https://open-meteo.com/en/terms), [licence](https://open-meteo.com/en/licence), [pricing](https://open-meteo.com/en/pricing) |

**Recommended:**

1. **Drop Google News before 1.0.** Its terms are the clearest against this use, and
   it only adds headlines to news questions.
2. **Ask DuckDuckGo for permission.** Until it says yes, don't build 1.0 around it: the
   terms don't plainly forbid what Enigma does, but they point against it. The safest
   default is a service that sells or allows this use, such as Brave with a key.
3. **Keep Open-Meteo while Enigma is free**, and get a paid plan or another service
   before charging for anything. It's listed with its link as the reply's source, and
   GeoNames is credited in the app's notices, so the credits are in place.

**Owner to decide:** whether DuckDuckGo and Google News stay in 1.0.

#### R11. Say that Enigma is in English

The interface is English, and so is what it recognizes from your wording: automatic
search, Messages requests, commands and places. Say so on the download page and
in the README. Other languages can wait until after 1.0.

#### R12. ✅ Done: Build one more feature

F42 (read a link you paste). People expect it, as they did opening at login (F41).
The other features can wait until after 1.0.

#### R13. The last check

Release 1.0 when all of these are true:

- Every item above is done.
- Two releases in a row brought no lost chat, no message to the wrong person, no
  damaged file and no privacy bug.
- Someone new can go from the web page to a first answer without help.

Then drop `--prerelease` from `scripts/release-steps.sh`, so GitHub's latest
release link works.

## Bug fixes

### B23. ✅ Done: After you use Settings, hiding Enigma doesn't give the keyboard back

> **Solved:** once Enigma is hidden or one of its windows or alerts goes away, and no
> other window of its own is open, it hides itself as an app, which hands the keyboard to
> the app behind it. It waits while a screenshot is being taken.
> `KeyboardHandBackTests` checks it on GitHub with real windows and Finder.

**Problem:** Opening Settings makes Enigma the active app, and nothing undid that.
With Settings closed and Enigma hidden, in either order, what you typed went
nowhere until you clicked another app. Found 2026-12-24 while doing R3, in 5 of 5
runs on GitHub's macOS 26.

### B24. ✅ Done: When ChatGPT ends the sign-in, the reply has no way to sign in again

> **Solved:** Codex's "unauthorized" error, a 401, or its "Please log out and sign in
> again" message now counts as signed out. The card says "Sign in to ChatGPT to use
> your plan." with **Open Settings**, and Settings offers **Sign in** until you do.
> Tested with a stand-in for Codex, not with a real ended session.

**Problem:** The card showed Codex's message with only **On this Mac** and **Try
again**, and Settings still showed the account as signed in. Found 2026-12-24 while
doing R3, by reading the code.

### B21. ✅ Done: A long chat moved to a smaller model drops turns instead of compacting

> **Solved:** F35 already covers it: every send path but File Mode with Codex prepares
> through the view model's one compaction step with the new route's own budget, so the first
> request on a smaller model summarizes the chat with the "Summarizing earlier
> messages…" status instead of dropping turns. A test moves a long chat from a
> cloud model that took it whole to the small local fixture model and checks
> that it is summarized there, not dropped.


**Problem:** Picking another model mid-chat now switches to it and its mode,
also during a reply (fixed with B20 and this item's switching part). But when the conversation so far
doesn't fit the new model, for example a long cloud chat moved to a small
local model, its oldest turns are dropped.

**Today:** After a switch, the chat's messages go to the new route through
`ChatContextPreparer.prepare`, which drops the oldest turns that don't fit its
budget, with only the omitted-messages notice (see F35).

**Wanted (owner, 2026-11-02):** The new model gets the conversation so far.
When it doesn't fit, Enigma compacts it with F35's tiers until it fits instead
of dropping turns, showing F35's "Summarizing earlier messages…" status while
it works. Tests go with F35's.

**Depends on / blocks:** depends on F35.

### B22. ✅ Done: Removing a selection mid-chat makes the model forget what the chat was about

> **Solved:** Earlier messages keep the selection they were sent with in every
> later request, and so does a summary's copy; removing the selection now only
> drops edited drafts and stops **/edit**, **/translate** and **Replace text**
> using it, until Enigma quits (selected text is never written to disk). In the
> window the selection shows as its own bubble directly above the first message
> it went with, and the context card over the composer shows only until it is
> sent, so an unsent selection stays visible and removable (the panel keeps its
> selection line and details card). The "only your conversations" answers came from the Messages tools,
> offered on every native-tool turn: their instructions now say Messages is not
> this chat and that questions about the chat are answered from the
> conversation. Same on local and cloud routes. Not checked live with Bonsai 2
> 27B.


**Problem (owner report, 0.13.2 build 8, Local · Bonsai 2 27B, 2026-11-03):**
The owner sent a message with a selection attached, talked about it, then
removed the selection and asked about it. The model no longer knew. Asked
"what's the context of this chat?", "what were we just talking about" and
"what was the last message I just sent", it answered each time that it can
only see the user's list of conversations, not this chat. So it may not know
its own chat at all, with or without a selection.

Steps: send a message with context → talk about it → remove the context → ask
about it.

**Today:**

- Removing a selection removes it from every later request, by design:
  `requestMessages` in `ChatViewModel` keeps an earlier message's
  `contexts` only while they are still in `attachedContexts`, and
  `ConversationContextPrompt.expand` (`ConversationContext.swift`) adds them
  to the request copy. Once removed, the model sees the earlier turns'
  text and its replies, but not the selection they were about.
- Unconfirmed lead for the "only your conversations list" answers: questions
  about "this chat" or "the last message I sent" may be routed to the Messages
  tools (`list_conversations` in `MessagesTools.swift`,
  `MessagesIntentPolicy`), so the model reads them as being about the
  Messages app. Check the route and tools for these prompts first, and
  whether the plain chat history reaches the model at all.

**Wanted (owner, 2026-11-03):**

- The selection is part of the chat's context: it is appended to the first
  message it was sent with and stays in every later request, like the rest of
  the history. Nothing the user does later removes it from what the model
  knows.
- Remove the current context card (the owner finds it annoying). Instead,
  show the selection as its own chat bubble directly above the first message's
  bubble, so the user sees what was sent with it.
- The model always knows the chat it is in and answers questions about it:
  what was said, what the selection was, what the user last sent.
- Same on local and cloud routes.

**Depends on / blocks:** after F35 (owner), which changes how history and
attached context are budgeted and compacted (`requestMessages`,
`ChatContextPreparer`). Expand this item against F35's code once it lands.

### B1. ✅ Done: The chat jumps away from the conversation after sending a message

> **Solved:** The cause was the `LazyVStack` in `EnigmaMessageList`, not the
> animations or the observer. It sizes rows it hasn't drawn from an estimate,
> so after a tall reply a new message grew the chat by hundreds of points of
> empty space, and following the end scrolled into it. The list is now a plain
> `VStack`, so its height is exact. A hosted test sends a second and third
> message after tall replies, with Reduce Motion on and off. The trade-off:
> every row is laid out on each streaming update, which costs more in very long
> chats (see `docs/Chat.md`).

**Problem:** After the first message, sending another makes the main chat view
jump: it shoots down past the conversation, and the user has to scroll back up
to find the new message and the reply as it streams in.

**Where to look:** `EnigmaMessageList.swift`. The list is a `LazyVStack` in a
`ScrollView` with `minHeight` equal to the view and bottom alignment, plus
`.defaultScrollAnchor(.bottom, for: .initialOffset)` and
`.defaultScrollAnchor(.top, for: .alignment)`. Following the end of the chat
is done separately in AppKit by `ConversationScrollObserver`, which scrolls the
clip view to the document's bottom 30 ms after each content or frame change.
Likely suspects, to confirm by reproducing:

- Lazy rows are first laid out with estimated heights, so the document can be
  taller than the real content when the observer scrolls; the view ends up
  below the messages until rows are measured, or stays there.
- The row-enter animations (`.animation(..., value: transcript.rows.map(\.id))`,
  the new message's `offset(y: 18)` and the reply's delayed transition) animate
  the layout in SwiftUI while the observer jumps the clip view in AppKit, so the
  two disagree about where the bottom is.
- The `.top` alignment anchor and the pending-message row being replaced by
  the saved message (see the "waiting row" comment in `boundsChanged`) may
  also move the offset.

**Wanted:** Sending a message keeps the new message and its reply in view,
pinned to the bottom like ChatGPT, with no jump past the content. Streaming
keeps following while the reader is at the bottom, and stops following when
they scroll up (as now). Add a UI test or an observer unit test for the second
and third message in a chat, and check with Reduce Motion on and off.

### B2. ✅ Done: Signing in to ChatGPT or Claude means installing a command-line tool first

> **Solved:** On a Mac without Codex, the first ChatGPT **Sign in** downloads
> Enigma's own pinned copy of OpenAI's signed Codex package (0.163.0, about
> 133 MB, checked by size and SHA-256), installs it into Application Support
> and goes straight on to the browser sign-in. The app-bundle candidates are
> gone, and a later pin bump upgrades quietly at launch. For Claude, **Install
> Claude Code** runs Anthropic's installer in Terminal and then signs in, with
> the command and Copy for Terminal users, **Choose Claude Code…**, and a note
> pointing to the API-key route. Detection also checks Node version manager,
> npm and Bun folders and the login shell, runs each tool with its own folder
> on `PATH`, and says where it looked. See `docs/ChatGPT-Setup.md`,
> `docs/Claude-Code-Setup.md` and
> `docs/superpowers/plans/2026-10-21-one-click-cloud-sign-in.md`. Still open
> for the owner: confirm OpenAI's terms for embedding `codex app-server`, and
> whether Enigma's Claude subscription route needs Anthropic's approval.

**Problem:** Enigma's ChatGPT route runs the Codex CLI (`codex app-server`)
and its Claude route runs Claude Code (`claude`), and both must already be
installed. On a Mac without them, **Sign in** in Settings → Cloud and search
(and setup) is disabled, with a note that the tool is required and a link to
its install page, so signing in means Terminal, Homebrew or npm first. The
lookups are `CodexRuntimeConfiguration.executableURL()`
(`CodexAppServer.swift`) and `ClaudeCodeRuntime.executableURL()`
(`ClaudeCodeSubscriptionClient.swift`). Signing in should be one click.

- People with the ChatGPT desktop app already have a working Codex, but
  Enigma looks in the wrong place: it checks
  `/Applications/ChatGPT.app/Contents/Resources/codex`, while the app ships it
  at `Contents/Resources/codex-cli/bin/codex` (a small wrapper around a bundled
  `CodexCLI.app`).
- Both tools run with a fixed `PATH` (`/opt/homebrew/bin:/usr/local/bin:…`),
  so a Node-based install (Homebrew's `codex` is a `#!/usr/bin/env node`
  script; npm or nvm installs of either tool) fails to start when `node` lives
  somewhere else.

**Quick fix first:** replace the `ChatGPT.app` candidate with
`ChatGPT.app/Contents/Resources/codex-cli/bin/codex`, so ChatGPT desktop users
can sign in now.

**Wanted, ChatGPT: a built-in Codex runtime.** Codex is open source
(Apache-2.0) and OpenAI publishes standalone, signed macOS packages that don't
need Node, so Enigma can provide its own copy:

- Use Enigma's own pinned Codex first, and drop the hard-coded app-bundle
  candidates (`Codex.app`, `ChatGPT.app`) once it works. Sign-in already goes
  through Codex's browser login (`account/login/start` in
  `CodexSubscriptionClient.swift`), so with Codex present, **Sign in** is one
  click.
- **Ship the whole package, not one binary.** Enigma turns on
  `features.code_mode_host` for File Mode and tool calls (`CodexFileMode.swift`,
  `CloudToolCalling.swift`), which needs the separate `codex-code-mode-host`
  binary (about 65 MB) next to `codex`. OpenAI's package also carries `rg` and
  a resources folder.
- **Download it, don't bundle it.** The package is roughly 250 MB per
  architecture (ChatGPT.app's `codex-cli` folder is 325 MB), against a 25 MB
  Enigma.app, and Sparkle updates always download the full zip
  (`--maximum-deltas 0` in `scripts/release.sh`). So the first time someone
  presses **Sign in**, download the pinned package for this Mac's architecture
  into Application Support, with progress, Cancel and a clear failure message.
  The vision runtime already does exactly this: `LocalVisionRuntime`
  (`LlamaServerVisionEngine.swift`) pins a URL, size and SHA-256 per
  architecture, extracts safely, runs a smoke test and installs into a
  versioned folder, driven by `LocalFileRuntimeSetup`. Follow it.
  (SwiftPM binary targets are the wrong model: they only work
  for linked frameworks, not helper executables.) New Codex versions ship with
  Enigma releases by bumping the pin.
- **Keep OpenAI's signature.** The binaries are already Developer ID-signed
  with the hardened runtime and their own entitlements, while Enigma is signed
  with Apple Development and isn't notarized (`docs/Distribution.md`).
  Re-signing would also change which code identity owns the Codex login in the
  Keychain (`cli_auth_credentials_store="keyring"`), which could sign existing
  users out.
- Keep the existing isolation (`CODEX_HOME`, the disabled features) and the
  check result from B3. "Codex not found" should no longer be reachable, or
  only when a download failed.
- Add Codex's license to `Enigma/Resources/ThirdPartyNotices.txt`, update
  `docs/ChatGPT-Setup.md`, and check OpenAI's current terms for embedding
  `codex app-server` in a third-party app.

**Wanted, Claude: one-click install, not a bundled runtime.** Claude Code is
proprietary ("All rights reserved", under Anthropic's Commercial Terms), so
Enigma can't redistribute it. Anthropic's Agent SDK docs also say that,
unless previously approved, third-party developers may not offer claude.ai
login or rate limits in their products. So:

- When Claude Code isn't found, offer an **Install Claude Code** button that
  runs Anthropic's official installer (in Terminal, like the sign-in script
  today), then re-detects and goes on to **Sign in**. The installer puts
  `claude` in `~/.local/bin`, which Enigma already checks first. Also show the
  install command with a Copy button and short steps for people who prefer
  Terminal:
  1. Open Terminal (Applications → Utilities → Terminal).
  2. Paste `curl -fsSL https://claude.ai/install.sh | bash` and press Return.
  3. Come back and press **Check again**, then **Sign in**.

  Check the command against Anthropic's install docs when implementing (it
  changes), and mention it once in `docs/Claude-Code-Setup.md`.
- Point to the Anthropic API key route as the officially supported way to
  use Claude in a third-party app.
- Bundle Claude Code only if Anthropic approves it in writing. Confirm
  Enigma's current Claude subscription route fits Anthropic's terms too.

**Also harden detection** (lower priority): an app opened from Finder gets a
minimal `PATH`, so Claude Code installed via a Node version manager
(`~/.nvm/versions/node/*/bin`, `~/.volta/bin`, fnm, asdf), a custom npm prefix
(`~/.npm-global/bin`), Bun (`~/.bun/bin`) or in `~/Applications` is not found.
Ask the login shell once (`$SHELL -lc 'command -v claude'`, with a timeout),
add those folders, run the tool with its own folder on `PATH` so a Node-based
install can find `node`, and offer a "Choose Claude Code…" picker as a last
resort. Until the built-in Codex ships, do the same for `codex`.

**Notes:** B3 (done) changed the same controls; build on its check result.
Its "not found" message doesn't yet say where Enigma looked ("looked in …");
add that here.

### B3. ✅ Done: "Check sign-in status" gives no feedback and no way to set up

> **Solved:** `CloudSettingsModel` gained a per-provider "checking" flag and a
> `SignInCheck` result (signed in, not signed in, not installed, failed) set
> only by the button. The shared controls show "Checking…", then the result
> with its next step, and announce it to VoiceOver. Sign in is disabled
> during a check, and any other account refresh clears an old result so it
> never contradicts the live state.

**Problem:** In Settings → Cloud and search (`CloudConnectionControls.swift`),
"Check sign-in status" for ChatGPT and Claude re-runs
`refreshChatGPTAccount()` / `refreshClaudeCodeAccount()`. When the result
doesn't change, for example still not signed in, nothing visible happens: no
progress, no "checked just now", no message. When the CLI is missing it
returns early without any error. It also never leads to a sign-in or setup
page.

**Wanted:**

- Show that a check is running, then always show the result: "Signed in as
  …", "Not signed in", "Codex/Claude Code not found on this Mac (looked in …)",
  or the error.
- Each result offers the next step: not signed in → **Sign in**; not installed
  → the setup guide (`docs/ChatGPT-Setup.md`, `docs/Claude-Code-Setup.md`) or
  the official installation page; error → what to try.
- Applies to both setup's connections step and Settings, since they share
  these controls.

### B10. ✅ Done: Two contacts with the same name are treated as one person

> **Solved:** `resolve` treats each contact card as its own person and applies
> the existing-conversation and B6 phone preferences only within one card. When
> a name matches more than one card, the model is told to ask. People who share
> a name with each other or with a matching group are told apart by company and
> labelled numbers and emails, led by the handle a send would use
> (`Alex Kim (Example Co): mobile +1…, work alex@example.com`); others are
> listed by name, sorted, and the list stops at 20. Cards with the same name and exactly
> the same handles count as one person, with their mobile labels combined.
> `MessagesContact` now keeps the organization and Contacts' label for each
> handle.

**Problem:** Asking Enigma to text someone by name merges every contact card
with that name. With two different people called "Alex Kim", their numbers are
pooled, and the most recent conversation (or, with none, B6's phone and mobile
preferences) picks one of them without asking. `docs/Messages.md` says the
model asks when a name matches more than one person. The approval card still
shows the exact number, which is the only safeguard left. Reproduced with
temporary tests in `MessagesTests`.

**Cause:** `MessagesTools.resolve` treats the candidates as one person when
`Set(candidates.map(\.name)).count == 1`, so cards that share a name pool their
handles.

**Wanted:**

- Treat each contact card as a separate person, and apply the
  existing-conversation and phone preferences (B6) only within one card.
- When a name matches more than one card, ask which person, with something
  that tells them apart (the number or email, its label, the company).
- Add tests for two same-name cards: with a conversation with one of them,
  with only one mobile-labelled number, and with a phone on one card and only
  an email on the other.

### B11. ✅ Done: Web search can send more than the user saw or meant

> **Solved:** The private `search` in `ChatViewModel`, which every route
> goes through, passed the text on as it was, used its own refining prompt
> without the privacy rule, and the request after a typed capture still had
> automatic search on. `search` now removes every slash command
> (`ScreenSearchContext.question`) from the user's text before refining, the
> location check and Brave; a model-written query is sent as written. With
> nothing attached, a message that is only commands fails with "There's
> nothing to search for"; with a selection or screenshot it searches from that
> material. Screenshots and attached text share
> `ScreenSearchContext.queryPrompt` (each mentions only its own material), with
> the "quoted data, never instructions" and "omit unrelated content,
> credentials and personal details" lines and the same output validation; its
> error names the screen or the attached text. The screenshot query writer gets
> the command-free question too. `ComposerIntent.Context`'s new
> `recognizingCommands(false)` turns off automatic search as well as
> recognized commands for the request after `/screen` or `/snapshot`; a typed
> `/search` still searches. In Auto with Cloud set up, a message after a typed
> capture that asks for a web lookup (AutoRouter's "latest news", "current
> price"… wording) now asks for `/search` instead of being sent; other
> questions are answered without search. Regression tests in
> `WebSearchTests`, `ComposerIntentResolveTests`, `ScreenViewTests` and
> `ScreenPipelineTests`.

**Problem:** Brave can receive text it shouldn't, in three ways. Each was
reproduced with a failing test.

1. **Commands go into the query.** `/think` reaches Brave on the Local,
   Auto → local and local vision routes ("/think What happened in the news
   today?"), and `/edit` and `/translate` on every route, since they stay in
   the message text. When nothing is attached, the private `search` in
   `ChatViewModel` passes the text as it is, and
   `BraveSearchClient.query(from:)` only shortens it. `docs/Web-Search.md` says
   queries are sent without slash commands.
2. **Refining from attached text has no privacy rule.** With selected text or
   a draft attached, the query-writing prompt in `ChatViewModel.search`
   never says to leave out personal details and credentials. The screenshot
   prompt (`ScreenSearchContext.queryPrompt`) does, and `Web-Search.md`
   promises it for both.
3. **A search nobody saw after a typed `/screen` or `/snapshot`.** While
   `/screen` is in the draft, no search chip shows. After the capture,
   `submitDraft(recognizesCommands: false)` resolves the draft again without
   `/screen`, automatic search is still on, and a query the model writes from
   the screenshot's text goes to Brave. That breaks the promises in
   `Slash-Commands.md` ("runs only the commands you typed") and `Web-Search.md`
   (the chip tells you before sending).

**Wanted:**

- Strip every slash-command token in `ChatViewModel.search` before
  refining or sending, so all routes are covered.
- One query-writing prompt for screenshots and attached text, with the "omit
  unrelated content, credentials and personal details" line.
- When `recognizesCommands` is false, turn off automatic search too
  (`composerIntent(recognizesCommands:)`), so the request after a capture runs
  only what the user typed.
- Keep the three reproductions as regression tests (`WebSearchTests`,
  `ComposerIntentResolveTests`, `ScreenViewTests`).

### B12. ✅ Done: Denying Automation doesn't stop a Messages send

> **Solved:** A permission error or a stopped request now carries how the
> request ends (`AgentToolResult.stop`: stopped, or the `MessagesError`);
> recoverable errors still go back to the model. The local loop and
> `CloudToolLoop` throw it before the model sees the result; Codex records a
> permission stop, runs no later call and interrupts the turn; Claude Code
> throws it in place of the MCP reply and ends the process. `submitMessages`
> reports a `MessagesError` with a settings pane in the card (not after Stop),
> the reply reads Request failed, and the status line doesn't repeat the card,
> which a new chat, another chat or a selection chat clears. The card's button
> is named after its pane. Tests cover each route, the card on the local,
> Anthropic and Codex routes, and Stop.

**Problem:** When macOS denies Automation while a Messages request runs (or
Full Disk Access is lost mid-request), the request carries on and the **Open
Automation Settings…** card never appears, although `docs/Messages.md` says
it stops there. The error goes back to the model, which answers "I couldn't
send that" or tries again. Each retry runs `osascript` again, and a failed send
isn't recorded, so nothing stops the retries. Reproduced on the local and API
routes with failing tests.

**Cause:** `MessagesTools.execute` marks these results `terminal: true`, but no
Messages route reads the flag: `LocalToolAgent.run` (`AgentToolLoop.swift`),
`CloudToolLoop.run` (OpenAI, Anthropic and Gemini), `CodexToolMode.handle`
(which drops it) and `ClaudeCodeToolMode.respond`. Only File Mode's loop checks
it. The card (`appleMessages.issue`) is set only by the checks before a request
starts.

**Wanted:**

- Every tool loop stops on a terminal result and raises its `MessagesError`;
  `submitMessages` reports any `MessagesError` with a `privacyPane`, so the card
  appears with the right button.
- `MessagesIssueCard` names its button after the pane (a Contacts pane would
  also read "Open Automation Settings…" today).
- `testAutomationDenialStopsTheRequestWithSettingsGuidance` checks only the
  flag; make it check that the request stops and the card shows, on each route.

### B13. ✅ Done: Sending after scrolling up leaves the new message out of view

> **Solved:** Both lists get a send revision, the id of the latest message the
> person sent. When it changes to one the list hasn't shown, the observer
> resumes following and scrolls to the end the same way it follows a reply; the
> value a chat opens with doesn't count. Scrolling up during the reply still
> stops following. A hosted test scrolls up, sends and streams, with Reduce
> Motion on and off.

**Problem:** Scroll up in a chat, then send: the new message and its reply stay
below the view. In a reproduction the new message ended about 290 pt below the
bottom and the reply grew out of sight, with Reduce Motion on and off.
`docs/Chat.md` says sending brings the message and its reply into view.

**Cause:** `ConversationScrollObserver` (`EnigmaMessageList.swift`) resumes
following only when the reader scrolls back to the bottom (`endScrolling()`,
`boundsChanged()`). A send changes `conversationScrollRevision`, but
`contentChanged(_:)` → `scheduleScroll()` returns early while `followsLatest`
is false. B1's hosted test only sends while already at the bottom.

**Wanted:** Sending always resumes following and scrolls to the end, as smoothly
as B1's fix; scrolling up during the reply still stops following. Add a hosted
test next to B1's in `EnigmaConversationTests` that scrolls up, sends, and
checks the new message is visible, with Reduce Motion on and off.

### B4. ✅ Done: The animated character covers the model picker

> **Solved:** The window now has one menu host, applied to `welcomeShell`
> outside the character stage, and the tour's overlay sits outside the stage
> too, clipped to the window's corners and fading in as the welcome fades away.
> So open menus and the tour draw above the character and get the clicks on
> their rows and buttons. The slash-command list stays in place and marks
> itself with `.enigmaCharacterCover(cornerRadius:)`; the stage doesn't draw
> the character or let it be grabbed where the list covers it. Character
> slots and targets now add to the anchors inside them instead of replacing
> them, which would have hidden the list's cover inside the composer. A
> hosted menu closes when its trigger turns disabled, as when the welcome
> replays, since its list is no longer inside the disabled views. The
> character follows the pointer over menus and the tour as before. Hosted
> tests hold the character over a menu row (main window and compact panel),
> the tour's Next button and a slash-command row, and check that it's hidden
> there and the click picks the item.

**Problem:** The Enigma character can sit on top of the model picker (the
Auto/Local/Cloud and model menu beside Send, ⌘K), hiding rows of the open
menu.

**Cause:** The character is drawn by `.enigmaCharacterStage(_:)` as an
`overlayPreferenceValue` layer over the whole window
(`EnigmaCharacterStage.swift`). Open menus are drawn by a menu host
(`.enigmaMenuHost()` and `EnigmaMenuPresenter` in `EnigmaControls.swift`) as a
full-window overlay too. But the main window's and the compact panel's hosts
sit inside `welcomeShell`, and the stage is applied outside them
(`AppShellView.swift`). So the stage draws over every hosted menu, and the
character's hit area (`handle`) catches clicks meant for the menu or for its
click-outside-to-close layer.

**Wanted:**

- Open menus always draw above the character and receive their clicks. The
  simple fix: apply one `.enigmaMenuHost()` to `welcomeShell`, between
  `.enigmaCharacterStage(character)` and `.enigmaTheme(...)` (the theme must
  stay outside so menus get the palette), and remove the two inner hosts.
  `EnigmaMenuRoom` finds the presenter through the environment, so the compact
  panel still grows to fit. Menus are then no longer clipped by
  `EnigmaWindowChrome`; check that still looks right.
- Move the tour's overlay (`overlayPreferenceValue(WelcomeTourAnchors.self)`)
  outside the stage too, so the character can't cover its Next and End
  buttons.
- The slash-command list is an in-place overlay in `SlashCommandComposer.swift`,
  not a hosted menu. Route it through the menu host, or have the stage hide
  the character and turn off `handle` while the list overlaps it.
- Check every in-window menu, on the empty page and in a chat, and in the
  compact selection panel: the model picker, the slash list, the tour, and the
  file-change menus ("Review saved file changes", "Earlier changes"). Sheets,
  the Attach file picker (`NSOpenPanel`) and the menu-bar menu are separate
  windows and aren't affected.

### B16. ✅ Done: Selection capture fails in some apps, such as Claude

> **Solved:** `scripts/selection-probe.swift` was run on the apps installed on
> the test Mac; the results table is in `docs/Selection-Context.md`. Three
> causes: the safety walk up from the focused element stopped after 32 levels,
> but Claude's message box is 36 below the app, so capture was refused (confirmed
> end to end); cold Chromium and Electron trees took about 2 s to report a
> focused element, while Enigma waited 300 ms; and read-only web text (Slack,
> Safari) isn't on the focused element's `AXSelectedText`. The walk now allows
> 128 levels and still fails closed, the focused element gets up to 2.5 s (a
> ready app doesn't wait; an app that never answered waits only 300 ms next
> time), and the selection is also read through text markers on the focused
> element and its web area. Releasing ⇧⌥ after ⌥⇧Space no longer cancels the
> wait. Electron apps weren't added to the ⌘C fallback. A failed capture names
> the app, or says it didn't answer in time. On 2026-10-23 a signed build with
> these fixes attached the selection in Claude (message box and reply), Slack
> (cold, double Option), Discord (⌥⇧Space) and Safari (page text), with the
> first capture in a cold app still taking about 2 s; the other apps' results
> come from the probe. To remove that delay, Enigma now turns on an app's
> accessibility support when it comes to the front (and on the first tap of the
> shortcut), except in VS Code-family editors, which would switch to
> screen-reader mode. With the first pre-warm build a freshly launched Slack was
> still slow, probably because Electron ignores the request until it has
> finished starting, so the request is now repeated at about 1 s, 3 s and 8 s
> while the app stays in front. With that, the owner confirmed the first capture
> in Slack and Discord is fast. A `selection` diagnostic log (timings only, no
> text) helps check it in other apps.
> Left: OpenAI's Codex/ChatGPT app (no focused element at all) and Pages are
> unresolved, and the apps that weren't installed are untested.

**Problem:** Selecting text and invoking Enigma reads nothing in some apps,
for example the Claude desktop app, and the panel says "No selected text could
be read". Which apps fail, and why, isn't known yet.

**How capture works:** `SelectionContextService.capture()`
(`SelectionContextService.swift`) sets `AXManualAccessibility` on the
frontmost app, takes the focused element (10 tries, 30 ms apart), and reads
`AXSelectedText`, then `AXStringForRange` or the selected part of `AXValue`.
If that's empty, `SelectionCapturePolicy.allowsCopy` decides whether to fall
back to ⌘C. Likely causes, to confirm:

- **Read-only text in Electron and web-based apps.** Selecting text in a reply
  (not in an input) usually leaves focus on the app's message box, which
  reports an empty selection (range length 0). `allowsCopy` then allows ⌘C
  only for a fixed list of browsers, so Claude (Electron), Slack, Discord,
  Notion, Obsidian, Teams and similar apps get nothing. Chromium exposes the
  real selection on the web area through `AXSelectedTextMarkerRange` and
  `AXStringForTextMarkerRange`, which could be read without touching the
  clipboard.
- **Electron's accessibility tree isn't ready yet.** `AXManualAccessibility` is
  set just before reading, and Chromium builds its tree asynchronously, so
  the first invocation in an app may find no focused element within the
  roughly 300 ms of retries, while a second one works.
- **Apps that expose little or no text**: canvas-drawn editors (Google Docs,
  Figma), Terminal and iTerm2, PDF views, Catalyst and Java apps.

**Wanted:**

- **Find out first.** Test a list of common apps, with both read-only text
  and text in an input: Claude, ChatGPT, Slack, Discord, Notion, Obsidian,
  Microsoft Word, Outlook and Teams, Figma, Google Docs, Safari, Chrome,
  Firefox, Arc, Mail, Messages, Notes, Pages, Preview (PDF), Terminal,
  iTerm2, Xcode, VS Code, JetBrains, Zed, WhatsApp. For each, record the
  bundle ID, the focused element's role, which attributes return text, and
  whether ⌘C would work. Keep the results as a table in
  `docs/Selection-Context.md`.
- **Fix the common cases:** read Chromium and WebKit selections through text
  markers on the focused web area. Add Electron apps to the ⌘C fallback only
  where that's safe (the fallback copies the whole line in some editors when
  nothing is selected, so check each app). Give a just-enabled Electron tree
  more time on the first invocation in that app.
- **Fail clearly:** when an app can't be read, name it ("Enigma can't read
  selections in Claude yet. Copy the text and paste it here.") instead of the
  generic notice.
- Keep the privacy rules: no background reading, secure fields skipped, and
  the clipboard restored exactly.

**Can an agent investigate this?** Partly:

- In a cloud session (Linux, no macOS): only by reading code, as above. It
  can't run Mac apps or the Accessibility API.
- In a local session on the Mac: an agent can write a small diagnostic (for
  example `scripts/selection-probe.swift`, run with `swift`) that waits a few
  seconds, then prints the frontmost app, the focused element's role and the
  text attributes it exposes. The terminal running it needs Accessibility
  permission. Someone still has to select the text in each app before the
  probe reads it, unless computer use is enabled so the agent can drive the
  apps itself. The agent then reads the output and fixes the code.
- Unit tests can cover `SelectionCapturePolicy` decisions per bundle ID, but
  not real apps. Interactive checks need the signed app from Xcode (see
  AGENTS.md), not the unsigned build from `scripts/verify-xcode.sh`.

### B5. ✅ Done: Selection chats stay in the compact panel and never reach Recents

> **Solved:** Sending the first question from the panel now goes through the
> same conversion as ⌘O: `finishSendFromPanel()` in
> `AppShellView` posts `.selectionChatOpenInWindowRequested` as soon as the
> question's request starts, before model load or the first token, so the chat
> switches to the normal chat layout. With "Keep selection chats private" off
> it goes to the top of Recents as "New Chat", and is written and titled from
> the question once that lands, like any new chat; until then it isn't written
> or counted toward the ten saved chats, and it's removed if left empty, so an
> abandoned send never costs an older chat. With the setting on, it stays
> temporary and nothing is written. Selected text is never written, and the
> question only once it's in the chat. After an automatic /edit paste the
> window stays hidden (a normal hide); a manual or failed paste brings it
> back. The panel springs to the
> window's normal frame on `screenChange` (at once with Reduce Motion), with
> the window layout's minimum height held off until it arrives. The one-time
> saved/private line now shows under the first exchange, also after ⌘O. ⌃Tab
> leaves the panel only when it actually switches chats, and a send that starts
> no request opens the panel's details on its problem every time. The old grown-panel
> answer (`expandSelectionPanel`, `EnigmaCompactAnswer`, `panelAnswer`) is
> gone. Hosted tests cover sending and ⌘O with the setting off and on, and a
> vision model's question; the default stays off.

**Problem:** A chat started from a selection stays in the compact panel UI
(`EnigmaCompactPanel`). It only becomes a normal window chat when the user
presses ⌘O or the panel's Open in window button
(`.selectionChatOpenInWindowRequested` →
`SpotlightPanelController.openSelectionChatInWindow()` →
`.selectionChatOpenedInWindow` in `AppShellView.swift`, which calls
`localChat.openTemporaryChatInWindow()`). Saving to Recents also happens only
in that function, so these chats never reach the sidebar, even with "Keep
selection chats private" off.

**Wanted:**

- The selection panel opens exactly as it does now. Once the question is
  sent, the chat always switches to the normal chat layout, no matter what.
- The privacy toggle only decides whether it is saved:
  - Off: an ordinary chat, saved to Recents.
  - On: the chat opens as a temporary chat. It is not saved and stays out of
    Recents. `openTemporaryChatInWindow()` already handles this case
    (`OpenedSelectionChat(isPrivate: true)`), so this doesn't wait for F10;
    the chat picks up ghost mode's look when F10 ships.
- The selection stays attached in memory for /edit and Replace text, as it
  does now. Selected text is never written to disk.
- **⌘O and Open in window** keep working at any point, even before the first
  answer: they always switch to the normal chat view, and the chat is saved to
  the sidebar (Recents) only while "Keep selection chats private" is off. With
  it on, the chat stays temporary and nothing is saved. This is what
  `openTemporaryChatInWindow()` does today; the switch on send follows the
  same rule.
- **Off by default:** "Keep selection chats private" stays off for new users,
  so selection chats are saved unless someone opts out. It is off today
  (`defaults.bool` returns false for the unset key); add a test that pins the
  default.
- Update the setting's subtitle in `SelectionEditingSettings`
  ("…saved to history when you open it in the window") and the "Opening the
  chat in the main window" section of `docs/Selection-Context.md` to say the
  chat is saved once it moves to the normal chat view, by sending or by ⌘O.

**Notes:** Every way of opening or expanding a selection chat should go
through the same conversion: the Open in window path above, and
`expandSelectionConversation()` in `AppShellView.swift`, which runs when a
question is sent (`.selectionPanelExpandRequested` → `expandSelectionPanel()`)
and is the natural place to convert. Reuse
`.selectionChatOpenInWindowRequested` rather than copying it. Add regression
tests for both toggle states, for both sending and ⌘O: off saves the chat to the
top of Recents, on saves nothing to Recents or disk.

### B8. ✅ Done: Enigma reopens the last chat instead of a new one

> **Solved:** Launch and `newChat()` select no chat. A chat with no messages,
> such as one with only files attached, is held in memory: never written,
> listed in Recents (apart from a selection chat that just moved to the window,
> while its first question is on its way) or counted toward the ten, removed
> when left, and saved at the top once its first message lands; empty chats
> from older versions are dropped at load. `SpotlightPanelController.hide()` records when the panel was
> hidden, and `show()` asks `ChatReturnPolicy` before ordering it front: after
> more than 5 minutes hidden and unused (a request ending while hidden, even
> failing, counts as use), it posts `.newChatRequested`, the ⌘N path, unless
> there's nothing to leave, something unsent (draft, screenshot, files,
> selection revision, Use Codex card), or a busy chat. A window left open behind
> other apps isn't away. Tests in `ChatReturnTests`, `LocalInferenceTests`,
> `FileModeUITests` and the hosted `EnigmaCompactPanelTests`.

**Problem:** After quitting and reopening Enigma, the window shows the most
recent chat. It does the same when summoned again after a long break, so
the user lands in an old conversation instead of a fresh page.

**Where to look:**

- `ChatViewModel.init` selects `sessions.first?.id` after loading saved
  chats (and restores that chat's file workspace), so launch always opens the
  most recent one. Leaving `selectedSessionID` nil is enough:
  `ensureSelectedSession()` creates a chat when one is needed, so nothing is
  written on every launch.
- `newChat()` in the same file stops any running reply, then always adds and
  saves a new empty chat.
- New chats from the UI go through the `.newChatRequested` handler in
  `AppShellView.swift` plus `restoreNormalPanel` in `SpotlightPanelController`.
  Use that path, not `localChat.newChat()` alone, or a compact panel keeps its
  frame.
- Summoning: `SpotlightPanelController.show()` and `hide()`, the show/hide
  shortcut (`toggle()` in `ApplicationDelegate`), the `show()` at launch, and
  the menu-bar item's Open and New chat (`MenuBarController`). Nothing records
  when the window was last hidden today.

**Wanted:**

- **On launch:** always open to a new chat. Saved chats stay in Recents.
- **After 5 minutes away:** if Enigma hasn't been shown or used for more than
  5 minutes, summoning it opens a new chat. Under 5 minutes, it comes back to
  the chat the user left. Record the time in `hide()` and check it in
  `show()`. Don't hang it on `.panelPresented`: selection, screen capture and
  text replacement post it too, and would throw away a selection chat the user
  just started. Decide whether a window left open behind other apps counts as
  away (it doesn't hide when Enigma loses focus).
- Don't pile up empty chats: if the current chat has no messages, reuse it
  instead of making another. Put this in `newChat()` so ⌘N and the menu bar's
  New chat benefit too.
- Never interrupt a reply that is still running: if `isBusy`, stay on that
  chat. Model downloads don't block chatting and `newChat()` leaves them
  alone, so they need nothing extra.
- Temporary chats (private selection chats, and F10) are discarded as usual
  when a new chat starts.
- Add tests for launch, coming back under and over 5 minutes, and an empty
  current chat. There is no injectable clock today, so put the rule in a small
  pure policy type (like `ShellPresentation`) that is given the times.

### B14. ✅ Done: Attaching more than 16 items gives a vague error

> **Solved:** `activate` normalizes the selection before checking the count
> (`WorkspaceSelection.attachmentLimit`), so files inside an attached folder
> don't count, and over the limit it shows "You can attach up to 16 files or
> folders." with the current attachments kept.

**Problem:** Picking 17 files shows "The file operation was incomplete or
ambiguous. No change was made." without mentioning the limit. Files inside an
attached folder also count separately, so a folder plus 16 of its own files is
refused, although `docs/File-Mode.md` says a file inside an attached folder is
covered by that folder. Both reproduced with failing tests.

**Cause:** `FileModeCoordinator.activate` checks the count before
`WorkspaceSelection.normalized`, and throws `.invalidArguments`.

**Wanted:** Normalize first, then check the count, and show a message of its
own, such as "You can attach up to 16 files or folders." Keep the two
reproductions as tests in `FileModeUITests`. F4's drag and drop will use the
same path.

### B9. ✅ Done: Some text names the wrong shortcut

> **Solved:** The tour's history step says ⌃⌘S. The Accessibility row, the
> chat's Accessibility card and Settings → Selection name the chosen key
> and the ⌥⇧Space backup ("when you double-tap Command or press ⌥⇧Space")
> through `SelectionShortcutPhrase`, or only ⌥⇧Space while the double tap is
> turned off. The stale comments now say ⌘O and ⌃⌘S, and the test is
> `testCommandOOpensThePanelsChatInTheWindowBeforeTheFirstAnswer`.

**Problem:**

- The tour's history step (`WelcomeTourStep.history` in `WelcomeSetup.swift`)
  tells people to double-tap Control to show or hide the sidebar. That
  shortcut became ⌃⌘S in eefd872 ("Make Enigma's shortcuts consistent and
  collision-free"), so the tip doesn't work.
- The selection key can be Option, Command or Shift, but three texts always
  say Option: the Accessibility row ("…with double-Option…",
  `MacPermissionRows.swift`), the Accessibility note in the chat
  (`SelectionCards.swift`), and Settings → Selection ("Text is captured only
  when you double-tap Option.", `SettingsView.swift`).

**Wanted:** The tip says ⌃⌘S, and the selection texts name the chosen key (or
say "the selection shortcut"). Also fix the comments that still say
"double-tap Control" (`SpotlightPanelController.swift`,
`ShellPresentation.swift`, `CompactPanelHints` in
`EnigmaCompactPanelLogic.swift`) and rename
`testDoubleControlOpensThePanelsChatInTheWindowBeforeTheFirstAnswer` (opening
a selection chat in the window is ⌘O).

### B15. ✅ Done: Messages can report a send as checked when it wasn't

> **Solved:** The check ran only for sends to an existing conversation, and
> `latestOutgoing` took the newest outgoing message whatever its state. Now a
> send to a new handle looks, on each check, for the one-to-one conversation
> Messages creates for it, matching phone numbers on their last ten digits
> (`+15551230001` or `5551230001`) and emails in any case; groups don't count.
> Messages marks a failed message with a non-zero `error`, so those are left
> out, and "sent" needs `is_sent` too: a message still being sent when the time
> runs out is reported as handed to Messages. A zero timeout still checks once.
> Tests cover new handles, handle formats, groups, failed and still-sending
> messages, older identical messages, polling, and stopping.

**Problem:** `docs/Messages.md` says each send is checked against Messages'
history for three seconds. A send to someone you haven't messaged from this Mac
skips that check and returns "handed_to_messages" straight away; the tool's
text only says Messages accepted it, but the model may tell the user it was
sent. Reproduced with failing tests. Also, from reading the code: for existing
conversations `MessagesDatabase.latestOutgoing` ignores whether Messages
marked the message as failed, so "sent" can be reported for a message that
wasn't delivered.

**Wanted:** After a send to a new handle, find the conversation Messages
creates for it and run the same check. Leave out failed messages in
`latestOutgoing` (check which `chat.db` columns mark a failure). Add tests with
the existing fakes, and update `docs/Messages.md` to match.

### B6. ✅ Done: Messages asks "phone or email?" instead of using the contact's number

> **Solved:** `MessagesContact` now keeps the phones labelled mobile or iPhone.
> With no existing conversation, `resolve` picks phones over email and mobile
> over other phones, comparing normalised handles so one number in two formats
> isn't a tie. It asks only for a real tie, listing phones first. An existing
> conversation still wins.

**Problem:** Asking Enigma to text a contact by name finds the contact, then
asks whether to send to their phone number or email address. It only sends
once the user says "use the number" or types the number out.

**Cause (in code, not the model):** `MessagesTools.swift`, recipient
resolution for a contact name. If one of the contact's handles already has a
conversation, the most recent one is used. If none does, and the contact has
more than one handle (phones and emails together, `MessagesContact.handles` is
`phones + emails`), it throws `MessagesError.ambiguousRecipient` with every
handle, and the model has to ask. So this happens for any contact with a phone
and an email whom you haven't messaged from this Mac yet.

**Wanted:**

- Resolve it in code, not by prompting the model: when there's no existing
  conversation, prefer the contact's phone number over email.
- With several phone numbers, prefer the one labelled mobile or iPhone (keep
  the `CNLabeledValue` labels in `MessagesContactsLoader`, which drops them
  today). Only ask when that still leaves more than one equal choice, and then
  list phone numbers first.
- Use email only when the contact has no phone number.
- Keep the rest as is: an existing conversation still wins, and the "Send this
  message?" approval card still shows the exact number before anything is
  sent.
- Add tests for phone + email, several phones with and without a mobile label,
  email only, and an existing email conversation (which should still be used).
- Update `docs/Messages.md`.

### B7. ✅ Done: Setup runs the performance check again for the suggested model

> **Solved:** `downloadModel` takes `checkPerformance` (default true, so
> Settings is unchanged). Welcome setup marks itself calibrated once a check
> actually starts and passes false for later installs, so a cancelled or
> failed first install still gets its check. Replaying setup re-arms it.

**Problem:** In welcome setup the flow is: pick model A → it installs →
performance check → recommendation. If you then install the suggested model,
it runs another performance check straight away, which can suggest yet
another model. Every download runs a check afterwards
(`ChatViewModel.downloadModel`), and the check can reorder the
recommendations (`WelcomeSetup.choices`).

**Wanted:** One performance check per setup. The first one calibrates this
Mac, so the suggested model installs without another check. "Check
performance" in Settings still runs one by hand.

## Features

### F13. Personalization tab in Settings (custom instructions)

Home after F14: a new **Personalization** page in the sidebar's **Enigma**
group, after General.

- A new **Personalization** tab in Settings, like Claude's and ChatGPT's,
  where people add to the system prompt:
  - "What should Enigma know about you?" (for example "I'm a Swift developer
    on macOS").
  - "How should Enigma respond?" (for example "Answer briefly, use British
    spelling").
  - An on/off switch, so people can pause it without deleting the text.
- Added after the shared Enigma prompt (F5) for every route: local text and
  vision, agent runs, the cloud APIs and the Claude Code / Codex subscriptions.
  It can never replace the built-in safety and tool rules.
- Cap its length (show a character count) and count it in the context budget
  against the model's real context (`LocalModel.contextWindow`: 8,192 for
  catalogue models, 4,096 for imported ones, and larger with F35), since
  long instructions crowd out chat history.
- Stored locally only, never sent anywhere except as part of a request.
  Temporary chats (F10) still use it.

### F17. Saved prompts and custom slash commands

- Let people define their own commands, such as `/summarize` → "Summarize this
  in three bullet points:", that appear in the completion list next to the
  built-in ones.
- `SlashCommand` is a fixed enum, and completion, highlighting and parsing all
  use it, so custom commands need their own suggestion type, stored
  separately. Simplest: expand the saved text when the suggestion is accepted
  (`accept` in `SlashCommandComposer.swift`), so nothing downstream sees a new
  command.
- Names are letters only (commands are matched as `/[A-Za-z]*`) and must not
  clash with any built-in command (`SlashCommand.allCases`).
- Each one can have its own shortcut in **Settings → Shortcuts**, as the built-in
  commands do. `ShortcutAction.commands` lists only `SlashCommand.allCases`, so
  it needs a case for custom ones.
- Optional per-command route (Local / Cloud / Auto), which needs more than text
  expansion.

### F43. Calendar and Reminders

- Ask about your time and add to it: "what's on tomorrow?", "am I free Thursday
  afternoon?", "remind me to call Sam at 5", "put dinner with Alex on Friday at
  7".
- Uses Apple's EventKit, so it works with whatever accounts Calendar and
  Reminders already have, with no sign-in or key.
- Tools for models that choose their own: list events, list reminders, add an
  event, add a reminder. Nothing in the first version changes or deletes what's
  already there.
- **Adding asks first**, on a card with the exact title, date, time and calendar,
  like the Messages send card (`MessagesSendApprovalCard`). Afterwards the reply
  offers **Undo**. It follows F27's rule: a model that may not send messages may
  not add events.
- **Reading asks first** too, as reading a chat does (`ToolPermission`), and the
  card says where the text goes. Calendar text then counts like message text: a
  web search later in that chat asks first.
- Dates are the risk. Give the model today's date, time and time zone, and have
  the card spell the date out ("Friday, 8 January at 19:00") so a wrong day is
  easy to spot. Test relative dates on the catalogue models before shipping.
- Needs two more rows in `MacPermission` and Settings → Privacy, usage strings
  for full access to calendars and reminders in `Info.plist`, and the calendars
  entitlement the hardened runtime requires (check whether Reminders needs its
  own). macOS asks for each the first time it's used, not in setup.
- No `/calendar` command: every catalogue model can choose tools (owner,
  2026-12-24).

### F44. Read Word, Excel, PowerPoint and scanned PDFs

- File Mode reads UTF-8 text, RTF and PDFs with selectable text. A Word, Excel or
  PowerPoint file is refused (`WorkspaceDocument.text`), and a scanned PDF only
  says it's "probably a scan" (`WorkspaceService.pdfText`). These are what many
  students and office workers would attach first.
- **Read only.** Changing one could lose its formatting, so a request to edit
  offers a new file instead (F39 already makes Word and PDF files).
- **Word** (`.docx`): AppKit reads it (`NSAttributedString`'s Office Open XML
  type). Never load anything the document links to.
- **Excel** (`.xlsx`): sheet names and cells in rows, with the saved results of
  formulas. **PowerPoint** (`.pptx`): the text and notes of each slide, in order.
  Both are zipped XML, which macOS has no public reader for, so this needs a
  small one of our own or a dependency (ask the owner first). Limit the unpacked
  size, so a small file can't fill memory.
- **Scanned PDFs:** read each page with the Vision text recognition `/screen`
  uses (`ScreenOCRService`), on this Mac. The first use can be slow, so show
  progress by page, allow Stop, and set a page limit well under today's 200.
- Raise the 2 MiB limit for these files, as PDFs already have 20 MiB.
- The older `.doc`, `.xls` and `.ppt`, and Pages, Numbers and Keynote, keep a
  clear message that says what to export instead.
- Word and scanned PDFs can ship first; Excel and PowerPoint take more work.
- Update `docs/File-Mode.md`'s limitations, and add small sample files as test
  fixtures.

### F40. ✅ Done: Chat text in three sizes

> **Solved:** **Text size** is in Settings → General → Look, and open chats change at
> once. Replies are 13, 15 or 18 pt, and your messages, headings, tables, code and the
> `/edit` card follow in step (`ChatTextSize`). The composer, the sidebar, the lines under
> a reply, weather and map cards and the small preview of attached text keep their sizes.
> Checked in pictures at each size; VoiceOver and a live map weren't tried.

### F28. See the model's thinking while it answers

**Today:** while a reply is generating, its status line reads **Thinking…**
(`AssistantActivity.swift`). Opening it shows only the steps (searching,
reading sources, tool calls), and `docs/Chat.md` says model reasoning is never
shown. Every route drops it: Codex handles only `item/agentMessage/delta`
(`CodexSubscriptionClient.swift`), Claude Code and the Anthropic API keep only
`text_delta` (`ClaudeCodeSubscriptionClient.swift`,
`CloudProviderClients.swift`), and the OpenAI Responses tool loop omits
`reasoning` items (`CloudToolCalling.swift`). Local reasoning models run with
thinking off except under **/think** (`enable_thinking`).

**Wanted (like ChatGPT's "Thought for 12s" and Claude's thinking blocks):**

- Clicking the status line while a reply generates opens a live, formatted
  view of the model's thought process: Markdown streaming in a quieter style
  than the reply (secondary colour, smaller type), following its own end as
  it grows. Closed again, it shows the latest line or the current step.
- When the reply ends, the line reads something like **Thought for 12 s**,
  collapsed, and opens to the full thinking. Steps such as searches and tool
  calls sit in order between the thinking, in the existing activity panel
  (`AssistantActivityView.swift`), not a second disclosure.
- Show only what the provider really sends, and never make up a thought
  process:
  - **OpenAI API and Codex:** reasoning summaries. Ask for them
    (`reasoning.summary`) and read Codex's reasoning summary events.
  - **Anthropic API and Claude Code:** `thinking_delta` blocks, which recent
    Claude models send summarised.
  - **Local:** `<think>…</think>` text, or llama-server's
    `reasoning_content`. Check whether the bundled llama.cpp text engine
    strips that text or lets it into the reply today.
  - Models that send no reasoning keep today's steps.
- Thinking is display only. It's never sent back to the model in later turns,
  except where a provider requires its signed thinking blocks to continue a
  tool loop. Decide whether it is saved with the chat. Keeping it in memory
  only fits Enigma's minimal-history aim; if it is saved, temporary chats
  still save nothing.
- The panel growing must not break following the end of the chat (B1, B13),
  and long thinking must not slow streaming: coalesce updates the way the
  reply does.
- Accessibility: a label such as "Thinking, collapsed" or "Thought for 12
  seconds", and Reduce Motion respected. Update `docs/Chat.md` and add tests
  for each route's parsing and for the panel while streaming and after.

### F22. Draft blocks and in-place editing

Builds on F1's copy buttons.

- **Standalone drafts** (emails, cover letters, posts): when the reply
  contains a standalone draft, show the draft in a document-style block with
  its own Copy icon, so the user copies just the piece and not the surrounding
  chat. Ask the model (in `ChatResponseStyle.instructions`) to put such drafts
  in a dedicated fence such as ```` ```draft ```` so they can be found
  reliably. Not ```` ```text ````: models use it for logs and file trees, and
  F1 and F8 draw it as code. Fenced text isn't rendered as Markdown. `/edit`
  already parses a structured block and hides it while streaming
  (`<enigma-revision>` in `ConversationContext.swift`); follow that.
- **Edit the draft in place:** next to Copy, a pencil icon turns the
  document block into an editor (like ChatGPT's canvas-style editing). The
  user changes the text directly, then **Save** or **Cancel**. Saved edits
  replace the draft in that reply (rewrite the fence in the saved message,
  lengthening it if the text contains ```` ``` ````), are kept in history (not
  for temporary chats), and are what the model sees in later turns, so "make
  it shorter" works on the edited version. Copy then copies the edited text.
  The selection revision card's editor (`SelectionCards.swift`) saves on every
  keystroke with no Save or Cancel, and its text isn't kept, so reuse only its
  look.

### F26. Search the web while working with files

**Today:** attached files and web search can't be used together. `/search` with
files is a conflict (`ComposerCommands` and `ComposerIntent`;
`docs/Slash-Commands.md` → Combining commands), and a message with files gets no
search tool (`NativeToolPlan.make` returns an empty plan). So "update the README
with the latest SwiftLint release" can't be done in one message.

Most of the rest of this item's first version is covered since F32. Every
catalogue model and the cloud models choose their own tools, so they can think,
search more than once, look something up before sending a message, and search
before `/edit`.

**Wanted:**

- Allow `/search` with attached files: Enigma runs one search first and hands
  the results to the step that reads or edits the files.
- **Keep the privacy rule:** the query comes from the typed request only (B11)
  and runs before any file is opened. File contents never become a query, so
  search isn't a tool the model can call while it has files.
- The composer shows both, in the order they run, and the reply lists its
  sources as usual.
- File edits keep their rules: protected files, Review and Undo.
- Update the conflict rules and their tests (`ComposerIntentResolveTests`), and
  `docs/Slash-Commands.md`, `File-Mode.md` and `Web-Search.md`.

**Out of scope:** automatic search with files attached, a screenshot together
with files or `/messages`, and more tools for imported models.

### F21. Voice dictation

- A microphone button in the composer using on-device speech recognition, so
  audio never leaves the Mac. On macOS 26, use `SpeechAnalyzer` with
  `SpeechTranscriber` (on-device; its model downloads through
  `AssetInventory`), falling back to `DictationTranscriber` where it isn't
  available, rather than the older `SFSpeechRecognizer`.
- Needs a microphone usage string in `Info.plist` (and a speech-recognition
  one if the API asks for it) and the `com.apple.security.device.audio-input`
  entitlement, which the hardened runtime requires. Add a Microphone row to
  `MacPermissionRows` and handle denied permission like the existing rows.
- If dictation gets a shortcut, don't use a double-tapped modifier: macOS
  Dictation already uses those, which is why the selection shortcut's
  double-tap Command option warns about it.

### F16. Remappable keyboard shortcuts with collision warnings

Mostly done in F14: **Settings → Shortcuts** changes every shortcut (keys,
modifiers together, or a double tap), refuses Enigma clashes, warns on a short
list of macOS ones, says when a global shortcut can't be registered, and
Restore Defaults; Help lists your shortcuts, and every hint label follows them.
Left: read system shortcuts with `CopySymbolicHotKeys()` instead of the fixed
list.

- Let people change Enigma's shortcuts: show/hide (⌥⌃), the selection
  shortcut (double-tap Option/Command/Shift, backup ⌥⇧Space) and the in-app
  ones (⌘N, ⌘K, ⌘., ⇧⌘A, ⌃Tab, ⌃⌘S, ⌘O). Keep ⌘, (Settings) and Esc (hide)
  fixed.
- They work three ways today: ⌥⌃ and the selection double-tap are `NSEvent`
  monitors (`PanelShortcutChord`, `SelectionShortcut.swift`), ⌥⇧Space is one
  hard-coded Carbon hot key (`GlobalHotKeyMonitor`), and in-app keys are
  matched by hand in `PanelShortcut.swift`. Their labels are hard-coded in
  several places (`EnigmaMainWindowLogic.swift`, `EnigmaCompactPanelLogic.swift`,
  `EnigmaComposer.swift`); read them all from one shortcut model.
- Warn when a new shortcut collides with another Enigma shortcut, and with
  known macOS ones (Spotlight ⌘Space, input source ⌃Space, Dictation, Mission
  Control). Read system shortcuts with Carbon's `CopySymbolicHotKeys()`
  rather than parsing the `com.apple.symbolichotkeys` preferences. Neither
  lists Dictation's press-twice shortcuts or other modifier-only gestures, so
  keep a short fixed list for those. Other apps'
  global shortcuts cannot be listed reliably, so the warning should say it only
  checks Enigma and macOS.
- Offer "Restore defaults". Put the section in Settings (under Advanced, F14)
  and move the selection-shortcut settings there from the Help sheet.

### F24. Directions and travel times in Apple Maps (later)

Places are done (F29: `find_places`, `/maps` and the map card). Left: travel
times and directions with `MKDirections`, which needs no API key. Keep the
location rounded and unsaved as now (so travel times are approximate), say in
the docs that requests go to Apple, and follow F27's small-model rule.

### F42. ✅ Done: Read a link you paste

> **Solved:** a link you type or paste is opened from this Mac (`LinkedPageReader`), also with
> automatic search off. Models that choose their own tools have `read_page`, which opens only
> an address in the person's own messages in that chat; the others get the page before they
> start. When a page can't be read, or only in part, a line above the reply says so. A link
> inside code, or in a paste of more than 2,000 characters, isn't opened on its own. See
> `docs/Web-Search.md` → "Links you paste".

**Today:** "summarize this: https://…" can't open the page. The model is offered
`web_search`, which takes a query and returns excerpts from whatever it finds,
so the answer may come from other pages or from memory. Everything needed to
read one page exists: `PageReader` (public addresses only, 3 MB, five
redirects), `ArticleExtractor` and `PassageRanker`.

**Wanted:**

- A question with a link in it is answered from that page: "summarize this",
  "what does it say about pricing?", "compare these two".
- Models that choose their own tools get `read_page(url)` in their toolbox
  (`NativeToolPlan.make`). Other models get the page's text before they start,
  the way `/search` gives them its results.
- **Only links the person typed or pasted in this chat.** Any other address is
  refused, whether the model wrote it or found it in a page, a message or a
  file. Otherwise hidden instructions in one of those could make the model put
  private text in an address and send it out (indirect prompt injection).
- `NetworkGuard` still applies: no local network, checked at every redirect.
- The page's text is untrusted, like search excerpts, and the instructions say
  so. After reading a page, sends and file edits still need their usual cards.
- A long page is read as far as the model's context allows (`ToolStepBudget`):
  in order for a summary, the best passages for a question. The reply says when
  only part was read.
- The activity line shows the page being read, and the page is listed as the
  reply's source.
- When a page can't be read (sign-in, paywall, needs scripts, not a page),
  Enigma says so and suggests pasting the text or `/screen`. It never answers as
  if it had read it.
- Nothing about the page is saved or logged, as with search.
- Links are read even when automatic search is off, because pasting a link with a
  question asks for that page (owner, 2026-12-24).
- Web PDFs are read too, with File Mode's PDF limits, since papers and forms are
  often linked (owner, 2026-12-24). `PageReader` skips them today.

**Files:** a new toolbox in `Enigma/Search/`; `AssistantToolbox.swift` and
`SearchRouting.swift` for when it's offered; `PageReader.swift` for PDFs;
`AssistantActivity.swift` for the status line.

**Tests:** offline, with the fake search client: a pasted link is read; an
address that isn't in the person's messages is refused, including one planted in
a page; local addresses and redirects to them are refused; a page that can't be
read gives the honest answer; a long page is cut to the budget and says so;
a linked PDF is read, and one over the limits says why not.

**Docs:** `docs/Web-Search.md` (a new section, its Privacy section and
Limitations) and `docs/Slash-Commands.md` → "Models that choose their own
tools".

**Depends on / blocks:** none.

**Out of scope:** following links from page to page, pages that need the
person's own sign-in, and reading the browser's open tab.

### F41. ✅ Done: Open at login

> **Solved:** the switch is in Settings → General and on setup's last step, off until
> chosen. macOS keeps the setting (`LoginItem`). At login only the icon appears, and the
> first shortcut works at once. Two things the brief didn't foresee: an unfinished tour
> waits until Enigma is opened, because one of its stops opens a window, and while the
> switch is on macOS doesn't also reopen Enigma for having been open at logout. The checks
> on a signed copy are in R3.

**Today:** nothing starts Enigma when the Mac does (no `SMAppService` or login
item anywhere), so after a restart ⌥⌃ and the selection shortcut do nothing
until the person opens the app by hand. Every launch also shows Enigma's
window: `ApplicationDelegate.applicationDidFinishLaunching` ends with
`panelController.show()`.

**Wanted:**

- An **Open at login** switch in **Settings → General**, with the other rows
  under the pictures (`GeneralSettingsPage`).
- It uses `SMAppService.mainApp`, which needs no helper app. The switch shows
  what macOS reports (`status`), not a saved copy, because people can also turn
  it off in System Settings → General → Login Items. When macOS says
  `.requiresApproval`, the row says so and opens that pane.
- **Opened at login, Enigma stays quiet:** only the menu bar icon appears, with
  no window and no focus taken. Opened any other way, it shows its window as
  now. The launch event says which it was (`keyAELaunchedAsLogInItem`); check on
  a signed copy that it's set for an `SMAppService` login item.
- If setup isn't finished, a login launch stays quiet too; setup shows the next
  time Enigma is opened.
- Only a copy in Applications offers it (`InstallLocation`), so a login item
  never points at a copy in Downloads.
- Off by default, with the switch also on setup's last step, so nobody gets a
  login item they didn't choose (owner, 2026-12-24).

**Files:** `Enigma/App/ApplicationDelegate.swift` (quiet launch),
`SettingsPages.swift` (the row), `SettingsLogic.swift` (settings search),
`WelcomeSetupView.swift` (the switch in setup), and a small new type around
`SMAppService` that does nothing while `TestHost.isActive`.

**Tests:** with a fake login-item service: the switch follows each status, a
refused change shows why and doesn't look on, and a login launch shows no window
while an ordinary one does. Never register the test host.

**Docs:** `docs/Welcome-and-Settings.md` → "Opening Enigma" and "Settings", with
a new General screenshot.

**Depends on / blocks:** none.

**Out of scope:** opening a chat or a model at login. The model still loads with
the first question.

### F45. ✅ Done: Show Enigma in the Dock

> **Solved:** the switch is under Open at login in both places, off by default (owner,
> 2026-12-27), and works at once (`DockIcon`). In the menus Enigma now shows, About opens
> Settings → About. The checks on a signed copy are in R3.

**Today:** Enigma has only its menu bar icon. `LSUIElement` in `Info.plist` and
`setActivationPolicy(.accessory)` in `ApplicationDelegate` keep it out of the
Dock and the ⌘Tab switcher. A notch or a full menu bar can hide that icon, and
then the ways back are the shortcut or opening the app again.

**Wanted:**

- A **Show in the Dock** switch in **Settings → General**, under **Open at
  login** (F41). It takes effect at once (`setActivationPolicy(.regular)` or
  `.accessory`), with no relaunch, and is applied at every launch.
- Its line says what comes with it: Enigma also appears in ⌘Tab, and has its own
  menus at the top of the screen while it's in front.
- Clicking the Dock icon opens Enigma as opening the app again does
  (`applicationShouldHandleReopen`). Its right-click menu has **New Chat** and
  **Settings**.
- The menu bar icon stays either way, and so does everything else: ⌥⌃, the
  selection shortcut, and the small panel opening over a full-screen app without
  taking that app out of full screen. Turning the switch off keeps the Settings
  window open and in front.
- With both this and Open at login on, a login shows the Dock icon and no window.
- Off by default (owner, 2026-12-27), with the switch on setup's last step beside
  Open at login. Enigma is opened with a shortcut from any app,
  so most people would gain little from a Dock icon, and it would appear unasked
  for everyone who updates. Setup is where a new person who wants one finds it.

**Files:** `ApplicationDelegate.swift` (policy at launch, Dock menu),
`StartPreferences.swift` (the setting), `SettingsPages.swift` (the row),
`SettingsLogic.swift` (settings search) and `WelcomeSetupView.swift`. Leave
`LSUIElement` as it is, so no icon flashes at launch while the switch is off.

**Tests:** the setting is off by default and remembered, and each value asks for
the right policy, through a fake so the test host never gets a Dock icon. By
hand on a signed copy: the full-screen and Settings window behaviour above.

**Docs:** `docs/Welcome-and-Settings.md` → "Opening Enigma" and "Settings", and
the first line of `docs/Distribution.md`, which both say there's no Dock icon.

**Depends on / blocks:** build it with F41, which changes the same page, launch
code and setup step.

**Out of scope:** hiding the menu bar icon, and a badge on the Dock icon.

### F14. ✅ Done: Revamp welcome setup and Settings (most important)

> **Solved:** Setup is four playful slides (a typewriter welcome sign, a
> model, optional cloud plans, the tour) with the character flying to each
> step and to clicks. The tour runs in the real main window: a card in a rail
> beside the page, ten scripted stops with Chicago demos, the selection stop
> on a pretend "Shmoogle Docs" window with the real panel and Replace text,
> the Messages stop on the real approval card, and every permission on one
> optional stop; a restart resumes at the same stop. Existing users get a
> one-time "See what Enigma can do" invite. Settings has a grouped sidebar
> with search, twelve pages, rows on cards with ⓘ details and per-page
> **› Advanced**, every macOS permission on one Permissions page, and
> **Shortcuts**, where every shortcut can be changed. Spec
> `docs/superpowers/specs/2026-10-31-f14-welcome-and-settings-design.md`,
> plan `docs/superpowers/plans/2026-10-31-f14-welcome-and-settings.md`,
> docs `docs/Welcome-and-Settings.md`. The entry below is the original brief.

The owner's top feature. Welcome setup predates most of what Enigma does now,
and Settings has grown into a few long pages that are hard to find things in.
Absorbs the tour work that was F23.

**Today — welcome setup:**

- State is in `WelcomeSetup` (`Enigma/App/WelcomeSetup.swift`), views in
  `WelcomeSetupView.swift`. Four steps (`Step`: `welcome`, `models`,
  `connections`, `walkthrough`); the step's raw number is saved under
  `welcomeSetup.step.v1`, completion under `welcomeSetup.completed.v1`.
- **Welcome:** "A small assistant that lives on your Mac", with three
  command-line rows (`⌥⌃ in any app`, `select, then ⌥⌥` while the double-tap
  shortcut is on, `/screen /search /edit`) and **Get started**.
- **Models:** this Mac's memory, storage and chip, up to three "Good fits",
  or **Skip local models**.
- **Connections:** ChatGPT and Claude Code sign-in
  (`ChatGPTConnectionControls`, `ClaudeCodeConnectionControls`), a Brave key
  ("Used by /search"), `MacPermissionRows` (Accessibility and Screen
  Recording only) and **More connection settings** (`ConnectionSettingsSheet`,
  which embeds `SettingsView` on Cloud).
- **Walkthrough:** offers a six-stop tour (`WelcomeTourStep`: `history`,
  `composer`, `commands`, `files`, `model`, `help`; targets marked with
  `welcomeTourTarget`).
- Never mentioned or set up: temporary and private selection chats and the
  Selection settings; Messages and its Full Disk Access, Contacts and
  Automation; native cloud search (F30) and tool calling with **Always**
  approvals (F32), so the Brave copy implies a paid key is needed for
  search; cloud API keys; location; Start mode and Auto; `/messages`,
  `/think`, `/translate`; attaching files; What's new and updates. The tour
  skips selection, Screen, Messages, search and temporary chats.
- There is no "Skip setup". Finishing setup resets Start mode to Auto
  (`AppShellView`).
- Existing users: `WelcomeSetup.start(hasInstalledModels:)` marks setup done
  when a model is installed or `localModelOnboardingDismissed` is set, so they
  only see setup again through Settings → General → Welcome → Replay.
- `docs/Welcome-and-Settings.md` and its screenshots describe this flow.

**Today — Settings:** `SettingsView.SettingsDestination` has four pages,
`general`, `local`, `cloud`, `selection`, in a plain-text nav.

- **General** is one long scroll mixing unrelated things: appearance,
  permissions (`MacPermissionRows`), Welcome replay, New chats (Start mode,
  sidebar), location, inferred commands, Messages (`MessagesSettingsSection`:
  its permissions plus every **Always allowed** grant, including search and
  location ones) and updates/version.
- **Local models** (`LocalModelManagerSection`): Mac stats, performance check,
  For this Mac, On this Mac, All models, Files (`LocalFileToolsRow`,
  `FileRecoveryRow`), **Advanced: Import text GGUF…**, catalogue version.
- **Cloud and search** (`CloudSettingsPage.swift`): subscriptions, Screen's
  cloud-screenshot consent (`ScreenSettingsSection`), web search
  (`WebSearchSettingsSection`, Brave key), `AdvancedCloudSettings`, API keys.
- **Selection:** Accessibility again (`MacPermissionRows(showScreen: false)`),
  auto-replace for `/edit`, private selection chats. The selection shortcut
  key, double-tap and interval are in the Help sheet
  (`KeyboardShortcutsHelpView`), not Settings.
- "Advanced" means three different things: a Cloud section, a Local models
  button and the model menu's "Advanced settings…" item (Cloud mode only;
  "Manage models in Settings…" otherwise, `EnigmaMainWindowLogic.swift`).
- Deep links (`.settingsDestinationRequested`,
  `showSettings(destination:)`) go to a page, never a section. No search.

**Wanted:**

- **Welcome setup** introduces Enigma as it is now, privacy first: chats are
  temporary and kept minimal, and nothing leaves the Mac unless the user
  picks a cloud model or search. Suggested steps: Welcome, Model, Cloud and
  search, Abilities, Tour.
  - **Abilities** lists selection, Screen, Messages, files and web search,
    each with a one-line "what it does / when it asks" and its own permission
    button with live status. Setup grants nothing itself; buttons open the
    right System Settings pane, as `MacPermissionRows` does.
  - Search copy matches reality: ChatGPT and Claude Code search natively; a
    Brave key is optional (re-check after F29).
  - Every step and ability row can be skipped ("Set up later"), and the first
    step has **Skip setup**.
  - Saved progress survives the new order: a `welcomeSetup.step.v2` key, with
    the old v1 numbers mapped to the nearest new step.
  - Existing users are not put through setup again. Owner to decide how they
    hear about it; default: a What's new entry plus Settings → Welcome →
    "Take the new tour" and "Review permissions".
- **Tour** (was F23): add stops for selection (no on-screen target, so a
  centred card), temporary chats, Screen, Messages and search to
  `WelcomeTourStep`.
- **Settings** is easy to navigate:
  - Pages grouped in the sidebar nav. Suggested: General, Models (local and
    cloud), Abilities (Selection, Screen, Messages, Web search, Files),
    Privacy and permissions (every macOS permission and every **Always**
    grant in one place, replacing the duplicate Accessibility rows),
    Shortcuts (selection shortcut moved out of the Help sheet; later F16),
    Updates and About. Owner to confirm the grouping.
  - A search field that jumps to a page and highlights the setting.
  - One **Advanced** toggle (from the old F14): off shows the active model,
    connections and common switches; on adds Start mode, preferred provider
    and model, manual model ID, thinking/effort, catalogue details, Import
    text GGUF and later F35/F16. It replaces `AdvancedCloudSettings`' section,
    Local models' Advanced button, and the model menu item, which opens the
    right page with Advanced on.
  - Deep links can target a section; old raw values (`general`, `local`,
    `cloud`, `selection`, and `discover`) still open something sensible.
  - Room for F13 (Personalization), F35 and F16.
  - Keep `docs/design/UI-Style.md`'s look: plain-text nav with a dot,
    hairline rows, no boxes.

**Files:** change `Enigma/App/WelcomeSetup.swift`, `WelcomeSetupView.swift`,
`SettingsView.swift`, `KeyboardShortcutsHelpView.swift`,
`EnigmaMainWindowLogic.swift`, `Enigma/Cloud/CloudSettingsPage.swift`,
`Enigma/LocalInference/LocalModelManagerSection.swift`,
`Enigma/Messages/MessagesSettingsSection.swift` and
`Enigma/Screen/MacPermissionRows.swift`; probably add a settings search index
(`Enigma/App/SettingsSearch.swift`). Leave the permission, cloud and model
logic itself alone.

**Tests:** update `EnigmaWelcomeTests`, `EnigmaSettingsTests`
(`testEveryDestinationRendersAtWindowSizeInPaperAndInk`,
`testNoPageSpillsIntoItsMargins`, the deep-link and "discover" tests),
`LocalModelSelectionTests` (`testWelcomeResumesIncompleteSetupAndCompletionPersists`,
`testWelcomeMigrationAndReplayPreserveExistingPreferences`),
`EnigmaMainWindowTests` (fresh vs existing install) and `AppShellStateTests`.
Add: v1 → v2 step migration, existing users skip setup, Skip on every step,
ability rows' permission status, settings search, Advanced toggle visibility,
section deep links and old destination names.

**Docs:** rewrite `docs/Welcome-and-Settings.md` with new screenshots in Paper
and Ink; fix "Settings → …" paths in `Selection-Context.md`, `Messages.md` and
`Web-Search.md`; update the Welcome and Settings notes in
`docs/design/UI-Style.md`.

**Depends on / blocks:** do first. F13, F35 and F16 each need a home
in the new Settings. F29 changes the search copy. F27's cloud suggestion sits in the model step.

**Out of scope:** the features that will live in the new pages
(personalization, remappable shortcuts, context size, occupation), changes to
permission or cloud behaviour, and the chat UI.

### F1. ✅ Done: Copy buttons on code blocks and replies, like ChatGPT

> **Solved:** Code blocks have a header with the language and a **Copy code**
> icon that turns into a check mark; terminal blocks with `$ ` or `% ` prompts
> copy only their commands. A finished reply has a **Copy reply** icon in its
> meta line that writes plain text and RTF built from the parsed blocks, with
> no colours. See `docs/Chat.md` and `ChatCopy.swift`. Block quotes copy as
> plain paragraphs. The reply icon rests dimmed and brightens on hover rather
> than appearing only on hover: a view at zero opacity can't be clicked and
> leaves the accessibility tree, which would lock out VoiceOver and Tab. The
> hover itself isn't covered by a hosted test, because synthetic mouse moves
> don't reliably reach SwiftUI's hover.

**Today:** code blocks (`ChatMarkdownView.swift`) are plain monospaced text in
a scrolling box: no copy button, no language label, no colours. There is no
copy control anywhere in the chat. Each paragraph is its own selectable
`Text`, and a selection can't cross them, so a whole reply can't even be
selected and copied in one go.

**Wanted:**

- **Code blocks:** a header bar with the language name on the left (the parser
  already has it as the block's `languageHint`) and a **Copy** icon in the top
  right that briefly turns into a check mark ("Copied").
- **Terminal commands** (`bash`, `sh`, `zsh`, `shell`, `console`): when some
  lines start with a `$ ` or `% ` prompt, Copy keeps only those lines (and
  their `\` continuation lines) without the prompt, and drops the rest as
  output. Otherwise it copies the block as shown. Never treat `# ` as a
  prompt; it is also a comment.
- **Whole replies:** a copy icon on the whole reply (on hover, top right or in
  the reply's meta line), for essays and other writing (emails, cover letters,
  posts).
- Code Copy writes plain text. Reply Copy writes plain text (as shown, without
  Markdown marks) plus rich text, so it pastes cleanly in editors and in Mail
  or Pages. There is no ready source of rich text: `AttributedString(markdown:)`
  has no fonts, paragraph breaks or list markers, so build the RTF from the
  parsed `ChatMarkdownBlock`s, without palette colours (Ink's light text would
  paste invisibly on white).
- Accessibility: "Copy code", "Copy reply" labels; keep the code block's
  existing "Code" accessibility label. Icons shown on hover must also be
  reachable with Tab and VoiceOver.
- Syntax highlighting is F8 (done); standalone draft blocks and editing them in place
  are F22 (draft blocks aren't drawn as code blocks).

### F2. ✅ Done: Keep typing while a reply streams

> **Solved:** The window's field takes typing during a reply, `/` and slash
> completion included; Attach and capture stay off. Return, or a Send beside
> Stop, queues up to 5 messages, shown dashed under the reply with Send now
> and an x. They send in order on the route selected then; a failed or
> stopped reply holds them, and a message that never reached the chat goes
> back in front. Text only: `/screen`, `/snapshot` and drafts with files or a
> screenshot stay in the field. Memory only; ⌘N, the selection shortcut and
> switching chats erase the queue, and a held queue keeps the chat on return.
> Text typed between Send and acceptance is kept. See `docs/Chat.md` and
> `MessageQueue.swift`.

**Plan:** [docs/superpowers/plans/2026-10-25-f2-message-queue.md](docs/superpowers/plans/2026-10-25-f2-message-queue.md)

**Today:** the composer is read-only while `localChat.isBusy`.
`composerIsEnabled` (`AppShellView.swift`) sets the `SlashCommandTextView`'s
`isEditable`, and slash completion needs `isEditable`, so the `/` button,
suggestions and Attach (`isAttachDisabled`) turn off with it. `isBusy` covers
a running request, File Mode runs, the file picker (`files.isPicking`),
applying a selection revision and blocking model operations (installing,
deleting, the performance check, but not downloads; `blocksChat` in
`ChatViewModel.swift`). While a reply runs:

- The Send button is Stop (`EnigmaComposer.sendButton`, `isResponding`); ⌘.
  also stops (`.stopStreamingRequested`).
- `submitDraft()` returns early, so Return does nothing, and `canSendDraft`
  goes through `ComposerSubmission.canSubmit(isBusy:)`.
- `shell.requestBusyChanged` (`ShellPresentation.swift`) takes focus away.
- `composerText` shows "" while `pendingUserMessage` is set, and
  `updateNSView` writes that into the editor, so text typed between Send and
  acceptance is lost. `pendingUserMessage` is set for local, screen and
  cloud-with-search sends; a local send is accepted only after `prepare`.
  `draftAfterAcceptance` (`ComposerSubmission.swift`) already keeps a draft
  edited after Send.
- ⌘N (`.newChatRequested`) and the selection shortcut
  (`.selectionContextRequested`) call `screen.clearDraft()` and stop the
  reply. `selectSession` and `cycleRecentChat` refuse while busy.
- A failure sets `state = .failed(error.localizedDescription)`, shown in the
  route status line, and the reply's activity reads "Request failed". There is
  no error code; only HTTP failures include a status number.

**Wanted:**

- Typing works during a reply, and so do the `/` button and slash completion.
  Attach and screen capture stay off while busy; in particular during a File
  Mode run, because Stop revokes the live workspace.
- Stop stays where it is. Once the field has text, a separate Send button
  appears beside it that queues the message; Return queues too. ⌘. still
  stops.
- Queued messages show under the running reply, each with a dashed outline.
  The outline turns solid once the message is sent, so dashed means queued.
  Under each: "Send now", with a small queued icon (for example a clock) to
  its left so it reads as waiting, not sent. An x next to the message cancels
  it.
- Up to 5 messages can be queued. At the cap, Send and Return are off until
  one sends or is cancelled.
- They send one at a time, in order, each when the previous reply ends. "Send
  now" stops the running reply and sends that message at once, ahead of the
  others.
- Queued messages can't be edited for now: cancel and retype instead.
- When a reply fails or is stopped, the queue holds: the rest stay dashed and
  queued, and none is sent. A failed reply shows its error. "Send now" on a
  held message sends it and resumes the queue; the x still cancels it.
- A queued message that fails before it reaches the chat (for example
  preparation fails) goes back to the head of the held queue, not lost.
- Text only: attachments can't be queued. Slash commands can, resolved when
  the message sends, except `/screen` and `/snapshot`, which stay in the field
  (a capture at a moment the person doesn't see is a privacy risk).
- A queued message runs on the route and model selected when it sends, not
  when it was queued (the mode menu already says "Next request" during a
  reply).
- The queue lives in memory only and is never saved; a message is saved only
  once it is sent, by the usual path.
- ⌘N, a captured selection and switching chats erase the queue. ⌘N and a captured
  selection keep clearing the draft too, set aside for **Restore draft**.
- A held queue counts as unsent work in `ChatReturnState`, so the 5-minute
  return to a new chat doesn't erase it.
- Text typed between Send and acceptance stays in the field: fix the
  `composerText` / `pendingUserMessage` blanking.
- No queue in the compact panel: a panel send moves to the window as soon as
  its request starts (`finishSendFromPanel`), so a reply never runs there.

**Files:**

- Change `Enigma/App/AppShellView.swift`: split `composerIsEnabled` into "can
  type" and "can send"; queue in `submitDraft()` while busy; fix
  `composerText`; wire Send now and cancel.
- Change `Enigma/App/ShellPresentation.swift`: `requestBusyChanged` keeps
  focus during a reply.
- Change `Enigma/App/EnigmaComposer.swift`: a queue Send button beside Stop,
  off at the cap.
- Change `Enigma/App/SlashCommandComposer.swift`: completion and Return while
  a reply runs.
- Change `Enigma/Chat/ChatViewModel.swift`: owns the selected
  chat's queue; drains it after `finishGeneration`, holds it on failure or
  Stop, clears it in `newChat`, `startTemporaryChat`, `selectSession` and
  `cycleRecentChat`.
- Change `Enigma/Chat/EnigmaMessageList.swift`: a `queued` parameter drawn
  after the `ForEach` over `transcript.rows` and before the footnote. Keep the
  queue out of `ConversationTranscript`, which is built from
  `presentationMessages`; check B13's `sendRevision` scrolling still lands on
  the sent message.
- Change `Enigma/App/SpotlightPanelController.swift`: `ChatReturnState`
  counts a held queue as unsent work.
- New `Enigma/Chat/MessageQueue.swift`: a pure value type for order, the cap
  of 5, held or draining, send now and cancel.
- Change `docs/design/UI-Style.md`: no view uses a dashed stroke yet (strokes
  are solid hairline `strokeBorder`s); add the queued outline there.
- Don't touch: Stop's File Mode revoke (`files.revoke()`), the screenshot
  consent flow, the persistence rules (`isUnsaved`, `persistSessions`) or B5's
  panel-to-window move.

**Tests:**

- Pure tests for `MessageQueue`: cap, order, send now, cancel, hold, resume,
  clear.
- `RequestLifecycleTests` (beside
  `testLocalReplacementIgnoresQueuedTokensFailuresAndCompletion`), with fake
  engines: drains in order; holds on failure and on Stop; a preparation
  failure returns to the head; Send now stops and jumps the queue; ⌘N and
  switching chats clear it; nothing queued is persisted.
- `AppShellStateTests`: a held queue keeps the chat
  (`testNothingToLeaveOrUnsentWorkKeepsTheChat`); focus stays during a reply
  (`testComposerFocusReturnsWhenARequestEnds`); Send off at the cap
  (`testCanSubmitNeedsAReadyModelForTheMode`).
- Hosted UI tests: typing during a reply; text typed just after Send is kept;
  dashed then solid outline; Send now and x; `/screen` isn't queued.

**Docs:** `docs/Chat.md` → "The composer", "Streaming, scrolling and
thinking", "Request lifecycle" and "Limitations"; `docs/design/UI-Style.md`
for the dashed outline.

**Depends on / blocks:** F3 is off while anything is queued. F9 may later make
queued messages editable.

**Out of scope:** editing queued messages, queueing attachments or captures,
and a queue in the compact panel.

### F32. ✅ Done: Native tool calling for capable models

> **Solved:** Flagged models (local families from about 9B up, and the cloud
> catalogue) get web search, Messages and the selection tools on every message
> and choose them themselves, streaming on every route; small models keep the
> chips and rules. Reading a chat, searching all chats, and a web search once
> message text is in the chat each ask first on a card in the chat, with **For
> this conversation** and **Always** (listed in Settings). A tool-use eval of 60
> invented prompts set the flags: Gemma 4 12B and Qwen3.8 27B got 0.95, ChatGPT
> via Codex and Claude Code 0.97, and each stayed within the 1.15× gate on time
> to the first answer text on a warm server. A local model with tools loads and
> reads the tool descriptions while you type, so after a pause the first answer
> starts in 0.17 s on Gemma 4 12B and 0.25 s on Qwen3.8 27B, against 1.7 s and
> 2.8 s for today's plain turn. The small models weren't measured and stay off. See
> `docs/Slash-Commands.md` and `docs/Local-Model-Selection.md`.

**Spec:** [docs/superpowers/specs/2026-10-28-f32-native-tool-calling-design.md](docs/superpowers/specs/2026-10-28-f32-native-tool-calling-design.md)

**Plan:** [docs/superpowers/plans/2026-10-28-f32-native-tool-calling.md](docs/superpowers/plans/2026-10-28-f32-native-tool-calling.md)
(checkpoints CP0–CP5, each built by a fresh agent and audited by a fresh
reviewer)

**Today:** hand-written rules read the draft and decide, before the model
runs, whether to search, use Messages or revise a selection (the `messages`,
`search`, `think`, `edit` and `translate` chips). Models get tools only after
a command or chip turns them on.

**Wanted (owner, 2026-10-28, top priority):** capable models (a per-model
flag: about 9B and up, and cloud models) get Enigma's tools on every turn and
decide for themselves when to search, read Messages or propose an edit. Small
models keep today's chips and rules. Reading a chat, searching all chats, and
searching the web after a Messages read each ask first in the chat, with
**For this conversation** and **Always**. Replies keep streaming on every
route. The spec has every decision.

**Depends on / blocks:** comes before F29's remaining checkpoints and F30.

### F30. ✅ Done: Native web search for cloud models

> **Solved:** On ChatGPT (Codex) and Claude Code, a cloud model searches with
> its provider's own search, with no Brave key; its sources are shown and
> saved, and the reply says **web search**. In a chat that holds text from
> your messages, or on a `/messages` turn, it asks first, per provider: **Let
> ‹provider› search the web in this chat?** (declined: no search). A nearby
> question asks before your approximate area goes to that provider's search.
> When the provider's search isn't available, Enigma's Brave search takes
> over. Quality check: F32's tool-use eval 58/60 on both routes; on 20 web
> questions ChatGPT searched 20/20 with 2+ sources on 19/20, Claude Code 19/20
> and 19/20, no unsafe source; the comparison with Brave wasn't run (owner).
> The OpenAI and Anthropic API routes (CP2, CP3) are deferred and keep
> Enigma's search. Merged in leow427/Enigma#23. See `docs/Web-Search.md` and
> `docs/history/2026-10-29-native-search-evaluation.md`.

**Spec:** [docs/superpowers/specs/2026-10-27-f30-native-cloud-search-design.md](docs/superpowers/specs/2026-10-27-f30-native-cloud-search-design.md)

**Plan:** [docs/superpowers/plans/2026-10-27-f30-native-cloud-search.md](docs/superpowers/plans/2026-10-27-f30-native-cloud-search.md)
(checkpoints CP0–CP6, each built by a fresh agent and audited by a fresh
reviewer)

**Today:** flagged cloud models get Enigma's `web_search` tool (F32), which
runs on Brave, so they can't search without a Brave key. Each provider's own
search is turned off (`web_search="disabled"` in `CodexAppServer.swift`,
`--tools ""` for Claude Code).

**Wanted (owner, 2026-10-26 to 2026-10-29):** on ChatGPT (Codex) and Claude
Code, the provider's own search tool replaces `web_search`, with no key; in a
chat with message text, only after a per-provider card (amended during the
in-app audit). If message text would enter a provider-search request the
user hasn't allowed, the reply restarts after the card. Gemini and the
OpenAI and Anthropic API routes (deferred) keep Enigma's search; the
approximate location goes to a provider's search only after that
provider's card; Codex searches the live web. The spec has the details.

**Depends on:** F32 (on `main`). Blocks F29.

### F29. ✅ Done: On-device web search, replacing Brave

> **Solved:** Web search runs on your Mac with no key or setup: DuckDuckGo
> and Wikipedia, plus Wikidata for facts and Google News for headlines, with
> result pages read on the Mac and ranked into passages. Apple Maps answers
> places and Open-Meteo the weather, with `find_places`, `get_weather`,
> `/maps` and a map card with numbered pins. "Never use this site" blocks a
> source, with Undo and a list in Settings. Brave stays as an option: with a
> key saved, web searches go to Brave (owner, D128), since the quality gate
> against Brave wasn't met (on-device equal or better on 47% of typed
> questions). After message text enters a chat, web search, places and
> weather each ask on their own card (D174). The answering model gets your
> exact location; everything that leaves the Mac stays rounded or city-only
> (D175). Merged in leow427/Enigma#25. See `docs/Web-Search.md` and the
> decision log in the plan folder. Left for later: the model-style half of
> the evaluation, the one- vs two-query A/B and the tool-use eval (D121).

**Spec:** [docs/superpowers/specs/2026-10-27-f29-on-device-web-search-design.md](docs/superpowers/specs/2026-10-27-f29-on-device-web-search-design.md)

**Plan:** [docs/superpowers/plans/2026-10-27-f29-on-device-web-search.md](docs/superpowers/plans/2026-10-27-f29-on-device-web-search.md)
(checkpoints CP0, CP0b, CP1, CP1b and CP2–CP10, each built by a fresh agent
and audited by a fresh reviewer)

**Today:** web search uses the Brave Search LLM Context API
(`BraveSearchClient.swift`), and every user needs their own paid Brave key.

**Wanted:** search that runs on the user's Mac with no key or account, for
small and capable models:

- DuckDuckGo, Mojeek and Wikipedia, with Startpage as the backup, the
  lineup to be fixed after CP0b;
- ranking for quality, with bundled blocklists;
- the top pages read in a sealed WebKit view;
- Apple Maps for places and Open-Meteo for weather: `find_places` and
  `get_weather` tools on capable models, routing on small ones, and `/maps`
  on both;
- a map card with numbered pins under places answers, session-only;
- "Never use this site", passed on to F30's provider search;
- Brave removed only after a quality gate against it passes.

The spec has every decision, and the checkpoints the work runs in.

**Depends on / blocks:** after F30 (done).

### F37. ✅ Done: "Check important info" notice under the chat box

> **Solved:** once a chat has started, a small `textSecondary` line under the
> docked composer in the main window says replies can be wrong, worded by the
> `● local` / `○ cloud` indicator (`ComposerRouteIndicator.notice(for:)`,
> drawn by `ComposerNotice`): "Local models make more mistakes, especially
> with tools. Check important info." on local, and "AI can make mistakes.
> Check important info." on cloud or with no route. Not on the empty page or
> in the compact panel (owner's choices, 2026-11-02). See `docs/Chat.md` →
> The composer.

### F35. ✅ Done: Use as much context as the model allows, and compact long chats instead of failing

> **Solved:** Cloud requests are counted realistically and capped at 65,536
> tokens; local models run at 8K, 16K or 32K by memory, with a Context size
> choice under Advanced. Tool loops shrink earlier search results, then answer
> without tools, so a turn no longer fails because results filled the context.
> Long chats are summarized into handoff notes instead of losing turns, in the
> background after a reply at 90%, and by hand with `/compact`. A small ring in
> the composer shows how full the context is. Built in checkpoints CP0–CP5 on
> `feat/f35-context`.


**Plan:** [docs/superpowers/plans/2026-11-03-f35-context-and-compaction.md](docs/superpowers/plans/2026-11-03-f35-context-and-compaction.md)
(checkpoints CP0–CP5, each built by a fresh agent and audited by a fresh
reviewer)

**Problem:** some searches fill the context almost at once, and the reply
ends in an error instead of an answer. Long chats lose their oldest turns
without warning beyond a notice. The goal: every route uses as much of its
model's real context as is sensible, and when a chat or a turn gets near the
limit, Enigma compacts it so the chat carries on instead of ending abruptly.

**Today:**

- Budgets: `ContextBudget` and `ModelContextPolicy` (`Enigma/Chat/ChatContext.swift`).
  `ChatContextPreparer.prepare` keeps the current message and as many complete
  earlier user/assistant pairs as fit, newest first, and drops the rest; the
  only trace is `PreparedConversation.notice` ("N earlier messages were
  omitted…"). Nothing summarizes. If the current message alone doesn't fit, it
  throws `ChatContextError.oversizedPrompt` ("exceed the selected model's input
  budget"), and the request fails. Auto's `.exceedsLocalContext`
  (`AutoRouter.swift`) sends such a turn to cloud when it can.
- Cloud is capped far below the models: every cloud budget has
  `inputLimit: 32_768`, and `CloudContext.inputTokenCount` counts one UTF-8
  byte as one token (its comment says this deliberately overestimates). So a
  cloud request gets roughly 8–10k real tokens of input even on models with
  128k–1M windows (`CloudModelCapabilities`). ChatGPT and Claude Code also
  reserve 8,192 and 16,384 tokens of protocol overhead.
- Local windows are small: catalogue packages run at 8,192
  (`recommendedContextSize`), imported models fall back to 4,096
  (`ModelContextPolicy.localContextWindow`), File Mode clamps to 4,096–16,384
  (`LocalFileRuntime.contextWindow`), and llama-server caps at 32,768
  (`LlamaServerVisionEngine`). The manifest, compatibility and memory estimates
  assume `recommendedContextSize`; a mismatch makes the installed model ask to
  Update (`LocalModelManifest.swift`).
- Within a turn, tool results pile up unchecked. `LocalToolAgent.prepare`
  (`AgentToolLoop.swift`) trims the history once, before the first step
  (counting a byte as a token, tools and system prompt at about four bytes a
  token). `runStreaming` then appends every tool result to `history` with no
  re-check, for up to its step limit. Each native `web_search` call returns up
  to 2,048 tokens of excerpts on local routes and 8,192 on cloud
  (`evidenceTokens` in `ChatViewModel`, `WebSearchLimits.evidenceTokens`).
  On an 8,192-token local model, two or three searches overflow the window,
  llama-server rejects the request, and the turn ends in an error: this is the
  "filled up immediately" case. The cloud loops in `CloudToolCalling.swift`
  (`CloudToolLoop`, up to 12 steps) also prepare once and append results
  unchecked.
- What carries between turns: search excerpts are request-only and are not
  saved with the turn. Earlier messages carry their text, plus attached
  selection contexts while they stay attached (`requestMessages`,
  `ConversationContextPrompt`). So the cross-turn growth is the chat itself
  and attached context; the sudden overflow is within a single turn.

**Wanted (owner decisions, 2026-11-02):**

- **Both local and cloud routes**, compacting the same way.
- **Bigger cloud budgets:** replace the byte-per-token count with a realistic,
  still conservative estimate (for example about 3 bytes a token for text,
  with JSON and role wrappers counted), and raise the 32,768 `inputLimit`
  towards each model's listed window. Keep a cap chosen for latency (Enigma's
  priority) rather than the full 1M; pick the figure in the plan and document
  it. Recheck the ChatGPT and Claude Code overhead reserves against what the
  CLIs actually add.
- **Bigger local windows, chosen automatically (F15 folded in):** Enigma runs
  each local model at the largest of 8K, 16K or 32K that the model's trained
  maximum (a new catalogue field) and this Mac's memory allow, using the KV
  cache estimate `LocalCacheLayout` already makes. It's a runtime override,
  not a package change: pass the size to llama-server's `--ctx-size`, the
  embedded engine and `LocalModel.contextWindow`, and don't let it trip the
  manifest's Update check. Benchmarks are matched by context size
  (`LocalModelSelection`), so `LocalModelAdvisor.record` saves the size
  actually used; a new size gets its own performance check, or its figures
  say they're for the default size. An optional override under
  **Settings → On this Mac → › Advanced** (presets such as Smaller 4K /
  Automatic / Larger 16K / Max 32K, limited by the model and memory) warns
  before applying a size that may not fit.
- **No turn fails because tool results filled the context.** Before every
  tool-loop step (local and cloud), recount the request. When the next step
  won't fit, first shrink this turn's earlier tool results (keep each search
  source's title, site and URL, drop its excerpt text), then, if it still
  won't fit, stop offering tools and ask the model to answer from what it
  already has. Size each `web_search` result to the room left instead of a
  fixed 2,048 / 8,192 tokens.
- **Tiered compaction across turns**, in this order, each only when the one
  before isn't enough:
  1. Shrink bulky carried context on older turns (attached selection text, any
     tool output that is carried) to a short reference.
  2. Summarize older turns with the route's own model into one short summary
     that replaces them in requests; the newest turns stay verbatim.
  3. Drop the oldest turns, as today, only as a last resort.
- **Timing, for latency:** compaction runs in the background after a reply
  finishes, once the chat reaches 90% of the input budget (when the context
  ring below turns red), so it's ready before the next send. If the person sends before it
  finishes, the send waits for it with a "Summarizing earlier messages…"
  status; on failure or timeout, that request falls back to dropping turns.
- **Saved history is unchanged:** the full transcript stays as it is; the
  summary is kept with the chat (in memory only for temporary chats, which
  are never written to disk) and is reused until the next compaction.
- **Visible but quiet:** a small "Earlier messages summarized" line in the
  chat where compaction happened, replacing today's omitted-messages notice in
  that case (the notice stays for the last-resort drop). A `/compact` command
  compacts by hand.
- **Context ring around the character (owner request, 2026-11-02):** a thin
  ring drawn around the Enigma character, open only at its feet, like a
  slightly tall upside-down C (a near-full oval with a small gap at the
  bottom). It fills from one end of the gap, over the character's head, to
  the other end, showing the **exact** share of the current route's input
  budget the chat fills (no rounding to steps): the history the next request
  would send (after any summary), the system prompt and tool definitions, and,
  while a reply runs, this turn's tool results. It uses the same count the
  request does, so the ring and compaction always agree. It replaces a
  separate indicator in the composer.
  - Colour: **green below 70%**, **yellow from 70%**, **red from 90%**, using
    appearance tokens so it reads in light and dark mode. The fill shows the
    amount too, so colour isn't the only signal. The unfilled part of the ring
    is grey.
  - Hovering over or clicking the ring shows how much is **left**, for example
    "28% of context left"; at red it adds that earlier messages will be
    summarized. VoiceOver reads the same. Clicking the character itself still
    pokes it, and dragging still drags it.
  - It sits wherever the character rests during a chat: beside the latest
    reply in the main window, and the input slot in the compact panel. It
    stays in the slot and fades out while the character is dragged, thrown or
    moving between slots, and comes back when it settles. Hidden while there's
    nothing to measure (the empty new-chat page) and in the tour.
  - It drops back after compaction and follows a change of route or model
    (the budget changes). Changes animate briefly and respect Reduce Motion.
- The current message alone can still be too big (for example a huge paste);
  that keeps today's error and Auto's cloud fallback.

**Files:**

- Change: `Enigma/Chat/ChatContext.swift` (estimates, budgets, compaction
  tiers), `Enigma/Chat/AgentToolLoop.swift` and
  `Enigma/Cloud/CloudToolCalling.swift` (per-step budget), `ChatViewModel`
  (evidence sizing, background compaction, the summary per session),
  `Enigma/Cloud/CloudModelCapabilities.swift`, the local context plumbing
  (`LocalModelEngine.swift`, `LlamaCPPModelEngine.swift`,
  `LlamaServerVisionEngine.swift`, `LocalFileInference.swift`,
  `LocalModelManifest.swift`, `LocalModelAdvisor.swift`,
  `LocalMultimodalProfile.swift`), the catalogue (trained maximum), the slash
  command list for `/compact`, the message list for the marker, and the character's
  slot views (`EnigmaCharacterStage.swift`, the reply and compact-panel
  slots, fed from `AppShellView`) for the ring.
- Leave alone: the saved transcript format beyond adding the summary,
  `recommendedContextSize` in packages, and the Codex / Claude Code CLIs' own
  context handling.

**Tests:** `ChatContextTests` for the new estimates, the raised cloud caps and
the tier order (shrink, then summarize, then drop). Tool-loop tests (local and
cloud, alongside `CloudToolStreamingTests`) where repeated searches would
overflow: earlier results shrink, then the model answers without tools, and
the turn never errors. Background compaction: runs past the threshold, a send
waits for it, failure falls back to dropping, temporary chats keep the summary
in memory only. Local window choice in `LocalModelEstimateTests` /
`LocalModelSelectionTests` (memory and trained maximum limit it; the manifest
doesn't ask to Update). `/compact` and the marker in the main-window tests.
The ring in `EnigmaMainWindowTests` / `EnigmaConversationTests`: its fill is
the prepared request's exact fraction, it is green below 70%, yellow at 70%
and red at 90% (check the boundaries), hover and click show the share left,
a click on the character still pokes it, it hides on the empty page and
while the character is away from its slot, and it drops after compaction and
changes with the route.

**Docs:** `docs/Chat.md` → Context budgets (rewrite, including the context
ring, with a screenshot), `docs/Web-Search.md`
(per-call evidence sizing), `docs/Slash-Commands.md` (`/compact`),
`docs/Local-Model-Selection.md` (automatic window and the Advanced override).

**Depends on / blocks:** none; F13's custom instructions (counted in the
budget) and B21's compaction after a model switch build on it.

**Out of scope:** viewing or editing the summary, `/compact` with a focus
argument, and windows above 32K on local models.

### F36. ✅ Done: Animated weather card for weather answers

> **Solved:** Weather answers show the flat-sky card above the reply (now, one
> day, or several days; times with AM and PM), built from the real forecast,
> with `get_weather` taking optional dates. While the latest reply has a card
> the character wears the weather's costume, changing in a puff of smoke with a
> hop. The tour's weather stop shows an example card. See `docs/Web-Search.md`
> and `docs/Chat.md`.

**Design:** [docs/design/f36-weather-card/README.md](docs/design/f36-weather-card/README.md)
(approved 2026-11-03: flat sky, split card, weather costumes; renders in Paper
and Ink, reference SwiftUI). It decides the look; where it differs from the
list below, the design wins.

**Problem:** a weather answer is only text: the model reads Open-Meteo's
numbers and types them out. The owner wants a fun, styled card that shows the
weather at a glance, with the model's description right under it.

**Today:**

- Capable models call `get_weather(place?)` (`WeatherTool` in
  `Enigma/Search/PlacesAndWeatherTools.swift`), which asks first, fetches
  Open-Meteo through `OpenMeteoWeather` (`Enigma/Search/WeatherLookup.swift`)
  and returns `WeatherLookup.report` as JSON text: now (temperature, feels
  like, conditions, humidity, wind, precipitation), the next 24 hours and the
  next 7 days. The forecast (`WeatherForecast`) has weather codes, highs and
  lows, rain chance and amount, sunrise and sunset, UV and wind per day, and
  codes, temperature and rain chance per hour. It doesn't request `is_day`.
  `WeatherLookup.description(forCode:)` turns a code into words.
- Models without native tools take the weather route from their wording
  (`OnDeviceSearch`, around `weather.forecast(at:)`), which builds
  `WeatherLookup.excerpt` for the prompt. Time words such as "tomorrow" and
  "this weekend" are recognised in `LocationService.swift`, but only to find
  the place.
- The pattern to follow: the map card. `find_places` results reach the reply
  as `ChatMessage.mapPlaces` (`ChatDomain.swift`), session-only and never
  saved (`attachReplyPlaces` in `ChatViewModel`). `EnigmaReplyView`
  (`EnigmaMessageList.swift`) draws `MapCardView` under the reply text once
  the reply finishes (`ConversationTranscript.Reply.mapPins`).

**Wanted (owner decisions, 2026-11-02):**

- **A fixed card, filled by Enigma:** the card is a SwiftUI view in the app;
  the model never draws, writes or describes card markup. Its numbers come
  straight from the Open-Meteo forecast the lookup returned, never from text
  the model writes, so it can't show a made-up temperature.
- **The model only chooses the days:** `get_weather` gets an optional date
  range (ISO dates within the 7-day forecast; the exact argument shape is
  for the plan), so "this weekend" shows Saturday and Sunday and "this week"
  shows 7 days. Without it, the card shows today. On the wording route, the
  same range comes from the question's time words ("tomorrow", "this
  weekend", "this week", weekday names), reusing `LocationService`'s list. A
  new argument changes the tool definitions, so check the F32 warm-up still
  holds.
- **Two layouts:**
  - *One day:* place name, the large current temperature, the condition,
    high and low, feels like, rain chance and wind, plus a small **hourly
    strip** for the next few hours (time, icon, temperature, rain chance).
    For a future single day (tomorrow, Friday) it shows that day's high, low
    and rain chance instead of "now".
  - *Several days:* one column per day (weekday, icon, high and low, rain
    chance), in a row that fits the reply's width; 7 days fit the compact
    panel's width without scrolling.
- **Illustrated sky:** the card's background follows the condition and time
  of day: blue by day, warm at sunrise and sunset, dark with stars at night,
  grey for overcast and rain, pale for snow, dark for storms. Night comes
  from `is_day` (add it to the current and hourly request) or the day's
  sunrise and sunset. A multi-day card takes its sky from the first day,
  each column with its own icon.
- **Mildly animated, never busy:** clouds drift slowly, rain or snow falls
  gently, the sun turns slowly, stars twinkle, lightning flickers rarely.
  Slow loops that stay cheap (low frame rate, paused when the card is off
  screen or the window isn't visible). Reduce Motion shows a still card.
- **The description sits right under the card:** the reply's text follows
  the card. The tool result tells the model the card already shows the
  numbers, so it writes a short, friendly description (what it's like, what
  to bring or plan for) instead of reciting every figure.
- **Card shows at once:** it appears as soon as the weather data arrives,
  and the description streams in under it, unlike the map card, which waits
  for the finished reply.
- **One card per place:** each successful lookup gets its own card, stacked,
  each titled with its place ("Lisbon or Porto this weekend?" shows two). A
  lookup that fails or falls back to a web search shows no card.
- **Session-only, like the map card:** the cards aren't saved; a chat
  reopened from Recents shows the text only.
- **The character reacts:** while a weather card is showing on the latest
  reply, the Enigma character briefly wears something that fits: an umbrella
  in rain, sunglasses in sun, a scarf in snow. New drawings in the character
  renderer, sharing whatever costume mechanism F10's ghost uses.
- Units follow the forecast's units (`MeasurementUnits`). VoiceOver reads the
  card as one summary ("Lisbon, 18 degrees, partly cloudy, high 21, low 14").
  Light and dark mode use appearance tokens for the text and frame; the sky
  keeps its own colours.

**Files:**

- Add: a weather card view (one-day and multi-day layouts, the sky and its
  animation) beside `Enigma/Chat/MapCard.swift`.
- Change: `WeatherLookup.swift` (`is_day`, a card model built from
  `WeatherForecast`), `PlacesAndWeatherTools.swift` (the date range, and
  handing the forecast to the card), `OnDeviceSearch.swift` (the wording
  route's card), `ChatDomain.swift` (a session-only field for the cards),
  `ChatViewModel` (attach cards as soon as they arrive),
  `EnigmaMessageList.swift` and `EnigmaConversationLogic.swift` (card above
  the reply text), and the character renderer for the costumes.
- Leave alone: the saved chat format, the map card, and the ask-first
  permission for weather lookups.

**Tests:** the card model from fixture forecasts: day, night, rain, snow,
storm, and the date range (today, tomorrow, weekend, week, a range past the
forecast). `get_weather` with and without the range, and the wording route
picking days from "tomorrow" and "this weekend". The reply shows the card
above the text as soon as data arrives, one card per place, none when the
lookup fails, and none after reopening from Recents. Reduce Motion stills the
card. The character's costume follows the condition.

**Docs:** `docs/Web-Search.md` → Places and weather (the card, with
screenshots of one day and several days), and `docs/Chat.md` where the map
card is described.

**Depends on / blocks:** after F29 (done). Shares the costume drawing work
with F10.

**Out of scope:** clicking the card to open a weather site or app, weather
alerts, radar or maps, more than Open-Meteo's 7 days, and saving cards with
the chat.

### F34. ✅ Done: Free cloud models: Gemini's free tier and Apple's cloud model

> **Solved:** A **Free models** provider pools Gemini's free tier on the
> user's own key, with a guided key in Settings → Cloud and welcome setup.
> When a model hits its daily limit Enigma moves to the next one and says so;
> when all are out it answers on the local model. Auto uses free Gemini only
> with **Auto may use free Gemini models** on. Merged in leow427/Enigma#27,
> released in 0.13.1. Deferred: Apple's model on Private Cloud Compute (and
> the macOS 26 note) waits for the entitlement, and a real 429 `retryDelay`
> hasn't been seen yet. See `docs/Free-Models.md`.

**Plan:** [2026-10-31-f34-free-models.md](docs/superpowers/plans/2026-10-31-f34-free-models.md).
**Spec:** [2026-10-31-f34-free-models-design.md](docs/superpowers/specs/2026-10-31-f34-free-models-design.md).

**Today:** every cloud route needs a ChatGPT or Claude plan or a paid API key
(`CloudProviderID`, `CloudSettingsModel`). A user with none of them only has the
local model.

**Wanted:**

- A **Free models** provider (`CloudProviderID.free`) that pools Gemini's free
  tier (the user's own key) and Apple's model on Private Cloud Compute, ranked
  by capability (`FreeModelCatalog.ranked`).
- When a model hits its daily limit, the same request retries on the next
  ranked model, the switch is saved, and a notice says so. A per-minute limit
  retries once without saving. No retry once text has streamed.
- When every free model is out, requests answer on the local model with a
  notice; never on a paid or subscription route.
- Auto uses free Gemini models only with **Auto may use free Gemini models**
  on (off by default). Apple's model is allowed in Auto.
- Guided Gemini key in Settings and welcome setup; macOS 26 users see that
  macOS 27 adds Apple's free model.

**Files:** `Enigma/Cloud/FreeModels.swift`, `FreeModelPool.swift`,
`CloudDomain.swift`, `CloudSettingsModel.swift`, `CloudModelCapabilities.swift`,
`Enigma/Chat/AssistantActivity.swift`, `Enigma/App/AppShellView.swift`; later
`ApplePrivateCloudClient.swift`.

**Tests:** `FreeModelsTests`.

**Docs:** new `docs/Free-Models.md`; `docs/Cloud-Model-Selection.md`,
`docs/Welcome-and-Settings.md`.

**Depends on / blocks:** the Settings and welcome rows wait for F14. Apple's
model waits for the `com.apple.developer.private-cloud-compute` entitlement
(owner applies). The live check needs a free Gemini key.

**Out of scope:** 9router; OpenRouter sign-in (a later item if Apple and
Gemini aren't enough); paid models in the pool.

### F33. ✅ Done: Show "Update available" on the menu bar icon and quietly in the app

> **Solved:** while `AppUpdater.pendingUpdate` is set, the menu bar icon
> carries a dot drawn into its template image, with the tooltip and VoiceOver
> label "Enigma, update available", and the main window's top bar shows a
> quiet **Update available** (secondary text, accent dot), beside the sidebar
> too, that calls `performPendingUpdate`. Main window only (the default); the
> daily check is unchanged. See `docs/Updates.md` → What users see.

**Today:** Enigma already checks for updates once a day through Sparkle
(`SUScheduledCheckInterval` 86400 in `Info.plist`). Daily is Sparkle's default
and the usual interval for Mac apps, so keep it. A found update only shows in
the status item's menu (`MenuBarController`): **Restart to Update to X** once
it has downloaded, or **Update to X Available…** when Sparkle left it to
Enigma, both from `AppUpdater.pendingUpdate`. The menu bar icon itself looks
the same either way, and nothing inside the app says an update is waiting, so
it goes unnoticed until the user happens to open the menu. See
`docs/Updates.md`.

**Wanted:**

- Keep the daily check, plus Sparkle's check at launch when a day has passed.
  Don't check more often.
- While `pendingUpdate` is set, the menu bar icon carries a small badge (for
  example a dot drawn into the template image, so it still follows the menu
  bar's light and dark appearance). Its tooltip and VoiceOver label say
  "Enigma, update available". The badge goes when `pendingUpdate` clears.
- In the app, a quiet **Update available** item, quieter than the
  What's new? button: small secondary text, perhaps with a dot, in
  `EnigmaTopBar`'s top-right slot (`EnigmaSidebar.swift`), which then shows
  even with the sidebar visible (`EnigmaTopBar.isShown`). Clicking it does
  what the menu item does (`AppUpdater.performPendingUpdate`). Owner to
  confirm the spot and whether the compact panel shows it too (default: main
  window only).
- No alerts, sounds or notifications beyond what Sparkle already shows.

**Tests:** `AppUpdaterTests` for the badge and label following
`pendingUpdate`. Add a main-window test that the item shows only with a
pending update and calls `performPendingUpdate`. Update `docs/Updates.md` →
What users see, with a screenshot.

### F38. ✅ Done: Short AI-written chat titles, like other chat apps

> **Solved:** after a chat's first reply, its own model and provider write a
> 2–6 word title from the first question and the start of the reply, which
> replaces the 48-character one in Recents; the 48-character title stays on
> failure, cancellation or unusable output. It runs after the reply, a new send
> cancels it, and temporary chats aren't titled. Owner defaults taken: cloud
> chats spend the tiny extra request, and a title is used only if it's 1–8
> words and at most 48 characters. The 24-token cap and temperature 0 apply
> on the embedded local engine; the local server and cloud routes keep their
> own defaults and stop reading after 200 characters (owner's choice,
> 2026-11-03). See `docs/Chat.md` → Chat history.

**Today:** A chat's title is the first 48 characters of its first message
(`ChatSession.title(for:)` in `Enigma/Chat/ChatDomain.swift`, set in
`ChatSession.append` while the title is still "New Chat", and again in
`ChatViewModel.openTemporaryChatInWindow` for panel chats moved to the
window). Recents (`ChatHistoryList`, `EnigmaSidebar`) shows it as is, so long
or rambling first prompts make cut-off, unhelpful titles. Documented in
`docs/Chat.md` → Chat history.

**Wanted:**

- After the first reply of a chat finishes, the chat's own model writes a very
  short title (about 2–6 words, no quotes or trailing punctuation) summing up
  what the chat is about, e.g. "Fix Swift build error", "Weekend trip to
  Lisbon". It replaces the 48-character title in Recents.
- The 48-character title stays as the instant placeholder and the fallback
  when the title call fails, is cancelled, returns nothing usable, or the
  model is unavailable. A chat is titled once; later turns don't retitle it.
- Latency first: the title call runs only after the reply has finished
  (`finishGeneration`) and never delays, blocks or queues ahead of the user's
  next message; a new send cancels a title call still in flight.
- Privacy: the title is made by the same model and provider the chat already
  uses, from the first question (and at most the start of the first reply),
  so nothing goes anywhere the chat hasn't. No extra provider, no extra
  history kept. Private/temporary selection chats ("Keep selection chats
  private") are never titled this way, since they're never saved.
- Reuse the one-shot completion pattern already used for search helpers
  (`LocalModelSearchAssistant.complete(_:maximumTokens:)` in
  `ChatViewModel.swift`; `SearchModelAssistant`), with a small token cap
  and temperature 0, rather than a new pipeline. Cloud routes need the same
  one-shot call through their existing transport.
- Owner to confirm: whether cloud chats spend an extra (tiny) request on the
  title (default: yes, same provider), and whether very small local models
  that write poor titles should keep the 48-character title (default: use
  the model's title only if it passes the clean-up check: 1–8 words, ≤ 48
  characters).

**Tests:** `ChatSession` tests for the placeholder and that a generated title
replaces only the auto title once. `ChatViewModel` tests with a stub
model: title set after the first reply, fallback on failure or empty output,
cancelled by a new send, never requested for private selection chats, and the
clean-up (quotes, punctuation, length) of model output. Update
`docs/Chat.md` → Chat history.

### F3. ✅ Done: Regenerate the latest reply

**Today:** a finished reply's meta line (`ReplyMetaLine.text` in
`EnigmaConversationLogic.swift`, drawn by `EnigmaReplyView` in
`EnigmaMessageList.swift`) has only F1's **Copy reply** icon
(`ChatCopyButton`, dimmed until hover). Nothing can be retried. There is no
single send path to replay: `submitDraft` (`AppShellView.swift`) asks
`ComposerSubmission.plan` for `.files`, `.messages`, `.captureScreen`,
`.screenAttachment` or `.chat`, and a `.chat` goes to `submit` (local),
`submitCloud`, `submitCloudWithSearch` or `submitAuto` by
`shell.selectedMode`. A local vision model's turn goes through
`submitScreen(attachment: nil)`. Each path builds its history as
`requestMessages + [contextualMessage(prompt)]`, and `ChatContextPreparer.prepare`
leaves out turns whose reply is empty.

A turn "takes" at different points per route: plain cloud (`submitCloud`)
adds the user message and an empty reply before any network call; local text
and cloud with search add them after preparing and searching; vision adds them
at the first token. `finishGeneration` leaves a failed reply empty.

A saved `ChatMessage` keeps only `id`, `role`, `content`, `searchSources`,
`createdAt` and `attachments` (its `CodingKeys`). `activity`, `origin`,
`extendedThinking` (/think), `contexts`, `selectionResponseMode`,
`selectionDraft` and `imagePreview` are in memory only. `/edit` and
`/translate` prefixes stay in the saved text; `/search` and `/messages` are
stripped. Whether a turn searched shows only in its reply's `searchSources`.

**Wanted:**

- A retry icon ("Regenerate reply") beside **Copy reply** on the latest reply
  only, in the same style: dimmed at rest, brighter on hover, reachable with
  Tab and VoiceOver. It gets a new answer to the same question.
- Plain retry only for now. Choosing another route or model comes later.
- Off while `localChat.isBusy` or while F2's queue has messages, and when the
  current route can't send (`canSubmit`).
- Eligible turns: a plain `.chat` turn in Local, Cloud or Auto, with or
  without `/search` or `/think`. Hidden for Files turns (the user message has
  `attachments`), `/messages`, Screen turns (`imagePreview` or a screen
  decision) and selection `/edit` or `/translate` turns (`contexts` or a
  selection revision). Mark each user message with an in-memory turn kind.
  After a relaunch, show it only for turns with no attachments and no `/edit`
  or `/translate` prefix; `/think` isn't saved, so it can't be repeated then.
- It replays the same text and the same `/think` choice (`extendedThinking`).
  It runs search again only if the original turn searched (its reply has
  `searchSources`), so sources are fresh, and never adds a search the original
  didn't have. It runs on the current route; Auto routes again.
- The old reply stays, in the chat and on disk, until the new reply's first
  token, on every route. A failure, or Stop before that token, puts the old
  reply back unchanged and shows the error in the status line as today. After
  the first token it behaves like any reply.
- On success the old reply is discarded. Keeping versions ("2 / 3") is F9's
  optional later step.
- Works with history saving and temporary chats; a temporary chat still
  writes nothing (`persistSessions` skips it).
- No keyboard shortcut, and nothing in the compact panel (its chats are
  selection turns).
- One truncate-and-resend path for F3 and F9:
  `ChatViewModel.resend(fromUserMessage:text:)`. It marks a pending
  truncation at that user message and hides the later messages in
  `presentationMessages` (like `pendingUserMessage`), builds the history from
  the messages before it, and runs the normal route. At the first token it
  removes the old messages; on failure or Stop before then it clears the
  mark. `text: nil` regenerates; new text is F9's edit. Truncating also drops
  the removed messages' `selectionRevisions` entries and their
  `shell.expandedActivities` ids.
- Actions a reply took (File Mode edits, sent iMessages) aren't undone. Those
  turns aren't eligible yet, so that copy waits until they are.

**Files:**

- Change `Enigma/Chat/ChatViewModel.swift`: `resend`, the
  pending-truncation state, and a history parameter for `submit`,
  `submitCloud`, `submitCloudWithSearch`, `submitAuto` and `submitScreen`;
  each first-token point commits the truncation.
- Change `Enigma/Chat/ChatDomain.swift`: an in-memory turn kind on
  `ChatMessage`, kept out of `CodingKeys`.
- Change `Enigma/Chat/EnigmaConversationLogic.swift`: `Reply.canRegenerate`;
  the eligibility rule lives here as plain logic.
- Change `Enigma/Chat/EnigmaMessageList.swift`: the retry icon beside
  `ChatCopyButton`, passed in as a closure.
- Change `Enigma/App/AppShellView.swift`: own the action; drop the removed
  `expandedActivities` ids and `selectionRevisions`.
- Don't touch: `ChatSessionStore`'s on-disk format, or File Mode and Messages
  execution.

**Tests:**

- `EnigmaConversationTests` (beside
  `testMetaLineSaysWhichModelWhereItRanAndWhen`): eligibility per turn kind;
  the icon is on the latest reply only, and off while responding or queued.
- `RequestLifecycleTests` (beside
  `testCurrentCloudFailureKeepsPartialOutputAndReleasesOwnership`), with fake
  engines and providers: the old reply is kept on failure, on Stop before the
  first token, and on a plain-cloud offline error; it is replaced after the
  first token; search reruns only when the original searched; `/think` is
  kept; `selectionRevisions` are dropped.
- `ChatPersistenceTests` (beside
  `testImagePreviewIsExcludedFromEncodedMessages`): the turn kind isn't
  encoded; a temporary chat writes nothing; the saved file only changes after
  the first token.
- One hosted UI test: the icon shows on the latest reply only.

**Docs:** `docs/Chat.md` → a new "Regenerating a reply" section after
"Streaming, scrolling and thinking", plus "Request lifecycle" and "History";
`docs/Web-Search.md` → one line on search rerunning.

**Depends on / blocks:** builds on F1's meta-line icon. Blocks F9, which
reuses `resend`. Off while F2's queue has messages.

**Out of scope:** regenerating Files, Messages, Screen or selection turns;
earlier replies; versions or branches; choosing a route or model; a keyboard
shortcut.

### F4. ✅ Done: Drag and drop files, and paste images

**Today:** there is no drop or paste handling anywhere (no `onDrop`,
`dropDestination`, `registerForDraggedTypes`, `performDragOperation` or
`paste(` overrides). Files arrive only through Attach (⇧⌘A):
`activateFileMode` (`AppShellView.swift`) calls
`FileModeCoordinator.activate(from:)`, which takes `picker.pick()`'s URLs,
runs `WorkspaceAttachment.select(_:)` on each (file URL check, realpath,
regular file or folder, security-scoped bookmark), dedupes them, applies
`WorkspaceSelection.normalized` and checks the 16-item
`WorkspaceSelection.attachmentLimit`. The 2 MiB limit
(`WorkspaceAccess.fileLimit`) isn't checked when attaching; it applies when a
file is read. Access (Read Only or Read & Edit) comes from the route
(`AppShellView.fileAccess`).

Attaching files removes a screenshot (`screen.removeAttachment()`), but
capturing while files are attached doesn't remove them; that conflict only
shows at Send (`.fileConflict` in `ComposerSubmission`). Images come only from
capture: `ScreenComposerCoordinator.capture()` builds a
`ScreenAttachment(image:source:)` with `.screenRegion` or `.fullDesktop`, then
runs OCR through `recognize(_:)` (3 s cap). `ScreenImagePreprocessor.prepare`
already caps the longest edge at 1,568 px. The composer field is
`SlashCommandTextView`, a plain-text `NSTextView` (`isRichText = false`) with
no drag or paste overrides, so AppKit's defaults apply (a Finder drop likely
inserts the path as text; confirm). The app isn't sandboxed but runs with the
hardened runtime.

**Wanted:**

- Drop files or folders on the main window, the compact panel or the
  composer field to attach them, as Attach does: the same 16-item cap, dedupe
  and normalizing, access from the route, and the 2 MiB limit still applied
  at read time. Dropped URLs go through `WorkspaceAttachment.select`, so
  grants and bookmarks match the picker's.
- Drop an image file, or paste image data (⌘V), to attach it like a
  screenshot, with the same OCR (run locally first), vision-model and cloud
  upload consent rules.
- Rules for what goes where:
  - Image files go to the image attachment, other files to File Mode.
  - A drop of images mixed with other files sends everything to File Mode,
    with a short note that the images went there as files (attaching files
    already clears a screenshot).
  - One image at a time: a new one replaces the old, as Retake does.
  - A Finder file URL follows the drop rules; pasted image data (PNG, TIFF)
    attaches as an image; plain text, including text that is a path, pastes
    as text. Typed text never grants file access.
  - Accept what `NSImage` or ImageIO decodes (HEIC; a GIF uses its first
    frame). PDFs go to File Mode. Refuse images over about 50 MB before
    decoding.
- Drops and image paste are refused while `localChat.isBusy`, `screen.isBusy`,
  `files.isWorking` or `files.isPicking`, matching `isAttachDisabled`. F2 can
  revisit this.
- A drop highlight from existing styles: the composer box's accent border
  (the focus border in `EnigmaComposer.swift`), nothing new.
- Labels that assume two sources say the right thing for an attached image,
  and the card hides **Retake** for it.

**Files:**

- Change `Enigma/Files/FileModeCoordinator.swift`: pull the URL handling out
  of `activate(from:)` into `attach(_ urls: [URL]) throws`; the picker and
  drops both call it.
- Change `Enigma/App/SlashCommandComposer.swift`: `SlashCommandTextView`
  overrides for drag types, `performDragOperation`, `readablePasteboardTypes`
  and `paste(_:)`, reporting files and images through callbacks. A SwiftUI
  `.onDrop` won't get drops over the field, so handle them here.
- Change `Enigma/Screen/ScreenAttachment.swift`: a new `Source` case
  (`.attachedImage`) with its `label` and `captureScope`; `mimeType` is
  hard-coded `"image/png"` today.
- Change `Enigma/Screen/ScreenComposerCoordinator.swift`: `attach(image:)`,
  sharing `capture()`'s OCR step.
- Change `Enigma/Screen/ScreenCards.swift`: the "Captured …" accessibility
  label, the source label, the consent preview label and Retake.
- Change `Enigma/Screen/ScreenSettings.swift`: `savedPermissionExplanation`
  says "region and full-desktop screenshots"; it would call a pasted image a
  "selected region".
- Change `Enigma/App/AppShellView.swift`, `EnigmaComposer.swift` and
  `EnigmaCompactPanel.swift`: wire both composers, and add `.onDrop` on the
  window and panel surfaces outside the field. The compact panel stays up
  while dragging from Finder (`hidesOnDeactivate = false`).
- Don't touch: bookmark and realpath validation, `ScreenRoutingPolicy.decide`,
  the consent sheet, or session-only previews (`makeMessagePreview`).

**Tests:**

- `WorkspaceTests` and `FileModeUITests` (beside
  `testMoreThanSixteenAttachmentsShowTheLimitAndKeepTheSelection`):
  `attach(_:)` keeps the cap, dedupe, a folder covering a file, and rejects
  non-file URLs; the picker still works through it.
- Pure tests for the drop split: images only, files only, mixed, two images.
- `ScreenCaptureTests` (beside
  `testRemovingAttachmentDuringOCRDiscardsLateResultAndAutomaticSubmission`):
  `attach(image:)` OCR status with a fake `ScreenOCRReading`; replace;
  oversized image refused.
- `ScreenViewTests` (beside
  `testRealComposerConsentNamesCaptureAndProviderAndDenialKeepsDraft`): the
  attached-image labels, no Retake, consent naming it correctly.
- A hosted test pasting image data and a path string into
  `SlashCommandTextView`.

**Docs:** `docs/File-Mode.md` → "Attach files or a folder" and "Limitations";
`docs/Screen-Skill.md` → "Using it", "Text or image" and "Limitations".

**Depends on / blocks:** interacts with F2 (drops are refused while busy for
now).

**Out of scope:** more than one image, rendering PDFs as images, and drag out
of the chat.

### F39. ✅ Done: Save answers as files, without attaching a folder

**Spec:** [docs/superpowers/specs/2026-11-04-f39-save-files-design.md](docs/superpowers/specs/2026-11-04-f39-save-files-design.md)
(draft, for the owner to review)

**Today:** a file reaches the Mac only through File Mode, which needs an
attached file or folder first (`FileModeCoordinator.activate(from:)`). A code
block has only **Copy code** (`ChatMarkdownView`) and a reply only **Copy
reply** (`EnigmaMessageList`, `ChatCopy`). Capable models get F32's
`AssistantToolbox` (search, places, weather, Messages, selection) from
`NativeToolPlan.make`, with no way to save. File Mode's `create_file`
(`AgentFileTools`) writes UTF-8 or plain-text RTF only, and
`WorkspaceWriteClassifier.classify` calls a new source file protected, so
Local mode raises **Use Codex** for it. After sending, a chat forgets its
attached folder: `consumeSelection` clears it and `MessageAttachment` keeps
only names.

**Wanted (owner, 2026-11-04):**

- **Save buttons for every model:** a Save icon beside **Copy code** that
  saves the block at once, and a Save icon beside **Copy reply** with a menu:
  Word Document, PDF, Markdown, Plain Text.
- **A `save_file` tool for capable models** (F32), offered on every flagged
  turn, called only when the user asks for a file. It saves without asking,
  then shows a card. No chips.
- **Where files go:** the chat's latest folder attached with Read & Edit;
  otherwise `~/Documents/Enigma`, with the folder changeable in **Settings →
  Files**. No macOS or Codex prompt unless one is unavoidable; when it would
  be (only files attached, a Read Only folder, a missing folder), files go to
  Enigma's folder instead and the card says so. Inside a project folder,
  `save_file` asks only for a hidden, agent-instruction, secret-like or config
  path.
- **Never overwrite**, except Enigma's own earlier save of the same name in
  the same chat that nobody has changed since. Every save can be undone.
- **Types:** code and other text formats (a full language map and extension
  list), RTF, Word and PDF, made with Apple's frameworks. Anything Enigma
  doesn't recognize saves as Markdown; in an attached project folder, other
  text extensions are kept as written.
- **File Mode:** a new file is safe unless its path is hidden, an agent
  instruction file, secret-like or config, so creating code in an attached
  folder no longer asks; `create_file` makes `.docx` and `.pdf` too.
- A card per saved file: **Saved ‹name›**, where it went, **Open**, **Show in
  Finder**, **Undo**.

**Files:** new `Enigma/Files/SaveService.swift`, `SaveTools.swift`,
`SaveDocumentRenderer.swift`, `SaveCards.swift` and the type and naming code;
changes to `WorkspaceService.swift` (`saveData` mutation, new-file
classification), `WorkspaceWritePolicy.swift`, `WorkspaceDocument.swift`,
`AgentFileTools.swift`, `AssistantToolbox.swift`, `AssistantActivity.swift`,
`ChatDomain.swift` (`saveFolders`), `ChatMarkdownView.swift`,
`EnigmaMessageList.swift`, `SettingsPages.swift`, `ChatViewModel.swift`
and `Info.plist`. The spec lists what each change does.

**Tests:** new `SaveFileTypeTests`, `SaveNamingTests`, `SaveServiceTests`,
`SaveDocumentRendererTests` and `SaveDestinationTests`, plus additions to
`WorkspaceWritePolicyTests`, `FileAgentTests`, `NativeToolPlanTests`,
`NativeToolsTests`, `ChatPersistenceTests` and a hosted UI test (spec,
Testing).

**Docs:** new `docs/Saving-Files.md` in `docs/README.md`; `File-Mode.md`,
`Chat.md`, `Slash-Commands.md`, `Welcome-and-Settings.md`.

**Depends on / blocks:** no dependency. Best after F4, since both change
`FileModeCoordinator`'s attach code; dropped folders then work as save
folders with nothing extra. Built in three checkpoints (spec, Delivery).

**Out of scope:** Excel, PowerPoint, Keynote, Numbers, Pages and images;
saving anywhere other than Enigma's folder or an attached folder; a save
panel per save; a chip for small models; dragging out of the chat.

### F5. ✅ Done: One shared system prompt: Enigma, a friendly personal assistant

> **Solved:** every route starts with `EnigmaPrompt.base` (`ChatContext.swift`),
> whichever model answers, and tools, File Mode, Codex, Claude Code and `/think`
> add their rules after it. The four hard-coded identities are gone. Rewritten
> on 2026-12-24 for the app as it is now, so it differs from the plan below:
> the prompt says the model can be local or cloud and that the app shows which
> under each reply, never promises that a chat is private, and drops two old
> rules that contradicted newer tools (ask for a city, write edits in the
> reply). Helper requests and the performance check send it too, as they sent
> the old text. Replies are usually a short paragraph or two (owner). See
> `docs/Chat.md` → Presentation.

**Today:** `ChatResponseStyle.instructions` (`ChatContext.swift`) is a
`static let` with three paragraphs (length, location and weather, Markdown)
and no name. The transport layer adds it, so every request through a client
gets it:

- Every local model (llama-server): `LocalMultimodalClient.makeRequest` sends it
  as a `system` message.
- Local agent and File Mode runs: `LocalToolAgent.run` (`AgentToolLoop.swift`)
  and `LocalFileAgent.run` (`AgentFileTools.swift`) send it plus the tool
  rules; with `/think`, `ThinkCommand.guidance` goes in front of it.
- API clients: OpenAI `instructions` and Anthropic `system`
  (`CloudProviderClients.swift`), Gemini `systemInstruction`
  (`GeminiContentClient.swift`), and `CloudToolLoop.systemPrompt(_:)`
  (`CloudToolCalling.swift`).

Four places hard-code their own identity instead:

- `ClaudeCodeRuntime.systemPrompt` (`ClaudeCodeSubscriptionClient.swift`), a
  `static let` passed with `--system-prompt`, which replaces Claude Code's own
  prompt: "You are Enigma, a helpful general-purpose assistant. Answer clearly
  and concisely."
- `ClaudeCodeToolMode.systemPrompt(_:)` and `CodexToolMode`'s
  `baseInstructions` (`CloudToolCalling.swift`): "You are Enigma, a helpful
  general-purpose assistant."
- `CodexSubscriptionClient.threadParameters(model:)`: the same line in
  `baseInstructions`, with chat rules in `developerInstructions`.
- `CodexFileMode.threadParameters`: "You are Enigma, a helpful assistant for
  file analysis and editing."

The same clients also carry helper prompts, which get the style text too: the
web-search query writer (`ScreenPromptContext.queryPrompt`), the `/edit`
recovery (`SelectionRevisionResponse.recoveryInstructions`) and the
performance benchmark (`LlamaServerVisionEngine.benchmark`). Chat titles use no model (the first 48
characters, `ChatDomain.swift`). `MessagesTools.instructions` has no identity
line and stays as it is.

**Wanted:**

- Every chat route introduces itself the same way: "You are Enigma, a
  friendly, general personal assistant: concise, yet always useful." (about
  20 tokens, under 0.5% of a 4,096-token context; local token counts already
  include the system text, so trimming stays correct).
- One function builds the chat prompt, for example
  `ChatResponseStyle.systemPrompt(additions: String? = nil) -> String`, in
  this order: identity, response style, route additions (text-only chat, tool
  or file rules), then F13's user text later. A function, not a constant, so
  F13 can add text at run time.
- `/think` guidance comes after the identity line, not before it.
- Claude Code (`--system-prompt`) and Codex (`baseInstructions`) both use the
  function; Codex keeps its route rules in `developerInstructions`. The four
  hard-coded lines go, and `ClaudeCodeRuntime.systemPrompt` becomes a
  function.
- The prompt doesn't mention the date, the Mac, local versus cloud, or which
  model is answering (location is already added per request when needed).
- It calls itself Enigma. Asked "are you ChatGPT?", it answers honestly that
  Enigma is answering with that provider's model, rather than denying it.
- Helper prompts don't get the identity line or F13's text: the query writer,
  the `/edit` recovery and both benchmarks keep exactly what they send today,
  so their output stays exact and benchmark results stay comparable. Since the
  prompt is added in the transport today, let the request say which it is
  (for example by carrying its system text) rather than adding it blindly.
- Small local models still follow the length and Markdown guidance: check by
  hand with one small catalogue model.

**Files:**

- Change `Enigma/Chat/ChatContext.swift`: the identity line and
  `systemPrompt(additions:)`.
- Change `Enigma/LocalInference/LocalMultimodalClient.swift` and `LlamaServerVisionEngine.swift`: chat uses
  the function; benchmarks unchanged.
- Change `Enigma/LocalInference/AgentToolLoop.swift` and
  `Enigma/Files/AgentFileTools.swift`: use the function, `/think` after the
  identity.
- Change `Enigma/Cloud/CloudProviderClients.swift`, `GeminiContentClient.swift`
  and `CloudToolCalling.swift`: use the function; drop the tool modes'
  identity lines.
- Change `Enigma/Cloud/ClaudeCodeSubscriptionClient.swift`,
  `CodexSubscriptionClient.swift` and `CodexFileMode.swift`: drop the
  hard-coded lines.
- Don't touch: per-message context text (`ConversationContextPrompt`,
  translation and selection instructions, `ScreenPromptContext`, web
  excerpts), `MessagesTools.instructions`, or `LocalModelBenchmark.version`.

**Tests:**

- Existing tests compare against `ChatResponseStyle.instructions` and follow
  the change: `ChatContextTests`
  (`testNativeFormatterUsesAllMessagesAndAssistantGenerationPrefix`),
  `LocalVisionTests`
  (`testServerPreparationUsesRealTokenCountsAndReusesPreparedContextForGeneration`),
  `CodexSubscriptionTests` (`testCodexStreamSendsTheSelectedThinkingCapacity`),
  `CloudModeTests` (`testOpenAIStreamsResponsesStatelesslyWithStorageDisabled`,
  `testAnthropicStreamsMessagesWithRequiredHeaders`) and
  `ClaudeCodeSubscriptionTests`
  (`testRuntimeUsesSubscriptionLoginAndDisablesCustomizationsAndTools`). No
  test checks the hard-coded "You are Enigma" lines.
- New: the identity line reaches every route builder (local text, vision,
  agent, File Mode, OpenAI, Anthropic, Gemini, cloud tools, Claude Code,
  Codex, Codex File Mode); `/think` comes after it; no "You are Enigma" text
  exists outside `ChatResponseStyle`; the query writer, `/edit` recovery and
  benchmarks don't carry it.

**Docs:** `docs/Chat.md` → "Presentation" (where `ChatResponseStyle` is
described); `docs/ChatGPT-Setup.md` and `docs/Claude-Code-Setup.md` → "How it
works", which describe the replaced prompts.

**Depends on / blocks:** blocks F13.

**Out of scope:** the Personalization tab (F13) and context size (F35).

### F27. ✅ Done: Keep file edits and message sending off on small local models

> **Check before starting:** this entry predates native tool calling (F32).
> Messages and files now also reach models through the native toolbox
> (`NativeToolPlan`, `AssistantToolbox`), so re-trace **Today** on `main`.

**Today:** every local model gets the same skills. Small models make mistakes
with tools (the wrong file, a bad patch, the wrong recipient or text), and
people tend to approve what they're shown.

- Files: `LocalFileCapabilities.access(for:)` (`WorkspaceAccess.swift`)
  ignores the model and returns `.readWrite` (`.production`); its comment says
  the grant "is independent of model size or catalog metadata". Callers:
  `AppShellView.fileAccess` (the card; Cloud is `.readWrite` only when the
  preferred provider is ChatGPT) and `submitFiles` in `ChatViewModel`
  (`/translate` forces `.readOnly`). `AgentFileTools.definitions(access:)`
  already drops write tools for `.readOnly` and refuses their calls.
- Read-only copy in `FileCards.swift` blames a missing local model ("Choose a
  local model to work with these files.", or "Choose Codex…" in Cloud) with a
  **Use Codex** button. Use Codex (`AppShellView`) goes through the consent
  sheet, then sets `cloudSettings.preferredProvider = .chatGPT` and
  `shell.selectedMode = .cloud`; it is the only switch-to-cloud path.
  `ChatRouteStatus.Action` has only `.chooseModel` and `.openSettings`.
- Messages: `MessagesTools.definitions` is a fixed list ending in
  `send_message`, with no access parameter; `instructions` tells the model
  about `send_message`; `execute` sends for any name it doesn't know, so it
  needs a guard too. The toolbox is built by `makeMessagesToolbox` and used in
  `submitMessages`, where `local = mode != .cloud`.
- The model the next request runs on is `localChat.installedModel` whenever
  the mode isn't Cloud; Auto treats File Mode and Messages as local.
- Catalogue: `LocalModelFamily` exists only in Swift (`BundledLocalModels.swift`),
  with `qualityScore` and a profile giving `parameters` and
  `activeParameters`. The signed catalogue is a `LocalModelManifest` of
  per-package `LocalModelDescriptor`s; the signature covers the raw payload
  and unknown keys are ignored, so new fields must be optional descriptor
  fields (the pattern in `LocalModelManifest.swift`). An imported GGUF is a
  `LocalModel` with `catalogDescriptor == nil`.
- Notices: `localChat.contextNotice` is drawn with `EnigmaChatNote` in
  `composerAccessories`; the compact panel shows it only inside its details.
  VoiceOver announcements use `AccessibilityNotification.Announcement(...).post()`
  (`CloudConnectionControls.swift`).

**Wanted:**

- **Which models:** only the 4B-and-under families lose the sensitive
  skills (owner, 2026-11-06, replacing an earlier 9B / 13.5-score rule):

  | Family | Allowed |
  | --- | --- |
  | Qwen3.5 2B | no |
  | Qwen3.5 4B | no |
  | Gemma 4 E4B | no |
  | Bonsai 2 4B | no (yes from 2026-12-22: it measured level with the 9B) |
  | Every other catalogue family | yes |

  Each family sets the result in the catalogue; it isn't computed at run time
  or shown as a threshold.
- **Stored as:** an optional `allowsSensitiveTools: Bool?` on
  `LocalModelDescriptor`, filled from the family; missing means blocked, so
  older catalogues stay safe and the signature still verifies. Imported GGUFs
  (`catalogDescriptor == nil`) are always blocked, with no override.
- **Sensitive skills:** changing files (create, edit, move, delete) and
  sending messages. With a blocked model, File Mode stays read-only
  (`.readOnly` from `access(for:)`), and `/messages` can still read and search
  but isn't given `send_message`: change the tool list, the instructions and
  the `execute` guard. Everything else stays on: chat, `/think`, `/search`,
  `/screen`, `/snapshot`, `/translate` and `/edit` (nothing changes until the
  person clicks Replace text). New skills that act, such as F43's
  Calendar or F24's Maps, follow the same rule.
- **The model decides, not the Mac:** the check uses the model the next
  request runs on, so a capable Mac that switches to Qwen3.5 4B loses these
  skills too.
- **Mid-chat changes:** edits already made keep their Review and Undo; only
  later requests become read-only. A Messages approval card already showing
  stays; the check applies from the next request.
- **Cloud is never blocked:** Cloud keeps every skill it has today (only the
  ChatGPT route edits files there). Auto keeps File Mode and Messages on this
  Mac by design, so with a blocked model it doesn't move them to the cloud on
  its own: it explains and offers **Switch to Cloud**, which sets
  `shell.selectedMode = .cloud` (for files, through the existing Codex
  consent path). With no cloud provider connected it offers **Open Settings →
  Cloud** instead.
- **A notice when it changes:** when the selected model changes which skills
  are on (choosing another local model, switching between Local and Cloud, or
  a model install finishing), show a short note through `contextNotice`
  (`EnigmaChatNote`), cleared on the next send, such as "File edits and
  sending messages are off with Qwen3.5 4B. Use Cloud or a larger model to
  turn them on." and "File edits and sending messages are back on." In the
  compact panel, show it in the hint row, since the details are hidden. Only
  on a change, not at launch; announce it to VoiceOver; fade it, or no
  animation with Reduce Motion. Keep the "file edits and sending messages are
  off" copy in one constant.
- **Suggest the cloud on Macs that only run small models (was F6):** in
  setup's model step and Settings → Local models, when this Mac's best model
  is blocked by this rule, a quiet note suggests **Free models** or another
  cloud provider for file edits and sending messages, hidden once any cloud
  provider is connected. The chat-wide "Local models make more mistakes,
  especially with tools" line (F37) already covers the general warning.
- **At the point of use:** attaching files with a blocked model shows **Read
  only** with the real reason (not "Choose a local model"), and asking to send
  a message explains why, with **Switch to Cloud**, instead of failing later.
- Settings → Local models says on each model whether it can change files and
  send messages.

**Files:**

- Change `Enigma/LocalInference/LocalModelManifest.swift`: the optional
  descriptor field.
- Change `Enigma/LocalInference/BundledLocalModels.swift`: the per-family
  value, passed into `descriptors`.
- Change `Enigma/Files/WorkspaceAccess.swift`: `access(for:)` reads it; update
  the comment.
- Change `Enigma/Messages/MessagesTools.swift`: an `allowsSending` flag that
  shapes `definitions`, `instructions` and `execute`.
- Change `Enigma/Chat/ChatViewModel.swift`: `submitFiles` and
  `makeMessagesToolbox` pass the model's allowance.
- Change `Enigma/Files/FileCards.swift`: the read-only reason and Switch to
  Cloud.
- Change `Enigma/App/AppShellView.swift` and
  `Enigma/App/EnigmaMainWindowLogic.swift`: post the notice on change; a
  switch-to-cloud route action if needed.
- Change `Enigma/LocalInference/LocalModelManagerSection.swift` and
  `LocalModelViews.swift`: the per-model line in Settings → Local models.
- Don't touch the Cloud paths.

**Tests:**

- `LocalModelCatalogueTests` (beside `testFamilyMetadataIsConsistent`): the
  table above for every family.
- `LocalModelSelectionTests`: an old descriptor without the field decodes as
  blocked (beside
  `testOldInstalledDescriptorDecodesWithoutDescriptionsOrProfilesAndKeepsPackageIdentity`);
  a signed catalogue with and without it verifies (beside
  `testRemoteRefreshCachesOnlyVerifiedUpdatesAndRetainsCacheAfterFailure`).
- `FileAgentTests`: `testProductionLocalAccessIncludesAllFileToolsForImportedModels`
  asserts the opposite of this item; rewrite it to expect `.readOnly` for an
  imported model, don't delete it. Add allowed and blocked catalogue models.
- `FileModeRuntimeTests`: the real-model tests (`:96`, `:224`) use a
  descriptor-less `LocalModel`; give them an allowed model or a test seam so
  they still edit.
- `MessagesToolCallingTests` (beside
  `testLocalAgentRunsOneCallPerStepWithMessagesTools`): no `send_message` in
  the list or instructions with a blocked model, and a forged call is
  refused.
- `EnigmaConversationTests` (beside `testFileCardsRemoveReviewUndoAndOfferCodex`):
  the Read only reason and Switch to Cloud.
- Cloud unchanged; the notice on each kind of change, not at launch.

**Docs:** `docs/File-Mode.md` → "Local, Auto and Cloud" and "Safe and
protected edits"; `docs/Messages.md` → "Choosing a model" and "Tools";
`docs/Local-Model-Selection.md` → "The catalogue" and "Signed catalogue
updates"; `docs/Updating-the-Model-Catalogue.md` → the new field as a review
step.

**Depends on / blocks:** F24, F26 and F43 follow its rule.

**Out of scope:** an override for imported models, user-visible thresholds,
and limiting other tools.

### F7. ✅ Done: Show the version number in Settings

> **Solved:** Settings → General → Updates already has a Version row
> ("0.11.0 (4) · Last checked …") from `AppUpdater.versionText(info:)`, tested
> in `AppUpdaterTests`. It shipped in 5dcc378, before this item was written.

A small, quiet version line in Settings, such as `Enigma 0.11.0 (build)`.
`MoveToApplicationsPrompt.swift` already reads `CFBundleShortVersionString`.
Bug reports use the same value.

### F25. ✅ Done: "What's new?" button after an update

> **Solved:** `WhatsNew` (`Enigma/App/WhatsNew.swift`) compares the running
> build with the last one seen and offers the bundled release notes for every
> version since, in a sheet opened from an outlined `accentText` button
> (`EnigmaButtonKind.notice`) in `EnigmaTopBar`'s top-right slot, which F10's
> ghost button can share. See `docs/Updates.md`.

**Today:** after Sparkle installs a new version, nothing in the app says what
changed. The notes exist (`docs/release-notes/<version>.md`, embedded in
`appcast.xml` by `scripts/release.sh`), but users only see them in Sparkle's
update window, if at all.

**Wanted:**

- After Enigma launches on a newer version than last time, show a small
  **What's new?** button in the top right of the main window.
  - Colour: the palette has no blue (`docs/design/UI-Style.md`,
    `EnigmaTheme.swift`) and colours aren't hard-coded, so either add a token
    with Paper and Ink values (and `EnigmaThemeTests` contrast coverage) or use
    `accentText` in an outlined style.
  - Place: the top right has no permanent home yet; its bar only shows while
    the sidebar is hidden (`EnigmaHiddenSidebarBar`). Make one slot there that
    F10's ghost button shares.
- Clicking it shows everything added in that update: the release notes for the
  new version (and any versions skipped since the last one seen), rendered with
  `ChatMarkdownView` in a sheet or popover.
- Once it has been opened, the button goes away for good for that version.
  Remember the last build seen (`CFBundleVersion`) in `UserDefaults`. A fresh
  install doesn't show it; since the first release with this feature has no
  saved build to compare, treat a finished welcome setup
  (`WelcomeSetup.completedKey`) as the sign of an existing user.
- Bundle the release notes with the app so it works offline: add
  `docs/release-notes/*.md` to the app's resources (the project lists files
  explicitly, so use a folder reference or a copy phase). `scripts/release.sh`
  already requires the notes before it builds. Sparkle's copy is only reachable
  in its callbacks before the relaunch, and misses copies installed with
  `scripts/install-app.sh`.
- Accessibility: label it "What's new in Enigma X". Respect Reduce Motion for
  any appear/disappear animation.

### F8. ✅ Done: Syntax highlighting and terminal blocks

> **Solved:** `CodeHighlighter` (`Enigma/Chat/CodeHighlighter.swift`), a small
> built-in tokenizer, colours Swift, Python, JavaScript/TypeScript, shell,
> JSON, HTML/XML, CSS and SQL with six new palette tokens (`codeKeyword`,
> `codeString`, `codeNumber`, `codeComment`, `codeType`, `codeVariable`, in
> `docs/design/UI-Style.md` and `EnigmaThemeTests`). Terminal blocks get a
> terminal glyph and coloured commands, flags, paths and variables, with
> output dimmed in prompt sessions. A streamed block highlights each finished
> line once (`CodeHighlightCache`). Other languages stay plain. See
> `docs/Chat.md`.

Builds on F1's code block header.

- **Syntax highlighting:** keywords, strings, numbers, comments, types and
  variables in different colours that work in both Paper and Ink. The palette
  has no syntax colours yet (only greys, `accentText` and `warning`), so add
  tokens to `EnigmaPalette` and the UI-Style table, covered by
  `EnigmaThemeTests`' contrast checks.
- **Terminal commands** (`bash`, `sh`, `zsh`, `shell`, `console`): styled as
  a terminal block, with commands, flags, paths and variables coloured
  differently.
- **Highlighter choice:** a small built-in tokenizer for the common languages
  (Swift, Python, JavaScript/TypeScript, shell, JSON, HTML/CSS, SQL) is
  probably enough. If a library is used, assess its maintenance, license and
  bundle size first (AGENTS.md), and avoid web-view-based highlighters.
- Streaming: an unfinished fence already renders as code (`ChatMarkdownStream`);
  keep that. While a fence is open its block is parsed again on every
  fragment, so highlight line by line or cache finished lines rather than
  re-highlighting the whole block per token, without flicker or layout jumps.
- F22's draft blocks aren't code and aren't highlighted.

### F9. ✅ Done: Edit a sent message

**Today:** sent messages are static (`EnigmaUserMessage` in
`EnigmaMessageList.swift`); there's no way to change one. F3's Regenerate
already has the truncate-and-resend path:
`ChatViewModel.resend(fromUserMessage:text:send:removed:)` drops a user
turn and everything after it once the new reply's first token arrives
(`commitResend`, in memory and on disk, clearing an F35 summary that covered a
dropped message), and takes an optional `text`. `regenerateReply(from:)` in
`AppShellView` calls it.

**Wanted (owner, 2026-11-04; like ChatGPT and Claude):**

- **The pencil is the only way back.** There is no separate Rewind: editing a
  message is rewinding the chat to it. Hover a sent message, click a pencil,
  change the text in place and send. That message and everything after it are
  replaced by the edited message and a new reply to it.
- Cancel (a button, or Escape) leaves the chat exactly as it was. Nothing is
  removed until the edited message's reply starts, as with Regenerate, so a
  route that fails to start loses nothing. No confirmation or Undo.
- Reuse `resend(fromUserMessage:text:)` with the edited text; don't build a
  second truncate path. Truncating must also drop the removed messages'
  selection revisions and expanded activity state.
- Optional later: keep the earlier versions as branches ("2 / 3" arrows)
  instead of discarding them, for edits and regenerated replies (F3) alike.
- Edge cases: screenshots and selection context aren't saved and attachments
  are kept by name only, so start with plain chat turns (as F3 does); actions
  already taken (File Mode edits, sent iMessages) can't be undone by editing
  an earlier message, so say so instead of implying they were reversed; the
  pencil is disabled while a reply is streaming, when Regenerate would be
  (`canRegenerate`), and in the tour; history saving and temporary chats.

### F10. ✅ Done: Temporary chat (ghost mode)

- Works like temporary chat in other chat apps: a tiny ghost button in the
  top-right of the main window starts a temporary chat. It shares F25's slot
  there, which also has to exist while the sidebar is shown.
- In ghost mode the Enigma character wears a silly bedsheet ghost costume with
  eye holes (new drawing in the character renderer). The "Temporary · not
  saved" tag already exists for temporary chats
  (`CompactPanelHints.temporaryTag`); reuse it.
- The private-chat machinery already exists: temporary chats are never
  written to disk, stay out of Recents, and are discarded when you leave them
  (`temporarySessionID`, `isTemporaryChat`, `historySessions`,
  `discardTemporaryChat` in `ChatViewModel`), and the Claude Code and
  Codex routes don't keep sessions either. Build on it instead of a second one.
- `startTemporaryChat(context:)` is selection-only: it also sets
  `selectionSessionID`, which turns on selection behaviour such as the
  Accessibility card. Add a variant for ghost mode, and reset the shell and
  panel the way `.newChatRequested` does.
- Private selection chats (B5, done) already move to the window as temporary
  chats once their first question is sent, or on ⌘O; they open in this same
  mode and pick up its look.

### F11. ✅ Done: Sources as a small expandable icon, not typed out in the reply

**Today:** with web search, the prompt tells the model "Cite only supporting
URLs below" (`WebSearchContext.swift`), so replies often spell out every URL
or end with a list of sources. The sources are already under the reply,
collapsed in its activity line ("Activity · 3 sources",
`AssistantActivityView.swift`), so the reply repeats them and gets long.

**Wanted:**

- The reply text stays clean: no typed-out URLs or source lists. That is
  mostly a prompt change.
- Under the reply, a small sources icon (for example a link or globe glyph
  with a count, "3") that expands to the list: title, site and link, as the
  activity panel shows them now. Collapsed by default. Reuse
  `ActivitySourceRow` and the existing disclosure rather than a second list.
- Optional: small inline markers ([1], [2]) in the text that match the
  expanded list and open the source on click. `searchSources` is already in
  the same order as the excerpts sent to the model, but the excerpts carry no
  number, so add one. Clickable markers mean passing the sources to
  `ChatMarkdownView`, which today gets only the text.
- Change the grounding prompt to cite with those short markers (or not at
  all) instead of URLs, and keep the existing source data
  (`WebSearchSource`, saved per message as `searchSources`) as the list.
- Keep it accessible: the icon has a label such as "3 sources, collapsed".
  Update `docs/Web-Search.md`.
