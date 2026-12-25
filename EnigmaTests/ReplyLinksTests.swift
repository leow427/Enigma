import SwiftUI
import XCTest
@testable import Enigma

/// In a chat that holds text from Messages, a link in a reply shows its address before it opens.
@MainActor
final class ReplyLinksTests: XCTestCase {
  private static let page = URL(string: "https://example.com/a?q=dinner%20at%208")!

  // MARK: The card

  func testTheCardShowsTheWholeAddressAndWhereItOpens() {
    let long = URL(string: "https://example.com/?q=" + String(repeating: "word%20", count: 600) + "end")!
    for (url, place) in [(Self.page, "It opens in your browser."), (long, "It opens in your browser."),
                         (URL(string: "MAILTO:sam@example.com?body=hi")!, "It opens in your mail app.")] {
      XCTAssertEqual(ReplyLinkCard.ask(url), EnigmaAsk(question: "Can I open this link?", box: .init(label: "The address", text: url.absoluteString),
        staysHere: false, place: place,
        note: "This chat includes text from your messages, and an address can carry some of it."))
    }
  }

  func testOpenOpensTheAddressShownAndNothingElseDoes() throws {
    var opened: [URL] = []
    let links = ReplyLinks()
    links.open = { opened.append($0) }
    links.asksFirst = { true }
    let mail = URL(string: "mailto:sam@example.com")!
    XCTAssertTrue(links.holds(Self.page))
    let first = try XCTUnwrap(links.pending)
    XCTAssertEqual(first.url, Self.page)
    XCTAssertTrue(links.holds(mail))
    let second = try XCTUnwrap(links.pending)
    XCTAssertEqual(second.url, mail, "The link clicked last")
    links.answer(true, to: first.id)
    XCTAssertEqual(opened, [], "An answer meant for the card before")
    XCTAssertEqual(links.pending, second)
    links.answer(true, to: second.id)
    XCTAssertEqual(opened, [mail])
    XCTAssertNil(links.pending)
    links.answer(true, to: second.id)
    XCTAssertEqual(opened, [mail], "Once")

    XCTAssertTrue(links.holds(Self.page))
    links.answer(false, to: try XCTUnwrap(links.pending).id)
    XCTAssertNil(links.pending)
    XCTAssertTrue(links.holds(Self.page))
    XCTAssertNotNil(links.pending, "It asks each time")
    links.close()
    XCTAssertNil(links.pending)
    XCTAssertEqual(opened, [mail])
  }

  func testTheSecondHalfOfADoubleClickCannotOpenALink() throws {
    var opened: [URL] = []
    let links = ReplyLinks(openDelay: .seconds(60))
    links.open = { opened.append($0) }
    links.asksFirst = { true }
    XCTAssertTrue(links.holds(Self.page))
    let request = try XCTUnwrap(links.pending)
    links.answer(true, to: request.id)
    XCTAssertEqual(opened, [])
    XCTAssertEqual(links.pending, request, "Still asking")
    links.answer(false, to: request.id)
    XCTAssertNil(links.pending, "Not opening always counts")
  }

  // MARK: Which chats ask

  private func chat(_ sessions: [ChatSession]) async throws -> ChatViewModel {
    let root = try scratchFolder(), store = ChatSessionStore(applicationSupportDirectory: root)
    try store.save(sessions)
    let chat = ChatViewModel(engine: NativeTestEngine(model: NativeToolRequestTests.flaggedModel),
                             toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: scratchDefaults())),
                             sessionStore: store, writesTitles: false)
    chat.replyLinks.open = { XCTFail("Opened \($0)") }
    addTeardownBlock { @MainActor in await chat.sessionWriter.waitForPendingWrites() }
    return chat
  }

  private static func session(_ title: String, holdsMessageText: Bool = false) -> ChatSession {
    var session = EnigmaMainWindowTests.Fixture.savedSession(title)
    if holdsMessageText { session.holdsMessageText = true }
    return session
  }

  func testOnlyAChatThatHoldsMessageTextAsks() async throws {
    let saved = Self.session("Saved", holdsMessageText: true), plain = Self.session("Plain")
    let chat = try await chat([saved, plain])
    XCTAssertFalse(chat.replyLinks.holds(Self.page), "No chat is open")
    chat.selectSession(id: plain.id)
    XCTAssertFalse(chat.replyLinks.holds(Self.page))
    XCTAssertNil(chat.replyLinks.pending)
    chat.toolPermissions.store.markMessageText(session: plain.id)
    XCTAssertTrue(chat.replyLinks.holds(Self.page), "Marked in memory")
    chat.selectSession(id: saved.id)
    XCTAssertTrue(chat.replyLinks.holds(Self.page), "Saved with the chat")
    XCTAssertEqual(chat.replyLinks.pending?.url, Self.page)
  }

  func testLeavingTheChatClosesTheCardWithoutOpening() async throws {
    let first = Self.session("First", holdsMessageText: true), second = Self.session("Second")
    let chat = try await chat([first, second])
    let ways: [(String, @MainActor () -> Void)] = [
      ("another chat", { chat.selectSession(id: second.id) }), ("a new chat", { chat.newChat() }),
      ("a private chat", { chat.startTemporaryChat(context: ConversationContext(sourceName: "Notes", text: "hi")) }),
      ("deleting it", { chat.deleteChat(id: first.id) }),
    ]
    for (name, leave) in ways {
      chat.selectSession(id: first.id)
      XCTAssertTrue(chat.replyLinks.holds(Self.page), name)
      XCTAssertNotNil(chat.replyLinks.pending, name)
      leave()
      XCTAssertNotEqual(chat.selectedSessionID, first.id, name)
      XCTAssertNil(chat.replyLinks.pending, name)
    }
  }

  // MARK: In the window

  /// A heading, whose link VoiceOver finds as a control of its own. A paragraph's link is part of its
  /// selectable text, which only takes clicks in a window on screen.
  private static let reply = "## Read [the menu](https://example.com/a?q=dinner%20at%208) first."
  private static let source = WebSearchSource(title: "The source", url: URL(string: "https://source.example/page")!)

  private func shell(isPanel: Bool = false) async throws -> UnshownWindow {
    var session = ChatSession(title: "Dinner")
    session.append(ChatMessage(role: .user, content: "Where is dinner?"))
    var answer = ChatMessage(role: .assistant, content: Self.reply)
    answer.searchSources = [Self.source]
    session.append(answer)
    session.holdsMessageText = true
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, sessions: [session])
    fixture.chat.replyLinks.open = { XCTFail("Opened \($0)") }
    if !isPanel { fixture.chat.selectSession(id: session.id) }
    return try await makeShell(fixture, isPanel: isPanel)
  }

  private let question = "Asks Can I open this link?"

  func testALinkInTheTextAndASourceAskInTheWindow() async throws {
    let shell = try await shell(), chat = shell.fixture.chat
    var opened: [URL] = []
    chat.replyLinks.open = { opened.append($0) }
    try await shell.press("the menu", role: .link)
    try await waitForUI("the card", in: shell.view) { shell.shows(question) }
    XCTAssertEqual(chat.replyLinks.pending?.url, Self.page)
    XCTAssertEqual(shell.value("The address"), Self.page.absoluteString)
    XCTAssertEqual(opened, [])
    try await shell.press("Don't open")
    try await waitForUI("no card", in: shell.view) { !shell.shows(question) }
    XCTAssertEqual(opened, [])

    try await shell.press("1 source")
    let row = "The source, source.example"
    try await shell.press(row)
    try await waitForUI("the card", in: shell.view) { shell.shows(question) }
    XCTAssertEqual(opened, [])
    try await shell.press("Open")
    try await waitForUI("no card", in: shell.view) { !shell.shows(question) }
    XCTAssertEqual(opened, [Self.source.url])
  }

  /// A tool's own question steps aside for the link's and comes back, still waiting.
  func testALinkNeverAnswersTheCardAToolWaitsOn() async throws {
    let shell = try await shell(), chat = shell.fixture.chat
    let session = try XCTUnwrap(chat.selectedSessionID)
    let answered = LockedBox<Bool?>(nil)
    let waiting = Task {
      let allowed = await chat.toolPermissions.authorize(.searchChats(query: "dinner"), destination: .thisMac, session: session)
      answered.update { $0 = allowed }
    }
    let toolQuestion = "Asks Can I search all your messages?"
    try await waitForUI("the tool's card", in: shell.view) { shell.shows(toolQuestion) }
    let request = try XCTUnwrap(chat.toolPermissions.pending)
    for answer in ["Don't open", "Escape", "closed"] {
      try await shell.press("the menu", role: .link)
      try await waitForUI("the link's card alone", in: shell.view) { shell.shows(question) && !shell.shows(toolQuestion) }
      switch answer {
      case "Escape": XCTAssertTrue(EnigmaEscapeDismissal.dismiss(in: shell.window))
      case "closed": chat.replyLinks.close()
      default: try await shell.press(answer)
      }
      try await waitForUI("the tool's card again", in: shell.view) { !shell.shows(question) && shell.shows(toolQuestion) }
      XCTAssertEqual(chat.toolPermissions.pending, request, answer)
      XCTAssertNil(answered.value, answer)
    }
    chat.toolPermissions.answer(.conversation, to: request.id)
    await waiting.value
    XCTAssertEqual(answered.value, true)
  }

  func testThePanelShowsTheCardInItsDetails() async throws {
    let shell = try await shell(isPanel: true), links = shell.fixture.chat.replyLinks
    links.asksFirst = { true }
    XCTAssertTrue(links.holds(Self.page))
    try await waitForUI("the card", in: shell.view) { shell.shows(question) }
    XCTAssertEqual(shell.value("The address"), Self.page.absoluteString)
    try await shell.press("Don't open")
    try await waitForUI("no card", in: shell.view) { !shell.shows(question) }
    XCTAssertNil(links.pending)
  }

  /// Everywhere else a link opens at once.
  func testOtherRepliesOpenTheirLinks() async throws {
    var reply = ChatMessage(role: .assistant, content: Self.reply)
    reply.searchSources = [Self.source]
    for asks in [Bool?.none, false, true] {
      let opened = LockedBox<[URL]>([])
      let links = asks.map { asks in
        let links = ReplyLinks()
        links.asksFirst = { asks }
        return links
      }
      let window = UnshownWindow(AnyView(TranscriptPreview(messages: [reply])
        .environment(\.replyLinks, links)
        .environment(\.openURL, OpenURLAction { url in opened.update { $0.append(url) }; return .handled })
        .enigmaTheme(.paper)), test: self)
      try await window.press("the menu", role: .link)
      XCTAssertEqual(links?.pending?.url, asks == true ? Self.page : nil)
      try await window.press("1 source")
      try await window.press("The source, source.example")
      XCTAssertEqual(links?.pending?.url, asks == true ? Self.source.url : nil)
      XCTAssertEqual(opened.value, asks == true ? [] : [Self.page, Self.source.url], "\(String(describing: asks))")
    }
  }
}
