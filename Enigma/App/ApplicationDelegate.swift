import AppKit
import SwiftUI

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private var menuBarController: MenuBarController?
  private var panelController: SpotlightPanelController?
  private var panelShortcut: PanelShortcutMonitor?
  private var selectionShortcut: SelectionShortcutMonitor?
  /// The other kinds each action can be set to in Settings → Shortcuts.
  private var selectionChord: PanelShortcutMonitor?
  private var summonDoubleTap: SelectionShortcutMonitor?
  private var shortcutHotKeys: ShortcutHotKeys?
  private var settingsWindowController: SettingsWindowController?
  private(set) var bugReportWindowController: SettingsWindowController?
  /// Never saved.
  private var bugReportDraft: BugReport?
  private var subscriptionRefreshTask: Task<Void, Never>?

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
    EnigmaLog.event("Enigma \(AppUpdater.versionText(info: Bundle.main.infoDictionary ?? [:])) launched")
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
      ClaudeCodeRuntime.live.removePromptFiles(before: launch)
    }
    NSApp.setActivationPolicy(.accessory)
    SystemSettingsWindowOrder.shared.start()
    // A copy outside Applications cannot update; offer to move it before anything starts.
    if MoveToApplicationsPrompt.runIfNeeded() { return }
    if SingleCopy.yieldsToRunningCopy() { return }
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
    NotificationCenter.default.addObserver(self, selector: #selector(openBugReport),
      name: .bugReportRequested, object: nil)

    let panelController = SpotlightPanelController(welcomeSetup: .shared)
    let menuBarController = MenuBarController(panelController: panelController, updater: .shared,
      waitingReply: WaitingReply(moments: LocalChatViewModel.shared.waitingMoments, isShown: { panelController.isVisible }))
    menuBarController.install()
    AppUpdater.shared.confirmsRestart = { panelController.unfinishedWork().confirmsRestart() }

    // Each global action fires from whichever kind of shortcut
    // Settings → Shortcuts gave it. With "Same as summon", the summon
    // shortcut asks about a fresh selection and otherwise opens Enigma.
    let summon: @MainActor () -> Void = { [weak self] in
      self?.selectionShortcut?.reset()
      if ShortcutStore.shared.selectionSameAsSummon { panelController.summonOrSelect() } else { panelController.summon() }
    }
    let select: @MainActor () -> Void = { panelController.summonSelectionContext() }
    let panelShortcut = PanelShortcutMonitor(action: .summon, handler: summon)
    panelShortcut.start()
    self.panelShortcut = panelShortcut

    let selectionShortcut = SelectionShortcutMonitor(action: .selection, handler: select)
    selectionShortcut.start()
    self.selectionShortcut = selectionShortcut
    let selectionChord = PanelShortcutMonitor(action: .selection, handler: select)
    selectionChord.start()
    let summonDoubleTap = SelectionShortcutMonitor(action: .summon, handler: summon)
    summonDoubleTap.start()
    self.selectionChord = selectionChord
    self.summonDoubleTap = summonDoubleTap
    let shortcutHotKeys = ShortcutHotKeys(handlers: [.summon: summon, .selection: select])
    shortcutHotKeys.start()
    self.shortcutHotKeys = shortcutHotKeys

    self.panelController = panelController
    self.menuBarController = menuBarController

    panelController.show()
  }

  /// Opening Enigma again from Finder, Spotlight or Launchpad, or by a second copy: with no Dock icon,
  /// and a menu bar icon a notch can hide, it's the way back. No panel yet means launch is still asking
  /// about Applications.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    panelController?.show()
    return false
  }

  func applicationWillTerminate(_ notification: Notification) {
    // First, so nothing below can lose the last words of a reply.
    // Without a panel, launch stopped before any chat was opened.
    if !TestHost.isActive, panelController != nil { LocalChatViewModel.shared.saveBeforeQuit() }
    SelectionClipboardLoan.restoreNow()
    if !TestHost.isActive { ClaudeCodeRuntime.live.removePromptFiles() }
    NotificationCenter.default.removeObserver(self)
    subscriptionRefreshTask?.cancel()
    panelShortcut?.stop()
    selectionShortcut?.stop()
    selectionChord?.stop()
    summonDoubleTap?.stop()
    shortcutHotKeys?.stop()
    // Without this line, the last launch in the log ended some other way.
    EnigmaLog.event("Enigma quit")
    EnigmaLog.shared.flush()
  }

  @objc func replayWelcomeSetup() {
    guard LocalChatViewModel.shared.canChangeModels, panelController?.isCapturingScreen != true else { return }
    settingsWindowController?.window?.orderOut(nil)
    WelcomeSetup.shared.replay()
    panelController?.show()
  }

  @objc private func openRequestedSettings(_ notification: Notification) {
    openSettings(destination: SettingsView.SettingsDestination.requested(notification.object),
                 opensAdvanced: SettingsView.SettingsDestination.opensAdvanced(notification.object))
  }

  /// The bug report form in its own window, like Settings: the open one keeps its draft, and a closed
  /// one's comes back until Enigma quits.
  @objc func openBugReport() {
    guard panelController?.isCapturingScreen != true else { return }
    let window = bugReportWindowController?.window
    if window?.isVisible != true, window?.isMiniaturized != true {
      // Each form closes its own window, never a newer one.
      weak var controller: SettingsWindowController?
      let close: @MainActor () -> Void = { controller?.close() }
      let draft = bugReportDraft ?? BugReport()
      // Made here: inside the content below, `self` would be held to make the weak reference.
      let keepDraft: (BugReport?) -> Void = { [weak self] in self?.bugReportDraft = $0 }
      let newController = SettingsWindowController(contentView: NSHostingView(
        rootView: SettingsWindowContent(appearance: .shared) {
          BugReportView(chat: .shared, diagnostics: .current(),
                        recipient: BugReport.recipient(info: Bundle.main.infoDictionary ?? [:]),
                        endpoint: BugReport.endpoint(info: Bundle.main.infoDictionary ?? [:]),
                        draft: draft, close: close,
                        composed: { controller?.window?.level = .normal },
                        keepDraft: keepDraft)
        }))
      newController.window?.title = "Report a Bug"
      newController.window?.setContentSize(BugReportView.size)
      newController.window?.center()
      controller = newController
      bugReportWindowController = newController
    }
    bugReportWindowController?.showSettings()
  }

  func openSettings(destination: SettingsView.SettingsDestination? = nil, opensAdvanced: Bool = false) {
    guard panelController?.isCapturingScreen != true else { return }
    if settingsWindowController == nil {
      settingsWindowController = SettingsWindowController()
    }
    settingsWindowController?.showSettings(destination: destination, opensAdvanced: opensAdvanced)
  }
}
