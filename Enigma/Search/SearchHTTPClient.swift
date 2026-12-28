import Foundation

/// One HTTP response from a search site or result page, read up to a byte limit.
struct SearchHTTPResponse: Equatable, Sendable {
  let url: URL
  let statusCode: Int
  /// Header names lowercased.
  let headers: [String: String]
  let body: Data
  /// True when the body was cut at the byte limit.
  let truncated: Bool
  /// The server address the response came from; nil when unknown or reached through a proxy.
  var remoteAddress: String? = nil
}

protocol SearchHTTPClient: Sendable {
  /// Never follows redirects: a 3xx response comes back as is. Stops reading after maximumBytes.
  func send(_ request: URLRequest, maximumBytes: Int) async throws -> SearchHTTPResponse
}

/// Search's own URLSession: ephemeral, with no cookies, cache, stored credentials or redirects
/// (spec §2, "Store nothing").
final class URLSessionSearchHTTPClient: SearchHTTPClient {
  static let live = URLSessionSearchHTTPClient()

  private let session: URLSession
  /// The largest PDF it reads, in place of the byte limit; nil turns every PDF away, as search does.
  private let pdfBytes: Int?
  /// The settings the session runs with, for tests.
  var configuration: URLSessionConfiguration { session.configuration }

  init(configuration: URLSessionConfiguration = .ephemeral, pdfBytes: Int? = nil) {
    self.pdfBytes = pdfBytes
    let configuration = configuration.copy() as! URLSessionConfiguration
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCredentialStorage = nil
    // Callers set the real time limits; this only stops a stalled connection lingering.
    configuration.timeoutIntervalForRequest = 15
    session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
  }

  deinit { session.invalidateAndCancel() }

  /// The address a request's connection reached: the last transaction that reports one, or nil
  /// when that transaction went through a proxy, whose address says nothing about the site and is
  /// often loopback or private (D70). A plain-HTTP proxy reports `isProxyConnection == false`, but
  /// page reading is https only (ATS, D71), and an https proxy (CONNECT) does report it.
  static func reachedAddress(_ transactions: [(isProxy: Bool, address: String?)]) -> String? {
    guard let last = transactions.last(where: { $0.address != nil }) else { return nil }
    return last.isProxy ? nil : last.address
  }

  /// Text, JSON and XML, or no type at all. Nothing in search reads anything else.
  static func isReadable(_ contentType: String?) -> Bool {
    guard let type = contentType?.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased(),
          !type.isEmpty else { return true }
    return type.hasPrefix("text/") || type.contains("json") || type.contains("xml")
  }

  /// A PDF by its type, or by its name where a site calls every download just bytes.
  static func isPDF(_ contentType: String?, url: URL?) -> Bool {
    switch PageReader.mediaType(contentType) {
    case "application/pdf", "application/x-pdf": true
    case "application/octet-stream", "binary/octet-stream", "application/download": url?.pathExtension.lowercased() == "pdf"
    default: false
    }
  }

  func send(_ request: URLRequest, maximumBytes: Int) async throws -> SearchHTTPResponse {
    let transfer = Transfer(maximumBytes: maximumBytes, pdfBytes: pdfBytes)
    let task = session.dataTask(with: request)
    task.delegate = transfer
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        transfer.start(continuation)
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }
}

/// One request: refuses redirects like the session's own delegate, and stops at the headers when
/// the body won't be read (an error, a redirect, an image) and at the byte limit otherwise.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let pdfBytes: Int?
  // URLSession calls one at a time, on its delegate queue.
  private var maximumBytes: Int
  private var response: HTTPURLResponse?
  private var body = Data()
  private var truncated = false
  /// The rest was turned away here, so the cancellation that follows isn't an error.
  private var stopped = false
  private var address: String?

  private let lock = NSLock()
  private var continuation: CheckedContinuation<SearchHTTPResponse, any Error>?
  private var result: Result<SearchHTTPResponse, any Error>?

  init(maximumBytes: Int, pdfBytes: Int?) {
    self.maximumBytes = maximumBytes
    self.pdfBytes = pdfBytes
  }

  func start(_ continuation: CheckedContinuation<SearchHTTPResponse, any Error>) {
    let early = lock.withLock {
      if result == nil { self.continuation = continuation }
      return result
    }
    if let early { continuation.resume(with: early) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                  completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
    self.response = response as? HTTPURLResponse
    let type = self.response?.value(forHTTPHeaderField: "Content-Type")
    let isPDF = pdfBytes != nil && URLSessionSearchHTTPClient.isPDF(type, url: response.url)
    guard let http = self.response, (200..<300).contains(http.statusCode), isPDF || URLSessionSearchHTTPClient.isReadable(type) else {
      stopped = self.response != nil
      return completionHandler(.cancel)
    }
    if isPDF, let pdfBytes { maximumBytes = pdfBytes }
    body.reserveCapacity(min(max(Int(clamping: http.expectedContentLength), 0), maximumBytes))
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard !stopped else { return }
    let room = maximumBytes - body.count
    body.append(data.prefix(room))
    guard data.count > room else { return }
    truncated = true
    stopped = true
    dataTask.cancel()
  }

  /// Arrives before the task completes.
  func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
    address = URLSessionSearchHTTPClient.reachedAddress(
      metrics.transactionMetrics.map { (isProxy: $0.isProxyConnection, address: $0.remoteAddress) })
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
    let outcome: Result<SearchHTTPResponse, any Error>
    if let error, !stopped {
      outcome = .failure(error)
    } else if let response {
      var headers: [String: String] = [:]
      for (name, value) in response.allHeaderFields {
        if let name = name as? String { headers[name.lowercased()] = "\(value)" }
      }
      outcome = .success(SearchHTTPResponse(url: response.url ?? task.originalRequest?.url ?? URL(string: "about:blank")!,
                                            statusCode: response.statusCode, headers: headers, body: body,
                                            truncated: truncated, remoteAddress: address))
    } else {
      outcome = .failure(error ?? URLError(.badServerResponse))
    }
    let waiting = lock.withLock {
      result = outcome
      defer { continuation = nil }
      return continuation
    }
    waiting?.resume(with: outcome)
  }
}

/// Answers a redirect with the 3xx response itself. Search and the cloud transports share it.
final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest) async -> URLRequest? {
    nil
  }
}

/// Safari's request headers, so search sites see an ordinary browser (spec §2, "Look like Safari").
/// The fields are header set A, which the owner chose after CP0b's probe.
enum SafariHeaders {
  static let installedSafariVersion: String = {
    let info = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
    let version = info?["CFBundleShortVersionString"] as? String
    return version.flatMap { $0.isEmpty ? nil : $0 } ?? "26.0"
  }()

  static func userAgent(safariVersion: String) -> String {
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
      + "Version/\(safariVersion) Safari/605.1.15"
  }

  /// Each preferred tag, followed by its base language if that isn't listed yet. The first entry
  /// has no q-value; later ones step down by 0.1 from 0.9, never below 0.5.
  static func acceptLanguage(_ preferred: [String]) -> String {
    var tags: [String] = []
    for tag in preferred where !tag.isEmpty {
      if !tags.contains(tag) { tags.append(tag) }
      if let base = tag.split(separator: "-").first.map(String.init), base != tag, !tags.contains(base) {
        tags.append(base)
      }
    }
    if tags.isEmpty { tags = ["en-US", "en"] }
    return tags.enumerated().map { index, tag in
      guard index > 0 else { return tag }
      return "\(tag);q=0.\(max(5, 10 - index))"
    }.joined(separator: ",")
  }

  /// `acceptLanguage` of the Mac's preferred languages.
  static var preferredAcceptLanguage: String { acceptLanguage(Locale.preferredLanguages) }

  /// Headers for a top-level GET, as if typed into the address bar.
  static func standard(acceptLanguage: String) -> [String: String] {
    [
      "User-Agent": userAgent(safariVersion: installedSafariVersion),
      "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
      "Accept-Language": acceptLanguage,
      "Sec-Fetch-Dest": "document",
      "Sec-Fetch-Mode": "navigate",
      "Sec-Fetch-Site": "none",
      "Priority": "u=0, i",
    ]
  }

  /// Headers for a form POST sent from the site's own page: `same-origin`, with its origin.
  static func formPost(to url: URL, acceptLanguage: String) -> [String: String] {
    var headers = standard(acceptLanguage: acceptLanguage)
    let origin = "\(url.scheme ?? "https")://\(url.host() ?? "")"
    headers["Sec-Fetch-Site"] = "same-origin"
    headers["Origin"] = origin
    headers["Referer"] = origin + "/"
    return headers
  }
}
