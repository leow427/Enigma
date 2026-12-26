import CryptoKit
import Foundation
import Synchronization
import XCTest
@testable import Enigma

final class ResumableArtifactTransferTests: XCTestCase {
  func testDroppedConnectionResumesWithRangeRequestOnTheOriginalURL() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .serve])
    let sleeps = TransferSleepRecorder()
    let progress = TransferProgressRecorder()
    try await fixture.artifact.download(to: fixture.output, session: fixture.session,
      policy: fixture.observing(sleeps.policy(progressInterval: .zero))) { await progress.record($0) }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil, "bytes=100000-"])
    XCTAssertEqual(sleeps.durations, [.seconds(1)])
    let values = await progress.values.map(\.receivedByteCount)
    XCTAssertEqual(values, values.sorted(), "Progress must not move backwards across a resume")
    XCTAssertEqual(values.last, 300_000)
  }

  func testServerIgnoringRangeRestartsTheFileFromZero() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .ignoreRange])
    let progress = TransferProgressRecorder()
    try await fixture.artifact.download(to: fixture.output, session: fixture.session,
      policy: fixture.observing(TransferSleepRecorder().policy(progressInterval: .zero))) { await progress.record($0) }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil, "bytes=100000-"])
    // Progress may move back here, because the file restarts from zero.
    let values = await progress.values.map(\.receivedByteCount)
    XCTAssertEqual(values.last, 300_000)
  }

  func testServerThatAlwaysIgnoresRangeAndDropsExhaustsTheBudget() async throws {
    // Refilling a restarted file is not progress until it passes the furthest
    // point reached before, so this cannot loop forever.
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.ignoreRangeAndDrop(after: 50_000)])
    let sleeps = TransferSleepRecorder()
    do {
      try await fixture.artifact.download(to: fixture.output, session: fixture.session,
        policy: fixture.observing(sleeps.policy())) { _ in }
      XCTFail("Expected the retry budget to run out")
    } catch {
      XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost, "\(error)")
    }
    XCTAssertEqual(fixture.ranges, [nil] + Array(repeating: "bytes=50000-", count: 5))
    XCTAssertEqual(sleeps.durations, [1, 1, 2, 4, 8].map { Duration.seconds($0) })
    XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.output.path))
  }

  func testMismatchedOrShortContentRangeFailsWithoutKeepingData() async throws {
    // The last header is a 206 that stops short of the end: it is rejected
    // rather than accepted and left to fail the final size check.
    for header in ["bytes 0-299999/300000", "bytes 100000-299999/999999", "bytes */300000",
                   "bytes 100000-199999/300000"] {
      let fixture = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .partial(contentRange: header)])
      do {
        try await fixture.artifact.download(to: fixture.output, session: fixture.session,
          policy: fixture.observing(TransferSleepRecorder().policy())) { _ in }
        XCTFail("A mismatched Content-Range must fail: \(header)")
      } catch {
        XCTAssertEqual(error as? LocalModelCatalogError, .resumeRefused, header)
      }
      XCTAssertEqual(fixture.ranges, [nil, "bytes=100000-"], header)
      XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.output.path), header)
    }
  }

  /// Something between that can't answer a range would refuse every later install too.
  func testARefusedResumeStartsOverOnce() async throws {
    let unusable = ScriptedArtifactProtocol.Step.partial(contentRange: "bytes 0-9/10")
    for refusal in [ScriptedArtifactProtocol.Step.status(416), unusable] {
      let fixture = try Fixture(in: self, bytes: 300_000, steps: [refusal, .serve])
      let directory = fixture.output.deletingLastPathComponent()
      let kept = directory.appending(path: LocalModelLeftover.partial(checksum: fixture.artifact.checksumSHA256).name)
      try fixture.body.prefix(100_000).write(to: kept)
      let partial = PartialDownload(fixture.artifact, in: directory, staging: directory, destination: directory.appending(path: "model.gguf"))
      try await partial.download(part: "model", session: fixture.session, policy: .immediate) { _ in }
      XCTAssertEqual(fixture.ranges, ["bytes=100000-", nil], "\(refusal)")
      XCTAssertEqual(try Data(contentsOf: kept), fixture.body, "\(refusal)")
      partial.finish(keeps: false)
    }
    // A refusal of the file itself says nothing about the bytes.
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.status(403)])
    let directory = fixture.output.deletingLastPathComponent()
    let kept = directory.appending(path: LocalModelLeftover.partial(checksum: fixture.artifact.checksumSHA256).name)
    try fixture.body.prefix(100_000).write(to: kept)
    let partial = PartialDownload(fixture.artifact, in: directory, staging: directory, destination: directory.appending(path: "model.gguf"))
    do {
      try await partial.download(part: "model", session: fixture.session, policy: .immediate) { _ in }
      XCTFail("Expected the refusal")
    } catch { XCTAssertEqual(error as? LocalModelCatalogError, .invalidResponse) }
    XCTAssertEqual(fixture.ranges, ["bytes=100000-"])
    XCTAssertEqual(try Data(contentsOf: kept).count, 100_000)
    partial.finish(keeps: false)
  }

  /// Something else in the file, such as a page a network sent in between, costs one more download and no more.
  func testAFileThatCameWrongStartsOverOnce() async throws {
    for (steps, isWhole) in [([ScriptedArtifactProtocol.Step.unsizedPage(type: "application/octet-stream"), .serve], true),
                             ([.unsizedPage(type: "application/octet-stream")], false)] {
      let page = Data("<html>Sign in</html>".utf8)
      let fixture = try Fixture(in: self, bytes: page.count, steps: steps)
      let directory = fixture.output.deletingLastPathComponent()
      let partial = PartialDownload(fixture.artifact, in: directory, staging: directory, destination: directory.appending(path: "model.gguf"))
      do {
        try await partial.download(part: "model", session: fixture.session, policy: .immediate) { _ in }
        XCTAssertTrue(isWhole)
      } catch {
        XCTAssertFalse(isWhole, "\(error)")
        XCTAssertEqual(error as? LocalModelCatalogError, .checksumMismatch)
      }
      XCTAssertEqual(fixture.ranges, [nil, nil])
      partial.finish(keeps: false)
    }
  }

  func testResponseValidationRequiresTheRestOfTheFile() throws {
    let url = URL(string: "https://example.test/model.gguf")!
    func response(_ status: Int, _ range: String?) -> HTTPURLResponse {
      HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
        headerFields: range.map { ["Content-Range": $0] } ?? [:])!
    }
    XCTAssertEqual(try ResumableArtifactTransfer.validate(response(200, nil), offset: 0, expectedByteCount: 10), .append)
    XCTAssertEqual(try ResumableArtifactTransfer.validate(response(206, "bytes 4-9/10"), offset: 4, expectedByteCount: 10), .append)
    XCTAssertEqual(try ResumableArtifactTransfer.validate(response(200, nil), offset: 4, expectedByteCount: 10), .restart)
    XCTAssertThrowsError(try ResumableArtifactTransfer.validate(response(206, "bytes 4-8/10"), offset: 4, expectedByteCount: 10))
    XCTAssertThrowsError(try ResumableArtifactTransfer.validate(response(206, "bytes 0-9/10"), offset: 0, expectedByteCount: 10))
    XCTAssertThrowsError(try ResumableArtifactTransfer.validate(
      HTTPURLResponse(url: URL(string: "http://example.test/model.gguf")!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
      offset: 0, expectedByteCount: 10))
  }

  func testPersistentDropExhaustsTheRetryBudgetWithTheNetworkError() async throws {
    let fixture = try Fixture(in: self, bytes: 4_096, steps: [.fail(.networkConnectionLost)])
    let sleeps = TransferSleepRecorder()
    do {
      try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: sleeps.policy()) { _ in }
      XCTFail("Expected the retry budget to run out")
    } catch {
      XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost, "\(error)")
    }
    XCTAssertEqual(fixture.ranges.count, 5)
    XCTAssertEqual(sleeps.durations, [.seconds(1), .seconds(2), .seconds(4), .seconds(8)])
    XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.output.path))
  }

  func testProgressResetsTheRetryBudget() async throws {
    // Each drop delivers new bytes, so six interrupted attempts still finish.
    let steps: [ScriptedArtifactProtocol.Step] = Array(repeating: .drop(after: 1_000), count: 6) + [.serve]
    let fixture = try Fixture(in: self, bytes: 10_000, steps: steps)
    let sleeps = TransferSleepRecorder()
    try await fixture.artifact.download(to: fixture.output, session: fixture.session,
      policy: fixture.observing(sleeps.policy())) { _ in }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil] + (1...6).map { "bytes=\($0 * 1_000)-" })
    XCTAssertEqual(sleeps.durations, Array(repeating: .seconds(1), count: 6))
  }

  func testTransientStatusesRetryAndPermanentStatusesFailImmediately() async throws {
    for status in [408, 429, 500, 502, 503, 504] {
      let fixture = try Fixture(in: self, bytes: 4_096, steps: [.status(status), .serve])
      try await fixture.artifact.download(to: fixture.output, session: fixture.session,
        policy: TransferSleepRecorder().policy()) { _ in }
      XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body, "\(status)")
      XCTAssertEqual(fixture.ranges, [nil, nil], "\(status)")
    }
    for status in [401, 403, 404] {
      let fixture = try Fixture(in: self, bytes: 4_096, steps: [.status(status), .serve])
      let sleeps = TransferSleepRecorder()
      do {
        try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: sleeps.policy()) { _ in }
        XCTFail("HTTP \(status) must not be retried into success")
      } catch {
        XCTAssertEqual(error as? LocalModelCatalogError, .invalidResponse, "\(status)")
      }
      XCTAssertEqual(fixture.ranges.count, 1, "\(status)")
      XCTAssertTrue(sleeps.durations.isEmpty)
    }
    let unavailable = try Fixture(in: self, bytes: 4_096, steps: [.status(503)])
    do {
      try await unavailable.artifact.download(to: unavailable.output, session: unavailable.session,
        policy: TransferSleepRecorder().policy()) { _ in }
      XCTFail("A server that stays unavailable must fail")
    } catch {
      XCTAssertEqual(error as? LocalModelCatalogError, .invalidResponse)
    }
    XCTAssertEqual(unavailable.ranges.count, 5)
  }

  func testCancellationDuringBackoffThrowsPromptly() async throws {
    let fixture = try Fixture(in: self, bytes: 4_096, steps: [.fail(.networkConnectionLost)])
    let backingOff = expectation(description: "The transfer is waiting to retry")
    var policy = ArtifactTransferPolicy()
    policy.sleep = { _ in
      backingOff.fulfill()
      try await Task.sleep(for: .seconds(600))
    }
    let task = Task { [policy] in
      try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { _ in }
    }
    await fulfillment(of: [backingOff], timeout: 5)
    let cancelled = ContinuousClock.now
    task.cancel()
    do {
      try await task.value
      XCTFail("Expected cancellation")
    } catch {
      XCTAssertTrue(error is CancellationError, "\(error)")
    }
    XCTAssertLessThan(cancelled.duration(to: .now), .seconds(2))
    XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.output.path))
  }

  func testOversizedBodyIsRejectedWhileItArrives() async throws {
    let fixture = try Fixture(in: self, bytes: 512 * 1024, expectedByteCount: 65_536, steps: [.chunks(of: 16_384)])
    do {
      try await fixture.artifact.download(to: fixture.output, session: fixture.session,
        policy: TransferSleepRecorder().policy()) { _ in }
      XCTFail("Expected the size limit")
    } catch {
      guard case .unexpectedDownloadSize(let expected, let actual) = error as? LocalModelCatalogError else {
        return XCTFail("Wrong error: \(error)")
      }
      // URLSession may coalesce chunks; stopping before a paused server
      // finishes is covered by LocalVisionTests.
      XCTAssertEqual(expected, 65_536)
      XCTAssertGreaterThan(actual, expected)
    }
    XCTAssertEqual(fixture.ranges.count, 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.output.path))
  }

  func testProgressThrottleSpacesUpdatesByTheInterval() {
    let start = ContinuousClock.now
    var throttle = ProgressThrottle(interval: .milliseconds(100))
    XCTAssertTrue(throttle.shouldEmit(at: start), "The first update is sent at once")
    XCTAssertFalse(throttle.shouldEmit(at: start + .milliseconds(99)))
    XCTAssertTrue(throttle.shouldEmit(at: start + .milliseconds(100)))
    XCTAssertTrue(throttle.shouldEmit(at: start + .milliseconds(101), force: true), "A restart is always sent")
    XCTAssertFalse(throttle.shouldEmit(at: start + .milliseconds(150)))
    // 2,000 chunks a millisecond apart produce about one update per 100 chunks.
    var paced = ProgressThrottle(interval: .milliseconds(100))
    let sent = (0..<2_000).filter { paced.shouldEmit(at: start + .milliseconds($0)) }
    XCTAssertEqual(sent.count, 20)
    XCTAssertEqual(sent.prefix(3), [0, 100, 200])
  }

  func testFrozenClockSendsOnlyTheFirstUpdateAndTheFinalCount() async throws {
    let fixture = try Fixture(in: self, bytes: 200_000, steps: [.chunks(of: 100)])
    let start = ContinuousClock.now
    var policy = TransferSleepRecorder().policy()
    policy.now = { start }
    let progress = TransferProgressRecorder()
    try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { await progress.record($0) }
    let values = await progress.values
    XCTAssertLessThanOrEqual(values.count, 2)
    XCTAssertEqual(values.last?.receivedByteCount, 200_000)
  }

  func testSlowProgressConsumerSeesOnlyTheNewestUpdate() async throws {
    let fixture = try Fixture(in: self, bytes: 200_000, steps: [.chunks(of: 100)])
    let gate = Gate()
    let progress = TransferProgressRecorder()
    var policy = TransferSleepRecorder().policy(progressInterval: .zero)
    // The consumer stays stuck on its first update until every byte is on disk.
    policy.didWrite = { written in
      if written == 200_000 { Task { await gate.open() } }
    }
    try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { update in
      await gate.wait()
      await progress.record(update)
    }
    let values = await progress.values
    // The stalled first update, the one newest buffered update, and the final count.
    XCTAssertLessThanOrEqual(values.count, 3)
    XCTAssertEqual(values.last?.receivedByteCount, 200_000)
  }

  func testALongTimeWithoutANetworkResumesWhereItStopped() async throws {
    let steps: [ScriptedArtifactProtocol.Step] = [.drop(after: 100_000)]
      + Array(repeating: .fail(.notConnectedToInternet), count: 20) + [.serve]
    let fixture = try Fixture(in: self, bytes: 300_000, steps: steps)
    let progress = TransferProgressRecorder()
    var policy = fixture.observing(TransferSleepRecorder().policy(progressInterval: .zero))
    policy.connectionAttemptsWithoutProgress = ArtifactTransferPolicy.models.connectionAttemptsWithoutProgress
    // Each update is taken before the next, so none of the phases is skipped.
    let slept = policy.sleep
    policy.sleep = { duration in
      try await slept(duration)
      try await Task.sleep(for: .milliseconds(1))
    }
    try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { await progress.record($0) }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil] + Array(repeating: "bytes=100000-", count: 21))
    let values = await progress.values
    XCTAssertTrue(values.contains(ModelDownloadProgress(receivedByteCount: 100_000, expectedByteCount: 300_000, phase: .waitingForNetwork)))
    XCTAssertEqual(values.last?.phase, .verifying)
  }

  func testAShortBodyResumesAndAnotherPageNeverReplacesTheFile() async throws {
    let short = try Fixture(in: self, bytes: 300_000, steps: [.endEarly(after: 100_000), .serve])
    try await short.artifact.download(to: short.output, session: short.session,
      policy: short.observing(TransferSleepRecorder().policy())) { _ in }
    XCTAssertEqual(try Data(contentsOf: short.output), short.body)
    XCTAssertEqual(short.ranges, [nil, "bytes=100000-"])

    let page = try Fixture(in: self, bytes: 300_000, steps: [.page, .drop(after: 100_000), .page, .serve])
    let progress = TransferProgressRecorder()
    try await page.artifact.download(to: page.output, session: page.session,
      policy: page.observing(TransferSleepRecorder().policy(progressInterval: .zero))) { await progress.record($0) }
    XCTAssertEqual(try Data(contentsOf: page.output), page.body)
    XCTAssertEqual(page.ranges, [nil, nil, "bytes=100000-", "bytes=100000-"])
    let values = await progress.values.map(\.receivedByteCount)
    XCTAssertEqual(values, values.sorted(), "Nothing on disk was lost")
  }

  /// Compressed or sent in chunks, a page has no length to tell it by.
  func testAPageOfUnknownLengthNeverStaysInTheFile() async throws {
    for type in ["text/html; charset=utf-8", "application/octet-stream"] {
      let fixture = try Fixture(in: self, bytes: 300_000, steps: [.unsizedPage(type: type), .serve])
      try await fixture.artifact.download(to: fixture.output, session: fixture.session,
        policy: fixture.observing(TransferSleepRecorder().policy())) { _ in }
      XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body, type)
      XCTAssertEqual(fixture.ranges, [nil, nil], type)
    }
    let kept = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .unsizedPage(type: "text/html"), .serve])
    try await kept.artifact.download(to: kept.output, session: kept.session,
      policy: kept.observing(TransferSleepRecorder().policy())) { _ in }
    XCTAssertEqual(try Data(contentsOf: kept.output), kept.body)
    XCTAssertEqual(kept.ranges, [nil, "bytes=100000-", "bytes=100000-"], "The page didn't erase what was there")
  }

  func testNetworkChangesAreRetried() {
    for code in [URLError.secureConnectionFailed, .cannotLoadFromNetwork, .badServerResponse, .cannotParseResponse, .networkConnectionLost] {
      XCTAssertTrue(ArtifactTransferPolicy.isTransient(URLError(code)), "\(code)")
    }
    for code in [URLError.cancelled, .badURL, .unsupportedURL] { XCTAssertFalse(ArtifactTransferPolicy.isTransient(URLError(code)), "\(code)") }
    XCTAssertEqual(ArtifactTransferPolicy.models.connectionAttemptsWithoutProgress, 60)
    XCTAssertEqual(ArtifactTransferPolicy.models.attemptsWithoutProgress, 5)
  }

  func testRetryAfterIsHonouredUpToFiveMinutes() async throws {
    for (header, wait) in [("40", 40), ("86400", 300), ("soon", 1)] {
      let fixture = try Fixture(in: self, bytes: 4_096, steps: [.busy(retryAfter: header), .serve])
      let sleeps = TransferSleepRecorder()
      try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: sleeps.policy()) { _ in }
      XCTAssertEqual(sleeps.durations, [.seconds(wait)], header)
    }
  }

  func testEachAttemptIsLoggedWithoutAnAddress() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .serve])
    let lines = Mutex<[String]>([])
    var policy = fixture.observing(TransferSleepRecorder().policy())
    policy.log = { line in lines.withLock { $0.append(line) } }
    try await fixture.artifact.download(to: fixture.output, part: "model", session: fixture.session, policy: policy) { _ in }
    let logged = lines.withLock { $0 }
    XCTAssertEqual(logged.count, 3, "\(logged)")
    XCTAssertTrue(logged[0].hasPrefix("Download of the model: from the start, 0.1 MB"), logged[0])
    XCTAssertTrue(logged[0].hasSuffix("NSURLErrorDomain -1005"), logged[0])
    XCTAssertTrue(logged[1].contains("resumed at 0 MB") && logged[1].contains("HTTP 206") && logged[1].hasSuffix("complete"), logged[1])
    XCTAssertTrue(logged[2].hasPrefix("Check of the model: matches"), logged[2])
    XCTAssertFalse(logged.contains { $0.contains("example.test") || $0.contains(fixture.output.path) })
  }

  func testAKeptFileIsContinued() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.drop(after: 100_000), .fail(.notConnectedToInternet)])
    func download() async throws {
      try await fixture.artifact.download(to: fixture.output, resumesFile: true, session: fixture.session,
        policy: fixture.observing(TransferSleepRecorder().policy())) { _ in }
    }
    do { try await download(); XCTFail("Expected the retries to run out") } catch {}
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body.prefix(100_000))
    ScriptedArtifactProtocol.script.set(fixture.url, body: fixture.body, steps: [.serve], signal: fixture.signal)
    try await download()
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    try await download()
    XCTAssertEqual(fixture.ranges, ["bytes=100000-"], "A whole file is only checked")
  }

  func testASlowConnectionIsReplacedOnlyWhileThatHelps() {
    /// Downloads with a write each second; `speeds` gives MB/s by the count of connections so far.
    func run(megabytes: Double, speed: (_ connection: Int, _ second: Int) -> Double) -> (reconnects: Int, seconds: Int) {
      let total = Int64(megabytes * 1_000_000), start = ContinuousClock.now
      var watch = TransferSpeedWatch(expectedByteCount: total)
      watch.began(at: start, bytes: 0)
      var bytes: Int64 = 0, second = 0, reconnects = 0
      while bytes < total, second < 100_000 {
        second += 1
        bytes = min(total, bytes + Int64(speed(reconnects, second) * 1_000_000))
        guard watch.shouldReconnect(at: start + .seconds(second), bytes: bytes) else { continue }
        reconnects += 1
        second += 3
        watch.began(at: start + .seconds(second), bytes: bytes)
      }
      return (reconnects, second)
    }
    XCTAssertEqual(run(megabytes: 8_400) { _, _ in 60 }.reconnects, 0, "A fast link")
    XCTAssertEqual(run(megabytes: 2_000) { _, _ in 1.2 }.reconnects, 2, "A slow link is left alone after two tries")
    let stuck = run(megabytes: 8_400) { connection, _ in connection < 2 ? 0.7 : 60 }
    XCTAssertEqual(stuck.reconnects, 2)
    XCTAssertLessThan(stuck.seconds, 600)
    XCTAssertEqual(run(megabytes: 8_400) { connection, second in connection == 0 && second > 60 ? 6 : 60 }.reconnects, 1,
                   "Far slower than it was")
    XCTAssertEqual(run(megabytes: 60) { _, _ in 1.2 }.reconnects, 0, "Nearly done")
  }

  /// The slow connection's bytes are kept, and it costs neither a retry nor a wait.
  func testReplacingASlowConnectionResumesAtOnce() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, expectedByteCount: 300_000, steps: [.hold(after: 1_000), .serve])
    let sleeps = TransferSleepRecorder()
    let clock = Mutex(ContinuousClock.now)
    var policy = sleeps.policy()
    // Every write takes 40 seconds, which makes 25 B/s.
    policy.now = { clock.withLock { $0 } }
    policy.didWrite = { _ in clock.withLock { $0 += .seconds(40) } }
    try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { _ in }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil, "bytes=1000-"])
    XCTAssertEqual(sleeps.durations, [])
  }

  /// A server that starts over on each connection would lose everything each time.
  func testASlowConnectionIsNotReplacedOnceTheServerStartedOver() async throws {
    let fixture = try Fixture(in: self, bytes: 300_000, steps: [.hold(after: 1_000), .ignoreRangeInTwo(first: 1_000)])
    let clock = Mutex(ContinuousClock.now)
    var policy = TransferSleepRecorder().policy()
    policy.now = { clock.withLock { $0 } }
    // Long enough for the two minutes between replacements to pass.
    policy.didWrite = { _ in clock.withLock { $0 += .seconds(150) } }
    try await fixture.artifact.download(to: fixture.output, session: fixture.session, policy: policy) { _ in }
    XCTAssertEqual(try Data(contentsOf: fixture.output), fixture.body)
    XCTAssertEqual(fixture.ranges, [nil, "bytes=1000-"])
  }

  func testCheckingAFileDoesntHoldItInMemory() throws {
    let url = scratchPath()
    XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
    let handle = try FileHandle(forWritingTo: url)
    try handle.truncate(atOffset: 512 * 1_048_576)
    try handle.close()
    func footprint() throws -> UInt64 {
      var info = rusage_info_current()
      let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0) }
      }
      XCTAssertEqual(result, 0)
      return info.ri_phys_footprint
    }
    // The whole app's memory: other work can add to one reading, but a file held in memory adds to all.
    var growth = UInt64.max
    for _ in 0..<3 where growth >= 64 * 1_048_576 {
      let before = try footprint()
      _ = try VerifiedModelArtifact.sha256(of: url)
      let after = try footprint()
      growth = min(growth, after > before ? after - before : 0)
    }
    XCTAssertLessThan(growth, 64 * 1_048_576)
  }

  func testContentRangeParsing() {
    XCTAssertEqual(ContentRange("bytes 1000000-1000999/8413576000"),
                   ContentRange(start: 1_000_000, end: 1_000_999, total: 8_413_576_000))
    XCTAssertNil(ContentRange("bytes */8413576000"))
    XCTAssertNil(ContentRange("items 0-1/2"))
    XCTAssertNil(ContentRange("bytes 0-1"))
  }

  func testBackoffDoublesAndIsCapped() {
    XCTAssertEqual((0...7).map { ArtifactTransferPolicy.backoff(attemptsWithoutProgress: $0) },
                   [1, 1, 2, 4, 8, 16, 30, 30].map { Duration.seconds($0) })
  }
}

extension ArtifactTransferPolicy {
  /// Retries without waiting, for tests that exercise failures.
  static let immediate = ArtifactTransferPolicy(sleep: { _ in try Task.checkCancellation() })
}

final class DownloadActivityRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var beginCount = 0
  private var endCount = 0
  var began: Int { lock.withLock { beginCount } }
  var ended: Int { lock.withLock { endCount } }
  var active: Int { lock.withLock { beginCount - endCount } }
  var activity: DownloadActivity {
    DownloadActivity { _ in
      self.lock.withLock { self.beginCount += 1 }
      return { self.lock.withLock { self.endCount += 1 } }
    }
  }
}

private final class TransferSleepRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Duration] = []
  var durations: [Duration] { lock.withLock { recorded } }
  func policy(progressInterval: Duration = .milliseconds(100)) -> ArtifactTransferPolicy {
    ArtifactTransferPolicy(progressInterval: progressInterval, sleep: { duration in
      self.lock.withLock { self.recorded.append(duration) }
      try Task.checkCancellation()
    })
  }
}

private actor TransferProgressRecorder {
  var values: [ModelDownloadProgress] = []
  func record(_ value: ModelDownloadProgress) { values.append(value) }
}

/// Records each write the transfer makes, so a scripted drop can wait until
/// its bytes are really on disk instead of guessing with a delay.
final class TransferWriteSignal: @unchecked Sendable {
  private let condition = NSCondition()
  private var writes = 0
  private var bytesOnDisk: Int64 = 0

  var generation: Int { condition.withLock { writes } }

  func record(_ written: Int64) {
    condition.withLock {
      writes += 1
      bytesOnDisk = written
      condition.broadcast()
    }
  }

  /// Waits for a write after `generation` that leaves `target` bytes on disk.
  func wait(after generation: Int, until target: Int64) {
    let deadline = Date(timeIntervalSinceNow: 10)
    condition.withLock {
      while !(writes > generation && bytesOnDisk == target) {
        guard condition.wait(until: deadline) else { return }
      }
    }
  }
}

private struct Fixture {
  let url: URL
  let body: Data
  let artifact: VerifiedModelArtifact
  let output: URL
  let session: URLSession
  let signal: TransferWriteSignal

  init(in test: XCTestCase, bytes count: Int, expectedByteCount: Int? = nil,
       steps: [ScriptedArtifactProtocol.Step]) throws {
    var generator = SystemRandomNumberGenerator()
    body = Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    url = URL(string: "https://example.test/\(UUID()).gguf")!
    artifact = VerifiedModelArtifact(url: url, expectedByteCount: Int64(expectedByteCount ?? count),
      checksumSHA256: SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())
    let directory = FileManager.default.temporaryDirectory.appending(path: "ResumableTransferTests-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    output = directory.appending(path: "artifact.gguf")
    signal = TransferWriteSignal()
    ScriptedArtifactProtocol.script.set(url, body: body, steps: steps, signal: signal)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ScriptedArtifactProtocol.self]
    let session = URLSession(configuration: configuration)
    self.session = session
    let url = url
    test.addTeardownBlock {
      session.invalidateAndCancel()
      ScriptedArtifactProtocol.script.remove(url)
      try? FileManager.default.removeItem(at: directory)
    }
  }

  var ranges: [String?] { ScriptedArtifactProtocol.script.ranges(for: url) }

  /// Lets scripted drops see the transfer's writes.
  func observing(_ policy: ArtifactTransferPolicy) -> ArtifactTransferPolicy {
    var policy = policy
    let signal = signal
    policy.didWrite = { signal.record($0) }
    return policy
  }
}

/// Serves each request from a per-URL script, honouring `Range` the way the
/// Hugging Face CDN does. The last step repeats for every later request.
final class ScriptedArtifactProtocol: URLProtocol, @unchecked Sendable {
  enum Step: Sendable {
    /// 200 for the whole body, or 206 for the requested range.
    case serve
    /// Like `serve`, but the connection drops once this many more bytes are on
    /// disk. The transfer's policy must be `Fixture.observing`.
    case drop(after: Int)
    /// 200 with the whole body regardless of `Range`, dropping once this many
    /// bytes are on disk. The transfer's policy must be `Fixture.observing`.
    case ignoreRangeAndDrop(after: Int)
    /// 200 with the whole body in chunks of this size, regardless of `Range`.
    case chunks(of: Int)
    /// 200 with the whole body, ignoring `Range`.
    case ignoreRange
    /// 206 with the rest of the body and this `Content-Range`.
    case partial(contentRange: String)
    case status(Int)
    case fail(URLError.Code)
    /// The headers of the whole file, but the body ends cleanly after this many bytes.
    case endEarly(after: Int)
    /// 200 with a short web page, regardless of `Range`.
    case page
    /// 200 with a short body of this type and no length, regardless of `Range`.
    case unsizedPage(type: String)
    /// 200 with the whole body, ignoring `Range`: this many bytes, and then a moment later the rest.
    case ignoreRangeInTwo(first: Int)
    /// 503 with this `Retry-After`.
    case busy(retryAfter: String)
    /// Like `serve`, but nothing comes after this many bytes and the connection stays open.
    case hold(after: Int)
  }

  final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [URL: Data] = [:]
    private var steps: [URL: [Step]] = [:]
    private var signals: [URL: TransferWriteSignal] = [:]
    private var requests: [URL: [String?]] = [:]
    func set(_ url: URL, body: Data, steps: [Step], signal: TransferWriteSignal) {
      lock.withLock { bodies[url] = body; self.steps[url] = steps; signals[url] = signal; requests[url] = [] }
    }
    func remove(_ url: URL) {
      lock.withLock { bodies[url] = nil; steps[url] = nil; signals[url] = nil; requests[url] = nil }
    }
    func ranges(for url: URL) -> [String?] { lock.withLock { requests[url] ?? [] } }
    func next(_ url: URL, range: String?) -> (Data, Step, TransferWriteSignal)? {
      lock.withLock {
        guard let body = bodies[url], var queue = steps[url], let step = queue.first,
              let signal = signals[url] else { return nil }
        requests[url, default: []].append(range)
        if queue.count > 1 { queue.removeFirst(); steps[url] = queue }
        return (body, step, signal)
      }
    }
  }

  static let script = Script()

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let range = request.value(forHTTPHeaderField: "Range")
    guard let url = request.url, let (body, step, signal) = Self.script.next(url, range: range) else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
    }
    let offset = range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
    switch step {
    case .serve, .drop:
      let rest = body.dropFirst(offset)
      var headers = ["Content-Length": String(rest.count)]
      if range != nil { headers["Content-Range"] = "bytes \(offset)-\(body.count - 1)/\(body.count)" }
      respond(url, status: range == nil ? 200 : 206, headers: headers)
      if case .drop(let after) = step {
        let sent = min(after, rest.count)
        dropAfterDelivering(Data(rest.prefix(sent)), until: Int64(offset + sent), signal: signal)
        return
      }
      client?.urlProtocol(self, didLoad: Data(rest))
    case .ignoreRangeAndDrop(let after):
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      dropAfterDelivering(Data(body.prefix(after)), until: Int64(after), signal: signal)
      return
    case .chunks(let size):
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      var start = 0
      while start < body.count {
        client?.urlProtocol(self, didLoad: Data(body[start..<min(body.count, start + size)]))
        start += size
      }
    case .unsizedPage(let type):
      respond(url, status: 200, headers: ["Content-Type": type])
      client?.urlProtocol(self, didLoad: Data("<html>Sign in</html>".utf8))
    case .ignoreRangeInTwo(let first):
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      client?.urlProtocol(self, didLoad: Data(body.prefix(first)))
      Thread.sleep(forTimeInterval: 0.1)
      client?.urlProtocol(self, didLoad: Data(body.dropFirst(first)))
    case .ignoreRange:
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      client?.urlProtocol(self, didLoad: body)
    case .partial(let contentRange):
      let rest = body.dropFirst(offset)
      respond(url, status: 206, headers: ["Content-Length": String(rest.count), "Content-Range": contentRange])
      client?.urlProtocol(self, didLoad: Data(rest))
    case .status(let status):
      respond(url, status: status, headers: ["Content-Length": "0"])
    case .endEarly(let after):
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      client?.urlProtocol(self, didLoad: Data(body.prefix(after)))
    case .page:
      let page = Data("<html>Sign in to this network</html>".utf8)
      respond(url, status: 200, headers: ["Content-Length": String(page.count)])
      client?.urlProtocol(self, didLoad: page)
    case .busy(let retryAfter):
      respond(url, status: 503, headers: ["Content-Length": "0", "Retry-After": retryAfter])
    case .hold(let after):
      respond(url, status: 200, headers: ["Content-Length": String(body.count)])
      client?.urlProtocol(self, didLoad: Data(body.prefix(after)))
      return
    case .fail(let code):
      client?.urlProtocol(self, didFailWithError: URLError(code))
      return
    }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() { }

  /// URLSession discards body bytes still queued when a failure arrives, so the
  /// drop waits until the transfer has written them, then fails on the
  /// protocol's own thread and run-loop mode.
  private func dropAfterDelivering(_ data: Data, until target: Int64, signal: TransferWriteSignal) {
    let generation = signal.generation
    client?.urlProtocol(self, didLoad: data)
    let thread = Thread.current
    let modes = [(RunLoop.current.currentMode ?? .default).rawValue]
    DispatchQueue.global().async { [self] in
      signal.wait(after: generation, until: target)
      perform(#selector(deliverDrop), on: thread, with: nil, waitUntilDone: false, modes: modes)
    }
  }

  @objc private func deliverDrop() {
    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
  }

  private func respond(_ url: URL, status: Int, headers: [String: String]) {
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: headers)!, cacheStoragePolicy: .notAllowed)
  }
}
