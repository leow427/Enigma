import Foundation

enum ChatMode: String, Codable, CaseIterable, Sendable, Identifiable {
  case auto
  case local
  case cloud

  var id: Self { self }

  var displayName: String { rawValue.capitalized }
}

struct Route: Codable, Sendable, Equatable {
  let mode: ChatMode
  let providerID: String
  let modelID: String
  let usesNetwork: Bool
  /// Auto chose this cloud route (F34): the free pool keeps Gemini's free tier out unless the user
  /// allowed it, and never saves Auto's step-downs as the user's choice. Not encoded.
  var isAuto = false

  private enum CodingKeys: String, CodingKey { case mode, providerID, modelID, usesNetwork }

  static func local(_ modelID: String) -> Route {
    Route(mode: .local, providerID: "local", modelID: modelID, usesNetwork: false)
  }

  static func cloud(_ provider: CloudProviderID, modelID: String, isAuto: Bool = false) -> Route {
    Route(mode: .cloud, providerID: provider.rawValue, modelID: modelID, usesNetwork: true, isAuto: isAuto)
  }

  func using(_ modelID: String) -> Route {
    Route(mode: mode, providerID: providerID, modelID: modelID, usesNetwork: usesNetwork, isAuto: isAuto)
  }
}

/// The approximate location a provider's search may use once the user allows it for that provider
/// (F30, spec §2a). Never coordinates.
struct ProviderSearchLocation: Sendable, Equatable {
  var city: String?
  var region: String?
  /// ISO 3166-1 alpha-2.
  var countryCode: String?
  /// The Mac's IANA time zone identifier.
  var timeZone: String?

  /// "City, Region, Country" with missing parts left out, for the card and the instruction.
  var displayName: String {
    let country = countryCode.map { Locale(identifier: "en_US").localizedString(forRegionCode: $0) ?? $0 }
    return [city, region, country].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }.joined(separator: ", ")
  }
}

/// A request that uses the provider's own web search tool instead of Enigma's `web_search` (F30).
struct ProviderSearch: Sendable, Equatable {
  /// F29's blocked sites, most recently blocked first. Empty until F29.
  var blockedDomains: [String] = []
  /// Set only for a nearby question, after the user allowed it for this provider (spec §2a).
  var location: ProviderSearchLocation? = nil
}

struct ChatRequest: Sendable, Equatable {
  let sessionID: UUID
  let messages: [ChatMessage]
  let route: Route
  var image: PreparedScreenImage? = nil
  var allowsCloudImages = false
  /// Nil: no provider search, as before F30.
  var providerSearch: ProviderSearch? = nil
}

enum ChatEvent: Sendable, Equatable {
  case activity(AssistantActivityEvent)
  case token(String)
  case completed
}

protocol ChatProvider: Sendable {
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error>
}

struct MessageAttachment: Codable, Sendable, Equatable {
  let name: String
  let isDirectory: Bool
}

/// Where a reply ran: the model and route of the request that wrote it.
struct ReplyOrigin: Sendable, Equatable {
  let mode: ChatMode
  let providerID: String
  let modelName: String
  /// The provider's own web search ran the reply's searches (F30).
  var providerSearch = false
  /// Brave answered one of the reply's searches: a Brave key was saved (D128, D131).
  var braveSearch = false
}

/// The text read from a message's screenshot, kept while Enigma runs so a follow-up can ask about it.
struct ScreenText: Sendable, Equatable {
  let text: String
  /// Only a model on this Mac has seen it, so a cloud model isn't sent it later.
  let staysOnThisMac: Bool
}

struct ChatMessage: Codable, Sendable, Equatable, Identifiable {
  enum Role: String, Codable, Sendable {
    case user
    case assistant
  }

  /// What a user message's turn was (F3). Session-only: a reopened chat has none.
  enum TurnKind: Sendable {
    case chat, files, messages, screen, selection
  }

  let id: UUID
  let role: Role
  var content: String
  var searchSources: [WebSearchSource]?
  let createdAt: Date
  // Session-only UI data: never serialize screenshot pixels or send them as chat text.
  var activity: AssistantActivity? = nil
  var imagePreview: Data? = nil
  var screenText: ScreenText? = nil
  var extendedThinking: Bool? = nil
  /// Whether a user message was sent with a search, typed or on its chip, for asking it again.
  var asksToSearch: Bool? = nil
  var attachments: [MessageAttachment]? = nil
  var contexts: [ConversationContext]? = nil
  var selectionResponseMode: SelectionResponseMode? = nil
  var selectionDraft: String? = nil
  /// Session-only, like `activity`: the request a reply came from, for its meta line.
  var origin: ReplyOrigin? = nil
  /// Session-only: the places behind the reply's map card (spec §6.6). Never saved, so no
  /// coordinate reaches the disk; a reopened chat has no card.
  var mapPlaces: [MapPlace]? = nil
  /// Session-only: the reply's weather cards (F36), one per place, shown as soon as the forecast
  /// arrives. Never saved; a reopened chat shows the text only.
  var weatherCards: [WeatherCardModel]? = nil
  /// Session-only: what became of the messages this reply sent.
  var messageReceipts: [MessagesReceipt]? = nil
  /// Session-only: the files this reply saved (F39).
  var saveCards: [SaveCard]? = nil
  /// The Read & Edit folders sent with a user message, where this chat's files go (F39).
  var saveFolders: [WorkspaceAttachment]? = nil
  /// Session-only: the turn a user message started, for Regenerate (F3).
  var turnKind: TurnKind? = nil

  private enum CodingKeys: String, CodingKey {
    case id, role, content, searchSources, createdAt, attachments, saveFolders
  }

  init(id: UUID = UUID(), role: Role, content: String, createdAt: Date = .now, searchSources: [WebSearchSource]? = nil) {
    self.id = id
    self.role = role
    self.content = content
    self.searchSources = searchSources
    self.createdAt = createdAt
  }
}

struct ChatSession: Codable, Sendable, Equatable, Identifiable {
  let id: UUID
  var title: String
  var messages: [ChatMessage]
  let createdAt: Date
  var lastActivityAt: Date
  var workspace: WorkspaceSelection? = nil
  /// Message text from Messages entered this chat (F32), so a capable model's web searches
  /// ask first, after a relaunch too. Only this flag is saved, never the text or any grant.
  var holdsMessageText: Bool? = nil
  /// People's names, numbers or addresses from Messages or Contacts entered this chat, so Enigma's
  /// lookups ask first. Like `holdsMessageText`, only the flag is saved.
  var holdsContactDetails: Bool? = nil
  /// A File Mode task ran on this Mac in this chat, so a reply may quote those files and Auto keeps
  /// the chat here. Nil in chats saved before this was recorded, and in chats without file tasks.
  var usedLocalFiles: Bool? = nil
  /// The earlier turns' summary (F35), reused in every request until the chat is compacted again.
  var summary: ChatSummary? = nil

  init(
    id: UUID = UUID(),
    title: String = Self.untitled,
    messages: [ChatMessage] = [],
    createdAt: Date = .now,
    lastActivityAt: Date = .now
  ) {
    self.id = id
    self.title = title
    self.messages = messages
    self.createdAt = createdAt
    self.lastActivityAt = lastActivityAt
  }

  /// A chat from before `usedLocalFiles` that had files attached counts as one.
  var mayHoldLocalFileText: Bool { usedLocalFiles ?? messages.contains { $0.attachments?.isEmpty == false } }

  mutating func append(_ message: ChatMessage, at date: Date = .now) {
    let takesTitle = titleStage == .none && message.role == .user
    messages.append(message)
    lastActivityAt = date
    if takesTitle { title = Self.title(for: message.content) }
  }

  static let untitled = "New Chat"

  enum TitleStage {
    /// No question yet.
    case none
    /// The start of its first question.
    case placeholder
    /// The model wrote it, or it came with the chat.
    case final
  }

  /// Worked out, since saved chats hold only the title.
  var titleStage: TitleStage {
    if let question = messages.first(where: { $0.role == .user }), title == Self.title(for: question.content) { return .placeholder }
    return title == Self.untitled ? .none : .final
  }

  static func title(for content: String) -> String {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return untitled }
    return String(trimmed.prefix(48))
  }

  /// The model's title (F38) replaces the first-question title, and only that one: once replaced,
  /// or renamed, the chat isn't retitled. False when nothing changed.
  @discardableResult
  mutating func applyGeneratedTitle(_ generated: String) -> Bool {
    guard titleStage == .placeholder, generated != title else { return false }
    title = generated
    return true
  }

  /// A model's reply cleaned into a title (F38): its first line without quotes, a "Title:" label or
  /// trailing punctuation; nil unless 1–8 words and at most 48 characters.
  static func generatedTitle(from reply: String) -> String? {
    let reply = SearchQueryRewrite.stripThinking(reply)
    // A reasoning model cut off mid-thought has no title.
    let lines = reply.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    // "Here's a title:" introduces the title on the next line.
    guard !reply.contains("<think>"), var line = lines.first.map({ $0.hasSuffix(":") && lines.count > 1 ? lines[1] : $0 })
    else { return nil }
    let wrapping = CharacterSet(charactersIn: "\"'`*_“”‘’«» ")
    line = line.trimmingCharacters(in: wrapping)
    // A Markdown heading's marks, but not C#'s.
    while line.hasPrefix("#") { line.removeFirst() }
    line = line.trimmingCharacters(in: wrapping)
    if line.lowercased().hasPrefix("title:") { line = String(line.dropFirst(6)) }
    line = line.trimmingCharacters(in: wrapping.union(CharacterSet(charactersIn: ".!?,;:…")))
    let words = line.split(whereSeparator: \.isWhitespace)
    let cleaned = words.joined(separator: " ")
    guard (1...8).contains(words.count), cleaned.count <= 48 else { return nil }
    return cleaned
  }
}
