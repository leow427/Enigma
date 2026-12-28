import SwiftUI
import XCTest
@testable import Enigma

/// Selectable text that VoiceOver reads with words of its own. A label on the text itself isn't read, and
/// asking for it stopped Enigma (found by the 0.13.6 user test).
@MainActor
final class SelectableTextLabelTests: XCTestCase {
  func testLabelledSelectableTextIsOneElementWithItsLabel() async throws {
    let queued = QueuedMessage(text: "And tomorrow?")
    let search = SentSearch(text: "tides", service: .brave)
    let views: [(String, AnyView)] = [
      ("You: When is high tide?", AnyView(EnigmaUserMessage(message: ChatMessage(role: .user, content: "When is high tide?")))),
      ("Queued: And tomorrow?", AnyView(EnigmaQueuedMessage(message: queued, sendNow: {}, cancel: {}))),
      (search.spoken, AnyView(SentSearchRow(search: search))),
      ("Install command: brew install codex", AnyView(InstallCommandLine(command: "brew install codex"))),
    ]
    for (label, view) in views {
      let window = UnshownWindow(view, size: CGSize(width: 600, height: 200), test: self)
      // macOS keeps the words of static text in its value.
      try await waitForUI(label, in: window.view) { window.elements().contains { $0.value == label && $0.role == .staticText } }
      func hasOwnText(_ element: Any) -> Bool {
        "\(type(of: element))".contains("TextInteraction") || ((element as AnyObject).accessibilityChildren?() ?? []).contains(where: hasOwnText)
      }
      XCTAssertFalse(hasOwnText(window.view), "\(label): the text under it isn't asked")
    }
  }
}
