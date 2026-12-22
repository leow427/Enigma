import Foundation

/// The same catalog drives execution, syntax coloring, and completion.
enum SlashCommand: String, CaseIterable, Identifiable {
  case search, screen, snapshot, think, edit, translate, messages, maps
  /// An action on the chat (F35), not a modifier of a message: only a draft of just `/compact`.
  case compact

  var id: String { rawValue }
  var token: String { "/" + rawValue }
  var description: String {
    switch self {
    case .search: "Search the web for this answer"
    case .screen: "Capture all displays"
    case .snapshot: "Select a screen region to capture"
    case .think: "Think more deeply for this answer"
    case .edit: "Revise selected text with your instructions"
    case .translate: "Translate to English or a language you name"
    case .messages: "Read, search, and send your Messages"
    case .maps: "Find places with Apple Maps"
    case .compact: "Summarize earlier messages to free up context"
    }
  }

  struct Token: Equatable {
    let command: SlashCommand
    let range: NSRange
  }
  struct Completion: Equatable {
    let range: NSRange
    let commands: [SlashCommand]
  }

  /// Every command, /search and /maps included: search needs no setup (spec §8).
  static func available() -> [SlashCommand] { allCases }

  // Quoted examples and code are literal. Requiring whitespace before a slash
  // avoids interpreting URLs, paths, and escaped commands as tool requests.
  // A straight quote after a digit opens nothing: 5" is five inches. German „quotes“ close with
  // the mark that opens English ones.
  private static let candidates = try! NSRegularExpression(
    pattern: #"`[^`]*(?:`|$)|(?<!\p{N})"[^"\n]*(?:"|$)|„[^“”]*(?:[“”]|$)|“[^”]*(?:”|$)|(?<!\S)(/[A-Za-z]*)(?=$|\s|[.,!?;:])"#)

  private static func ranges(in text: String) -> [NSRange] {
    candidates.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
      .map { $0.range(at: 1) }.filter { $0.location != NSNotFound }
  }

  static func tokens(in text: String) -> [Token] {
    let source = text as NSString
    return ranges(in: text).compactMap { range in
      guard let command = SlashCommand(rawValue: String(source.substring(with: range).dropFirst()).lowercased()),
            command != .compact || isAlone(range, in: text) else { return nil }
      return Token(command: command, range: range)
    }
  }

  /// Nothing but whitespace around `range`.
  private static func isAlone(_ range: NSRange, in text: String) -> Bool {
    let source = text as NSString
    return source.replacingCharacters(in: range, with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  static func removing(_ commands: Set<SlashCommand>, from text: String) -> String {
    let result = NSMutableString(string: text)
    for token in tokens(in: text).reversed() where commands.contains(token.command) {
      result.deleteCharacters(in: token.range)
    }
    return (result as String).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func completion(in text: String, selection: NSRange,
                         availableCommands: [SlashCommand] = allCases) -> Completion? {
    guard selection.length == 0, selection.location != NSNotFound else { return nil }
    let source = text as NSString
    guard let range = ranges(in: text).first(where: {
      selection.location > $0.location && selection.location <= NSMaxRange($0)
    }) else { return nil }
    let prefix = source.substring(with: NSRange(location: range.location + 1,
      length: selection.location - range.location - 1)).lowercased()
    let matches = availableCommands.filter { $0.rawValue.hasPrefix(prefix) && ($0 != .compact || isAlone(range, in: text)) }
    guard !matches.isEmpty else { return nil }
    return Completion(range: range, commands: matches)
  }
}
