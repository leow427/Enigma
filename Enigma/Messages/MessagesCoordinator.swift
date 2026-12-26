import AppKit
import Combine
import Foundation

/// Owns the one pending send approval and the Messages problem for the chat UI: a preflight
/// error, or a permission lost while a request ran.
@MainActor
final class MessagesCoordinator: ObservableObject {
  /// The send, or the name that could mean several people, on the open card. Only `asking` sets them.
  @Published private(set) var pendingSend: MessagesSendApproval?
  @Published private(set) var pendingChoice: MessagesRecipientChoice?
  private lazy var asking = PendingAsk<MessagesQuestion, MessagesQuestion.Answer>(grantDelay: grantDelay) { [weak self] question in
    self?.pendingSend = question?.approval
    self?.pendingChoice = question?.recipientChoice
  }
  @Published var issue: MessagesIssue?
  /// The one-time card before Messages go to a cloud provider, and the prompt to send after it.
  private struct Disclosure {
    let provider: CloudProviderID
    let prompt: String
    let opening: CardOpening
  }
  @Published private var disclosure: Disclosure?
  var cloudDisclosure: CloudProviderID? { disclosure?.provider }
  private let grantDelay: Duration
  private let defaults: UserDefaults
  private static let disclosedProvidersKey = "messages.cloudDisclosedProviders"

  init(defaults: UserDefaults = EnigmaStorage.defaults, grantDelay: Duration = CardOpening.standardDelay) {
    self.defaults = defaults
    self.grantDelay = grantDelay
  }

  /// Suspends the tool call until the user answers. Stop, a new chat, or cancellation declines.
  func confirm(_ approval: MessagesSendApproval) async -> Bool { await asking.ask(.send(approval)) == .send }

  /// The user's answer to the card for the approval `id`. As on permission cards, a click meant for
  /// the card before it never sends this one: false says the answer didn't count.
  @discardableResult
  func answer(_ approved: Bool, to id: UUID) -> Bool {
    asking.answer(approved ? .send : .no, to: id, allows: approved)
  }

  /// Suspends the tool call until the person picks one of `choice`'s options, or none of them (nil).
  func choose(_ choice: MessagesRecipientChoice) async -> Int? {
    if case .picked(let option) = await asking.ask(.recipient(choice)) { option } else { nil }
  }

  /// The person's pick for the choice `id`, or nil for none of them. False says it didn't count.
  @discardableResult
  func pick(_ option: Int?, for id: UUID) -> Bool {
    asking.answer(option.map { .picked($0) } ?? .no, to: id, allows: option != nil)
  }

  /// Declines whatever is open, as when its request stops.
  func decline() { asking.close() }

  // MARK: Cloud disclosure

  func hasDisclosed(_ provider: CloudProviderID) -> Bool {
    (defaults.stringArray(forKey: Self.disclosedProvidersKey) ?? []).contains(provider.rawValue)
  }

  func requestDisclosure(for provider: CloudProviderID, prompt: String) {
    disclosure = Disclosure(provider: provider, prompt: prompt, opening: CardOpening(openedNowWith: grantDelay))
  }

  func withdrawDisclosure() { disclosure = nil }

  /// The user's answer to the card about `provider`, and the prompt to submit when they allow it. A
  /// click meant for the card before it never allows this one, and leaves it open.
  func answerDisclosure(allow: Bool, to provider: CloudProviderID) -> String? {
    guard let disclosure, disclosure.provider == provider, !allow || disclosure.opening.acceptsGrants else { return nil }
    defer { withdrawDisclosure() }
    guard allow else { return nil }
    var providers = defaults.stringArray(forKey: Self.disclosedProvidersKey) ?? []
    if !providers.contains(provider.rawValue) { providers.append(provider.rawValue) }
    defaults.set(providers, forKey: Self.disclosedProvidersKey)
    return disclosure.prompt
  }

  func report(_ error: Error) { issue = MessagesIssue(error) }

  func report(_ message: String) { issue = .problem(message) }

  func report(_ hint: MessagesHint) { issue = .hint(hint) }

  /// Takes back a hint about the draft once it no longer applies. Any other problem stays.
  func withdraw(_ hints: [MessagesHint]) {
    if case .hint(let hint) = issue, hints.contains(hint) { issue = nil }
  }

  func openPrivacySettings(_ pane: MessagesPrivacyPane) {
    NSWorkspace.shared.open(pane.url)
  }
}
