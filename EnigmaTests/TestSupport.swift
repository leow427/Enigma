import Foundation
import XCTest

/// Holds what every test keeps in the temporary folder. Something a test started can still write after
/// the test has cleaned up, so `TestFocusObserver` removes all of it once the last test has ended.
let scratchRoot: URL = {
  let root = FileManager.default.temporaryDirectory.appending(path: "EnigmaScratch-\(UUID())")
  try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}()

extension XCTestCase {
  /// A place in the temporary folder for this test alone. Nothing is there yet, and whatever the
  /// test puts there goes when it ends.
  func scratchPath() -> URL {
    let path = scratchRoot.appending(path: UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at: path) }
    return path
  }

  /// An empty folder for this test alone, gone when it ends.
  func scratchFolder() throws -> URL {
    let folder = scratchPath()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// The name of a settings suite for this test alone, for a test that opens it more than once.
  ///
  /// The name is a path, so macOS keeps the suite's file there and not in ~/Library/Preferences.
  /// There, each run would leave a file for every suite: removing the domain leaves an empty file,
  /// and macOS writes a deleted one again a few seconds later.
  func scratchSuite() -> String { StaleSettingsProbe.lock.withLock { StaleSettingsProbe.testSuites += 1 }; return scratchPath().appending(path: "Settings").path }

  /// Empty settings for this test alone, gone when it ends.
  func scratchDefaults() -> UserDefaults { UserDefaults(suiteName: scratchSuite())! }
}

/// A value shared between threads, such as what a `@Sendable` hook was given. Change it only with
/// `update`: reading `value` and then storing it again could lose another thread's change.
final class LockedBox<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: Value
  init(_ value: Value) { stored = value }
  var value: Value { lock.withLock { stored } }
  @discardableResult
  func update<Result>(_ change: (inout Value) -> Result) -> Result { lock.withLock { change(&stored) } }
}

extension LockedBox where Value: RangeReplaceableCollection {
  convenience init() { self.init(Value()) }
  var values: Value { value }
  func append(_ element: Value.Element) { update { $0.append(element) } }
}

extension LockedBox where Value == String {
  func append(_ text: String) { update { $0 += text } }
}

/// What the approved acceptance tests call a list of text.
typealias LockedStrings = LockedBox<[String]>

/// Opens once. Whoever waits before then goes on when it opens, and later ones at once.
actor Gate {
  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  func wait() async {
    if isOpen { return }
    await withCheckedContinuation { waiters.append($0) }
  }
  func open() {
    isOpen = true
    waiters.forEach { $0.resume() }
    waiters = []
  }
}

/// `waitUntil` for a test that isn't on the main actor, or a condition that has to be awaited.
func waitFor(_ description: @autoclosure () -> String = "the condition", file: StaticString = #filePath, line: UInt = #line,
             _ condition: () async -> Bool) async throws {
  let deadline = ContinuousClock.now + .seconds(10)
  while !(await condition()) {
    guard ContinuousClock.now < deadline else { return XCTFail("Timed out waiting for \(description())", file: file, line: line) }
    try await Task.sleep(for: .milliseconds(10))
  }
}
