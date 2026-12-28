import AppKit

/// The text of a Word file (F44). AppKit turns it into text but never sees the file itself: it gets a
/// new package made here, with the document's own XML and nothing else. So no picture, embedded object,
/// template or link is there to load, whatever the file asks for.
enum WordText {
  /// For all the parts together. AppKit took 1 s and 160 MB for 32 MiB of ordinary paragraphs on an
  /// M5 Pro, and 3.2 s for 32 MiB of empty ones, the slowest found.
  static let unpackedLimit = 32 * 1_024 * 1_024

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
    let (package, leftOut): (Data, [String])
    do { (package, leftOut) = try cleanPackage(data, unpackedLimit: unpackedLimit) }
    catch ZipFile.Problem.tooLarge { throw tooLarge }
    catch ZipFile.Problem.encrypted { throw locked }
    catch { throw damaged }
    let read = autoreleasepool {
      try? NSAttributedString(data: package, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                              documentAttributes: nil).string
    }
    guard let read else { throw damaged }
    // Line and page breaks become lines, and what stands for a picture goes.
    let text = String(String.UnicodeScalarView(read.unicodeScalars.compactMap { scalar in
      switch scalar {
      case "\u{2028}", "\u{000C}": "\n"
      case "\u{FFFC}": nil
      default: scalar
      }
    }))
    guard text.contains(where: { !$0.isWhitespace }) else { throw empty }
    return (text, leftOut)
  }

  /// AppKit gives the same text with or without the styles, numbering, headers, footers, footnotes and
  /// endnotes, so only the document itself goes in.
  static func cleanPackage(_ data: Data, unpackedLimit: Int = unpackedLimit) throws -> (data: Data, leftOut: [String]) {
    let file = try ZipFile(data)
    var allowance = unpackedLimit
    guard let links = try file.contents("_rels/.rels", allowance: &allowance), let path = MainPart.path(in: try xml(links)),
          let part = try file.contents(path, allowance: &allowance) else { throw ZipFile.Problem.damaged }
    let document = try xml(part)
    let folder = (path.lowercased() as NSString).deletingLastPathComponent
    let names = file.names.filter { ($0 as NSString).deletingLastPathComponent == folder && $0.hasSuffix(".xml") }
    let leftOut = try ["headers", "footers", "footnotes", "endnotes", "comments"].filter { kind in
      try names.contains { name in
        // Word numbers headers and footers, such as header2.xml.
        let part = ((name as NSString).lastPathComponent as NSString).deletingPathExtension.trimmingCharacters(in: .decimalDigits)
        guard part == kind || part + "s" == kind else { return false }
        do { return try file.contents(name, allowance: &allowance).map(hasWords) ?? false }
        catch ZipFile.Problem.tooLarge { return true }
        // The document can be read all the same.
        catch is ZipFile.Problem { return false }
      }
    }
    let package = "http://schemas.openxmlformats.org/package/2006/"
    let types = Data((declaration + """
      <Types xmlns="\(package)content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
      <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
      """).utf8)
    let main = Data((declaration + """
      <Relationships xmlns="\(package)relationships"><Relationship Id="rId1" \
      Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
      """).utf8)
    return (ZipFile.packed([("[Content_Types].xml", types), ("_rels/.rels", main), ("word/document.xml", document)]), leftOut)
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

  /// Whether a part has any text: Word writes a footnotes part that holds only its separators.
  private static func hasWords(_ part: Data) -> Bool {
    String(decoding: part, as: UTF8.self).range(of: #"<(?:[\w.-]+:)?t(?:\s[^<>]*)?>\s*[^\s<]"#, options: .regularExpression) != nil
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
}
