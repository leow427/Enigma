import AppKit
import SwiftUI

enum SelectionModifier: String, CaseIterable {
  case option, command, shift, control
  var title: String { rawValue.capitalized }
  var flags: NSEvent.ModifierFlags {
    switch self { case .option: .option; case .command: .command; case .shift: .shift; case .control: .control }
  }
  var keyCodes: [UInt16] {
    switch self { case .option: [58, 61]; case .command: [54, 55]; case .shift: [56, 60]; case .control: [59, 62] }
  }

  /// The one modifier in `flags`, if it's one that can be double-tapped.
  init?(flags: NSEvent.ModifierFlags) {
    guard let modifier = Self.allCases.first(where: { $0.flags == flags }) else { return nil }
    self = modifier
  }
}

/// How you ask about a selection, to follow "when you", kept current with Settings → Shortcuts.
@MainActor @propertyWrapper struct SelectionShortcutPhrase: DynamicProperty {
  @ObservedObject private var store = ShortcutStore.shared
  var wrappedValue: String {
    if store.selectionSameAsSummon, let summon = store.binding(.summon) { return "press \(summon.display) or ⌥⇧Space" }
    guard let binding = store.binding(.selection) else { return "press ⌥⇧Space" }
    if binding.kind == .doubleTap, let modifier = SelectionModifier(flags: binding.flags) {
      return "double-tap \(modifier.title) or press ⌥⇧Space"
    }
    return "press \(binding.display) or ⌥⇧Space"
  }
}

struct OptionDoubleTap {
  var modifier: SelectionModifier = .option
  var interval: TimeInterval = 0.35
  private enum Phase {
    case idle
    /// `tappedAt` is when a first tap ended, if this press may complete a double tap.
    case down(at: TimeInterval, key: UInt16, tappedAt: TimeInterval?)
    case tapped(at: TimeInterval)
  }

  private var phase = Phase.idle
  /// A count of key presses, clicks and scrolls: a change since the first press means the taps weren't alone.
  private let inputCounter: () -> UInt32
  private var startCounter: UInt32 = 0

  init(inputCounter: @escaping () -> UInt32 = { 0 }) { self.inputCounter = inputCounter }

  /// What a modifier event meant: nothing yet, a first complete tap (which may become
  /// a double tap), or the double tap itself.
  /// `.first` marks a complete solo tap that could start a double tap; the tests use it to pin where taps begin and end.
  enum Tap: Equatable { case none, first, double }

  mutating func reset() { phase = .idle }

  mutating func flagsChanged(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, timestamp: TimeInterval) -> Bool {
    tap(keyCode: keyCode, modifiers: modifiers, timestamp: timestamp) == .double
  }

  mutating func tap(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, timestamp: TimeInterval) -> Tap {
    // Caps Lock is a latched state, not a held key, so it never counts as a chord.
    let flags = modifiers.intersection([.option, .command, .control, .shift, .function])
    guard modifier.keyCodes.contains(keyCode), flags.isEmpty || flags == modifier.flags else { reset(); return .none }
    let counter = inputCounter()
    if counter != startCounter { reset(); startCounter = counter }
    if flags == modifier.flags {
      switch phase {
      case .idle: phase = .down(at: timestamp, key: keyCode, tappedAt: nil)
      case .tapped(let end): phase = .down(at: timestamp, key: keyCode, tappedAt: end)
      case .down: reset()
      }
      return .none
    }
    guard case .down(let down, let key, let tappedAt) = phase, key == keyCode, timestamp >= down, timestamp - down <= 0.25 else {
      reset(); return .none
    }
    if let tappedAt, down >= tappedAt, timestamp - tappedAt <= interval {
      reset(); return .double
    }
    phase = .tapped(at: timestamp)
    return .first
  }
}
