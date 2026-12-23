import OSLog
import XCTest
@testable import Enigma

/// F39 spec §8: a name, a folder or what's in a file never reaches a log or a model.
@MainActor
final class SavePrivacyAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  /// Everything this process has logged since `start`, from every part of the app and at every level.
  private func logged(since start: Date) throws -> [String] {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    return try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
  }

  func testSavingLogsTheToolsNameAndNothingAboutTheFile() async throws {
    let start = Date.now
    let folders = try Folders(self)
    let project = folders.root.appending(path: "ZebraProject", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
    let log = EnigmaLog(directory: folders.support.appending(path: "Logs"), writesFile: true)
    let chat = await SaveTestChat(folders, self, steps: [
      .text("A project."),
      .call("save_file", SaveTestChat.save("quokkaname.py", "print('walruscontent')", folder: "ocelotfolder").1),
      .call("save_file", SaveTestChat.save("quokkaname.xlsx", "walruscontent").1),
      .call("save_file", SaveTestChat.save("quokkaname.py", "walruscontent", folder: "ocelotfolder/deep").1),
      .text("walruscontent"),
    ], log: log)
    try await chat.sendFiles([project])
    try await chat.ask("Save it")
    try await chat.model.saveCode("walruscontent", language: "python", textAbove: "`quokkaname.py`", in: chat.reply.id)
    try await chat.model.saveReply(chat.reply.id, as: .word)
    if let card = chat.cards.last { await chat.model.perform(.undo, onSaveCard: card.id) }
    XCTAssertEqual(Folders.names(in: project), ["ocelotfolder", "quokkaname.md", "quokkaname.py"], "All of it was saved, and one undone")

    let lines = try logged(since: start) + log.text().split(separator: "\n").map(String.init)
    XCTAssertTrue(lines.contains { $0.contains("Native tool call: save_file") }, "The tool's own name is logged")
    for secret in ["quokkaname", "walruscontent", "ocelotfolder", "ZebraProject"] {
      XCTAssertEqual(lines.filter { $0.localizedCaseInsensitiveContains(secret) }, [], secret)
    }
  }

  func testAFailedSaveLogsNothingAboutTheFileEither() async throws {
    let start = Date.now
    struct Failure: LocalizedError { let errorDescription: String? = "quokkaname walruscontent" }
    let folders = try Folders(self, renderer: SaveDocumentRenderer(word: { _ in throw Failure() }))
    let log = EnigmaLog(directory: folders.support.appending(path: "Logs"), writesFile: true)
    let chat = await SaveTestChat(folders, self, steps: [
      .call("save_file", SaveTestChat.save("quokkaname.docx", "walruscontent").1), .text("Sorry."),
    ], log: log)
    try await chat.ask("Save it")
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["Enigma couldn't make this Word document."])
    let lines = try logged(since: start) + log.text().split(separator: "\n").map(String.init)
    for secret in ["quokkaname", "walruscontent"] {
      XCTAssertEqual(lines.filter { $0.localizedCaseInsensitiveContains(secret) }, [], secret)
    }
  }

  func testAModelNeverSeesWhereTheFoldersAre() async throws {
    let folders = try Folders(self)
    let provider = NativeToolProvider(steps: [[.token("Hello.")]])
    let chat = await SaveTestChat(folders, self, steps: [
      .text("A project."), .call("save_file", SaveTestChat.save("a.py").1), .text("Done.")], cloud: provider)
    try await chat.sendFiles([folders.project])
    try await chat.ask("Save it")
    XCTAssertEqual(try chat.reply.saveCards?.map(\.title), ["Saved a.py"])
    let sent = await chat.inference.requests.flatMap(\.messages).compactMap(\.content)
    for path in [folders.root.path, folders.root.lastPathComponent, NSHomeDirectory()] {
      XCTAssertEqual(sent.filter { $0.contains(path) }, [], "Only folder names reach a model")
    }
  }

  /// The model that wrote the file is told its name, never what else is in the folder.
  func testASaveResultNamesNoOtherFile() async throws {
    let folders = try Folders(self)
    try folders.makeEnigmaFolder()
    try Data("theirs".utf8).write(to: folders.enigma.appending(path: "a.py"))
    let chat = await SaveTestChat(folders, self, steps: [.call("save_file", SaveTestChat.save("a.py").1), .text("Done.")])
    try await chat.ask("Save it")
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["Saved a 2.py in Documents › Enigma."])
  }
}
