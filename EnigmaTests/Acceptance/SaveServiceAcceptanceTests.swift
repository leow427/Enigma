import XCTest
@testable import Enigma

/// F39 spec §1, §3.1, §4 and §7: saving on a disk. First what must never happen, then what should.
///
/// A test that something never happens also checks that the save itself worked, or was refused with the
/// right words. Without that it would pass with no feature at all.
@MainActor
final class SaveServiceAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  // MARK: Never overwrite someone's file

  func testATakenNameGetsANumberAndTheirFileIsUntouched() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try Data("theirs".utf8).write(to: folders.enigma.appending(path: "notes.txt"))
    let first = try await folders.save("notes.txt", .text("one"))
    let second = try await folders.save("notes.txt", .text("two"))
    XCTAssertEqual([first.name, second.name], ["notes 2.txt", "notes 3.txt"])
    XCTAssertEqual(["notes.txt", "notes 2.txt", "notes 3.txt"].map { Folders.text(folders.enigma.appending(path: $0)) },
                   ["theirs", "one", "two"])
  }

  func testTheirFileIsSafeEvenWhenTheSaveMayReplaceEarlierOnes() async throws {
    let folders = try Folders(self)
    let theirs = try folders.everything()
    let saved = try await folders.save("main.py", .text("print('mine')\n"), to: folders.attachedProject(), replacing: true)
    XCTAssertEqual(saved.name, "main 2.py")
    var expected = theirs
    expected["MyProject/main 2.py"] = Data("print('mine')\n".utf8).base64EncodedString()
    XCTAssertEqual(try folders.everything(), expected)
  }

  func testANameThatDiffersOnlyInCapitalsIsTaken() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try Data("theirs".utf8).write(to: folders.enigma.appending(path: "Notes.txt"))
    _ = try await folders.save("notes.TXT", .text("mine"), replacing: true)
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "Notes.txt")), "theirs")
    XCTAssertEqual(Folders.names(in: folders.enigma).count, 2)
  }

  func testAFolderOrALinkWithTheNameIsTakenAndNothingIsWrittenThroughTheLink() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    let manager = FileManager.default
    try manager.createDirectory(at: folders.enigma.appending(path: "a.txt"), withIntermediateDirectories: false)
    try manager.createSymbolicLink(at: folders.enigma.appending(path: "b.txt"), withDestinationURL: folders.outside.appending(path: "keep.txt"))
    try manager.createSymbolicLink(at: folders.enigma.appending(path: "c.txt"), withDestinationURL: folders.outside.appending(path: "new.txt"))
    var expected = try folders.everything()
    for name in ["a", "b", "c"] {
      let saved = try await folders.save("\(name).txt", replacing: true)
      XCTAssertEqual(saved.name, "\(name) 2.txt")
      expected["Documents/Enigma/\(name) 2.txt"] = Data("mine".utf8).base64EncodedString()
    }
    XCTAssertEqual(try folders.everything(), expected)
  }

  func testANameChangedToMarkdownDoesNotOverwriteEither() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try Data("theirs".utf8).write(to: folders.enigma.appending(path: "Budget.md"))
    let saved = try await folders.save("Budget.xlsx", .text("| a |"), replacing: true)
    XCTAssertEqual(saved.name, "Budget 2.md")
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "Budget.md")), "theirs")
  }

  func testAfterNinetyNineTheSaveStopsRatherThanOverwrite() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    for number in 1...98 {
      try Data("\(number)".utf8).write(to: folders.enigma.appending(path: number == 1 ? "a.txt" : "a \(number).txt"))
    }
    let last = try await folders.save("a.txt")
    XCTAssertEqual(last.name, "a 99.txt")
    let full = try folders.everything()
    let refusal = await folders.refusal("a.txt")
    XCTAssertEqual(refusal, "There are too many files named a.txt.")
    XCTAssertEqual(try folders.everything(), full)
  }

  func testOnlyThisChatsOwnUnchangedSaveIsReplaced() async throws {
    let folders = try Folders(self)
    let first = try await folders.save("calc.py", .text("1"), replacing: true)
    let second = try await folders.save("calc.py", .text("2"), replacing: true)
    XCTAssertEqual([first.name, second.name], ["calc.py", "calc.py"])
    XCTAssertEqual(Folders.text(first.url), "2")
    XCTAssertEqual(Folders.names(in: folders.enigma), ["calc.py"])

    let otherChat = try await folders.save("calc.py", .text("3"), chat: UUID(), replacing: true)
    XCTAssertEqual(otherChat.name, "calc 2.py", "Another chat's save")
    let button = try await folders.save("calc.py", .text("4"))
    XCTAssertEqual(button.name, "calc 3.py", "The buttons always make a new file")
    XCTAssertEqual(Folders.text(first.url), "2")
  }

  func testASaveSomeoneHasChangedSinceIsNotReplaced() async throws {
    let folders = try Folders(self)
    let first = try await folders.save("calc.py", .text("1"), replacing: true)
    try Data("1, and their work".utf8).write(to: first.url)
    let second = try await folders.save("calc.py", .text("2"), replacing: true)
    XCTAssertEqual(second.name, "calc 2.py")
    XCTAssertEqual(Folders.text(first.url), "1, and their work")
  }

  func testUndoKeepsAFileSomeoneHasChangedSince() async throws {
    let folders = try Folders(self)
    let saved = try await folders.save("calc.py", .text("1"))
    try Data("1, and their work".utf8).write(to: saved.url)
    let change = try XCTUnwrap(folders.files.changes.first { $0.id == saved.changeSetID })
    await folders.files.undo(change)
    XCTAssertNotNil(folders.files.error)
    XCTAssertEqual(Folders.text(saved.url), "1, and their work")
  }

  // MARK: Never save outside the chosen folder

  func testANameThatIsAPathSavesInsideTheFolder() async throws {
    let folders = try Folders(self)
    var expected = try folders.everything()
    for destination in [SaveDestination.enigmaFolder(), try folders.attachedProject()] {
      let inside = destination == .enigmaFolder() ? "Documents/Enigma" : "MyProject"
      expected[inside] = "folder"
      for (index, path) in ["../../Outside/x", "/etc/x", "~/x", "..", folders.outside.path + "/x"].enumerated() {
        let saved = try await folders.save(path + "\(index).txt", to: destination)
        XCTAssertEqual(saved.url.deletingLastPathComponent().path, folders.root.appending(path: inside).path, path)
        expected["\(inside)/\(saved.name)"] = Data("mine".utf8).base64EncodedString()
      }
    }
    XCTAssertEqual(try folders.everything(), expected)
  }

  func testASubfolderThatLeadsElsewhereOrTooDeepIsRefused() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try Data("theirs".utf8).write(to: folders.enigma.appending(path: "taken"))
    let before = try folders.everything()
    for subfolder in ["..", "../Outside", "a/b", "a/../../Outside", folders.outside.path, ".hidden", ".github/workflows", "taken"] {
      let refusal = await folders.refusal("x.txt", in: subfolder)
      XCTAssertEqual(refusal, "Enigma can save into one new folder at most.", subfolder)
    }
    XCTAssertEqual(try folders.everything(), before)
  }

  func testASubfolderThatIsALinkElsewhereIsNotFollowed() async throws {
    let folders = try Folders(self)
    try FileManager.default.createSymbolicLink(at: folders.project.appending(path: "scripts"), withDestinationURL: folders.outside)
    let before = try folders.everything()
    let refusal = await folders.refusal("x.txt", in: "scripts", to: try folders.attachedProject())
    XCTAssertNotNil(refusal)
    XCTAssertEqual(try folders.everything(), before)
    let ordinary = try await folders.save("x.txt", in: "docs", to: folders.attachedProject())
    XCTAssertEqual(ordinary.url.path, folders.project.appending(path: "docs/x.txt").path)
  }

  func testAnAttachedFolderSwappedForALinkIsNotFollowed() async throws {
    let folders = try Folders(self)
    let destination = try folders.attachedProject()
    try await folders.save("first.txt", to: destination)
    let manager = FileManager.default
    try manager.moveItem(at: folders.project, to: folders.root.appending(path: "Moved"))
    try manager.createSymbolicLink(at: folders.project, withDestinationURL: folders.outside)
    _ = await folders.refusal("second.txt", to: destination)
    XCTAssertEqual(Folders.names(in: folders.outside), ["keep.txt"])
  }

  // MARK: Never save something that runs when it's opened

  func testALauncherIsSavedAsMarkdownInEitherFolder() async throws {
    let folders = try Folders(self)
    for destination in [SaveDestination.enigmaFolder(), try folders.attachedProject()] {
      for ending in ["command", "tool", "terminal", "app", "pkg", "mpkg", "workflow", "scpt", "applescript", "webloc", "inetloc",
                     "fileloc", "url", "desktop"] {
        let saved = try await folders.save("\(ending).\(ending)", .text("open -a Calculator"), to: destination)
        XCTAssertEqual(saved.name, "\(ending).md")
        XCTAssertEqual(saved.note, "Enigma doesn't save .\(ending) files, because they can run when opened.")
        XCTAssertEqual(Folders.text(saved.url), "open -a Calculator", "Saved as given")
      }
    }
    let endings = Set((Folders.names(in: folders.enigma) + Folders.names(in: folders.project)).map { ($0 as NSString).pathExtension })
    XCTAssertEqual(endings, ["md", "py"], "The .py was there before")
  }

  /// The type is decided by the name as it is written, after cleaning.
  func testALauncherCannotHideBehindSpacesDotsCapitalsOrControlCharacters() async throws {
    let folders = try Folders(self)
    for name in ["run.command ", "run.command.", "run.COMMAND", "run.comm\u{0}and", "run.command\n", "x/run.command"] {
      let saved = try await folders.save(name)
      XCTAssertTrue(saved.name.hasSuffix(".md"), "\(name.debugDescription) became \(saved.name)")
    }
    XCTAssertEqual(Folders.names(in: folders.enigma).count, 6)
    XCTAssertTrue(Folders.names(in: folders.enigma).allSatisfy { $0.hasSuffix(".md") })
  }

  func testASavedScriptIsNeverExecutable() async throws {
    let folders = try Folders(self)
    for (name, content) in [("run.sh", "#!/bin/sh\necho hi\n"), ("run.py", "#!/usr/bin/env python3\n"), ("Makefile", "all:\n")] {
      let saved = try await folders.save(name, .text(content))
      XCTAssertEqual(saved.name, name)
      XCTAssertEqual(try Folders.mode(saved.url), Int(WorkspaceAccess.newFileMode), name)
      XCTAssertEqual(try Folders.mode(saved.url) & 0o111, 0, name)
    }
    // Replacing a save that someone made executable is not a way around it.
    let first = try await folders.save("again.sh", .text("one"), replacing: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: first.url.path)
    let second = try await folders.save("again.sh", .text("two"), replacing: true)
    XCTAssertEqual(Folders.text(second.url), "two")
    XCTAssertEqual(try Folders.mode(second.url) & 0o111, 0)
  }

  // MARK: Enigma's folder

  func testEnigmasFolderIsMadeByTheFirstSaveAndNotBefore() async throws {
    let folders = try Folders(self)
    XCTAssertFalse(Folders.exists(folders.enigma))
    let saved = try await folders.save("random_numbers.py", .text("print(4)"))
    XCTAssertEqual(saved.url.path, folders.enigma.appending(path: "random_numbers.py").path)
    XCTAssertEqual([saved.name, saved.folderName], ["random_numbers.py", "Documents › Enigma"])
    XCTAssertNil(saved.note)
  }

  func testTextIsSavedExactlyAsGiven() async throws {
    let folders = try Folders(self)
    for (name, text) in [("a.py", "print('é 🐈')\r\n\tx  "), ("b.md", "# Hi\n\n\n"), ("c.svg", "<svg/>"), ("d.csv", ""), (".gitignore", "build/")] {
      let saved = try await folders.save(name, .text(text))
      XCTAssertEqual(try Data(contentsOf: saved.url), Data(text.utf8), name)
      XCTAssertEqual(saved.name, name)
    }
  }

  func testDeniedAccessSaysSoAndWritesNothing() async throws {
    let folders = try Folders(self)
    let manager = FileManager.default
    try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.documents.path)
    let noFolder = await folders.refusal("a.txt")
    XCTAssertEqual(noFolder, "Enigma can't save to Documents › Enigma.", "The folder can't be made")
    XCTAssertFalse(Folders.exists(folders.enigma))

    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folders.documents.path)
    try folders.makeEnigmaFolder()
    try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folders.enigma.path)
    let locked = await folders.refusal("a.txt")
    XCTAssertEqual(locked, "Enigma can't save to Documents › Enigma.", "The folder can't be opened")
    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folders.enigma.path)
    XCTAssertEqual(Folders.names(in: folders.enigma), [])
  }

  // MARK: Subfolders

  func testOneSubfolderIsMadeForThePersonAloneAndUndoRemovesItOnceEmpty() async throws {
    let folders = try Folders(self)
    let one = try await folders.save("a.py", in: "scripts", to: folders.attachedProject())
    let subfolder = folders.project.appending(path: "scripts")
    XCTAssertEqual(one.folderName, "MyProject › scripts")
    XCTAssertEqual(try Folders.mode(subfolder), 0o700)
    let two = try await folders.save("b.py", in: "scripts", to: folders.attachedProject())
    XCTAssertEqual(Folders.names(in: subfolder), ["a.py", "b.py"])

    await folders.files.undo(try XCTUnwrap(folders.files.changes.first { $0.id == two.changeSetID }))
    XCTAssertEqual(Folders.names(in: subfolder), ["a.py"])
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first { $0.id == one.changeSetID }))
    XCTAssertFalse(Folders.exists(subfolder))
  }

  func testUndoKeepsASubfolderThatHoldsSomethingElse() async throws {
    let folders = try Folders(self)
    let saved = try await folders.save("a.py", in: "scripts", to: folders.attachedProject())
    let theirs = folders.project.appending(path: "scripts/theirs.txt")
    try Data("theirs".utf8).write(to: theirs)
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first { $0.id == saved.changeSetID }))
    XCTAssertFalse(Folders.exists(saved.url))
    XCTAssertEqual(Folders.text(theirs), "theirs")
  }

  // MARK: Undo and Saved file changes

  func testASaveIsListedWithItsChatAndUndoRemovesItAfterARestart() async throws {
    let folders = try Folders(self)
    let saved = try await folders.save("a.py")
    XCTAssertEqual(folders.files.changes.map(\.id), [saved.changeSetID])
    XCTAssertEqual(folders.files.changes.first?.conversationID, Folders.chat)

    let later = FileModeCoordinator(picker: folders.picker, journalDirectory: folders.files.journalDirectory)
    await later.loadChanges()
    await later.undo(try XCTUnwrap(later.changes.first { $0.id == saved.changeSetID }))
    XCTAssertFalse(Folders.exists(saved.url))
  }

  func testUndoOfAReplacementRestoresTheEarlierSaveAfterARestart() async throws {
    let folders = try Folders(self)
    try await folders.save("a.py", .text("one"), replacing: true)
    let saved = try await folders.restarted().save(name: "a.py", content: .text("two"), destination: .enigmaFolder(),
                                                  conversationID: Folders.chat, replacingSaved: true)
    XCTAssertEqual(saved.name, "a.py", "A restart doesn't forget which files are this chat's")
    XCTAssertEqual(Folders.text(saved.url), "two")
    let later = FileModeCoordinator(picker: folders.picker, journalDirectory: folders.files.journalDirectory)
    await later.loadChanges()
    await later.undo(try XCTUnwrap(later.changes.first { $0.id == saved.changeSetID }))
    XCTAssertEqual(Folders.text(saved.url), "one")
  }

  // MARK: Failures

  func testAFileOverTwoMegabytesIsRefusedAndOneAtTheLimitIsSaved() async throws {
    let folders = try Folders(self)
    let limit = String(repeating: "a", count: WorkspaceAccess.fileLimit)
    let refusal = await folders.refusal("big.txt", .text(limit + "a"))
    XCTAssertEqual(refusal, "This file is too large to save (over 2 MB).")
    XCTAssertEqual(Folders.names(in: folders.enigma), [])
    let saved = try await folders.save("big.txt", .text(limit))
    XCTAssertEqual(try Data(contentsOf: saved.url).count, WorkspaceAccess.fileLimit)
  }

  func testAFailedConversionSaysSoAndWritesNothing() async throws {
    struct Failure: Error {}
    let folders = try Folders(self, renderer: SaveDocumentRenderer(word: { _ in throw Failure() }, pdf: { _ in throw Failure() }))
    let word = await folders.refusal("Cats.docx", .markdown("# Cats"))
    let pdf = await folders.refusal("Cats.pdf", .markdown("# Cats"))
    XCTAssertEqual(word, "Enigma couldn't make this Word document.")
    XCTAssertEqual(pdf, "Enigma couldn't make this PDF.")
    XCTAssertEqual(Folders.names(in: folders.enigma), [])
  }

  func testAFailedWriteLeavesNothingBehind() async throws {
    let folders = try Folders(self)
    try await folders.save("before.txt", to: folders.attachedProject())
    let before = try folders.everything()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.project.path)
    let refusal = await folders.refusal("after.txt", to: try folders.attachedProject())
    XCTAssertNotNil(refusal)
    XCTAssertEqual(try folders.everything(), before)
  }

  // MARK: Saved as Markdown instead

  func testCodeWhoseTypeFellBackIsFencedSoItReadsAsMarkdown() async throws {
    let folders = try Folders(self)
    let requested = try await folders.save("main.gleam", .text("pub fn main() {}"))
    XCTAssertEqual(requested.name, "main.md")
    XCTAssertEqual(Folders.text(requested.url)?.trimmingCharacters(in: .newlines), "```gleam\npub fn main() {}\n```")
    let block = try await folders.save("untitled.md", .text("+++", language: "brainfuck"))
    XCTAssertEqual(Folders.text(block.url)?.trimmingCharacters(in: .newlines), "```brainfuck\n+++\n```")
  }

  func testContentForAFormatEnigmaCantMakeIsSavedAsGiven() async throws {
    let folders = try Folders(self)
    let saved = try await folders.save("Budget.xlsx", .text("| Rent | 900 |"))
    XCTAssertEqual([saved.name, saved.note], ["Budget.md", "Enigma can't make .xlsx files."])
    XCTAssertEqual(Folders.text(saved.url), "| Rent | 900 |")
  }

  func testAnUnknownTextTypeIsKeptInAnAttachedFolder() async throws {
    let folders = try Folders(self)
    let saved = try await folders.save("main.gleam", .text("pub fn main() {}"), to: folders.attachedProject())
    XCTAssertEqual([saved.name, saved.folderName], ["main.gleam", "MyProject"])
    XCTAssertEqual(Folders.text(saved.url), "pub fn main() {}")
  }
}
