import Foundation

struct WikipediaArticle: Equatable, Sendable {
  let title: String
  let url: URL
  /// Plain text, capped at `WikipediaSearch.maximumCharacters`.
  let text: String
}

enum WikipediaOutcome: Equatable, Sendable { case article(WikipediaArticle), none, failed }

/// Wikipedia's official API (spec §2). Full-text search rather than ddgs's title lookup, which finds
/// nothing for question wording. One request gives the first hit's plain text; when that hit is a
/// disambiguation page, the next hits are tried one by one.
struct WikipediaSearch: Sendable {
  /// Hits searched per query.
  static let searchLimit = 3
  static let maximumCharacters = 30_000
  static let maximumBytes = 2_097_152

  /// Wikimedia's user-agent policy asks for a name, version and contact (spec §2).
  static var userAgent: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let numeric = version.flatMap { $0.allSatisfy { $0.isNumber || $0 == "." } && !$0.isEmpty ? $0 : nil }
    return "Enigma/\(numeric ?? "1.0") (https://github.com/leow427/Enigma)"
  }

  /// Large editions by article count, leaving out the mostly bot-generated ones (Cebuano, Waray,
  /// Egyptian Arabic, Chechen, Tatar, South Azerbaijani); decision D39.
  static let editions: Set<String> = [
    "en", "de", "fr", "sv", "nl", "ru", "es", "it", "pl", "zh", "ja", "uk", "vi", "ar", "pt",
    "fa", "ca", "id", "sr", "ko", "no", "fi", "tr", "hu", "cs", "he", "ro", "da", "eu", "hy",
  ]

  /// The first preferred language's base code if Wikipedia has a large edition for it, else `en`.
  static func language(for preferred: [String]) -> String {
    let code = preferred.first.map(PageChecks.baseLanguage) ?? "en"
    return editions.contains(code) ? code : "en"
  }

  /// The first hit and its text at once.
  static func topArticleRequest(for query: String, language: String) -> URLRequest {
    request(language: language, query: [
      ("action", "query"), ("generator", "search"), ("gsrsearch", query), ("gsrlimit", "1"),
    ] + article)
  }

  /// The text, and the mark a disambiguation page carries in every language.
  private static let article = [
    ("prop", "extracts|pageprops"), ("ppprop", "disambiguation"), ("explaintext", "1"), ("exsectionformat", "plain"),
    ("redirects", "1"), ("format", "json"),
  ]

  static func searchRequest(for query: String, language: String) -> URLRequest {
    request(language: language, query: [
      ("action", "query"), ("list", "search"), ("srsearch", query), ("srlimit", String(searchLimit)), ("format", "json"),
    ])
  }

  static func extractRequest(title: String, language: String) -> URLRequest {
    request(language: language, query: [("action", "query"), ("titles", title)] + article)
  }

  private static func request(language: String, query: [(String, String)]) -> URLRequest {
    request("https://\(language).wikipedia.org/w/api.php", query: query)
  }

  /// A Wikimedia API request, Wikidata's too.
  static func request(_ endpoint: String, query: [(String, String)]) -> URLRequest {
    var request = URLRequest(url: URL(string: endpoint + "?" + SearchFormEncoding.query(query))!)
    request.httpMethod = "GET"
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
  }

  func lookup(_ query: String, preferredLanguages: [String], using client: any SearchHTTPClient) async -> WikipediaOutcome {
    let language = Self.language(for: preferredLanguages)
    guard let top = await Self.json(Self.topArticleRequest(for: query, language: language), client: client) else { return .failed }
    // Without a hit the answer has no "query" at all.
    guard top["query"] != nil else { return top["batchcomplete"] == nil ? .failed : .none }
    guard let first = Self.page(top) else { return .failed }
    if let article = Self.article(first, language: language) { return .article(article) }

    guard let search = await Self.json(Self.searchRequest(for: query, language: language), client: client),
          let hits = (search["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return .failed }
    let titles = hits.prefix(Self.searchLimit).compactMap { $0["title"] as? String }
    for title in titles where title != first["title"] as? String {
      guard let page = await Self.json(Self.extractRequest(title: title, language: language), client: client)
        .flatMap(Self.page) else { return .failed }
      if let article = Self.article(page, language: language) { return .article(article) }
    }
    return .none
  }

  private static func page(_ json: [String: Any]) -> [String: Any]? {
    ((json["query"] as? [String: Any])?["pages"] as? [String: Any])?.values.compactMap { $0 as? [String: Any] }.first
  }

  /// Nil for a disambiguation page or one without text.
  private static func article(_ page: [String: Any], language: String) -> WikipediaArticle? {
    guard (page["pageprops"] as? [String: Any])?["disambiguation"] == nil,
          let title = page["title"] as? String, let text = page["extract"] as? String, !text.isEmpty,
          let url = articleURL(title: title, language: language) else { return nil }
    return WikipediaArticle(title: title, url: url, text: String(text.prefix(maximumCharacters)))
  }

  static func articleURL(title: String, language: String) -> URL? {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "?#%;")
    let path = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: allowed)
    return path.flatMap { URL(string: "https://\(language).wikipedia.org/wiki/\($0)") }
  }

  /// A Wikimedia API's answer, or nil when it isn't whole JSON.
  static func json(_ request: URLRequest, client: any SearchHTTPClient, maximumBytes: Int = maximumBytes) async -> [String: Any]? {
    // A cancelled search stops between requests (D124).
    guard !Task.isCancelled, let response = try? await client.send(request, maximumBytes: maximumBytes), response.statusCode == 200,
          !response.truncated else { return nil }
    return (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
  }
}
