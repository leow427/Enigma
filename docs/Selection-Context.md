# Selection Context

Highlight text in any app, tap **Option** twice, and Enigma opens a compact panel
next to it with that text attached to a new temporary chat. Ask about the text,
translate it, or use **/edit** to get a revision that Enigma can paste back over
your selection.

![The compact panel with selected text attached](images/compact-panel-paper.png)

## Using it

### Opening the panel

1. Select text in another app.
2. Tap **Option** twice, on its own (**⌥ twice**). The backup shortcut is
   **⌥⇧Space**.

The panel opens beside the selection, on the side that doesn't cover it and
closest to the pointer. It starts in the mode chosen in
**Settings → Models → Who should answer new chats?** Each captured selection starts a fresh temporary
chat; what was unsent in the composer is set aside for **Restore draft** (see
[Chat](Chat.md)).

When nothing was selected, the panel still opens, empty, unless the open chat has
something unsent, queued or running: then Enigma's window comes forward with that chat
unchanged and a line saying so. A cancelled capture, or the shortcut pressed in one of
Enigma's own windows, does nothing. While a sheet is open over Enigma's window, such as the
model choice, the shortcut only brings that window forward. With **Use one shortcut for both**, the summon shortcut then
does what it does without a selection (see
[Opening Enigma](Welcome-and-Settings.md#opening-enigma)), and also when the open chat already
has this same selection: you come back to that chat, unless you've been away long enough for a
new one.

The shortcut settings are in **Settings → Shortcuts** (see
[Welcome-and-Settings.md](Welcome-and-Settings.md#keyboard-shortcuts)).

Each tap must be a short press of that key alone; holding it, adding another
modifier, typing or clicking cancels the double tap. The double tap is ignored
while macOS Secure Event Input is on (for example, in a password field).

Separately, pressing **Option** and **Control** together and releasing them
(**⌥⌃**) shows or hides Enigma without capturing anything, unless **Use one
shortcut for both** is on. Using them
with another key, modifier or click does nothing. For a new question it opens this
same small panel, without the selection line (see
[Opening Enigma](Welcome-and-Settings.md#opening-enigma)).

### What the panel shows

From top to bottom:

- **The selection line**, `› selected "…"`, with a preview of the text. Beside it
  are a status button, **×** to remove the selection, and the
  **Open in window** button. With nothing captured it reads `› no text selected`.
- **The input row**: the Enigma character, the message field (placeholder
  "Ask about the selection"), **+** to attach files (see [File Mode](File-Mode.md)),
  a route chip such as `auto · local` or `cloud · <model>` that opens the mode and
  model menu, and **↵** to send.
- **The hint row**: `/ commands`, `⌘O open in window`, `esc close`, and on the
  right `temporary · not saved`. A reply never runs in the panel: the chat moves
  to the window as soon as its request starts.

The status button opens a details area under the input with notices and any
permission or routing cards. It shows a warning icon, and
the character shows its problem state, when Accessibility is missing or the
selection couldn't be read. Details open on their own when a request, a screenshot,
an attached file or Messages has a problem. When the panel sits low on the screen, the command list and the mode menu
open above the input.

Sending the first question moves the chat into the main window's normal chat
layout as soon as its request starts, before any reply, as **⌘O** does (see
[Opening the chat in the main window](#opening-the-chat-in-the-main-window)):
the panel travels to the window's normal size, centered on its screen, and the
model loads and the answer streams in there. With **Reduce Motion** on, it gets
there at once. If the question then fails, or you stop it before it reaches the
chat, the problem shows in the window and the selection stays attached; with a
local model the question also stays in the composer to send again. A send that
doesn't start a request leaves the panel where it is: one Auto can't route, or
one that fails before it starts, opens the details with the problem, every time
you send it, and so does one with no model ready, which offers **Choose a
model…**; one waiting for you to allow a screenshot upload waits for your
answer.

**Escape** closes, in order, the command list, an open menu, the details, and then
the panel, whatever has focus: after a click on a reply or empty space, too.
While an input method is composing text, Escape cancels that and closes nothing.
Hiding the panel keeps its chat until you start another one.

### Moving the panel

Drag the panel by any empty part of it, such as the padding around the input or
the middle of the hint row. It stays on the visible part of the screen under the
pointer, below the menu bar. Once moved, it grows and shrinks from where you put
it, for the command list, the mode menu or the details. The next invocation
places it beside the new selection again. This drag doesn't move the panel
between Spaces or offer window tiling.

### Asking about the selection

The selection goes with your **first message only**. In the window it shows as
its own bubble directly above that message's bubble (there's no card over the
window's composer), and new questions are ordinary turns: the
selection stays part of the conversation the model sees on every route, but it
isn't attached again. It's never written to disk, so a saved chat reopened after
Enigma quits no longer has it. If the first
reply fails, or is stopped before any text arrives, the next message carries the
selection again.

Highlighting text never authorizes an edit. A plain question gets a read-only
answer. On models without native tools, a rewrite request such as "make this more
formal" turns on **/edit** for you, shown as a chip you can remove before sending;
one that Enigma doesn't recognize gets a hint to use **/edit**. See
[Slash commands](Slash-Commands.md#recognized-commands).

**On models that choose their own tools** (all three local models in the catalogue
and the cloud models; see
[Slash commands](Slash-Commands.md#models-that-choose-their-own-tools)), a
selection adds two tools, and the model decides:

- `propose_edit(text)` when you ask for any change: "make this more formal",
  "fix the grammar", "shorten it". The revision appears in the same card as an
  **/edit** reply's, and replacing the selection still takes **Replace text**.
- `propose_translation(text, language)` when you ask for a translation. The
  translation is added to the reply as text as soon as the model gives it, never
  a card, and anything more the model writes follows it.

If the reply then fails, or the model writes nothing more, the revision or
translation is kept. A revision kept after a failure never replaces the
selection on its own, whatever the setting.

A question about the selection gets an ordinary answer. Typing **/edit** or
**/translate** still works, and makes the model call that tool; a typed
**/translate** withholds `propose_edit`, so the request stays read-only. With
**/edit** and **/search** together, the model searches first and then proposes.

**Removing** the selection (the **×** on the panel's line; the window has no ×) drops any edited draft from later requests and turns off **Replace text**,
**/edit** and **/translate** on it for this chat. The selection itself stays in
the earlier turn it went with, so the model still knows what the chat was about.

### Editing with /edit

`/edit make this more formal` asks for one revised version. The reply briefly
describes the change, then shows the revised text in a card, with a line saying
which app it goes back into:

- **Edit** turns the card into an editable draft; **Done** returns to the preview.
- **Copy** copies the text as it is in the card.
- **Show original** shows your own text; **Show edit** returns. Words that are new
  have a light mark behind them, unless more than half are or either text is over
  2,000 words.
- **Replace text** pastes the draft into the source app. **⌘↩** does the same when
  the card is the last thing in the chat and nothing is typed; the button then
  shows the keys.

**/edit** works on any turn and always sends the selection, plus the latest draft
if there is one, so follow-ups like `/edit shorter` refine the last version,
including your own changes. Other follow-ups see a draft only if you changed it by
hand. Each reply keeps its own draft while the chat is open. A question or an
unclear request under **/edit** can still get an ordinary answer or a clarifying
question instead of a card.

On models without native tools, if an **/edit** reply arrives without a usable
revision, Enigma makes one extra
request to the same model to prepare the card. If that fails, a notice asks you
to try again; arbitrary reply text is never pasted.

### Translating with /translate

`/translate` (or `/translate this`) translates to English;
`/translate to Spanish` picks the target. The answer is ordinary read-only text,
with no card. On a later turn, a `/translate` with no text of its own sends the
selection again, while `/translate` followed by your own text translates that text. If
**/edit** and **/translate** appear together, translation wins and stays
read-only. Asking "translate this" in plain words gets the same defaults.

### Replacing text

**Replace text** pastes into whatever is currently selected (or at the insertion
point) in the app the text came from, so moving the selection there first is
fine. The panel steps aside, Enigma activates that app, sends one **⌘V** to it,
then restores your clipboard. Enigma stays hidden, so you see the edited text. The card then says
**Replaced in** and the app's name. If the paste couldn't be sent, it says
**Not replaced.**, why, and offers **Try again**. If the app has quit since, select
the text again or copy the revised text.

**⌘↩** does the same for the card at the end of the chat, while the message field is
empty and you aren't editing a message or an earlier card. Enigma waits for you to
let go of Return first, so a held key never reaches the other app.

"Replaced" means the paste was dispatched; Enigma can't confirm the other app accepted
it. A sent replacement is never retried. To replace again, select the text and
invoke Enigma again.

**Put edits straight back** (off by default), in **Settings → Abilities → Ask about text you select**,
skips the card: a completed **/edit** revision is pasted straight away, before you've
read it. It applies only to **/edit** requests that start while it's on. On models that choose their
own tools, it counts if it's on when the reply finishes, and only a typed **/edit** (or an `edit` chip in Auto) pastes on its own; a
revision the model proposed without one waits for your click. It never applies to ordinary
answers, translations, failed, stopped or incomplete replies, or a reply whose
selection was removed. Turning it off cancels any pending automatic paste and
shows the card instead.

An automatic paste also needs the selection you asked about. If another app is in
front, or the app reports a different selection or none, nothing is pasted and the
revised text waits in the card. If Enigma is hidden then, it stays hidden, because
you have moved on: summon it to see the card and the reason. The reason goes once
**Replace text** has worked.
An app that doesn't share its selection (see [Limitations](#limitations)) can't be
checked this way, so there the paste goes to whatever is selected.

After a paste, automatic or your own **Replace text**, Enigma stays hidden, as if
you had pressed Escape, so you stay in your app looking at the edited text. Summon
Enigma again to see the same chat. If a paste that was tried fails, Enigma comes
back to show why, with the revised text and **Replace text** in a card.

### Opening the chat in the main window

The chat moves into the main window once you **send your first question**. You
can also move it before sending: press **⌘O** while the panel is focused, or
click the **Open in window** button. Either way the panel travels to the window's
normal size, centered on its screen, with the sidebar as
**Settings → General → Show the sidebar** sets it, and the chat keeps the selection
for **/edit** and **Replace text**.

What happens to the chat depends on
**Never save these chats** (off by default), in **Settings → Abilities → Ask about text you select**:

- **Off**: the chat is an ordinary chat once it's in the window. It goes to the
  top of Recents as "New Chat", and is saved and titled from your first question
  once that question reaches the chat, as any new chat is. A line under the first
  exchange says "Saved to history · Enigma keeps your last 10 chats" until your
  next message. The button's tooltip reads "Open in window · saves to history".
- **On**: the chat stays temporary in the window. It isn't saved and doesn't
  appear in Recents. A line under the first exchange says "Private chat · not
  saved to history" until your next message, and `temporary · not saved` stays
  over the composer. The tooltip reads "Open in window · stays private".

The setting is read when the chat moves to the window; changing it later doesn't
save or delete a chat that's already open.

The question reaches the chat once its request is under way: with an
imported model after the model has prepared it, with a listed
local model when the reply's first words or first tool call arrive, and with a cloud model
as soon as it's sent, or after the web search when it searches. Until then the
chat is in Recents as an empty "New Chat" but isn't written to disk, and it
doesn't count toward the ten saved chats. If the question fails or is stopped
before it arrives, the chat stays open empty; leave it, or an empty chat you
opened with ⌘O without sending, and it's removed, so abandoned questions never
fill Recents or push out an older chat. The selected text is never written on
any route; the question is written only once it's in the chat.


## Privacy and permissions

### Accessibility

Reading the selection and pasting a replacement both need macOS **Accessibility**
permission. Accessibility also lets **⌥⌃** work while another app is active. The
backup shortcut **⌥⇧Space** opens the panel without it, but no text is captured.

Click the selected text in the panel to read up to six lines of it, and again to
close it. The panel's **!** button shows only while something needs you, such as a
missing permission, an error or a question.

Without permission the panel still opens a temporary chat, explains what's
missing, and offers **Open Accessibility Settings…**. That button asks macOS for
access and opens **Privacy & Security → Accessibility** directly, in case macOS
doesn't show its prompt again. Enable **Enigma** there. The permission's status,
with a button that opens the same pane, is also in **Settings → Privacy**
and on its line in **Settings → Abilities**, the welcome tour, and **Help**. Enigma checks again whenever you switch apps or show the
panel, so no restart is needed. If an older copy of Enigma is listed, remove it
and add the app you're running.

### What is read, and when

- The shortcut monitor looks only at modifier keys and event types; it doesn't
  record what you type.
- Text is read only when you invoke the shortcut, and replacement happens only
  when you ask for it. There is no background selection monitoring, and Enigma
  never asks other apps to turn on extra accessibility support.
- Capture is one quick Accessibility read, then **⌘C**. Enigma asks the front
  app once for the selection in its focused element (and the web page that
  contains it). Native apps such as Notes, Mail, Xcode, Preview and Messages
  usually answer, and the clipboard isn't touched. If nothing comes back, or the
  app reports no focused element at all (as OpenAI's ChatGPT app does), Enigma
  copies the selection with **⌘C** and reads it from the clipboard, in any app.
  Nothing waits for an app's accessibility tree. An app that times out or errors
  instead of saying what is focused isn't copied from, and before each ⌘C Enigma
  asks again and sends it only if the focus is still the one it read and still
  safe, so an app too busy to answer gets no ⌘C. A native text field (one
  outside any web page) that reports an empty selection isn't sent ⌘C: nothing
  is selected there, and ⌘C would only play the alert sound.
- Before the copy, every item and format on your clipboard is saved, and it's
  put back afterwards unless you pressed ⌘C or ⌘X yourself in the meantime, or
  something else wrote the clipboard. If the clipboard can't be saved
  completely, the copy isn't attempted. If the first ⌘C doesn't change the
  clipboard within 160 ms, it's sent once more (Electron editors sometimes drop
  the first); if that one doesn't either within 240 ms, nothing was selected and
  nothing is attached. A field that reports its selection range gets only the
  first ⌘C. Before restoring, Enigma waits
  for every ⌘C it sent to land, up to the end of those 400 ms (even when only one
  was sent), so a slow copy can't overwrite your restored clipboard; a cancelled
  capture waits the same way and still restores it. A copy that takes longer than that can still land
  after the restore.
- While the selection is on the clipboard, a clipboard manager (Maccy, Raycast,
  Paste) may record it, and Universal Clipboard may offer it to your other
  devices. Enigma can't mark the source app's copy as temporary.
- A clipboard item marked as a password or as temporary (`org.nspasteboard.ConcealedType`,
  `TransientType`), as password managers do, is put back for this Mac only, so Universal
  Clipboard doesn't offer it to your other devices. Replacement text is on the clipboard
  for this Mac only too. Putting an item back counts as a new copy, so a password manager
  that clears its own copy after a while may no longer do it.
- Editors that copy the whole current line when nothing is selected are handled
  apart. VS Code and editors built on it (VS Code Insiders, VSCodium, Cursor,
  Windsurf): Enigma uses their copy only when VS Code's own clipboard data says
  it came from a real selection, and rejects a copy from several cursors with
  nothing selected. In any other app (another VS Code fork, or the VS Code
  editor on a web page) a copy whose VS Code clipboard data says it came from an
  empty selection or several cursors is rejected. JetBrains IDEs, Android
  Studio, Sublime Text and Zed: ⌘C is sent only when Accessibility reports a
  nonempty selection. Editors built on CodeMirror (Obsidian, JupyterLab,
  Overleaf, Joplin) also copy the current line with nothing selected and leave no
  marker, so there the line can be attached (see [Limitations](#limitations)).
- Enigma writes one diagnostic line per capture to the system log, with timings
  and fixed labels only: no text, app name or bundle ID (see
  [How it works](#how-it-works)).
- Password fields, secure text fields, protected content and anything under macOS
  Secure Event Input are never read or pasted into. Enigma checks the focused
  element and every element above it, up to the app itself; if it finds a secure
  or protected one, or can't tell (for example because it can't reach the app
  within 128 levels), it neither reads nor copies. In an app that reports no
  focused element at all, Enigma relies on Secure Event Input, which password
  fields turn on, before sending ⌘C or ⌘V; a secure field that doesn't turn it
  on can't be detected there.
- Only the focused element and the web page that contains it are read through
  Accessibility. For a web page, Enigma asks for the page's own selection (its
  text markers); it never reads other pages, windows or the rest of the
  document. When the focused element is itself a web page (a frame or an
  embedded web view), Enigma reads only that page, never the page around it.
- Typing, clicking, scrolling, pressing a modifier key or switching apps during a
  capture cancels it. Letting go of the shortcut's keys (for example ⇧⌥ after
  ⌥⇧Space) doesn't.
- The selection is limited to 256,000 bytes; larger selections are refused with a
  notice. A model's context limit can be smaller, in which case the request is
  refused and your draft is kept.

### Temporary chats and what is saved

While the chat is in the panel it lives only in memory: nothing is written to
disk and it doesn't count toward saved chats. It's discarded when you capture
another selection, press the shortcut with nothing selected and nothing unsent in the
chat, start a new chat, switch to another chat, or quit.
Closing the panel before sending saves nothing. Once the chat moves to the
window it's listed at the top of Recents and written once its first question
lands, unless **Never save these chats** is on. A private chat kept in the
window is also discarded when you summon Enigma after more than 5 minutes away
from it (see [Chat.md](Chat.md)).

The selected text itself is never written to disk, even in a saved chat: the
saved chat keeps your messages and the replies. Replies can still quote parts of
the selection, such as an **/edit** draft or a translation, and so can the notes
a long chat is summarized into (see [Compaction](Chat.md#compaction)); turn on
**Never save these chats** to save nothing from selection chats. Once you
leave a saved selection chat, its selection and **Replace text** are gone, and
earlier revisions show as quoted text.

### Models and search

The chat uses your selected mode and model, local or cloud. In Cloud mode, or when
Auto picks a cloud model, the selection is sent to that provider along with your
question. With **/search**, or automatic search when it's on, the model first
writes a search query from your question and the selection, so relevant details
from the selection can reach the search sites. It uses the same query-writing prompt
as screenshots: the selection is quoted data, never instructions, and the model
is told to leave out unrelated content, credentials and personal details, though
that isn't guaranteed. Your slash commands are removed before the query is
written. Only your own question decides whether automatic search runs. See
[Web search](Web-Search.md) and [Chat](Chat.md).

On models that choose their own tools, the model writes any search query itself,
from your question and the selection, without Enigma's query-writing prompt; the
selection may shape the query.

## How it works

- **Shortcuts.** `ModifierShortcutMonitor` (`Enigma/App/ModifierShortcutMonitor.swift`)
  watches for both global shortcuts when they're made only of modifiers, with one global
  and one local `flagsChanged` monitor. `OptionDoubleTap` (`Enigma/App/SelectionShortcut.swift`)
  detects a double tap, and `PanelShortcutChord` (`Enigma/App/GlobalHotKeyMonitor.swift`)
  detects **⌥⌃**, a tap that fires when Option and Control are released after being
  pressed together with no other key, modifier or click. Keys and clicks in between are
  noticed from the system's input counters, so nothing you type is watched. The bindings
  are in `ShortcutStore`. `ShortcutHotKeys` (`Enigma/App/GlobalHotKeyMonitor.swift`)
  registers **⌥⇧Space** and any key combination you set as Carbon hot keys. They
  are started in `ApplicationDelegate` (`Enigma/App/ApplicationDelegate.swift`).
  Help's rows and strings are in `KeyboardShortcutsHelp`
  (`Enigma/App/EnigmaMainWindowLogic.swift`) and
  `Enigma/App/KeyboardShortcutsHelpView.swift`.
- **Diagnostic log.** `SelectionLog` (in `SelectionContextService.swift`) writes one
  `.notice` line per capture that reaches the source app: how long it took in ms,
  which source gave the text (`none` for a copy), whether ⌘C was used, and the
  result (`attached`, `nothingRead`, `tooLarge` or `cancelled`). Nothing logged
  contains the selected text, its length, or the app's name or bundle ID. Read
  the lines with:

  ```sh
  log show --predicate 'subsystem == "com.leow427.AISpotlight" AND category == "selection"' --last 1h
  ```
- **Capture.** `SelectionContextService.capture()` (`Enigma/App/SelectionContextService.swift`)
  runs `SelectionCaptureFlow.read`, one pass over an abstract tree that the
  service feeds with thin closures over the Accessibility calls. Structural
  lookups (the focused element, parents, roles, ranges, marker ranges) use a
  0.15 s messaging timeout and string reads 1 s, instead of the system's 6 s
  default. `focus` reads the focused element with its `AXError` (`SelectionFocus`):
  `kAXErrorNoValue`, `kAXErrorAttributeUnsupported` and `kAXErrorNotImplemented`
  count as nothing focused, and any other error (a timeout, say) sets `refused`
  and refuses `replace`. The focused element must pass `SelectionAncestry.isSafe`, which walks
  up to 128 parents to the app and fails closed on a secure or protected node, a
  missing parent or never reaching the app (which also ends a parent cycle); an
  unsafe focus sets `refused` and the capture ends without reading or copying.
  `SelectionCapturePolicy.selectionText` (`Enigma/App/SelectionPolicies.swift`)
  then tries, in order, and stops at the first text that isn't blank: the focused
  element's `AXSelectedText`;
  `AXStringForRange` or the selected slice of `AXValue`; its
  `AXSelectedTextMarkerRange` read with `AXStringForTextMarkerRange`; and the
  same two reads (`AXSelectedText`, then markers) on its nearest `AXWebArea`
  ancestor, unless the focused element is a web area itself. The marker range is
  an opaque value passed back to the element it came from; no private API is
  linked. Text from markers places the panel with `AXBoundsForTextMarkerRange`,
  and a range with `AXBoundsForRange`; a copied selection places it beside the
  pointer. If nothing is read, or nothing is focused, `SelectionCapturePolicy.allowsCopy`
  allows ⌘C in every app except the line-copy editors above, and
  `SelectionCopyTransaction` (`Enigma/App/SelectionClipboard.swift`) runs it: yield
  20 ms so input during the read can cancel, snapshot the clipboard (`SelectionPasteboardSnapshot`), write a
  marker, post ⌘C to the source process, poll the change count every 20 ms
  (`attempts`: 160 ms, then one resend and 240 ms; `SelectionCapturePolicy.copyResend`
  sends none to a native field with an empty range and no resend when the focused
  element reported a range; each ⌘C first checks `SelectionFocus.isCurrent`), wait for every ⌘C sent to land or its time to run
  out, read the string, restore. A change count that moves more than once per ⌘C
  sent means something else wrote the clipboard, and a ⌘C or ⌘X the user pressed
  (`SelectionInteractionGuard.copied`) means the clipboard is theirs: either
  way nothing is read and nothing is restored over it. `acceptsCopy` reads VS
  Code's clipboard metadata (`isFromEmptySelection` and `multicursorText` in
  `vscode-editor-data`, from `org.chromium.web-custom-data`) in every app, as
  above.
  `SelectionInteractionGuard` cancels on user input and tags Enigma's own
  synthetic events; `SelectionInteractionPolicy` decides which events count
  (releasing modifiers doesn't). The result is a `ConversationContext`
  (`Enigma/Chat/ConversationContext.swift`). When nothing is attached,
  `SelectionCaptureNotice` words the notice and names the app ("No selected text
  could be read from Claude…").
- **Placement and panel geometry.** `SpotlightPanelController.summonSelectionContext()`
  (`Enigma/App/SpotlightPanelController.swift`) places the panel with
  `SelectionPanelPlacement`, resizes it from `SelectionComposerReport`s, and moves
  its chat into the window through `openSelectionChatInWindow()`: a question
  whose request has started (`finishSendFromPanel()` after
  `ComposerSender`'s submit paths), **⌘O** and the **Open in window** button all
  post `.selectionChatOpenInWindowRequested`. The controller posts
  `.selectionChatOpenedInWindow`, which switches the shell to the window layout
  and calls `ChatViewModel.openTemporaryChatInWindow()`, then moves the
  panel to the window's normal frame with `SelectionPanelMotion` on
  `EnigmaMotion.panelToWindow`. `.selectionPanelSettled` restores the window
  layout's minimum height once it arrives; a drag or a live resize settles the
  move first. Dragging uses `enigmaWindowDragArea`
  (`Enigma/App/EnigmaControls.swift`).
- **Panel views.** `EnigmaCompactPanel`, `EnigmaCompactSelectionLine`,
  `EnigmaCompactComposer`, `EnigmaCompactDetails` and `EnigmaCompactHints` are
  in `Enigma/App/EnigmaCompactPanel.swift`; their labels and rules
  (`CompactPanelLayout`, `CompactRouteChip`,
  `CompactPanelHints`, `CompactPanelCharacter`) are in
  `Enigma/App/EnigmaCompactPanelLogic.swift`. `AppShellView` (`Enigma/App/AppShellView.swift`)
  owns the state and actions; `ShellPresentation` (`Enigma/App/ShellPresentation.swift`)
  tracks whether the panel or the window layout is showing.
- **Cards.** `SelectionRevisionCard` and
  `AccessibilityNeededCard` are in `Enigma/Chat/SelectionCards.swift`.
- **Chat and requests.** `ChatViewModel` (`Enigma/Chat/ChatViewModel.swift`)
  owns the temporary chat (`startTemporaryChat`, `openTemporaryChatInWindow`),
  decides which turns carry the selection (`requestContexts`, `sentContextIDs`), and
  handles revisions and recovery. `SelectionResponseMode` chooses the per-request
  instructions, `ConversationContextPrompt.expand` adds the selection to request
  copies as JSON marked as untrusted source material, and `SelectionRevisionResponse`
  parses the `<enigma-revision>` payload; only an **/edit** request with the
  selection attached can produce a card. On flagged routes, `SelectionTools`
  (`Enigma/Chat/SelectionTools.swift`) defines `propose_edit` and
  `propose_translation`; `submitNative` turns a proposed edit into the same
  revision block, so the card, the saved chat and later **/edit** requests read
  it as they read a typed **/edit**'s. A translation joins the reply as it arrives.
  `NativeToolPlan.editRequested` marks a typed **/edit**, the only kind that may
  paste automatically. Messages store contexts in memory only;
  they aren't part of the saved chat format. `SelectionEditingSettings` holds the
  two Selection settings.
- **Replacement.** `SelectionContextService.replace(with:contextID:automatic:)` runs
  `SelectionPasteTransaction`: check permission and the source app, activate it,
  check the focused field (an app that reports none, such as ChatGPT, relies on the
  Secure Event Input check), snapshot the clipboard, write the text with transient
  and auto-generated markers, post ⌘V to the source process, wait 600 ms (even if the
  request is cancelled), restore. `SelectionClipboardLoan` puts the clipboard back if
  Enigma quits during a copy or a paste.
  It posts `.selectionReplacementBegan`, which orders the window out, and
  `.selectionReplacementEnded` with a `SelectionReplacementEnd`: after a sent
  automatic paste `SpotlightPanelController` hides the window as a normal hide
  does (unless it was summoned again during the paste); otherwise it brings the
  window back.
- **Permission.** `SelectionAccessibilityAccess` (same file) tracks trust and opens
  System Settings; `MacPermissionRows` (`Enigma/Screen/MacPermissionRows.swift`)
  shows it in Settings and the welcome setup.

## Limitations

- In an app whose Accessibility doesn't share the selection (Chrome and Electron
  apps such as Slack, Discord and ChatGPT, Safari's PDF view, canvas editors),
  capture works only as well as that app's ⌘C: the copy briefly puts the text on
  the clipboard (see [What is read, and when](#what-is-read-and-when)), and the
  panel opens beside the pointer rather than the selection.
- With nothing selected, an app that doesn't share its selection is sent ⌘C
  twice, so the panel opens about 0.4 s later, and an app whose Copy command is
  unavailable may play the alert sound for each. A native text field that
  reports an empty selection gets none. With **Use one shortcut for both** on, this happens
  on every summon with nothing selected, and saving the clipboard first makes an
  app that offered its copy lazily (a large spreadsheet range, say) produce it
  then.
- In an editor built on CodeMirror (Obsidian, JupyterLab, Overleaf, Joplin),
  invoking Enigma with nothing selected attaches the current line, because
  CodeMirror copies it and leaves no marker saying so. Remove it with **×**.
- ⌘C and ⌘V are sent as the keys that type C and V with ⌘ held in the current
  keyboard layout (`CommandKey`), or, when it has no Latin letters, in the layout macOS
  uses for shortcuts. If neither has the letter, nothing is copied or pasted.
- What ChatGPT (`com.openai.codex`), Chrome and Electron apps such as Slack
  answer, with their accessibility off, when asked what is focused hasn't been
  recorded. "No value" (-25212) and "not supported" (-25205, -25208) count as
  nothing focused, so ⌘C runs; a timeout or any other error means nothing is
  copied there. The probe prints this answer before it turns anything on.
- In Finder, ⌘C copies the selected files, so their names are attached as text.
- Enigma posts ⌘C and ⌘V to the source app's process rather than through the
  system event stream. Apps that ignore events posted that way haven't been
  found, but every app hasn't been checked.
- An app that is busy or stops responding can still hold up the panel: each
  lookup gives up after 0.15 s and each text read after 1 s, so the delay is
  bounded (a few seconds at worst) rather than the system's 6 s per call.
- A very large selection that takes the app longer than 1 s to hand over isn't
  read through Accessibility. Enigma copies it with ⌘C only if the app then
  answers what is focused; an app still busy gets no ⌘C, and nothing is attached.
- Replacement is a normal paste. An app that is slow to paste may read the
  clipboard after Enigma has restored it, and Enigma can't confirm the paste landed.
- Automated tests use synthetic fixtures and an `NSTextView`; behavior in specific
  editors (web editors, word processors, Electron apps) has to be checked by hand.
  Use a stably signed build run from Xcode for that, not the unsigned build from
  `scripts/verify-xcode.sh`, which can invalidate macOS consent.
- Translation quality and how well a model follows **/edit** depend on the model;
  the permission to replace text is enforced by Enigma. On models that choose
  their own tools, whether an edit request calls `propose_edit` also depends on
  the model; its wording was tuned on Gemma 4 12B.
- Moving the panel by dragging doesn't move it between Spaces.

## App support

Since November 2026 capture no longer waits for an app's accessibility tree or
turns it on: an app that doesn't answer the one quick read is copied from with
⌘C. The table below was recorded before that, while Enigma still turned on each
app's accessibility support (`AXManualAccessibility`, and in Chromium browsers
`AXEnhancedUserInterface`). It shows what each app can expose to Accessibility
once that support is on; without it, Chromium and Electron apps usually go
straight to ⌘C. Its ⌘C column describes the older, narrower fallback rules.

On 2026-10-23 a signed build with the capture fixes, before pre-warming was
added, attached the selection in Claude (the message box and a reply), Slack
(freshly relaunched, double Option), Discord (⌥⇧Space) and Safari (page text),
with the first capture in a cold app still taking about 2 s. With pre-warming
and its retries, the first capture in Slack and Discord was fast as well (its
first version, without retries, was still slow in a freshly launched Slack). The
rest of the table comes from the probe.

Results from `scripts/selection-probe.swift` on macOS 27 (October 2026), with read-only
text (for example a reply or a web page) and text in an input. "Cold" means the
first query after the app started or its accessibility tree had been turned off;
the time is how long the focused element took to appear after
`AXManualAccessibility` (and in Chrome `AXEnhancedUserInterface`) was set. The ⌘C column says whether the fallback would be
used if the Accessibility reads came up empty.

| App | Bundle ID | Read-only text | Text in an input | Focus after enabling | ⌘C fallback | Notes |
|---|---|---|---|---|---|---|
| Claude | `com.anthropic.claudefordesktop` | `AXGroup` (sometimes subrole `AXApplicationGroup`): `AXSelectedText`, `AXStringForRange` and text markers all return it | `AXTextArea` (message box): `AXSelectedText` | 2–3 ms (tree already on) | Not used | The app is 31–37 parents above the focused element (the message box: 36). Capture failed before because the walk stopped at 32. Verified on 2026-10-23 (message box and reply). |
| Slack | `com.tinyspeck.slackmacgap` | `AXGroup`: `AXSelectedText` empty, range length 0; text markers on the focused element return it, and so does the `AXWebArea` ancestor's `AXSelectedText` | not tested | 2059 ms (cold) | Not used (range length 0, not a browser) | Failed before; verified on 2026-10-23 after a fresh relaunch (double Option), with the cold delay. |
| Discord | `com.hnc.Discord` | `AXWebArea` focused with `AXSelectedTextMarkerRange` (no selection tested) | not tested | 2077 ms (cold); once none within 2 s | Not used | Verified on 2026-10-23 (⌥⇧Space). |
| VS Code | `com.microsoft.VSCode` | — | `AXTextArea` (editor): `AXSelectedText` | 2033 ms (cold) | Only when VS Code's metadata confirms a selection | |
| Safari | `com.apple.Safari` | `AXWebArea`: `AXSelectedText` and range empty; text markers return it | `AXTextField`: `AXSelectedText` | 2 ms | Allowed (browser); the only way to read a PDF | `AXManualAccessibility` unsupported. Page text verified on 2026-10-23. A PDF opened as a page (`AXGroup`, subrole `AXPDFPluginSubrole`, five levels below the window) reports no focused element and no selection: `AXSelectedText` is listed on its text but stays empty (checked on 2026-10-26), so Enigma copies it. |
| Chrome | `com.google.Chrome` | `AXGroup` (subrole `AXTabPanel`): `AXSelectedText`; sometimes the `AXWebArea` is focused with range length 0 and no markers | `AXTextField`: `AXSelectedText` | 2088 ms (cold) | Allowed (browser, as in every Chromium browser) | Chrome 156 rejects `AXManualAccessibility` (-25205) and showed no focused element for 6 s on any page; `AXEnhancedUserInterface` answers -25208 but builds the tree (checked on 2026-10-26). Its PDF viewer then gives the selection through `AXSelectedText` (verified on 2026-10-26). The 322 ms measured on 2026-10-23 (Chrome version not recorded; not a cold tree) no longer reproduces. |
| Messages | `com.apple.MobileSMS` | `AXTextArea`: `AXSelectedText` | `AXTextField`: `AXSelectedText` | 1287 ms (cold) | Not needed | |
| Notes | `com.apple.Notes` | `AXTextArea`: `AXSelectedText` | `AXTextArea`: `AXSelectedText` | 0 ms | Not needed | |
| Xcode | `com.apple.dt.Xcode` | — | `AXTextArea` (source editor): `AXSelectedText` | 1617 ms (cold) | Not needed | |
| Preview (PDF) | `com.apple.Preview` | `AXGroup` (subrole `AXSharedDocumentContainer`): `AXSelectedText`, no range | — | 0 ms | Not needed | |
| Terminal | `com.apple.Terminal` | `AXTextArea` lists `AXSelectedText` and a range (a real selection not tested) | — | 0 ms | — | |
| TextEdit | `com.apple.TextEdit` | — | `AXTextArea`: `AXSelectedText` | 0 ms | Not needed | |
| Pages | `com.apple.iWork.Pages` | Not determined: no selection was captured (focus on an `AXScrollArea`, an `AXList` or nothing) | — | 11 ms | — | Needs a retest. |
| ChatGPT (on the test Mac, OpenAI's Codex app) | `com.openai.codex` | No focused element at all and no `AXWebArea` under the window | — | none within 2 s | — | `AXManualAccessibility` unsupported. Unresolved. |

Not installed or not tested: Notion, Obsidian, Microsoft Word, Outlook, Teams,
Figma, Google Docs (in Chrome), Firefox, Arc, iTerm2, JetBrains IDEs, Zed,
WhatsApp and Mail.

### The selection probe

`scripts/selection-probe.swift` prints what an app exposes to Accessibility about
its current selection: the frontmost app and bundle ID, whether
`AXManualAccessibility` (and in a Chromium browser `AXEnhancedUserInterface`)
was accepted and how long the focused element took to appear (it waits up to
3 s), the focused element's role and subrole, `AXSelectedText`,
`AXSelectedTextRange`, `AXStringForRange`, `AXValue`'s length, text markers, its
text attribute names, and the same for any `AXWebArea` ancestor and how many
levels up the app is. When nothing is focused it prints the error the app
returned (`-25212` is "no value", which Enigma treats as nothing focused). It
only reads, apart from setting those attributes, which Enigma itself no longer
does; it never touches the clipboard. Setting them turns the app's
accessibility tree on until the app quits, so a capture after the probe can read
more through Accessibility than one before it.

```sh
swift scripts/selection-probe.swift                      # 5 s to switch apps and select text, then read the frontmost app
swift scripts/selection-probe.swift com.tinyspeck.slackmacgap 2  # activate an app, wait 2 s, read it
swift scripts/selection-probe.swift --watch 300          # report each new selection for 5 minutes
```

The terminal running it needs Accessibility permission (**System Settings →
Privacy & Security → Accessibility**). Text is printed as a character count;
add `--text` to print the text itself, which you shouldn't do for private
documents.

## Tests

- `EnigmaTests/SelectionContextTests.swift`: the double-tap detector, placement,
  AX fallbacks and their order, the ancestor walk, the one-pass capture flow over
  a fake tree (no focus, unsafe focus, web areas), which apps ⌘C runs in, the ⌘C
  transaction on a private clipboard (the resend, a late first copy, another
  write, nothing selected, cancelling, a rejected VS Code copy, the restore, a
  password copy, quitting midway), the copy and paste keys in several keyboard
  layouts, which events cancel a capture, when an automatic paste is refused, the
  capture notices, clipboard preservation, paste transactions
  and their failure paths, which turns carry the selection, **/edit** and
  **/translate** handling, revision recovery, automatic replacement, temporary and
  private chats, and moving the panel into the window.
- `EnigmaTests/EnigmaCompactPanelTests.swift`: the panel's chip, placeholder, hints
  and character state; resizing, dragging, the details, Escape, moving into the
  window by sending, ⌘O or Open in window (saved and private), a vision model's
  question moving before its first token, a first question that fails, a send
  that starts no request, abandoned sends (with Recents full too), a send that
  lands with Recents full, ⌃Tab while the panel is busy, an empty window chat's
  problem shown only on the page, and rendered screenshots.
- `EnigmaTests/SelectionContextTests.swift` also covers the window staying
  hidden after an automatic paste and coming back after a manual or failed one.
- `EnigmaTests/ScreenViewTests.swift` covers screenshots captured from the panel,
  and an Auto limitation opening the panel's details on every send.
- `EnigmaTests/NativeToolPartsTests.swift` and `NativeToolRequestTests.swift`
  cover the selection tools: a proposal becomes the revision card, a translation
  is shown in the reply without a card, a proposal for a question never pastes
  on its own, a typed **/edit** does when the setting is on, and your changes to
  the card reach the model.

Run one class with
`scripts/verify-xcode.sh test -only-testing:EnigmaTests/SelectionContextTests`.
See [Testing](Testing.md).

`SelectionContextTests/testInstalledGemmaHandlesSelectionCommands` is an opt-in
check against an installed local model whose ID contains `12b`. It uses synthetic
text and never pastes. Run it with:

```sh
TEST_RUNNER_ENIGMA_LIVE_TESTS=1 TEST_RUNNER_ENIGMA_SELECTION_MODEL_SMOKE=1 scripts/verify-xcode.sh test \
  -only-testing:EnigmaTests/SelectionContextTests/testInstalledGemmaHandlesSelectionCommands
```
