# File Mode

File Mode lets the model read, search and edit files and folders you attach. A
local model does the work on this Mac; Codex, through your ChatGPT sign-in, can
do it in the cloud with your permission. Every change is recorded first, so you
can review it and undo it.

## Attach files or a folder

Click **+** (**Attach files**) in the composer, or press **⇧⌘A**. Choose one or
more files or folders in the picker and click **Attach**. Choosing again adds
more, up to 16; a file inside a folder you've already attached is covered by that
folder and doesn't count toward the 16. Choosing more than that shows "You can
attach up to 16 files or folders." and keeps the current attachments.

You can also drag files or folders from Finder onto the main window, the compact
panel or the message field; the composer's edge lights up while you drag. Dropped
files are attached exactly as the picker attaches them, with the same 16-item
limit. Copying files in Finder and pasting (**⌘V**) in the message field does the
same. A single image file goes to the image attachment instead (see
[Screen](Screen-Skill.md)); images dropped together with other files, or several
images at once, all go to File Mode as files, with the note "The images were
attached to File Mode as files." A typed or pasted path is just text: it never
grants file access. Drops are refused while a reply runs, a screenshot is being
read, or the picker is open: the pointer shows no copy badge, and a paste says
"Wait for Enigma to finish before attaching."

A card above the composer has a row for each attachment. It says where the contents go (`●` stays
on this Mac, `○` goes to Codex when you send) and its access, **read & edit**
or **read only**, and an **×** to remove it. The compact panel shows the same card under its field.
Removing the last one returns to
ordinary chat. Then type what you want and send, for example "Fix the typos in
notes.md" or "Summarize what this project does".

![The attachment card and the changed-files line](images/file-cards-paper.png)

- Sending takes the attachments with the message. The sent message lists them by
  name, and the next draft starts without them; attach again to continue with the
  same files.
- Attachments you haven't sent yet stay with their chat, and a new chat starts
  without any. On a chat with no messages yet, attachments are held in memory
  only: that chat isn't saved or listed in Recents, and leaving it (a new chat,
  another chat, or cycling) removes it with its attachments. Its first message
  saves it with them. Returning to a chat doesn't open its files until you send.
- File Mode can't be combined with **/screen**, **/snapshot**, **/search**,
  **/maps** or **/messages**. Attaching files removes **/search** from the draft and any
  attached screenshot. **/think** works as usual, and **/translate** makes the
  request read-only. See [Slash commands](Slash-Commands.md).
- File Mode never searches the web. In a chat that used your files on this Mac, the
  first web search, places lookup or weather check in a later message asks before
  it goes out; **Allow** covers the rest of that chat.

## What it can read

| File | Read | Edited | Size |
| --- | --- | --- | --- |
| UTF-8 text, such as notes, CSV and source code | yes | yes | 2 MiB |
| RTF | its text | text-only RTF | 2 MiB |
| Word (`.docx`) | its text | as a new file | 20 MiB |
| PDF | its text, up to 200 pages | as a new file | 20 MiB |
| Scanned PDF, or scanned pages in a PDF | the words in up to 50 pictures of pages | as a new file | 20 MiB |

**Word files.** The text comes in order, with each table cell and text box on its own line. Headers, footers,
footnotes, endnotes, comments, list numbers, equations and pictures aren't read; when a file has words in any of
the first five, the model is told that they weren't read. With tracked changes, deleted text is left out.
Nothing the document links to is loaded.

**Scans.** A page without selectable text is read from its picture with the text recognition
[/screen](Screen-Skill.md) uses, on this Mac. The line under the reply counts these pages, "Reading page
2 of 3…", and **Stop** works between pages. Each page is read once in a task. A dense page takes up
to a third of a second on a recent Mac, and longer on an older one. A scan of more than 50 pages is refused before any page
is read; a PDF that also has typed pages gives those, and says which pages it left out. A search
doesn't start reading pictures: it says how many scans it left out, and how many PDFs it searched without
their scanned pages.

**Asked to change** a Word file or a PDF, the model gets a new file made and leaves yours as it is. It names only
the words to replace and the new ones (`save_edited_copy`); Enigma copies all the other words itself, so a small
model can't lose any. The new file is called `Plan edited.docx`, or what you asked for, and may be another type,
such as a Word file from a PDF. It has the words only: no layout, tables, pictures, equations, list numbers,
headers, footnotes or comments, nor the words of a scanned page that couldn't be read. A line above the reply says
what is missing, with ChatGPT too. More changes in the same request go into the same file. With a folder attached
it's saved beside the document; with only files attached, in the
[save folder](Saving-Files.md#where-files-go). Its card has **Open**, **Show in Finder** and **Undo**.

**One attached file** is named to the local model beside your question, so "Summarize this" and "What does it
say?" mean that file. The chat shows only what you typed.

**Other Office and iWork files** say what to export: Word's older `.doc` as `.docx` or PDF, Excel and
Numbers as CSV or PDF, PowerPoint and Keynote as PDF, Pages as Word or PDF.

## Local, Auto and Cloud

| Mode | Who does the work | Access |
| --- | --- | --- |
| **Local** or **Auto** | Your selected local model, on this Mac. Auto always keeps File Mode local. | **read & edit** on a model that may change files (below), with protected files handled as below; **read only** on any other |
| **Cloud** with ChatGPT | Codex, using your ChatGPT plan | **read & edit** |
| **Cloud** with another provider | Nothing until you choose **Use Codex** | **read only** |

A model that makes mistakes with tools shouldn't change files, because people tend
to approve what they're shown. So each catalogue family says whether it may
(`allowsSensitiveTools`; missing means off), by how it did when measured. All three
of today's models may; see [the results](Local-Model-Selection.md#how-the-three-models-did).
Imported GGUFs never may, nor may Qwen3.5 2B and 4B and Gemma 4 E4B, which left the
catalogue without being measured. With a model that may not, the card says **read
only** with the reason, "File edits and sending messages are off with ‹model›.
Use Cloud or a larger model to turn them on.", and **Switch to Cloud** goes
through the Codex consent. Edits already made keep their Review and Undo. When
the selected model changes this (another local model, Local and Cloud, or an
install finishing), a short note over the composer says so; see
[Messages](Messages.md#small-local-models).

Without a local model, Local and Auto ask you to choose one or to use Codex.
A catalogue model comes with the engine that runs it. An imported one needs that engine too:
Enigma offers it (13 MB) when you import the model, and it's under
**Settings → Models → Use your own model file → Install · 13 MB**.
An engine from an earlier version of Enigma, installed as local file tools, keeps working until then.
If a compatible one is already on this Mac, for example from an installed
catalogue model, Enigma uses it instead. The download contains only the engine and
sends none of your files.

Cloud File Mode needs a ChatGPT sign-in through Codex; the first sign-in
downloads Codex when this Mac has none. See [ChatGPT setup](ChatGPT-Setup.md).
Other cloud providers can still be used for ordinary chat.

## Safe and protected edits

In Local and Auto, on a model that may change files, Enigma classifies every
change before writing it. Any other local model reads only.

| Kind | Examples | What happens |
| --- | --- | --- |
| **Safe** | Plain `.md`, `.markdown`, `.txt` and `.text` files; files named note(s), plan(s), checklist(s), todo or readme; files Enigma created and that haven't changed since; a new file, unless its name is protected (below) | The local model edits them directly. |
| **Protected** | Changes to source code, project and configuration files, JSON, XML, scripts, RTF, unknown formats, hidden files, agent instruction files such as `AGENTS.md`, and names containing secret, credential or password | Enigma checks whether Codex is available, then asks. |

When a protected edit comes up and Codex is available, the local task stops
without changing that file and the card shows **Protected edit: …** with **Use
Codex**. Choosing it opens a card, **Can Codex edit these files?**; **Use Codex** switches to
Cloud with ChatGPT and an available Codex model, restores the attachments, and
puts your original request back in the composer if it's empty. Nothing is sent
until you press **Send**. **Cancel** sends nothing.

When Codex isn't available (offline, not installed, not signed in, or no
compatible model), the local model may make the edit anyway, and the card shows a
**Local fallback** notice with the reason. Local edits to protected files can be
less reliable, so review the result.

A new file replaces nothing, so only its name and folders count: hidden files, agent instruction
files, configuration files such as `config.json`, and names containing secret, credential or
password are protected. A new `main.py` isn't.

A file that exists is judged by both its old and new contents and its full path, so renaming
a note to a source file or writing JSON into a `.txt` file still counts as
protected. Cloud requests through Codex skip this check: you already chose to use
Codex.

Some files can make your Mac run commands or decide who gets in, so creating or
changing one, or moving one to or away, always asks first,
**Change this settings file?**, once per file in a task, whichever model does it: shell
startup files such as `.zshrc`, `.envrc`, `.gitconfig`, `.pre-commit-config.yaml`, `.mcp.json`, `.claude.json`, anything in `.claude`, `.cursor`,
`.gemini`, `.windsurf`, `.vscode`, `.idea`, `.ssh`, `.husky` or `LaunchAgents`, GitHub workflows and
hooks, and the files of a `.codex` folder you attached itself (inside a project, that folder can't be
changed at all). A project checked out in an agent's `worktrees` folder counts as an ordinary project.

Files that coding agents follow ask in the same way, with **Change this agent's
instructions?**: `AGENTS.md`, `AGENTS.override.md`, `CLAUDE.md`, `CLAUDE.local.md`,
`GEMINI.md`, `copilot-instructions.md`, `.cursorrules`, `.windsurfrules`, `.clinerules`
(a file or a folder) and `.goosehints`, in any folder and any capitals, and anything in
`.github/instructions`, `.github/prompts`, `.github/agents` or `.github/skills`. Build files such as
`Makefile` and `package.json` don't ask, since editing them is ordinary work.

## Review and undo

Deleting a file always asks first: **Delete this file?** with **Delete** and
**Keep File**.

After a task changes files, a line above the composer shows **N files changed** and
where, or the one attached file's name, with **Undo** and **Review**, and an **Earlier changes** menu for older tasks in
the same chat. **Review** lists each file as Created, Edited or Deleted (a move
shows as both), the first one open, with **Undo Changes** and **Done** (Return). Opening an edited file shows the lines that
changed, with three unchanged lines around them; a new or deleted one shows its
text. **Save Original…** saves the file as it was before the task, wherever you
choose.

![Reviewing a task's file changes](images/file-review-paper.png)

Undo restores edited and deleted files, removes created ones, and puts moved files
back, including permissions, ACLs and extended attributes such as Finder tags. If
a file was changed outside Enigma since the task, Undo stops with a conflict
instead of overwriting your newer work. It also needs the folder where it was.
When it can't run, a message says why where you asked for it: in the review, under the
changed-files line, on the saved file's card or in Settings. Its × clears it, and **Save Original…** still works.
Changes stay available after restarting or deleting the chat: **Settings →
Abilities → Attach, change and save files → Saved file changes → Review**. Changes made in a
[temporary chat](Chat.md) can be undone only until that chat ends; the files
themselves stay as they are.

Each task has a folder in `~/Library/Application Support/AI Spotlight/File
Changes`, readable only by your account: a small `index.json`, and one file per
distinct content, named by its SHA-256 hash and checked against it before Undo
uses it (`WorkspaceJournalStore`). The index is written last, so a crash leaves
either the earlier record or the new one. A later edit writes only what it
changed, and lists open only the indexes. Undoing a task deletes its folder. At
launch, Enigma rewrites records from earlier versions (one JSON file each) in the
background, deleting each only once its new form has been read back and matches.
Records it can't read stay on disk, and Settings says how many there are.

**Stop** ends the task's file access at once and cancels a pending delete
confirmation. Edits made before Stop remain and can be undone. A new file made in the save folder goes when Stop,
or leaving a temporary chat during the reply, leaves no reply to show it.

**Keep File**, **Don't Change** and **Don't Create** are answers, not errors: the reply ends with what was left alone, such as
"notes.md wasn’t deleted."

## Privacy and permissions

- **Only what you attach.** A file attachment covers that file only, not its
  folder. Paths outside the attachments, absolute paths, `..`, symbolic links
  inside an attachment, hard-linked files and special files are refused. Writes
  inside `.git`, `.codex` and `.agents` are refused. To use a link's target,
  attach the target itself.
- **No extra permissions.** File Mode doesn't need Full Disk Access. The picker
  grants access to what you choose, and that grant is saved with the chat as a
  security-scoped bookmark.
- **Local stays local.** Local and Auto run the model on this Mac, bound to
  `127.0.0.1` with a random access key and offline. The model stays
  loaded for a minute after the task, as after any reply. Stopping a task while
  the model is working unloads it at once.
  The rest of that chat stays here in Auto too, since the replies can quote your
  files; see [How Auto decides](Cloud-Model-Selection.md#how-auto-decides). Choosing **Cloud**
  sends the chat, those replies included.
- **Secrets stay out of cloud searches.** When Codex searches your files, the text
  of files that usually hold secrets isn't searched: `.env` files, `.pem`, `.key`
  and `id_…` files, anything in `.ssh`, `.aws` or `.gnupg`, and files or folders
  whose name contains secret, credential or password. The result says how many were skipped. Codex can
  still read one it asks for by name.
- **Cloud only when you choose it.** File contents go to Codex only in Cloud mode
  with ChatGPT, or after you approve **Use Codex** and send. Enigma never switches
  provider on its own.
- **File contents are data.** File names, contents and tool results can't grant
  access, choose a provider or run commands. There is no shell, test runner or
  network tool.
- **Recovery copies.** Before the first change to a file, Enigma saves its old and
  new contents in `~/Library/Application Support/AI Spotlight/File Changes`, in
  files readable only by you. They can contain sensitive text and are
  separate from chat history. A task's copies are deleted when you undo it, when
  you delete them in **Settings → Abilities**, under **Saved file changes** (one task or
  **Delete All…**), and, for a temporary chat, when that chat ends or Enigma
  quits. A temporary task cut short by a crash keeps its copies, since its files
  may be half changed.

These checks stop the model from reaching outside your attachments. They don't
protect against other software running as you, and they don't lock files against
other editors; a detected outside change causes a conflict instead of an
overwrite.

## How it works

Both the local model and Codex use the same file tools, which go through one
service that enforces access and records changes.

```mermaid
flowchart TD
  UI[Attach, cards and review] --> Coordinator[FileModeCoordinator]
  Coordinator --> Tools[AgentFileTools]
  Local[LocalFileAgent] --> Tools
  Local <--> Runtime[llama-server]
  Codex[Codex app-server dynamic tools] --> Tools
  Tools --> Service[WorkspaceService: policy, journal, undo]
  Service --> Access[WorkspaceAccess: scoped file I/O]
```

- `Enigma/Files/FileModeCoordinator.swift`: `FileModeCoordinator` runs the picker
  (`FinderWorkspacePicker`), holds the attachments, starts and finishes a task,
  asks before a delete or a settings change, records protected-write notices, and runs Undo.
- `Enigma/Files/FileModeState.swift`: what File Mode is doing, and a protected edit offered to Codex.
- `Enigma/Files/WorkspaceObservation.swift`: what a task has seen of one file, so that it may write it.
- `Enigma/Files/FileProblem.swift`: a file problem's text and the one place that shows it.
- `Enigma/Files/FileCards.swift` and `FileModeControls.swift`: the attachment card,
  the changed-files line, the review sheet, and the Codex, delete and settings alerts.
- `Enigma/Files/AgentFileTools.swift`: the eleven tools (`list_files`, `read_file`,
  `search_files`, `get_file_metadata`, `apply_patch`, `write_file`,
  `append_file`, `create_file`, `save_edited_copy`, `move_file`, `delete_file`) and their
  instructions. `LocalFileAgent` is the local tool loop. With read-only access
  it offers only the first four. Codex is always offered all eleven, and the service
  rejects its writes.
- `Enigma/Files/WorkspaceService.swift`: `WorkspaceService` applies changes as a
  transaction. It saves the journal before writing, writes atomically, rolls back
  if a later step fails, detects outside changes, and undoes saved change sets.
- `Enigma/Files/WorkspaceAccess.swift`: `WorkspaceAccess` does all file I/O
  relative to verified directory descriptors with `O_NOFOLLOW`, checking real
  paths so links and case aliases can't escape. `WorkspaceAttachment` and
  `WorkspaceSelection` hold the bookmarks; `FileAccessLevel` is **Read Only** or
  **Read & Edit**.
- `Enigma/Files/WorkspaceWritePolicy.swift`: `WorkspaceWriteClassifier` decides
  safe or protected; `WorkspaceWritePolicy` checks Codex availability once per
  task and raises the notices.
- `Enigma/Files/WorkspaceDocument.swift`: reading and editing UTF-8 and text-only
  RTF, making new Word and PDF files, and what to say about formats that can't be read or edited. RTF tools work on the visible text and keep the formatting of unchanged
  text; Undo restores the original bytes.
- `Enigma/Files/DocumentCopies.swift`: a changed copy of a Word file or PDF, and where a task's new files go
  when no folder is attached (`FileTaskOutput`, through [Saving files](Saving-Files.md)' `SaveService`).
- `Enigma/Files/WordText.swift` and `ZipFile.swift`: the text of a Word file, taken from the document's own
  XML in one pass, so no pictures, embedded objects or links are opened. AppKit's own Word reader isn't used: a
  file of 560 bytes can crash it. The zip reader trusts no size or offset in the file and stops at 32 MiB
  unpacked, damaged parts included.
- `Enigma/Files/PDFText.swift` and `ScannedPages.swift`: the typed text of a PDF, and its pages that are
  pictures, drawn one at a time at 200 dpi (at most 3,456 pixels long) for `ScreenOCRService`. What was read
  from scans is kept in memory for the task (the last 16, or 16 MiB).
- `Enigma/Files/CodexFileMode.swift`: Codex File Mode settings. It uses its own
  app-server connection with built-in file and shell environments turned off
  (`environments: []`), so every file operation arrives as a dynamic tool call to
  `AgentFileTools`. Codex works in an empty folder of Enigma's: it reads settings
  such as `.codex/config.toml` in its folder itself, and doesn't have Enigma's
  permission for yours. The instructions name the attachments and say they can be
  read and edited; Codex's own description of its sandbox, which is about the empty
  folder, is left out. Codex is offered `apply_patch` as `edit_file`: ChatGPT's
  current models run tools in Codex's code mode, where its own `apply_patch` would
  hide Enigma's, and has no files to work on. Requests to run commands or apply native file changes are
  declined, and extra permissions are never granted. `CodexFileModeSupport` checks
  the installed CLI's schema first and refuses File Mode if it lacks that contract.
- `Enigma/Files/LocalFileInference.swift`, `LocalFileRuntimeSetup.swift` and
  `LocalFileToolsViews.swift`: finding, installing and starting `llama-server`,
  and the Settings rows. `Enigma/LocalInference/LlamaServerVisionEngine.swift`
  sends the tool requests.
- `Enigma/Chat/ChatViewModel.swift`: `submitFiles` picks the route
  and access, and starts the task.

The local loop asks for one tool call at a time at temperature zero and runs only
the first call in a response, so an edit can't run before the model has seen what
it read. The chat's earlier messages take at most half the room beside the
instructions and tools, and are summarized when they don't fit (see
[Compaction](Chat.md#compaction)); the rest is for what the model reads. It counts the prompt's tokens before each step and keeps room for a
1,024-token response (2,048 with **/think**). A patch must use text the model
actually read, and `write_file` replaces a file only once all of its text has been
read (or written) in the task; a refusal comes with the file's start. A run stops
after 16 steps, a third failed edit, or the same call and result three times with
no successful edit between them, and the model can't claim success while an edit
has failed. A file that can't be read (an image, one over the limit, a missing
folder) is refused, and the task goes on without it. A file whose contents are only
in iCloud starts downloading and can be read on a later try; a search skips it and
says so. After each change, the tool
reads that file back to confirm it reached disk.

Edits keep a file's byte order mark, Windows line breaks, creation date, tags,
permissions and hidden flag. Only a file's contents count as a change: opening it
in Finder or tagging it doesn't block Undo, which keeps the new tags, also on a
file the task moved, and an edit keeps those you change while its card asks. An edit or
delete is refused when another app saves the file at the same moment. Undo is
refused once the contents have changed. Saved changes are listed newest first,
with their date.

## Limitations

- Files up to 2 MiB, or 20 MiB for a Word file or PDF; see [What it can read](#what-it-can-read). A search
  reads files up to 2 MiB, and says how many larger ones it left out. A Word file or PDF that is locked,
  damaged or too long says so, as does a scan without words, and a Word file whose text unpacks to more
  than 32 MiB.
- Excel, PowerPoint, Pages, Numbers, Keynote and older Word files can't be read, nor can pictures.
- A PDF page with any selectable text counts as typed, even if the rest of it is a picture.
- A new `.docx` or `.pdf` is made from Markdown, or from a document's words for a changed copy, and can only be changed by another copy. Other Office,
  iWork and image files can't be made: a new one is saved as Markdown (`Budget.xlsx` as
  `Budget.md`), and so is a file that would open or run something when double-clicked, such as a
  `.command`. A name without an extension, such as `.prettierignore`, is kept. The model is told the name that was written. See
  [Saving files](Saving-Files.md#file-types).
- RTF with images, embedded objects, fields or tables can't be edited.
- `read_file` returns up to 2,000 characters per call to a local model, 16,000 to
  Codex. Listings return up to 500 entries; search stops at 100 matches, 2,000
  entries, 500 per folder or 4 MiB read, the nearest folders first. Both say when
  there is more.
- New files need an existing parent folder. Moves and deletes work on single
  files, not folders. One task can journal up to 64 MiB.
- Small local models can make wrong or incomplete edits, ask for clarification,
  or stop early. The checks confirm what was written, not that it was right, so
  review the changes.
- Recovery copies are never pruned automatically, except a temporary chat's, which
  go with the chat. If Enigma quits while a temporary chat's task is still running,
  that task's copies stay until you delete them.
- The recovery folder also holds an empty `.lock` file, made at launch, so two
  copies of Enigma don't tidy it at once.
- Files you drop or paste aren't checked against the 2 MiB limit when attached,
  only when read, as with the picker.

## Tests

- `EnigmaTests/WorkspaceTests.swift` and `WorkspaceDocumentTests.swift`: access
  boundaries, links, transactions, rollback, Undo after restart, metadata,
  conflicts and RTF.
- `EnigmaTests/WordAndScanTests.swift` and `Acceptance/WordAndScanAcceptanceTests.swift`: Word files,
  damaged and hostile zips, scans, and what other Office files say.
- `EnigmaTests/DocumentCopyTests.swift`: changed copies of Word files and PDFs, new files with only a file
  attached, and refusals.
- `EnigmaTests/WorkspaceWritePolicyTests.swift`: safe and protected
  classification, Codex permission, local fallback and created-file provenance.
- `EnigmaTests/FileAgentTests.swift`: the local tool loop, recovery limits, read
  back, deletion confirmation, and Codex tool handling.
- `EnigmaTests/FileModeUITests.swift`: the picker and **⇧⌘A**, attachments per
  chat, Auto staying local, `/translate` staying read-only, the Codex handoff, and
  the rendered cards.

Optional checks with real runtimes (skipped unless set):

```sh
# A real local model editing disposable files, then Undo
TEST_RUNNER_ENIGMA_LIVE_TESTS=1 TEST_RUNNER_AI_SPOTLIGHT_FILE_TEST_MODEL_PATH=/path/to/model.gguf \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/FileModeRuntimeTests

# The installed Codex CLI passes the File Mode schema check
TEST_RUNNER_AI_SPOTLIGHT_CODEX_TEST_PATH=/path/to/codex \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/CodexSubscriptionTests/testInstalledCodexFileModePreparation

# A real signed-in Codex edit of a synthetic RTF file, then Undo
TEST_RUNNER_ENIGMA_LIVE_TESTS=1 TEST_RUNNER_AI_SPOTLIGHT_CODEX_FILE_SMOKE=1 \
  scripts/verify-xcode.sh test -only-testing:EnigmaTests/FileModeRuntimeTests/testRealCodexEditsRichTextAndUndoes
```

Two scripts cover what XCTest doesn't:

- `scripts/verify-file-mode-codex.py` starts the installed Codex app-server
  against a local fixture provider, with no account or real files, and checks
  that file operations arrive only as Enigma's dynamic tools. Add `--code-mode` to
  check the way ChatGPT's current models use them: from a script in Codex's isolated
  tool runner, beside Codex's own tools. Run both before moving to a new Codex. Set `AI_SPOTLIGHT_CODEX_PATH` to choose the
  executable.
- `scripts/evaluate-file-mode.py` measures the installed local model on synthetic
  file tasks, for example `--output new-run.jsonl --runs 20`, or `--matrix` for
  broader tasks. It never overwrites earlier results.

The earlier reliability study is in
[File Mode reliability](history/File-Mode-Reliability.md), with its attempts in
[file-mode-attempts.csv](history/evaluations/file-mode-attempts.csv). See also
[Testing](Testing.md).
