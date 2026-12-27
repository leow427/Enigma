import AppKit
import Contacts
import CoreServices
import SwiftUI

/// Every macOS permission Enigma asks for, and the shortest way to turn each
/// one on: macOS's own dialog where there is one, the right pane where not.
@MainActor
enum MacPermission: String, CaseIterable {
  case accessibility, screenRecording, fullDiskAccess, contacts, automation

  nonisolated static let messagesBundleID = "com.apple.MobileSMS"
  /// Exact: what a permission lets Enigma read may be sent later, after another card asks.
  static let placeLine = "Turning this on sends nothing by itself."
  static let placeLineForSeveral = "Turning them on sends nothing by itself."

  var title: String {
    switch self {
    case .accessibility: "Accessibility"
    case .screenRecording: "Screen Recording"
    case .fullDiskAccess: "Full Disk Access"
    case .contacts: "Contacts"
    case .automation: "Automation"
    }
  }

  /// The service `tccutil` resets.
  var tccService: String {
    switch self {
    case .accessibility: "Accessibility"
    case .screenRecording: "ScreenCapture"
    case .fullDiskAccess: "SystemPolicyAllFiles"
    case .contacts: "AddressBook"
    case .automation: "AppleEvents"
    }
  }

  /// What to do in System Settings after Turn on…, where macOS has no dialog of its own.
  var nextStep: String? {
    switch self {
    case .screenRecording: "Switch on Enigma in the list, then choose Quit & Reopen."
    case .fullDiskAccess: "Drag Enigma from the Finder window into the list, then switch it on."
    case .accessibility: "Switch on Enigma in the list, then come back."
    case .contacts, .automation: nil
    }
  }

  /// Nil when macOS can't say yet: Automation, while Messages isn't open.
  var isGranted: Bool? {
    switch self {
    case .accessibility: AXIsProcessTrusted()
    case .screenRecording: CGPreflightScreenCaptureAccess()
    case .fullDiskAccess: MessagesPermissionStatus.fullDiskAccess() == true
    case .contacts: CNContactStore.authorizationStatus(for: .contacts) == .authorized
    case .automation:
      switch Self.automationStatus(asking: false) {
      case noErr: true
      case OSStatus(errAEEventNotPermitted): false
      default: nil
      }
    }
  }

  /// Clears an entry an older copy of Enigma left (it can say on and not
  /// apply), then asks macOS: its dialog for Accessibility, Screen Recording,
  /// Contacts and Automation, the pane and Enigma in Finder for Full Disk Access.
  func turnOn() {
    Task {
      // Automation's state is known only once Messages is open, so it's reset there.
      if self != .automation { await Self.resetEntry(self) }
      switch self {
      case .accessibility: SelectionAccessibilityAccess.shared.requestAccess()
      case .screenRecording:
        // Adds Enigma to the list, so turning it on is one switch.
        _ = CGRequestScreenCaptureAccess()
        MacPermissionRows.openScreenSettings()
      case .fullDiskAccess:
        // macOS can't add an app to this list itself: the person drags Enigma in.
        NSWorkspace.shared.open(MessagesPrivacyPane.fullDiskAccess.url)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
      case .contacts:
        let granted = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        if !granted { NSWorkspace.shared.open(MessagesPrivacyPane.contacts.url) }
        NotificationCenter.default.post(name: .macPermissionChanged, object: nil)
      case .automation: await Self.askToControlMessages()
      }
    }
  }

  /// Removes this permission's entry for Enigma. Never in a debug build,
  /// which shares the installed app's bundle ID and would clear its switches.
  static func resetEntry(_ permission: MacPermission) async {
    #if DEBUG
    let mayReset = false
    #else
    let mayReset = !TestHost.isActive
    #endif
    guard mayReset, let id = Bundle.main.bundleIdentifier else { return }
    await run(URL(fileURLWithPath: "/usr/bin/tccutil"), arguments: ["reset", permission.tccService, id])
  }

  /// Runs a tool to its end without holding up the window.
  static func run(_ tool: URL, arguments: [String]) async {
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    await withCheckedContinuation { continuation in
      process.terminationHandler = { _ in continuation.resume() }
      do { try process.run() } catch {
        process.terminationHandler = nil
        continuation.resume()
      }
    }
  }

  /// Only an entry that says no is cleared: a yes would be lost, and an unanswered one has no entry.
  nonisolated static func shouldReset(status: OSStatus) -> Bool { status == OSStatus(errAEEventNotPermitted) }

  /// macOS asks about Automation only while Messages is open, so it opens
  /// hidden for the question and quits again, unless the person has gone to it meanwhile.
  private static func askToControlMessages() async {
    let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: messagesBundleID).isEmpty
    if !wasRunning, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: messagesBundleID) {
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.hides = true
      _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
    var isPersonsOwn = wasRunning
    let watching = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification).sink { note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      if app?.bundleIdentifier == messagesBundleID { isPersonsOwn = true }
    }
    defer { watching.cancel() }
    // Off the main thread, since the answer waits on the person.
    if shouldReset(status: await Task.detached { automationStatus(asking: false) }.value) { await resetEntry(.automation) }
    let status = await Task.detached { automationStatus(asking: true) }.value
    if status != noErr { NSWorkspace.shared.open(MessagesPrivacyPane.automation.url) }
    if !isPersonsOwn {
      NSRunningApplication.runningApplications(withBundleIdentifier: messagesBundleID).first?.terminate()
    }
    NotificationCenter.default.post(name: .macPermissionChanged, object: nil)
  }

  nonisolated private static func automationStatus(asking: Bool) -> OSStatus {
    var target = AEAddressDesc()
    let id = Array(messagesBundleID.utf8)
    guard AECreateDesc(typeApplicationBundleID, id, id.count, &target) == noErr else { return OSStatus(procNotFound) }
    defer { AEDisposeDesc(&target) }
    return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, asking)
  }
}

extension Notification.Name {
  /// A permission's dialog was answered.
  static let macPermissionChanged = Notification.Name("macPermissionChanged")
}

/// After an update from a copy signed differently (before 0.13, Enigma
/// wasn't signed with a Developer ID), macOS keeps the old copy's switches:
/// they say on and don't apply. Once per signer, for someone who used
/// Enigma before, the entries that aren't working are cleared so turning
/// them on works the first time. Working permissions are never touched.
enum PermissionUpdateCleanup {
  static let signerKey = "permissions.signer.v1"

  /// The permissions it cleared, for the card that asks to turn them on again.
  @MainActor
  static func run(defaults: UserDefaults, signer: String?, usedBefore: Bool,
                  isGranted: (MacPermission) -> Bool?, reset: (MacPermission) async -> Void) async -> [MacPermission] {
    guard let signer, defaults.string(forKey: signerKey) != signer else { return [] }
    defaults.set(signer, forKey: signerKey)
    guard usedBefore else { return [] }
    // Automation can't be checked without opening Messages; it asks again on the next send.
    let cleared = [MacPermission.accessibility, .screenRecording, .fullDiskAccess, .contacts]
      .filter { isGranted($0) == false }
    for permission in cleared { await reset(permission) }
    return cleared
  }

  /// The team that signed this copy, or nil for an unsigned or ad hoc build.
  static func currentSigner() -> String? {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
    else { return nil }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
  }
}

/// Once after an update cleared old switches: which to turn on again.
struct PermissionsAgainCard: View {
  let permissions: [MacPermission]
  let openPermissions: () -> Void
  let dismiss: () -> Void

  var body: some View {
    EnigmaOfferCard(title: "Turn these on again?",
                    text: "\(ListFormatter.localizedString(byJoining: permissions.map(\.title))). After an update like this one, macOS needs you to turn on the ones you use.",
                    place: permissions.count == 1 ? MacPermission.placeLine : MacPermission.placeLineForSeveral, answers: [
      EnigmaAnswer(title: "Not now", action: dismiss),
      EnigmaAnswer(title: "Turn on…", action: openPermissions),
    ])
    .enigmaTestMarker("Permissions again")
  }
}

/// Every permission's state, for Settings' rows and its sidebar. Opening System Settings grants
/// nothing, so they're checked again whenever Enigma comes back.
@MainActor
final class MacPermissionState: ObservableObject {
  @Published private var statuses: [MacPermission: MacPermissionStatus] = [:]
  private let check: (MacPermission) -> Bool?

  init(_ check: @escaping (MacPermission) -> Bool? = { $0.isGranted }) {
    self.check = check
    refresh()
  }

  func status(_ permission: MacPermission) -> MacPermissionStatus { statuses[permission] ?? .unknown }

  /// Nil for one macOS can't say yet.
  func isGranted(_ permission: MacPermission) -> Bool? {
    switch status(permission) {
    case .on: true
    case .off, .waiting, .needsReopen: false
    case .unknown: nil
    }
  }

  func refresh() {
    let now = Dictionary(uniqueKeysWithValues: MacPermission.allCases.map { ($0, status($0).checked(check($0))) })
    if now != statuses { statuses = now }
  }

  /// Turn on… was pressed.
  func hasAsked(_ permission: MacPermission) {
    guard status(permission) == .off else { return }
    statuses[permission] = permission == .screenRecording ? .needsReopen : .waiting
  }

  /// What to do in System Settings, once Turn on… has opened it and the permission is still off.
  func nextStep(_ permission: MacPermission) -> String? {
    switch status(permission) {
    case .waiting, .needsReopen: permission.nextStep
    case .on, .off, .unknown: nil
    }
  }
}

extension View {
  /// Checks the permissions again whenever they may have changed while the window can be seen.
  func refreshesPermissions(_ permissions: MacPermissionState) -> some View {
    refreshesFromMacOS {
      SelectionAccessibilityAccess.shared.refresh()
      permissions.refresh()
    }
  }

  /// Runs `refresh` whenever something set in System Settings may have changed while the window can be seen.
  func refreshesFromMacOS(_ refresh: @escaping @MainActor () -> Void) -> some View { modifier(MacOSRefresh(refresh: refresh)) }
}

private struct MacOSRefresh: ViewModifier {
  let refresh: @MainActor () -> Void
  // A closed Settings window keeps its views, and they'd check on every app switch.
  @State private var isVisible = false

  func body(content: Content) -> some View {
    content
      .background(EnigmaWindowVisibilityReader { visible in
        isVisible = visible
        if visible { refresh() }
      })
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if isVisible { refresh() } }
      .onReceive(NotificationCenter.default.publisher(for: .macPermissionChanged)) { _ in refresh() }
      .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
        if isVisible { refresh() }
      }
  }
}

/// A permission as a line in Settings: on, or off with Turn on… and then what to do next.
struct MacPermissionRow: View {
  static let unknownNote = "Checked when Messages is open."
  let permission: MacPermission
  let subtitle: String
  @ObservedObject var permissions: MacPermissionState

  init(_ permission: MacPermission, subtitle: String, permissions: MacPermissionState) {
    self.permission = permission
    self.subtitle = subtitle
    self.permissions = permissions
  }

  var body: some View {
    let isGranted = permissions.isGranted(permission)
    // Only Automation is ever unknown, while Messages isn't open.
    EnigmaRow(permission.title, subtitle: permissions.nextStep(permission) ?? (isGranted == nil ? "\(subtitle) \(Self.unknownNote)" : subtitle)) {
      if isGranted == true {
        EnigmaStatusLine(.on, "on")
      } else {
        MacPermissionRows.button(for: permission, in: permissions)
      }
    }
  }
}

/// What the permission rows, the tour and Help share.
@MainActor
enum MacPermissionRows {
  static func openScreenSettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
  }

  /// What a row offers for a permission that isn't on: Turn on…, or reopening Enigma where that's what is left.
  @ViewBuilder static func button(for permission: MacPermission, in permissions: MacPermissionState) -> some View {
    if permissions.status(permission) == .needsReopen {
      Button("Reopen Enigma") { AppRelaunch.askThenRestart() }
        .enigmaButtonStyle(.secondary)
        .enigmaTestMarker("Reopen Enigma")
    } else {
      turnOnButton(permission, needsAttention: permissions.isGranted(permission) == false) { permissions.hasAsked(permission) }
    }
  }

  /// Turn on… for a permission that's off, with an `!` where that keeps something from working.
  static func turnOnButton(_ permission: MacPermission, needsAttention: Bool = false, pressed: @escaping () -> Void = {}) -> some View {
    Button {
      pressed()
      permission.turnOn()
    } label: {
      TurnOnLabel(needsAttention: needsAttention)
    }
    .enigmaButtonStyle(.secondary)
    .accessibilityLabel("Turn on \(permission.title)")
    .enigmaTestMarker("Turn on \(permission.title)")
  }
}

private struct TurnOnLabel: View {
  let needsAttention: Bool
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    HStack(spacing: 6) {
      if needsAttention { Text("!").fontWeight(.bold).foregroundStyle(palette.attention.color) }
      Text("Turn on…")
    }
  }
}
