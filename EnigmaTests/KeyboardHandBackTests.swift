import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Which app has the keyboard once Enigma is out of the way, with real windows and another real app.
/// Runs on GitHub only: it needs the screen.
@MainActor
final class KeyboardHandBackTests: XCTestCase {
  private var other: NSRunningApplication!
  private var policy = NSApplication.ActivationPolicy.regular

  override func setUp() async throws {
    policy = NSApp.activationPolicy()
    NSApp.setActivationPolicy(.accessory) // As the app does at launch.
    let options = NSWorkspace.OpenConfiguration()
    options.activates = true
    let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit"))
    other = try await NSWorkspace.shared.openApplication(at: url, configuration: options)
    try await bringOtherForward()
  }

  override func tearDown() async throws {
    other?.terminate()
    NSApp.setActivationPolicy(policy)
  }

  private var state: String {
    "front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), Enigma active: \(NSApp.isActive), "
      + "key window: \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none")"
  }

  private var otherHasKeyboard: Bool {
    !NSApp.isActive && NSApp.keyWindow == nil
      && NSWorkspace.shared.frontmostApplication?.processIdentifier == other.processIdentifier
  }

  private func bringOtherForward() async throws {
    NSApp.yieldActivation(to: other)
    other.activate()
    try await waitForUI("TextEdit to come forward (\(state))") { otherHasKeyboard }
  }

  private func panel() -> SpotlightPanelController {
    SpotlightPanelController(contentView: NSTextField(string: "Draft"), reduceMotion: { true })
  }

  /// The usual case, and the check on this test's own setup.
  func testHidingThePanelAloneGivesTheKeyboardBack() async throws {
    let panel = panel()
    panel.show()
    try await waitForUI("the panel (\(state))") { NSApp.keyWindow != nil }
    panel.hide()
    try await waitForUI("TextEdit to get the keyboard back (\(state))") { otherHasKeyboard }
  }

  func testClosingSettingsThenHidingGivesTheKeyboardBack() async throws {
    let panel = panel()
    let settings = SettingsWindowController(contentView: NSView(), heightKey: nil)
    panel.show()
    settings.showSettings()
    try await waitForUI("Settings to come forward (\(state))") { NSApp.isActive && settings.window?.isKeyWindow == true }
    settings.window?.performClose(nil)
    try await waitForUI("Settings to close (\(state))") { settings.window?.isVisible == false }
    panel.hide()
    try await waitForUI("TextEdit to get the keyboard back (\(state))") { otherHasKeyboard }
  }

  func testHidingThenClosingSettingsGivesTheKeyboardBack() async throws {
    let panel = panel()
    let settings = SettingsWindowController(contentView: NSView(), heightKey: nil)
    panel.show()
    settings.showSettings()
    try await waitForUI("Settings to come forward (\(state))") { NSApp.isActive && settings.window?.isKeyWindow == true }
    panel.hide()
    settings.window?.performClose(nil)
    try await waitForUI("TextEdit to get the keyboard back (\(state))") { otherHasKeyboard }
  }

  /// Tab, with macOS's Keyboard navigation on, reaches a plain text button and draws its ring.
  func testTabDrawsTheRingOnAPlainButton() async throws {
    let had = UserDefaults.standard.object(forKey: "AppleKeyboardUIMode")
    UserDefaults.standard.set(2, forKey: "AppleKeyboardUIMode")
    defer { UserDefaults.standard.set(had, forKey: "AppleKeyboardUIMode") }
    let host = NSHostingView(rootView: VStack(spacing: 30) {
      Button("Back") {}.enigmaButtonStyle(.text)
      Button("Next") {}.enigmaButtonStyle(.text)
    }.frame(width: 240, height: 160).background(EnigmaPalette.paper.background.color).enigmaTheme(.paper))
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 240, height: 160), styleMask: [.titled],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    try await waitForUI("the window (\(state))", in: host) { window.isKeyWindow }
    func ringPixels() throws -> Int {
      let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: image)
      var count = 0
      for x in 0..<Int(image.size.width) {
        for y in 0..<Int(image.size.height) {
          let color = try EnigmaSnapshot.pixel(image, at: CGPoint(x: Double(x) + 0.25, y: Double(y) + 0.25))
          if EnigmaSnapshot.matches(color, EnigmaPalette.paper.accent) { count += 1 }
        }
      }
      return count
    }
    var seen = [try ringPixels()]
    for _ in 0..<3 {
      window.sendEvent(try keyEvent("\t", code: 48, in: window))
      try await Task.sleep(for: .milliseconds(300))
      seen.append(try ringPixels())
    }
    XCTAssertGreaterThan(seen.max() ?? 0, 100,
      "Accent pixels before and after each Tab: \(seen), keyboard navigation: \(NSApp.isFullKeyboardAccessEnabled), "
        + "first responder: \(String(describing: window.firstResponder))")
  }
}
