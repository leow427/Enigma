import Foundation

/// What went wrong with Messages, in the card over the composer.
enum MessagesIssue: Equatable {
  /// About the draft. It goes by itself once it no longer applies.
  case hint(MessagesHint)
  case problem(String)
  /// macOS refused, and this page of System Settings can change that.
  case permission(MessagesPrivacyPane, String)

  init(_ error: Error) {
    let message = error.localizedDescription
    self = (error as? MessagesError)?.privacyPane.map { .permission($0, message) } ?? .problem(message)
  }

  var message: String {
    switch self {
    case .hint(let hint): hint.message
    case .problem(let message), .permission(_, let message): message
    }
  }

  var pane: MessagesPrivacyPane? { if case .permission(let pane, _) = self { pane } else { nil } }
}

enum MessagesHint: Equatable {
  case needsPrompt, nothingToFind, attachWhileBusy

  var message: String {
    switch self {
    case .needsPrompt: ComposerSubmission.needsPromptMessage
    case .nothingToFind: ComposerSubmission.nothingToFindMessage
    case .attachWhileBusy: ComposerSubmission.attachWhileBusyMessage
    }
  }
}
