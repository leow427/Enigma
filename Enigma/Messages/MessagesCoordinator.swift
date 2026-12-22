import AppKit
import Combine
import Foundation

struct MessagesIssue: Equatable {
  let message: String
  let pane: MessagesPrivacyPane?
}

/// Owns the one pending send approval and the Messages problem for the chat UI: a preflight
/// error, or a permission lost while a request ran.
@MainActor
final class MessagesCoordinator: ObservableObject {
  @Published private(set) var pendingSend: MessagesSendApproval?
  /// A name that could mean several people, waiting for the person to pick one.
  @Published private(set) var pendingChoice: MessagesRecipientChoice?
  private var choiceContinuation: CheckedContinuation<Int?, Never>?
  @Published var issue: MessagesIssue?
  /// A cloud provider waiting for the one-time Messages disclosure, and the prompt to send after it.
  @Published private(set) var cloudDisclosure: CloudProviderID?
  private var disclosedPrompt: String?
  private var continuation: CheckedContinuation<Bool, Never>?
  /// The open question, so a late cancellation can't answer the next one.
  private var questionID: UUID?
  private var opened = CardOpening()
  private var disclosureOpened = CardOpening()
  private let defaults: UserDefaults
  private static let disclosedProvidersKey = "messages.cloudDisclosedProviders"

  init(defaults: UserDefaults = EnigmaStorage.defaults, grantDelay: Duration = CardOpening.standardDelay) {
    self.defaults = defaults
    opened.delay = grantDelay
    disclosureOpened.delay = grantDelay
  }

  /// Suspends the tool call until the user answers. Stop, a new chat, or cancellation declines.
  func confirm(_ approval: MessagesSendApproval) async -> Bool {
    guard continuation == nil, !Task.isCancelled else { return false }
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        pendingSend = approval
        opened.start()
        self.continuation = continuation
        questionID = id
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        if self?.questionID == id { self?.decline() }
      }
    }
  }

  /// The user's answer to the card for the approval `id`. As on permission cards, a click meant for
  /// the card before it never sends this one: false says the answer didn't count.
  @discardableResult
  func answer(_ approved: Bool, to id: UUID) -> Bool {
    guard pendingSend?.id == id, !approved || opened.acceptsGrants else { return false }
    resolve(approved)
    return true
  }

  /// Suspends the tool call until the person picks one of `choice`'s options, or none of them (nil).
  func choose(_ choice: MessagesRecipientChoice) async -> Int? {
    guard choiceContinuation == nil, !Task.isCancelled else { return nil }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        pendingChoice = choice
        opened.start()
        choiceContinuation = continuation
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        if self?.pendingChoice?.id == choice.id { self?.resolveChoice(nil) }
      }
    }
  }

  /// The person's pick for the choice `id`, or nil for none of them. False says it didn't count.
  @discardableResult
  func pick(_ option: Int?, for id: UUID) -> Bool {
    guard pendingChoice?.id == id, option == nil || opened.acceptsGrants else { return false }
    resolveChoice(option)
    return true
  }

  private func resolveChoice(_ option: Int?) {
    let continuation = choiceContinuation
    choiceContinuation = nil
    pendingChoice = nil
    continuation?.resume(returning: option)
  }

  /// Declines whatever is open, as when its request stops.
  func decline() {
    resolveChoice(nil)
    resolve(false)
  }

  private func resolve(_ approved: Bool) {
    let continuation = continuation
    self.continuation = nil
    questionID = nil
    pendingSend = nil
    continuation?.resume(returning: approved)
  }

  // MARK: Cloud disclosure

  func hasDisclosed(_ provider: CloudProviderID) -> Bool {
    (defaults.stringArray(forKey: Self.disclosedProvidersKey) ?? []).contains(provider.rawValue)
  }

  func requestDisclosure(for provider: CloudProviderID, prompt: String) {
    cloudDisclosure = provider
    disclosedPrompt = prompt
    disclosureOpened.start()
  }

  func withdrawDisclosure() {
    cloudDisclosure = nil
    disclosedPrompt = nil
  }

  /// The user's answer to the card about `provider`, and the prompt to submit when they allow it. A
  /// click meant for the card before it never allows this one, and leaves it open.
  func answerDisclosure(allow: Bool, to provider: CloudProviderID) -> String? {
    guard cloudDisclosure == provider, !allow || disclosureOpened.acceptsGrants else { return nil }
    defer { withdrawDisclosure() }
    guard allow else { return nil }
    var providers = defaults.stringArray(forKey: Self.disclosedProvidersKey) ?? []
    if !providers.contains(provider.rawValue) { providers.append(provider.rawValue) }
    defaults.set(providers, forKey: Self.disclosedProvidersKey)
    return disclosedPrompt
  }

  func report(_ error: Error) {
    issue = MessagesIssue(message: error.localizedDescription, pane: (error as? MessagesError)?.privacyPane)
  }

  func report(_ message: String) { issue = MessagesIssue(message: message, pane: nil) }

  /// Takes back a hint about the draft once it no longer applies. Any other problem stays.
  func withdraw(_ hints: Set<String>) {
    if let issue, issue.pane == nil, hints.contains(issue.message) { self.issue = nil }
  }

  func openPrivacySettings(_ pane: MessagesPrivacyPane) {
    NSWorkspace.shared.open(pane.url)
  }
}
