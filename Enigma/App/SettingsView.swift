import AppKit
import SwiftUI

// The Settings window: plain-text navigation with a dot on the selected
// section, and pages of hairline-divided rows.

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

/// Settings. The window it sits in applies the theme.
struct SettingsView: View {
  /// A Settings page. `.settingsDestinationRequested` with one of these opens it.
  /// A page with its "› Advanced" already open, like the model menu's Manage models… in Cloud.
  struct SettingsRequest {
    let destination: SettingsDestination
    let opensAdvanced: Bool
  }

  enum SettingsDestination: String, CaseIterable, Identifiable {
    // Grouped as Enigma, Models, Abilities, Privacy, then About.
    // The first four raw values are the old pages', so deep links still work.
    case general, shortcuts, local, cloud, search, selection, screen, files, messages, permissions, approvals, about

    var id: Self { self }

    static func opensAdvanced(_ object: Any?) -> Bool { (object as? SettingsRequest)?.opensAdvanced == true }

    /// A destination, a request, its raw value, or "discover" (removed; opens .local). Anything else is nil.
    static func requested(_ object: Any?) -> SettingsDestination? {
      if let destination = object as? SettingsDestination { return destination }
      if let request = object as? SettingsRequest { return request.destination }
      guard let name = object as? String else { return nil }
      return name == "discover" ? .local : SettingsDestination(rawValue: name)
    }

    /// The sidebar's groups, in order. About stands alone at the bottom.
    static let groups: [(title: String?, items: [SettingsDestination])] = [
      ("Enigma", [.general, .shortcuts]),
      ("Models", [.local, .cloud]),
      ("Abilities", [.search, .selection, .screen, .files, .messages]),
      ("Privacy", [.permissions, .approvals]),
      (nil, [.about]),
    ]

    var title: String {
      switch self {
      case .general: "General"
      case .shortcuts: "Shortcuts"
      case .local: "On this Mac"
      case .cloud: "Cloud"
      case .search: "Search and maps"
      case .selection: "Selection"
      case .screen: "Screen"
      case .files: "Files"
      case .messages: "Messages"
      case .permissions: "Permissions"
      case .approvals: "Approvals"
      case .about: "About"
      }
    }

    /// The one short line under the page's heading.
    var subtitle: String {
      switch self {
      case .general: "How Enigma looks and starts."
      case .shortcuts: "Enigma works from the keyboard. Change any shortcut."
      case .local: "Models that run on this Mac, with nothing sent anywhere."
      case .cloud: "Optional ChatGPT and Claude, for harder questions."
      case .search: "Web search, places and weather."
      case .selection: "Ask about text you select in any app."
      case .screen: "Ask about what’s on your screen."
      case .files: "Attach files and folders, and save files from a chat."
      case .messages: "Read and send your texts, in your own words."
      case .permissions: "Everything Enigma can ask macOS for, in one place."
      case .approvals: "What you’ve allowed Enigma to do without asking."
      case .about: "Version and updates."
      }
    }

    var symbol: String {
      switch self {
      case .general: "slider.horizontal.3"
      case .shortcuts: "keyboard"
      case .local: "cpu"
      case .cloud: "cloud"
      case .search: "magnifyingglass"
      case .selection: "text.cursor"
      case .screen: "rectangle.dashed"
      case .files: "folder"
      case .messages: "message"
      case .permissions: "lock"
      case .approvals: "checkmark.shield"
      case .about: "info.circle"
      }
    }

    /// Words the sidebar's search finds this page by, besides its title.
    var keywords: [String] {
      switch self {
      // Old page names stay as keywords, so they still find the new pages.
      case .general: ["appearance", "theme", "dark mode", "light", "start mode", "auto", "sidebar", "welcome", "replay",
                      "tour", "commands", "wording"]
      case .shortcuts: ["keyboard", "keybinds", "double-tap", "option", "control", "hotkey", "summon", "interval", "speed"]
      case .local: ["local models", "download", "install", "gguf", "memory", "performance", "import", "context size"]
      case .cloud: ["cloud and search", "chatgpt", "gpt", "claude", "codex", "openai", "anthropic", "gemini", "api key", "keychain",
                    "provider", "preferred model", "model id", "manual", "subscription", "plan", "sign in", "sign out",
                    "effort", "thinking capacity"]
      case .search: ["web", "brave", "location", "weather", "places", "maps", "blocked sites"]
      case .selection: ["edit", "replace", "revision", "private"]
      case .screen: ["screenshot", "snapshot", "screen recording", "cloud"]
      case .files: ["attach", "folder", "undo", "codex", "save", "documents"]
      case .messages: ["imessage", "sms", "texts", "full disk access", "contacts"]
      case .permissions: ["accessibility", "screen recording", "full disk access", "contacts", "automation", "location", "privacy"]
      case .approvals: ["always", "allowed", "grants", "privacy"]
      case .about: ["version", "update", "check for updates", "bug", "report a bug", "feedback"]
      }
    }

    /// The page's rows, by the titles they show, for search to land on. `inAdvanced` are under its "› Advanced".
    @MainActor
    var rows: [(title: String, inAdvanced: Bool)] {
      func rows(_ titles: [String], advanced: [String] = []) -> [(title: String, inAdvanced: Bool)] {
        titles.map { ($0, false) } + advanced.map { ($0, true) }
      }
      return switch self {
      case .general:
        rows(["Appearance", "Start mode", "Show sidebar", "Recognize commands from your wording", "Welcome and tour"])
      case .shortcuts:
        rows([ShortcutAction.summon.title, ShortcutAction.selection.title, "Same as summon", "Backup for selected text",
              "Double-tap speed"] + ShortcutAction.window.map(\.title))
      case .local: []
      case .cloud:
        rows(["ChatGPT", "Claude", "Free models"],
             advanced: ["Preferred provider", "Preferred model", "Manual model ID", "Model list", "OpenAI API", "Anthropic API", "Gemini API"])
      case .search:
        rows([WebSearchSettingsSection.statusTitle, "Search automatically", "Use location for nearby questions"],
             advanced: [WebSearchSettingsSection.braveTitle, WebSearchSettingsSection.blockedTitle])
      case .selection:
        rows(["Automatically replace selected text", SelectionEditingSettings.privateChatsTitle, MacPermission.accessibility.title])
      case .screen: rows(["Allow screenshots to be sent to cloud models", MacPermission.screenRecording.title])
      case .files: rows(["Attach", "Changes", "Save folder"])
      case .messages: rows([MacPermission.fullDiskAccess.title, MacPermission.contacts.title, "Always allowed"])
      case .permissions: rows(MacPermission.allCases.map(\.title) + ["Location"])
      case .approvals: []
      case .about: rows(["Version", "Check for updates automatically", "Install updates automatically", "Report a bug"])
      }
    }

    /// Up to three of the page's rows whose titles match, for the list under it.
    @MainActor
    func matchingRows(_ query: String) -> [(title: String, inAdvanced: Bool)] {
      let words = Self.words(query)
      guard !words.isEmpty else { return [] }
      return Array(rows.filter { row in
        let own = Self.words(row.title)
        return words.allSatisfy { word in own.contains { $0.hasPrefix(word) } }
      }.prefix(3))
    }

    /// What Return in the search field opens: the page whose own words match best.
    static func firstMatch(_ query: String) -> SettingsDestination? {
      allCases.filter { $0.matches(query) }.max { $0.score(query) < $1.score(query) }
    }

    /// Every word of the query starts a word of the page's title or keywords.
    func matches(_ query: String) -> Bool {
      let words = Self.words(query)
      let own = Self.words(([title] + keywords).joined(separator: " "))
      return words.allSatisfy { word in own.contains { $0.hasPrefix(word) } }
    }

    /// Whole words beat prefixes, and the title beats keywords; ties keep the sidebar's order.
    private func score(_ query: String) -> Int {
      let titleWords = Self.words(title), keywordWords = Self.words(keywords.joined(separator: " "))
      return Self.words(query).reduce(0) { total, word in
        total + (titleWords.contains(word) ? 3 : keywordWords.contains(word) ? 2 : 0)
      }
    }

    /// Lowercased words, split at anything but letters and digits, with a plural "s" dropped.
    private static func words(_ text: String) -> [String] {
      text.lowercased().split { !$0.isLetter && !$0.isNumber }.map { word in
        word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : String(word)
      }
    }
  }

  static let windowSize = CGSize(width: 820, height: 680)
  static let navigationWidth: CGFloat = 200
  static let pagePadding: CGFloat = 30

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
  @State private var destination: SettingsDestination
  @State private var query = ""
  /// The page asked for opens its Advanced; any other navigation closes it again.
  @State private var opensAdvanced = false
  /// The row the search was last sent to.
  @State private var landing: SettingsLanding?
  /// The landing whose row is on the page and lit.
  @State private var landed: UUID?
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale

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
       size: CGSize = SettingsView.windowSize, opensAdvanced: Bool = false) {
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
    _destination = State(initialValue: initialDestination)
    _opensAdvanced = State(initialValue: opensAdvanced)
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
    .onReceive(NotificationCenter.default.publisher(for: .settingsDestinationRequested)) { notification in
      if let requested = SettingsDestination.requested(notification.object) {
        select(requested)
        opensAdvanced = SettingsDestination.opensAdvanced(notification.object)
      }
    }
  }

  /// At once, as Mac settings do.
  private func select(_ item: SettingsDestination, row: (title: String, inAdvanced: Bool)? = nil) {
    destination = item
    opensAdvanced = row?.inAdvanced == true
    landing = row.map { SettingsLanding(title: $0.title) }
  }

  // MARK: Navigation

  private var navigation: some View {
    VStack(alignment: .leading, spacing: 2) {
      // Finds a page by its name or what's on it; Return opens the first match.
      EnigmaTextField("Search", text: $query, accessibilityLabel: "Search Settings", onSubmit: {
        if let first = SettingsDestination.firstMatch(query) {
          select(first)
        } else if let page = SettingsDestination.allCases.first(where: { !$0.matchingRows(query).isEmpty }) {
          select(page, row: page.matchingRows(query).first)
        }
      })
      .padding(.horizontal, 12)
      .padding(.bottom, 6)
      .enigmaTestMarker("Search Settings")
      // What's found can be taller than the window.
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(SettingsDestination.groups.enumerated()), id: \.offset) { _, group in
            let items = group.items.filter { $0.matches(query) || !$0.matchingRows(query).isEmpty }
            if !items.isEmpty {
              if let title = group.title {
                Text(title)
                  .font(EnigmaTypography.ui(12, weight: .semibold))
                  .foregroundStyle(palette.textSecondary.color)
                  .padding(.horizontal, 4)
                  .padding(.top, 14)
                  .padding(.bottom, 3)
                  .accessibilityAddTraits(.isHeader)
              } else {
                Spacer().frame(height: 10)
              }
              ForEach(items) { item in
                SettingsNavigationItem(item: item, isSelected: destination == item) { select(item) }
                ForEach(item.matchingRows(query), id: \.title) { row in
                  SettingsFoundRow(title: row.title) { select(item, row: row) }
                }
              }
            }
          }
          if SettingsDestination.allCases.allSatisfy({ !$0.matches(query) && $0.matchingRows(query).isEmpty }) {
            Text("No matches")
              .font(EnigmaTypography.ui(12.5))
              .foregroundStyle(palette.textTertiary.color)
              .padding(.horizontal, 4)
              .padding(.top, 8)
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .padding(.top, 14)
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

  // MARK: Page

  private var page: some View {
    ScrollViewReader { scroll in
      pageScroll
        .onReceive(NotificationCenter.default.publisher(for: .settingsRowLanded)) { notification in
          guard let landing, notification.object as? UUID == landing.id else { return }
          scroll.scrollTo(landing.id, anchor: .center)
          landed = landing.id
        }
        // Over once it has shown, so opening Advanced by hand later doesn't go back to it.
        .task(id: landed) {
          guard let landed else { return }
          try? await Task.sleep(for: SettingsLandingFill.hold + .seconds(SettingsLandingFill.fade * 2))
          if !Task.isCancelled, landing?.id == landed { landing = nil }
        }
    }
  }

  private var pageScroll: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        SettingsPageHeader(destination: destination)
          // A page that starts with a card, not a heading, still clears the subtitle.
          .padding(.bottom, 16)
        pageContent
      }
      .settingsCards(inset: 14)
      .padding(.horizontal, Self.pagePadding)
      .padding(.top, 16)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
    .environment(\.settingsOpensAdvanced, opensAdvanced)
    .environment(\.settingsLanding, landing)
    // Each page gets its own scroll position.
    .id(destination)
  }

  @ViewBuilder private var pageContent: some View {
    switch destination {
    case .general:
      GeneralSettingsPage(appearance: appearance, startPreferences: startPreferences, chat: chat)
    case .shortcuts:
      ShortcutEditor()
    case .local:
      LocalModelManagerSection(advisor: advisor, chat: chat, cloud: settings)
    case .cloud:
      CloudSettingsPage(settings: settings)
    case .search:
      SearchSettingsPage(search: search, location: location)
    case .selection:
      SelectionSettingsPage(selectionEditing: selectionEditing)
    case .screen:
      ScreenSettingsSection(settings: screen)
      SettingsPermissionRow(.screenRecording, subtitle: "Needed for /screen and /snapshot.")
      // Closes the links' card.
      EnigmaHairline()
    case .files:
      FilesSettingsPage()
    case .messages:
      MessagesSettingsSection(part: .about)
      SettingsPermissionRow(.fullDiskAccess, subtitle: "Needed to read your chats.")
      SettingsPermissionRow(.contacts, subtitle: "Needed to show names instead of numbers.")
      SettingsLink("Always allowed", subtitle: "Chats you let Enigma read without asking.", to: .approvals)
      EnigmaHairline()
    case .permissions:
      PermissionsSettingsPage()
    case .approvals:
      MessagesSettingsSection(part: .approvals)
    case .about:
      AboutSettingsPage(updater: updater)
    }
  }
}

/// A section in the navigation: its glyph and name, darker with a dot when selected.
private struct SettingsNavigationItem: View {
  let item: SettingsView.SettingsDestination
  let isSelected: Bool
  let action: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  var body: some View {
    let emphasized = isSelected || isHovered
    Button(action: action) {
      HStack(spacing: 0) {
        Image(systemName: item.symbol)
          .font(EnigmaTypography.navigationSymbol)
          .frame(width: 18)
          .foregroundStyle((isSelected ? palette.accentText : emphasized ? palette.textPrimary : palette.textSecondary).color)
          .padding(.trailing, 8)
          .accessibilityHidden(true)
        Text(item.title)
          .font(EnigmaTypography.ui(13, weight: isSelected ? .medium : .regular))
          .foregroundStyle((emphasized ? palette.textPrimary : palette.textSecondary).color)
          .lineLimit(1)
        Spacer(minLength: 2)
        EnigmaSelectionDot(isSelected: isSelected)
      }
      .padding(.vertical, 6)
      .padding(.horizontal, 4)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 6, outset: 0)
    .onHover { isHovered = $0 }
    .accessibilityLabel(item.title)
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    .enigmaTestMarker("Settings section \(item.title)")
  }
}

/// A row the search found, under its page.
private struct SettingsFoundRow: View {
  let title: String
  let action: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @FocusState private var isFocused: Bool
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(EnigmaTypography.ui(12))
        .foregroundStyle((isHovered ? palette.textPrimary : palette.textSecondary).color)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.leading, 30)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($isFocused)
    .focusEffectDisabled()
    .enigmaFocusRing(isFocused, palette: palette, cornerRadius: 6, outset: 0)
    .onHover { isHovered = $0 }
    .help(title)
    .enigmaTestMarker("Found \(title)")
  }
}

/// A page's semibold heading and its one secondary line.
struct SettingsPageHeader: View {
  let title: String
  let subtitle: String
  @Environment(\.enigmaPalette) private var palette

  init(destination: SettingsView.SettingsDestination) {
    title = destination.title
    subtitle = destination.subtitle
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(EnigmaTypography.ui(20, weight: .semibold))
        .tracking(-0.3)
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
      Text(subtitle)
        .font(EnigmaTypography.ui(13))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
    .enigmaTestMarker("Settings page \(title)")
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
