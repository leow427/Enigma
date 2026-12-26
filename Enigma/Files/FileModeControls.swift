import SwiftUI

/// The review of what a task changed, in a sheet.
struct FileModeDialogs: ViewModifier {
  @ObservedObject var files: FileModeCoordinator
  /// The appearance the review sheet takes, since a sheet is its own window.
  let reviewAppearance: EnigmaAppearance

  func body(content: Content) -> some View {
    content
      .sheet(item: $files.review) { change in
        FileChangesReview(changeSet: change, error: files.problem(in: .change(change.id)),
                          dismissError: { files.dismissProblem(in: .change(change.id)) }, isWorking: files.isWorking) {
          Task { await files.undo(change.summary) }
        }
          .enigmaTheme(reviewAppearance)
      }
  }
}

/// Asks before Codex takes over the attached files.
struct CodexFilesCard: View {
  let files: [String]
  var slot: EnigmaCharacterSlotID?
  let answer: (Bool) -> Void

  static func ask(_ files: [String]) -> EnigmaAsk {
    let others = files.count - 1
    return EnigmaAsk(question: "Can Codex edit these files?",
                     subject: files.first.map { ToolPermissionRequest.oneLine($0) + (others > 0 ? " and \(others) more" : "") },
                     staysHere: false,
                     place: "What it needs from them may be sent to OpenAI with your next request.",
                     note: "Nothing is sent before then.")
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(files), answers: [
      EnigmaAnswer(title: "Cancel", kind: .safe) { answer(false) },
      EnigmaAnswer(title: "Use Codex") { answer(true) },
    ], slot: slot)
  }
}

/// Asks before a task deletes a file or changes one that can run commands. The character doesn't
/// stand on it: something of the person's is at stake, and the card looks different on purpose.
struct FileConfirmationCard: View {
  let confirmation: WorkspaceConfirmation
  let answer: (Bool) -> Void

  static func ask(_ confirmation: WorkspaceConfirmation) -> EnigmaAsk {
    switch confirmation {
    case .delete(let path):
      EnigmaAsk(question: "Delete this file?", box: .init(label: "The file", text: ToolPermissionRequest.oneLine(path)),
                staysHere: true, place: "It is on this Mac. You can bring it back with Undo.")
    case .changeSettings(let path):
      EnigmaAsk(question: "Change this settings file?", box: .init(label: "The file", text: ToolPermissionRequest.oneLine(path)),
                staysHere: true, place: "It is on this Mac. You can change it back with Undo.",
                note: "It can make this Mac run commands or decide who gets in. Allow it only if you asked for this change.")
    case .changeAgentInstructions(let path):
      EnigmaAsk(question: "Change this agent's instructions?", box: .init(label: "The file", text: ToolPermissionRequest.oneLine(path)),
                staysHere: true, place: "It is on this Mac. You can change it back with Undo.",
                note: "Coding agents follow what it says. Allow it only if you asked for this change.")
    }
  }

  private var titles: (safe: String, allow: String) {
    if case .delete = confirmation { ("Keep File", "Delete") } else { ("Don’t Change", "Change") }
  }

  var body: some View {
    EnigmaAskCard(ask: Self.ask(confirmation), answers: [
      EnigmaAnswer(title: titles.safe, kind: .safe) { answer(false) },
      EnigmaAnswer(title: titles.allow, kind: .destructive) { answer(true) },
    ], isPlain: true)
  }
}
