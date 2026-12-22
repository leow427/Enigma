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
    controller.followPendingUpdate(on: button)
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
