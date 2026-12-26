import Foundation

/// What is known not to have left this Mac, for a failure's "Nothing was sent". Anything it wasn't told
/// about may have left, so a forgotten call leaves that sentence out and never makes it false.
struct StayedHere {
  /// Questions in the open chats. One from before this launch isn't here.
  private var questions: Set<UUID> = []
  /// No message that never reached its chat may have left. One that did can be sent again from the
  /// composer at any time, so this never turns true again.
  private(set) var areUnsentHere = true

  func contains(_ question: UUID) -> Bool { questions.contains(question) }

  mutating func insert(_ question: UUID) { questions.insert(question) }

  /// Words may have been sent somewhere. A request takes the chat's earlier messages along, so that
  /// counts for all of them.
  mutating func mayHaveLeft(_ messages: [UUID], isUnsent: Bool) {
    questions.subtract(messages)
    if isUnsent { areUnsentHere = false }
  }
}
