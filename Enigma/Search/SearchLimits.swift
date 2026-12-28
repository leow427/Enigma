import Foundation

/// The services a reply's searches got nothing from because one refused, asked for a challenge,
/// changed its page or didn't answer (R10). The line above the reply names them, so it never
/// reads as if it had searched when it hadn't.
struct SearchLimits: Equatable, Sendable {
  enum Service: Int, CaseIterable, Sendable {
    /// All of them at once, as when a whole search fails.
    case searchSites
    case duckDuckGo, googleNews, wikipedia, brave, appleMaps, openMeteo

    fileprivate var name: String {
      switch self {
      case .searchSites: "the \(ToolPermission.searchSitesService)"
      case .duckDuckGo: "DuckDuckGo"
      case .googleNews: "Google News"
      case .wikipedia: "Wikipedia"
      case .brave: "Brave Search"
      case .appleMaps: "Apple Maps"
      case .openMeteo: ToolPermission.weatherService
      }
    }
  }

  private(set) var services: Set<Service>
  /// The tool calls that came back with nothing because of it.
  private(set) var failedSteps: Set<AssistantActivity.Phase> = []
  /// Brave runs the web searches already, so there's no key to add.
  var hasBraveKey = false
  /// This Mac had no network, so no site is to blame.
  var isOffline = false

  init(_ services: Set<Service>) { self.services = services }

  /// Nil when the services did answer: nothing was found, or the question couldn't be looked up.
  init?(_ error: any Error, step: AssistantActivity.Phase) {
    switch error {
    case WebSearchError.rateLimited, WebSearchError.unavailable, WebSearchError.invalidResponse: services = [.searchSites]
    case WebSearchError.braveRateLimited, WebSearchError.braveUnavailable, WebSearchError.braveInvalidResponse,
         WebSearchError.requestFailed, WebSearchError.invalidAPIKey: services = [.brave]
    case is WebSearchError, is CancellationError: return nil
    default:
      switch step {
      case .findingPlaces: services = [.appleMaps]
      case .checkingWeather: services = [.openMeteo]
      default: return nil
      }
    }
    failedSteps = [step]
  }

  mutating func add(_ other: SearchLimits) {
    services.formUnion(other.services)
    failedSteps.formUnion(other.failedSteps)
    hasBraveKey = hasBraveKey || other.hasBraveKey
    isOffline = isOffline || other.isOffline
  }

  /// The quiet line above the reply.
  func line(foundAnything: Bool) -> String {
    let start = foundAnything ? "Search was limited: " : "This reply isn’t based on a search: "
    if isOffline { return start + "this Mac isn’t connected to the internet." }
    // The sites together already cover each one.
    let named = services.contains(.searchSites) ? services.subtracting([.duckDuckGo, .googleNews, .wikipedia]) : services
    let names = Service.allCases.filter(named.contains)
    let isPlural = names.count > 1 || names == [.searchSites]
    return start + names.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
      + (isPlural ? " weren’t available. " : " wasn’t available. ") + advice
  }

  private var advice: String {
    if services.contains(.brave) { return "Try again later, or check your Brave key in Settings → Abilities." }
    let bravesReplace: Set<Service> = [.searchSites, .duckDuckGo, .googleNews]
    guard !hasBraveKey, !services.isDisjoint(with: bravesReplace) else { return "Try again later." }
    return "Try again later, or add a Brave key in Settings → Abilities."
  }

  /// What the model reads when its look-up failed. The question is in the chat, so there's no draft to
  /// have kept.
  static func toolResult(_ error: any Error, isLimited: Bool) -> String {
    let reason = error.localizedDescription.replacing(ReplyFailure.draftKept, with: "")
    return isLimited ? reason + " Nothing was looked up. Say so in your reply, and don’t present what you already know as found just now." : reason
  }
}

/// Told when a look-up gets nothing because a service isn't available.
typealias SearchLimitsSink = @Sendable (SearchLimits) async -> Void
