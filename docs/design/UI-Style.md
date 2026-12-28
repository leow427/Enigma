# UI Style Specification

Enigma's interface uses two themes, Light (paper) and Dark (graphite), on opaque
surfaces, with one flat, hand-drawn character for personality. The code calls
them `.paper` and `.ink`, the names they were first saved under. This file is the reference
for every screen. The full design record, with the reasoning and the
interactive mockups, is in
[docs/design/ui-revamp/README.md](ui-revamp/README.md).

## Direction

- **Warm and plain, not glossy.** Every surface is opaque. There is no
  backdrop blur, material, gradient, glow, or shadow. Menus and the model
  picker are solid, so text is always readable.
- **One character.** A small lime creature is the only decoration. Everything
  around it stays quiet.
- **Keyboard first.** Commands, metadata, shortcuts, and hints are set in
  monospace, like command lines.
- **No boxes around lists.** History rows and Settings navigation are plain
  text. The selected item has a small dot and darker text, not a filled
  capsule. In Settings only the row that's open, the question on Models and
  the drawing on Privacy sit on a card (below).

## Themes and color tokens

Appearance is Light, Dark or Match your Mac in Settings → General (key
`enigma.appearance`, default System). System follows the Mac. Every window
and sheet applies it at its root with `.enigmaTheme(_:)`, which sets the
palette in the environment and the matching color scheme.

Colors come only from the palette in the environment
(`@Environment(\.enigmaPalette)`), defined in
`Enigma/App/EnigmaTheme.swift`. Translucent tokens are the base color at the
given opacity.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `background` | `#F3EEE4` | `#151716` | Window and chat canvas |
| `sidebar` | `#E8E1D3` | `#0F1110` | Sidebar and Settings navigation |
| `surface` | `#FCFAF5` | `#212524` | Composer, compact panel, cards |
| `menu` | `#FFFFFF` | `#2C302F` | Menus and the model picker, always opaque |
| `userBubble` | `#E6DFD0` | `#2B2F2D` | The person's own messages |
| `textPrimary` | `#211E19` | `#ECEEEA` | Body text |
| `textSecondary` | `#5B554A` | `#AEB4AE` | Supporting text |
| `textTertiary` | `#827B6D` | `#949A94` | Timestamps, placeholders, hints |
| `hairline` | `#24201A` at 10% | `#ECEEEA` at 9% | Row dividers |
| `border` | `#24201A` at 18% | `#ECEEEA` at 16% | Window, card, and menu edges |
| `hover` | `#24201A` at 5% | `#ECEEEA` at 6% | Hover fill |
| `accent` | `#3F5A12` | `#C6E85A` | Send, primary buttons, switches |
| `onAccent` | `#F5F8EA` | `#14180A` | Text and icons on `accent` |
| `accentText` | `#4A6A14` | `#C3DF6E` | Command names, selection dots, links, the What's new? label |
| `characterBody` | `#C3DE5E` | `#A6C83E` | Character fill |
| `characterInk` | `#211E19` | `#ECEFE6` | Character outline, legs, antenna |
| `warning` | `#E0A33B` | `#E8A93A` | The character's error state |
| `contextHigh` | `#B8800F` | `#E8A93A` | The context ring from 70% (3:1 on `surface`) |
| `contextFull` | `#B3261E` | `#F28478` | The context ring from 90% |
| `contextTrack` | `#24201A` at 14% | `#ECEEEA` at 17% | The context ring's unfilled part |
| `codeKeyword` | `#8A3B6E` | `#D9A3CC` | Code keywords; terminal commands |
| `codeString` | `#3F6B1A` | `#B4D480` | Code strings; terminal paths |
| `codeNumber` | `#A04A12` | `#E3B083` | Code numbers |
| `codeComment` | `#6E685C` | `#949A94` | Code comments |
| `codeType` | `#1D6375` | `#8CC6D6` | Code types; terminal flags |
| `codeVariable` | `#3A4FA0` | `#B2BCF0` | Code variables, JSON keys, CSS properties |
| `controlEdge` | `#857E6E` | `#747A74` | The edge of an outlined button, a field and a switch that's off (3:1) |
| `statusLocal` | `#4A6A14` | `#C3DF6E` | ● and the words for this Mac |
| `statusCloud` | `#1F5C99` | `#8FBFF0` | ○ and the words for the cloud |
| `success` | `#4A6A14` | `#C3DF6E` | ● and the words for what's on or done |
| `attention` | `#87560A` | `#EBB24A` | `!` for something a rule or a setting stopped, or that waits for the person |
| `error` | `#B3261E` | `#F68F83` | `!` for something that failed |

Rules:

- Text people must read uses `textSecondary` or darker (4.5:1). `textTertiary`
  (3:1) is only for text people don't need to read, like hints and
  placeholders. The panel's route chip says where a message goes, so it uses
  `textSecondary`. `EnigmaThemeTests` checks both on every surface, and the
  `code…` tokens at 4.5:1 on `surface`, where code blocks sit.
- Use at most one `accent`-filled control per view: Send in the composer, the
  primary button on a step or card. Every other button is outlined or text.
- The five meaning colors go on a glyph and at most the short words beside it
  (`● local`, `○ cloud`, `● connected`), never on a card, a button or a whole
  sentence. A sentence after `!` stays `textPrimary`. The glyph and the words
  always say it too, so nothing depends on seeing the color. A failure is
  `error`; a limit, a missing permission or a file rule is `attention`.
- Never hard-code a color, and never use a material, `glassEffect`, blur,
  gradient, or glow.

## Typography

Fonts come from `EnigmaTypography`.

| Role | Font | Notes |
| --- | --- | --- |
| Chrome, labels, buttons, headings | System (SF Pro), `EnigmaTypography.ui` | Headings are semibold with slightly negative tracking. No italics. |
| Assistant replies, and the question on a card the character asks from | New York, `EnigmaTypography.reply` | About 15 pt with roomy line spacing, or 13 or 18 pt when Text size is Small or Large (`ChatTextSize`, which scales messages, code and tables with it); a question is 16.5 pt medium, or 18.5 pt semibold at the top of Settings → Models. The serif marks who is speaking. The one exception is the What's new? sheet, whose release notes use the reply renderer, `ChatMarkdownView`. |
| Commands, metadata, hints, stats | SF Mono, `EnigmaTypography.mono` | 11 to 12 pt, in `textTertiary` or `accentText`. |

SF Symbols use the shared symbol tokens (`EnigmaTypography.symbol` and its
named sizes), always at regular weight and in outline style. The one filled
glyph is Stop, on the solid Send button.

## Layout

- **Window.** An opaque `background` with 12 pt corners and a `border` edge.
  `⌃⌘S` shows or hides the sidebar.
- **Sidebar.** The app mark and "Enigma", New chat (`⌘N`), then "Recents" as
  plain rows with a dot on the open chat, then Help, Settings, and, in Debug
  builds, Developer Tools. When it's hidden, a slim bar keeps Show chat
  history, New chat, Help, and Settings in reach.
- **Top-right slot.** The right end of that bar (`EnigmaTopBar`) is the
  window's top-right slot, for things that come and go, like **What's new?**
  after an update: an outlined button with an `accentText` label
  (`EnigmaButtonKind.notice`), since the palette has no blue. While the
  sidebar is shown, the bar appears only when the slot has more than its two
  permanent buttons (below), or they can't float clear of the chat.
  When it's opened, the button fades out; with the sidebar shown the whole
  bar goes and the page moves up into its place. Under Reduce Motion both
  happen at once. The slot always ends with two icon buttons: the ghost
  (`TemporaryChatButton`, F10), which starts a temporary chat and is
  highlighted in one, and a ladybug, Report a bug, whose label slides out on
  hover. Left to right: Update available, What's new?, the ghost, Report a
  bug. Beside the sidebar the two float in the same corner on opaque
  `background` backings while the chat column leaves the corner free, and the
  bar comes back to hold them when it doesn't.
- **Main page.** The character centered, a time-of-day greeting, a monospace
  status line only when the route is missing something or a model is being set up,
  the Auto / Local / Cloud text
  control, the composer, and the slash commands as monospace example lines.
  On short windows the examples drop first, then the character. With nothing
  set up, the greeting moves above the character, which stands on the card that
  asks where to think (`EnigmaSetupCard`); its two choices weigh the same.
- **Plain cards.** Things that inform or offer, rather than ask for consent, use
  `EnigmaPlainCard` or `EnigmaOfferCard`: a title, one `●`/`○` line, and
  answers of equal weight, without the character. Attachments are single rows
  with the same marks (`EnigmaSmallPlace`).
- **Composer.** One rounded opaque `surface` box with the message field,
  Attach and `/` on the left, a monospace `● local` or `○ cloud` indicator,
  chips for any commands recognized from the wording, the context ring once
  the chat has been measured, the mode and model menu, and the `accent` Send button, which becomes Stop while a reply runs.
  Typing goes on during a reply; once the field has text, an outlined icon
  Send beside Stop queues the message, so Stop stays the one `accent` control.
  After the first send it springs to the bottom. Docked, it has a centered 11 pt `textSecondary` notice under
  it saying replies can be wrong, worded for the route.
- **Mode and model menu.** The character asks *Who should answer?* in serif from
  a ledge like a card's, with a line under it saying where the words would go.
  In the small panel, where the character is already beside the field, there is
  no ledge. The modes are a row of three with `●` and `○`, then come the models
  under a heading per place, and **Manage models…** stays at the bottom. The
  question is also the search field: any letter filters. It is 340 pt wide, at
  most 440 pt tall, and keeps its size while it filters. While it is open the
  character on the page behind shows only its outline, so there is one at a
  time. From `⌘K` it opens at once; from its button it opens with `menu`; it
  always closes with a 0.1 s fade.
- **Chat.** The person's messages are right-aligned `userBubble` bubbles, with
  an edit pencil in the left margin that shows on hover or focus.
  Replies are serif text with the character in a 30 pt slot to their left and
  a monospace meta line under them: `model · where it ran · time`, with a
  dimmed copy, save and regenerate icons at its start that brighten when the pointer
  is over the reply. A code block has a header with its language and Save and Copy icons, and its code
  is coloured with the `code…` tokens; a terminal block's header has a
  terminal glyph. Earlier
  replies keep the outline mark where the character stood. Request activity
  is a monospace line under the reply that opens to show the steps; it goes when
  the reply is done, unless a tool, Stop or a failure is worth saying. A searched reply's meta
  line ends with a `userBubble` capsule (hairline edge, `hover` on hover or
  while open) reading "Sources" in monospace, led by up to three distinct sites'
  14 pt letter badges overlapping by 4 pt, which opens the sources under it.
  A badge is the site's initial in semibold `background` on a colour hashed
  from the site's name: `codeVariable`, `codeString`, `codeNumber`,
  `codeKeyword`, `codeType` or `contextFull`. Each open source row leads with
  an 18 pt badge. Queued
  messages wait under the reply as unfilled bubbles with a dashed `border`
  outline (1 pt, 4 on 3 off, `EnigmaEdgeStroke(isDashed:)`), an x icon button
  to their left and a monospace "Send now" text button with a clock under
  them. Dashed means not sent yet: it's the only dashed line in the app, and
  a sent message is the usual solid `userBubble`.
- **Cards.** Notices, consent, approvals, attachments, and errors in a chat
  are opaque `surface` cards with a `border` edge and at most one accent button.
- **Cards that ask** (`EnigmaAskCard`). Before something leaves this Mac or happens
  in the person's name, the character steps onto a 40 pt ledge cut from the card's
  corner and asks, in the first person and in fixed words. Under the question, ● or ○
  says where the words would go and always names who gets them. Anything a model or
  another person wrote sits in a labelled box, never in the question. The answers are
  outlined `userBubble` bubbles of equal weight: the safe one first, with `esc`, none
  filled, and none on Return. Allowing answers wake after half a second. A card that
  deletes a file or changes a settings file has no character and a plain semibold question: it looks different on
  purpose. Requests that come from macOS and notices aren't asked this way.
- **Failure cards** (`EnigmaFailureCard`, words in `ReplyFailure`). One serif sentence
  says what failed. The route line under it draws `●` and `○` with what happened between
  them, then says where the message is, only when that's known. Then a note, and outlined answers with
  **Answer on this Mac** first. The character stands on the card's ledge, except under
  a reply with no text, where it is already beside the card. No red and no warning icon: the character's `warning` amber is the only alarm,
  and only for a fault, not for a limit, a sign-in or a rule.
- **Chat notes** (`EnigmaChatNote`). A line about the chat starts at the left with one
  mark: `●` for what's so, `›` for something to do, `!` for a problem.
- **Picking a person** (`MessagesRecipientCard`). An asking card with 34 pt rows: name, then the
  number in monospace, then when you were last in touch. Six show, or fewer in a short window, and
  the rest scroll under a chevron. In a narrow one the date goes first, then the end of the name,
  never the number. As picking sends nothing, the arrow keys and Return work here, unlike on the other asking cards.
- **Receipts** (`MessagesReceiptCard`). What became of a send, in the reply: the failure card's route
  line from "Messages" to the person, one sentence with its first words in semibold, and at most
  one ordinary button. A filled ring means the history confirmed it; an open one, not yet.
- **The edit card.** The revised text is the card: no title and no icon, as the
  character is beside the reply. New words have a `userBubble` fill, unless more
  than half are new. Under the text, `●` says which app it goes back into. Edit,
  Copy and Show original are text buttons, and Replace text `⌘↩` at the right is
  filled, because the person asked for the edit. While editing, the text has a
  1.5 pt `accent` edge. A replaced card keeps only Copy and Show original.
- **Compact panel.** An optional `› selected "…"` line, the input row with
  the character on the left, and a monospace hint row whose every hint is a
  real shortcut. Sending the first question moves the chat into the window,
  which travels from the panel to its normal frame.
- **Settings.** 880 by 720 pt. A plain-text list of six pages under a search field, each with one
  quiet line on how it's set, and a dot on the selected one. A page has a 26 pt semibold title, 15 pt semibold
  headings, 14 pt medium row titles and 13 pt notes, in 40 pt margins. A setting is a plain row
  with a `hairline` under it. A row with more behind it ends in `›` and opens in place into a card: `surface`
  fill, 12 pt corners, a `border` edge, reaching 15 pt past the rows on each side, with a hairline over each
  part. One card is open at a time, and that is the only way anything is hidden: no ⓘ, no Advanced.
  A problem shows on the row even while it's closed. Choices with something to see are pictures: Light and
  Dark, the panel and the window. Commands are monospace in `accentText`; the rest is SF Pro, apart from
  the one question in serif. The character asks it on Models, and stands on About. What leaves this Mac
  is drawn: a solid `statusCloud` line that goes, one that stops to ask, or a short `statusLocal` one that
  stays.
- **Welcome.** The character large on the first step, then a pinned header
  with the character in a 40 pt slot, a monospace `2/4` counter, hairline
  rows, and one primary button. The character flies between steps and to
  whatever is clicked.
- **Tour.** Runs in the main window, which grows by a 352 pt rail on its right
  for the tour's card; the page keeps its width while the window resizes, and
  the card sits level with what the stop points at. The card is an opaque
  `surface` card with a `1/4` counter, a checklist of the stop's steps, and
  one primary button that Return also presses.

Write shortcuts as the app does: `⌥⌃` opens Enigma, a double-tap of `⌥` asks
about a selection (people can change the key or turn it off), `⌃⌘S` toggles
the sidebar, and `⌘K` is the mode palette. Copy is plain, short sentences.

## Shared controls

Buttons, icon buttons, switches, segmented text controls, menus, rows, text
fields, keycaps, hints, status lines, notes, disclosures, progress bars, and
card chrome live in `Enigma/App/EnigmaControls.swift`. Extend them
rather than making a local copy. Every control has a VoiceOver label, and
every clickable row is reachable with Tab and shows an `accent` focus ring.

## Motion

Every animation is a spring that starts from the current on-screen value, so
it can be interrupted. The values are in `EnigmaMotion`.

| Motion | `EnigmaMotion` | Response | Damping |
| --- | --- | --- | --- |
| Screen changes: welcome out, empty state to chat | `screenChange` | 0.5 | 1.0 |
| Window changing size: the compact panel growing into the window, the welcome and the tour | `panelToWindow` | 0.34 | 1.0 |
| Menus opening from their trigger | `menu` | 0.22 | 1.0 |
| Sidebar opening and closing | `sidebar` | 0.26 | 1.0 |
| Something opening in place, such as a row in Settings, and progress | `pageChange` | 0.3 | 1.0 |
| A button or row being pressed | `press` | 0.28 | 1.0 |
| Selection moving between choices | `selectionDot` | 0.2 | 1.0 |
| Composer moving to the bottom | `composerDock` | 0.36 | 0.9 |
| New rows and messages arriving | `rowEnter` | 0.32 | 0.95 |
| Switch knob | `switchKnob` | 0.32 | 0.62 |
| Character following its slot | `characterFollow` | 0.5 | 0.8 |
| Character squash and stretch | `characterSquash` | 0.34 | 0.32 |

Enigma's window itself opens and hides at once, with no animation. Screen
changes and menus never overshoot, and Settings pages change at once. Fades under
0.2 s are plain ease-out. Things that travel
into place settle with a barely visible overshoot. A real bounce is only for
physical moments: a switch flipping, or the character landing, being thrown,
or being poked.

## The character

A flat 2D figure: a lime body (a quieter moss green in dark mode) with a hole through the middle, an antenna with
a ball, three thin legs with dot feet, and a contact shadow. It has no face.
Its outline is thick and redrawn with a slight jitter 12 times a second.

| State | Behavior |
| --- | --- |
| Idle | A slow turn and gentle bob. Leans toward the cursor. |
| Listening | Turns toward the composer and nudges with each keystroke. |
| Asking | Upright on a card's ledge. Leans toward nothing, not the cursor or an answer, and can't be dragged. |
| Thinking | Morphs between lobe counts while spinning; the hole splits into three. |
| Answering | One ripple and a small bounce per streamed update. |
| Error | Turns `warning` amber, sags, and droops its antenna. |

Screens hold an `EnigmaCharacterController`, mark where it sits with
`.enigmaCharacterSlot(id:size:)`, and the window root draws it once with
`.enigmaCharacterStage(_:)`. It falls to a lower slot and glides to a higher
one, and always glides to and from a card that asks, while the outline mark waits
beside the reply. Open menus and the welcome tour draw above the character, and take the
clicks on their rows and buttons: the window has one `.enigmaMenuHost()`,
outside the stage. The slash-command list opens in place, under the stage, so
it marks itself with `.enigmaCharacterCover(cornerRadius:)`; the stage doesn't
draw the character or let it be grabbed where the list covers it. Because the
menus and the tour sit outside the stage, the window passes
`tracksPointer: false` to the stage and applies `.enigmaCharacterPointer(_:)`
outside them, so the character still follows the pointer while one is open.

The app icon, the menu bar template (`EnigmaMenuBarMark`), and the sidebar
mark (`EnigmaMark`) are all drawn from the character's still pose by its own
Swift code. Regenerate the committed icons with `scripts/generate-app-icons.sh`.

## Accessibility

- **Reduce Motion:** the character stays still and moves between slots
  instantly. Screens cross-fade instead of sliding.
- **Reduce Transparency:** nothing changes, because every surface is opaque.
- **Increase Contrast:** hairlines and borders use the `border` token at
  three times its opacity (`EnigmaEdge`), which is 3:1, control edges use `textSecondary`, and `textTertiary` is
  drawn as `textSecondary`.
- **VoiceOver:** the character is one element labeled "Enigma" that announces
  its state. It is never a control. `SpokenStatus` says what happens away from
  VoiceOver's focus: a reply ending or failing, a reply copied with its
  shortcut, a card waiting for an answer, and the highlighted row in the command list and menus. It never says a
  message's or a reply's text.
- **Keyboard:** every clickable row is reachable with Tab, with an `accent`
  focus ring.

## Screenshots

`EnigmaSnapshot` in the test target renders a view in Light and Dark when
`ENIGMA_SNAPSHOT_DIR` is set (pass it to the test host as
`TEST_RUNNER_ENIGMA_SNAPSHOT_DIR`). The feature pages use the
pictures in [docs/images/](../images/), and the `f14` (setup and Settings) and
`f36` (weather) folders in
[docs/design/ui-revamp/screenshots/](ui-revamp/screenshots/). The `phase-` folders
and `f11` there record how each step looked when it was built.
