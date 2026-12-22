import Foundation

/// One row in the sidebar's chat history.
struct ChatHistoryRow: Equatable, Identifiable {
  enum Target: Hashable {
    /// Shown when there's no history yet. Opens a new chat.
    case newChat
    case session(UUID)
  }

  let target: Target
  let title: String
  /// Nil for chats with no messages yet.
  let date: Date?
  let isSelected: Bool

  var id: Target { target }

  /// When it was last used, like "Yesterday at 4:12 PM", for the tooltip and VoiceOver.
  var used: String? { date.map(Self.usedFormatter.string) }

  /// Kept, since the sidebar asks for every row each time it draws.
  private static let usedFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    formatter.doesRelativeDateFormatting = true
    return formatter
  }()

  /// The whole title, which the sidebar cuts at one line, and when the chat was last used.
  var tip: String { [title, used].compactMap(\.self).joined(separator: "\n") }
}

enum ChatHistoryList {
  /// Every chat the store keeps; the sidebar scrolls when they don't fit.
  static let visibleCount = ChatSessionStore.maximumRetainedSessions
  static let limitNote = "Enigma keeps your \(visibleCount) latest chats."

  static func rows(sessions: [ChatSession], selectedSessionID: UUID?) -> [ChatHistoryRow] {
    guard !sessions.isEmpty else {
      return [ChatHistoryRow(target: .newChat, title: "New Chat", date: nil, isSelected: true)]
    }
    return sessions.prefix(visibleCount).map { session in
      ChatHistoryRow(
        target: .session(session.id),
        title: session.title,
        date: session.messages.isEmpty ? nil : session.lastActivityAt,
        isSelected: session.id == selectedSessionID
      )
    }
  }
}
