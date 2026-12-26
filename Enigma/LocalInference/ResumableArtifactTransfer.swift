import Foundation

/// Keeps the Mac from idle-sleeping, and the menu-bar app from being napped,
/// while a model package downloads and installs. The display may still sleep.
struct DownloadActivity: Sendable {
  /// Begins an activity and returns the call that ends it.
  var begin: @Sendable (_ reason: String) -> @Sendable () -> Void

  static let system = processInfo([.userInitiated, .idleSystemSleepDisabled])
  /// For work the person didn't start, such as a quiet upgrade: it lets the Mac sleep.
  static let background = processInfo(.background)

  private static func processInfo(_ options: ProcessInfo.ActivityOptions) -> DownloadActivity {
    DownloadActivity { reason in
      let token = ProcessActivityToken(ProcessInfo.processInfo.beginActivity(options: options, reason: reason))
      return { token.end() }
    }
  }
}

private final class ProcessActivityToken: @unchecked Sendable {
  private let lock = NSLock()
  private var token: (any NSObjectProtocol)?
  init(_ token: any NSObjectProtocol) { self.token = token }
  /// Ends the activity even if the end closure is never called.
  deinit { end() }
  /// Ends the activity once; later calls do nothing.
  func end() {
    let active: (any NSObjectProtocol)? = lock.withLock {
      defer { token = nil }
      return token
    }
    guard let active else { return }
    ProcessInfo.processInfo.endActivity(active)
  }
}

/// Retry, backoff and progress pacing for artifact transfers. Tests inject the
/// sleep and clock so they never wait in real time.
struct ArtifactTransferPolicy: Sendable {
  /// Consecutive refusals (an HTTP status, or an answer that can't be used) without new bytes
  /// before the transfer gives up.
  var attemptsWithoutProgress = 5
  /// The same for a connection that fails. Counted, not timed: a clock runs on while the Mac sleeps.
  var connectionAttemptsWithoutProgress = 5
  /// The shortest time between two progress updates; the final count is always delivered.
  var progressInterval: Duration = .milliseconds(100)
  var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
  /// Called on the delegate queue with the bytes on disk after each write, so
  /// tests can act once bytes have really landed instead of waiting for time.
  var didWrite: (@Sendable (Int64) -> Void)? = nil
  /// One line for each attempt, without addresses or paths.
  var log: @Sendable (String) -> Void = { EnigmaLog.event($0) }

  static let standard = ArtifactTransferPolicy()
  /// A model is gigabytes, so it waits about 27 minutes for a network that has gone.
  static let models = ArtifactTransferPolicy(connectionAttemptsWithoutProgress: 60)

  /// 1 s after an attempt that made progress, then 1, 2, 4, 8 s for each
  /// consecutive attempt without progress (doubling, capped at 30 s).
  static func backoff(attemptsWithoutProgress count: Int) -> Duration {
    .seconds(min(30, 1 << min(max(count - 1, 0), 5)))
  }

  static let transientStatusCodes: Set<Int> = [408, 429, 500, 502, 503, 504]

  static func isTransient(_ error: Error) -> Bool {
    if error is ArtifactTransferFailure { return true }
    guard let error = error as? URLError else { return false }
    // The last four are what a network change in the middle of a handshake or an answer looks like.
    return [URLError.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost,
            .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .secureConnectionFailed, .cannotLoadFromNetwork,
            .badServerResponse, .cannotParseResponse].contains(error.code)
  }
}

/// Passing faults of the transfer's own. Each is reported as a catalog error if the retry budget
/// runs out.
enum ArtifactTransferFailure: Error, Equatable {
  /// A retryable HTTP status, and how long the server asked to be left alone.
  case transientStatus(Int, retryAfter: Duration? = nil)
  /// An answer of another length than the file, such as a filter's page.
  case wrongLength
  /// The body ended cleanly before the whole file had come.
  case endedEarly
  /// The connection is crawling and a new one may not be.
  case slowConnection
}

/// Decides when a crawling connection is worth replacing. It measures in windows of 30 seconds,
/// and after two new connections that were no faster it leaves the file alone: the link is slow.
struct TransferSpeedWatch {
  static let window: Duration = .seconds(30)
  static let slowSpeed = 5_000_000.0
  static let maximumUnhelpful = 2

  let expectedByteCount: Int64
  private var windowStart: ContinuousClock.Instant?
  private var windowBytes: Int64 = 0
  private var best = 0.0
  private var lastReconnect: ContinuousClock.Instant?
  /// The speed that led to the last reconnect, until the next full window shows whether it helped.
  private var speedBefore: Double?
  private var unhelpful = 0

  init(expectedByteCount: Int64) { self.expectedByteCount = expectedByteCount }

  /// A connection began to deliver, with `bytes` on disk.
  mutating func began(at now: ContinuousClock.Instant, bytes: Int64) {
    windowStart = now
    windowBytes = bytes
  }

  /// A server that starts over would lose what is on disk each time.
  mutating func stop() { unhelpful = Self.maximumUnhelpful; speedBefore = nil }

  /// Whether to continue on a new connection, asked after each write.
  mutating func shouldReconnect(at now: ContinuousClock.Instant, bytes: Int64) -> Bool {
    guard let start = windowStart, start.duration(to: now) >= Self.window else { return false }
    let speed = Double(bytes - windowBytes) / (start.duration(to: now) / .seconds(1))
    began(at: now, bytes: bytes)
    if let before = speedBefore {
      unhelpful = speed >= before * 1.5 ? 0 : unhelpful + 1
      speedBefore = nil
    }
    best = max(best, speed)
    let isSlow = speed < best / 4 || best < Self.slowSpeed
    let secondsLeft = Double(expectedByteCount - bytes) / max(speed, 1)
    guard isSlow, secondsLeft > 60, unhelpful < Self.maximumUnhelpful,
          lastReconnect.map({ $0.duration(to: now) > .seconds(120) }) ?? true else { return false }
    lastReconnect = now
    speedBefore = speed
    return true
  }
}

/// Writes one artifact to `destination`, resuming with a `Range` request on
/// the original URL after a transient failure. The original URL is always
/// re-requested because the redirected CDN URL is signed and expires.
struct ResumableArtifactTransfer: Sendable {
  let url: URL
  let expectedByteCount: Int64
  let destination: URL
  /// What the log calls it: model, projector or runtime.
  var part = "file"
  /// Continues from what an earlier transfer left at `destination`.
  var resumesFile = false
  let policy: ArtifactTransferPolicy
  let updates: AsyncStream<ModelDownloadProgress>.Continuation

  func run(session: URLSession) async throws {
    if !resumesFile || !FileManager.default.fileExists(atPath: destination.path) {
      guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
      }
    }
    let handle = try FileHandle(forWritingTo: destination)
    do {
      var kept = Int64(try handle.seekToEnd())
      if kept > expectedByteCount {
        try handle.truncate(atOffset: 0)
        kept = 0
      }
      let delegate = ArtifactTransferDelegate(handle: handle, bytesOnDisk: kept, expectedByteCount: expectedByteCount,
                                              part: part, policy: policy, updates: updates)
      if kept < expectedByteCount {
        try await withTaskCancellationHandler {
          try await transfer(configuration: session.configuration, delegate: delegate)
        } onCancel: { delegate.cancel() }
      }
      // On disk, not only in memory, before anything records the file as whole.
      try handle.synchronize()
      try handle.close()
    } catch {
      Self.close(handle)
      throw error
    }
  }

  private func transfer(configuration: URLSessionConfiguration, delegate: ArtifactTransferDelegate) async throws {
    // Consecutive attempts without new bytes: together they decide the wait between them, and each kind has its budget.
    var failedConnections = 0
    var refusals = 0
    // The furthest the file has reached. After a server ignores `Range` the
    // file restarts from zero, and refilling it is not progress until it
    // passes this point, so a server that always restarts and drops still
    // exhausts the budget.
    var highWaterMark = delegate.bytesOnDisk
    while true {
      try Task.checkCancellation()
      let offset = delegate.bytesOnDisk
      var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
      if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
      // A session keeps its connections, so a retry on the same one could get the bad one back.
      let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
      defer { session.invalidateAndCancel() }
      do {
        try await delegate.perform(session.dataTask(with: request), offset: offset)
        guard delegate.bytesOnDisk == expectedByteCount else { throw ArtifactTransferFailure.endedEarly }
        return
      } catch {
        if Task.isCancelled || error is CancellationError { throw CancellationError() }
        guard ArtifactTransferPolicy.isTransient(error) else { throw error }
        // Every byte arrived before the connection closed; the checksum decides.
        if delegate.bytesOnDisk == expectedByteCount { return }
        let onDisk = delegate.bytesOnDisk
        let madeProgress = onDisk > highWaterMark
        if madeProgress {
          highWaterMark = onDisk
          (failedConnections, refusals) = (0, 0)
        }
        // Not a failure: it goes on at once, and counts toward nothing.
        if error as? ArtifactTransferFailure == .slowConnection { continue }
        if !madeProgress {
          if error is URLError { failedConnections += 1 } else { refusals += 1 }
        }
        guard failedConnections < policy.connectionAttemptsWithoutProgress,
              refusals < policy.attemptsWithoutProgress else {
          switch error as? ArtifactTransferFailure {
          case nil: throw error
          case .endedEarly:
            throw LocalModelCatalogError.unexpectedDownloadSize(expected: expectedByteCount, actual: onDisk)
          default: throw LocalModelCatalogError.invalidResponse
          }
        }
        let attemptsWithoutProgress = failedConnections + refusals
        if attemptsWithoutProgress > 0 { delegate.reportWaiting() }
        var wait = ArtifactTransferPolicy.backoff(attemptsWithoutProgress: attemptsWithoutProgress)
        if case ArtifactTransferFailure.transientStatus(_, let asked?) = error { wait = max(wait, asked) }
        try await policy.sleep(wait)
      }
    }
  }

  /// Decides how a response continues the bytes already on disk.
  enum ResponsePlan: Equatable { case append, restart }

  static func validate(_ response: URLResponse, offset: Int64, expectedByteCount: Int64) throws -> ResponsePlan {
    guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
      throw LocalModelCatalogError.invalidResponse
    }
    if ArtifactTransferPolicy.transientStatusCodes.contains(http.statusCode) {
      // At most five minutes, so a mistaken header can't stop a download for hours.
      let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
      throw ArtifactTransferFailure.transientStatus(http.statusCode,
        retryAfter: seconds.flatMap { $0 > 0 ? .seconds(min($0, 300)) : nil })
    }
    // A page of a filter or a sign-in, sent as a 200, must not become part of the file. Its length
    // may be unknown (-1), when it is compressed or sent in chunks. A longer body is left to the
    // size limit, which says so.
    if (200..<300).contains(http.statusCode), http.mimeType?.lowercased() == "text/html" { throw ArtifactTransferFailure.wrongLength }
    let isOtherLength = http.expectedContentLength >= 0 && http.expectedContentLength != expectedByteCount
    if offset == 0 {
      guard http.statusCode == 200 else { throw LocalModelCatalogError.invalidResponse }
      if isOtherLength, http.expectedContentLength < expectedByteCount { throw ArtifactTransferFailure.wrongLength }
      return .append
    }
    switch http.statusCode {
    case 200:
      // The server ignored the range and is sending the whole file again.
      if isOtherLength { throw ArtifactTransferFailure.wrongLength }
      return .restart
    case 206:
      guard let range = http.value(forHTTPHeaderField: "Content-Range").flatMap(ContentRange.init),
            range.start == offset, range.total == expectedByteCount, range.end == expectedByteCount - 1 else {
        // A range that stops short of the end is not requested, so it is rejected.
        throw LocalModelCatalogError.resumeRefused
      }
      return .append
    case 416: throw LocalModelCatalogError.resumeRefused
    default:
      throw LocalModelCatalogError.invalidResponse
    }
  }

  private static func close(_ handle: FileHandle) {
    do { try handle.close() } catch { }
  }
}

/// `Content-Range: bytes <start>-<end>/<total>`.
struct ContentRange: Equatable {
  let start: Int64
  let end: Int64
  let total: Int64

  init(start: Int64, end: Int64, total: Int64) {
    self.start = start
    self.end = end
    self.total = total
  }

  init?(_ header: String) {
    let value = header.trimmingCharacters(in: .whitespaces)
    guard value.lowercased().hasPrefix("bytes ") else { return nil }
    let parts = value.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let total = Int64(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
    let bounds = parts[0].split(separator: "-", omittingEmptySubsequences: false)
    guard bounds.count == 2, let start = Int64(bounds[0].trimmingCharacters(in: .whitespaces)),
          let end = Int64(bounds[1].trimmingCharacters(in: .whitespaces)) else { return nil }
    self.init(start: start, end: end, total: total)
  }
}

/// Spaces progress updates at least `interval` apart. A forced update (a
/// restart) is always sent.
struct ProgressThrottle {
  let interval: Duration
  private var lastEmission: ContinuousClock.Instant?

  init(interval: Duration) { self.interval = interval }

  mutating func shouldEmit(at now: ContinuousClock.Instant, force: Bool = false) -> Bool {
    if !force, let lastEmission, lastEmission.duration(to: now) < interval { return false }
    lastEmission = now
    return true
  }
}

/// Appends response bodies to one file handle. URLSession calls the delegate
/// methods on its own serial queue, so the file is only touched there and
/// without the lock; the lock guards the state that `perform`, `cancel` and
/// `bytesOnDisk` share with the transfer task, so they never wait on disk I/O.
private final class ArtifactTransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let handle: FileHandle
  private let expectedByteCount: Int64
  private let part: String
  private let policy: ArtifactTransferPolicy
  private let updates: AsyncStream<ModelDownloadProgress>.Continuation
  private let lock = NSLock()

  /// One request for the file, from where it stood. The transfer waits for its end.
  private struct Request {
    let task: URLSessionDataTask
    let offset: Int64
    let continuation: CheckedContinuation<Void, Error>
  }

  private enum Attempt {
    case none
    case asking(Request)
    /// The answer fits. `unknownLengthFrom` is where one of unknown length began, which can't be told
    /// from a page that isn't the file.
    case receiving(Request, unknownLengthFrom: Int64?)
    /// Enigma ended it, for this reason, and the session has yet to say so.
    case ending(Request, Error)
    /// The person stopped the download: nothing starts after it.
    case cancelled

    var request: Request? {
      switch self {
      case .none, .cancelled: nil
      case .asking(let request), .receiving(let request, _), .ending(let request, _): request
      }
    }
  }

  // Shared state, guarded by `lock`.
  private var written: Int64
  private var attempt = Attempt.none
  // Used only on the delegate queue.
  private var throttle: ProgressThrottle
  private var speed: TransferSpeedWatch
  private var started: ContinuousClock.Instant?
  private var status: Int?
  private var networkProtocol: String?

  init(handle: FileHandle, bytesOnDisk: Int64, expectedByteCount: Int64, part: String, policy: ArtifactTransferPolicy,
       updates: AsyncStream<ModelDownloadProgress>.Continuation) {
    self.handle = handle
    written = bytesOnDisk
    self.expectedByteCount = expectedByteCount
    self.part = part
    speed = TransferSpeedWatch(expectedByteCount: expectedByteCount)
    self.policy = policy
    self.updates = updates
    throttle = ProgressThrottle(interval: policy.progressInterval)
  }

  var bytesOnDisk: Int64 { lock.withLock { written } }

  /// Between attempts, when no delegate method runs.
  func reportWaiting() {
    updates.yield(ModelDownloadProgress(receivedByteCount: bytesOnDisk, expectedByteCount: expectedByteCount,
                                        phase: .waitingForNetwork))
  }

  func perform(_ task: URLSessionDataTask, offset: Int64) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let starts = lock.withLock {
        // Cancellation can arrive before the task has been registered.
        if case .cancelled = attempt { return false }
        started = policy.now()
        status = nil
        networkProtocol = nil
        attempt = .asking(Request(task: task, offset: offset, continuation: continuation))
        return true
      }
      if starts { return task.resume() }
      task.cancel()
      continuation.resume(throwing: CancellationError())
    }
  }

  func cancel() {
    let active = lock.withLock {
      let request = attempt.request
      attempt = request.map { .ending($0, CancellationError()) } ?? .cancelled
      return request?.task
    }
    active?.cancel()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
    let asking: Request? = lock.withLock {
      status = (response as? HTTPURLResponse)?.statusCode
      if case .asking(let request) = attempt { return request }
      return nil
    }
    guard let asking else { return completionHandler(.cancel) }
    do {
      if try ResumableArtifactTransfer.validate(response, offset: asking.offset, expectedByteCount: expectedByteCount) == .restart {
        try handle.truncate(atOffset: 0)
        lock.withLock { written = 0 }
        speed.stop()
        emit(0, force: true)
      }
      speed.began(at: policy.now(), bytes: bytesOnDisk)
      let accepted = lock.withLock {
        guard case .asking(let request) = attempt else { return false }
        attempt = .receiving(request, unknownLengthFrom: response.expectedContentLength < 0 ? written : nil)
        return true
      }
      completionHandler(accepted ? .allow : .cancel)
    } catch {
      end(error)
      completionHandler(.cancel)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    // Only this serial queue changes `written` while a task runs.
    let current: Int64? = lock.withLock {
      if case .receiving = attempt { return written }
      return nil
    }
    guard let current else { return }
    let next = current + Int64(data.count)
    guard next <= expectedByteCount else {
      // Stop as soon as the bytes on disk would exceed the manifest size.
      fail(dataTask, LocalModelCatalogError.unexpectedDownloadSize(expected: expectedByteCount, actual: next))
      return
    }
    do { try handle.write(contentsOf: data) } catch {
      fail(dataTask, error)
      return
    }
    lock.withLock { written = next }
    policy.didWrite?(next)
    emit(next, force: false)
    if speed.shouldReconnect(at: policy.now(), bytes: next) { fail(dataTask, ArtifactTransferFailure.slowConnection) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
    lock.withLock { networkProtocol = metrics.transactionMetrics.last?.networkProtocolName }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                  completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void) {
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let ended: (request: Request, outcome: Result<Void, Error>, summary: String, unknownLengthFrom: Int64?)? = lock.withLock {
      let outcome: Result<Void, Error>
      var start: Int64?
      let request: Request
      switch attempt {
      case .none, .cancelled: return nil
      case .asking(let asked): (request, outcome) = (asked, .failure(error ?? LocalModelCatalogError.invalidResponse))
      case .receiving(let answered, let from): (request, outcome, start) = (answered, error.map(Result.failure) ?? .success(()), from)
      case .ending(let ended, let reason): (request, outcome) = (ended, .failure(reason))
      }
      attempt = if case .failure(is CancellationError) = outcome { .cancelled } else { .none }
      return (request, outcome, summary(of: outcome, from: request.offset), start)
    }
    guard let ended else { return }
    policy.log(ended.summary)
    // It ended as if whole, but isn't the whole file: it was something else.
    if case .success = ended.outcome, let start = ended.unknownLengthFrom, bytesOnDisk < expectedByteCount,
       (try? handle.truncate(atOffset: UInt64(start))) != nil {
      lock.withLock { written = start }
    }
    ended.request.continuation.resume(with: ended.outcome)
  }

  /// What the attempt did, for the log of a slow or failed install. Called with the lock held.
  private func summary(of outcome: Result<Void, Error>, from offset: Int64) -> String {
    let seconds = started.map { $0.duration(to: policy.now()) / .seconds(1) } ?? 0
    let bytes = Double(max(0, written - offset))
    var facts = [offset > 0 ? "resumed at \(offset / 1_000_000) MB" : "from the start",
                 String(format: "%.1f MB in %.1f s (%.2f MB/s)", bytes / 1_000_000, seconds, bytes / 1_000_000 / max(seconds, 0.001))]
    if let status { facts.append("HTTP \(status)") }
    if let networkProtocol { facts.append(networkProtocol) }
    switch outcome {
    case .success: facts.append(written == expectedByteCount ? "complete" : "ended early")
    case .failure(is CancellationError): facts.append("cancelled")
    case .failure(ArtifactTransferFailure.slowConnection): facts.append("slow, trying a new connection")
    case .failure(let error):
      let error = error as NSError
      facts.append("\(error.domain) \(error.code)")
    }
    return "Download of the \(part): " + facts.joined(separator: ", ")
  }

  private func fail(_ task: URLSessionDataTask, _ error: Error) {
    end(error)
    task.cancel()
  }

  /// The first reason counts, unless the person cancels: what follows it comes from ending the attempt.
  private func end(_ reason: Error) {
    lock.withLock {
      switch attempt {
      case .asking(let request), .receiving(let request, _): attempt = .ending(request, reason)
      case .none, .ending, .cancelled: break
      }
    }
  }

  /// The stream keeps only the newest update, so the main actor never works
  /// through a backlog of stale values.
  private func emit(_ byteCount: Int64, force: Bool) {
    guard throttle.shouldEmit(at: policy.now(), force: force) else { return }
    updates.yield(ModelDownloadProgress(receivedByteCount: byteCount, expectedByteCount: expectedByteCount))
  }
}

extension FileManager {
  /// A file's size now, 0 when there is none. A URL's resource values are kept with the URL, so a
  /// second read of a growing file would give the first answer.
  func byteCount(atPath path: String) -> Int64 {
    ((try? attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
  }

  /// Removes an item if it exists, ignoring failures. Download cleanup uses it
  /// so that cleanup can never replace the error that ended a transfer.
  func removeItemIfPresent(at url: URL) {
    guard fileExists(atPath: url.path) else { return }
    do { try removeItem(at: url) } catch { }
  }

  /// Leaves something that can be downloaded again out of Time Machine.
  func excludeFromBackup(_ url: URL) {
    var url = url, values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }
}
