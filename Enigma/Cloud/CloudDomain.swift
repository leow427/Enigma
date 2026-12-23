import Foundation

/// A thinking level. Codex reports each model's own, so one Enigma doesn't know is kept as it is.
struct CodexThinkingCapacity: RawRepresentable, Hashable, Codable, Identifiable, Sendable {
  let rawValue: String

  static let none = Self(rawValue: "none")
  static let minimal = Self(rawValue: "minimal")
  static let low = Self(rawValue: "low")
  static let medium = Self(rawValue: "medium")
  static let high = Self(rawValue: "high")
  static let xhigh = Self(rawValue: "xhigh")
  static let max = Self(rawValue: "max")
  static let ultra = Self(rawValue: "ultra")
  /// The known levels, least first.
  static let allCases: [Self] = [.none, .minimal, .low, .medium, .high, .xhigh, .max, .ultra]

  private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

  var forExtendedThinking: Self { rank < Self.xhigh.rank ? .xhigh : self }

  /// The level to send for `model`, or nil for the model's own default. A saved level the model doesn't
  /// offer isn't sent. `/think` asks for at least Extra High, or the most the model offers.
  static func level(saved: Self?, isThinking: Bool, model: CloudModel?) -> Self? {
    let offered = model?.thinkingLevels
    let chosen = saved.flatMap { offered?.contains($0) == false ? nil : $0 }
    guard isThinking else { return chosen }
    let wanted = (chosen ?? model?.defaultThinkingLevel ?? .high).forExtendedThinking
    guard let offered, !offered.contains(wanted) else { return wanted }
    return offered.max { $0.rank < $1.rank }
  }

  var id: Self { self }

  var displayName: String {
    switch self {
    case .xhigh: "Extra High"
    default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }
  }
}

enum CloudProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
  case chatGPT = "chatgpt-codex"
  case claudeCode = "claude-code"
  case openAI = "openai"
  case anthropic
  case gemini
  /// Free models (F34): Gemini's free tier and Apple's cloud model, ranked.
  case free

  var id: Self { self }

  var displayName: String {
    switch self {
    case .chatGPT: "ChatGPT via Codex"
    case .claudeCode: "Claude via Claude Code"
    case .openAI: "OpenAI"
    case .anthropic: "Anthropic"
    case .gemini: "Gemini"
    case .free: "Free models"
    }
  }

  /// The provider's name as cards and Settings show it, without the route (F30 location card).
  var shortName: String {
    switch self {
    case .chatGPT: "ChatGPT"
    case .claudeCode: "Claude Code"
    case .openAI: "OpenAI"
    case .anthropic: "Anthropic"
    case .gemini: "Gemini"
    case .free: "Free models"
    }
  }

  /// The providers whose own web search is on (F30), each after its live check passed: ChatGPT
  /// (CP4) and Claude Code (CP5); never `.gemini`.
  static let nativeWebSearchProviders: Set<CloudProviderID> = [.chatGPT, .claudeCode]

  var supportsNativeWebSearch: Bool { Self.nativeWebSearchProviders.contains(self) }

  /// Who receives what is sent, as privacy cards name it: the company, not the pool (F34).
  var recipientName: String {
    self == .free ? "Google (Gemini's free tier)" : displayName
  }

  /// Signed in to through its own tool, rather than with an API key.
  var isPlan: Bool { self == .chatGPT || self == .claudeCode }

  /// The providers Settings offers.
  static let selectableProviders = allCases
}

struct CloudModel: Codable, Equatable, Identifiable, Sendable {
  let id: String
  let displayName: String
  let provider: CloudProviderID
  /// What the model accepts ("text", "image", "audio"), when the provider's own list says.
  /// Only Codex reports this; nil means unknown, which never counts as image support.
  var inputModalities: [String]? = nil
  /// Whether the provider marks this as its default model. Only Codex reports this.
  var isDefault = false
  /// The thinking levels the model offers, and its own. Only Codex reports these.
  var thinkingLevels: [CodexThinkingCapacity]? = nil
  var defaultThinkingLevel: CodexThinkingCapacity? = nil

  init(id: String, displayName: String, provider: CloudProviderID,
       inputModalities: [String]? = nil, isDefault: Bool = false,
       thinkingLevels: [CodexThinkingCapacity]? = nil, defaultThinkingLevel: CodexThinkingCapacity? = nil) {
    self.id = id
    self.displayName = displayName
    self.provider = provider
    self.inputModalities = inputModalities
    self.isDefault = isDefault
    self.thinkingLevels = thinkingLevels
    self.defaultThinkingLevel = defaultThinkingLevel
  }

  private enum CodingKeys: String, CodingKey {
    case id, displayName, provider, inputModalities, isDefault, thinkingLevels, defaultThinkingLevel
  }

  /// Caches written before these fields existed decode as unknown modalities and not default.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    displayName = try container.decode(String.self, forKey: .displayName)
    provider = try container.decode(CloudProviderID.self, forKey: .provider)
    inputModalities = try container.decodeIfPresent([String].self, forKey: .inputModalities)
    isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    thinkingLevels = try container.decodeIfPresent([CodexThinkingCapacity].self, forKey: .thinkingLevels)
    defaultThinkingLevel = try container.decodeIfPresent(CodexThinkingCapacity.self, forKey: .defaultThinkingLevel)
  }
}

/// The models Codex last listed for this account, kept so checks that know only a model ID
/// (screen routing, the request guard, context limits) can use Codex's own answers about
/// compatibility and image input. `CloudModelCatalog` replaces it whenever it reads or
/// writes the ChatGPT list; signing out clears it.
final class CodexListedModels: @unchecked Sendable {
  static let shared = CodexListedModels()

  private let lock = NSLock()
  private var listed: [CloudModel] = []

  var models: [CloudModel] { lock.withLock { listed } }

  func model(id: String) -> CloudModel? {
    lock.withLock { listed.first { $0.id == id } }
  }

  func replace(with models: [CloudModel]) {
    let models = models.filter { $0.provider == .chatGPT }
    lock.withLock { listed = models }
  }
}

enum CloudProviderError: LocalizedError, Equatable, Sendable {
  case missingAPIKey(CloudProviderID)
  case unsupportedModel(CloudProviderID, modelID: String)
  /// Nothing was reached, so nothing left this Mac.
  case offline
  /// The connection broke once a request was on its way, so it may have arrived.
  case connectionLost
  /// The provider was reached but said nothing for too long.
  case timedOut
  /// The account has no credit left, or reached a spending limit: waiting or retrying won't help.
  case outOfCredit(CloudProviderID)
  case authenticationFailed(CloudProviderID)
  case rateLimited(CloudProviderID)
  /// A daily usage limit (F34): unlike `rateLimited`, waiting a minute won't help.
  case quotaExhausted(CloudProviderID, resetsAt: Date?)
  case invalidResponse
  case requestFailed(statusCode: Int, message: String?)
  case streamEndedUnexpectedly
  case providerMessage(String)
  /// The model used up its reply before writing any of it.
  case replyLimit(CloudProviderID)
  /// The provider's own web search can't be used with this model or account (F30).
  case webSearchUnavailable(CloudProviderID)

  var errorDescription: String? {
    switch self {
    case .missingAPIKey(let provider):
      "Add an API key for \(provider.displayName) in Settings → Models."
    case .unsupportedModel(let provider, let modelID):
      "\(modelID) cannot be used for text chat with \(provider.displayName) in Enigma. Choose a compatible model in Settings → Models."
    case .offline:
      "The cloud provider could not be reached. Check your internet connection."
    case .connectionLost:
      "The connection to the cloud provider was lost. Try again."
    case .timedOut:
      "The provider took too long to answer. Try again."
    case .outOfCredit(let provider):
      "Your \(provider.displayName) account is out of credit or has reached its spending limit. Check its billing page, then try again."
    case .authenticationFailed(let provider):
      "\(provider.displayName) rejected the API key. Check it in Settings → Models."
    case .rateLimited(.free):
      "The free models are busy right now. Try again in a moment."
    case .rateLimited(let provider):
      "\(provider.displayName) is rate limiting this account. Please try again shortly."
    case .quotaExhausted(.free, let resetsAt):
      "Free limits reached. "
        + (resetsAt.map { "They reset at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Try again later")
        + ", or connect another provider in Settings."
    case .quotaExhausted(let provider, let resetsAt):
      "\(provider.displayName) reached its free daily limit. "
        + (resetsAt.map { "It resets at \($0.formatted(date: .omitted, time: .shortened))." } ?? "Try again later.")
    case .invalidResponse:
      "The cloud provider returned an invalid response."
    case .requestFailed(403, let message?):
      message
    case .requestFailed(let statusCode, let message):
      message.map { "Cloud request failed (\(statusCode)): \($0)" }
        ?? "Cloud request failed with status \(statusCode)."
    case .streamEndedUnexpectedly:
      "The reply ended before it was complete."
    case .providerMessage(let message):
      message
    case .replyLimit(let provider):
      "\(provider.displayName) reached its reply limit before answering."
    case .webSearchUnavailable:
      "Web search isn't available for this model."
    }
  }
}

protocol CloudCredentialStore: Sendable {
  func containsAPIKey(for provider: CloudProviderID) throws -> Bool
  func apiKey(for provider: CloudProviderID) throws -> String?
  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws
  func removeAPIKey(for provider: CloudProviderID) throws
}

extension CloudCredentialStore {
  func containsAPIKey(for provider: CloudProviderID) throws -> Bool {
    try apiKey(for: provider)?.isEmpty == false
  }
}

enum CloudNetworkEvent: Sendable, Equatable {
  /// `retryAfter` and `shouldRetry` are what the provider's headers say about trying again.
  case response(statusCode: Int, retryAfter: TimeInterval? = nil, shouldRetry: Bool? = nil)
  case data(Data)
}

struct CloudDataResponse: Sendable, Equatable {
  let data: Data
  let statusCode: Int
}

protocol CloudNetworkTransport: Sendable {
  func data(for request: URLRequest) async throws -> CloudDataResponse
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error>
}

func normalizedCloudError(_ error: Error) -> Error {
  if error is CancellationError {
    return CancellationError()
  }
  guard let urlError = error as? URLError else { return error }
  switch urlError.code {
  case .cancelled:
    return CancellationError()
  case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
    return CloudProviderError.offline
  case .networkConnectionLost:
    return CloudProviderError.connectionLost
  case .timedOut:
    return CloudProviderError.timedOut
  default:
    return error
  }
}

/// `error` from a try that follows one the provider may have received: it can no longer prove that
/// nothing left this Mac.
func laterCloudError(_ error: Error) -> Error {
  normalizedCloudError(error) as? CloudProviderError == .offline ? CloudProviderError.connectionLost : error
}

/// Whether a request failed for lack of a network. ChatGPT's and Claude's command-line tools report
/// a lost connection only as their own exit or silence, so with those it's this Mac's state that tells.
func isOfflineFailure(_ error: Error, isOffline: @autoclosure () -> Bool) -> Bool {
  if [.offline, .connectionLost].contains(normalizedCloudError(error) as? CloudProviderError) { return true }
  let mayBeConnection = switch error {
  case CodexError.disconnected, CodexError.timedOut, CodexError.server: true
  case ClaudeCodeError.exited, ClaudeCodeError.timedOut, ClaudeCodeError.inputClosed, ClaudeCodeError.server: true
  default: false
  }
  return mayBeConnection && isOffline()
}

func cloudHTTPError(
  provider: CloudProviderID,
  statusCode: Int,
  data: Data,
  now: Date = Date()
) -> CloudProviderError {
  // One status covers several causes, so the error's own code comes first.
  let codes = providerErrorCodes(in: data)
  if statusCode == 402 || codes.contains(where: isOutOfCredit) { return .outOfCredit(provider) }
  if statusCode == 400, codes.contains("API_KEY_INVALID") { return .authenticationFailed(provider) }
  switch statusCode {
  case 401:
    return .authenticationFailed(provider)
  case 403:
    // A blocked country, model or project: the key itself may be fine.
    return providerErrorMessage(in: data).map { .requestFailed(statusCode: 403, message: $0) } ?? .authenticationFailed(provider)
  case 429:
    return dailyQuotaReset(in: data, now: now).map { .quotaExhausted(provider, resetsAt: $0) } ?? .rateLimited(provider)
  default:
    return .requestFailed(
      statusCode: statusCode,
      message: providerErrorMessage(in: data)
    )
  }
}

/// When Google's daily limits reset, if the body reports one: midnight Pacific time, as Google
/// documents. `retryDelay` can say one second for a daily limit, so it isn't read. Nil for every
/// other body, so per-minute limits and unreadable errors stay `rateLimited`.
private func dailyQuotaReset(in data: Data, now: Date) -> Date? {
  guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let details = (object["error"] as? [String: Any])?["details"] as? [[String: Any]] else { return nil }
  let quotaIDs = details.flatMap { ($0["violations"] as? [[String: Any]] ?? []).compactMap { $0["quotaId"] as? String } }
  guard quotaIDs.contains(where: { $0.contains("PerDay") }), let pacific = TimeZone(identifier: "America/Los_Angeles") else { return nil }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = pacific
  return calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
}

private func isOutOfCredit(_ code: String) -> Bool {
  ["billing_error", "insufficient_quota", "credit_balance_exhausted", "organization_usage_limit_exceeded",
   "enforced_spend_limit_reached"].contains(code) || code.hasSuffix("_spend_limit_exceeded")
}

/// Every code an error body names: OpenAI's `code` and `type`, Anthropic's `type` and
/// `details.error_code`, and the `reason`s in Google's list of details.
private func providerErrorCodes(in data: Data) -> Set<String> {
  guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let error = object["error"] as? [String: Any] else { return [] }
  let details = error["details"]
  let codes = [error["code"], error["type"], (details as? [String: Any])?["error_code"]]
    + (details as? [[String: Any]] ?? []).map { $0["reason"] }
  return Set(codes.compactMap { $0 as? String })
}

private func providerErrorMessage(in data: Data) -> String? {
  guard !data.isEmpty,
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
    return nil
  }
  if let error = object["error"] as? [String: Any],
     let message = error["message"] as? String {
    return message
  }
  return object["message"] as? String
}
