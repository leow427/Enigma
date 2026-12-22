import SwiftUI

/// The sheet and alerts file mode needs: the change review, Codex consent, and
/// the confirmations.
struct FileModeDialogs: ViewModifier {
  @ObservedObject var files: FileModeCoordinator
  @Binding var isCloudConsentPresented: Bool
  let isBusy: Bool
  /// The appearance the review sheet takes, since a sheet is its own window.
  let reviewAppearance: EnigmaAppearance
  let useCodex: () -> Void

  private var deletionPath: String? { if case .delete(let path) = files.confirmation { path } else { nil } }
  private var settingsPath: String? { if case .changeSettings(let path) = files.confirmation { path } else { nil } }

  private func isPresented(_ path: String?) -> Binding<Bool> {
    Binding(get: { path != nil }, set: { if !$0 { files.answerConfirmation(false) } })
  }

  func body(content: Content) -> some View {
    content
      .sheet(item: $files.review) { change in
        FileChangesReview(changeSet: change, error: files.error, isWorking: files.isWorking) {
          Task { await files.undo(change.summary) }
        }
          .enigmaTheme(reviewAppearance)
      }
      .alert("Use Codex for these files?", isPresented: $isCloudConsentPresented) {
        Button("Use Codex", action: useCodex)
        Button("Cancel", role: .cancel) { }
      } message: {
        Text("Codex can edit the attached files. Relevant file contents may be sent to the cloud when you send your next request. Your current local task will not be sent automatically.")
      }
      .alert("Delete this file?", isPresented: isPresented(deletionPath)) {
        Button("Delete", role: .destructive) { files.answerConfirmation(true) }
        Button("Keep File", role: .cancel) { files.answerConfirmation(false) }
      } message: {
        Text("\(deletionPath ?? "") will be deleted from your attached workspace. You can restore it with Undo.")
      }
      .alert("Change this settings file?", isPresented: isPresented(settingsPath)) {
        Button("Change") { files.answerConfirmation(true) }
        Button("Don’t Change", role: .cancel) { files.answerConfirmation(false) }
      } message: {
        Text("\(settingsPath ?? "") can make this Mac run commands or decide who gets in. Allow it only if you asked for this change. You can restore it with Undo.")
      }
  }
}
