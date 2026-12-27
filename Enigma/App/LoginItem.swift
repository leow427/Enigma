import AppKit
import ServiceManagement

/// Whether macOS opens Enigma when someone logs in. macOS keeps the answer, because people can also change it
/// in System Settings → General → Login Items.
@MainActor
final class LoginItem: ObservableObject {
  /// What this needs of macOS.
  struct Service {
    var status: @MainActor () -> SMAppService.Status
    var register: @MainActor () throws -> Void
    var unregister: @MainActor () throws -> Void
    var openSettings: @MainActor () -> Void
    /// Whether macOS may also open Enigma at login because it was open at logout.
    var setReopens: @MainActor (Bool) -> Void

    static let mainApp = Service(
      status: { SMAppService.mainApp.status },
      register: { try SMAppService.mainApp.register() },
      unregister: { try SMAppService.mainApp.unregister() },
      openSettings: { SMAppService.openSystemSettingsLoginItems() },
      setReopens: { $0 ? NSApp.enableRelaunchOnLogin() : NSApp.disableRelaunchOnLogin() })
    /// The test host has the installed app's bundle ID, so it would change that one's login item.
    static let none = Service(status: { .notRegistered }, register: {}, unregister: {}, openSettings: {}, setReopens: { _ in })
  }

  static let shared = LoginItem(service: TestHost.isActive ? .none : .mainApp, isInApplications:
    InstallLocation.isInApplicationsFolder(Bundle.main.bundleURL, homeDirectory: FileManager.default.homeDirectoryForCurrentUser))

  @Published private var status: SMAppService.Status
  /// Why macOS refused the last change.
  @Published private(set) var problem: String?
  private let service: Service
  private let isInApplications: Bool
  private var reopens = true

  init(service: Service, isInApplications: Bool) {
    self.service = service
    self.isInApplications = isInApplications
    status = service.status()
    followReopening()
  }

  var isOn: Bool { status == .enabled }
  /// Turned off in System Settings, where only the person can allow it again.
  var needsApproval: Bool { status == .requiresApproval }
  /// A login item must not point at a copy in Downloads. One that's on can be turned off from anywhere.
  var canChange: Bool { isInApplications || isOn }

  /// The line under the switch.
  var note: String {
    if let problem { return problem }
    if needsApproval { return "Turned off in System Settings. Allow Enigma there." }
    if !canChange { return "Move Enigma to your Applications folder first." }
    return "Enigma starts with your Mac, without opening its window."
  }

  func turn(on: Bool) {
    problem = nil
    var reason: String?
    do { try on ? service.register() : service.unregister() } catch { reason = error.localizedDescription }
    refresh()
    if on, needsApproval { service.openSettings(); return }
    guard isOn != on else { return }
    problem = ["macOS didn’t turn this \(on ? "on" : "off").", reason].compactMap(\.self).joined(separator: " ")
  }

  func openSettings() { service.openSettings() }

  /// Asks macOS again, since it can change outside Enigma.
  func refresh() {
    let now = service.status()
    guard now != status else { return }
    status = now
    problem = nil
    followReopening()
  }

  /// macOS also reopens what was open at logout, as an ordinary launch that would show the window. While
  /// this is on, only the login item opens Enigma.
  private func followReopening() {
    guard reopens == isOn else { return }
    reopens = !isOn
    service.setReopens(reopens)
  }

  /// Whether macOS opened Enigma because someone logged in. Only the launch event says so, so read it before
  /// launch does anything else.
  static func openedEnigma(_ event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent) -> Bool {
    event?.eventID == AEEventID(kAEOpenApplication)
      && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
  }
}
