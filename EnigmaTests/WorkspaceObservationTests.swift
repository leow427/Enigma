import XCTest
@testable import Enigma

final class WorkspaceObservationTests: XCTestCase {
  func testPiecesTogetherCoverAFile() {
    var seen = WorkspaceObservation(hash: Data([1]))
    XCTAssertFalse(seen.covers(length: 10))
    seen.show("hello", at: 0)
    XCTAssertFalse(seen.covers(length: 10))
    seen.show("world", at: 5)
    XCTAssertTrue(seen.covers(length: 10))
    XCTAssertFalse(seen.covers(length: 11))
  }

  func testOnlyTheLastPiecesCanBeQuotedAndASearchHitCoversNothing() {
    var seen = WorkspaceObservation(hash: Data([1]))
    seen.show("a search hit")
    XCTAssertTrue(seen.shows("search"))
    XCTAssertFalse(seen.covers(length: 1))
    for piece in 0..<8 { seen.show("piece \(piece)") }
    XCTAssertFalse(seen.shows("search"))
    XCTAssertTrue(seen.shows("piece 0"))
  }

  func testAWriteKeepsWhatWasShownButNotHowMuchWasRead() {
    var seen = WorkspaceObservation(hash: Data([1]))
    seen.show("hello", at: 0)
    let partly = WorkspaceObservation(hash: Data([2]), writtenOver: seen, length: 5, isFullyKnown: false)
    XCTAssertTrue(partly.shows("hello"))
    XCTAssertFalse(partly.covers(length: 5))
    let whole = WorkspaceObservation(hash: Data([2]), writtenOver: seen, length: 5, isFullyKnown: true)
    XCTAssertTrue(whole.covers(length: 5))
  }
}
