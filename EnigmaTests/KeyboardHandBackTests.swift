import AppKit
import XCTest
@testable import Enigma

/// Which app has the keyboard once Enigma is out of the way, with real windows and Finder as the other app.
@MainActor
final class KeyboardHandBackTests: XCTestCase {
  private var finder: NSRunningApplication!
  private var policy = NSApplication.ActivationPolicy.regular
  private var menuBarItem: NSStatusItem?
  private var restarts: Bool?

  override func setUp() async throws {
    policy = NSApp.activationPolicy()
    // As the app does at launch. Its menu bar icon is a window too.
    NSApp.setActivationPolicy(.accessory)
    menuBarItem = NSStatusBar.system.statusItem(withLength: 20)
    menuBarItem?.button?.title = "E"
    finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
    NSApp.yieldActivation(to: finder)
    finder.activate()
    try await waitForUI("Finder to come forward (\(state))") { finderHasKeyboard }
  }

  /// The tests after this one need the test host in front again.
  override func tearDown() async throws {
    menuBarItem.map(NSStatusBar.system.removeStatusItem)
    NSApp.setActivationPolicy(policy)
    NSApp.unhide(nil)
    try await bringForward("the test host", until: { NSApp.isActive }) { NSApp.activate(ignoringOtherApps: true) }
  }

  private var state: String {
    "front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), Enigma active: \(NSApp.isActive), "
      + "key window: \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none"), "
      + "open: " + NSApp.windows.filter { $0.isVisible && $0.canBecomeKey }
        .map { "\(type(of: $0)) \"\($0.title)\" #\($0.windowNumber) level \($0.level.rawValue) alpha \($0.alphaValue)" }.joined(separator: "; ")
  }

  /// Temporary: always fails, to print what earlier tests left open.
  func testAAAWhatWasLeftOpen() {
    XCTFail("Now \(state). Left: " + TestFocusObserver.leftOpen.joined(separator: " | "))
  }

  private var finderHasKeyboard: Bool {
    !NSApp.isActive && NSApp.keyWindow == nil
      && NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier
  }

  /// macOS may refuse to bring an app forward that nobody clicked, so ask until it does.
  private func bringForward(_ what: String, until isThere: () -> Bool, ask: () -> Void) async throws {
    for _ in 0..<20 where !isThere() {
      ask()
      try await Task.sleep(for: .milliseconds(400))
    }
    try await waitForUI("\(what) to come forward (\(state))", until: isThere)
  }

  private func makePanel() -> (controller: SpotlightPanelController, view: NSView) {
    let view = NSTextField(string: "Draft")
    return (SpotlightPanelController(contentView: view, reduceMotion: { true }, hideApp: { NSApp.hide(nil) }), view)
  }

  private func after(_ delay: TimeInterval, _ step: @escaping @MainActor @Sendable () -> Void) {
    RunLoop.main.add(Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { step() } }, forMode: .common)
  }

  private func openSettings() async throws -> NSWindow {
    let settings = SettingsWindowController(contentView: NSView(), heightKey: nil)
    let window = try XCTUnwrap(settings.window)
    addTeardownBlock { @MainActor in settings.close() }
    try await bringForward("Settings", until: { NSApp.isActive && window.isKeyWindow }) { settings.showSettings() }
    return window
  }

  func testHidingEnigmaGivesTheKeyboardBack() async throws {
    let (controller, view) = makePanel()
    controller.show()
    try await waitForUI("the panel (\(state))") { view.window?.isKeyWindow == true }
    controller.hide()
    try await waitForUI("Finder to get the keyboard back (\(state))") { finderHasKeyboard }
  }

  func testAfterSettingsInEitherOrderAndEnigmaStillComesBack() async throws {
    for closesSettingsFirst in [true, false] {
      let (controller, view) = makePanel()
      controller.show()
      let settings = try await openSettings()
      if closesSettingsFirst { settings.close(); controller.hide() } else { controller.hide(); settings.close() }
      try await waitForUI("Finder to get the keyboard back, Settings first: \(closesSettingsFirst) (\(state))") { finderHasKeyboard }
      controller.show()
      try await waitForUI("the panel again (\(state))") { view.window?.isKeyWindow == true && view.window?.isVisible == true }
      // `NSApp.isActive` says nothing here: it's true whenever the panel has the keyboard.
      try await Task.sleep(for: .milliseconds(500))
      XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, finder.processIdentifier,
                     "Showing the panel leaves Finder in front (\(state))")
      controller.hide()
      try await waitForUI("Finder to get the keyboard back again (\(state))") { finderHasKeyboard }
    }
  }

  /// An alert goes away without closing.
  func testAfterPuttingOffAnUpdate() async throws {
    let (controller, _) = makePanel()
    controller.show()
    let settings = try await openSettings()
    controller.hide()
    // Settings closes behind the alert, then nobody presses Restart. All from timers: an alert opened from
    // this test's own turn would hold back the main queue, and with it the check made when Settings closes.
    after(0.1) { self.restarts = UnfinishedWork(isReplying: true).confirmsRestart() }
    after(0.8) {
      XCTAssertNotNil(NSApp.modalWindow)
      settings.close()
    }
    after(1.6) {
      XCTAssertFalse(NSApp.isHidden, "The alert is still open")
      NSApp.abortModal()
    }
    try await waitForUI("the alert to go") { restarts == false }
    try await waitForUI("Finder to get the keyboard back (\(state))") { finderHasKeyboard }
  }

  /// So does the tour's document, which fades.
  func testAfterTheToursDocument() async throws {
    let (controller, _) = makePanel()
    controller.show()
    let settings = try await openSettings()
    TourDocumentWindow.shared.open()
    controller.hide()
    settings.close()
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertTrue(TourDocumentWindow.shared.isShowing)
    XCTAssertFalse(NSApp.isHidden, state)
    TourDocumentWindow.shared.close()
    try await waitForUI("Finder to get the keyboard back (\(state))") { finderHasKeyboard }
  }

  /// Hiding the app would take Settings, or the windows a screenshot brings back, with it.
  func testItWaitsWhileAnotherWindowIsOpenOrAScreenshotIsTaken() async throws {
    let (controller, _) = makePanel()
    controller.show()
    let settings = try await openSettings()
    controller.hide()
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertTrue(settings.isVisible, state)
    XCTAssertFalse(NSApp.isHidden, state)
    NotificationCenter.default.post(name: .screenCaptureBegan, object: nil)
    controller.hide()
    try await Task.sleep(for: .milliseconds(500))
    XCTAssertFalse(NSApp.isHidden, "A screenshot brings its windows back itself")
    NotificationCenter.default.post(name: .screenCaptureEnded, object: nil)
    XCTAssertTrue(settings.isVisible, state)
    controller.hide()
  }
}
