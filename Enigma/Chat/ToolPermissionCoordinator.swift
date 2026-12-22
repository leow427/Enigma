import Combine
import Foundation

/// One permission card's question, in the words the card shows.
struct ToolPermissionRequest: Sendable, Equatable, Identifiable {
  let id: UUID
  let permission: ToolPermission
  let destination: ToolDestination
  let session: UUID
  var title: String
  var detail: String
  /// What an answer covers beyond the one query shown. Nil when the title already says it all.
  let scope: String?

  /// What a chat holds that makes a lookup ask first.
  enum Holding: Sendable { case messageText, contactDetails, files }

  init(id: UUID = UUID(), permission: ToolPermission, destination: ToolDestination, session: UUID,
       holding: Holding = .messageText) {
    self.id = id
    self.permission = permission
    self.destination = destination
    self.session = session
    switch permission {
    case .readChat(_, let name, _): title = "Allow reading your chat with \(Self.oneLine(name))?"
    case .searchChats(let query): title = "Search all your messages for “\(Self.oneLine(query))”?"
    case .searchAfterMessages(let query, _): title = "Search the web for “\(Self.oneLine(query))”?"
    case .placesAfterMessages(let question), .weatherAfterMessages(let question): title = Self.oneLine(question)
    // Can follow the lookup's own card, so it doesn't ask in the same words.
    case .lookUpAfterFiles(let question, _):
      let question = Self.oneLine(question)
      title = (question.hasSuffix("?") ? String(question.dropLast()) : question) + " after using your files?"
    case .shareMessageText: title = "Send text from your messages to \(destination.displayName)?"
    case .shareLocation(let provider, _): title = "Share your location with \(provider.shortName)?"
    case .providerSearchAfterMessages(let provider): title = "Let \(provider.shortName) search the web in this chat?"
    }
    let holds = switch holding {
    case .messageText: "This chat includes text from your messages."
    case .contactDetails: "This chat includes names or numbers of people you know."
    case .files: "This chat used your files."
    }
    detail = switch (permission, destination) {
    case (.shareLocation(let provider, let area), _):
      "\(provider.shortName)'s web search will use \(Self.oneLine(area)) to find nearby results. Its search gets only this area, never your coordinates."
    case (.providerSearchAfterMessages(let provider), let company):
      "\(holds) \(provider.shortName)'s web search runs its own queries on \(company.displayName)'s servers, and Enigma can't check each one."
    // Enigma's own `web_search`: on this Mac's search sites, or Brave with a saved key (D131).
    case (.searchAfterMessages(_, let service), _): "\(holds) It will be sent to \(service)."
    case (.placesAfterMessages, _): "\(holds) It will be sent to \(ToolPermission.placesService)."
    case (.weatherAfterMessages, _): "\(holds) It will be sent to \(ToolPermission.weatherService)."
    case (.lookUpAfterFiles(_, let service), _): "This chat used your files. It will be sent to \(service)."
    case (.shareMessageText, _): "This chat includes text from your messages."
    case (_, .thisMac): "It stays on this Mac."
    case (_, let company): "It will be sent to \(company.displayName)."
    }
    if case .readChat(_, _, let participants) = permission, let people = Self.people(participants) {
      detail = people + " " + detail
    }
    scope = switch permission {
    case .readChat: "Allowing covers every message in it, now and later."
    case .searchChats: "Allowing covers every later search of your messages too."
    case .searchAfterMessages: "Allowing covers every later web search too."
    case .placesAfterMessages: "Allowing covers every later places lookup too."
    case .weatherAfterMessages: "Allowing covers every later weather check too."
    case .lookUpAfterFiles: "Allowing covers every later web search, places lookup and weather check in this chat."
    case .shareMessageText, .shareLocation, .providerSearchAfterMessages: nil
    }
  }

  /// A group's members, or a person's number, in one sentence: "With Alice, Bob, Carol, Dan, Eve and 3 others."
  private static func people(_ participants: [String]) -> String? {
    guard !participants.isEmpty else { return nil }
    let limit = 5
    // One left over is named, since "1 other" is no shorter.
    let shown = participants.count > limit + 1 ? Array(participants.prefix(limit)) : participants
    var parts = shown.map(oneLine)
    if shown.count < participants.count { parts.append("\(participants.count - shown.count) others") }
    let last = parts.removeLast()
    return "With " + (parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last) + "."
  }

  /// Sharing a chat's message text, and lookups after files, are answered for this chat only.
  var offersAlways: Bool {
    switch permission {
    case .shareMessageText, .lookUpAfterFiles: false
    default: true
    }
  }

  /// Model-written queries and other people's chat names can't add lines to the card, such as a
  /// fake "It stays on this Mac.", or hide text in characters that draw nothing: those show as �.
  static func oneLine(_ text: String) -> String {
    let flat = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
      if CharacterSet.newlines.contains(scalar) || scalar == "\t" { return " " }
      if CharacterSet.controlCharacters.contains(scalar) || scalar.properties.isDefaultIgnorableCodePoint {
        return "\u{FFFD}"
      }
      return scalar
    }))
    return flat.trimmingCharacters(in: .whitespaces)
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
