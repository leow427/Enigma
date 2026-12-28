# Slash commands

Slash commands are short words starting with `/` that you type into the message
field to turn on a tool for one message: capture the screen, search the web,
think harder, revise or translate selected text, or use Apple Messages. They
work anywhere in a message and are highlighted as you type.

## Commands

| Command | Shown description | What it does |
| --- | --- | --- |
| `/search` | Search the web | Searches the web for this message, even when automatic search wouldn't. Needs no key: search runs on this Mac (on Brave instead while a Brave key is saved). On ChatGPT or Claude Code, models that choose their own tools use the provider's own search. See [Web Search](Web-Search.md). |
| `/maps` | Find places in Apple Maps | Looks up places near you, or in a named area, with Apple Maps, and shows them on a map card under the reply. Wins over `/search`; can't be combined with attached files, `/messages` or a screenshot. See [Web Search](Web-Search.md#places-and-weather). |
| `/screen` | Ask about your whole screen | Captures every display, then asks about it. See [Screen](Screen-Skill.md). |
| `/snapshot` | Ask about part of your screen | Lets you drag out a region of the screen, then asks about it. |
| `/think` | Take longer, answer more carefully | Asks the model to reason more carefully for this answer, with a larger answer allowance on local models and a higher reasoning effort on cloud models that support it. Works with File Mode and `/messages` too. |
| `/edit` | Rewrite the selected text | With Selection Context attached, returns one revised version of the selected text in a card you can edit and use to replace the selection. See [Selection Context](Selection-Context.md). |
| `/translate` | Translate, into English by default | Translates the text you give, or the selected text when you give none. English unless you name another language, as in `/translate this to Spanish`. Always read-only. |
| `/messages` | Read, search and send Messages | Gives the model the Messages tools for this message only. It asks before a chat is read, and sending needs your approval. See [Messages](Messages.md). |
| `/compact` | Shorten this chat to free up room | Summarizes every turn of the chat with the selected model, whatever the chat's usage, and sends nothing else. Shows "Summarizing earlier messages…" while it runs, then "Earlier messages summarized" in the chat. With no complete turn it says "Nothing to summarize yet.", and if the summary fails, "Couldn't summarize earlier messages. Try again." In Auto it uses this Mac's model, or Auto's cloud model when there's none; a chat that used your files stays on this Mac, so with no local model it isn't summarized. In Cloud with every free model out of usage it uses this Mac's model too. See [Chat](Chat.md#compaction). |

Every command applies to the message it's in. The next message goes back to
normal behavior, including the automatic-search setting.

Capable models don't need commands at all: they get Enigma's tools on every
message and decide for themselves when to search, read Messages or propose an
edit. Typed commands still work there, as firm requests. See
[Models that choose their own tools](#models-that-choose-their-own-tools).

On other models you don't have to type most commands either: Enigma recognizes
them from the wording of your message and shows them as chips before you send.
Typing the command always works too. See
[Recognized commands](#recognized-commands).

## Typing and completing commands

Type `/` at the start of the message or after a space, or click the **/** button
in the composer, to open the list of commands. The list filters as you type,
ignoring case, and shows each command in monospace next to its description. With
selected text attached, `/edit` and `/translate` come first; without any, `/edit`
comes last. `/compact` is listed once the chat has messages. A command the list
leaves out still works when typed.

- **↑** and **↓** choose a command.
- **Tab** or **Return** completes it. Clicking a command does the same.
- **Esc** closes the list before it does anything else, such as hiding the panel.
  While an input method is composing text, it cancels that instead.
- **Shift-Return** inserts a new line. **Return** sends when the list is closed.

Completion replaces only the command at the caret, adds a space after it when
needed, and can be undone with **⌘Z**.

![The command list under the composer on the main page](images/composer-commands-paper.png)

In the main window the list opens below the composer while it sits in the middle
of an empty chat, and above it once the composer is docked at the bottom. In the
compact selection panel it opens below the input, or above it when the panel is
too close to the bottom of the screen.

![The command list in the compact selection panel](images/panel-commands-paper.png)

An empty chat also shows up to three example lines under the composer, such as
`/translate "Bạn khỏe không?" → "How are you?"`. Clicking one puts the command
into the message field. **Help** lists the screen, search, maps and thinking commands.

`/search` and `/maps` are always offered in the list and in Help: search needs no
setup.

## How commands are recognized

- A command must be its own word: at the start of the message or after
  whitespace, followed by a space, the end of the message, or punctuation
  (`. , ! ? ; :`). Case doesn't matter.
- Text in backticks or double quotes (straight or curly) stays literal, so you
  can write about `` `/think` `` without triggering it. A straight quote right
  after a digit doesn't count: `5"` is five inches. URLs, paths such as `/tmp/screen`,
  `\/think`, words such as `/thinker`, and unknown commands stay as typed.
- A command typed more than once counts once. Commands are removed from the
  text the model receives, except `/edit` and `/translate`, which stay at the
  start of the message so the model knows what was asked.
- If both `/screen` and `/snapshot` appear, `/snapshot` wins.
- If both `/edit` and `/translate` appear, `/translate` wins and the request
  stays read-only.
- `/compact` is an action on the chat, not part of a message: it's a command
  only when it's the whole draft, and the list offers it only then. With other
  text it stays as typed and is sent.

## Combining commands

Commands combine in any order, for example `/screen /search what changed in this
release?` or `/think /edit make it shorter`. Some combinations are blocked
before anything is sent:

- With files attached (File Mode), `/screen`, `/snapshot`, `/search`, `/maps` and
  `/messages` can't be used. Enigma shows: "Turn off Screen, Web Search, and
  Messages to work with your attached files." Attaching files also removes
  `/search` from the draft and any attached screenshot.
- `/messages` can't be combined with `/screen`, `/snapshot`, `/search`, `/maps` or an
  attached screenshot, so message contents never become a web search query.

Commands with nothing after them, such as `/search` or `/messages` alone, send
nothing: Enigma shows "Type your question after the command." and keeps the
draft. `/maps` alone says "There's nothing to look for." (`/screen`, `/snapshot`, `/edit`, `/translate` and `/compact` work on
their own.)

## Models that choose their own tools

Some models call tools well enough to decide for themselves: all three local
models in the catalogue, and the cloud models.
Each has a **native tools** flag; see
[Local models](Local-Model-Selection.md#native-tools) for the list. On a flagged
route, every message offers the model the tools that apply:

- a web search tool, when automatic search is on: Enigma's `web_search`, or on
  ChatGPT and Claude Code the provider's own search
  (see [Web Search](Web-Search.md#cloud-models-own-search));
- `find_places` (Apple Maps) and `get_weather` (Open-Meteo), when automatic
  search is on or `/maps` is typed (see
  [Web Search](Web-Search.md#places-and-weather));
- the Messages tools; without Full Disk Access, a call to one ends the request
  with the card that opens its settings if the question could be about your messages ("What did Sam send me?",
  `MessagesIntentPolicy.mayBeRequested`), and for any other question the model is told to answer without them;
- `save_file`, on every message without files or a screenshot attached (see
  [Saving files](Saving-Files.md));
- `read_page`, on the same messages, whether automatic search is on or off: it reads a
  link you typed or pasted in the chat, and no other (see
  [Web Search](Web-Search.md#links-you-paste));
- `propose_edit` and `propose_translation`, when Selection Context is attached.

The model picks a tool, writes its own arguments, or answers without one.
Nothing is recognized from your wording and no chips are shown. Reading a chat,
searching all your chats, and a web search, places lookup or weather check once
message text is in the chat each ask you first in a card (for ChatGPT's or Claude Code's own search, one card per
chat); see [Messages](Messages.md#permission-cards).

Typed commands still work, and turn a choice into a request:

| Command | On a flagged route |
| --- | --- |
| `/search` | `web_search` is offered even with automatic search off, and the model must call it first |
| `/maps` | `find_places` is offered even with automatic search off, and the model must call it first |
| `/messages` | The model is told you asked to use Messages. In Auto it still goes to the local model |
| `/edit` | The model must call `propose_edit`. Only a typed `/edit` replaces the selection automatically when **Put edits straight back** is on |
| `/translate` | The model must call `propose_translation`; the translation appears in the reply |
| `/think` | Unchanged |
| `/screen`, `/snapshot` | Unchanged: the capture is sent with no tools, as on other models |

"Must call" uses the provider's forced tool choice where it has one (OpenAI,
Anthropic without `/think` on models before Claude Opus 5.5, Sonnet 5.5, Fable
5.1 and Mythos 5.1, which reject it, Gemini, and `llama-server`'s `required`),
and an instruction at the end of your message everywhere, since Codex, Claude
Code, those Anthropic models and some local models can't force a tool or don't
always obey the forced choice.

Files attached keep File Mode's own tools, and a screenshot attached keeps
today's screen path with no tools. The conflicts in
[Combining commands](#combining-commands) apply to typed commands on every route.

## Recognized commands

This section applies to models without native tools, such as an imported GGUF; a
flagged model chooses its own tools instead. Enigma reads the wording of the
message you're typing and turns on the matching command for you, as if you'd
typed it. This is always on, with no setting for it; click a [chip](#chips) to
turn one command off for one message. It checks fixed English rules on this
Mac, with no extra model call. Rather than whole sentences, the rules look for
signals that together mark a request, so ordinary rewordings still count.

| Recognized | When your message says something like | Not recognized |
| --- | --- | --- |
| `messages` | A messaging word tied to a person or to your own messages, in a question or a read or send request: "what are the most recent messages from my dad", "has Dad replied yet", "catch me up on the group chat", "what was Alex's last text", "text Alex that I'm running late", "shoot Sam a text that I'm here", "let Mom know I landed via text" | Noun compounds ("text classification", "what does this error message mean"), other services ("send an email to Alex"), "send me a summary", how-to and advice questions ("how do I text …", "text my ex or not?"), replies in the news ("did Microsoft respond to the allegations"), pasted content ("Sam sent me this article, summarize it"), "my" things that aren't people ("read messages from my queue"), titles and slang ("the song Text Me Back"), this chat ("your last message", "summarize our conversation"), drafting and reviewing ("write a message to my landlord", "check the tone of my message to my boss"), and questions without a messaging word ("what did Sam say about dinner") |
| `messages`, as a follow-up | After a message that used Messages in this chat: "send it", "reply with sounds good", "tell her I'm on my way", "what about Alex?", "what else did she say" | A follow-up without one of these cues, such as "thanks!" |
| `search` | A question that automatic search would search for, such as "what's the latest AI news?" | Anything automatic search wouldn't search for |
| `think` | Think, reason or consider with a depth word ("think hard", "think it over", "consider this carefully before answering"), or an effort phrase: "take your time", "take a while to think", "don't rush", "be thorough", "be very careful with this one", "be meticulous", "go slow and verify each step", "step by step", "double-check your answer", "triple check the dates", "give this some serious thought", "go deep on this", "spend extra time on this", "use deep reasoning", "ultrathink", "use extended thinking"; and polite requests such as "can you think this through more carefully" | "I think …", "what do you think of this?", "do you think it will rain", "think of a name for my dog", "I'm thinking about buying …", "how to think critically", "think more positively", "what is deep thought", "it can take a while", "be thorough when cleaning a bathroom" |
| `edit` | With Selection Context attached: "rewrite this", "make it shorter", "make this more formal", "fix the grammar", "reword this", "proofread it", "tighten this up" | Anything without a selection; questions about the selection, such as "what does this mean?" |
| `translate` | With Selection Context attached: "translate this", "translate it to Spanish" | Anything without a selection |

`/screen` and `/snapshot` are never recognized, because they capture your
screen. "What's on my screen?" stays an ordinary question until you type the
command. The request a typed `/screen` or `/snapshot` sends after its capture
runs only the commands you typed: nothing else is recognized from its wording,
and it doesn't search automatically, since no chip was shown for it. Type
`/search` with the capture command to search. Other questions are answered
without search, except in Auto with Cloud set up, where a message that asks for
a web lookup ("look this up", "latest news", "current price" and similar) isn't
sent: Enigma keeps the capture and asks you to use `/search`. See
[How Auto decides](Cloud-Model-Selection.md#how-auto-decides).

### Chips

Each recognized command appears as a small chip in the composer bar, after the
`● local` or `○ cloud` indicator, in this order: `messages`, `search`, `think`,
`edit`, `translate`. In the compact selection panel the chips sit before the
route chip. The chips update as you type. Commands you type yourself get no
chip; they're highlighted in the text instead.

Click a chip to turn that command off for the message you're writing. It stays
off while you keep editing, and comes back for the next message, or when you
clear the field. VoiceOver reads each chip as "Recognized command: messages",
with the hint "Turns it off for this message".

The chips and Send use the same rules, so what the chips show is what Send does.

Chips appear only when the selected model has no native tools. In Local and Auto
they follow the local model, because Auto starts local; in Cloud, the cloud
model, or the local one while every free model is out. **Answer on this Mac** reads
the message again by the local model's rules. If Auto then sends a message with chips to a flagged cloud model, the
chips count as typed commands there.

### Conflicts

A command you type always wins, and a recognized command never causes an error.
When a recognized command would conflict, it's dropped without a chip:

- With files attached, `messages` and `search` aren't recognized.
- With a screenshot attached, or with `/search`, `/screen` or `/snapshot` typed,
  `messages` isn't recognized.
- When Messages is on, typed or recognized, `search` isn't recognized, so
  message contents never become a web search query.
- With `/translate` typed or recognized, `edit` isn't recognized, so the request
  stays read-only. A typed `/edit` also keeps `translate` from being recognized.

The conflicts between typed commands still show the errors described in
[Combining commands](#combining-commands).

### Automatic search

`search` is recognized only while **Search without being asked** is on in
**Settings → Abilities**, under **Search the web and find places**. The other recognized commands don't depend on it.

## Screen captures

`/screen` or `/snapshot` with a question captures first, then sends the question
with the capture. On its own, the command attaches the capture and waits for your
question. The attachment card offers **Retake** and **Remove**. If you change the
draft while a capture is in progress, nothing is sent automatically. See
[Screen](Screen-Skill.md) for permissions, OCR and cloud image consent.

## Privacy

Only the message you're typing can turn on a command, typed or recognized. Text
from a selection, a file, a screenshot, earlier messages or tool results can't
turn on search, editing or Messages, and quoted or backticked text stays
literal. The Messages follow-up reads only an in-memory note that the chat's
previous request used Messages, never the earlier text. Every recognized command
is shown as a chip before anything runs, and a recognized `messages` keeps every
safeguard of `/messages`: the Full Disk Access check, the one-time cloud notice,
Auto staying on this Mac, a card before a chat is read, and your approval for each message sent. On a flagged
route the model chooses its own tools, but Enigma's permission cards, not the
model, decide whether message text is read or a search leaves after a read; text
in a tool result can't answer a card. `/search` sends a query to the search sites (or Brave, while a key is saved);
`/messages` reads your local Messages database after you allow it, and needs your approval to send.

## How it works

- `Enigma/App/SlashCommand.swift`: `SlashCommand` is the one catalog of commands,
  their descriptions, and the parsing used for highlighting, completion and
  execution. `available()` lists every command.
  `tokens(in:)` and `removing(_:from:)` find and strip commands;
  `completion(in:selection:availableCommands:)` finds the command at the caret.
- `Enigma/App/SlashCommandComposer.swift`: `SlashCommandComposer` wraps an
  AppKit `SlashCommandTextView` that colors commands with the palette's
  `accentText`, handles the keys above, and shows the list
  (`EnigmaSlashSuggestions`, an opaque `menu` surface). The list opens in
  place under the window's character, so it marks itself with
  `.enigmaCharacterCover(cornerRadius:)`: the character isn't drawn or grabbed
  where the list covers it, and a click there picks the row. `CommandCompletionModel`
  tracks matches and the chosen row. `SlashCommandInsertion` lets the **/**
  button and example lines insert text at the caret.
- `Enigma/App/EnigmaComposer.swift` and `Enigma/App/EnigmaCompactPanel.swift`
  place the field in the main window and the compact panel.
- `Enigma/App/ComposerCommands.swift`: `ComposerCommands` resolves the
  typed commands in a draft. `ThinkCommand` handles `/think`, and
  `ThinkCommand.isRequested(normalized:)` recognizes a request to think harder.
- `Enigma/App/ComposerIntent.swift`: `ComposerIntent.resolve` combines the typed
  commands with the recognized ones, applies automatic search, dismissals and
  conflicts, and gives the chips (`inferred`) and the prompt to send. Matchers
  run on `WebSearchPolicy.questionText`, which drops quoted and code text.
  `Context.nativeTools` turns recognition off for a flagged route, and
  `recognizingCommands(false)` for the request sent after a typed capture.
- `Enigma/Chat/NativeTools.swift`: `NativeTools.isCapable` answers whether a
  route's model chooses its own tools; `isCapable(mode:…)` decides the chips.
- `Enigma/Chat/AssistantToolbox.swift`: `NativeToolPlan.make` turns the typed
  commands, attachments and settings into the turn's tool parts and required
  tool; `AssistantToolbox` merges them.
- `Enigma/Messages/MessagesIntentPolicy.swift`: recognizes Messages requests and
  follow-up cues.
- `Enigma/App/ComposerIntentChips.swift`: the chips. `AppShellView` holds the
  dismissed chips and passes them to both composers.
- `Enigma/App/ComposerSubmission.swift`: `ComposerSubmission.plan` decides what
  Send does from the resolved draft, including the File Mode and Messages
  conflicts, which only typed commands can cause.
- `Enigma/Chat/ConversationContext.swift`: `SelectionResponseMode` turns `/edit`
  and `/translate` into the selection instructions. `SelectionIntentPolicy`
  recognizes edit and translate requests.
- `Enigma/App/EnigmaMainWindowLogic.swift`: `SlashCommandExample` (example
  lines) and `KeyboardShortcutsHelp` (Help).

## Limitations

- `/edit` only changes behavior when Selection Context is attached. Without a
  selection, the message is sent as an ordinary question.
- Commands are English words and can't be renamed.
- Recognized commands follow English phrasings only. Unusual wording gets no
  chip; typing the command still works.
- `think` reads "step by step" as a request for care even when it's part of
  the topic, as in "step by step instructions to bake bread". Click the chip to
  send without it.
- `messages` can't tell a person's name from a company's: "has Meta replied?"
  on its own is recognized, while "has Meta responded to the fine" isn't.
- A Messages follow-up needs a cue such as "send", "reply" or "what about …" in
  the new message. A chat reopened from history starts without the follow-up.
- Help doesn't list `/translate`, `/messages` or `/compact`, and names `/edit` only
  in the shortcut that replaces the selection with its reply.

## Tests

- `EnigmaTests/ScreenCaptureTests.swift`: parsing at every position and case,
  literals and unknown commands, `/edit` and `/translate` combinations, caret
  completion with Unicode text, and capture with and without a question.
- `EnigmaTests/ScreenPipelineTests.swift`: commands in either order, once, with
  quoted text kept.
- `EnigmaTests/ScreenViewTests.swift`: the rendered list with a highlighted
  draft; the request after a typed capture runs only its typed commands, never
  searches automatically, still searches with a typed `/search`, and in Auto
  asks for `/search` when it needs a web lookup.
- `EnigmaTests/EnigmaMainWindowTests.swift`: example lines follow the available
  commands; the **/** button types a command.
- `EnigmaTests/WebSearchTests.swift`: `/search` is suggested without a saved key;
  removing `/search` returns to the automatic setting.
- `EnigmaTests/MessagesTests.swift` and `EnigmaTests/FileModeUITests.swift`:
  `/messages` parsing and `/translate` staying read-only in File Mode.
- `EnigmaTests/ComposerIntentTests.swift`: `MessagesIntentPolicyTests`,
  `ThinkIntentTests` and `SelectionIntentPolicyTests` cover the phrasings that
  are and aren't recognized, including quoted text and curly apostrophes;
  `ComposerIntentResolveTests` covers every conflict, dismissals, automatic search,
  follow-ups, speed, and no recognized commands or automatic search after a
  typed capture; `ComposerIntentChipsTests` renders the chips in both
  composers and in the shell.
- `EnigmaTests/ComposerIntentPhrasingTests.swift`: a corpus of realistic
  phrasings, each with the one chip it should get, and phrasings that get none.
- `EnigmaTests/AppShellStateTests.swift`: `ComposerSubmissionTests` plans
  recognized commands like typed ones, and routes flagged models to
  `submitNative`.
- `EnigmaTests/NativeToolPlanTests.swift`: the tools and required tool for every
  combination of typed command, attachment and setting on a flagged route.

Run them with `scripts/verify-xcode.sh test`. It leaves out the ones that show windows,
such as `ScreenViewTests`, `EnigmaMainWindowTests` and most of `ComposerIntentChipsTests`,
which run on GitHub: see [Tests that show windows](Testing.md#tests-that-show-windows).
