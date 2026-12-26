import SwiftUI

/// The engine for imported models on the Local models page. It installs through
/// `LocalFileToolsInstallation`.
struct LocalFileToolsRow: View {
  let model: LocalModel?
  @ObservedObject var installation: LocalFileToolsInstallation = .shared

  var body: some View {
    let checked = installation.isReady(for: model), ready = checked == true
    EnigmaRow("Engine for imported models",
              subtitle: checked != false ? LocalFileToolsInstallation.readyText : LocalFileToolsInstallation.installText) {
      VStack(alignment: .leading, spacing: 6) {
        if !ready && installation.isInstalling {
          EnigmaProgressBar(fraction: installation.progress, width: nil, label: "Engine download progress")
        }
        if let error = installation.error { EnigmaStatusLine(.problem, error) }
      }
      .padding(.top, 4)
    } trailing: {
      if ready {
        EnigmaStatusLine(.on, "ready")
      } else if installation.isInstalling {
        Button("Cancel") { installation.cancel() }
          .enigmaButtonStyle(.text)
          .accessibilityLabel("Cancel engine install")
          .settingsTrailingText()
      } else if checked == false {
        Button("Install · 13 MB") { installation.start() }
          .enigmaButtonStyle(.secondary)
          .accessibilityLabel("Install the engine for imported models (13 MB)")
      }
    }
    .task(id: model) { await installation.check(model) }
  }
}

/// Saved file changes, which can be reviewed and undone.
struct FileRecoveryRow: View {
  @ObservedObject var files: FileModeCoordinator
  @State private var selectedChange: WorkspaceChangeSet?
  @State private var isDeletingAll = false
  @Environment(\.enigmaAppearance) private var appearance

  var body: some View {
    Group {
      if !files.changes.isEmpty || files.unreadableChanges > 0 {
        EnigmaRow("Saved file changes", subtitle: "Review the files Enigma changed, and undo them.") {
          VStack(alignment: .leading, spacing: 6) {
            if let problem = files.problem(in: .settings) {
              FileProblemLine(text: problem) { files.dismissProblem(in: .settings) }
            }
            if files.unreadableChanges > 0 {
              EnigmaStatusLine(.problem, "\(files.unreadableChanges) saved \(files.unreadableChanges == 1 ? "record" : "records") couldn’t be read. Nothing was deleted.")
            }
          }
          .padding(.top, 4)
        } trailing: {
          if !files.changes.isEmpty {
            HStack(spacing: 8) {
              Button("Delete All…") { isDeletingAll = true }
                .enigmaButtonStyle(.text)
                .disabled(files.isWorking)
                .enigmaTestMarker("Delete all saved file changes")
              EnigmaMenu("Review saved file changes", sections: [EnigmaMenuSection(items: files.changes.map { change in
                EnigmaMenuItem(id: change.id, title: change.menuTitle, detail: change.menuDetail) {
                  Task { selectedChange = await files.load(change.id, inSettings: true) }
                }
              })]) {
                Text("Review")
              }
            }
          }
        }
      }
    }
    .sheet(item: $selectedChange) { change in
      FileChangesReview(changeSet: change, error: files.problem(in: .settings),
                        dismissError: { files.dismissProblem(in: .settings) }, isWorking: files.isWorking, delete: {
        Task {
          await files.deleteRecords([change.id])
          if !files.changes.contains(where: { $0.id == change.id }) { selectedChange = nil }
        }
      }) {
        Task {
          await files.undo(change.summary, inSettings: true)
          if !files.changes.contains(where: { $0.id == change.id }) { selectedChange = nil }
        }
      }
      .enigmaTheme(appearance)
    }
    .alert("Delete all saved copies?", isPresented: $isDeletingAll) {
      Button("Delete All", role: .destructive) {
        Task { await files.deleteRecords(files.changes.map(\.id)) }
      }
      Button("Cancel", role: .cancel) { }
    } message: {
      Text(FileChangesReview.deleteNote + (files.unreadableChanges > 0 ? " Records that couldn’t be read stay." : ""))
    }
  }
}
