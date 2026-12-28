import Foundation

// What Settings says and finds, apart from how it draws it.

/// A page of Settings, in the sidebar's order.
enum SettingsPage: String, CaseIterable, Identifiable {
  case general, models, abilities, privacy, shortcuts, about

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: "General"
    case .models: "Models"
    case .abilities: "Abilities"
    case .privacy: "Privacy"
    case .shortcuts: "Shortcuts"
    case .about: "About"
    }
  }
}

/// A line that opens in place, so a link or a search result can open it.
enum SettingsRowID: Hashable {
  // Abilities
  case search, selection, screen, files, messages
  // Models
  case model(String), ownModel, thisMac, chatGPT, claude, freeModels, apiKeys
  /// Whichever model or account is in use.
  case modelInUse, accountInUse
  // Shortcuts
  case moreForSelection, commandShortcuts

  /// The row that holds a provider's account.
  init(_ provider: CloudProviderID) {
    self = switch provider {
    case .chatGPT: .chatGPT
    case .claudeCode: .claude
    case .free: .freeModels
    case .openAI, .anthropic, .gemini: .apiKeys
    }
  }
}

/// Where Settings is: its page, and the one row open on each page.
struct SettingsPlace: Equatable {
  var page: SettingsPage = .general
  private var openRows: [SettingsPage: SettingsRowID] = [:]

  init(page: SettingsPage = .general, openRow: SettingsRowID? = nil) {
    self.page = page
    openRows[page] = openRow
  }

  var openRow: SettingsRowID? {
    get { openRows[page] }
    set { openRows[page] = newValue }
  }

  mutating func toggle(_ row: SettingsRowID) { openRow = openRow == row ? nil : row }
}

// MARK: Search

/// Something the search finds: a setting by the words people use for it, and where it is.
struct SettingsEntry: Equatable, Identifiable {
  let title: String
  let page: SettingsPage
  /// The row it is, or is inside of.
  var row: SettingsRowID?
  var keywords = ""
  /// The title it has on its page, where that needs the lines around it to make sense.
  var target: String
  /// The heading to land on instead when no model is in use.
  var otherwise: String?

  var id: String { title }

  init(_ title: String, _ page: SettingsPage, _ row: SettingsRowID? = nil, _ keywords: String = "", target: String? = nil,
       otherwise: String? = nil) {
    self.title = title
    self.page = page
    self.row = row
    self.keywords = keywords
    self.target = target ?? title
    self.otherwise = otherwise
  }

  /// As many as the sidebar shows without scrolling far.
  static let limit = 9

  static let all: [SettingsEntry] = first + windowShortcuts + last

  private static let first: [SettingsEntry] = [
    .init("How Enigma looks", .general, nil, "appearance theme light dark mode system color"),
    .init("Text size", .general, nil, "font bigger larger smaller zoom reading"),
    .init("What the shortcut opens", .general, nil, "panel window summon open"),
    .init("Open at login", .general, nil, "start startup launch boot restart login items"),
    .init("Show in the Dock", .general, nil, "icon command tab menu bar hidden"),
    .init("Show the sidebar", .general, nil, "recents history chats"),
    .init("Welcome and tour", .general, nil, "replay setup"),

    .init("Who should answer new chats?", .models, nil, "start mode auto local cloud default route"),
    .init("On this Mac", .models, nil, "local models download install memory offline"),
    .init("Chat memory", .models, .modelInUse, "context size window tokens", otherwise: "On this Mac"),
    .init("Speed on this Mac", .models, .modelInUse, "check performance benchmark tokens a second", otherwise: "On this Mac"),
    .init("Use your own model file", .models, .ownModel, "gguf import engine"),
    .init("This Mac", .models, .thisMac, "hardware chip disk memory bandwidth check catalog"),
    .init("In the cloud", .models, nil, "provider account subscription plan cloud and search"),
    .init("ChatGPT", .models, .chatGPT, "gpt codex openai sign in out subscription plan"),
    .init("Claude", .models, .claude, "anthropic claude code sign in out connect subscription plan"),
    .init("Free models", .models, .freeModels, "gemini google key"),
    .init("API keys", .models, .apiKeys, "openai anthropic gemini keychain provider"),
    .init("Cloud model", .models, .accountInUse, "preferred model id manual list refresh", target: "Model"),
    .init("Thinking", .models, .accountInUse, "effort thinking capacity reasoning", otherwise: "Model"),

    .init("Search the web and find places", .abilities, .search, "internet news weather maps"),
    .init("Search without being asked", .abilities, .search, "automatic web"),
    .init("Use my location for nearby questions", .abilities, .search, "places maps weather"),
    .init("Blocked sites", .abilities, .search, "web never use domain"),
    .init("Search with Brave instead", .abilities, .search, "web api key"),
    .init("Ask about text you select", .abilities, .selection, "selection edit translate explain"),
    .init("Put edits straight back", .abilities, .selection, "replace automatically edit"),
    .init("Never save selection chats", .abilities, .selection, "private history keep", target: "Never save these chats"),
    .init("Ask about what’s on your screen", .abilities, .screen, "screenshot snapshot capture"),
    .init("Let cloud models see pictures", .abilities, .screen, "screenshot image upload allow"),
    .init("Attach, change and save files", .abilities, .files, "documents folder undo codex"),
    .init("Save folder", .abilities, .files, "documents where"),
    .init("Read and send your texts", .abilities, .messages, "messages imessage sms"),

    .init("What leaves this Mac", .privacy, nil, "cloud data sent"),
    .init("Screen Recording", .privacy, nil, "permission macos screenshot"),
    .init("Accessibility", .privacy, nil, "permission macos selection"),
    .init("Full Disk Access", .privacy, nil, "permission macos messages"),
    .init("Contacts", .privacy, nil, "permission macos messages names"),
    .init("Automation", .privacy, nil, "permission macos messages send"),
    .init("Location", .privacy, nil, "permission macos places"),
    .init("What you always allow", .privacy, nil, "approvals always allowed grants"),

    .init("Open or hide Enigma", .shortcuts, nil, "summon hotkey keyboard keybind"),
    .init("Ask about selected text", .shortcuts, nil, "double tap option selection hotkey keyboard"),
    .init("Use one shortcut for both", .shortcuts, .moreForSelection, "same as summon"),
    .init("Double-tap speed", .shortcuts, .moreForSelection, "interval"),
    .init("Backup for selected text", .shortcuts, .moreForSelection, "space", target: "Backup"),
  ]

  private static let windowShortcuts: [SettingsEntry] = ShortcutAction.window.map { SettingsEntry($0.title, .shortcuts, nil, "keyboard") }

  private static let last: [SettingsEntry] = [
    .init("Give a command its own shortcut", .shortcuts, .commandShortcuts, "slash"),

    .init("Check for updates once a day", .about, nil, "version automatic"),
    .init("Install updates by itself", .about, nil, "download automatic"),
    .init("Report a bug", .about, nil, "something wrong feedback problem", target: "Something wrong?"),
  ]

  /// What a search shows, best first. `models` are the ones listed on Models, by ID and name.
  static func matches(_ query: String, models: [(id: String, name: String)] = []) -> [SettingsEntry] {
    let words = Self.words(query)
    guard !words.isEmpty else { return [] }
    let entries = all + models.map { SettingsEntry($0.name, .models, .model($0.id), "local model download install") }
    var found: [(entry: SettingsEntry, score: Int, index: Int)] = []
    for (index, entry) in entries.enumerated() {
      if let score = entry.score(words) { found.append((entry, score, index)) }
    }
    found.sort { one, other in one.score == other.score ? one.index < other.index : one.score > other.score }
    return found.prefix(limit).map(\.entry)
  }

  /// Nil unless every word starts one of the entry's. The title counts most, then its keywords, then its
  /// page's name; a whole word beats the start of one.
  private func score(_ words: [String]) -> Int? {
    let places = [(Self.words(title), 4), (Self.words(keywords), 2), (Self.words(page.title), 1)]
    var total = 0
    for word in words {
      let best = places.compactMap { own, weight in
        own.contains(word) ? weight * 2 : own.contains { $0.hasPrefix(word) } ? weight : nil
      }.max()
      guard let best else { return nil }
      total += best
    }
    return total
  }

  /// Lowercased words, split at anything but letters and digits, with a plural "s" dropped.
  private static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map { word in
      word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : String(word)
    }
  }
}

// MARK: Who answers

/// Who answers new chats, in the words of Models' question, the sidebar and Privacy.
struct SettingsAnswers: Equatable {
  var mode: ChatMode
  /// The model in use on this Mac, or nil without one.
  var localModel: String?
  /// The cloud account in use, or nil when it isn't connected.
  var cloud: String?
  /// False while Auto may not use the account, as with free models kept out of it.
  var autoUsesCloud: Bool
  /// Who gets the words, where that isn't the account's name.
  var recipient: String?

  /// Who gets a question that leaves this Mac.
  var sentTo: String? { cloud.map { recipient ?? $0 } }

  /// The sidebar's line, like "Auto: Bonsai 2 9B, ChatGPT".
  var line: String {
    switch mode {
    case .auto:
      let names = [localModel, autoUsesCloud ? cloud : nil].compactMap(\.self)
      return "Auto: " + (names.isEmpty ? "nothing to answer yet" : names.joined(separator: ", "))
    case .local: return "Local: " + (localModel ?? "no model yet")
    case .cloud: return "Cloud: " + (cloud ?? "no account yet")
    }
  }

  /// What the chosen mode means, under Models' question.
  var sentence: String {
    switch mode {
    case .auto:
      switch (localModel != nil, autoUsesCloud ? sentTo : nil) {
      case (true, let sentTo?):
        return "Most questions stay on this Mac. Code, hard questions and very long ones go to \(sentTo)."
      case (true, nil):
        return cloud.map { "Every question is answered on this Mac. Auto isn’t using \($0)." }
          ?? "Every question is answered on this Mac. Connect an account below and Auto sends it the hard ones."
      case (false, let sentTo?): return "Every question goes to \(sentTo), until you install a model below."
      case (false, nil): return "Nothing can answer yet. Install a model or connect an account below."
      }
    case .local:
      return localModel == nil ? "Install a model below first. Nothing goes to a cloud model."
        : "Every answer is written on this Mac. Nothing goes to a cloud model."
    case .cloud: return sentTo.map { "Every question goes to \($0)." } ?? "Connect an account below first."
    }
  }
}

// MARK: What leaves this Mac

/// One line of Privacy's drawing: whether something goes, waits for a yes, or stays, and who gets it.
struct SettingsRoute: Equatable {
  enum Way: Equatable { case goes, asks, stays }

  let way: Way
  /// Who gets it, or would after a yes.
  var to: String?
  /// What the line says where it stops.
  var stop = "stays here"
  let note: String

  /// Privacy's line in the sidebar, for the pictures route.
  var line: String {
    switch way {
    case .goes: "Pictures may go to the cloud"
    case .asks: "Asks before sending a picture"
    case .stays: "Pictures stay on this Mac"
    }
  }

  var spoken: String {
    switch way {
    case .goes: "Goes to \(to ?? "the cloud")"
    case .asks: "\(stop.prefix(1).uppercased() + stop.dropFirst()), then goes to \(to ?? "the cloud")"
    case .stays: "Stays on this Mac"
    }
  }
}

/// What Privacy draws, from the settings that decide it.
struct SettingsRoutes: Equatable {
  var answers: SettingsAnswers
  var picturesAllowed = false
  /// Until a picture has been asked about once, Enigma asks instead of refusing.
  var hasAnsweredPictures = false
  var locationAllowed = false
  /// The switch is on and macOS hasn't been asked yet.
  var macOSAsksForLocation = false
  var searchesAutomatically = true
  var usesBrave = false
  /// Something is always allowed, so not every request asks.
  var hasAlwaysAllowed = false

  var questions: SettingsRoute {
    switch answers.mode {
    case .local:
      return .init(way: .stays, note: answers.localModel == nil ? "New chats use Local, which needs a model first."
                   : "New chats are answered on this Mac. You can still choose Cloud in one chat.")
    case .auto:
      guard answers.autoUsesCloud, let to = answers.sentTo else {
        return .init(way: .stays, note: answers.localModel == nil ? "Nothing can answer yet. Models sets that up."
                     : "New chats are answered on this Mac. Auto has no cloud model to use.")
      }
      return .init(way: .goes, to: to, note: answers.localModel == nil ? "Every question, because this Mac has no model yet."
                   : "In Auto, code, hard questions and very long ones. The rest stays here.")
    case .cloud:
      guard let to = answers.sentTo else { return .init(way: .stays, note: "New chats use Cloud, which needs an account first.") }
      return .init(way: .goes, to: to, note: "Every question, because new chats use Cloud.")
    }
  }

  var pictures: SettingsRoute { Self.pictures(allowed: picturesAllowed, answered: hasAnsweredPictures) }

  static func pictures(allowed: Bool, answered: Bool) -> SettingsRoute {
    if allowed {
      return .init(way: .goes, to: "cloud models", note: "Screenshots and images you attach, whenever a cloud model answers.")
    }
    guard answered else {
      return .init(way: .asks, to: "cloud models", stop: "asks first", note: "Enigma asks before a cloud model sees its first picture.")
    }
    return .init(way: .stays, note: "No picture goes to a cloud model. Text read from one still can.")
  }

  /// Only the text waits for a yes: `list_conversations` and `search_contacts` never ask.
  var messages: SettingsRoute {
    let texts = "A cloud model reads your texts only after you allow it\(hasAlwaysAllowed ? ", or as you always allow below" : "")."
    return .init(way: .asks, to: answers.sentTo ?? "cloud models", stop: "asks first",
                 note: "\(texts) It can look up names, numbers and times without asking.")
  }

  /// Only Codex, through ChatGPT, works on files in the cloud.
  var files: SettingsRoute {
    let chatGPT = CloudProviderID.chatGPT.shortName
    if answers.mode == .cloud, answers.cloud == chatGPT {
      return .init(way: .goes, to: chatGPT, note: "New chats use Cloud, so files you attach go to Codex when you send.")
    }
    return .init(way: .asks, to: chatGPT, stop: "asks first",
                 note: "Only when you choose Cloud or Use Codex. Otherwise files are read on this Mac.")
  }

  var location: SettingsRoute {
    let shared = "The model gets your exact spot, search sites only your city, and weather and maps about 1 km. Nothing is saved."
    if locationAllowed { return .init(way: .goes, to: "who answers", note: shared) }
    if macOSAsksForLocation { return .init(way: .asks, to: "who answers", stop: "macOS asks first", note: shared) }
    return .init(way: .stays, note: "Enigma asks you for a city instead.")
  }

  /// ChatGPT and Claude Code run their own search on their servers, and use the sites only where that isn't available.
  var searches: SettingsRoute {
    let own = CloudProviderID.nativeWebSearchProviders.first { $0.shortName == answers.cloud }?.shortName
    let sites = usesBrave ? "go to Brave, with your own key." : "go to DuckDuckGo and Wikipedia, to Wikidata for facts, and to Google News for headlines."
    let words = own.map { "\($0) uses its own search when it can. Otherwise your search words \(sites)" } ?? "Your search words \(sites)"
    let note = "\(words) Weather comes from Open-Meteo and places from Apple Maps. A link you paste is opened from this Mac, without signing in, whatever this is set to."
    let to = answers.mode == .cloud ? own ?? "search sites" : "search sites"
    guard searchesAutomatically else {
      return .init(way: .asks, to: to, stop: "only if asked", note: "Only when you type /search or /maps. \(note)")
    }
    return .init(way: .goes, to: to, note: note)
  }
}

// MARK: Abilities

/// What Enigma can do besides chat, each a row on Abilities.
@MainActor
enum SettingsAbility: CaseIterable {
  case search, selection, screen, files, messages

  var row: SettingsRowID {
    switch self {
    case .search: .search
    case .selection: .selection
    case .screen: .screen
    case .files: .files
    case .messages: .messages
    }
  }

  /// The permission it can't work without.
  var needs: MacPermission? {
    switch self {
    case .selection: .accessibility
    case .screen: .screenRecording
    case .messages: .fullDiskAccess
    case .search, .files: nil
    }
  }

  /// The permission it needs that's off.
  func missing(_ permissions: MacPermissionState) -> MacPermission? {
    needs.flatMap { permissions.isGranted($0) == true ? nil : $0 }
  }

  static func line(ready: Int) -> String {
    ready == allCases.count ? "All five are ready" : "\(ready) of \(allCases.count) are ready"
  }
}
