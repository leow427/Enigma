import AppKit
import Combine
import XCTest
@testable import Enigma

/// Stands in for Sparkle, so these tests never check, download or install anything.
@MainActor final class FakeUpdaterBackend: AppUpdaterBackend {
  var automaticallyChecksForUpdates = true
  var automaticallyDownloadsUpdates = true
  var lastUpdateCheckDate: Date?
  private(set) var startCount = 0
  private(set) var checkCount = 0
  func start(reportingTo updater: AppUpdater) { startCount += 1 }
  func checkForUpdates() { checkCount += 1 }
}

@MainActor
final class AppUpdaterTests: XCTestCase {
  func testStartsOnceAndHasNothingPending() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    updater.start()
    updater.start()
    XCTAssertEqual(fake.startCount, 1)
    XCTAssertNil(updater.pendingUpdate)
    XCTAssertFalse(updater.canCheckForUpdates)
    updater.backendCanCheckChanged(true)
    XCTAssertTrue(updater.canCheckForUpdates)
  }

  func testReadyUpdateInstallsExactlyOnce() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    var installs = 0
    updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    XCTAssertEqual(updater.pendingUpdate, PendingUpdate(version: "0.10.1", stage: .readyToInstall))
    XCTAssertEqual(updater.pendingUpdate?.menuTitle, "Restart to Update to 0.10.1")
    updater.performPendingUpdate()
    updater.performPendingUpdate()
    XCTAssertEqual(installs, 1)
    XCTAssertEqual(fake.checkCount, 0)
  }

  func testARestartThatWouldLoseWorkAsksFirst() {
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    var installs = 0, asked = 0, answer = false
    updater.confirmsRestart = { asked += 1; return answer }
    updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    XCTAssertEqual(updater.pendingUpdate?.buttonTitle, "Restart to update")
    updater.performPendingUpdate()
    XCTAssertEqual(installs, 0)
    XCTAssertEqual(updater.pendingUpdate?.stage, .readyToInstall, "Later keeps the update")
    answer = true
    updater.performPendingUpdate()
    XCTAssertEqual([installs, asked], [1, 2])

    updater.backendUpdateAvailable(version: "0.10.2")
    XCTAssertEqual(updater.pendingUpdate?.buttonTitle, "Update available")
    updater.performPendingUpdate()
    XCTAssertEqual(asked, 2, "Sparkle's own window comes first")
  }

  func testOnlyWorkThatWouldBeLostIsNamed() {
    XCTAssertNil(UnfinishedWork().warning)
    XCTAssertTrue(UnfinishedWork().confirmsRestart(), "Nothing to ask about")
    XCTAssertEqual(UnfinishedWork(isReplying: true, hasUnsentMessage: true).warning,
      "The reply being written will stop. The message you haven't sent will be cleared. The update also installs when you quit Enigma.")
    XCTAssertEqual(UnfinishedWork(isReplying: true).losses, "The reply being written will stop.", "No update to speak of")
    XCTAssertTrue(UnfinishedWork().confirmsRestart(forUpdate: false))
    let chat = ChatViewModel(engine: NativeTestEngine(model: NativeToolRequestTests.flaggedModel),
      sessionStore: ChatSessionStore(applicationSupportDirectory: FileManager.default.temporaryDirectory.appending(path: "Work-\(UUID())")))
    let screen = ScreenComposerCoordinator()
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: chat, screen: screen), UnfinishedWork())
    screen.draft = "Half a question"
    chat.startGhostChat()
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: chat, screen: screen), UnfinishedWork(hasUnsentMessage: true),
                   "An empty temporary chat loses nothing")
    screen.clearDraft(holding: true)
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: chat, screen: screen), UnfinishedWork(hasUnsentMessage: true),
                   "A message set aside is only in memory")
  }

  func testAReplyATemporaryChatAndAQueuedMessageAreAskedAbout() async throws {
    let engine = PausingEngine()
    let chat = ChatViewModel(engine: engine,
      sessionStore: ChatSessionStore(applicationSupportDirectory: FileManager.default.temporaryDirectory.appending(path: "Work-\(UUID())")))
    await chat.refreshInstalledModel()
    func work() -> UnfinishedWork { ChatReturnState.unfinishedWork(chat: chat, screen: nil) }
    chat.startGhostChat()
    chat.submit("Hello")
    XCTAssertTrue(work().isReplying)
    XCTAssertEqual(chat.chatSwitchBlock, "Stop the reply to switch chats")
    XCTAssertTrue(chat.queueMessage("And then?"))
    XCTAssertTrue(work().hasUnsentMessage)
    await engine.finish()
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while chat.isBusy || chat.messages.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(work().isTemporaryChat)
    XCTAssertFalse(work().isReplying)
  }

  /// Restarting loses a download or an install, and not a performance check.
  func testAModelBeingInstalledIsAskedAboutAndACheckIsNot() async throws {
    let chat = ChatViewModel(engine: PausingEngine(),
      sessionStore: ChatSessionStore(applicationSupportDirectory: FileManager.default.temporaryDirectory.appending(path: "Work-\(UUID())")))
    await chat.refreshInstalledModel()
    func work() -> UnfinishedWork { ChatReturnState.unfinishedWork(chat: chat, screen: nil) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    chat.runModelBenchmark()
    XCTAssertTrue(chat.isManagingModels)
    XCTAssertEqual(work(), UnfinishedWork())
    XCTAssertEqual(chat.chatSwitchBlock, "You can switch chats once the model is ready")
    while chat.isManagingModels, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    chat.downloadModel(try XCTUnwrap(LocalModelManifest.bundled.models.first), checkPerformance: false)
    XCTAssertEqual(work(), UnfinishedWork(isInstallingModel: true))
    chat.cancelInstallation()
    while chat.isManagingModels, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
  }

  /// The tour's restart opened the old app again while the update was being installed.
  func testTheToursRestartLeavesADownloadedUpdateToSparkle() {
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    var installs = 0, reopens = 0
    updater.confirmsRestart = { XCTFail("Already agreed to"); return false }
    updater.backendUpdateAvailable(version: "0.10.1")
    AppRelaunch.restart(updater: updater) { reopens += 1 }
    XCTAssertEqual([installs, reopens], [0, 1])
    updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    AppRelaunch.restart(updater: updater) { reopens += 1 }
    XCTAssertEqual([installs, reopens], [1, 1])
  }

  /// The tour's demo chat is nobody's work, but a model still downloading is.
  func testTheToursRestartAsksAboutADownloadAndNotItsOwnChat() async throws {
    let chat = ChatViewModel(engine: PausingEngine(), sessionStore: ChatSessionStore(applicationSupportDirectory: scratchPath()))
    await chat.refreshInstalledModel()
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.permissions)
    chat.playTourExchange(TourDemo(prompt: "cafes near me", script: TourScript(reply: "Here are three.", phases: [])), onFinish: {})
    try await waitUntil("the example") { !chat.messages.isEmpty && !chat.isChatActive }
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: chat, screen: nil), UnfinishedWork(), "Only the tour's example")
    chat.downloadModel(try XCTUnwrap(LocalModelManifest.bundled.models.first), checkPerformance: false)
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: chat, screen: nil), UnfinishedWork(isInstallingModel: true))
    chat.cancelInstallation()
    try await waitUntil("the download's end") { !chat.isManagingModels }
    tour.end()
    XCTAssertTrue(ChatReturnState.unfinishedWork(chat: chat, screen: nil).isTemporaryChat, "Outside the tour it's the person's")
  }

  /// The tour's Restart now quit without asking.
  func testReopeningEnigmaAsksFirst() {
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    var reopens = 0, answer = false
    let confirms = AppRelaunch.confirms
    defer { AppRelaunch.confirms = confirms }
    AppRelaunch.confirms = { answer }
    AppRelaunch.askThenRestart(updater: updater) { reopens += 1 }
    XCTAssertEqual(reopens, 0, "Later")
    answer = true
    AppRelaunch.askThenRestart(updater: updater) { reopens += 1 }
    XCTAssertEqual(reopens, 1)
  }

  func testAvailableUpdateHandsBackToSparkle() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    updater.backendUpdateAvailable(version: "0.10.1")
    XCTAssertEqual(updater.pendingUpdate?.menuTitle, "Update to 0.10.1 Available…")
    updater.performPendingUpdate()
    XCTAssertEqual(fake.checkCount, 1)
  }

  func testSessionEndClearsAnAvailableUpdate() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    updater.backendUpdateAvailable(version: "0.10.1")
    updater.backendSessionEnded()
    XCTAssertNil(updater.pendingUpdate)
    updater.performPendingUpdate()
    XCTAssertEqual(fake.checkCount, 0)
  }

  func testSessionEndKeepsAReadyUpdate() {
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    updater.backendUpdateReady(version: "0.10.1") {}
    updater.backendSessionEnded()
    XCTAssertEqual(updater.pendingUpdate, PendingUpdate(version: "0.10.1", stage: .readyToInstall))
  }

  func testTogglesWriteThroughToTheBackend() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    updater.automaticallyChecksForUpdates = false
    updater.automaticallyDownloadsUpdates = false
    XCTAssertFalse(fake.automaticallyChecksForUpdates)
    XCTAssertFalse(fake.automaticallyDownloadsUpdates)
    XCTAssertFalse(updater.automaticallyChecksForUpdates)
    XCTAssertFalse(updater.automaticallyDownloadsUpdates)
  }

  func testBackendSettingsChangeRefreshesObservers() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    var changes = 0
    let observation = updater.objectWillChange.sink { changes += 1 }
    defer { observation.cancel() }
    fake.automaticallyDownloadsUpdates = false // As Sparkle's own alert checkbox would.
    updater.backendSettingsChanged()
    XCTAssertEqual(changes, 1)
    XCTAssertFalse(updater.automaticallyDownloadsUpdates)
  }

  func testLastCheckDateFollowsTheBackend() {
    let fake = FakeUpdaterBackend()
    let updater = AppUpdater(backend: fake)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    fake.lastUpdateCheckDate = date
    updater.backendCheckFinished()
    XCTAssertEqual(updater.lastUpdateCheckDate, date)
  }

  func testDebugBuildsRefuseOnlyBackgroundChecks() {
    XCTAssertFalse(SparkleUpdaterBackend.permitsCheck(isBackground: true, isDebugBuild: true))
    XCTAssertTrue(SparkleUpdaterBackend.permitsCheck(isBackground: false, isDebugBuild: true))
    XCTAssertTrue(SparkleUpdaterBackend.permitsCheck(isBackground: true, isDebugBuild: false))
    XCTAssertTrue(SparkleUpdaterBackend.permitsCheck(isBackground: false, isDebugBuild: false))
  }

  func testVersionText() {
    XCTAssertEqual(AppUpdater.versionText(info: ["CFBundleShortVersionString": "0.10.0", "CFBundleVersion": "2"]), "0.10.0 (2)")
    XCTAssertEqual(AppUpdater.versionText(info: [:]), "Unknown version")
  }

  func testLastCheckedText() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let locale = Locale(identifier: "en_US")
    XCTAssertEqual(AppUpdater.lastCheckedText(nil, now: now, locale: locale), "Not checked yet")
    XCTAssertEqual(AppUpdater.lastCheckedText(now - 300, now: now, locale: locale), "Last checked 5 minutes ago")
  }

  func testTheVersionRowSaysWhyCheckNowIsOff() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func text(_ pending: PendingUpdate?) -> String {
      AppUpdater.statusText(pending: pending, lastChecked: now - 300, now: now, locale: Locale(identifier: "en_US"))
    }
    XCTAssertEqual(text(nil), "Last checked 5 minutes ago")
    XCTAssertEqual(text(PendingUpdate(version: "0.14.0", stage: .available)), "Last checked 5 minutes ago")
    XCTAssertEqual(text(PendingUpdate(version: "0.14.0", stage: .readyToInstall)), "0.14.0 is ready. Restart to update.")
  }

  // MARK: Menu bar

  private func makeMenu(_ fake: FakeUpdaterBackend) -> (AppUpdater, MenuBarController, NSMenu) {
    let updater = AppUpdater(backend: fake)
    let controller = MenuBarController(panelController: SpotlightPanelController(contentView: NSView()), updater: updater)
    let menu = controller.makeMenu()
    controller.menuNeedsUpdate(menu)
    return (updater, controller, menu)
  }

  private func item(_ id: String, in menu: NSMenu) throws -> NSMenuItem {
    try XCTUnwrap(menu.items.first { $0.identifier == NSUserInterfaceItemIdentifier(id) })
  }

  private func perform(_ item: NSMenuItem, in menu: NSMenu) {
    menu.performActionForItem(at: menu.index(of: item))
  }

  /// macOS hides modifier keys from Enigma while an app takes secure input, so the menu says why.
  func testMenuSaysWhenSecureInputPausesShortcuts() throws {
    var isOn = false
    let controller = MenuBarController(panelController: SpotlightPanelController(contentView: NSView()),
                                       updater: AppUpdater(backend: FakeUpdaterBackend()), isSecureInputOn: { isOn })
    let menu = controller.makeMenu()
    let line = try XCTUnwrap(menu.items.first { $0.identifier == MenuBarController.secureInputID })
    controller.menuNeedsUpdate(menu)
    XCTAssertTrue(line.isHidden)
    isOn = true
    controller.menuNeedsUpdate(menu)
    XCTAssertFalse(line.isHidden)
    XCTAssertFalse(line.isEnabled)
  }

  func testMenuHidesTheUpdateItemUntilOneIsPending() throws {
    let fake = FakeUpdaterBackend()
    let (updater, controller, menu) = makeMenu(fake)
    XCTAssertTrue(try item("pendingUpdate", in: menu).isHidden)
    let check = try item("checkForUpdates", in: menu)
    XCTAssertEqual(check.title, "Check for Updates…")
    XCTAssertFalse(check.isEnabled)
    updater.backendCanCheckChanged(true)
    controller.menuNeedsUpdate(menu)
    XCTAssertTrue(check.isEnabled)
    perform(check, in: menu)
    XCTAssertEqual(fake.checkCount, 1)
  }

  func testMenuOffersRestartForAReadyUpdate() throws {
    let fake = FakeUpdaterBackend()
    let (updater, controller, menu) = makeMenu(fake)
    var installs = 0
    updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    controller.menuNeedsUpdate(menu)
    let pending = try item("pendingUpdate", in: menu)
    XCTAssertFalse(pending.isHidden)
    XCTAssertEqual(pending.title, "Restart to Update to 0.10.1")
    perform(pending, in: menu)
    XCTAssertEqual(installs, 1)
    XCTAssertEqual(fake.checkCount, 0)
  }

  func testMenuOffersAnAvailableUpdate() throws {
    let fake = FakeUpdaterBackend()
    let (updater, controller, menu) = makeMenu(fake)
    updater.backendUpdateAvailable(version: "0.10.1")
    controller.menuNeedsUpdate(menu)
    let pending = try item("pendingUpdate", in: menu)
    XCTAssertFalse(pending.isHidden)
    XCTAssertEqual(pending.title, "Update to 0.10.1 Available…")
    perform(pending, in: menu)
    XCTAssertEqual(fake.checkCount, 1)
  }

  func testStatusIconCarriesABadgeWhileAnUpdateWaits() throws {
    let (updater, controller, _) = makeMenu(FakeUpdaterBackend())
    let button = NSButton()
    controller.followStatus(on: button)
    let plain = try XCTUnwrap(button.image?.tiffRepresentation)
    XCTAssertEqual(button.toolTip, "Enigma")
    XCTAssertEqual(button.accessibilityLabel(), "Enigma")

    updater.backendUpdateAvailable(version: "0.10.1")
    let badged = try XCTUnwrap(button.image)
    XCTAssertTrue(badged.isTemplate, "Still follows the menu bar's light and dark appearance")
    XCTAssertNotEqual(badged.tiffRepresentation, plain)
    XCTAssertEqual(button.toolTip, "Enigma, update available")
    XCTAssertEqual(button.accessibilityLabel(), "Enigma, update available")

    updater.backendSessionEnded()
    XCTAssertEqual(button.image?.tiffRepresentation, plain)
    XCTAssertEqual(button.toolTip, "Enigma")

    var installs = 0
    updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    XCTAssertEqual(button.toolTip, "Enigma, update available")
    updater.performPendingUpdate()
    XCTAssertEqual(installs, 1)
    XCTAssertEqual(button.accessibilityLabel(), "Enigma", "The badge goes once the update does")
  }

  /// A reply that ends with Enigma hidden shows on the menu bar until Enigma is next shown.
  func testStatusIconCarriesADotWhileAReplyWaits() throws {
    let moments = PassthroughSubject<Void, Never>()
    var isShown = true
    let waiting = WaitingReply(moments: moments.eraseToAnyPublisher(), isShown: { isShown })
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    let controller = MenuBarController(panelController: SpotlightPanelController(contentView: NSView()), updater: updater,
                                       waitingReply: waiting)
    let button = NSButton()
    controller.followStatus(on: button)
    let plain = try XCTUnwrap(button.image?.tiffRepresentation)
    moments.send()
    XCTAssertEqual(button.toolTip, "Enigma", "Seen as it ended")

    isShown = false
    moments.send()
    let dotted = try XCTUnwrap(button.image)
    XCTAssertTrue(dotted.isTemplate)
    XCTAssertNotEqual(dotted.tiffRepresentation, plain)
    XCTAssertEqual(button.toolTip, "Enigma, reply ready")
    XCTAssertEqual(button.accessibilityLabel(), "Enigma, reply ready")
    updater.backendUpdateAvailable(version: "0.10.1")
    XCTAssertEqual(button.toolTip, "Enigma, reply ready, update available")
    XCTAssertNotEqual(button.image?.tiffRepresentation, dotted.tiffRepresentation, "Both dots")

    NotificationCenter.default.post(name: .panelPresented, object: nil)
    XCTAssertEqual(button.toolTip, "Enigma, update available")
  }

  /// The menu shows the shortcuts Settings has now.
  func testMenuShowsTheShortcutsItsItemsHave() throws {
    let (_, controller, menu) = makeMenu(FakeUpdaterBackend())
    let open = try XCTUnwrap(menu.items.first { $0.identifier == MenuBarController.openID })
    XCTAssertEqual(open.badge?.stringValue, ShortcutStore.shared.binding(.summon)?.display)
    let settings = try XCTUnwrap(menu.items.first { $0.identifier == MenuBarController.settingsID })
    let keys = try XCTUnwrap(ShortcutStore.shared.binding(.panel(.settings)))
    XCTAssertEqual(settings.keyEquivalent, keys.key)
    XCTAssertEqual(settings.keyEquivalentModifierMask, keys.flags)
    _ = controller
  }

  func testMenuDropsAnAvailableUpdateWhenTheSessionEnds() throws {
    let (updater, controller, menu) = makeMenu(FakeUpdaterBackend())
    updater.backendUpdateAvailable(version: "0.10.1")
    controller.menuNeedsUpdate(menu)
    XCTAssertFalse(try item("pendingUpdate", in: menu).isHidden)
    updater.backendSessionEnded()
    controller.menuNeedsUpdate(menu)
    XCTAssertTrue(try item("pendingUpdate", in: menu).isHidden)
  }
}

/// Replies once `finish()` is called.
private actor PausingEngine: ScriptedLocalEngine {
  private let model = LocalModel(id: "pausing", displayName: "Pausing", fileURL: URL(fileURLWithPath: "/tmp/pausing.gguf"))
  private var isFinished = false
  func finish() { isFinished = true }
  func installedModel() async -> LocalModel? { model }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        while await !self.isFinished, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        continuation.yield("Hi.")
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
