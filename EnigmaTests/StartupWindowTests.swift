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

  private func launch(atLogin: Bool, selection: ConversationContext? = nil, inSetup: Bool = false) async throws
    -> (panel: SpotlightPanelController, window: NSWindow, fixture: EnigmaMainWindowTests.Fixture) {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    if inSetup { fixture.setup.replay() }
    let view = NSHostingView(rootView: fixture.shell())
    let panel = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: scratchDefaults()), contentView: view,
      welcomeSetup: inSetup ? fixture.setup : nil, reduceMotion: { true }, visibleFrame: { [screen] _ in screen }, opensPanel: { true },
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

  /// The small panel can't open during setup, and nothing on screen says why. So setup itself does.
  func testAfterALoginTheSelectionShortcutOpensUnfinishedSetup() async throws {
    let (panel, window, fixture) = try await launch(atLogin: true, selection: TourScene.context, inSetup: true)
    // Setup has made the window its own size, still hidden.
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertFalse(window.isVisible)
    panel.summonSelectionContext()
    try await waitForUI("setup") { panel.isVisible && window.isKeyWindow && fixture.setup.isPresented && !panel.isSelectionComposer }
    // Once it has been opened, hiding it says enough.
    panel.hide()
    panel.summonSelectionContext()
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertFalse(panel.isVisible)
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

  /// The chat window behind Settings stays too.
  func testChangingTheDockIconKeepsTheOtherWindows() async throws {
    NSApp.setActivationPolicy(.accessory)
    let (panel, window, _) = try await launch(atLogin: false)
    let controller = SettingsWindowController(contentView: NSView(), heightKey: nil)
    let settings = try XCTUnwrap(controller.window)
    addTeardownBlock { @MainActor in controller.close() }
    controller.showSettings()
    try await waitForUI("both windows") { settings.isKeyWindow && NSApp.isActive && window.isVisible }
    for policy in [NSApplication.ActivationPolicy.regular, .accessory, .regular, .accessory] {
      DockIcon.changePolicy(to: policy)
      try await Task.sleep(for: .seconds(1))
      let onScreen = Self.windowsOnScreen(of: ProcessInfo.processInfo.processIdentifier)
      XCTAssertTrue(panel.isVisible && onScreen.contains(window.windowNumber), "The chat window, policy \(policy.rawValue): \(onScreen)")
      XCTAssertTrue(settings.isKeyWindow && onScreen.contains(settings.windowNumber), "Settings, policy \(policy.rawValue): \(onScreen)")
    }
  }

  /// macOS keeps most apps' windows out of another app's full screen, and an app in the Dock is one of those.
  func testTheSmallPanelOpensOverAFullScreenApp() async throws {
    let other = try await FullScreenApp.open(in: scratchFolder())
    addTeardownBlock { @MainActor in other.quit() }
    let (panel, window, _) = try await launch(atLogin: true)
    for policy in [NSApplication.ActivationPolicy.accessory, .regular] {
      NSApp.setActivationPolicy(policy)
      try await Task.sleep(for: .seconds(1))
      panel.summon()
      try await waitForUI("the small panel, policy \(policy.rawValue)") { panel.isQuestionPanel && window.isKeyWindow }
      try await Task.sleep(for: .seconds(1))
      let all = Self.windowsOnScreen(of: nil), others = Self.windowsOnScreen(of: other.pid)
      let mine = try XCTUnwrap(all.firstIndex(of: window.windowNumber), "Not on screen, policy \(policy.rawValue)")
      let theirs = try XCTUnwrap(others.first.flatMap(all.firstIndex), "The other app left the screen, policy \(policy.rawValue)")
      XCTAssertLessThan(mine, theirs, "In front of it")
      XCTAssertFalse(other.hasLeftFullScreen)
      panel.hide()
    }
  }

  /// The windows macOS is showing on the Space in use, front to back.
  private static func windowsOnScreen(of pid: pid_t?) -> [Int] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.filter { pid == nil || $0[kCGWindowOwnerPID as String] as? pid_t == pid }.compactMap { $0[kCGWindowNumber as String] as? Int }
  }
}

/// A small app of its own whose one window is in full screen.
@MainActor
private final class FullScreenApp {
  private static let source = """
    import AppKit
    final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
      let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
      func applicationDidFinishLaunching(_ notification: Notification) {
        window.collectionBehavior = .fullScreenPrimary
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.window.toggleFullScreen(nil) }
      }
      func windowDidEnterFullScreen(_ notification: Notification) { FileManager.default.createFile(atPath: CommandLine.arguments[1], contents: nil) }
      func windowDidExitFullScreen(_ notification: Notification) { FileManager.default.createFile(atPath: CommandLine.arguments[2], contents: nil) }
    }
    let app = NSApplication.shared
    let delegate = App()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    app.run()
    """
  private let process = Process()
  private let entered: URL
  private let left: URL
  var pid: pid_t { process.processIdentifier }
  var hasLeftFullScreen: Bool { FileManager.default.fileExists(atPath: left.path) }

  private init(in folder: URL) {
    entered = folder.appending(path: "entered")
    left = folder.appending(path: "left")
    process.executableURL = folder.appending(path: "FullScreenApp")
    process.arguments = [entered.path, left.path]
  }

  static func open(in folder: URL) async throws -> FullScreenApp {
    let file = folder.appending(path: "main.swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    let app = FullScreenApp(in: folder)
    let compiler = Process()
    compiler.executableURL = URL(filePath: "/usr/bin/xcrun")
    compiler.arguments = ["swiftc", file.path, "-o", folder.appending(path: "FullScreenApp").path]
    try compiler.run()
    try await waitForUI("the other app to be built", timeout: .seconds(60)) { !compiler.isRunning }
    XCTAssertEqual(compiler.terminationStatus, 0)
    try app.process.run()
    try await waitForUI("full screen", timeout: .seconds(15)) { FileManager.default.fileExists(atPath: app.entered.path) }
    return app
  }

  func quit() {
    process.terminate()
    process.waitUntilExit()
  }
}
