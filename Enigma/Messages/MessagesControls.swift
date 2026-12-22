import SwiftUI

/// Asks before the first /messages request a cloud provider answers.
struct MessagesFirstUseCard: View {
  let provider: CloudProviderID
  var slot: EnigmaCharacterSlotID?
  let answer: (Bool) -> Void

  static func ask(_ provider: CloudProviderID) -> EnigmaAsk {
    EnigmaAsk(question: "Can I use Messages with \(provider.recipientName)?", staysHere: false,
              place: "I'd be sending \(provider.recipientName) the conversations and contact details it looks up.",
              note: "That includes names, numbers, emails and companies. To keep Messages on this Mac, choose Local or Auto. I always ask before sending a message.")
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(provider), answers: [
      EnigmaAnswer(title: "Cancel", kind: .safe) { answer(false) },
      EnigmaAnswer(title: "Continue") { answer(true) },
    ], slot: slot)
  }
}

/// What Settings shows for the macOS permissions /messages uses.
enum MessagesPermissionStatus {
  /// Full Disk Access as Settings reports it: true when the Messages history
  /// opens, nil when this Mac has no Messages history yet, and false otherwise.
  static func fullDiskAccess(check: () throws -> Void = { try MessagesDatabase().checkAccess() }) -> Bool? {
    do {
      try check()
      return true
    } catch MessagesError.databaseMissing {
      return nil
    } catch {
      return false
    }
  }

  static func fullDiskAccessDetail(_ access: Bool?) -> String {
    access == nil ? "Messages has no history on this Mac yet."
      : "Required to read and search your Messages history. Enigma opens it read-only."
  }

  static let contactsDetail = "Optional. Shows names instead of phone numbers and finds people by name. Turn on… asks macOS now; otherwise it asks the first time you use /messages."
  static let automationDetail = "Lets Enigma send a text you approve. Turn on… opens Messages hidden so macOS can ask now; otherwise it asks the first time you approve a send."
  static let privacyNote = "Every send waits for your approval of the recipient and exact text. With a local model, Messages stays on this Mac, and in Auto so does a typed /messages. A cloud model reads your messages only after you allow it, and the messages and contacts it looks up are sent to that provider."
}
