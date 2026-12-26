import AppKit
@preconcurrency import Carbon
import XCTest
@testable import Enigma

/// What Settings → Shortcuts says about a shortcut macOS refused (F3-19).
@MainActor
final class ShortcutHotKeysTests: XCTestCase {
  private let summon = ShortcutAction.summon
  /// F18 to F20 with every modifier, which nothing else on a Mac uses.
  private func keys(_ code: UInt16) -> KeyBinding { .keys("\(code)", [.control, .option, .command, .shift], keyCode: code) }

  /// Holds `code`, as another app would.
  private func block(_ code: UInt16) throws -> GlobalHotKeyMonitor {
    let blocker = GlobalHotKeyMonitor(keyCode: UInt32(code), modifiers: UInt32(cmdKey | optionKey | controlKey | shiftKey),
                                      identifier: 90 + UInt32(code)) {}
    try blocker.start()
    addTeardownBlock { blocker.stop() }
    return blocker
  }

  private func start(_ store: ShortcutStore) {
    let hotKeys = ShortcutHotKeys(store: store, handlers: [.summon: {}])
    hotKeys.start()
    addTeardownBlock { @MainActor in hotKeys.stop() }
  }

  func testWhatBecomesOfAShortcut() {
    let old = keys(79), new = keys(80)
    func next(_ before: ShortcutRegistration?, _ binding: KeyBinding, _ worked: Bool) -> ShortcutRegistration {
      .next(after: before, binding, worked: worked)
    }
    for before in [nil, .refused, .works(old), .works(new), .kept(old)] as [ShortcutRegistration?] {
      XCTAssertEqual(next(before, new, true), .works(new))
    }
    XCTAssertEqual(next(nil, new, false), .refused)
    XCTAssertEqual(next(.refused, new, false), .refused)
    XCTAssertEqual(next(.works(old), new, false), .kept(old))
    XCTAssertEqual(next(.kept(old), old, true), .kept(old), "Back in use, and the note stays")
    XCTAssertEqual(next(.kept(old), new, false), .kept(old))
    XCTAssertEqual(next(.kept(old), old, false), .refused, "Taken since, so nothing works")
    XCTAssertEqual(next(.works(old), old, false), .refused)
  }

  /// At launch another app holds the keys. Once it quits, recording anything registers every shortcut again.
  func testTheNoteGoesOnceTheShortcutWorks() async throws {
    let store = ShortcutStore(defaults: scratchDefaults())
    let blocker = try block(79)
    store.set(keys(79), for: summon)
    start(store)
    try await waitUntil("the note") { store.failedActions == [summon.id] }
    XCTAssertEqual(store.binding(summon), keys(79), "Refused at launch, it stays chosen")
    blocker.stop()
    store.isRecording = true
    store.isRecording = false
    try await waitUntil("the note to go") { store.failedActions.isEmpty }
  }

  /// The shortcut before the refused one registers again too, and the note still says the new one failed.
  func testTheNoteStaysWhileTheOldShortcutIsBack() async throws {
    let store = ShortcutStore(defaults: scratchDefaults())
    _ = try block(80)
    store.set(keys(79), for: summon)
    start(store)
    try await Task.sleep(for: .milliseconds(50))
    store.set(keys(80), for: summon)
    try await waitUntil("the old one back") { store.failedActions == [summon.id] && store.binding(summon) == keys(79) }
    for _ in 0..<2 {
      store.isRecording = true
      store.isRecording = false
      try await Task.sleep(for: .milliseconds(50))
    }
    XCTAssertEqual(store.failedActions, [summon.id])
    XCTAssertEqual(store.binding(summon), keys(79))
    store.set(keys(90), for: summon)
    XCTAssertTrue(store.failedActions.isEmpty, "A new choice clears it")
  }
}
