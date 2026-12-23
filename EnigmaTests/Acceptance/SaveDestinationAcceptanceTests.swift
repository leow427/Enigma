import XCTest
@testable import Enigma

/// F39 spec §2: which folder a reply's file goes to.
@MainActor
final class SaveDestinationAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  private func question(_ text: String, folders: [URL]? = nil) throws -> ChatMessage {
    var message = ChatMessage(role: .user, content: text)
    message.saveFolders = try folders?.map { try WorkspaceAttachment.select($0) }
    return message
  }

  private func makeFolder(_ name: String, in folders: Folders) throws -> URL {
    let url = folders.root.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
  }

  // MARK: The rule

  func testTheMostRecentFolderBeforeTheReplyWins() throws {
    let folders = try Folders(self)
    let second = try makeFolder("Second", in: folders)
    let none = ChatMessage(role: .assistant, content: "Before any folder")
    let first = ChatMessage(role: .assistant, content: "After one")
    let last = ChatMessage(role: .assistant, content: "After two")
    let session = ChatSession(messages: [
      try question("Hi"), none, try question("Look", folders: [folders.project]), first,
      try question("And this", folders: [second]), try question("Thanks"), last,
    ])
    func name(_ reply: UUID) -> String? {
      if case .attached(let folder) = SaveDestination.resolve(for: reply, in: session) { return folder.name }
      return nil
    }
    XCTAssertEqual(SaveDestination.resolve(for: none.id, in: session), .enigmaFolder())
    XCTAssertEqual(name(first.id), "MyProject", "A later folder doesn't move an earlier reply's files")
    XCTAssertEqual(name(last.id), "Second")
    XCTAssertEqual(name(UUID()), "Second", "A reply still being written comes last")
  }

  func testTheFirstOfAMessagesFoldersThatIsStillThereIsUsed() throws {
    let folders = try Folders(self)
    let second = try makeFolder("Second", in: folders)
    let reply = ChatMessage(role: .assistant, content: "Done")
    let session = ChatSession(messages: [try question("Look", folders: [folders.project, second]), reply])
    guard case .attached(let first) = SaveDestination.resolve(for: reply.id, in: session) else { return XCTFail("Not a folder") }
    XCTAssertEqual(first.name, "MyProject")
    try FileManager.default.removeItem(at: folders.project)
    guard case .attached(let next) = SaveDestination.resolve(for: reply.id, in: session) else { return XCTFail("Not a folder") }
    XCTAssertEqual(next.name, "Second")
  }

  func testAFolderThatWasMovedOrDeletedFallsBackToEnigmasWithANote() throws {
    let folders = try Folders(self)
    let reply = ChatMessage(role: .assistant, content: "Done")
    let session = ChatSession(messages: [try question("Look", folders: [folders.project]), reply])
    let missing = SaveDestination.enigmaFolder(note: "MyProject isn't available, so it was saved in Documents › Enigma.")
    let moved = folders.root.appending(path: "Renamed")
    try FileManager.default.moveItem(at: folders.project, to: moved)
    XCTAssertEqual(SaveDestination.resolve(for: reply.id, in: session), missing, "Renamed")
    try FileManager.default.removeItem(at: moved)
    XCTAssertEqual(SaveDestination.resolve(for: reply.id, in: session), missing, "Deleted")
  }

  // MARK: What a sent message remembers

  func testOnlyFoldersSentWithReadAndEditAreRemembered() async throws {
    let folders = try Folders(self)
    let file = folders.outside.appending(path: "keep.txt")
    let chat = await SaveTestChat(folders, self, steps: [.text("Both.")])
    try await chat.sendFiles([folders.project, file])
    let sent = try XCTUnwrap(chat.model.messages.first { $0.role == .user })
    XCTAssertEqual(sent.saveFolders?.map(\.name), ["MyProject"], "The folder, not the file")
  }

  func testFilesGoToEnigmasFolderWhenOnlyAFileOrAReadOnlyFolderWasAttached() async throws {
    // A small model reads attached files but may not edit them.
    for small in [false, true] {
      let folders = try Folders(self)
      let chat = await SaveTestChat(folders, self, steps: [.text("Read it.")], small: small)
      let theirs = try folders.everything()
      try await chat.sendFiles([small ? folders.project : folders.outside.appending(path: "keep.txt")])
      try await chat.model.saveCode("print(1)", language: "python", textAbove: nil, in: chat.reply.id)
      XCTAssertEqual(Folders.names(in: folders.enigma), ["untitled.py"])
      XCTAssertEqual(try chat.reply.saveCards?.first?.details, ["In Documents › Enigma"])
      XCTAssertEqual(try folders.everything().filter { !$0.key.hasPrefix("Documents/Enigma") }, theirs)
    }
  }

  func testButtonsSaveInTheAttachedFolderToo() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("# My plan\n\nText")])
    try await chat.sendFiles([folders.project])
    try await chat.model.saveCode("{}", language: "json", textAbove: "`config.json`", in: chat.reply.id)
    try await chat.model.saveReply(chat.reply.id, as: .markdown)
    XCTAssertEqual(Folders.names(in: folders.project), ["My plan.md", "config.json", "main.py"].sorted())
    XCTAssertNil(folders.saves.approval, "A click is the request, so a button never asks")
    XCTAssertFalse(Folders.exists(folders.enigma))
  }

  func testAFolderThatIsGoneSavesInEnigmasAndTheCardSaysSo() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("# Text")])
    try await chat.sendFiles([folders.project])
    try FileManager.default.removeItem(at: folders.project)
    try await chat.model.saveReply(chat.reply.id, as: .plainText)
    XCTAssertEqual(Folders.names(in: folders.enigma), ["Text.txt"])
    let details = try XCTUnwrap(chat.reply.saveCards?.first?.details)
    XCTAssertEqual(details.last, "MyProject isn't available, so it was saved in Documents › Enigma.")
  }

  // MARK: After a relaunch

  func testAReopenedChatStillKnowsItsFolderButHasNoCards() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("# Text")])
    try await chat.sendFiles([folders.project])
    try await chat.model.saveReply(chat.reply.id, as: .plainText)
    XCTAssertEqual(try chat.reply.saveCards?.count, 1)
    await chat.model.sessionWriter.waitForPendingWrites()

    let reopened = await SaveTestChat(folders, self)
    reopened.model.selectSession(id: try XCTUnwrap(chat.model.selectedSessionID))
    let reply = try reopened.reply
    XCTAssertNil(reply.saveCards, "Cards last only for the session")
    await reopened.model.saveReply(reply.id, as: .markdown)
    XCTAssertEqual(Folders.names(in: folders.project), ["Text.md", "Text.txt", "main.py"])
  }

  func testAChatSavedBeforeThisFeatureStillOpens() throws {
    let folders = try Folders(self)
    var message = try question("Look", folders: [folders.project])
    let saved = try JSONEncoder().encode(message)
    XCTAssertEqual(try JSONDecoder().decode(ChatMessage.self, from: saved).saveFolders, message.saveFolders)
    message.saveFolders = nil
    let old = try JSONEncoder().encode(message)
    XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("saveFolders"))
    XCTAssertNil(try JSONDecoder().decode(ChatMessage.self, from: old).saveFolders)
  }
}
