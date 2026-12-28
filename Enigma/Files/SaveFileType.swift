import Foundation
import UniformTypeIdentifiers

/// How a file name's type is saved (F39 spec §4).
enum SaveFileType: Equatable, Sendable {
  enum Location: Sendable, CaseIterable { case enigmaFolder, attachedFolder }

  case text, docx, pdf, rtf
  /// Saved as `.md` instead. The reason is shown on the card and told to the model.
  case markdownFallback(reason: String)

  /// Text types macOS doesn't know.
  static let extraTextExtensions: Set<String> = [
    "ts", "tsx", "jsx", "mjs", "cjs", "vue", "svelte", "astro", "kt", "kts", "dart", "scala", "sc", "gradle", "groovy",
    "toml", "ini", "cfg", "conf", "env", "properties", "lock", "prisma", "graphql", "gql", "proto", "tf", "tfvars", "hcl",
    "nix", "zig", "nim", "jl", "ex", "exs", "erl", "hrl", "clj", "cljs", "edn", "elm", "fs", "fsx", "ml", "mli", "hs", "rkt",
    "lisp", "el", "vim", "ps1", "psm1", "bat", "cmd", "fish", "zsh", "bash", "sql", "scss", "sass", "less", "styl", "md",
    "markdown", "mdx", "rst", "adoc", "tex", "bib", "ipynb", "sol", "v", "sv", "vhd", "asm", "s", "wat", "cu", "metal", "glsl",
    "hlsl", "wgsl", "cmake", "mk", "d", "cr", "pas", "f90", "cob", "ada", "pl", "pm", "r", "rmd", "log", "diff", "patch", "srt",
    "vtt", "ics", "vcf", "svg", "plist",
    // Some Macs know these only once an app that opens them is installed.
    "py", "js", "swift", "c", "h", "cc", "cpp", "hpp", "m", "mm", "java", "go", "rs", "rb", "php", "cs", "sh", "lua", "css",
    "html", "htm", "json", "yaml", "yml", "xml", "csv", "tsv", "txt",
  ]
  /// Run or open something when double-clicked. The second group isn't in the spec (owner, 2026-12-23).
  static let launcherExtensions: Set<String> = [
    "command", "tool", "terminal", "app", "pkg", "mpkg", "workflow", "scpt", "applescript", "webloc", "inetloc", "fileloc",
    "url", "desktop",
    "mobileconfig", "mobileprovision", "provisionprofile", "shortcut", "action", "wflow", "scptd", "osax", "jar", "jnlp",
    "prefpane", "saver", "safariextz", "webarchive", "vncloc", "afploc", "smbloc", "ftploc", "alfredworkflow",
  ]
  /// Formats Enigma can't make, besides those macOS itself calls images, audio, video, archives or programs.
  static let unmakeableExtensions: Set<String> = [
    "xlsx", "xls", "numbers", "pptx", "ppt", "key", "pages", "doc", "odt", "ods", "odp", "epub", "png", "jpg", "jpeg", "gif",
    "heic", "webp", "mp3", "wav", "m4a", "mp4", "mov", "zip", "tar", "gz", "dmg",
  ]
  static let plainNames: Set<String> = [
    "Dockerfile", "Containerfile", "Makefile", "GNUmakefile", "Gemfile", "Rakefile", "Podfile", "Brewfile", "Procfile",
    "Justfile", "Vagrantfile", "Jenkinsfile", "LICENSE", "README", "CODEOWNERS",
  ]
  static let dotfiles: Set<String> = [
    ".gitignore", ".gitattributes", ".editorconfig", ".dockerignore", ".prettierrc", ".eslintrc", ".npmrc", ".nvmrc", ".env.example",
  ]

  /// A name's extension, or "" where what follows the last dot is the end of a sentence, as in
  /// `Notes on v2.0 for Sam`.
  static func suffix(of name: String) -> String {
    let suffix = (name as NSString).pathExtension
    return suffix.count > 20 || suffix.contains(where: \.isWhitespace) ? "" : suffix
  }

  /// Whether a name ends in a type Enigma knows, also one it can't make. `Plan v2.1` doesn't.
  static func endsInKnownType(_ name: String) -> Bool {
    let suffix = suffix(of: name).folding(options: .caseInsensitive, locale: nil)
    return !suffix.isEmpty && resolve(name: name, in: .enigmaFolder) != .markdownFallback(reason: unknownReason(suffix))
  }

  static func resolve(name: String, in location: Location) -> SaveFileType {
    // As a case-insensitive disk compares it, where `.ſcpt` opens like `.scpt`.
    let suffix = suffix(of: name).folding(options: .caseInsensitive, locale: nil)
    if launcherExtensions.contains(suffix) {
      return .markdownFallback(reason: "Enigma doesn't save .\(suffix) files, because they can run when opened.")
    }
    switch suffix {
    case "docx": return .docx
    case "pdf": return .pdf
    case "rtf": return .rtf
    default: break
    }
    if plainNames.contains(name) || dotfiles.contains(name) { return .text }
    guard !suffix.isEmpty else { return .markdownFallback(reason: "The name has no file type.") }
    if isText(suffix) { return .text }
    let type = UTType(filenameExtension: suffix)
    if unmakeableExtensions.contains(suffix) || [UTType.image, .audiovisualContent, .archive, .executable, .spreadsheet, .presentation]
      .contains(where: { type?.conforms(to: $0) == true }) {
      return .markdownFallback(reason: "Enigma can't make .\(suffix) files.")
    }
    return location == .attachedFolder ? .text : .markdownFallback(reason: unknownReason(suffix))
  }

  static func unknownReason(_ suffix: String) -> String { "Enigma doesn't know .\(suffix) files." }

  /// Whether this extension is text or code Enigma recognizes.
  static func isText(_ suffix: String) -> Bool {
    if extraTextExtensions.contains(suffix) { return true }
    guard let type = UTType(filenameExtension: suffix) else { return false }
    return [UTType.sourceCode, .script, .plainText, .json, .xml, .yaml, .commaSeparatedText, .tabSeparatedText, .html]
      .contains { type.conforms(to: $0) }
  }

  /// `Budget.xlsx` as `Budget.md`.
  static func markdownName(for name: String) -> String {
    (suffix(of: name).isEmpty ? name : (name as NSString).deletingPathExtension) + ".md"
  }

  /// The extension for a code block's language tag, or nil for a tag Enigma doesn't know.
  static func `extension`(forLanguage tag: String) -> String? { languages[tag.lowercased()] }

  private static let languages: [String: String] = [
    "python": "py", "py": "py", "javascript": "js", "js": "js", "typescript": "ts", "ts": "ts", "tsx": "tsx", "jsx": "jsx",
    "swift": "swift", "kotlin": "kt", "java": "java", "go": "go", "rust": "rs", "c": "c", "cpp": "cpp", "c++": "cpp",
    "csharp": "cs", "c#": "cs", "objective-c": "m", "objc": "m", "ruby": "rb", "php": "php", "dart": "dart", "scala": "scala",
    "lua": "lua", "r": "r", "julia": "jl", "perl": "pl", "haskell": "hs", "elixir": "ex", "sql": "sql", "bash": "sh", "sh": "sh",
    "zsh": "sh", "shell": "sh", "fish": "fish", "powershell": "ps1", "ps1": "ps1", "bat": "bat", "html": "html", "css": "css",
    "scss": "scss", "vue": "vue", "svelte": "svelte", "json": "json", "yaml": "yml", "yml": "yml", "toml": "toml", "xml": "xml",
    "graphql": "graphql", "proto": "proto", "terraform": "tf", "hcl": "tf", "markdown": "md", "md": "md", "latex": "tex",
    "tex": "tex", "csv": "csv", "text": "txt", "plaintext": "txt", "txt": "txt", "diff": "diff", "console": "txt",
  ]
}

/// What a saved file is called (F39 spec §5).
enum SaveName {
  private static let limit = 100
  /// A disk allows 255 bytes; this leaves room for " 99".
  private static let byteLimit = 240

  /// Tries `name.ext`, then `name 2.ext` up to `name 99.ext`, until `save` finds one that isn't taken.
  static func firstFree<T>(_ name: String, isolation: isolated (any Actor)? = #isolation, save: (String) async throws -> T) async throws -> T {
    let suffix = SaveFileType.suffix(of: name)
    let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
    for number in 1...99 {
      // Taken, or taken by another app a moment ago.
      do { return try await save(number == 1 ? name : "\(stem) \(number)" + (suffix.isEmpty ? "" : "." + suffix)) }
      catch FileModeError.alreadyExists, FileModeError.conflict { continue }
    }
    throw FileModeError.operation("There are too many files named \(name).")
  }

  /// Any name as a file name that is only a name: no path, nothing invisible, and not too long.
  static func cleaned(_ name: String) -> String {
    let last = name.split(separator: "/").last.map(String.init) ?? ""
    let visible = String(String.UnicodeScalarView(last.unicodeScalars.filter { !isHidden($0) }))
    let edges = CharacterSet(charactersIn: " .").union(.whitespacesAndNewlines)
    let trimmed = visible.replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: edges)
    if SaveFileType.dotfiles.contains("." + trimmed), visible.contains("." + trimmed) { return "." + trimmed }
    let suffix = SaveFileType.suffix(of: trimmed)
    guard !suffix.isEmpty else {
      let stem = cut(trimmed, to: limit, bytes: byteLimit)
      return stem.isEmpty ? "untitled" : stem
    }
    let stem = (trimmed as NSString).deletingPathExtension.trimmingCharacters(in: edges)
    return cut(stem, to: limit - suffix.count - 1, bytes: byteLimit - suffix.utf8.count - 1) + "." + suffix
  }

  /// Control characters, and those that turn text around or draw nothing, which could hide a file's real type.
  private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF: true
    default: scalar.properties.generalCategory == .control
    }
  }

  /// At most `count` characters, ending between words where there are any.
  private static func cut(_ text: String, to count: Int, bytes: Int = .max) -> String {
    var part = text.prefix(count)
    while part.utf8.count > bytes { part.removeLast() }
    guard part.endIndex < text.endIndex else { return text }
    if text[part.endIndex] != " ", let space = part.lastIndex(of: " ") { part = part[..<space] }
    return part.trimmingCharacters(in: .whitespaces)
  }

  /// A block's text with the marks its names were written with, for `codeName(_:language:textAbove:)`.
  static func marked(_ text: AttributedString) -> String {
    text.runs.map { run in
      let part = String(text[run.range].characters)
      let intent = run.inlinePresentationIntent ?? []
      return intent.contains(.code) ? "`\(part)`" : intent.contains(.stronglyEmphasized) ? "**\(part)**" : part
    }.joined()
  }

  /// A code block's file name, with its extension. `textAbove` is the reply's text just before the block.
  /// `isFallback` is true for code Enigma has no type for, which goes into a Markdown file.
  static func codeName(_ code: String, language: String?, textAbove: String?) -> (name: String, isFallback: Bool) {
    let known = language.flatMap(SaveFileType.extension(forLanguage:))
    // A command under "Run `calc.py`:" isn't calc.py, so only a script's name counts for one (owner, 2026-12-23).
    let isCommand = ["bash", "sh", "zsh", "shell", "console"].contains(language?.lowercased() ?? "")
    let found = nameInComment(code) ?? textAbove.flatMap { text in
      nameInText(text) { !isCommand || ["sh", "bash", "zsh"].contains(($0 as NSString).pathExtension.lowercased()) }
    }
    if let found {
      if SaveFileType.plainNames.contains(found) || SaveFileType.isText((found as NSString).pathExtension.lowercased()) { return (found, false) }
      return ((found as NSString).deletingPathExtension + "." + (known ?? "md"), known == nil)
    }
    switch language?.lowercased() {
    case "dockerfile": return ("Dockerfile", false)
    case "makefile": return ("Makefile", false)
    default: return ("untitled." + (known ?? "md"), known == nil)
    }
  }

  /// `# calc.py`, `// main.swift`, `<!-- index.html -->` or `-- query.sql` on the first line.
  private static func nameInComment(_ code: String) -> String? {
    guard let line = code.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
          let mark = ["#", "//", "<!--", "--"].first(where: line.hasPrefix) else { return nil }
    var text = line.dropFirst(mark.count)
    if mark == "<!--", text.hasSuffix("-->") { text = text.dropLast(3) }
    return fileName(text.trimmingCharacters(in: .whitespaces))
  }

  /// The first file name in backticks or bold in the last line that `fits`.
  private static func nameInText(_ text: String, fits: (String) -> Bool) -> String? {
    guard let line = text.split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
    return line.matches(of: /`([^`]+)`|\*\*([^*]+)\*\*/).lazy
      .compactMap { ($0.output.1 ?? $0.output.2).flatMap { fileName(String($0)) } }.first(where: fits)
  }

  /// The text if all of it is a file name, without any folders before it.
  private static func fileName(_ text: String) -> String? {
    guard text.wholeMatch(of: /[\w.\/-]+/) != nil, let last = text.split(separator: "/").last.map(String.init) else { return nil }
    return SaveFileType.plainNames.contains(last) || last.wholeMatch(of: /[\w.-]*\w\.[A-Za-z]\w*/) != nil ? last : nil
  }

  /// A reply's file name, without an extension: its first heading, else its first line.
  static func reply(_ markdown: String) -> String {
    let blocks = ChatMarkdown.blocks(withoutFileNotice(markdown)).filter { !ChatMarkdownStyle.isThematicBreak($0) }
    let block = blocks.first { ChatMarkdownStyle.headingLevel($0) != nil } ?? blocks.first
    let line = block.flatMap { String($0.text.characters).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) } }
    let name = cut((line ?? "").replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces), to: 40)
    return name.isEmpty ? "Enigma reply" : name
  }

  /// A File Mode reply without the line Enigma puts first when nothing changed, which isn't the answer's.
  static func withoutFileNotice(_ reply: String) -> String {
    reply.hasPrefix(LocalFileAgent.unchangedNotice) ? String(reply.dropFirst(LocalFileAgent.unchangedNotice.count)) : reply
  }
}
