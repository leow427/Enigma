import Foundation

/// A sent message open in its editor (F9), with what is typed there.
struct MessageEdit: Equatable {
  let messageID: UUID
  var text: String
  /// The message as sent, or nil for an edit handed back by a reply that never started.
  var original: String?

  /// Closing it would lose words.
  var hasNewText: Bool { text != original && !text.allSatisfy(\.isWhitespace) }
}
