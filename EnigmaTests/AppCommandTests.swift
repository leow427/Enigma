import AppKit
@preconcurrency import Carbon
import XCTest
@testable import Enigma

final class AppCommandTests: XCTestCase {
  func testShowHideChordFiresOnReleaseOfOptionAndControlPressedTogether() {
    var chord = PanelShortcutChord()
    XCTAssertFalse(chord.flagsChanged(modifiers: .option))
    XCTAssertFalse(chord.flagsChanged(modifiers: [.option, .control]), "Pressing fires nothing")
    XCTAssertTrue(chord.flagsChanged(modifiers: .option), "Releasing one of the pair completes the tap")
    XCTAssertFalse(chord.flagsChanged(modifiers: []))
    XCTAssertFalse(chord.flagsChanged(modifiers: .control))
    XCTAssertFalse(chord.flagsChanged(modifiers: [.control, .option]))
    XCTAssertTrue(chord.flagsChanged(modifiers: []), "Releasing both at once fires too")
  }

  func testShowHideChordIgnoresKeysClicksAndExtraModifiers() {
    var counter: UInt32 = 5
    var chord = PanelShortcutChord { counter }
    _ = chord.flagsChanged(modifiers: [.option, .control])
    counter += 1 // ⌃⌥→ or a click while held
    XCTAssertFalse(chord.flagsChanged(modifiers: .control))
    XCTAssertFalse(chord.flagsChanged(modifiers: []))

    _ = chord.flagsChanged(modifiers: [.option, .control])
    XCTAssertFalse(chord.flagsChanged(modifiers: [.option, .control, .command]))
    XCTAssertFalse(chord.flagsChanged(modifiers: [.option, .control]), "Command leaving does not revive it")
    XCTAssertFalse(chord.flagsChanged(modifiers: []))

    _ = chord.flagsChanged(modifiers: [.option, .control, .shift])
    XCTAssertFalse(chord.flagsChanged(modifiers: [.option, .control]))
    XCTAssertFalse(chord.flagsChanged(modifiers: []))

    XCTAssertFalse(chord.flagsChanged(modifiers: .option))
    XCTAssertFalse(chord.flagsChanged(modifiers: []), "Option alone")
    XCTAssertFalse(chord.flagsChanged(modifiers: .control))
    XCTAssertFalse(chord.flagsChanged(modifiers: []), "Control alone")
    counter += 1
    XCTAssertFalse(chord.flagsChanged(modifiers: []))
  }

  func testShowHideChordIgnoresInputSwallowedByAnotherApp() {
    var counter: UInt32 = 5
    var chord = PanelShortcutChord { counter }
    _ = chord.flagsChanged(modifiers: [.option, .control])
    counter += 1 // a hot key consumed by a window manager, unseen by event monitors
    XCTAssertFalse(chord.flagsChanged(modifiers: .control))
    XCTAssertFalse(chord.flagsChanged(modifiers: []))

    _ = chord.flagsChanged(modifiers: [.option, .control])
    counter += 1
    XCTAssertFalse(chord.flagsChanged(modifiers: []), "Releasing both at once")

    _ = chord.flagsChanged(modifiers: [.option, .control])
    XCTAssertTrue(chord.flagsChanged(modifiers: .control), "Nothing pressed, so it fires")
    XCTAssertFalse(chord.flagsChanged(modifiers: []))

    _ = chord.flagsChanged(modifiers: .control)
    counter += 1 // ⌃A, then ⌥ while Control is still held
    _ = chord.flagsChanged(modifiers: [.option, .control])
    XCTAssertFalse(chord.flagsChanged(modifiers: .control), "A key since the first modifier went down")
  }

  func testShowHideChordFiresAgainAfterACancelledChord() {
    var counter: UInt32 = 5
    var chord = PanelShortcutChord { counter }
    _ = chord.flagsChanged(modifiers: [.option, .control])
    counter += 1
    _ = chord.flagsChanged(modifiers: [])
    XCTAssertFalse(chord.flagsChanged(modifiers: [.option, .control]))
    XCTAssertTrue(chord.flagsChanged(modifiers: .control))
  }

  func testShowHideChordSynchronizeIgnoresModifiersAlreadyHeld() {
    var chord = PanelShortcutChord()
    chord.synchronize(modifiers: [.option, .control])
    XCTAssertFalse(chord.flagsChanged(modifiers: .option), "Held before monitoring began")
    XCTAssertFalse(chord.flagsChanged(modifiers: []))
    chord.synchronize(modifiers: [])
    _ = chord.flagsChanged(modifiers: [.option, .control])
    XCTAssertTrue(chord.flagsChanged(modifiers: []))
  }

  @MainActor
  func testStartupPreferencesPersistAndRecoverInvalidValues() {
    let name = "StartPreferencesTests-\(UUID())"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = StartPreferences(defaults: defaults)
    XCTAssertEqual(preferences.mode, .auto)
    XCTAssertFalse(preferences.showsSidebar)
    for mode in ChatMode.allCases {
      preferences.mode = mode
      preferences.showsSidebar = true
      let restored = StartPreferences(defaults: defaults)
      XCTAssertEqual(restored.mode, mode)
      XCTAssertTrue(restored.showsSidebar)
    }
    defaults.set("removed-mode", forKey: StartPreferences.modeKey)
    XCTAssertEqual(StartPreferences(defaults: defaults).mode, .auto)
    preferences.showsSidebar = false
    XCTAssertFalse(StartPreferences(defaults: defaults).showsSidebar)
  }

  @MainActor
  func testOpenInWindowShortcutIsNotConsumedOutsideTheSelectionPanel() throws {
    let field = NSTextField(string: "Keep my unsent text")
    let controller = SpotlightPanelController(contentView: field)
    controller.show()
    defer { controller.hide() }
    let window = try XCTUnwrap(field.window)
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
      context: nil, characters: "o", charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31))
    XCTAssertFalse(window.performKeyEquivalent(with: event), "⌘O is left alone outside the selection panel")
    XCTAssertEqual(field.stringValue, "Keep my unsent text")
    XCTAssertTrue(controller.isVisible)
  }

  @MainActor
  func testSidebarShortcutWorksWhileTypingWithoutChangingDraft() throws {
    let field = NSTextField(string: "Keep my unsent text")
    let controller = SpotlightPanelController(contentView: field)
    controller.show()
    defer { controller.hide() }
    let window = try XCTUnwrap(field.window)
    XCTAssertTrue(window.makeFirstResponder(field))
    let delivered = expectation(forNotification: .sidebarToggleRequested, object: nil)
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: [.control, .command], timestamp: 0, windowNumber: window.windowNumber,
      context: nil, characters: "\u{13}", charactersIgnoringModifiers: "\u{13}", isARepeat: false, keyCode: 1))
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    wait(for: [delivered], timeout: 1)
    XCTAssertEqual(field.stringValue, "Keep my unsent text")
    XCTAssertTrue(controller.isVisible)
  }

  func testPanelSizeStoreUsesDefaultAndPersistsOnlySize() {
    let suiteName = "PanelSizeStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = PanelSizeStore(defaults: defaults)

    XCTAssertEqual(store.load(), PanelSizeStore.defaultSize)

    store.save(NSSize(width: 900, height: 610))

    XCTAssertEqual(store.load(), NSSize(width: 900, height: 610))
    let persistentDomain = defaults.persistentDomain(forName: suiteName) ?? [:]
    let persistedKeys = Set(persistentDomain.keys)
    XCTAssertEqual(
      persistedKeys,
      ["aiSpotlight.panel.width", "aiSpotlight.panel.height"]
    )
  }

  /// Leaving the tour from any stop puts the window back as it was: its size,
  /// fully shown, the page at full width, and no pretend document left open.
  @MainActor
  func testLeavingTheTourFromAnyStopRestoresTheWindow() async throws {
    let suite = "TourExit-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PanelSizeStore(defaults: defaults)
    let normal = NSSize(width: 900, height: 610)
    store.save(normal)
    let setup = WelcomeSetup(defaults: defaults)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: store, contentView: view, welcomeSetup: setup)
    let window = try XCTUnwrap(view.window)
    defer { controller.hide() }
    setup.start(hasInstalledModels: true)
    controller.show()
    let tour = GuidedTour.shared
    for stop in GuidedTour.Stop.allCases {
      tour.go(stop)
      try await Task.sleep(for: .milliseconds(stop == .selection ? 900 : 100))
      tour.end()
      let deadline = Date().addingTimeInterval(3)
      while Date() < deadline, window.alphaValue < 1 || !window.isVisible || window.frame.size != normal
              || TourDocumentWindow.shared.isShowing {
        try await Task.sleep(for: .milliseconds(50))
      }
      XCTAssertEqual(window.frame.size, normal, "\(stop)")
      XCTAssertEqual(window.alphaValue, 1, "\(stop)")
      XCTAssertTrue(window.isVisible, "\(stop)")
      XCTAssertNil(tour.pageWidth, "\(stop)")
      XCTAssertFalse(TourDocumentWindow.shared.isShowing, "\(stop)")
    }
  }

  /// Hiding the window (Esc, ⌥⌃) and ⌘N outside the new-chat stop leave the tour
  /// the way End tour does; ⌘N at the new-chat stop is that stop's step.
  @MainActor
  func testHidingTheWindowOrANewChatLeavesTheTour() async throws {
    let suite = "TourLeave-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: defaults), contentView: view,
                                              welcomeSetup: WelcomeSetup(defaults: defaults))
    defer { controller.hide() }
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    controller.show()
    tour.go(.ask)
    let hidden = expectation(forNotification: .guidedTourFinishRequested, object: nil)
    controller.hide()
    await fulfillment(of: [hidden], timeout: 1)
    // At the permissions stop, hiding is how people reach System Settings: the tour waits.
    controller.show()
    tour.go(.permissions)
    let keeps = expectation(forNotification: .guidedTourFinishRequested, object: nil)
    keeps.isInverted = true
    controller.hide()
    await fulfillment(of: [keeps], timeout: 0.3)
    XCTAssertEqual(tour.stop, .permissions)
    tour.go(.ask)
    let newChat = expectation(forNotification: .guidedTourFinishRequested, object: nil)
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    await fulfillment(of: [newChat], timeout: 1)
    tour.go(.newChat)
    let stays = expectation(forNotification: .guidedTourFinishRequested, object: nil)
    stays.isInverted = true
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    await fulfillment(of: [stays], timeout: 0.3)
    // Return or the card's New chat button takes the step first, then asks for the chat.
    tour.go(.newChat)
    tour.letTheNextPressCount()
    guard case .newChat = tour.advance() else { return XCTFail("Return at the new-chat stop asks for a new chat") }
    let staysAfterReturn = expectation(forNotification: .guidedTourFinishRequested, object: nil)
    staysAfterReturn.isInverted = true
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    await fulfillment(of: [staysAfterReturn], timeout: 0.3)
    XCTAssertEqual(tour.stop, .newChat)
    // A Return the send card opened too recently to count leaves the step waiting for the next one.
    tour.go(.messages)
    while let kind = tour.currentStep?.kind, kind != .approve { tour.stepFinished() }
    tour.letTheNextPressCount()
    guard case .approveSend = tour.advance() else { return XCTFail("Return at the approval step approves the card") }
    XCTAssertEqual(tour.beat, .playing)
    tour.approvalIgnored()
    XCTAssertEqual(tour.beat, .ready)
  }

  /// At the permissions stop the window shrinks to its card at the screen's
  /// right edge, out of System Settings' way, and keeps that spot when it's
  /// shown again; the next stop grows it back.
  @MainActor
  func testPermissionsStopShrinksTheWindowToItsCardAtTheRightEdge() async throws {
    let suite = "TourRail-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PanelSizeStore(defaults: defaults)
    let normal = NSSize(width: 900, height: 610)
    store.save(normal)
    let setup = WelcomeSetup(defaults: defaults)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: store, contentView: view, welcomeSetup: setup)
    let window = try XCTUnwrap(view.window)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end(); controller.hide() }
    setup.start(hasInstalledModels: true)
    controller.show()
    let visible = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
    let touring = PanelSizeStore.centeredFrame(
      size: NSSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), in: visible)
    func settle(_ what: String, _ done: () -> Bool) async throws {
      let deadline = Date().addingTimeInterval(3)
      while Date() < deadline, !done() { try await Task.sleep(for: .milliseconds(50)) }
      XCTAssertTrue(done(), what)
    }
    tour.go(.modes)
    try await settle("the tour's size") { isClose(window.frame, touring) }
    tour.go(.permissions)
    let card = GuidedTourPlacement.railFrame(tour: touring, in: visible)
    XCTAssertEqual(card.width, GuidedTourPlacement.railWidth)
    XCTAssertEqual(card.maxX, visible.maxX)
    XCTAssertEqual(card.height, touring.height)
    try await settle("the card at the right edge") { isClose(window.frame, card) }
    // Hidden to reach System Settings and shown again, it stays out of the way.
    controller.hide()
    controller.show()
    XCTAssertTrue(isClose(window.frame, card), "Shown again, the window isn't centered over System Settings: \(window.frame), \(card)")
    tour.go(.done)
    try await settle("the tour's size again") { isClose(window.frame, touring) }
    tour.end()
    try await settle("the saved size after the tour") { window.frame.size == normal }
  }

  /// After a restart at the permissions stop, as Screen Recording asks for,
  /// the window opens as the card at the right edge, not at the tour's size.
  @MainActor
  func testARestartAtThePermissionsStopOpensAsTheCard() async throws {
    let suite = "TourRailResume-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PanelSizeStore(defaults: defaults)
    let normal = NSSize(width: 900, height: 610)
    store.save(normal)
    let setup = WelcomeSetup(defaults: defaults)
    setup.finish(takeTour: false)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: store, contentView: view, welcomeSetup: setup)
    let window = try XCTUnwrap(view.window)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end(); controller.hide() }
    controller.show()
    // As the launch's `resumeIfInterrupted()` does.
    tour.go(.permissions)
    let visible = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
    let touring = PanelSizeStore.centeredFrame(
      size: NSSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), in: visible)
    let card = GuidedTourPlacement.railFrame(tour: touring, in: visible)
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline, !isClose(window.frame, card) { try await Task.sleep(for: .milliseconds(50)) }
    XCTAssertTrue(isClose(window.frame, card), "\(window.frame), \(card)")
    controller.hide()
    controller.show()
    XCTAssertTrue(isClose(window.frame, card), "\(window.frame), \(card)")
    tour.end()
    let back = Date().addingTimeInterval(3)
    while Date() < back, window.frame.size != normal { try await Task.sleep(for: .milliseconds(50)) }
    XCTAssertEqual(window.frame.size, normal)
  }

  @MainActor
  func testARestartMidTourResumesAtTheSavedStop() throws {
    let suite = "TourResume-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let before = GuidedTour(defaults: defaults, persists: true)
    before.go(.messages)
    // Quitting mid-tour never calls end(), so the stop stays saved.
    defer { before.end() }
    let after = GuidedTour(defaults: defaults, persists: true)
    after.resumeIfInterrupted()
    XCTAssertEqual(after.stop, .messages)
    XCTAssertTrue(after.resumed)
    after.end()
    XCTAssertNil(EnigmaStorage.defaults.object(forKey: GuidedTour.progressKey), "The test host never saves the tour")
  }

  @MainActor
  func testWelcomeTemporarilyEnlargesPanelThroughTourWithoutSavingItsSize() async throws {
    let suite = "WelcomePanel-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PanelSizeStore(defaults: defaults)
    let normal = NSSize(width: 900, height: 610)
    store.save(normal)
    let setup = WelcomeSetup(defaults: defaults)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: store, contentView: view, welcomeSetup: setup)
    let window = try XCTUnwrap(view.window)
    defer { controller.hide() }
    func settleSizing() async {
      await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
      }
    }
    setup.start(hasInstalledModels: false)
    await settleSizing()
    let visible = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
    let enlarged = PanelSizeStore.centeredFrame(size: NSSize(width: 1280, height: 860), in: visible).size
    XCTAssertEqual(window.frame.size, enlarged)
    controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
    XCTAssertEqual(store.load(), normal)
    // The hands-on tour grows the window by its rail.
    setup.finish(takeTour: true)
    await settleSizing()
    let touring = PanelSizeStore.centeredFrame(
      size: NSSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), in: visible).size
    XCTAssertEqual(window.frame.size, touring)
    GuidedTour.shared.end()
    await settleSizing()
    XCTAssertEqual(window.frame.size, normal)
    setup.replay()
    await settleSizing()
    XCTAssertEqual(window.frame.size, enlarged)
    setup.finish(takeTour: false)
    await settleSizing()
    XCTAssertEqual(window.frame.size, normal)
    XCTAssertEqual(store.load(), normal)
  }

  @MainActor
  func testPanelRequestsCaptureExclusionWhileRemainingVisibleAndEditable() throws {
    let draft = NSTextField(string: "Visible only where capture exclusion is supported")
    let controller = SpotlightPanelController(
      contentView: draft
    )
    let window = try XCTUnwrap(draft.window)
    defer { controller.hide() }

    // Verify the flag is configured before the window's first presentation.
    XCTAssertEqual(window.sharingType, .none)
    controller.show()
    XCTAssertTrue(controller.isVisible)
    XCTAssertTrue(window.makeFirstResponder(draft))
    draft.stringValue = "The local panel remains usable"
    XCTAssertEqual(window.sharingType, .none)

    controller.hide()
    controller.show()
    XCTAssertTrue(controller.isVisible)
    XCTAssertEqual(window.sharingType, .none)
    XCTAssertEqual(draft.stringValue, "The local panel remains usable")
  }

  @MainActor
  func testSettingsWindowOpensAndReopensWithoutASwiftUIScene() async throws {
    let controller = try isolatedSettingsWindowController()
    let window = try XCTUnwrap(controller.window)
    defer { window.close() }

    XCTAssertEqual(window.sharingType, .none)
    XCTAssertTrue(window.titlebarAppearsTransparent)
    XCTAssertEqual(window.backgroundColor, EnigmaAppearance.windowBackground)
    controller.showSettings()
    try await waitForUI("Settings to become key") { window.isKeyWindow }
    XCTAssertTrue(window.isVisible)
    XCTAssertTrue(window.isKeyWindow)
    window.performClose(nil)
    XCTAssertFalse(window.isVisible)

    controller.showSettings()
    try await waitForUI("reopened Settings to become key") { window.isKeyWindow }
    XCTAssertTrue(controller.window === window)
    XCTAssertEqual(window.sharingType, .none)
    XCTAssertTrue(window.isVisible)
    XCTAssertTrue(window.isKeyWindow)
    XCTAssertTrue(window.collectionBehavior.isSuperset(of: [.moveToActiveSpace, .fullScreenAuxiliary]),
                  "It opens on the Space you're in, over a full-screen app too")
  }

  /// Opening Enigma again from Finder or Spotlight brings its window back, whatever the menu bar hides.
  @MainActor
  func testOpeningTheAppAgainShowsTheWindow() throws {
    let panel = SpotlightPanelController(contentView: NSView(), reduceMotion: { true })
    let delegate = ApplicationDelegate(panelController: panel, settingsWindowController: try isolatedSettingsWindowController())
    defer { panel.hide() }
    XCTAssertFalse(panel.isVisible)
    XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false), "AppKit has nothing left to do")
    XCTAssertTrue(panel.isVisible)
  }

  @MainActor
  func testOpeningAdvancedSettingsPreservesChatVisibilityAndDraft() async throws {
    let draft = NSTextField(string: "Keep this unsent message")
    let panel = SpotlightPanelController(
      contentView: draft
    )
    let settings = try isolatedSettingsWindowController()
    let window = try XCTUnwrap(settings.window)
    let delegate = ApplicationDelegate(panelController: panel, settingsWindowController: settings)
    defer {
      window.close()
      panel.hide()
    }

    panel.show()
    delegate.openSettings()
    try await waitForUI("advanced Settings to become key") { window.isKeyWindow }
    XCTAssertTrue(panel.isVisible)
    XCTAssertTrue(window.isVisible)
    XCTAssertTrue(window.isKeyWindow)
    XCTAssertEqual(window.level, .floating)
    XCTAssertEqual(draft.stringValue, "Keep this unsent message")

    window.performClose(nil)
    XCTAssertTrue(panel.isVisible)
    delegate.openSettings()
    XCTAssertTrue(panel.isVisible)
    XCTAssertTrue(window.isVisible)
    XCTAssertEqual(draft.stringValue, "Keep this unsent message")

    panel.hide()
    delegate.openSettings()
    XCTAssertFalse(panel.isVisible, "Opening Settings must also respect an already hidden chat.")
  }

  @MainActor
  func testAReopenedBugReportKeepsItsWords() async throws {
    let panel = SpotlightPanelController(contentView: NSView())
    let delegate = ApplicationDelegate(panelController: panel, settingsWindowController: try isolatedSettingsWindowController())
    defer { delegate.bugReportWindowController?.close(); panel.hide() }
    func editor() throws -> NSTextView {
      func textViews(_ view: NSView) -> [NSTextView] {
        ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap(textViews)
      }
      let content = try XCTUnwrap(delegate.bugReportWindowController?.window?.contentView)
      content.layoutSubtreeIfNeeded()
      return try XCTUnwrap(textViews(content).first)
    }
    delegate.openBugReport()
    let first = delegate.bugReportWindowController
    try editor().insertText("The reply stopped.", replacementRange: NSRange(location: 0, length: 0))
    try await Task.sleep(for: .milliseconds(200))
    first?.close()
    delegate.openBugReport()
    XCTAssertFalse(delegate.bugReportWindowController === first, "A closed form is a new one")
    XCTAssertEqual(try editor().string, "The reply stopped.")
  }

  @MainActor
  func testAnOpenBugReportDoesNotKeepItsOwner() throws {
    weak var owner: ApplicationDelegate?
    var window: SettingsWindowController?
    try autoreleasepool {
      let delegate = ApplicationDelegate(panelController: SpotlightPanelController(contentView: NSView()),
                                         settingsWindowController: try isolatedSettingsWindowController())
      delegate.openBugReport()
      owner = delegate
      window = delegate.bugReportWindowController
    }
    XCTAssertNotNil(window)
    XCTAssertNil(owner)
    window?.close()
  }

  /// The Settings window, whatever the installed app's appearance setting is.
  @MainActor
  private func isolatedSettingsWindowController() throws -> SettingsWindowController {
    let name = "AppCommandTests-Settings-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    return SettingsWindowController(contentView: NSView(), appearance: EnigmaAppearancePreference(defaults: defaults))
  }

  func testPanelFrameIsCenteredAndConstrainedToDisplay() {
    let visibleFrame = NSRect(x: 100, y: 50, width: 700, height: 500)

    let frame = PanelSizeStore.centeredFrame(
      size: NSSize(width: 760, height: 520),
      in: visibleFrame
    )

    XCTAssertEqual(frame, visibleFrame)
  }

  // MARK: Shortcuts you choose

  private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                   context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                   keyCode: code))
  }

  @MainActor
  func testSavedKeysHaveTheirFinalNames() {
    XCTAssertEqual(GuidedTour.progressKey, "guidedTour.stop.v1")
    XCTAssertEqual(ShortcutStore.overridesKey, "enigma.shortcuts.overrides.v1")
    XCTAssertEqual(ShortcutStore.sameAsSummonKey, "enigma.shortcuts.selectionSameAsSummon.v1")
  }

  @MainActor
  func testDefaultShortcutsAreTodaysAndChangesPersistAndReset() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let expected: [(UInt16, NSEvent.ModifierFlags, PanelShortcut)] = [
      (45, .command, .newChat), (40, .command, .modePalette), (47, .command, .stopStreaming),
      (8, [.shift, .command], .copyReply), (15, .command, .regenerateReply),
      (48, .control, .cycleRecentChat), (43, .command, .settings), (1, [.control, .command], .toggleSidebar),
      (31, .command, .openInWindow), (0, [.shift, .command], .fileMode),
    ]
    for (code, flags, shortcut) in expected {
      XCTAssertEqual(store.action(for: try key(code, flags)), .panel(shortcut), "\(shortcut)")
    }
    XCTAssertNil(store.action(for: try key(45, [.command, .shift])), "⇧⌘N is not New chat")
    XCTAssertNil(store.action(for: try key(8, .command)), "⌘C copies the selected text")
    // Someone who gave ⌘R to a command before it had a meaning keeps it.
    store.set(.keys("r", .command), for: .command(.search))
    XCTAssertEqual(store.action(for: try key(15, .command)), .command(.search))
    XCTAssertNil(store.binding(.panel(.regenerateReply)), "Shown as having no shortcut")
    store.reset(.command(.search))
    XCTAssertEqual(store.action(for: try key(15, .command)), .panel(.regenerateReply))
    XCTAssertEqual(store.action(for: try key(45, [.command, .capsLock])), .panel(.newChat))
    XCTAssertEqual(store.action(for: try key(0, [.command, .shift, .capsLock])), .panel(.fileMode))
    let others: [(UInt16, NSEvent.ModifierFlags)] = [(45, []), (43, [.command, .shift]), (1, .command),
      (1, [.control, .command, .shift]), (31, [.command, .shift]), (31, [.control, .command]), (0, .command),
      (0, [.option, .shift, .command]), (3, [.shift, .option]), (4, [.command, .shift])]
    for (code, flags) in others { XCTAssertNil(store.action(for: try key(code, flags)), "\(code) \(flags)") }
    XCTAssertEqual(store.binding(.summon)?.display, "⌃⌥")

    let think = KeyBinding.keys("t", [.control, .option])
    store.set(think, for: .command(.think))
    store.set(nil, for: .panel(.newChat))
    XCTAssertEqual(store.action(for: try key(17, [.control, .option])), .command(.think))
    XCTAssertNil(store.action(for: try key(45, .command)), "New chat's shortcut was removed")
    let reloaded = ShortcutStore(defaults: defaults)
    XCTAssertEqual(reloaded.binding(.command(.think)), think)
    XCTAssertNil(reloaded.binding(.panel(.newChat)))
    // One shortcut this version can't read costs only itself: a removed one stays removed.
    var stored = try XCTUnwrap(JSONSerialization.jsonObject(
      with: XCTUnwrap(defaults.data(forKey: ShortcutStore.overridesKey))) as? [String: Any])
    stored[ShortcutAction.panel(.settings).id] = ["fromALaterVersion": true]
    defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ShortcutStore.overridesKey)
    let partly = ShortcutStore(defaults: defaults)
    XCTAssertEqual(partly.binding(.command(.think)), think)
    XCTAssertNil(partly.binding(.panel(.newChat)))
    XCTAssertNotNil(partly.binding(.panel(.settings)), "Back to its default")
    reloaded.reset(.panel(.newChat))
    XCTAssertEqual(reloaded.action(for: try key(45, .command)), .panel(.newChat))
    reloaded.selectionSameAsSummon = true
    XCTAssertNil(reloaded.binding(.selection))
    reloaded.resetAll()
    XCTAssertNil(reloaded.binding(.command(.think)))
    XCTAssertFalse(reloaded.selectionSameAsSummon)
  }

  @MainActor
  func testAShortcutThatIsTakenIsRefused() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    XCTAssertEqual(store.conflict(.keys("n", .command), for: .command(.search)),
                   ShortcutConflict(message: "⌘N is already New chat.", blocks: true))
    XCTAssertNil(store.conflict(.keys("n", .command), for: .panel(.newChat)), "Its own shortcut is free")
    XCTAssertEqual(store.conflict(.keys("q", .command), for: .command(.search)),
                   ShortcutConflict(message: "macOS uses ⌘Q for Quit.", blocks: false))
    XCTAssertEqual(store.conflict(ShortcutStore.selectionBackup, for: .summon)?.blocks, true)
    XCTAssertEqual(store.conflict(KeyBinding(kind: .chord, modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue),
                                  for: .selection)?.message, "⌃⌥ is already Open or hide Enigma.")
    XCTAssertNil(store.conflict(.keys("t", [.control, .option]), for: .command(.think)))
    let types = ShortcutConflict(message: "⌥L also types a character. This shortcut takes its place.", blocks: false)
    XCTAssertEqual(store.conflict(.keys("l", .option), for: .summon), types)
    XCTAssertEqual(store.conflict(.keys("l", [.option, .shift]), for: .command(.think))?.blocks, false)
    XCTAssertNil(store.conflict(.keys("l", [.control, .option]), for: .summon))
    XCTAssertNil(store.conflict(.keys(" ", .option, keyCode: 49), for: .summon))
    XCTAssertNil(store.conflict(.keys("\u{F703}", .option, keyCode: 124), for: .summon), "⌥→ types nothing")
    XCTAssertEqual(KeyBinding(kind: .doubleTap, modifiers: NSEvent.ModifierFlags.option.rawValue).display, "⌥⌥")
  }

  /// Recording never outlives its window: leaving or closing Settings stops it,
  /// so the global shortcuts and typing elsewhere come back.
  @MainActor
  func testRecordingStopsWhenItsWindowLosesFocusOrCloses() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let recorder = ShortcutRecorder(store: store)
    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
      recorder.start(.summon, in: window)
      XCTAssertTrue(store.isRecording)
      NotificationCenter.default.post(name: name, object: window)
      XCTAssertNil(recorder.recording, "\(name.rawValue)")
      XCTAssertFalse(store.isRecording, "\(name.rawValue)")
    }
  }

  @MainActor
  func testAMacOSShortcutWarnsButIsAllowed() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let conflict = try XCTUnwrap(store.conflict(.keys(" ", .command, keyCode: 49), for: .panel(.newChat)))
    XCTAssertFalse(conflict.blocks)
    XCTAssertEqual(conflict.message, "macOS uses ⌘Space for Spotlight.")
    // macOS takes these keys before Enigma sees them, so a shortcut that works anywhere can't use them.
    XCTAssertEqual(store.conflict(.keys(" ", .command, keyCode: 49), for: .summon)?.blocks, true)
  }

  @MainActor
  func testHelpListsAChangedShortcut() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    store.set(.keys("j", .command), for: .panel(.newChat))
    let shortcuts = KeyboardShortcutsHelp.windowShortcuts(store)
    XCTAssertTrue(shortcuts.contains(KeyboardShortcutsHelp.Shortcut("New chat", "⌘J")), "\(shortcuts)")
    XCTAssertEqual(KeyboardShortcutsHelp.summon(store).keys, "⌃⌥")
  }

  /// Labels name what asks about a selection now: a double tap, keys, the summon shortcut, or nothing.
  @MainActor
  func testSelectionLabelsFollowTheChosenShortcut() throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    func labels() -> [String] {
      [KeyboardShortcutsHelp.selectionChat(store).keys, GuidedTour.Stop.selectionStep(store.selectionBinding)]
    }
    store.set(KeyBinding(kind: .doubleTap, modifiers: NSEvent.ModifierFlags.option.rawValue), for: .selection)
    XCTAssertEqual(labels(), ["⌥ twice", "Tap ⌥ twice"])
    XCTAssertEqual(store.selectionBinding?.keycaps, ["⌥", "⌥"])
    let keys = KeyBinding.keys("j", [.control, .command], keyCode: 38)
    store.set(keys, for: .selection)
    XCTAssertEqual(labels(), ["⌃⌘J", "Press ⌃⌘J"])
    XCTAssertEqual(keys.keycaps, ["⌃", "⌘", "J"])
    store.selectionSameAsSummon = true
    XCTAssertEqual(labels(), ["⌃⌥", "Press ⌃⌥"])
    store.selectionSameAsSummon = false
    store.set(nil, for: .selection)
    XCTAssertEqual(labels(), ["None", "Press ⌥⇧Space"], "Only the backup is left")
    XCTAssertEqual(ShortcutKeys.tip("New chat", "⌘N"), "New chat · ⌘N")
    XCTAssertEqual(ShortcutKeys.tip("New chat", nil), "New chat")
    XCTAssertEqual(TourPermission.shortcutList("⌃⌥", "⌥⌥"), "⌃⌥ and ⌥⌥")
    XCTAssertEqual(TourPermission.shortcutList("⌃⌥", "⌃⌥"), "⌃⌥")
    XCTAssertNil(TourPermission.shortcutList(nil, nil))
  }

  /// Recording a shortcut takes Enigma's own global keys, so they're off until it ends.
  @MainActor
  func testGlobalKeysAreOffWhileAShortcutIsRecorded() async throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    store.set(.keys("h", [.control, .option, .command], keyCode: 4), for: .summon)
    let hotKeys = ShortcutHotKeys(store: store, handlers: [.summon: {}, .selection: {}])
    hotKeys.start()
    defer { hotKeys.stop() }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(hotKeys.monitors.count, 2, "Summon and the ⌥⇧Space backup")
    store.isRecording = true
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(hotKeys.monitors.count, 0)
    store.isRecording = false
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(hotKeys.monitors.count, 2)
    XCTAssertTrue(store.failedActions.isEmpty)
  }

  /// ⌥⇧Space held by something else: Settings says the backup is off, until it registers again.
  @MainActor
  func testABackupThatFailsToRegisterSaysSo() async throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let blocker = GlobalHotKeyMonitor(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey),
                                      identifier: 97) {}
    try blocker.start()
    defer { blocker.stop() }
    let hotKeys = ShortcutHotKeys(store: store, handlers: [.selection: {}])
    hotKeys.start()
    defer { hotKeys.stop() }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(store.failedActions, [ShortcutStore.selectionBackupID])
    blocker.stop()
    store.isRecording = true
    store.isRecording = false
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(store.failedActions.isEmpty)
    XCTAssertEqual(hotKeys.monitors.count, 1)
  }

  /// A shortcut follows its letter on AZERTY and other layouts, not the key's place.
  func testShortcutsFollowTheLetterOnOtherLayouts() {
    let attach = KeyBinding.keys("a", [.command, .shift])
    XCTAssertTrue(attach.matches(key: "a", flags: [.command, .shift], keyCode: 12), "AZERTY: A is where Q was")
    XCTAssertFalse(attach.matches(key: "q", flags: [.command, .shift], keyCode: 0))
    XCTAssertFalse(attach.matches(key: "a", flags: .command, keyCode: 0))
    let sidebar = KeyBinding.keys("s", [.control, .command], keyCode: 1)
    XCTAssertTrue(sidebar.matches(key: "s", flags: [.control, .command], keyCode: 31))
    XCTAssertFalse(sidebar.matches(key: "o", flags: [.control, .command], keyCode: 1), "The S key, but an O on this layout")
  }

  /// A small display cuts the window to fit; the next one gets the size you chose back.
  @MainActor
  func testTheChosenSizeReturnsAfterASmallDisplay() throws {
    let suite = "SmallDisplay-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PanelSizeStore(defaults: defaults)
    store.save(NSSize(width: 900, height: 610))
    var visible = NSRect(x: 0, y: 0, width: 700, height: 500)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: store, contentView: view, reduceMotion: { true },
                                              activeVisibleFrame: { visible })
    defer { controller.hide() }
    let window = try XCTUnwrap(view.window)
    controller.show()
    XCTAssertEqual(window.frame.size, NSSize(width: 700, height: 500))
    controller.hide()
    visible = NSRect(x: 0, y: 0, width: 1400, height: 850)
    controller.show()
    XCTAssertEqual(window.frame.size, NSSize(width: 900, height: 610))
    XCTAssertEqual(store.load(), NSSize(width: 900, height: 610))
    // A size another app gave the window stays.
    window.setContentSize(NSSize(width: 1000, height: 700))
    controller.hide()
    controller.show()
    XCTAssertEqual(window.frame.size, NSSize(width: 1000, height: 700))
  }

  /// ⌘H hides the panel with the app, so the time away counts.
  @MainActor
  func testHidingTheAppCountsAsHidingThePanel() {
    let controller = SpotlightPanelController(contentView: NSView(), reduceMotion: { true })
    controller.show()
    XCTAssertNil(controller.hiddenAt)
    NotificationCenter.default.post(name: NSApplication.didHideNotification, object: NSApp)
    XCTAssertNotNil(controller.hiddenAt)
    XCTAssertFalse(controller.isVisible)
  }

  /// Changing the default ⌥⌃ to keys another app holds keeps ⌥⌃, and Reset
  /// clears the note.
  @MainActor
  func testAFailedChangeFromTheDefaultKeepsTheDefault() async throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let original = store.binding(.summon)
    let blocker = GlobalHotKeyMonitor(keyCode: 38, modifiers: UInt32(cmdKey | optionKey | controlKey),
                                      identifier: 98) {}
    try blocker.start()
    defer { blocker.stop() }
    let hotKeys = ShortcutHotKeys(store: store, handlers: [.summon: {}])
    hotKeys.start()
    defer { hotKeys.stop() }
    try await Task.sleep(for: .milliseconds(100))
    store.set(.keys("j", [.control, .option, .command], keyCode: 38), for: .summon)
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(store.binding(.summon), original, "⌥⌃ still works")
    XCTAssertTrue(store.failedActions.contains(ShortcutAction.summon.id))
    store.reset(.summon)
    XCTAssertFalse(store.failedActions.contains(ShortcutAction.summon.id), "Reset clears the note")
    store.failedActions.insert(ShortcutAction.selection.id)
    store.resetAll()
    XCTAssertTrue(store.failedActions.isEmpty, "Restore Defaults clears every note")
  }

  /// A key another app (here, this test) already holds can't be registered:
  /// the row says so and the shortcut before it keeps working.
  @MainActor
  func testAShortcutThatFailsToRegisterSaysSo() async throws {
    let suite = "ShortcutStoreTest-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let store = ShortcutStore(defaults: defaults)
    let free = KeyBinding.keys("h", [.control, .option, .command], keyCode: 4)
    let taken = KeyBinding.keys("j", [.control, .option, .command], keyCode: 38)
    let blocker = GlobalHotKeyMonitor(keyCode: 38, modifiers: UInt32(cmdKey | optionKey | controlKey),
                                      identifier: 99) {}
    try blocker.start()
    defer { blocker.stop() }
    store.set(free, for: .summon)
    let hotKeys = ShortcutHotKeys(store: store, handlers: [.summon: {}])
    hotKeys.start()
    defer { hotKeys.stop() }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertFalse(store.failedActions.contains(ShortcutAction.summon.id))
    store.set(taken, for: .summon)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(store.failedActions.contains(ShortcutAction.summon.id))
    XCTAssertEqual(hotKeys.registered[.summon], free, "The shortcut before it stays registered")
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(store.binding(.summon), free, "What's saved is what works, so the next launch has it too")
    XCTAssertTrue(store.failedActions.contains(ShortcutAction.summon.id), "The row still says the new one failed")
    store.set(.keys("k", [.control, .option, .command], keyCode: 40), for: .summon)
    XCTAssertFalse(store.failedActions.contains(ShortcutAction.summon.id), "A new choice clears the note")
    XCTAssertEqual(ShortcutEditor.failureNote, "Couldn’t set this shortcut. Another app may be using it.")
  }

}

/// The menu bar's menu as it is made, without a status item or a window.
@MainActor
final class MenuBarTests: XCTestCase {
  func testMenuCommandsHaveExpectedOrderAndTitles() throws {
    let suite = "MenuBarTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
    let updater = AppUpdater(backend: FakeUpdaterBackend())
    let controller = MenuBarController(panelController: SpotlightPanelController(contentView: NSView()), updater: updater,
                                       shortcuts: ShortcutStore(defaults: defaults), isSecureInputOn: { false })
    let menu = controller.makeMenu()
    func rows() -> [String] {
      menu.items.map { item in
        guard !item.isSeparatorItem else { return "-" }
        let keys = item.keyEquivalent.isEmpty ? "" : " [\(item.keyEquivalentModifierMask == .command ? "⌘" : "?")\(item.keyEquivalent)]"
        return item.title + keys + " > " + (item.action.map(NSStringFromSelector) ?? "none") + (item.isHidden ? " (hidden)" : "")
      }
    }
    let expected = [
      "Shortcuts paused: an app is using secure input > none (hidden)",
      "Open > openApp", "New Chat [⌘n] > startNewChat", "Privacy Hide > hideApp", "-",
      "Restart to Update > performPendingUpdate (hidden)", "Check for Updates… > checkForUpdates", "Report a Bug… > reportBug",
      "Settings [⌘,] > openSettings", "-", "Quit > quitApp",
    ]
    XCTAssertEqual(rows(), expected)
    // AppKit names the items that were given no identifier after their action.
    XCTAssertEqual(menu.items.map { $0.identifier?.rawValue },
                   ["secureInput", "open", "newChat", "hideApp", nil, "pendingUpdate", "checkForUpdates", "reportBug", "settings", nil, "quitApp"])
    for item in menu.items where item.action != nil { XCTAssertTrue(item.target === controller, item.title) }
    XCTAssertEqual(menu.items[1].badge?.stringValue, "⌃⌥")

    // An update's own title goes with it.
    updater.backendUpdateAvailable(version: "0.14.0")
    controller.menuNeedsUpdate(menu)
    XCTAssertEqual(menu.items[5].title, "Update to 0.14.0 Available…")
    updater.backendSessionEnded()
    controller.menuNeedsUpdate(menu)
    XCTAssertEqual(rows(), expected)
  }
}
