import AppKit
import os
import SwiftUI
import XCTest
@testable import Enigma

/// The conversation: its logic, the character's
/// place in the chat, the cards' actions, and the list at real window sizes.
/// Hosted tests use the main window's isolated fixture, never the installed
/// app's settings.
final class EnigmaConversationTests: XCTestCase {
  private typealias Fixture = EnigmaMainWindowTests.Fixture
  private typealias Host = EnigmaMainWindowTests.Host
  private typealias Slot = EnigmaCharacterModel.Slot

  // MARK: Transcript

  /// B22: /edit sends the selection again, but its bubble shows over the first message only.
  func testTranscriptShowsEachSelectionOverTheFirstMessageThatCarriedIt() {
    let selection = ConversationContext(sourceName: "Notes", text: "selected")
    let other = ConversationContext(sourceName: "Mail", text: "other")
    var first = ChatMessage(role: .user, content: "/edit Formal")
    first.contexts = [selection]
    var second = ChatMessage(role: .user, content: "/edit Shorter")
    second.contexts = [selection, other]
    var third = ChatMessage(role: .user, content: "/edit Again")
    third.contexts = [selection]
    let transcript = ConversationTranscript(messages: [first, ChatMessage(role: .assistant, content: "A"), second,
                                                       ChatMessage(role: .assistant, content: "B"), third],
                                            activity: nil, isResponding: false)
    let shown = transcript.rows.compactMap { row -> [ConversationContext]?? in
      if case .message(let message) = row { return .some(message.contexts) }
      return nil
    }
    XCTAssertEqual(shown, [[selection], [other], nil])
  }

  func testTranscriptPutsTheCharacterBesideTheLatestReplyAndKeepsItsSlotAsTheReplyArrives() throws {
    let first = ChatMessage(role: .user, content: "One")
    let answer = ChatMessage(role: .assistant, content: "First answer")
    let second = ChatMessage(role: .user, content: "Two")
    var activity = AssistantActivity(id: UUID())
    activity.apply(.phase(.searching))

    // Preparing: the request's activity stands in for the reply.
    let preparing = ConversationTranscript(messages: [first, answer, second], activity: activity, isResponding: true)
    XCTAssertEqual(preparing.rows.map(\.id), [first.id, answer.id, second.id, activity.id])
    let earlier = try reply(preparing.rows[1])
    let pending = try reply(preparing.rows[3])
    XCTAssertFalse(earlier.isLatest, "Earlier replies show the mark")
    XCTAssertFalse(earlier.isInProgress)
    XCTAssertTrue(pending.isLatest)
    XCTAssertTrue(pending.isInProgress)
    XCTAssertNil(pending.message)
    XCTAssertFalse(pending.showsThinking, "The activity line shows the phase instead")
    let slot = ConversationTranscript.slot(forReply: activity.id)
    XCTAssertEqual(preparing.latestReplySlot, slot)
    XCTAssertEqual(ConversationTranscript.latestReplySlot(messages: [first, answer, second], activity: activity), slot)

    // The reply arrives carrying the request's activity: same row, same slot.
    var written = ChatMessage(role: .assistant, content: "")
    written.activity = activity
    let streaming = ConversationTranscript(messages: [first, answer, second, written], activity: activity,
                                           isResponding: true)
    XCTAssertEqual(streaming.rows.map(\.id), preparing.rows.map(\.id))
    XCTAssertEqual(streaming.latestReplySlot, slot)
    XCTAssertEqual(ConversationTranscript.latestReplySlot(messages: [first, answer, second, written], activity: activity),
                   slot)
    XCTAssertTrue(try reply(streaming.rows[3]).isInProgress)

    written.content = "Done."
    let finished = ConversationTranscript(messages: [first, answer, second, written], activity: nil, isResponding: false)
    let done = try reply(finished.rows[3])
    XCTAssertTrue(done.isLatest)
    XCTAssertFalse(done.isInProgress, "A finished reply shows its meta line")
    XCTAssertEqual(finished.latestReplySlot, slot)

    // Waiting for words with no activity: the thinking line.
    let bare = ChatMessage(role: .assistant, content: "")
    let waiting = ConversationTranscript(messages: [first, bare], activity: nil, isResponding: true)
    XCTAssertTrue(try reply(waiting.rows[1]).showsThinking)
    XCTAssertFalse(try reply(ConversationTranscript(messages: [first, bare], activity: nil, isResponding: false)
      .rows[1]).showsThinking)

    // A saved reply's sources become its activity, as before.
    let source = WebSearchSource(title: "Swift", url: try XCTUnwrap(URL(string: "https://swift.org")))
    let saved = ChatMessage(role: .assistant, content: "With sources", searchSources: [source])
    let savedReply = try reply(ConversationTranscript(messages: [first, saved], activity: nil, isResponding: false).rows[1])
    XCTAssertEqual(savedReply.id, saved.id)
    XCTAssertEqual(savedReply.activity?.sources, [source])
    XCTAssertEqual(savedReply.activity?.phase, .completed)
    XCTAssertTrue(savedReply.searched)
    XCTAssertFalse(earlier.searched)

    XCTAssertNil(ConversationTranscript(messages: [first], activity: nil, isResponding: false).latestReplySlot)
    XCTAssertNil(ConversationTranscript.latestReplySlot(messages: [first], activity: nil))
  }

  func testLatestReplySlotRestsByTheFirstLineAndStaysInViewDuringALongReply() {
    let slot = ConversationTranscript.slotSize
    // Outside a scrolling chat, and with the whole reply in view, it rests by the first line.
    XCTAssertEqual(ReplySlotPlacement(trackHeight: 400, viewport: nil, slot: slot), .resting)
    let inView = ReplySlotPlacement(trackHeight: 400, viewport: CGRect(x: 0, y: -200, width: 600, height: 700), slot: slot)
    XCTAssertEqual(inView, ReplySlotPlacement(offset: ReplySlotPlacement.restingOffset, isVisible: true))
    // The reply's start is scrolled away: it stays under the chat's top edge.
    let pinned = ReplySlotPlacement(trackHeight: 1200, viewport: CGRect(x: 0, y: 300, width: 600, height: 500), slot: slot)
    XCTAssertEqual(pinned, ReplySlotPlacement(offset: 300 + ReplySlotPlacement.topMargin, isVisible: true))
    // Only the reply's end is left: it stops at the end rather than leaving the reply.
    let end = ReplySlotPlacement(trackHeight: 1200, viewport: CGRect(x: 0, y: 1190, width: 600, height: 500), slot: slot)
    XCTAssertEqual(end.offset, 1200 - slot)
    XCTAssertFalse(end.isVisible, "Half above the chat's edge, it hides rather than drawing over the edge")
    // The reply is below the visible chat.
    XCTAssertFalse(ReplySlotPlacement(trackHeight: 300, viewport: CGRect(x: 0, y: -900, width: 600, height: 500),
                                      slot: slot).isVisible)
  }

  func testTheCharacterMovesWithinAChatAndIsAtOnceInAnotherChat() {
    let first = UUID()
    let second = UUID()
    XCTAssertEqual(ChatCharacterMove.transition(fromSession: first, toSession: first, isResponding: true), .automatic,
                   "The first and later replies in the open chat")
    XCTAssertEqual(ChatCharacterMove.transition(fromSession: nil, toSession: first, isResponding: true), .automatic,
                   "A chat the current send created is the same chat")
    XCTAssertEqual(ChatCharacterMove.transition(fromSession: nil, toSession: first, isResponding: false), .instant,
                   "Opening a saved chat before any chat was selected")
    XCTAssertEqual(ChatCharacterMove.transition(fromSession: first, toSession: second, isResponding: false), .instant)
    XCTAssertFalse(ReplySlotPlacement.waiting.isVisible, "A new slot isn't reported before it's measured")
  }

  func testMetaLineSaysWhichModelWhereItRanAndWhen() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
    let locale = Locale(identifier: "en_US_POSIX")
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 15, minute: 30)))
    let earlier = now.addingTimeInterval(-90 * 60)
    let yesterday = now.addingTimeInterval(-26 * 3600)
    func meta(_ origin: ReplyOrigin?, searched: Bool = false, date: Date? = nil) -> String {
      ReplyMetaLine.text(origin: origin, searched: searched, date: date ?? earlier, now: now, calendar: calendar,
                         locale: locale)
    }
    let time = ReplyMetaLine.time(earlier, now: now, calendar: calendar, locale: locale)
    XCTAssertTrue(time.hasPrefix("2:00"), time)
    XCTAssertFalse(time.contains("Oct"), "Today's replies show only the time")
    XCTAssertTrue(ReplyMetaLine.time(yesterday, now: now, calendar: calendar, locale: locale).contains("Oct 17"))

    // Drawn, where the reply ran has its glyph and color.
    for (origin, words, color) in [
      (ReplyOrigin(mode: .local, providerID: "local", modelName: "Fixture 8B"), "● on this mac", EnigmaPalette.ink.statusLocal),
      (ReplyOrigin(mode: .cloud, providerID: "openai", modelName: "GPT"), nil, EnigmaPalette.ink.statusCloud),
    ] as [(ReplyOrigin, String?, EnigmaColor)] {
      let (name, line) = ReplyMetaLine.styled(origin: origin, searched: true, date: earlier, palette: .ink)
      XCTAssertEqual(name, origin.modelName, "Only the name is cut when there's no room")
      let tinted = line.runs.filter { $0.swiftUI.foregroundColor != nil }
      XCTAssertEqual(tinted.map { $0.swiftUI.foregroundColor }, [color.color])
      let place = try XCTUnwrap(tinted.first.map { String(line[$0.range].characters) })
      if let words { XCTAssertEqual(place, words) } else { XCTAssertTrue(place.hasPrefix("○ "), place) }
      XCTAssertEqual((name ?? "") + String(line.characters).replacing(place, with: String(place.dropFirst(2))),
                     ReplyMetaLine.text(origin: origin, searched: true, date: earlier), "The words are the same")
    }

    XCTAssertEqual(meta(ReplyOrigin(mode: .local, providerID: "local", modelName: "Fixture 8B")),
                   "Fixture 8B · on this mac · \(time)")
    XCTAssertEqual(meta(ReplyOrigin(mode: .local, providerID: "local", modelName: "Fixture 8B"), searched: true),
                   "Fixture 8B · on this mac · web search · \(time)", "On-device search is web search (CP8)")
    XCTAssertEqual(meta(ReplyOrigin(mode: .local, providerID: "local", modelName: "Fixture 8B", braveSearch: true),
                        searched: true), "Fixture 8B · on this mac · brave search · \(time)", "Brave keeps its name (D131)")
    // F30: a provider's own search is named for what it is.
    XCTAssertEqual(meta(ReplyOrigin(mode: .cloud, providerID: "openai", modelName: "gpt-5.5", providerSearch: true),
                        searched: true), "gpt-5.5 · openai · web search · \(time)")
    XCTAssertEqual(meta(ReplyOrigin(mode: .cloud, providerID: "openai", modelName: "gpt-5.5"), searched: true),
                   "gpt-5.5 · openai · web search · \(time)")
    XCTAssertEqual(meta(ReplyOrigin(mode: .cloud, providerID: "openai", modelName: "gpt-5.5", braveSearch: true),
                        searched: true), "gpt-5.5 · openai · brave search · \(time)")
    // A reply reopened after a relaunch didn't save which search it used, so it doesn't claim Brave.
    XCTAssertEqual(meta(nil, searched: true), "web search · \(time)")
    XCTAssertEqual(meta(nil), time)
    let providers: [(CloudProviderID, String)] = [(.chatGPT, "chatgpt"), (.claudeCode, "claude code"),
                                                  (.openAI, "openai"), (.anthropic, "anthropic"), (.gemini, "gemini")]
    for (provider, place) in providers {
      XCTAssertEqual(meta(ReplyOrigin(mode: .cloud, providerID: provider.rawValue, modelName: "model-1")),
                     "model-1 · \(place) · \(time)")
    }
    XCTAssertEqual(meta(ReplyOrigin(mode: .cloud, providerID: "Other", modelName: "")), "other · \(time)")
    XCTAssertEqual(meta(nil), time, "A reply from an earlier session shows what it recorded")
  }

  func testThePencilEditsTheMessagesRegenerateCouldReplay() {
    func message(_ kind: ChatMessage.TurnKind?, _ content: String = "Question") -> ChatMessage {
      var message = ChatMessage(role: .user, content: content)
      message.turnKind = kind
      return message
    }
    let first = message(.chat), files = message(.files), edit = message(nil, "/edit shorter"), last = message(nil)
    let messages = [first, ChatMessage(role: .assistant, content: "A"), files, ChatMessage(role: .assistant, content: "B"),
                    edit, ChatMessage(role: .assistant, content: "C"), last]
    XCTAssertEqual(ConversationTranscript(messages: messages, activity: nil, isResponding: false).editableMessageIDs,
                   [first.id, last.id], "Plain chat turns, including one with no reply yet")
    XCTAssertEqual(ConversationTranscript(messages: messages, activity: nil, isResponding: false,
                                          summarizedThrough: messages[1].id).editableMessageIDs,
                   [last.id], "Not a message the chat's summary covers")
    XCTAssertTrue(ConversationTranscript(messages: messages, activity: nil, isResponding: false)
      .editableMessageIDs.allSatisfy { id in messages.contains { $0.id == id && $0.role == .user } })
    let transcript = ConversationTranscript(messages: messages, activity: nil, isResponding: false)
    XCTAssertEqual(transcript.editsKeepActions, [first.id], "A Files turn came after the first message only")
    var reopened = message(nil)
    reopened.attachments = [MessageAttachment(name: "notes.txt", isDirectory: false)]
    let sentMessages = message(.messages)
    XCTAssertEqual(ConversationTranscript(messages: [last, reopened], activity: nil, isResponding: false).editsKeepActions,
                   [last.id], "A reopened Files turn keeps its attachments")
    XCTAssertEqual(ConversationTranscript(messages: [last, sentMessages], activity: nil, isResponding: false).editsKeepActions,
                   [last.id], "A /messages turn may have sent iMessages")
    XCTAssertEqual(ConversationTranscript(messages: [first, last], activity: nil, isResponding: false).editsKeepActions, [])
    XCTAssertEqual(EnigmaUserMessage.editedPrompt("  /search /edit Shorter please \n"), "Shorter please",
                   "An edit is a plain chat turn: commands are dropped")
    XCTAssertEqual(EnigmaUserMessage.editedPrompt("/think "), "")
  }

  func testEveryPlainChatReplyCanBeRegenerated() {
    func turn(_ question: ChatMessage, reply: String = "Answer") -> [ChatMessage] {
      [question, ChatMessage(role: .assistant, content: reply)]
    }
    func regenerates(_ messages: [ChatMessage], isResponding: Bool = false) -> [UUID?] {
      ConversationTranscript(messages: messages, activity: nil, isResponding: isResponding).rows.compactMap { row -> UUID?? in
        if case .reply(let reply) = row { return .some(reply.regeneratesFrom) }
        return nil
      }
    }
    func kind(_ kind: ChatMessage.TurnKind?, _ content: String = "Question") -> ChatMessage {
      var message = ChatMessage(role: .user, content: content)
      message.turnKind = kind
      return message
    }
    let first = kind(.chat), latest = kind(.chat)
    XCTAssertEqual(regenerates(turn(first) + turn(latest)), [first.id, latest.id], "Earlier replies too")
    XCTAssertEqual(regenerates(turn(first) + turn(latest), isResponding: true), [first.id, nil], "Not the one running")
    XCTAssertEqual(regenerates(turn(first) + [latest]), [first.id])
    // A reopened chat has no turn kind; its saved text decides.
    let reopened = kind(nil)
    XCTAssertEqual(regenerates(turn(reopened)), [reopened.id])
    for hidden in [kind(.files), kind(.messages), kind(.screen), kind(.selection), kind(nil, "/edit shorter"),
                   kind(nil, "/translate to French"), kind(.chat, "/edit shorter")] {
      XCTAssertEqual(regenerates(turn(hidden)), [nil], "\(String(describing: hidden.turnKind)) \(hidden.content)")
    }
    var files = kind(nil)
    files.attachments = [MessageAttachment(name: "notes.txt", isDirectory: false)]
    XCTAssertEqual(regenerates(turn(files)), [nil], "A reopened Files turn keeps its attachments")
    var selection = kind(nil)
    selection.contexts = [ConversationContext(sourceName: "Notes", text: "teh fox")]
    XCTAssertEqual(regenerates(turn(selection)), [nil], "A message that carried a selection")
    let summarized = turn(kind(.chat)) + turn(kind(.chat))
    XCTAssertEqual(ConversationTranscript(messages: summarized, activity: nil, isResponding: false,
                                          summarizedThrough: summarized[1].id).rows.compactMap { row -> UUID?? in
      if case .reply(let reply) = row { return .some(reply.regeneratesFrom) }
      return nil
    }, [nil, summarized[2].id], "Not a turn the chat's summary covers")
    XCTAssertEqual(ConversationTranscript(messages: summarized, activity: nil, isResponding: false,
                                          summarizedThrough: UUID()).rows.compactMap { row -> UUID?? in
      if case .reply(let reply) = row { return .some(reply.regeneratesFrom) }
      return nil
    }, [summarized[0].id, summarized[2].id], "A summary whose message is gone covers nothing")
  }

  @MainActor
  func testRepliesRecordWhereTheyRanForTheirMetaLine() async throws {
    let fixture = try await Fixture(test: self)
    fixture.chat.submit("Hello")
    try await waitForUI("the reply to be written") {
      fixture.chat.messages.last?.role == .assistant && fixture.engine.requestCount == 1
    }
    XCTAssertEqual(fixture.chat.messages.last?.origin, ReplyOrigin(mode: .local, providerID: "local",
                                                                   modelName: "Fixture 8B"))
    XCTAssertNil(fixture.chat.messages.first?.origin, "Only replies record an origin")
  }

  // MARK: Markdown styling

  func testMarkdownStylingKeepsTheParsedTextAndColorsCodeAndLinks() throws {
    let source = """
    Run `swift build`, then read [the docs](https://swift.org).

    ## Next steps

    1. First
    2. Second

    - Dot

    ```
    let x = 1
    ```

    | Name | Size |
    | --- | --- |
    | Qwen | 8B |
    """
    let blocks = ChatMarkdown.blocks(source)
    let styled = ChatMarkdownStyle.styled(blocks[0].text, palette: .ink)
    XCTAssertEqual(String(styled.characters), String(blocks[0].text.characters), "Styling never changes the text")
    var sawCode = false
    var sawLink = false
    for run in styled.runs {
      if run.inlinePresentationIntent?.contains(.code) == true {
        XCTAssertEqual(run.swiftUI.font, ChatMarkdownStyle.inlineCodeFont)
        XCTAssertEqual(run.swiftUI.backgroundColor, EnigmaPalette.ink.surface.color)
        sawCode = true
      }
      if run.link != nil {
        XCTAssertEqual(run.swiftUI.foregroundColor, EnigmaPalette.ink.accentText.color)
        sawLink = true
      }
    }
    XCTAssertTrue(sawCode && sawLink)
    XCTAssertEqual(blocks.compactMap(ChatMarkdownStyle.headingLevel), [2])
    XCTAssertEqual(blocks.compactMap(ChatMarkdownStyle.listMarker), ["1.", "2.", "•"])
    XCTAssertEqual(blocks.filter(ChatMarkdownStyle.isCode).count, 1)
    let groups = ChatMarkdown.groups(blocks)
    let table = try XCTUnwrap(groups.first(where: ChatMarkdownStyle.isTable))
    XCTAssertEqual(ChatMarkdown.rows(table).count, 2, "A header row and one body row")
  }

  /// Each part as "marker|text", with "~" for a marker that's only space.
  private func parts(_ source: String) -> [String] {
    ChatMarkdownStyle.parts(ChatMarkdown.blocks(source)).map {
      switch $0 {
      case .table(let rows):
        rows.map { ($0.isHeader ? "# " : "") + $0.cells.map { String($0.characters) }.joined(separator: "/") }.joined(separator: " ")
      case .block(let block, let marker, let continues):
        (marker.map { (continues ? "~" : "") + $0 } ?? "") + "|" + ChatMarkdownStyle.displayedCode(block)
      }
    }
  }

  func testAListItemShowsItsMarkerOnce() {
    XCTAssertEqual(parts("1. Install\n\n   Then restart.\n\n   ```\n   ls\n   ```\n2. Run"),
                   ["1.|Install", "~1.|Then restart.", "~1.|ls", "2.|Run"])
    XCTAssertEqual(parts("1. Out\n   - in\n\n     more in\n\n   more out"),
                   ["1.|Out", "•|in", "~•|more in", "~1.|more out"])
  }

  func testATaskShowsABox() {
    XCTAssertEqual(parts("- [ ] Buy **milk**\n- [x] Pay\n\n  by card\n- [X] Call\n- [link](https://example.com)\n- [ ]"),
                   ["☐|Buy milk", "☑|Pay", "~☑|by card", "☑|Call", "•|link", "•|[ ]"])
    XCTAssertEqual(parts("[ ] not a list"), ["|[ ] not a list"])
    XCTAssertEqual(parts("-     [x] code"), ["•|[x] code"], "Code is left as it is")
  }

  func testATableKeepsItsColumnsAroundEmptyCells() {
    XCTAssertEqual(parts("| |A|B|\n|-|-|-|\n|r1||v|\n|r2|x||"), ["# /A/B r1//v r2/x/"])
  }

  @MainActor
  func testEveryHTMLBlockIsShownOnce() {
    let first = "<details>\nOne", second = "<div>\nSecond, with much more to say about itself than the first one had\n</div>"
    func height(_ source: String) -> CGFloat {
      NSHostingView(rootView: ChatMarkdownView(content: source).frame(width: 200)).fittingSize.height
    }
    // Two blocks as tall as each alone, plus the space between them; the first one twice would be shorter.
    XCTAssertEqual(height(first + "\n\nBetween\n\n" + second),
                   height(first) + height("Between") + height(second) + 2 * ChatMarkdownStyle.blockSpacing, accuracy: 2)
  }

  /// What VoiceOver gets from a reply: headings it can jump between, markers read with their
  /// item, and links it can still reach.
  @MainActor
  func testVoiceOverGetsHeadingsMarkersAndLinks() throws {
    let view = NSHostingView(rootView: ChatMarkdownView(
      content: "## Steps\n\n### See [this](https://example.com)\n\n1. Open [the page](https://example.com)\n\n   Then wait.\n2. Done\n\n```\nls\n```").frame(width: 400))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    view.layoutSubtreeIfNeeded()
    // SwiftUI builds the elements only for an app that VoiceOver has turned accessibility on in.
    let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
    defer {
      NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced)
      window.close()
    }
    var found: [String] = []
    func walk(_ element: Any) {
      // SwiftUI's elements answer these without conforming to NSAccessibilityProtocol.
      func read(_ name: String) -> Any? {
        guard let object = element as? NSObject, object.responds(to: Selector((name))) else { return nil }
        return object.perform(Selector((name)))?.takeUnretainedValue()
      }
      let role = read("accessibilityRole") as? String ?? ""
      let text = read("accessibilityLabel") as? String ?? read("accessibilityValue") as? String ?? ""
      if !text.isEmpty { found.append("\(role): \(text)") }
      (read("accessibilityChildren") as? [Any])?.forEach(walk)
    }
    let end = Date.now + 5
    repeat {
      RunLoop.main.run(until: .now + 0.05)
      found = []
      walk(view)
    } while !found.contains("AXHeading: Steps") && Date.now < end
    XCTAssertTrue(found.contains("AXHeading: Steps"), "\(found)")
    XCTAssertTrue(found.contains("AXStaticText: 1. Open the page"), "\(found)")
    XCTAssertTrue(found.contains("AXHeading: See this"), "\(found)")
    XCTAssertTrue(found.contains("AXLink: this"), "A heading's link keeps its name: \(found)")
    XCTAssertEqual(found.count { $0.hasPrefix("AXLink") }, 2, "\(found)")
    XCTAssertTrue(found.contains("AXStaticText: Then wait."), "\(found)")
    XCTAssertTrue(found.contains("AXStaticText: 2. Done"), "\(found)")
    XCTAssertFalse(found.contains("AXStaticText: 1."), "The marker isn't read twice: \(found)")
  }

  func testTheStepARequestEndedInShowsHowItEnded() {
    func steps(_ phases: AssistantActivity.Phase...) -> [String] {
      var activity = AssistantActivity(id: UUID())
      phases.forEach { activity.apply(.phase($0)) }
      return AssistantActivityView.steps(activity).map { "\($0.glyph) \($0.phase.rawValue)" }
    }
    XCTAssertEqual(steps(.searching), ["✓ analyzing", "◌ searching"])
    XCTAssertEqual(steps(.searching, .completed), ["✓ analyzing", "✓ searching"])
    XCTAssertEqual(steps(.searching, .failed), ["✓ analyzing", "✕ searching"])
    XCTAssertEqual(steps(.searching, .cancelled), ["✓ analyzing", "■ searching"])
    XCTAssertEqual(steps(.failed), ["✕ analyzing"])
    // After a tool call a step comes back, and is still listed once, where it first was.
    XCTAssertEqual(steps(.thinking, .searching, .thinking), ["✓ analyzing", "◌ thinking", "✓ searching"])
    XCTAssertEqual(steps(.thinking, .searching, .thinking, .failed), ["✓ analyzing", "✕ thinking", "✓ searching"])
  }

  func testAFinishedRequestsLineStaysOnlyWithSomethingToSay() {
    func line(_ phases: AssistantActivity.Phase..., used: [AssistantActivity.Phase] = [], sources: [WebSearchSource] = [],
              runsIn: ChatMode? = nil) -> String? {
      var activity = AssistantActivity(id: UUID())
      used.forEach { activity.apply(.used($0)) }
      for phase in phases {
        if phase.isTerminal, !sources.isEmpty { activity.apply(.sourcesSelected(sources)) }
        activity.apply(.phase(phase))
      }
      return activity.showsStatus ? AssistantActivityView.text(activity, runsIn: runsIn) : nil
    }
    XCTAssertNil(line(.thinking, .generating, .completed), "The meta line says the rest")
    XCTAssertNil(line(.searching, .findingPlaces, .checkingWeather, .completed, used: [.searching, .findingPlaces, .checkingWeather],
                      sources: Self.sources), "The sources have their button")
    XCTAssertEqual(line(.searching, .generating, .completed, used: [.searching]), "Searched the web")
    XCTAssertEqual(line(.readingMessages, .awaitingApproval, .generating, .completed, used: [.readingMessages, .awaitingApproval]),
                   "Checked Messages")
    XCTAssertEqual(line(.readingMessages, .searching, .completed, used: [.readingMessages, .readingMessages, .searching], sources: Self.sources),
                   "Checked Messages")
    XCTAssertEqual(line(.findingPlaces, .checkingWeather, .completed, used: [.findingPlaces, .checkingWeather]),
                   "Looked up places, checked the weather")
    XCTAssertNil(line(.readingMessages, .searching, .generating, .completed), "Refused, so nothing was checked")
    XCTAssertEqual(line(.thinking, .failed), "Request failed")
    XCTAssertEqual(line(.thinking, .cancelled), "Stopped")
    XCTAssertEqual(line(.thinking, runsIn: .cloud), "Thinking… · in the cloud")
    XCTAssertEqual(line(.thinking, runsIn: .local), "Thinking… · on this Mac")
    XCTAssertEqual(line(.readingMessages, .completed, used: [.readingMessages], runsIn: .cloud), "Checked Messages")
    XCTAssertEqual(line(.searching, runsIn: .local), "Searching…", "A search leaves this Mac")
    XCTAssertEqual(line(.readingMessages, runsIn: .cloud), "Reading Messages…", "Messages are read here")
    XCTAssertFalse(AssistantActivity.savedSources(Self.sources, messageID: UUID()).showsStatus)
  }

  /// ⇧⌘C and ⌘R do what the buttons under the last reply do.
  @MainActor
  func testTheLastReplyIsCopiedAndRegeneratedFromTheKeyboard() async throws {
    let board = NSPasteboard(name: .init("EnigmaKeyboardCopy-\(UUID())"))
    addTeardownBlock { @MainActor in board.releaseGlobally() }
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self,
                    root: AnyView(fixture.shell().environment(\.enigmaPasteboard, board)))
    func press(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: nil) }
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    press(.copyReplyRequested)
    XCTAssertNil(board.string(forType: .string), "An empty chat has nothing to copy")
    try await send("Explain actors", in: host, fixture)
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("They protect **state**.")
    try await waitForUI("the reply", in: host.view) { host.shows("Reply") }
    press(.copyReplyRequested)
    press(.regenerateReplyRequested)
    XCTAssertNil(board.string(forType: .string), "Not while it's being written")
    fixture.engine.finish()
    try await waitForUI("the finished reply", in: host.view) { host.shows("Copy reply") && fixture.chat.activeRequest == nil }
    XCTAssertEqual(fixture.engine.requestCount, 1, "⌘R did nothing while the reply was written")
    press(.copyReplyRequested)
    try await waitForUI("the check mark on its button", in: host.view) { host.shows("Copied") }
    XCTAssertEqual(board.string(forType: .string), "They protect state.")

    // With the question open in its editor, the key would throw the typed edit away.
    try await waitForControlToSettle("Edit message", in: host.view)
    try await clickTestControl("Edit message", in: host.view)
    try await waitForUI("the editor", in: host.view) { host.shows("Cancel edit") }
    press(.regenerateReplyRequested)
    XCTAssertNil(fixture.chat.activeRequest)
    try await waitForControlToSettle("Cancel edit", in: host.view)
    try await clickTestControl("Cancel edit", in: host.view)
    try await waitForUI("the message as sent", in: host.view) { !host.shows("Cancel edit") }
    press(.regenerateReplyRequested)
    try await waitForUI("the question asked again", in: host.view) { fixture.engine.requestCount == 2 }
    XCTAssertEqual(fixture.chat.messages.filter { $0.role == .user }.map(\.content), ["Explain actors"])
    fixture.engine.finish()
  }

  // MARK: The character in the chat

  @MainActor
  func testAMoveWhoseSlotNeverArrivesHidesTheCharacterAndALateSlotIsTakenAtOnce() async throws {
    let main = Slot(center: CGPoint(x: 200, y: 100), size: 92)
    let reply = Slot(center: CGPoint(x: 60, y: 420), size: 30, movesWithContent: true)
    var time = 10.0
    func frame(_ controller: EnigmaCharacterController, _ slots: [EnigmaCharacterSlotID: Slot]) -> EnigmaCharacterFrame {
      time += 1.0 / 60
      return controller.frame(at: time, slots: slots, targets: [:], reduceMotion: false)
    }

    // With a long grace, a slot that arrives late still gets the fall.
    let patient = EnigmaCharacterController(seed: 5, stalledMoveGrace: .seconds(60))
    patient.move(to: "main")
    XCTAssertFalse(frame(patient, ["main": main]).isEmpty)
    patient.move(to: "reply")
    for _ in 0..<5 {
      XCTAssertFalse(frame(patient, [:]).isEmpty, "It waits where it was for its new slot")
      await Task.yield()
    }
    XCTAssertTrue(patient.isPresent)
    _ = frame(patient, ["reply": reply])
    XCTAssertTrue(patient.model.isFalling, "A slot that arrives within the grace gets the fall")

    // With no grace, a move whose slot never arrives hides the character.
    let stalled = EnigmaCharacterController(seed: 5, stalledMoveGrace: .zero)
    stalled.move(to: "main")
    XCTAssertFalse(frame(stalled, ["main": main]).isEmpty)
    stalled.move(to: "reply")
    XCTAssertFalse(frame(stalled, [:]).isEmpty, "It's still drawn for the frame the slot was missed in")
    try await waitForUI("the character to hide once the grace runs out") {
      _ = frame(stalled, [:])
      return !stalled.isPresent
    }
    XCTAssertEqual(stalled.neededActivity, .paused, "Nothing drawn keeps the timeline running")
    XCTAssertFalse(frame(stalled, ["reply": reply]).isEmpty)
    XCTAssertEqual(stalled.model.position, reply.center, "A late slot is taken at once")
    XCTAssertFalse(stalled.model.isFalling)

    // A newer move gets its own grace rather than inheriting a stale check.
    let moving = EnigmaCharacterController(seed: 5, stalledMoveGrace: .zero)
    moving.move(to: "main")
    _ = frame(moving, ["main": main])
    moving.move(to: "reply")
    _ = frame(moving, [:])
    moving.move(to: "main")
    _ = frame(moving, ["main": main])
    await Task.yield()
    await Task.yield()
    XCTAssertTrue(moving.isPresent, "A move whose slot arrived isn't hidden by the earlier move's check")
  }

  func testASlotThatMovesWithContentCarriesTheCharacterInsteadOfTrailing() {
    for movesWithContent in [true, false] {
      var model = EnigmaCharacterModel(seed: 2)
      let slot = Slot(center: CGPoint(x: 60, y: 400), size: 30, movesWithContent: movesWithContent)
      model.place(at: slot, instantly: true)
      for _ in 0..<10 { model.step(dt: 1.0 / 60) }
      var scrolled = slot
      scrolled.center.y -= 120
      model.updateSlot(scrolled)
      model.step(dt: 1.0 / 60)
      if movesWithContent {
        XCTAssertEqual(model.position.y, scrolled.center.y, accuracy: 0.5, "It scrolls with its reply")
      } else {
        XCTAssertGreaterThan(model.position.y, scrolled.center.y + 60, "Other slots still follow on a spring")
      }
    }
  }

  /// F36: a reply with a weather card dresses the character beside it, until the next message.
  @MainActor
  func testAWeatherCardDressesTheCharacterUntilTheNextMessage() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
        && composerEditor(in: host.view)?.isEditable == true
    }
    try await send("Explain actors", in: host, fixture)
    try await waitForUI("the fall into the reply's slot", in: host.view, timeout: .seconds(4)) {
      character.isPresent && character.model.slot?.size == ConversationTranscript.slotSize && !character.model.isFalling
    }
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("Yes, take one.")
    try await waitForUI("the reply", in: host.view) { character.state == .answering && host.shows("Reply") }
    let request = try XCTUnwrap(fixture.chat.activeRequest?.id)
    let reply = try XCTUnwrap(fixture.chat.messages.last?.id)
    XCTAssertNil(character.costume)
    fixture.chat.addWeatherCards([WeatherCardModel(place: "London", caption: "Now · Tue 3 Nov", code: 61, light: .day,
      content: .now(temperature: 11, feelsLike: 8, high: 12, low: 7, rainChance: 80, wind: 24, hours: []))],
      messageID: reply, requestID: request)
    try await waitForUI("the card and the umbrella", in: host.view) {
      host.shows("Weather card") && character.costume == .umbrella
    }
    fixture.engine.finish()
    try await waitForUI("idle once the reply is done", in: host.view) {
      character.state == .idle && fixture.chat.activeRequest == nil && host.shows("Reply meta")
    }
    XCTAssertEqual(character.costume, .umbrella, "It keeps the umbrella while the card is on the latest reply")
    try await send("And isolation?", in: host, fixture)
    try await waitForUI("the umbrella off for the next reply", in: host.view) { character.costume == nil }
  }

  @MainActor
  func testCharacterFallsIntoTheFirstReplyFollowsTheRequestAndMovesToTheNewestReply() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
        && composerEditor(in: host.view)?.isEditable == true
    }
    let start = character.model.position

    try await send("Explain actors", in: host, fixture)
    let request = try XCTUnwrap(fixture.chat.activity?.id)
    let replySlot = ConversationTranscript.slot(forReply: request)
    try await waitForUI("the move to the first reply's slot", in: host.view) { character.activeSlot == replySlot }
    XCTAssertEqual(character.state, .thinking, "It thinks while the request prepares")
    var sawFall = false
    try await waitForUI("the fall into the reply's slot", in: host.view, timeout: .seconds(4)) {
      sawFall = sawFall || character.model.isFalling
      return character.isPresent && character.model.slot?.size == ConversationTranscript.slotSize
        && !character.model.isFalling && character.model.position.y > start.y + 100
    }
    XCTAssertTrue(sawFall, "It falls from the main page rather than jumping")
    XCTAssertEqual(character.model.slot?.movesWithContent, true)

    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("Actors protect their own state.")
    try await waitForUI("answering while the reply streams", in: host.view) {
      character.state == .answering && host.shows("Reply")
    }
    XCTAssertFalse(host.shows("Reply meta"), "The meta line waits for the reply to finish")
    fixture.engine.finish()
    try await waitForUI("idle once the reply is done", in: host.view) {
      character.state == .idle && fixture.chat.activeRequest == nil && host.shows("Reply meta")
    }
    XCTAssertEqual(character.activeSlot, replySlot)
    XCTAssertFalse(host.shows("Earlier reply mark"))

    try await send("And isolation?", in: host, fixture)
    let second = try XCTUnwrap(fixture.chat.activity?.id)
    try await waitForUI("the move to the newest reply and the mark on the earlier one", in: host.view) {
      character.activeSlot == ConversationTranscript.slot(forReply: second) && host.shows("Earlier reply mark")
    }
    try await waitForUI("the second reply's stream", in: host.view) { fixture.engine.requestCount == 2 }
    fixture.engine.send("Partly")
    fixture.engine.finish(throwing: CloudProviderError.invalidResponse)
    try await waitForUI("the error state when the request fails", in: host.view) {
      character.state == .error && fixture.chat.activeRequest == nil
    }

    fixture.chat.newChat()
    try await waitForUI("the character back on the main page for a new chat", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent && host.shows("Example /screen")
    }
  }

  /// A reply that fails partway keeps its text, and the character steps onto the card under it.
  @MainActor
  func testAFailedReplyShowsItsCardAndTriesAgain() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    try await send("Explain actors", in: host, fixture)
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("They protect")
    fixture.engine.finish(throwing: LocalInferenceError.bridgeFailure("It ran out of memory."))
    try await waitForUI("the card", in: host.view) {
      host.shows("Failure Fixture 8B couldn't answer.") && host.shows("Reply") && host.shows("Choose a model…")
        && fixture.character.activeSlot == MainWindowCharacter.failureSlot && fixture.character.state == .error
    }
    XCTAssertTrue(host.shows("Asking reply mark"), "The outline holds the character's place")
    XCTAssertFalse(host.shows("Route status Fixture 8B couldn't answer."), "Said once")
    try await waitForControlToSettle("Try again", in: host.view)
    try await clickTestControl("Try again", in: host.view)
    try await waitForUI("the question asked again", in: host.view) { fixture.engine.requestCount == 2 }
    fixture.engine.send("They protect state.")
    fixture.engine.finish()
    try await waitForUI("the new reply without the card", in: host.view) {
      fixture.chat.activeRequest == nil && !host.shows("Failure Fixture 8B couldn't answer.") && host.shows("Reply meta")
    }
    XCTAssertEqual(fixture.chat.messages.map(\.content), ["Explain actors", "They protect state."])
  }

  /// The card never sends what was typed since in place of the message that failed.
  @MainActor
  func testTryAgainSendsOnlyTheMessageThatFailed() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.engine.holdPreparation()
    fixture.engine.preparationError = LocalInferenceError.bridgeFailure("It ran out of memory.")
    try await send("Explain actors", in: host, fixture)
    try await waitForUI("the held question", in: host.view) { fixture.engine.isHoldingPreparation }
    fixture.screen.draft = "Something else"
    fixture.engine.releasePreparation()
    try await waitForUI("the card, with the message set aside", in: host.view) {
      host.shows("Failure Fixture 8B couldn't answer.") && host.shows("Restore draft") && !fixture.chat.isBusy
    }
    XCTAssertEqual(fixture.chat.failure?.isDraft, true)
    XCTAssertFalse(host.shows("Try again"))
    XCTAssertEqual(fixture.screen.draft, "Something else")
    try await waitForControlToSettle("Restore draft", in: host.view)
    try await clickTestControl("Restore draft", in: host.view)
    try await waitForUI("the failed message, which can be tried again", in: host.view) {
      fixture.screen.draft == "Explain actors" && host.shows("Try again")
    }
    fixture.engine.preparationError = nil
    try await waitForControlToSettle("Try again", in: host.view)
    try await clickTestControl("Try again", in: host.view)
    try await waitForUI("the question asked again", in: host.view) { fixture.engine.requestCount == 1 }
    XCTAssertEqual(fixture.engine.lastRequest?.messages.last?.content, "Explain actors")
    XCTAssertEqual(fixture.screen.heldDraft?.text, "Something else", "It was never sent, so it isn't lost")
    fixture.engine.send("They protect state.")
    fixture.engine.finish()
    try await waitForUI("the reply", in: host.view) { fixture.chat.activeRequest == nil && host.shows("Copy reply") }

    // ⌘R asks the failed message again or nothing, never the last question that was answered.
    fixture.engine.holdPreparation()
    fixture.engine.preparationError = LocalInferenceError.bridgeFailure("It ran out of memory.")
    try await send("And isolation?", in: host, fixture)
    try await waitForUI("the next held question", in: host.view) { fixture.engine.isHoldingPreparation }
    fixture.screen.draft = "Typed since"
    fixture.engine.releasePreparation()
    try await waitForUI("its card", in: host.view) {
      host.shows("Failure Fixture 8B couldn't answer.") && !fixture.chat.isBusy && fixture.screen.heldDraft?.text == "And isolation?"
    }
    fixture.engine.preparationError = nil
    NotificationCenter.default.post(name: .regenerateReplyRequested, object: nil)
    XCTAssertNil(fixture.chat.activeRequest)
    XCTAssertEqual(fixture.chat.messages.map(\.content), ["Explain actors", "They protect state."])
  }

  /// With no connection, one press answers the question here without leaving Cloud.
  @MainActor
  func testACloudFailureCanBeAnsweredOnThisMac() async throws {
    let credentials = ScreenTestCredentialStore()
    try credentials.setAPIKey("test-key", for: .openAI)
    let fixture = try await Fixture(test: self, cloudProviders: CloudProviderRegistry(credentialStore: credentials,
                                                                                      transport: OfflineTransport()))
    try fixture.credentials.setAPIKey("test-key", for: .openAI)
    fixture.cloud.preferredProvider = .openAI
    fixture.cloud.preferredModelID = "gpt-5.6-luna"
    fixture.start.mode = .cloud
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) {
      composerEditor(in: host.view)?.isEditable == true && host.shows("Route ○ cloud")
    }
    fixture.screen.draft = "Explain actors"
    try await waitForUI("Send", in: host.view) {
      (host.marker("Send message") as? TestControlMarker.Marker)?.isEnabled == true
    }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the card", in: host.view) {
      host.shows("Failure Couldn't reach OpenAI.") && host.shows("Try again") && fixture.character.state == .error
    }
    XCTAssertNotEqual(fixture.character.activeSlot, MainWindowCharacter.failureSlot,
                      "With no text to stand beside, it is already where the reply would be")
    XCTAssertEqual(fixture.chat.failure?.trip, .notReached)
    try await waitForControlToSettle("Answer on this Mac", in: host.view)
    try await clickTestControl("Answer on this Mac", in: host.view)
    try await waitForUI("the local reply", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("They protect state.")
    fixture.engine.finish()
    try await waitForUI("the reply", in: host.view) {
      fixture.chat.activeRequest == nil && host.shows("Reply meta") && !host.shows("Failure Couldn't reach OpenAI.")
    }
    XCTAssertEqual(fixture.chat.messages.map(\.content), ["Explain actors", "They protect state."])
    XCTAssertEqual(fixture.chat.messages.last?.origin?.mode, .local)
    XCTAssertTrue(host.shows("Route ○ cloud"), "The mode stays")
  }

  /// Under Reduce Motion the first send moves the composer, with its message
  /// field and Send, to where a docked chat keeps it, without sliding there.
  /// The character moves between slots without falling, and later sends work.
  @MainActor
  func testUnderReduceMotionTheFirstSendDocksTheComposerAndLaterSendsStillWork() async throws {
    let size = CGSize(width: 1000, height: 660)
    let resting = try await dockedComposerFrames(size: size)

    let fixture = try await Fixture(test: self)
    fixture.reduceMotion = true
    let host = Host(fixture, size: size, test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
        && composerEditor(in: host.view)?.isEditable == true
    }
    func atRest(in slot: EnigmaCharacterSlotID) -> Bool {
      guard character.activeSlot == slot, character.isPresent, let model = character.model.slot,
            model.size == ConversationTranscript.slotSize else { return false }
      return abs(character.model.position.y - model.center.y) < 1
    }
    func composer(_ name: String) -> CGRect? {
      host.marker(name).map { host.view.convert($0.bounds, from: $0) }
    }
    func field() -> CGRect? { composerEditor(in: host.view).map { host.view.convert($0.bounds, from: $0) } }
    func isAt(_ frame: CGRect?, _ place: CGRect) -> Bool {
      guard let frame else { return false }
      return abs(frame.minX - place.minX) < 1 && abs(frame.minY - place.minY) < 1
    }
    func isDocked(_ frame: CGRect?) -> Bool { isAt(frame, resting.send) }
    // Every place Send (or Stop) is seen from the first send on.
    let start = try XCTUnwrap(composer("Send message"))
    var seen: [CGRect] = []
    func observe() {
      if let frame = composer("Stop response") ?? composer("Send message"), seen.last != frame { seen.append(frame) }
    }

    // The first reply streams and finishes while the page changes, as in use.
    var moved = false
    try await send("Explain actors", in: host, fixture)
    let first = ConversationTranscript.slot(forReply: try XCTUnwrap(fixture.chat.activity?.id))
    try await waitForUI("the character in the first reply's slot and the reply's stream", in: host.view) {
      observe()
      moved = moved || character.model.isFalling
      return atRest(in: first) && fixture.engine.requestCount == 1
    }
    fixture.engine.send("Actors protect their own state.")
    try await waitForUI("answering while the reply streams", in: host.view) {
      observe()
      return character.state == .answering && host.shows("Reply")
    }
    fixture.engine.finish()
    try await waitForUI("idle once the reply is done", in: host.view) {
      observe()
      return character.state == .idle && fixture.chat.activeRequest == nil && host.shows("Reply meta")
    }
    XCTAssertFalse(moved, "It moves into the reply without falling")
    // The field and Send are AppKit views placed by SwiftUI: where they are is
    // where a click goes, so they must be where the docked composer is drawn.
    XCTAssertTrue(isDocked(composer("Send message")),
                  "Send is in the docked composer: \(String(describing: composer("Send message"))), not \(resting.send)")
    XCTAssertTrue(isAt(field(), resting.field),
                  "The message field is in the docked composer: \(String(describing: field())), not \(resting.field)")
    XCTAssertEqual(seen.filter { !isAt($0, start) && !isDocked($0) }, [],
                   "The composer goes to the bottom at once instead of sliding: \(seen) from \(start)")

    try await send("And isolation?", in: host, fixture)
    let second = ConversationTranscript.slot(forReply: try XCTUnwrap(fixture.chat.activity?.id))
    try await waitForUI("the second request and the character in its reply's slot", in: host.view) {
      moved = moved || character.model.isFalling
      return fixture.engine.requestCount == 2 && atRest(in: second) && host.shows("Earlier reply mark")
        && !host.shows("Example /screen")
    }
    XCTAssertFalse(moved, "It moves to the newest reply without falling")
    XCTAssertTrue(isDocked(composer("Stop response")), "The composer stays docked")

    // A new chat puts the composer back on the main page, also at once.
    fixture.engine.finish()
    try await waitForUI("the second reply done", in: host.view) { fixture.chat.activeRequest == nil }
    seen = []
    fixture.chat.newChat()
    try await waitForUI("the composer back on the main page (seen at \(seen), start \(start))", in: host.view) {
      observe()
      return isAt(composer("Send message"), start) && host.shows("Example /screen") && composerAcceptsClicks(in: host.view)
    }
    XCTAssertEqual(seen.filter { !isAt($0, start) && !isDocked($0) }, [], "The composer goes back at once: \(seen)")
  }

  /// Where the docked composer's Send button and message field rest under
  /// Reduce Motion, in a chat that was open before the window showed, so the
  /// composer never moved there.
  @MainActor
  private func dockedComposerFrames(size: CGSize) async throws -> (send: CGRect, field: CGRect) {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    fixture.reduceMotion = true
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    let host = Host(fixture, size: size, test: self)
    try await waitForUI("a chat open with its composer docked", in: host.view) {
      host.shows("Send message") && !host.shows("Example /screen") && composerAcceptsClicks(in: host.view)
    }
    let marker = try XCTUnwrap(host.marker("Send message"))
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    let frames = (send: host.view.convert(marker.bounds, from: marker), field: host.view.convert(editor.bounds, from: editor))
    host.window.orderOut(nil)
    XCTAssertGreaterThan(frames.send.midY, size.height / 2, "A docked composer rests in the window's lower half: \(frames)")
    return frames
  }

  @MainActor
  func testTheMainPageShowsTheThinkingStateUntilTheRequestIsAccepted() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    try await send("Hello", in: host, fixture)
    // The reply's slot is in the chat while the request prepares, so the
    // thinking character is on screen rather than hidden.
    try await waitForUI("the thinking character beside the waiting reply", in: host.view) {
      fixture.character.state == .thinking && fixture.character.isPresent
        && fixture.character.model.slot?.size == ConversationTranscript.slotSize && host.shows("Activity")
    }
  }

  @MainActor
  func testOpeningASavedChatFromTheMainPagePutsTheCharacterThereAtOnce() async throws {
    let fixture = try await Fixture(test: self, sessions: [Self.markdownSession()])
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
    }
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    let latest = try XCTUnwrap(ConversationTranscript.latestReplySlot(messages: fixture.chat.messages, activity: nil))
    var fell = false
    try await waitForUI("the character beside the chat's last reply", in: host.view) {
      fell = fell || character.model.isFalling
      return character.activeSlot == latest && character.isPresent
        && character.model.slot?.size == ConversationTranscript.slotSize
    }
    for _ in 0..<20 {
      await Task.yield()
      host.view.layoutSubtreeIfNeeded()
      host.window.displayIfNeeded()
      fell = fell || character.model.isFalling
    }
    XCTAssertFalse(fell, "Only the first send in the open chat falls")
    XCTAssertEqual(try XCTUnwrap(character.model.slot).center.y, character.model.position.y, accuracy: 1)
  }

  // MARK: Parity

  @MainActor
  func testListOpensAtTheBottomFollowsAReplyAndLetsTheReaderScrollAway() async throws {
    var session = ChatSession(title: "Long chat")
    for index in 0..<24 {
      session.append(ChatMessage(role: index.isMultiple(of: 2) ? .user : .assistant,
        content: "Earlier message \(index). " + String(repeating: "A longer reply with wrapping text. ", count: 1 + index % 5)))
    }
    let fixture = try await Fixture(test: self, sessions: [session])
    // F35 CP3: room for the whole long chat, so it isn't summarized (that would use the reply's stream).
    fixture.engine.contextWindow = 32_768
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    func observer() -> ConversationScrollObserver.ObserverView? { Self.scrollObserver(in: host.view) }
    try await waitForUI("the chat open at its end", in: host.view) {
      guard let scroll = observer()?.enclosingScrollView, let document = scroll.documentView else { return false }
      return document.bounds.height > scroll.contentView.bounds.height * 2 && Self.distanceFromBottom(scroll) <= 2
        && !host.shows("Example /screen")
    }

    try await send("Continue", in: host, fixture)
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    let first = String(repeating: "More detail. ", count: 500)
    fixture.engine.send(first)
    let scroll = try XCTUnwrap(observer()?.enclosingScrollView)
    try await waitForUI("the list to follow the reply", in: host.view) {
      fixture.chat.messages.last?.content == first && Self.distanceFromBottom(scroll) <= 2
    }
    // The reply is taller than the chat, so its start has scrolled away: the
    // character stays beside it, just inside the chat's top edge.
    let visible = host.view.convert(scroll.bounds, from: scroll)
    try await waitForUI("the character in view beside the long reply", in: host.view) {
      guard fixture.character.isPresent, let slot = fixture.character.model.slot else { return false }
      let top = host.view.isFlipped ? visible.minY : host.view.bounds.height - visible.maxY
      return slot.center.y > top && slot.center.y < top + 80
    }

    // The reader scrolls up a little: streaming no longer pulls them down.
    let watcher = try XCTUnwrap(observer())
    NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + (scroll.documentView?.isFlipped == false ? 60 : -60)))
    NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    XCTAssertFalse(watcher.followsLatest)
    let reading = scroll.contentView.bounds.minY
    fixture.engine.send(String(repeating: " Additional streamed detail.", count: 40))
    try await waitForUI("the reply to grow", in: host.view) {
      fixture.chat.messages.last?.content.hasSuffix("Additional streamed detail.") == true
    }
    host.view.layoutSubtreeIfNeeded()
    watcher.scrollToBottomIfFollowing()
    XCTAssertEqual(scroll.contentView.bounds.minY, reading, accuracy: 2, "Streaming leaves the reader where they are")
    fixture.engine.finish()
    try await waitForUI("the request to finish", in: host.view) { fixture.chat.activeRequest == nil }
  }

  /// Sending the second and third message in a chat keeps them, and their
  /// replies, in view at the bottom. The chat never grows past its messages
  /// while a new row is laid out, so it never scrolls into empty space below
  /// them; and scrolling up still stops it following.
  @MainActor
  func testSecondAndThirdMessagesStayInViewAtTheBottomWithAndWithoutReduceMotion() async throws {
    for reduceMotion in [false, true] {
      let fixture = try await Fixture(test: self)
      fixture.animates = true
      fixture.reduceMotion = reduceMotion
      let host = Host(fixture, size: CGSize(width: 1000, height: 760), test: self)
      defer { host.window.orderOut(nil) }
      try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
      func observer() -> ConversationScrollObserver.ObserverView? { Self.scrollObserver(in: host.view) }
      // A tall reply, with code and a table, as real replies have.
      let reply = (0..<6).map { "Paragraph \($0) of the answer, with **bold** words and a list:\n\n- one\n- two\n\n" }
        .joined() + "```swift\nlet value = 1\nprint(value)\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nThe end."

      for (index, text) in ["First question", "Second question", "Third question"].enumerated() {
        let scrollBefore = observer()?.enclosingScrollView
        var heights: [CGFloat] = []
        let token = scrollBefore?.documentView.map { document in
          NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document,
                                                 queue: nil) { _ in
            MainActor.assumeIsolated { heights.append(document.bounds.height) }
          }
        }
        defer { token.map(NotificationCenter.default.removeObserver) }
        try await send(text, in: host, fixture)
        try await waitForUI("request \(index + 1)", in: host.view) { fixture.engine.requestCount == index + 1 }
        let scroll = try XCTUnwrap(observer()?.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        try await waitForUI("\(text) in view at the bottom (Reduce Motion \(reduceMotion)); distance \(Self.distanceFromBottom(scroll)), visible \(Self.lastMessageIsVisible(in: scroll)), following \(observer()?.followsLatest == true), document \(document.bounds.height), clip \(scroll.contentView.bounds)", in: host.view) {
          Self.distanceFromBottom(scroll) <= 2 && Self.lastMessageIsVisible(in: scroll)
        }
        for _ in 0..<30 { // Let the rows' enter animations finish.
          try await Task.sleep(for: .milliseconds(10))
          host.view.layoutSubtreeIfNeeded()
        }
        let settled = document.bounds.height
        if index > 0 {
          XCTAssertFalse(heights.isEmpty, "Sending \(text) grows the chat (Reduce Motion \(reduceMotion))")
        }
        XCTAssertLessThanOrEqual(heights.max() ?? 0, settled + 1,
          "Sending \(text) never makes the chat taller than its messages (Reduce Motion \(reduceMotion)): \(heights)")
        XCTAssertLessThanOrEqual(Self.distanceFromBottom(scroll), 2, "\(text) leaves the chat at its end")
        XCTAssertTrue(Self.lastMessageIsVisible(in: scroll), "\(text) is in view")
        XCTAssertTrue(try XCTUnwrap(observer()).followsLatest)

        // The reply streams in below it, and the chat follows.
        fixture.engine.send(reply)
        try await waitForUI("the reply to \(text) followed", in: host.view) {
          fixture.chat.messages.last?.content == reply && Self.distanceFromBottom(scroll) <= 2
            && host.shows("Reply")
        }
        if index < 2 {
          fixture.engine.finish()
          try await waitForUI("the reply to \(text) to finish", in: host.view) {
            fixture.chat.activeRequest == nil && Self.distanceFromBottom(scroll) <= 2
          }
        }
      }

      // Scrolling up while the third reply streams stops the chat following.
      let scroll = try XCTUnwrap(observer()?.enclosingScrollView)
      let watcher = try XCTUnwrap(observer())
      NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY - 120))
      NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
      XCTAssertFalse(watcher.followsLatest)
      let reading = scroll.contentView.bounds.minY
      fixture.engine.send(String(repeating: " More streamed detail.", count: 60))
      try await waitForUI("the third reply to grow", in: host.view) {
        fixture.chat.messages.last?.content.hasSuffix("More streamed detail.") == true
      }
      host.view.layoutSubtreeIfNeeded()
      watcher.scrollToBottomIfFollowing()
      XCTAssertEqual(scroll.contentView.bounds.minY, reading, accuracy: 2, "Streaming leaves the reader where they are")
      XCTAssertGreaterThan(Self.distanceFromBottom(scroll), 2)
      fixture.engine.finish()
      try await waitForUI("the third request to finish", in: host.view) { fixture.chat.activeRequest == nil }
    }
  }

  /// Sending after scrolling up brings the new message back into view, and the
  /// chat follows its reply; scrolling up during the reply still stops that.
  @MainActor
  func testSendingAfterScrollingUpBringsTheMessageIntoViewWithAndWithoutReduceMotion() async throws {
    for reduceMotion in [false, true] {
      var session = ChatSession(title: "Long chat")
      for index in 0..<24 {
        session.append(ChatMessage(role: index.isMultiple(of: 2) ? .user : .assistant,
          content: "Earlier message \(index). " + String(repeating: "A longer reply with wrapping text. ", count: 1 + index % 5)))
      }
      let fixture = try await Fixture(test: self, sessions: [session])
      // F35 CP3: room for the whole long chat, so it isn't summarized.
      fixture.engine.contextWindow = 32_768
      fixture.animates = true
      fixture.reduceMotion = reduceMotion
      let host = Host(fixture, size: CGSize(width: 1000, height: 760), test: self)
      defer { host.window.orderOut(nil) }
      fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
      func observer() -> ConversationScrollObserver.ObserverView? { Self.scrollObserver(in: host.view) }
      try await waitForUI("the chat open at its end", in: host.view) {
        guard let scroll = observer()?.enclosingScrollView, let document = scroll.documentView else { return false }
        return document.bounds.height > scroll.contentView.bounds.height * 2 && Self.distanceFromBottom(scroll) <= 2
          && !host.shows("Example /screen") && composerAcceptsClicks(in: host.view)
      }
      let scroll = try XCTUnwrap(observer()?.enclosingScrollView)
      let watcher = try XCTUnwrap(observer())
      func scrollUp(_ distance: CGFloat) {
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        let flipped = scroll.documentView?.isFlipped != false
        scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + (flipped ? -distance : distance)))
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
      }
      scrollUp(600)
      XCTAssertFalse(watcher.followsLatest)
      XCTAssertGreaterThan(Self.distanceFromBottom(scroll), 500)

      try await send("A new question", in: host, fixture)
      try await waitForUI("the request", in: host.view) { fixture.engine.requestCount == 1 }
      try await waitForUI("the new message in view at the bottom (Reduce Motion \(reduceMotion)); distance \(Self.distanceFromBottom(scroll)), visible \(Self.lastMessageIsVisible(in: scroll)), following \(watcher.followsLatest)", in: host.view) {
        Self.distanceFromBottom(scroll) <= 2 && Self.lastMessageIsVisible(in: scroll) && watcher.followsLatest
      }
      let reply = String(repeating: "A streamed answer. ", count: 300)
      fixture.engine.send(reply)
      try await waitForUI("the reply followed (Reduce Motion \(reduceMotion))", in: host.view) {
        fixture.chat.messages.last?.content == reply && Self.distanceFromBottom(scroll) <= 2
      }

      // Scrolling up during the reply still stops the chat following.
      scrollUp(120)
      XCTAssertFalse(watcher.followsLatest)
      let reading = scroll.contentView.bounds.minY
      fixture.engine.send(String(repeating: " More streamed detail.", count: 60))
      try await waitForUI("the reply to grow", in: host.view) {
        fixture.chat.messages.last?.content.hasSuffix("More streamed detail.") == true
      }
      host.view.layoutSubtreeIfNeeded()
      watcher.scrollToBottomIfFollowing()
      XCTAssertEqual(scroll.contentView.bounds.minY, reading, accuracy: 2, "Streaming leaves the reader where they are")
      XCTAssertGreaterThan(Self.distanceFromBottom(scroll), 2)
      fixture.engine.finish()
      try await waitForUI("the request to finish", in: host.view) { fixture.chat.activeRequest == nil }
    }
  }

  @MainActor
  private static func scrollObserver(in view: NSView) -> ConversationScrollObserver.ObserverView? {
    if let observer = view as? ConversationScrollObserver.ObserverView { return observer }
    return view.subviews.lazy.compactMap { scrollObserver(in: $0) }.first
  }

  @MainActor
  private static func distanceFromBottom(_ scroll: NSScrollView) -> CGFloat {
    guard let document = scroll.documentView else { return .infinity }
    return document.isFlipped ? document.bounds.maxY - scroll.contentView.bounds.maxY
      : scroll.contentView.bounds.minY - document.bounds.minY
  }

  /// Whether the newest of the person's messages is inside the visible chat.
  @MainActor
  private static func lastMessageIsVisible(in scroll: NSScrollView) -> Bool {
    guard let document = scroll.documentView else { return false }
    func markers(_ view: NSView) -> [NSView] {
      (view is TestControlMarker.Marker && view.identifier?.rawValue == "Your message" ? [view] : [])
        + view.subviews.flatMap(markers)
    }
    let frames = markers(document).map { document.convert($0.bounds, from: $0) }
    guard let last = document.isFlipped ? frames.max(by: { $0.minY < $1.minY }) : frames.min(by: { $0.minY < $1.minY })
    else { return false }
    return document.convert(scroll.contentView.bounds, from: scroll.contentView).contains(last)
  }

  @MainActor
  func testEditRevisionCardSitsUnderItsReplyAndReplacesOnlyWhenTheSelectionCanBeReplaced() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let context = ConversationContext(sourceName: "Mail", text: "send report now")
    fixture.chat.startTemporaryChat(context: context)
    try await waitForUI("the selection chat's tag", in: host.view) {
      host.shows("Window tag \(CompactPanelHints.temporaryTag)")
    }
    XCTAssertFalse(host.shows("Remove selected text"), "The window has no selected-text card, even before sending")
    fixture.chat.submit("/edit Make it formal")
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("Here it is, more formal.\n" + SelectionRevisionResponse.opening
      + "{\"operation\":\"replace_selection\",\"text\":\"Please send the report today.\"}" + SelectionRevisionResponse.closing)
    fixture.engine.finish()
    try await waitForUI("the revision card under the reply", in: host.view) {
      fixture.chat.activeRequest == nil && host.shows("Replace text") && host.shows("Reply")
    }
    XCTAssertEqual(fixture.chat.selectionRevisions.values.first?.text, "Please send the report today.")
    // B22: the selection shows as its own bubble above the message it went with, not as a card.
    XCTAssertTrue(host.shows("Sent selection"))
    XCTAssertFalse(host.shows("Remove selected text"))
    try await waitForUI("Replace text clear of the composer", in: host.view) {
      testControlIsUncovered("Replace text", in: host.view)
    }
    try await clickTestControl("Replace text", in: host.view)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(fixture.pastes.texts.isEmpty, "Replace text stays off without a selection to replace, as before")

    // Once the selection's app is remembered, Replace text pastes the revision.
    fixture.selectionContext.remember(context, from: .current)
    try await waitForUI("Replace text on", in: host.view) {
      (host.marker("Replace text") as? TestControlMarker.Marker)?.isEnabled == true
    }
    try await waitForControlToSettle("Replace text", in: host.view)
    try await clickTestControl("Replace text", in: host.view)
    try await waitForUI("the paste", in: host.view) { fixture.pastes.texts == ["Please send the report today."] }
  }

  // MARK: Sizes

  @MainActor
  func testListFitsLongMarkdownCodeTablesAndActivityAtTheMinimumAndDefaultSizes() async throws {
    let fixture = try await Fixture(test: self, sessions: [Self.markdownSession()])
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    for size in [PanelSizeStore.minimumSize, CGSize(width: 1000, height: 660)] {
      host.window.setContentSize(size)
      try await waitForUI("the chat at \(size)", in: host.view) {
        host.shows("Reply") && host.shows("Sources") && host.shows("Send message")
      }
      XCTAssertFalse(host.shows("Activity"), "A saved reply has no steps to show")
      let bounds = host.view.bounds
      for name in ["Reply", "Reply meta", "Sources", "Send message"] {
        guard let marker = host.marker(name) else { continue }
        let frame = host.view.convert(marker.bounds, from: marker)
        XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX + 0.5, "\(name) stays inside the window at \(size): \(frame)")
        XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "\(name) at \(size)")
      }
      let editor = try XCTUnwrap(composerEditor(in: host.view))
      XCTAssertTrue(bounds.contains(host.view.convert(editor.bounds, from: editor)), "The composer fits at \(size)")
    }
    XCTAssertFalse(host.shows("Activity sources"), "Sources start collapsed")
    try await waitForControlToSettle("Sources", in: host.view)
    try await clickTestControl("Sources", in: host.view)
    try await waitForUI("the sources", in: host.view) { host.shows("Activity sources") }
  }

  @MainActor
  func testListRendersSentImagesAndExpandedActivityAtCompactWidth() throws {
    let image = Self.sampleImage()
    var sent = ChatMessage(role: .user, content: "What's on screen?")
    sent.imagePreview = try XCTUnwrap(try ScreenAttachment(image: image).messagePreview)
    sent.attachments = [MessageAttachment(name: "Notes", isDirectory: true)]
    var activity = AssistantActivity(id: UUID())
    activity.apply(.phase(.searching))
    activity.apply(.sourcesSelected(Self.sources))
    activity.apply(.phase(.generating))
    var reply = ChatMessage(role: .assistant, content: "Two windows are open.")
    reply.activity = activity
    for width in [390.0, 680] {
      let view = NSHostingView(rootView: EnigmaMessageList(
        transcript: ConversationTranscript(messages: [sent, reply], activity: activity, isResponding: true),
        scrollRevision: "", activityExpansion: { _ in .constant(true) }) { _ in EmptyView() }
        .frame(width: width, height: 520)
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
        .enigmaTheme(.paper))
      view.frame = NSRect(x: 0, y: 0, width: width, height: 520)
      view.layoutSubtreeIfNeeded()
      let marker = try XCTUnwrap(Host.marker("Your message", in: view))
      XCTAssertLessThanOrEqual(view.convert(marker.bounds, from: marker).maxX, width, "The bubble fits at \(width)")
      XCTAssertNotNil(Host.marker("Activity", in: view))
    }
  }

  // MARK: Rows drawn only when they change

  /// V7-4: every field of the key counts, or a row would stay as it was.
  func testARowsKeyHoldsEverythingItShows() {
    let message = ChatMessage(role: .assistant, content: "Hi")
    func reply(_ content: String = "Hi", latest: Bool = true, running: Bool = false, from: UUID? = nil) -> ConversationTranscript.Row {
      var changed = message
      changed.content = content
      return .reply(.init(id: message.id, message: changed, activity: nil, isLatest: latest, isInProgress: running, regeneratesFrom: from))
    }
    let base = EnigmaMessageRowKey(row: reply())
    XCTAssertEqual(base, EnigmaMessageRowKey(row: reply()))
    let revision = SelectionRevision(id: message.id, contextID: UUID(), text: "New", automatic: false)
    var sent = revision
    sent.status = .sent
    let card = EnigmaMessageRowKey(row: reply(), revision: .init(revision: revision, isDisabled: false))
    let different = [
      EnigmaMessageRowKey(row: reply("Hi there")), EnigmaMessageRowKey(row: reply(latest: false)),
      EnigmaMessageRowKey(row: reply(running: true)), EnigmaMessageRowKey(row: reply(from: UUID())),
      EnigmaMessageRowKey(row: reply(), canRegenerate: true), EnigmaMessageRowKey(row: reply(), regenerates: true),
      EnigmaMessageRowKey(row: reply(), edits: true), EnigmaMessageRowKey(row: reply(), editKeepsActions: true),
      EnigmaMessageRowKey(row: reply(), returnedText: "Back"), EnigmaMessageRowKey(row: reply(), isActivityExpanded: true), card,
      EnigmaMessageRowKey(row: reply(), runsIn: .cloud), EnigmaMessageRowKey(row: reply(), keyboardCopies: 1),
    ]
    for key in different { XCTAssertNotEqual(key, base) }
    XCTAssertNotEqual(card, EnigmaMessageRowKey(row: reply(), revision: .init(revision: revision, isDisabled: true)))
    XCTAssertNotEqual(card, EnigmaMessageRowKey(row: reply(), revision: .init(revision: sent, isDisabled: false)))
  }

  /// A key typed in the composer rebuilds the shell, and with it the list; no reply is drawn again
  /// unless something it shows changed, and then only that one.
  @MainActor
  func testAnUpdateDrawsOnlyTheRowsThatChanged() async throws {
    @MainActor final class Chat: ObservableObject {
      @Published var draft = ""
      @Published var disabled = false
      @Published var messages: [ChatMessage] = [
        ChatMessage(role: .user, content: "One?"), ChatMessage(role: .assistant, content: "First."),
        ChatMessage(role: .user, content: "Two?"), ChatMessage(role: .assistant, content: "Second."),
      ]
      var drawn: [UUID] = []
    }
    struct List: View {
      @ObservedObject var chat: Chat
      var body: some View {
        EnigmaMessageList(transcript: ConversationTranscript(messages: chat.messages, activity: nil, isResponding: false),
                          scrollRevision: chat.draft, activityExpansion: { _ in .constant(false) },
                          revisionState: { message in
                            message.content == "First." ? SelectionRevisionState(
                              revision: SelectionRevision(id: message.id, contextID: message.id, text: "x", automatic: false),
                              isDisabled: chat.disabled) : nil
                          }) { message in
          let _ = chat.drawn.append(message.id)
          EmptyView()
        }
      }
    }
    let chat = Chat()
    let host = CardHost(List(chat: chat), test: self)
    try await waitForUI("the replies", in: host.view) { Set(chat.drawn).count == 2 }
    func settle() async throws {
      host.view.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(60))
      host.view.layoutSubtreeIfNeeded()
    }
    try await settle()
    chat.drawn = []
    for text in ["a", "ab", "abc"] { chat.draft = text; try await settle() }
    XCTAssertEqual(chat.drawn, [], "Typing draws no reply again")
    chat.messages[3].content += " And more."
    try await settle()
    XCTAssertEqual(Set(chat.drawn), [chat.messages[3].id], "Only the reply that grew")
    chat.drawn = []
    chat.disabled = true
    try await settle()
    XCTAssertEqual(Set(chat.drawn), [chat.messages[1].id], "Only the reply with the revision card")
  }

  // MARK: Cards

  @MainActor
  func testRevisionCardEditsAndReplacesThroughTheSameClosures() async throws {
    var replaced = 0
    var updates: [String] = []
    let ready = SelectionRevision(id: UUID(), contextID: UUID(), text: "Hello team,", automatic: false)
    let card = CardHost(SelectionRevisionCard(revision: ready, disabled: false, update: { updates.append($0) },
                                                    replace: { replaced += 1 }), test: self)
    try await clickTestControl("Edit revised text", in: card.view)
    try await waitForUI("the editor", in: card.view) { card.shows("Done editing") }
    try await clickTestControl("Replace text", in: card.view)
    XCTAssertEqual(replaced, 1)
    try await waitForUI("replacing leaves editing", in: card.view) { card.shows("Edit revised text") }
    XCTAssertTrue(updates.isEmpty)

    // ⌘↩ is the same press, and what wasn't sent can be tried again.
    var tried = 0
    var failed = ready
    failed.status = .failed
    let again = CardHost(SelectionRevisionCard(revision: failed, disabled: false, takesKey: true, update: { _ in },
                                               replace: { tried += 1 }), test: self)
    try await waitForUI("Try again", in: again.view) { again.shows("Replace text") }
    try again.pressCommandReturn()
    try await waitForUI("⌘↩ on the card", in: again.view) { tried == 1 }

    // A sent card has nothing left to replace, and a disabled one waits.
    var sent = ready
    sent.status = .sent
    let done = CardHost(SelectionRevisionCard(revision: sent, disabled: false, update: { _ in }, replace: {}), test: self)
    try await waitForUI("the replaced card", in: done.view) { done.shows("Copy revised text") }
    XCTAssertFalse(done.shows("Replace text") || done.shows("Edit revised text"))
    for (disabled, canReplace) in [(true, true), (false, false)] {
      var count = 0
      let blocked = CardHost(SelectionRevisionCard(revision: ready, disabled: disabled, canReplace: canReplace, takesKey: true,
                                                   update: { _ in }, replace: { count += 1 }), test: self)
      try await clickTestControl("Replace text", in: blocked.view)
      try blocked.pressCommandReturn()
      await Task.yield()
      XCTAssertEqual(count, 0)
    }
  }

  @MainActor
  func testRevisionCardCopiesAndComparesWithTheOriginal() async throws {
    let board = NSPasteboard(name: .init(UUID().uuidString))
    defer { board.releaseGlobally() }
    let revision = SelectionRevision(id: UUID(), contextID: UUID(), text: "Please send the report today.", automatic: false)
    let card = CardHost(SelectionRevisionCard(revision: revision, disabled: false, appName: "Mail", original: "send the report now",
                                              update: { _ in }, replace: {}).environment(\.enigmaPasteboard, board), test: self)
    try await clickTestControl("Copy revised text", in: card.view)
    XCTAssertEqual(board.string(forType: .string), "Please send the report today.")
    try await waitForUI("the word Copied", in: card.view) { card.shows("Copied revised text") }
    try await waitForUI("Copy again", in: card.view) { card.shows("Copy revised text") }
    XCTAssertTrue(card.shows("Proposed text"))
    try await clickTestControl("Show original", in: card.view)
    try await waitForUI("the original", in: card.view) { card.shows("Original text") && card.shows("Show edit") }
    try await clickTestControl("Edit revised text", in: card.view)
    try await waitForUI("the edit, not the original", in: card.view) { card.shows("Done editing") && !card.shows("Show edit") }
  }

  /// ⌘↩ replaces from the end of the chat, and only while nothing is typed.
  @MainActor
  func testCommandReturnReplacesOnlyFromAnEmptyDraft() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let context = ConversationContext(sourceName: "Mail", text: "send report now")
    fixture.selectionContext.remember(context, from: .current)
    fixture.chat.startTemporaryChat(context: context)
    // A plain question can be edited; the first message, which carries the selection, can't.
    for (index, question) in ["What is this?", "Is it polite?"].enumerated() {
      fixture.chat.submit(question)
      try await waitForUI("the answer's stream", in: host.view) { fixture.engine.requestCount == index + 1 }
      fixture.engine.send("An answer.")
      fixture.engine.finish()
      try await waitForUI("the answer", in: host.view) { fixture.chat.activeRequest == nil }
    }
    fixture.chat.submit("/edit Make it formal")
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 3 }
    fixture.engine.send("Here it is, more formal.\n" + SelectionRevisionResponse.opening
      + "{\"operation\":\"replace_selection\",\"text\":\"Please send the report today.\"}" + SelectionRevisionResponse.closing)
    fixture.engine.finish()
    func canReplace() -> Bool { (host.marker("Replace text") as? TestControlMarker.Marker)?.isEnabled == true }
    try await waitForUI("the revision card", in: host.view) { fixture.chat.activeRequest == nil && canReplace() }
    fixture.screen.draft = "shorter"
    try await waitForUI("the draft", in: host.view) { composerEditor(in: host.view)?.string == "shorter" }
    try await Task.sleep(for: .milliseconds(100))
    try pressCommandReturn(in: host.window)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.pastes.texts, [], "Something is typed")
    fixture.screen.clearDraft()
    try await waitForUI("the empty field", in: host.view) { composerEditor(in: host.view)?.string == "" }
    // The key belongs to a message being edited.
    try await clickTestControl(EnigmaUserMessage.editLabel, in: host.view)
    try await waitForUI("the message's editor", in: host.view) { host.shows("Cancel edit") }
    try await Task.sleep(for: .milliseconds(100))
    try pressCommandReturn(in: host.window)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.pastes.texts, [], "A message is being edited")
    try await clickTestControl("Cancel edit", in: host.view)
    try await waitForUI("the message again", in: host.view) { !host.shows("Cancel edit") }
    try await Task.sleep(for: .milliseconds(100))
    try pressCommandReturn(in: host.window)
    try await waitForUI("the paste", in: host.view) { fixture.pastes.texts == ["Please send the report today."] }
    try await waitForUI("the replaced card", in: host.view) { !host.shows("Replace text") }
    try pressCommandReturn(in: host.window)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.pastes.texts.count, 1, "Once")
  }

  @MainActor
  func testSendApprovalSendsOnlyOnSendAndDeclinesOnDontSend() async throws {
    let approval = MessagesSendApproval(conversationName: "Family", recipients: [.init(name: "Alice", handle: "+1 555 0100")],
                                        service: "iMessage", text: "Running late", target: .chat("c"))
    for (button, expected) in [("Send", true), ("Don't Send", false)] {
      var answers: [Bool] = []
      let card = CardHost(MessagesSendApprovalCard(approval: approval) { answers.append($0) }, test: self)
      try await clickTestControl(button, in: card.view)
      XCTAssertEqual(answers, [expected], button)
    }

    // Each pane's card names its own settings button.
    let titles: [(MessagesPrivacyPane, String)] = [(.fullDiskAccess, "Open Full Disk Access Settings…"),
      (.automation, "Open Automation Settings…"), (.contacts, "Open Contacts Settings…")]
    for (pane, title) in titles {
      var panes: [MessagesPrivacyPane] = []
      var dismissed = 0
      let issue = CardHost(MessagesIssueCard(issue: MessagesIssue(message: "Allow access.", pane: pane),
                                                   openSettings: { panes.append($0) }, dismiss: { dismissed += 1 }), test: self)
      try await clickTestControl(title, in: issue.view)
      try await clickTestControl("Dismiss", in: issue.view)
      XCTAssertEqual(panes, [pane], title)
      XCTAssertEqual(dismissed, 1, title)
    }
  }

  private static let choice = MessagesRecipientChoice(question: "Which Alex do you mean?", options: [
    .init(id: 4, name: "Alex Kim", detail: "+1 555 0101", lastContact: Date(timeIntervalSinceNow: -90_000)),
    .init(id: 1, name: "Alex Moreno", detail: "alex@example.com", lastContact: Date(timeIntervalSinceNow: -900_000)),
    .init(id: 0, name: "Alex & co", detail: "group · 5 people", lastContact: nil),
  ])

  /// Picking only opens the send card, so the keys answer here too.
  @MainActor
  func testARecipientIsPickedByClickAndByKeys() async throws {
    var answers: [Int?] = []
    func card() -> CardHost { CardHost(MessagesRecipientCard(choice: Self.choice) { answers.append($0) }, test: self) }
    let clicked = card()
    XCTAssertTrue(clicked.shows("Asks Which Alex do you mean?"))
    try await clickTestControl("Recipient Alex Moreno alex@example.com", in: clicked.view)
    try await clickTestControl("None of these", in: clicked.view)
    XCTAssertEqual(answers, [1, nil])
    answers = []
    let typed = card()
    try await waitForUI("the list to take the keys", in: typed.view) {
      try? typed.press("\u{F701}", keyCode: 125)
      try? typed.press("\r", keyCode: 36)
      return !answers.isEmpty
    }
    XCTAssertNotEqual(answers.first, .some(nil))
    try typed.press("\u{1B}", keyCode: 53)
    try await waitForUI("Escape to answer none of these", in: typed.view) { answers.last == .some(nil) }
  }

  /// VoiceOver names whoever Return would pick, from the start.
  @MainActor
  func testTheHighlightedRecipientIsAnnounced() async throws {
    var spoken: [String] = []
    SpokenStatus.onAnnounce = { spoken.append($0) }
    defer { SpokenStatus.onAnnounce = nil }
    let card = CardHost(MessagesRecipientCard(choice: Self.choice) { _ in }, test: self)
    try await waitForUI("the first row", in: card.view) { spoken.last?.hasPrefix("Alex Kim, ") == true }
    XCTAssertTrue(spoken.last?.hasSuffix("1 of 3") == true, spoken.last ?? "")
    try await waitForUI("the last row", in: card.view) {
      try? card.press("\u{F701}", keyCode: 125)
      return spoken.last?.hasSuffix("3 of 3") == true
    }
  }

  /// In a short window the card shows fewer people instead of scrolling as a whole.
  @MainActor
  func testAShortWindowShowsFewerPeopleAndSaysThereAreMore() async throws {
    XCTAssertEqual(MessagesRecipientCard.rows(for: 20, room: .infinity), 6)
    XCTAssertEqual(MessagesRecipientCard.rows(for: 3, room: .infinity), 3)
    XCTAssertEqual(MessagesRecipientCard.rows(for: 20, room: 226), 2)
    let many = MessagesRecipientChoice(question: "Which Sam do you mean?", options: (0..<12).map {
      .init(id: $0, name: "Sam \($0)", detail: "+1 555 01\($0)", lastContact: nil)
    }, more: 5)
    var height: CGFloat = 0
    let card = CardHost(MessagesRecipientCard(choice: many) { _ in }.environment(\.enigmaAccessoriesRoom, 226)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }, test: self)
    try await waitForUI("the sign of more rows", in: card.view) { height > 0 && card.shows("Menu has more rows") }
    XCTAssertLessThan(height, 270)
  }

  @MainActor
  func testAReceiptSaysWhatHappenedAndOffersMessagesWhenItIsNotSure() throws {
    let approval = MessagesSendApproval(conversationName: nil, recipients: [.init(name: "Alex Kim", handle: "+1 555 0101")],
                                        service: "iMessage", text: "Hi", target: .chat("c"))
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let cases: [(MessagesReceipt.Outcome, String, Bool)] = [
      (.sending, "Sending by iMessage…", false),
      (.sent(date), "Sent by iMessage, \(date.formatted(date: .omitted, time: .shortened))", false),
      (.handedOver, "Handed to Messages. It hasn't confirmed the send yet.", true),
      (.uncertain, "This may or may not have been sent. Messages didn't answer in time. Check Messages before sending it again.", true),
      (.failed(isUnreachable: true), "Not sent. Messages couldn't reach Alex Kim over iMessage.", true),
      (.failed(isUnreachable: false), "Not sent. Messages couldn't send it.", true),
      (.declined, "You chose not to send this.", false),
      (.duplicate, "Already tried in this request, so it wasn't sent again.", false),
    ]
    for (outcome, words, offers) in cases {
      let receipt = MessagesReceipt(approval, outcome)
      XCTAssertEqual(MessagesReceiptCard.spoken(receipt), words)
      let card = CardHost(MessagesReceiptCard(receipt: receipt), test: self)
      XCTAssertTrue(card.shows("Receipt \(words)"))
      XCTAssertEqual(card.shows("Open Messages"), offers, words)
    }
  }

  @MainActor
  func testSendApprovalShowsWhatAMessageHides() {
    let shown = MessagesSendApprovalCard.displayText
    XCTAssertEqual(shown("Hi\u{202E}there\u{200B}!"), "Hi\u{FFFD}there\u{FFFD}!")
    XCTAssertEqual(shown("Hi" + String(repeating: "\n", count: 41) + "Send money"), "Hi\n(40 blank lines)\nSend money")
    XCTAssertEqual(shown("One\n\n\nTwo\r\nThree"), "One\n\n\nTwo\nThree")
    // Tag characters spell ASCII without drawing anything.
    let hidden = String(String.UnicodeScalarView("pay".unicodeScalars.map { Unicode.Scalar($0.value + 0xE0000)! }))
    XCTAssertEqual(shown("🏴" + hidden), "🏴\u{FFFD}\u{FFFD}\u{FFFD}")
    XCTAssertEqual(shown("❤\u{FE0F}\u{FE0F}\u{FE0E}"), "❤\u{FE0F}\u{FFFD}\u{FFFD}")
    for plain in ["❤️‍🔥 🏳️‍🌈 🏴󠁧󠁢󠁳󠁣󠁴󠁿 🏴󠁧󠁢󠁷󠁬󠁳󠁿", "👨‍👩‍👧 ❤️ 1️⃣ 🏴󠁧󠁢󠁥󠁮󠁧󠁿", "می‌روم", "col\tcol"] { XCTAssertEqual(shown(plain), plain) }

    func approval(_ name: String?, isGroup: Bool, _ people: Int) -> MessagesSendApproval {
      MessagesSendApproval(conversationName: name, isGroup: isGroup,
        recipients: (1...people).map { .init(name: "Person \($0)", handle: "+1 555 010\($0)") },
        service: "SMS", text: "Hi", target: .chat("c"))
    }
    let ask = MessagesSendApprovalCard.ask
    let one = ask(approval(nil, isGroup: false, 1))
    XCTAssertEqual([one.question, one.subject, one.box?.text, one.place],
                   ["Should I send this to Person 1?", "+1 555 0101", "Hi", "I'd be sending it as you, by SMS."])
    let group = ask(approval("Family\n\u{202E}", isGroup: true, 2))
    XCTAssertEqual([group.question, group.subject], ["Should I send this to 2 people?", "Family \u{FFFD}"])
    XCTAssertNil(ask(approval(nil, isGroup: true, 3)).subject)

    // Everyone in a group is named, or a button shows the rest.
    func listed(_ people: Int, everyone: Bool = false) -> [Int] {
      let people = MessagesSendApprovalCard.listed(approval(nil, isGroup: true, people), everyone: everyone)
      return [people.shown.count, people.more]
    }
    XCTAssertEqual(listed(5), [5, 0], "One left over is named too")
    XCTAssertEqual(listed(7), [4, 3])
    XCTAssertEqual(listed(7, everyone: true), [7, 0])
    XCTAssertEqual(MessagesSendApprovalCard.listed(approval(nil, isGroup: false, 1), everyone: false).shown.count, 0,
                   "The question names them")
  }

  @MainActor
  func testSendApprovalSaysWhenThereIsMoreToRead() async throws {
    for (text, isCut) in [("Running late", false), ((1...30).map { "Line \($0)" }.joined(separator: "\n"), true)] {
      let approval = MessagesSendApproval(conversationName: nil, recipients: [.init(name: "Alice", handle: "+1 555 0100")],
                                          service: "iMessage", text: text, target: .chat("c"))
      let card = CardHost(MessagesSendApprovalCard(approval: approval) { _ in }, test: self)
      try await waitForUI("the card", in: card.view) { card.shows("Send") && card.shows("Scroll to read all") == isCut }
    }
  }

  @MainActor
  func testToolPermissionCardButtonsAnswerInOrder() async throws {
    let request = ToolPermissionRequest(permission: .readChat(chatGUID: "c", name: "Mom"), destination: .anthropic,
                                        session: UUID())
    for (title, expected) in ToolPermissionCard.buttons {
      var answers: [ToolPermissionAnswer] = []
      let card = CardHost(ToolPermissionCard(request: request) { answers.append($0) }, test: self)
      try await clickTestControl(title, in: card.view)
      XCTAssertEqual(answers, [expected], title)
    }
  }

  @MainActor
  func testSendApprovalInTheWindowResolvesTheToolCallAndCancellingDeclines() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let approval = MessagesSendApproval(conversationName: nil, recipients: [.init(name: "Alice", handle: "+1")],
                                        service: "iMessage", text: "On my way", target: .chat("c"))
    let messages = fixture.chat.appleMessages
    let approved = Task { await messages.confirm(approval) }
    try await clickTestControl("Send", in: host.view)
    let sent = await approved.value
    XCTAssertTrue(sent)
    try await waitForUI("the card to close", in: host.view) { !host.shows("Don't Send") }

    let declined = Task { await messages.confirm(approval) }
    try await clickTestControl("Don't Send", in: host.view)
    let notSent = await declined.value
    XCTAssertFalse(notSent)

    let cancelled = Task { await messages.confirm(approval) }
    try await waitForUI("the card", in: host.view) { host.shows("Don't Send") }
    cancelled.cancel()
    let afterCancel = await cancelled.value
    XCTAssertFalse(afterCancel, "Stopping the request declines, as before")
    try await waitForUI("the card to close", in: host.view) { !host.shows("Don't Send") }
  }

  @MainActor
  func testTheCharacterStepsOntoACardThatAsksAndBackToItsReply() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    try await send("Explain actors", in: host, fixture)
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("Actors protect their own state.")
    try await waitForUI("the character beside the reply", in: host.view, timeout: .seconds(4)) {
      host.shows("Reply") && character.isPresent && !character.model.isFalling
        && character.model.slot?.size == ConversationTranscript.slotSize
    }
    let replySlot = character.activeSlot
    XCTAssertFalse(host.shows("Asking reply mark"))

    let permissions = fixture.chat.toolPermissions
    let asked = Task {
      await permissions.authorize(.readChat(chatGUID: "c", name: "Mom"), destination: .thisMac, session: UUID())
    }
    var fell = false
    try await waitForUI("the character on the card", in: host.view) {
      fell = fell || character.model.isFalling
      return character.activeSlot == MainWindowCharacter.askSlot && character.state == .asking
        && character.isPresent && host.shows("Asking reply mark") && host.shows("Don't allow")
    }
    XCTAssertEqual(character.model.slot?.size, EnigmaLedgeShape.slotSize)
    try await clickTestControl("Don't allow", in: host.view)
    let allowed = await asked.value
    XCTAssertFalse(allowed)
    try await waitForUI("the character back beside the reply", in: host.view) {
      fell = fell || character.model.isFalling
      return character.activeSlot == replySlot && character.state == .answering && !host.shows("Asking reply mark")
    }
    XCTAssertFalse(fell, "It glides to a question and back, with no hop")
    fixture.engine.finish()
  }

  /// The panel takes Escape before SwiftUI does, so a card has to tell it.
  @MainActor
  func testEscapeGivesTheSafeAnswerBeforeHidingThePanel() async throws {
    let fixture = try await Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults), contentView: view,
                                              reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    func shows(_ name: String) -> Bool { Host.marker(name, in: view) != nil }
    func escape() throws {
      NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false, keyCode: 53)))
    }
    try await waitForUI("the composer", in: view) { composerEditor(in: view)?.isEditable == true }
    // Once with the keyboard in the field, and once with it nowhere.
    for focus in [composerEditor(in: view), nil] {
      let asked = Task {
        await fixture.chat.toolPermissions.authorize(.readChat(chatGUID: "c", name: "Mom"), destination: .thisMac, session: UUID())
      }
      try await waitForUI("the card", in: view) { shows("Don't allow") }
      XCTAssertTrue(window.makeFirstResponder(focus))
      try escape()
      XCTAssertTrue(controller.isVisible, "Escape answers the card")
      let allowed = await asked.value
      XCTAssertFalse(allowed)
      try await waitForUI("the card to close", in: view) { !shows("Don't allow") }
    }
    // The field is held while this one asks.
    fixture.screen.draft = "/messages what did Sam say"
    fixture.chat.appleMessages.requestDisclosure(for: .openAI, prompt: "what did Sam say")
    try await waitForUI("the first-use card", in: view) { shows("Continue") && composerEditor(in: view)?.isEditable == false }
    try escape()
    XCTAssertTrue(controller.isVisible)
    try await waitForUI("the card to close", in: view) { !shows("Continue") }
    XCTAssertFalse(fixture.chat.appleMessages.hasDisclosed(.openAI))
    XCTAssertEqual(fixture.screen.draft, "/messages what did Sam say")
    try escape()
    XCTAssertFalse(controller.isVisible, "With nothing open, Escape hides the panel")
  }

  /// Send opens the card, nothing gets past it, and Continue sends what it asked about, once.
  @MainActor
  func testSendingAsksAboutMessagesFirstAndContinueSendsOnce() async throws {
    // Each send first checks that Messages can be read. Here it can't, so nothing is asked of OpenAI.
    let sends = OSAllocatedUnfairLock(initialState: 0)
    let fixture = try await Fixture(test: self, messagesAccess: {
      sends.withLock { $0 += 1 }
      throw MessagesError.fullDiskAccessRequired
    })
    fixture.cloud.preferredProvider = .openAI
    fixture.cloud.chooseModel("an-unreviewed-model")
    try fixture.credentials.setAPIKey("test-key", for: .openAI)
    fixture.start.mode = .cloud
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let messages = fixture.chat.appleMessages
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "/messages what did Sam say"
    try await waitForUI("the draft", in: host.view) { composerEditor(in: host.view)?.string == "/messages what did Sam say" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the card", in: host.view) { host.shows("Continue") && messages.cloudDisclosure == .openAI }
    XCTAssertNil(fixture.chat.activeRequest)
    XCTAssertEqual(fixture.screen.draft, "/messages what did Sam say")
    // Return, as the field would send it.
    _ = composerEditor(in: host.view)?.submit?()
    XCTAssertEqual(sends.withLock { $0 }, 0, "Return sends nothing past the question")
    XCTAssertEqual(messages.cloudDisclosure, .openAI)
    try await clickTestControl("Continue", in: host.view)
    try await waitForUI("the question sent", in: host.view) { sends.withLock { $0 } == 1 && messages.issue != nil }
    XCTAssertTrue(messages.hasDisclosed(.openAI))
    try await waitForUI("the card to close", in: host.view) { !host.shows("Continue") }
    XCTAssertEqual(sends.withLock { $0 }, 1)
  }

  @MainActor
  func testTheFirstUseOfMessagesAsksOnACardAndTheDraftWaits() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let messages = fixture.chat.appleMessages
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "/messages what did Sam say"
    func ask() async throws {
      messages.requestDisclosure(for: .openAI, prompt: "what did Sam say")
      try await waitForUI("the card, with the draft held", in: host.view) {
        host.shows("Continue") && composerEditor(in: host.view)?.isEditable == false
      }
    }
    try await ask()
    try await clickTestControl("Cancel", in: host.view)
    try await waitForUI("the card to close", in: host.view) {
      !host.shows("Continue") && composerEditor(in: host.view)?.isEditable == true
    }
    XCTAssertFalse(messages.hasDisclosed(.openAI))
    XCTAssertEqual(fixture.screen.draft, "/messages what did Sam say", "Cancel sends nothing and keeps the draft")

    try await ask()
    fixture.screen.clearDraft()
    try await waitForUI("the question withdrawn with its draft", in: host.view) { messages.cloudDisclosure == nil }

    fixture.screen.draft = "/messages what did Sam say"
    try await ask()
    fixture.chat.submit("Something else")
    try await waitForUI("the question withdrawn", in: host.view) { messages.cloudDisclosure == nil }
    XCTAssertFalse(messages.hasDisclosed(.openAI), "Another request going first is no answer")
  }

  @MainActor
  func testToolPermissionInTheWindowResolvesTheToolCallAndCancellingDenies() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let permissions = fixture.chat.toolPermissions
    let mom = ToolPermission.readChat(chatGUID: "c", name: "Mom")
    func ask(_ session: UUID) -> Task<Bool, Never> {
      Task { await permissions.authorize(mom, destination: .thisMac, session: session) }
    }
    let conversation = UUID()
    let allowed = ask(conversation)
    try await clickTestControl("For this conversation", in: host.view)
    let wasAllowed = await allowed.value
    XCTAssertTrue(wasAllowed)
    XCTAssertTrue(permissions.store.isGranted(mom, destination: .thisMac, session: conversation))
    XCTAssertTrue(permissions.store.alwaysGrants.isEmpty, "The click answered exactly what it says")
    try await waitForUI("the card to close", in: host.view) { !host.shows("Don't allow") }

    let declined = ask(UUID())
    try await clickTestControl("Don't allow", in: host.view)
    let wasDeclined = await declined.value
    XCTAssertFalse(wasDeclined)

    let always = ask(UUID())
    try await clickTestControl("Always", in: host.view)
    let wasAlways = await always.value
    XCTAssertTrue(wasAlways)
    XCTAssertEqual(permissions.store.alwaysGrants.count, 1)
    permissions.store.remove(try XCTUnwrap(permissions.store.alwaysGrants.first))

    let cancelled = ask(UUID())
    try await waitForUI("the card", in: host.view) { host.shows("Don't allow") }
    cancelled.cancel()
    let afterCancel = await cancelled.value
    XCTAssertFalse(afterCancel, "Stopping the request answers Don't allow")
    try await waitForUI("the card to close", in: host.view) { !host.shows("Don't allow") }
  }

  @MainActor
  func testScreenCardsCallTheSameActions() async throws {
    let attachment = try ScreenAttachment(image: Self.sampleImage(), source: .fullDesktop)
    var calls: [String] = []
    let card = CardHost(ScreenAttachmentCard(attachment: attachment, place: .init(staysHere: false, text: "goes to ChatGPT when you send"), isBusy: false,
      remove: { calls.append("remove") }, retake: { calls.append("retake") }), test: self)
    try await clickTestControl("Retake", in: card.view)
    try await clickTestControl("Remove", in: card.view)
    let busy = CardHost(ScreenAttachmentCard(attachment: attachment, place: .init(staysHere: false, text: "goes to ChatGPT when you send"), isBusy: true,
      remove: { calls.append("busy remove") }, retake: { calls.append("busy retake") }), test: self)
    try await clickTestControl("Remove", in: busy.view)

    let consent = ScreenUploadConsent(attachment: attachment, provider: .anthropic)
    let sheet = CardHost(ScreenUploadConsentView(consent: consent, allow: { calls.append("allow") },
                                                       decline: { calls.append("decline") }), test: self)
    try await clickTestControl("Keep Screenshots Local", in: sheet.view)
    try await clickTestControl("Allow & Send", in: sheet.view)

    let off = CardHost(ScreenUploadsOffCard(recipient: "ChatGPT", review: { calls.append("review") }, openSettings: { calls.append("settings") }),
                       test: self)
    try await clickTestControl("Review permission…", in: off.view)
    try await clickTestControl("Screen Settings", in: off.view)
    let error = CardHost(ScreenErrorCard(error: "Screen Recording is off.", permission: .permissionDenied) {
      calls.append("recording")
    } reopen: {}, test: self)
    try await clickTestControl("Open Screen Recording Settings…", in: error.view)
    // On already: only reopening helps.
    let reopen = CardHost(ScreenErrorCard(error: "Reopen it.", permission: .restartRequired) { calls.append("wrong") } reopen: {
      calls.append("reopen")
    }, test: self)
    try await clickTestControl("Reopen Enigma", in: reopen.view)
    XCTAssertEqual(calls, ["retake", "remove", "decline", "allow", "review", "settings", "recording", "reopen"])
  }

  @MainActor
  func testSelectionCardsCallTheSameActions() async throws {
    var calls: [String] = []
    let context = ConversationContext(sourceName: "Notes", text: "Could you please send the report today?")
    let card = CardHost(EnigmaCompactSelectionLine(contexts: [context]) { _ in calls.append("remove") }, test: self)
    try await clickTestControl("Remove selection", in: card.view)
    let busy = CardHost(EnigmaCompactSelectionLine(contexts: [context], isBusy: true) { _ in calls.append("busy") }, test: self)
    try await clickTestControl("Remove selection", in: busy.view)
    let access = CardHost(AccessibilityNeededCard(appName: "Enigma") { calls.append("settings") }, test: self)
    try await clickTestControl("Open Accessibility Settings…", in: access.view)
    XCTAssertEqual(calls, ["remove", "settings"])
  }

  /// F27: a local model that can't change files says so, and Switch to Cloud goes through the Codex consent.
  @MainActor
  func testReadOnlyCardNamesTheSmallModelAndOffersCloud() async throws {
    let (files, _) = try await Self.changedFiles(test: self)
    var codex = 0
    let card = CardHost(FileAttachmentCard(files: files, access: .readOnly, isCloud: false, isBusy: false,
                                           blockedModelName: "Qwen3.5 4B") { codex += 1 }, test: self)
    XCTAssertFalse(card.shows("Use Codex"))
    XCTAssertTrue(card.shows("Read only reason"))
    try await clickTestControl("Switch to Cloud", in: card.view)
    XCTAssertEqual(codex, 1)
  }

  @MainActor
  func testFileCardsRemoveReviewUndoAndOfferCodex() async throws {
    let (files, root) = try await Self.changedFiles(test: self)
    var codex = 0
    let card = CardHost(VStack(spacing: 8) {
      FileAttachmentCard(files: files, access: .readOnly, isCloud: true, isBusy: false) { codex += 1 }
      FileChangeSummary(files: files, isBusy: false)
    }, test: self)
    try await clickTestControl("Use Codex", in: card.view)
    XCTAssertEqual(codex, 1)
    let marker = { Host.marker($0, in: card.view) }
    XCTAssertNotNil(marker("Place stays on this Mac"), "Nothing goes without Codex")
    try await clickTestControl("Review file changes", in: card.view)
    try await waitForUI("the review", in: card.view) { files.review != nil }
    XCTAssertEqual(files.review?.id, files.visibleChanges.first?.id)
    try await clickTestControl("Undo file changes", in: card.view)
    try await waitForUI("the undo", in: card.view) { files.changes.isEmpty && !files.isWorking }
    XCTAssertEqual(try String(contentsOf: root.appending(path: "Project/hello.txt"), encoding: .utf8), "Hello")
    try await clickTestControl("Remove Project", in: card.view)
    try await waitForUI("the folder removed", in: card.view) { files.selection == nil }
  }

  @MainActor
  func testFileReviewSheetUndoesOrClosesWithoutChangingFiles() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let file = fixture.root.appending(path: "Project/hello.txt")
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    for undo in [false, true] {
      await fixture.files.activate(from: .menu)
      let tools = try fixture.files.begin(access: .readWrite)
      try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated")])
      await fixture.files.finish(workspace: tools.workspace)
      try await clickTestControl("Review file changes", in: host.view)
      try await waitForUI("the review sheet", in: host.view) { host.window.attachedSheet != nil }
      let sheet = try XCTUnwrap(host.window.attachedSheet?.contentView)
      try await waitForUI("its controls", in: sheet) { Host.marker("Undo Changes", in: sheet) != nil }
      try await clickTestControl(undo ? "Undo Changes" : "Done reviewing", in: sheet)
      if undo {
        try await waitForUI("the files restored", in: host.view) { fixture.files.changes.isEmpty && !fixture.files.isWorking }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Hello")
        XCTAssertNil(fixture.files.review, "An undone change set closes its review, as before")
      } else {
        try await waitForUI("the sheet closed", in: host.view) { host.window.attachedSheet == nil }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Updated", "Done changes nothing")
        XCTAssertEqual(fixture.files.changes.count, 1)
        await fixture.files.undo(try XCTUnwrap(fixture.files.changes.first))
      }
      try await waitForUI("no sheet", in: host.view) { host.window.attachedSheet == nil }
    }
  }

  @MainActor
  func testReviewFromTheChatSaysWhyAnUndoFailed() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    await fixture.files.activate(from: .menu)
    let tools = try fixture.files.begin(access: .readWrite, isTemporary: true)
    try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated")])
    await fixture.files.finish(workspace: tools.workspace)
    try await waitForUI("when Undo ends", in: host.view) { host.shows("Undo ends with this chat") }
    try Data("Edited since".utf8).write(to: fixture.root.appending(path: "Project/hello.txt"))
    try await clickTestControl("Review file changes", in: host.view)
    try await waitForUI("the review sheet", in: host.view) { host.window.attachedSheet != nil }
    let sheet = try XCTUnwrap(host.window.attachedSheet?.contentView)
    try await waitForUI("its controls", in: sheet) { Host.marker("Undo Changes", in: sheet) != nil }
    XCTAssertNil(Host.marker("Delete Copies", in: sheet), "Only in Settings")
    try await clickTestControl("Undo Changes", in: sheet)
    try await waitForUI("the reason", in: sheet) {
      fixture.files.error.map { Host.marker($0, in: sheet) != nil } == true && !fixture.files.isWorking
    }
    try await clickTestControl("Done reviewing", in: sheet)
    try await waitForUI("no sheet", in: host.view) { host.window.attachedSheet == nil }
  }

  @MainActor
  func testRecoverySheetClosesOnDoneAndAfterAnUndoAndShowsAFailedUndo() async throws {
    func open(_ row: CardHost, _ files: FileModeCoordinator) async throws -> NSView {
      let change = try XCTUnwrap(files.changes.first)
      try await clickTestControl("Review saved file changes", in: row.view)
      try await clickTestControl("Menu item \(change.selection.displayName) · \(change.count) files", in: row.view)
      try await waitForUI("the review sheet", in: row.view) { row.window.attachedSheet != nil }
      let sheet = try XCTUnwrap(row.window.attachedSheet?.contentView)
      try await waitForUI("its controls", in: sheet) { Host.marker("Undo Changes", in: sheet) != nil }
      return sheet
    }

    // Done closes the sheet and leaves the change set alone; Undo closes it once the set is gone.
    let (files, root) = try await Self.changedFiles(test: self)
    let row = CardHost(FileRecoveryRow(files: files), test: self)
    try await clickTestControl("Done reviewing", in: try await open(row, files))
    try await waitForUI("the sheet closed by Done", in: row.view) { row.window.attachedSheet == nil }
    XCTAssertEqual(files.changes.count, 1)
    try await clickTestControl("Undo Changes", in: try await open(row, files))
    try await waitForUI("the sheet closed after Undo", in: row.view) {
      row.window.attachedSheet == nil && files.changes.isEmpty && !files.isWorking
    }
    XCTAssertEqual(try String(contentsOf: root.appending(path: "Project/hello.txt"), encoding: .utf8), "Hello")

    // An undo that fails keeps the sheet open and says why under it.
    let (failing, failingRoot) = try await Self.changedFiles(test: self)
    try FileManager.default.removeItem(at: failingRoot.appending(path: "Project"))
    let failingRow = CardHost(FileRecoveryRow(files: failing), test: self)
    let sheet = try await open(failingRow, failing)
    XCTAssertNotNil(Host.marker("Delete Copies", in: sheet))
    XCTAssertNotNil(Host.marker("Delete all saved file changes", in: failingRow.view))
    try await clickTestControl("Undo Changes", in: sheet)
    try await waitForUI("the undo error", in: sheet) {
      guard let error = failing.error, !failing.isWorking else { return false }
      return Host.marker(error, in: sheet) != nil
    }
    XCTAssertNotNil(failingRow.window.attachedSheet, "The change set is still there to review")
    XCTAssertEqual(failing.changes.count, 1)
    try await clickTestControl("Done reviewing", in: sheet)
    try await waitForUI("the sheet closed", in: failingRow.view) { failingRow.window.attachedSheet == nil }
  }

  // MARK: Screenshots

  @MainActor
  func testScreenshots() async throws {
    let folder = try EnigmaSnapshot.directory()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let fixture = try await Fixture(test: self, sessions: [Self.markdownSession()])
    let size = CGSize(width: 1000, height: 660)
    let host = Host(fixture, size: size, test: self)
    let character = fixture.character
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    // As when the panel opens: the message field takes focus.
    NotificationCenter.default.post(name: .panelPresented, object: nil)
    let latest = try XCTUnwrap(ConversationTranscript.latestReplySlot(messages: fixture.chat.messages, activity: nil))
    try await snapshot("conversation", host, fixture) {
      host.shows("Reply meta") && character.activeSlot == latest && character.isPresent && !character.model.isFalling
    }
    try await waitForControlToSettle("Sources", in: host.view)
    try await clickTestControl("Sources", in: host.view)
    try await snapshot("activity-sources", host, fixture) { host.shows("Activity sources") }

    fixture.chat.newChat()
    try await waitForUI("the main page", in: host.view) { host.shows("Example /screen") }
    try await send("Why does my test read the capture size too early?", in: host, fixture)
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("The test reads `capture.size` before layout finishes, so it sees **zero**. ")
    fixture.engine.send("Wait for the first layout pass, then read it")
    try await snapshot("reply-streaming", host, fixture) {
      character.state == .answering && character.isPresent && !character.model.isFalling
    }
    fixture.engine.finish(throwing: LocalInferenceError.bridgeFailure("It ran out of memory."))
    try await snapshot("error", host, fixture) { character.state == .error && fixture.chat.activeRequest == nil }
    try await failureSnapshot(folder)

    let approval = MessagesSendApproval(conversationName: nil, recipients: [.init(name: "Alice Chen", handle: "+1 555 0100")],
                                        service: "iMessage", text: "Running ten minutes late, start without me.",
                                        target: .chat("c"))
    let messages = fixture.chat.appleMessages
    let pending = Task { await messages.confirm(approval) }
    try await snapshot("approval-in-chat", host, fixture) { host.shows("Don't Send") }
    messages.answer(false)
    _ = await pending.value

    let attachment = try ScreenAttachment(image: Self.sampleImage(), source: .fullDesktop)
    let (files, _) = try await Self.changedFiles(test: self)
    let revision = SelectionRevision(id: UUID(), contextID: UUID(),
      text: "We're moving launch to the 24th so the migration guide ships with it.", automatic: false)
    try EnigmaSnapshot.save("cards-selection-and-messages", size: CGSize(width: 600, height: 640)) {
      VStack(alignment: .leading, spacing: 12) {
        SelectionRevisionCard(revision: revision, disabled: false, appName: "Mail",
          original: "We're moving launch to the 24th so the guide ships too.", takesKey: true, update: { _ in }, replace: {})
        AccessibilityNeededCard(appName: "Enigma") {}
        MessagesSendApprovalCard(approval: approval) { _ in }
        MessagesIssueCard(issue: MessagesIssue(message: "Enigma needs Full Disk Access to read Messages.",
                                                     pane: .fullDiskAccess), openSettings: { _ in }, dismiss: {})
      }
      .padding(24)
      .frame(width: 600, alignment: .topLeading)
    }
    let alike = (0..<9).map { MessagesRecipientChoice.Option(id: $0, name: "Christopher Andersson-Lindqvist ❤️",
      detail: $0 == 1 ? "christopher.andersson@example.com" : "+1 555 010\($0)", lastContact: .now.addingTimeInterval(-90_000)) }
    try EnigmaSnapshot.save("cards-messages-narrow", size: CGSize(width: 450, height: 400)) {
      MessagesRecipientCard(choice: .init(question: "Which Christopher do you mean?", options: alike, more: 3), takesFocus: false) { _ in }
        .padding(24)
        .frame(width: 450, alignment: .topLeading)
    }
    try EnigmaSnapshot.save("cards-messages", size: CGSize(width: 600, height: 800)) {
      VStack(alignment: .leading, spacing: 12) {
        MessagesRecipientCard(choice: Self.choice, takesFocus: false) { _ in }
        ForEach(Array([MessagesReceipt.Outcome.sent(.now), .handedOver, .uncertain, .failed(isUnreachable: true), .declined].enumerated()),
                id: \.offset) { MessagesReceiptCard(receipt: MessagesReceipt(approval, $1)) }
      }
      .padding(24)
      .frame(width: 600, alignment: .topLeading)
    }
    try EnigmaSnapshot.save("cards-screen-and-files", size: CGSize(width: 600, height: 900)) {
      VStack(alignment: .trailing, spacing: 12) {
        ScreenAttachmentCard(attachment: attachment, place: .init(staysHere: false, text: "goes to ChatGPT when you send"), isBusy: false, remove: {}, retake: {})
        ScreenUploadsOffCard(recipient: "ChatGPT", review: {}, openSettings: {})
        ScreenErrorCard(error: ScreenCaptureError.permissionDenied.localizedDescription, permission: .permissionDenied) {} reopen: {}
        FileAttachmentCard(files: files, access: .readWrite, isCloud: false, isBusy: false) {}
        FileAttachmentCard(files: files, access: .readWrite, isCloud: true, isBusy: false) {}
        FileChangeSummary(files: files, isBusy: false)
        TourInvite { _ in }
        PermissionsAgainCard(permissions: [.accessibility, .screenRecording], openPermissions: {}, dismiss: {})
        ModelDownloadLine(name: "Fixture 8B", progress: ModelDownloadProgress(receivedByteCount: 2_107_000_000,
                                                                             expectedByteCount: 4_900_000_000)) {}
      }
      .padding(24)
      .frame(width: 600, alignment: .topLeading)
    }
    try EnigmaSnapshot.save("screen-consent", size: CGSize(width: ScreenUploadConsentView.width, height: 520)) {
      ScreenUploadConsentView(consent: ScreenUploadConsent(attachment: attachment, provider: .anthropic),
                                    allow: {}, decline: {})
    }
    try EnigmaSnapshot.save("card-tool-permission", size: CGSize(width: 600, height: 1180)) {
      VStack(alignment: .trailing, spacing: 12) {
        ToolPermissionCard(request: ToolPermissionRequest(permission: .readChat(chatGUID: "c", name: "Mom",
                                                                                participants: ["+1 555 0100"]),
                                                          destination: .anthropic, session: UUID()), slot: "ask") { _ in }
        MessagesFirstUseCard(provider: .chatGPT, slot: "ask") { _ in }
        CodexFilesCard(files: ["Project", "notes.md"], slot: "ask") { _ in }
        FileConfirmationCard(confirmation: .delete(path: "Project/old-notes.md")) { _ in }
        ToolPermissionCard(request: ToolPermissionRequest(permission: .searchChats(query: "rent"),
                                                          destination: .thisMac, session: UUID()),
                           localModel: "Qwen3 8B", slot: "ask") { _ in }
          .frame(width: 316)
        ToolPermissionCard(request: ToolPermissionRequest(permission: .readChat(chatGUID: "c", name: "Mom"),
                                                          destination: .anthropic, session: UUID())) { _ in }
        ToolPermissionCard(request: ToolPermissionRequest(permission: .searchAfterMessages(query: "pizza near Union Square"),
                                                          destination: .thisMac, session: UUID())) { _ in }
      }
      .padding(24)
      .frame(width: 600, alignment: .topLeading)
    }
    let id = try XCTUnwrap(files.visibleChanges.first?.id)
    let loaded = await files.load(id)
    let change = try XCTUnwrap(loaded)
    try EnigmaSnapshot.save("file-review", size: FileChangesReview.size) {
      FileChangesReview(changeSet: change, undo: {})
    }

    var sent = ChatMessage(role: .user, content: "What's on screen?")
    sent.imagePreview = try XCTUnwrap(attachment.messagePreview)
    var answer = ChatMessage(role: .assistant, content: "Two windows are open: Xcode, with a failing test, and Safari.")
    answer.origin = ReplyOrigin(mode: .local, providerID: "local", modelName: "Qwen3 VL 8B")
    try EnigmaSnapshot.save("sent-image", size: CGSize(width: 600, height: 300)) {
      EnigmaMessageList(transcript: ConversationTranscript(messages: [sent, answer], activity: nil, isResponding: false),
                        scrollRevision: "", activityExpansion: { _ in .constant(false) }) { _ in EmptyView() }
    }
  }

  // MARK: Helpers

  private struct NotAReply: Error {}

  private func reply(_ row: ConversationTranscript.Row, file: StaticString = #filePath,
                     line: UInt = #line) throws -> ConversationTranscript.Reply {
    guard case .reply(let reply) = row else {
      XCTFail("Expected a reply", file: file, line: line)
      throw NotAReply()
    }
    return reply
  }

  @MainActor
  private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(descendants)
  }

  /// Types `text` into the real composer and clicks Send.
  @MainActor
  private func send(_ text: String, in host: Host, _ fixture: Fixture) async throws {
    try await waitForUI("an idle composer", in: host.view) {
      composerEditor(in: host.view)?.isEditable == true && !fixture.chat.isBusy
    }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    try await waitForUI("the draft", in: host.view) { fixture.screen.draft == text }
    try await waitForUI("Send ready", in: host.view) {
      (host.marker("Send message") as? TestControlMarker.Marker)?.isEnabled == true && testControlIsUncovered("Send message", in: host.view)
    }
    try await waitForControlToSettle("Send message", in: host.view)
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the request (state \(fixture.chat.state), draft \"\(fixture.screen.draft)\")", in: host.view) {
      fixture.chat.activeRequest != nil
    }
  }

  /// Each kind of failure's card, at the reply's width and narrow.
  @MainActor
  private func failureSnapshot(_ folder: URL) async throws {
    func on(_ provider: CloudProviderID, hasText: Bool = false) -> ReplyFailure.Context {
      .init(route: Route(mode: .cloud, providerID: provider.rawValue, modelID: "m", usesNetwork: true), hasText: hasText)
    }
    let failures = [
      ReplyFailure(CloudProviderError.offline, context: on(.openAI)),
      ReplyFailure(CodexError.disconnected, context: on(.chatGPT)),
      ReplyFailure(CodexError.notSignedIn, context: on(.chatGPT)),
      ReplyFailure(CloudProviderError.quotaExhausted(.gemini, resetsAt: Date(timeIntervalSince1970: 1_797_000_000)), context: on(.gemini)),
      ReplyFailure(CloudProviderError.streamEndedUnexpectedly, context: on(.anthropic, hasText: true)),
      ReplyFailure(CloudProviderError.requestFailed(statusCode: 500, message: "The server had an error while processing your request."),
                   context: on(.openAI)),
      ReplyFailure(NativeToolsError.messageTextStays),
    ]
    for (palette, name) in [(EnigmaPalette.paper, "paper"), (.ink, "ink")] {
      let cards = VStack(spacing: 14) {
        ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in EnigmaFailureCard(failure: failure) { _ in } }
        EnigmaFailureCard(failure: failures[0], slot: MainWindowCharacter.failureSlot) { _ in }
        EnigmaFailureCard(failure: failures[4], slot: MainWindowCharacter.failureSlot) { _ in }.frame(width: 330)
      }
      .padding(20)
      .frame(width: 720)
      .background(palette.background.color)
      .environment(\.enigmaPalette, palette)
      let view = NSHostingView(rootView: cards)
      view.frame = CGRect(origin: .zero, size: view.fittingSize)
      let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = view
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(30))
        view.layoutSubtreeIfNeeded()
      }
      let png = try XCTUnwrap(EnigmaSnapshot.capture(view).representation(using: .png, properties: [:]))
      try png.write(to: folder.appending(path: "failures-\(name).png"))
      window.contentView = nil
    }
  }

  /// Saves the hosted window in Paper and Ink once `ready`, after transitions settle.
  @MainActor
  private func snapshot(_ name: String, _ host: Host, _ fixture: Fixture, until ready: () -> Bool) async throws {
    let folder = try EnigmaSnapshot.directory()
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      fixture.appearance.appearance = appearance
      let probe = CGPoint(x: host.view.bounds.width - 6, y: host.view.bounds.height / 2)
      try await waitForUI("\(name) in \(appearance)", in: host.view, timeout: .seconds(8)) {
        ready() && (try? host.pixel(at: probe)).map { EnigmaSnapshot.matches($0, palette.background) } == true
      }
      for _ in 0..<40 {
        try await Task.sleep(for: .milliseconds(30))
        host.view.layoutSubtreeIfNeeded()
        host.window.displayIfNeeded()
      }
      let image = try host.capture()
      let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
      try png.write(to: folder.appending(path: "\(name)-\(appearance.rawValue).png"))
    }
    fixture.appearance.appearance = .paper
  }

  private static let sources = [
    WebSearchSource(title: "Swift concurrency: actors", url: URL(string: "https://www.swift.org/documentation/concurrency")!),
    WebSearchSource(title: "Isolation in tests", url: URL(string: "https://forums.swift.org/t/actor-isolation-in-tests")!)
  ]

  /// A saved chat with an earlier exchange, then a reply with a list, code, a table, and web sources.
  private static func markdownSession() -> ChatSession {
    var session = ChatSession(title: "Quantizing a GGUF")
    session.append(ChatMessage(role: .user, content: "What does Q4_K_M mean?"))
    session.append(ChatMessage(role: .assistant, content: "It's a 4-bit quantization that keeps the most sensitive weights at higher precision."))
    session.append(ChatMessage(role: .user, content: "How do I make one, and how big will it be?"))
    session.append(ChatMessage(role: .assistant, content: """
    Convert the model, then **quantize** it with `llama-quantize`. See the [quantization notes](https://github.com/ggml-org/llama.cpp) for every type.

    1. Convert the weights to a 16-bit GGUF.
    2. Quantize that file.

    ```
    python convert_hf_to_gguf.py ./Qwen3-8B --outtype f16
    ./llama-quantize qwen3-8b-f16.gguf qwen3-8b-q4_k_m.gguf Q4_K_M
    ```

    | Type | Size | Quality |
    | --- | --- | --- |
    | Q4_K_M | 4.9 GB | Good |
    | Q8_0 | 8.7 GB | Near lossless |
    """, searchSources: sources))
    return session
  }

  /// A small picture of two windows, for screenshots and image previews.
  private static func sampleImage() -> NSImage {
    NSImage(size: NSSize(width: 480, height: 300), flipped: true) { rect in
      NSColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1).setFill()
      rect.fill()
      NSColor(srgbRed: 0.16, green: 0.17, blue: 0.2, alpha: 1).setFill()
      NSRect(x: 24, y: 28, width: 260, height: 230).fill()
      NSColor.white.setFill()
      NSRect(x: 300, y: 60, width: 156, height: 200).fill()
      NSColor(srgbRed: 0.55, green: 0.75, blue: 0.4, alpha: 1).setFill()
      for line in 0..<7 { NSRect(x: 40, y: 50 + line * 26, width: 120 + (line % 3) * 40, height: 8).fill() }
      return true
    }
  }

  /// A file coordinator with an attached folder and one change set, as after a file task.
  @MainActor
  private static func changedFiles(test: XCTestCase) async throws -> (FileModeCoordinator, URL) {
    let root = FileManager.default.temporaryDirectory.appending(path: "EnigmaConversationTests-\(UUID())")
    let project = root.appending(path: "Project", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("Hello".utf8).write(to: project.appending(path: "hello.txt"))
    test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let files = FileModeCoordinator(picker: MainWindowTestPicker([project]), journalDirectory: root.appending(path: "Recovery"))
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated"),
                                     .create(path: "notes.md", content: "# Notes")])
    await files.finish(workspace: tools.workspace)
    return (files, root)
  }
}

@MainActor
private func pressCommandReturn(in window: NSWindow) throws {
  let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
  _ = window.performKeyEquivalent(with: event)
}

/// One card in a key window, with the test markers and the Paper palette.
@MainActor
private final class CardHost {
  let view: NSView
  let window: NSWindow

  init<Content: View>(_ content: Content, size: CGSize = CGSize(width: 560, height: 560), test: XCTestCase) {
    let marker: @MainActor @Sendable (String) -> AnyView = { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }
    view = NSHostingView(rootView: content
      .padding(20)
      .frame(width: size.width, height: size.height, alignment: .top)
      .enigmaMenuHost()
      .environment(\.enigmaTestMarker, marker)
      .enigmaTheme(.paper)
      .transaction { $0.disablesAnimations = true })
    window = ConversationKeyableWindow(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    window.makeKey()
    view.layoutSubtreeIfNeeded()
    test.addTeardownBlock { @MainActor [window] in
      window.orderOut(nil)
      window.contentView = nil
    }
  }

  func pressCommandReturn() throws { try EnigmaTests.pressCommandReturn(in: window) }

  func press(_ characters: String, keyCode: UInt16) throws {
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: keyCode))
    window.sendEvent(event)
  }

  func shows(_ name: String) -> Bool { EnigmaMainWindowTests.Host.marker(name, in: view) != nil }
}

private final class ConversationKeyableWindow: NSPanel {
  override var canBecomeKey: Bool { true }
}

extension ConversationTranscript {
  /// The slot of the reply the character sits beside, found from the rows. The app's static function
  /// finds the same one without building them.
  var latestReplySlot: EnigmaCharacterSlotID? {
    for row in rows.reversed() {
      if case .reply(let reply) = row { return reply.slot }
    }
    return nil
  }
}
