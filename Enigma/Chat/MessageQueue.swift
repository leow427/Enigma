import Foundation

/// A message typed while a reply ran, waiting to be sent. It's text only:
/// its commands are resolved when it sends, on the route selected then.
struct QueuedMessage: Identifiable, Equatable, Sendable {
  let id: UUID
  let text: String
  /// Recognized commands the person turned off for this draft before queueing it.
  let dismissed: Set<SlashCommand>

  init(id: UUID = UUID(), text: String, dismissed: Set<SlashCommand> = []) {
    self.id = id
    self.text = text
    self.dismissed = dismissed
  }
}

/// The open chat's queued messages, in the order they send. Draining sends
/// the head each time a reply ends; a failed or stopped reply holds the
/// queue until the person chooses Send now. It lives in memory only.
struct MessageQueue: Equatable, Sendable {
  private enum Delivery: Equatable {
    case waiting
    /// This one's request is running. Until its question reaches the chat, it goes back in front if that fails.
    case sending(QueuedMessage, reachedChat: Bool)
    /// A reply failed or was stopped: nothing sends until Send now. Never while empty.
    case held
  }

  static let capacity = 5

  private(set) var messages: [QueuedMessage] = []
  private var delivery = Delivery.waiting

  var isHeld: Bool { delivery == .held }
  /// The running request is a queued message's.
  var isSending: Bool { if case .sending = delivery { true } else { false } }

  var isEmpty: Bool { messages.isEmpty }
  var isFull: Bool { messages.count >= Self.capacity }

  /// Adds a message at the end. Returns nil for blank text or at the cap.
  @discardableResult
  mutating func enqueue(_ text: String, dismissed: Set<SlashCommand> = []) -> QueuedMessage? {
    guard !isFull, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    let message = QueuedMessage(text: text, dismissed: dismissed)
    messages.append(message)
    return message
  }

  mutating func cancel(id: UUID) {
    messages.removeAll { $0.id == id }
    if messages.isEmpty { resume() }
  }

  /// The next message to send, removed from the queue; nil while held.
  mutating func popNext() -> QueuedMessage? {
    guard !isHeld, !messages.isEmpty else { return nil }
    return messages.removeFirst()
  }

  /// Removes one message to send it now, ahead of the others.
  mutating func take(id: UUID) -> QueuedMessage? {
    guard let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
    let message = messages.remove(at: index)
    if messages.isEmpty { resume() }
    return message
  }

  /// A message taken out of the queue is on its way.
  mutating func send(_ message: QueuedMessage) { delivery = .sending(message, reachedChat: false) }

  mutating func reachedChat(id: UUID) {
    if case .sending(let message, _) = delivery, message.id == id { delivery = .sending(message, reachedChat: true) }
  }

  /// Its reply ended well.
  mutating func sent() { if isSending { delivery = .waiting } }

  /// A message that never reached the chat goes back in front, not lost. Past
  /// the cap only by the one message it already held, so nothing is dropped.
  mutating func returnToHead(_ message: QueuedMessage) {
    guard !messages.contains(where: { $0.id == message.id }) else { return }
    messages.insert(message, at: 0)
  }

  /// Nothing else sends until `resume()`. A message on its way that never reached the chat goes back in front.
  mutating func hold() {
    if case .sending(let message, reachedChat: false) = delivery { returnToHead(message) }
    delivery = messages.isEmpty ? .waiting : .held
  }

  mutating func resume() { if isHeld { delivery = .waiting } }

  mutating func clear() {
    messages = []
    delivery = .waiting
  }
}
