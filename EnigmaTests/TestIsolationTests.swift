import SwiftUI
import XCTest
@testable import Enigma

/// The test host shares the installed app's bundle ID. Anything a test builds with default arguments
/// must still stay away from the developer's own settings, files, accounts and Keychain.
@MainActor
final class TestIsolationTests: XCTestCase {
  override func setUpWithError() throws {
    try XCTSkipUnless(TestHost.isIsolated, "ENIGMA_LIVE_TESTS=1 turns the isolation off")
  }

  func testDefaultFilesAreInTheTemporaryFolder() {
    let temporary = FileManager.default.temporaryDirectory.path
    let folders = [
      EnigmaStorage.applicationSupport, CodexRuntimeConfiguration.live.directory, CodexRuntime.directory,
      ClaudeCodeRuntime.live.directory, LocalFileRuntimeSetup.directory,
      LocalModelInstallationStore().modelsDirectoryURL, WorkspaceService.defaultJournalDirectory,
      URL(fileURLWithPath: OrphanedServers.root),
    ]
    for folder in folders { XCTAssertTrue(folder.path.hasPrefix(temporary), folder.path) }
  }

  func testDefaultSettingsAreNotTheRealOnes() {
    XCTAssertFalse(EnigmaStorage.defaults === UserDefaults.standard)
    let key = "TestIsolation-\(UUID())"
    EnigmaStorage.defaults.set("scratch", forKey: key)
    defer { EnigmaStorage.defaults.removeObject(forKey: key) }
    XCTAssertNil(UserDefaults.standard.object(forKey: key))
  }

  /// Tests keep their settings in memory, which must read back just as saved ones do.
  func testSettingsInMemoryReadLikeSavedOnes() {
    let scratch = scratchDefaults()
    let prefix = "TestIsolation-\(UUID())-"
    let values: [String: Any] = [
      "text": "word", "number": "12", "one": "1", "yes": "YES", "true": "true", "y": "y", "empty": "", "list": ["a", "b"], "mixed": ["a", 1],
      "map": ["a": 1], "data": Data([1, 2]), "date": Date(timeIntervalSince1970: 1), "whole": 7, "fraction": 2.5,
    ]
    let keys = values.keys.map { prefix + $0 } + ["bool", "int", "double", "float", "url", "removed", "cleared", "missing"].map { prefix + $0 }
    defer { keys.forEach(EnigmaStorage.defaults.removeObject) }
    for defaults in [scratch, EnigmaStorage.defaults] {
      for (key, value) in values { defaults.set(value, forKey: prefix + key) }
      defaults.set(true, forKey: prefix + "bool")
      defaults.set(3, forKey: prefix + "int")
      defaults.set(0.1, forKey: prefix + "double")
      defaults.set(Float(0.5), forKey: prefix + "float")
      defaults.set(URL(fileURLWithPath: "/tmp/file"), forKey: prefix + "url")
      for key in ["removed", "cleared"] { defaults.set("value", forKey: prefix + key) }
      defaults.removeObject(forKey: prefix + "removed")
      defaults.set(nil, forKey: prefix + "cleared")
    }
    func reads(_ defaults: UserDefaults, _ key: String) -> [NSObject?] {
      [defaults.object(forKey: key) as? NSObject, defaults.string(forKey: key) as NSString?, defaults.bool(forKey: key) as NSNumber,
       defaults.integer(forKey: key) as NSNumber, defaults.double(forKey: key) as NSNumber, defaults.float(forKey: key) as NSNumber,
       defaults.data(forKey: key) as NSData?, defaults.array(forKey: key) as NSArray?, defaults.stringArray(forKey: key) as NSArray?,
       defaults.dictionary(forKey: key) as NSDictionary?, defaults.url(forKey: key) as NSURL?]
    }
    for key in keys { XCTAssertEqual(reads(scratch, key), reads(EnigmaStorage.defaults, key), key) }
    XCTAssertEqual(Set(scratch.dictionaryRepresentation().keys), Set(keys.filter { scratch.object(forKey: $0) != nil }))
    XCTAssertNil(UserDefaults.standard.persistentDomain(forName: ScratchDefaults.unusedSuite), "Nothing was saved")
    XCTAssertTrue(scratchDefaults().dictionaryRepresentation().isEmpty, "Each test's settings are its own")
  }

  func testTheDevelopersOwnToolsAreNeverFound() {
    XCTAssertNil(CodexRuntimeConfiguration.executableURL())
    XCTAssertNil(ClaudeCodeRuntime.executableURL())
    XCTAssertNil(ClaudeCodeRuntime.live.executable())
    XCTAssertFalse(CloudSettingsModel.shared.isCodexAvailable)
  }

  func testTheDefaultKeychainIsEmptyAndRefusesToSave() throws {
    for store in [KeychainCredentialStore(), KeychainCredentialStore(service: "another-service")] {
      XCTAssertFalse(try store.containsAPIKey(for: .openAI))
      XCTAssertNil(try store.apiKey(for: .openAI))
      XCTAssertThrowsError(try store.setAPIKey("key", for: .openAI))
      XCTAssertNoThrow(try store.removeAPIKey(for: .openAI))
    }
  }

  func testDefaultMessagesToolsNeverSendOrReadContacts() async {
    do {
      try await MessagesSender().send("Hi", to: .chat("x"))
      XCTFail("A test must never send")
    } catch {
      XCTAssertEqual(error as? MessagesError, .sendFailed("Tests never send."))
    }
    let access = await SystemContactDirectory().requestAccess()
    XCTAssertEqual(access, .denied)
  }

  func testADefaultFileCoordinatorHasNoSavedChanges() {
    XCTAssertTrue(FileModeCoordinator().changes.isEmpty)
  }
}
