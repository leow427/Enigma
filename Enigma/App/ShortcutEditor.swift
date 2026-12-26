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
  /// A key was pressed with modifiers held, so letting go of them records nothing.
  private var isSpoiled = false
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
    isSpoiled = false
    lastTap = nil
    store.isRecording = false
  }

  func receive(_ event: NSEvent) -> NSEvent? {
    guard let action = recording else { return event }
    let flags = event.modifierFlags.intersection(KeyBinding.relevant)
    if event.type == .keyDown {
      isSpoiled = !flags.isEmpty
      lastTap = nil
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
    guard !isSpoiled else { isSpoiled = false; return event }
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

/// Settings → Shortcuts: every shortcut, each one changed by pressing its keys here.
struct ShortcutEditor: View {
  @ObservedObject private var store = ShortcutStore.shared
  @StateObject private var recorder: ShortcutRecorder
  @AppStorage(ModifierShortcutMonitor.intervalKey, store: EnigmaStorage.defaults) private var doubleTapInterval = 0.35
  @Environment(\.settingsOpenRow) private var openRow

  static let failureNote = "Couldn’t set this shortcut. Another app may be using it."
  static let backupFailureNote = "Couldn’t set the backup shortcut. Another app may be using it."
  static let sameAsSummonTitle = "Use one shortcut for both"
  static let sameAsSummonNote = "Finding out what’s selected can take up to half a second, and some apps play the alert sound when nothing is."

  init(recorder: @autoclosure @escaping () -> ShortcutRecorder = ShortcutRecorder()) {
    _recorder = StateObject(wrappedValue: recorder())
  }

  /// What's wrong inside "More for selected text", which its line says while it's closed too.
  static func backupProblem(_ failed: Set<String>) -> (status: EnigmaStatusLine.Status, text: String)? {
    failed.contains(ShortcutStore.selectionBackupID) ? (.problem, backupFailureNote) : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsTitle("Shortcuts")
      SettingsHeading("In any app", isFirst: true)
      row(.summon, subtitle: Self.howTo(store.binding(.summon)))
      row(.selection, subtitle: store.selectionSameAsSummon ? "Uses the shortcut above." : Self.howTo(store.binding(.selection), selecting: true))
        .disabled(store.selectionSameAsSummon)
      SettingsOpenRow("More for selected text", id: .moreForSelection, subtitle: "One shortcut for both, tap speed, and a backup.",
                      problem: Self.backupProblem(store.failedActions)) {
        EnigmaRow(Self.sameAsSummonTitle, subtitle: "With text just selected, it asks about it. Otherwise it opens Enigma. \(Self.sameAsSummonNote)") {
          EnigmaSwitch(Self.sameAsSummonTitle, isOn: $store.selectionSameAsSummon)
        }
        EnigmaRow("Double-tap speed", subtitle: "How close together the two taps are.") {
          EnigmaMenu("Tap speed", selection: $doubleTapInterval,
                     options: KeyboardShortcutsHelp.intervals.map { EnigmaOption($0.seconds, $0.title) })
        }
        EnigmaRow("Backup", subtitle: "Always works for selected text.") {
          SettingsKeycaps(keys: ShortcutStore.selectionBackup.keycaps)
        }
      }

      SettingsHeading("In Enigma")
      Group {
        ForEach(ShortcutAction.window) { row($0) }
        SettingsOpenRow("Give a command its own shortcut", id: .commandShortcuts) {
          ForEach(ShortcutAction.commands) { action in
            if case .command(let command) = action { row(action, subtitle: command.description) }
          }
        }
      }
      .environment(\.settingsHasTightRows, true)

      Button("Restore defaults") { recorder.stop(); store.resetAll() }
        .enigmaButtonStyle(.text)
        .enigmaTestMarker("Restore Default Shortcuts")
        .padding(.leading, -8)
        .padding(.top, 14)
    }
    // The recorder takes every key pressed in the window, so it stops before its line can be out of sight.
    .onChange(of: openRow.wrappedValue) { recorder.stop() }
    .onDisappear { recorder.stop() }
  }

  /// How to press a shortcut that works in any app.
  static func howTo(_ binding: KeyBinding?, selecting: Bool = false) -> String {
    let press = switch binding?.kind {
    case .chord: "Press them together"
    case .doubleTap: "Tap it twice"
    case .keys: "Press them"
    case nil: "No shortcut"
    }
    guard binding != nil else { return press + "." }
    return press + (selecting ? ", with text selected." : ".")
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
        SettingsKeyButton(keys: store.binding(action)?.keycaps, spoken: store.binding(action)?.display,
                          isBig: action.isGlobal, isRecording: isRecording) { recorder.toggle(action) }
          .accessibilityLabel("Shortcut for \(action.title)")
          .enigmaTestMarker("Shortcut \(action.id)")
      }
    }
  }
}

/// A shortcut's keys, which record new ones when pressed.
private struct SettingsKeyButton: View {
  let keys: [String]?
  let spoken: String?
  let isBig: Bool
  let isRecording: Bool
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  var body: some View {
    if isRecording {
      Button("Press the new keys…", action: action).enigmaButtonStyle(.primary)
    } else if let keys {
      Button(action: action) {
        SettingsKeycaps(keys: keys, isBig: isBig, isHovered: isHovered && isEnabled).contentShape(Rectangle())
      }
      .enigmaPlainButtonStyle(cornerRadius: isBig ? 11 : 9)
      .opacity(isEnabled ? 1 : EnigmaControlStyle.disabledOpacity)
      .onHover { isHovered = $0 }
      .help("Change this shortcut")
      .accessibilityValue(spoken ?? "")
    } else {
      Button("Add…", action: action).enigmaButtonStyle(.text).accessibilityValue("None").settingsTrailingText()
    }
  }
}
