import Foundation

/// The text of a Word file (F44), taken from the document's own XML. Nothing else in the file is opened, so no
/// picture, embedded object, template or link is loaded. AppKit reads Word files too, but a file of 560 bytes
/// can crash it or keep it busy for good.
enum WordText {
  /// For all the parts together.
  static let unpackedLimit = 32 * 1_024 * 1_024
  /// The list of what the package holds is a few lines long. `XMLParser` reads it, and some shapes are slow for it.
  private static let linksLimit = 100_000

  static let tooLarge = FileModeError.operation("This Word file is too large to read: its text takes more than \(unpackedLimit / 1_048_576) MB. A copy with only the part needed can be read.")
  static let damaged = FileModeError.operation("This Word file can’t be opened. It may be damaged.")
  static let locked = FileModeError.operation("This Word file is locked with a password. It can be read once it’s saved without one.")
  static let olderFormat = FileModeError.operation("This file is in Word’s older format, whatever its name says. Save it as .docx or PDF in Word to read it.")
  static let empty = FileModeError.operation("This Word file has no text. If it holds pictures, they can’t be read.")

  /// The text, and which of the file's other texts aren't in it, such as "footnotes".
  static func text(_ data: Data, unpackedLimit: Int = unpackedLimit) throws -> (text: String, leftOut: [String]) {
    // Word locks a file by wrapping it in its older container, which also holds a renamed .doc.
    if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
      throw data.range(of: "WordDocument".data(using: .utf16LittleEndian)!) == nil ? locked : olderFormat
    }
    let read: String, leftOut: [String]
    do {
      let found = try parts(data, unpackedLimit: unpackedLimit)
      leftOut = found.leftOut
      let body = try Body(reading: found.document)
      guard body.root == "document" else { throw ZipFile.Problem.damaged }
      read = String(decoding: body.text, as: UTF8.self)
    }
    catch ZipFile.Problem.tooLarge { throw tooLarge }
    catch ZipFile.Problem.encrypted { throw locked }
    catch let stopped as CancellationError { throw stopped }
    catch { throw damaged }
    // A typed line break becomes a line, and what stands for a picture goes.
    let text = String(String.UnicodeScalarView(read.unicodeScalars.compactMap { scalar in
      switch scalar {
      case "\u{2028}": "\n"
      case "\u{FFFC}": nil
      default: scalar
      }
    }))
    guard text.contains(where: { !$0.isWhitespace }) else { throw empty }
    return (text, leftOut)
  }

  /// The document's XML, and which of the file's other texts have words.
  private static func parts(_ data: Data, unpackedLimit: Int) throws -> (document: Data, leftOut: [String]) {
    let file = try ZipFile(data)
    var allowance = unpackedLimit
    guard let links = try file.contents("_rels/.rels", allowance: &allowance), links.count <= linksLimit, let path = MainPart.path(in: try xml(links)),
          let part = try file.contents(path, allowance: &allowance) else { throw ZipFile.Problem.damaged }
    let document = try xml(part)
    let folder = (path.lowercased() as NSString).deletingLastPathComponent
    let names = file.names.filter { ($0 as NSString).deletingLastPathComponent == folder && $0.hasSuffix(".xml") }
    let leftOut = try ["headers", "footers", "footnotes", "endnotes", "comments"].filter { kind in
      try names.contains { name in
        // Word numbers headers and footers, such as header2.xml.
        let part = ((name as NSString).lastPathComponent as NSString).deletingPathExtension.trimmingCharacters(in: .decimalDigits)
        guard part == kind || part + "s" == kind else { return false }
        // Word writes a footnotes part that holds only its separators.
        do { return try file.contents(name, allowance: &allowance).map { try Body(reading: try xml($0)).text.contains { $0 > 0x20 } } ?? false }
        catch ZipFile.Problem.tooLarge { return true }
        // The document can be read all the same.
        catch is ZipFile.Problem { return false }
      }
    }
    return (document, leftOut)
  }

  private static let declaration = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#

  /// The part as UTF-8 that says it is UTF-8, so that no parser reads it as anything but what was checked
  /// here. Office never writes a document type or an entity: they load files and can fill memory.
  private static func xml(_ data: Data) throws -> Data {
    let isWide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
    guard var text = String(data: data, encoding: isWide ? .utf16 : .utf8), !text.utf8.contains(0) else { throw ZipFile.Problem.damaged }
    if text.hasPrefix("\u{feff}") { text.removeFirst() }
    if text.hasPrefix("<?xml") {
      guard let end = text.range(of: "?>") else { throw ZipFile.Problem.damaged }
      text.removeSubrange(..<end.upperBound)
    }
    let result = Data((declaration + text).utf8)
    guard ["<!DOCTYPE", "<!ENTITY"].allSatisfy({ result.range(of: Data($0.utf8)) == nil }) else { throw ZipFile.Problem.damaged }
    return result
  }

  /// Finds the document's path in the package's own relationships: Word on the web calls it document2.xml.
  private final class MainPart: NSObject, XMLParserDelegate {
    private var path: String?

    static func path(in links: Data) -> String? {
      let found = MainPart(), parser = XMLParser(data: links)
      parser.shouldResolveExternalEntities = false
      parser.delegate = found
      parser.parse()
      return found.path
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
      guard path == nil, name.split(separator: ":").last == "Relationship", attributes["TargetMode"] != "External",
            attributes["Type"]?.hasSuffix("/officeDocument") == true, let target = attributes["Target"] else { return }
      path = target.hasPrefix("/") ? String(target.dropFirst()) : target
    }
  }

  /// The words in the order the file has them, with a line for each paragraph. One pass over the bytes, which
  /// needs only the names of the tags, so no file takes longer than its size. `XMLParser` can take minutes over
  /// a tag with many thousands of attributes, and Stop can't end it there.
  private struct Body {
    private let xml: [UInt8]
    /// As UTF-8.
    private(set) var text: [UInt8] = []
    /// The name of the tag around everything.
    private(set) var root: String?
    /// The names of the tags that are open.
    private var open: [Range<Int>] = []
    private var isInText = false
    /// How deep this is inside something that isn't read.
    private var skipped = 0
    /// For each choice of ways to show something, how much text there was before it.
    private var choices: [Int] = []

    init(reading part: Data) throws {
      xml = [UInt8](part)
      try read()
    }

    private mutating func read() throws {
      var place = 0
      while place < xml.count {
        try Task.checkCancellation()
        if xml[place] != UInt8(ascii: "<") {
          let end = xml[place...].firstIndex(of: UInt8(ascii: "<")) ?? xml.count
          // Only space may stand outside the document.
          guard !open.isEmpty || xml[place..<end].allSatisfy({ $0 <= 0x20 }) else { throw ZipFile.Problem.damaged }
          if isInText, skipped == 0 { try add(xml[place..<end]) }
          place = end
        } else if has("<!--", at: place) {
          place = try self.end(of: "-->", from: place + 4)
        } else if has("<![CDATA[", at: place) {
          let end = try self.end(of: "]]>", from: place + 9)
          if isInText, skipped == 0 { text += xml[(place + 9)..<(end - 3)] }
          place = end
        } else if has("<?", at: place) {
          place = try self.end(of: "?>", from: place + 2)
        } else {
          place = try tag(at: place)
        }
      }
      guard root != nil, open.isEmpty else { throw ZipFile.Problem.damaged }
    }

    /// Reads one tag, and gives the place after it.
    private mutating func tag(at place: Int) throws -> Int {
      let isClosing = has("</", at: place), start = place + (isClosing ? 2 : 1)
      let nameEnd = xml[start...].firstIndex { $0 <= 0x20 || $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: ">") } ?? xml.count
      // A value in quotation marks may hold a ">".
      var end = nameEnd, quote: UInt8?
      while end < xml.count, quote != nil || xml[end] != UInt8(ascii: ">") {
        if let mark = quote { if xml[end] == mark { quote = nil } }
        else if xml[end] == UInt8(ascii: "\"") || xml[end] == UInt8(ascii: "'") { quote = xml[end] }
        end += 1
      }
      guard end < xml.count, start < nameEnd else { throw ZipFile.Problem.damaged }
      // `p` for `w:p`: a file may use any prefix.
      let full = xml[start..<nameEnd], local = full.firstIndex(of: UInt8(ascii: ":")).map { full[($0 + 1)...] } ?? full
      let name = String(decoding: local, as: UTF8.self)
      if isClosing {
        guard let opened = open.popLast(), xml[opened] == full else { throw ZipFile.Problem.damaged }
        closed(name)
      } else {
        guard !open.isEmpty || root == nil else { throw ZipFile.Problem.damaged }
        opened(name)
        if xml[end - 1] == UInt8(ascii: "/") { closed(name) } else { open.append(start..<nameEnd) }
      }
      return end + 1
    }

    private mutating func opened(_ name: String) {
      if root == nil { root = name }
      guard skipped == 0 else { skipped += 1; return }
      switch name {
      case "t": isInText = true
      case "tab", "ptab": text.append(UInt8(ascii: "\t"))
      case "br", "cr": text.append(UInt8(ascii: "\n"))
      case "noBreakHyphen": text.append(UInt8(ascii: "-"))
      // A text box sits inside a paragraph, and has its own.
      case "txbxContent": if let last = text.last, last != UInt8(ascii: "\n") { text.append(UInt8(ascii: "\n")) }
      case "AlternateContent": choices.append(text.count)
      // A text box comes in two ways, and one is enough. An emoji's first way is a symbol, without its text.
      case "Choice", "Fallback": if let start = choices.last, text.count > start { skipped = 1 }
      // Settings such as tab stops, text deleted or moved away while changes are tracked, and equations: without
      // its layout a half would read as 12.
      case "pPr", "del", "moveFrom", "oMath": skipped = 1
      default: break
      }
    }

    private mutating func closed(_ name: String) {
      guard skipped == 0 else { skipped -= 1; return }
      switch name {
      case "t": isInText = false
      case "p": text.append(UInt8(ascii: "\n"))
      case "AlternateContent": choices.removeLast()
      default: break
      }
    }

    /// Text, with what stands for a character, such as `&amp;` or `&#233;`, as that character.
    private mutating func add(_ characters: ArraySlice<UInt8>) throws {
      var rest = characters
      while let start = rest.firstIndex(of: UInt8(ascii: "&")) {
        text += rest[..<start]
        guard let end = rest[start...].prefix(12).firstIndex(of: UInt8(ascii: ";")),
              let character = Self.character(String(decoding: rest[(start + 1)..<end], as: UTF8.self)) else { throw ZipFile.Problem.damaged }
        text += Array(String(character).utf8)
        rest = rest[(end + 1)...]
      }
      text += rest
    }

    private static func character(_ name: String) -> Unicode.Scalar? {
      switch name {
      case "amp": "&"
      case "lt": "<"
      case "gt": ">"
      case "quot": "\""
      case "apos": "'"
      case _ where name.hasPrefix("#"):
        // XML allows no other control characters.
        (name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst()))
          .flatMap { $0 >= 0x20 || [9, 10, 13].contains($0) ? Unicode.Scalar($0) : nil }
      default: nil
      }
    }

    private func has(_ mark: StaticString, at place: Int) -> Bool {
      place + mark.utf8CodeUnitCount <= xml.count && (0..<mark.utf8CodeUnitCount).allSatisfy { xml[place + $0] == mark.utf8Start[$0] }
    }

    /// The place after the next `mark`.
    private func end(of mark: StaticString, from start: Int) throws -> Int {
      guard start <= xml.count, let found = (start..<xml.count).first(where: { has(mark, at: $0) }) else { throw ZipFile.Problem.damaged }
      return found + mark.utf8CodeUnitCount
    }
  }
}
