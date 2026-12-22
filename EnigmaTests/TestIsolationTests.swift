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
