# Saving files

Save a reply or a code block as a file on your Mac, or ask for one: "write me a Python file that
prints ten random numbers", "save that as a Word document". Nothing needs to be attached first.

![A reply with its Save buttons, and the card for a saved file](images/saving-files-paper.png)

## How to use it

- **Save code** (↓ in a tray, beside **Copy code**) saves that block at once. It saves exactly what
  Copy copies.
- **Save reply** (beside **Copy reply**) is a menu: **Word Document**, **PDF**, **Markdown** and
  **Plain Text**.
- **Ask for a file.** Cloud models, and the local models that
  [choose their own tools](Slash-Commands.md#models-that-choose-their-own-tools), have a `save_file`
  tool. The line above the reply says **Saving file…**. Other local models have the two buttons only,
  and so does a message with a screenshot attached. With files or a folder attached, the model writes
  through [File Mode](File-Mode.md) instead: into the attached folder, or with only files attached, into the save
  folder below, with the same card.

A card under the reply says **Saved random_numbers.py** and where, with **Open**, **Show in Finder**
and **Undo**. A reply that saved a file without writing anything says so in its text, also when it was
stopped or failed. Cards go when you quit Enigma. The files stay, and Undo stays in the changed-files line
above the composer. An Undo there, or in Settings, is on the card too: it then says **Removed random_numbers.py**, or
**Restored the earlier random_numbers.py** for a replaced one, and has no buttons.

## Where files go

- **Documents › Enigma**, made by the first save. macOS asks once whether Enigma may use your
  Documents folder. If it may not, the card says so and **Choose Folder…** picks another and saves
  there.
- **An attached folder**, if a message before that reply was sent with one and **Read & Edit** access.
  The most recent wins, also after you reopen the chat. If it was moved, renamed or deleted, the file
  goes to Documents › Enigma and the card says why. Folders sent with **Read Only** are never used.

**Save folder**, in **Settings → Abilities → Attach, change and save files**, changes the first one. **Use Default** goes back. If the chosen
folder is missing, files go to Documents › Enigma and Settings says so.

A model may also name one subfolder ("in scripts"), which Enigma makes if it isn't there. Deeper
ones, hidden ones and links are refused.

## Names

A code block takes its name from a comment on its first line (`# calc.py`), or from the line just above
it ("Here is **calc.py**:"), and is otherwise `untitled` with its language's extension. For a terminal
command, only a shell script's name in that line counts, so the command under "Run `calc.py`:" is
`untitled.sh`. A reply takes
its first heading, or its first line.

Enigma never saves over another file. If `calc.py` is taken, the file is `calc 2.py`, up to
`calc 99.py`. The one exception: when you ask a model to change a file it saved earlier in the same
chat, it replaces its own file, unless anyone has changed it since. Undo brings the earlier version back.

## File types

- **Word, PDF and rich text** are real documents. Word and PDF keep headings, bold, italic, lists and
  code. Tables are written as tab-separated rows.
- **Text and code** are saved exactly as written, and never as a program that can run by itself.
- **Everything else becomes Markdown**, and the card says why: formats Enigma can't make (`.xlsx`,
  `.pages`, `.png`), names without a file type, files that open or run something when double-clicked (`.command`, `.app`,
  `.webloc`), and in Enigma's own folder extensions it doesn't know. An attached folder keeps those.

Files can be up to 2 MB.

## Permission and privacy

- A click on Save, or asking for a file, is the permission. There is no question for an ordinary new
  file.
- In an attached folder, a model asks first when the name could change how other software behaves:
  hidden files, agent instructions such as `AGENTS.md`, `CLAUDE.md` or `.cursorrules`, configuration files, and names with *secret*,
  *credential* or *password*, and files that could run by themselves, such as one in `LaunchAgents`. The card says **Create config.json in MyProject?** with **Don't Create**
  (Escape) and **Create**. Stopping the reply counts as Don't Create. Your own click on Save doesn't ask.
- `save_file` can only add a file. It can't list, read, move or delete any, and tells the model only
  the name it saved and the folder's name, never its path.
- Undo keeps a copy of what was saved on this Mac, with File Mode's
  [recovery copies](File-Mode.md#review-and-undo). In a temporary chat the file stays, and its copy and
  Undo go when the chat does.
- The chat's history remembers which folders were sent with Read & Edit. The log records that
  `save_file` ran, and never a name, folder or content.

## How it works

- `Enigma/Files/SaveService.swift`: `SaveService` plans a save (`SavePlan`: name, type, bytes), finds a
  free name and writes it through `WorkspaceService.save`, so it has File Mode's checks for links and
  moved folders, atomic writes and saved Undo. `SaveDestination` picks the folder, `SaveFolder` holds
  Enigma's own, and an extension of `ChatViewModel` puts cards on replies.
- `Enigma/Files/SaveFileType.swift`: `SaveFileType` decides each extension, and `SaveName` cleans and
  finds names.
- `Enigma/Files/SaveDocumentRenderer.swift`: Word and PDF, from the same rich text as Copy reply.
- `Enigma/Files/SaveTools.swift`: the `save_file` tool. `NativeToolPlan.offeredParts` adds it.
- `Enigma/Files/SaveCards.swift`: the buttons, the saved-file card and the approval card.
- `WorkspaceWriteClassifier.classifyNewFile` decides which new names need an answer.

## Limitations

- Code isn't checked or run.
- A local model can write about 1,000 tokens in one step (around 700 words), or 2,000 with `/think`. A longer
  file ends the reply with an error and saves nothing. Ask for the text in the chat and use **Save
  reply**, or use a cloud model.
- Word and PDF files have no images, page numbers or table grids.
- A saved file can't be edited from the chat, except that a model can write its own again. Attach it to
  edit it with File Mode.

## Tests

- `EnigmaTests/Acceptance/`: the behaviour the owner approved, by area. `SaveButtonsAcceptanceTests`
  shows windows, so it runs on GitHub.
- `EnigmaTests/SaveServiceTests.swift`: more launcher types, chosen folders, two saves at once and
  temporary chats.
- `EnigmaTests/SaveSnapshotTests.swift`: pictures of the buttons, menu, cards and Settings row.
