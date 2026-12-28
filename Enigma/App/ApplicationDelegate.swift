import AppKit
import SwiftUI

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private var menuBarController: MenuBarController?
  private var panelController: SpotlightPanelController?
  private var modifierShortcuts: ModifierShortcutMonitor?
  private var shortcutHotKeys: ShortcutHotKeys?
  private var settingsWindowController: SettingsWindowController?
  private(set) var bugReportWindowController: SettingsWindowController?
  private var crashReportWindowController: SettingsWindowController?
  /// Never saved.
  private var bugReportDraft: BugReport?
  private var subscriptionRefreshTask: Task<Void, Never>?
  private let dockIcon = DockIcon()

  override init() {
    super.init()
  }

  init(
    panelController: SpotlightPanelController,
    settingsWindowController: SettingsWindowController
  ) {
    self.panelController = panelController
    self.settingsWindowController = settingsWindowController
    super.init()
  }

  #if DEBUG
  /// Set by scripts/verify-xcode.sh (TEST_RUNNER_ENIGMA_BACKGROUND_TESTS=1). CI, and Xcode with the
  /// Enigma plan, keep the foreground host that the timing-sensitive UI tests were tuned for.
  static var runsTestsInBackground: Bool {
    runsTestsWithoutWindows
      || TestHost.isActive && ProcessInfo.processInfo.environment["ENIGMA_BACKGROUND_TESTS"] == "1"
  }
  /// Set by the EnigmaHeadless test plan, whose tests show nothing.
  static var runsTestsWithoutWindows: Bool {
    TestHost.isActive && ProcessInfo.processInfo.environment["ENIGMA_HEADLESS_TESTS"] == "1"
  }
  private var appActiveBeforeTests: NSRunningApplication?

  func applicationWillFinishLaunching(_ notification: Notification) {
    // Keep a local test host out of the Dock and hand focus back to the app the
    // developer was using, so a test run does not take over the Mac.
    // Without windows it has no reason to come to the front, so macOS is told not to allow it.
    guard Self.runsTestsInBackground else { return }
    NSApp.setActivationPolicy(Self.runsTestsWithoutWindows ? .prohibited : .accessory)
    let frontmost = NSWorkspace.shared.frontmostApplication
    if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      appActiveBeforeTests = frontmost
    }
  }
  #endif

  func applicationDidFinishLaunching(_ notification: Notification) {
    // Hosted unit tests create their own controllers and credential fixtures.
    // Starting the real panel here can prompt for personal Keychain entries and
    // show first-run onboarding before XCTest has started executing tests.
    #if DEBUG
    if TestHost.isActive {
      if NSApp.isActive, let appActiveBeforeTests {
        NSApp.yieldActivation(to: appActiveBeforeTests)
        appActiveBeforeTests.activate()
      }
      return
    }
    #endif
    let isLogin = LoginItem.openedEnigma()
    EnigmaLog.event("Enigma \(AppUpdater.versionText(info: Bundle.main.infoDictionary ?? [:])) launched\(isLogin ? " at login" : "")")
    // Before the updater or anything else uses the network.
    NetworkDiskCache.turnOffAndClear()
    Task.detached(priority: .utility) {
      OrphanedServers.reap()
      LocalModelInstallationStore().removeAbandonedStaging()
      LocalModelInstallationStore().excludeCataloguePackagesFromBackup()
    }
    let launch = Date()
    Task.detached(priority: .utility) {
      ScreenCaptureService.removeLeftovers()
      ApplicationMover.removeLeftovers(beside: Bundle.main.bundleURL)
      ClaudeCodeRuntime.live.removePromptFiles(before: launch)
    }
    dockIcon.follow(.shared)
    SystemSettingsWindowOrder.shared.start()
    // A copy outside Applications cannot update; offer to move it before anything starts.
    // At login nothing may show, so that waits, and a second copy goes without showing the first.
    if !isLogin, MoveToApplicationsPrompt.runIfNeeded() { return }
    if SingleCopy.yieldsToRunningCopy(quietly: isLogin) { return }
    AppUpdater.shared.start()
    // In the background, alongside startup: tidy or upgrade the built-in Codex
    // (new Codex processes prefer the pinned folder, and cleanup only runs once it
    // exists), and ask the shell for whichever of Codex and Claude Code the usual folders
    // don't have, so the synchronous lookups find Node-manager installs from the start.
    Task.detached(priority: .utility) {
      await CodexRuntime.maintainAtLaunch()
    }
    Task.detached(priority: .utility) {
      await LoginShellToolLookup.shared.resolveMissing([
        ("codex", CodexRuntimeConfiguration.executableURL() != nil), ("claude", ClaudeCodeRuntime.executableURL() != nil),
      ])
    }
    // The cached lists say which Codex models take images before anything refreshes them.
    Task { await CloudSettingsModel.shared.loadCachedModels() }
    // Shortly after launch and then daily: refresh the subscription routes' model lists
    // and keep Enigma's Codex current for people who use ChatGPT.
    let subscriptionRefresh = SubscriptionModelRefresh.live()
    subscriptionRefreshTask = Task.detached(priority: .utility) {
      await DailySchedule().run { await subscriptionRefresh.run() }
    }
    NotificationCenter.default.addObserver(self, selector: #selector(replayWelcomeSetup),
      name: .welcomeSetupRequested, object: nil)
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(openRequestedSettings(_:)),
      name: .settingsRequested,
      object: nil
    )
    NotificationCenter.default.addObserver(self, selector: #selector(openRequestedReport(_:)),
      name: .bugReportRequested, object: nil)

    let panelController = SpotlightPanelController(welcomeSetup: .shared)
    let waitingReply = WaitingReply(moments: ChatViewModel.shared.waitingMoments, isShown: { panelController.isVisible })
    panelController.hasWaitingReply = { waitingReply.isWaiting }
    let menuBarController = MenuBarController(panelController: panelController, updater: .shared, waitingReply: waitingReply)
    menuBarController.install()
    AppUpdater.shared.confirmsRestart = { panelController.unfinishedWork().confirmsRestart() }
    AppRelaunch.confirms = { panelController.unfinishedWork().confirmsRestart(forUpdate: false) }

    // Each global action fires from whichever kind of shortcut
    // Settings → Shortcuts gave it. With "Same as summon", the summon
    // shortcut asks about a fresh selection and otherwise opens Enigma.
    let summon: @MainActor () -> Void = { [weak self] in
      self?.modifierShortcuts?.reset()
      if ShortcutStore.shared.selectionSameAsSummon { panelController.summonOrSelect() } else { panelController.summon() }
    }
    let select: @MainActor () -> Void = { panelController.summonSelectionContext() }
    let modifierShortcuts = ModifierShortcutMonitor(summon: summon, selection: select)
    modifierShortcuts.start()
    self.modifierShortcuts = modifierShortcuts
    let shortcutHotKeys = ShortcutHotKeys(handlers: [.summon: summon, .selection: select])
    shortcutHotKeys.start()
    self.shortcutHotKeys = shortcutHotKeys

    self.panelController = panelController
    self.menuBarController = menuBarController

    panelController.launch(atLogin: isLogin)
    Task { await CrashOffers.shared.lookAfterLaunch() }
    // Asks macOS whether Enigma opens at login, for what it does with it at logout.
    Task { LoginItem.shared.refresh() }
  }

  /// Opening Enigma again from Finder, Spotlight or Launchpad, by a second copy, or from its Dock icon if it
  /// has one: with a menu bar icon a notch can hide, it's the way back. No panel yet means launch is still
  /// asking about Applications.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    panelController?.show()
    return false
  }

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { menuBarController?.makeDockMenu() }

  func applicationWillTerminate(_ notification: Notification) {
    // First, so nothing below can lose the last words of a reply.
    // Without a panel, launch stopped before any chat was opened.
    if !TestHost.isActive, panelController != nil { ChatViewModel.shared.saveBeforeQuit() }
    SelectionClipboardLoan.restoreNow()
    if !TestHost.isActive { ClaudeCodeRuntime.live.removePromptFiles() }
    NotificationCenter.default.removeObserver(self)
    subscriptionRefreshTask?.cancel()
    modifierShortcuts?.stop()
    shortcutHotKeys?.stop()
    // Without this line, the last launch in the log ended some other way.
    EnigmaLog.event("Enigma quit")
    EnigmaLog.shared.flush()
  }

  @objc func replayWelcomeSetup() {
    guard ChatViewModel.shared.canChangeModels, panelController?.isCapturingScreen != true else { return }
    settingsWindowController?.window?.orderOut(nil)
    WelcomeSetup.shared.replay()
    // After setup is up, so the window goes straight from the tour's size to setup's and keeps its own.
    if GuidedTour.shared.isActive { GuidedTour.shared.requestFinish() }
    panelController?.show()
  }

  @objc private func openRequestedSettings(_ notification: Notification) {
    openSettings(destination: SettingsView.SettingsDestination.requested(notification.object),
                 opensAdvanced: SettingsView.SettingsDestination.opensAdvanced(notification.object))
  }

  @objc private func openRequestedReport(_ notification: Notification) {
    if let crash = notification.object as? CrashReport { openCrashReport(crash) } else { openBugReport() }
  }

  /// A window of its own, so an unsent bug report stays as it was.
  private func openCrashReport(_ crash: CrashReport) {
    guard panelController?.isCapturingScreen != true else { return }
    crashReportWindowController?.close()
    crashReportWindowController = makeBugReportWindow(crash: crash)
    crashReportWindowController?.showSettings()
  }

  /// The bug report form in its own window, like Settings: the open one keeps its draft, and a closed
  /// one's comes back until Enigma quits.
  func openBugReport() {
    guard panelController?.isCapturingScreen != true else { return }
    let window = bugReportWindowController?.window
    if window?.isVisible != true, window?.isMiniaturized != true {
      bugReportWindowController = makeBugReportWindow()
    }
    bugReportWindowController?.showSettings()
  }

  /// A new form's window, not shown yet. One about a crash neither starts from the kept draft nor becomes it.
  func makeBugReportWindow(crash: CrashReport? = nil) -> SettingsWindowController {
    // Each form closes its own window, never a newer one.
    weak var controller: SettingsWindowController?
    let close: @MainActor () -> Void = { controller?.close() }
    let draft = crash.map { BugReport(crash: $0) } ?? bugReportDraft ?? BugReport()
    // Made here: inside the content below, `self` would be held to make the weak reference.
    let keepDraft: (BugReport?) -> Void = crash == nil ? { [weak self] in self?.bugReportDraft = $0 } : { _ in }
    let newController = SettingsWindowController(contentView: NSHostingView(
      rootView: SettingsWindowContent(appearance: .shared) {
        BugReportView(chat: .shared, diagnostics: .current(),
                      recipient: BugReport.recipient(info: Bundle.main.infoDictionary ?? [:]),
                      endpoint: BugReport.endpoint(info: Bundle.main.infoDictionary ?? [:]),
                      draft: draft, close: close,
                      composed: { controller?.window?.level = .normal },
                      keepDraft: keepDraft)
      }), size: BugReportView.size, heightKey: nil)
    newController.window?.title = crash == nil ? "Report a Bug" : "Report a Crash"
    controller = newController
    return newController
  }

  func openSettings(destination: SettingsView.SettingsDestination? = nil, opensAdvanced: Bool = false) {
    guard panelController?.isCapturingScreen != true else { return }
    if settingsWindowController == nil {
      settingsWindowController = SettingsWindowController()
    }
    settingsWindowController?.showSettings(destination: destination, opensAdvanced: opensAdvanced)
  }
}
