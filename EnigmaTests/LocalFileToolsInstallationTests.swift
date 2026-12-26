import XCTest
@testable import Enigma

@MainActor
final class LocalFileToolsInstallationTests: XCTestCase {
  private struct Broken: LocalizedError { var errorDescription: String? { "The runtime couldn't be verified." } }

  func testFileToolsInstallationReportsProgressFailureAndCancellation() async throws {
    let gate = Gate()
    let working = LocalFileToolsInstallation { progress in
      await progress(ModelDownloadProgress(receivedByteCount: 5, expectedByteCount: 10))
      await gate.wait()
    }
    working.start()
    try await waitUntil { working.phase == .installing(0.5) }
    await gate.open()
    try await waitUntil { working.phase == .installed }
    XCTAssertEqual(working.status(for: nil), .ready)
    working.start()
    XCTAssertEqual(working.phase, .installing(0), "Each install counts from the start")
    try await waitUntil { working.phase == .installed }

    let failing = LocalFileToolsInstallation { _ in throw Broken() }
    XCTAssertEqual(failing.status(for: nil), .unknown, "Nothing has looked yet")
    await failing.check(nil)
    XCTAssertEqual(failing.status(for: nil), .missing)
    failing.start()
    try await waitUntil { failing.status(for: nil) == .failed(Broken().localizedDescription) }

    let slow = LocalFileToolsInstallation { _ in try await Task.sleep(for: .seconds(30)) }
    slow.start()
    XCTAssertEqual(slow.phase, .installing(0))
    slow.cancel()
    try await waitUntil { slow.phase == .idle }
  }

  /// A model that has its own engine is ready, whatever an earlier install ran into.
  func testAReadyEngineShowsNoOldInstallError() async throws {
    let failing = LocalFileToolsInstallation { _ in throw Broken() }
    failing.start()
    try await waitUntil { failing.phase == .failed(Broken().localizedDescription) }
    let folder = try scratchFolder()
    let ready = LocalModel(id: "own", displayName: "Own", fileURL: folder.appending(path: "m.gguf"),
      visionConfiguration: LocalVisionConfiguration(projectorURL: folder.appending(path: "p.gguf"), serverExecutableURL: URL(fileURLWithPath: "/bin/echo")))
    await failing.check(ready)
    XCTAssertEqual(failing.status(for: ready), .ready)
    await failing.check(nil)
    XCTAssertEqual(failing.status(for: nil), .failed(Broken().localizedDescription))
  }

  /// An import and the row beside it share one download, whichever began it, and one Cancel.
  func testAnImportJoinsTheInstallTheRowShows() async throws {
    let runs = LockedBox(0), gate = Gate(), shown = LockedBox<[Int64]>([])
    let engine = LocalFileToolsInstallation { progress in
      runs.update { $0 += 1 }
      await gate.wait()
      await progress(ModelDownloadProgress(receivedByteCount: 5, expectedByteCount: 10))
    }
    engine.start()
    let joined = Task { try await engine.run { shown.append(Int64($0.receivedByteCount)) } }
    try await waitUntil { runs.value == 1 }
    for _ in 0..<20 { await Task.yield() }
    await gate.open()
    try await joined.value
    XCTAssertEqual(runs.value, 1)
    XCTAssertEqual(shown.value, [5])
    XCTAssertEqual(engine.phase, .installed)

    let slow = LocalFileToolsInstallation { _ in try await Task.sleep(for: .seconds(30)) }
    let own = Task { try await slow.run { _ in } }
    try await waitUntil { slow.status(for: nil) == .installing(0) }
    own.cancel()
    do { try await own.value; XCTFail("Cancelled") } catch { XCTAssertTrue(error is CancellationError) }
    XCTAssertEqual(slow.phase, .idle)
  }

  func testAnImportReportsWhyTheEngineFailed() async {
    let failing = LocalFileToolsInstallation { _ in throw Broken() }
    do { try await failing.run { _ in }; XCTFail("It failed") }
    catch { XCTAssertEqual(error.localizedDescription, Broken().localizedDescription) }
  }
}
