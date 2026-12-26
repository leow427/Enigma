import Foundation

/// The open chat when it isn't an ordinary one. Whether it's ever written to disk follows from this.
enum SpecialChat: Equatable {
  /// The ghost button's chat (F10): kept in memory, never saved.
  case ghost(UUID)
  /// The chat the attached selection belongs to.
  case selection(UUID, Place)

  enum Place: Equatable {
    /// Still the panel's: kept in memory, never saved.
    case panel
    /// Opened in the full window. It's written once its first question lands, unless it's kept private.
    /// `isNews` until its next message, for the line that says which.
    case window(isPrivate: Bool, isNews: Bool)
  }

  /// The chat, while it's never saved.
  var temporaryID: UUID? {
    switch self {
    case .ghost(let id), .selection(let id, .panel), .selection(let id, .window(isPrivate: true, _)): id
    case .selection(_, .window(isPrivate: false, _)): nil
    }
  }

  var selectionID: UUID? { if case .selection(let id, _) = self { id } else { nil } }

  /// The line about the move was shown under the chat's first exchange.
  mutating func forgetNews() {
    if case .selection(let id, .window(let isPrivate, isNews: true)) = self {
      self = .selection(id, .window(isPrivate: isPrivate, isNews: false))
    }
  }
}
