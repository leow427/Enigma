import Foundation
import CryptoKit

struct WorkspaceFileState: Codable, Equatable, Sendable {
  var data: Data?
  let mode: UInt16
  var attributes: [String: Data] = [:]
  var permissions: WorkspaceFilePermissions? = nil
  var createdBySpotlight: Bool? = nil
  /// Creation date (seconds, nanoseconds) and Finder's hidden flag. Nil in records from before 0.13.4.
  var created: [Int]? = nil
  var hidden: Bool? = nil

  /// The same file holding other bytes.
  func with(_ data: Data) -> Self {
    var value = self
    value.data = data
    return value
  }

  /// This state's bytes, keeping any metadata changed since `after` was written (tags, dates, permissions).
  func keepingMetadata(_ current: Self, changedSince after: Self) -> Self {
    var attributes = self.attributes
    for key in Set(current.attributes.keys).union(after.attributes.keys) where current.attributes[key] != after.attributes[key] {
      attributes[key] = current.attributes[key]
    }
    return Self(data: data, mode: current.mode == after.mode ? mode : current.mode, attributes: attributes,
      permissions: current.permissions == after.permissions ? permissions : current.permissions,
      createdBySpotlight: createdBySpotlight, created: created ?? current.created,
      hidden: current.hidden == after.hidden ? hidden : current.hidden)
  }
}

struct WorkspaceChange: Codable, Equatable, Sendable, Identifiable {
  var id: String { path }
  let path: String
  var before: WorkspaceFileState
  var after: WorkspaceFileState
  var absolutePath: String? = nil
  /// What the file held before the last edit of this task; a crash mid-edit can leave it on disk.
  var previousHash: Data? = nil
  /// Where this task moved the file that was here.
  var movedTo: String? = nil
  /// True when Enigma made the folder this file is in, which Undo removes once it is empty (F39).
  var createdFolder: Bool? = nil
  static func hash(_ data: Data?) -> Data { data.map { Data(SHA256.hash(data: $0)) } ?? Data() }
  /// The file as it was before the task, for when Undo can't put it back.
  func saveOriginal(to url: URL) throws { try before.data?.write(to: url, options: .atomic) }
  var kind: String { before.data == nil ? "Created" : after.data == nil ? "Deleted" : "Edited" }
}

struct WorkspaceChangeSet: Codable, Equatable, Sendable, Identifiable {
  let id: UUID
  let selection: WorkspaceSelection
  var changes: [WorkspaceChange]
  var conversationID: UUID? = nil
  var isUndone = false
  var createdAt: Date? = nil
  /// True for a chat that isn't saved.
  var isTemporary: Bool? = nil
  var count: Int { changes.filter { $0.before != $0.after }.count }

  var summary: WorkspaceChangeSummary {
    WorkspaceChangeSummary(id: id, selection: selection, count: count, conversationID: conversationID,
      createdAt: createdAt, isTemporary: isTemporary == true)
  }
}

enum WorkspaceMutation: Sendable {
  case create(path: String, content: String)
  case write(path: String, content: String)
  case append(path: String, content: String)
  case patch(path: String, old: String, new: String)
  case move(from: String, to: String)
  case delete(path: String)
  /// Ready-made bytes for a new file, or for this chat's own earlier save that nobody has changed
  /// since. Only the app makes one of these: no model tool does (F39).
  case saveData(path: String, data: Data, replacingSaved: Bool)
}

/// One folder's entries; a folder's name ends in a slash.
struct WorkspaceListing: Equatable, Sendable {
  var entries: [String] = []
  var hasMore = false
}

struct WorkspaceSearchResult: Equatable, Sendable {
  var matches: [String] = []
  /// A limit, or a folder that can't be read, left something out.
  var isTruncated = false
  /// Cloud tasks only: files by a secret's usual name, whose text wasn't searched.
  var secretFilesSkipped = 0
  var notDownloaded = 0
  /// Files over the size a search reads.
  var tooLarge = 0
  /// PDFs with no typed text, whose pictures a search doesn't read (F44).
  var scansSkipped = 0
  /// PDFs searched without their pages that are pictures.
  var scansPartlySearched = 0
  var bytesRead = 0
}

/// Shared authority for both agents. No model or provider gets a FileManager or shell handle.
/// Each journal is persisted before any write; the pending after-image makes crash recovery
/// possible even when the app exits between a rename and the final journal update.
actor WorkspaceService {
  nonisolated let selection: WorkspaceSelection
  nonisolated let accessLevel: FileAccessLevel
  /// The id of this task's record.
  nonisolated let recordID = UUID()
  private let access: WorkspaceAccess
  private let store: WorkspaceJournalStore
  /// The contents this task's record has on disk; nil while it has no record.
  private var stored: Set<String>?
  private var journal: WorkspaceChangeSet
  private enum Phase {
    case open
    /// One edit is under way, perhaps waiting for an answer.
    case editing
    /// Stopped, finished, or broken by an edit that couldn't be put back.
    case closed
  }
  private var phase = Phase.open
  /// What the task has seen, by a file's real path: two names for one file are one entry.
  private var observed: [String: WorkspaceObservation] = [:]
  /// The last PDF's or Word file's text, so its next page doesn't extract it all again.
  private var extracted: (path: String, hash: Data, result: Extraction)?
  /// Apart from `extracted`, which a search replaces: reading pictures takes much longer (F44).
  private var scannedTexts = ScannedTextCache()
  /// One PDF's pictures are read at a time. A second request waits, and may find what it needs.
  private var scanning: Task<DocumentText?, any Error>?
  private(set) var extractionCount = 0
  /// Whether the user let this task change a settings file. Asked once each in a task: asking again
  /// after "no" would only wear them down.
  private var settingsAnswers: [String: Bool] = [:]
  private var searchReadHandler: (@Sendable () -> Void)?
  private let writePolicy: WorkspaceWritePolicy
  /// Reads the pages of a scanned PDF on this Mac (F44).
  private let scanReader: any ScreenOCRReading
  /// Read from earlier records at the first write.
  private var knownOrigins: [String: Set<Data>]?
  private let failureAfterWrite: (@Sendable (Int) throws -> Void)?

  init(selection: WorkspaceSelection, accessLevel: FileAccessLevel,
       journalDirectory: URL = WorkspaceService.defaultJournalDirectory,
       conversationID: UUID? = nil, isTemporary: Bool = false,
       writePolicy: WorkspaceWritePolicy = .cloud,
       scanReader: any ScreenOCRReading = ScreenOCRService(),
       failureAfterWrite: (@Sendable (Int) throws -> Void)? = nil) throws {
    self.selection = selection
    self.accessLevel = accessLevel
    access = try WorkspaceAccess(selection: selection)
    store = WorkspaceJournalStore(directory: journalDirectory)
    journal = WorkspaceChangeSet(id: recordID, selection: selection, changes: [], conversationID: conversationID, createdAt: Date(),
      isTemporary: isTemporary ? true : nil)
    self.failureAfterWrite = failureAfterWrite
    self.writePolicy = writePolicy
    self.scanReader = scanReader
  }

  static var defaultJournalDirectory: URL {
    EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/File Changes", directoryHint: .isDirectory)
  }

  func changeSet() -> WorkspaceChangeSet { journal }
  func revoke() {
    phase = .closed
    scanning?.cancel()
  }
  func finish() -> WorkspaceChangeSet {
    revoke()
    // An unfinished record is still listed, so failing here loses nothing.
    if stored != nil { try? persist(finished: true) }
    return journal
  }

  private func checkActive() throws {
    guard phase != .closed else { throw FileModeError.inactive }
    try Task.checkCancellation()
  }

  func readFile(_ path: String, offset: Int = 0, limit: Int = 16_000) async throws -> String {
    try checkActive()
    guard offset >= 0, offset <= WorkspaceAccess.pdfLimit, (1...32_000).contains(limit) else {
      throw FileModeError.invalidArguments
    }
    return String(try await textFile(path).read.text.dropFirst(offset).prefix(limit))
  }

  /// A bounded, query-centered excerpt keeps small-model histories independent of file size.
  func readExcerpt(_ path: String, offset: Int = 0, limit: Int = 2_000, query: String? = nil, fromEnd: Bool = false,
                   onActivity: @escaping AssistantActivitySink = { _ in }) async throws -> CodexValue {
    try checkActive()
    guard offset >= 0, offset <= WorkspaceAccess.pdfLimit, (1...AgentFileTools.cloudPageLimit).contains(limit) else {
      throw FileModeError.invalidArguments
    }
    let (read, realPath) = try await textFile(path, onActivity: onActivity)
    let text = read.text
    var start = fromEnd ? max(0, text.count - limit) : min(offset, text.count)
    if let query, !query.isEmpty {
      guard query.count <= 512 else { throw FileModeError.invalidArguments }
      // A query locates text anywhere in this file. Offset is for ordinary excerpt pagination;
      // combining a previous next_offset with a query must not hide an earlier matching target.
      guard let match = text.range(of: WorkspaceDocument.matchingLineBreaks(query, in: text), options: .literal) else {
        throw FileModeError.patchNotFound
      }
      start = max(0, text.distance(from: text.startIndex, to: match.lowerBound) - min(200, limit / 4))
    }
    let excerpt = String(text.dropFirst(start).prefix(limit))
    observed[realPath]?.show(excerpt, at: start)
    let end = start + excerpt.count
    var fields: [String: CodexValue] = ["path": .string(path), "text": .string(excerpt), "offset": .number(Double(start)),
      "next_offset": .number(Double(end)), "total_characters": .number(Double(text.count)), "has_more": .bool(end < text.count)]
    if !read.leftOut.isEmpty {
      fields["note"] = .string("This file’s \(read.leftOut.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) weren’t read.")
    }
    return .object(fields)
  }

  /// Check actual bytes and metadata through the same authorized descriptors before reporting success
  /// or acknowledging an already completed operation. This does not certify the model's interpretation.
  func verifyChanges(paths: [String]? = nil) throws {
    try checkActive()
    for change in journal.changes where paths?.contains(change.path) ?? true {
      guard try state(change.path).data == change.after.data else { throw FileModeError.conflict }
    }
  }

  /// The file's text and its real path, under which `observed` now has an entry for these contents.
  private func textFile(_ path: String, onActivity: @escaping AssistantActivitySink = { _ in }) async throws
    -> (read: DocumentText, realPath: String) {
    let file = try downloading(path) {
      do { return try contents(path, limit: WorkspaceDocument.readLimit(path: path)) } catch { throw exportAdvice(path, after: error) ?? error }
    }
    let read: DocumentText
    do {
      switch try extract(path, file) {
      case .text(let text): read = text
      case .pages(let pages, let pictures): read = try await scannedText(file, pages: pages, pictures: pictures, onActivity: onActivity)
      }
    } catch FileModeError.unsupportedText { throw WorkspaceDocument.exportAdvice(path: path) ?? .unsupportedText }
    observe(file)
    return (read, file.path)
  }

  /// A document File Mode can't read says what to export, before it is downloaded or read whole (F44).
  /// A text file with such a name opens, which only its first bytes can tell.
  private func exportAdvice(_ path: String, after error: any Error) -> FileModeError? {
    switch error as? FileModeError {
    case .unsupportedText, .tooLarge: WorkspaceDocument.exportAdvice(path: path)
    case .notDownloaded where !path.lowercased().hasSuffix(".key"): WorkspaceDocument.exportAdvice(path: path)
    // Pages, Numbers and Keynote can save a document as a folder.
    case .unsafeFile where isFolder(path): WorkspaceDocument.exportAdvice(path: path)
    default: nil
    }
  }

  private func isFolder(_ path: String) -> Bool {
    (try? access.info(access.location(path)))?.map { $0.st_mode & S_IFMT == S_IFDIR } ?? false
  }

  // MARK: Changed copies of documents

  /// The changed copy of each document so far, by the document's path: a second change goes on from the first.
  private var copies: [String: (text: String, savedAs: String)] = [:]

  /// The document a path means, which may name the copy this task made of it, and what that copy is called.
  func document(for asked: String) -> (path: String, savedAs: String?) {
    // "./Plan.docx" is Plan.docx too.
    let path = (try? access.location(asked)) == nil ? asked : asked.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    // As the disk compares names.
    let found = copies.first { [$0.key, $0.value.savedAs].contains { $0.caseInsensitiveCompare(path) == .orderedSame } }
    return (found?.key ?? path, found?.value.savedAs)
  }

  /// Every word of a Word file or PDF, with one change in it.
  func changedCopy(of path: String, replacing old: String, with new: String, everywhere: Bool,
                   onActivity: @escaping AssistantActivitySink = { _ in }) async throws -> DocumentCopy {
    try checkActive()
    guard accessLevel == .readWrite else { throw FileModeError.readOnly }
    let name = (path as NSString).lastPathComponent
    let isWord = WorkspaceDocument.isWord(path: path)
    guard isWord || WorkspaceDocument.isPDF(path: path) else {
      throw WorkspaceDocument.exportAdvice(path: path) ?? .notEditable("No file was made. \(name) can be edited itself: use apply_patch.")
    }
    let (read, realPath) = try await textFile(path, onActivity: onActivity)
    guard let words = read.ownWords else {
      throw FileModeError.notEditable("No file was made. This PDF has more than \(ScannedPages.pageLimit) pages that are pictures, so a copy would leave their words out. Tell the user so.")
    }
    let text = try DocumentCopy.replacing(old, with: new, everywhere: everywhere, in: copies[path]?.text ?? words)
    let missing = (isWord ? ["layout", "tables", "pictures", "equations", "list numbers"] : ["layout", "pictures"]) + read.leftOut
    return DocumentCopy(text: text, original: (realPath as NSString).lastPathComponent,
                        missing: missing.formatted(.list(type: .or).locale(Locale(identifier: "en_GB"))), hasParagraphs: isWord)
  }

  /// Remembers a saved copy, whose own path or name is `savedAs`.
  func keepCopy(_ copy: DocumentCopy, of path: String, savedAs: String) { copies[path] = (copy.text, savedAs) }

  /// The attached folder this file is in, or nil for a file attached by itself.
  func folder(of path: String) throws -> WorkspaceAttachment? {
    let attachment = selection.attachments[try access.location(path).mount]
    return attachment.isDirectory ? attachment : nil
  }

  /// Saves a changed copy beside its document under a free name, or over the one this task made, and returns its path.
  func saveCopy(_ copy: DocumentCopy, of path: String, in folder: WorkspaceAttachment, named name: String, replacing earlier: String?,
                confirm: @escaping @Sendable (WorkspaceConfirmation) async -> Bool) async throws -> String {
    let plan = try SavePlan(name: name, folder: nil, destination: .attached(folder))
    let data = try plan.data(for: copy.content, with: SaveDocumentRenderer())
    let parent = (path as NSString).deletingLastPathComponent
    let target = earlier ?? (parent.isEmpty ? plan.name : parent + "/" + plan.name)
    return try await SaveName.firstFree(target) { path in
      try await apply([.saveData(path: path, data: data, replacingSaved: path == earlier)], confirm: confirm)
      return path
    }
  }

  /// Whether a Word file or PDF has this path. A new file can't take its place.
  func holdsDocument(_ path: String) -> Bool {
    guard WorkspaceDocument.isWord(path: path) || WorkspaceDocument.isPDF(path: path), let location = try? access.location(path) else { return false }
    return (try? access.isTaken(location)) == true
  }

  private struct Contents { let data: Data; let hash: Data; let path: String }
  private enum Extraction {
    case text(DocumentText)
    /// A PDF with pages that have no text, whose indexes are `pictures`.
    case pages([String], pictures: [Int])
  }

  /// Asks for a file that is only in the cloud, so a later try finds it.
  private func downloading<T>(_ path: String, _ body: () throws -> T) throws -> T {
    do { return try body() } catch FileModeError.notDownloaded {
      do { try FileManager.default.startDownloadingUbiquitousItem(at: URL(fileURLWithPath: access.absolutePath(access.location(path)))) }
      catch { throw FileModeError.operation("This file isn’t on this Mac, only in the cloud. Open it once in Finder, then try again.") }
      throw FileModeError.notDownloaded
    }
  }

  private func contents(_ path: String, limit: Int, onRead: ((Int) -> Void)? = nil) throws -> Contents {
    let isDocument = WorkspaceDocument.isPDF(path: path) || WorkspaceDocument.isWord(path: path)
    let found = try access.readWithPath(access.location(path), limit: limit,
      skipsBinary: !isDocument && !WorkspaceDocument.isRTF(path: path), onRead: onRead)
    return Contents(data: found.data, hash: Data(SHA256.hash(data: found.data)), path: found.path)
  }

  private func extract(_ path: String, _ file: Contents) throws -> Extraction {
    if let known = scannedTexts.text(path: file.path, hash: file.hash) {
      guard let known else { throw ScannedPages.noWords }
      return .text(known)
    }
    if let extracted, extracted.path == file.path, extracted.hash == file.hash { return extracted.result }
    let result: Extraction
    if WorkspaceDocument.isPDF(path: path) {
      let pages = try PDFText.typedPages(file.data)
      let pictures = pages.indices.filter { !PDFText.hasWords(pages[$0]) }
      result = pictures.isEmpty ? .text(DocumentText(pages.joined(separator: "\n"))) : .pages(pages, pictures: pictures)
    } else if WorkspaceDocument.isWord(path: path), !WorkspaceDocument.isRTF(path: path, data: file.data) {
      let (text, leftOut) = try WordText.text(file.data)
      result = .text(DocumentText(text, leftOut: leftOut))
    } else {
      return .text(DocumentText(try WorkspaceDocument.text(path: path, data: file.data)))
    }
    extracted = (file.path, file.hash, result)
    extractionCount += 1
    return result
  }

  /// A PDF's text with its pictures read on this Mac, once in a task (F44).
  private func scannedText(_ file: Contents, pages: [String], pictures: [Int], onActivity: @escaping AssistantActivitySink) async throws -> DocumentText {
    guard pictures.count <= ScannedPages.pageLimit else {
      guard pictures.count < pages.count else { throw ScannedPages.overLimit(pages: pages.count) }
      return DocumentText(text: ScannedPages.typedText(pages, leavingOut: pictures), ownWords: nil)
    }
    while let scanning {
      _ = await scanning.result
      try checkActive()
    }
    let text: DocumentText?
    if let known = scannedTexts.text(path: file.path, hash: file.hash) { text = known } else {
      text = try await scan(file, pages: pages, pictures: pictures, onActivity: onActivity)
      await onActivity(.phase(.thinking))
      try checkActive()
    }
    guard let text else { throw ScannedPages.noWords }
    return text
  }

  private func scan(_ file: Contents, pages: [String], pictures: [Int], onActivity: @escaping AssistantActivitySink) async throws -> DocumentText? {
    let reader = scanReader
    let task = Task {
      // Both before anyone waiting for the result goes on.
      defer { scanning = nil }
      let text = try await ScannedPages.text(file.data, pages: pages, pictures: pictures, reader: reader) { page in
        try await self.checkActive()
        await onActivity(.readingScan(page: page, of: pictures.count))
      }
      scannedTexts.keep(text, path: file.path, hash: file.hash)
      return text
    }
    scanning = task
    let text = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    try checkActive()
    return text
  }

  private func observe(_ file: Contents) {
    if observed[file.path]?.hash != file.hash { observed[file.path] = WorkspaceObservation(hash: file.hash) }
  }

  func metadata(_ path: String) throws -> CodexValue {
    try checkActive()
    guard let info = try access.info(access.location(path)) else {
      return .object(["path": .string(path), "exists": .bool(false)])
    }
    return .object(["path": .string(path), "exists": .bool(true), "directory": .bool(info.st_mode & 0o170000 == 0o040000),
      "bytes": .number(Double(info.st_size)), "modifiedAt": .number(Double(info.st_mtimespec.tv_sec))])
  }

  func listFiles(_ path: String = ".", limit: Int = 200) throws -> WorkspaceListing {
    try checkActive()
    guard (1...500).contains(limit) else { throw FileModeError.invalidArguments }
    if path == ".", selection.attachments.count > 1 || !selection.attachments[0].isDirectory {
      return WorkspaceListing(entries: selection.attachments.indices.map {
        selection.mountName(at: $0) + (selection.attachments[$0].isDirectory ? "/" : "")
      })
    }
    let location = try access.location(path)
    guard let info = try access.info(location) else { throw FileModeError.invalidArguments }
    if info.st_mode & 0o170000 != 0o040000 { return WorkspaceListing(entries: [path]) }
    let (names, isTruncated) = try access.names(location)
    var result = WorkspaceListing(hasMore: isTruncated)
    for name in names {
      try checkActive()
      let child = path == "." ? name : path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + name
      // Links are omitted, rather than resolving even internal links and granting aliases.
      guard let info = try? access.info(access.location(child)) else { continue }
      guard result.entries.count < limit else { result.hasMore = true; break }
      result.entries.append(child + (info.st_mode & 0o170000 == 0o040000 ? "/" : ""))
    }
    return result
  }

  /// For tests: called before each file a search reads.
  func onSearchRead(_ handler: @escaping @Sendable () -> Void) { searchReadHandler = handler }

  /// Names and text, the nearest folders first. A folder or file that can't be read is left out,
  /// except the one asked for.
  func searchFiles(_ query: String, path: String = ".", namesOnly: Bool = false) throws -> WorkspaceSearchResult {
    try checkActive()
    guard !query.isEmpty, query.count <= 512 else { throw FileModeError.invalidArguments }
    let isCloud = if case .cloud = writePolicy { true } else { false }
    let byteLimit = 4 * 1_024 * 1_024
    var result = WorkspaceSearchResult()
    var folders = [path]
    var next = 0
    var visited = 0
    while next < folders.count {
      try checkActive()
      let listing: WorkspaceListing
      do { listing = try listFiles(folders[next], limit: 500) }
      catch where next > 0 && !(error is CancellationError) && error as? FileModeError != .inactive {
        result.isTruncated = true
        next += 1
        continue
      }
      next += 1
      if listing.hasMore { result.isTruncated = true }
      for entry in listing.entries {
        try checkActive()
        visited += 1
        guard visited <= 2_000, result.matches.count < 100 else { result.isTruncated = true; return result }
        if entry.localizedCaseInsensitiveContains(query) { result.matches.append(entry) }
        if entry.hasSuffix("/") {
          let components = entry.split(separator: "/")
          guard ![".git", ".codex", ".agents", "node_modules", ".build"].contains(String(components.last ?? "")) else { continue }
          if components.count < 16 { folders.append(String(entry.dropLast())) } else { result.isTruncated = true }
          continue
        }
        guard !namesOnly else { continue }
        if isCloud, WorkspaceWriteClassifier.mayHoldSecrets(path: try access.absolutePath(access.location(entry)), relativePath: entry) {
          result.secretFilesSkipped += 1
          continue
        }
        guard result.bytesRead < byteLimit else { result.isTruncated = true; continue }
        let text: String, realPath: String
        searchReadHandler?()
        do {
          let file = try contents(entry, limit: WorkspaceAccess.fileLimit) { result.bytesRead += $0 }
          switch try extract(entry, file) {
          case .text(let found): text = found.text
          case .pages(let pages, let pictures):
            guard pictures.count < pages.count else { result.scansSkipped += 1; continue }
            text = pages.joined(separator: "\n")
            result.scansPartlySearched += 1
          }
          realPath = file.path
          observe(file)
        }
        catch FileModeError.notDownloaded { result.notDownloaded += 1; continue }
        catch let error as FileModeError where error == .tooLarge || error == WordText.tooLarge { result.tooLarge += 1; continue }
        catch { continue }
        for (index, line) in text.components(separatedBy: "\n").enumerated()
          where line.localizedCaseInsensitiveContains(query) {
          guard result.matches.count < 100 else { result.isTruncated = true; return result }
          result.matches.append("\(entry):\(index + 1): \(line.prefix(240))")
          observed[realPath]?.show(String(line.prefix(240)))
        }
      }
    }
    return result
  }

  private func isFullyRead(_ path: String, _ data: Data) throws -> Bool {
    let count = try WorkspaceDocument.text(path: path, data: data).count
    let key = access.absolutePath(try access.location(path, writing: true))
    return count == 0 || observed[key]?.covers(length: count) == true
  }

  /// Before its size is checked or it is read: a large one is no reason to end the task (F44). A `.doc` or
  /// `.key` that small may still hold text, which `checkEditable` finds out.
  private func refuseDocument(_ path: String) throws {
    guard let refusal = WorkspaceDocument.editRefusal(path: path) else { return }
    let location = try access.location(path, writing: true)
    if WorkspaceDocument.isPDF(path: path) || WorkspaceDocument.isWord(path: path) || isFolder(path) { throw refusal }
    if let info = try access.info(location), info.st_size > WorkspaceAccess.fileLimit { throw refusal }
  }

  static let oneFolderOnly = FileModeError.operation("Enigma can save into one new folder at most.")

  /// Writes one file into the attached folder, or a folder just inside it, and returns its path.
  /// Throws `alreadyExists` where anything but this chat's own unchanged save has the name (F39).
  func save(_ data: Data, named name: String, in folder: String?, replacingSaved: Bool) async throws -> String {
    try checkActive()
    guard let folder else {
      try await apply([.saveData(path: name, data: data, replacingSaved: replacingSaved)])
      return name
    }
    // The disk compares names without capitals, so `Scripts` is the `scripts` that is there.
    let existing = try access.names(access.location(".")).names.first { $0.compare(folder, options: .caseInsensitive) == .orderedSame }
    let parent = try access.location(existing ?? folder, writing: true)
    if existing != nil, try !access.isFolder(parent) { throw Self.oneFolderOnly }
    let made = existing == nil ? try access.createFolder(parent) : false
    let createdFolder = made || store.madeFolder(access.absolutePath(parent))
    let path = (existing ?? folder) + "/" + name
    do { try await apply([.saveData(path: path, data: data, replacingSaved: replacingSaved)], createdFolder: createdFolder) } catch {
      if made { access.removeEmptyFolder(parent) }
      throw error
    }
    return path
  }

  /// The file's own name. With several attachments, a path to one starts with a number of Enigma's.
  private func name(of path: String) throws -> String {
    (access.absolutePath(try access.location(path)) as NSString).lastPathComponent
  }

  /// Whether this task made the file, and nobody has changed it since.
  private func isOwnNewFile(_ path: String, holding data: Data) -> Bool {
    journal.changes.contains { $0.path == path && $0.before.data == nil && $0.after.data == data }
  }

  static let editUnderWay = FileModeError.operation("Another file change is still being made, so this one wasn't. Nothing was changed by it. Try it again after that one.")

  /// `createdFolder` says that Enigma made the folder the file goes in, which Undo then removes.
  func apply(_ mutations: [WorkspaceMutation],
             createdFolder: Bool = false,
             requireObservedPatch: Bool = false,
             requireFullRead: Bool = false,
             confirm: (@Sendable (WorkspaceConfirmation) async -> Bool)? = nil) async throws {
    try checkActive()
    guard phase == .open else { throw Self.editUnderWay }
    phase = .editing
    // Stop can close it while a card asks, and it stays closed.
    defer { if phase == .editing { phase = .open } }
    guard accessLevel == .readWrite else { throw FileModeError.readOnly }
    guard !mutations.isEmpty, mutations.count <= 100 else { throw FileModeError.invalidArguments }
    var before: [String: WorkspaceFileState] = [:]
    var after: [String: WorkspaceFileState] = [:]
    func current(_ path: String) throws -> WorkspaceFileState {
      _ = try access.location(path, writing: true)
      if let value = after[path] { return value }
      let value = try state(path)
      let absolutePath = access.absolutePath(try access.location(path, writing: true))
      if let seen = observed[absolutePath], value.data.map({ Data(SHA256.hash(data: $0)) }) != seen.hash {
        throw FileModeError.conflict
      }
      if let previous = journal.changes.first(where: { $0.path == path }), value.data != previous.after.data {
        throw FileModeError.conflict
      }
      before[path] = value
      return value
    }
    for mutation in mutations {
      switch mutation {
      case .write(let path, _), .append(let path, _), .patch(let path, _, _): try refuseDocument(path)
      default: break
      }
    }
    var fullyRead: Set<String> = []
    /// Where these changes move each file that is on the disk now.
    var destinations: [String: String] = [:]
    for mutation in mutations {
      switch mutation {
      case .create(let path, let content):
        let value = try current(path)
        guard value.data == nil else { throw FileModeError.alreadyExists }
        after[path] = WorkspaceFileState(data: try WorkspaceDocument.create(path: path, content: content), mode: WorkspaceAccess.newFileMode, permissions: .newFile, createdBySpotlight: true, hidden: false)
        fullyRead.insert(path)
      case .write(let path, let content):
        let value = try current(path)
        guard let existing = value.data else { throw FileModeError.invalidArguments }
        try WorkspaceDocument.checkEditable(path: path, data: existing)
        if try requireFullRead && !fullyRead.contains(path) && !isFullyRead(path, existing) { throw FileModeError.partlyRead }
        fullyRead.insert(path)
        after[path] = value.with(try WorkspaceDocument.edit(path: path, data: existing, content: content))
      case .append(let path, let content):
        let value = try current(path)
        guard let existing = value.data else { throw FileModeError.invalidArguments }
        try WorkspaceDocument.checkEditable(path: path, data: existing)
        let original = try WorkspaceDocument.text(path: path, data: existing)
        if try isFullyRead(path, existing) { fullyRead.insert(path) }
        let content = WorkspaceDocument.matchingLineBreaks(content, in: original)
        after[path] = value.with(try WorkspaceDocument.edit(path: path, data: existing, content: original + content))
      case .patch(let path, let old, let new):
        guard !old.isEmpty else { throw FileModeError.invalidArguments }
        let value = try current(path)
        guard let data = value.data else { throw FileModeError.invalidArguments }
        try WorkspaceDocument.checkEditable(path: path, data: data)
        let original = try WorkspaceDocument.text(path: path, data: data)
        let old = WorkspaceDocument.matchingLineBreaks(old, in: original), new = WorkspaceDocument.matchingLineBreaks(new, in: original)
        if try isFullyRead(path, data) { fullyRead.insert(path) }
        if requireObservedPatch {
          let key = access.absolutePath(try access.location(path, writing: true))
          guard observed[key]?.shows(old) == true else {
            throw FileModeError.patchUnobserved
          }
        }
        after[path] = value.with(try WorkspaceDocument.edit(path: path, data: data, oldText: old, content: new, strictPatch: requireObservedPatch))
      case .move(let from, let to):
        guard from != to else { throw FileModeError.invalidArguments }
        let source = try current(from)
        guard let bytes = source.data else { throw FileModeError.invalidArguments }
        if (try? isFullyRead(from, bytes)) == true { fullyRead.insert(to) }
        guard try current(to).data == nil else { throw FileModeError.alreadyExists }
        // Real documents can be renamed; text can't become one.
        if WorkspaceDocument.isStructured(path: to), !WorkspaceDocument.isStructured(path: from),
           (try? WorkspaceDocument.text(path: from, data: bytes)) != nil { throw FileModeError.unsupportedNewFile }
        let origin = destinations.first { $0.value == from }?.key ?? from
        if before[origin]?.data != nil { destinations[origin] = to }
        after[to] = source
        after[from] = WorkspaceFileState(data: nil, mode: 0o600)
      case .delete(let path):
        let value = try current(path)
        guard value.data != nil else { throw FileModeError.invalidArguments }
        after[path] = WorkspaceFileState(data: nil, mode: 0o600)
      case .saveData(let path, let data, let replacingSaved):
        let location = try access.location(path, writing: true)
        var attributes: [String: Data] = [:]
        if try access.isTaken(location) {
          // A link, a folder or a name in other capitals can't be read here, so it is someone else's.
          guard replacingSaved, let value = try? current(path), let saved = value.data,
                isOwnNewFile(path, holding: saved) || journal.conversationID.map({
                  store.isUnchangedSave(saved, at: access.absolutePath(location), conversationID: $0)
                }) == true else { throw FileModeError.alreadyExists }
          attributes = value.attributes
        } else {
          _ = try current(path)
        }
        // A fresh mode, so a replaced script that was made executable isn't any more.
        after[path] = WorkspaceFileState(data: data, mode: WorkspaceAccess.newFileMode, attributes: attributes, permissions: .newFile,
          createdBySpotlight: true, hidden: false)
        fullyRead.insert(path)
      }
    }
    guard after.values.allSatisfy({ ($0.data?.count ?? 0) <= WorkspaceAccess.fileLimit }) else {
      throw FileModeError.tooLarge
    }
    let created = Set(mutations.compactMap { if case .create(let path, _) = $0 { path } else { nil } })
    let saved = Set(mutations.compactMap { if case .saveData(let path, _, _) = $0 { path } else { nil } })
    let protectedPaths = try after.keys.sorted().filter { path in
      let classificationPath = access.absolutePath(try access.location(path, writing: true))
      let original = before[path]!
      let proposed = after[path]!
      // Classify both versions. A note cannot be rewritten as structured data, or moved into
      // a source/config path, to bypass a protected-write decision. A file created here replaces
      // nothing, or a saved one that Enigma made and nobody changed, so only its name counts.
      if saved.contains(path) || (original.data == nil && created.contains(path)) {
        return WorkspaceWriteClassifier.classifyNewFile(path: classificationPath) == .protectedWrite
      }
      let versions = [original.data, proposed.data].compactMap { $0 }
      return versions.contains { WorkspaceWriteClassifier.classify(path: classificationPath, data: $0,
        createdBySpotlight: original.createdBySpotlight == true) == .protectedWrite }
    }
    try await writePolicy.authorize(protectedPaths: protectedPaths)
    try checkActive()
    if let confirm {
      for case .delete(let path) in mutations {
        guard await confirm(.delete(path: path)) else {
          throw FileModeError.declined("\(try name(of: path)) wasn’t deleted.")
        }
        try checkActive()
      }
      // Moving one of these files away changes what runs too. A delete has asked already.
      let movedAway = Set(mutations.compactMap { if case .move(let from, _) = $0 { from } else { nil } })
      for path in after.keys.sorted() where after[path]!.data != nil || movedAway.contains(path) {
        let full = access.absolutePath(try access.location(path, writing: true))
        guard let kind = WorkspaceWriteClassifier.settingsKind(path: full), settingsAnswers[full] != true else { continue }
        guard settingsAnswers[full] == nil, await confirm(kind.confirmation(path: path)) else {
          settingsAnswers[full] = false
          throw FileModeError.declined("\(try name(of: path)) wasn’t changed.")
        }
        try checkActive()
        settingsAnswers[full] = true
      }
    }
    // Tags, permissions and the like that the user changed while a card asked are theirs, and stay.
    for (path, read) in before where read.data != nil {
      let now = try state(path)
      guard now.data == read.data else { throw FileModeError.conflict }
      before[path] = now
      let result = destinations[path] ?? path
      if let planned = after[result], planned.data != nil { after[result] = planned.keepingMetadata(now, changedSince: read) }
    }
    let oldJournal = journal
    for path in after.keys.sorted() {
      if let index = journal.changes.firstIndex(where: { $0.path == path }) {
        // Tags and permissions the user changed between two edits are theirs: Undo keeps them, on
        // the file's original when this task moved it here.
        if before[path]!.data != nil, let original = journal.changes[index].before.data != nil ? index
          : journal.changes.firstIndex(where: { $0.movedTo == path }) {
          journal.changes[original].before = journal.changes[original].before
            .keepingMetadata(before[path]!, changedSince: journal.changes[index].after)
        }
        journal.changes[index].previousHash = WorkspaceChange.hash(journal.changes[index].after.data)
        journal.changes[index].after = after[path]!
      } else {
        journal.changes.append(WorkspaceChange(path: path, before: before[path]!, after: after[path]!,
          absolutePath: access.absolutePath(try access.location(path, writing: true)),
          createdFolder: createdFolder ? true : nil))
      }
    }
    for mutation in mutations {
      switch mutation {
      case .move(let from, let to):
        for index in journal.changes.indices where journal.changes[index].movedTo == from
          || (journal.changes[index].path == from && journal.changes[index].before.data != nil && journal.changes[index].movedTo == nil) {
          journal.changes[index].movedTo = journal.changes[index].path == to ? nil : to
        }
      case .delete(let path):
        for index in journal.changes.indices where journal.changes[index].movedTo == path { journal.changes[index].movedTo = nil }
      case .create, .write, .append, .patch, .saveData: break
      }
    }
    guard journal.changes.reduce(0, { $0 + ($1.before.data?.count ?? 0) + ($1.after.data?.count ?? 0)
      + $1.before.attributes.values.reduce(0) { $0 + $1.count } + $1.after.attributes.values.reduce(0) { $0 + $1.count } }) <= 64 * 1_024 * 1_024 else {
      journal = oldJournal
      throw FileModeError.tooLarge
    }
    do { try persist() } catch {
      // The first save stopped partway, and nothing names what it wrote.
      if stored == nil { try? store.delete(journal.id) }
      journal = oldJournal
      throw error
    }
    var written: [String] = []
    do {
      // New contents first, deletions last, so a move never leaves only the journal's copy.
      for path in after.keys.sorted(by: { (after[$0]!.data == nil ? 1 : 0, $0) < (after[$1]!.data == nil ? 1 : 0, $1) }) {
        try checkActive()
        let found = try stateAndInfo(path)
        guard found.state.data == before[path]!.data else { throw FileModeError.conflict }
        try restore(after[path]!, at: path, replacing: found.info)
        written.append(path)
        try failureAfterWrite?(written.count)
      }
    } catch {
      var rollbackFailed = false
      for path in written.reversed() {
        do {
          let found = try stateAndInfo(path)
          guard found.state.data == after[path]!.data else { throw FileModeError.conflict }
          try restore(before[path]!, at: path, replacing: found.info)
        } catch { rollbackFailed = true }
      }
      if !rollbackFailed { journal = oldJournal; try persist() }
      if rollbackFailed {
        phase = .closed
        throw FileModeError.operation("Some files could not be restored. Their recovery copies were kept. Use Review and Undo before continuing.")
      }
      throw error
    }
    for (path, value) in after {
      let key = access.absolutePath(try access.location(path))
      guard let data = value.data else { observed[key] = nil; continue }
      observed[key] = WorkspaceObservation(hash: Data(SHA256.hash(data: data)), writtenOver: observed[key],
        length: (try? WorkspaceDocument.text(path: path, data: data).count) ?? 0, isFullyKnown: fullyRead.contains(path))
    }
  }

  /// Undo uses the same authority and atomic replacement primitives, including after restart.
  /// Files already at their before-image are accepted after an interrupted operation.
  func undo(_ saved: WorkspaceChangeSet) throws -> WorkspaceChangeSet {
    guard phase != .editing else { throw Self.editUnderWay }
    guard saved.selection == selection, !saved.isUndone else { throw FileModeError.invalidArguments }
    var current: [String: WorkspaceFileState] = [:]
    for change in saved.changes {
      let value = try state(change.path)
      guard value.data == change.before.data || value.data == change.after.data
        || WorkspaceChange.hash(value.data) == change.previousHash else { throw FileModeError.conflict }
      current[change.path] = value
    }
    var restored: [WorkspaceChange] = []
    do {
      // As when writing: contents come back before anything is deleted.
      let changes = saved.changes.reversed()
      for change in changes.filter({ $0.before.data != nil }) + changes.filter({ $0.before.data == nil }) {
        let found = try stateAndInfo(change.path)
        guard found.state.data == current[change.path]!.data else { throw FileModeError.conflict }
        if current[change.path]!.data != change.before.data {
          // What the user changed on a moved file is on the copy at its new place.
          let holder = change.movedTo.flatMap { moved in saved.changes.first { $0.path == moved } } ?? change
          let original = current[holder.path]!.data == nil ? change.before
            : change.before.keepingMetadata(current[holder.path]!, changedSince: holder.after)
          try restore(original, at: change.path, replacing: found.info)
          restored.append(change)
        }
      }
      try store.delete(saved.id)
      for change in saved.changes where change.createdFolder == true && change.before.data == nil {
        let parent = (change.path as NSString).deletingLastPathComponent
        if !parent.isEmpty, let location = try? access.location(parent, writing: true) { access.removeEmptyFolder(location) }
      }
      if saved.id == journal.id { stored = nil }
      var undone = saved
      undone.isUndone = true
      return undone
    } catch {
      var rollbackFailed = false
      for change in restored.reversed() {
        do {
          let found = try stateAndInfo(change.path)
          guard found.state.data == change.before.data else { throw FileModeError.conflict }
          try restore(current[change.path]!, at: change.path, replacing: found.info)
        } catch { rollbackFailed = true }
      }
      if rollbackFailed { throw FileModeError.operation("Undo could not finish. Recovery copies were kept; review the affected files.") }
      throw error
    }
  }

  private func state(_ path: String) throws -> WorkspaceFileState { try stateAndInfo(path).state }

  /// The file, and what identified it before it was read: a save after that shows as a difference.
  private func stateAndInfo(_ path: String) throws -> (state: WorkspaceFileState, info: stat?) {
    let location = try access.location(path, writing: true)
    guard let info = try access.info(location) else { return (WorkspaceFileState(data: nil, mode: 0o600), nil) }
    let data = try downloading(path) { try access.read(location) }
    let origins = knownOrigins ?? store.origins()
    knownOrigins = origins
    let known = origins[access.absolutePath(location)]?.contains(Data(SHA256.hash(data: data))) == true
      || journal.changes.contains { change in
        change.path == path && [change.before, change.after].contains { $0.createdBySpotlight == true && $0.data == data }
      }
    let state = WorkspaceFileState(data: data, mode: UInt16(info.st_mode & 0o777),
      attributes: try access.attributes(location), permissions: try access.permissions(location),
      createdBySpotlight: known ? true : nil, created: [info.st_birthtimespec.tv_sec, info.st_birthtimespec.tv_nsec],
      hidden: info.st_flags & UInt32(UF_HIDDEN) != 0)
    return (state, info)
  }

  private func restore(_ value: WorkspaceFileState, at path: String, replacing old: stat?) throws {
    try access.replace(access.location(path, writing: true), replacing: old, data: value.data, mode: value.mode, attributes: value.attributes, permissions: value.permissions,
      created: value.created, hidden: value.hidden == true)
  }

  /// Saves this task's record, or removes one that has nothing left in it: once the task is over,
  /// that includes changes that cancelled out.
  private func persist(finished: Bool = false) throws {
    guard !journal.changes.isEmpty, !finished || journal.count > 0 else {
      try store.delete(journal.id)
      stored = nil
      return
    }
    var stored = stored ?? []
    try store.save(journal, finished: finished, stored: &stored)
    self.stored = stored
  }
}
