import CoreGraphics
import Foundation

// Logic the conversation view would otherwise hide inline: which rows it
// shows, which reply the character sits beside, and what a reply's meta line
// says. Each is a plain value, so it can be tested without a view.

/// A chat as the window lays it out: the person's messages, and Enigma's
/// replies, including the one on its way while a request prepares. The latest
/// reply holds the character's 30 pt slot; earlier replies show the mark.
struct ConversationTranscript: Equatable {
  enum Row: Equatable, Identifiable {
    /// Something the person sent.
    case message(ChatMessage)
    case reply(Reply)
    /// After the last message the chat's summary covers (F35); its id is derived from that message's.
    case summaryMarker(UUID)

    var id: UUID {
      switch self {
      case .message(let message): message.id
      case .reply(let reply): reply.id
      case .summaryMarker(let id): id
      }
    }
  }

  static let summaryMarkerText = "Earlier messages summarized"

  struct Reply: Equatable {
    /// The request's id while it prepares and once its reply is written, so
    /// the row and the character's slot carry over when the reply arrives.
    let id: UUID
    var stage: Stage
    /// The newest reply, which the character sits beside.
    var isLatest = false
    /// The question a finished reply can be regenerated from (F3); nil when it can't. Regenerating
    /// an earlier reply drops every message after it.
    var regeneratesFrom: UUID? = nil

    enum Stage: Equatable {
      /// The request is running, and nothing of its reply is written yet.
      case preparing(AssistantActivity)
      case streaming(ChatMessage, AssistantActivity?)
      /// Its activity is only the sources it used, in a saved chat.
      case finished(ChatMessage, AssistantActivity?)
    }

    var message: ChatMessage? {
      switch stage {
      case .preparing: nil
      case .streaming(let message, _), .finished(let message, _): message
      }
    }
    var activity: AssistantActivity? {
      switch stage {
      case .preparing(let activity): activity
      case .streaming(_, let activity), .finished(_, let activity): activity
      }
    }
    /// It has no meta line yet.
    var isInProgress: Bool { if case .finished = stage { false } else { true } }

    /// Only a plain chat turn, with or without /search or /think, is replayed. A reopened chat
    /// has no turn kind, so its saved text decides: no attachments and no /edit or /translate.
    static func canRegenerate(from question: ChatMessage) -> Bool {
      question.role == .user && (question.turnKind ?? .chat) == .chat && question.attachments == nil
        && question.contexts == nil && SelectionResponseMode(prompt: question.content) == .answer
    }

    var content: String { message?.content ?? "" }

    /// Waiting for the first words with no activity to show.
    var showsThinking: Bool { isInProgress && content.isEmpty && activity == nil }

    var slot: EnigmaCharacterSlotID { ConversationTranscript.slot(forReply: id) }

    /// The map card's pins, once the reply has finished (spec §6.6).
    var mapPins: [MapPin]? {
      guard !isInProgress, let places = message?.mapPlaces, !places.isEmpty else { return nil }
      return MapCard.pins(for: places, reply: content)
    }

    /// The weather cards (F36), one per place, shown as soon as the forecast arrives.
    var weatherCards: [WeatherCardModel] { message?.weatherCards ?? [] }

    /// The reply used what a search found. Reading the person's own link isn't one (F42).
    var searched: Bool {
      [activity?.sources, message?.searchSources].contains { $0?.contains { $0.isLinkedPage != true } == true }
    }
  }

  /// Beside each reply, where the character or the mark sits.
  static let slotSize: CGFloat = 30
  /// The mark an earlier reply keeps, inside its slot.
  static let markSize: CGFloat = 22

  let rows: [Row]
  /// The person's messages the pencil can edit (F9): the turns Regenerate could replay (F3).
  let editableMessageIDs: Set<UUID>
  /// The editable messages after which a turn may have acted (File Mode or Messages), which
  /// editing them doesn't undo.
  let editsKeepActions: Set<UUID>
  static let editKeepsActionsNote = "File Mode edits and sent iMessages after this message aren't undone."

  /// `messages` are the chat's presentation messages, `activity` the running
  /// request's, and `isResponding` whether a request is running.
  init(messages: [ChatMessage], activity: AssistantActivity?, isResponding: Bool, summary: ChatSummary? = nil) {
    var rows: [Row] = []
    // A selection's bubble goes over the first message that carried it: /edit and a retried
    // first message send it again (B22).
    var shownContexts = Set<UUID>()
    var question: ChatMessage?
    // Turns the chat's summary covers can't be regenerated: replacing one would orphan it (F35).
    let covered = summary?.covered(in: messages) ?? 0
    var questionInSummary = false
    var editable = Set<UUID>()
    for (index, message) in messages.enumerated() {
      let inSummary = index < covered
      switch message.role {
      case .user:
        question = message
        questionInSummary = inSummary
        if Reply.canRegenerate(from: message) && !inSummary { editable.insert(message.id) }
        var shown = message
        let contexts = message.contexts?.filter { shownContexts.insert($0.id).inserted }
        shown.contexts = contexts?.isEmpty == false ? contexts : nil
        rows.append(.message(shown))
      case .assistant:
        let activity = message.activity ?? message.searchSources.flatMap { sources in
          sources.isEmpty ? nil : AssistantActivity.savedSources(sources, messageID: message.id)
        }
        let regeneratesFrom = question.flatMap { Reply.canRegenerate(from: $0) && !questionInSummary ? $0.id : nil }
        rows.append(.reply(Reply(id: message.activity?.id ?? message.id, stage: .finished(message, activity),
                                 regeneratesFrom: regeneratesFrom)))
        question = nil
      }
    }
    // A request that's preparing has no reply yet: its activity stands in,
    // after the last message.
    if let activity = Self.preparing(messages: messages, activity: activity) {
      rows.append(.reply(Reply(id: activity.id, stage: .preparing(activity))))
    }
    if let index = rows.lastIndex(where: { if case .reply = $0 { return true }; return false }),
       case .reply(var reply) = rows[index] {
      reply.isLatest = true
      if isResponding, index == rows.count - 1, case .finished(let message, let activity) = reply.stage {
        reply.stage = .streaming(message, activity)
        reply.regeneratesFrom = nil
      }
      rows[index] = .reply(reply)
    }
    if let through = summary?.throughMessageID, let index = rows.firstIndex(where: {
      switch $0 {
      case .message(let message): message.id == through
      case .reply(let reply): reply.message?.id == through
      case .summaryMarker: false
      }
    }) {
      var marker = through.uuid
      marker.0 ^= 0xFF
      rows.insert(.summaryMarker(UUID(uuid: marker)), at: index + 1)
    }
    self.rows = rows
    editableMessageIDs = editable
    var keepsActions = Set<UUID>()
    var actedLater = false
    for message in messages.reversed() where message.role == .user {
      if editable.contains(message.id) && actedLater { keepsActions.insert(message.id) }
      // A reopened Files turn keeps only its attachments.
      if message.turnKind == .files || message.turnKind == .messages || message.attachments != nil { actedLater = true }
    }
    editsKeepActions = keepsActions
  }

  /// The running request's activity, while there is none of its reply to show yet.
  private static func preparing(messages: [ChatMessage], activity: AssistantActivity?) -> AssistantActivity? {
    messages.last?.role == .assistant ? nil : activity
  }

  /// The slot of the reply the character sits beside, if the chat has one. It is found without
  /// building the rows, for the window to check on every update.
  static func latestReplySlot(messages: [ChatMessage], activity: AssistantActivity?) -> EnigmaCharacterSlotID? {
    if let activity = preparing(messages: messages, activity: activity) { return slot(forReply: activity.id) }
    guard let reply = messages.last(where: { $0.role == .assistant }) else { return nil }
    return slot(forReply: reply.activity?.id ?? reply.id)
  }

  /// What the character wears beside the latest reply: a costume for its first weather card, while
  /// that reply is the latest (F36). A newer request's reply, with no card yet, takes it off.
  static func costume(messages: [ChatMessage], activity: AssistantActivity?) -> EnigmaCharacterCostume? {
    if preparing(messages: messages, activity: activity) != nil { return nil }
    guard let card = messages.last(where: { $0.role == .assistant })?.weatherCards?.first else { return nil }
    return EnigmaCharacterCostume.forWeather(card)
  }

  static func slot(forReply id: UUID) -> EnigmaCharacterSlotID {
    EnigmaCharacterSlotID("chat.reply.\(id.uuidString)")
  }
}

/// How the character gets to its new slot when the window's chat changes.
enum ChatCharacterMove {
  /// Within the open chat it moves: it falls from the main page into the first
  /// reply and moves down to each newer one. Opening another chat, or going
  /// back to the main page for a new one, puts it there at once. A chat that
  /// the current send created, as when nothing was selected yet, is the same
  /// chat.
  static func transition(fromSession old: UUID?, toSession new: UUID?, isResponding: Bool) -> EnigmaCharacterTransition {
    if old == new || (old == nil && isResponding) { return .automatic }
    return .instant
  }
}

/// Where the latest reply's character slot sits in the track beside it.
/// It rests at the reply's first line. When the reply's start scrolls above
/// the chat, it stays just under the chat's top edge, until the reply's end
/// would leave it behind. It counts as visible only while it's wholly inside
/// the chat, so the character never draws past the chat's edges.
struct ReplySlotPlacement: Equatable {
  /// Beside the first line of serif text, as in the mockup.
  static let restingOffset: CGFloat = -4
  /// Under the chat's top edge, leaving room for the antenna.
  static let topMargin: CGFloat = 14
  static let resting = ReplySlotPlacement(offset: restingOffset, isVisible: true)
  /// Before the slot's first measurement: not reported, so the character
  /// never heads for a point that may be off screen. Its move waits for it.
  static let waiting = ReplySlotPlacement(offset: restingOffset, isVisible: false)

  var offset: CGFloat
  var isVisible: Bool

  init(offset: CGFloat, isVisible: Bool) {
    self.offset = offset
    self.isVisible = isVisible
  }

  /// `viewport` is the visible chat in the track's own space, or nil outside a
  /// scrolling chat, where the slot rests and counts as visible.
  init(trackHeight: CGFloat, viewport: CGRect?, slot: CGFloat) {
    guard let viewport else {
      self = .resting
      return
    }
    let lowest = max(Self.restingOffset, trackHeight - slot)
    offset = min(max(Self.restingOffset, viewport.minY + Self.topMargin), lowest)
    isVisible = offset >= viewport.minY - 1 && offset + slot <= viewport.maxY + 1
  }
}

/// The monospace line under a finished reply: `model · where it ran · time`,
/// from what the reply recorded. A reply from an earlier session didn't record
/// its model, so it shows only what it has. Search reads "brave search" only when Brave answered
/// (a Brave key was saved, D131); on-device and the provider's own search are "web search".
enum ReplyMetaLine {
  static func text(origin: ReplyOrigin?, searched: Bool, date: Date, now: Date = .now,
                   calendar: Calendar = .current, locale: Locale = .current) -> String {
    let parts = parts(origin: origin, searched: searched, date: date, now: now, calendar: calendar, locale: locale)
    return ([parts.name, parts.place].compactMap(\.self) + parts.after).joined(separator: " · ")
  }

  /// The line as drawn: the model's name, which is cut short when there's no room, then where the
  /// reply ran, with its ● or ○ and that place's color, and the rest.
  static func styled(origin: ReplyOrigin?, searched: Bool, date: Date,
                     palette: EnigmaPalette) -> (name: String?, rest: AttributedString) {
    let parts = parts(origin: origin, searched: searched, date: date, now: .now, calendar: .current, locale: .current)
    var place: AttributedString?
    if let origin, let words = parts.place {
      let route = ComposerRouteIndicator(origin.mode)
      place = AttributedString("\(route.glyph) \(words)")
      place?.foregroundColor = route.color(in: palette).color
    }
    let line = [place].compactMap(\.self) + parts.after.map { AttributedString($0) }
    let rest = line.dropFirst().reduce(into: line.first ?? "") { $0 += " · " + $1 }
    return (parts.name, parts.name == nil ? rest : " · " + rest)
  }

  private static func parts(origin: ReplyOrigin?, searched: Bool, date: Date, now: Date, calendar: Calendar,
                            locale: Locale) -> (name: String?, place: String?, after: [String]) {
    let name = origin.map(\.modelName) ?? ""
    let search = searched ? [origin?.braveSearch == true ? "brave search" : "web search"] : []
    return (name.isEmpty ? nil : name, origin.map(place),
            search + [time(date, now: now, calendar: calendar, locale: locale)])
  }

  /// Where the reply ran, in the mockup's lowercase: on this Mac, or the cloud provider.
  static func place(_ origin: ReplyOrigin) -> String {
    if origin.mode == .local { return "on this mac" }
    return switch CloudProviderID(rawValue: origin.providerID) {
    case .chatGPT: "chatgpt"
    case .claudeCode: "claude code"
    case .openAI: "openai"
    case .anthropic: "anthropic"
    case .gemini: "gemini"
    case .free: FreeModelCatalog.underlyingProvider(origin.modelName) == nil ? "apple" : "gemini"
    case nil: origin.providerID.lowercased()
    }
  }

  /// The time alone for a reply from today, and the date with it otherwise.
  static func time(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
    var style = calendar.isDate(date, inSameDayAs: now)
      ? Date.FormatStyle(date: .omitted, time: .shortened)
      : Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
    style.locale = locale
    style.calendar = calendar
    style.timeZone = calendar.timeZone
    return date.formatted(style)
  }
}
