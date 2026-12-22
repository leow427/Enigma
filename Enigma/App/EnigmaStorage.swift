import Foundation

/// Whether this process hosts XCTest. The unsigned test host has the installed app's bundle ID, so
/// without the checks below it would share the developer's settings, chats, accounts and Keychain items.
enum TestHost {
  /// Never run the developer's shell, download anything or open their Messages.
  static let isActive = NSClassFromString("XCTestCase") != nil
  /// Also keep away from the developer's saved data and signed-in tools. The opt-in live tests need
  /// those, so `TEST_RUNNER_ENIGMA_LIVE_TESTS=1` turns this part off (see docs/Testing.md).
  static let isIsolated = isActive && ProcessInfo.processInfo.environment["ENIGMA_LIVE_TESTS"] != "1"
}

/// Where the app keeps its files and settings. An isolated test host gets empty ones of its own, so
/// anything built with default arguments is safe in a test.
enum EnigmaStorage {
  /// `~/Library/Application Support`, or a temporary folder for this process.
  static let applicationSupport: URL = TestHost.isIsolated
    ? FileManager.default.temporaryDirectory
        .appending(path: "EnigmaTestHost-\(UUID())", directoryHint: .isDirectory)
    : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

  /// `UserDefaults.standard`, or a suite that starts empty.
  nonisolated(unsafe) static let defaults: UserDefaults = {
    guard TestHost.isIsolated, let scratch = UserDefaults(suiteName: testSuite) else { return .standard }
    scratch.removePersistentDomain(forName: testSuite)
    return scratch
  }()
  static let testSuite = "EnigmaTestHost"
}
