import Combine
import XCTest
@testable import Enigma

/// F39 details beside the acceptance tests: the owner's added launchers, names in odd shapes, folders
/// the person chose, and saves that meet another change.
@MainActor
final class SaveServiceTests: XCTestCase {
  func testOtherTypesThatOpenOrInstallSomethingBecomeMarkdownToo() {
    let names = ["mobileconfig", "mobileprovision", "shortcut", "action", "jar", "jnlp", "prefpane", "webarchive", "vncloc", "scptd"]
    for location in SaveFileType.Location.allCases {
      for name in names {
        guard case .markdownFallback(let reason) = SaveFileType.resolve(name: "Setup.\(name)", in: location) else {
          XCTFail("\(name) in \(location)")
          continue
        }
        XCTAssertTrue(reason.contains(".\(name)"), reason)
      }
    }
  }

  func testADotInASentenceIsNotAnExtension() {
    XCTAssertEqual(SaveFileType.suffix(of: "Notes on v2.0 for Sam"), "")
    XCTAssertEqual(SaveFileType.markdownName(for: "Notes on v2.0 for Sam"), "Notes on v2.0 for Sam.md")
    XCTAssertEqual(SaveFileType.suffix(of: "archive.tar.py"), "py")
  }

  func testAFenceIsLongerThanAnyInsideTheCode() async throws {
    let folders = try SaveTestFolders(self)
    let code = "let doc = \"````\""
    let saved = try await folders.save("doc.gleam", .text(code))
    XCTAssertEqual(SaveTestFolders.text(saved.url), "`````gleam\n\(code)\n`````\n")
  }

  func testASubfolderNamedLikeAProgramIsRefused() async throws {
    let folders = try SaveTestFolders(self)
    try folders.makeEnigmaFolder()
    let before = try folders.everything()
    for name in ["Tool.app", "Tool.APP", "Tool.app ", "Run.workflow"] {
      let refusal = await folders.refusal("a.txt", in: name)
      XCTAssertNotNil(refusal, name)
    }
    XCTAssertEqual(try folders.everything(), before)
  }

  func testASubfolderThatDiffersOnlyInCapitalsIsTheSameFolder() async throws {
    let folders = try SaveTestFolders(self)
    try await folders.save("a.txt", in: "Scripts")
    let second = try await folders.save("b.txt", in: "scripts")
    XCTAssertEqual(SaveTestFolders.names(in: folders.enigma), ["Scripts"])
    XCTAssertEqual(second.folderName, "Documents › Enigma › Scripts")
  }

  func testUndoOfTwoSavesInANewSubfolderRemovesItWithTheLast() async throws {
    let folders = try SaveTestFolders(self)
    let first = try await folders.save("a.txt", in: "scripts"), second = try await folders.save("b.txt", in: "scripts")
    let scripts = folders.enigma.appending(path: "scripts")
    for (file, remains) in [(first, true), (second, false)] {
      await folders.files.undo(try XCTUnwrap(folders.files.changes.first { $0.id == file.changeSetID }))
      XCTAssertEqual(SaveTestFolders.exists(scripts), remains)
    }
  }

  func testAChosenFolderIsNamedOnTheFileAndInTheMissingFolderNote() async throws {
    let folders = try SaveTestFolders(self)
    folders.picker.urls = [folders.outside]
    let changed = await folders.folder.change()
    XCTAssertTrue(changed)
    let saved = try await folders.save("a.md", to: .enigmaFolder(note: "MyProject isn't available, so it was saved in Documents › Enigma."))
    XCTAssertEqual(saved.folderName, "Outside")
    XCTAssertEqual(saved.note, "MyProject isn't available, so it was saved in Outside.")
    XCTAssertFalse(SaveTestFolders.exists(folders.enigma), "Not made when it isn't used")
  }

  func testAButtonSavesASettingsFileInAProjectWithoutAsking() async throws {
    let folders = try SaveTestFolders(self)
    let saved = try await folders.save("package.json", .text("{}"), to: try folders.attachedProject())
    XCTAssertEqual(SaveTestFolders.text(saved.url), "{}")
    XCTAssertNil(folders.saves.approval)
    XCTAssertNil(folders.files.confirmation)
  }

  func testTwoSavesAtOnceKeepBothFiles() async throws {
    let folders = try SaveTestFolders(self)
    async let first = folders.save("a.txt", .text("one"))
    async let second = folders.save("a.txt", .text("two"))
    let names = try await [first.name, second.name]
    XCTAssertEqual(names.sorted(), ["a 2.txt", "a.txt"])
    XCTAssertEqual(Set(SaveTestFolders.names(in: folders.enigma).compactMap { SaveTestFolders.text(folders.enigma.appending(path: $0)) }),
                   ["one", "two"])
  }

  func testAnEmptyReplyDocumentStillHasAPage() throws {
    for type in [SaveFileType.docx, .pdf] {
      XCTAssertFalse(try SaveDocumentRenderer.document(type, markdown: "").isEmpty)
    }
  }

  func testATemporaryChatsSaveStaysWhenTheChatEndsAndItsUndoDoesNot() async throws {
    let folders = try SaveTestFolders(self)
    let chat = UUID()
    let saved = try await folders.saves.save(name: "a.txt", content: .text("mine"), destination: .enigmaFolder(),
                                             conversationID: chat, isTemporary: true)
    XCTAssertEqual(folders.files.changes.first?.isTemporary, true)
    folders.files.discardChanges(inTemporaryChat: chat)
    XCTAssertTrue(SaveTestFolders.exists(saved.url))
    XCTAssertFalse(folders.files.changes.contains { $0.id == saved.changeSetID })
  }

  // MARK: Names the owner changed from the design (2026-12-23)

  func testACommandIsNotNamedAfterTheFileItRuns() {
    for tag in ["bash", "sh", "zsh", "shell", "Bash"] {
      XCTAssertEqual(SaveName.code("python3 calc.py", language: tag, textAbove: "Run `calc.py`:"), "untitled.sh", tag)
    }
    XCTAssertEqual(SaveName.code("$ python3 calc.py", language: "console", textAbove: "Run `calc.py`:"), "untitled.txt")
    XCTAssertEqual(SaveName.code("ls", language: "bash", textAbove: "Save `old.py` and `list.sh`:"), "list.sh")
    XCTAssertEqual(SaveName.code("# setup.sh\nls", language: "bash", textAbove: "Run `calc.py`:"), "setup.sh")
    XCTAssertEqual(SaveName.code("a: 1", language: "yaml", textAbove: "`docker-compose.yaml`"), "docker-compose.yaml")
    XCTAssertEqual(SaveName.code("x", language: "javascript", textAbove: "`App.jsx`"), "App.jsx")
  }

  func testFileModeKeepsANewNameWithoutAnExtension() async throws {
    let folders = try SaveTestFolders(self)
    let workspace = try WorkspaceService(selection: WorkspaceSelection(attachments: [.select(folders.project)]), accessLevel: .readWrite,
                                         journalDirectory: folders.support.appending(path: "Recovery"), writePolicy: .cloud)
    for name in [".prettierignore", "Pipfile", "gradlew"] {
      let result = await AgentFileTools(workspace: workspace).execute(name: "create_file",
        arguments: .object(["path": .string(name), "content": .string("dist")]))
      XCTAssertTrue(result.success, result.text)
      XCTAssertEqual(SaveTestFolders.text(folders.project.appending(path: name)), "dist", name)
    }
  }

  // MARK: In a chat

  private func call(_ call: (String, String)) -> NativeScriptedInference.Step { .call(call.0, call.1) }

  private func regenerateFirst(_ chat: SaveTestChat) throws {
    let first = try XCTUnwrap(chat.model.messages.first { $0.role == .user })
    chat.model.resend(fromUserMessage: first.id) { prompt, _ in chat.start(prompt) }
  }

  func testALoginItemInAnAttachedFolderAsksFirst() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("A project."), call(SaveTestChat.save("a.plist", "x", folder: "LaunchAgents")), .text("Done.")])
    try await chat.sendFiles([folders.project])
    let approval = try await chat.askUntilApproval()
    XCTAssertEqual(approval.detail, "LaunchAgents/a.plist")
    folders.saves.answer(false, to: approval.id)
    try await chat.finish()
    XCTAssertFalse(SaveTestFolders.exists(folders.project.appending(path: "LaunchAgents")))
  }

  func testRegeneratingIgnoresAFolderSentAfterThatReply() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("Hi."), .text("A project."), call(SaveTestChat.save("calc.py")), .text("Done.")])
    try await chat.ask("Hello")
    try await chat.sendFiles([folders.project])
    try regenerateFirst(chat)
    try await chat.finish()
    XCTAssertEqual(SaveTestFolders.names(in: folders.enigma), ["calc.py"])
    XCTAssertFalse(SaveTestFolders.exists(folders.project.appending(path: "calc.py")))
  }

  func testAReplyThatOnlySavedAFileIsStillInTheNextRequest() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [call(SaveTestChat.save("calc.py")), .text(""), .text("Sure.")])
    try await chat.ask("Write calc.py")
    XCTAssertEqual(try chat.reply.content, "Saved calc.py in Documents › Enigma.")
    try await chat.ask("Now make it add three numbers")
    let sent = await chat.inference.requests.last?.messages.compactMap(\.content) ?? []
    XCTAssertTrue(sent.contains { $0.contains("Write calc.py") }, "\(sent)")
    XCTAssertTrue(sent.contains { $0.contains("Saved calc.py") }, "\(sent)")
  }

  /// F7-11: wherever Undo is, the card says what became of the file.
  func testUndoInSettingsIsOnTheReplysCard() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [call(SaveTestChat.save("calc.py", "old")), .text("Done."),
                                                         call(SaveTestChat.save("calc.py", "new")), .text("Done.")])
    try await chat.ask("Write calc.py")
    try await chat.ask("Change it")
    XCTAssertEqual(chat.cards.map(\.title), ["Saved calc.py", "Saved calc.py"])
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first), inSettings: true)
    XCTAssertEqual(chat.cards.map(\.title), ["Saved calc.py", "Restored the earlier calc.py"])
    XCTAssertEqual(chat.cards.map(\.actions), [[.open, .showInFinder, .undo], []])
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first), inSettings: true)
    XCTAssertEqual(chat.cards.map(\.title), ["Removed calc.py", "Restored the earlier calc.py"])
  }

  /// A refused Undo elsewhere changed no file, so the card stays as it is.
  func testARefusedUndoLeavesTheCard() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [call(SaveTestChat.save("calc.py")), .text("Done.")])
    try await chat.ask("Write calc.py")
    let cards = chat.cards
    try Data("their work".utf8).write(to: folders.enigma.appending(path: "calc.py"))
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first))
    XCTAssertEqual(chat.cards, cards)
    XCTAssertNotNil(folders.files.error)
    // On the card, the reason is the card's own.
    await chat.model.perform(.undo, onSaveCard: try XCTUnwrap(cards.first).id)
    XCTAssertEqual(chat.cards.first?.actions, [.open, .showInFinder, .undo])
    XCTAssertEqual(chat.cards.first?.details.count, 2)
    XCTAssertNil(folders.files.error)
  }

  /// The next question would send "Saved calc.py" to the model as if the file were there.
  func testAReplyWithoutWordsDoesNotClaimAnUndoneSave() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("A project."), call(SaveTestChat.save("calc.py")),
                                                         call(SaveTestChat.save("package.json", "{}")), .text("")])
    try await chat.sendFiles([folders.project])
    // The second save's question holds the reply open.
    let approval = try await chat.askUntilApproval()
    XCTAssertEqual(chat.cards.map(\.title), ["Saved calc.py"])
    await chat.model.perform(.undo, onSaveCard: try XCTUnwrap(chat.cards.first).id)
    folders.saves.answer(false, to: approval.id)
    try await chat.finish()
    XCTAssertEqual(chat.cards.map(\.title), ["Removed calc.py"])
    XCTAssertFalse(chat.model.messages.contains { $0.content.contains("Saved calc.py") }, "\(chat.model.messages.map(\.content))")
  }

  func testStopJustAfterARegeneratedSaveRestoresTheEarlierFile() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [call(SaveTestChat.save("calc.py", "old")), .text("Done."),
                                                         call(SaveTestChat.save("calc.py", "new")), .text("Done.")])
    try await chat.ask("Write calc.py")
    let card = try XCTUnwrap(chat.cards.first)
    let file = folders.enigma.appending(path: "calc.py")
    // The new save is recorded once its file is written and before its card is shown.
    var stopped: Task<Void, Never>?
    let recorded = folders.files.$changes.dropFirst().sink { changes in
      if stopped == nil, changes.count == 2 { stopped = chat.model.stopStreaming() }
    }
    defer { recorded.cancel() }
    try regenerateFirst(chat)
    try await chat.wait(for: "Stop") { stopped != nil }
    await stopped?.value
    try await chat.wait(for: "the earlier file") { SaveTestFolders.text(file) == "old" }
    XCTAssertEqual(chat.cards, [card])
    try await chat.wait(for: "Undo to be ready") { !folders.files.isWorking }
    await chat.model.perform(.undo, onSaveCard: card.id)
    XCTAssertFalse(SaveTestFolders.exists(file))
  }
}

extension SaveName {
  /// A code block's file name, with its extension. `textAbove` is the reply's text just before the block.
  static func code(_ code: String, language: String?, textAbove: String?) -> String {
    codeName(code, language: language, textAbove: textAbove).name
  }
}
