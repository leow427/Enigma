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
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") {
          NotificationCenter.default.post(name: .settingsRequested, object: nil)
        }
        .keyboardShortcut(",", modifiers: .command)
      }
    }
  }
}

/// How the Settings window itself looks: it follows the appearance setting,
/// draws the palette's background, and lets its backgrounds run under the
/// transparent title bar, whose title is hidden. The content still lays out
/// below the title bar, so the window keeps its size.
struct SettingsWindowChrome: Equatable {
  let appearanceName: NSAppearance.Name?

  static func chrome(appearance: EnigmaAppearance) -> SettingsWindowChrome {
    SettingsWindowChrome(appearanceName: appearance.windowAppearanceName)
  }

  @MainActor var backgroundColor: NSColor { EnigmaAppearance.windowBackground }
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
}

@MainActor
final class SettingsWindowController: NSWindowController {
  /// The smallest it gets, and how it first opens. It grows downward only.
  static let contentSize = NSSize(width: 820, height: 680)
  static let heightKey = "settings.window.height"
  private let appearance: EnigmaAppearancePreference
  private var observations: Set<AnyCancellable> = []

  convenience init() {
    self.init(contentView: Self.hostingView(SettingsWindowContent(appearance: .shared)))
  }

  static func hostingView<Content: View>(_ content: Content) -> NSView {
    NSHostingView(rootView: content)
  }

  /// The window's look follows `appearance` while it's open.
  init(contentView: NSView, appearance: EnigmaAppearancePreference = .shared) {
    self.appearance = appearance
    let window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: Self.contentSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Enigma Settings"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    // Backgrounds run under the title bar. SwiftUI still lays the content out
    // below it, so the area under it stays 820 × 680. Changing the style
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
    apply(.chrome(appearance: appearance.appearance))
    let height = Self.height(saved: EnigmaStorage.defaults.double(forKey: Self.heightKey), smallest: frame.height,
                             screen: (window.screen ?? .main)?.visibleFrame.height)
    if height > frame.height { window.setFrame(NSRect(origin: frame.origin, size: NSSize(width: frame.width, height: height)), display: false) }
    window.center()
    NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification, object: window)
      .sink { notification in
        guard let window = notification.object as? NSWindow else { return }
        EnigmaStorage.defaults.set(Double(window.frame.height), forKey: Self.heightKey)
      }
      .store(in: &observations)
    // Published values arrive before they're stored; apply them once they are,
    // on the next turn of the main queue, so SwiftUI sees the change first.
    appearance.$appearance.dropFirst().removeDuplicates()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        guard let self else { return }
        apply(.chrome(appearance: self.appearance.appearance))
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

  private func apply(_ chrome: SettingsWindowChrome) {
    guard let window = window as? SettingsWindow else { return }
    window.lockAppearance(chrome.appearanceName.flatMap(NSAppearance.init(named:)))
    window.backgroundColor = chrome.backgroundColor
  }

  func showSettings(destination: SettingsView.SettingsDestination? = nil, opensAdvanced: Bool = false) {
    // The chat's standalone NSHostingView has no SwiftUI settings-scene action.
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    window?.deminiaturize(nil)
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
    if let destination {
      window?.contentView?.layoutSubtreeIfNeeded()
      NotificationCenter.default.post(name: .settingsDestinationRequested, object: opensAdvanced
        ? SettingsView.SettingsRequest(destination: destination, opensAdvanced: true) as Any : destination as Any)
    }
  }
}
