import Foundation

/// A link the person wrote in a message of their own.
struct PastedLink: Equatable, Sendable {
  let url: URL
  /// Written out in full, with `https://` or `www.`, outside code.
  let isWrittenOut: Bool
}

/// The links in a person's own messages (F42). Only these open: a model's address may be one a web
/// page, a message or a file told it to send something to.
enum PastedLinks {
  /// The most pages read before a model without tools answers.
  static let maximumAsked = 3
  /// More words than this beside its links is something pasted to work on, not a question about them.
  static let maximumPastedCharacters = 2_000

  static func all(in text: String) -> [PastedLink] {
    let code = Self.code.matches(in: text, range: NSRange(text.startIndex..., in: text)).map(\.range)
    return found(in: text).map { found in
      let isCode = code.contains { NSIntersectionRange($0, found.range).length > 0 }
        || Range(found.range, in: text).map { isCodeString(text, before: $0.lowerBound) } == true
      return PastedLink(url: found.url, isWrittenOut: found.isWrittenOut && !isCode)
    }
  }

  /// The links a question asks about, for a model that can't open one itself: none in code, in a long
  /// paste, or when the person said to stay offline. More than `maximumAsked` come back too.
  static func asked(in question: String) -> [URL] {
    // Every keystroke of a draft comes through here.
    guard question.contains("://") || question.localizedCaseInsensitiveContains("www.") else { return [] }
    let links = all(in: question).filter(\.isWrittenOut)
    guard !links.isEmpty, removed(from: question).count <= maximumPastedCharacters, !asksToStayOffline(question) else { return [] }
    var seen = Set<String>()
    return links.map(\.url).filter { seen.insert(key($0)).inserted }
  }

  /// Ruling out a search isn't ruling out the page: "no web search needed, just summarize https://…".
  private static func asksToStayOffline(_ question: String) -> Bool {
    // "Don't open https://…" says it as "don't open this link" does.
    let text = WebSearchPolicy.questionText(replacingLinks(in: question, with: " this link "))
    return matches(offline, text) || (matches(withoutTheWeb, text) && !LinkQuestion(question).needsPage)
  }

  private static let offline: NSRegularExpression = {
    let not = "(?:do not|don't|dont|never|without|avoid)"
    // Someone who'd rather not open it themselves is asking Enigma to: "so I don't have to open it".
    let themselves = #"(?!(?:have|having|need|needing|want|wanting|wanna|like|feel|care|dare|me|my|us|people|anyone)\b)"#
    let open = #"(?:(?:open|visit|click|fetch)(?:ing)? (?:on )?(?:(?:the|this|that|these|those|any|my) )?(?:links?|pages?|sites?|urls?|it|anything)\b"#
      + #"|brows(?:e|ing)\b|go(?:ing)? online\b|us(?:e|ing) (?:the )?(?:web|internet)"# + notToSearch + ")"
    let phrases = [
      // "Don't open it", "don't search or open the link".
      #"(?<!\b(?:i|they) )\b"# + not + " " + themselves + #"(?:[\w ]{0,40}\bor )?(?:"# + themselves + #"\w+ ){0,2}"# + open,
      // "I don't want you to open it", "you don't need to open it", "I'd rather you didn't open it".
      #"\b(?:(?:i|we) "# + not + #" (?:want|need|like) (?:you|enigma|it) (?:to )?|you "# + not + " (?:have|need) to |no need to "
        + #"|(?:rather|prefer) (?:that )?(?:you|enigma) (?:didn't|did not|don't|do not|not) )(?:\w+ )?"# + open,
      #"\b(?:stay|answer|respond|keep (?:this|it)) offline\b"#,
      #"\b(?:use|using|from) (?:only )?(?:your (?:own |existing )?knowledge|memory only)\b"#,
    ]
    return try! NSRegularExpression(pattern: phrases.joined(separator: "|"))
  }()
  private static let withoutTheWeb = try! NSRegularExpression(pattern: #"\bwithout (?:\w+ ){0,2}(?:web|internet)"# + notToSearch)
  /// "Don't use web search" is only about searching. "Don't use web search or the internet" isn't.
  private static let notToSearch = #"\b(?![ -](?:to )?(?:search(?:es|ing)?|results?)\b(?! or\b))"#

  /// `text` with a space in place of each link.
  static func removed(from text: String) -> String { replacingLinks(in: text, with: " ") }

  private static func replacingLinks(in text: String, with replacement: String) -> String {
    let result = NSMutableString(string: text)
    for link in found(in: text).reversed() { result.replaceCharacters(in: link.range, with: replacement) }
    return result as String
  }

  /// The person's own link that `address` names, whatever the model did to its spelling. It's theirs that
  /// opens, so nothing a model adds to an address leaves this Mac.
  static func link(named address: String, among links: [URL]) -> URL? {
    let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    let isWeb = address.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil
    guard isWeb || !address.contains("://"), let url = URL(string: isWeb ? address : "https://" + address), url.isSafeWebLink else { return nil }
    let wanted = key(url)
    return links.first { key($0) == wanted }
  }

  /// The same for a page however its address is spelled: with http or https, `www.` or not, a capital in
  /// its host, a slash at its end, a `#` part, or a character written as its code.
  static func key(_ url: URL) -> String {
    let parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
    let port = parts?.port.flatMap { [80, 443].contains($0) ? nil : ":\($0)" } ?? ""
    var path = parts?.path ?? url.path
    while path.hasSuffix("/") { path.removeLast() }
    let host = (parts?.host ?? "").lowercased()
    return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + port + path + (parts?.query.flatMap { $0.isEmpty ? nil : "?" + $0 } ?? "")
  }

  // MARK: Finding them

  private struct Found {
    let range: NSRange
    let url: URL
    let isWrittenOut: Bool
  }

  /// Each link in `text`, in order.
  private static func found(in text: String) -> [Found] {
    guard text.contains(".") || text.contains("://") else { return [] }
    let result = NSMutableString(string: text)
    var links: [Found] = [], start = text.startIndex
    while let match = written.firstMatch(in: text, options: .withTransparentBounds, range: NSRange(start..., in: text)),
          let range = Range(match.range, in: text) {
      let link = trimmed(text[range], after: text[..<range.lowerBound].last)
      // From its end, as `[https://a.com](https://a.com)` has two.
      start = max(link.endIndex, text.index(after: range.lowerBound))
      let hasScheme = link.range(of: "http", options: [.caseInsensitive, .anchored]) != nil
      guard let url = URL(string: hasScheme ? String(link) : "https://" + link), url.isSafeWebLink,
            hasScheme || url.host(percentEncoded: false)?.dropFirst(4).contains(".") == true else { continue }
      let whole = NSRange(link.startIndex..<link.endIndex, in: text)
      links.append(Found(range: whole, url: url, isWrittenOut: true))
      result.replaceCharacters(in: whole, with: String(repeating: " ", count: whole.length))
    }
    // What's left are names such as `acme.com/plans`. The detector keeps a backtick, so none is there.
    let rest = (result as String).replacingOccurrences(of: "`", with: " ")
    for match in detector?.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)) ?? [] {
      guard let url = match.url.flatMap(withHTTPS), url.isSafeWebLink, !isFileName(url) else { continue }
      links.append(Found(range: match.range, url: url, isWrittenOut: false))
    }
    return links.sorted { $0.range.location < $1.range.location }
  }

  /// A written link without the punctuation around it: a sentence's, a bracket's, a quote's or Markdown's.
  /// The detector isn't used for these: it keeps a `?` or a `*` at the end, and cuts a long link to its site.
  private static func trimmed(_ link: Substring, after before: Character?) -> Substring {
    var link = link
    if before == "'", let end = link.firstIndex(of: "'") { link = link[..<end] }
    if let end = link.range(of: "](") { link = link[..<end.lowerBound] }
    while let last = link.last {
      let isBracket = [")": "(", "]": "[", "}": "{"][last].map { open in link.count { $0 == last } > link.count { $0 == open } } ?? false
      guard isBracket || ".,;:!?…'’".contains(last) || ("*_~|".contains(last) && last == before) else { break }
      link.removeLast()
    }
    return link
  }

  private static let written = try! NSRegularExpression(pattern: #"(?i)(?<![a-z0-9])(?:https?://|www\.)[^\s<>"“”„«»`。，、；：！？（）【】《》「」『』]+"#)
  // The detector is thread-safe, and never changed after this.
  private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
  private static let code = try! NSRegularExpression(pattern: #"(?s)```.*?(?:```|$)|`[^`\n]*`"#)

  /// `acme.com/plans` as the person typed it, which the detector reads as http.
  private static func withHTTPS(_ url: URL) -> URL? {
    guard url.scheme == "http", var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
    parts.scheme = "https"
    return parts.url
  }

  /// `README.md` and `setup.py` are files, though Moldova and Paraguay sell those endings.
  private static func isFileName(_ url: URL) -> Bool {
    let host = url.host(percentEncoded: false)?.lowercased() ?? ""
    return url.path(percentEncoded: false).count <= 1 && !host.hasPrefix("www.")
      && ["md", "py", "rs", "sh", "pl", "cc", "ps", "zip", "mov", "so"].contains(host.split(separator: ".").last ?? "")
  }

  /// `fetch("https://…")`, `src='https://…'` and `"url": "https://…"`.
  private static func isCodeString(_ text: String, before index: String.Index) -> Bool {
    var before = text[..<index]
    guard let quote = before.popLast(), quote == "\"" || quote == "'" else { return false }
    while before.last == " " { before.removeLast() }
    guard let last = before.popLast() else { return false }
    return "(=[{,".contains(last) || (last == ":" && ["\"", "'"].contains(before.last))
  }
}
