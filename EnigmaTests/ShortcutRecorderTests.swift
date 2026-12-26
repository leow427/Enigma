import AppKit
import XCTest
@testable import Enigma

/// What Settings → Shortcuts records from modifiers alone (F3-16).
@MainActor
final class ShortcutRecorderTests: XCTestCase {
  private lazy var store = ShortcutStore(defaults: scratchDefaults())
  private lazy var recorder = ShortcutRecorder(store: store)
  private var time: TimeInterval = 1

  /// The modifiers held now, one after another a tenth of a second apart.
  private func hold(_ steps: NSEvent.ModifierFlags...) throws {
    for flags in steps { try send(.flagsChanged, flags) }
  }

  private func press(_ character: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16) throws {
    try send(.keyDown, flags, character, code)
  }

  private func send(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, _ characters: String = "", _ code: UInt16 = 0) throws {
    time += 0.1
    _ = recorder.receive(try XCTUnwrap(NSEvent.keyEvent(
      with: type, location: .zero, modifierFlags: flags, timestamp: time, windowNumber: 0, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
  }

  private func start(_ action: ShortcutAction = .summon) {
    recorder.start(action, in: nil)
    addTeardownBlock { @MainActor [recorder] in recorder.stop() }
  }

  /// Letting go of one of three reports the other two, as if they had just been pressed.
  func testThreeModifiersLetGoOneByOneRecordNothing() throws {
    let before = store.binding(.summon)
    store.set(.keys("k", [.control, .option, .shift]), for: .panel(.newChat))
    start()
    try hold(.control, [.control, .option], [.control, .option, .shift])
    try press("k", [.control, .option, .shift], code: 40)
    XCTAssertNotNil(recorder.message, "Refused: New chat has it")
    try hold([.control, .option], .control, [])
    XCTAssertEqual(store.binding(.summon), before)
    XCTAssertEqual(recorder.recording, .summon, "It waits for another")
    // All up, the next chord counts.
    try hold(.control, [.control, .command], .control, [])
    XCTAssertEqual(store.binding(.summon), KeyBinding(kind: .chord, modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue))
  }

  /// Two capital letters typed quickly.
  func testLettersWithShiftAreNotADoubleTap() throws {
    let before = store.binding(.summon)
    start()
    try hold(.shift)
    try press("A", .shift, code: 0)
    try hold([], .shift)
    try press("B", .shift, code: 11)
    try hold([])
    XCTAssertEqual(store.binding(.summon), before)
    // One tap after them isn't the second of two either.
    try hold(.shift, [])
    XCTAssertEqual(store.binding(.summon), before)
    try hold(.shift, [])
    XCTAssertEqual(store.binding(.summon), KeyBinding(kind: .doubleTap, modifiers: NSEvent.ModifierFlags.shift.rawValue))
  }

  /// Between two taps, a key on its own makes the second a first one.
  func testAKeyBetweenTwoTapsBreaksThem() throws {
    let before = store.binding(.summon)
    start()
    try hold(.command, [])
    try press("a", code: 0)
    try hold(.command, [])
    XCTAssertEqual(store.binding(.summon), before)
  }

  /// A chord another action has, let go, is refused; the next one is recorded.
  func testARefusedChordIsFollowedByAnother() throws {
    let before = store.binding(.selection)
    start(.selection)
    try hold(.option, [.option, .control], .option, [])
    XCTAssertNotNil(recorder.message, "It's the summon shortcut")
    XCTAssertEqual(store.binding(.selection), before)
    try hold(.option, [.option, .command], [])
    XCTAssertEqual(store.binding(.selection), KeyBinding(kind: .chord, modifiers: NSEvent.ModifierFlags([.option, .command]).rawValue))
  }

  /// A key with nothing held spoils nothing: no modifier will come up after it.
  func testAChordIsRecordedAfterAPlainKey() throws {
    start()
    try press("a", code: 0)
    XCTAssertNotNil(recorder.message)
    try hold(.control, [.control, .command], [])
    XCTAssertEqual(store.binding(.summon), KeyBinding(kind: .chord, modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue))
  }
}
