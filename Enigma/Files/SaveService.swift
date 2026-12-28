import AppKit
import Combine
import Foundation

enum SaveContent: Equatable, Sendable {
  /// Written as given, or converted for .docx, .pdf and .rtf. `language` is a code block's tag.
  case text(String, language: String? = nil)
  /// A reply's Markdown.
  case markdown(String)
  /// A document's words, in which nothing is Markdown. `hasParagraphs` puts space after each line.
  case words(String, hasParagraphs: Bool)

  var raw: String {
    switch self {
    case .text(let text, _), .markdown(let text), .words(let text, _): text
    }
  }
}

struct SavedFile: Equatable, Sendable {
  let name: String
  /// "Documents › Enigma", "MyProject" or "MyProject › scripts".
  let folderName: String
  let url: URL
  let changeSetID: UUID
  /// Why it was saved as Markdown.
  var typeNote: String?
  /// Why it is in Enigma's folder instead of the attached one.
  var folderNote: String?
  /// It took the place of this chat's earlier save.
  var isReplacement = false
  var note: String? { typeNote ?? folderNote }
}

/// Where a reply's files go (spec §2).
enum SaveDestination: Equatable, Sendable {
  case enigmaFolder(note: String? = nil)
  case attached(WorkspaceAttachment)

  /// `reply` may be the reply still being written, which the chat doesn't hold yet.
  static func resolve(for reply: UUID, in session: ChatSession) -> SaveDestination {
    let end = session.messages.firstIndex { $0.id == reply } ?? session.messages.endIndex
    guard let folders = session.messages[..<end].last(where: { $0.saveFolders?.isEmpty == false })?.saveFolders else { return .enigmaFolder() }
    if let folder = folders.first(where: { (try? $0.resolve()) != nil }) { return .attached(folder) }
    return .enigmaFolder(note: "\(folders[0].name) isn't available, so it was saved in \(SaveFolder.standardName).")
  }
}

/// Enigma can't write in its own save folder, so the person can pick another.
struct SaveFolderDenied: LocalizedError {
  static let advice = "Choose another folder, or allow Enigma in System Settings › Privacy & Security › Files and Folders."
  let folderName: String
  var errorDescription: String? { "Enigma can't save to \(folderName)." }
}

/// Enigma's own save folder, and the Settings row that changes it (spec §1).
@MainActor
final class SaveFolder: ObservableObject {
  static let bookmarkKey = "saveFolder.bookmark"
  nonisolated static let standardName = "Documents › Enigma"
  /// A test host never gets the person's own Documents.
  static let shared = SaveFolder(defaults: EnigmaStorage.defaults,
    standard: (TestHost.isActive ? EnigmaStorage.applicationSupport : URL.homeDirectory)
      .appending(path: "Documents/Enigma", directoryHint: .isDirectory))

  private let defaults: UserDefaults
  private let standard: URL
  private let picker: any WorkspacePicking
  /// The folder chosen in place of the standard one, which may be gone by now.
  @Published private var chosen: WorkspaceAttachment?
  private var isChoosing = false

  init(defaults: UserDefaults, standard: URL, picker: (any WorkspacePicking)? = nil) {
    self.defaults = defaults
    self.standard = standard
    self.picker = picker ?? SaveFolderPicker()
    chosen = defaults.data(forKey: Self.bookmarkKey).flatMap { try? JSONDecoder().decode(WorkspaceAttachment.self, from: $0) }
  }

  /// The chosen folder while it is still where it was: one that moved is never followed.
  private var available: WorkspaceAttachment? { chosen.flatMap { (try? $0.resolve()) == nil ? nil : $0 } }

  /// The folder files go to, shortened with `~`.
  var path: String { ((available?.url ?? standard).path as NSString).abbreviatingWithTildeInPath }
  /// "The chosen folder is missing…", while it is.
  var notice: String? {
    chosen != nil && available == nil ? "The chosen folder is missing. Files go to \(Self.standardName)." : nil
  }
  var isCustom: Bool { chosen != nil }

  /// Change…: asks for a folder, in one panel at a time. False if none was chosen.
  func change() async -> Bool {
    guard !isChoosing else { return false }
    isChoosing = true
    defer { isChoosing = false }
    guard let url = await picker.pick()?.first, let folder = try? WorkspaceAttachment.select(url), folder.isDirectory,
          let data = try? JSONEncoder().encode(folder) else { return false }
    defaults.set(data, forKey: Self.bookmarkKey)
    chosen = folder
    return true
  }

  func useDefault() {
    defaults.removeObject(forKey: Self.bookmarkKey)
    chosen = nil
  }

  /// The folder to save in and its name on a card. The standard one is made here, by the first save
  /// that needs it. macOS may be asking about Documents meanwhile, so none of it waits on the main thread.
  fileprivate func open() async throws -> (folder: WorkspaceAttachment, name: String) {
    if let available { return (available, available.name) }
    let standard = standard
    do {
      let folder = try await Task.detached(priority: .userInitiated) {
        try FileManager.default.createDirectory(at: standard, withIntermediateDirectories: true)
        return try WorkspaceAttachment.select(standard)
      }.value
      return (folder, Self.standardName)
    } catch { throw SaveFolderDenied(folderName: Self.standardName) }
  }
}

/// Asks for the folder Enigma saves in.
struct SaveFolderPicker: WorkspacePicking {
  static func panel() -> NSOpenPanel {
    let panel = NSOpenPanel()
    panel.title = "Choose a folder"
    panel.message = "Enigma saves files you ask for in this folder."
    panel.prompt = "Use This Folder"
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    return panel
  }

  func pick() async -> [URL]? { await FinderWorkspacePicker.choose(with: Self.panel()) }
}

/// Opens saved files and shows them in Finder.
struct SavedFileOpener: Sendable {
  var open: @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.open($0) }
  var showInFinder: @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
}

/// A save's final name, type and place, worked out before anything is asked or written.
struct SavePlan: Equatable, Sendable {
  let name: String
  let type: SaveFileType
  let folder: String?
  /// The extension asked for, for the fence around code saved as Markdown.
  let requestedSuffix: String
  /// The path inside the destination.
  var path: String { (folder.map { $0 + "/" } ?? "") + name }

  init(name: String, folder: String?, destination: SaveDestination) throws {
    let cleaned = SaveName.cleaned(name)
    let isAttached = if case .attached = destination { true } else { false }
    type = SaveFileType.resolve(name: cleaned, in: isAttached ? .attachedFolder : .enigmaFolder)
    requestedSuffix = SaveFileType.suffix(of: cleaned).lowercased()
    if case .markdownFallback = type { self.name = SaveFileType.markdownName(for: cleaned) } else { self.name = cleaned }
    self.folder = try folder.flatMap(Self.subfolder)
  }

  /// One visible folder, or nil for none.
  private static func subfolder(_ folder: String) throws -> String? {
    let folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !folder.isEmpty else { return nil }
    guard !folder.contains("/"), !folder.hasPrefix(".") else { throw WorkspaceService.oneFolderOnly }
    let cleaned = SaveName.cleaned(folder)
    // To Finder, a folder called `Tool.app` is a program.
    let suffix = SaveFileType.suffix(of: cleaned).folding(options: .caseInsensitive, locale: nil)
    guard !SaveFileType.launcherExtensions.contains(suffix) else {
      throw FileModeError.operation("Enigma doesn't save into .\(suffix) folders.")
    }
    return cleaned
  }

  var typeNote: String? { if case .markdownFallback(let reason) = type { reason } else { nil } }

  /// The file's bytes.
  func data(for content: SaveContent, with renderer: SaveDocumentRenderer) throws -> Data {
    let raw = content.raw
    let tooLarge = FileModeError.operation("This file is too large to save (over 2 MB).")
    guard raw.utf8.count <= WorkspaceAccess.fileLimit else { throw tooLarge }
    let data = switch type {
    case .docx, .pdf: try SaveDocumentRenderer.document(type, content, with: renderer)
    case .rtf: try WorkspaceDocument.create(path: name, content: raw)
    case .text, .markdownFallback: Data((fence(for: content).map { Self.fenced(raw, tag: $0) } ?? raw).utf8)
    }
    guard data.count <= WorkspaceAccess.fileLimit else { throw tooLarge }
    return data
  }

  /// The tag for code that ended up in a Markdown file, which would read wrongly as prose.
  private func fence(for content: SaveContent) -> String? {
    guard case .text(_, let language) = content else { return nil }
    if typeNote == SaveFileType.unknownReason(requestedSuffix) { return language ?? requestedSuffix }
    guard let language, SaveFileType.suffix(of: name).lowercased() == "md", SaveFileType.extension(forLanguage: language) == nil else { return nil }
    return language
  }

  private static func fenced(_ code: String, tag: String) -> String {
    // Longer than any run of backticks inside, which would end it early.
    let longest = code.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
    let fence = String(repeating: "`", count: max(3, longest + 1))
    return "\(fence)\(tag.filter { $0 != "`" && !$0.isWhitespace })\n\(code)\(code.hasSuffix("\n") ? "" : "\n")\(fence)\n"
  }
}

/// Saves answers as files (F39), through File Mode's verified writes, recovery copies and Undo.
@MainActor
final class SaveService: ObservableObject {
  /// The protected new file waiting for an answer. Only `asking` sets it.
  @Published private(set) var approval: SaveApproval?
  private lazy var asking = PendingAsk<SaveApproval, Bool> { [weak self] in self?.approval = $0 }
  let folder: SaveFolder
  let files: FileModeCoordinator
  let opener: SavedFileOpener
  private let renderer: SaveDocumentRenderer

  init(folder: SaveFolder, files: FileModeCoordinator, renderer: SaveDocumentRenderer = SaveDocumentRenderer(),
       opener: SavedFileOpener = SavedFileOpener()) {
    self.folder = folder
    self.files = files
    self.renderer = renderer
    self.opener = opener
  }

  /// `replacingSaved` lets a save replace this chat's own earlier, unchanged save of the same name.
  /// Never asks: whoever calls this has the person's click, or their answer to `mayCreate`.
  func save(name: String, content: SaveContent, folder: String? = nil, destination: SaveDestination,
            conversationID: UUID, replacingSaved: Bool = false, isTemporary: Bool = false) async throws -> SavedFile {
    let plan = try SavePlan(name: name, folder: folder, destination: destination)
    let data = try await data(for: content, plan)
    let place = try await open(destination, conversationID: conversationID, isTemporary: isTemporary)
    do {
      let file = try await write(data, plan, to: place, replacingSaved: replacingSaved)
      await files.finish(workspace: place.workspace)
      return file
    } catch {
      await files.finish(workspace: place.workspace)
      throw error
    }
  }

  /// A folder open for saving. `files.finish` closes it, and lists what was saved for Undo.
  struct Place: Sendable {
    let workspace: WorkspaceService
    fileprivate let attachment: WorkspaceAttachment
    fileprivate let name: String
    fileprivate let folderNote: String?
    fileprivate let isEnigmas: Bool
  }

  func open(_ destination: SaveDestination, conversationID: UUID, isTemporary: Bool) async throws -> Place {
    let attachment: WorkspaceAttachment, name: String, folderNote: String?, isEnigmas: Bool
    switch destination {
    case .attached(let folder): (attachment, name, folderNote, isEnigmas) = (folder, folder.name, nil, false)
    case .enigmaFolder(let note):
      (attachment, name) = try await folder.open()
      (folderNote, isEnigmas) = (note?.replacingOccurrences(of: SaveFolder.standardName, with: name), true)
    }
    let journalDirectory = files.journalDirectory
    do {
      let workspace = try await Task.detached(priority: .userInitiated) {
        try WorkspaceService(selection: WorkspaceSelection(attachments: [attachment]), accessLevel: .readWrite,
                             journalDirectory: journalDirectory, conversationID: conversationID, isTemporary: isTemporary,
                             writePolicy: .approved)
      }.value
      return Place(workspace: workspace, attachment: attachment, name: name, folderNote: folderNote, isEnigmas: isEnigmas)
    } catch { throw isEnigmas ? denied(attachment, name, error) : error }
  }

  func write(_ content: SaveContent, _ plan: SavePlan, to place: Place, replacingSaved: Bool) async throws -> SavedFile {
    try await write(data(for: content, plan), plan, to: place, replacingSaved: replacingSaved)
  }

  private func data(for content: SaveContent, _ plan: SavePlan) async throws -> Data {
    let renderer = renderer
    // A long document takes a moment to lay out.
    let data = try await Task.detached(priority: .userInitiated) { try plan.data(for: content, with: renderer) }.value
    try Task.checkCancellation()
    return data
  }

  private func write(_ data: Data, _ plan: SavePlan, to place: Place, replacingSaved: Bool) async throws -> SavedFile {
    do {
      let path = try await writeUnderFreeName(data, plan, in: place.workspace, replacingSaved: replacingSaved)
      let change = await place.workspace.changeSet()
      return SavedFile(name: (path as NSString).lastPathComponent,
                       folderName: path.contains("/") ? place.name + " › " + (path as NSString).deletingLastPathComponent : place.name,
                       url: place.attachment.url.appending(path: path, directoryHint: .notDirectory), changeSetID: change.id,
                       typeNote: plan.typeNote, folderNote: place.folderNote, isReplacement: change.changes.first?.before.data != nil)
    } catch { throw place.isEnigmas ? denied(place.attachment, place.name, error) : error }
  }

  /// `error`, or that Enigma can't write in its own save folder, if that is why.
  private func denied(_ folder: WorkspaceAttachment, _ name: String, _ error: any Error) -> any Error {
    guard !(error is CancellationError) else { return error }
    // Inactive: macOS refused to open it.
    return error as? FileModeError == .inactive || access(folder.url.path, R_OK | W_OK | X_OK) != 0 ? SaveFolderDenied(folderName: name) : error
  }

  /// Only the name asked for may be replaced.
  private func writeUnderFreeName(_ data: Data, _ plan: SavePlan, in workspace: WorkspaceService, replacingSaved: Bool) async throws -> String {
    try await SaveName.firstFree(plan.name) { name in
      try await workspace.save(data, named: name, in: plan.folder, replacingSaved: replacingSaved && name == plan.name)
    }
  }

  // MARK: Asking first

  /// Whether a model may create this file: asks when its name could change how other software in an
  /// attached folder behaves (spec §3.3), or it could run by itself, as a login item does. Stop counts as Don't Create.
  func mayCreate(_ plan: SavePlan, in destination: SaveDestination) async -> Bool {
    guard case .attached(let attachment) = destination,
          case let path = attachment.url.path + "/" + plan.path,
          WorkspaceWriteClassifier.classifyNewFile(path: path) == .protectedWrite
            || WorkspaceWriteClassifier.canRunCode(path: path) else { return true }
    return await asking.ask(SaveApproval(id: UUID(), title: "Create \(plan.name) in \(attachment.name)?", detail: plan.path)) ?? false
  }

  /// A click meant for the card before this one never creates a file.
  func answer(_ create: Bool, to approval: UUID) { asking.answer(create, to: approval, allows: create) }
}

/// One save, kept on its card so Choose Folder… can try it again.
struct SaveRequest: Equatable, Sendable {
  var name: String
  var content: SaveContent
  var folder: String?
  var destination: SaveDestination
  var conversationID: UUID
  var replacingSaved = false
}

extension ChatViewModel {
  /// A reply's Save menu.
  func saveReply(_ reply: UUID, as format: SaveReplyFormat) async {
    guard let session = session(holding: reply), let message = session.messages.first(where: { $0.id == reply }) else { return }
    let markdown = SaveName.withoutFileNotice(message.content)
    let content: SaveContent = format == .plainText ? .text(ChatCopy.plainText(ChatMarkdown.blocks(markdown))) : .markdown(markdown)
    await save(SaveRequest(name: SaveName.reply(markdown) + "." + format.suffix, content: content,
                           destination: .resolve(for: reply, in: session), conversationID: session.id), on: reply)
  }

  /// A code block's Save button, which saves what Copy copies.
  @discardableResult
  func saveCode(_ code: String, language: String?, textAbove: String?, in reply: UUID) async -> Bool {
    guard let session = session(holding: reply) else { return false }
    let (name, isFallback) = SaveName.codeName(code, language: language, textAbove: textAbove)
    let content = SaveContent.text(ChatCopy.copyableCode(code, language: language), language: isFallback ? language ?? "" : nil)
    let saved = await save(SaveRequest(name: name, content: content, destination: .resolve(for: reply, in: session),
                                       conversationID: session.id), on: reply)
    return (try? saved.get()) != nil
  }

  /// `save_file`, for the reply being written.
  func saveForModel(name: String, content: String, folder: String?, reply: UUID, in sessionID: UUID) async -> AgentToolResult {
    guard let session = sessions.first(where: { $0.id == sessionID }).map(withoutReplacedMessages) else { return SaveTools.stopped }
    let request = SaveRequest(name: name, content: .text(content), folder: folder, destination: .resolve(for: reply, in: session),
                              conversationID: sessionID, replacingSaved: true)
    do {
      let plan = try SavePlan(name: name, folder: folder, destination: request.destination)
      guard await saves.mayCreate(plan, in: request.destination) else {
        guard !Task.isCancelled, case .attached(let attachment) = request.destination else { return SaveTools.stopped }
        return AgentToolResult(text: ToolDeadline.hasPassed
          ? "The user didn't answer in time, so \(plan.path) wasn't created in \(attachment.name)."
          : "The user didn't allow creating \(plan.path) in \(attachment.name).", success: false)
      }
    } catch {
      // Refused below too, where the card says why.
    }
    switch await save(request, on: reply) {
    case .success(let file): return AgentToolResult(text: SaveTools.result(file), success: true)
    case .failure(let error):
      return AgentToolResult(text: error.localizedDescription + (error is SaveFolderDenied ? " " + SaveFolderDenied.advice : ""), success: false)
    }
  }

  /// Where a File Mode task saves new files when no folder is attached.
  func newFileOutput(for reply: UUID, in sessionID: UUID) -> FileTaskOutput {
    let destination = sessions.first { $0.id == sessionID }.map { SaveDestination.resolve(for: reply, in: withoutReplacedMessages($0)) }
    return FileTaskOutput(saves: saves, destination: destination ?? .enigmaFolder(), conversationID: sessionID, isTemporary: isTemporary(sessionID))
  }

  /// The task is over: what its changed copies lack, above the reply, and a card for each new file.
  func showNewFiles(of output: FileTaskOutput, on reply: UUID) async {
    files.onUndo = { [weak self] in self?.showUndone($0) }
    // As in `save`: Stop can take the reply away after a file was written.
    let cards = await output.finish(keeping: !Task.isCancelled || session(holding: reply) != nil)
    if let note = output.note { putAbove(note, in: reply) }
    for card in cards { showSaveCard(card, on: reply) }
  }

  /// A button on a saved-file card.
  func perform(_ action: SaveCard.Action, onSaveCard id: UUID) async {
    guard let reply = sessions.lazy.flatMap(\.messages).first(where: { $0.saveCards?.contains { $0.id == id } == true }),
          let card = reply.saveCards?.first(where: { $0.id == id }), card.actions.contains(action) else { return }
    switch action {
    case .open: if let file = card.file { saves.opener.open(file.url) }
    case .showInFinder: if let file = card.file { saves.opener.showInFinder(file.url) }
    case .undo: await undo(card, on: reply.id)
    case .chooseFolder:
      guard let request = card.failed, await saves.folder.change() else { return }
      await save(request, on: reply.id, replacing: id)
    }
  }

  private func undo(_ card: SaveCard, on reply: UUID) async {
    // One change at a time, as everywhere in File Mode.
    guard let file = card.file, !files.isWorking else { return }
    var card = card
    if let change = files.changes.first(where: { $0.id == file.changeSetID }) {
      await files.undo(change)
      // Once undone, `showUndone` has changed the card.
      guard files.changes.contains(where: { $0.id == change.id }) else { return }
      card.details = SaveCard(file).details + [files.problem(in: .change(change.id)) ?? "This couldn't be undone."]
      // Said here, not over the composer as well.
      files.dismissProblem(in: .change(change.id))
    } else {
      card.details.append("This was already undone, or its saved copy was deleted.")
      card.actions.removeAll { $0 == .undo }
    }
    showSaveCard(card, on: reply, replacing: card.id)
  }

  /// A save was undone: on its card, above the composer or in Settings.
  private func showUndone(_ change: UUID) {
    for reply in sessions.flatMap(\.messages) {
      for card in reply.saveCards ?? [] where card.file?.changeSetID == change {
        showSaveCard(card.undone, on: reply.id, replacing: card.id)
      }
    }
  }

  /// Saves, and shows the outcome on the reply.
  @discardableResult
  private func save(_ request: SaveRequest, on reply: UUID, replacing card: UUID? = nil) async -> Result<SavedFile, any Error> {
    files.onUndo = { [weak self] in self?.showUndone($0) }
    do {
      let file = try await saves.save(name: request.name, content: request.content, folder: request.folder,
                                      destination: request.destination, conversationID: request.conversationID,
                                      replacingSaved: request.replacingSaved, isTemporary: isTemporary(request.conversationID))
      // Stop came after the write and took the reply with it, so the file goes back too: nothing
      // in the chat would show it.
      if Task.isCancelled, session(holding: reply) == nil, let change = files.changes.first(where: { $0.id == file.changeSetID }) {
        await files.undo(change)
        return .failure(CancellationError())
      }
      showSaveCard(SaveCard(file), on: reply, replacing: card)
      return .success(file)
    } catch {
      if !(error is CancellationError) { showSaveCard(SaveCard(request, error), on: reply, replacing: card) }
      return .failure(error)
    }
  }

  private func session(holding reply: UUID) -> ChatSession? { sessions.first { $0.messages.contains { $0.id == reply } } }
}
