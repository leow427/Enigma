import Foundation

/// An open fenced code block, as CommonMark reads one. The repair of stray backslashes keeps out of it.
struct ChatMarkdownFence {
  /// What a line after the opening one is.
  enum Line { case code, closing, outside }

  /// Every repeat keeps what it took (`*+`): otherwise a line of many bullets or quotes takes exponentially long.
  private static let opening = try! NSRegularExpression(
    pattern: #"^((?: {0,3}+>[ \t]?+)*+)((?:[ \t]*+(?:[-*+]|\d{1,9}[.)])[ \t]++)*+[ \t]*+)(?:(`{3,}+)[^`]*+|(~{3,}+)[\s\S]*+)$"#)

  private let mark: Character
  private let count: Int
  /// How many `>` stand before each line of it.
  private let quotes: Int
  private let column: Int
  /// Text further left than this has left the list item, and the block with it.
  private let leastIndent: Int

  /// The block `line` opens, if it does. Backticks after the opening ones make it a code span instead.
  init?(opening line: String) {
    guard line.contains("```") || line.contains("~~~") else { return nil }
    let ns = line as NSString
    guard let match = Self.opening.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
    let ticks = match.range(at: 3)
    mark = ticks.location == NSNotFound ? "~" : "`"
    count = ticks.location == NSNotFound ? match.range(at: 4).length : ticks.length
    quotes = ns.substring(with: match.range(at: 1)).count { $0 == ">" }
    let marker = ns.substring(with: match.range(at: 2))
    column = Self.width(marker)
    leastIndent = marker.allSatisfy(\.isWhitespace) ? max(0, column - 3) : column
  }

  func reads(_ line: String) -> Line {
    var rest = Substring(line)
    for _ in 0..<quotes {
      let quoted = rest.drop(while: { $0 == " " })
      guard quoted.first == ">" else { return .outside }
      rest = quoted.dropFirst()
      if rest.first == " " || rest.first == "\t" { rest = rest.dropFirst() }
    }
    let text = rest.drop(while: { $0 == " " || $0 == "\t" })
    if text.allSatisfy(\.isWhitespace) { return .code }
    let indent = Self.width(rest[..<text.startIndex])
    if indent < leastIndent { return .outside }
    let marks = text.prefix(while: { $0 == mark }).count
    // Indented by four more, it's a line of the code.
    return marks >= count && indent < column + 4 && text.dropFirst(marks).allSatisfy(\.isWhitespace) ? .closing : .code
  }

  private static func width(_ text: some StringProtocol) -> Int {
    text.reduce(0) { $1 == "\t" ? ($0 / 4 + 1) * 4 : $0 + 1 }
  }
}
