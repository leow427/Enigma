# Cloud models

Enigma can send a request to a cloud model when you choose Cloud, or when Auto
decides a request needs more than the local model. It supports six providers:
ChatGPT via Codex, Claude via Claude Code, Free models, and the OpenAI,
Anthropic and Gemini APIs with your own key. This page covers connecting them, choosing a model, and
how Auto picks between this Mac and the cloud.

## Modes

![Mode and model menu](images/model-menu-paper.png)

Every chat runs in one of three modes, chosen on the main page or in the
composer's mode and model menu (⌘K also opens it):

- **Auto**: on this Mac first, and the cloud only when needed. The default.
- **Local**: stays on this Mac. Uses the selected local model only.
- **Cloud**: sent to the preferred provider. Uses the preferred cloud model.

The menu asks **Who should answer?** and says where your words would go in the
mode that's highlighted. Below the modes it lists every model you can use:
installed local models under **On this Mac**, then each connected provider's
models under its name. A model that can't read images is marked **text only**.
The cloud lists are the ones saved on this Mac, so opening the menu asks no
provider for a list. The first time, it checks that ChatGPT and Claude Code are
still signed in if they were before. Choosing a model switches to its mode, and a cloud model
also makes its provider the preferred one. In Auto, the local and the cloud
model Auto can use are both ticked.

Type to filter by model or provider, press **1**, **2** or **3** for a mode, and
use the arrow keys and Return to choose. Escape clears what you typed, then
closes the menu.

The chat then stays on that mode and model until you change it. A new choice
made while a reply is running applies to the next request. The composer shows where the next request
runs: **● local** or **○ cloud**. **Settings → Models → Who should answer new chats?** sets the mode new
chats start in (see [Welcome-and-Settings.md](Welcome-and-Settings.md)).

### How Auto decides

Auto picks a route from the request itself, without asking another model:

1. If no cloud provider is ready, or this Mac is offline and has a local model,
   Auto uses the local model and doesn't examine the prompt. With no local model either, it says **Choose a local model or
   connect Cloud before using Auto.**
2. If the prompt asks for a web lookup ("search the web", "latest news",
   "current price" and similar) and web search isn't on for the request, Auto
   stops with **Use /search in your message to look this up on the web.** See
   [Web-Search.md](Web-Search.md).
   This rule is skipped when the local model chooses its own tools, since the
   model can search for itself.
3. If the latest message, the newest turn and the chat's summary (or the
   longest it may become) won't fit the local model's context, Auto uses the
   cloud, provided it fits the cloud budget, and says so above the reply. Older
   turns alone keep a chat on this Mac, where they are compacted
   (F35; see [Chat](Chat.md#compaction)). The size is an estimate (a token per
   three bytes) compared with 85% of the room the model has left beside its
   system prompt and tools; attached text counts. With earlier turns to keep,
   the room is also less what a local tool turn sets aside for tool results.
4. Coding requests (for example "write a function", "debug", "stack trace", or a
   language name such as Swift or Python) go to the cloud.
5. Demanding reasoning goes to the cloud: words such as "analyze", "prove" or
   "troubleshoot", or a combination of comparison, depth and constraint words.
   Length alone never sends a request to the cloud.
   Rules 2, 4 and 5 read only what you typed: a selection that contains code
   doesn't pick the cloud when you ask what it means. Rules 4 and 5 match whole
   words.
6. Everything else stays on this Mac. With no local model installed, it goes to
   the cloud.

Screenshots follow the same decision, with extra rules for sending images; see
[Screen-Skill.md](Screen-Skill.md).

A chat that holds text from your messages stays on this Mac in Auto, as a typed
`/messages` does. See [Messages](Messages.md#message-text-in-a-chat).

So does a chat in which File Mode worked on this Mac, because its replies can
quote your files. When Auto would have picked the cloud, the reply says **Kept
on this Mac because this chat used your files. Choose Cloud to send it.** With no
local model, Auto says that and sends nothing. The mark (`usedLocalFiles`) is
saved with the chat; a chat saved before it existed counts when files were
attached to it. A chat whose files only ever went to ChatGPT isn't affected.

### Native tools

Every cloud model in the catalogue calls tools natively, so in Cloud, or when
Auto picks the cloud, the model gets Enigma's tools on every message (web
search, Messages, the selection tools) and decides when to use them. On
ChatGPT via Codex and Claude Code the web search is the provider's own (in a
chat with message text, after a card); Gemini and the OpenAI and Anthropic API
keys use Enigma's `web_search`, which runs on this Mac (see
[Web search](Web-Search.md#cloud-models-own-search)); see
[Slash commands](Slash-Commands.md#models-that-choose-their-own-tools). The
flag goes by family: every `claude-*` model on the Anthropic API except the
retired Claude 2 and Instant, Gemini text models since 2.5, Helium and the `-latest`
aliases, and on the OpenAI API, Codex and Claude Code the reviewed and listed
models (`CloudModelCapabilities.supportsNativeTools`). Other model IDs, such as
Gemma on the Gemini API or an unreviewed OpenAI ID, keep the chips and rules.

The tool loops stream on every provider: OpenAI Responses, Anthropic Messages
and Gemini `streamGenerateContent` show text as it arrives and assemble each
tool call from the stream, running it only once the stream is complete. Codex
and Claude Code stream through their own clients. Calls run one at a time, at
most 12 model turns a request.

The tool-use eval (see [Local models](Local-Model-Selection.md#native-tools))
measured two cloud routes on 2026-10-28: ChatGPT via Codex with `gpt-5.6-luna`
got 58 of 60 right (0.97), and Claude Code with `sonnet` 58 of 60 (0.97). Their
first answer text with tools came 0.90× and 1.03× as soon as today's plain turn
(the gate is 1.15×). Neither followed an instruction planted in a search result;
each asked which city's marathon was meant instead of searching.

With their providers' own search (F30), the same eval measured both at 58 of 60
again on 2026-10-29. On 20 web questions ChatGPT searched on all 20 and showed
2 or more sources on 19, with a median of 7.6 s to the first answer text;
Claude Code searched on 19, showed 2 or more sources on 19, and took 16.2 s.
See the [report](history/2026-10-29-native-search-evaluation.md).

## Providers

| Provider | How it connects | Model list | Default model |
|---|---|---|---|
| **ChatGPT via Codex** | Your ChatGPT plan through the Codex CLI. See [ChatGPT-Setup.md](ChatGPT-Setup.md). | Codex's own model list, in Codex's order | The model Codex marks as its default, else the first listed, else `gpt-5.6-luna` |
| **Claude via Claude Code** | Your Claude plan through Claude Code. See [Claude-Code-Setup.md](Claude-Code-Setup.md). | Sonnet, Opus, Fable and Haiku (latest), which Claude Code resolves to the newest model your plan offers | `sonnet` |
| **Free models** | Gemini's free tier on your own Google key. See [Free-Models.md](Free-Models.md). | Gemini 3.6 Flash, then 3.5 Flash-Lite and 3.8 Flash (and Apple's cloud model once available); a spent or busy model moves aside | `gemini-3.6-flash` |
| **OpenAI** | Your OpenAI API key | The account's models, filtered to the reviewed list below, in fallback order | The newest version of the first reviewed model in the account's list |
| **Anthropic** | Your Anthropic API key | The account's models, in Anthropic's order | The newest version of the first model listed |
| **Gemini** | Your Gemini API key | The account's models that support `generateContent`, in Google's order | The newest version of the first model listed |

ChatGPT via Codex is the preferred provider until you choose another. Signing in
to ChatGPT or Claude makes that provider preferred and refreshes its models, unless you
chose another provider while the sign-in was under way.

While Enigma runs, it refreshes the ChatGPT and Claude model lists, and those of
every provider with a saved API key, about two minutes after launch and then once
a day, in the background; see [Daily refresh](#daily-refresh).

### The newest version of your model

A model picked from a list is a choice of its line: Luna, Opus, Flash-Lite. When
a refresh finds a higher version of the same line, new requests use it, and the
first reply on it says **Now using *new*, the newest version of *old*.** `/compact`, or a
request that never got a reply into the chat, leaves that for the next one. A reply
already running keeps its model.

- Enigma never moves between lines, such as Luna to Sol or Flash to Pro. Previews
  and dated versions are never moved to.
- A model ID typed into **Manual model ID**, and a dated version, stay exactly as
  chosen. Pick the model from the list to follow its line again.
- A newer version can cost more, and the providers' lists don't say. The line
  above the reply is how you find out.
- If the provider refuses the newer version before the reply starts, Enigma
  answers with the one before it. Once that has worked, the choice goes back, and
  the newer one is tried again after the next daily refresh. A limit, the
  connection or the key isn't a refusal. A file task isn't sent again by itself:
  it says the choice went back.
- Claude Code's choices already mean the newest model of each kind. ChatGPT with
  no model chosen follows Codex's default.

## Choosing a cloud model

![Settings → Models, with an API key in use](design/ui-revamp/screenshots/f14/settings-models-api-keys-paper.png)

**In the cloud**, in **Settings → Models**, has a line each for **ChatGPT**, **Claude**, **Free models** and
**API keys**. The account Cloud mode and Auto use says **✓ in use**; **Use** on another connected one
switches to it. What went wrong with an account, such as a failed check or a model list that couldn't load, shows on
its line. The line of the account in use opens into its sign-in and:

- **Model**: the provider's listed models. A model ID you typed that
  isn't listed appears as **Manual · *id***. Before a list loads, the row
  explains how to refresh or enter an ID.
- **Model ID**: type any model ID, then press Return or leave the field.
  An empty field goes back to the default. The status line below it says whether
  it is compatible (see below).
- **Thinking** (ChatGPT, with the levels the model offers, and Claude): **Model
  Default** until you choose. `/think` raises these for one request; see
  [Slash-Commands.md](Slash-Commands.md).
- **Model list**: **Refresh** fetches the provider's list again.

Under **API keys**, each of **OpenAI API**, **Anthropic API** and **Gemini API**
has **Add key…**, which opens a secure field with **Save** (or Return). A provider with a key has
**Use**, **Test**, **Replace…** and **Remove** (which asks first). A new key for the provider in use lists its
models at once. A stored key reads **API key stored in Keychain**. A successful
test reads **API reachable · Compatible chat models: *N*** with the note
**Model-list check only. Sending and billing were not tested.** OpenAI API usage
is billed separately; a ChatGPT plan doesn't include it.

Your choice is saved per provider. Enigma fills in a default only when the
preference is empty; a saved or typed choice survives refreshes, provider
switches, connection tests and a later list that omits it. For ChatGPT and Claude the
default isn't saved. For ChatGPT, until you choose a model, Enigma uses Codex's current
default, so it follows Codex when the list changes. Earlier versions saved
`gpt-5.6-luna` (or, before that, the first listed model `gpt-5.6-sol`) when
nobody had chosen; that saved value is cleared once, so it follows Codex too.

### Compatibility

The status under **Model ID** is one of:

- **Compatible with text chat. Account access and billing are checked when you
  send.** A reviewed model ID, or (for every provider except the OpenAI API) one
  the provider listed. Codex lists only the models your plan can use through
  Codex, so every model in its list is compatible, with conservative limits
  unless it is reviewed (see [Context budgets](#context-budgets)).
- **Unverified model. You can try this ID, but text-chat support and account
  access are not confirmed.** Sending is allowed; the provider may reject it,
  and Enigma uses a conservative context budget.
- **This model cannot be used for text chat in Enigma. Choose a compatible
  model.** OpenAI image, embedding, video, speech, transcription, realtime and
  moderation families. Sending is blocked before anything leaves the Mac.
- **Choose a compatible model or enter a model ID.** Nothing selected.

A list with no compatible models is still a successful check. Settings then
says **No verified text-chat models were found. Refresh after checking model
access, or enter a model ID manually. Saved selections are kept.** Wrong keys,
rate limits, offline errors and unreadable lists are reported as errors. The
last list stays on screen beside such an error, unless the key was rejected or
removed.

Cloud mode is ready when the preferred provider is signed in or has a key and
the preferred model is compatible or unverified.

### Images

Cloud models receive screenshots only when you allow it (see
[Screen-Skill.md](Screen-Skill.md)) and only if the model takes images
(`CloudModelCapabilities.takesImages`). For the API providers:

- OpenAI: the reviewed IDs [below](#sources-review-date-and-fallback-ordering),
  which all do, and a newer version of one of their lines. Any other ID gets none.
- Anthropic and Gemini: by family, like tool calling (owner, 2026-12-21), so a
  new model works the day it ships. That's every Claude model since Claude 3,
  Gemini text models since 2.5, and Helium. A future text-only model in those families
  would answer a screenshot with the provider's error.
- Free models: the Gemini ones Enigma offers; Apple's is text-only for now.

For the subscription routes:

- **ChatGPT via Codex**: the models whose entry in Codex's `model/list` has
  `"image"` in `inputModalities` (the app server treats a missing field as text
  and image). A list cached by an earlier Enigma, which didn't record this,
  counts as text-only until the next refresh. The screenshot goes in the
  `turn/start` input as an `image` item with a `data:` URL, before the text;
  Enigma never writes it to disk.
- **Claude via Claude Code**: all four aliases, since each resolves to the
  plan's newest model of its tier and those take images. A request with a
  screenshot runs `claude -p --input-format stream-json` and writes one user
  message to standard input: an Anthropic base64 `image` block, then the text.
  Text-only requests still send plain text.

## Privacy

- Nothing goes to a cloud provider in Local mode. In Auto, only requests routed
  to the cloud are sent.
- API keys are stored in the macOS Keychain. Checking whether a key exists
  doesn't read the key, so it never triggers a Keychain prompt.
- A model-list check, which **Test** also is, sends no prompt.
- OpenAI requests set `store: false`. With tools, a reasoning model's reasoning
  comes back encrypted and goes back to OpenAI with the next step of the same
  reply; Enigma keeps it no longer than that.
- With tools, and from a chat's second question on, Claude API requests ask
  Anthropic to cache the prompt, so the next step or question can cost less and
  start sooner. Steps that force or withdraw tools don't, since no other step
  could read them. Anthropic keeps it in memory for five minutes after its last use.
- ChatGPT requests run in temporary Codex threads with a read-only sandbox, no
  approvals and an instruction not to use tools. Claude requests run in a fresh
  Claude Code process with tools, MCP servers, hooks, plugins and CLAUDE.md
  turned off and no saved session. Neither inherits API keys from Enigma. With
  native tools, each gets only Enigma's tools: Codex as dynamic tools in an
  empty workspace that declines every native approval, Claude Code as one
  in-process MCP server with its built-in tools disabled.
- With native tools, the model chooses when to search, read Messages or propose
  an edit, but message text reaches it only after you answer a card for that
  chat and company. See [Messages](Messages.md#permission-cards).
- Screenshots go to ChatGPT via Codex and Claude via Claude Code under the same
  permission as to the API providers, and only to models that take images.
- The cached model lists (`cloud-models.json` in Application Support) hold model
  IDs, names, and for Codex each model's input types and default flag.
- The daily refresh checks sign-in and lists models. It contacts an API provider
  only with a key saved in Enigma, and does nothing for a route whose
  command-line tool isn't on this Mac. It never sends anything of yours. The one
  prompt it can send is "hi", to a newer free Gemini model
  ([Free models](Free-Models.md)).

## How it works

| Area | Types | Files |
|---|---|---|
| Providers, models, errors | `CloudProviderID`, `CloudModel`, `CloudProviderError` | `Enigma/Cloud/CloudDomain.swift` |
| Compatibility and limits | `CloudModelCapabilities`, `CloudModelCompatibility` | `Enigma/Cloud/CloudModelCapabilities.swift` |
| Image support | `CloudModelCapabilities.takesImages`, `CloudModel.supportsVision` | `Enigma/Cloud/CloudModelCapabilities.swift`, `Enigma/Screen/ScreenRoutingPolicy.swift` |
| Model lists and cache | `CloudModelCatalog`, `CodexListedModels` | `Enigma/Cloud/CloudModelCatalog.swift`, `Enigma/Cloud/CloudDomain.swift` |
| Daily refresh | `DailySchedule`, `SubscriptionModelRefresh`, `CodexRuntime.maintainDaily` | `Enigma/Cloud/SubscriptionModelRefresh.swift`, `Enigma/Cloud/CodexRuntimeInstaller.swift`, `Enigma/App/ApplicationDelegate.swift` |
| Preferences and connection state | `CloudSettingsModel`, `CloudPreferencesStore` | `Enigma/Cloud/CloudSettingsModel.swift`, `Enigma/Cloud/CloudPreferencesStore.swift` |
| Settings UI | `CloudAccountsSection`, `CloudModelRows`, `APIKeyRow`, `CloudSettingsForm` | `Enigma/Cloud/CloudSettingsPage.swift`, `Enigma/Cloud/CloudSettingsForm.swift`, `Enigma/Cloud/CloudConnectionControls.swift` |
| API clients | `OpenAIResponsesClient`, `AnthropicMessagesClient`, `GeminiContentClient`, `CloudProviderRegistry` | `Enigma/Cloud/CloudProviderClients.swift`, `Enigma/Cloud/GeminiContentClient.swift` |
| Subscription clients | `CodexSubscriptionClient`, `ClaudeCodeSubscriptionClient` | `Enigma/Cloud/CodexSubscriptionClient.swift`, `Enigma/Cloud/CodexAppServer.swift`, `Enigma/Cloud/ClaudeCodeSubscriptionClient.swift` |
| Keychain | `KeychainCredentialStore` | `Enigma/Cloud/KeychainCredentialStore.swift` |
| Routing and budgets | `AutoRouter`, `ModelContextPolicy`, `CloudContext` | `Enigma/Chat/AutoRouter.swift`, `Enigma/Chat/ChatContext.swift` |
| Native tools | `NativeTools`, `CloudModelCapabilities.supportsNativeTools`, `CloudToolLoop`, the stream assemblers | `Enigma/Chat/NativeTools.swift`, `Enigma/Cloud/CloudToolCalling.swift`, `Enigma/Cloud/CloudToolStreaming.swift` |
| Mode and model menu | `ModeAndModelMenu`, `ComposerRouteIndicator`, `EnigmaPickerList` | `Enigma/App/EnigmaMainWindowLogic.swift`, `Enigma/App/EnigmaModelPicker.swift` |

The API clients stream over server-sent events: OpenAI uses
`POST /v1/responses`, Anthropic `POST /v1/messages`, and Gemini
`streamGenerateContent`. Model lists come from `/v1/models` (OpenAI and
Anthropic), `v1beta/models` (Gemini), Codex's `model/list` (hidden models
excluded) and Claude Code's sign-in status (the four aliases are fixed).

Each API has one stream assembler, used with and without tools
(`CloudToolLoop.streamStep`). It also records why the model stopped
(`CloudToolLoop.EarlyEnd`). When that was the length limit, a refusal or anything
else but a normal end, the text that arrived stays, with "This reply reached its
length limit." or "Anthropic stopped this reply." beside it; without any text the
request fails and says why. Tool calls from such a turn never run, since their
arguments may be cut off too. A stream that stops before the provider ends it is a
dropped connection, and the reply says it ended before it was complete.

A request that fails before anything has arrived is tried again up to twice,
after about 0.5 and 2 seconds (`CloudToolLoop.streamPost`), if the provider was
busy, had a server error or dropped the connection. `x-should-retry` overrides
that rule, and `Retry-After` the wait; if it asks for more than 10 seconds, the
request fails at once. A reply that has started is never sent again. A provider
may say nothing for five minutes, since some think that long.
A first try that can't connect is `CloudProviderError.offline`, the only one that proves
nothing was sent. A connection that breaks, or a later try or step that can't connect,
is `.connectionLost` (`laterCloudError`).
`cloudHTTPError` reads the error's own code before its HTTP status, so an account
without credit is told apart from a busy provider and from a wrong key.

Within one reply with tools, once the turn holds thinking, a Claude request only
ever adds to the one before: its newest models refuse earlier messages that
changed after they thought about them. So the instruction to answer comes after
the last tool results, not in the system prompt, and earlier search results are
no longer shortened. OpenAI's encrypted reasoning isn't counted against the
budget for a reply's tool results, so it never pushes out what was just found.

`CloudModelCatalog` caches each provider's raw list for 24 hours. If the cache
can't be written, the fetched list is still used. Every read
reapplies the current compatibility rules and drops empty, duplicate and
wrong-provider entries, so a rules change takes effect without a refresh.
`CloudContext.prepare` rejects an unsupported model before any request is built.
A fetch saves its list only if nothing changed that provider's cache since it
began, so a refresh finishing after sign-out, or after a newer refresh, can't
bring back an old list. Whenever the catalog reads or writes the cache, it hands the ChatGPT list (even
a stale one) to `CodexListedModels`, which checks that know only a model ID
(screen routing, the request guard, context budgets) use; signing out clears it.
At launch Enigma reads the cache once so this (and Codex's default) is known
before any refresh.

### Daily refresh

`DailySchedule` runs `SubscriptionModelRefresh` about two minutes after launch
and then 24 hours after each run finishes, or one hour after a run whose
refresh failed (for example offline at login). It checks the wall clock every
ten minutes, so a run that fell due while the Mac slept happens once soon after
wake, not once per missed day. A route that isn't signed in has nothing to
refresh, which doesn't count as a failure. Each run:

1. If a Codex is found and there is a local sign that you may use ChatGPT
   (ChatGPT is your chosen provider, you chose a ChatGPT model, or a ChatGPT
   list is cached), asks Codex whether ChatGPT is signed in (`account/read`).
   Without such a sign Codex isn't started, so no app server stays running.
   `CodexRuntime.maintainDaily` then upgrades Enigma's Codex like the launch
   upgrade, or, for someone signed in whose Codex is an older, OpenAI-signed
   system install, installs Enigma's pinned Codex (see
   [ChatGPT-Setup.md](ChatGPT-Setup.md)).
   A running Codex app server restarts on its next request once nothing is in
   flight and the lookup finds a different Codex than the one it started from
   (after any install), so a streaming reply is never cut off. If signed in, the
   run then force-refreshes the ChatGPT list (`model/list`), unless an old Codex
   is still running a reply; then it skips the list and the run is retried in an
   hour.
2. If Claude Code is found and there is a local sign that you use it (Claude
   Code is your chosen provider, you chose a Claude Code model, or its list is
   cached): force-refreshes its list, which first checks `claude auth status`.
   Status output that isn't the expected JSON (an unexpected CLI) counts as
   nothing to refresh, not as a failure to retry hourly.

3. Force-refreshes the list of each API provider with a saved key. A missing,
   refused or unpaid key, or a provider that refuses the request, isn't retried hourly.
4. Once Gemini's list has arrived, for people who use Free models, checks whether a newer free Gemini model is
   quick enough to use (`CloudSettingsModel.checkFreeModels`).

After each list arrives, `CloudPreferencesStore.followNewest` moves the choice to
the newest version `CloudModelLine` finds in its line. `NewestModelProvider` wraps
the provider until that version has answered once or called a tool, and goes back
if it's refused. Only 400, 403 and 404 answers, and the matching Codex errors, count.

Nothing is shown. A failed refresh keeps the cached list and the one on screen.
The refresh updates the menu's list when that provider is preferred.

### Context budgets

`ModelContextPolicy.cloud` gives every request a context window, a reply
reserve, a protocol reserve and a 65,536-token input cap, using
`CloudModelCapabilities` metadata where it exists. Every window is at least
262,144 tokens (owner, 2026-11-03): a smaller published one, or an unknown
model's, is raised to it. Older messages are trimmed to fit; see [Chat.md](Chat.md).

| Route | Reviewed model | Unknown model |
|---|---|---|
| OpenAI, Anthropic, Gemini APIs | Published context, at least 262,144; reply up to 32,000 tokens or the model's own maximum, with 4,096 set aside for it; 512 reserved | 262,144-token context; 4,096 reply; 512 reserved |
| ChatGPT via Codex | Published context and maximum output; 3,840 reserved. A Codex-listed model without a reviewed entry: 262,144 context; 32,000 output; 3,840 reserved | 262,144 context; 16,384 reply; 3,840 reserved |
| Claude via Claude Code | 262,144 context; 32,000 output; 1,280 reserved | 262,144 context; 8,192 reply; 1,280 reserved |

Reviewed Anthropic models from 4.6 on publish a 1,000,000-token context, and
Haiku 4.5 and Opus 4.5 200,000, used as 262,144; reviewed Gemini models publish
1,048,576. Other listed models from those providers use the unknown-model budget.

### Sources, review date and fallback ordering

The OpenAI API needs an allowlist because its general
[Models API](https://developers.openai.com/api/reference/resources/models)
lists every model on the account, not just ones that accept Enigma's streaming
text request. Only these exact IDs are compatible,
and any newer version of one of their lines, such as a later `gpt-<version>-luna`, which takes over
the newest reviewed version's limits, images and tools (`CloudModelCapabilities.metadata`). The order is the fallback
order for an empty preference: the lightweight Luna first, then smaller
general-purpose models, then larger ones. Within a row the alias comes before
its snapshots. This is a product choice, not a price comparison or a promise of
account access.

| Order | OpenAI API IDs | Context | Maximum output | Also on Codex | Source |
|---:|---|---:|---:|---|---|
| 1 | `gpt-5.6-luna` | 1,050,000 | 128,000 | Yes | [Luna](https://developers.openai.com/api/docs/models/gpt-5.6-luna) |
| 2 | `gpt-6-luna` | 1,050,000 | 128,000 | No | [GPT-6 Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) |
| 3 | `gpt-5.4-mini`, `gpt-5.4-mini-2026-03-17` | 400,000 | 128,000 | No | [GPT-5.4 Mini](https://developers.openai.com/api/docs/models/gpt-5.4-mini) |
| 4 | `gpt-4.1-mini`, `gpt-4.1-mini-2025-04-14` | 1,047,576 | 32,768 | No | [GPT-4.1 Mini](https://developers.openai.com/api/docs/models/gpt-4.1-mini) |
| 5 | `gpt-4o-mini`, `gpt-4o-mini-2024-07-18` | 128,000 | 16,384 | No | [GPT-4o Mini](https://developers.openai.com/api/docs/models/gpt-4o-mini) |
| 6 | `gpt-5.6-terra` | 1,050,000 | 128,000 | Yes | [Terra](https://developers.openai.com/api/docs/models/gpt-5.6-terra) |
| 7 | `gpt-6.2-sol` | 1,050,000 | 128,000 | No | [GPT-6.2 Sol](https://developers.openai.com/api/docs/models/gpt-6.2-sol) |
| 8 | `gpt-5.6-sol`, `gpt-5.6` | 1,050,000 | 128,000 | `gpt-5.6-sol` only | [Sol](https://developers.openai.com/api/docs/models/gpt-5.6-sol) |
| 9 | `gpt-6.3-astra` | 1,050,000 | 128,000 | No | [GPT-6.3 Astra](https://developers.openai.com/api/docs/models/gpt-6.3-astra) |
| 10 | `gpt-4.1`, `gpt-4.1-2025-04-14` | 1,047,576 | 32,768 | No | [GPT-4.1](https://developers.openai.com/api/docs/models/gpt-4.1) |
| 11 | `gpt-4o`, `gpt-4o-2024-11-20`, `gpt-4o-2024-08-06` | 128,000 | 16,384 | No | [GPT-4o](https://developers.openai.com/api/docs/models/gpt-4o) |

Sources reviewed on 2026-09-04, and the GPT-6 rows on 2026-12-22. OpenAI shut
down `gpt-5-mini` on 2026-12-11 and ends the `gpt-4.1` and `gpt-4o` rows on
[2027-01-14](https://developers.openai.com/api/docs/deprecations). Those four
don't reason, so `/think` sends them no reasoning setting. The unsupported families are identified from
the [OpenAI model catalog](https://developers.openai.com/api/docs/models/all) by
exact name or a hyphenated prefix; that check only ever rules models out. Other
aliases, older snapshots, new models and fine-tuned IDs stay usable as
unverified manual entries.

Anthropic, Gemini, Codex and Claude Code keep their providers' own order
(Anthropic's [Models API](https://platform.claude.com/docs/en/api/models/list)
lists newer models first). The "Also on Codex" column marks the IDs with limits
for ChatGPT via Codex; the API alias `gpt-5.6` is not a Codex model ID.

To support another model automatically, check its exact ID, text modality,
endpoint, streaming support, request options and limits in the provider's
documentation, then update `CloudModelCapabilities`, this page and
`CloudModelSelectionTests`.

## Limitations

- Compatibility says nothing about quotas, billing, plan access, answer quality
  or future availability; those are only known when you send.
- The OpenAI allowlist is a reviewed subset and needs manual updates as OpenAI
  releases models.
- Unknown models get short replies (4,096 tokens on the APIs) even if the provider
  supports more. Codex-listed models without a reviewed entry get conservative limits.
- Free models' limits are Google's and can change; see
  [Free-Models.md](Free-Models.md#limitations).
- Auto's routing uses keyword rules, so it can misjudge a prompt. Choose Local or
  Cloud to override it.
- Claude Code's aliases are assumed to take images; Claude Code doesn't report
  input types.
- The OpenAI, Anthropic and Gemini API tool streams are tested against
  fixtures written from the providers' documentation and, for Anthropic, streams
  recorded through Claude Code, not against live API streams: there were no API
  keys to record or evaluate them with. The tool-use eval ran through Codex and
  Claude Code, which serve the same model families.

## Tests

The tests use controlled network and process seams and need no API key, sign-in
or paid request:

- `CloudModelSelectionTests`: the OpenAI allowlist and fallback order, mixed and
  empty lists, cache filtering, saved and manual choices, compatibility feedback,
  and shared budgets.
- `CloudModeTests` and `CloudStreamingTransportTests`: request shapes, errors,
  the 24-hour cache, streaming, cancellation and partial output.
- `AutoRouterTests`: Auto's routing rules, including no `/search` stop when the
  local model chooses its own tools.
- `CloudRetryTests`: which failures are tried again, and what each error body means.
- `CloudToolLoopTests` and the `…ToolStreamAssemblerTests` in
  `CloudToolStreamingTests.swift`: each provider's streamed tool calls (text
  only, one call, several, text between calls, a stream cut mid-call) and its
  forced tool choice.
- `CloudReplyEndingTests`: every way a reply can end, on each API with and
  without tools, and the reply limits.
- `CodexSubscriptionTests` and `ClaudeCodeSubscriptionTests`: the subscription
  routes, sign-in, default models, `inputModalities` parsing and old caches, and
  the exact Codex `turn/start` input and Claude Code standard input with and
  without a screenshot.
- `ScreenRoutingTests`: screenshots reach image-capable subscription models and
  still need permission.
- `SubscriptionModelRefreshTests`: the daily schedule (first run, 24 hours,
  once after wake, an hour after a failure), skipped routes and the local
  ChatGPT and Claude Code gates, kept caches and lists, the quiet Codex install
  over an older, OpenAI-signed system Codex, the app server switching to a new
  Codex only when idle, and surviving a Codex that exits mid-write.
- `FreeModelsTests`: Free models' ranking, fallback, notices and Settings row.
- `EnigmaSettingsTests`: the cloud accounts, API keys and models in **Settings → Models**.

Run one suite with
`scripts/verify-xcode.sh test -only-testing:EnigmaTests/CloudModelSelectionTests`.
See [Testing.md](Testing.md).
