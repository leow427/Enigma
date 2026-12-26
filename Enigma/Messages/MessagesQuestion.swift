import Foundation

/// What Messages asks before a send, one at a time: whom a name means, and whether to send.
enum MessagesQuestion: Identifiable, Sendable {
  case recipient(MessagesRecipientChoice)
  case send(MessagesSendApproval)

  enum Answer: Equatable, Sendable {
    case no
    case picked(Int)
    case send
  }

  var id: UUID {
    switch self {
    case .recipient(let choice): choice.id
    case .send(let approval): approval.id
    }
  }

  var recipientChoice: MessagesRecipientChoice? { if case .recipient(let choice) = self { choice } else { nil } }
  var approval: MessagesSendApproval? { if case .send(let approval) = self { approval } else { nil } }
}
