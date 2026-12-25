import Foundation

struct BraveSearchClient: WebSearchProvider {
  static let maximumSources = 10
  /// Brave's LLM context endpoint returns no fewer tokens than this.
  static let minimumTokens = 1_024
  private let credentials: any WebSearchCredentialStore
  private let transport: any CloudNetworkTransport
  /// Read for each search, so a changed region counts at once.
  private let region: @Sendable () -> SearchRegion

  init(
    credentials: any WebSearchCredentialStore = KeychainSearchCredentialStore(),
    transport: any CloudNetworkTransport = BraveSearchClient.liveTransport,
    region: @autoclosure @escaping @Sendable () -> SearchRegion = .current()
  ) {
    self.credentials = credentials
    self.transport = transport
    self.region = region
  }

  // Search queries and credentials must not enter the shared disk cache or be
  // forwarded to a redirect destination through a custom authentication header.
  static let liveTransport: any CloudNetworkTransport = URLSessionCloudTransport(
    privateConfiguration: .ephemeral
  )

  /// The question, cut so that it and `suffix` stay within 50 words and 400 characters.
  static func query(from prompt: String, suffix: String = "") -> String {
    let ending = suffix.split(whereSeparator: \.isWhitespace).prefix(20)
    let end = String(ending.joined(separator: " ").prefix(200))
    let words = prompt.split(whereSeparator: \.isWhitespace).prefix(50 - ending.count).joined(separator: " ")
    guard !end.isEmpty else { return String(words.prefix(400)) }
    return words.prefix(399 - end.count) + " " + end
  }

  /// Brave's codes for how recent a page must be.
  static func freshness(_ recency: SearchRecency?) -> String? {
    switch recency {
    case .day: "pd"
    case .week: "pw"
    case .month: "pm"
    case .year: "py"
    case nil: nil
    }
  }

  /// The countries and languages the endpoint's reference lists (read 2026-12-22). Others are left out.
  private static let countries: Set<String> = [
    "AR", "AU", "AT", "BE", "BR", "CA", "CL", "DK", "FI", "FR", "DE", "GR", "HK", "IN", "ID", "IT", "JP", "KR", "MY",
    "MX", "NL", "NZ", "NO", "CN", "PL", "PT", "PH", "RU", "SA", "ZA", "ES", "SE", "CH", "TW", "TR", "GB", "US",
  ]
  private static let languages: Set<String> = [
    "ar", "eu", "bn", "bg", "ca", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "gl", "de", "el", "gu", "he", "hi",
    "hu", "is", "it", "ja", "kn", "ko", "lv", "lt", "ms", "ml", "mr", "nb", "pl", "pa", "ro", "ru", "sr", "sk", "sl",
    "es", "sv", "ta", "te", "th", "tr", "uk", "vi",
  ]

  static func country(_ region: SearchRegion) -> String? {
    let code = region.country.uppercased()
    return countries.contains(code) ? code : nil
  }

  static func language(_ region: SearchRegion) -> String? {
    switch region.language {
    case "zh": ["tw", "hk", "mo"].contains(region.country) ? "zh-hant" : "zh-hans"
    case "pt": region.country == "br" ? "pt-br" : "pt-pt"
    case "no", "nn": "nb"
    case let code: languages.contains(code) ? code : nil
    }
  }

  /// Brave reads location as a line appended to the query. It gets only the city, like the
  /// search sites: coordinates never go to a search provider (spec §7, D136).
  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] {
    try await search(request, onSent: { _ in })
  }

  func search(_ request: WebSearchRequest,
              onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    let results = try await search(request, onSent: { await onActivity(.sent($0)) })
    try Task.checkCancellation()
    await onActivity(.sourcesDiscovered(results.map(\.source)))
    return results
  }

  private func search(_ request: WebSearchRequest, onSent: @escaping SentSearchSink) async throws -> [WebSearchResult] {
    var query = request.query
    if request.coordinate != nil, let city = request.city?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
      query = Self.query(from: query, suffix: "Approximate current location: " + city)
    }
    guard let filter = request.dateFilter else {
      return try await search(query, maximumTokens: request.maximumTokens, onSent: onSent)
    }
    var recent: [WebSearchResult] = []
    do {
      recent = try await search(query, maximumTokens: request.maximumTokens, recency: filter, onSent: onSent)
      if recent.count >= WebSearchPolicy.fewestFilteredResults { return recent }
    } catch WebSearchError.noResults {}
    // Hardly anything that recent: older pages still beat no answer.
    let seen = Set(recent.map(\.source.url))
    do {
      return recent + (try await search(query, maximumTokens: request.maximumTokens, onSent: onSent)).filter { !seen.contains($0.source.url) }
    } catch where !recent.isEmpty && !(error is CancellationError) { return recent }
  }

  func search(_ query: String, maximumTokens: Int, recency: SearchRecency? = nil,
              onSent: @escaping SentSearchSink = { _ in }) async throws -> [WebSearchResult] {
    try Task.checkCancellation()
    guard let key = try credentials.apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !key.isEmpty else { throw WebSearchError.missingAPIKey }
    let query = Self.query(from: query)
    guard !query.isEmpty else { throw ChatContextError.missingCurrentPrompt }
    var request = URLRequest(url: URL(string: "https://api.search.brave.com/res/v1/llm/context")!)
    request.httpMethod = "POST"
    request.timeoutInterval = 30
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
    request.httpBody = try JSONEncoder().encode(Parameters(
      q: query, maximum_number_of_tokens: min(8_192, max(Self.minimumTokens, maximumTokens)),
      freshness: Self.freshness(recency), country: Self.country(region()), search_lang: Self.language(region())
    ))
    let response: CloudDataResponse
    await onSent(SentSearch(text: query, service: .brave))
    do {
      response = try await transport.data(for: request)
    } catch {
      if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError {
        throw CancellationError()
      }
      throw WebSearchError.unavailable
    }
    try Task.checkCancellation()
    switch response.statusCode {
    case 200..<300: break
    case 401, 403: throw WebSearchError.invalidAPIKey
    case 429: throw WebSearchError.rateLimited
    default: throw WebSearchError.requestFailed(response.statusCode)
    }
    // Do not show raw server error bodies: they can echo credentials or queries.
    guard let decoded = try? JSONDecoder().decode(Response.self, from: response.data) else {
      throw WebSearchError.invalidResponse
    }
    let entries = (decoded.grounding.generic ?? [])
      + (decoded.grounding.poi.map { [$0] } ?? []) + (decoded.grounding.map ?? [])
    var seen = Set<URL>()
    let results = entries.compactMap { entry -> WebSearchResult? in
      guard entry.url.utf8.count <= 2_048, let url = URL(string: entry.url),
            ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
            url.host != nil, url.user == nil, url.password == nil,
            !seen.contains(url) else { return nil }
      let snippets = (entry.snippets ?? []).map {
        $0.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
      }.filter { !$0.isEmpty }
      guard !snippets.isEmpty else { return nil }
      seen.insert(url)
      let title = entry.title ?? decoded.sources?[entry.url]?.title ?? url.host ?? entry.url
      return WebSearchResult(
        source: WebSearchSource(title: String(title.replacingOccurrences(of: "\0", with: "").prefix(160)), url: url),
        snippets: snippets
      )
    }
    guard !results.isEmpty else { throw WebSearchError.noResults }
    return Array(results.prefix(Self.maximumSources))
  }

  private struct Parameters: Encodable {
    let q: String
    let maximum_number_of_tokens: Int
    let freshness: String?
    let country: String?
    let search_lang: String?
    let count = 10
    let maximum_number_of_urls = BraveSearchClient.maximumSources
    let maximum_number_of_tokens_per_url = WebSearchLimits.tokensPerSource
    let context_threshold_mode = "balanced"
  }

  private struct Response: Decodable {
    let grounding: Grounding
    let sources: [String: Source]?
    struct Source: Decodable { let title: String? }
    struct Grounding: Decodable {
      let generic: [Entry]?
      let poi: Entry?
      let map: [Entry]?
    }
    struct Entry: Decodable {
      let url: String
      let title: String?
      let snippets: [String]?
    }
  }
}
