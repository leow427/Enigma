/// What a plan's program has written of one reply so far. Codex and Claude Code both run the whole turn and
/// report it in the same steps; each method takes one and gives the events the chat shows for it.
struct PlanReply {
  /// The turn uses the provider's own search (F30).
  let searches: Bool
  /// Some text arrived, even if it's still held back as whitespace.
  private(set) var hasText = false
  private var isReconnecting = false
  /// The text since the last step, a paragraph of its own; nil shows the text exactly as it arrives.
  private var paragraph: CloudToolLoop.StepText?
  private var sources = NativeWebSearchSources()

  init(searches: Bool, hasParagraphs: Bool = true) {
    self.searches = searches
    paragraph = hasParagraphs ? CloudToolLoop.StepText(afterEarlierText: false) : nil
  }

  mutating func text(_ delta: String) -> [ChatEvent] {
    let phase: [ChatEvent] = isReconnecting ? [.activity(.phase(.generating))] : []
    isReconnecting = false
    hasText = true
    guard let paragraph else { return phase + whole(delta) }
    return phase + (paragraph.append(delta).map { whole($0) } ?? [])
  }

  /// Text shown as it is.
  mutating func whole(_ text: String) -> [ChatEvent] {
    if searches { sources.answered(text) }
    return [.token(text)]
  }

  mutating func startParagraph() {
    paragraph = paragraph.map { CloudToolLoop.StepText(afterEarlierText: $0.started || $0.afterEarlierText) }
  }

  mutating func retrying() -> ChatEvent {
    isReconnecting = true
    return .activity(.phase(.reconnecting))
  }

  /// The model is at work again, before any text; nil when the connection was never lost.
  mutating func resumed() -> ChatEvent? {
    defer { isReconnecting = false }
    return isReconnecting ? .activity(.phase(.thinking)) : nil
  }

  mutating func found(_ pages: [WebSearchSource]) -> ChatEvent? {
    sources.discovered(pages)
    return pages.isEmpty ? nil : .activity(.sourcesDiscovered(pages))
  }

  /// The pages the text links to, for a turn that searched, whether it finished or not.
  var selectedSources: ChatEvent? {
    searches && sources.searched ? .activity(.sourcesSelected(sources.selection())) : nil
  }
}
