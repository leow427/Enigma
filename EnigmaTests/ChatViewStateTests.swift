import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// States of the chat's views that used to be possible by mistake.
@MainActor
final class ChatViewStateTests: XCTestCase {
  // MARK: A streamed reply's Markdown (F2-09)

  /// A reply replaced before any of it was settled is read from its start.
  func testAReplacedReplyIsReadFromItsStart() {
    let next = "```\na\n\nb\n```\n"
    for first in ["one\n", "```\n", "[a]: https://example.com\n", "one\n\ntwo\n\nthree"] {
      let stream = ChatMarkdownStream()
      _ = stream.blocks(first)
      for end in 1...next.count {
        let shown = String(next.prefix(end))
        XCTAssertEqual(stream.blocks(shown), ChatMarkdown.blocks(shown), "\(first) then \(shown)")
      }
    }
  }

  // MARK: Following the end (F2-13)

  private func chat() -> (observer: ConversationScrollObserver.ObserverView, scroll: NSScrollView, window: NSWindow) {
    final class Document: NSView { override var isFlipped: Bool { true } }
    let document = Document(frame: NSRect(x: 0, y: 0, width: 400, height: 1600))
    let observer = ConversationScrollObserver.ObserverView()
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = document
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = scroll
    addTeardownBlock { @MainActor in window.contentView = nil }
    observer.scrollToBottomIfFollowing()
    return (observer, scroll, window)
  }

  private func post(_ name: Notification.Name, _ scroll: NSScrollView) { NotificationCenter.default.post(name: name, object: scroll) }

  /// The reply grew just as the reader scrolled away. VoiceOver bringing the end back follows again.
  func testComingBackToTheEndFollowsAfterAGestureCutALayoutShort() {
    let (observer, scroll, _) = chat()
    scroll.documentView?.setFrameSize(NSSize(width: 400, height: 1700))
    post(NSScrollView.willStartLiveScrollNotification, scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 600))
    post(NSScrollView.didEndLiveScrollNotification, scroll)
    XCTAssertFalse(observer.followsLatest)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 1400))
    XCTAssertTrue(observer.followsLatest)
  }

  /// A gesture that was still coasting when a message was sent doesn't take the reader away from it.
  func testAGestureEndingAfterASendKeepsFollowing() {
    let (observer, scroll, _) = chat()
    observer.sendChanged("opened")
    post(NSScrollView.willStartLiveScrollNotification, scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 600))
    observer.sendChanged("sent")
    post(NSScrollView.didEndLiveScrollNotification, scroll)
    XCTAssertTrue(observer.followsLatest)
    observer.scrollToBottomIfFollowing()
    XCTAssertEqual(scroll.contentView.bounds.maxY, 1600, accuracy: 1)
  }

  // MARK: A reply's steps (F2-06)

  /// While a second search's pages are read, the first search's number isn't given for them.
  func testReadingPagesNeverGivesAnEarlierSearchsCount() throws {
    func source(_ name: String) throws -> WebSearchSource {
      WebSearchSource(title: name, url: try XCTUnwrap(URL(string: "https://\(name).example")))
    }
    var activity = AssistantActivity(id: UUID())
    activity.apply(.phase(.searching))
    activity.apply(.phase(.readingSources))
    XCTAssertEqual(activity.status, "Reading sources…")
    activity.apply(.sourcesSelected([try source("a"), try source("b")]))
    XCTAssertEqual(activity.status, "Reading sources (2)…")
    activity.apply(.phase(.thinking))
    activity.apply(.phase(.searching))
    activity.apply(.phase(.readingSources))
    XCTAssertEqual(activity.status, "Reading sources…")
    activity.apply(.sourcesSelected([try source("a"), try source("b"), try source("c")]))
    XCTAssertEqual(activity.status, "Reading sources (3)…")
    activity.apply(.phase(.completed))
    XCTAssertEqual(activity.phases, [.analyzing, .searching, .readingSources, .thinking, .completed])
    XCTAssertEqual(activity.currentStep, .readingSources)
  }

  // MARK: The /edit card (F2-16)

  /// The card shows one text at a time, and the original only while there is one.
  func testARevisionNeverShowsAnOriginalThatIsGone() async throws {
    final class Card: ObservableObject { @Published var original: String? = "Teh boat." }
    struct Shown: View {
      @ObservedObject var card: Card
      let revision: SelectionRevision
      var body: some View {
        SelectionRevisionCard(revision: revision, disabled: false, original: card.original, update: { _ in }, replace: {})
      }
    }
    let card = Card()
    let revision = SelectionRevision(id: UUID(), contextID: UUID(), text: "The boat.", automatic: false)
    let content = Shown(card: card, revision: revision)
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .enigmaTheme(.paper)
    let window = UnshownWindow(AnyView(content), size: CGSize(width: 520, height: 300), test: self)
    try await window.press("Show original")
    try await waitForUI("the original", in: window.view) { window.shows("Original text") }
    card.original = nil
    try await waitForUI("the proposal again", in: window.view) { window.shows("Proposed text") && !window.shows("Original text") }
    card.original = "Teh boat."
    try await window.press("Edit revised text")
    try await waitForUI("the editor alone", in: window.view) { window.shows("Done editing") && !window.shows("Show original") }
    XCTAssertFalse(window.shows("Proposed text") || window.shows("Original text"))
  }

  // MARK: Open in Maps (F2-05)

  func testOpenInMapsIsDimmedWhileItLooksPlacesUp() async throws {
    let place = MapPlace(id: "a", name: "Café", coordinate: SearchCoordinate(latitude: 48.85, longitude: 2.33), distanceMeters: nil)
    let isHeld = LockedBox(true)
    let card = MapCardView(pins: MapCard.pins(for: [place], reply: ""), open: { _ in
      while isHeld.value { try? await Task.sleep(for: .milliseconds(5)) }
    })
    let window = UnshownWindow(AnyView(card.enigmaTheme(.paper)), size: CGSize(width: 400, height: 300), test: self)
    try await window.press("Open in Maps")
    try await waitForUI("dimmed", in: window.view) { window.isEnabled("Open in Maps") == false }
    isHeld.update { $0 = false }
    try await waitForUI("ready again", in: window.view) { window.isEnabled("Open in Maps") == true }
  }
}
