import AppKit
import Combine
import Foundation

@MainActor
protocol WorkspacePicking {
  func pick() async -> [URL]?
}

@MainActor
struct FinderWorkspacePicker: WorkspacePicking {
  static func panel() -> NSOpenPanel {
    let panel = NSOpenPanel()
    panel.title = "Choose files or a folder"
    panel.message = "File Mode can access only the locations you attach."
    panel.prompt = "Attach"
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.resolvesAliases = true
    panel.canCreateDirectories = false
    return panel
  }

  func pick() async -> [URL]? {
    let panel = Self.panel()
    return await withCheckedContinuation { continuation in
      if let window = NSApp.keyWindow {
        panel.beginSheetModal(for: window) { result in
          continuation.resume(returning: result == .OK ? panel.urls : nil)
        }
      } else {
        panel.begin { result in continuation.resume(returning: result == .OK ? panel.urls : nil) }
      }
    }
  }
}

@MainActor
final class FileModeCoordinator: ObservableObject {
  enum Activation { case menu, keyboard }
  @Published private(set) var selection: WorkspaceSelection?
  @Published private(set) var isPicking = false
  @Published private(set) var isWorking = false
  @Published var error: String?
  /// A short note under the attachments, such as where a drop's images went.
  @Published private(set) var notice: String?
  @Published private(set) var changes: [WorkspaceChangeSet] = []
  /// The change waiting for an answer.
  @Published private(set) var confirmation: WorkspaceConfirmation?
  @Published var review: WorkspaceChangeSet?
  @Published var conversationID: UUID?
  @Published private(set) var protectedWrite: ProtectedWriteNotice?
  private var protectedWritePrompt: String?
  private var submittedSelection: WorkspaceSelection?
  private var activeTaskID: UUID?
  var visibleChanges: [WorkspaceChangeSet] {
    changes.filter { change in
      if let conversationID { return change.conversationID == conversationID }
      return selection != nil && change.selection == selection
    }
  }
  var onSelectionChange: ((WorkspaceSelection?) -> Void)?
  private let picker: any WorkspacePicking
  let journalDirectory: URL
  private var selectionRevision = UUID()
  private var confirmationContinuation: CheckedContinuation<Bool, Never>?
  private var confirmationOpening = CardOpening()
  private var activeWorkspace: WorkspaceService?

  init(picker: any WorkspacePicking = FinderWorkspacePicker(),
       journalDirectory: URL = WorkspaceService.defaultJournalDirectory,
       grantDelay: Duration = CardOpening.standardDelay) {
    self.picker = picker
    confirmationOpening.delay = grantDelay
    self.journalDirectory = journalDirectory
    // Discovery reads app-owned recovery metadata only, never attached files.
    changes = WorkspaceService.savedChanges(in: journalDirectory)
  }

  func activate(from source: Activation) async {
    guard !isPicking, !isWorking else { return }
    isPicking = true
    let revision = selectionRevision
    defer { isPicking = false }
    guard let urls = await picker.pick(), !urls.isEmpty, selectionRevision == revision else { return }
    do { try attach(urls) } catch { self.error = error.localizedDescription }
  }

  /// Add picked or dropped locations (F4). `imagesAsFiles` notes that a drop's
  /// images went here as files. Throws without changing the selection.
  func attach(_ urls: [URL], imagesAsFiles: Bool = false) throws {
    // Selecting more locations is an explicit additional grant. Deduplicate canonical URLs.
    var attachments = selection?.attachments ?? []
    for url in urls {
      let attachment = try WorkspaceAttachment.select(url)
      if !attachments.contains(where: { $0.url == attachment.url }) { attachments.append(attachment) }
    }
    // Count after normalizing: a file inside an attached folder is covered by that folder.
    let normalized = WorkspaceSelection.normalized(attachments)
    guard normalized.attachments.count <= WorkspaceSelection.attachmentLimit else { throw FileModeError.tooManyAttachments }
    protectedWrite = nil
    protectedWritePrompt = nil
    selection = normalized
    selectionRevision = UUID()
    error = nil
    notice = imagesAsFiles ? "The images were attached to File Mode as files." : nil
    onSelectionChange?(selection)
  }

  func remove(id: UUID) {
    guard !isWorking else { return }
    selectionRevision = UUID()
    protectedWrite = nil
    protectedWritePrompt = nil
    let attachments = selection?.attachments.filter { $0.id != id } ?? []
    selection = attachments.isEmpty ? nil : WorkspaceSelection(attachments: attachments)
    error = nil
    notice = nil
    onSelectionChange?(selection)
  }

  func restoreSelection(_ selection: WorkspaceSelection?) {
    cancelPendingConfirmation()
    selectionRevision = UUID()
    self.selection = selection
    submittedSelection = nil
    protectedWrite = nil
    protectedWritePrompt = nil
    error = nil
    notice = nil
    // Bookmark scopes open only when the user sends a File Mode request.
  }

  func begin(access: FileAccessLevel, isLocal: Bool = false, prompt: String? = nil,
             cloudAvailability: @escaping WorkspaceWritePolicy.CloudCheck = { .unavailable(reason: "Codex is not configured.") }) throws -> AgentFileTools {
    guard let selection, !isWorking, !isPicking else { throw FileModeError.inactive }
    let taskID = UUID()
    let probe = FileEditingCloudProbe(check: cloudAvailability)
    let revision = selectionRevision
    let policy: WorkspaceWritePolicy = isLocal ? .local(cloudAvailability: { await probe.availability() },
      notice: { [weak self] notice in
        await self?.recordProtectedWrite(notice, prompt: prompt, taskID: taskID, revision: revision)
      }) : .cloud
    let workspace = try WorkspaceService(selection: selection, accessLevel: access, journalDirectory: journalDirectory,
      conversationID: conversationID, writePolicy: policy)
    activeWorkspace = workspace
    activeTaskID = taskID
    isWorking = true
    protectedWrite = nil
    protectedWritePrompt = nil
    error = nil
    return AgentFileTools(workspace: workspace, confirm: { [weak self] change in
      await self?.confirm(change) ?? false
    })
  }

  /// Clear the next draft without revoking the already-created request workspace.
  func consumeSelection(for workspace: WorkspaceService) {
    guard activeWorkspace === workspace, isWorking else { return }
    submittedSelection = selection
    selection = nil
    notice = nil
    onSelectionChange?(nil)
  }

  /// Returns whether the task changed any files.
  @discardableResult
  func finish(workspace: WorkspaceService) async -> Bool {
    let changeSet = await workspace.finish()
    if changeSet.count > 0 {
      changes.removeAll { $0.id == changeSet.id }
      changes.insert(changeSet, at: 0)
    }
    if activeWorkspace === workspace {
      activeWorkspace = nil
      activeTaskID = nil
      isWorking = false
      if protectedWrite == nil { submittedSelection = nil }
      cancelPendingConfirmation()
    }
    return changeSet.count > 0
  }

  func revoke() {
    activeTaskID = nil
    cancelPendingConfirmation()
    if let workspace = activeWorkspace { Task { await workspace.revoke() } }
  }

  func undo(_ changeSet: WorkspaceChangeSet) async {
    guard !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      let workspace = try WorkspaceService(selection: changeSet.selection, accessLevel: .readWrite,
        journalDirectory: journalDirectory)
      _ = try await workspace.undo(changeSet)
      changes.removeAll { $0.id == changeSet.id }
      review = nil
      error = nil
    } catch FileModeError.fileNotFound {
      self.error = "Undo needs the folder these files were in. Put it back, then try again."
    } catch { self.error = error.localizedDescription }
  }

  private func recordProtectedWrite(_ notice: ProtectedWriteNotice, prompt: String?, taskID: UUID, revision: UUID) {
    guard activeTaskID == taskID, selectionRevision == revision else { return }
    protectedWrite = notice
    protectedWritePrompt = prompt
  }

  /// The files a Codex question is about: the attached ones, or those of the task a protected edit
  /// stopped, which its send already took from the composer.
  var codexSelection: WorkspaceSelection? {
    if case .cloudRequired = protectedWrite { submittedSelection ?? selection } else { selection }
  }

  /// Called only by the existing cloud consent action. Supplies a draft, never sends a request.
  func prepareProtectedCloudDraft() -> (prompt: String, modelID: String)? {
    guard !isWorking, case .cloudRequired(_, let modelID) = protectedWrite,
          let prompt = protectedWritePrompt else { return nil }
    protectedWrite = nil
    protectedWritePrompt = nil
    // The existing explicit cloud-consent action restores the original attachments.
    if let submittedSelection {
      selection = submittedSelection
      self.submittedSelection = nil
      onSelectionChange?(selection)
    }
    return (prompt, modelID)
  }

  private func confirm(_ change: WorkspaceConfirmation) async -> Bool {
    guard isWorking, confirmationContinuation == nil, !Task.isCancelled else { return false }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        confirmation = change
        confirmationOpening.start()
        confirmationContinuation = continuation
      }
    } onCancel: { Task { @MainActor [weak self] in self?.cancelPendingConfirmation() } }
  }

  /// The user's answer to the card for `asked`. As on permission cards, a click meant for the card
  /// before it never approves this one.
  func answerConfirmation(_ approved: Bool, to asked: WorkspaceConfirmation? = nil) {
    guard asked == nil || asked == confirmation, !approved || confirmationOpening.acceptsGrants else { return }
    let continuation = confirmationContinuation
    confirmationContinuation = nil
    confirmation = nil
    continuation?.resume(returning: approved)
  }

  private func cancelPendingConfirmation() { answerConfirmation(false) }
}
