import AppKit
import SwiftUI

// MARK: Shared

/// A row that opens another Settings page.
struct SettingsLink: View {
  let title: String
  let subtitle: String?
  let destination: SettingsView.SettingsDestination
  @Environment(\.enigmaPalette) private var palette

  init(_ title: String, subtitle: String? = nil, to destination: SettingsView.SettingsDestination) {
    self.title = title
    self.subtitle = subtitle
    self.destination = destination
  }

  var body: some View {
    EnigmaRow(title, subtitle: subtitle,
              action: { NotificationCenter.default.post(name: .settingsDestinationRequested, object: destination) }) {
      Text("\(destination.title) ›")
        .font(EnigmaTypography.ui(12.5))
        .foregroundStyle(palette.textSecondary.color)
    }
  }
}

extension EnvironmentValues {
  /// Set when Settings was asked for a page with its Advanced open.
  @Entry var settingsOpensAdvanced = false
  /// The row Settings' search landed on.
  @Entry var settingsLanding: SettingsLanding? = nil
}

/// One choice of a row in Settings' search. A new one for each, so choosing the same row lights it again.
struct SettingsLanding: Equatable {
  let title: String
  let id = UUID()
  static func == (one: Self, other: Self) -> Bool { one.id == other.id }
}

extension Notification.Name {
  /// The row a search landed on is on the page now; the object is its `SettingsLanding.id`.
  static let settingsRowLanded = Notification.Name("settingsRowLanded")
}

/// Shows which row a search landed on: the `hover` fill, then a short fade.
struct SettingsLandingFill: View {
  let landing: SettingsLanding
  static let hold = Duration.seconds(0.8)
  static let fade = 0.2
  @State private var isShown = true
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    RoundedRectangle(cornerRadius: 8, style: .continuous)
      .fill(palette.hover.color)
      .padding(.horizontal, -8)
      .opacity(isShown ? 1 : 0)
      .accessibilityHidden(true)
      .background { if isShown { Color.clear.enigmaTestMarker("Landed on \(landing.title)") } }
      .id(landing.id)
      .onAppear { NotificationCenter.default.post(name: .settingsRowLanded, object: landing.id) }
      .task(id: landing.id) {
        isShown = true
        try? await Task.sleep(for: Self.hold)
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.fade)) { isShown = false }
      }
  }
}

/// A permission on the page that needs it: on, or off with Turn on… Permissions lists them all.
struct SettingsPermissionRow: View {
  let permission: MacPermission
  let subtitle: String
  @State private var isOn: Bool?
  @State private var hasAsked = false

  init(_ permission: MacPermission, subtitle: String) {
    self.permission = permission
    self.subtitle = subtitle
  }

  var body: some View {
    EnigmaRow(permission.title, subtitle: hasAsked && isOn == false ? permission.nextStep ?? subtitle : subtitle) {
      HStack(spacing: 12) {
        if let isOn {
          let status = MacPermissionRows.status(isEnabled: isOn)
          EnigmaStatusLine(status.0, status.1)
          if !isOn { MacPermissionRows.turnOnButton(permission) { hasAsked = true } }
        }
      }
    }
    .onAppear(perform: refresh)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    .onReceive(NotificationCenter.default.publisher(for: .macPermissionChanged)) { _ in refresh() }
    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in refresh() }
  }

  private func refresh() { isOn = permission.isGranted }
}

/// A page's "› Advanced" disclosure, closed until opened.
struct SettingsAdvanced<Content: View>: View {
  @ViewBuilder var content: () -> Content
  @State private var isOpen = false
  @Environment(\.settingsOpensAdvanced) private var opensAdvanced
  @Environment(\.settingsLanding) private var landing
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) { isOpen.toggle() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
          Text("Advanced")
            .font(EnigmaTypography.ui(12.5, weight: .medium))
        }
        .foregroundStyle(palette.textSecondary.color)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(isOpen ? "Hide advanced settings" : "Show advanced settings")
      .enigmaTestMarker("Advanced")
      .padding(.top, 22)
      // A card right under the disclosure would touch its label.
      if isOpen { content().padding(.top, 10).transition(.opacity) }
    }
    .onAppear { if opensAdvanced { isOpen = true } }
    .onChange(of: opensAdvanced) { _, opens in if opens { isOpen = true } }
    // Another row in here was chosen after it was closed by hand.
    .onChange(of: landing) { _, landing in if landing != nil, opensAdvanced { isOpen = true } }
  }
}

// MARK: General

/// Appearance, how new chats start, recognized commands, and the welcome.
struct GeneralSettingsPage: View {
  @ObservedObject var appearance: EnigmaAppearancePreference
  @ObservedObject var startPreferences: StartPreferences
  /// Only Replay reads it, through `ReplayWelcomeButton`.
  let chat: LocalChatViewModel
  @AppStorage(ComposerIntent.inferCommandsKey, store: EnigmaStorage.defaults) private var infersCommands = ComposerIntent.infersCommandsByDefault

  @ShortcutKeys(.summon) private var summonKeys

  static let summonNote = "The panel is a small window for a new question; the answer opens in the full window. With a chat used in the last five minutes, a draft or a reply to come back to, the full window opens either way."
  static let newChatsNote = "Used at launch, for each new chat, and for each selection chat."
  static let inferCommandsNote = "Turns on Messages, Think, Edit, and Translate when your wording asks for them, shown as a chip you can remove. Screen and Snapshot always need their command."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaSectionHeader("Look")
      EnigmaRow("Appearance", subtitle: "System follows your Mac.") {
        EnigmaSegmentedControl("Appearance", selection: $appearance.appearance,
                               options: EnigmaAppearance.allCases.map { EnigmaOption($0, $0.title) })
      }
      EnigmaHairline()
      EnigmaSectionHeader("New chats")
      EnigmaRow("Start mode", subtitle: "Auto picks a model for each question.", info: Self.newChatsNote) {
        EnigmaMenu("Prefer Start Mode", selection: $startPreferences.mode,
                   options: ChatMode.allCases.map { EnigmaOption($0, $0.displayName) })
      }
      EnigmaRow(summonKeys.map { "Open with \($0)" } ?? "Open with the shortcut", subtitle: "For a new question.",
                info: Self.summonNote) {
        EnigmaSegmentedControl("Open Enigma as", selection: $startPreferences.summonOpens,
                               options: StartPreferences.SummonTarget.allCases.map { EnigmaOption($0, $0.title) })
      }
      EnigmaRow("Show sidebar") {
        EnigmaSwitch("Show sidebar", isOn: $startPreferences.showsSidebar)
      }
      EnigmaHairline()
      EnigmaSectionHeader("Commands")
      EnigmaRow("Recognize commands from your wording", subtitle: "Smaller models otherwise need a /.",
                info: Self.inferCommandsNote) {
        EnigmaSwitch("Recognize commands from your wording", isOn: $infersCommands)
      }
      EnigmaHairline()
      EnigmaSectionHeader("Welcome")
      EnigmaRow("Welcome and tour", subtitle: "Your chats, models and sign-ins are kept.") {
        ReplayWelcomeButton(chat: chat)
      }
      EnigmaHairline()
    }
  }
}

/// Replay, which waits while the local model or a model install is busy.
private struct ReplayWelcomeButton: View {
  @ObservedObject var chat: LocalChatViewModel

  var body: some View {
    Button("Replay") {
      NotificationCenter.default.post(name: .welcomeSetupRequested, object: nil)
    }
    .enigmaButtonStyle(.secondary)
    .disabled(!chat.canChangeModels)
    .accessibilityLabel("Replay Welcome Setup")
  }
}

// MARK: Search and maps

/// Web search, location for places and weather, and, under Advanced, Brave and blocked sites.
struct SearchSettingsPage: View {
  @ObservedObject var search: WebSearchSettings
  @ObservedObject var location: LocationService
  @Environment(\.enigmaPalette) private var palette

  static let locationExplanation = "When you ask about the weather or nearby places, macOS asks for permission. The model answering, local or cloud, can get your exact location. Search sites get only your city; weather and Apple Maps get coordinates rounded to about 1 km. Nothing is saved and nothing runs in the background."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      WebSearchSettingsSection(settings: search, part: .main)
      EnigmaRow("Use location for nearby questions", subtitle: location.status, info: Self.locationExplanation) {
        EnigmaSwitch("Use location for nearby questions", isOn: $location.isEnabled)
      }
      EnigmaHairline()
      SettingsAdvanced {
        WebSearchSettingsSection(settings: search, part: .advanced)
      }
    }
  }
}

// MARK: Selection

/// Automatic replacement and whether selection chats stay private.
struct SelectionSettingsPage: View {
  @ObservedObject var selectionEditing: SelectionEditingSettings
  @SelectionShortcutPhrase private var selectionShortcut
  @ShortcutKeys(.selection) private var selectionKeys
  @ShortcutKeys(.panel(.openInWindow)) private var openInWindowKeys

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("Automatically replace selected text", subtitle: "Edits go straight back, without Replace text.",
                info: "When on, completed /edit responses are pasted directly into the source app, without a preview card or Replace text click. Questions and /translate stay read-only. When off, review the revised text first. Text is captured only when you \(selectionShortcut).") {
        EnigmaSwitch("Automatically replace selected text", isOn: $selectionEditing.automaticallyReplace)
      }
      EnigmaRow(SelectionEditingSettings.privateChatsTitle,
                info: SelectionEditingSettings.privateChatsSubtitle(isOn: selectionEditing.keepsChatsPrivate, openKeys: openInWindowKeys)) {
        EnigmaSwitch(SelectionEditingSettings.privateChatsTitle, isOn: $selectionEditing.keepsChatsPrivate)
      }
      SettingsPermissionRow(.accessibility, subtitle: "Needed to read and replace text in other apps.")
      SettingsLink("Selection shortcut", subtitle: selectionKeys ?? "None", to: .shortcuts)
      EnigmaHairline()
    }
  }
}

// MARK: Files

/// What attaching does, and where saved answers go.
struct FilesSettingsPage: View {
  @ObservedObject var saveFolder = SaveFolder.shared
  @ShortcutKeys(.panel(.fileMode)) private var attachKeys

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("Attach", subtitle: attachKeys.map { "+ in the composer, or \($0)." } ?? "+ in the composer.")
      EnigmaRow("Changes", subtitle: "Notes and text change at once; code asks first. Every change can be undone.")
      EnigmaRow("Save folder", subtitle: saveFolder.notice ?? saveFolder.path,
                info: "Files you save from a chat go here, unless you attached a folder to it with Read & Edit.") {
        HStack(spacing: 8) {
          if saveFolder.isCustom {
            Button("Use Default") { saveFolder.useDefault() }
              .enigmaButtonStyle(.text)
              .enigmaTestMarker("Use Default")
          }
          Button("Change…") { Task { _ = await saveFolder.change() } }
            .enigmaButtonStyle(.secondary)
            .accessibilityLabel("Change the save folder")
            .enigmaTestMarker("Change…")
        }
      }
      EnigmaHairline()
    }
  }
}

// MARK: Permissions

/// Every macOS permission Enigma uses, with its state.
struct PermissionsSettingsPage: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaSectionHeader("Selection and screen")
      MacPermissionRows()
      EnigmaHairline()
      EnigmaSectionHeader("Messages")
      MessagesSettingsSection(part: .permissions)
      EnigmaHairline()
      EnigmaSectionHeader("Places and weather")
      LocationPermissionRow()
      EnigmaHairline()
    }
  }
}

/// Location's state, and Turn on… while it's off: macOS's own prompt the first time, its pane after a denial.
/// macOS lists Enigma in Location Services only once it has asked.
struct LocationPermissionRow: View {
  @ObservedObject private var location = LocationService.shared

  var body: some View {
    let status = MacPermissionRows.status(isEnabled: location.isAllowed)
    let denied = location.authorization == .denied || location.authorization == .restricted
    EnigmaRow("Location", subtitle: denied ? "Switch on Enigma in the list, then come back." : "For nearby places and weather.",
              info: SearchSettingsPage.locationExplanation) {
      HStack(spacing: 12) {
        EnigmaStatusLine(status.0, status.1)
        if !location.isAllowed {
          Button("Turn on…") { location.requestAccess() }
            .enigmaButtonStyle(.secondary)
            .accessibilityLabel("Turn on Location")
            .enigmaTestMarker("Turn on Location")
        }
      }
    }
    .onAppear { location.refreshAuthorization() }
  }
}

// MARK: About

/// Enigma's version and updates.
struct AboutSettingsPage: View {
  @ObservedObject var updater: AppUpdater

  static let automaticChecksNote = "Once a day, from Enigma’s GitHub page. Only Enigma’s version is sent."
  static let automaticInstallNote = "Updates install when Enigma quits, or when you choose Restart to Update in the menu bar."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow("Version", subtitle: versionSubtitle) {
        Button("Check Now") { updater.checkForUpdates() }
          .enigmaButtonStyle(.secondary)
          .enigmaTestMarker("Check for Updates Now")
          .disabled(!updater.canCheckForUpdates)
          .accessibilityLabel("Check for Updates Now")
      }
      EnigmaRow("Check for updates automatically", info: Self.automaticChecksNote) {
        EnigmaSwitch("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
      }
      EnigmaRow("Install updates automatically", info: Self.automaticInstallNote) {
        EnigmaSwitch("Download and install updates automatically", isOn: $updater.automaticallyDownloadsUpdates)
          .disabled(!updater.automaticallyChecksForUpdates)
      }
      EnigmaHairline()
      EnigmaSectionHeader("Feedback")
      EnigmaRow("Report a bug", subtitle: BugReportView.subtitle) {
        Button("Report a Bug…") { NotificationCenter.default.post(name: .bugReportRequested, object: nil) }
          .enigmaButtonStyle(.secondary)
      }
      EnigmaHairline()
    }
  }

  private var versionSubtitle: String {
    AppUpdater.versionText(info: Bundle.main.infoDictionary ?? [:]) + " · "
      + AppUpdater.statusText(pending: updater.pendingUpdate, lastChecked: updater.lastUpdateCheckDate, now: .now, locale: .current)
  }
}
