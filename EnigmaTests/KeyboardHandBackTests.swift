import AppKit
import XCTest
@testable import Enigma

/// Which app has the keyboard once Enigma is out of the way, with real windows and Finder as the other app.
@MainActor
final class KeyboardHandBackTests: XCTestCase {
  private var finder: NSRunningApplication!
  private var policy = NSApplication.ActivationPolicy.regular
  private var menuBarItem: NSStatusItem?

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
      + "key window: \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none")"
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

  private func openSettings() async throws -> NSWindow {
    let settings = SettingsWindowController(contentView: NSView(), heightKey: nil)
    let window = try XCTUnwrap(settings.window)
    addTeardownBlock { @MainActor in settings.close() }
    try await bringForward("Settings", until: { NSApp.isActive && window.isKeyWindow }) { settings.showSettings() }
    return window
  }

  func testFacts() async throws {
    let (controller, view) = makePanel()
    var facts: [String] = []
    func note(_ what: String) async throws {
      try await Task.sleep(for: .milliseconds(700))
      let number = view.window?.windowNumber ?? 0
      let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
      let isOnScreen = list.contains { $0[kCGWindowNumber as String] as? Int == number }
      facts.append("\(what) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none") active=\(NSApp.isActive) "
        + "key=\(NSApp.keyWindow != nil) hidden=\(NSApp.isHidden) screen=\(isOnScreen)")
    }
    controller.show()
    try await note("1 first open")
    controller.hide()
    try await note("2 hidden without Settings")
    controller.show()
    try await note("3 open again without Settings")
    for (name, usesController) in [("with the call", true), ("without the call", false)] {
      let settings = try await openSettings()
      settings.close()
      controller.hide()
      try await note("4 hidden after Settings, \(name)")
      if usesController { controller.show() } else { view.window?.orderFrontRegardless(); view.window?.makeKey() }
      try await note("5 open after that, \(name)")
    }
    controller.hide()
    XCTFail(facts.joined(separator: " | "))
  }
}
