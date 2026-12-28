import AppKit

/// Converts document bytes after WorkspaceAccess has authorized and read them. This layer never
/// opens URLs or external resources; both agents edit the same decoded text and journal raw bytes.
enum WorkspaceDocument {
  /// Formats with their own structure: plain text under one of these names is a file that doesn't open.
  /// `key` is also a common name for a text key, so only a new one is refused.
  static let structuredExtensions: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
    "png", "jpg", "jpeg", "gif", "heic", "tif", "tiff", "webp", "bmp"]

  static func isStructured(path: String) -> Bool { structuredExtensions.contains((path as NSString).pathExtension.lowercased()) }

  static func isRTF(path: String, data: Data? = nil) -> Bool {
    (path as NSString).pathExtension.lowercased() == "rtf" || data?.starts(with: Data(#"{\rtf"#.utf8)) == true
  }

  static func text(path: String, data: Data) throws -> String {
    if isRTF(path: path, data: data) { return try richText(data, editing: false).0.string }
    guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
      throw FileModeError.unsupportedText
    }
    return text
  }

  static func isPDF(path: String) -> Bool { path.lowercased().hasSuffix(".pdf") }
  static func isWord(path: String) -> Bool { path.lowercased().hasSuffix(".docx") }

  /// PDFs and Word files hold pictures too, and are only read.
  static func readLimit(path: String) -> Int {
    isPDF(path: path) || isWord(path: path) ? WorkspaceAccess.pdfLimit : WorkspaceAccess.fileLimit
  }

  /// What to do with a document File Mode can't read, or nil for any other file (F44).
  static func exportAdvice(path: String) -> FileModeError? {
    switch (path as NSString).pathExtension.lowercased() {
    case "doc": .operation("File Mode can’t read Word’s older format. Open it in Word or Pages and save it as .docx or PDF.")
    case "xls", "xlsx": .operation("File Mode can’t read Excel files. Export it as CSV or PDF.")
    case "numbers": .operation("File Mode can’t read Numbers files. Export it as CSV or PDF.")
    case "ppt", "pptx": .operation("File Mode can’t read PowerPoint files. Export it as PDF.")
    case "key": .operation("File Mode can’t read Keynote files. Export it as PDF.")
    case "pages": .operation("File Mode can’t read Pages files. Export it as Word or PDF.")
    default: nil
    }
  }

  private static let copyAdvice = "To make a new file with the change, call save_edited_copy with this path, the text to replace as old_text and its replacement as new_text. Use create_file only for a document with other contents, such as a .docx, .pdf or .rtf."

  /// Why this document can't be edited, or nil if its name isn't one of an Office, iWork or PDF file.
  static func editRefusal(path: String) -> FileModeError? {
    if isWord(path: path) {
      return .notEditable("No file was changed. A Word file can be read but not edited, because that could lose its formatting. \(copyAdvice)")
    }
    if isPDF(path: path) {
      return .notEditable("No file was changed. A PDF can be read but not edited. \(copyAdvice)")
    }
    guard exportAdvice(path: path) != nil else { return nil }
    return .notEditable("No file was changed. Enigma can’t edit Office or iWork files. Offer to make a new file with create_file instead, such as a .docx, .pdf, .rtf or .csv.")
  }

  /// Where a new file at this path really goes: a type Enigma can't make, or one that runs when
  /// opened, becomes Markdown (F39). A name without an extension, such as `.prettierignore`, stays as
  /// asked: projects have many (owner, 2026-12-23).
  static func newFilePath(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    guard !SaveFileType.suffix(of: name).isEmpty,
          case .markdownFallback = SaveFileType.resolve(name: name, in: .attachedFolder) else { return path }
    return SaveFileType.markdownName(for: path)
  }

  static func create(path: String, content: String) throws -> Data {
    try validateContent(content)
    let type = SaveFileType.resolve(name: (path as NSString).lastPathComponent, in: .attachedFolder)
    if type == .docx || type == .pdf { return try SaveDocumentRenderer.document(type, markdown: content) }
    guard !isStructured(path: path) else { throw FileModeError.unsupportedNewFile }
    if isRTF(path: path) {
      return try encode(NSAttributedString(string: content), attributes: [:])
    }
    return Data(content.utf8)
  }

  /// Refuses a document's format before anything asks for its text, which can't be read.
  static func checkEditable(path: String, data: Data) throws {
    guard !isRTF(path: path, data: data), isStructured(path: path) else { return }
    if path.lowercased().hasSuffix(".key"), !data.contains(0) { return }
    throw editRefusal(path: path) ?? .unsupportedNewFile
  }

  static func edit(path: String, data: Data, oldText: String? = nil, content: String, strictPatch: Bool = false) throws -> Data {
    try validateContent(content)
    if isRTF(path: path, data: data) {
      let (document, attributes) = try richText(data, editing: true)
      let original = document.string
      let range: NSRange
      let replacement: String
      if let oldText {
        range = try uniqueRange(oldText, in: original)
        if strictPatch { try validatePatchBoundary(oldText, replacement: content, range: range, in: original) }
        replacement = content
      } else {
        if original == content { return data }
        // Full replacements preserve unchanged leading/trailing formatting. Prefer targeted
        // patches for separate edits; replacement text inherits the style at the changed range.
        let prefix = zip(original, content).prefix { $0 == $1 }.count
        let suffix = zip(original.dropFirst(prefix).reversed(), content.dropFirst(prefix).reversed())
          .prefix { $0 == $1 }.count
        let start = original.index(original.startIndex, offsetBy: prefix)
        let end = original.index(original.endIndex, offsetBy: -suffix)
        range = NSRange(start..<end, in: original)
        replacement = String(content.dropFirst(prefix).dropLast(suffix))
      }
      if (original as NSString).substring(with: range) == replacement { return data }
      document.replaceCharacters(in: range, with: replacement)
      return try encode(document, attributes: attributes)
    }
    try checkEditable(path: path, data: data)
    let original = try text(path: path, data: data)
    let mark = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data([0xEF, 0xBB, 0xBF]) : Data()
    let content = matchingLineBreaks(content, in: original)
    if let oldText {
      let range = try uniqueRange(oldText, in: original)
      if strictPatch { try validatePatchBoundary(oldText, replacement: content, range: range, in: original) }
      return mark + Data((original as NSString).replacingCharacters(in: range, with: content).utf8)
    }
    return (content.hasPrefix("\u{feff}") ? Data() : mark) + Data(content.utf8)
  }

  /// Models send LF; a file whose breaks are all CRLF keeps them.
  static func matchingLineBreaks(_ value: String, in original: String) -> String {
    let file = Array(original.utf8)
    guard !value.utf8.contains(13), file.contains(13),
          !file.indices.contains(where: { file[$0] == 10 ? ($0 == 0 || file[$0 - 1] != 13) : file[$0] == 13 && ($0 + 1 == file.count || file[$0 + 1] != 10) }) else { return value }
    return value.replacingOccurrences(of: "\n", with: "\r\n")
  }

  private static func validateContent(_ content: String) throws {
    guard content.utf8.count <= WorkspaceAccess.fileLimit else { throw FileModeError.tooLarge }
    guard !content.utf8.contains(0) else { throw FileModeError.invalidArguments }
  }

  /// Local inline edits cannot silently add line breaks or copy the next unchanged line. A
  /// deliberate structural edit remains expressible by matching the full affected lines.
  private static func validatePatchBoundary(_ old: String, replacement: String, range: NSRange, in text: String) throws {
    guard old != replacement else { return }
    let value = text as NSString
    let end = NSMaxRange(range)
    func newline(_ value: UInt16) -> Bool { value == 10 || value == 13 }
    if old.utf16.filter(newline).count != replacement.utf16.filter(newline).count {
      let startsLine = range.location == 0 || newline(value.character(at: range.location - 1))
      let endsLine = end == value.length || newline(value.character(at: end - 1))
      guard startsLine && endsLine else { throw FileModeError.patchBoundary }
    }
    if let last = old.utf16.last, newline(last), end < value.length {
      let nextLine = String(value.substring(from: end).prefix { $0 != "\n" && $0 != "\r" })
      if !nextLine.trimmingCharacters(in: .whitespaces).isEmpty,
         [nextLine, nextLine + "\n", nextLine + "\r\n"].contains(where: replacement.hasSuffix) {
        throw FileModeError.patchBoundary
      }
    }
  }

  private static func uniqueRange(_ old: String, in text: String) throws -> NSRange {
    let value = text as NSString
    var options: NSString.CompareOptions = .literal
    var first = value.range(of: old, options: options)
    if first.location == NSNotFound, !old.isEmpty {
      // The same letters stored as different Unicode sequences.
      let loose = value.range(of: old)
      if loose.location != NSNotFound, value.substring(with: loose) == old { first = loose; options = [] }
    }
    guard !old.isEmpty else { throw FileModeError.invalidArguments }
    guard first.location != NSNotFound else { throw FileModeError.patchNotFound }
    let rest = NSRange(location: first.location + 1, length: value.length - first.location - 1)
    guard value.range(of: old, options: options, range: rest).location == NSNotFound else {
      throw FileModeError.patchAmbiguous
    }
    return first
  }

  private static func richText(_ data: Data, editing: Bool) throws
    -> (NSMutableAttributedString, [NSAttributedString.DocumentAttributeKey: Any]) {
    guard data.count <= WorkspaceAccess.fileLimit else { throw FileModeError.tooLarge }
    guard data.starts(with: Data(#"{\rtf"#.utf8)) else {
      throw FileModeError.operation("This RTF file is not valid rich text. Open and save it in TextEdit before trying again.")
    }
    // Cocoa's RTF exporter omits attachments. Do not discard images, embedded objects or
    // dynamic fields that a text-only edit cannot faithfully round-trip.
    if editing && String(decoding: data, as: UTF8.self)
      .range(of: #"\\(pict|object|objdata|shp|field|trowd)\b"#, options: .regularExpression) != nil {
      throw FileModeError.operation("This RTF contains embedded content or a complex layout that File Mode cannot preserve. Use a text-only copy to edit it.")
    }
    var attributes: NSDictionary?
    guard let document = NSMutableAttributedString(rtf: data, documentAttributes: &attributes) else {
      throw FileModeError.operation("This RTF file could not be read. Open and save it in TextEdit before trying again.")
    }
    guard document.string.utf8.count <= WorkspaceAccess.fileLimit else { throw FileModeError.tooLarge }
    return (document, attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:])
  }

  private static func encode(_ document: NSAttributedString,
                             attributes: [NSAttributedString.DocumentAttributeKey: Any]) throws -> Data {
    guard let data = document.rtf(from: NSRange(location: 0, length: document.length), documentAttributes: attributes),
          data.count <= WorkspaceAccess.fileLimit else { throw FileModeError.tooLarge }
    // Reject serializer failures before the workspace snapshot/write transaction starts.
    guard try richText(data, editing: false).0.string == document.string else {
      throw FileModeError.operation("The RTF edit could not be saved faithfully. The original file has been kept.")
    }
    return data
  }
}

/// What File Mode reads from a file.
struct DocumentText: Equatable, Sendable {
  /// For the model. It also says which pages of a scan have no words or weren't read.
  let text: String
  /// What isn't in it, such as "footnotes".
  var leftOut: [String] = []
  /// Only what the document itself says, for a copy of it. Nil when too many of its pages are pictures to read.
  let ownWords: String?

  init(_ text: String, leftOut: [String] = []) { self.init(text: text, leftOut: leftOut, ownWords: text) }

  init(text: String, leftOut: [String] = [], ownWords: String?) {
    self.text = text
    self.leftOut = leftOut
    self.ownWords = ownWords
  }
}
