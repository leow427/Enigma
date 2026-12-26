import Foundation

/// Whether what the composer holds is still being written or was already sent. A sent message waits
/// outside the chat until its request is accepted, and comes back if it never is.
enum DraftPhase: Equatable {
  case writing
  /// The composer still holds the message on its way, and its field shows blank.
  case sent(messageID: UUID)
  /// Something else is in the composer since. `sent` is the whole message on its way.
  case writingNext(messageID: UUID, sent: HeldDraft)

  /// The message on its way.
  var messageID: UUID? {
    switch self {
    case .writing: nil
    case .sent(let id), .writingNext(let id, _): id
    }
  }
}

/// Text and a screenshot taken out of the composer, in memory only.
struct HeldDraft: Equatable {
  let text: String
  let attachment: ScreenAttachment?
  /// Recognized commands turned off for it.
  var dismissed: Set<SlashCommand> = []
  /// A message that failed to send, or what made way for it, waits until it's restored. A draft a
  /// new chat set aside waits only until the next send.
  var outlastsSends = false
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text && lhs.attachment?.id == rhs.attachment?.id }
}
