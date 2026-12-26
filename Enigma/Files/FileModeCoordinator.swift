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

  func pick() async -> [URL]? { await Self.choose(with: Self.panel()) }

  /// The picked locations, or nil if the panel was cancelled.
  static func choose(with panel: NSOpenPanel) async -> [URL]? {
    let result = if let window = NSApp.keyWindow { await panel.beginSheetModal(for: window) } else { await panel.begin() }
    return result == .OK ? panel.urls : nil
  }
}

@MainActor
final class FileModeCoordinator: ObservableObject {
  enum Activation { case menu, keyboard }
  @Published private(set) var selection: WorkspaceSelection?
  @Published private(set) var isPicking = false
  @Published private(set) var isWorking = false
  /// The last problem with files. Only its own place shows it.
  @Published private(set) var problem: FileProblem?
  /// The problem's text. One set here is about attaching or sending. Clearing it, as another chat does,
  /// leaves what Settings says.
  var error: String? {
    get { problem?.text }
    set {
      if let newValue { problem = FileProblem(text: newValue, place: .attachments) }
      else if problem?.place != .settings { problem = nil }
    }
  }
  /// A short note under the attachments, such as where a drop's images went.
  @Published private(set) var notice: String?
  /// Every task's changes that can still be undone, newest first.
  @Published private(set) var changes: [WorkspaceChangeSummary] = []
  /// Records of earlier changes that couldn't be read. They stay on disk as they are.
  @Published private(set) var unreadableChanges = 0
  /// The change waiting for an answer.
  @Published private(set) var confirmation: WorkspaceConfirmation?
  @Published var review: WorkspaceChangeSet?
  @Published var conversationID: UUID?
  @Published private(set) var protectedWrite: ProtectedWriteNotice?
  private var protectedWritePrompt: String?
  private var submittedSelection: WorkspaceSelection?
  private var activeTaskID: UUID?
  var visibleChanges: [WorkspaceChangeSummary] {
    changes.filter { change in
      if let conversationID { return change.conversationID == conversationID }
      return selection != nil && change.selection == selection
    }
  }
  var onSelectionChange: ((WorkspaceSelection?) -> Void)?
  /// Tells the reply that saved a file, wherever its Undo was.
  var onUndo: ((_ change: UUID) -> Void)?
  private let picker: any WorkspacePicking
  let journalDirectory: URL
  private var journal: WorkspaceJournalStore { WorkspaceJournalStore(directory: journalDirectory) }
  private var loading: Task<Void, Never>?
  private var lock: WorkspaceJournalLock?
  /// Temporary chats that are gone, for a task still finishing in one.
  private var discardedChats: Set<UUID> = []
  /// Temporary chats that became ordinary ones.
  private var keptChats: Set<UUID> = []
  /// Records of kept chats that still say temporary, since marking them failed.
  private var notKept: Set<UUID> = []
  private var selectionRevision = UUID()
  /// Which question `confirmation` is: two can ask the same thing.
  private var confirmationID: UUID?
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
    loading = Task { [weak self, journal, launch = Date()] in
      let found = await Task.detached(priority: .utility) {
        (lock: journal.open(now: launch), summaries: journal.summaries())
      }.value
      guard let self else { return }
      lock = found.lock
      // A task still running is listed when it ends.
      let known = Set(changes.map(\.id) + [activeWorkspace?.recordID].compactMap(\.self))
      // One undone or discarded meanwhile is gone from the disk.
      changes += found.summaries.records.filter { !known.contains($0.id) && journal.exists($0.id) }
      unreadableChanges = found.summaries.unreadable
    }
  }

  /// Returns once earlier changes are listed.
  func loadChanges() async { await loading?.value }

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

  func begin(access: FileAccessLevel, isLocal: Bool = false, prompt: String? = nil, isTemporary: Bool = false,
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
      conversationID: conversationID, isTemporary: isTemporary, writePolicy: policy)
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
    var change = await workspace.finish().summary
    if change.isTemporary, let chat = change.conversationID {
      if discardedChats.contains(chat) { delete([change.id]) }
      if keptChats.contains(chat) {
        change.isTemporary = false
        if change.count > 0 { keep([change.id]) }
      }
    }
    changes.removeAll { $0.id == change.id }
    if change.count > 0, !(change.isTemporary && change.conversationID.map(discardedChats.contains) == true) {
      changes.insert(change, at: 0)
    }
    if activeWorkspace === workspace {
      activeWorkspace = nil
      activeTaskID = nil
      isWorking = false
      if protectedWrite == nil { submittedSelection = nil }
      cancelPendingConfirmation()
    }
    return change.count > 0
  }

  func revoke() {
    activeTaskID = nil
    cancelPendingConfirmation()
    if let workspace = activeWorkspace { Task { await workspace.revoke() } }
  }

  // MARK: Review and Undo

  func problem(in place: FileProblem.Place) -> String? { problem?.place == place ? problem?.text : nil }

  func dismissProblem(in place: FileProblem.Place) {
    if problem?.place == place { problem = nil }
  }

  /// Before another review or Undo. What the composer says is about something else, and stays.
  private func clearChangeProblem() {
    if problem?.place != .attachments { problem = nil }
  }

  func review(_ change: WorkspaceChangeSummary) async {
    guard let loaded = await load(change.id) else { return }
    review = loaded
  }

  /// The change with its files' contents, or nil with `problem` set.
  func load(_ id: UUID, inSettings: Bool = false) async -> WorkspaceChangeSet? {
    clearChangeProblem()
    let journal = journal
    let loaded = await Task.detached(priority: .userInitiated) { try? journal.load(id) }.value
    if loaded == nil {
      problem = FileProblem(text: "The saved copies of these files can’t be read, so they can’t be reviewed or undone.",
                            place: inSettings ? .settings : .change(id))
    }
    return loaded
  }

  func undo(_ change: WorkspaceChangeSummary, inSettings: Bool = false) async {
    guard !isWorking else { return }
    clearChangeProblem()
    // Undone or deleted somewhere else meanwhile, such as in the chat while Settings showed it.
    guard changes.contains(where: { $0.id == change.id }) || journal.exists(change.id) else { return }
    isWorking = true
    defer { isWorking = false }
    guard let changeSet = await load(change.id, inSettings: inSettings) else { return }
    func fail(_ text: String) { problem = FileProblem(text: text, place: inSettings ? .settings : .change(change.id)) }
    let folderMissing = "Undo needs the folder these files were in. Put it back, or use Save Original… in Review."
    // Deleted, renamed, or on a drive that isn't connected: each fails here in its own way.
    guard let workspace = try? WorkspaceService(selection: changeSet.selection, accessLevel: .readWrite,
      journalDirectory: journalDirectory) else { return fail(folderMissing) }
    do {
      _ = try await workspace.undo(changeSet)
      changes.removeAll { $0.id == changeSet.id }
      review = nil
      onUndo?(changeSet.id)
    } catch FileModeError.fileNotFound, FileModeError.inactive {
      fail(folderMissing)
    } catch FileModeError.conflict {
      fail("A file has changed since this task, so nothing was undone. Save Original… in Review gets its earlier version.")
    } catch { fail(error.localizedDescription) }
  }

  /// From Settings: deletes the saved copies, so these changes can't be undone any more. The files stay as they are.
  func deleteRecords(_ ids: [UUID]) async {
    guard !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    clearChangeProblem()
    let journal = journal
    let failed = await Task.detached(priority: .userInitiated) {
      var failed: [UUID: String] = [:]
      for id in ids { do { try journal.delete(id) } catch { failed[id] = error.localizedDescription } }
      return failed
    }.value
    changes.removeAll { ids.contains($0.id) && failed[$0.id] == nil }
    if let review, ids.contains(review.id), failed[review.id] == nil { self.review = nil }
    if let reason = failed.values.first { problem = FileProblem(text: "Some saved copies couldn’t be deleted: \(reason)", place: .settings) }
  }

  // MARK: Temporary chats

  /// A temporary chat is gone, and nothing of it stays on this Mac.
  func discardChanges(inTemporaryChat id: UUID) {
    discardedChats.insert(id)
    let gone = changes.filter { $0.isTemporary && $0.conversationID == id }.map(\.id)
    guard !gone.isEmpty else { return }
    changes.removeAll { gone.contains($0.id) }
    if let review, gone.contains(review.id) { self.review = nil }
    delete(gone)
  }

  /// A temporary chat became an ordinary one, whose changes stay until they're undone.
  func keepChanges(ofTemporaryChat id: UUID) {
    keptChats.insert(id)
    let kept = changes.indices.filter { changes[$0].isTemporary && changes[$0].conversationID == id }
    for index in kept { changes[index].isTemporary = false }
    keep(kept.map { changes[$0].id })
  }

  /// Small files, so on this thread: the app may quit next.
  private func keep(_ ids: some Sequence<UUID>) {
    for id in ids {
      do {
        try journal.keep(id)
        notKept.remove(id)
      } catch {
        notKept.insert(id)
        EnigmaLog.event("A chat's file changes couldn't be kept", error: error)
      }
    }
  }

  /// Tries again to keep what couldn't be, as when the disk was full: the next launch deletes the rest.
  func saveBeforeQuit() { keep(notKept.filter(journal.exists)) }

  private func delete(_ ids: [UUID]) {
    // What can't be deleted now goes at the next launch.
    for id in ids { try? journal.delete(id) }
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

  func confirm(_ change: WorkspaceConfirmation) async -> Bool {
    guard isWorking, confirmationContinuation == nil, !Task.isCancelled else { return false }
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        confirmation = change
        confirmationID = id
        confirmationOpening.start()
        confirmationContinuation = continuation
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        // This can run after the question was answered and the next one opened.
        guard let self, confirmationID == id else { return }
        cancelPendingConfirmation()
      }
    }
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
