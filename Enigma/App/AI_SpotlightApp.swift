import AppKit
import Combine
import SwiftUI

@main
struct EnigmaApp: App {
  @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var applicationDelegate

  var body: some Scene {
    Settings {
      SettingsWindowContent(appearance: .shared)
    }
    .commands {
      // These menus show while Enigma is in the Dock. macOS's About panel would open behind the chat window.
      CommandGroup(replacing: .appInfo) {
        Button("About Enigma") {
          NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.about)
        }
      }
      // Help is in the sidebar. The menu's own item only says there is none.
      CommandGroup(replacing: .help) {}
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") {
          NotificationCenter.default.post(name: .settingsRequested, object: nil)
        }
        .keyboardShortcut(",", modifiers: .command)
      }
    }
  }
}

/// The Settings window keeps the appearance its controller gives it. The
/// SwiftUI content's color-scheme preference also sets the window's
/// appearance, but a step behind the setting, so it's ignored once locked.
final class SettingsWindow: NSWindow {
  private var isAppearanceLocked = false
  private var lockedAppearance: NSAppearance?

  func lockAppearance(_ appearance: NSAppearance?) {
    lockedAppearance = appearance
    isAppearanceLocked = true
    super.appearance = appearance
  }

  override var appearance: NSAppearance? {
    get { super.appearance }
    set { super.appearance = isAppearanceLocked ? lockedAppearance : newValue }
  }

  /// ⌘W, which has no menu to come from: Enigma has no Window menu.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if super.performKeyEquivalent(with: event) { return true }
    guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
          event.charactersIgnoringModifiers?.lowercased() == "w" else { return false }
    performClose(nil)
    return true
  }
}

@MainActor
final class SettingsWindowController: NSWindowController {
  /// The smallest it gets, and how it first opens. It grows downward only.
  static let contentSize = SettingsView.windowSize
  static let heightKey = "settings.window.height"
  private let appearance: EnigmaAppearancePreference
  private var observations: Set<AnyCancellable> = []

  convenience init() {
    self.init(contentView: NSHostingView(rootView: SettingsWindowContent(appearance: .shared)))
  }

  /// The window's look follows `appearance` while it's open. `size` is the area below the title bar.
  /// Its height is saved under `heightKey`, or not at all.
  init(contentView: NSView, appearance: EnigmaAppearancePreference = .shared,
       size: CGSize = SettingsWindowController.contentSize, heightKey: String? = SettingsWindowController.heightKey) {
    self.appearance = appearance
    let window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Enigma Settings"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    // Backgrounds run under the title bar. SwiftUI still lays the content out
    // below it, so the area under it stays `size`. Changing the style
    // resizes the window, so put the frame back.
    let frame = window.frame
    window.styleMask.insert(.fullSizeContentView)
    window.setFrame(frame, display: false)
    // Apply the same best-effort capture exclusion as the chat panel.
    window.sharingType = .none
    // Match the chat panel's level so Settings can appear in front without hiding it.
    window.level = .floating
    // It opens on the Space in use, not the one it was left on.
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.isReleasedWhenClosed = false
    window.contentView = contentView
    window.minSize = frame.size
    window.maxSize = NSSize(width: frame.width, height: .greatestFiniteMagnitude)
    super.init(window: window)
    apply(appearance.appearance)
    let height = Self.height(saved: heightKey.map(EnigmaStorage.defaults.double) ?? 0, smallest: frame.height,
                             screen: (window.screen ?? .main)?.visibleFrame.height)
    if height > frame.height { window.setFrame(NSRect(origin: frame.origin, size: NSSize(width: frame.width, height: height)), display: false) }
    window.center()
    if let heightKey {
      NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification, object: window)
        .sink { notification in
          guard let window = notification.object as? NSWindow else { return }
          EnigmaStorage.defaults.set(Double(window.frame.height), forKey: heightKey)
        }
        .store(in: &observations)
    }
    // Published values arrive before they're stored; apply them once they are,
    // on the next turn of the main queue, so SwiftUI sees the change first.
    appearance.$appearance.dropFirst().removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self else { return }
        apply(self.appearance.appearance)
      }
      .store(in: &observations)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// The height it was left at, when that still fits the screen.
  static func height(saved: Double, smallest: CGFloat, screen: CGFloat?) -> CGFloat {
    max(smallest, min(CGFloat(saved), screen ?? .greatestFiniteMagnitude))
  }

  /// The window follows the appearance setting and draws the palette's background.
  private func apply(_ appearance: EnigmaAppearance) {
    guard let window = window as? SettingsWindow else { return }
    window.lockAppearance(appearance.windowAppearance)
    window.backgroundColor = EnigmaAppearance.windowBackground
  }

  func showSettings(destination: SettingsView.SettingsDestination? = nil, opensAdvanced: Bool = false) {
    // The chat's standalone NSHostingView has no SwiftUI settings-scene action.
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    // Only from the Dock: macOS answers a little later by showing the window, even one closed since.
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
    if let destination {
      window?.contentView?.layoutSubtreeIfNeeded()
      NotificationCenter.default.post(name: .settingsDestinationRequested, object: opensAdvanced
        ? SettingsView.SettingsRequest(destination: destination, opensAdvanced: true) as Any : destination as Any)
    }
  }
}
