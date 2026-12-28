import Foundation

/// What a question that comes with a link asks for (F42).
struct LinkQuestion: Equatable, Sendable {
  /// What to look for on the page, in the words' dictionary forms; empty for the page as a whole.
  let subject: String
  /// It names nothing particular to look for, as "summarize this" and "translate it" don't.
  let isAboutWholePage: Bool
  /// Without the page there's nothing to answer from.
  let needsPage: Bool
  /// The link is only part of something to make or mend, as in "write an email with this link".
  let mentionsInPassing: Bool

  init(_ question: String) {
    let words = PassageRanker.contentLemmas(ScreenSearchContext.question(PastedLinks.removed(from: question)))
    let isTransformed = !words.isDisjoint(with: ["translate", "translation", "proofread"])
    let subject = isTransformed ? [] : words.filter { $0.contains(where: \.isLetter) }.subtracting(Self.general)
    self.subject = subject.sorted().joined(separator: " ")
    isAboutWholePage = subject.isEmpty
    needsPage = isAboutWholePage || !words.isDisjoint(with: Self.aboutAPage)
    mentionsInPassing = !needsPage && matches(Self.making, WebSearchPolicy.questionText(question))
  }

  private static let making = try! NSRegularExpression(pattern:
    #"^(?:(?:please|can you|could you|help me) )*(?:how (?:do|can|should|would|to)\b|why\b|(?:write|draft|compose|reply|debug|fix|refactor|implement|add|generate|create)\b)"#)

  /// Words for a page and for what to do with it, rather than for something on it.
  private static let aboutAPage: Set<String> = [
    "summarize", "summarise", "summary", "tldr", "tl;dr", "recap", "gist", "overview", "takeaway", "explain", "explanation",
    "page", "webpage", "article", "link", "url", "post", "blog", "document", "doc", "pdf", "paper", "read", "say", "mention", "review",
    "compare", "comparison", "quote", "according",
  ]
  private static let general = aboutAPage.union([
    "website", "site", "web", "file", "open", "look", "see", "check", "show", "give", "go", "make", "help", "want", "need", "let", "know",
    "think", "understand", "learn", "describe", "write", "sum", "tl", "dr", "difference", "two", "three", "both", "one", "main", "key",
    "point", "idea", "content", "information", "info", "detail", "thing", "part", "short", "brief", "briefly", "quick", "quickly", "long", "simple",
    "important", "good", "bullet", "sentence", "paragraph", "word", "line", "list", "table", "step", "very", "just", "also", "each", "whole", "hey",
    "hi", "hello", "thank", "thanks", "ok", "okay", "lol", "follow", "following", "text", "plain", "language", "english", "term", "new",
  ])
}

/// A page the person linked to, in passages: all of it when it fits, otherwise its start, or the
/// passages that answer the question, always in the page's order.
struct PagePassages: Equatable, Sendable {
  private let texts: [String]
  /// All of it, where the passages would lose its layout.
  private let original: String?
  /// The passages to keep first; nil for the page's own order.
  private let ranked: [Int]?
  /// The download, or what's read of a page, stopped before its end.
  let endsEarly: Bool

  /// The most words looked through for the passages that answer a question.
  static let maximumWordsScored = 120_000

  init(blocks: [ArticleBlock], question: LinkQuestion, endsEarly: Bool = false, original: String? = nil) {
    self.original = original
    let passages = PassageRanker.passages(from: blocks)
    texts = passages.map(\.text)
    self.endsEarly = endsEarly
    guard !question.isAboutWholePage else {
      ranked = nil
      return
    }
    let lemmas = PassageRanker.passageLemmas(passages, wordLimit: Self.maximumWordsScored)
    let scored = PassageRanker.scoreWithLemmas([passages], lemmas: [lemmas], question: question.subject).pages[0]
    // Nothing on it matches, as with a question in another language: from the start, then.
    ranked = scored.contains { $0.score > 0 } ? PassageRanker.ordered(scored).map(\.order) : nil
  }

  /// What a cut page keeps, for the model.
  var keeps: String { ranked == nil ? "its start" : "the passages closest to the question" }

  private static let separator = "\n\n", gap = "\n\n…\n\n"

  /// As much of the page as takes at most `bytes` in JSON, and whether that's all of it.
  func text(bytes: Int) -> (text: String, isWhole: Bool) {
    let whole = original ?? texts.joined(separator: Self.separator)
    if WebSearchExcerpts.encodedBytes(whole) <= bytes { return (whole, !endsEarly) }
    let gapBytes = WebSearchExcerpts.encodedBytes(Self.gap)
    var kept: [Int: String] = [:], room = bytes
    for index in ranked ?? Array(texts.indices) {
      let size = WebSearchExcerpts.encodedBytes(texts[index]) + gapBytes
      if size <= room {
        kept[index] = texts[index]
        room -= size
      } else if ranked == nil || kept.isEmpty {
        // The rest of the room goes to the start of the next one.
        let start = Self.start(of: texts[index], bytes: room - gapBytes)
        if !start.isEmpty { kept[index] = start + "…" }
        break
      }
    }
    var text = "", last = -1
    for index in kept.keys.sorted() {
      if index != last + 1 { text += last < 0 ? "…\n\n" : Self.gap } else if last >= 0 { text += Self.separator }
      text += kept[index]!
      last = index
    }
    return (text, false)
  }

  /// Whole words from the start of `text`, in at most `bytes` of JSON.
  private static func start(of text: String, bytes: Int) -> String {
    var used = 3, end = text.startIndex, word: String.Index?
    while end < text.endIndex {
      used += WebSearchExcerpts.encodedBytes(String(text[end]))
      guard used <= bytes else { return String(text[..<(word ?? end)]) }
      if text[end].isWhitespace { word = end }
      end = text.index(after: end)
    }
    return text
  }
}
