import Foundation
import CryptoKit
import PDFKit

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
  /// The last PDF's text, so its next page doesn't extract it all again.
  private var extracted: (path: String, hash: Data, text: String)?
  private(set) var extractionCount = 0
  /// Whether the user let this task change a settings file. Asked once each in a task: asking again
  /// after "no" would only wear them down.
  private var settingsAnswers: [String: Bool] = [:]
  private var searchReadHandler: (@Sendable () -> Void)?
  private let writePolicy: WorkspaceWritePolicy
  /// Read from earlier records at the first write.
  private var knownOrigins: [String: Set<Data>]?
  private let failureAfterWrite: (@Sendable (Int) throws -> Void)?

  init(selection: WorkspaceSelection, accessLevel: FileAccessLevel,
       journalDirectory: URL = WorkspaceService.defaultJournalDirectory,
       conversationID: UUID? = nil, isTemporary: Bool = false,
       writePolicy: WorkspaceWritePolicy = .cloud,
       failureAfterWrite: (@Sendable (Int) throws -> Void)? = nil) throws {
    self.selection = selection
    self.accessLevel = accessLevel
    access = try WorkspaceAccess(selection: selection)
    store = WorkspaceJournalStore(directory: journalDirectory)
    journal = WorkspaceChangeSet(id: recordID, selection: selection, changes: [], conversationID: conversationID, createdAt: Date(),
      isTemporary: isTemporary ? true : nil)
    self.failureAfterWrite = failureAfterWrite
    self.writePolicy = writePolicy
  }

  static var defaultJournalDirectory: URL {
    EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/File Changes", directoryHint: .isDirectory)
  }

  func changeSet() -> WorkspaceChangeSet { journal }
  func revoke() { phase = .closed }
  func finish() -> WorkspaceChangeSet {
    phase = .closed
    // An unfinished record is still listed, so failing here loses nothing.
    if stored != nil { try? persist(finished: true) }
    return journal
  }

  private func checkActive() throws {
    guard phase != .closed else { throw FileModeError.inactive }
    try Task.checkCancellation()
  }

  func readFile(_ path: String, offset: Int = 0, limit: Int = 16_000) throws -> String {
    try checkActive()
    guard offset >= 0, offset <= WorkspaceAccess.pdfLimit, (1...32_000).contains(limit) else {
      throw FileModeError.invalidArguments
    }
    return String(try textFile(path).text.dropFirst(offset).prefix(limit))
  }

  /// A bounded, query-centered excerpt keeps small-model histories independent of file size.
  func readExcerpt(_ path: String, offset: Int = 0, limit: Int = 2_000, query: String? = nil, fromEnd: Bool = false) throws -> CodexValue {
    try checkActive()
    guard offset >= 0, offset <= WorkspaceAccess.pdfLimit, (1...AgentFileTools.cloudPageLimit).contains(limit) else {
      throw FileModeError.invalidArguments
    }
    let (text, realPath) = try textFile(path)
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
    return .object(["path": .string(path), "text": .string(excerpt), "offset": .number(Double(start)),
      "next_offset": .number(Double(end)), "total_characters": .number(Double(text.count)), "has_more": .bool(end < text.count)])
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
  private func textFile(_ path: String) throws -> (text: String, realPath: String) {
    try downloading(path) {
      try textFile(path, limit: path.lowercased().hasSuffix(".pdf") ? WorkspaceAccess.pdfLimit : WorkspaceAccess.fileLimit)
    }
  }

  /// Asks for a file that is only in the cloud, so a later try finds it.
  private func downloading<T>(_ path: String, _ body: () throws -> T) throws -> T {
    do { return try body() } catch FileModeError.notDownloaded {
      do { try FileManager.default.startDownloadingUbiquitousItem(at: URL(fileURLWithPath: access.absolutePath(access.location(path)))) }
      catch { throw FileModeError.operation("This file isn’t on this Mac, only in the cloud. Open it once in Finder, then try again.") }
      throw FileModeError.notDownloaded
    }
  }

  private func textFile(_ path: String, limit: Int, onRead: ((Int) -> Void)? = nil) throws -> (text: String, realPath: String) {
    let isPDF = path.lowercased().hasSuffix(".pdf")
    let found = try access.readWithPath(access.location(path), limit: limit,
      skipsBinary: !isPDF && !WorkspaceDocument.isRTF(path: path), onRead: onRead)
    let data = found.data
    let hash = Data(SHA256.hash(data: data))
    let text: String
    if isPDF {
      if let extracted, extracted.path == found.path, extracted.hash == hash { text = extracted.text } else {
        text = try Self.pdfText(data)
        extracted = (found.path, hash, text)
        extractionCount += 1
      }
    } else {
      text = try WorkspaceDocument.text(path: path, data: data)
    }
    if observed[found.path]?.hash != hash { observed[found.path] = WorkspaceObservation(hash: hash) }
    return (text, found.path)
  }

  private static func pdfText(_ data: Data) throws -> String {
    guard let document = PDFDocument(data: data) else { throw FileModeError.operation("This PDF can’t be opened. It may be damaged.") }
    guard !document.isLocked else {
      throw FileModeError.operation("This PDF is locked with a password. It can be read once it’s saved without one.")
    }
    guard document.pageCount <= 200 else {
      throw FileModeError.operation("This PDF has \(document.pageCount) pages, and the limit is 200. A copy with only the pages needed can be read.")
    }
    guard let text = document.string, text.contains(where: { !$0.isWhitespace }) else {
      throw FileModeError.operation("This PDF has no selectable text. It’s probably a scan, so its pages are pictures.")
    }
    return text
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
        do { (text, realPath) = try textFile(entry, limit: WorkspaceAccess.fileLimit) { result.bytesRead += $0 } }
        catch FileModeError.notDownloaded { result.notDownloaded += 1; continue }
        catch FileModeError.tooLarge { result.tooLarge += 1; continue }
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
          guard replacingSaved, let chat = journal.conversationID, let value = try? current(path), let saved = value.data,
                store.isUnchangedSave(saved, at: access.absolutePath(location), conversationID: chat) else { throw FileModeError.alreadyExists }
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
    let created = Set(mutations.compactMap { mutation -> String? in
      switch mutation {
      case .create(let path, _), .saveData(let path, _, _): path
      default: nil
      }
    })
    let protectedPaths = try after.keys.sorted().filter { path in
      let classificationPath = access.absolutePath(try access.location(path, writing: true))
      let original = before[path]!
      let proposed = after[path]!
      // Classify both versions. A note cannot be rewritten as structured data, or moved into
      // a source/config path, to bypass a protected-write decision. A file created here replaces
      // nothing, so only its name counts.
      if original.data == nil, created.contains(path) {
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
          throw FileModeError.operation("The user did not approve deleting this file. Keep it.")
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
          throw FileModeError.operation("The user did not approve changing this file. Keep it as it is.")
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
