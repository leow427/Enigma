import SwiftUI

/// Display-only repair. Stored messages and provider streams remain verbatim.
enum ChatResponseNormalizer {
  /// What a line's repair depends on from the lines before it.
  struct LineState {
    var fence: ChatMarkdownFence?
    var inlineFence: Int?
    /// No code block or code span carries over from earlier lines.
    var isInitial: Bool { fence == nil && inlineFence == nil }
  }

  // Keep code spans (including an unfinished streamed span), paths and URLs untouched.
  private static let protected = try! NSRegularExpression(pattern: #"(`+)[\s\S]*?\1|`+[^`]*$|(?:[A-Za-z]:\\|\\\\|\.{1,2}[/\\]|/)[^\s]+|\\\[[^\]\n]+\\?\]\\?\(https?://[^\s)]+\\?\)|https?://[^\s]+"#)

  static func normalize(_ source: String, escapingPathsForParser: Bool = false) -> String {
    var state = LineState()
    return source.components(separatedBy: "\n").map {
      normalize(line: $0, state: &state, escapingPathsForParser: escapingPathsForParser)
    }.joined(separator: "\n")
  }

  /// One line of `normalize(_:escapingPathsForParser:)`, carrying `state` to the next.
  static func normalize(line original: String, state: inout LineState, escapingPathsForParser: Bool = false) -> String {
    if let fence = state.fence {
      let line = fence.reads(original)
      if line != .code { state.fence = nil }
      if line != .outside { return original }
    }
    // Before code spans: a fenced block starts even where a backtick above has no partner.
    if let fence = ChatMarkdownFence(opening: original) {
      state = LineState(fence: fence)
      return original
    }
    if let width = state.inlineFence {
      // Code spans can cross a soft line break; avoid repairing their contents.
      let pattern = "(?<!`)`{" + String(width) + "}(?!`)"
      if original.range(of: pattern, options: .regularExpression) != nil || original.isEmpty { state.inlineFence = nil }
      return original
    }
    if original.hasPrefix("    ") || original.hasPrefix("\t") { return original }
    let ns = original as NSString
    var result = ""
    var offset = 0
    for match in protected.matches(in: original, range: NSRange(location: 0, length: ns.length)) {
      result += repair(ns.substring(with: NSRange(location: offset, length: match.range.location - offset)), atLineStart: offset == 0)
      let literal = ns.substring(with: match.range)
      if literal.hasPrefix("`") {
        let width = literal.prefix(while: { $0 == "`" }).count
        if literal.count < width * 2 || !literal.hasSuffix(String(repeating: "`", count: width)) { state.inlineFence = width }
      }
      if literal.hasPrefix(#"\["#) {
        result += literal.replacingOccurrences(of: #"\\([\[\]()])"#, with: "$1", options: .regularExpression)
      } else if escapingPathsForParser, !literal.hasPrefix("`"), !literal.hasPrefix("http") {
        // Markdown consumes backslashes before punctuation even in a plain path.
        result += literal.replacingOccurrences(of: #"\"#, with: #"\\"#)
      } else { result += literal }
      offset = NSMaxRange(match.range)
    }
    result += repair(ns.substring(from: offset), atLineStart: offset == 0)
    return result
  }

  private static let longestRepairedLine = 2_048

  private static func repair(_ source: String, atLineStart: Bool) -> String {
    var text = source
    for scalar in ["\u{00a0}", "\u{2007}", "\u{202f}", "\u{2009}"] { text = text.replacingOccurrences(of: scalar, with: " ") }
    for scalar in ["\u{200b}", "\u{feff}"] { text = text.replacingOccurrences(of: scalar, with: "") }
    text = text.replacingOccurrences(of: "\r", with: "")
    func replace(_ pattern: String, _ template: String) {
      text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
    if atLineStart {
      if let range = text.range(of: ##"^ {0,3}(?:\\#){1,6}(?=\s+\S)"##, options: .regularExpression) {
        text.replaceSubrange(range, with: text[range].replacingOccurrences(of: #"\"#, with: ""))
      }
      replace(#"^( {0,3})\\(#{1,6})(?=\s+\S)"#, "$1$2")
      replace(#"^( {0,3})\\([-+*>])(?=\s+\S)"#, "$1$2")
      replace(#"^( {0,3}\d{1,9})\\([.)])(?=\s+\S)"#, "$1$2")
    }
    // The pairs below take quadratic time on a line full of openers, which only a looping model writes.
    guard text.utf8.count <= longestRepairedLine else { return text }
    // Paired delimiters are evidence of formatting; unmatched escapes stay literal.
    replace(#"(?<![\\\w])\\\*\\\*(\S(?:.*?\S)?)\\\*\\\*(?!\w)"#, "**$1**")
    replace(#"(?<![\\\w])\\(\*\*|__)(\S(?:.*?\S)?)\\\1(?!\w)"#, "$1$2$1")
    replace(#"(?<![\\\w])\\([*_])(\S(?:.*?\S)?)\\\1(?!\w)"#, "$1$2$1")
    return text
  }
}

struct ChatMarkdownBlock: Identifiable, Equatable {
  let id: Int
  private(set) var text: AttributedString
  let components: [PresentationIntent.IntentType]
  /// Shared by copies of a block until its text changes, so SwiftUI can tell
  /// an unchanged block from a streamed one without comparing every character.
  private var revision = Revision()
  private final class Revision {}
  /// The text's length, so a block that grew compares unequal at once.
  private var characterCount: Int

  init(id: Int, text: AttributedString, components: [PresentationIntent.IntentType]) {
    self.id = id
    self.text = text
    self.components = components
    characterCount = text.characters.count
  }

  /// The block without its first `count` characters.
  func droppingFirst(_ count: Int) -> ChatMarkdownBlock {
    ChatMarkdownBlock(id: id, text: AttributedString(text[text.index(text.startIndex, offsetByCharacters: count)...]),
                      components: components)
  }

  mutating func append(_ more: AttributedString) {
    text.append(more)
    characterCount += more.characters.count
    revision = Revision()
  }

  static func == (lhs: ChatMarkdownBlock, rhs: ChatMarkdownBlock) -> Bool {
    if lhs.revision === rhs.revision { return true }
    return lhs.id == rhs.id && lhs.characterCount == rhs.characterCount && lhs.components == rhs.components
      && lhs.text == rhs.text
  }
}

enum ChatMarkdown {
  static func blocks(_ source: String) -> [ChatMarkdownBlock] {
    let normalized = ChatResponseNormalizer.normalize(source, escapingPathsForParser: true)
    return parse(normalized: normalized, identityOffset: 0)?.blocks
      ?? [ChatMarkdownBlock(id: 0, text: AttributedString(normalized), components: [])]
  }

  /// The blocks of already normalized Markdown, with every presentation
  /// identity raised by `identityOffset`, and the highest identity they use.
  /// Nil if the text can't be parsed.
  static func parse(normalized: String, identityOffset: Int) -> (blocks: [ChatMarkdownBlock], maximumIdentity: Int)? {
    guard let parsed = try? AttributedString(markdown: normalized, options: .init(interpretedSyntax: .full)) else {
      return nil
    }
    var blocks: [ChatMarkdownBlock] = []
    var maximumIdentity = identityOffset
    /// The block whose last run ended in a `<br>`.
    var brokenBlock: Int?
    for run in parsed.runs {
      var components = run.presentationIntent?.components ?? []
      var text = AttributedString(parsed[run.range])
      let inline = run.inlinePresentationIntent ?? []
      // Spaces after a `<br>`, and the source's own line break, which arrives as one, would indent the next line.
      if let block = brokenBlock, block == components.first?.identity {
        while text.characters.first == " " { text.characters.removeFirst() }
        if text.characters.isEmpty { continue }
      }
      brokenBlock = nil
      maximumIdentity = components.reduce(maximumIdentity) { max($0, $1.identity + identityOffset) }
      if inline.contains(.inlineHTML) || inline.contains(.blockHTML) {
        var shown = String(text.characters)
        if inline.contains(.blockHTML) {
          // A line of only `<br>` between paragraphs: they're already apart.
          shown = shown.replacingOccurrences(of: #"(?m)^[ \t]*(?:<br\s*/?>[ \t]*)+(?:\n|\z)"#, with: "",
                                             options: [.regularExpression, .caseInsensitive])
          if shown.allSatisfy(\.isWhitespace) { continue }
        }
        shown = shown.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        if inline.contains(.inlineHTML), shown.hasSuffix("\n") { brokenBlock = components.first?.identity }
        if shown != String(text.characters) { text = AttributedString(shown, attributes: run.attributes) }
      } else if run.imageURL != nil, String(text.characters) == "\u{FFFC}" {
        // An image without alt text. Replies show no images, only their descriptions.
        text = AttributedString("Image", attributes: run.attributes)
      }
      // A reply can carry a link a web page or message put there.
      if let link = run.link, !link.isSafeWebLink, link.scheme?.lowercased() != "mailto" { text.link = nil }
      if identityOffset != 0, !components.isEmpty {
        for index in components.indices { components[index].identity += identityOffset }
        // The text keeps its intent too, numbered as if parsed with what came before.
        text.presentationIntent = components.reversed().reduce(nil) { parent, component in
          PresentationIntent(component.kind, identity: component.identity, parent: parent)
        }
      }
      let id = components.first?.identity ?? 0
      if inline.contains(.code) { text.font = .system(size: 13, design: .monospaced) }
      if blocks.last?.id == id { blocks[blocks.count - 1].append(text) }
      else { blocks.append(ChatMarkdownBlock(id: id, text: text, components: components)) }
    }
    return (blocks, maximumIdentity)
  }

  /// `tail` after `head`, joining a block that `blocks(_:)` would have joined.
  static func appending(_ tail: [ChatMarkdownBlock], to head: [ChatMarkdownBlock]) -> [ChatMarkdownBlock] {
    var blocks = head
    for block in tail {
      if blocks.last?.id == block.id { blocks[blocks.count - 1].append(block.text) }
      else { blocks.append(block) }
    }
    return blocks
  }

  /// Blocks grouped for layout: each table's cells together, every other block alone.
  static func groups(_ blocks: [ChatMarkdownBlock]) -> [[ChatMarkdownBlock]] {
    var groups: [[ChatMarkdownBlock]] = []
    for block in blocks {
      let table = block.components.first { if case .table = $0.kind { return true }; return false }
      if let table, groups.last?.last?.components.contains(table) == true { groups[groups.count - 1].append(block) }
      else { groups.append([block]) }
    }
    return groups
  }

  /// A table group's cells split into rows.
  static func rows(_ blocks: [ChatMarkdownBlock]) -> [[ChatMarkdownBlock]] {
    var rows: [[ChatMarkdownBlock]] = []
    for block in blocks {
      let row = block.components.dropFirst().first?.identity
      if let row, rows.last?.last?.components.dropFirst().first?.identity == row { rows[rows.count - 1].append(block) }
      else { rows.append([block]) }
    }
    return rows
  }

  /// Equatable so a finished table isn't drawn again while the reply streams on below it.
  struct TableRow: Equatable {
    let isHeader: Bool
    /// One for each of the table's columns, empty where the Markdown's cell was.
    let cells: [AttributedString]
  }

  /// A table group's rows with every cell in its column. The parser emits no
  /// text for an empty cell, so cells are placed by their column index.
  static func tableRows(_ group: [ChatMarkdownBlock]) -> [TableRow] {
    var columnCount = 0
    for component in group.first?.components ?? [] {
      if case .table(let columns) = component.kind { columnCount = columns.count }
    }
    return rows(group).map { row in
      var cells = Array(repeating: AttributedString(), count: columnCount)
      var extra: [AttributedString] = []
      for cell in row {
        let column = cell.components.lazy.compactMap { component -> Int? in
          if case .tableCell(let column) = component.kind { return column }
          return nil
        }.first
        if let column, cells.indices.contains(column) { cells[column] = cell.text } else { extra.append(cell.text) }
      }
      return TableRow(isHeader: row.first?.components.contains { $0.kind == .tableHeaderRow } == true, cells: cells + extra)
    }
  }
}

/// A reply's blocks as it streams, without parsing the whole reply again for
/// every fragment. The text up to the last place a new top-level block must
/// start (an empty line, outside any code, before an unindented line that
/// can't continue a list) is parsed once and kept; only the rest is parsed
/// again. Presentation identities are numbered on from the kept part, so the
/// result is the same as `ChatMarkdown.blocks(_:)` for the whole text.
/// Markdown that can reach across blocks (link reference definitions and the
/// HTML blocks that can span empty lines) falls back to parsing everything.
@MainActor
final class ChatMarkdownStream {
  /// The text whose lines have been read. A source that doesn't go on from it is another reply.
  private var read = ""
  /// How much of it, in UTF-8 bytes, `settledBlocks` came from.
  private var settledLength = 0
  private var settledBlocks: [ChatMarkdownBlock] = []
  private var settledIdentity = 0
  /// Nil once something reached across blocks, so everything is parsed each time.
  private var scan: Scan? = Scan()
  /// How many characters the last call parsed, for tests.
  private(set) var lastParsedLength = 0

  /// Line state at the end of `read`.
  private struct Scan {
    var repair = ChatResponseNormalizer.LineState()
    typealias Fence = (character: Character, count: Int, indent: Int)
    var fence: Fence?
    var previousLineIsEmpty = false
    /// The start of the latest line that must begin a new top-level block.
    var boundary = 0
  }

  func blocks(_ source: String) -> [ChatMarkdownBlock] {
    if !source.utf8.starts(with: read.utf8) { reset() }
    readLines(of: source)
    guard let boundary = scan?.boundary else { return fallBack(source) }
    lastParsedLength = 0
    if boundary > settledLength {
      let chunk = String(Substring(source.utf8.dropFirst(settledLength).prefix(boundary - settledLength)))
      guard let parsed = parse(chunk) else { return fallBack(source) }
      settledBlocks = ChatMarkdown.appending(parsed.blocks, to: settledBlocks)
      settledIdentity = parsed.maximumIdentity
      settledLength = boundary
      lastParsedLength = chunk.utf8.count
    }
    let rest = String(Substring(source.utf8.dropFirst(settledLength)))
    lastParsedLength += rest.utf8.count
    guard let parsed = parse(rest) else { return fallBack(source) }
    return ChatMarkdown.appending(parsed.blocks, to: settledBlocks)
  }

  private func parse(_ text: String) -> (blocks: [ChatMarkdownBlock], maximumIdentity: Int)? {
    guard !text.isEmpty else { return ([], settledIdentity) }
    return ChatMarkdown.parse(normalized: ChatResponseNormalizer.normalize(text, escapingPathsForParser: true),
                              identityOffset: settledIdentity)
  }

  private func fallBack(_ source: String) -> [ChatMarkdownBlock] {
    scan = nil
    lastParsedLength = source.utf8.count
    return ChatMarkdown.blocks(source)
  }

  private func reset() {
    read = ""
    settledLength = 0
    settledBlocks = []
    settledIdentity = 0
    scan = Scan()
  }

  /// Reads the complete lines not yet read, noting where blocks must start.
  /// The unfinished last line is only checked for cross-block Markdown.
  private func readLines(of source: String) {
    guard var scan else { return }
    let unread = source.utf8.dropFirst(read.utf8.count)
    var start = unread.startIndex
    while let newline = unread[start...].firstIndex(of: UInt8(ascii: "\n")) {
      let line = String(Substring(unread[start..<newline]))
      if Self.reachesAcrossBlocks(line, in: scan.fence) { return giveUp(at: line) }
      if scan.previousLineIsEmpty, scan.repair.isInitial, scan.fence == nil, Self.startsTopLevelBlock(line) {
        scan.boundary = read.utf8.count
      }
      _ = ChatResponseNormalizer.normalize(line: line, state: &scan.repair)
      Self.updateFence(&scan.fence, with: line)
      scan.previousLineIsEmpty = line.isEmpty
      read += line
      read += "\n"
      start = unread.index(after: newline)
    }
    let last = String(Substring(unread[start...]))
    if Self.reachesAcrossBlocks(last, in: scan.fence) { return giveUp(at: last) }
    self.scan = scan
  }

  /// Everything is parsed for as long as the text goes on from `line`.
  private func giveUp(at line: String) {
    read += line
    scan = nil
  }

  /// Whether `line`, next to be read, needs the whole reply parsed. Code in a fence can't: `x[0]:` and
  /// `<!DOCTYPE` are only text there. But text indented less than the fence can close a list item, and
  /// the fence with it.
  private static func reachesAcrossBlocks(_ line: String, in fence: Scan.Fence?) -> Bool {
    guard let fence else { return reachesAcrossBlocks(line) }
    let indent = line.prefix(while: { $0 == " " }).count
    return indent < fence.indent && !line.allSatisfy(\.isWhitespace)
  }

  /// A line that, after an empty line, starts a top-level block whatever came
  /// before: unindented, and not a list item, which could continue a list.
  private static func startsTopLevelBlock(_ line: String) -> Bool {
    guard let first = line.first, first != " ", first != "\t" else { return false }
    if first == "-" || first == "*" || first == "+" {
      guard let next = line.dropFirst().first else { return false }
      return next != " " && next != "\t"
    }
    let digits = line.prefix(while: \.isASCII).prefix(while: \.isNumber)
    guard !digits.isEmpty else { return true }
    let marker = line.dropFirst(digits.count)
    guard let delimiter = marker.first, delimiter == "." || delimiter == ")" else { return true }
    guard let next = marker.dropFirst().first else { return false }
    return next != " " && next != "\t"
  }

  /// Link reference definitions apply to the whole reply, and these HTML
  /// blocks run on past empty lines.
  private static func reachesAcrossBlocks(_ line: String) -> Bool {
    if line.contains("]:") { return true }
    let start = line.drop(while: { $0 == " " }).lowercased()
    return ["<!", "<?", "<script", "<pre", "<style", "<textarea"].contains { start.hasPrefix($0) }
  }

  /// CommonMark's fenced code blocks: up to three spaces of indent, then three
  /// or more backticks or tildes, closed by at least as many of the same.
  private static func updateFence(_ fence: inout (character: Character, count: Int, indent: Int)?, with line: String) {
    let indent = line.prefix(while: { $0 == " " }).count
    guard indent <= 3 else { return }
    let rest = line.dropFirst(indent)
    guard let first = rest.first, first == "`" || first == "~" else { return }
    let count = rest.prefix(while: { $0 == first }).count
    if let open = fence {
      if first == open.character, count >= open.count,
         rest.dropFirst(count).allSatisfy({ $0 == " " || $0 == "\t" }) { fence = nil }
    } else if count >= 3, first == "~" || !rest.dropFirst(count).contains("`") {
      fence = (first, count, indent)
    }
  }
}
