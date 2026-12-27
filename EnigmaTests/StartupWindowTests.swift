import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Opening at login and the Dock switch, with real windows and macOS's own answer to the change.
@MainActor
final class StartupWindowTests: XCTestCase {
  private var policy = NSApplication.ActivationPolicy.regular
  private let screen = NSRect(x: 40, y: 40, width: 1100, height: 700)

  override func setUp() async throws { policy = NSApp.activationPolicy() }

  override func tearDown() async throws {
    GuidedTour.shared.waitsForWindow = false
    NSApp.setActivationPolicy(policy)
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  // MARK: Opening

  private func launch(atLogin: Bool, selection: ConversationContext? = nil) async throws
    -> (panel: SpotlightPanelController, window: NSWindow, fixture: EnigmaMainWindowTests.Fixture) {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let panel = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: scratchDefaults()), contentView: view, reduceMotion: { true },
      visibleFrame: { [screen] _ in screen }, opensPanel: { true },
      captureSelection: { _ in selection.map { .attached($0) } ?? .nothing("Nothing selected") }, activeVisibleFrame: { [screen] in screen })
    let window = try XCTUnwrap(view.window)
    addTeardownBlock { @MainActor in
      panel.hide()
      window.contentView = nil
    }
    panel.launch(atLogin: atLogin)
    return (panel, window, fixture)
  }

  func testOpenedByHandTheWindowShows() async throws {
    let (panel, window, _) = try await launch(atLogin: false)
    XCTAssertTrue(panel.isVisible)
    try await waitForUI("the keyboard") { window.isKeyWindow }
  }

  /// The first thing pressed after a login does what it always does.
  func testAfterALoginTheShortcutOpensTheSmallPanel() async throws {
    let (panel, window, fixture) = try await launch(atLogin: true)
    XCTAssertFalse(window.isVisible)
    panel.summon()
    try await waitForUI("the small panel") { panel.isVisible && panel.isQuestionPanel && window.isKeyWindow }
    fixture.screen.draft = "Where is the tide highest?"
    try await waitForUI("its field") { window.contentView.flatMap({ composerEditor(in: $0) })?.string == "Where is the tide highest?" }
    fixture.screen.draft = ""
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("the window (\(window.frame))") { !panel.isSelectionComposer }
    XCTAssertEqual(window.frame.midX, screen.midX, accuracy: 1, "Not in the corner it was made in")
    XCTAssertEqual(window.frame.midY, screen.midY, accuracy: 1)
  }

  func testAfterALoginTheSelectionShortcutKeepsTheSelection() async throws {
    let context = TourScene.context
    let (panel, window, fixture) = try await launch(atLogin: true, selection: context)
    panel.summonSelectionContext()
    try await waitForUI("the panel with the selection") {
      panel.isVisible && panel.isSelectionComposer && window.isKeyWindow && fixture.chat.attachedContexts.map(\.id) == [context.id]
    }
  }

  func testAfterALoginOpeningTheAppShowsTheWindow() async throws {
    let (panel, window, _) = try await launch(atLogin: true)
    panel.show()
    try await waitForUI("the window") { panel.isVisible && !panel.isSelectionComposer && window.isKeyWindow }
  }

  // MARK: The Dock switch

  /// The switch is in the window that has to stay: Settings, or the panel during setup.
  func testChangingTheDockIconKeepsItsWindowInFront() async throws {
    NSApp.setActivationPolicy(.accessory)
    let controller = SettingsWindowController(contentView: NSView(), heightKey: nil)
    let settings = try XCTUnwrap(controller.window)
    addTeardownBlock { @MainActor in controller.close() }
    controller.showSettings()
    try await waitForUI("Settings") { settings.isKeyWindow && NSApp.isActive }
    for policy in [NSApplication.ActivationPolicy.regular, .accessory, .regular, .accessory] {
      DockIcon.changePolicy(to: policy)
      XCTAssertEqual(NSApp.activationPolicy(), policy)
      // What macOS does to the app's windows comes a little later.
      try await Task.sleep(for: .seconds(1))
      let state = "policy \(policy.rawValue): visible \(settings.isVisible), key \(settings.isKeyWindow), active \(NSApp.isActive), hidden \(NSApp.isHidden)"
      XCTAssertTrue(settings.isVisible && settings.isKeyWindow && NSApp.isActive && !NSApp.isHidden, state)
      let menus = NSWorkspace.shared.menuBarOwningApplication
      if policy == .regular { XCTAssertEqual(menus, .current, "The menus belong to \(menus?.localizedName ?? "nobody")") }
    }
  }
}
