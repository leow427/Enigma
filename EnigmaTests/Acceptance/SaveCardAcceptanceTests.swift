import XCTest
@testable import Enigma

/// F39 spec §1 and §6: what the buttons save, the card under the reply, and the save folder setting.
@MainActor
final class SaveCardAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  private let essay = "# Cats\n\nThey are **great**.\n\n- soft"

  private func chat(_ folders: Folders, reply: String) async throws -> SaveTestChat {
    let chat = await SaveTestChat(folders, self, steps: [.text(reply)])
    try await chat.ask("Tell me about cats")
    return chat
  }

  private func chosenFolder(_ folders: Folders, _ name: String = "Essays") throws -> URL {
    let url = folders.root.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    folders.picker.urls = [url]
    return url
  }

  // MARK: What the buttons save

  func testTheReplyMenuSavesEachOfItsFourTypes() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: essay)
    for format in [SaveReplyFormat.word, .pdf, .markdown, .plainText] { try await chat.model.saveReply(chat.reply.id, as: format) }
    XCTAssertEqual(Folders.names(in: folders.enigma), ["Cats.docx", "Cats.md", "Cats.pdf", "Cats.txt"])
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "Cats.md")), essay, "The Markdown as written")
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "Cats.txt")), "Cats\n\nThey are great.\n\n• soft")
    XCTAssertEqual(try chat.reply.saveCards?.map(\.title), ["Saved Cats.docx", "Saved Cats.pdf", "Saved Cats.md", "Saved Cats.txt"])
  }

  func testAButtonMakesANewFileEveryTime() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: "Text")
    for _ in 0..<2 { try await chat.model.saveCode("# calc.py\nprint(1)", language: "python", textAbove: nil, in: chat.reply.id) }
    XCTAssertEqual(Folders.names(in: folders.enigma), ["calc 2.py", "calc.py"])
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "calc.py")), "# calc.py\nprint(1)")
  }

  func testSmallModelsHaveTheButtonsAndNoTool() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("It is Python.")], small: true)
    try await chat.sendFiles([folders.outside.appending(path: "keep.txt")])
    let tools = await chat.inference.requests.flatMap(\.tools)
    XCTAssertFalse(tools.contains("save_file"))
    try await chat.model.saveCode("print(1)", language: "python", textAbove: nil, in: chat.reply.id)
    XCTAssertEqual(Folders.names(in: folders.enigma), ["untitled.py"])
  }

  // MARK: The card's buttons

  func testOpenAndShowInFinderGetTheSavedFile() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: essay)
    try await chat.model.saveReply(chat.reply.id, as: .markdown)
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    await chat.model.perform(.open, onSaveCard: card.id)
    await chat.model.perform(.showInFinder, onSaveCard: card.id)
    let file = folders.enigma.appending(path: "Cats.md").path
    XCTAssertEqual(folders.opened.map(\.path), [file])
    XCTAssertEqual(folders.shownInFinder.map(\.path), [file])
  }

  func testUndoRemovesTheFileAndTheCardsButtons() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: essay)
    try await chat.model.saveReply(chat.reply.id, as: .markdown)
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    await chat.model.perform(.undo, onSaveCard: card.id)
    XCTAssertEqual(Folders.names(in: folders.enigma), [])
    XCTAssertEqual(try chat.reply.saveCards?.map(\.title), ["Removed Cats.md"])
    XCTAssertEqual(try chat.reply.saveCards?.first?.actions, [])
  }

  func testUndoOfAChangedFileKeepsItAndSaysWhyOnTheCard() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: essay)
    try await chat.model.saveReply(chat.reply.id, as: .markdown)
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    let file = folders.enigma.appending(path: "Cats.md")
    try Data("their work".utf8).write(to: file)
    await chat.model.perform(.undo, onSaveCard: card.id)
    XCTAssertEqual(Folders.text(file), "their work")
    let details = try XCTUnwrap(chat.reply.saveCards?.first?.details)
    XCTAssertTrue(details.contains { $0.hasPrefix("A file has changed since this task, so nothing was undone.") }, "\(details)")
  }

  // MARK: When a save fails

  func testDeniedAccessOffersAnotherFolderAndRetriesThere() async throws {
    let folders = try Folders(self)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.documents.path)
    let essays = try chosenFolder(folders)
    let chat = try await chat(folders, reply: essay)
    try await chat.model.saveReply(chat.reply.id, as: .markdown)
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    XCTAssertEqual(card.title, "Enigma can't save to Documents › Enigma.")
    XCTAssertEqual(card.details, ["Choose another folder, or allow Enigma in System Settings › Privacy & Security › Files and Folders."])
    XCTAssertEqual(card.actions, [.chooseFolder])

    await chat.model.perform(.chooseFolder, onSaveCard: card.id)
    XCTAssertEqual(Folders.text(essays.appending(path: "Cats.md")), essay, "The save is tried again")
    XCTAssertEqual(try chat.reply.saveCards?.last?.title, "Saved Cats.md")
    XCTAssertTrue(folders.folder.isCustom, "It stays the save folder")
  }

  func testAnotherErrorIsShownOnTheCard() async throws {
    let folders = try Folders(self)
    let chat = try await chat(folders, reply: "Text")
    let long = String(repeating: "a", count: WorkspaceAccess.fileLimit + 1)
    try await chat.model.saveCode(long, language: "python", textAbove: nil, in: chat.reply.id)
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    XCTAssertTrue(card.details.contains("This file is too large to save (over 2 MB)."), "\(card)")
    XCTAssertEqual(card.actions, [])
    XCTAssertEqual(Folders.names(in: folders.enigma), [])
  }

  // MARK: The Save folder setting

  func testTheSettingShowsTheDefaultWithoutMakingIt() throws {
    let folders = try Folders(self)
    let name = "EnigmaAcceptance-\(UUID())"
    let standard = URL.homeDirectory.appending(path: "\(name)/Enigma", directoryHint: .isDirectory)
    let folder = SaveFolder(defaults: folders.defaults, standard: standard, picker: folders.picker)
    XCTAssertEqual(folder.path, "~/\(name)/Enigma")
    XCTAssertFalse(folder.isCustom)
    XCTAssertNil(folder.notice)
    XCTAssertFalse(Folders.exists(standard))
  }

  func testAChosenFolderIsUsedAndRememberedUntilTheDefaultIsRestored() async throws {
    let folders = try Folders(self)
    let essays = try chosenFolder(folders)
    let chose = await folders.folder.change()
    XCTAssertTrue(chose)
    XCTAssertTrue(folders.folder.isCustom)
    XCTAssertTrue(folders.folder.path.hasSuffix("/Essays"), folders.folder.path)
    XCTAssertNotNil(folders.defaults.data(forKey: SaveFolder.bookmarkKey))
    let one = try await folders.save("a.txt")
    XCTAssertEqual(one.url.path, essays.appending(path: "a.txt").path)
    let two = try await folders.restarted().save(name: "b.txt", content: .text("b"), destination: .enigmaFolder(), conversationID: Folders.chat)
    XCTAssertEqual(two.url.path, essays.appending(path: "b.txt").path, "After a restart")

    folders.folder.useDefault()
    XCTAssertFalse(folders.folder.isCustom)
    XCTAssertNil(folders.defaults.data(forKey: SaveFolder.bookmarkKey))
    let three = try await folders.save("c.txt")
    XCTAssertEqual(three.url.path, folders.enigma.appending(path: "c.txt").path)
  }

  func testCancellingTheChoiceKeepsTheFolder() async throws {
    let folders = try Folders(self)
    let essays = try chosenFolder(folders)
    _ = await folders.folder.change()
    folders.picker.urls = nil
    let chose = await folders.folder.change()
    XCTAssertFalse(chose)
    let saved = try await folders.save("a.txt")
    XCTAssertEqual(saved.url.path, essays.appending(path: "a.txt").path)
  }

  func testAChosenFolderThatIsGoneFallsBackAndSaysSo() async throws {
    let folders = try Folders(self)
    let essays = try chosenFolder(folders)
    _ = await folders.folder.change()
    let moved = folders.root.appending(path: "Moved")
    try FileManager.default.moveItem(at: essays, to: moved)
    let folder = SaveFolder(defaults: folders.defaults, standard: folders.enigma, picker: folders.picker)
    XCTAssertEqual(folder.notice, "The chosen folder is missing. Files go to Documents › Enigma.")
    let saved = try await folders.save("a.txt")
    XCTAssertEqual(saved.url.path, folders.enigma.appending(path: "a.txt").path)
    XCTAssertEqual(Folders.names(in: moved), [], "It doesn't follow the folder to a place nobody chose")
  }

  /// macOS shows this under its own question about Documents.
  func testMacOSCanSayWhyEnigmaWantsDocuments() throws {
    let plist = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Enigma/Resources/Info.plist")
    let info = try XCTUnwrap(NSDictionary(contentsOf: plist))
    XCTAssertEqual(info["NSDocumentsFolderUsageDescription"] as? String, "Enigma saves the files you ask for in Documents › Enigma.")
  }

  func testTheFilesPageSaysItAlsoSaves() {
    XCTAssertEqual(SettingsView.SettingsDestination.files.subtitle, "Attach files and folders, and save files from a chat.")
  }
}
