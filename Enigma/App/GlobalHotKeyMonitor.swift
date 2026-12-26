@preconcurrency import Carbon
import AppKit
import Combine
import ApplicationServices

/// Key presses, clicks and scrolls anywhere on the Mac, counted by the system, so nothing here runs for each.
enum SystemInput {
  static func count(_ types: [CGEventType]) -> UInt32 {
    types.reduce(0) { $0 &+ CGEventSource.counterForEventType(.hidSystemState, eventType: $1) }
  }
}

/// The log shows a case by its position, so keep their order.
enum GlobalHotKeyError: Error {
  case eventHandlerInstallationFailed, registrationFailed
}

// Carbon invokes handlers installed on the application event target on the main event loop.
// The unchecked conformance documents that the mutable registration references stay there.
final class GlobalHotKeyMonitor: @unchecked Sendable {
  private static let signature: OSType = 0x4149_5350 // AISP

  private let keyCode: UInt32
  private let modifiers: UInt32
  private let identifier: UInt32
  private let handler: @MainActor () -> Void
  private var eventHandler: EventHandlerRef?
  private var hotKey: EventHotKeyRef?

  /// Any key and modifiers, for a shortcut chosen in Settings.
  init(keyCode: UInt32, modifiers: UInt32, identifier: UInt32,
       handler: @escaping @MainActor () -> Void) {
    self.keyCode = keyCode
    self.modifiers = modifiers
    self.identifier = identifier
    self.handler = handler
  }

  func start() throws {
    guard hotKey == nil else { return }

    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    let handlerStatus = InstallEventHandler(
      GetApplicationEventTarget(),
      globalHotKeyEventHandler,
      1,
      &eventType,
      Unmanaged.passUnretained(self).toOpaque(),
      &eventHandler
    )
    guard handlerStatus == noErr else {
      throw GlobalHotKeyError.eventHandlerInstallationFailed
    }

    let hotKeyID = EventHotKeyID(
      signature: Self.signature,
      id: identifier
    )
    let registrationStatus = RegisterEventHotKey(
      keyCode,
      modifiers,
      hotKeyID,
      GetApplicationEventTarget(),
      0,
      &hotKey
    )
    guard registrationStatus == noErr else {
      stop()
      throw GlobalHotKeyError.registrationFailed
    }
  }

  func stop() {
    if let hotKey {
      UnregisterEventHotKey(hotKey)
      self.hotKey = nil
    }
    if let eventHandler {
      RemoveEventHandler(eventHandler)
      self.eventHandler = nil
    }
  }

  fileprivate func receive(_ event: EventRef) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
      event,
      EventParamName(kEventParamDirectObject),
      EventParamType(typeEventHotKeyID),
      nil,
      MemoryLayout<EventHotKeyID>.size,
      nil,
      &hotKeyID
    )
    guard status == noErr,
          hotKeyID.signature == Self.signature,
          hotKeyID.id == identifier else {
      return OSStatus(eventNotHandledErr)
    }

    MainActor.assumeIsolated {
      handler()
    }
    return noErr
  }
}

private func globalHotKeyEventHandler(
  _ nextHandler: EventHandlerCallRef?,
  _ event: EventRef?,
  _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
  guard let event, let userData else { return OSStatus(eventNotHandledErr) }
  let monitor = Unmanaged<GlobalHotKeyMonitor>.fromOpaque(userData).takeUnretainedValue()
  return monitor.receive(event)
}

// A modifier-only shortcut cannot be registered as a Carbon hot key. This one
// is a tap: it fires when Option and Control, pressed together with no other
// modifier, key press or click in between, are released. Chords such as
// Control-Option-Right, VoiceOver commands and Control-Option-Command shortcuts
// never fire it.
struct PanelShortcutChord {
  private enum Phase {
    /// Nothing is held.
    case idle
    /// Some of the chord is held, since the count of other input was `count`.
    case partial(count: UInt32)
    /// All of it is held, with nothing else.
    case armed(count: UInt32)
    /// Spoiled or already fired; ignored until every modifier is released.
    case cancelled
  }

  private var phase = Phase.idle
  /// Whether every modifier was up at the last event.
  var isIdle: Bool { if case .idle = phase { true } else { false } }
  /// The modifiers pressed together, ⌥⌃ unless chosen in Settings.
  let chord: NSEvent.ModifierFlags
  /// A count of key and mouse-button presses system-wide. Global monitors never
  /// see a key another app consumes as a hot key (like Control-Option-Right in
  /// a window manager), but this count does, so a change since the first modifier
  /// went down means something else was pressed.
  private let inputCounter: () -> UInt32

  init(chord: NSEvent.ModifierFlags = [.option, .control], inputCounter: @escaping () -> UInt32 = { 0 }) {
    self.chord = chord
    self.inputCounter = inputCounter
  }

  /// Adopts the current modifiers without firing, for when events were missed.
  mutating func synchronize(modifiers: NSEvent.ModifierFlags) {
    phase = modifiers.intersection(Self.tracked).isEmpty ? .idle : .cancelled
  }

  /// Returns true when the tap completes: the first release of either key.
  mutating func flagsChanged(modifiers: NSEvent.ModifierFlags) -> Bool {
    let flags = modifiers.intersection(Self.tracked)
    if flags.isEmpty {
      defer { phase = .idle }
      if case .armed(let count) = phase { return inputCounter() == count }
      return false
    }
    guard flags.subtracting(chord).isEmpty else {
      phase = .cancelled
      return false
    }
    switch phase {
    case .idle:
      press(flags, count: inputCounter())
      return false
    case .partial(let count):
      press(flags, count: count)
      return false
    case .armed(let count):
      if flags == chord { return false }
      phase = .cancelled
      return inputCounter() == count
    case .cancelled:
      return false
    }
  }

  private mutating func press(_ flags: NSEvent.ModifierFlags, count: UInt32) {
    phase = flags == chord ? .armed(count: count) : .partial(count: count)
  }

  private static let tracked: NSEvent.ModifierFlags = [.option, .control, .command, .shift, .function]
}

/// Global hot keys for the actions set to keys with modifiers in
/// Settings → Shortcuts, and the ⌥⇧Space backup, registered again whenever the shortcuts change.
/// None is registered while a shortcut is being recorded, so the recorder receives their keys.
@MainActor
final class ShortcutHotKeys {
  private let store: ShortcutStore
  private let handlers: [ShortcutAction: @MainActor () -> Void]
  private(set) var monitors: [GlobalHotKeyMonitor] = []
  private var observation: AnyCancellable?

  init(store: ShortcutStore = .shared, handlers: [ShortcutAction: @MainActor () -> Void]) {
    self.store = store
    self.handlers = handlers
  }

  func start() {
    observation = store.$overrides.combineLatest(store.$selectionSameAsSummon, store.$isRecording)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _, _, _ in self?.register() }
  }

  func stop() {
    observation = nil
    monitors.forEach { $0.stop() }
    monitors = []
  }

  private func register() {
    monitors.forEach { $0.stop() }
    monitors = []
    guard !store.isRecording else { return }
    if let handler = handlers[.selection] {
      let backup = ShortcutStore.selectionBackup
      store.tried(backup, for: ShortcutStore.selectionBackupID, worked: register(backup, identifier: 3, handler: handler))
    }
    for (index, action) in ShortcutAction.global.enumerated() {
      guard let binding = store.binding(action) else { store.hasNoShortcut(action); continue }
      // Modifiers together and double taps are watched elsewhere and always work.
      var worked = true
      if binding.kind == .keys, let handler = handlers[action] {
        worked = register(binding, identifier: UInt32(10 + index), handler: handler)
      }
      store.tried(binding, for: action.id, worked: worked)
      // Save the shortcut that works, so the next launch has it too; this registers it again.
      if !worked, case .kept(let previous) = store.registrations[action.id] { store.keep(previous, for: action) }
    }
  }

  private func register(_ binding: KeyBinding, identifier: UInt32, handler: @escaping @MainActor () -> Void) -> Bool {
    let store = store
    let monitor = GlobalHotKeyMonitor(keyCode: UInt32(binding.keyCode), modifiers: Self.carbon(binding.flags),
                                      identifier: identifier) {
      if !store.isRecording { handler() }
    }
    do {
      try monitor.start()
      monitors.append(monitor)
      return true
    } catch {
      EnigmaLog.event("Unable to register \(binding.display)", error: error)
      return false
    }
  }

  private static func carbon(_ flags: NSEvent.ModifierFlags) -> UInt32 {
    var modifiers = 0
    if flags.contains(.command) { modifiers |= cmdKey }
    if flags.contains(.option) { modifiers |= optionKey }
    if flags.contains(.control) { modifiers |= controlKey }
    if flags.contains(.shift) { modifiers |= shiftKey }
    return UInt32(modifiers)
  }
}
