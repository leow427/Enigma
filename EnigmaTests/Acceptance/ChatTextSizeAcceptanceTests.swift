import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// F40: Text size (Small, Default, Large) in Settings → General, for the text of messages and replies only.
@MainActor
final class ChatTextSizeAcceptanceTests: XCTestCase {
  private static let paragraph = String(repeating: "Words that wrap over several lines of a reply. ", count: 12)
  private static let code = "```swift\nlet one = 1\nlet two = 2\nlet three = 3\nlet four = 4\nlet five = 5\n```"
  private static let table = "| A | B |\n| - | - |\n| one | two |\n| three | four |\n| five | six |"
  private static let list = "1. One\n2. Two\n3. Three\n4. Four"
  private static let heading = "# A heading\n\n## Another\n\n### A third"

  // MARK: The setting

  func testItIsDefaultUntilChosenAndIsRemembered() {
    let defaults = scratchDefaults()
    let preference = EnigmaAppearancePreference(defaults: defaults)
    XCTAssertEqual(preference.textSize, .default)
    preference.textSize = .large
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).textSize, .large)
    preference.textSize = .small
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).textSize, .small)
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).appearance, .system, "The other choice is its own")
    defaults.set("enormous", forKey: EnigmaAppearancePreference.textSizeKey)
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).textSize, .default, "Unknown values fall back")
    XCTAssertEqual(ChatTextSize.allCases, [.small, .default, .large])
  }

  func testGeneralHasTheThreeSizesAndSearchFindsThem() async throws {
    for words in ["text size", "font", "bigger text", "larger"] {
      XCTAssertEqual(SettingsEntry.matches(words).first?.title, "Text size", words)
    }
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let page = UnshownWindow(AnyView(GeneralSettingsPage(appearance: fixture.appearance, startPreferences: fixture.start,
                                                         loginItem: FakeLoginItems().item(), chat: fixture.chat)
      .enigmaTheme(.paper).transaction { $0.disablesAnimations = true }), size: CGSize(width: 640, height: 900), fixture: fixture, test: self)
    try await waitForUI("the row", in: page.view) { page.elements().contains { $0.value == "Text size" || $0.label == "Text size" } }
    for (title, size) in [("Large", ChatTextSize.large), ("Small", .small), ("Default", .default)] {
      try await page.press(title)
      XCTAssertEqual(fixture.appearance.textSize, size)
    }
  }

  // MARK: What it changes

  func testEachPartOfAReplyFollowsIt() {
    for (name, markdown) in [("text", Self.paragraph), ("code", Self.code), ("a table", Self.table), ("a list", Self.list),
                             ("headings", Self.heading), ("a quote", "> " + Self.paragraph)] {
      let small = height(of: markdown, .small), usual = height(of: markdown, .default), large = height(of: markdown, .large)
      XCTAssertLessThan(small, usual, name)
      XCTAssertGreaterThan(large, usual, name)
    }
  }

  /// Default draws a reply just as before, and Markdown outside a chat, as in What's new?, has no size to follow.
  func testDefaultIsWhatItWas() {
    for markdown in [Self.paragraph, Self.code, Self.table, Self.list, Self.heading] {
      XCTAssertEqual(height(of: markdown, .default), fitting(ChatMarkdownView(content: markdown)))
    }
    XCTAssertEqual(ChatMarkdownStyle.lineSpacing, 6.5)
  }

  func testAMessageFollowsIt() {
    let message = ChatMessage(role: .user, content: Self.paragraph)
    func height(_ size: ChatTextSize) -> CGFloat { fitting(EnigmaUserMessage(message: message).environment(\.chatTextSize, size)) }
    XCTAssertEqual(height(.default), fitting(EnigmaUserMessage(message: message)))
    XCTAssertLessThan(height(.small), height(.default))
    XCTAssertGreaterThan(height(.large), height(.default))
  }

  /// The open chat changes at once, and back.
  func testTheOpenChatFollowsTheSetting() async throws {
    var session = ChatSession(title: "Sizes")
    session.append(ChatMessage(role: .user, content: "Hi"))
    // Longer than the window at every size: a shorter chat's list fills the window whatever its text's size.
    let reply = Array(repeating: [Self.paragraph, Self.code, Self.table], count: 3).flatMap { $0 }.joined(separator: "\n\n")
    session.append(ChatMessage(role: .assistant, content: reply))
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, sessions: [session])
    fixture.chat.selectSession(id: session.id)
    let shell = try await makeShell(fixture)
    func transcript() -> CGFloat {
      func scrollers(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers) }
      return scrollers(shell.view).compactMap { $0.documentView?.frame.height }.max() ?? 0
    }
    try await waitForUI("the chat", in: shell.view) { shell.shows("Your message") && transcript() > 1_000 }
    let usual = transcript()
    fixture.appearance.textSize = .large
    try await waitForUI("larger text", in: shell.view) { transcript() > usual + 40 }
    fixture.appearance.textSize = .small
    try await waitForUI("smaller text", in: shell.view) { transcript() < usual - 20 }
    fixture.appearance.textSize = .default
    try await waitForUI("the usual text", in: shell.view) { abs(transcript() - usual) < 1 }
  }

  private func height(of markdown: String, _ size: ChatTextSize) -> CGFloat {
    fitting(ChatMarkdownView(content: markdown).environment(\.chatTextSize, size))
  }

  private func fitting(_ view: some View) -> CGFloat {
    NSHostingView(rootView: view.frame(width: 420).enigmaTheme(.paper)).fittingSize.height
  }
}
