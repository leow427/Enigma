import Foundation

/// Shared by retrieval, local inference orchestration, and cloud provider adapters.
enum AssistantActivityEvent: Sendable, Equatable {
  case phase(AssistantActivity.Phase)
  case sourcesDiscovered([WebSearchSource])
  case sourcesSelected([WebSearchSource])
  /// One line shown above the reply, such as a switch to another free model (F34).
  case notice(String)
  /// The provider ended the reply early, with this line about it.
  case cutOff(String)
  /// The site of a linked page being read (F42).
  case readingPage(String)
  /// A page of a scanned PDF being read as a picture, of all that are (F44).
  case readingScan(page: Int, of: Int)
  /// What a linked page couldn't give, for the line above the reply.
  case pageNote(String)
  /// The free pool answered on a model other than the chosen one (F34): its display name.
  case answeredBy(String)
  /// A tool gave the model what it asked for. One that was refused or failed says nothing.
  case used(AssistantActivity.Phase)
  /// A search left this Mac, or the provider reported one of its own.
  case sent(SentSearch)
  /// Services a search got nothing from (R10).
  case searchLimited(SearchLimits)
}

extension AssistantActivityEvent {
  static let lengthLimit = Self.cutOff("This reply reached its length limit.")
}

struct AssistantActivity: Sendable, Equatable, Identifiable {
  enum Phase: String, Sendable, Equatable {
    case analyzing, refiningSearch, searching, readingSources, thinking, generating
    case readingMessages, awaitingApproval
    /// Compacting the chat before it goes (F35).
    case summarizing
    /// ChatGPT or Claude Code lost its connection and is trying again.
    case reconnecting
    /// `find_places` and `get_weather` (F29): searching, with their own text (D82).
    case findingPlaces, checkingWeather
    /// `save_file` (F39).
    case savingFile
    /// `read_page`, or a link read before a model without tools answers (F42).
    case readingPage
    /// The pages of a scanned PDF (F44).
    case readingScan
    case completed, cancelled, failed

    var label: String {
      switch self {
      case .analyzing: "Analyzing query…"
      case .refiningSearch: "Preparing search query…"
      case .searching: "Searching…"
      case .readingSources: "Reading sources…"
      case .thinking: "Thinking…"
      case .generating: "Generating response…"
      case .readingMessages: "Reading Messages…"
      case .findingPlaces: "Finding places…"
      case .checkingWeather: "Checking the weather…"
      case .savingFile: "Saving file…"
      case .readingPage: "Reading the page…"
      case .readingScan: "Reading scanned pages…"
      case .awaitingApproval: "Waiting for your approval…"
      case .reconnecting: "Reconnecting…"
      case .summarizing: "Summarizing earlier messages…"
      case .completed: "Activity"
      case .cancelled: "Stopped"
      case .failed: "Request failed"
      }
    }

    var isTerminal: Bool { self == .completed || self == .cancelled || self == .failed }
    /// The model's own work, which happens where it runs. A search or a look at Messages doesn't.
    var isModelStep: Bool {
      switch self {
      case .analyzing, .thinking, .generating, .summarizing: true
      default: false
      }
    }
    var isSearching: Bool { self == .searching || self == .findingPlaces || self == .checkingWeather }
  }

  private enum Stage: Equatable {
    case running(Phase)
    /// Reading this many sources, once they have arrived.
    case reading(Int)
    case readingPage(String)
    case readingScan(page: Int, of: Int)
    case ended(Phase, during: Phase)
    /// A saved reply, which keeps its sources but not the steps that found them.
    case saved
  }

  let id: UUID
  private var stage = Stage.running(.analyzing)
  private var steps: [Phase] = [.analyzing]
  var phase: Phase {
    switch stage {
    case .running(let phase), .ended(let phase, _): phase
    case .reading: .readingSources
    case .readingPage: .readingPage
    case .readingScan: .readingScan
    case .saved: .completed
    }
  }
  /// Each step once, in the order they first ran.
  var phases: [Phase] { stage == .saved ? [] : steps }
  /// The step running now, or the one the request ended in. `phases` lists each step once, so after
  /// a tool call this is often not its last.
  var currentStep: Phase {
    if case .ended(_, let step) = stage { step } else { phase }
  }
  private(set) var sources: [WebSearchSource] = []
  private(set) var selectedSourceIDs: Set<URL>?
  private(set) var line: ReplyNotice?
  private(set) var limits: SearchLimits?
  /// What the line above the reply says. How search was limited comes last, once, however many searches ran.
  var notice: String? {
    let limited = limits?.line(foundAnything: sources.contains { $0.isLinkedPage != true } || used.contains(where: \.isSearching))
    let parts = [line?.text, limited].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }
  private(set) var answeredBy: String?
  /// The steps whose tool worked, each once.
  private(set) var used: [Phase] = []
  /// What the reply's searches sent, each text once per service, in order. Session-only.
  private(set) var searches: [SentSearch] = []

  var sourceSummary: String { "\(sources.count) " + (sources.count == 1 ? "source" : "sources") }

  /// The tools a finished request used that nothing else under the reply shows: a search, places and weather have their sources.
  private var toolsUsed: String? {
    let steps = (used + searches.map(\.service.step)).reduce(into: [Phase]()) { if !$0.contains($1) { $0.append($1) } }
    let used = steps.compactMap { phase -> String? in
      let failed = limits?.failedSteps.contains(phase) == true && !self.used.contains(phase)
      return switch phase {
      case .readingMessages: "Checked Messages"
      case .findingPlaces where sources.isEmpty && failed: "Tried to look up places"
      case .checkingWeather where sources.isEmpty && failed: "Tried to check the weather"
      case .searching where sources.isEmpty && failed: "Tried to search the web"
      case .findingPlaces where sources.isEmpty: "Looked up places"
      case .checkingWeather where sources.isEmpty: "Checked the weather"
      case .searching where sources.isEmpty: "Searched the web"
      default: nil
      }
    }
    guard let first = used.first else { return nil }
    return ([first] + used.dropFirst().map { $0.prefix(1).lowercased() + $0.dropFirst() }).joined(separator: ", ")
  }

  /// A search, a look-up, a summary or a lost connection, apart from the model writing its reply.
  var ranMoreThanTheModel: Bool {
    !sources.isEmpty || !searches.isEmpty || phases.contains { ![.analyzing, .thinking, .generating].contains($0) && !$0.isTerminal }
  }

  /// A finished request that only wrote its reply has nothing left to say.
  /// Nor has a saved reply, whose activity is only its sources.
  var showsStatus: Bool { !phases.isEmpty && (phase != .completed || toolsUsed != nil) }

  var status: String {
    if phase == .completed, let toolsUsed { return toolsUsed }
    if case .reading(let count) = stage { return "Reading sources (\(count))…" }
    if case .readingPage(let site) = stage { return "Reading \(site)…" }
    if case .readingScan(let page, let count) = stage { return "Reading page \(page) of \(count)…" }
    if phase.isTerminal && !sources.isEmpty { return "\(phase.label) · \(sourceSummary)" }
    return phase.label
  }

  mutating func apply(_ event: AssistantActivityEvent) {
    // One can leave this Mac just as the reply is stopped.
    if case .sent(let search) = event { add(search); return }
    if case .searchLimited(let new) = event {
      if limits == nil { limits = new } else { limits?.add(new) }
      return
    }
    // A notice can arrive once the reply has ended (the local fallback names itself last).
    if case .notice(let text) = event { line = ReplyNotice(text: text, kind: .fromReply); return }
    // The line above a reply may already say why another model answers.
    if case .cutOff(let text) = event { line = ReplyNotice(text: line.map { $0.text + " " + text } ?? text, kind: .fromReply); return }
    if case .pageNote(let text) = event {
      // A page read again, as when a reply starts over, says it once.
      guard line?.text.contains(text) != true else { return }
      line = ReplyNotice(text: line.map { $0.text + " " + text } ?? text, kind: .fromReply)
      return
    }
    if case .answeredBy(let model) = event { answeredBy = model; return }
    if case .used(let step) = event { if !used.contains(step) { used.append(step) }; return }
    guard !phase.isTerminal else { return }
    switch event {
    case .phase(let next):
      guard phase != next else { return }
      stage = next.isTerminal ? .ended(next, during: currentStep) : .running(next)
      if !steps.contains(next) { steps.append(next) }
    case .readingPage(let site):
      apply(.phase(.readingPage))
      stage = .readingPage(site)
    case .readingScan(let page, let count):
      apply(.phase(.readingScan))
      stage = .readingScan(page: page, of: count)
    case .sourcesDiscovered(let found):
      for source in found where source.isSafeWebLink && (selectedSourceIDs?.contains(source.id) ?? true) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) { sources[index] = source }
        else { sources.append(source) }
      }
      if !sources.isEmpty && phase != .generating {
        apply(.phase(.readingSources))
        stage = .reading(sources.count)
      }
    case .sourcesSelected(let selected):
      sources = []
      selectedSourceIDs = Set(selected.filter(\.isSafeWebLink).map(\.id))
      apply(.sourcesDiscovered(selected))
    case .notice, .cutOff, .pageNote, .answeredBy, .used, .sent, .searchLimited: break
    }
  }

  /// A reply that runs again keeps its line, and what its first run sent, which has left this Mac all the same,
  /// with what never answered it.
  init(id: UUID, keeping searches: [SentSearch] = [], line: ReplyNotice? = nil, limits: SearchLimits? = nil) {
    self.id = id
    self.searches = searches
    self.line = line
    self.limits = limits
  }

  /// Fills the line, unless it already says something.
  mutating func addLine(_ text: String) { line = line ?? ReplyNotice(text: text, kind: .chosenHere) }

  private mutating func add(_ search: SentSearch) {
    guard let index = searches.firstIndex(where: { $0.text == search.text && $0.service == search.service }) else {
      searches.append(search)
      return
    }
    if search.hasArea { searches[index].hasArea = true }
  }

  static func savedSources(_ sources: [WebSearchSource], messageID: UUID) -> Self {
    var activity = Self(id: messageID)
    activity.apply(.sourcesSelected(sources))
    activity.stage = .saved
    return activity
  }
}

extension URL {
  /// A web page, and not one that hides where it goes behind a user name (`https://bank.com@evil.example`).
  var isSafeWebLink: Bool {
    ["http", "https"].contains(scheme?.lowercased() ?? "") && !(host ?? "").isEmpty && user == nil && password == nil
  }
}

extension WebSearchSource {
  var isSafeWebLink: Bool { url.isSafeWebLink }

  var siteName: String {
    let host = url.host ?? url.absoluteString
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
}

extension WebSearchSource {
  /// "Never use this site" isn't offered on Apple Maps or Open-Meteo sources (spec §8).
  var allowsBlocking: Bool {
    guard isSafeWebLink, let host = url.host(percentEncoded: false)?.lowercased() else { return false }
    return !["maps.apple.com", "open-meteo.com"].contains { host == $0 || host.hasSuffix("." + $0) }
  }
}

/// What a source row's "Never use this site" does (spec §8). The shell sets it for the main window
/// and the compact panel; without it, rows offer no action.
struct SourceBlocking {
  let settings: WebSearchSettings

  /// The registrable domain, by the same rule as `WebSearchSettings.block(_:)`.
  @MainActor func domain(_ url: URL) -> String { settings.domain(of: url) ?? WebSearchSource(title: "", url: url).siteName }
  /// The domain this blocked, or nil if the site was blocked already.
  @discardableResult
  @MainActor func block(_ url: URL) -> String? {
    guard !settings.isBlocked(url) else { return nil }
    settings.block(url)
    return settings.isBlocked(url) ? domain(url) : nil
  }
  @MainActor func unblock(_ domain: String) { settings.unblock(domain) }

  /// The context-menu item and accessibility action, such as "Never use bbc.co.uk".
  @MainActor func neverUseLabel(for url: URL) -> String { "Never use \(domain(url))" }
}
