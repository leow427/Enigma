import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Settings with no accounts, keys or saved choices, for views a test builds.
extension CloudSettingsModel {
  static func offline(defaults: UserDefaults) -> CloudSettingsModel {
    let credentials = ScreenTestCredentialStore()
    let cache = FileManager.default.temporaryDirectory.appending(path: "ModelCache-\(UUID())")
    return CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: cache),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false })
  }
}

extension WebSearchSettings {
  static func offline(defaults: UserDefaults) -> WebSearchSettings {
    WebSearchSettings(credentials: FixedCredentials(key: nil), defaults: defaults)
  }
}

/// Whether a window is where it should be, within a point: AppKit puts a window on whole points,
/// while a frame centered on the display can land on a half.
func isClose(_ frame: NSRect, _ expected: NSRect) -> Bool {
  abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1
    && abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1
}

/// Wait for the asynchronous SwiftUI/AppKit handoff, without assuming a render
/// finishes in a fixed number of milliseconds. A missing state fails at the caller.
@MainActor
func waitForUI(_ description: @autoclosure () -> String, in view: NSView? = nil,
               timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line,
               until condition: () -> Bool) async throws {
  let deadline = ContinuousClock.now.advanced(by: timeout)
  repeat {
    await Task.yield()
    view?.layoutSubtreeIfNeeded()
    view?.window?.displayIfNeeded()
    if condition() { return }
    try await Task.sleep(for: .milliseconds(10))
  } while ContinuousClock.now < deadline
  _ = try XCTUnwrap(condition() ? true : nil, "Timed out waiting for \(description())", file: file, line: line)
}

/// Waits until an open Enigma menu has taken keyboard focus. The list asks
/// for focus as it appears, which can land a run-loop turn or more after its
/// rows are on screen; keys sent before then go to the trigger instead. Once
/// it has focus, the window's first responder moves from the trigger's (or
/// the field's) responder to `hostingView`, which draws the list.
@MainActor
func waitForOpenMenuToTakeFocus(in hostingView: NSView, file: StaticString = #filePath,
                                line: UInt = #line) async throws {
  let window = hostingView.window
  try await waitForUI("the open menu to take keyboard focus (key window: \(window?.isKeyWindow == true), "
                      + "app active: \(NSApp.isActive), first responder: \(String(describing: window?.firstResponder)), "
                      + "app's key window: \(String(describing: NSApp.keyWindow)))",
                      in: hostingView, file: file, line: line) {
    hostingView.window?.firstResponder === hostingView
  }
}

/// A key press in `window`, with the time it happens unless the test gives one. The test sends it.
@MainActor
func keyEvent(_ characters: String, code: UInt16, type: NSEvent.EventType = .keyDown, modifiers: NSEvent.ModifierFlags = [],
              at time: TimeInterval = ProcessInfo.processInfo.systemUptime, in window: NSWindow?,
              file: StaticString = #filePath, line: UInt = #line) throws -> NSEvent {
  try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: time,
    windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
    isARepeat: false, keyCode: code), file: file, line: line)
}

@MainActor
func returnKey(modifiers: NSEvent.ModifierFlags = [], at time: TimeInterval = ProcessInfo.processInfo.systemUptime,
               in window: NSWindow?, file: StaticString = #filePath, line: UInt = #line) throws -> NSEvent {
  try keyEvent("\r", code: 36, modifiers: modifiers, at: time, in: window, file: file, line: line)
}

/// Waits for something that no view shows; for a view, `waitForUI` lays it out as well.
@MainActor
func waitUntil(_ description: @autoclosure () -> String = "the condition", timeout: Duration = .seconds(10),
               file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async throws {
  let deadline = ContinuousClock.now + timeout
  while !condition() {
    guard ContinuousClock.now < deadline else { return XCTFail("Timed out waiting for \(description())", file: file, line: line) }
    try await Task.sleep(for: .milliseconds(5))
  }
}

/// A panel that can be key even while another app is active, which happens on
/// CI runners mid-run: a plain window then can't be key, and an open menu
/// can't take keyboard focus.
final class KeyableTestPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

/// One view in a key window, with the test markers and the Paper palette.
@MainActor
final class CardHost {
  let view: NSView
  let window: NSWindow

  /// Without `menuHost`, what the view shows has to work with no Enigma menus around it.
  init<Content: View>(_ content: Content, size: CGSize = CGSize(width: 560, height: 560), menuHost: Bool = true,
                      pasteboard: NSPasteboard? = nil, test: XCTestCase) {
    let marker: @MainActor @Sendable (String) -> AnyView = { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }
    let framed = content
      .padding(20)
      .frame(width: size.width, height: size.height, alignment: .top)
    view = NSHostingView(rootView: (menuHost ? AnyView(framed.enigmaMenuHost()) : AnyView(framed))
      .environment(\.enigmaTestMarker, marker)
      .environment(\.enigmaPasteboard, pasteboard ?? .general)
      .enigmaTheme(.paper)
      .transaction { $0.disablesAnimations = true })
    window = KeyableTestPanel(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    window.makeKey()
    view.layoutSubtreeIfNeeded()
    test.addTeardownBlock { @MainActor [window] in
      window.orderOut(nil)
      window.contentView = nil
    }
  }

  func shows(_ name: String) -> Bool { EnigmaMainWindowTests.Host.marker(name, in: view) != nil }
}

/// `content` with the test markers in an offscreen window that's never ordered front, so no test takes the screen.
@MainActor
func offscreenHost<Content: View>(_ content: Content, size: CGSize, test: XCTestCase) -> NSView {
  let hosting = NSHostingView(rootView: content.frame(width: size.width)
    .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }))
  let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.borderless],
                        backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = hosting
  hosting.frame = CGRect(origin: .zero, size: size)
  hosting.layoutSubtreeIfNeeded()
  test.addTeardownBlock { @MainActor in window.close() }
  return hosting
}

extension GuidedTour {
  /// Moves the tour's clock past the quarter second in which it ignores a second press.
  func letTheNextPressCount() {
    let before = now
    now = { before().addingTimeInterval(0.3) }
  }
}

/// Whether a click on test control `name` would reach it rather than a view
/// drawn over it, such as the composer while the chat list scrolls to its end.
@MainActor
func testControlIsUncovered(_ name: String, in view: NSView) -> Bool {
  guard let marker = EnigmaMainWindowTests.Host.marker(name, in: view) else { return false }
  let center = marker.convert(NSPoint(x: marker.bounds.midX, y: marker.bounds.midY), to: view.superview)
  guard let hit = view.hitTest(center) else { return false }
  return marker.isDescendant(of: hit)
}

/// Waits until test control `name` is uncovered and has stayed in one place, such as after the
/// chat list scrolls to its end. A click aimed at a moving control can land on the reply's
/// selectable text instead, which then waits for the mouse button's release and hangs the test.
@MainActor
func waitForControlToSettle(_ name: String, in view: NSView,
                            file: StaticString = #filePath, line: UInt = #line) async throws {
  // As `clickTestControl` does, so the click itself moves nothing.
  view.window?.makeKeyAndOrderFront(nil)
  var last: NSRect?
  var since = ContinuousClock.now
  try await waitForUI("\(name) uncovered and still", in: view, timeout: .seconds(10), file: file, line: line) {
    let frame = EnigmaMainWindowTests.Host.marker(name, in: view).map { $0.convert($0.bounds, to: nil) }
    if frame == nil || frame != last || !testControlIsUncovered(name, in: view) { since = .now }
    last = frame
    return ContinuousClock.now - since >= .milliseconds(300)
  }
}

@MainActor
func composerEditor(in view: NSView) -> SlashCommandTextView? {
  if let editor = view as? SlashCommandTextView { return editor }
  return view.subviews.lazy.compactMap { composerEditor(in: $0) }.first
}

@MainActor
func composerAcceptsClicks(in view: NSView) -> Bool {
  guard let editor = composerEditor(in: view), !editor.visibleRect.isEmpty,
        !editor.isHiddenOrHasHiddenAncestor else { return false }
  // hitTest expects superview coordinates, including for a flipped hosting view.
  let point = editor.convert(NSPoint(x: editor.visibleRect.midX, y: editor.visibleRect.midY), to: view.superview)
  guard let hit = view.hitTest(point) else { return false }
  return hit === editor || hit.isDescendant(of: editor)
}

/// `marker`'s frame in `view` measured from the top-left, as the window's
/// SwiftUI layout and `EnigmaSnapshot.capture` measure it.
@MainActor
func frameFromTop(of marker: NSView, in view: NSView) -> CGRect {
  let frame = view.convert(marker.bounds, from: marker)
  guard !view.isFlipped else { return frame }
  return CGRect(x: frame.minX, y: view.bounds.height - frame.maxY, width: frame.width, height: frame.height)
}

/// Holds the window's character pressed at `point`, from the top-left of the
/// window's root view, as if someone had dragged it there, so it sits over
/// whatever is drawn there until the drag ends.
@MainActor
func holdCharacter(_ character: EnigmaCharacterController, at point: CGPoint, in view: NSView,
                   file: StaticString = #filePath, line: UInt = #line) async throws {
  try await waitForUI("the character drawn", in: view, file: file, line: line) { character.isPresent }
  character.recordFrames(true)
  defer { character.recordFrames(false) }
  character.beginDrag(at: character.model.position)
  character.moveDrag(to: point)
  // Drawn there, with its hit area, by the stage.
  try await waitForUI("the character drawn at \(point)", in: view, file: file, line: line) {
    character.recordedFrames?.last.map { $0.present && $0.position == point } == true
  }
}

/// How many of the two points beside the character's hole at `center` show
/// its body in a capture, in the body's color or the error state's. Points
/// outside the capture show nothing.
func characterBodyPixels(_ image: NSBitmapImageRep, around center: CGPoint, bodyRadius: CGFloat) throws -> Int {
  let bounds = CGRect(origin: .zero, size: image.size)
  return try [-1.0, 1.0].count { side in
    let point = CGPoint(x: center.x + side * bodyRadius * 0.6, y: center.y)
    guard bounds.insetBy(dx: 0.5, dy: 0.5).contains(point) else { return false }
    let color = try EnigmaSnapshot.pixel(image, at: point)
    return EnigmaSnapshot.matches(color, EnigmaPalette.paper.characterBody)
      || EnigmaSnapshot.matches(color, EnigmaPalette.paper.warning)
  }
}

extension View {
  /// Sets Reduce Motion for this view, whatever the Mac's setting. GitHub's
  /// macOS runners turn it on, which makes the character move instantly and rest.
  func enigmaTestReduceMotion(_ isOn: Bool) -> some View {
    environment(\._accessibilityReduceMotion, isOn)
  }
}

struct TestControlMarker: NSViewRepresentable {
  let name: String

  func makeNSView(context: Context) -> Marker { Marker() }
  func updateNSView(_ view: Marker, context: Context) {
    view.identifier = NSUserInterfaceItemIdentifier(name)
    view.isEnabled = context.environment.isEnabled
  }

  final class Marker: NSView {
    /// The control's SwiftUI enabled state, for markers inside `.disabled(_:)`.
    var isEnabled = true
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
  }
}

@MainActor
func clickTestControl(_ name: String, in view: NSView, below distance: CGFloat? = nil,
                      file: StaticString = #filePath, line: UInt = #line) async throws {
  func marker(in node: NSView) -> TestControlMarker.Marker? {
    if let marker = node as? TestControlMarker.Marker, marker.identifier?.rawValue == name { return marker }
    return node.subviews.lazy.compactMap { marker(in: $0) }.first
  }
  let window = try XCTUnwrap(view.window, file: file, line: line)
  // Synthetic clicks do not activate a window as physical clicks do.
  window.makeKeyAndOrderFront(nil)
  try await waitForUI("visible control \(name) in the key window", in: view, file: file, line: line) {
    guard let marker = marker(in: view) else { return false }
    return window.isKeyWindow && marker.window === window && !marker.isHiddenOrHasHiddenAncestor
      && marker.visibleRect.width > 1 && marker.visibleRect.height > 1
  }
  let target = try XCTUnwrap(marker(in: view), file: file, line: line)
  var location = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
  if let distance { location.y -= target.bounds.height / 2 + distance }
  let point = view.convert(location, from: nil)
  _ = try XCTUnwrap(view.hitTest(view.convert(point, to: view.superview)), "Control must be hittable", file: file, line: line)
  for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
    let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location,
      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
    window.sendEvent(event)
  }
}

/// The test bundle's principal class. Some tests deliberately activate the host
/// (Settings uses NSApp.activate); in a background run, focus then returns to the
/// app the developer was using so a local run does not hold the keyboard.
@MainActor @objc(TestFocusObserver)
final class TestFocusObserver: NSObject, @preconcurrency XCTestObservation {
  private var developerApp: NSRunningApplication?

  override init() {
    super.init()
    // `scripts/check.sh --fast` runs the bundle with no app around it, so nothing has made NSApp yet.
    if NSApp == nil { NSApplication.shared.setActivationPolicy(.prohibited) }
    rememberDeveloperApp()
    XCTestObservationCenter.shared.addTestObserver(self)
    StaleSettingsProbe.start()
  }

  func testCaseWillStart(_ testCase: XCTestCase) {
    StaleSettingsProbe.lock.withLock { StaleSettingsProbe.test = testCase.name }
    rememberDeveloperApp()
    if ApplicationDelegate.runsTestsWithoutWindows { _ = WindowGuard(testCase) }
  }

  func testCaseDidFinish(_ testCase: XCTestCase) {
    guard ApplicationDelegate.runsTestsInBackground, NSApp.isActive, let developerApp, !developerApp.isTerminated else { return }
    NSApp.yieldActivation(to: developerApp)
    developerApp.activate()
  }

  func testBundleDidFinish(_ testBundle: Bundle) { try? FileManager.default.removeItem(at: scratchRoot) }

  private func rememberDeveloperApp() {
    guard let frontmost = NSWorkspace.shared.frontmostApplication,
          frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
    developerApp = frontmost
  }
}

/// Fails a test that shows a window in the EnigmaHeadless plan, whose runs must leave the
/// developer's screen and typing alone. Such a test belongs in that plan's `skippedTests`.
/// It can miss a window that never becomes key and goes before the run loop turns.
@MainActor
private final class WindowGuard {
  /// Already up, such as a window an earlier test failed for and left.
  private let earlier = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
  private var shown: String?
  private var observers: [any NSObjectProtocol] = []

  init(_ testCase: XCTestCase) {
    observers = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification].map {
      NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { [weak self] _ in
        MainActor.assumeIsolated { self?.look() }
      }
    }
    testCase.addTeardownBlock { @MainActor [self] in
      look()
      observers.forEach(NotificationCenter.default.removeObserver)
      if let shown { XCTFail("Showed a window (\(shown)). Add this test to skippedTests in EnigmaHeadless.xctestplan.") }
    }
  }

  private func look() {
    guard shown == nil else { return }
    shown = NSApp.windows.first { $0.isVisible && !earlier.contains(ObjectIdentifier($0)) }.map { "\(type(of: $0))" }
  }
}

/// The chat's message and reply views for `messages`, laid out as the window
/// lays them out, without the scrolling list around them.
struct TranscriptPreview: View {
  let messages: [ChatMessage]
  var spacing: CGFloat = 20
  /// Shows each reply's activity and sources open.
  var expandsActivity = false

  var body: some View {
    let transcript = ConversationTranscript(messages: messages, activity: nil, isResponding: false)
    VStack(alignment: .leading, spacing: spacing) {
      ForEach(transcript.rows) { row in
        switch row {
        case .message(let message): EnigmaUserMessage(message: message)
        case .reply(let reply): EnigmaReplyView(reply: reply, expandedActivity: expandsActivity ? .constant(true) : nil)
        case .summaryMarker: EnigmaFootnote(text: ConversationTranscript.summaryMarkerText)
        }
      }
    }
  }
}

extension XCTestCase {
  /// The settings the app's own views read (their `@AppStorage` names this store), empty now and
  /// again after the test. Skips when the host isn't isolated, where they are the developer's own.
  func emptyAppDefaults() throws -> UserDefaults {
    try XCTSkipUnless(TestHost.isIsolated, "Clears the app's settings, so it needs an isolated test host.")
    let defaults = EnigmaStorage.defaults
    guard defaults !== UserDefaults.standard else { throw XCTSkip("The test host has no settings of its own.") }
    defaults.removePersistentDomain(forName: EnigmaStorage.testSuite)
    addTeardownBlock { EnigmaStorage.defaults.removePersistentDomain(forName: EnigmaStorage.testSuite) }
    return defaults
  }
}

extension TestHost {
  /// For a live test on the developer's own models or accounts: an isolated host has none.
  static func requireRealData() throws {
    try XCTSkipIf(isIsolated, "Also set TEST_RUNNER_ENIGMA_LIVE_TESTS=1, so the test can use this Mac's own models and accounts.")
  }

  /// Whether `folder` is `repository` or inside it, after resolving symbolic links (such
  /// as /tmp → /private/tmp) through the nearest folder that exists. APFS ignores case.
  static func isInside(_ folder: URL, _ repository: URL) -> Bool {
    func canonical(_ url: URL) -> String {
      var existing = url.standardizedFileURL, rest: [String] = []
      while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
        rest.insert(existing.lastPathComponent, at: 0)
        existing.deleteLastPathComponent()
      }
      let resolved = realpath(existing.path, nil).map { path in defer { free(path) }; return String(cString: path) } ?? existing.path
      return ([resolved] + rest).joined(separator: "/").replacingOccurrences(of: "//", with: "/").lowercased()
    }
    let folder = canonical(folder), repository = canonical(repository)
    return folder == repository || folder.hasPrefix(repository + "/")
  }
}

extension ToolPermissionCoordinator {
  /// Answers whatever card is open, as a click on it does.
  func answer(_ answer: ToolPermissionAnswer) {
    if let pending { self.answer(answer, to: pending.id) }
  }
}

extension FileModeCoordinator {
  /// Answers whatever question is open, as a click on its card does.
  func answerConfirmation(_ approved: Bool) {
    if let question { answerConfirmation(approved, to: question.id) }
  }
}

extension MessagesCoordinator {
  /// Answers whatever send card is open, as a click on it does.
  func answer(_ approved: Bool) {
    if let pendingSend { answer(approved, to: pendingSend.id) }
  }
}

extension EnigmaMenuPresenter {
  /// Escape in `window`, when a menu is open there.
  static func dismissOpenMenu(in window: NSWindow) -> Bool {
    let menu = open(in: window)
    menu?.escape()
    return menu != nil
  }
}

extension EnigmaEscapeDismissal {
  /// Escape in `window`, when something it closes is open there.
  static func dismiss(in window: NSWindow) -> Bool {
    let item = latest(in: window)
    item?.escape()
    return item != nil
  }
}

extension ConversationTranscript.Reply {
  /// A written reply, for the tests that draw one by itself.
  init(id: UUID, message: ChatMessage, activity: AssistantActivity?, isLatest: Bool, isInProgress: Bool, regeneratesFrom: UUID? = nil) {
    self.init(id: id, stage: isInProgress ? .streaming(message, activity) : .finished(message, activity), isLatest: isLatest,
              regeneratesFrom: regeneratesFrom)
  }
}
