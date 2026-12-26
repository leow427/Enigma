import Foundation

/// The running request, from Send to its end. Everything that lasts only as long as it does is in
/// here, so ending it clears all of it at once.
struct ActiveRequest {
  enum Phase: Equatable { case preparing, refiningSearch, searching, streaming }

  let id: UUID
  /// It can change on the way, such as an offline screen request answered on this Mac.
  var route: Route
  var modelDisplayName: String
  var phase = Phase.preparing
  /// The finer phase and the steps, shown above the reply.
  var activity: AssistantActivity
  var task: Task<Void, Never>?
  let trace: RequestTrace
  /// The question while it's shown but not in the chat yet.
  var pendingUserMessage: ChatMessage?
  /// The reply in the chat. Nil until the question joined it.
  var replyID: UUID?
  /// The message may have left this Mac before now, in an earlier try or on another route, so its
  /// failure can't say that nothing was sent.
  var mayHaveLeft: Bool
  /// The source material the request carries, for refining its search query.
  let source: (contexts: [ConversationContext], draft: String?)
  var locationContext: String?
  /// Brave answered one of its searches, for the reply's footer (D131).
  var usedBrave = false
  /// The early wait for a background summary came to nothing, so old turns are dropped instead.
  var skipsSummary = false
  /// A typed /edit: the selection it may revise, and whether the setting was on to paste the result.
  var edit: (contextID: UUID, automatic: Bool)?
  /// What the selection tools proposed.
  var proposals: NativeProposals?
  /// The reply's places for its map card, by message. They go on it as the request ends, so the pins
  /// match the finished text.
  var replyPlaces: [UUID: [MapPlace]] = [:]
  /// Weather cards for a reply that isn't in the chat yet; they go on it as it lands (F36).
  var weatherCards: [UUID: [WeatherCardModel]] = [:]
  /// Saved-file cards for a reply that isn't in the chat yet (F39).
  var saveCards: [UUID: [SaveCard]] = [:]

  /// `/compact`, which writes no reply.
  var isCompact: Bool { trace.isCompact }

  var displayName: String {
    if route.mode == .local { return "Local · \(modelDisplayName)" }
    let provider = CloudProviderID(rawValue: route.providerID)?.displayName ?? route.providerID
    return "Cloud · \(provider) · \(modelDisplayName)"
  }
}

/// A flagged request's selection proposals, applied to its reply when it finishes.
struct NativeProposals {
  let messageID: UUID
  let sessionID: UUID
  let contextID: UUID
  let editRequested: Bool
  var edit: String?
  /// The reply ends with a translation it was given, so text after it starts a new paragraph.
  var endsWithTranslation = false
}
