import SwiftUI
import XCTest
@testable import Enigma

/// Pictures of what F39 adds, light and dark. Written only when `ENIGMA_SNAPSHOT_DIR` is set.
@MainActor
final class SaveSnapshotTests: XCTestCase {
  private let saving = ChatSaving(reply: { _, _ in }, code: { _, _, _, _ in true }, card: { _, _ in })

  private func file(_ name: String, in folder: String = "Documents › Enigma", note: String? = nil) -> SavedFile {
    SavedFile(name: name, folderName: folder, url: URL(filePath: "/tmp/\(name)"), changeSetID: UUID(), typeNote: note)
  }

  private func reply(_ content: String, cards: [SaveCard] = []) -> some View {
    var message = ChatMessage(role: .assistant, content: content)
    message.saveCards = cards.isEmpty ? nil : cards
    return EnigmaReplyView(reply: .init(id: message.id, message: message, activity: nil, isLatest: true, isInProgress: false),
                           saving: saving) { EmptyView() }
      .padding(24)
      .frame(maxHeight: .infinity, alignment: .top)
  }

  func testSaveButtonsAndCards() throws {
    let code = """
      Here is **random_numbers.py**:

      ```python
      import random

      print([random.randint(1, 100) for _ in range(10)])
      ```

      Run it with:

      ```
      python3 random_numbers.py
      ```
      """
    try EnigmaSnapshot.save("save-buttons", size: CGSize(width: 640, height: 380)) {
      reply(code, cards: [SaveCard(file("random_numbers.py"))])
    }
    let denied = SaveRequest(name: "Notes.md", content: .text(""), destination: .enigmaFolder(), conversationID: UUID())
    try EnigmaSnapshot.save("save-cards", size: CGSize(width: 640, height: 500)) {
      reply("Your files are ready.", cards: [
        SaveCard(file("random_numbers.py")),
        SaveCard(file("Budget.md", in: "MyProject", note: "Enigma can't make .xlsx files.")),
        SaveCard(denied, SaveFolderDenied(folderName: SaveFolder.standardName)),
        SaveCard(SaveRequest(name: "calc.py", content: .text(""), destination: .enigmaFolder(), conversationID: UUID()),
                 FileModeError.operation("This file is too large to save (over 2 MB).")),
      ])
    }
  }

  func testSaveReplyMenu() async throws {
    try await EnigmaSnapshot.save("save-reply-menu", size: CGSize(width: 260, height: 220), timeout: .milliseconds(600), until: { false }) {
      EnigmaMenu(SaveReplyButton.label, sections: SaveReplyButton.sections { _ in }, style: .icon(isEmphasized: true),
                 isPresented: .constant(true)) { Image(systemName: "square.and.arrow.down") }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .enigmaMenuHost()
    }
  }

  func testApprovalCard() throws {
    try EnigmaSnapshot.save("save-approval", size: CGSize(width: 640, height: 320)) {
      SaveApprovalCard(approval: SaveApproval(id: UUID(), title: "Create config.json in MyProject?", detail: "scripts/config.json")) { _ in }
        .padding(24)
    }
  }

  func testSettingsRow() async throws {
    let folders = try SaveTestFolders(self)
    try EnigmaSnapshot.save("save-folder-setting", size: CGSize(width: 680, height: 420)) {
      FilesSettingsPage(saveFolder: folders.folder).padding(24)
    }
    folders.picker.urls = [folders.outside]
    _ = await folders.folder.change()
    try EnigmaSnapshot.save("save-folder-custom", size: CGSize(width: 680, height: 420)) {
      FilesSettingsPage(saveFolder: folders.folder).padding(24)
    }
  }
}
