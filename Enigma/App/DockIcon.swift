import AppKit
import Combine

/// Whether Enigma is in the Dock, which also puts it in ⌘Tab and gives it menus while it's in front.
/// `LSUIElement` keeps the icon away until launch gets here, so none flashes while the setting is off.
@MainActor
final class DockIcon {
  private let setPolicy: @MainActor (NSApplication.ActivationPolicy) -> Void
  private var observation: AnyCancellable?

  init(setPolicy: @escaping @MainActor (NSApplication.ActivationPolicy) -> Void = DockIcon.changePolicy) {
    self.setPolicy = setPolicy
  }

  /// Applies the setting now, and again at once whenever it changes.
  func follow(_ preferences: StartPreferences) {
    observation = preferences.$showsInDock.removeDuplicates().sink { [setPolicy] shows in
      MainActor.assumeIsolated { setPolicy(shows ? .regular : .accessory) }
    }
  }

  /// macOS takes an app that leaves the Dock out of the front, so it comes back, with the window the switch
  /// is in.
  static func changePolicy(to policy: NSApplication.ActivationPolicy) {
    let window = NSApp.keyWindow
    let wasActive = NSApp.isActive
    NSApp.setActivationPolicy(policy)
    guard wasActive || window != nil else { return }
    Task {
      if wasActive {
        if policy == .regular { await leaveTheFront() }
        NSApp.activate(ignoringOtherApps: true)
      }
      window?.makeKeyAndOrderFront(nil)
    }
  }

  /// An app that joins the Dock while it's in front gets its menus only when it next comes to the front. The
  /// Dock takes its place for a moment, since it has no window or menus to show.
  private static func leaveTheFront() async {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.activate()
    for _ in 0..<30 where NSApp.isActive { try? await Task.sleep(for: .milliseconds(10)) }
  }
}
