import Foundation

/// What File Mode is doing. One thing at a time, and only `idle` lets another start.
enum FileActivity {
  case idle
  /// A request that may read and change its files, and report a protected edit.
  case task(id: UUID, WorkspaceService)
  /// The request was stopped, and its task hasn't ended yet.
  case stopping(WorkspaceService)
  case undoing
  case deletingCopies

  var isWorking: Bool { if case .idle = self { false } else { true } }

  /// The request's workspace, until its task ends.
  var workspace: WorkspaceService? {
    switch self {
    case .task(_, let workspace), .stopping(let workspace): workspace
    case .idle, .undoing, .deletingCopies: nil
    }
  }
}

/// A local model tried to change a protected file.
enum ProtectedEdit {
  case offered(CodexOffer)
  /// Codex wasn't available, so the edit went ahead here.
  case wentAhead(paths: [String], reason: String)

  var notice: ProtectedWriteNotice {
    switch self {
    case .offered(let offer): .cloudRequired(paths: offer.paths, modelID: offer.modelID)
    case .wentAhead(let paths, let reason): .localFallback(paths: paths, reason: reason)
    }
  }
}

/// The request that stopped at a protected edit, for Codex to do instead.
struct CodexOffer {
  let paths: [String]
  let modelID: String
  let prompt: String
  let selection: WorkspaceSelection
}

/// One question about a change. Two can ask the same thing, and an answer is for one of them.
struct FileQuestion: Identifiable, Equatable, Sendable {
  let id = UUID()
  let change: WorkspaceConfirmation
}

/// What became of a temporary chat: its file changes went with it, or stay like any other chat's.
enum TemporaryChatFate { case discarded, kept }
