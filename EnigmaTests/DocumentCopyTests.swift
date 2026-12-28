import PDFKit
import XCTest
@testable import Enigma

/// Asking for a change to a Word file or PDF gives a new file with every word of the old one.
@MainActor
final class DocumentCopyTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  private func call(_ name: String, _ fields: [String: CodexValue]) -> NativeScriptedInference.Step {
    .call(name, String(decoding: try! JSONEncoder().encode(CodexValue.object(fields)), as: UTF8.self))
  }

  private func change(_ path: String, _ old: String, to new: String, _ more: [String: CodexValue] = [:]) -> NativeScriptedInference.Step {
    call("save_edited_copy", ["path": .string(path), "old_text": .string(old), "new_text": .string(new)].merging(more) { $1 })
  }

  private func plan(in folder: URL) throws -> (url: URL, data: Data) {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/Files/study-room.docx")
    let url = folder.appending(path: "Plan.docx"), data = try Data(contentsOf: fixture)
    try data.write(to: url)
    return (url, data)
  }

  private func words(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    return url.pathExtension == "pdf" ? try XCTUnwrap(PDFDocument(data: data)?.string) : try WordText.text(data).text
  }

  func testAChangeToAnAttachedWordFileGivesANewOneWithAllItsWords() async throws {
    let folders = try Folders(self)
    let (url, original) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March"), .text("It opens on 4 March now.")])
    try await chat.sendFiles([url], prompt: "Change 3 March to 4 March")

    let made = folders.enigma.appending(path: "Plan edited.docx")
    XCTAssertEqual(try words(made), try WordText.text(original).text.replacing("3 March", with: "4 March"))
    XCTAssertEqual(try Data(contentsOf: url), original, "The document itself stays as it was")
    XCTAssertEqual(Folders.names(in: folders.outside), ["Plan.docx", "keep.txt"])
    XCTAssertNil(chat.model.failure)
    let reply = try chat.reply.content
    XCTAssertEqual(reply, "Made a new file, Plan edited.docx, with this change. It has the words of Plan.docx, but not its layout, tables, pictures, equations or list numbers. "
      + "Plan.docx wasn't changed.\n\nIt opens on 4 March now.")
    let card = try XCTUnwrap(chat.cards.first)
    XCTAssertEqual(chat.cards.count, 1)
    XCTAssertEqual(card.title, "Saved Plan edited.docx")
    XCTAssertEqual(card.details, ["In Documents › Enigma"])
    await chat.model.perform(.undo, onSaveCard: card.id)
    XCTAssertFalse(Folders.exists(made))
    XCTAssertEqual(chat.cards.map(\.title), ["Removed Plan edited.docx"])
  }

  /// A PDF's lines end where its page made them, which a model writes as a space.
  func testAChangeToAPDFMayCrossALineBreak() async throws {
    let folders = try Folders(self)
    let url = folders.outside.appending(path: "Kiln.pdf")
    let sentence = "Fire the kiln to 1,140 degrees on Saturday, wait for it to cool down for a whole day, and then open the door slowly with both gloves on your hands."
    try SaveDocumentRenderer.document(.pdf, markdown: sentence + "\n\nAsk Sam.").write(to: url)
    let lines = try words(url).split(separator: "\n").map(String.init)
    let ends = try [XCTUnwrap(lines[0].split(separator: " ").last), XCTUnwrap(lines[1].split(separator: " ").first)].map(String.init)
    let chat = await SaveTestChat(folders, self, steps: [change("Kiln.pdf", ends.joined(separator: " "), to: "NEW WORDS"), .text("Done.")])
    try await chat.sendFiles([url], prompt: "Change it")
    let made = try words(folders.enigma.appending(path: "Kiln edited.pdf"))
    func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    XCTAssertEqual(flat(made), flat(sentence + " Ask Sam.").replacing(ends.joined(separator: " "), with: "NEW WORDS"))
  }

  func testSeveralChangesGoIntoOneNewFileWithOneCard() async throws {
    let folders = try Folders(self)
    let (url, original) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [
      change("Plan.docx", "3 March", to: "4 March"), change("Plan edited.docx", "Ask Sam", to: "Ask Ola"),
      change("Plan.docx", "Lamp", to: "Light"), .text("Done.")])
    try await chat.sendFiles([url], prompt: "Change three things")
    XCTAssertEqual(Folders.names(in: folders.enigma), ["Plan edited.docx"])
    let text = try words(folders.enigma.appending(path: "Plan edited.docx"))
    XCTAssertEqual(text, try WordText.text(original).text.replacing("3 March", with: "4 March").replacing("Ask Sam", with: "Ask Ola").replacing("Lamp", with: "Light"))
    XCTAssertEqual(chat.cards.map(\.title), ["Saved Plan edited.docx"])
    XCTAssertEqual(try chat.reply.content.components(separatedBy: "Made a new file").count, 2, "Said once")
    await chat.model.perform(.undo, onSaveCard: try XCTUnwrap(chat.cards.first).id)
    XCTAssertEqual(Folders.names(in: folders.enigma), [], "One Undo takes it all back")
  }

  /// A small model misses the words once and then names the new file: the change it asked for was made.
  func testAChangeTriedAgainOnTheCopyIsSettled() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [
      change("Plan.docx", "3 March", to: "4 March"), change("Plan.docx", "Lantern", to: "Light"),
      change("Plan edited.docx", "Lamp", to: "Light"), .text("Done.")])
    try await chat.sendFiles([url], prompt: "Change two things")
    XCTAssertNil(chat.model.failure)
    let reply = try chat.reply.content
    XCTAssertTrue(reply.hasSuffix("Done."), reply)
    let text = try words(folders.enigma.appending(path: "Plan edited.docx"))
    XCTAssertTrue(text.contains("4 March") && text.contains("Light"), text)
  }

  func testTwoWaysToWriteOnePathMeanOneDocument() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let (_, original) = try plan(in: folders.project)
    let wanted = try WordText.text(original).text.replacing("3 March", with: "4 March").replacing("Lamp", with: "Light")
    for (attached, folder) in [(url, folders.enigma), (folders.project, folders.project)] {
      let chat = await SaveTestChat(folders, self, steps: [
        change("./Plan.docx", "3 March", to: "4 March"), change("Plan.docx", "Lamp", to: "Light"), .text("Done.")])
      try await chat.sendFiles([attached], prompt: "Change two things")
      XCTAssertEqual(Folders.names(in: folder).filter { $0.contains("edited") }, ["Plan edited.docx"], folder.lastPathComponent)
      XCTAssertEqual(try words(folder.appending(path: "Plan edited.docx")), wanted, folder.lastPathComponent)
    }
  }

  func testOtherCapitalsMeanTheSameDocument() async throws {
    let folders = try Folders(self)
    let (_, original) = try plan(in: folders.project)
    let chat = await SaveTestChat(folders, self, steps: [
      change("plan.docx", "3 March", to: "4 March"), change("Plan.docx", "Lamp", to: "Light"), .text("Done.")])
    try await chat.sendFiles([folders.project], prompt: "Change two things")
    XCTAssertEqual(Folders.names(in: folders.project).filter { $0.contains("edited") }, ["Plan edited.docx"])
    XCTAssertEqual(try words(folders.project.appending(path: "Plan edited.docx")),
                   try WordText.text(original).text.replacing("3 March", with: "4 March").replacing("Lamp", with: "Light"))
  }

  /// With several attachments, a path to one starts with a number that is no part of its name.
  func testACopyAmongSeveralAttachmentsHasTheDocumentsOwnName() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("1-Plan.docx", "3 March", to: "4 March"), .text("Done.")])
    try await chat.sendFiles([url, folders.outside.appending(path: "keep.txt")], prompt: "Change the date in the plan")
    XCTAssertEqual(Folders.names(in: folders.enigma), ["Plan edited.docx"])
    let reply = try chat.reply.content
    XCTAssertTrue(reply.hasPrefix("Made a new file, Plan edited.docx,") && reply.contains(" Plan.docx wasn't changed."), reply)
    XCTAssertFalse(reply.contains("1-Plan"), reply)
  }

  /// A Word file's bytes aren't text, but this one is Enigma's own, so changing it again doesn't ask for Codex.
  func testASecondChangeToACopyIsNoProtectedEdit() async throws {
    for cloud in [FileEditingCloudAvailability.available(modelID: "gpt-5.6-luna"), .unavailable(reason: "Offline")] {
      let folders = try Folders(self)
      _ = try plan(in: folders.project)
      try folders.files.attach([folders.project])
      let tools = try folders.files.begin(access: .readWrite, isLocal: true, cloudAvailability: { cloud })
      for (old, new) in [("3 March", "4 March"), ("Lamp", "Light")] {
        let result = await tools.execute(name: "save_edited_copy", arguments: .object([
          "path": .string("Plan.docx"), "old_text": .string(old), "new_text": .string(new)]))
        XCTAssertTrue(result.success, result.text)
      }
      XCTAssertNil(folders.files.protectedWrite)
      await folders.files.finish(workspace: tools.workspace)
      let text = try words(folders.project.appending(path: "Plan edited.docx"))
      XCTAssertTrue(text.contains("4 March") && text.contains("Light"), text)
    }
  }

  /// Its card goes with the chat, so nothing would show the file.
  func testLeavingATemporaryChatDuringTheReplyTakesItsNewFileAway() async throws {
    let folders = try Folders(self)
    let (url, original) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March"), .hang])
    chat.model.startGhostChat()
    XCTAssertTrue(chat.model.isTemporaryChat)
    try folders.files.attach([url])
    chat.model.submitFiles("Change it", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await chat.wait(for: "the new file") { Folders.names(in: folders.enigma) == ["Plan edited.docx"] }
    chat.model.newChat()
    try await chat.wait(for: "the new file to go") { Folders.names(in: folders.enigma).isEmpty }
    XCTAssertEqual(folders.files.changes.count, 0)
    XCTAssertEqual(try Data(contentsOf: url), original)
  }

  /// The new file is there, so what it lacks is said even when the reply fails after it.
  func testAFailedReplyStillSaysWhatTheCopyLacks() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March"), .fail])
    try await chat.sendFiles([url], prompt: "Change it")
    XCTAssertNotNil(chat.model.failure)
    XCTAssertEqual(chat.cards.map(\.title), ["Saved Plan edited.docx"])
    let reply = try chat.reply.content
    XCTAssertTrue(reply.hasPrefix("Made a new file, Plan edited.docx,") && reply.contains("but not its layout"), reply)
  }

  func testAChangedCopyInAnAttachedFolderGoesBesideTheDocument() async throws {
    let folders = try Folders(self)
    let inner = folders.project.appending(path: "Papers", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    let (url, original) = try plan(in: inner)
    try Data("theirs".utf8).write(to: inner.appending(path: "Plan edited.docx"))
    let chat = await SaveTestChat(folders, self, steps: [change("Papers/Plan.docx", "3 March", to: "4 March"), change("Papers/Plan.docx", "Lamp", to: "Light"), .text("Done.")])
    try await chat.sendFiles([folders.project], prompt: "Change the plan")
    XCTAssertEqual(Folders.names(in: inner), ["Plan edited 2.docx", "Plan edited.docx", "Plan.docx"])
    XCTAssertEqual(Folders.text(inner.appending(path: "Plan edited.docx")), "theirs")
    XCTAssertEqual(try Data(contentsOf: url), original)
    XCTAssertTrue(try words(inner.appending(path: "Plan edited 2.docx")).contains("4 March"))
    XCTAssertFalse(Folders.exists(folders.enigma))
    XCTAssertEqual(chat.model.files.visibleChanges.map(\.count), [1], "Undo and Review have it, like any other change")
    let reply = try chat.reply.content
    XCTAssertTrue(reply.hasPrefix("Made a new file, Plan edited 2.docx,"), reply)
  }

  func testTheNewFileTakesTheNameAndTypeAskedFor() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    // What follows the dot in a version or a date is no type.
    for (asked, name) in [("New plan", "New plan.docx"), ("Final.pdf", "Final.pdf"), (" ", "Plan edited.docx"),
                          ("Plan v2.1", "Plan v2.1.docx"), ("Plan 28.12.2026", "Plan 28.12.2026.docx")] {
      let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March", ["new_name": .string(asked)]), .text("Done.")])
      try await chat.sendFiles([url], prompt: "Change it")
      XCTAssertTrue(try words(folders.enigma.appending(path: name)).contains("4 March"), asked)
    }
  }

  /// What the smallest model does first: edits the document, or writes one with its name.
  func testAModelThatTriesToEditTheDocumentIsToldHowToMakeTheCopy() async throws {
    let folders = try Folders(self)
    let (url, original) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [
      call("apply_patch", ["path": .string("Plan.docx"), "old_text": .string("3 March"), "new_text": .string("4 March")]),
      call("create_file", ["path": .string("Plan.docx"), "content": .string("4 March")]),
      change("Plan.docx", "3 March", to: "4 March"), .text("Done.")])
    try await chat.sendFiles([url], prompt: "Change 3 March to 4 March")
    XCTAssertNil(chat.model.failure)
    let results = await chat.inference.requests.last?.messages.filter { $0.role == "tool" }.compactMap(\.content) ?? []
    XCTAssertTrue(results.count == 3 && results[0].contains("save_edited_copy") && results[1].contains("save_edited_copy"), "\(results)")
    XCTAssertEqual(try Data(contentsOf: url), original)
    XCTAssertEqual(Folders.names(in: folders.enigma), ["Plan edited.docx"])
  }

  func testWordsFoundMoreThanOnceNeedAChoice() throws {
    let text = "Anna and Ben. Anna\nLee and Anna Lee."
    XCTAssertEqual(try DocumentCopy.replacing("Ben", with: "Bo", everywhere: false, in: text), "Anna and Bo. Anna\nLee and Anna Lee.")
    XCTAssertEqual(try DocumentCopy.replacing("Anna", with: "Ola", everywhere: true, in: text), "Ola and Ben. Ola\nLee and Ola Lee.")
    XCTAssertEqual(try DocumentCopy.replacing("Anna  Lee and", with: "X", everywhere: false, in: text), "Anna and Ben. X Anna Lee.")
    XCTAssertThrowsError(try DocumentCopy.replacing("Anna", with: "Ola", everywhere: false, in: text)) {
      XCTAssertTrue($0.localizedDescription.contains("3 times") && $0.localizedDescription.contains("replace_all"), $0.localizedDescription)
    }
    XCTAssertThrowsError(try DocumentCopy.replacing("Zoe", with: "X", everywhere: true, in: text))
    XCTAssertThrowsError(try DocumentCopy.replacing(" \n", with: "X", everywhere: true, in: text))
    for (name, copy) in [("Plan.docx", "Plan edited.docx"), ("Plan edited.docx", "Plan edited.docx"), ("Plan edited 2.PDF", "Plan edited.pdf"), ("v1.2 plan.pdf", "v1.2 plan edited.pdf")] {
      XCTAssertEqual(DocumentCopy.name(for: name), copy)
    }
  }

  /// Nothing in a document is Markdown, and a mark that draws nothing can't damage the new file.
  func testADocumentsOwnMarksAreKeptAsWords() throws {
    let text = "# not a heading\n* 5 * 3 = 15\n1. first\n\n\t<b>&amp;</b> 鍵 🎉"
    for type in [SaveFileType.docx, .rtf] {
      let plan = try SavePlan(name: type == .docx ? "a.docx" : "a.rtf", folder: nil, destination: .enigmaFolder())
      let data = try plan.data(for: .words(type == .docx ? text + "\u{0C}\u{1}" : text, hasParagraphs: true), with: SaveDocumentRenderer())
      let read = try type == .docx ? WordText.text(data).text : WorkspaceDocument.text(path: "a.rtf", data: data)
      XCTAssertEqual(read.trimmingCharacters(in: .newlines), text, "\(type)")
    }
  }

  func testANewFileWithOnlyAFileAttachedGoesToTheSaveFolder() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [
      call("create_file", ["path": .string("Summary.docx"), "content": .string("# Summary\n\nIt costs **250**.")]), .text("I wrote a summary.")])
    try await chat.sendFiles([url], prompt: "Write a summary as a Word file")
    XCTAssertTrue(try words(folders.enigma.appending(path: "Summary.docx")).contains("It costs 250."))
    XCTAssertEqual(chat.cards.map(\.title), ["Saved Summary.docx"])
    XCTAssertEqual(try chat.reply.content, "I wrote a summary.", "It doesn't say that no files were changed")
    XCTAssertEqual(Folders.names(in: folders.outside), ["Plan.docx", "keep.txt"])
  }

  /// Writing to a file that isn't there is another way to ask for a new one, not the end of the request.
  func testWritingToAFileThatIsNotAttachedPointsToANewOne() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let words: CodexValue = .string("It costs 250.")
    let chat = await SaveTestChat(folders, self, steps: [
      call("write_file", ["path": .string("Summary.docx"), "content": words]),
      call("create_file", ["path": .string("~/Documents/Summary.docx"), "content": words]), .text("I wrote a summary.")])
    try await chat.sendFiles([url], prompt: "Write a summary as a Word file called Summary")
    XCTAssertNil(chat.model.failure)
    XCTAssertEqual(chat.cards.map(\.title), ["Saved Summary.docx"])
    let told = await chat.inference.requests.last?.messages.filter { $0.role == "tool" }.compactMap(\.content).first ?? ""
    XCTAssertTrue(told.contains("Nothing was changed") && told.contains("create_file"), told)
  }

  func testAFolderEnigmaMayNotUseOffersAnotherOne() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.enigma.path)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March")])
    try await chat.sendFiles([url], prompt: "Change it")
    XCTAssertNil(chat.model.failure)
    let card = try XCTUnwrap(chat.cards.first)
    XCTAssertEqual(card.actions, [.chooseFolder])
    let reply = try chat.reply.content
    XCTAssertTrue(reply.contains("Enigma can't save to Documents › Enigma."), reply)
  }

  func testStopLeavesNoFileThatNothingShows() async throws {
    let folders = try Folders(self)
    let (url, _) = try plan(in: folders.outside)
    let chat = await SaveTestChat(folders, self, steps: [change("Plan.docx", "3 March", to: "4 March"), .hang])
    try folders.files.attach([url])
    chat.model.submitFiles("Change it", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await chat.wait(for: "the new file") { Folders.exists(folders.enigma.appending(path: "Plan edited.docx")) }
    await chat.model.stopStreaming()?.value
    try await chat.finish()
    let isShown = chat.cards.contains { $0.file != nil }
    XCTAssertEqual(Folders.exists(folders.enigma.appending(path: "Plan edited.docx")), isShown)
  }

  /// ChatGPT's calls don't end with the task, so Stop can come at any moment of a save.
  func testATaskThatEndsDuringASaveLeavesNoFileThatNothingShows() async throws {
    let folders = try Folders(self)
    for pause in 0..<25 {
      let output = FileTaskOutput(saves: folders.saves, destination: .enigmaFolder(), conversationID: Folders.chat, isTemporary: false)
      let saving = Task { try? await output.save(name: "Late.docx", content: .text("Words")) }
      try await Task.sleep(for: .milliseconds(pause))
      let cards = await output.finish(keeping: true)
      _ = await saving.value
      XCTAssertEqual(Folders.names(in: folders.enigma).count, cards.count, "ended after \(pause) ms")
      XCTAssertEqual(folders.files.changes.count, cards.count, "ended after \(pause) ms")
      for change in folders.files.changes { await folders.files.undo(change) }
      XCTAssertEqual(Folders.names(in: folders.enigma), [])
    }
  }

  /// "This" is the one file attached.
  func testOneAttachedFileIsTheOneAQuestionMeans() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("Theirs."), .text("Again.")])
    let file = folders.outside.appending(path: "keep.txt")
    try await chat.sendFiles([file], prompt: "What does it say?")
    try await chat.sendFiles([file], prompt: "And this?")
    let asked = await chat.inference.requests.last?.messages.filter { $0.role == "user" }.compactMap(\.content) ?? []
    XCTAssertEqual(asked, ["What does it say?", "And this?\n\n[Attached to this message: \"keep.txt\". Open it with read_file.]"])
    XCTAssertEqual(chat.model.messages.first?.content, "What does it say?", "The chat shows only what was typed")
  }

  /// "Keep File" is an answer, not a failure.
  func testKeepingAFileEndsTheReplyWithoutAnError() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [call("delete_file", ["path": .string("keep.txt")])])
    try folders.files.attach([folders.outside.appending(path: "keep.txt")])
    chat.model.submitFiles("Delete it", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await chat.wait(for: "the question") { folders.files.question != nil }
    folders.files.answerConfirmation(false, to: try XCTUnwrap(folders.files.question).id)
    try await chat.finish()
    XCTAssertNil(chat.model.failure)
    XCTAssertEqual(try chat.reply.content, "keep.txt wasn’t deleted.")
    XCTAssertEqual(Folders.text(folders.outside.appending(path: "keep.txt")), "theirs")
  }
}
