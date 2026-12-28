import Darwin
import Foundation

/// Turns a host name into numeric IPv4 or IPv6 address strings.
protocol HostResolver: Sendable {
  func addresses(for host: String) async throws -> [String]
}

/// The system resolver (`getaddrinfo`), run on a global queue so a slow lookup never blocks the
/// main actor or Swift's cooperative pool.
struct SystemHostResolver: HostResolver {
  struct LookupFailed: Error { let code: Int32 }

  private let lookUp: @Sendable (String) throws -> [String]

  /// `lookUp` is a blocking lookup, for tests; the default is `getaddrinfo`.
  init(lookUp: @escaping @Sendable (String) throws -> [String] = SystemHostResolver.getAddresses) {
    self.lookUp = lookUp
  }

  func addresses(for host: String) async throws -> [String] {
    try await OneAnswer.of { [lookUp] in try lookUp(host) }
  }

  static func getAddresses(_ host: String) throws -> [String] {
    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    var list: UnsafeMutablePointer<addrinfo>?
    let status = getaddrinfo(host, nil, &hints, &list)
    guard status == 0, let first = list else { throw LookupFailed(code: status) }
    defer { freeaddrinfo(first) }
    var addresses: [String] = []
    for entry in sequence(first: first, next: { $0.pointee.ai_next }) {
      guard let socketAddress = entry.pointee.ai_addr else { continue }
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let result = getnameinfo(socketAddress, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                               nil, 0, NI_NUMERICHOST)
      guard result == 0 else { continue }
      var address = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
      // A scoped IPv6 address ("fe80::1%en0") is judged without its zone.
      if let percent = address.firstIndex(of: "%") { address = String(address[..<percent]) }
      if !addresses.contains(address) { addresses.append(address) }
    }
    return addresses
  }
}

/// Keeps page reading off the local network (spec §4): no local names, and no private, loopback,
/// link-local, CGNAT, multicast or unspecified address, whether written in the link or among the
/// host's DNS answers. It runs before every request, including each redirect; the small window
/// between this lookup and URLSession's own is accepted (spec §4).
struct NetworkGuard: Sendable {
  private let resolver: any HostResolver
  private let isProxied: @Sendable (URL) -> Bool

  /// `isProxied` says whether a link would go through a proxy, which then looks its name up.
  init(resolver: any HostResolver = SystemHostResolver(), isProxied: @escaping @Sendable (URL) -> Bool = { _ in false }) {
    self.resolver = resolver
    self.isProxied = isProxied
  }

  /// True when macOS sends `url` through an HTTP or HTTPS proxy set in System Settings. An
  /// automatic (PAC) configuration doesn't count: it may say to connect directly.
  static func usesSystemProxy(_ url: URL) -> Bool {
    guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
          let proxies = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]],
          let type = proxies.first?[kCFProxyTypeKey as String] as? String else { return false }
    return type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String
  }

  /// Name endings that exist only on local networks or never on the public web. D64 added the
  /// last six to the brief's four.
  static let refusedSuffixes = ["local", "lan", "internal", "home.arpa", "localhost", "localdomain", "home", "corp",
                                "intranet", "onion"]

  /// Refuses `localhost`, single-label names and the local-only endings. `check(_:)` judges IP
  /// literals by their address.
  static func isAllowedName(_ host: String) -> Bool {
    var name = host.lowercased()
    while name.hasSuffix(".") { name.removeLast() }
    guard !name.isEmpty, name != "localhost", name.contains(".") else { return false }
    return !refusedSuffixes.contains { name.hasSuffix("." + $0) }
  }

  /// True only for a well-formed numeric address outside every refused range.
  static func isPublicAddress(_ address: String) -> Bool {
    if let v4 = ipv4Bytes(address) { return isPublicIPv4(v4) }
    if let v6 = ipv6Bytes(address) { return isPublicIPv6(v6) }
    return false
  }

  /// `.unresolved` is a lookup that failed, came back empty or was cancelled: not a refusal, so the
  /// result's snippet stays usable (D69).
  enum Verdict: Equatable, Sendable { case allowed, refused, unresolved }

  /// The name rule, then a literal address, then every address the host resolves to.
  func check(_ url: URL) async -> Verdict {
    guard var host = url.host(percentEncoded: false), !host.isEmpty else { return .refused }
    if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
    if Self.ipv4Bytes(host) != nil || Self.ipv6Bytes(host) != nil {
      return Self.isPublicAddress(host) ? .allowed : .refused
    }
    guard Self.isAllowedName(host) else { return .refused }
    guard let addresses = try? await resolver.addresses(for: host), !addresses.isEmpty, !Task.isCancelled else {
      // Behind a proxy that looks names up itself, a Mac may not be able to.
      return !Task.isCancelled && isProxied(url) ? .allowed : .unresolved
    }
    return addresses.allSatisfy(Self.isPublicAddress) ? .allowed : .refused
  }

  /// Like `isPublicAddress`, for an address as the network reports it: an IPv6 zone
  /// (`fe80::1%en0`) or brackets are ignored.
  static func isPublicRemoteAddress(_ address: String) -> Bool {
    var text = address
    if text.hasPrefix("["), let close = text.firstIndex(of: "]") { text = String(text[text.index(after: text.startIndex)..<close]) }
    if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
    return isPublicAddress(text)
  }

  // MARK: Address ranges

  private static func ipv4Bytes(_ text: String) -> [UInt8]? {
    var address = in_addr()
    guard !text.isEmpty, inet_pton(AF_INET, text, &address) == 1 else { return nil }
    return withUnsafeBytes(of: address.s_addr) { Array($0) }
  }

  private static func ipv6Bytes(_ text: String) -> [UInt8]? {
    var address = in6_addr()
    guard text.contains(":"), inet_pton(AF_INET6, text, &address) == 1 else { return nil }
    return withUnsafeBytes(of: address) { Array($0) }
  }

  private static func isPublicIPv4(_ b: [UInt8]) -> Bool {
    switch (b[0], b[1]) {
    case (0, _), (10, _), (127, _): return false   // this network, private, loopback
    case (100, 64...127): return false              // carrier-grade NAT
    case (169, 254): return false                   // link-local
    case (172, 16...31): return false               // private
    case (192, 168): return false                   // private
    case (192, 0) where b[2] == 0 || b[2] == 2: return false      // protocol assignments, documentation
    case (192, 88) where b[2] == 99: return false                 // old 6to4 relays
    case (198, 51) where b[2] == 100: return false                // documentation
    case (203, 0) where b[2] == 113: return false                 // documentation
    case (224..., _): return false                  // multicast, reserved, broadcast
    // 198.18.0.0/15 stays allowed: some VPNs answer lookups with it.
    default: return true
    }
  }

  private static func isPublicIPv6(_ b: [UInt8]) -> Bool {
    if b[0..<12].allSatisfy({ $0 == 0 }) {
      // ::, ::1, and the deprecated IPv4-compatible ::a.b.c.d (D64).
      if b[12..<15].allSatisfy({ $0 == 0 }) && b[15] <= 1 { return false }
      return isPublicIPv4(Array(b[12..<16]))
    }
    // IPv4-mapped ::ffff:a.b.c.d.
    if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF { return isPublicIPv4(Array(b[12..<16])) }
    // NAT64 64:ff9b::a.b.c.d (D64).
    if b[0] == 0x00, b[1] == 0x64, b[2] == 0xFF, b[3] == 0x9B, b[4..<12].allSatisfy({ $0 == 0 }) {
      return isPublicIPv4(Array(b[12..<16]))
    }
    if b[0] == 0x20, b[1] == 0x02 { return isPublicIPv4(Array(b[2..<6])) }           // 2002::/16, 6to4
    // The internet routes only 2000::/3. Everything else is this Mac's, its network's or set aside:
    // loopback, link-local, unique local, multicast, local NAT64 and the ranges not given out yet.
    guard (b[0] & 0xE0) == 0x20 else { return false }
    if b[0] == 0x20, b[1] == 0x01, b[2] < 0x02 { return false }                      // 2001::/23, Teredo and other protocols
    if b[0] == 0x20, b[1] == 0x01, b[2] == 0x0D, b[3] == 0xB8 { return false }       // 2001:db8::/32, documentation
    if b[0] == 0x3F, b[1] == 0xFF, b[2] < 0x10 { return false }                      // 3fff::/20, documentation
    // ISATAP carries its IPv4 address last.
    if b[8] & 0xFD == 0, b[9] == 0, b[10] == 0x5E, b[11] == 0xFE { return isPublicIPv4(Array(b[12..<16])) }
    return true
  }
}

/// A downloaded result page, decoded to text.
struct FetchedPage: Equatable, Sendable {
  enum Format: Equatable, Sendable { case html, text }
  let finalURL: URL
  let format: Format
  let content: String
}

enum PageFetchOutcome: Equatable, Sendable {
  case page(FetchedPage)
  /// Not HTML or plain text (a PDF, an image): the result's snippet stays usable.
  case skipped
  /// A network or HTTP error, too many redirects, or cancellation: the snippet stays usable.
  case failed
  /// The local-network guard, the blocklist or a non-http(s) link refused a hop: use neither the
  /// page nor its snippet (D64).
  case refused
}

/// Why a page never arrived, for the reader of a link the person pasted (F42), who is told.
enum PageReadFailure: Error, Equatable, Sendable {
  /// The local-network guard, the blocklist or a link that isn't a plain web one refused a hop.
  case refused
  /// The name has no address, nothing answered, or the connection broke.
  case unreachable
  /// A redirect to plain http.
  case insecure
  case tooManyRedirects
  /// An answer other than a page, such as 404.
  case status(Int)
}

/// Downloads one result page as Safari would, one GET per hop, never reaching the local network
/// or a blocked site (spec §4). Nothing is cached, stored or logged.
struct PageReader: Sendable {
  /// The most of an article page that's read (spec §4: 3 MB).
  static let maximumBytes = 3_145_728
  static let maximumRedirects = 5
  /// How far into a page a `<meta charset>` or `http-equiv` declaration counts.
  static let charsetScanBytes = 2_048

  private let client: any SearchHTTPClient
  private let networkGuard: NetworkGuard
  private let isBlocked: @Sendable (URL) -> Bool
  private let acceptLanguage: String

  init(client: any SearchHTTPClient, networkGuard: NetworkGuard, isBlocked: @escaping @Sendable (URL) -> Bool,
       acceptLanguage: String = SafariHeaders.preferredAcceptLanguage) {
    self.client = client
    self.networkGuard = networkGuard
    self.isBlocked = isBlocked
    self.acceptLanguage = acceptLanguage
  }

  func fetch(_ url: URL) async -> PageFetchOutcome {
    switch await read(url) {
    case .success(let (response, finalURL)): page(from: response, finalURL: finalURL)
    case .failure(.refused): .refused
    case .failure: .failed
    }
  }

  /// The answer at `url`, whatever its type, and the address it came from after any redirects.
  ///
  /// Pages are read over https only: App Transport Security blocks plain http, and Enigma doesn't
  /// loosen it (D71). An `http` link is read as `https`, once.
  func read(_ url: URL) async -> Result<(response: SearchHTTPResponse, finalURL: URL), PageReadFailure> {
    guard url.scheme?.lowercased() == "http",
          var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return await follow(url)
    }
    components.scheme = "https"
    if components.port == 80 { components.port = nil }
    guard let secure = components.url else { return .failure(.unreachable) }
    return await follow(secure)
  }

  private func follow(_ start: URL) async -> Result<(response: SearchHTTPResponse, finalURL: URL), PageReadFailure> {
    var current = start
    var redirects = 0
    while true {
      switch await permission(for: current) {
      case .allowed: break
      case .refused: return .failure(.refused)
      case .unresolved: return .failure(.unreachable)
      }
      // A hop to plain http (a redirect) passes the checks above first, so a blocked or local
      // target is still refused; otherwise ATS would block it, so it's a failure (D71).
      if current.scheme?.lowercased() != "https" { return .failure(.insecure) }
      let response: SearchHTTPResponse
      do {
        response = try await client.send(request(for: current), maximumBytes: Self.maximumBytes)
      } catch {
        return .failure(.unreachable)
      }
      // The address the connection really reached, which closes most of the window between the
      // guard's lookup and URLSession's own (DNS rebinding, D69). Unknown (a proxy) is kept.
      if let remote = response.remoteAddress, !NetworkGuard.isPublicRemoteAddress(remote) { return .failure(.refused) }
      switch response.statusCode {
      case 301, 302, 303, 307, 308:
        guard let location = response.headers["location"], !location.isEmpty,
              let next = URL(string: location, relativeTo: current)?.absoluteURL else { return .failure(.status(response.statusCode)) }
        redirects += 1
        guard redirects <= Self.maximumRedirects else { return .failure(.tooManyRedirects) }
        current = next
      case 200...299 where response.statusCode != 204 && response.statusCode != 205:
        return .success((response, current))
      default:
        return .failure(.status(response.statusCode))
      }
    }
  }

  /// http(s) only, no credentials, not blocked, and through the local-network guard.
  private func permission(for url: URL) async -> NetworkGuard.Verdict {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
          url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil,
          !isBlocked(url) else { return .refused }
    let verdict = await networkGuard.check(url)
    return Task.isCancelled ? .unresolved : verdict
  }

  private func request(for url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.httpShouldHandleCookies = false
    request.cachePolicy = .reloadIgnoringLocalCacheData
    for (name, value) in SafariHeaders.standard(acceptLanguage: acceptLanguage) {
      request.setValue(value, forHTTPHeaderField: name)
    }
    return request
  }

  func page(from response: SearchHTTPResponse, finalURL: URL) -> PageFetchOutcome {
    let contentType = response.headers["content-type"]
    let format: FetchedPage.Format
    switch Self.mediaType(contentType) {
    case "text/html", "application/xhtml+xml": format = .html
    case "text/plain": format = .text
    case nil where Self.looksLikeHTML(response.body): format = .html
    default: return .skipped
    }
    guard let content = Self.decode(response.body, contentType: contentType) else { return .failed }
    return .page(FetchedPage(finalURL: finalURL, format: format, content: content))
  }

  static func mediaType(_ contentType: String?) -> String? {
    guard let type = contentType?.split(separator: ";", maxSplits: 1).first?
      .trimmingCharacters(in: .whitespaces).lowercased(), !type.isEmpty else { return nil }
    return type
  }

  /// A response with no `Content-Type` counts as HTML only when it opens like HTML (D65).
  private static func looksLikeHTML(_ body: Data) -> Bool {
    let start = String(decoding: body.prefix(512), as: UTF8.self).lowercased()
    return start.contains("<!doctype html") || start.contains("<html")
  }

  // MARK: Decoding

  /// A byte-order mark, then the HTTP header's charset, then a `<meta charset>` or `http-equiv`
  /// declaration in the first 2,048 bytes, then UTF-8, then Windows-1252 (spec §4, D65).
  static func decode(_ body: Data, contentType: String?) -> String? {
    // A byte-order mark settles the encoding; bad bytes become replacement characters (D71).
    if body.starts(with: [0xEF, 0xBB, 0xBF]) {
      let rest = body.dropFirst(3)
      return decodeUTF8(rest) ?? String(decoding: rest, as: UTF8.self)
    }
    if body.starts(with: [0xFF, 0xFE]) { return decodeUTF16(body.dropFirst(2), littleEndian: true) }
    if body.starts(with: [0xFE, 0xFF]) { return decodeUTF16(body.dropFirst(2), littleEndian: false) }
    let declared = [contentType.flatMap(headerCharset), metaCharset(in: body)]
    for name in declared.compactMap({ $0 }) {
      guard let encoding = encoding(named: name) else { continue }
      if encoding == .utf8 {
        if let text = mostlyUTF8(body) { return text }
      } else if let text = nonASCIIUTF8(body) ?? String(data: body, encoding: encoding) ?? lenient(body, encoding: encoding) {
        return text
      }
    }
    if let text = mostlyUTF8(body) { return text }
    return String(data: body, encoding: .windowsCP1252) ?? String(data: body, encoding: .isoLatin1)
  }

  /// Strict UTF-8 if it decodes; otherwise UTF-8 with replacement characters, as long as at most
  /// half the non-ASCII bytes are invalid, so one stray byte doesn't garble a whole page (D69).
  private static func mostlyUTF8(_ body: Data) -> String? {
    if let text = decodeUTF8(body) { return text }
    let nonASCII = body.reduce(0) { $0 + ($1 >= 0x80 ? 1 : 0) }
    let text = String(decoding: body, as: UTF8.self)
    let replaced = text.unicodeScalars.reduce(0) { $0 + ($1 == "\u{FFFD}" ? 1 : 0) }
    return replaced * 2 <= nonASCII ? text : nil
  }

  /// UTF-8 that a page labelled as something else: text in another encoding almost never reads as
  /// strict UTF-8, while the East Asian encodings take most UTF-8 bytes as their own characters.
  private static func nonASCIIUTF8(_ body: Data) -> String? {
    guard let text = decodeUTF8(body), text.utf8.contains(where: { $0 >= 0x80 }) else { return nil }
    return text
  }

  /// Decodes around bytes `encoding` doesn't have, such as one stray byte or a character cut off by
  /// the byte limit.
  private static func lenient(_ body: Data, encoding: String.Encoding) -> String? {
    var converted: NSString?
    var lossy: ObjCBool = false
    let used = NSString.stringEncoding(for: body, encodingOptions: [
      .suggestedEncodingsKey: [NSNumber(value: encoding.rawValue)], .useOnlySuggestedEncodingsKey: true, .allowLossyKey: true,
    ], convertedString: &converted, usedLossyConversion: &lossy)
    return used == encoding.rawValue ? converted as String? : nil
  }

  /// UTF-16 with replacement characters, dropping a cut tail: an odd last byte, or the first half
  /// of a surrogate pair.
  private static func decodeUTF16(_ body: Data, littleEndian: Bool) -> String {
    let bytes = Array(body.prefix(body.count & ~1))
    var units = stride(from: 0, to: bytes.count, by: 2).map { index in
      littleEndian ? UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
                   : UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
    }
    if let last = units.last, (0xD800...0xDBFF).contains(last) { units.removeLast() }
    return String(decoding: units, as: UTF16.self)
  }

  /// Strict UTF-8, forgiving only a multi-byte character cut off at the end by the byte limit.
  private static func decodeUTF8(_ body: Data) -> String? {
    for cut in 0...3 where body.count >= cut {
      let kept = body.dropLast(cut)
      if let text = String(data: kept, encoding: .utf8) { return text }
      guard let last = kept.last, last & 0x80 != 0 else { return nil }
    }
    return nil
  }

  private static func headerCharset(_ contentType: String) -> String? {
    for parameter in contentType.split(separator: ";").dropFirst() {
      let parts = parameter.split(separator: "=", maxSplits: 1)
      guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "charset" else { continue }
      let value = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
      return value.isEmpty ? nil : value
    }
    return nil
  }

  /// The charset named by `<meta charset=…>` or `<meta http-equiv="Content-Type" content="…; charset=…">`
  /// in the first 2,048 bytes: a byte scan for the declaration, not an HTML parse.
  private static func metaCharset(in body: Data) -> String? {
    let head = String(decoding: body.prefix(charsetScanBytes).map { $0 < 0x80 ? $0 : 0x20 }, as: UTF8.self).lowercased()
    var searchStart = head.startIndex
    while let meta = head.range(of: "<meta", range: searchStart..<head.endIndex) {
      let tagEnd = head[meta.upperBound...].firstIndex(of: ">") ?? head.endIndex
      let tag = head[meta.upperBound..<tagEnd]
      if let charset = tag.range(of: "charset") {
        let value = tag[charset.upperBound...]
          .drop { $0 == " " || $0 == "=" || $0 == "\"" || $0 == "'" }
          .prefix { $0.isLetter || $0.isNumber || "-_:.".contains($0) }
        if !value.isEmpty { return String(value) }
      }
      searchStart = tagEnd
    }
    return nil
  }

  private static func encoding(named name: String) -> String.Encoding? {
    let lowered = name.lowercased()
    // As browsers do (WHATWG), ISO-8859-1 and ASCII labels decode as Windows-1252.
    if ["iso-8859-1", "iso8859-1", "latin1", "us-ascii", "ascii"].contains(lowered) { return .windowsCP1252 }
    // And the older East Asian labels decode as the larger sets that contain them.
    let supersets: [String: CFStringEncodings] = [
      "shift_jis": .dosJapanese, "shift-jis": .dosJapanese, "sjis": .dosJapanese, "x-sjis": .dosJapanese,
      "euc-kr": .dosKorean, "ks_c_5601-1987": .dosKorean, "ksc5601": .dosKorean, "korean": .dosKorean,
      "gb2312": .GB_18030_2000, "gbk": .GB_18030_2000, "x-gbk": .GB_18030_2000, "gb_2312-80": .GB_18030_2000,
      "big5": .big5_HKSCS_1999, "big5-hkscs": .big5_HKSCS_1999, "x-x-big5": .big5_HKSCS_1999,
    ]
    let cfEncoding = supersets[lowered].map { CFStringEncoding($0.rawValue) }
      ?? CFStringConvertIANACharSetNameToEncoding(lowered as CFString)
    guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
    return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
  }
}

/// Resumes a continuation once, from whichever comes first: the answer, or a cancellation.
final class OneAnswer<Value: Sendable>: @unchecked Sendable {
  /// Blocking work that can't be cancelled, such as `getaddrinfo` or PDFKit's. A cancelled caller is answered at
  /// once, and the late result is dropped.
  static func of(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
    let answer = OneAnswer()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        answer.set(continuation)
        DispatchQueue.global(qos: .userInitiated).async { answer.resume(with: Result { try work() }) }
      }
    } onCancel: {
      answer.resume(with: .failure(CancellationError()))
    }
  }

  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, any Error>?
  private var early: Result<Value, any Error>?

  func set(_ continuation: CheckedContinuation<Value, any Error>) {
    let pending: Result<Value, any Error>? = lock.withLock {
      if let early { return early }
      self.continuation = continuation
      return nil
    }
    if let pending { continuation.resume(with: pending) }
  }

  func resume(with result: Result<Value, any Error>) {
    let waiting: CheckedContinuation<Value, any Error>? = lock.withLock {
      guard let continuation else {
        if early == nil { early = result }
        return nil
      }
      self.continuation = nil
      early = result
      return continuation
    }
    waiting?.resume(with: result)
  }
}
