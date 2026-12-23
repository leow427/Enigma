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
}
