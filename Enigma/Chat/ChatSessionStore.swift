import Foundation
import Synchronization

/// An entry that can't be read costs only itself, not the list it is in.
struct Lossy<Value: Decodable>: Decodable {
  let value: Value?

  init(from decoder: any Decoder) {
    do { value = .some(try Value(from: decoder)) } catch { value = nil }
  }
}

struct ChatSessionStore: Sendable {
  static let maximumRetainedSessions = 10
  /// How long the copy of a history that couldn't be fully read is kept.
  static let unreadableCopyLifetime: TimeInterval = 7 * 24 * 60 * 60

  private let fileURL: URL
  /// The one copy of a history that couldn't be fully read, since the next save replaces the file.
  let unreadableCopyURL: URL
  /// Tests that use the installed app's folder only read it.
  private let keepsCopies: Bool

  init(applicationSupportDirectory: URL? = nil) {
    let directory = applicationSupportDirectory ?? EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight", directoryHint: .isDirectory)
    fileURL = directory.appending(path: "chats.json")
    unreadableCopyURL = directory.appending(path: "chats-unreadable.json")
    keepsCopies = applicationSupportDirectory != nil || !TestHost.isActive
  }

  func load(now: Date = .now) -> [ChatSession] {
    removeExpiredCopy(now: now)
    do {
      let entries = try decoder.decode([Lossy<ChatSession>].self, from: Data(contentsOf: fileURL))
      let sessions = entries.compactMap(\.value)
      if sessions.count < entries.count {
        EnigmaLog.event("Chat history: \(entries.count - sessions.count) of \(entries.count) chats could not be read")
        keepUnreadableCopy(now: now)
      }
      return normalized(sessions)
    } catch CocoaError.fileReadNoSuchFile {
      return []
    } catch {
      EnigmaLog.event("Chat history could not be read", error: error)
      keepUnreadableCopy(now: now)
      return []
    }
  }

  private func keepUnreadableCopy(now: Date) {
    guard keepsCopies else { return }
    let files = FileManager.default
    try? files.removeItem(at: unreadableCopyURL)
    // A second link to the same file needs no disk space or permission to read it, and a save
    // replaces `chats.json` without touching it. The file itself stays: the next launch may read it.
    do { try files.linkItem(at: fileURL, to: unreadableCopyURL) } catch { try? files.copyItem(at: fileURL, to: unreadableCopyURL) }
    // Its age counts from here, not from the last save.
    try? files.setAttributes([.modificationDate: now], ofItemAtPath: unreadableCopyURL.path)
  }

  private func removeExpiredCopy(now: Date) {
    guard keepsCopies, let kept = (try? FileManager.default.attributesOfItem(atPath: unreadableCopyURL.path))?[.modificationDate] as? Date,
          now.timeIntervalSince(kept) > Self.unreadableCopyLifetime else { return }
    try? FileManager.default.removeItem(at: unreadableCopyURL)
  }

  /// Takes a deleted chat out of that copy too, and leaves the others for a repair. A copy that can't
  /// be read or taken apart goes whole, unless it plainly doesn't name the chat.
  func forget(_ id: UUID) {
    let files = FileManager.default
    guard keepsCopies, let kept = (try? files.attributesOfItem(atPath: unreadableCopyURL.path))?[.modificationDate] as? Date else { return }
    let data = try? Data(contentsOf: unreadableCopyURL)
    if let data, data.range(of: Data(id.uuidString.utf8)) == nil { return }
    let entries = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [Any] } ?? []
    let others = entries.filter { ($0 as? [String: Any])?["id"] as? String != id.uuidString }
    do {
      guard !others.isEmpty, others.count < entries.count else { return try files.removeItem(at: unreadableCopyURL) }
      // Atomic, so `chats.json` isn't written through a link the two may share. Its age stays.
      try JSONSerialization.data(withJSONObject: others).write(to: unreadableCopyURL, options: .atomic)
      try files.setAttributes([.modificationDate: kept], ofItemAtPath: unreadableCopyURL.path)
    } catch {
      EnigmaLog.event("A deleted chat could not be taken out of the unreadable history", error: error)
    }
  }

  func save(_ sessions: [ChatSession]) throws {
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try encoder.encode(normalized(sessions)).write(to: fileURL, options: .atomic)
  }

  private func normalized(_ sessions: [ChatSession]) -> [ChatSession] {
    Array(
      sessions.sorted { $0.lastActivityAt > $1.lastActivityAt }
        .prefix(Self.maximumRetainedSessions)
    )
  }

  private var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  private var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

/// Best-effort temporary history: one background write and one replaceable pending snapshot.
@MainActor
final class ChatSessionWriter {
  typealias Snapshot = @MainActor () -> [ChatSession]?
  typealias Sleep = @Sendable (Duration) async throws -> Void
  typealias Log = @Sendable (String, (any Error)?) -> Void

  private let archive: Archive
  private let sleep: Sleep
  private let queue = DispatchQueue(label: "Enigma.chat-history", qos: .utility)
  private var pendingSnapshot: Snapshot?
  private var delayedSave: Task<Void, Never>?
  private var writeTask: Task<Void, Never>?

  init(
    sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
    log: @escaping Log = { message, error in
      if let error { EnigmaLog.event(message, error: error) } else { EnigmaLog.event(message) }
    },
    write: @escaping @Sendable ([ChatSession]) throws -> Void
  ) {
    self.sleep = sleep
    archive = Archive(write: write, log: log)
  }

  /// Writes on the queue. A failed temporary-history save must not change a live request's
  /// state, so it's only logged: the first of a run of failures, and the save that ends it.
  private final class Archive: Sendable {
    private let write: @Sendable ([ChatSession]) throws -> Void
    private let log: Log
    private let isFailing = Mutex(false)

    init(write: @escaping @Sendable ([ChatSession]) throws -> Void, log: @escaping Log) {
      self.write = write
      self.log = log
    }

    func save(_ sessions: [ChatSession]) {
      do {
        try write(sessions)
        if isFailing.withLock({ let was = $0; $0 = false; return was }) { log("Chat history is saving again", nil) }
      } catch {
        if !isFailing.withLock({ let was = $0; $0 = true; return was }) { log("Chat history could not be saved", error) }
      }
    }
  }

  func schedule(immediately: Bool = false, snapshot: @escaping Snapshot) {
    // Snapshot lazily so each token need not copy the growing transcript.
    pendingSnapshot = snapshot
    if immediately { flush(); return }
    guard delayedSave == nil else { return }
    delayedSave = Task { [weak self, sleep] in
      do { try await sleep(.milliseconds(500)) }
      catch { return }
      guard !Task.isCancelled else { return }
      self?.flush()
    }
  }

  func flush() {
    delayedSave?.cancel()
    delayedSave = nil
    guard writeTask == nil, let snapshot = pendingSnapshot else { return }
    pendingSnapshot = nil
    guard let sessions = snapshot() else { return }
    // Queued here, not in the task: a quit in this same turn still finds it on the queue.
    // Encoding and atomic replacement both run off the UI thread.
    let (written, continuation) = AsyncStream<Void>.makeStream()
    queue.async { [archive] in
      archive.save(sessions)
      continuation.finish()
    }
    writeTask = Task { [weak self] in
      for await _ in written {}
      guard let self else { return }
      self.writeTask = nil
      // Never start a newer write until the previous replacement has finished.
      if self.delayedSave == nil { self.flush() }
    }
  }

  /// Writes everything pending before returning, for a quit: waits for a write in progress,
  /// then saves the newest state.
  func flushSynchronously() {
    delayedSave?.cancel()
    delayedSave = nil
    let latest = pendingSnapshot?()
    pendingSnapshot = nil
    queue.sync { [archive] in
      if let latest { archive.save(latest) }
    }
  }

  /// Await best-effort saves when verifying the archive; UI actions only enqueue them.
  func waitForPendingWrites() async {
    flush()
    while let task = writeTask {
      await task.value
      flush()
    }
  }
}
