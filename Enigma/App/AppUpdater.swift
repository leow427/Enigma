import AppKit

/// An update Sparkle has found, as the menu bar offers it.
struct PendingUpdate: Equatable {
  enum Stage: Equatable { case readyToInstall, available }

  /// The display version, e.g. "0.10.1".
  let version: String
  let stage: Stage

  var menuTitle: String {
    switch stage {
    case .readyToInstall: "Restart to Update to \(version)"
    case .available: "Update to \(version) Available…"
    }
  }

  /// The top bar's button: a downloaded update restarts Enigma at once.
  var buttonTitle: String { stage == .readyToInstall ? "Restart to update" : "Update available" }
  var buttonHelp: String {
    stage == .readyToInstall ? "Quit Enigma, install \(version) and open it again" : "See what's new and install \(version)"
  }
}

/// What restarting now would cost, asked about before an update restarts Enigma.
struct UnfinishedWork: Equatable {
  var isReplying = false
  /// Without a reply, as in an Undo.
  var isChangingFiles = false
  var isInstallingModel = false
  var isTemporaryChat = false
  var hasUnsentMessage = false

  static let title = "Restart to update now?"
  static let reopenTitle = "Reopen Enigma now?"

  /// Nil when nothing would be lost.
  var warning: String? { losses.map { $0 + " The update also installs when you quit Enigma." } }

  /// What quitting now would lose, or nil.
  var losses: String? {
    let losses = [
      isReplying ? "The reply being written will stop." : nil,
      isChangingFiles ? "The change being made to your files may stop partway." : nil,
      isInstallingModel ? "The model download or install will stop." : nil,
      isTemporaryChat ? "The temporary chat will be gone." : nil,
      hasUnsentMessage ? "The message you haven't sent will be cleared." : nil,
    ].compactMap { $0 }
    return losses.isEmpty ? nil : losses.joined(separator: " ")
  }

  /// Asks only when something would be lost.
  @MainActor func confirmsRestart(forUpdate: Bool = true) -> Bool {
    guard let warning = forUpdate ? warning : losses else { return true }
    NSApp.activate()
    let alert = NSAlert()
    alert.messageText = forUpdate ? Self.title : Self.reopenTitle
    alert.informativeText = warning
    alert.addButton(withTitle: forUpdate ? "Restart" : "Reopen")
    alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
    let restarts = alert.runModal() == .alertFirstButtonReturn
    if !restarts { NotificationCenter.default.post(name: .windowOrderedOut, object: nil) }
    return restarts
  }
}

/// What `AppUpdater` drives. Only `SparkleUpdaterBackend` talks to Sparkle; tests use a fake.
@MainActor protocol AppUpdaterBackend: AnyObject {
  var automaticallyChecksForUpdates: Bool { get set }
  var automaticallyDownloadsUpdates: Bool { get set }
  var lastUpdateCheckDate: Date? { get }
  func start(reportingTo updater: AppUpdater)
  func checkForUpdates()
}

/// The update state the menu bar and Settings read and drive. It holds no Sparkle types.
@MainActor final class AppUpdater: ObservableObject {
  /// The app's updater. Sparkle starts only when the app calls `start()` after launch.
  static let shared = AppUpdater(backend: SparkleUpdaterBackend())

  @Published private(set) var canCheckForUpdates = false
  @Published private(set) var pendingUpdate: PendingUpdate?
  @Published private(set) var lastUpdateCheckDate: Date?

  private let backend: any AppUpdaterBackend
  private var hasStarted = false
  private var installPendingUpdate: (@MainActor () -> Void)?
  /// Asks before a restart that would lose work. Set at launch.
  var confirmsRestart: @MainActor () -> Bool = { true }

  init(backend: any AppUpdaterBackend) {
    self.backend = backend
  }

  var automaticallyChecksForUpdates: Bool {
    get { backend.automaticallyChecksForUpdates }
    set {
      objectWillChange.send()
      backend.automaticallyChecksForUpdates = newValue
    }
  }

  var automaticallyDownloadsUpdates: Bool {
    get { backend.automaticallyDownloadsUpdates }
    set {
      objectWillChange.send()
      backend.automaticallyDownloadsUpdates = newValue
    }
  }

  func start() {
    guard !hasStarted else { return }
    hasStarted = true
    backend.start(reportingTo: self)
    lastUpdateCheckDate = backend.lastUpdateCheckDate
  }

  func checkForUpdates() {
    backend.checkForUpdates()
  }

  /// Installs a downloaded update now (once), or hands an available one back to Sparkle.
  /// `asks` is false where the user has just agreed to a restart.
  func performPendingUpdate(asks: Bool = true) {
    switch pendingUpdate?.stage {
    case .readyToInstall:
      if asks, !confirmsRestart() { return }
      let install = installPendingUpdate
      installPendingUpdate = nil
      pendingUpdate = nil
      install?()
    case .available:
      backend.checkForUpdates()
    case nil:
      break
    }
  }

  // MARK: Called by the backend

  func backendCanCheckChanged(_ canCheck: Bool) {
    canCheckForUpdates = canCheck
  }

  func backendUpdateReady(version: String, install: @escaping @MainActor () -> Void) {
    installPendingUpdate = install
    pendingUpdate = PendingUpdate(version: version, stage: .readyToInstall)
  }

  func backendUpdateAvailable(version: String) {
    // A downloaded update waiting to install is the stronger offer; keep it.
    guard pendingUpdate?.stage != .readyToInstall else { return }
    pendingUpdate = PendingUpdate(version: version, stage: .available)
  }

  /// Sparkle's update session ended: an available update goes, a downloaded one stays until it installs.
  func backendSessionEnded() {
    if pendingUpdate?.stage == .available {
      pendingUpdate = nil
    }
  }

  /// Sparkle changed a setting itself, e.g. from its update alert's checkbox; redraw what reads it.
  func backendSettingsChanged() {
    objectWillChange.send()
  }

  func backendCheckFinished() {
    lastUpdateCheckDate = backend.lastUpdateCheckDate
  }

  // MARK: Text

  static func versionText(info: [String: Any]) -> String {
    guard let short = info["CFBundleShortVersionString"] as? String,
          let build = info["CFBundleVersion"] as? String else { return "Unknown version" }
    return "\(short) (\(build))"
  }

  /// The Version row's second half. While a downloaded update waits, Sparkle can't check, so it says
  /// what to do instead.
  static func statusText(pending: PendingUpdate?, lastChecked: Date?, now: Date, locale: Locale) -> String {
    if let pending, pending.stage == .readyToInstall { return "\(pending.version) is ready. Restart to update." }
    return lastCheckedText(lastChecked, now: now, locale: locale)
  }

  static func lastCheckedText(_ date: Date?, now: Date, locale: Locale) -> String {
    guard let date else { return "Not checked yet" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    formatter.locale = locale
    return "Last checked " + formatter.localizedString(for: date, relativeTo: now)
  }
}
