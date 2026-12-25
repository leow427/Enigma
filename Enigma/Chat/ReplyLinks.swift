import AppKit
import SwiftUI

/// Asks before a link in a reply opens, in a chat that holds text from Messages: an address can carry
/// some of that text to whoever runs the site. In every other chat links open at once. It asks each
/// time, and nothing waits on its card, so a tool's own question is never answered by it.
@MainActor
final class ReplyLinks: ObservableObject {
  struct Request: Equatable, Identifiable {
    let id = UUID()
    let url: URL
  }

  /// The link the open card shows, the last one clicked.
  @Published private(set) var pending: Request?
  /// Whether the open chat's links ask first. The chat sets it.
  var asksFirst: () -> Bool = { false }
  var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
  private var opened = CardOpening()

  init(openDelay: Duration = CardOpening.standardDelay) { opened.delay = openDelay }

  /// Shows the card for a clicked link and returns true, or returns false for a link that opens now.
  func holds(_ url: URL) -> Bool {
    guard asksFirst() else { return false }
    pending = Request(url: url)
    opened.start()
    return true
  }

  /// The answer to the card `id`. Opening doesn't count for a card that has gone, or for a moment
  /// after this one opened.
  func answer(_ opens: Bool, to id: UUID) {
    guard let request = pending, request.id == id, !opens || opened.acceptsGrants else { return }
    pending = nil
    if opens { open(request.url) }
  }

  /// Closes the card without opening anything, as when its chat is left.
  func close() { pending = nil }
}

/// Shows where a link goes before it opens. Escape is Don't open, and there is no lasting answer.
struct ReplyLinkCard: View {
  let request: ReplyLinks.Request
  var slot: EnigmaCharacterSlotID?
  let answer: (Bool) -> Void

  static func ask(_ url: URL) -> EnigmaAsk {
    EnigmaAsk(question: "Can I open this link?",
              box: .init(label: "The address", text: ToolPermissionRequest.oneLine(url.absoluteString)),
              staysHere: false,
              place: url.scheme?.lowercased() == "mailto" ? "It opens in your mail app." : "It opens in your browser.",
              note: "This chat includes text from your messages, and an address can carry some of it.")
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(request.url), answers: [
      EnigmaAnswer(title: "Don't open", kind: .safe) { answer(false) },
      EnigmaAnswer(title: "Open") { answer(true) },
    ], slot: slot)
  }
}

extension EnvironmentValues {
  /// Holds the links of the replies drawn in it. Nil opens them all at once.
  @Entry var replyLinks: ReplyLinks? = nil
}

extension View {
  /// Links in here ask first when the open chat's links do, however they are pressed.
  func asksBeforeOpeningLinks() -> some View { modifier(ReplyLinkOpening()) }
}

private struct ReplyLinkOpening: ViewModifier {
  @Environment(\.replyLinks) private var links
  @Environment(\.openURL) private var openURL

  func body(content: Content) -> some View {
    content.environment(\.openURL, OpenURLAction { url in
      if links?.holds(url) != true { openURL(url) }
      return .handled
    })
  }
}
