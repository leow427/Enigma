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

  // MARK: Away from the screen, and why (F3-05, F3-07, F3-09, F5-10)

  private func post(_ name: Notification.Name, _ object: Any? = nil) { NotificationCenter.default.post(name: name, object: object) }

  /// A paste that fails while a screenshot is taken would put Enigma in the picture.
  func testAPasteEndingDuringAScreenCaptureLeavesTheWindowOut() throws {
    let (controller, panel) = try makeController()
    visible = big
    controller.show()
    let shown = panel.timesShown
    for captureIsFirst in [true, false] {
      if !captureIsFirst { post(.selectionReplacementBegan) }
      post(.screenCaptureBegan)
      if captureIsFirst { post(.selectionReplacementBegan) }
      post(.selectionReplacementEnded, SelectionReplacementEnd(automatic: true, sent: false))
      XCTAssertTrue(controller.isCapturingScreen)
      XCTAssertEqual(panel.timesShown, shown + (captureIsFirst ? 0 : 1), "Not in the screenshot")
      post(.screenCaptureEnded)
      XCTAssertFalse(controller.isCapturingScreen)
      XCTAssertEqual(panel.timesShown, shown + (captureIsFirst ? 1 : 2), "Back once it's taken")
    }
  }

  /// At the tour's selection stop its document has the screen, and the tour brings the window back.
  func testTheWindowStaysAsideForTheToursDocument() throws {
    let (controller, panel) = try makeController()
    visible = big
    controller.show()
    let shown = panel.timesShown
    post(.guidedTourStepAside)
    controller.summon()
    controller.show()
    XCTAssertEqual(panel.timesShown, shown, "Not over the document")
    post(.guidedTourComeBack)
    XCTAssertEqual(panel.timesShown, shown + 1)
    controller.hide()
    controller.summon()
    XCTAssertEqual(panel.timesShown, shown + 2, "After the tour it opens as before")
  }

  func testPresenceMoves() {
    let first = Date(timeIntervalSince1970: 1_800_000_000), later = first + 60
    var presence = PanelPresence.unopened
    XCTAssertNil(presence.hiddenSince)
    presence.hide(at: first, isOnScreen: true)
    presence.hide(at: later, isOnScreen: false)
    XCTAssertEqual(presence.hiddenSince, first, "Hiding again keeps the first time")
    presence.stepAside(for: .paste)
    XCTAssertEqual(presence.hiddenSince, first, "An edit that pastes itself isn't the person coming back")
    presence.hide(at: later, isOnScreen: false)
    XCTAssertEqual(presence.hiddenSince, first)
    presence.hide(at: later, isOnScreen: true)
    XCTAssertEqual(presence.hiddenSince, later, "macOS had brought it back")
    presence = .shown
    presence.stepAside(for: .tour)
    XCTAssertTrue(presence.isAsideForTour)
    XCTAssertNil(presence.hiddenSince)
    presence = .shown
    presence.stepAside(for: .capture([NSWindow()]))
    presence.stepAside(for: .paste)
    presence.hide(at: later, isOnScreen: false)
    guard case .aside(.capture(let windows), nil) = presence else { return XCTFail("\(presence)") }
    XCTAssertEqual(windows.count, 1, "Only the capture's own end puts them back")
  }

  // MARK: A waiting reply (F3-06)

  /// While the menu bar's dot is on, there's something to come back to, however long it's been.
  func testAWaitingReplyIsComeBackToAfterFiveMinutes() throws {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let (controller, _) = try makeController(now: { now }, chat: ChatReturnState(lastUsedAt: now))
    visible = big
    let replies = PassthroughSubject<Void, Never>()
    var isShown = true
    let waiting = WaitingReply(moments: replies.eraseToAnyPublisher(), isShown: { isShown })
    controller.hasWaitingReply = { waiting.isWaiting }
    var newChats = 0
    let observer = NotificationCenter.default.addObserver(forName: .newChatRequested, object: nil, queue: nil) { _ in
      MainActor.assumeIsolated { newChats += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    controller.show()
    controller.hide()
    isShown = false
    replies.send()
    now += 3_600
    controller.show()
    XCTAssertEqual(newChats, 0, "Back to the reply the dot promised")
    XCTAssertFalse(waiting.isWaiting)
    controller.hide()
    now += 3_600
    controller.show()
    XCTAssertEqual(newChats, 1, "Read, it's a chat like any other")
    XCTAssertFalse(ChatReturnState(hasWaitingReply: true).isEmpty)
  }

  // MARK: Reading the selection (F3-12)

  /// The small panel can't open over setup, so no other app is asked to copy for it.
  func testNothingIsCapturedDuringSetup() async throws {
    let setup = WelcomeSetup(defaults: scratchDefaults())
    var captures = 0
    let (controller, panel) = try makeController(welcomeSetup: setup, capture: { _ in captures += 1; return .cancelled })
    visible = big
    controller.show()
    setup.replay()
    try await waitUntil("setup's size") { panel.size != chosen }
    let shown = panel.timesShown
    controller.summonSelectionContext()
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(captures, 0)
    XCTAssertEqual(panel.timesShown, shown)
    controller.summonOrSelect()
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(captures, 0)
    XCTAssertEqual(panel.timesShown, shown + 1, "The shortcut that also opens Enigma still does")
  }

  // MARK: The small panel's place (F3-01)

  /// Its lists open above the field only where there's no room below it.
  func testShowingTheSmallPanelSaysWhereItIsNow() throws {
    let (controller, panel) = try makeController()
    visible = big
    controller.presentSelectionContext(nil, cursor: NSPoint(x: 400, y: 40), selection: nil, visible: visible)
    var room: CGFloat?
    let observer = NotificationCenter.default.addObserver(forName: .selectionPanelPlaced, object: nil, queue: nil) { note in
      let below = note.object as? CGFloat
      MainActor.assumeIsolated { room = below }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    controller.hide()
    controller.show()
    XCTAssertEqual(room, panel.window.frame.minY)
  }

  // MARK: The tour (F5-05, F5-07, F3-03, F5-12)

  func testTheToursLayoutMoves() {
    var layout = TourWindowLayout.page
    layout.showPage()
    XCTAssertEqual(layout, .page)
    layout.setPageWidth(900)
    XCTAssertEqual(layout, .pageAndCard(pageWidth: 900))
    layout = .card(pageWidth: 900)
    layout.setPageWidth(1_000)
    XCTAssertEqual(layout, .card(pageWidth: 1_000), "Only the card until the window has grown")
    layout.showPage()
    XCTAssertEqual(layout, .pageAndCard(pageWidth: 1_000))
    XCTAssertEqual([TourWindowLayout.page.pageWidth, layout.pageWidth], [nil, 1_000])
  }

  /// The card is made again for each stop, so going back and forth must not forget that Turn on… was pressed.
  func testTheToursPermissionRows() {
    var granted: Set<MacPermission> = []
    let permissions = MacPermissionState { granted.contains($0) }
    func rows(location: Bool = false) -> [TourPermission.Row] {
      TourPermission.allCases.map { $0.row(permissions, locationIsAllowed: location) }
    }
    XCTAssertEqual(TourPermission.allCases, [.accessibility, .fullDiskAccess, .screenRecording, .location])
    XCTAssertEqual(rows(), [.off, .off, .off, .off])
    for permission in MacPermission.allCases { permissions.hasAsked(permission) }
    XCTAssertEqual(rows(location: true), [.off, .off, .waitsForRestart, .on], "Only Screen Recording needs a restart")
    granted = [.accessibility, .screenRecording]
    permissions.refresh()
    XCTAssertEqual(rows(), [.on, .off, .on, .off])
    XCTAssertTrue(GuidedTour.shared.permissions === GuidedTour.shared.permissions, "The tour keeps it, not its card")
  }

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
