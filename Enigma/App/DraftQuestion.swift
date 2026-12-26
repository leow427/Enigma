import Foundation

/// The card that asks about the draft before it is sent. The draft waits as it is until it's answered.
enum DraftQuestion: Equatable {
  /// Whether Messages may be read for this provider.
  case messages(CloudProviderID)
  /// Whether Codex may have these files.
  case files(WorkspaceSelection)
}

/// Compared together: a question and the draft it is about, arriving in one update, isn't a changed draft.
struct DraftQuestionContext: Equatable {
  var question: DraftQuestion?
  var draft: String
  var chat: UUID?
  var isBusy: Bool

  /// The question is about a draft that is no longer the one it asked about. The field is held while
  /// a card asks, so another draft is a new chat or a restored one.
  func withdraws(after old: Self) -> Bool {
    (isBusy && !old.isBusy) || (question != nil && old.question != nil && (draft != old.draft || chat != old.chat))
  }
}
