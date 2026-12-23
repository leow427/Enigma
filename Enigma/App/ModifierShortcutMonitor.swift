import AppKit
import ApplicationServices
import Carbon

/// What `ModifierShortcutMonitor` reads and installs, so tests can stand in for the Mac.
@MainActor
struct ModifierEventSource {
  var store = ShortcutStore.shared
  var defaults = EnigmaStorage.defaults
  var isSecureInputOn: () -> Bool = { IsSecureEventInputEnabled() }
  var inputCount: ([CGEventType]) -> UInt32 = { SystemInput.count($0) }
  var heldModifiers: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }
  var isTrusted: () -> Bool = { AXIsProcessTrusted() }
  var refreshAccess: @MainActor () -> Void = { SelectionAccessibilityAccess.shared.refresh() }
  var activations = NSWorkspace.shared.notificationCenter
  var addGlobalMonitor: (@escaping (NSEvent) -> Void) -> Any? = {
    NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: $0)
  }
  var addLocalMonitor: (@escaping (NSEvent) -> NSEvent?) -> Any? = {
    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: $0)
  }
  var removeMonitor: (Any) -> Void = { NSEvent.removeMonitor($0) }
}

/// The two global shortcuts, when they're made only of modifiers, which can't be Carbon hot keys: two
/// or more pressed together, or one tapped twice, as chosen in Settings → Shortcuts.
@MainActor
final class ModifierShortcutMonitor {
  nonisolated static let modifierKey = "enigma.selection.modifier"
  nonisolated static let enabledKey = "enigma.selection.doubleOption.enabled"
  static let intervalKey = "enigma.selection.doubleOption.interval"
  private let mac: ModifierEventSource
  private let summon: @MainActor () -> Void
  private let selection: @MainActor () -> Void
  private var summonChord: PanelShortcutChord
  private var selectionChord: PanelShortcutChord
  private var summonDoubleTap: OptionDoubleTap
  private var selectionDoubleTap: OptionDoubleTap
  private var accessibilityGranted = false
  private var activationObserver: NSObjectProtocol?
  private var global: Any?
  private var local: Any?

  init(mac: ModifierEventSource = ModifierEventSource(), summon: @escaping @MainActor () -> Void,
       selection: @escaping @MainActor () -> Void) {
    self.mac = mac
    self.summon = summon
    self.selection = selection
    summonChord = Self.makeChord(mac)
    selectionChord = Self.makeChord(mac)
    summonDoubleTap = Self.makeDoubleTap(mac)
    selectionDoubleTap = Self.makeDoubleTap(mac)
  }

  /// Forgets a first tap of the selection's double tap, and nothing else.
  func reset() { selectionDoubleTap.reset() }

  func start() {
    guard local == nil else { return }
    accessibilityGranted = mac.isTrusted()
    let held = mac.heldModifiers()
    summonChord.synchronize(modifiers: held)
    selectionChord.synchronize(modifiers: held)
    activationObserver = mac.activations.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.applicationActivated() }
    }
    // Only modifiers wake Enigma; keys, clicks and scrolls in between show in the count.
    global = mac.addGlobalMonitor { [weak self] event in self?.receive(event) }
    local = mac.addLocalMonitor { [weak self] event in
      self?.receive(event)
      return event
    }
  }

  func stop() {
    if let activationObserver { mac.activations.removeObserver(activationObserver) }
    activationObserver = nil
    if let global { mac.removeMonitor(global) }
    if let local { mac.removeMonitor(local) }
    global = nil
    local = nil
    summonChord = Self.makeChord(mac)
    selectionChord = Self.makeChord(mac)
    resetDoubleTaps()
  }

  private func resetDoubleTaps() {
    summonDoubleTap.reset()
    selectionDoubleTap.reset()
  }

  private func applicationActivated() {
    resetDoubleTaps()
    mac.refreshAccess()
    if accessibilityGranted != mac.isTrusted() {
      stop()
      start()
    }
  }

  /// The order matters: Settings can leave both actions on one shortcut, and summon's handler resets
  /// the selection's double tap. This is the order macOS called four separate monitors in for other
  /// apps' events; for Enigma's own, it varied from launch to launch. A handler can also change a
  /// shortcut or pause them, so each check reads them for itself.
  private func receive(_ event: NSEvent) {
    if completes(&summonDoubleTap, of: .summon, with: event) { summon() }
    if completes(&selectionChord, of: .selection, with: event) { selection() }
    if completes(&selectionDoubleTap, of: .selection, with: event) { selection() }
    if completes(&summonChord, of: .summon, with: event) { summon() }
  }

  /// The action's shortcut, or nil while a password field or the recorder needs the keys.
  private func binding(_ action: ShortcutAction, _ kind: KeyBinding.Kind) -> KeyBinding? {
    guard !mac.isSecureInputOn(), !mac.store.isRecording,
          let binding = mac.store.binding(action), binding.kind == kind else { return nil }
    return binding
  }

  private func completes(_ chord: inout PanelShortcutChord, of action: ShortcutAction, with event: NSEvent) -> Bool {
    guard let binding = binding(action, .chord) else {
      chord.synchronize(modifiers: event.modifierFlags)
      return false
    }
    if chord.chord != binding.flags {
      chord.chord = binding.flags
      chord.synchronize(modifiers: event.modifierFlags)
    }
    return chord.flagsChanged(modifiers: event.modifierFlags)
  }

  private func completes(_ doubleTap: inout OptionDoubleTap, of action: ShortcutAction, with event: NSEvent) -> Bool {
    guard let binding = binding(action, .doubleTap), let modifier = SelectionModifier(flags: binding.flags) else {
      doubleTap.reset()
      return false
    }
    if doubleTap.modifier != modifier {
      doubleTap.reset()
      doubleTap.modifier = modifier
    }
    let configured = mac.defaults.double(forKey: Self.intervalKey)
    doubleTap.interval = configured >= 0.2 && configured <= 0.6 ? configured : 0.35
    return doubleTap.flagsChanged(keyCode: event.keyCode, modifiers: event.modifierFlags, timestamp: event.timestamp)
  }

  private static func makeChord(_ mac: ModifierEventSource) -> PanelShortcutChord {
    PanelShortcutChord { [count = mac.inputCount] in count([.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) }
  }

  private static func makeDoubleTap(_ mac: ModifierEventSource) -> OptionDoubleTap {
    OptionDoubleTap { [count = mac.inputCount] in
      count([.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel])
    }
  }
}
