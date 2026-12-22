import SwiftUI

/// Asks before a model reads a chat, searches all chats, searches the web, finds places or checks the
/// weather after reading messages, contact details or files, or a provider's web search gets the
/// approximate location. The reply waits until an answer is chosen. Escape is Don't allow, and every
/// answer looks the same, so the lasting one is never the easy one.
struct ToolPermissionCard: View {
  let request: ToolPermissionRequest
  /// The model that would read on this Mac, to name it.
  var localModel: String?
  var slot: EnigmaCharacterSlotID?
  let answer: (ToolPermissionAnswer) -> Void

  /// The card's buttons, in order, with what each answers.
  static let buttons: [(title: String, answer: ToolPermissionAnswer)] = [
    ("Don't allow", .deny), ("For this conversation", .conversation), ("Always", .always),
  ]
  /// The one lasting answer of a card that offers no Always: for this chat.
  static let allowTitle = "Allow"

  var body: some View {
    let buttons = request.offersAlways ? Self.buttons : [Self.buttons[0], (Self.allowTitle, .conversation)]
    EnigmaAskCard(ask: Self.ask(request, localModel: localModel), answers: buttons.map { button in
      EnigmaAnswer(title: button.title, kind: button.answer == .deny ? .safe : .allow) { answer(button.answer) }
    }, slot: slot)
  }

  static func ask(_ request: ToolPermissionRequest, localModel: String?) -> EnigmaAsk {
    var ask = request.ask
    if ask.staysHere, let localModel { ask.place += " \(localModel) reads it here." }
    return ask
  }
}
