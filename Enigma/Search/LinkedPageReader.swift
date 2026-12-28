import Foundation

/// A page or PDF at a link the person typed or pasted (F42), read for one question and then forgotten.
struct LinkedPage: Sendable {
  /// The person's link, not where it redirected to.
  let url: URL
  let title: String
  let site: String
  let published: Date?
  let passages: PagePassages
  /// What the model should know about how much of the page this is.
  let note: String?

  var source: WebSearchSource { WebSearchSource(title: title.isEmpty ? url.siteName : title, url: url, isLinkedPage: true) }

  /// The page as evidence for a model without tools.
  var result: WebSearchResult {
    WebSearchResult(source: source, snippets: [passages.text(bytes: .max).text], site: site, published: published, kind: .page,
                    passages: passages)
  }
}

/// Why a link couldn't be read. Never a guess at what the page says.
enum LinkedPageFailure: Error, Equatable, Sendable {
  case needsSignIn
  /// 401, 402, 403 and the like: the site wouldn't show it.
  case turnedAway(Int)
  /// A check that the visitor is a person.
  case checksVisitors
  /// It sends visitors on and on, or to a page without the text.
  case redirects
  case needsScripts
  case notAPage
  case missing(Int)
  case siteError(Int)
  case unreachable
  case insecure
  case localNetwork
  case notReadable
  case pdfTooLarge
  case pdfTooSlow
  /// File Mode's own words about the PDF.
  case pdf(String)

  /// It follows "Couldn't read acme.com:".
  var reason: String {
    switch self {
    case .needsSignIn: "it asks people to sign in or subscribe"
    case .turnedAway(let status): "the site turned Enigma away (\(status)), as sites do with people who aren't signed in and with apps"
    case .checksVisitors: "the site checks that its visitors are people before it shows the page"
    case .redirects: "it keeps sending visitors on, as pages do that need a sign-in or cookies"
    case .needsScripts: "almost nothing is on it until its scripts run, and Enigma doesn't run them"
    case .notAPage: "it isn't a web page or a PDF"
    case .missing(let status): "there's no page at that address (\(status))"
    case .siteError(429): "the site is limiting visitors right now (429)"
    case .siteError(let status): "the site answered with an error (\(status))"
    case .unreachable: "the site couldn't be reached"
    case .insecure: "it's only there over http, which isn't secure"
    case .localNetwork: "it's on this Mac or its own network, and Enigma opens only public pages"
    case .notReadable: "its text couldn't be made out"
    case .pdfTooLarge: "the PDF is over 20 MB"
    case .pdfTooSlow: "the PDF takes too long to read"
    case .pdf(let message): message.prefix(1).lowercased() + message.dropFirst().trimmingSuffix(".")
    }
  }

  /// The line above the reply.
  func line(for url: URL) -> String {
    "Couldn't read \(url.siteName): \(reason). Paste its text here, or open it and type /screen."
  }

  /// What the model gets in the page's place.
  func result(for url: URL) -> String {
    "Couldn't read \(url.absoluteString): \(reason). Tell the user so, and don't answer as if you had read it. They can paste its text here, or open it and type /screen."
  }
}

/// Reads a link the person typed or pasted (F42): the page's text as search reads a result, or a PDF's
/// within File Mode's limits. It never signs in, runs the page's scripts, or reaches this Mac's own
/// network, and nothing about the page is saved or logged.
struct LinkedPageReader: Sendable {
  private let client: PageReader
  private let extractor: any ArticleExtracting
  /// Redirects, the download and picking out the text, together.
  private let limit: Duration
  /// PDFKit can't be stopped, and a PDF can be made to keep it busy. It then goes on in the background.
  private let pdfLimit: Duration
  private let pdfPages: @Sendable (Data) throws -> (title: String?, pages: [String])

  /// `pdfPages` is there for tests.
  init(client: any SearchHTTPClient, networkGuard: NetworkGuard, extractor: any ArticleExtracting, limit: Duration = .seconds(60),
       pdfLimit: Duration = .seconds(30), pdfPages: @escaping @Sendable (Data) throws -> (title: String?, pages: [String]) = PDFText.pages) {
    // The blocked sites are for search: this one the person chose.
    self.client = PageReader(client: client, networkGuard: networkGuard, isBlocked: { _ in false })
    self.extractor = extractor
    self.limit = limit
    self.pdfLimit = pdfLimit
    self.pdfPages = pdfPages
  }

  /// Offline in the test host, so no test reaches a page by accident.
  @MainActor static func live(offline: Bool = TestHost.isActive) -> LinkedPageReader {
    LinkedPageReader(client: offline ? OfflineSearchHTTPClient() : URLSessionSearchHTTPClient(pdfBytes: WorkspaceAccess.pdfLimit),
                     networkGuard: NetworkGuard(isProxied: NetworkGuard.usesSystemProxy),
                     // A person waits for this one page, so it gets longer than each of a search's.
                     extractor: ArticleExtractor(timeout: .seconds(8)))
  }

  /// Throws a `LinkedPageFailure`, or a `CancellationError` when the request was stopped.
  func read(_ url: URL, for question: LinkQuestion) async throws -> LinkedPage {
    let opened = try await LookupTimeLimit.run(limit, timeoutError: LinkedPageFailure.unreachable) {
      try await page(at: url, for: question)
    }
    try Task.checkCancellation()
    return opened
  }

  private func page(at url: URL, for question: LinkQuestion) async throws -> LinkedPage {
    let response: SearchHTTPResponse, finalURL: URL
    switch await client.read(url) {
    case .success(let answer): (response, finalURL) = answer
    case .failure(let failure):
      try Task.checkCancellation()
      throw Self.failure(failure)
    }
    try Task.checkCancellation()
    let type = response.headers["content-type"]
    if URLSessionSearchHTTPClient.isPDF(type, url: finalURL) || response.body.starts(with: Data("%PDF-".utf8)) {
      guard !response.truncated else { throw LinkedPageFailure.pdfTooLarge }
      return try await pdf(response.body, at: url, for: question)
    }
    let isSentToSignIn = Self.isSignIn(finalURL) && PastedLinks.key(finalURL) != PastedLinks.key(url)
    if isSentToSignIn, Self.namesAWayBack(finalURL) { throw LinkedPageFailure.needsSignIn }
    guard let page = Self.decoded(response, finalURL: finalURL, client: client) else { throw LinkedPageFailure.notAPage }
    guard page.format == .html else {
      // Code, a table of values or a list keeps its lines.
      let text = VisibleText.drawn(page.content.replacingOccurrences(of: "\r\n", with: "\n")).trimmingCharacters(in: .newlines)
      let blocks = PassageRanker.paragraphBlocks(text)
      guard !blocks.isEmpty else { throw LinkedPageFailure.notReadable }
      return LinkedPage(url: url, title: finalURL.lastPathComponent == "/" ? "" : finalURL.lastPathComponent, site: url.siteName, published: nil,
                        passages: PagePassages(blocks: blocks, question: question, endsEarly: response.truncated, original: text), note: nil)
    }
    let article: ExtractedArticle
    do { article = try await extractor.extract(html: page.content, url: finalURL) } catch {
      try Task.checkCancellation()
      throw LinkedPageFailure.notReadable
    }
    let hasWall = PageChecks.hasPhrase(of: Self.signInPhrases, article)
    // A page about signing in has plenty of text, and nothing to fill in.
    if isSentToSignIn, article.wordCount < Self.fewWords || Self.hasPasswordField(page.content) { throw LinkedPageFailure.needsSignIn }
    if article.wordCount < PageChecks.wallWordLimit, hasWall { throw LinkedPageFailure.needsSignIn }
    if article.wordCount < Self.fewWords {
      if PageChecks.hasPhrase(of: Self.scriptPhrases, article) { throw LinkedPageFailure.needsScripts }
      if PageChecks.hasPhrase(of: Self.checkPhrases, article) { throw LinkedPageFailure.checksVisitors }
      if Self.hasPasswordField(page.content) { throw LinkedPageFailure.needsSignIn }
      if article.wordCount < Self.nextToNothing { throw LinkedPageFailure.needsScripts }
    }
    let characters = article.blocks.reduce(0) { $0 + $1.text.count }
    let note = hasWall ? "This may be only the start of the page: it asks people to sign in or subscribe for the rest."
      : article.wordCount < Self.fewWords ? "The page gave very little text. Parts that need its scripts or a sign-in would be missing, so say so if the answer isn't here." : nil
    return LinkedPage(url: url, title: article.title, site: article.siteName ?? url.siteName, published: article.published,
                      passages: PagePassages(blocks: article.blocks, question: question,
                                             endsEarly: response.truncated || characters >= Self.maximumCharacters), note: note)
  }

  // MARK: What came back

  /// Fewer words than this isn't a page anyone meant to share.
  private static let nextToNothing = 12
  private static let fewWords = 120
  /// `EnigmaExtract.js` stops here.
  private static let maximumCharacters = 200_000
  private static let scriptPhrases = ["enable javascript", "javascript is disabled", "javascript is required", "requires javascript",
                                      "turn on javascript"]
  private static let checkPhrases = ["verify you are human", "verify you are a human", "are you a robot", "checking your browser",
                                     "unusual traffic", "complete the security check", "access denied", "please enable cookies"]
  /// The rest of what search calls a wall.
  private static let signInPhrases = PageChecks.wallPhrases.filter { !(scriptPhrases + checkPhrases).contains($0) }

  private static func failure(_ failure: PageReadFailure) -> LinkedPageFailure {
    switch failure {
    case .refused: .localNetwork
    case .unreachable: .unreachable
    case .insecure: .insecure
    case .tooManyRedirects: .redirects
    case .status(401), .status(402), .status(407): .needsSignIn
    case .status(let status) where [403, 406, 451, 999].contains(status): .turnedAway(status)
    case .status(let status) where status == 404 || status == 410: .missing(status)
    case .status(let status): .siteError(status)
    }
  }

  /// `?next=/report`, as a sign-in page has for afterwards.
  private static func namesAWayBack(_ url: URL) -> Bool {
    URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?
      .contains { $0.value?.hasPrefix("/") == true || $0.value?.lowercased().hasPrefix("http") == true } == true
  }

  /// Where a site sends a visitor who isn't signed in, or a page about that.
  private static func isSignIn(_ url: URL) -> Bool {
    let host = url.host(percentEncoded: false)?.lowercased() ?? ""
    return ["login.", "signin.", "auth.", "accounts.", "sso."].contains(where: host.hasPrefix)
      || url.path(percentEncoded: false).range(of: #"(?i)(?:^|[/._-])(?:log-?in|sign-?in|sign_in|servicelogin|sso|oauth2?|authwall|authorize|paywall)(?:$|[/._-])"#,
                                               options: .regularExpression) != nil
  }

  private static func hasPasswordField(_ html: String) -> Bool {
    html.range(of: #"(?i)<input\b[^<>]*\btype\s*=\s*["']?password"#, options: .regularExpression) != nil
  }

  /// A page, or anything else that's text: Markdown, JSON, a table of values.
  private static func decoded(_ response: SearchHTTPResponse, finalURL: URL, client: PageReader) -> FetchedPage? {
    switch client.page(from: response, finalURL: finalURL) {
    case .page(let page): return page
    case .skipped:
      let type = response.headers["content-type"]
      guard type != nil, URLSessionSearchHTTPClient.isReadable(type), let text = PageReader.decode(response.body, contentType: type) else { return nil }
      return FetchedPage(finalURL: finalURL, format: .text, content: text)
    case .failed, .refused: return nil
    }
  }

  private func pdf(_ data: Data, at url: URL, for question: LinkQuestion) async throws -> LinkedPage {
    let title: String?, pages: [String]
    do {
      (title, pages) = try await LookupTimeLimit.run(pdfLimit, timeoutError: LinkedPageFailure.pdfTooSlow) { [pdfPages] in
        try await OneAnswer.of { try pdfPages(data) }
      }
    } catch {
      try Task.checkCancellation()
      throw error as? LinkedPageFailure ?? .pdf(error.localizedDescription)
    }
    var blocks: [ArticleBlock] = []
    for (index, page) in pages.enumerated() {
      let text = PassageRanker.paragraphBlocks(page)
      guard !text.isEmpty else { continue }
      if pages.count > 1 { blocks.append(ArticleBlock(kind: .heading, text: "Page \(index + 1)")) }
      blocks += text
    }
    let empty = pages.count(where: { $0.allSatisfy(\.isWhitespace) })
    let named = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return LinkedPage(url: url, title: named.isEmpty ? url.lastPathComponent : named, site: url.siteName, published: nil,
                      passages: PagePassages(blocks: blocks, question: question),
                      note: empty == 0 ? nil : "\(empty) of the PDF's \(pages.count) pages have no text to read, so they're probably pictures.")
  }
}

extension URL {
  /// `acme.com`, for a line that names a page's site.
  var siteName: String { WebSearchSource(title: "", url: self).siteName }
}

private extension StringProtocol {
  func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : String(self) }
}
