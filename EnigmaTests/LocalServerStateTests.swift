import XCTest
@testable import Enigma

/// F8-13: one value says whether the local model server runs, and who has it.
final class LocalServerStateTests: XCTestCase {
  func testEachStateSaysWhoHasTheServerAndWhichOneRuns() {
    let session = LocalModelRuntimeSession(model: LocalModel(id: "fixture", displayName: "Fixture", fileURL: URL(fileURLWithPath: "/tmp/model.gguf")),
                                           port: 1, silenceLimit: 1)
    let request = UUID(), countdown = Task<Void, Never> {}
    let states: [(LocalServerState, owner: UUID?, isLoaded: Bool)] = [
      (.off, nil, false),
      (.taken(by: request, nil, warmUp: nil), request, false),
      (.taken(by: request, session, warmUp: nil), request, true),
      (.streaming(for: request, session), request, true),
      (.idle(countdown: UUID(), countdown, session), nil, true),
    ]
    for (state, owner, isLoaded) in states {
      XCTAssertEqual(state.owner, owner, "\(state)")
      XCTAssertEqual(state.session === session, isLoaded, "\(state)")
    }
  }

  /// Asked politely, and then again as its session went, llama.cpp crashed on its way out, a crash report each time.
  func testAClosedServerIsEndedAtOnce() async throws {
    let session = LocalModelRuntimeSession(model: LocalModel(id: "fixture", displayName: "Fixture", fileURL: URL(fileURLWithPath: "/tmp/model.gguf")),
                                           port: 1, silenceLimit: 1)
    session.process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    session.process.arguments = ["20"]
    try session.process.run()
    session.close()
    for _ in 0..<400 where session.process.isRunning { try await Task.sleep(for: .milliseconds(5)) }
    XCTAssertFalse(session.process.isRunning)
    XCTAssertEqual(session.process.terminationStatus, SIGKILL)
  }
}
