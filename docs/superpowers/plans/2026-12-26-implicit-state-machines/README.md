# Implicit state machines in Enigma

An audit of every place where Enigma has modes and rules for moving between them, but no single
type that names them. Based on commit `f8eeca8` (0.13.4 plus what `main` had on 2026-12-26), 222 Swift files.

**221 machines.** 41 have a wrong state that a person can really reach. 64 work today only
because separate places all remember the same rule. 54 are small and would read better as one value.
62 are fine as they are.

| Area | Bug | Fragile | Tidy | Leave |
| --- | --- | --- | --- | --- |
| [Chat core](01-Chat-Core.md) | 5 | 8 | 8 | 5 |
| [Chat views and tools](02-Chat-Views-And-Tools.md) | 3 | 5 | 8 | 5 |
| [Windows, shortcuts, selected text](03-Windows-Shortcuts-Selection.md) | 3 | 13 | 5 | 8 |
| [Composer and menus](04-Composer.md) | 4 | 5 | 5 | 3 |
| [Tour, settings, updates](05-Tour-Welcome-Settings-Updates.md) | 4 | 3 | 5 | 7 |
| [Cloud and screenshots](06-Cloud-And-Screenshots.md) | 3 | 9 | 6 | 10 |
| [Files and iMessage](07-Files-And-Messages.md) | 3 | 7 | 5 | 7 |
| [Local models and helpers](08-Local-Models-And-Helpers.md) | 1 | 9 | 6 | 8 |
| [Search and location](09-Search-And-Location.md) | 2 | 4 | 2 | 9 |
| [Across files](10-Across-Files.md) | 13 | 1 | 4 | 0 |

Each area page lists every machine: where its state is kept, its states and moves, which wrong states
can happen, which were ruled out and why, today's tests, and a suggested shape.

## What was fixed

The rest of this report describes `f8eeca8`, before any fix. All 41 bugs below are fixed since, each with a
test, and so are the 118 fragile and tidy ones but one: each has one value that says its state. The 62 rated
"leave" are as they were. The feature pages in [docs](../../../README.md) say how Enigma behaves now. Not done, on purpose:

- **X1-03**, one of its three cases: a ChatGPT or Claude Code reply that restarts and is then stopped can
  still leave a blank reply. Holding the old answer back until the restart is through would lose a
  half-written reply when Enigma quits, which is worse.
- **F8-02**: a Codex started through a version manager's script (asdf, Volta) still looks unchanged after
  an upgrade, because that script stays the same.
- **F3-23**: the message field gets the keyboard back because something ended, which no value can say. Working it
  out from "nothing holds the field" would miss a hold that begins and ends at once, such as a picker closed with Cancel.
- **F5-03**: clearing away the hidden copy that a move cut short leaves beside Enigma. It deletes files at launch, so
  it is in a pull request of its own for the owner to decide.
- Three small values stay beside their machine, because nothing else depends on them: the last speed check's result and the
  name on the download line (**F1-04**), and the untitled temporary chat (**F1-08**). The running summaries (**F1-15**)
  are still a list by chat, because more than one can run.

## Bugs that lose something

| | What goes wrong | How sure |
| --- | --- | --- |
| [F7-17](07-Files-And-Messages.md) | You regenerate or edit a message, the model asks to send an iMessage, and you press Send. If macOS then refuses, nothing is sent, but the old answer and **every later message in that chat** are already deleted. The docs promise they come back. | Reproduced in a test |
| [F1-05](01-Chat-Core.md) | You edit a question, the reply saves a file, then you press Stop or it fails. The window shows the edit; after a relaunch the old question is back. | Reproduced in a test |
| [F2-14](02-Chat-Views-And-Tools.md) | You are editing a sent message when a background summary finishes. The editor closes and your text is gone. | Traced in the code |
| [X2-01](10-Across-Files.md) | You are editing a sent message, hide Enigma and come back after five minutes: a new chat opens and your text is gone. Starting the tour from the invite or Replay types over an unsent draft, and at its end discards a private chat you had open. | Reproduced in a test |
| [F4-01](04-Composer.md) | While a sent message waits, typing the same words again empties the field. Separately, pressing Return twice on `/messages` sends it twice. | Reproduced in a test |
| [F6-23](06-Cloud-And-Screenshots.md) | You press Restore draft while a message waits. The sent message is then offered as "unsent", or lost if it fails. | Reproduced in a test |
| [F5-02](05-Tour-Welcome-Settings-Updates.md) | "Restart now" in the tour stops a model download without asking. "Restart to update" ignores an open message editor. | Traced in the code |
| [X3-02](10-Across-Files.md) | Installing a downloaded copy over a running Enigma quits it without saying a private chat or unsent message will be lost. | Traced in the code |

## Bugs that do or say the wrong thing

| | What goes wrong | How sure |
| --- | --- | --- |
| [X1-01](10-Across-Files.md) | A question that failed or was stopped loses web search, places and weather when you press **Try again** or Regenerate. Asking for today's news offline, then trying again, gets an answer from memory with no warning. | Reproduced in a test |
| [F3-16](03-Windows-Shortcuts-Selection.md) | Recording a shortcut that is refused, then letting go of the keys, silently saves the bare modifiers as your shortcut. | Reproduced in a test |
| [F4-02](04-Composer.md) | A `/screen` capture can be sent into another chat if you switch while it is being read. | Traced in the code |
| [X2-04](10-Across-Files.md) | Ghost mode is off after a tour stop opened from Help, so your next question is saved. | Traced in the code |
| [F1-20](01-Chat-Core.md) | In Auto, Send can be grey with no reason after you delete the only model, and an old "can't send" reason can stay after you fix it. | Traced in the code |
| [F1-19](01-Chat-Core.md) | A cloud reply can carry the line "Answered on this Mac". Rare, but it is a false privacy statement. | Traced in the code |
| [X1-02](10-Across-Files.md) | Stopping `/compact` makes later failure cards leave out "Nothing was sent" until you relaunch. | Traced in the code |
| [X3-07](10-Across-Files.md) | If the first message after a model update fails, you are never told the model changed, and an offline failure is described as a lost connection. | Traced in the code |
| [X1-03](10-Across-Files.md) | When a ChatGPT or Claude Code reply restarts, its one-time line ("Now using…") is lost for good. | Traced in the code |
| [F6-13](06-Cloud-And-Screenshots.md) | When the best free model is out for the day and the next is only busy, the slowest one becomes your lasting choice. | Reproduced in a test |
| [X3-01](10-Across-Files.md) | The same switch can also overwrite a free model you picked while it was waiting. | Traced in the code |
| [F7-11](07-Files-And-Messages.md) | After Undo above the composer or in Settings, the reply's card still says "Saved" with Open. | Reproduced in a test |
| [F5-07](05-Tour-Welcome-Settings-Updates.md) | Leaving Enigma for more than five minutes at the tour's permissions stop ends the tour and deletes its place. | Traced in the code |
| [F2-10](02-Chat-Views-And-Tools.md) | A stray backtick on the line before a code block doubles the backslashes inside the code, so copied code is wrong. | Reproduced with the app's own code |
| [F8-02](08-Local-Models-And-Helpers.md) | If you use your own Codex and upgrade it while Enigma runs, the old model list stays. | Traced in the code |
| [F1-18](01-Chat-Core.md) | A reply that only saved a file and was then stopped is blank after a relaunch. | Reproduced in a test |
| [X1-05](10-Across-Files.md) | With free models used up and an imported local model, a question that needs a search isn't recognized as one. | Traced in the code |

## Small ones

| | What goes wrong | How sure |
| --- | --- | --- |
| [X2-03](10-Across-Files.md) | Hide and summon Enigma while editing a sent message, and what you type next goes into a new message. | Traced in the code |
| [X2-02](10-Across-Files.md) | The selection shortcut opens the small panel with a sheet still attached to it. | Traced in the code |
| [X2-05](10-Across-Files.md) | ⌘R writes the last reply again while a link card is asking. | Traced in the code |
| [X1-04](10-Across-Files.md) | After a screenshot question, a follow-up can't be queued until the reply starts, and nothing says why. | Traced in the code |
| [F1-13](01-Chat-Core.md) | The context ring shows a dropped question's number over another chat. | Traced in the code |
| [F2-07](02-Chat-Views-And-Tools.md) | A source's "blocked" mark ignores Settings, and its Undo can remove an older block. | Traced in the code |
| [F3-04](03-Windows-Shortcuts-Selection.md) | A window cut to fit a small screen forgets the size you chose. | Traced in the code |
| [F3-13](03-Windows-Shortcuts-Selection.md) | Two old lines about a failed paste stay after a paste that worked. | Traced in the code |
| [F4-03](04-Composer.md) | A command you turned off can stay off for a restored draft. | Traced in the code |
| [F4-04](04-Composer.md) | Opening the model picker over another menu skips that menu's clean-up. | Traced in the code |
| [F5-05](05-Tour-Welcome-Settings-Updates.md) | Replaying the setup during the tour leaves both on. | Traced in the code |
| [F5-21](05-Tour-Welcome-Settings-Updates.md) | After a bug report is sent, a second one in the same window can't be sent and is lost on close. | Traced in the code |
| [F6-07](06-Cloud-And-Screenshots.md) | An old key error stays under a Gemini key that works. | Traced in the code |
| [F7-22](07-Files-And-Messages.md) | A failed Undo in Settings also shows over the composer, with no way to close it. | Traced in the code |
| [F9-01](09-Search-And-Location.md) | After one page fails, the next is loaded before the web view is ready, so its text is lost. | Traced in the code |
| [F9-07](09-Search-And-Location.md) | Settings keeps saying location is unavailable after you turn it on. | Traced in the code |

## What keeps causing them

1. **The point of no return is where someone meant to act, not where it happened.** F7-17 deletes at the click on
   Send. F1-05 changes memory and forgets the disk. X3-07 marks a line as said before anyone saw it.
2. **One text means several things.** An optional sentence is both the message and the state: `files.error`,
   `contextNotice`, `nextReplyNotice`, `activity.notice`, `autoRouteDecision`. Each has its own list of places that must clear it.
3. **"No value" means two things.** No sources is read as "chose not to search", though it can mean "never got that far" (X1-01).
4. **Words are used as an identity.** The sent draft, the last attempt and the Messages hint are recognized by comparing text (F4-01, F6-23).
5. **The same question is worked out in several places.** Is Enigma busy, is there unfinished work, which card asks first, what holds Send.
6. **A slow answer lands without checking what changed.** F4-02, X3-01, X3-05, X3-06.
7. **The same machine is written by hand each time.** A waiting question with a stored continuation exists five times; plan sign-in exists twice.


## What was checked, and what wasn't

- Nine agents (Opus 5.6, extra high) each read one part in full. Three more followed what crosses files. I then read the code behind every claim myself.
- A list made by a script of every type with stored state (294) had to be accounted for one by one.
- Eleven bugs were reproduced with tests, now in `EnigmaTests/Acceptance/StateMachineAcceptanceTests.swift`, and one with a small program built from the app's own code.
- The rest come from reading. Anything that depends on macOS, WebKit, Codex or Claude Code itself is marked "Not settled by reading" on its page.

