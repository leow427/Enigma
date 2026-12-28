import SwiftUI

// Settings' General, Files and About. Abilities, Privacy, Models and Shortcuts have files of their own.

// MARK: General

/// How Enigma looks, the size of its chat's text, what its shortcut opens, how it starts, the sidebar, and the welcome.
struct GeneralSettingsPage: View {
  @ObservedObject var appearance: EnigmaAppearancePreference
  @ObservedObject var startPreferences: StartPreferences
  var loginItem: LoginItem = .shared
  /// Only Replay reads it, through `ReplayWelcomeButton`.
  let chat: ChatViewModel
  @ShortcutKeys(.summon) private var summonKeys

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsTitle("General")
      SettingsHeading("How Enigma looks", isFirst: true)
      HStack(alignment: .top, spacing: 14) {
        look(.paper, "Light") { SettingsMiniWindow(palette: .paper) }
        look(.ink, "Dark") { SettingsMiniWindow(palette: .ink) }
        look(.system, "Match your Mac") {
          SettingsMiniWindow(palette: .paper)
          SettingsMiniWindow(palette: .ink).clipShape(SettingsHalf())
        }
      }
      .padding(.top, 6)
      EnigmaRow("Text size", subtitle: "For messages and replies.") {
        EnigmaSegmentedControl("Text size", selection: $appearance.textSize,
                               options: ChatTextSize.allCases.map { .init($0, $0.title) })
      }
      .padding(.top, 12)

      SettingsHeading(summonKeys.map { "What \($0) opens for a new question" } ?? "What Enigma opens for a new question",
                      target: "What the shortcut opens")
      HStack(alignment: .top, spacing: 14) {
        opens(.panel, "A small panel", "The answer opens in the full window.")
        opens(.window, "The full window", "Also used when a chat, draft or reply is waiting.")
      }
      .padding(.top, 6)

      VStack(alignment: .leading, spacing: 0) {
        StartupRows(loginItem: loginItem, startPreferences: startPreferences)
        EnigmaRow("Show the sidebar", subtitle: "Your recent chats, beside every new chat.") {
          EnigmaSwitch("Show the sidebar", isOn: $startPreferences.showsSidebar)
        }
        EnigmaRow("Welcome and tour", subtitle: "Your chats, models and sign-ins are kept.") {
          ReplayWelcomeButton(chat: chat)
        }
      }
      .padding(.top, 26)
    }
  }

  private func look<Picture: View>(_ choice: EnigmaAppearance, _ title: String, @ViewBuilder picture: () -> Picture) -> some View {
    SettingsPictureChoice(group: "Appearance", title: title, aspect: 16 / 10, isSelected: appearance.appearance == choice,
                          choose: { appearance.appearance = choice }, picture: picture)
  }

  private func opens(_ target: StartPreferences.SummonTarget, _ title: String, _ subtitle: String) -> some View {
    SettingsPictureChoice(group: "Open Enigma as", title: title, subtitle: subtitle, aspect: 16 / 8.4,
                          isSelected: startPreferences.summonOpens == target,
                          choose: { startPreferences.summonOpens = target }) {
      SettingsMiniDesk(target: target)
    }
  }
}

/// Replay, which waits while the local model or a model install is busy.
private struct ReplayWelcomeButton: View {
  @ObservedObject var chat: ChatViewModel

  var body: some View {
    Button("Replay") {
      NotificationCenter.default.post(name: .welcomeSetupRequested, object: nil)
    }
    .enigmaButtonStyle(.secondary)
    .disabled(!chat.canChangeModels)
    .accessibilityLabel("Replay Welcome Setup")
  }
}

// MARK: Pictures

/// One of a few choices, as a small picture of what it does.
struct SettingsPictureChoice<Picture: View>: View {
  /// What VoiceOver calls the choice, and its marker's first half.
  let group: String
  let title: String
  var subtitle: String?
  let aspect: CGFloat
  let isSelected: Bool
  let choose: () -> Void
  @ViewBuilder let picture: Picture
  @Environment(\.enigmaPalette) private var palette
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  init(group: String, title: String, subtitle: String? = nil, aspect: CGFloat, isSelected: Bool, choose: @escaping () -> Void,
       @ViewBuilder picture: () -> Picture) {
    self.group = group
    self.title = title
    self.subtitle = subtitle
    self.aspect = aspect
    self.isSelected = isSelected
    self.choose = choose
    self.picture = picture()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 0) {
        ZStack { picture }
          .aspectRatio(aspect, contentMode: .fit)
          .clipShape(shape)
          .overlay {
            if isSelected { shape.strokeBorder(palette.accent.color, lineWidth: 2) } else {
              EnigmaEdgeStroke(shape: shape, edge: isHovered ? .control : .border)
            }
          }
          .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 13, outset: 4)
          .accessibilityHidden(true)
        HStack(spacing: 6) {
          if isSelected {
            Text("✓").font(EnigmaTypography.ui(14, weight: .semibold)).foregroundStyle(palette.accentText.color)
          }
          Text(title)
            .font(EnigmaTypography.ui(14, weight: .medium))
            .foregroundStyle((isSelected ? palette.textPrimary : palette.textSecondary).color)
        }
        .padding(.top, 9)
        if let subtitle {
          Text(subtitle)
            .font(EnigmaTypography.ui(13))
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .onHover { isHovered = $0 }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(group): \(title)")
    .accessibilityHint(subtitle ?? "")
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction(.default, choose)
    .enigmaTestMarker("\(group): \(title)")
  }
}

/// Enigma's window, small, in one palette.
private struct SettingsMiniWindow: View {
  let palette: EnigmaPalette
  var markSize: CGFloat = 30
  var fieldHeight: CGFloat = 17

  var body: some View {
    GeometryReader { proxy in
      let side = proxy.size.width * 0.27
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 5) {
          ForEach([0.7, 1, 0.8], id: \.self) { width in bar(side * 0.72 * width) }
          Spacer(minLength: 0)
        }
        .padding(.leading, side * 0.14)
        .padding(.top, proxy.size.height * 0.13)
        .frame(width: side, alignment: .leading)
        .background(palette.sidebar.color)
        .overlay(alignment: .trailing) { Rectangle().fill(palette.border.color).frame(width: 1) }
        VStack(spacing: 6) {
          EnigmaMark(style: .filled).frame(width: markSize, height: markSize)
          bar((proxy.size.width - side) * 0.44)
          let field = RoundedRectangle(cornerRadius: 6, style: .continuous)
          field.fill(palette.surface.color)
            .overlay { field.strokeBorder(palette.border.color, lineWidth: 1) }
            .frame(width: (proxy.size.width - side) * 0.76, height: fieldHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(palette.background.color)
    .environment(\.enigmaPalette, palette)
  }

  private func bar(_ width: CGFloat) -> some View {
    Capsule().fill(palette.border.color).frame(width: max(0, width), height: 3)
  }
}

/// The leaning right half, where Match your Mac turns dark.
private struct SettingsHalf: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      path.addLines([CGPoint(x: rect.minX + rect.width * 0.58, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                     CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX + rect.width * 0.42, y: rect.maxY)])
      path.closeSubpath()
    }
  }
}

/// A desktop with what the shortcut opens on it.
private struct SettingsMiniDesk: View {
  let target: StartPreferences.SummonTarget
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      ZStack(alignment: .top) {
        palette.userBubble.color
        palette.sidebar.color.frame(height: 9)
        switch target {
        case .panel:
          let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
          HStack(spacing: 6) {
            EnigmaMark(style: .filled).frame(width: 17, height: 17)
            Capsule().fill(palette.border.color).frame(width: size.width * 0.27, height: 3)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 7)
          .frame(width: size.width * 0.58, height: 26)
          .background(palette.surface.color, in: shape)
          .overlay { shape.strokeBorder(palette.controlEdge.color, lineWidth: 1) }
          .padding(.top, size.height * 0.27)
        case .window:
          let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
          SettingsMiniWindow(palette: palette, markSize: 20, fieldHeight: 11)
            .frame(width: size.width * 0.74, height: max(0, size.height - 28))
            .clipShape(shape)
            .overlay { shape.strokeBorder(palette.controlEdge.color, lineWidth: 1) }
            .padding(.top, 19)
        }
      }
    }
  }
}

// MARK: Files

/// Where files saved from a chat go, for the files row on Abilities.
struct FilesSettingsPage: View {
  @ObservedObject var saveFolder = SaveFolder.shared

  var body: some View {
    EnigmaRow("Save folder", subtitle: saveFolder.notice ?? saveFolder.path) {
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
  }
}

// MARK: About

/// Enigma's version, its updates, and the way to report a bug.
struct AboutSettingsPage: View {
  @ObservedObject var updater: AppUpdater
  @State private var character = EnigmaCharacterController()

  static let characterSlot: EnigmaCharacterSlotID = "settings.about"

  /// The version alone, like "0.13.3".
  static var version: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown version"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 24) {
        Color.clear.enigmaCharacterSlot(id: Self.characterSlot, size: 132, movesWithContent: true)
        VStack(alignment: .leading, spacing: 0) {
          SettingsTitle("Enigma \(Self.version)").padding(.bottom, -17)
          SettingsStatusText(updater: updater)
          Button("Check now") { updater.checkForUpdates() }
            .enigmaButtonStyle(.secondary)
            .disabled(!updater.canCheckForUpdates)
            .accessibilityLabel("Check for Updates Now")
            .enigmaTestMarker("Check for Updates Now")
            .padding(.top, 14)
        }
      }
      // Room for its antenna, which the stage would cut off.
      .padding(.top, 28)
      .padding(.bottom, 26)
      EnigmaRow("Check for updates once a day", subtitle: "From Enigma’s GitHub page. Only the version is sent.") {
        EnigmaSwitch("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
      }
      EnigmaRow("Install updates by itself", subtitle: "When Enigma quits.") {
        EnigmaSwitch("Download and install updates automatically", isOn: $updater.automaticallyDownloadsUpdates)
          .disabled(!updater.automaticallyChecksForUpdates)
      }
      EnigmaRow("Something wrong?", subtitle: BugReportView.subtitle) {
        Button("Report a bug…") { NotificationCenter.default.post(name: .bugReportRequested, object: nil) }
          .enigmaButtonStyle(.secondary)
      }
    }
    .enigmaCharacterStage(character)
    .padding(.top, -12)
    .onAppear { character.move(to: Self.characterSlot, .instant) }
  }
}

/// When Enigma last checked, or that an update is ready.
private struct SettingsStatusText: View {
  @ObservedObject var updater: AppUpdater
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let status = AppUpdater.statusText(pending: updater.pendingUpdate, lastChecked: updater.lastUpdateCheckDate,
                                       now: .now, locale: .current)
    Text("Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"). \(status)")
      .font(EnigmaTypography.ui(14))
      .foregroundStyle(palette.textSecondary.color)
      .fixedSize(horizontal: false, vertical: true)
      .enigmaTestMarker("Update status")
  }
}
