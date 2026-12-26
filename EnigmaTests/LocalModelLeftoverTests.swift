import Foundation
import XCTest
@testable import Enigma

final class LocalModelLeftoverTests: XCTestCase {
  func testEveryNameIsReadBackWithItsRules() throws {
    let id = UUID(), day: TimeInterval = 86_400
    let expected: [(LocalModelLeftover, String, TimeInterval, isLocked: Bool)] = [
      (.partial(checksum: String(repeating: "0a", count: 32)), ".partial-" + String(repeating: "0a", count: 32), 7 * day, true),
      (.staging(id), ".download-\(id)", 60, true),
      (.olderStaging(id), ".vision-download-\(id)", day, false),
      (.copy(id, isProjector: false), ".installing-\(id).gguf", day, false),
      (.copy(id, isProjector: true), ".installing-mmproj-\(id).gguf", day, false),
      (.deleting(id, "model-a.gguf"), ".deleting-\(id)-model-a.gguf", day, false),
      (.deleting(id, "0"), ".deleting-\(id)-0", day, false),
      (.fileTools(id), ".file-tools-\(id)", day, false),
    ]
    for (leftover, name, lifetime, isLocked) in expected {
      XCTAssertEqual(leftover.name, name)
      XCTAssertEqual(LocalModelLeftover(name: name), leftover)
      XCTAssertEqual(leftover.lifetime, lifetime, name)
      XCTAssertEqual(leftover.isLocked, isLocked, name)
      XCTAssertEqual(leftover.isInModelsFolder, leftover != .fileTools(id), name)
    }
  }

  func testNamesEnigmaNeverMadeAreNotLeftovers() {
    let id = UUID().uuidString
    for name in ["model-\(id).gguf", "mmproj-\(id).gguf", "vision-runtime-\(id)", ".download-mine", ".download-\(id).old", ".partial-mine",
                 ".partial-" + String(repeating: "A", count: 64), ".installing-mine.gguf", ".installing-\(id)", ".deleting-mine",
                 ".deleting-\(id)", ".file-tools-", "notes.txt", ""] {
      XCTAssertNil(LocalModelLeftover(name: name), name)
    }
  }
}
