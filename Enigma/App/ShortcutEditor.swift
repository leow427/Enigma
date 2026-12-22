import AppKit
import SwiftUI

// MARK: Settings → Shortcuts

/// Records a shortcut for one action at a time: keys with ⌘, ⌃ or ⌥ for any
/// action, and for opening Enigma or asking about a selection also modifiers
/// pressed together (⌥⌃) or one tapped twice (⌥⌥). Esc cancels; Delete
/// removes the shortcut.
@MainActor
final class ShortcutRecorder: ObservableObject {
  @Published private(set) var recording: ShortcutAction?
  @Published private(set) var message: String?
  /// A macOS clash, shown under the row after its shortcut is saved.
  @Published private(set) var warning: (id: String, text: String)?
  private let store: ShortcutStore
  private var monitor: Any?
  /// The window recording happens in; keys elsewhere pass through, and leaving it stops recording.
  private weak var window: NSWindow?
  private var windowObservers: [NSObjectProtocol] = []
  /// The modifiers held together since they were last all released.
  private var held: NSEvent.ModifierFlags = []
  private var lastTap: (flags: NSEvent.ModifierFlags, at: TimeInterval)?

  init(store: ShortcutStore = .shared) { self.store = store }

  func toggle(_ action: ShortcutAction) {
    warning = nil
    if recording == action { stop() } else { start(action) }
  }

  func start(_ action: ShortcutAction, in window: NSWindow? = NSApp.keyWindow) {
    stop()
    recording = action
    store.isRecording = true
    self.window = window
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
      guard let self, event.window === self.window else { return event }
      return self.receive(event)
    }
    windowObservers = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification].map { name in
      NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
        MainActor.assumeIsolated { self?.stop() }
      }
    }
  }

  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    windowObservers.forEach(NotificationCenter.default.removeObserver)
    windowObservers = []
    window = nil
    recording = nil
    message = nil
    held = []
    lastTap = nil
    store.isRecording = false
  }

  private func receive(_ event: NSEvent) -> NSEvent? {
    guard let action = recording else { return event }
    let flags = event.modifierFlags.intersection(KeyBinding.relevant)
    if event.type == .keyDown {
      switch event.keyCode {
      case 53 where flags.isEmpty: stop()
      case 51 where flags.isEmpty, 117 where flags.isEmpty:
        store.set(nil, for: action)
        stop()
      default:
        if let binding = KeyBinding(keyDown: event) { finish(binding, for: action) }
        else { message = "Include ⌘, ⌃ or ⌥, so typing never sets it off." }
      }
      return nil
    }
    // Modifiers alone count only for the two shortcuts that work in any app.
    guard action.isGlobal else { return event }
    if !flags.isEmpty { held.formUnion(flags); return event }
    let pressed = held
    held = []
    let count = [NSEvent.ModifierFlags.control, .option, .shift, .command].filter { pressed.contains($0) }.count
    if count >= 2 {
      finish(KeyBinding(kind: .chord, modifiers: pressed.rawValue), for: action)
    } else if count == 1, let tap = lastTap, tap.flags == pressed, event.timestamp - tap.at < 0.5 {
      finish(KeyBinding(kind: .doubleTap, modifiers: pressed.rawValue), for: action)
    } else if count == 1 {
      lastTap = (pressed, event.timestamp)
    }
    return event
  }

  private func finish(_ binding: KeyBinding, for action: ShortcutAction) {
    lastTap = nil
    let conflict = store.conflict(binding, for: action)
    if let conflict, conflict.blocks {
      message = conflict.message + " Try another."
      return
    }
    store.set(binding, for: action)
    stop()
    warning = conflict.map { (action.id, $0.message) }
  }
}

/// Settings → Shortcuts: every shortcut, each one changeable.
struct ShortcutEditor: View {
  @ObservedObject private var store = ShortcutStore.shared
  @StateObject private var recorder = ShortcutRecorder()
  @AppStorage(SelectionShortcutMonitor.intervalKey, store: EnigmaStorage.defaults) private var doubleTapInterval = 0.35

  static let failureNote = "Couldn’t set this shortcut. Another app may be using it."
  static let sameAsSummonNote = "Your summon shortcut then attaches text you’ve just selected, and otherwise opens Enigma as usual. Reading a selection can take a moment, up to about half a second when nothing is selected (some apps then play the alert sound), and the selection panel opens under the text rather than in the middle of the screen."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaSectionHeader("Anywhere on your Mac")
      row(.summon, subtitle: "Works in any app.")
      row(.selection, subtitle: store.selectionSameAsSummon ? "Uses the summon shortcut." : "Select text first.")
        .disabled(store.selectionSameAsSummon)
      EnigmaRow("Same as summon", subtitle: "One shortcut for both.", info: Self.sameAsSummonNote) {
        EnigmaSwitch("Same as summon", isOn: $store.selectionSameAsSummon)
      }
      EnigmaRow("Backup for selected text", subtitle: "Always on.") {
        if store.failedActions.contains(ShortcutStore.selectionBackupID) {
          EnigmaStatusLine(.problem, Self.failureNote).padding(.top, 4)
        }
      } trailing: {
        Text(ShortcutStore.selectionBackup.display)
          .font(EnigmaTypography.ui(13))
      }
      EnigmaRow("Double-tap speed") {
        EnigmaMenu("Double-tap speed", selection: $doubleTapInterval,
                   options: KeyboardShortcutsHelp.intervals.map { EnigmaOption($0.seconds, $0.title) })
      }
      EnigmaHairline()

      EnigmaSectionHeader("In Enigma")
      ForEach(ShortcutAction.window) { row($0) }
      EnigmaHairline()

      EnigmaSectionHeader("Commands")
      ForEach(ShortcutAction.commands) { action in
        if case .command(let command) = action { row(action, subtitle: command.description) }
      }
      EnigmaHairline()

      HStack {
        Spacer()
        Button("Restore Defaults") { recorder.stop(); store.resetAll() }
          .enigmaButtonStyle(.secondary)
          .enigmaTestMarker("Restore Default Shortcuts")
      }
      .padding(.top, 16)
    }
    .onDisappear { recorder.stop() }
  }

  private func row(_ action: ShortcutAction, subtitle: String? = nil) -> some View {
    let isRecording = recorder.recording == action
    return EnigmaRow(action.title, subtitle: subtitle) {
      if !isRecording, store.failedActions.contains(action.id) {
        EnigmaStatusLine(.problem, Self.failureNote).padding(.top, 4)
      } else if !isRecording, let warning = recorder.warning, warning.id == action.id {
        EnigmaNote(warning.text).padding(.top, 4)
      }
      if isRecording {
        EnigmaNote(recorder.message ?? (action.isGlobal
          ? "Press keys, press modifiers together, or tap one twice. Esc cancels; Delete removes it."
          : "Press keys with ⌘, ⌃ or ⌥. Esc cancels; Delete removes it."))
          .padding(.top, 4)
      }
    } trailing: {
      HStack(spacing: 8) {
        if store.isChanged(action) && !isRecording {
          Button("Reset") { store.reset(action) }
            .enigmaButtonStyle(.text)
            .accessibilityLabel("Reset \(action.title)")
        }
        Button(isRecording ? "Type shortcut…" : store.binding(action)?.display ?? "None") { recorder.toggle(action) }
          .enigmaButtonStyle(isRecording ? .primary : .secondary)
          .accessibilityLabel("Shortcut for \(action.title)")
          .enigmaTestMarker("Shortcut \(action.id)")
      }
    }
  }
}
