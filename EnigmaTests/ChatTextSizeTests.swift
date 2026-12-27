import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Where the text size (F40) goes besides a plain message and reply, where it doesn't, and how each size looks.
@MainActor
final class ChatTextSizeTests: XCTestCase {
  private static let words = String(repeating: "Words that wrap over several lines of a message. ", count: 8)

  // MARK: Sizes

  func testDefaultChangesNoSizeAndTheOthersAreHalfPoints() {
    let usual: [CGFloat] = [3, 6.5, 12.5, 13, 14, 15, 15.5, 17, 19]
    XCTAssertEqual(usual.map(ChatTextSize.default.points), usual)
    XCTAssertEqual(ChatTextSize.default.reply, EnigmaTypography.reply)
    XCTAssertEqual(ChatTextSize.small.points(15), 13)
    XCTAssertEqual(ChatTextSize.large.points(15), 18)
    for size in ChatTextSize.allCases {
      for points in usual.map(size.points) { XCTAssertEqual(points * 2, (points * 2).rounded(), "\(size) \(points)") }
    }
  }

  // MARK: What follows it

  func testAQueuedMessageAnEditorAndAnEditCardFollowIt() {
    let queued = QueuedMessage(text: Self.words)
    let sent = ChatMessage(role: .user, content: "Hi")
    let revision = SelectionRevision(id: UUID(), contextID: UUID(), text: String(Self.words.prefix(200)), automatic: false)
    expectGrowth("a queued message") { EnigmaQueuedMessage(message: queued, sendNow: {}, cancel: {}) }
    expectGrowth("an editor") { EnigmaUserMessage(message: sent, edit: { _ in }, canEdit: true, editedText: .constant(Self.words)) }
    expectGrowth("an edit card") { SelectionRevisionCard(revision: revision, disabled: false, update: { _ in }, replace: {}) }
  }

  func testInlineCodeFollowsItInTextAndTables() {
    let text = ChatMarkdown.blocks("Run `make` now")[0].text
    for size in ChatTextSize.allCases {
      let fonts = ChatMarkdownStyle.styled(text, palette: .paper, size: size).runs.compactMap(\.swiftUI.font)
      XCTAssertEqual(fonts, [EnigmaTypography.mono(size.points(13))])
    }
  }

  /// The block keeps its highlighted lines between updates, so none may hold on to a font.
  func testAHighlightedCodeBlockChangesSizeWithItsKeptLines() {
    let cache = CodeHighlightCache()
    let code = "let one = 1\nlet two = 2\nlet three = \"3\"\nlet four = 4"
    for text in [cache.highlighted(code, language: .swift, palette: .paper), cache.highlighted(code + "\nlet five = 5", language: .swift, palette: .paper)] {
      XCTAssertTrue(text.runs.allSatisfy { $0.swiftUI.font == nil && $0.appKit.font == nil })
    }
    XCTAssertEqual(cache.lastHighlightedLength, "let four = 4\nlet five = 5".utf8.count, "The finished lines weren't read again")

    func block(_ size: ChatTextSize, _ code: String) -> some View {
      ChatMarkdownView(content: "```swift\n\(code)\n```").environment(\.chatTextSize, size).frame(width: 420).enigmaTheme(.paper)
    }
    // One view all along, as an open chat keeps it: each size, then more code, as while a reply streams.
    let open = NSHostingView(rootView: block(.default, code))
    let usual = open.fittingSize.height
    for size in [ChatTextSize.large, .small, .default] {
      for code in [code, code + "\nlet five = 5"] {
        open.rootView = block(size, code)
        XCTAssertEqual(open.fittingSize.height, NSHostingView(rootView: block(size, code)).fittingSize.height, "\(size)")
      }
    }
    open.rootView = block(.default, code)
    XCTAssertEqual(open.fittingSize.height, usual)
  }

  // MARK: What doesn't

  func testCardsAndTheLinesUnderAReplyKeepTheirSize() throws {
    var message = ChatMessage(role: .assistant, content: "")
    message.weatherCards = [try Self.weather()]
    message.mapPlaces = [MapCardTests.flore, MapCardTests.bean]
    message.origin = ReplyOrigin(mode: .local, providerID: "local", modelName: "Bonsai 2 9B")
    let reply = ConversationTranscript.Reply(id: message.id, message: message, activity: nil, isLatest: false, isInProgress: false)
    let heights = ChatTextSize.allCases.map { size in fitting(EnigmaReplyView(reply: reply).environment(\.chatTextSize, size)) }
    XCTAssertEqual(Set(heights).count, 1, "\(heights)")
    XCTAssertGreaterThan(heights[0], 200, "The cards are there")
  }

  func testTheComposerKeepsItsSizeAndAReaderAtTheEndStaysThere() async throws {
    var session = ChatSession(title: "Sizes")
    for _ in 0..<4 {
      session.append(ChatMessage(role: .user, content: "Hi"))
      session.append(ChatMessage(role: .assistant, content: Self.words + "\n\n" + Self.words))
    }
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, sessions: [session])
    fixture.chat.selectSession(id: session.id)
    let shell = try await makeShell(fixture)
    let composer = try XCTUnwrap(composerEditor(in: shell.view)?.font)
    func atEnd() -> Bool {
      guard let scroll = conversation(shell), let document = scroll.documentView else { return false }
      return abs(document.frame.height - scroll.contentView.bounds.maxY) < 3
    }
    try await waitForUI("the chat's end", in: shell.view, until: atEnd)
    var last = conversation(shell)?.documentView?.frame.height ?? 0
    for size in [ChatTextSize.large, .small, .default] {
      fixture.appearance.textSize = size
      try await waitForUI("\(size) at its end", in: shell.view) {
        let height = conversation(shell)?.documentView?.frame.height ?? 0
        return abs(height - last) > 40 && atEnd()
      }
      last = conversation(shell)?.documentView?.frame.height ?? 0
      XCTAssertEqual(composerEditor(in: shell.view)?.font, composer, "\(size)")
    }
  }

  // MARK: The panel

  /// The selection panel has only its message field, which keeps its size. Its chat opens in the window, which follows the setting.
  func testAChatStartedInThePanelFollowsIt() async throws {
    var heights: [ChatTextSize: CGFloat] = [:]
    for size in ChatTextSize.allCases {
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
      fixture.appearance.textSize = size
      let shell = try await makeShell(fixture, isPanel: true)
      XCTAssertEqual(composerEditor(in: shell.view)?.font?.pointSize, 16, "\(size)")
      fixture.screen.draft = "When does it leave?"
      try await waitForUI("the draft", in: shell.view) { composerEditor(in: shell.view)?.string == "When does it leave?" }
      composerEditor(in: shell.view)?.submit?()
      try await waitForUI("the request", in: shell.view) { fixture.engine.requestCount == 1 }
      fixture.engine.send(Self.words)
      fixture.engine.finish()
      // As the panel's controller does once its chat has a message.
      NotificationCenter.default.post(name: .selectionPanelRestored, object: nil)
      try await waitForUI("the reply in the window", in: shell.view) { shell.shows("Reply meta") && !fixture.chat.isBusy }
      try await letItSettle(shell)
      heights[size] = EnigmaMainWindowTests.Host.marker("Reply", in: shell.view)?.frame.height
    }
    let small = try XCTUnwrap(heights[.small]), usual = try XCTUnwrap(heights[.default]), large = try XCTUnwrap(heights[.large])
    XCTAssertLessThan(small, usual)
    XCTAssertGreaterThan(large, usual)
  }

  // MARK: Screenshots

  /// Every size in Light and Dark: a chat with each kind of text, and one with cards. Skipped unless `ENIGMA_SNAPSHOT_DIR` is set.
  func testSaveScreenshots() throws {
    _ = try EnigmaSnapshot.directory()
    let question = "How do I read a file line by line in Swift, and what does each way cost? Keep it short, and show me the whole function."
    let answer = """
      # Reading a file by lines

      Use `URL.lines`, which reads **as it goes**, so a large file never sits in memory. See [the documentation](https://developer.apple.com).

      ## What to do

      1. Open the file, and check that `isReachable` says yes before anything else, or the first line throws.
      2. Loop over it:
         - with `for try await`, which stops at the first error and hands it to you to deal with
         - or collect it, if it's small
           - only then
      3. [x] Close nothing: it closes itself.

      > A quoted line that is long enough to wrap onto a second line at every one of the three sizes, so its bar is as tall as its words.

      ### The code

      ```swift
      func lines(of url: URL) async throws -> [String] {
        var found: [String] = []
        for try await line in url.lines where !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { found.append(line) }
        return found  // every line that isn't empty
      }
      ```

      ```
      one line without a language
      ```

      | Way | Memory | Speed | When to use it, in a few words | Since |
      | --- | --- | --- | --- | --- |
      | `URL.lines` | One line | Good | Large files, or a reply that shows as it reads | macOS 12 |
      | `String(contentsOf:)` | All of it | Best | Small files you need whole | Always |

      | Size | Points |
      | --- | --- |
      | Small | `13` |
      """
    var asked = ChatMessage(role: .user, content: question)
    asked.contexts = [ConversationContext(sourceName: "Notes", text: "Read the log by lines, not all at once.")]
    var reply = ChatMessage(role: .assistant, content: answer)
    reply.origin = ReplyOrigin(mode: .local, providerID: "local", modelName: "Bonsai 2 9B")
    let edited = ChatMessage(role: .user, content: "And now?")
    let revision = SelectionRevision(id: UUID(), contextID: UUID(),
      text: "We're moving launch to the 24th so the migration guide ships with it.", automatic: false)
    var edit = ChatMessage(role: .assistant, content: "Here it is, a little clearer.")
    edit.origin = reply.origin

    var weather = ChatMessage(role: .assistant, content: "Cool and overcast this afternoon, so take a coat. It dries up by `6 PM`, and the evening is clear.")
    weather.weatherCards = [try Self.weather()]
    weather.origin = reply.origin
    var places = ChatMessage(role: .assistant, content: "Two are close:\n\n1. **Café de Flore**, five minutes away\n2. **The Bean Counter**, if you'd rather sit")
    places.mapPlaces = [MapCardTests.flore, MapCardTests.bean]
    places.origin = reply.origin
    let cards = [ChatMessage(role: .user, content: "Do I need a coat?"), weather, ChatMessage(role: .user, content: "Coffee nearby?"), places]

    for size in ChatTextSize.allCases {
      try EnigmaSnapshot.save("text-size-\(size)", size: CGSize(width: 700, height: 1500)) {
        list([asked, reply, edited, edit], queued: [QueuedMessage(text: "Then do the same for a folder of files, oldest first.")],
             editing: edited.id) { message in
          if message.id == edit.id {
            SelectionRevisionCard(revision: revision, disabled: false, appName: "Mail",
                                  original: "We're moving launch to the 24th so the guide ships too.", update: { _ in }, replace: {})
          }
        }
        .environment(\.chatTextSize, size)
      }
      try EnigmaSnapshot.save("text-size-\(size)-cards", size: CGSize(width: 700, height: 960)) {
        list(cards) { _ in EmptyView() }.environment(\.chatTextSize, size)
      }
    }
  }

  // MARK: Helpers

  private func list<Card: View>(_ messages: [ChatMessage], queued: [QueuedMessage] = [], editing: UUID? = nil,
                                @ViewBuilder card: @escaping (ChatMessage) -> Card) -> some View {
    EnigmaMessageList(transcript: ConversationTranscript(messages: messages, activity: nil, isResponding: false),
                      scrollRevision: "", activityExpansion: { _ in .constant(false) }, queued: queued,
                      regenerate: { _ in }, canRegenerate: true, edit: { _, _ in },
                      messageEdit: editing.map { MessageEdit(messageID: $0, text: "And now, with the file still open?") },
                      editText: { .constant($0 == editing ? "And now, with the file still open?" : nil) },
                      saving: ChatSaving(reply: { _, _ in }, code: { _, _, _, _ in true }, card: { _, _ in }), revision: card)
  }

  private static func weather() throws -> WeatherCardModel {
    try XCTUnwrap(WeatherCardModel(forecast: WeatherCardTests.forecast(), placeName: "Chicago, Illinois, United States", days: .today,
                                   now: Date(timeIntervalSince1970: 1_793_133_000), locale: Locale(identifier: "en_US")))
  }

  /// The chat's own scroll view: the tallest one.
  private func conversation(_ shell: UnshownWindow) -> NSScrollView? {
    func scrollers(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers) }
    return scrollers(shell.view).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
  }

  private func expectGrowth(_ name: String, @ViewBuilder _ view: () -> some View) {
    let content = view()
    let heights = ChatTextSize.allCases.map { fitting(content.environment(\.chatTextSize, $0)) }
    XCTAssertLessThan(heights[0], heights[1], name)
    XCTAssertGreaterThan(heights[2], heights[1], name)
    XCTAssertEqual(heights[1], fitting(content), "\(name) at Default")
  }

  private func fitting(_ view: some View) -> CGFloat {
    NSHostingView(rootView: view.frame(width: 420).enigmaTheme(.paper)).fittingSize.height
  }
}
