import CryptoKit
import Foundation

/// A task's changes without the files' contents: what lists and menus need.
struct WorkspaceChangeSummary: Equatable, Sendable, Identifiable {
  let id: UUID
  let selection: WorkspaceSelection
  let count: Int
  let conversationID: UUID?
  let createdAt: Date?
  /// From a chat that isn't saved: its record goes with it.
  var isTemporary = false

  /// "1 file" or "2 files".
  var countText: String { "\(count) \(count == 1 ? "file" : "files")" }

  /// Names the task in a menu of several, with its date below so a long folder name can't cut it off.
  var menuTitle: String { "\(selection.displayName) · \(countText)" }
  var menuDetail: String? {
    createdAt?.formatted(date: .abbreviated, time: .shortened)
  }
}

/// Held while a copy of Enigma runs, so another one starting doesn't tidy away what this one is using.
final class WorkspaceJournalLock: Sendable {
  private let file: Int32

  /// Nil where the folder can't be locked.
  fileprivate init?(in directory: URL) {
    // Not passed on to the programs Enigma starts, which could outlive it.
    file = open(directory.appending(path: ".lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
    guard file >= 0 else { return nil }
  }

  /// True when no other copy has it.
  fileprivate func takeAlone() -> Bool { flock(file, LOCK_EX | LOCK_NB) == 0 }
  /// Waits for a copy that is tidying.
  fileprivate func share() { flock(file, LOCK_SH) }

  deinit { close(file) }
}

/// The records behind Review and Undo. One folder per task: a small `index.json`, and one file per
/// distinct content, named by its hash, written before the index that names it. A folder without an
/// index is an unfinished save or an unfinished delete, and is nothing to keep.
struct WorkspaceJournalStore: Sendable {
  struct Unreadable: Error {}
  let directory: URL
  private static let version = 2
  /// Records from before version 2 are one JSON file each, contents included.
  private static let oldRecordLimit = 100 * 1_024 * 1_024

  private struct Index: Codable {
    var version: Int
    var id: UUID
    var createdAt: Date?
    var conversationID: UUID?
    var temporary: Bool
    var finished: Bool
    var selection: WorkspaceSelection
    var changes: [Change]

    var summary: WorkspaceChangeSummary {
      WorkspaceChangeSummary(id: id, selection: selection, count: changes.filter { $0.before != $0.after }.count,
        conversationID: conversationID, createdAt: createdAt, isTemporary: temporary)
    }
    var contents: Set<String> { Set(changes.flatMap { $0.before.contents + $0.after.contents }) }
  }

  private struct Change: Codable {
    var path: String
    var absolutePath: String?
    var before: State
    var after: State
    var previousHash: Data?
    var movedTo: String?
    var createdFolder: Bool?
  }

  private struct State: Codable, Equatable {
    /// Nil where there is no file.
    var hash: String?
    var size: Int
    var mode: UInt16
    var attributes: [String: String]
    var permissions: WorkspaceFilePermissions?
    var createdBySpotlight: Bool?
    var created: [Int]?
    var hidden: Bool?

    var contents: [String] { (hash.map { [$0] } ?? []) + attributes.values }
  }

  // MARK: One record

  /// Writes contents the record doesn't have yet (`stored`), then the index, then drops contents the
  /// index no longer names.
  func save(_ set: WorkspaceChangeSet, finished: Bool, stored: inout Set<String>) throws {
    let folder = folder(set.id)
    try Self.createFolder(directory)
    try Self.createFolder(folder)
    func store(_ data: Data) throws -> String {
      let name = Self.name(of: data)
      // Another copy of Enigma may have deleted this record meanwhile.
      if !stored.contains(name) || !FileManager.default.fileExists(atPath: folder.appending(path: name).path) {
        try Self.write(data, to: folder.appending(path: name))
        stored.insert(name)
      }
      return name
    }
    func state(_ value: WorkspaceFileState) throws -> State {
      State(hash: try value.data.map(store), size: value.data?.count ?? 0, mode: value.mode,
        attributes: try value.attributes.mapValues(store), permissions: value.permissions,
        createdBySpotlight: value.createdBySpotlight, created: value.created, hidden: value.hidden)
    }
    let index = Index(version: Self.version, id: set.id, createdAt: set.createdAt, conversationID: set.conversationID,
      temporary: set.isTemporary == true, finished: finished, selection: set.selection,
      changes: try set.changes.map {
        Change(path: $0.path, absolutePath: $0.absolutePath, before: try state($0.before), after: try state($0.after),
          previousHash: $0.previousHash, movedTo: $0.movedTo, createdFolder: $0.createdFolder)
      })
    try write(index)
    for name in stored.subtracting(index.contents) {
      try? FileManager.default.removeItem(at: folder.appending(path: name))
      stored.remove(name)
    }
  }

  /// The whole record, contents included, each checked against its hash.
  func load(_ id: UUID) throws -> WorkspaceChangeSet {
    guard hasIndex(id) else { return try oldRecord(at: oldURL(id)) }
    return try load(folder(id))
  }

  private func load(_ folder: URL) throws -> WorkspaceChangeSet {
    let index = try index(in: folder)
    func data(_ name: String) throws -> Data {
      let data = try Data(contentsOf: folder.appending(path: name))
      guard Self.name(of: data) == name else { throw Unreadable() }
      return data
    }
    func state(_ value: State) throws -> WorkspaceFileState {
      WorkspaceFileState(data: try value.hash.map(data), mode: value.mode, attributes: try value.attributes.mapValues(data),
        permissions: value.permissions, createdBySpotlight: value.createdBySpotlight, created: value.created, hidden: value.hidden)
    }
    return WorkspaceChangeSet(id: index.id, selection: index.selection, changes: try index.changes.map {
      WorkspaceChange(path: $0.path, before: try state($0.before), after: try state($0.after),
        absolutePath: $0.absolutePath, previousHash: $0.previousHash, movedTo: $0.movedTo, createdFolder: $0.createdFolder)
    }, conversationID: index.conversationID, createdAt: index.createdAt, isTemporary: index.temporary ? true : nil)
  }

  /// Taking the index away deletes the record at once; what's left of the folder is swept at launch.
  func delete(_ id: UUID) throws {
    for url in [folder(id).appending(path: "index.json"), oldURL(id)] where FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
    try? FileManager.default.removeItem(at: folder(id))
  }

  /// A temporary chat became an ordinary one, so its record stays.
  func keep(_ id: UUID) throws {
    var index = try index(in: folder(id))
    index.temporary = false
    try write(index)
  }

  func exists(_ id: UUID) -> Bool {
    hasIndex(id) || FileManager.default.fileExists(atPath: oldURL(id).path)
  }

  // MARK: All records

  /// Newest first, and how many couldn't be read. Opens no contents.
  func summaries() -> (records: [WorkspaceChangeSummary], unreadable: Int) {
    var records: [WorkspaceChangeSummary] = [], unreadable = 0
    for entry in entries() {
      switch entry {
      case .record(let id):
        guard hasIndex(id) else { continue }
        if let index = try? index(in: folder(id)) { records.append(index.summary) } else { unreadable += 1 }
      case .old(let id):
        guard !hasIndex(id) else { continue }
        autoreleasepool {
          if let set = try? oldRecord(at: oldURL(id)) { if !set.isUndone { records.append(set.summary) } } else { unreadable += 1 }
        }
      case .unfinished: continue
      }
    }
    return (records.filter { $0.count > 0 }.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }, unreadable)
  }

  /// The contents Enigma left in each file it created, by path.
  func origins() -> [String: Set<Data>] {
    var origins: [String: Set<Data>] = [:]
    for entry in entries() {
      switch entry {
      case .record(let id):
        for change in (try? index(in: folder(id)))?.changes ?? [] where change.after.createdBySpotlight == true {
          if let path = change.absolutePath, let hash = change.after.hash.flatMap(Self.data(hex:)) { origins[path, default: []].insert(hash) }
        }
      case .old(let id):
        guard !hasIndex(id) else { continue }
        autoreleasepool {
          guard let set = try? oldRecord(at: oldURL(id)), !set.isUndone else { return }
          for change in set.changes where change.after.createdBySpotlight == true {
            if let path = change.absolutePath, change.after.data != nil { origins[path, default: []].insert(WorkspaceChange.hash(change.after.data)) }
          }
        }
      case .unfinished: continue
      }
    }
    return origins
  }

  /// Whether `data` is what this chat left in a file Enigma made there (F39).
  func isUnchangedSave(_ data: Data, at path: String, conversationID: UUID) -> Bool {
    let name = Self.name(of: data)
    return indexes().contains { index in
      index.conversationID == conversationID && index.changes.contains {
        $0.absolutePath == path && $0.after.hash == name && $0.after.createdBySpotlight == true
      }
    }
  }

  /// Whether Enigma made this folder for a save that can still be undone.
  func madeFolder(_ path: String) -> Bool {
    indexes().contains { index in
      index.changes.contains { $0.createdFolder == true && ($0.absolutePath as NSString?)?.deletingLastPathComponent == path }
    }
  }

  private func indexes() -> some Sequence<Index> {
    entries().lazy.compactMap { if case .record(let id) = $0 { try? index(in: folder(id)) } else { nil } }
  }

  /// Once at launch: rewrites old records, and clears what a crash or a temporary chat left behind,
  /// unless another copy of Enigma is open. Keep the lock for as long as the records are in use.
  /// `now` is when Enigma launched, since a task can finish before this runs.
  func open(now: Date = Date()) -> WorkspaceJournalLock? {
    try? Self.createFolder(directory)
    guard let lock = WorkspaceJournalLock(in: directory) else { return nil }
    if lock.takeAlone() { tidy(now: now) }
    lock.share()
    return lock
  }

  /// Safe to stop anywhere, but not to run twice at once. An old record goes only once its new form
  /// has been read back and matches. One beside a new form is never the older of the two: an older
  /// copy of Enigma was still saving it.
  private func tidy(now: Date) {
    let files = FileManager.default
    for entry in entries() {
      switch entry {
      case .unfinished(let url): try? files.removeItem(at: url)
      case .record(let id):
        guard hasIndex(id) else {
          // Not one a task is saving right now.
          let changed = (try? folder(id).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
          if now.timeIntervalSince(changed) > 3_600 { try? files.removeItem(at: folder(id)) }
          continue
        }
        // One a crash cut short stays, since files may be half changed.
        // One made since launch isn't left behind: its chat is still open.
        if let index = try? index(in: folder(id)), index.finished, index.temporary || index.summary.count == 0,
           (index.createdAt ?? .distantPast) < now { try? delete(id) }
      case .old(let id):
        autoreleasepool {
          do { try rewrite(id) } catch { EnigmaLog.event("A saved file change couldn't be moved to the new format", error: error) }
        }
      }
    }
  }

  private func rewrite(_ id: UUID) throws {
    let saved = try savedAt(oldURL(id))
    let set = try oldRecord(at: oldURL(id))
    guard set.id == id else { throw Unreadable() }
    guard !set.isUndone, set.summary.count > 0 else { return try delete(id) }
    let store = WorkspaceJournalStore(directory: directory.appending(path: id.uuidString + ".tmp", directoryHint: .isDirectory))
    defer { try? FileManager.default.removeItem(at: store.directory) }
    var stored: Set<String> = []
    try store.save(set, finished: true, stored: &stored)
    guard try store.load(id) == set else { throw Unreadable() }
    try? FileManager.default.removeItem(at: folder(id))
    try FileManager.default.moveItem(at: store.folder(id), to: folder(id))
    // An older copy saved it again meanwhile: the next launch reads that.
    guard try savedAt(oldURL(id)) == saved else { return }
    try FileManager.default.removeItem(at: oldURL(id))
  }

  private func savedAt(_ url: URL) throws -> Date? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
  }

  // MARK: Files

  private enum Entry { case record(UUID), old(UUID), unfinished(URL) }

  /// Only names this store writes; anything else in the folder is left alone.
  private func entries() -> [Entry] {
    let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    return urls.compactMap { url in
      guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
      return switch url.pathExtension {
      case "": .record(id)
      case "json": .old(id)
      case "tmp": .unfinished(url)
      default: nil
      }
    }
  }

  private func folder(_ id: UUID) -> URL { directory.appending(path: id.uuidString, directoryHint: .isDirectory) }
  private func oldURL(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".json") }
  private func hasIndex(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: folder(id).appending(path: "index.json").path) }

  private func index(in folder: URL) throws -> Index {
    let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: folder.appending(path: "index.json")))
    guard index.version == Self.version else { throw Unreadable() }
    return index
  }

  private func oldRecord(at url: URL) throws -> WorkspaceChangeSet {
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    guard values.fileSize ?? 0 <= Self.oldRecordLimit else { throw Unreadable() }
    var set = try JSONDecoder().decode(WorkspaceChangeSet.self, from: Data(contentsOf: url))
    if set.createdAt == nil { set.createdAt = values.contentModificationDate }
    return set
  }

  private func write(_ index: Index) throws {
    try Self.write(JSONEncoder().encode(index), to: folder(index.id).appending(path: "index.json"))
  }

  private static func createFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }

  private static func write(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.synchronize()
  }

  private static func name(of data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

  private static func data(hex: String) -> Data? {
    guard hex.count == 64 else { return nil }
    let digits = Array(hex)
    let bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    return bytes.count == 32 ? Data(bytes) : nil
  }
}
