# Bug reports

Enigma sends a short bug report straight from the app, anonymously unless you
add your email. If it can't send, the report can become an email in your mail
app instead.

## Where to find it

- **The chat window's top-right corner**: a small ladybug icon
  (`ReportBugButton`). Hovering it slides a "Report a bug" label out toward
  the chat, drawn over its neighbours so nothing moves. It's the last item in
  the top bar when the bar is shown (sidebar hidden, or What's new? waiting),
  with the ghost button (F10) just left of it. Beside the sidebar it floats in the same spot on an opaque
  backing, the ghost beside it, but only while the chat column leaves that
  corner free (`ReportBugButton.floatsClear(ofChatIn:)`: a
  main page at least 680 + 2 × 80 pt wide); in a narrower window the top bar comes back to hold it, so it never
  covers a message or a code block's Copy button. It isn't in the compact
  selection panel or during the guided tour.
- **Help** (the sidebar's Help button): **Report a Bug…** at the bottom left.
- **Settings → About → Something wrong?**: **Report a bug…**. Searching Settings for
  "bug" or "feedback" finds it.
- The **menu-bar menu**: **Report a Bug…**.

Each opens the form in its own window. Opening it again while it's open, or
minimized, brings the same window, with its draft, to the front. Closing it
keeps the draft in memory for the next time, until the report is sent, its email
opens, or Enigma quits. **Include logs** always starts off.

The window opens at the form's size, 520 × 580 pt below the title bar, and gets
no smaller. It can be made taller, not wider. Its height isn't saved.

## The form

A line under the title says who gets the report and what is in it, and follows
the switches: "Goes to Enigma's developer: your words, and which Mac, version and
models you use. Logs and this chat are off. It's anonymous unless you add your email."
Once you add your email address, or if the report can only go by email, the line names your
address among what goes and drops the last sentence.

- **What happened?** (required), **Steps to reproduce** and **Your email, if
  you'd like a reply** (both optional). In the first two, Return starts a new
  line.
- **Include logs**, off by default. Adds Enigma's event log (below): its
  newest whole lines, up to 32 KB, as text at the end of the report
  (`EnigmaLog.text(limit:)`), whether it's sent or emailed.
- **Include this conversation**, off by default, with the note "Never turn
  this on if the chat contains anything sensitive, such as passwords, personal
  or financial details, or private messages." directly under it. When it's on,
  a **Chat** menu picks which saved chat, the open one by default
  (`BugReport.chats(in:)` and `defaultChatID(in:)`). Only the
  chat's visible text is sent, as `You:` and `Enigma:` lines: no attachments,
  screenshots, file contents, selected text or Messages data, unless they're
  already in that text. Temporary chats are never saved, so they're never
  offered; with no saved chats the switch is off and disabled.
- **What will be sent** opens the report's whole text, with where it goes, the
  reply address if you gave one, and the subject, before you send it.
- **Send Report** sends it ("Sending…" while it goes). **Cancel** (or Esc)
  meanwhile stops a report still on its way; one that already reached
  Formspree still arrives. On success the form says so and won't send the same
  report twice; **Close** closes it. Changing the form after that, or while a report
  is on its way, makes a new report, which can be sent and is kept like any other. If sending fails (offline, a timeout, or
  Formspree refusing it, as past its monthly cap), the form says so, **Send
  Report** can try again, and **Email Instead** opens the same text as an
  email in your mail app (below), which shows your address. It's gone again while a
  report is being resent. The form stays open with its draft either
  way, and VoiceOver reads each of these notices.

Diagnostics are added automatically: Enigma's version, the macOS version, the
chip and memory, the route and model of the last request this launch, and the
local and cloud models chosen. They never include chat content.

## After a crash

The first time Enigma's window is open after a crash, a card over the composer says **Enigma quit
unexpectedly** and offers a report (`CrashReportCard`). **Look at the Report…** opens the form with
the crash in it; **Don't Send** puts the card away. Nothing is sent until **Send Report** is
pressed in the form, and there is no setting to send reports by themselves.

![The card after a crash, over the composer](images/crash-card-paper.png)

The form is then **Report a crash**, in a window of its own. **What were you doing?** and **Your
email** are optional and start empty, **What will be sent** is always open with the whole report,
and Send Report works with nothing typed. There are no switches: logs, chats and the usual
diagnostics (above) can't go with it. A bug report you hadn't sent stays as it was, and a crash
report closed without sending isn't kept.

![The crash report, showing everything it would send](images/crash-report-paper.png)

**What it holds** (`CrashReport`), each value only if it has the exact form it should:

- Enigma's version and build, the Mac's model code (such as `Mac17,2`) and the macOS version and
  build.
- Where the code stopped: for each step of the thread that crashed, a library's name and how far
  into it, such as `Enigma + 0x1e240`, up to 128. After an Objective-C exception, also where it was
  thrown.
- The build IDs of Enigma and of the macOS libraries in those steps, which the addresses are read
  with. Only Enigma and libraries that come with macOS are named; anything else is `other`.

**What it never holds:** chats, file names, paths, anything you typed before the crash, the crash's
message or type, the time, the names of threads or other apps, and any ID of you, your Mac or the
crash. macOS's own file has several of these, so the report is built from the list above and never
by removing things from the file.

**Where it comes from.** `CrashOffers` reads the crash files macOS writes to
`~/Library/Logs/DiagnosticReports` (and `Retired` inside it), in the background at launch and once
more 15 seconds later, as macOS can still be writing one. Only a crash of this copy of Enigma
counts: not a forced quit, a restart, a hang, or an update replacing Enigma while it ran. Enigma
saves only the names of the files it has dealt with, and its log only says "Crash report offered".

**When it's offered.** Once for each crash, on the first launch where the card is really on screen,
so opening at login with no window doesn't use it up. The card then stays until you answer it or
Enigma quits. Several new crashes make one offer, for the latest. It waits while the welcome, the
tour or the small panel is open.

## Sending

`BugReportSender` posts the report as JSON to the form at the
`EnigmaBugReportURL` key in `Enigma/Resources/Info.plist`
(`https://formspree.io/f/mjyyanzn`, HTTPS only), and Formspree emails it to
the bug report address. The form's address isn't a secret: it's what any
website's contact form shows. The request carries:

- `_subject`: "Enigma bug report".
- `message`: the report's text, exactly as previewed.
- `email`: only when **Your email** looks like an address
  (`BugReport.replyTo`). Formspree makes it the reply-to, so a reply goes
  straight to the reporter. Anything else typed there stays in the text only.

There's no name, account or device ID. It goes through an ephemeral
`URLSession` (no cookies or cache kept), with a 20 s timeout. Like any web
request, Formspree sees the connection's IP address, and the system's
User-Agent and language headers (Enigma's build and the macOS version, already
in the diagnostics). Enigma's own log records
only that a report was sent or failed, never its text.

Formspree's free plan takes about 50 reports a month; past that, sending fails
and the form offers the email.

## Email instead

**Email Instead** shows when sending fails (or if `EnigmaBugReportURL` is
missing). The email carries the previewed text, logs included as text; it's
sent from the user's own address, so it isn't anonymous. When Mail is the
default mail app, `BugReportMailer` uses
`NSSharingService(named: .composeEmail)`, which opens a new email with the
recipient, subject ("Enigma bug report") and body. With any other default
(such as a browser for web mail), or if Mail can't take the email, it opens a
`mailto:` link instead, so the email opens where the user reads mail. The form
then stops floating so the email can come in front of it. If nothing opens, the
form says so and gives the address.

The email address is the `EnigmaBugReportEmail` key in `Enigma/Resources/Info.plist`
(`enigmabugreporting@gmail.com`), and nowhere else.

## The event log

`EnigmaLog` (`Enigma/App/EnigmaLog.swift`) records what Enigma did, never what
anyone wrote: launches with the version, each request's route and model
(`Request started: Cloud · OpenAI · …`, and `Request moved to: Local · …` when
a request changes route, such as an offline screen request answered on this
Mac), how each request ended, most requests refused before they started, how
long a local model took to load or how its server ended instead, model install,
delete or switch failures, each connection of a model, runtime or Codex download
(the part, how much came and how fast, the HTTP status and protocol, and the
error's domain and code) and each check of its checksum, chats and saved file
changes that couldn't be read or kept, whether a bug report was sent, that a crash report was offered, that Enigma quit, and
failed shortcut registration, moves into Applications and memory bandwidth tests. Never chat text, model output, prompts, queries, URLs, file paths or an
error's description. A model you imported is "imported model", because its name
is its file's.

A request's end is one line:

```
Request finished: route=cloud-openai end=failed error=requestFailed-500 prepared=38 firstText=2210 total=9120 messages=12
```

`end` is `ok`, `failed`, `stopped` (by the user) or `interrupted` (cancelled any
other way, such as by the provider). `/compact` has `kind=compact`. The times are milliseconds since the
request started, and a step it skipped is left out: `waited` for other work on
the chat, `prepared` (measured, and compacted if needed), `searched` (the first
search had its sources) and `firstText`. `RequestTrace`
(`Enigma/App/RequestTrace.swift`) keeps them and also sends them to Instruments
as signposts, category `latency`. `EnigmaLog.category(for:)` gives an error's
kind: a name for Enigma's own errors, with the HTTP or exit status where there
is one, and otherwise the domain and code.

Each event goes to the unified log (subsystem Enigma's bundle id, category
`events`) and to `~/Library/Logs/Enigma/Enigma.log`. `OSLogStore` reads only
the current launch, so the file keeps earlier ones: past 256 KB it becomes
`Enigma.previous.log`, replacing the one before, so the two never pass about
512 KB. The test host writes no file.

## Tests

`BugReportTests` covers the recipient and endpoint keys (HTTPS only), the
required field, that the request is anonymous unless a reply address is given
(and that only a real-looking address becomes one), that only a 2xx counts as
sent, that the logs go in as text only when asked, the email body
with and without each option (no chat text, attachment names or selected text
unless asked), `mailto:` encoding, that only Mail gets the sharing service, that a temporary chat is never offered or
chosen, and that a failed request logs its route but never its prompt, reply or
failure text;
`LocalInferenceTests.testRequestLogsTheModelItSettlesOn` checks a request that
settles its model on the way; `testScreenshots` renders the form when
`ENIGMA_SNAPSHOT_DIR` is set. `testTheFormsWindowKeepsItsOwnSizeAndLeavesSettingsHeightAlone` checks the window's
limits. `EnigmaLogTests` covers the file's lines,
rolling over, the no-file mode, and the newest-whole-lines text a sent report
carries. `RequestTraceTests` checks the request line, that no error's text
gets into its kind, that a stopped request is logged once, and refusals.
`EnigmaTextFieldMultilineTests` checks that
Return inserts a new line in a multi-line field. `MenuBarTests` checks the menu bar's
menu. `EnigmaMainWindowTests.testReportABugSitsInTheCornerClearOfTheChat`
checks the ladybug's corner, floating clear of the chat in a wide window and in
the bar in a narrow one, that it opens the form, and that the tour hides it;
`testWhatsNewSitsTopRight…` checks the ghost button sits just left of it and
What's new? just left of the ghost;
`BugReportTests.testScreenshots` also renders the corner, hover label included.
`BugReportTests.testFailedSendOffersEmailAndASentReportCantBeSentTwice`
presses Send Report in the real form against a fake connection: a failure
shows Email Instead and leaves Send Report on for a retry; a success turns it
off and shows no Email Instead.

`CrashReportAcceptanceTests` puts words that must not get out in every part of a stand-in crash
file and checks that none does, which files count as a crash, when one is offered, and that the
form shows exactly what it sends. `CrashReportTests` covers the report's whole text, odd and
oversized files, the `Retired` folder, a folder that can't be read, the card's two buttons and when
it waits, that only a card on screen counts as shown, and that a crash and an unsent bug report stay
apart; its `testScreenshots` renders the card and the form.

## Limits

- A very long conversation can make a `mailto:` link longer than some mail
  apps accept. The sharing-service path, used with Mail, has no such limit.
- The form writes nothing to disk; the log file and the names of the crash files already
  dealt with are the only things Enigma writes for bug reports.
- A crash macOS wrote no file for can't be offered, nor one whose file Enigma isn't allowed to
  read. Crashes from before the first launch of a version with this feature aren't offered.
- A report goes through Formspree, a third party, which may keep submissions in
  its dashboard as well as emailing them.
