import Foundation

/// Why a request failed, in the words its card shows: what happened, whether the message left this
/// Mac, and what to do next. It says where the message is only when the error proves it.
struct ReplyFailure: Equatable, Sendable {
  /// How far the message got on its way to the cloud.
  enum Trip: Equatable, Sendable { case notReached, brokeOff, turnedAway }

  enum Answer: Equatable, Sendable {
    /// Runs this one question on this Mac, in any mode.
    case onThisMac
    case tryAgain, openSettings, openModelSettings, openSearchSettings, openPermissions, chooseModel, newChat
    /// Changes the mode to Local.
    case continueWithLocal

    var title: String {
      switch self {
      case .onThisMac: "Answer on this Mac"
      case .tryAgain: "Try again"
      case .openSettings, .openModelSettings, .openSearchSettings, .openPermissions: "Open Settings"
      case .chooseModel: "Choose a model…"
      case .newChat: "New chat"
      case .continueWithLocal: "Continue with Local"
      }
    }
  }

  struct Place: Equatable, Sendable {
    let staysHere: Bool
    let text: String
    static let nothingSent = Place(staysHere: true, text: "Nothing was sent.")
  }

  /// What the request did before it failed.
  struct Context: Equatable, Sendable {
    /// Nil for a request refused before it had a route.
    var route: Route?
    var modelName: String?
    /// The question is in the chat, so there is no draft to have kept.
    var isInChat = false
    /// Part of the reply arrived.
    var hasText = false
    /// A search, a look-up, a summary, another model or an earlier try may already have sent words somewhere.
    var mayHaveSentElsewhere = false
    /// Brave runs the web searches already.
    var hasBraveKey = false

    init(route: Route? = nil, modelName: String? = nil, isInChat: Bool = false, hasText: Bool = false,
         activity: AssistantActivity? = nil, mayHaveLeft: Bool = false, hasBraveKey: Bool = false) {
      self.hasBraveKey = hasBraveKey
      self.isInChat = isInChat
      self.route = route
      self.modelName = modelName
      self.hasText = hasText
      mayHaveSentElsewhere = mayHaveLeft || activity.map { $0.line?.kind == .fromReply || $0.ranMoreThanTheModel } ?? false
    }
  }

  /// Which message it was about.
  enum Subject: Equatable, Sendable {
    /// A question in the chat, to ask again, and its reply, which the card belongs to.
    case question(UUID, reply: UUID?)
    /// The message is still the composer's draft.
    case draft
    /// An edit or a queued message, which wait in their own places, or `/compact`: the draft is something else.
    case elsewhere
  }

  /// The error in its own words, before they were made into the card's.
  let message: String
  var sentence: String
  var trip: Trip?
  /// Who the message was for.
  var destination = ""
  var place: Place?
  var note: String?
  var answers: [Answer] = [.tryAgain]
  /// False for a rule, a limit or a missing setting: nothing broke.
  var isProblem = true
  var subject = Subject.elsewhere
  /// It failed on this Mac, so trying again stays here whatever the mode is.
  var ranHere = false

  var questionID: UUID? { if case .question(let id, _) = subject { id } else { nil } }
  var replyID: UUID? { if case .question(_, let reply) = subject { reply } else { nil } }
  var isDraft: Bool { subject == .draft }

  /// What VoiceOver says when it happens.
  var spoken: String { [sentence, place?.text, note].compactMap(\.self).joined(separator: " ") }

  /// A message with no kind: its first sentence, then the rest.
  init(message: String, isProblem: Bool = true) {
    let end = message.range(of: #"[.!?] (?=\p{Lu})"#, options: .regularExpression)
    self.message = message
    sentence = end.map { String(message[..<message.index(after: $0.lowerBound)]) } ?? message
    note = end.map { String(message[$0.upperBound...]) }
    self.isProblem = isProblem
  }

  init(_ error: any Error, context: Context = Context()) {
    self.init(message: error.localizedDescription, isProblem: !Self.isRule(error))
    ranHere = context.route?.mode == .local
    // Nothing left unless something else ran first; without that the card says nothing about it.
    let nothingSent = context.mayHaveSentElsewhere || context.hasText ? nil : Place.nothingSent
    switch error {
    case let error as LocalInferenceError: local(error.localizedDescription, error: error, context, nothingSent)
    case NativeToolsError.messageTextStays:
      sentence = "This chat includes text from your messages."
      place = nothingSent
      note = "Continue it with Local, or start a new chat."
      answers = [.newChat, .continueWithLocal]
      isProblem = false
    case let error as CloudProviderError where context.route?.mode != .local:
      cloud(error, context, nothingSent)
    case ReplyEndingError.empty: empty(context)
    case let error as CodexError: codex(error)
    case let error as ClaudeCodeError: claudeCode(error)
    case is LocationError: answers = [.openPermissions]
    // The same draft is refused again: shortening it makes another one.
    case is ChatContextError where !context.isInChat: answers = []
    case WebSearchError.contextTooSmall where !context.isInChat, WebSearchError.emptyQuery where !context.isInChat: answers = []
    case WebSearchError.missingAPIKey, WebSearchError.invalidAPIKey: answers = [.openSearchSettings]
    // A Brave key searches without the sites that turned this away (R10).
    case WebSearchError.rateLimited where !context.hasBraveKey, WebSearchError.unavailable where !context.hasBraveKey:
      note = (error as? WebSearchError == .rateLimited ? "Try again later, or add a Brave key in Settings → Abilities."
        : "Check your connection and try again. If it keeps happening, add a Brave key in Settings → Abilities.") + Self.draftKept
      answers = [.tryAgain, .openSearchSettings]
    default: break
    }
    // Codex and Claude Code don't report whether a message left. Only part of a reply shows it did.
    if !context.hasText, [CloudProviderID.chatGPT.rawValue, CloudProviderID.claudeCode.rawValue].contains(context.route?.providerID),
       place?.staysHere != true {
      trip = nil
      place = nil
    }
    if context.isInChat { note = note?.replacing(Self.draftKept, with: "") }
  }

  /// A rule, a limit or something missing, rather than a fault.
  private static func isRule(_ error: any Error) -> Bool {
    switch error {
    case is ChatContextError, ScreenRequestError.cloudUploadNotAllowed, ScreenRequestError.textOnlyModel,
         WebSearchError.missingAPIKey, WebSearchError.invalidAPIKey, WebSearchError.noResults, WebSearchError.emptyQuery, WebSearchError.contextTooSmall,
         WebSearchError.rateLimited, WebSearchError.braveRateLimited, CodexError.notInstalled,
         is LocationError, is LinkedPageError, AgentToolError.stepLimit,
         FileModeError.readOnly, FileModeError.tooLarge, FileModeError.contextExhausted, FileModeError.tooManyAttachments,
         FileModeError.notDownloaded, FileModeError.unsupportedText, FileModeError.unsupportedNewFile, FileModeError.notEditable,
         FileModeError.protectedWriteRequiresCloud: true
    // The plans report a limit only in words.
    case CodexError.server(let message), CodexError.refused(let message), ClaudeCodeError.server(let message),
         ClaudeCodeError.exited(_, let message?): message.localizedCaseInsensitiveContains("limit")
    default: false
    }
  }

  static let draftKept = " Your draft has been kept."
  /// Under an earlier question's card, while it offers to ask again.
  static let removesLater = "Asking again removes the messages after this one."

  // MARK: Kinds

  private mutating func local(_ reason: String, error: LocalInferenceError, _ context: Context, _ nothingSent: Place?) {
    guard error != .noModelInstalled else {
      sentence = "Choose a model to chat on this Mac."
      note = nil
      place = nothingSent
      answers = [.chooseModel]
      isProblem = false
      return
    }
    sentence = "\(context.modelName ?? "The local model") couldn't answer."
    // Local replies stay here, whatever part of one arrived.
    place = context.mayHaveSentElsewhere ? nil : .nothingSent
    note = reason
    answers = [.chooseModel, .tryAgain]
  }

  private mutating func empty(_ context: Context) {
    note = nil
    guard let name = Self.name(of: context.route) else {
      sentence = "\(context.modelName ?? "The model") wrote an empty reply."
      return
    }
    sentence = "\(name) sent an empty reply."
    broke(name)
  }

  private mutating func cloud(_ error: CloudProviderError, _ context: Context, _ nothingSent: Place?) {
    let name = Self.name(of: context.route) ?? "The provider"
    destination = name
    note = nil
    switch error {
    case .offline where nothingSent != nil:
      sentence = "Couldn't reach \(name)."
      trip = .notReached
      place = Place(staysHere: true, text: "Your message didn't leave this Mac.")
      note = "Check your internet connection."
      answers = [.onThisMac, .tryAgain]
    case .offline, .connectionLost:
      lost("The connection to \(name) was lost.", name, context)
    case .timedOut:
      lost("\(name) took too long to answer.", name, context)
    case .streamEndedUnexpectedly:
      sentence = "\(name) stopped before the reply was finished."
      broke(name)
      answers = [.onThisMac, .tryAgain]
    case .invalidResponse:
      // Without a route the request was refused here.
      guard context.route != nil else { return note = "Try again." }
      sentence = "\(name) sent something Enigma couldn't read."
      broke(name)
    case .missingAPIKey(let provider):
      sentence = "Add an API key for \(Self.name(of: provider)) to use it."
      place = nothingSent
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .authenticationFailed(let provider):
      sentence = "\(Self.name(of: provider)) didn't accept the API key."
      turnedAway(Self.name(of: provider))
      answers = [.openSettings]
    case .outOfCredit(let provider):
      sentence = "Your \(Self.name(of: provider)) account is out of credit, or at its spending limit."
      turnedAway(Self.name(of: provider))
      note = "Check its billing page, then try again."
      answers = [.onThisMac, .tryAgain]
      isProblem = false
    case .rateLimited(let provider):
      sentence = provider == .free ? "The free models are busy." : "\(Self.name(of: provider)) is limiting requests."
      // The free models also give up on one that says nothing, so who turned what away isn't known.
      if provider != .free { turnedAway(Self.name(of: provider)) }
      note = "Try again shortly."
      answers = [.onThisMac, .tryAgain]
      isProblem = false
    case .quotaExhausted(let provider, let resetsAt):
      sentence = "Today's free limit is used up."
      // The free models can know before they send.
      if provider != .free { turnedAway(Self.name(of: provider)) }
      note = resetsAt.map { "It resets at \($0.formatted(date: .omitted, time: .shortened))." } ?? "Try again later."
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .requestFailed(let status, let message):
      sentence = "The request failed (\(status))."
      reached(name)
      note = message.map { "\(name) said: “\($0)”" }
    case .providerMessage(let message):
      sentence = "\(name) couldn't answer."
      reached(name)
      note = message
    case .replyLimit:
      sentence = "\(name) reached its reply limit before answering."
      broke(name)
      note = "Ask for a shorter answer, or a more specific one."
      isProblem = false
    case .unsupportedModel(_, let modelID):
      sentence = "\(modelID) can't be used for chat."
      place = nothingSent
      note = "Choose another model."
      answers = [.openModelSettings]
      isProblem = false
    case .webSearchUnavailable:
      sentence = error.localizedDescription
    }
  }

  /// Codex can't say whether the message left.
  private mutating func codex(_ error: CodexError) {
    destination = "ChatGPT"
    switch error {
    case .notSignedIn:
      sentence = "Sign in to ChatGPT to use your plan."
      note = nil
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .signedOut:
      sentence = "You signed out of ChatGPT."
      note = nil
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .notInstalled:
      answers = [.onThisMac, .openSettings]
    case .disconnected:
      sentence = "The connection to ChatGPT was lost."
      note = "If this keeps happening, update Codex."
      answers = [.onThisMac, .tryAgain]
    case .timedOut:
      sentence = "ChatGPT took too long to answer."
      note = "Check your internet connection."
      answers = [.onThisMac, .tryAgain]
    case .invalidResponse:
      sentence = "ChatGPT sent something Enigma couldn't read."
      note = nil
    case .server(let message), .refused(let message):
      sentence = "ChatGPT couldn't answer."
      note = message
      answers = [.onThisMac, .tryAgain]
    case .fileModePreparationFailed, .browserUnavailable: break
    }
  }

  private mutating func claudeCode(_ error: ClaudeCodeError) {
    destination = "Claude Code"
    switch error {
    case .notSignedIn:
      sentence = "Sign in to Claude Code to use your plan."
      note = nil
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .notInstalled, .notSubscription:
      answers = [.onThisMac, .openSettings]
      isProblem = false
    case .timedOut:
      sentence = "Claude Code took too long to answer."
      note = nil
      answers = [.onThisMac, .tryAgain]
    case .invalidResponse:
      sentence = "Claude Code sent something Enigma couldn't read."
      note = "If this keeps happening, update Claude Code."
    case .server(let message):
      sentence = "Claude Code couldn't answer."
      note = message
      answers = [.onThisMac, .tryAgain]
    case .exited(let status, let message):
      sentence = "Claude Code stopped (code \(status))."
      note = message
      answers = [.onThisMac, .tryAgain]
    case .inputClosed:
      answers = [.onThisMac, .tryAgain]
    }
  }

  // MARK: How far it got

  private mutating func lost(_ sentence: String, _ name: String, _ context: Context) {
    self.sentence = sentence
    // Part of a reply proves the message arrived.
    if context.hasText { broke(name) }
    note = context.hasText ? "The reply isn't complete." : "No reply arrived."
    answers = [.onThisMac, .tryAgain]
  }

  private mutating func broke(_ name: String) {
    destination = name
    trip = .brokeOff
    place = Place(staysHere: false, text: "\(name) has your message.")
  }

  private mutating func turnedAway(_ name: String) {
    destination = name
    trip = .turnedAway
    place = Place(staysHere: false, text: "\(name) turned your message away.")
  }

  private mutating func reached(_ name: String) {
    destination = name
    trip = .turnedAway
    place = Place(staysHere: false, text: "It reached \(name).")
  }

  static func name(of provider: CloudProviderID) -> String { provider == .free ? "Google" : provider.shortName }

  private static func name(of route: Route?) -> String? {
    guard let route, route.mode != .local else { return nil }
    guard let provider = CloudProviderID(rawValue: route.providerID) else { return "The provider" }
    // Apple's own model is one of the free ones.
    return provider == .free && FreeModelCatalog.underlyingProvider(route.modelID) == nil ? "Apple" : name(of: provider)
  }
}
