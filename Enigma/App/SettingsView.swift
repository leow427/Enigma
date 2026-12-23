import AppKit
import SwiftUI

// The Settings window: six pages in a sidebar that says how each one is set, and a search that
// lands on the setting itself.

/// The Settings window's content, in the saved appearance. Tests pass views
/// with fixtures; the app uses the shared models.
struct SettingsWindowContent<Settings: View>: View {
  @ObservedObject var appearance: EnigmaAppearancePreference
  let settings: () -> Settings

  init(appearance: EnigmaAppearancePreference, settings: @escaping () -> Settings) {
    self.appearance = appearance
    self.settings = settings
  }

  var body: some View {
    // Its backgrounds run up under the window's transparent title bar, so
    // the navigation reaches the top edge, as in the mockup.
    settings().enigmaTheme(appearance.appearance)
  }
}

extension SettingsWindowContent where Settings == SettingsView {
  init(appearance: EnigmaAppearancePreference) {
    self.init(appearance: appearance, settings: { .live(appearance: appearance) })
  }
}

struct SettingsView: View {
  /// A place to open, for the buttons and messages elsewhere that send people here.
  struct SettingsRequest {
    let destination: SettingsDestination
    /// Opens the model settings of the account in use.
    var opensAdvanced = false
  }

  enum SettingsDestination: String, CaseIterable, Identifiable {
    case general, shortcuts, local, cloud, search, selection, screen, files, messages, permissions, approvals, about

    var id: String { rawValue }

    /// The place a notification asks for, or nil for any other object.
    static func requested(_ object: Any?) -> SettingsDestination? {
      object as? SettingsDestination ?? (object as? SettingsRequest)?.destination
    }

    static func opensAdvanced(_ object: Any?) -> Bool { (object as? SettingsRequest)?.opensAdvanced == true }

    var page: SettingsPage {
      switch self {
      case .general: .general
      case .shortcuts: .shortcuts
      case .local, .cloud: .models
      case .search, .selection, .screen, .files, .messages: .abilities
      case .permissions, .approvals: .privacy
      case .about: .about
      }
    }

    /// The row it opens.
    var row: SettingsRowID? {
      switch self {
      case .search: .search
      case .selection: .selection
      case .screen: .screen
      case .files: .files
      case .messages: .messages
      case .general, .shortcuts, .local, .cloud, .permissions, .approvals, .about: nil
      }
    }

    /// The line on its page to show, unless that's the top.
    var target: String? {
      switch self {
      case .general, .shortcuts, .about: nil
      case .local: "On this Mac"
      case .cloud: "In the cloud"
      case .search: "Search the web and find places"
      case .selection: "Ask about text you select"
      case .screen: "Ask about what’s on your screen"
      case .files: "Attach, change and save files"
      case .messages: "Read and send your texts"
      case .permissions: PrivacySettingsPage.permissionsTitle
      case .approvals: "What you always allow"
      }
    }

    /// The line under an ability's title.
    var subtitle: String {
      switch self {
      case .search: "News, facts, weather, somewhere to eat."
      case .selection: "In any app: explain, edit or translate it."
      case .screen: "All of it, or a part with /snapshot."
      case .files: "Attach files and folders, and save files from a chat."
      case .messages: "Asks before it reads a chat or sends anything."
      case .general, .shortcuts, .local, .cloud, .permissions, .approvals, .about: ""
      }
    }
  }

  static let windowSize = CGSize(width: 880, height: 720)
  static let navigationWidth: CGFloat = 232
  static let pagePadding: CGFloat = 40

  // Passed down to the pages, which observe what they read. Observing them
  // here would redraw every page on each streamed chat update.
  private let settings: CloudSettingsModel
  private let appearance: EnigmaAppearancePreference
  private let advisor: LocalModelAdvisor
  private let chat: LocalChatViewModel
  private let search: WebSearchSettings
  private let screen: ScreenSettings
  private let startPreferences: StartPreferences
  private let selectionEditing: SelectionEditingSettings
  private let location: LocationService
  private let updater: AppUpdater
  private let size: CGSize
  @StateObject private var permissions: MacPermissionState
  @State private var place: SettingsPlace
  @State private var query = ""
  /// The line the search or a link was last sent to.
  @State private var landing: SettingsLanding?
  /// The landing whose line is on the page and lit.
  @State private var landed: UUID?
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Settings on the app's own accounts, models and preferences.
  static func live(appearance: EnigmaAppearancePreference = .shared,
                   initialDestination: SettingsDestination = .general) -> SettingsView {
    SettingsView(settings: .shared, appearance: appearance, initialDestination: initialDestination,
                 advisor: .shared, chat: .shared, search: .shared)
  }

  /// The accounts, models and search settings have no defaults: see `AppShellView.init`.
  /// `size` is the area below the window's title bar, if it has one.
  init(settings: CloudSettingsModel, appearance: EnigmaAppearancePreference = .shared,
       initialDestination: SettingsDestination = .general,
       advisor: LocalModelAdvisor, chat: LocalChatViewModel,
       search: WebSearchSettings, screen: ScreenSettings = .shared,
       startPreferences: StartPreferences = .shared, selectionEditing: SelectionEditingSettings = .shared,
       location: LocationService = .shared, updater: AppUpdater = .shared,
       permissions: @autoclosure @escaping () -> MacPermissionState = MacPermissionState(),
       size: CGSize = SettingsView.windowSize, opensAdvanced: Bool = false, openRow: SettingsRowID? = nil) {
    self.settings = settings
    self.appearance = appearance
    self.advisor = advisor
    self.chat = chat
    self.search = search
    self.screen = screen
    self.startPreferences = startPreferences
    self.selectionEditing = selectionEditing
    self.location = location
    self.updater = updater
    self.size = size
    _permissions = StateObject(wrappedValue: permissions())
    let start = Self.opening(initialDestination, opensAdvanced: opensAdvanced, settings: settings)
    _place = State(initialValue: SettingsPlace(page: initialDestination.page, openRow: openRow ?? start.row))
    _landing = State(initialValue: start.target.map { SettingsLanding(title: $0) })
  }

  /// The row a place opens, and the line to show.
  private static func opening(_ destination: SettingsDestination, opensAdvanced: Bool,
                              settings: CloudSettingsModel) -> (row: SettingsRowID?, target: String?) {
    if destination == .cloud, opensAdvanced { return accountInUse("Model", settings: settings) }
    return (destination.row, destination.target)
  }

  /// The account in use and a line of its model settings, which show once it's connected.
  private static func accountInUse(_ target: String, settings: CloudSettingsModel) -> (row: SettingsRowID?, target: String?) {
    let row = SettingsRowID(settings.preferredProvider)
    return (row, settings.hasCloudAccess(for: settings.preferredProvider) ? target : SettingsEntry.all.first { $0.row == row }?.title)
  }

  var body: some View {
    HStack(spacing: 0) {
      navigation
      page
    }
    .environment(\.enigmaSettingsStyle, true)
    // As tall as the window, which grows downward only.
    .frame(width: size.width)
    .frame(minHeight: size.height, idealHeight: size.height, maxHeight: .infinity)
    .background(palette.background.color)
    .tint(palette.accent.color)
    .enigmaMenuHost()
    .refreshesPermissions(permissions)
    .onReceive(NotificationCenter.default.publisher(for: .settingsDestinationRequested)) { notification in
      if let requested = SettingsDestination.requested(notification.object) {
        let opening = Self.opening(requested, opensAdvanced: SettingsDestination.opensAdvanced(notification.object),
                                   settings: settings)
        query = ""
        show(requested.page, row: opening.row, target: opening.target)
      }
    }
  }

  /// At once, as Mac settings do.
  private func show(_ page: SettingsPage, row: SettingsRowID? = nil, target: String? = nil) {
    // Set before the page changes, so opening the row doesn't scroll to its top first.
    landing = target.map { SettingsLanding(title: $0) }
    place.page = page
    if let row { place.openRow = row }
  }

  private func show(_ entry: SettingsEntry) {
    switch entry.row {
    case .modelInUse:
      guard let model = chat.installedModel else { return show(entry.page, target: entry.otherwise) }
      show(entry.page, row: .model(model.id), target: entry.target)
    case .accountInUse:
      let hasTarget = entry.otherwise == nil || CloudModelRows.hasThinking(settings)
      let account = Self.accountInUse(hasTarget ? entry.target : entry.otherwise ?? entry.target, settings: settings)
      show(entry.page, row: account.row, target: account.target)
    case let row: show(entry.page, row: row, target: entry.target)
    }
  }

  // MARK: Navigation

  private var navigation: some View {
    let found = SettingsEntry.matches(query, models: LocalModelManagerSection.listed(advisor: advisor, chat: chat))
    let isSearching = !query.trimmingCharacters(in: .whitespaces).isEmpty
    return VStack(alignment: .leading, spacing: 10) {
      EnigmaTextField("Search settings", text: $query, accessibilityLabel: "Search Settings", onSubmit: {
        if let first = found.first { show(first) }
      })
      .overlay(alignment: .trailing) { if isSearching { clearButton } }
      .onExitCommand { query = "" }
      .enigmaTestMarker("Search Settings")
      // What's found can be taller than the window.
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          if !isSearching {
            ForEach(SettingsPage.allCases) { page in
              SettingsNavigationItem(title: page.title, isSelected: place.page == page, action: { show(page) }) { line(page) }
                .enigmaTestMarker("Settings section \(page.title)")
            }
          } else if found.isEmpty {
            Text("Nothing matches “\(query)”.")
              .font(EnigmaTypography.ui(13))
              .foregroundStyle(palette.textSecondary.color)
              .padding(.horizontal, 22)
              .padding(.top, 6)
              .enigmaTestMarker("Nothing found")
          } else {
            ForEach(found) { entry in
              SettingsNavigationItem(title: entry.title, isSelected: false, action: { show(entry) }) { Text(entry.page.title) }
                .help(entry.title)
                .enigmaTestMarker("Found \(entry.title)")
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .padding(.horizontal, 12)
    .padding(.top, 14)
    .padding(.bottom, 16)
    .frame(width: Self.navigationWidth)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(palette.sidebar.color)
    .overlay(alignment: .trailing) {
      Rectangle()
        .fill(EnigmaEdge.border.color(in: palette, increasedContrast: contrast == .increased).color)
        .frame(width: 1 / displayScale)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Settings sections")
  }

  private var clearButton: some View {
    Button { query = "" } label: {
      Image(systemName: "xmark")
        .font(EnigmaTypography.disclosureSymbol)
        .foregroundStyle(palette.textSecondary.color)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Clear search")
    .enigmaTestMarker("Clear search")
  }

  /// How a page is set, under its name. Each observes only what it says.
  @ViewBuilder private func line(_ page: SettingsPage) -> some View {
    switch page {
    case .general: GeneralLine(appearance: appearance, start: startPreferences)
    case .models: ModelsLine(chat: chat, settings: settings, start: startPreferences)
    case .abilities: AbilitiesLine(permissions: permissions)
    case .privacy: PrivacyLine(screen: screen)
    case .shortcuts: ShortcutsLine()
    case .about: AboutLine(updater: updater)
    }
  }

  // MARK: Page

  private var page: some View {
    ScrollViewReader { scroll in
      pageScroll
        .onAppear { if let landing { land(on: landing, with: scroll) } }
        .onReceive(NotificationCenter.default.publisher(for: .settingsRowLanded)) { notification in
          guard let landing, notification.object as? UUID == landing.id else { return }
          land(on: landing, with: scroll)
        }
        // A row opened near the bottom would open out of sight.
        .onChange(of: place) { old, new in
          guard old.page == new.page, let row = new.openRow, row != old.openRow, landing == nil else { return }
          Task {
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(reduceMotion ? nil : EnigmaMotion.pageChange.animation) { scroll.scrollTo(row) }
          }
        }
        // Over once it has shown, so opening a row by hand later doesn't go back to it.
        .task(id: landed) {
          guard let landed else { return }
          try? await Task.sleep(for: SettingsLandingFill.hold + .seconds(SettingsLandingFill.fade * 2))
          if !Task.isCancelled, landing?.id == landed { landing = nil }
        }
    }
  }

  private func land(on landing: SettingsLanding, with scroll: ScrollViewProxy) {
    scroll.scrollTo(landing.id, anchor: UnitPoint(x: 0.5, y: 0.2))
    landed = landing.id
  }

  private var pageScroll: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) { pageContent }
        .padding(.horizontal, Self.pagePadding)
        .padding(.top, 30)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .enigmaTestMarker("Settings page \(place.page.title)")
    }
    .scrollBounceBehavior(.basedOnSize)
    .environment(\.settingsOpenRow, $place.openRow)
    .environment(\.settingsLanding, landing)
    // Each page gets its own scroll position.
    .id(place.page)
  }

  @ViewBuilder private var pageContent: some View {
    switch place.page {
    case .general:
      GeneralSettingsPage(appearance: appearance, startPreferences: startPreferences, chat: chat)
    case .models:
      ModelsSettingsPage(startPreferences: startPreferences, advisor: advisor, chat: chat, settings: settings)
    case .abilities:
      AbilitiesSettingsPage(search: search, location: location, selection: selectionEditing, screen: screen,
                            files: chat.files, permissions: permissions)
    case .privacy:
      PrivacySettingsPage(startPreferences: startPreferences, chat: chat, settings: settings, screen: screen, search: search,
                          location: location, permissions: permissions)
    case .shortcuts:
      ShortcutEditor()
    case .about:
      AboutSettingsPage(updater: updater)
    }
  }
}

/// A page, or something the search found: its name, one quiet line, and a dot when it's the one shown.
private struct SettingsNavigationItem<Line: View>: View {
  let title: String
  let isSelected: Bool
  let action: () -> Void
  @ViewBuilder let line: () -> Line
  @Environment(\.enigmaPalette) private var palette
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(EnigmaTypography.ui(14, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(palette.textPrimary.color)
        line()
          .font(EnigmaTypography.ui(12.5))
          .foregroundStyle(palette.textSecondary.color)
      }
      .lineLimit(1)
      .truncationMode(.tail)
      .padding(.leading, 22)
      .padding(.trailing, 9)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay(alignment: .topLeading) { EnigmaSelectionDot(isSelected: isSelected).padding(.leading, 8).padding(.top, 14) }
      .background {
        if isHovered { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.hover.color) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 9, outset: 0)
    .onHover { isHovered = $0 }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
  }
}

// MARK: How each page is set

private struct GeneralLine: View {
  @ObservedObject var appearance: EnigmaAppearancePreference
  @ObservedObject var start: StartPreferences

  var body: some View {
    let look = appearance.appearance == .system ? "Matches your Mac" : appearance.appearance.title
    Text("\(look), opens as a \(start.summonOpens == .panel ? "panel" : "window")")
  }
}

private struct ModelsLine: View {
  @ObservedObject var chat: LocalChatViewModel
  @ObservedObject var settings: CloudSettingsModel
  @ObservedObject var start: StartPreferences

  var body: some View { Text(SettingsAnswers(mode: start.mode, chat: chat, settings: settings).line) }
}

private struct AbilitiesLine: View {
  @ObservedObject var permissions: MacPermissionState

  var body: some View {
    Text(SettingsAbility.line(ready: SettingsAbility.allCases.filter { $0.missing(permissions) == nil }.count))
  }
}

private struct PrivacyLine: View {
  @ObservedObject var screen: ScreenSettings

  var body: some View { Text(SettingsRoutes.pictures(allowed: screen.allowCloudScreenshots, answered: screen.hasExplainedCloudPermission).line) }
}

private struct ShortcutsLine: View {
  @ShortcutKeys(.summon) private var keys

  var body: some View { Text(keys.map { "\($0) opens Enigma" } ?? "No shortcut opens Enigma") }
}

private struct AboutLine: View {
  @ObservedObject var updater: AppUpdater

  var body: some View {
    let state = switch updater.pendingUpdate?.stage {
    case .readyToInstall: "update ready"
    case .available: "update available"
    case nil: updater.automaticallyChecksForUpdates ? "checks once a day" : "doesn’t check for updates"
    }
    Text("\(AboutSettingsPage.version), \(state)")
  }
}

extension SettingsAnswers {
  @MainActor init(mode: ChatMode, chat: LocalChatViewModel, settings: CloudSettingsModel) {
    let provider = settings.preferredProvider
    let isConnected = settings.hasCloudAccess(for: provider)
    self.init(mode: mode, localModel: chat.installedModel?.displayName, cloud: isConnected ? provider.shortName : nil,
              autoUsesCloud: isConnected && settings.autoCloudConfiguration() != nil,
              recipient: provider == .free ? "Google" : nil)
  }
}

#if DEBUG
#Preview("Settings, Paper") {
  SettingsView.live().enigmaTheme(.paper)
}

#Preview("Settings, Ink") {
  SettingsView.live(initialDestination: .cloud).enigmaTheme(.ink)
}
#endif
