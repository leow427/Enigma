import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// How the shared controls behave wherever they're used, in windows that are never shown: the copy
/// button's check mark, menus, Return's button, the lines beside things, and the welcome's choices.
@MainActor
final class SharedControlsTests: XCTestCase {
  // MARK: The copy button

  func testTheCopyButtonShowsACheckMarkForAMoment() async throws {
    let board = scratchPasteboard()
    let window = host(ChatCopyButton(label: "Copy reply", isEmphasized: false, size: CGSize(width: 24, height: 18)) { ChatCopyPayload(plain: "Hi") }
      .environment(\.enigmaPasteboard, board))
    try await window.element("Copy reply")
    XCTAssertFalse(try glyphShows(EnigmaPalette.paper.accentText, in: window))
    var pressed = ContinuousClock.now
    try await window.press("Copy reply")
    try await waitForUI("the check mark", in: window.view) { window.shows("Copied") && window.find("Copied") != nil }
    XCTAssertNil(window.find("Copy reply"), "VoiceOver reads what it did")
    XCTAssertEqual(board.string(forType: .string), "Hi")
    XCTAssertTrue(try glyphShows(EnigmaPalette.paper.accentText, in: window), "At full strength, though it rests dimmed")

    // Another press starts the moment again.
    try await Task.sleep(for: .seconds(1))
    pressed = .now
    try await window.press("Copied")
    try await waitForUI("the icon to return", in: window.view) { window.shows("Copy reply") && window.find("Copy reply") != nil }
    XCTAssertGreaterThan(pressed.duration(to: .now), .seconds(1.4), "It stays 1.5 seconds from the last press")
    XCTAssertFalse(window.shows("Copied"))
    XCTAssertEqual(ChatCopyButton.confirmationDuration, .seconds(1.5))
  }

  func testTheCopyButtonSaysNothingWhenThereIsNothingToCopy() async throws {
    let board = scratchPasteboard()
    board.clearContents()
    board.setString("Kept", forType: .string)
    let window = host(ChatCopyButton(label: "Copy reply") { ChatCopyPayload(plain: "") }.environment(\.enigmaPasteboard, board))
    try await window.press("Copy reply")
    try await settle(window)
    XCTAssertFalse(window.shows("Copied"))
    XCTAssertEqual(board.string(forType: .string), "Kept")
  }

  /// A reply copied with its shortcut shows the check mark on its button too.
  func testACopyFromTheKeyboardShowsTheCheckMark() async throws {
    let state = ControlsState()
    let window = host(KeyboardCopyHarness(state: state).environment(\.enigmaPasteboard, scratchPasteboard()))
    try await window.element("Copy reply")
    state.count = 1
    try await waitForUI("the check mark", in: window.view) { window.shows("Copied") }
    try await waitForUI("the icon to return", in: window.view) { window.shows("Copy reply") }
  }

  // MARK: Menus

  func testAMenuOpensPicksAndCloses() async throws {
    let state = ControlsState()
    let window = host(MenuHarness(state: state))
    XCTAssertFalse(window.shows("Menu item Two"))
    try await window.press("Speed")
    try await waitForUI("the menu", in: window.view) { window.shows("Menu item Two") }
    XCTAssertEqual(window.value("Speed"), "One")
    // The trigger closes it again.
    try await window.press("Speed")
    try await waitForUI("the menu closed", in: window.view) { !window.shows("Menu item Two") }
    XCTAssertEqual(state.choice, 1)

    try await window.press("Speed")
    try await waitForUI("the menu again", in: window.view) { window.shows("Menu item Two") }
    try await window.press("Two", role: .button)
    try await waitForUI("the choice", in: window.view) { !window.shows("Menu item Two") && window.value("Speed") == "Two" }
    XCTAssertEqual(state.choice, 2)
  }

  func testADisabledMenuStaysClosedAndDisablingClosesIt() async throws {
    let state = ControlsState()
    state.isDisabled = true
    let window = host(MenuHarness(state: state))
    try await window.element("Speed")
    _ = window.find("Speed")?.object.accessibilityPerformPress?()
    try await settle(window)
    XCTAssertFalse(window.shows("Menu item Two"))
    state.isDisabled = false
    try await settle(window)
    try await window.press("Speed")
    try await waitForUI("the menu", in: window.view) { window.shows("Menu item Two") }
    state.isDisabled = true
    try await waitForUI("the menu closed", in: window.view) { !window.shows("Menu item Two") }
  }

  /// A menu's trigger is the one button that holds keyboard focus with the Mac's keyboard navigation
  /// off. It gets it back when its menu closes, and Space and Return then open the menu again.
  func testAClosedMenuHandsFocusToItsTriggerWhichSpaceAndReturnOpen() async throws {
    let state = ControlsState()
    let window = host(MenuHarness(state: state))
    XCTAssertFalse(try window.hasFocusRing(around: "Speed"))
    try await window.press("Speed")
    for (key, name) in [(UInt16(49), " "), (36, "\r")] {
      try await waitForUI("the menu", in: window.view) { window.shows("Menu item Two") }
      XCTAssertFalse(try window.hasFocusRing(around: "Speed"), "Focus belongs to the open list")
      try await window.press("Two", role: .button)
      try await waitForUI("focus back on the trigger", in: window.view) {
        !window.shows("Menu item Two") && (try? window.hasFocusRing(around: "Speed")) == true
      }
      try window.key(key, name)
    }
    try await waitForUI("the menu", in: window.view) { window.shows("Menu item Two") }
    try await window.press("One", role: .button)
    try await waitForUI("focus back once more", in: window.view) { (try? window.hasFocusRing(around: "Speed")) == true }

    // Disabled, it draws no ring and ignores both keys.
    state.isDisabled = true
    try await waitForUI("no ring", in: window.view) { (try? window.hasFocusRing(around: "Speed")) == false }
    try window.key(49, " ")
    try window.key(36, "\r")
    try await settle(window)
    XCTAssertFalse(window.shows("Menu item Two"))
  }

  /// What a shortcut opens it reports closed, however it closes, and hands focus on once.
  func testAMenuOpenedFromOutsideReportsItClosed() async throws {
    let state = ControlsState()
    let window = host(MenuHarness(state: state))
    try await window.element("Outside")
    state.isPresented = true
    try await waitForUI("the menu", in: window.view) { window.shows("Menu item Second") }
    try await window.press("Second", role: .button)
    try await waitForUI("the menu closed", in: window.view) { !window.shows("Menu item Second") && !state.isPresented && state.returns == 1 }
    XCTAssertEqual(state.picked, ["Second"])

    state.isPresented = true
    try await waitForUI("the menu again", in: window.view) { window.shows("Menu item Second") }
    state.isPresented = false
    try await waitForUI("the menu closed from outside", in: window.view) { !window.shows("Menu item Second") && state.returns == 2 }

    state.isPresented = true
    try await waitForUI("the menu once more", in: window.view) { window.shows("Menu item Second") }
    state.isGone = true
    try await waitForUI("the menu gone with its trigger", in: window.view) { !window.shows("Menu item Second") && !state.isPresented }
    XCTAssertEqual(state.returns, 2, "A trigger that's gone takes no focus")
  }

  // MARK: Return's button

  /// Each sheet's Done, and the tour's one button, answers Return as well as a press.
  func testReturnPressesTheButtonThatShowsIt() async throws {
    var advanced = 0, finished = 0
    let change = try WorkspaceChangeSet.empty(in: FileManager.default.temporaryDirectory)
    for (name, view) in [("Help", AnyView(KeyboardShortcutsHelpView())),
                         ("What's new", AnyView(WhatsNewView(version: "1", notes: []))),
                         ("the file review", AnyView(FileChangesReview(changeSet: change, undo: {})))] {
      let window = host(view, size: CGSize(width: 680, height: 660))
      try await window.element("Done")
      XCTAssertTrue(try window.pressReturn(), name)
    }
    for stop in [GuidedTour.Stop.ask, .done] {
      let window = host(GuidedTourCard(tour: GuidedTour(), stop: stop, onAdvance: { advanced += 1 }, onFinish: { finished += 1 })
        .frame(width: 320), size: CGSize(width: 360, height: 680))
      let label = GuidedTourCard.advanceLabel(at: stop)
      try await window.element(label)
      XCTAssertTrue(try window.pressReturn(), label)
      try await window.press(label)
    }
    XCTAssertEqual(advanced, 2, "Next, by Return and by a press")
    XCTAssertEqual(finished, 2, "Start chatting, by Return and by a press")
  }

  /// While the tour carries out a step, its Next is disabled and Return does nothing.
  func testReturnDoesNothingWhileTheButtonIsDisabled() async throws {
    let tour = GuidedTour()
    tour.go(.ask)
    defer { tour.end() }
    var advanced = 0
    let window = host(GuidedTourCard(tour: tour, stop: .ask, onAdvance: { advanced += 1 }, onFinish: {}).frame(width: 320),
                      size: CGSize(width: 360, height: 680))
    try await window.element("Next")
    XCTAssertTrue(try window.pressReturn())
    XCTAssertEqual(advanced, 1)

    if tour.beat == .typing { _ = tour.advance() }
    tour.letTheNextPressCount()
    _ = tour.advance()
    XCTAssertEqual(tour.beat, .playing)
    try await waitForUI("Next to be disabled", in: window.view) { window.isEnabled("Next") == false }
    XCTAssertFalse(try window.pressReturn())
    XCTAssertEqual(advanced, 1)

    tour.stepFinished()
    try await waitForUI("Next again", in: window.view) { window.isEnabled("Next") == true }
    XCTAssertTrue(try window.pressReturn())
    XCTAssertEqual(advanced, 2)
  }

  // MARK: Lines

  /// The sidebar, Settings' pages and the tour's rail each end in a `border` line one pixel wide.
  func testTheLinesBesideThingsAreBorders() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      let sidebar = EnigmaSidebar(rows: [], tourStep: nil, select: { _ in }, delete: { _ in }, newChat: {}, hide: {}, openHelp: {},
                                  openSettings: {}, developerTools: { EmptyView() })
      let settings = SettingsView(settings: fixture.cloud, appearance: fixture.appearance, initialDestination: .about, advisor: fixture.advisor,
                                  chat: fixture.chat, search: fixture.search, updater: fixture.updater)
      let views: [(String, AnyView, CGSize, line: CGFloat, inside: CGFloat)] = [
        ("the sidebar", AnyView(sidebar), CGSize(width: 220, height: 500), 219.75, 217),
        ("Settings", AnyView(settings), SettingsView.windowSize, SettingsView.navigationWidth - 0.25, SettingsView.navigationWidth - 3),
        ("the tour's rail", AnyView(GuidedTourRail()), CGSize(width: 100, height: 500), 0.25, 3),
      ]
      let line = palette.sidebar.mixed(with: palette.border.withOpacity(1), amount: palette.border.opacity)
      for (name, view, size, x, inside) in views {
        let image = try EnigmaSnapshot.render(view.enigmaTheme(appearance), size: size)
        for y in [size.height / 2, size.height - 8] {
          let drawn = try EnigmaSnapshot.pixel(image, at: CGPoint(x: x, y: y))
          XCTAssertTrue(EnigmaSnapshot.matches(drawn, line), "\(name) in \(appearance): \(drawn), not \(line)")
          let beside = try EnigmaSnapshot.pixel(image, at: CGPoint(x: inside, y: y))
          XCTAssertTrue(EnigmaSnapshot.matches(beside, palette.sidebar), "\(name) in \(appearance), beside the line: \(beside)")
        }
      }
    }
  }

  // MARK: The welcome's model choices

  /// Everything the choices are worked out from can change while the welcome is open, and each change
  /// shows at once: this Mac, its speed, the models on it, the person's pick, and the check itself.
  func testTheWelcomesChoicesFollowEverythingTheyDependOn() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, model: nil)
    let mac = ControlsMac(Self.hardware(memory: 32))
    let engine = ControlsEngine()
    let chat = LocalChatViewModel(engine: engine, sessionStore: ChatSessionStore(applicationSupportDirectory: fixture.root))
    let advisor = LocalModelAdvisor(directory: fixture.root, modelsDirectory: fixture.root, defaults: fixture.defaults,
                                    detect: { _ in mac.profile }, measureBandwidth: { 150 })
    await advisor.detectHardware()
    fixture.setup.replay()
    fixture.setup.step = .models
    let window = welcome(fixture, advisor: advisor, chat: chat)
    let names = advisor.manifest.models.map(\.displayName)
    // Each row's label says its role, name and fit, in the order they're listed.
    func shown() -> [String] {
      window.elements().filter { row in row.role == .button && names.contains { row.label.contains($0) } }.map(\.label)
    }
    func expected(_ selected: String? = nil) -> [String] {
      let recommendations = advisor.recommendations(installedModels: chat.installedModels)
      return WelcomeSetup.choices(recommendations, preserving: selected).map { choice in
        LocalModelChoiceRow.accessibilityLabel(for: choice, role: recommendations.roles.first { $0.id == choice.id }?.tag)
      }
    }

    // Nothing until the check is done.
    XCTAssertFalse(fixture.setup.hasCheckedMac)
    XCTAssertEqual(shown(), [])
    try await waitForUI("the choices", in: window.view) { fixture.setup.hasCheckedMac && !shown().isEmpty && shown() == expected() }
    let large = shown()
    let recommendations = advisor.recommendations(installedModels: [])
    let first = try XCTUnwrap(WelcomeSetup.choices(recommendations).first)
    XCTAssertTrue(window.shows("Install model"))
    XCTAssertFalse(try window.pressReturn(), "Return never starts a download")
    XCTAssertTrue(window.isSelected(first.model.displayName))

    // The person's pick, and skipping.
    let second = try XCTUnwrap(WelcomeSetup.choices(recommendations).dropFirst().first)
    try await window.pressRow(second.model.displayName)
    try await waitForUI("the pick", in: window.view) {
      window.isSelected(second.model.displayName) && !window.isSelected(first.model.displayName)
    }
    try await window.pressRow("Skip local models")
    try await waitForUI("skipping", in: window.view) { window.shows("Continue") && !window.isSelected(second.model.displayName) }
    try await window.pressRow(first.model.displayName)
    try await waitForUI("the first again", in: window.view) { window.shows("Install model") && window.isSelected(first.model.displayName) }

    // A model that arrives, then the one in use.
    let file = URL(fileURLWithPath: "/tmp/enigma-controls-fixture.gguf")
    let installed = LocalModel(id: first.id, displayName: first.model.displayName, fileURL: file, catalogDescriptor: first.model,
      visionConfiguration: LocalVisionConfiguration(projectorURL: file, serverExecutableURL: URL(fileURLWithPath: "/bin/echo"),
        contextWindow: first.model.recommendedContextSize, packageRevision: first.model.packageRevision))
    await engine.set([installed], selected: nil)
    await chat.refreshInstalledModel()
    try await waitForUI("Use this model", in: window.view) { window.shows("Use this model") }
    await engine.set([installed], selected: installed)
    await chat.refreshInstalledModel()
    try await waitForUI("Continue", in: window.view) { window.shows("Continue") }
    await engine.set([], selected: nil)
    await chat.refreshInstalledModel()
    try await waitForUI("Install model again", in: window.view) { window.shows("Install model") }

    // A measured speed, far below the estimate, gives the models other roles.
    XCTAssertTrue(advisor.measurements.isEmpty)
    advisor.record(LocalBenchmarkMetrics(timeToFirstToken: 0.3, generationTokensPerSecond: 2, promptTokensPerSecond: 900,
      peakMemoryBytes: 1 << 32, promptTokenCount: 256, generatedTokenCount: 64, modelLoadSeconds: 1), model: installed, prediction: nil)
    XCTAssertEqual(advisor.measurements.count, 1)
    try await waitForUI("the measured speed", in: window.view) { shown() == expected(first.id) && shown() != large }

    // A smaller Mac, then one with no room at all.
    mac.profile = Self.hardware(memory: 8)
    await advisor.detectHardware()
    try await waitForUI("the smaller Mac's choices", in: window.view) { shown() == expected(first.id) && shown() != large }
    mac.profile = Self.hardware(memory: 32, disk: 1)
    await advisor.detectHardware()
    try await waitForUI("no choices", in: window.view) { shown().isEmpty && window.reads("No supported model fits") }

    // Replayed, it checks this Mac again before it offers anything.
    mac.profile = Self.hardware(memory: 32)
    await advisor.detectHardware()
    try await waitForUI("the choices back", in: window.view) { !shown().isEmpty }
    fixture.setup.replay()
    XCTAssertFalse(fixture.setup.hasCheckedMac)
    try await waitForUI("the welcome's first page", in: window.view) { shown().isEmpty }
    fixture.setup.step = .models
    try await waitForUI("the choices after it", in: window.view) { fixture.setup.hasCheckedMac && !shown().isEmpty }
  }

  /// The welcome notices an account that connects while it's open.
  func testTheWelcomeFollowsASignIn() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, model: nil)
    let advisor = LocalModelAdvisor(directory: fixture.root, modelsDirectory: fixture.root, defaults: fixture.defaults,
                                    detect: { _ in Self.hardware(memory: 32) })
    fixture.setup.replay()
    fixture.setup.step = .walkthrough
    let window = welcome(fixture, advisor: advisor, chat: fixture.chat)
    let line = "No model is ready yet. Connect Cloud or install a model in Settings before sending your first message."
    try await waitForUI("the line about models", in: window.view) { window.shows(line) }
    fixture.cloud.preferredProvider = .anthropic
    fixture.cloud.preferredModelID = "claude-sonnet-4-6"
    try await settle(window)
    XCTAssertTrue(window.shows(line), "Choosing a provider isn't connecting to it")
    try fixture.cloud.saveAPIKey("key", for: .anthropic)
    try await waitForUI("the line to go", in: window.view) { !window.shows(line) }
  }

  // MARK: Helpers

  nonisolated private static func hardware(memory: Int64, disk: Int64 = 212) -> LocalHardwareProfile {
    let gib = LocalHardwareProfile.gib
    return LocalHardwareProfile(physicalMemory: memory * gib, isAppleSilicon: true, hasMetal: true, hasUnifiedMemory: true,
      chip: "Apple M3 Pro", device: "MacBook Pro", cpuCount: 12, performanceCPUCount: 6, availableDiskBytes: disk * gib,
      metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 * gib, lowPowerMode: false)
  }

  /// `content` in Paper, still, with the test markers, in a window nobody sees.
  private func host(_ content: some View, size: CGSize = CGSize(width: 420, height: 320)) -> UnshownWindow {
    let window = UnshownWindow(AnyView(content
      .frame(width: size.width, height: size.height)
      .background(EnigmaPalette.paper.background.color)
      .enigmaMenuHost()
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .enigmaTestReduceMotion(true)
      .transaction { $0.disablesAnimations = true }
      .enigmaTheme(.paper)), size: size, test: self)
    window.window.colorSpace = .sRGB
    return window
  }

  private func welcome(_ fixture: EnigmaMainWindowTests.Fixture, advisor: LocalModelAdvisor, chat: LocalChatViewModel) -> UnshownWindow {
    let character = EnigmaCharacterController(seed: 4)
    return host(WelcomeSetupView(setup: fixture.setup, character: character, advisor: advisor, chat: chat, cloud: fixture.cloud)
      .enigmaCharacterStage(character), size: CGSize(width: 1000, height: 1000))
  }

  /// Long enough for a change that shouldn't come to have come.
  private func settle(_ window: UnshownWindow) async throws {
    for _ in 0..<10 {
      try await Task.sleep(for: .milliseconds(20))
      window.view.layoutSubtreeIfNeeded()
    }
  }

  /// Whether any pixel is `color`, as one is where a glyph is drawn at full strength.
  private func glyphShows(_ color: EnigmaColor, in window: UnshownWindow) throws -> Bool {
    let image = try EnigmaSnapshot.capture(window.view), size = window.view.bounds.size
    for x in stride(from: size.width / 2 - 15, to: size.width / 2 + 15, by: 0.5) {
      for y in stride(from: size.height / 2 - 12, to: size.height / 2 + 12, by: 0.5)
      where EnigmaSnapshot.matches(try EnigmaSnapshot.pixel(image, at: CGPoint(x: x, y: y)), color) { return true }
    }
    return false
  }

  private func scratchPasteboard() -> NSPasteboard {
    let name = NSPasteboard.Name("com.enigma.tests.controls-\(UUID().uuidString)")
    addTeardownBlock { NSPasteboard(name: name).releaseGlobally() }
    return NSPasteboard(name: name)
  }
}

extension UnshownWindow {
  /// Whether some text on screen holds `text`.
  fileprivate func reads(_ text: String) -> Bool { elements().contains { $0.label.contains(text) || $0.value.contains(text) } }

  /// The button for the row called `title`, whose label can say more.
  private func row(_ title: String) -> Element? { elements().first { $0.role == .button && $0.label.contains(title) } }

  fileprivate func isSelected(_ title: String) -> Bool { row(title)?.object.isAccessibilitySelected?() == true }

  fileprivate func pressRow(_ title: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    try? await waitForUI(title, in: view, timeout: .seconds(3)) { row(title) != nil }
    guard let row = row(title) else { return XCTFail("No \(title)", file: file, line: line) }
    XCTAssertEqual(row.object.accessibilityPerformPress?(), true, title, file: file, line: line)
  }

  /// A key press as AppKit hands it to whatever has focus.
  fileprivate func key(_ code: UInt16, _ characters: String) throws {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
    }
  }

  /// Whether Paper's `accent` ring is drawn just outside the control marked `name`.
  fileprivate func hasFocusRing(around name: String) throws -> Bool {
    let marker = try XCTUnwrap(EnigmaMainWindowTests.Host.marker(name, in: view), "No \(name)")
    let frame = marker.convert(marker.bounds, to: view)
    let image = try EnigmaSnapshot.capture(view)
    return EnigmaSnapshot.matches(try EnigmaSnapshot.pixel(image, at: CGPoint(x: frame.minX - 2, y: frame.midY)), EnigmaPalette.paper.accent)
  }

  /// Return, as AppKit offers it to the window's default button. False when none takes it.
  fileprivate func pressReturn() throws -> Bool {
    window.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
  }
}

extension WorkspaceChangeSet {
  fileprivate static func empty(in folder: URL) throws -> WorkspaceChangeSet {
    WorkspaceChangeSet(id: UUID(), selection: WorkspaceSelection(attachments: [try .select(folder)]), changes: [])
  }
}

/// What a harness shows, changed by the test while it's on screen, and what it reports.
@MainActor
private final class ControlsState: ObservableObject {
  @Published var count = 0
  @Published var choice = 1
  @Published var isDisabled = false
  @Published var isPresented = false
  @Published var isGone = false
  var picked: [String] = []
  var returns = 0
}

private struct KeyboardCopyHarness: View {
  @ObservedObject var state: ControlsState

  var body: some View {
    ChatCopyButton(label: "Copy reply", keyboardCopies: state.count) { ChatCopyPayload(plain: "Hi") }
  }
}

private struct MenuHarness: View {
  @ObservedObject var state: ControlsState

  var body: some View {
    VStack {
      EnigmaMenu("Speed", selection: $state.choice, options: [EnigmaOption(1, "One"), EnigmaOption(2, "Two")])
        .disabled(state.isDisabled)
      if !state.isGone {
        EnigmaMenu("Outside", sections: [EnigmaMenuSection(items: ["First", "Second"].map { title in
          EnigmaMenuItem(id: title, title: title) { state.picked.append(title) }
        })], isPresented: $state.isPresented, returnFocus: { state.returns += 1 }) { Text("Outside") }
      }
    }
  }
}

/// This Mac, which a test swaps for another.
private final class ControlsMac: @unchecked Sendable {
  private let lock = NSLock()
  private var current: LocalHardwareProfile
  init(_ profile: LocalHardwareProfile) { current = profile }
  var profile: LocalHardwareProfile {
    get { lock.withLock { current } }
    set { lock.withLock { current = newValue } }
  }
}

/// The models on this Mac, which a test changes.
private actor ControlsEngine: ScriptedLocalEngine {
  private var models: [LocalModel] = []
  private var selected: LocalModel?

  func set(_ models: [LocalModel], selected: LocalModel?) {
    self.models = models
    self.selected = selected
  }
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { selected }
  func installedModels() async -> [LocalModel] { models }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.invalidModelFile
  }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}
