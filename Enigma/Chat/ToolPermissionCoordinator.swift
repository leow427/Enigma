import Combine
import Foundation

/// One permission card's question, in the words the card shows.
struct ToolPermissionRequest: Sendable, Equatable, Identifiable {
  let id: UUID
  let permission: ToolPermission
  let destination: ToolDestination
  let session: UUID
  /// What the card says. The question is always Enigma's own words.
  let ask: EnigmaAsk

  /// What a chat holds that makes a lookup ask first.
  enum Holding: Sendable { case messageText, contactDetails, files }

  init(id: UUID = UUID(), permission: ToolPermission, destination: ToolDestination, session: UUID,
       holding: Holding = .messageText) {
    self.id = id
    self.permission = permission
    self.destination = destination
    self.session = session
    var ask = Self.ask(permission, destination: destination, holding: holding)
    if Self.offersAlways(permission) { ask.note = [ask.note, Self.alwaysCovers].compactMap(\.self).joined(separator: " ") }
    self.ask = ask
  }

  static let alwaysCovers = "Always covers every later chat with me, until you remove it in Settings."

  private static func ask(_ permission: ToolPermission, destination: ToolDestination, holding: Holding) -> EnigmaAsk {
    let holds = switch holding {
    case .messageText: "This chat includes text from your messages"
    case .contactDetails: "This chat includes names or numbers of people you know"
    case .files: "This chat used your files"
    }
    let staysHere = destination == .thisMac
    func place(sending what: String) -> String {
      staysHere ? "It stays on this Mac." : "I'd be sending \(what) to \(destination.displayName)."
    }
    switch permission {
    case .readChat(_, let name, let participants):
      return EnigmaAsk(question: "Can I read your chat with \(oneLine(name))?", subject: people(participants),
                       staysHere: staysHere, place: place(sending: "what I read"),
                       note: "Allowing covers later reads of this chat too.")
    case .searchChats(let query):
      return EnigmaAsk(question: "Can I search all your messages?", box: .init(label: "The search", text: oneLine(query)),
                       staysHere: staysHere, place: place(sending: "the matching messages"),
                       note: "Allowing covers later searches of every chat too.")
    case .searchAfterMessages(let query, let service):
      return EnigmaAsk(question: "Can I search the web?", box: .init(label: "The search", text: oneLine(query)),
                       staysHere: false, place: "I'd be sending this search to \(service).",
                       note: "\(holds). Allowing covers later searches in it too.")
    case .placesAfterMessages(let words):
      let sent = words.hasSuffix(PlaceSearchTool.nearYou) ? "these words and your rough area" : "these words"
      return EnigmaAsk(question: "Can I look this up in Apple Maps?", box: .init(label: "The place", text: oneLine(words)),
                       staysHere: false, place: "I'd be sending \(sent) to Apple.",
                       note: "\(holds). Allowing covers later look-ups too.")
    case .weatherAfterMessages(let words):
      return EnigmaAsk(question: "Can I check the weather?", box: .init(label: "The place", text: oneLine(words)),
                       staysHere: false, place: "I'd be sending this place to \(ToolPermission.weatherService).",
                       note: "\(holds). Allowing covers later checks too.")
    // Can follow the look-up's own card, so it doesn't ask in the same words.
    case .lookUpAfterFiles(let lookUp):
      var ask = ask(lookUp, destination: destination, holding: .files)
      ask.question = String(ask.question.dropLast()) + " after using your files?"
      ask.note = "Allowing covers later web searches, places look-ups and weather checks in this chat."
      return ask
    case .shareMessageText:
      return EnigmaAsk(question: "Can I send this chat to \(destination.displayName)?", staysHere: staysHere,
                       place: "I'd be sending \(destination.displayName) the text from your messages in it.")
    case .shareLocation(let provider, let area):
      return EnigmaAsk(question: "Can I share your area?", box: .init(label: "Your area", text: oneLine(area)),
                       staysHere: false, place: "I'd be sending it to \(provider.shortName), for its web search.",
                       note: "Only this area, never your coordinates. It helps find nearby results.")
    // The provider's queries run on its servers, where no card can ask.
    case .providerSearchAfterMessages(let provider):
      return EnigmaAsk(question: "Can \(provider.shortName) search the web in this chat?", staysHere: false,
                       place: "\(provider.shortName) writes the searches and runs them on \(destination.displayName)'s servers.",
                       note: "\(holds), and I can't check each search.")
    }
  }

  /// Who is behind a name other people can choose: a person's number, or a group's members, as in
  /// "group of 8 people: Alice, Bob, Carol, Dan, Eve and 3 others".
  private static func people(_ participants: [String]) -> String? {
    guard participants.count > 1 else { return participants.first.map(oneLine) }
    let limit = 5
    // One left over is named, since "1 other" is no shorter.
    let shown = participants.count > limit + 1 ? Array(participants.prefix(limit)) : participants
    var parts = shown.map(oneLine)
    if shown.count < participants.count { parts.append("\(participants.count - shown.count) others") }
    let last = parts.removeLast()
    return "group of \(participants.count) people: " + parts.joined(separator: ", ") + " and " + last
  }

  /// Sharing a chat's message text, and lookups after files, are answered for this chat only.
  var offersAlways: Bool { Self.offersAlways(permission) }

  private static func offersAlways(_ permission: ToolPermission) -> Bool {
    switch permission {
    case .shareMessageText, .lookUpAfterFiles: false
    default: true
    }
  }

  /// Model-written queries and other people's chat names can't add lines to the card, such as a
  /// fake "It stays on this Mac.", or hide text in characters that draw nothing: those show as �,
  /// unless they shape an emoji or a letter.
  static func oneLine(_ text: String) -> String {
    let flat = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
      CharacterSet.newlines.contains(scalar) || scalar == "\t" ? " " : scalar
    }))
    return VisibleText.visible(flat).trimmingCharacters(in: .whitespaces)
  }
}

/// Owns the one open permission card. A tool waits in `authorize` until the user answers it;
/// only `answer(_:to:)`, called by the card's buttons, can grant.
@MainActor
final class ToolPermissionCoordinator: ObservableObject {
  let store: ToolGrantStore
  @Published private(set) var pending: ToolPermissionRequest?
  private var continuation: CheckedContinuation<ToolPermissionAnswer, Never>?
  private var opened = CardOpening()
  /// What the user declined in this reply, so a model that tries again is refused without a card.
  private var declinedInTurn: [UUID: Set<ToolAlwaysGrant.Key>] = [:]

  init(store: ToolGrantStore, grantDelay: Duration = CardOpening.standardDelay) {
    self.store = store
    opened.delay = grantDelay
  }

  /// A new reply may ask again for what the last one was refused.
  func startTurn() { declinedInTurn = [:] }

  /// True when already granted, or when the user allows it now. Another open card, Stop,
  /// or cancellation answers Don't allow.
  func authorize(_ permission: ToolPermission, destination: ToolDestination, session: UUID,
                 holding: ToolPermissionRequest.Holding = .messageText) async -> Bool {
    if store.isGranted(permission, destination: destination, session: session) { return true }
    let key = ToolAlwaysGrant(permission, destination: destination).key
    guard continuation == nil, !Task.isCancelled, declinedInTurn[session]?.contains(key) != true else { return false }
    let request = ToolPermissionRequest(permission: permission, destination: destination, session: session, holding: holding)
    let answer = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        pending = request
        opened.start()
        self.continuation = continuation
      }
    } onCancel: { Task { @MainActor [weak self] in self?.resolve(request.id, with: .deny) } }
    if answer == .deny, permission.staysDeclinedInTurn, !Task.isCancelled { declinedInTurn[session, default: []].insert(key) }
    store.record(answer, for: permission, destination: destination, session: session)
    return answer != .deny
  }

  /// The user's answer to the card `id`. A click meant for the card before it never grants this one:
  /// it names the wrong card, or comes too soon after this one opened.
  func answer(_ answer: ToolPermissionAnswer, to id: UUID) {
    guard answer == .deny || opened.acceptsGrants else { return }
    resolve(id, with: answer)
  }

  /// Resumes only the request it was asked about, so a late cancel never answers a newer card.
  private func resolve(_ id: UUID, with answer: ToolPermissionAnswer) {
    guard pending?.id == id, let continuation else { return }
    self.continuation = nil
    pending = nil
    continuation.resume(returning: answer)
  }
}

/// When a card that can grant something opened. For a moment after that a grant doesn't count, so
/// the second half of a double-click on one card can't allow what the next one asks. Declining always
/// counts.
struct CardOpening {
  /// Longer than a double-click's second half, shorter than reading the card. Hosted tests click at once.
  static let standardDelay: Duration = TestHost.isActive ? .zero : .milliseconds(500)
  var delay = Self.standardDelay
  private var openedAt: ContinuousClock.Instant?

  mutating func start() { openedAt = .now }
  var acceptsGrants: Bool { openedAt.map { .now - $0 >= delay } ?? true }
}
