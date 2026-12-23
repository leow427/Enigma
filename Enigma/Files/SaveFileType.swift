import Foundation

// F39 declarations only: the acceptance tests in EnigmaTests/Acceptance compile against these, and
// nothing in the app uses them yet. Each returns a value that is wrong on purpose.

/// How a file name's type is saved (spec §4).
enum SaveFileType: Equatable, Sendable {
  enum Location: Sendable, CaseIterable { case enigmaFolder, attachedFolder }

  case text, docx, pdf, rtf
  /// Saved as `.md` instead. The reason is shown on the card and told to the model.
  case markdownFallback(reason: String)

  /// Text types macOS doesn't know.
  static let extraTextExtensions: Set<String> = []

  static func resolve(name: String, in location: Location) -> SaveFileType { .markdownFallback(reason: "Not built yet.") }

  /// The extension for a code block's language tag, or nil for a tag Enigma doesn't know.
  static func `extension`(forLanguage tag: String) -> String? { nil }
}

/// What a saved file is called (spec §5).
enum SaveName {
  static func cleaned(_ name: String) -> String { "" }

  /// A code block's file name, with its extension. `textAbove` is the reply's text just before the block.
  static func code(_ code: String, language: String?, textAbove: String?) -> String { "" }

  /// A reply's file name, without an extension.
  static func reply(_ markdown: String) -> String { "" }
}
