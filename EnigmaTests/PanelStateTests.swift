import AppKit
import Combine
import ObjectiveC
import SwiftUI
import XCTest
@testable import Enigma

/// The window's size, its sheet, and the tour, on a real panel that is never put on screen.
@MainActor
final class PanelStateTests: XCTestCase {
  private let small = NSRect(x: 0, y: 0, width: 800, height: 500), big = NSRect(x: 0, y: 0, width: 1600, height: 1000)
  private let chosen = NSSize(width: 1100, height: 720)
  private var visible = NSRect.zero

  private func makeController(welcomeSetup: WelcomeSetup? = nil, now: @escaping @MainActor () -> Date = { .now },
                              chat: ChatReturnState = ChatReturnState(hasUnsentWork: true),
                              capture: @escaping @MainActor (Bool) async -> SelectionCapture = { _ in .cancelled })
      throws -> (SpotlightPanelController, QuietPanel) {
    let sizes = PanelSizeStore(defaults: scratchDefaults())
    sizes.save(chosen)
    let view = NSView()
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view, welcomeSetup: welcomeSetup, reduceMotion: { true },
      visibleFrame: { [unowned self] _ in visible }, now: now, chatState: { chat }, opensPanel: { false },
      captureSelection: capture, activeVisibleFrame: { [unowned self] in visible })
    return (controller, QuietPanel(try XCTUnwrap(view.window), test: self))
  }

  private func openSelection(in controller: SpotlightPanelController) {
    controller.presentSelectionContext(nil, cursor: NSPoint(x: 400, y: 250), selection: nil, visible: visible)
    XCTAssertTrue(controller.isSelectionComposer)
  }

  // MARK: The size the person chose (F3-04)

  func testASelectionChatOpenedOnASmallDisplayKeepsTheChosenSize() throws {
    let (controller, panel) = try makeController()
    visible = big
    controller.show()
    XCTAssertEqual(panel.size, chosen)
    controller.hide()
    visible = small
    openSelection(in: controller)
    controller.openSelectionChatInWindow()
    XCTAssertEqual(panel.size, small.size, "Cut to fit")
    controller.hide()
    visible = big
    controller.show()
    XCTAssertEqual(panel.size, chosen)
  }

  func testShowingTheSelectionPanelKeepsTheChosenSize() throws {
    let (controller, panel) = try makeController()
    visible = small
    controller.show()
    XCTAssertEqual(panel.size, small.size)
    openSelection(in: controller)
    controller.hide()
    controller.show()
    XCTAssertTrue(controller.isSelectionComposer, "Back as it was left")
    controller.openSelectionChatInWindow()
    controller.hide()
    visible = big
    controller.show()
    XCTAssertEqual(panel.size, chosen)
  }

  /// A new chat takes the panel back to the window, on a display that its own frame isn't on.
  func testANewChatOnASmallDisplayKeepsTheChosenSize() throws {
    let (controller, panel) = try makeController()
    visible = big
    controller.show()
    visible = small.offsetBy(dx: -5_000, dy: 0)
    openSelection(in: controller)
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    XCTAssertEqual(panel.size, small.size)
    controller.hide()
    visible = big
    controller.show()
    XCTAssertEqual(panel.size, chosen)
  }

  /// Setup's window goes back to the person's size, on whichever display it ends.
  func testSetupEndingOnASmallDisplayKeepsTheChosenSize() async throws {
    let setup = WelcomeSetup(defaults: scratchDefaults())
    let (controller, panel) = try makeController(welcomeSetup: setup)
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let larger = NSSize(width: screen.width + 200, height: screen.height + 200)
    panel.window.setFrame(NSRect(origin: .zero, size: larger), display: false)
    controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
    setup.replay()
    try await waitUntil("setup's size") { panel.size != larger }
    let covered = panel.window.frame
    panel.window.setFrame(NSRect(x: 0, y: 0, width: 700, height: 500), display: false)
    setup.finish(takeTour: false)
    try await waitUntil("the window's size") { panel.size == covered.size }
    controller.hide()
    visible = NSRect(origin: .zero, size: NSSize(width: larger.width + 100, height: larger.height + 100))
    controller.show()
    XCTAssertEqual(panel.size, larger)
  }

  // MARK: A sheet over the window (X2-02)

  func testTheSelectionShortcutBringsAWindowWithASheetForward() async throws {
    for asksForSelection in [false, true] {
      var captures = 0
      let context = ConversationContext(sourceName: "Test editor", text: "Selected passage")
      let (controller, panel) = try makeController(capture: { _ in captures += 1; return .attached(context) })
      visible = big
      controller.show()
      let frame = panel.window.frame, shown = panel.timesShown
      panel.sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
      panel.sheet?.isReleasedWhenClosed = false
      if asksForSelection { controller.summonSelectionContext() } else { controller.summonOrSelect() }
      for _ in 0..<20 { await Task.yield() }
      XCTAssertFalse(controller.isSelectionComposer, "The window keeps its size under its sheet")
      XCTAssertEqual(panel.window.frame, frame)
      XCTAssertEqual(panel.timesShown, shown + 1)
      XCTAssertEqual(captures, 0, "The open chat keeps its own selection")
      panel.sheet = nil
      controller.summonSelectionContext()
      for _ in 0..<20 { await Task.yield() }
      XCTAssertTrue(controller.isSelectionComposer, "Once the sheet has closed it works again")
    }
  }

  // MARK: The tour (F5-05, F5-07)

  /// People leave Enigma at the permissions stop, for as long as System Settings takes.
  func testTheTourWaitsLongerThanFiveMinutes() throws {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let used = ChatReturnState(lastUsedAt: now)
    let (controller, _) = try makeController(now: { now }, chat: used)
    visible = big
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    var newChats = 0
    let observer = NotificationCenter.default.addObserver(forName: .newChatRequested, object: nil, queue: nil) { _ in
      MainActor.assumeIsolated { newChats += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    tour.go(.permissions)
    controller.show()
    controller.hide()
    now += 3_600
    controller.show()
    XCTAssertEqual(newChats, 0)
    XCTAssertEqual(tour.stop, .permissions)
    tour.end()
    controller.hide()
    now += 3_600
    controller.show()
    XCTAssertEqual(newChats, 1, "Without the tour the rule applies")
  }

  /// Settings' Replay while the tour runs, as its last card suggests.
  func testReplayEndsTheTourAndItsChat() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let shell = try await makeShell(fixture)
    let tour = GuidedTour.shared, setup = WelcomeSetup.shared
    addTeardownBlock { @MainActor in tour.end(); setup.finish(takeTour: false) }
    tour.go(.done)
    fixture.chat.playTourExchange(TourDemo(prompt: "cafes near me", script: TourScript(reply: "Here are three.", phases: [])), onFinish: {})
    try await waitForUI("the example", in: shell.view) { !fixture.chat.messages.isEmpty && !fixture.chat.isChatActive }
    // The window goes straight from the tour's size to the welcome's, so its own size is still known.
    var setupWasOpen: Bool?
    let stop = tour.$stop.dropFirst().sink { if $0 == nil, setupWasOpen == nil { setupWasOpen = setup.isPresented } }
    defer { stop.cancel() }
    ApplicationDelegate().replayWelcomeSetup()
    XCTAssertNil(tour.stop)
    XCTAssertEqual(setupWasOpen, true)
    XCTAssertTrue(setup.isPresented)
    XCTAssertTrue(fixture.chat.messages.isEmpty, "The tour's example goes with it")
    XCTAssertFalse(fixture.chat.isTemporaryChat)
  }

  /// The tour would play in the person's private chat, then discard it (X2-01).
  func testTheTourDoesNotStartOverATemporaryChat() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    fixture.setup.replay()
    fixture.setup.step = .walkthrough
    for isTemporary in [false, true] {
      if isTemporary {
        fixture.chat.startGhostChat()
        fixture.chat.submit("Hello")
        try await waitUntil("the reply starting") { fixture.engine.requestCount > 0 }
        fixture.engine.finish()
        try await waitUntil("the reply") { !fixture.chat.messages.isEmpty && !fixture.chat.isBusy }
      }
      let character = EnigmaCharacterController(seed: 4)
      let welcome = UnshownWindow(AnyView(WelcomeSetupView(setup: fixture.setup, character: character, advisor: fixture.advisor,
        chat: fixture.chat, cloud: fixture.cloud).enigmaCharacterStage(character).enigmaTheme(.paper)
        .transaction { $0.disablesAnimations = true }), size: CGSize(width: 1200, height: 780), test: self)
      try await welcome.element("Show me around")
      XCTAssertEqual(welcome.isEnabled("Show me around"), !isTemporary)
      XCTAssertEqual(welcome.find(WelcomeSetup.temporaryChatNote) != nil, isTemporary, "With the reason")
      XCTAssertEqual(welcome.isEnabled("Skip the tour"), true)
    }
  }

  func testSavesTheTourStepOverATemporaryChat() async throws {
    _ = try EnigmaSnapshot.directory()
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    fixture.setup.replay()
    fixture.setup.step = .walkthrough
    fixture.chat.startGhostChat()
    fixture.chat.submit("Hello")
    try await waitUntil("the reply starting") { fixture.engine.requestCount > 0 }
    fixture.engine.finish()
    try await waitUntil("the reply") { !fixture.chat.messages.isEmpty && !fixture.chat.isBusy }
    let character = EnigmaCharacterController(seed: 4)
    try await EnigmaSnapshot.save("welcome-4-temporary-chat", size: CGSize(width: 1280, height: 860), until: { !fixture.advisor.isDetecting }) {
      WelcomeSetupView(setup: fixture.setup, character: character, advisor: fixture.advisor, chat: fixture.chat, cloud: fixture.cloud)
        .enigmaCharacterStage(character)
    }
  }

  // MARK: The message editor (X2-01)

  /// The editor goes with its chat, so it isn't unsent work in the next one.
  func testAnEditorClosedByANewChatIsNotUnsentWork() async throws {
    let session = EnigmaMainWindowTests.Fixture.savedSession("Tides")
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, sessions: [session])
    let shell = try await makeShell(fixture)
    fixture.chat.selectSession(id: session.id)
    try await shell.press(EnigmaUserMessage.editLabel)
    try await waitForUI("the editor", in: shell.view) { fixture.chat.isEditingMessage }
    XCTAssertTrue(ChatReturnState(chat: fixture.chat, screen: fixture.screen).hasUnsentWork)
    fixture.chat.newChat()
    try await letItSettle(shell)
    XCTAssertFalse(ChatReturnState(chat: fixture.chat, screen: fixture.screen).hasUnsentWork)
    XCTAssertEqual(ChatReturnState.unfinishedWork(chat: fixture.chat, screen: fixture.screen), UnfinishedWork())
    fixture.chat.submit("Hello")
    try await waitUntil("the reply starting") { fixture.engine.requestCount > 0 }
    fixture.engine.finish()
    try await waitForUI("the reply", in: shell.view) { !fixture.chat.messages.isEmpty && !fixture.chat.isBusy }
    try await letItSettle(shell)
    XCTAssertFalse(ChatReturnState(chat: fixture.chat, screen: fixture.screen).hasUnsentWork, "Nor once that chat has messages")
  }
}

/// Keeps a controller's real panel off the screen: it counts how often the panel would have been shown, and
/// answers for a sheet that isn't. The panel's class is the app's own and private, so this overrides it as
/// key-value observing does.
@MainActor
private final class QuietPanel {
  let window: NSWindow
  private(set) var timesShown = 0
  var sheet: NSWindow?
  var size: NSSize { window.frame.size }

  init(_ window: NSWindow, test: XCTestCase) {
    self.window = window
    let original: AnyClass = type(of: window)
    guard let quiet = objc_allocateClassPair(original, "QuietPanel-\(UUID())", 0) else { XCTFail("No class for the panel"); return }
    let show: @convention(block) (AnyObject) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.timesShown += 1 } }
    let makeKey: @convention(block) (AnyObject) -> Void = { _ in }
    let attached: @convention(block) (AnyObject) -> NSWindow? = { [weak self] _ in MainActor.assumeIsolated { self?.sheet } }
    for (selector, block, types) in [
      (#selector(NSWindow.orderFrontRegardless), show as Any, "v@:"), (#selector(NSWindow.makeKey), makeKey as Any, "v@:"),
      (#selector(getter: NSWindow.attachedSheet), attached as Any, "@@:"),
    ] { class_addMethod(quiet, selector, imp_implementationWithBlock(block), types) }
    objc_registerClassPair(quiet)
    object_setClass(window, quiet)
    test.addTeardownBlock { @MainActor in object_setClass(window, original) }
  }
}
