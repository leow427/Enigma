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

  /// macOS takes an app that leaves the Dock out of the front, and its windows with it, so the window with
  /// the switch in it is put back.
  static func changePolicy(to policy: NSApplication.ActivationPolicy) {
    let window = NSApp.keyWindow
    let wasActive = NSApp.isActive
    NSApp.setActivationPolicy(policy)
    guard let window else { return }
    DispatchQueue.main.async {
      if wasActive { NSApp.activate(ignoringOtherApps: true) }
      window.makeKeyAndOrderFront(nil)
    }
  }
}
