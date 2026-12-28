import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// States of the window, the composer and Escape that used to be possible by mistake, in windows that
/// are never shown.
@MainActor
final class ShellStateTests: XCTestCase {
  // MARK: Keyboard focus (F4-08)

  private final class Field: ObservableObject {
    @Published var text = ""
    @Published var isFocused = false
  }

  private struct FieldView: View {
    @ObservedObject var field: Field
    var body: some View {
      SlashCommandComposer(text: $field.text, isFocused: $field.isFocused, isEnabled: true, availableCommands: []) { field.text = "" }
        .frame(width: 400, height: 80)
    }
  }

  /// A click gives the field focus a moment before the app hears of it. An update in between, as a
  /// streaming reply makes many of, must not take it away.
  func testAnUpdateRightAfterAClickLeavesTheFieldFocused() async throws {
    let field = Field()
    let window = UnshownWindow(AnyView(FieldView(field: field)), size: CGSize(width: 400, height: 80), test: self)
    let editor = try XCTUnwrap(composerEditor(in: window.view))
    window.window.makeFirstResponder(editor)
    XCTAssertFalse(field.isFocused, "Not reported yet")
    editor.submit = nil
    field.objectWillChange.send()
    window.view.needsLayout = true
    window.view.layoutSubtreeIfNeeded()
    XCTAssertNotNil(editor.submit, "The update ran")
    try await waitForUI("the report", in: window.view) { field.isFocused }
    XCTAssertTrue(window.window.firstResponder === editor)

    field.isFocused = false
    try await waitForUI("let go when the app asks", in: window.view) { window.window.firstResponder !== editor }
  }

  /// Setup closed as soon as it opened: the field gives up the keyboard for it a moment later, and saying so
  /// must not undo that it was given back since.
  func testClosingSetupRightAwayGivesTheFieldTheKeyboardBack() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let shell = try await makeShell(fixture)
    let editor = try XCTUnwrap(composerEditor(in: shell.view))
    shell.window.makeFirstResponder(editor)
    try await letItSettle(shell)
    fixture.setup.replay()
    try await waitForUI("setup to hold the field", in: shell.view) { !editor.isEditable }
    fixture.setup.finish(takeTour: false)
    try await waitForUI("the keyboard back in the field", in: shell.view) {
      editor.isEditable && shell.window.firstResponder === editor
    }
    try await letItSettle(shell)
    XCTAssertTrue(shell.window.firstResponder === editor)
  }

  // MARK: Escape (F4-07)

  private func escape(in window: NSWindow) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                   context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
  }

  /// Escape belongs to an input method while it is composing: it cancels what it composes, and closes nothing.
  func testEscapeWhileComposingGoesToTheInputMethod() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
    let controller = SpotlightPanelController(contentView: editor, reduceMotion: { true })
    let panel = try XCTUnwrap(editor.window)
    let dismissal = EnigmaEscapeDismissal()
    var closed = 0
    dismissal.window = panel
    dismissal.open(isQuestion: true) { closed += 1 }
    panel.makeFirstResponder(editor)
    editor.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    XCTAssertTrue(editor.hasMarkedText())
    XCTAssertFalse(panel.performKeyEquivalent(with: try escape(in: panel)), "Left for the input method")
    XCTAssertEqual(closed, 0)
    XCTAssertNil(controller.hiddenAt)

    editor.unmarkText()
    XCTAssertTrue(panel.performKeyEquivalent(with: try escape(in: panel)))
    XCTAssertEqual(closed, 1, "With nothing composed it closes what is open")
  }

  /// Something reopened before it had faded away still answers Escape, rather than the window hiding.
  func testReopenedDetailsStillTakeEscape() async throws {
    let details = Field()
    struct Details: View {
      @ObservedObject var field: Field
      var body: some View {
        ZStack {
          if field.isFocused {
            Text("Details").enigmaDismissesOnEscape(isOpen: { field.isFocused }) { field.isFocused = false }.transition(.opacity)
          }
        }
        .frame(width: 100, height: 40)
        .animation(.linear(duration: 0.3), value: field.isFocused)
      }
    }
    let window = UnshownWindow(AnyView(Details(field: details)), size: CGSize(width: 100, height: 40), test: self)
    details.isFocused = true
    try await waitForUI("the details", in: window.view) { window.find("Details") != nil || !window.elements().isEmpty }
    try await Task.sleep(for: .milliseconds(100))
    window.view.layoutSubtreeIfNeeded()
    XCTAssertTrue(EnigmaEscapeDismissal.dismiss(in: window.window))
    window.view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(30))
    details.isFocused = true
    window.view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(30))
    XCTAssertTrue(EnigmaEscapeDismissal.dismiss(in: window.window))
    XCTAssertFalse(details.isFocused)
  }

  // MARK: What holds the composer (F4-12)

  /// While a picture is read, Attach does nothing, so it doesn't look as if it would.
  func testAttachWaitsWhileAPictureIsRead() async throws {
    let ocr = HeldOCR()
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, ocr: ocr)
    let shell = try await makeShell(fixture)
    XCTAssertEqual(shell.isEnabled("Attach files"), true)
    let png = try ScreenCaptureTests.png()
    let reading = Task { await fixture.screen.attach(imageData: png) }
    try await waitForUI("the read", in: shell.view) { fixture.screen.isReading && fixture.screen.attachment != nil }
    try await letItSettle(shell)
    XCTAssertEqual(shell.isEnabled("Attach files"), false)
    ocr.release()
    await reading.value
    try await waitForUI("Attach again", in: shell.view) { shell.isEnabled("Attach files") == true }
  }

  /// The first hold that applies is the one that counts, and only a running reply, a picture being read and a model at work leave the window's field open.
  func testTheFirstHoldCounts() {
    let all: [ComposerHold] = [.welcome, .capturing, .reading, .picking, .modelAtWork, .asking, .working]
    func hold(from first: Int, onlyFirst: Bool) -> ComposerHold? {
      func on(_ index: Int) -> Bool { onlyFirst ? index == first : index >= first }
      return ComposerHold(isWelcomeOpen: on(0), isCapturing: on(1), isReading: on(2), isPicking: on(3),
                          isModelAtWork: on(4), isAsking: on(5), isWorking: on(6))
    }
    for (index, expected) in all.enumerated() {
      XCTAssertEqual(hold(from: index, onlyFirst: true), expected)
      XCTAssertEqual(hold(from: index, onlyFirst: false), expected)
      XCTAssertEqual(expected.allowsTyping, [.working, .reading, .modelAtWork].contains(expected))
    }
    XCTAssertNil(hold(from: 7, onlyFirst: true))
  }

  // MARK: Questions about the draft (F3-25)

  func testAQuestionIsWithdrawnOnlyWithItsDraft() {
    let asked = DraftQuestionContext(question: .messages(.openAI), draft: "who texted me?", chat: UUID(), isBusy: false)
    var next = asked
    XCTAssertFalse(next.withdraws(after: asked))
    next.draft = "another"
    XCTAssertTrue(next.withdraws(after: asked))
    next = asked
    next.chat = UUID()
    XCTAssertTrue(next.withdraws(after: asked))
    next = asked
    next.isBusy = true
    XCTAssertTrue(next.withdraws(after: asked))
    XCTAssertFalse(next.withdraws(after: next), "Only as it becomes busy")
    // A question that arrives with its draft is about that one.
    var before = asked
    before.question = nil
    before.draft = ""
    XCTAssertFalse(asked.withdraws(after: before))
  }

  /// One question at a time is asked about the draft: pressing Use Codex takes the place of the one open.
  func testUseCodexReplacesTheQuestionAboutMessages() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    fixture.start.mode = .cloud
    fixture.cloud.preferredProvider = .gemini
    let shell = try await makeShell(fixture)
    await fixture.files.activate(from: .menu)
    XCTAssertNotNil(fixture.files.selection)
    let messages = fixture.chat.appleMessages
    messages.requestDisclosure(for: .gemini, prompt: "who texted me?")
    try await waitForUI("the first question", in: shell.view) { composerEditor(in: shell.view)?.isEditable == false }
    try await shell.press("Use Codex")
    try await waitForUI("the newer question alone", in: shell.view) { messages.cloudDisclosure == nil }
    XCTAssertEqual(composerEditor(in: shell.view)?.isEditable, false, "The files are asked about now")
    let attachment = try XCTUnwrap(fixture.files.selection?.attachments.first)
    fixture.files.remove(id: attachment.id)
    try await waitForUI("the question gone with its files", in: shell.view) { composerEditor(in: shell.view)?.isEditable == true }
  }

  // MARK: Cards (F4-14)

  /// Two questions about one path are two cards, so the second doesn't take over the first's look.
  func testTwoQuestionsAboutOnePathHaveDifferentCards() {
    let confirmation = WorkspaceConfirmation.delete(path: "notes.md")
    XCTAssertNotEqual(ComposerAccessory.fileConfirmation(FileQuestion(change: confirmation)).id,
                      ComposerAccessory.fileConfirmation(FileQuestion(change: confirmation)).id)
  }

  // MARK: Pictures (F6-22)

  /// A capture given up on, as by New Chat, says nothing in the chat opened since.
  func testAnAbandonedCapturesErrorIsNotShown() async throws {
    let capture = FailingCapture()
    let screen = ScreenComposerCoordinator(captureService: capture)
    let task = Task { await screen.capture() }
    try await waitUntil("the capture") { capture.isWaiting }
    screen.clearDraft()
    capture.fail()
    _ = await task.value
    XCTAssertNil(screen.error)
    XCTAssertFalse(screen.isBusy)

    let second = Task { await screen.capture() }
    try await waitUntil("the next capture") { capture.isWaiting }
    capture.fail()
    _ = await second.value
    XCTAssertEqual(screen.error, ScreenCaptureError.timedOut.localizedDescription, "One still wanted does")
  }

  /// A picture dropped just before another chat is opened comes along, as one already loaded does.
  func testAPictureStillLoadingStaysWhenAnotherChatOpens() async throws {
    let earlier = EnigmaMainWindowTests.Fixture.savedSession("Trains")
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self, sessions: [earlier], ocr: HeldOCR(isHeld: false))
    let shell = try await makeShell(fixture)
    let png = try ScreenCaptureTests.png()
    let attaching = Task { await fixture.screen.attach(imageData: png) }
    // The task runs up to its first wait, loading the picture off the main thread.
    while !fixture.screen.isBusy { await Task.yield() }
    XCTAssertNil(fixture.screen.attachment)
    let other = try XCTUnwrap(fixture.chat.historySessions.first { $0.id != fixture.chat.selectedSessionID }?.id)
    fixture.chat.selectSession(id: other)
    shell.view.layoutSubtreeIfNeeded()
    await attaching.value
    try await letItSettle(shell)
    XCTAssertEqual(fixture.chat.selectedSessionID, other)
    XCTAssertNotNil(fixture.screen.attachment)
  }

  // MARK: The panel's details (F3-24)

  /// Once the last card has gone the details close: they never stay open and empty.
  func testDetailsNeverStayOpenAndEmpty() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    fixture.selectionAccess = SelectionAccessibilityAccess(checkTrust: { false }, prompt: {}, openSettings: { _ in })
    let shell = try await makeShell(fixture)
    NotificationCenter.default.post(name: .questionPanelRequested, object: false)
    try await waitForUI("the panel", in: shell.view) { shell.find("Report a bug") == nil && composerEditor(in: shell.view)?.isEditable == true }
    fixture.screen.draft = "Why?"
    fixture.chat.appleMessages.report("A problem")
    try await waitForUI("the details", in: shell.view) { shell.shows("Selection details panel") }
    fixture.chat.appleMessages.issue = nil
    try await waitForUI("nothing left, so closed", in: shell.view) { !shell.shows("Selection details panel") }
  }

  // MARK: Lists (F4-05, F4-06, F4-09)

  func testAPointerAtRestDoesNotChooseARow() {
    let resting = CGPoint(x: 10, y: 10)
    var highlight = ListHighlight("first", pointer: resting)
    highlight.hover("second", pointer: resting)
    XCTAssertEqual(highlight.row, "first")
    highlight.hover("second", pointer: CGPoint(x: 10, y: 12))
    XCTAssertEqual(highlight.row, "second")
    highlight.move(to: "third", pointer: CGPoint(x: 10, y: 12))
    highlight.hover("fourth", pointer: CGPoint(x: 10, y: 12))
    XCTAssertEqual(highlight.row, "third", "Rows that move under it after an arrow key don't count")
  }

  /// `1` picks a mode only when nothing was typed before it, however fast the keys come.
  func testAKeyInThePickerMeansWhatItDoesAfterTheOnesBeforeIt() {
    XCTAssertEqual(EnigmaPickerList.typed("1", after: "", modeCount: 3), .pickMode(0))
    XCTAssertEqual(EnigmaPickerList.typed("1", after: "o", modeCount: 3), .search("o1"))
    XCTAssertEqual(EnigmaPickerList.typed("4", after: "", modeCount: 3), .search("4"))
    XCTAssertEqual(EnigmaPickerList.typed("0", after: "", modeCount: 3), .search("0"))
    XCTAssertEqual(EnigmaPickerList.typed(" ", after: "", modeCount: 3), .pickHighlighted)
    XCTAssertEqual(EnigmaPickerList.typed(" ", after: "gpt", modeCount: 3), .search("gpt "))
  }

  /// Escape clears what was typed before it closes the picker, and a picker opened next starts empty.
  func testEscapeClearsThePickersQueryFirst() {
    let presenter = EnigmaMenuPresenter()
    func open() -> UUID {
      let id = UUID()
      presenter.present(.init(id: id, label: "Mode and model", anchor: .zero, minimumWidth: 0, sections: []))
      return id
    }
    let first = open()
    presenter.setQuery("opus", for: first)
    presenter.escape()
    XCTAssertEqual(presenter.query, "")
    XCTAssertNotNil(presenter.presentation)
    presenter.setQuery("opus", for: first)
    let second = open()
    XCTAssertEqual(presenter.query, "")
    presenter.setQuery("late", for: first)
    XCTAssertEqual(presenter.query, "", "From the picker before it")
    presenter.escape()
    XCTAssertNil(presenter.presentation)
    XCTAssertNotEqual(first, second)
  }

  /// A row under the pointer is chosen in the open list only; a closed list has nothing to choose.
  func testAClosedCommandListHasNothingChosen() {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
    let model = CommandCompletionModel()
    model.editor = editor
    editor.completion = model
    editor.string = "/s"
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    model.refresh()
    XCTAssertGreaterThan(model.commands.count, 1)
    XCTAssertTrue(model.dismiss())
    XCTAssertFalse(model.dismiss())
    model.hover(1)
    XCTAssertEqual(model.commands, [])
    XCTAssertEqual(model.selected, 0)
  }

  // MARK: Settings (F5-20)

  /// A search whose line isn't on the page is over after a while, not left to jump there later.
  func testALandingEndsWhetherOrNotItsLineTurnsUp() {
    let landing = SettingsLanding(title: "Theme")
    XCTAssertEqual(SettingsLandingPhase.looking(landing).landing, SettingsLandingPhase.lit(landing).landing)
    XCTAssertNotEqual(SettingsLandingPhase.looking(landing), .lit(landing), "Turning up starts its own time")
    XCTAssertEqual(SettingsLandingPhase.looking(landing).lasts, .seconds(1))
    XCTAssertGreaterThan(SettingsLandingPhase.lit(landing).lasts, SettingsLandingFill.hold)
  }

  // MARK: Dragged files (F4-11)

  /// The lit edge says what a drop would do now, also when that changes with the file held still.
  func testTheLitEdgeFollowsWhatADropWouldDo() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
    var canAttach = true, isLit = false
    let lit = LockedBox(false)
    let allowed = LockedBox(true)
    editor.attach = { _ in true }
    editor.canAttach = { allowed.value }
    editor.dropTargetChanged = { value in lit.update { $0 = value } }
    func set(_ value: Bool) { canAttach = value; allowed.update { $0 = value } }
    let drag = TestDrag(file: URL(fileURLWithPath: "/tmp/enigma-drag.txt"))
    defer { drag.draggingPasteboard.releaseGlobally() }
    XCTAssertEqual(editor.draggingEntered(drag), .copy)
    for value in [false, true] {
      set(value)
      XCTAssertEqual(editor.draggingUpdated(drag), canAttach ? .copy : [])
      isLit = lit.value
      XCTAssertEqual(isLit, canAttach)
    }
    editor.draggingExited(drag)
    XCTAssertFalse(lit.value)
  }
}

/// Reads nothing until released.
final class HeldOCR: ScreenOCRReading, @unchecked Sendable {
  private let isHeld: LockedBox<Bool>
  init(isHeld: Bool = true) { self.isHeld = LockedBox(isHeld) }
  func release() { isHeld.update { $0 = false } }
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    while isHeld.value { try await Task.sleep(for: .milliseconds(5)) }
    return .empty
  }
}

@MainActor
private final class FailingCapture: ScreenCapturing {
  private var waiter: CheckedContinuation<NSImage?, any Error>?
  var isWaiting: Bool { waiter != nil }
  func capture() async throws -> NSImage? { try await withCheckedThrowingContinuation { waiter = $0 } }
  func fail() {
    waiter?.resume(throwing: ScreenCaptureError.timedOut)
    waiter = nil
  }
}

@MainActor
private final class TestDrag: NSObject, @MainActor NSDraggingInfo {
  let draggingPasteboard = NSPasteboard.withUniqueName()
  init(file: URL) {
    super.init()
    draggingPasteboard.writeObjects([file as NSURL])
  }
  var draggingDestinationWindow: NSWindow? { nil }
  var draggingSourceOperationMask: NSDragOperation { .copy }
  var draggingLocation: NSPoint { .zero }
  var draggedImageLocation: NSPoint { .zero }
  var draggedImage: NSImage? { nil }
  var draggingSource: Any? { nil }
  var draggingSequenceNumber: Int { 0 }
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                              searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                              using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
  func resetSpringLoading() {}
}
