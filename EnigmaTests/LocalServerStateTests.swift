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
}
