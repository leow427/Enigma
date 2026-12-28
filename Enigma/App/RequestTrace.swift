import Foundation
import os

/// One request's timings, for its line in the event log and an interval in Instruments
/// (category `latency`). It holds only fixed words, durations and counts, never what anyone wrote.
@MainActor
final class RequestTrace {
  /// What a request goes through on the way to its answer. One it skipped isn't in the line.
  enum Mark: String {
    /// Other work on the chat, such as a compaction, let go.
    case waited
    /// The conversation was measured, and compacted if it was too long.
    case prepared
    /// The first search had its sources.
    case searched
    case firstText
  }

  enum End: String {
    case ok, failed
    /// The user stopped it.
    case stopped
    /// It was cancelled without a Stop, such as by the provider or a dropped connection.
    case interrupted
  }

  private static let signposter = OSSignposter(
    subsystem: Bundle.main.bundleIdentifier ?? "com.leow427.AISpotlight", category: "latency")

  /// `/compact`, which writes no reply.
  let isCompact: Bool
  /// Set when a request ends badly without an error to show for it: used instead of `ok`.
  var problem: End?
  private let now: () -> ContinuousClock.Instant
  private let start: ContinuousClock.Instant
  private var marks: [(mark: Mark, at: ContinuousClock.Instant)] = []
  private let signpostID: OSSignpostID
  private let interval: OSSignpostIntervalState

  init(isCompact: Bool = false, now: @escaping () -> ContinuousClock.Instant = { .now }) {
    self.isCompact = isCompact
    self.now = now
    start = now()
    signpostID = Self.signposter.makeSignpostID()
    interval = Self.signposter.beginInterval("Request", id: signpostID)
  }

  /// Only the first time counts.
  func mark(_ mark: Mark) {
    guard !marks.contains(where: { $0.mark == mark }) else { return }
    marks.append((mark, now()))
    Self.signposter.emitEvent("Mark", id: signpostID, "\(mark.rawValue, privacy: .public)")
  }

  /// Ends the interval and returns the log's line, with times in milliseconds since the start.
  func finish(_ end: End, error: (any Error)? = nil, route: Route, messageCount: Int) -> String {
    let interrupted = (error as? ReplyEndingError) == .interrupted
    let end = interrupted ? .interrupted : end == .ok ? problem ?? .ok : end
    Self.signposter.endInterval("Request", interval, "\(end.rawValue, privacy: .public)")
    func milliseconds(_ instant: ContinuousClock.Instant) -> Int { Int(start.duration(to: instant) / .milliseconds(1)) }
    let provider = CloudProviderID(rawValue: route.providerID)?.rawValue ?? "other"
    var fields = ["route=\(route.mode == .local ? "local" : "cloud-\(provider)")", "end=\(end.rawValue)"]
    if isCompact { fields.insert("kind=compact", at: 0) }
    if let error, !interrupted { fields.append("error=\(EnigmaLog.category(for: error).replacing(" ", with: "-"))") }
    fields += marks.map { "\($0.mark.rawValue)=\(milliseconds($0.at))" }
    fields += ["total=\(milliseconds(now()))", "messages=\(messageCount)"]
    return "Request finished: " + fields.joined(separator: " ")
  }
}

extension EnigmaLog {
  /// The kind of an error, never its text, which can quote a provider, a file or the user: the
  /// case's name for Enigma's own errors, with a status number where it has one, and otherwise the
  /// domain and code. Each case is named here because `String(describing:)` would print the text,
  /// and the code of a Swift error is only its position in the list.
  static func category(for error: any Error) -> String {
    switch error {
    case let error as CloudProviderError: name(error)
    case let error as CodexError: name(error)
    case let error as ClaudeCodeError: name(error)
    case let error as LocalInferenceError: name(error)
    case let error as LocalModelCatalogError: name(error)
    case let error as ScreenRequestError: name(error)
    case let error as FileModeError: name(error)
    case let error as WebSearchError: name(error)
    case let error as ChatContextError: name(error)
    case let error as AgentToolError: name(error)
    case let error as MessagesError: name(error)
    case let error as ScreenCaptureError: name(error)
    case NativeToolsError.messageTextStays: "messageTextStays"
    case ReplyEndingError.empty: "emptyReply"
    case ReplyEndingError.interrupted: "interrupted"
    default: { "\($0.domain) \($0.code)" }(error as NSError)
    }
  }

  private static func name(_ error: CloudProviderError) -> String {
    switch error {
    case .missingAPIKey: "missingAPIKey"
    case .unsupportedModel: "unsupportedModel"
    case .offline: "offline"
    case .connectionLost: "connectionLost"
    case .timedOut: "timedOut"
    case .outOfCredit: "outOfCredit"
    case .authenticationFailed: "authenticationFailed"
    case .rateLimited: "rateLimited"
    case .quotaExhausted: "quotaExhausted"
    case .invalidResponse: "invalidResponse"
    case .requestFailed(let statusCode, _): "requestFailed-\(statusCode)"
    case .streamEndedUnexpectedly: "streamEndedUnexpectedly"
    case .providerMessage: "providerMessage"
    case .replyLimit: "replyLimit"
    case .webSearchUnavailable: "webSearchUnavailable"
    }
  }

  private static func name(_ error: CodexError) -> String {
    switch error {
    case .notInstalled: "codex-notInstalled"
    case .notSignedIn: "codex-notSignedIn"
    case .invalidResponse: "codex-invalidResponse"
    case .fileModePreparationFailed(let status): "codex-fileModePreparationFailed-\(status)"
    case .disconnected: "codex-disconnected"
    case .signedOut: "codex-signedOut"
    case .timedOut: "codex-timedOut"
    case .browserUnavailable: "codex-browserUnavailable"
    case .server: "codex-server"
    case .refused: "codex-refused"
    }
  }

  private static func name(_ error: ClaudeCodeError) -> String {
    switch error {
    case .notInstalled: "claude-notInstalled"
    case .notSignedIn: "claude-notSignedIn"
    case .notSubscription: "claude-notSubscription"
    case .invalidResponse: "claude-invalidResponse"
    case .timedOut: "claude-timedOut"
    case .exited(let status, _): "claude-exited-\(status)"
    case .inputClosed: "claude-inputClosed"
    case .server: "claude-server"
    }
  }

  private static func name(_ error: LocalInferenceError) -> String {
    switch error {
    case .noModelInstalled: "noModelInstalled"
    case .invalidModelFile: "invalidModelFile"
    case .unknownInstalledModel: "unknownInstalledModel"
    case .unreadableLibrary: "unreadableLibrary"
    case .bridgeFailure: "localModelFailure"
    }
  }

  private static func name(_ error: LocalModelCatalogError) -> String {
    switch error {
    case .invalidManifest: "catalogue-invalidManifest"
    case .unexpectedDownloadSize: "download-unexpectedSize"
    case .checksumMismatch: "download-checksumMismatch"
    case .invalidResponse: "download-invalidResponse"
    case .resumeRefused: "download-resumeRefused"
    }
  }

  private static func name(_ error: ScreenRequestError) -> String {
    switch error {
    case .cloudUploadNotAllowed: "screen-cloudUploadNotAllowed"
    case .textOnlyModel: "screen-textOnlyModel"
    case .invalidImage: "screen-invalidImage"
    case .invalidLocalEndpoint: "screen-invalidLocalEndpoint"
    }
  }

  private static func name(_ error: FileModeError) -> String {
    switch error {
    case .outsideWorkspace: "files-outsideWorkspace"
    case .unsafeFile: "files-unsafeFile"
    case .readOnly: "files-readOnly"
    case .invalidArguments: "files-invalidArguments"
    case .tooLarge: "files-tooLarge"
    case .conflict: "files-conflict"
    case .inactive: "files-inactive"
    case .notDownloaded: "files-notDownloaded"
    case .unsupportedNewFile: "files-unsupportedNewFile"
    case .patchNotFound: "files-patchNotFound"
    case .partlyRead: "files-partlyRead"
    case .unsupportedText: "files-unsupportedText"
    case .notEditable: "files-notEditable"
    case .declined: "files-declined"
    case .nameMismatch: "files-nameMismatch"
    case .patchAmbiguous: "files-patchAmbiguous"
    case .patchUnobserved: "files-patchUnobserved"
    case .patchBoundary: "files-patchBoundary"
    case .incompleteResponse: "files-incompleteResponse"
    case .contextExhausted: "files-contextExhausted"
    case .alreadyExists: "files-alreadyExists"
    case .fileNotFound: "files-fileNotFound"
    case .protectedWriteRequiresCloud: "files-protectedWriteRequiresCloud"
    case .tooManyAttachments: "files-tooManyAttachments"
    case .operation: "files-operation"
    }
  }

  private static func name(_ error: ChatContextError) -> String {
    switch error {
    case .missingCurrentPrompt: "context-missingCurrentPrompt"
    case .oversizedPrompt: "context-oversizedPrompt"
    }
  }

  private static func name(_ error: AgentToolError) -> String {
    switch error {
    case .stepLimit: "tools-stepLimit"
    case .invalidResponse: "tools-invalidResponse"
    }
  }

  private static func name(_ error: MessagesError) -> String {
    switch error {
    case .fullDiskAccessRequired: "messages-fullDiskAccessRequired"
    case .databaseMissing: "messages-databaseMissing"
    case .databaseUnreadable: "messages-databaseUnreadable"
    case .automationDenied: "messages-automationDenied"
    case .sendFailed: "messages-sendFailed"
    case .sendUncertain: "messages-sendUncertain"
    case .unreachable: "messages-unreachable"
    case .chatNotFound: "messages-chatNotFound"
    case .recipientNotFound: "messages-recipientNotFound"
    case .ambiguousRecipient: "messages-ambiguousRecipient"
    case .sendDeclined: "messages-sendDeclined"
    case .duplicateSend: "messages-duplicateSend"
    case .invalidArguments: "messages-invalidArguments"
    }
  }

  private static func name(_ error: ScreenCaptureError) -> String {
    switch error {
    case .permissionDenied: "capture-permissionDenied"
    case .restartRequired: "capture-restartRequired"
    case .invalidImage: "capture-invalidImage"
    case .alreadyCapturing: "capture-alreadyCapturing"
    case .unreadableImage: "capture-unreadableImage"
    case .imageTooLarge: "capture-imageTooLarge"
    case .tooManyPixels: "capture-tooManyPixels"
    case .timedOut: "capture-timedOut"
    }
  }

  private static func name(_ error: WebSearchError) -> String {
    switch error {
    case .missingAPIKey: "search-missingAPIKey"
    case .invalidAPIKey: "search-invalidAPIKey"
    case .rateLimited: "search-rateLimited"
    case .unavailable: "search-unavailable"
    case .invalidResponse: "search-invalidResponse"
    case .noResults: "search-noResults"
    case .contextTooSmall: "search-contextTooSmall"
    case .braveRateLimited: "search-braveRateLimited"
    case .braveUnavailable: "search-braveUnavailable"
    case .braveInvalidResponse: "search-braveInvalidResponse"
    case .emptyQuery: "search-emptyQuery"
    case .requestFailed(let statusCode): "search-requestFailed-\(statusCode)"
    }
  }
}
