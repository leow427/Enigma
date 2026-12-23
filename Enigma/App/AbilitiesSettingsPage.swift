import SwiftUI

/// Settings → Abilities: what Enigma can do besides chat, by what starts it. Each line opens into its settings.
struct AbilitiesSettingsPage: View {
  let search: WebSearchSettings
  let location: LocationService
  let selection: SelectionEditingSettings
  let screen: ScreenSettings
  let files: FileModeCoordinator
  @ObservedObject var permissions: MacPermissionState
  @AppStorage(ComposerIntent.inferCommandsKey, store: EnigmaStorage.defaults) private var infersCommands = ComposerIntent.infersCommandsByDefault
  @ShortcutKeys(.selection) private var selectionKeys
  @ShortcutKeys(.panel(.fileMode)) private var attachKeys
  @Environment(\.enigmaPalette) private var palette

  static let inferCommandsTitle = "Understand commands from your wording"
  static let inferCommandsNote = "“Translate this” works like /translate. You see it as a chip and can remove it. Screen always needs its command."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsTitle("Abilities").padding(.bottom, -14)
      Text("What Enigma can do besides chat, and how to start it.")
        .font(EnigmaTypography.ui(14))
        .foregroundStyle(palette.textSecondary.color)
        .padding(.bottom, 12)
      ability(.search, "Search the web and find places", lead: "/search") {
        WebSearchSettingsSection(settings: search, location: location)
      }
      ability(.selection, "Ask about text you select", lead: selectionKeys ?? ShortcutStore.selectionBackup.display) {
        SelectionSettingsRows(selection: selection)
      }
      ability(.screen, "Ask about what’s on your screen", lead: "/screen") {
        ScreenSettingsRows(screen: screen)
      }
      ability(.files, "Attach, change and save files", lead: attachKeys ?? "+") {
        SettingsNote("Attach with + in the composer. Notes and text change at once; code asks first. Every change can be undone.")
        FilesSettingsPage()
        FileRecoveryRow(files: files)
      }
      ability(.messages, "Read and send your texts", lead: "/messages") {
        MessagesSettingsRows(permissions: permissions)
      }
      SettingsHeading("Without the slash")
      EnigmaRow(Self.inferCommandsTitle, subtitle: Self.inferCommandsNote) {
        EnigmaSwitch(Self.inferCommandsTitle, isOn: $infersCommands)
      }
    }
  }

  private func ability<Content: View>(_ ability: SettingsAbility, _ title: String, lead: String,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
    let missing = ability.missing(permissions)
    return SettingsOpenRow(title, id: ability.row, subtitle: subtitle(ability, missing: missing), lead: lead) {
      if let missing {
        MacPermissionRows.turnOnButton(missing, needsAttention: true) { permissions.hasAsked(missing) }
      } else {
        EnigmaStatusLine(.on, "ready")
      }
    } content: {
      content()
    }
  }

  private func subtitle(_ ability: SettingsAbility, missing: MacPermission?) -> String {
    if let missing { return permissions.nextStep(missing) ?? "Needs the \(missing.title) permission." }
    let destination: SettingsView.SettingsDestination = switch ability {
    case .search: .search
    case .selection: .selection
    case .screen: .screen
    case .files: .files
    case .messages: .messages
    }
    return destination.subtitle
  }
}

/// A button that goes to another page of Settings.
struct SettingsGoButton: View {
  let title: String
  let destination: SettingsView.SettingsDestination
  /// What it's about, for VoiceOver.
  let label: String

  var body: some View {
    Button(title) { NotificationCenter.default.post(name: .settingsDestinationRequested, object: destination) }
      .enigmaButtonStyle(.text)
      .accessibilityLabel(label)
      .enigmaTestMarker(label)
      .settingsTrailingText()
  }
}

/// Automatic replacement, whether selection chats are saved, and the shortcut.
private struct SelectionSettingsRows: View {
  @ObservedObject var selection: SelectionEditingSettings
  @ObservedObject private var store = ShortcutStore.shared
  @ShortcutKeys(.panel(.openInWindow)) private var openInWindowKeys

  var body: some View {
    EnigmaRow("Put edits straight back", subtitle: "Skips the Replace text step after /edit. Questions and /translate never change your text.") {
      EnigmaSwitch("Put edits straight back", isOn: $selection.automaticallyReplace)
    }
    EnigmaRow(SelectionEditingSettings.privateChatsTitle,
              subtitle: SelectionEditingSettings.privateChatsSubtitle(isOn: selection.keepsChatsPrivate, openKeys: openInWindowKeys)) {
      EnigmaSwitch(SelectionEditingSettings.privateChatsTitle, isOn: $selection.keepsChatsPrivate)
    }
    EnigmaRow("Shortcut", subtitle: "Text is read only when you press it.") {
      HStack(spacing: 8) {
        SettingsKeycaps(keys: (store.selectionBinding ?? ShortcutStore.selectionBackup).keycaps)
        SettingsGoButton(title: "Change…", destination: .shortcuts, label: "Change the selection shortcut")
      }
    }
  }
}

/// Whether cloud models may see pictures.
private struct ScreenSettingsRows: View {
  @ObservedObject var screen: ScreenSettings

  var body: some View {
    EnigmaRow(ScreenSettings.cloudPicturesTitle, subtitle: ScreenSettings.savedPermissionExplanation) {
      EnigmaSwitch(ScreenSettings.cloudPicturesTitle, isOn: $screen.allowCloudScreenshots)
    }
    SettingsNote(ScreenSettings.ocrExplanation)
  }
}

/// What /messages needs from macOS, and where its data goes.
private struct MessagesSettingsRows: View {
  @ObservedObject var permissions: MacPermissionState
  @ObservedObject private var grants = ToolGrantStore.shared
  /// Nil when Messages has no history here.
  @State private var access: Bool? = false

  var body: some View {
    MacPermissionRow(.fullDiskAccess, subtitle: MessagesPermissionStatus.fullDiskAccessDetail(access), permissions: permissions)
      .onAppear { access = MessagesPermissionStatus.fullDiskAccess() }
    MacPermissionRow(.contacts, subtitle: MessagesPermissionStatus.contactsDetail, permissions: permissions)
    MacPermissionRow(.automation, subtitle: MessagesPermissionStatus.automationDetail, permissions: permissions)
    EnigmaRow(MessagesSettingsSection.alwaysAllowedHeading, subtitle: grants.alwaysGrants.isEmpty ? "Nothing yet." : "\(grants.alwaysGrants.count) listed on Privacy.") {
      SettingsGoButton(title: "Review…", destination: .approvals, label: "Review what you always allow")
    }
    SettingsNote(MessagesPermissionStatus.privacyNote)
  }
}
