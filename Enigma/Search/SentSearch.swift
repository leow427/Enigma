import Foundation

/// One search a reply sent, as it left this Mac: the words that went, which can be ones Enigma rewrote
/// or added, and who got them. Shown under the reply until Enigma quits. Never saved or logged.
struct SentSearch: Hashable, Sendable {
  enum Service: Hashable, Sendable {
    /// DuckDuckGo, Wikipedia, Wikidata and Google News, as the permission card names them.
    case searchSites
    case brave, appleMaps, openMeteo
    /// ChatGPT's or Claude Code's own search, with a query it reported.
    case provider(CloudProviderID)

    var name: String {
      switch self {
      case .searchSites: ToolPermission.searchSitesService
      case .brave: "Brave"
      case .appleMaps: "Apple Maps"
      case .openMeteo: ToolPermission.weatherService
      case .provider(let provider): provider.shortName
      }
    }

    /// The step the activity line names it by.
    var step: AssistantActivity.Phase {
      switch self {
      case .searchSites, .brave, .provider: .searching
      case .appleMaps: .findingPlaces
      case .openMeteo: .checkingWeather
      }
    }
  }

  /// Nil when only the rough area went, as for the weather here.
  let text: String?
  let service: Service
  /// Whether the rough area went too.
  var hasArea = false

  /// The text on one line, with characters that draw nothing shown, as on the permission cards.
  private var line: String? { text.map(ToolPermissionRequest.oneLine) }

  /// "“ramen in Soho” · Apple Maps".
  var title: String {
    let sent = line.map { "“\($0)”" + (hasArea ? " and your rough area" : "") } ?? "Your rough area"
    return "\(sent) · \(service.name)"
  }

  /// What VoiceOver reads for the row.
  var spoken: String {
    guard let line else { return "Your rough area, sent to \(service.name)" }
    return "Searched for \(line), sent \(hasArea ? "with your rough area " : "")to \(service.name)"
  }
}

/// Told of each search as it goes.
typealias SentSearchSink = @Sendable (SentSearch) async -> Void

/// Says what a search is about to send, just before each request goes. One already stopped sends
/// nothing, so it says nothing.
struct ReportingSearchClient: SearchHTTPClient {
  let base: any SearchHTTPClient
  let report: @Sendable (URLRequest) async -> Void

  func send(_ request: URLRequest, maximumBytes: Int) async throws -> SearchHTTPResponse {
    try Task.checkCancellation()
    await report(request)
    return try await base.send(request, maximumBytes: maximumBytes)
  }

  /// For a lookup that sends the same text in each request.
  static func searchSites(_ base: any SearchHTTPClient, sending text: String, onSent: @escaping SentSearchSink) -> Self {
    Self(base: base) { _ in await onSent(SentSearch(text: text, service: .searchSites)) }
  }

  /// For a lookup that chooses its own words as it goes: the first of `names` in the address holds
  /// them, and a request without one asks for an item by its ID.
  static func reading(_ names: [String], in base: any SearchHTTPClient, service: SentSearch.Service,
                      onSent: @escaping SentSearchSink) -> Self {
    Self(base: base) { request in
      guard let text = value(of: names, in: request.url), !text.isEmpty else { return }
      await onSent(SentSearch(text: text, service: service))
    }
  }

  private static func value(of names: [String], in url: URL?) -> String? {
    let fields = (url?.query(percentEncoded: true) ?? "").split(separator: "&").map { $0.split(separator: "=", maxSplits: 1) }
    guard let field = fields.first(where: { $0.count == 2 && names.contains(String($0[0])) }) else { return nil }
    return field[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
  }
}
