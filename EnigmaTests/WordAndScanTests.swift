import AppKit
import PDFKit
import XCTest
import zlib
@testable import Enigma

/// The zip reader and the text of a Word file (F44). These need neither files nor the app.
final class WordTextTests: XCTestCase {
  func testAZipGivesBackWhatWasPacked() throws {
    let file = try ZipFile(ZipFile.packed([("a.txt", Data("one".utf8)), ("Folder/B.txt", Data())]))
    var allowance = 10
    XCTAssertEqual(try file.contents("A.TXT", allowance: &allowance), Data("one".utf8), "Names are compared without capitals")
    XCTAssertEqual(try file.contents("folder/b.txt", allowance: &allowance), Data())
    XCTAssertNil(try file.contents("c.txt", allowance: &allowance))
    XCTAssertEqual(allowance, 7)
  }

  func testTheLimitCoversAllThePartsTogether() throws {
    let file = try ZipFile(ZipFile.packed([("a", Data(count: 6)), ("b", Data(count: 6))]))
    var allowance = 10
    _ = try file.contents("a", allowance: &allowance)
    XCTAssertThrowsError(try file.contents("b", allowance: &allowance)) { XCTAssertEqual($0 as? ZipFile.Problem, .tooLarge) }
  }

  /// What a damaged part unpacks counts too. Otherwise a file with hundreds of them keeps this Mac busy.
  func testDamagedPartsUseUpTheLimitToo() throws {
    let words = Data(repeating: 0x61, count: 100_000), packed = try (words as NSData).compressed(using: .zlib) as Data
    var data = ZipFile.packed([("a", packed), ("b", packed.dropLast(4)), ("c", packed)])
    // Said to be packed, under the packed bytes' own checksum: they unpack, and then don't match.
    for entry in data.ranges(of: Data([0x50, 0x4B, 0x01, 0x02])) { data[entry.lowerBound + 10] = 8 }
    let file = try ZipFile(data)
    var allowance = 250_000
    XCTAssertThrowsError(try file.contents("a", allowance: &allowance)) { XCTAssertEqual($0 as? ZipFile.Problem, .damaged) }
    XCTAssertEqual(allowance, 150_000)
    XCTAssertThrowsError(try file.contents("b", allowance: &allowance), "Cut off") { XCTAssertEqual($0 as? ZipFile.Problem, .damaged) }
    XCTAssertLessThan(allowance, 100_000)
    XCTAssertThrowsError(try file.contents("c", allowance: &allowance)) { XCTAssertEqual($0 as? ZipFile.Problem, .tooLarge) }
  }

  func testAZipThatLiesIsRefused() throws {
    let good = ZipFile.packed([("a", Data("first".utf8)), ("b", Data("second".utf8))])
    let directory = try XCTUnwrap(good.range(of: Data([0x50, 0x4B, 0x01, 0x02]))?.lowerBound), end = good.count - 22
    let second = directory + 47
    // What is changed, where, and to which bytes.
    let cases: [(String, Int, [UInt8], ZipFile.Problem)] = [
      ("an offset outside the file", directory + 42, [0xFF, 0xFF, 0xFF, 0xFF], .damaged),
      ("an offset into the directory", directory + 42, [UInt8(directory), 0, 0, 0], .damaged),
      ("a packed size past the end", directory + 20, [0xFF, 0xFF, 0xFF, 0x7F], .damaged),
      ("two entries over the same bytes", second + 42, [0, 0, 0, 0], .damaged),
      ("a count beyond the directory", end + 10, [0xFF, 0xFF], .damaged),
      ("a directory outside the file", end + 16, [0xFF, 0xFF, 0xFF, 0xFF], .damaged),
      ("a directory longer than the file", end + 12, [0xFF, 0xFF, 0xFF, 0xFF], .damaged),
      ("an endless name", directory + 28, [0xFF, 0xFF], .damaged),
      ("a wrong checksum", directory + 16, [1, 2, 3, 4], .damaged),
      ("an unknown way of packing", directory + 10, [99, 0], .damaged),
      ("stored text said to be packed", directory + 10, [8, 0], .damaged),
      ("a long name in its own header", 26, [0xFF, 0xFF], .damaged),
      ("no header of its own", 0, [0], .damaged),
      ("a password", directory + 8, [1, 0], .encrypted),
    ]
    for (name, place, bytes, problem) in cases {
      var data = good
      data.replaceSubrange(place..<(place + bytes.count), with: bytes)
      XCTAssertThrowsError(try Self.first(in: data), name) { XCTAssertEqual($0 as? ZipFile.Problem, problem, name) }
    }
    XCTAssertThrowsError(try Self.first(in: ZipFile.packed([("a", Data("1".utf8)), ("A", Data("2".utf8))])), "The same name twice")
  }

  /// Nothing a file holds may crash the app: every cut, then thousands of changed bytes.
  func testNoDamageCrashesTheReader() throws {
    let good = Self.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>", extra: [("word/footnotes.xml", "<w:t>x</w:t>")])
    XCTAssertEqual(try WordText.text(good).leftOut, ["footnotes"])
    for length in 0..<good.count { XCTAssertThrowsError(try WordText.text(good.prefix(length))) }
    var state: UInt64 = 44
    func random(_ limit: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int(state >> 33) % limit
    }
    for _ in 0..<4_000 {
      var data = good
      for _ in 0...random(3) { data[random(data.count)] = [0, 1, 0x7F, 0x80, 0xFF, UInt8(random(256))][random(6)] }
      _ = try? WordText.text(data)
    }
  }

  func testOnlyTheDocumentsOwnWordsAreRead() throws {
    let link = #"<Relationship Id="rId9" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="http://example.com/a.png" TargetMode="External"/>"#
    let data = Self.word(#"<w:p><w:r><w:t>Words</w:t></w:r></w:p>"#, extra: [("word/_rels/document.xml.rels", "<Relationships>\(link)</Relationships>"),
      ("word/media/image1.png", "picture"), ("word/embeddings/oleObject1.bin", "object"), ("word/styles.xml", "<w:styles><w:t>Style</w:t></w:styles>")])
    let read = try WordText.text(data)
    XCTAssertEqual(read.text, "Words\n")
    XCTAssertEqual(read.leftOut, [])
  }

  /// A paragraph or a table cell is a line. Each of these is what a person sees in Word, without its layout.
  func testWhatEachPartOfADocumentGives() throws {
    func run(_ text: String) -> String { "<w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r>" }
    func cell(_ text: String) -> String { "<w:tc><w:tcPr/><w:p>\(run(text))</w:p></w:tc>" }
    let box = "<w:txbxContent><w:p>\(run("Boxed"))</w:p></w:txbxContent>"
    let cases: [(String, String, String)] = [
      ("paragraphs", "<w:p>\(run("One"))</w:p><w:p/><w:p>\(run(" two "))\(run("three"))</w:p>", "One\n\n two three\n"),
      ("another prefix", "<x:p><x:r><x:t>One</x:t></x:r></x:p>", "One\n"),
      ("tabs and breaks", "<w:p><w:pPr><w:tabs><w:tab w:pos=\"720\"/></w:tabs></w:pPr><w:r><w:t>a</w:t><w:tab/><w:t>b</w:t><w:br/><w:t>c</w:t><w:br w:type=\"page\"/><w:t>d</w:t></w:r></w:p>", "a\tb\nc\nd\n"),
      ("hyphens", "<w:p><w:r><w:t>co</w:t><w:noBreakHyphen/><w:t>op</w:t><w:softHyphen/><w:t>s</w:t></w:r></w:p>", "co-ops\n"),
      ("a table", "<w:tbl><w:tr>\(cell("1"))\(cell("2"))</w:tr><w:tr>\(cell("3"))\(cell("4"))</w:tr></w:tbl><w:p>\(run("After"))</w:p>", "1\n2\n3\n4\nAfter\n"),
      ("tracked changes", "<w:p><w:del><w:r><w:delText>gone</w:delText><w:tab/></w:r></w:del><w:ins>\(run("new"))</w:ins><w:moveFrom>\(run("moved"))</w:moveFrom></w:p>", "new\n"),
      ("a field and a link", "<w:p><w:r><w:instrText>PAGE</w:instrText></w:r>\(run("4 "))<w:hyperlink>\(run("link"))</w:hyperlink></w:p>", "4 link\n"),
      ("a text box, given in two ways", "<w:p>\(run("Before"))<w:r><mc:AlternateContent><mc:Choice>\(box)</mc:Choice><mc:Fallback>\(box)</mc:Fallback></mc:AlternateContent></w:r>\(run("after"))</w:p>", "Before\nBoxed\nafter\n"),
      ("an emoji, which Word gives as a symbol and as itself", "<w:p>\(run("Done "))<w:r><mc:AlternateContent><mc:Choice Requires=\"w16se\"><w16se:symEx w16se:font=\"Segoe UI Emoji\" w16se:char=\"1F60A\"/></mc:Choice><mc:Fallback><w:t>😊</w:t></mc:Fallback></mc:AlternateContent></w:r>\(run(" ok"))</w:p>", "Done 😊 ok\n"),
      ("a text box only in the second way", "<w:p><w:r><mc:AlternateContent><mc:Choice/><mc:Fallback>\(box)</mc:Fallback></mc:AlternateContent></w:r></w:p>", "Boxed\n\n"),
      ("an equation", "<w:p>\(run("x is "))<m:oMath><m:f><m:num><m:r><m:t>1</m:t></m:r></m:num><m:den><m:r><m:t>2</m:t></m:r></m:den></m:f></m:oMath></w:p>", "x is \n"),
      ("what stands for a character", "<w:p>\(run("a &amp; &lt;b&gt; &quot;c&apos; &#233; &#x9375; <![CDATA[<d> &amp;]]><!-- <w:t>no</w:t> --><?no <w:t>?>"))</w:p>", "a & <b> \"c' é 鍵 <d> &amp;\n"),
      ("a sign for a tag's end in a value", "<w:p w:a=\"/>\" w:b='\"/>'>\(run("One"))</w:p>", "One\n"),
      ("a line separator and a picture's place", "<w:p>\(run("a\u{2028}b\u{FFFC}c"))</w:p>", "a\nbc\n"),
    ]
    for (name, body, expected) in cases { XCTAssertEqual(try WordText.text(Self.word(body)).text, expected, name) }
    for body in ["<w:p><w:r></w:p></w:r>", "<w:p><w:r><w:t>a &nbsp; b</w:t></w:r></w:p>", "<w:p><w:r><w:t>&#xD800;</w:t></w:r></w:p>", "</w:p>",
                 "<w:p><w:r><w:t>a&#0;b</w:t></w:r></w:p>", "<w:p><w:r><w:t>a&#x1B;b</w:t></w:r></w:p>",
                 "<w:p", "<w:p a=\"></w:p>", "<!-- ", "<![CDATA[", "<", "</", "<>", "&"] {
      XCTAssertThrowsError(try WordText.text(Self.word(body + (body == "&" ? "<w:t>&</w:t>" : ""))), body) { XCTAssertEqual($0 as? FileModeError, WordText.damaged, body) }
    }
    for document in ["<html><p><t>Words</t></p></html>", "<document><t>Words</t></document><document/>", "<document><t>Words</t></document>more"] {
      XCTAssertThrowsError(try WordText.text(Self.word(document: Data(document.utf8))), document) { XCTAssertEqual($0 as? FileModeError, WordText.damaged) }
    }
  }

  /// Files made to be slow. AppKit crashed on the first list level or never finished, and took 7 s for the cells;
  /// `XMLParser` took minutes for the attributes.
  func testNoShapeOfFileIsSlow() throws {
    let levels = ["1073741824", "2147483647", "99999999", "&#50;147483647", "-1"].map {
      "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"\($0)\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr><w:r><w:t>x</w:t></w:r></w:p>" }
    let cells = String(repeating: "<w:tc><w:p><w:r><w:t>x</w:t></w:r></w:p></w:tc>", count: 16_000)
    let attributes = (0..<100_000).map { "a\($0)=\"\" " }.joined(), names = (0..<20_000).map { "xmlns:a\($0)=\"u\" " }.joined()
    let cases = [("list levels", levels.joined(), 5), ("a row of cells", "<w:tbl><w:tr>\(cells)</w:tr></w:tbl>", 16_000),
                 ("attributes", "<w:p \(attributes)><w:t>x</w:t></w:p>", 1),
                 ("prefixes", "<w:p \(names)>\(String(repeating: "<a0:r/>", count: 100_000))<w:t>x</w:t></w:p>", 1),
                 ("depth", String(repeating: "<w:p>", count: 50_000) + "<w:t>x</w:t>" + String(repeating: "</w:p>", count: 50_000), 1)]
    for (name, body, count) in cases {
      let started = ContinuousClock.now
      XCTAssertEqual(try WordText.text(Self.word(body)).text.count { $0 == "x" }, count, name)
      XCTAssertLessThan(started.duration(to: .now), .seconds(5), name)
    }
    let links = Data("<Relationships \(attributes)/>".utf8)
    XCTAssertThrowsError(try WordText.text(ZipFile.packed([("_rels/.rels", links)]))) { XCTAssertEqual($0 as? FileModeError, WordText.damaged) }
  }

  func testStopEndsAWordFile() async {
    let data = Self.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>")
    let reading = Task { () -> Bool in
      while !Task.isCancelled { await Task.yield() }
      do { _ = try WordText.text(data); return false } catch { return error is CancellationError }
    }
    reading.cancel()
    let stopped = await reading.value
    XCTAssertTrue(stopped)
  }

  func testADocumentTypeOrEntityIsRefusedInAnyEncoding() throws {
    let bomb = #"<!DOCTYPE d [<!ENTITY a "aaaa">]>"#
    let body = "<w:document \(Self.namespace)><w:body><w:p><w:r><w:t>Words</w:t></w:r></w:p></w:body></w:document>"
    let wide = Data([0xFF, 0xFE]) + (#"<?xml version="1.0" encoding="UTF-16"?>"# + body).data(using: .utf16LittleEndian)!
    XCTAssertTrue(try WordText.text(Self.word(document: wide)).text.contains("Words"), "UTF-16 is allowed")
    for document in [Data((bomb + body).utf8), Data([0xFF, 0xFE]) + (bomb + body).data(using: .utf16LittleEndian)!,
                     (bomb + body).data(using: .utf16LittleEndian)!, Data(("<!ENTITY b SYSTEM \"file:///etc/hosts\">" + body).utf8)] {
      XCTAssertThrowsError(try WordText.text(Self.word(document: document))) { XCTAssertEqual($0 as? FileModeError, WordText.damaged) }
    }
    // A name for an encoding that would hide one is ignored: the bytes are read as they were checked.
    let hidden = Data((#"<?xml version="1.0" encoding="UTF-7"?>"# + "+ADwAIQ-DOCTYPE d+AD4-" + body).utf8)
    XCTAssertThrowsError(try WordText.text(Self.word(document: hidden)))
  }

  func testWordOnTheWebsOtherNameForTheDocumentIsFound() throws {
    let data = Self.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>", path: "word/document2.xml")
    XCTAssertTrue(try WordText.text(data).text.contains("Words"))
  }

  func testWhatIsLeftOutIsNamedOnlyWhenItHasWords() throws {
    let body = "<w:p><w:r><w:t>Words</w:t></w:r></w:p>"
    let separators = "<w:footnotes><w:footnote><w:p><w:r><w:separator/><w:t xml:space=\"preserve\"> </w:t></w:r></w:p></w:footnote></w:footnotes>"
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/footnotes.xml", separators)])).leftOut, [])
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/header1.xml", "<w:hdr><w:p><w:r><w:t>&#32;</w:t></w:r></w:p><!-- <w:t>no</w:t> --></w:hdr>")])).leftOut, [])
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/footnotes.xml", separators), ("word/endnotes.xml", "<w:t>See p. 4</w:t>"),
      ("word/comments.xml", "<w:t xml:space=\"preserve\"> Really?</w:t>")])).leftOut, ["endnotes", "comments"])
  }

  /// A letter's address or number can be there and nowhere else. Word writes up to three of each for a section.
  func testHeadersAndFootersAreNamedOnceHoweverManyThereAre() throws {
    let body = "<w:p><w:r><w:t>Words</w:t></w:r></w:p>", blank = "<w:hdr><w:p/></w:hdr>", words = "<w:hdr><w:p><w:r><w:t>Ref. 1234</w:t></w:r></w:p></w:hdr>"
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/header1.xml", blank), ("word/footer1.xml", blank)])).leftOut, [])
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/header1.xml", blank), ("word/header2.xml", words), ("word/header12.xml", words)])).leftOut, ["headers"])
    XCTAssertEqual(try WordText.text(Self.word(body, extra: [("word/Footer3.xml", words), ("word/header1.xml", words), ("word/comments.xml", words),
      ("word/headerless.xml", words), ("word/old/footnotes.xml", words)])).leftOut, ["headers", "footers", "comments"])
  }

  func testOtherWordProblemsSayWhatTheyAre() throws {
    let container = Data([0xD0, 0xCF, 0x11, 0xE0]) + Data(count: 100)
    for (data, problem) in [(container, WordText.locked), (container + "WordDocument".data(using: .utf16LittleEndian)!, WordText.olderFormat),
                            (Self.word("<w:p/>"), WordText.empty), (Self.word("<w:p>"), WordText.damaged)] {
      XCTAssertThrowsError(try WordText.text(data)) { XCTAssertEqual($0 as? FileModeError, problem) }
    }
    XCTAssertThrowsError(try WordText.text(Self.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>"), unpackedLimit: 200)) {
      XCTAssertEqual($0 as? FileModeError, WordText.tooLarge)
    }
  }

  func testTheScanCacheForgetsChangedAndOldFiles() {
    var cache = ScannedTextCache()
    let first = Data([1]), second = Data([2])
    cache.keep(DocumentText("one"), path: "/a", hash: first)
    cache.keep(nil, path: "/b", hash: first)
    XCTAssertEqual(cache.text(path: "/a", hash: first), .some(DocumentText("one")))
    XCTAssertEqual(cache.text(path: "/b", hash: first), .some(nil), "Known to have no words")
    XCTAssertNil(cache.text(path: "/a", hash: second))
    XCTAssertNil(cache.text(path: "/a", hash: first), "The changed file's old text is gone")
    for index in 0...ScannedTextCache.scanLimit { cache.keep(DocumentText("x"), path: "/\(index)", hash: first) }
    XCTAssertNil(cache.text(path: "/0", hash: first))
    cache.keep(DocumentText(String(repeating: "x", count: ScannedTextCache.sizeLimit)), path: "/big", hash: first)
    XCTAssertNil(cache.text(path: "/5", hash: first))
    XCTAssertNotNil(cache.text(path: "/big", hash: first), "The newest stays")
  }

  private static func first(in data: Data) throws -> Data? {
    var allowance = 1_000
    return try ZipFile(data).contents("a", allowance: &allowance)
  }

  fileprivate static let namespace = #"xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main""#

  fileprivate static func word(_ body: String, path: String = "word/document.xml", extra: [(String, String)] = []) -> Data {
    word(document: Data("<w:document \(namespace)><w:body>\(body)</w:body></w:document>".utf8), path: path, extra: extra)
  }

  private static func word(document: Data, path: String = "word/document.xml", extra: [(String, String)] = []) -> Data {
    let main = #"<Relationships><Relationship Id="r" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="/\#(path)"/></Relationships>"#
    return ZipFile.packed([("_rels/.rels", Data(main.utf8)), (path, document)] + extra.map { ($0.0, Data($0.1.utf8)) })
  }
}

extension ZipFile {
  /// A new zip of these files, uncompressed.
  static func packed(_ files: [(name: String, data: Data)]) -> Data {
    var file = Data(), directory = Data()
    for (name, data) in files {
      let name = Data(name.utf8)
      let shared = field(20, 2) + field(0x0800, 2) + field(0, 2) + field(0, 2) + field(0x0021, 2) + field(Int(data.withUnsafeBytes { crc32_z(0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }), 4)
        + field(data.count, 4) + field(data.count, 4) + field(name.count, 2) + field(0, 2)
      directory += field(0x0201_4B50, 4) + field(20, 2) + shared + field(0, 2) + field(0, 2) + field(0, 2) + field(0, 4)
        + field(file.count, 4) + name
      file += field(0x0403_4B50, 4) + shared + name + data
    }
    let start = file.count
    return file + directory + field(0x0605_4B50, 4) + field(0, 2) + field(0, 2) + field(files.count, 2) + field(files.count, 2)
      + field(directory.count, 4) + field(start, 4) + field(0, 2)
  }

  private static func field(_ value: Int, _ count: Int) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
  }
}

/// The rest of F44's own tests, through the workspace.
extension WorkspaceDocumentTests {
  private func attached(_ files: [String: Data], access: FileAccessLevel = .readWrite, reader: any ScreenOCRReading = PageWords()) throws
    -> (project: URL, tools: AgentFileTools) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let project = root.appendingPathComponent("Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    for (name, data) in files { try data.write(to: project.appendingPathComponent(name)) }
    let workspace = try WorkspaceService(selection: .init(attachments: [.select(project)]), accessLevel: access,
                                         journalDirectory: root.appendingPathComponent("Recovery"), scanReader: reader)
    return (project, AgentFileTools(workspace: workspace, confirm: { _ in true }))
  }

  private static func read(_ name: String, _ tools: AgentFileTools) async -> AgentToolResult {
    var tools = tools
    tools.pageLimit = AgentFileTools.cloudPageLimit
    return await tools.execute(name: "read_file", arguments: .object(["path": .string(name)]))
  }

  private func search(_ query: String, _ tools: AgentFileTools) async throws -> CodexValue {
    let result = await tools.execute(name: "search_files", arguments: .object(["query": .string(query)]))
    return try JSONDecoder().decode(CodexValue.self, from: Data(result.text.utf8))
  }

  /// Pages with the given text. Nil makes one without any, as a scan's.
  private func pages(_ texts: [String?], size: CGSize = CGSize(width: 300, height: 300)) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(origin: .zero, size: size)
    let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
    for text in texts {
      context.beginPDFPage(nil)
      if let text {
        context.textPosition = CGPoint(x: 20, y: 150)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])), context)
      } else {
        context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height / 2))
      }
      context.endPDFPage()
    }
    context.closePDF()
    return data as Data
  }

  func testAWordFilesNotesAreMentionedOnEveryPart() async throws {
    let word = WordTextTests.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>", extra: [("word/footnotes.xml", "<w:t>A source</w:t>"), ("word/comments.xml", "<w:t>Check</w:t>")])
    let (_, tools) = try attached(["Essay.docx": word])
    for offset in [0, 3] {
      let result = await tools.execute(name: "read_file", arguments: .object(["path": .string("Essay.docx"), "offset": .number(Double(offset))]))
      XCTAssertTrue(result.text.contains("This file’s footnotes and comments weren’t read."), result.text)
    }
    let count = await tools.workspace.extractionCount
    XCTAssertEqual(count, 1, "It is unpacked once")
  }

  func testEditingALargeWordFileDoesNotEndTheTask() async throws {
    let large = Data(count: WorkspaceAccess.fileLimit + 1)
    let (project, tools) = try attached(["Big.docx": large, "Big.pdf": large, "Big.key": large, "Small.pages": Data([0x50, 0x4B, 0, 0])])
    for name in ["Big.docx", "Big.pdf", "Big.key", "Small.pages"] {
      let before = try Data(contentsOf: project.appendingPathComponent(name))
      for (tool, arguments) in [("write_file", ["content": CodexValue.string("x")]), ("append_file", ["content": .string("x")]),
                                ("apply_patch", ["old_text": .string("a"), "new_text": .string("b")])] {
        let result = await tools.execute(name: tool, arguments: .object(arguments.merging(["path": .string(name)]) { $1 }))
        XCTAssertFalse(result.success || result.terminal, "\(tool) \(name): \(result.text)")
        XCTAssertTrue(result.isReadOnlyDocument && result.text.hasPrefix("No file was changed.") && result.text.contains("create_file"), result.text)
      }
      XCTAssertEqual(try Data(contentsOf: project.appendingPathComponent(name)), before)
    }
  }

  func testALocalModelMayOfferANewFileAfterARefusedEdit() async throws {
    let word = WordTextTests.word("<w:p><w:r><w:t>Words</w:t></w:r></w:p>")
    let (_, tools) = try attached(["Plan.docx": word, "photo.png": Data([0x89, 0x50, 0, 0])])
    let model = LocalModel(id: "fixture", displayName: "Fixture", fileURL: URL(fileURLWithPath: "/model.gguf"))
    func run(_ path: String) async throws -> String {
      let said = LockedBox("")
      let inference = Steps([
        .init(role: "assistant", content: nil, toolCalls: [.init(id: "1", function: .init(name: "append_file", arguments: #"{"path":"\#(path)","content":"x"}"#))]),
        .init(role: "assistant", content: "I can make a new Word file instead.")])
      try await LocalFileAgent(inference: inference).run(messages: [], model: model, tools: tools) { said.append($0) }
      return said.value
    }
    let said = try await run("Plan.docx")
    XCTAssertEqual(said, LocalFileAgent.unchangedNotice + "I can make a new Word file instead.")
    do { _ = try await run("photo.png"); XCTFail("Any other failed write still ends the task") }
    catch { XCTAssertTrue(error.localizedDescription.contains("before resolving a failed edit"), error.localizedDescription) }
  }

  func testAPageImageHasALimitWhateverSizeThePageClaims() throws {
    for (size, expected) in [(CGSize(width: 595, height: 842), (1_652, 2_338)), (CGSize(width: 14_000, height: 7_000), (3_456, 1_728)),
                             (CGSize(width: 1_000_000, height: 3), (3_456, 1))] {
      let document = try XCTUnwrap(PDFDocument(data: pages([nil], size: size)))
      let image = try XCTUnwrap(ScannedPages.image(of: XCTUnwrap(document.page(at: 0))), "\(size)")
      XCTAssertEqual(image.width, expected.0, "\(size)")
      XCTAssertEqual(image.height, expected.1, "\(size)")
    }
    // A page that is turned is drawn upright.
    let document = try XCTUnwrap(PDFDocument(data: pages([nil], size: CGSize(width: 360, height: 720))))
    let page = try XCTUnwrap(document.page(at: 0))
    page.rotation = 90
    let image = try XCTUnwrap(ScannedPages.image(of: page))
    XCTAssertEqual([image.width, image.height], [2_000, 1_000])
  }

  func testAMixedPDFOverTheLimitGivesItsTypedTextAndSaysWhatIsMissing() async throws {
    let reader = PageWords()
    let many = [String?](repeating: nil, count: ScannedPages.pageLimit)
    let (_, tools) = try attached(["Mixed.pdf": pages(["First typed"] + many + ["Last typed", nil]), "Limit.pdf": pages(many)], reader: reader)
    let result = await Self.read("Mixed.pdf", tools)
    XCTAssertTrue(result.success, result.text)
    for part in ["First typed", "Last typed", "2–\(ScannedPages.pageLimit + 1), \(ScannedPages.pageLimit + 3)", "weren’t read"] {
      XCTAssertTrue(result.text.contains(part), "\(part): \(result.text)")
    }
    XCTAssertEqual(reader.calls, 0)
    let atLimit = await Self.read("Limit.pdf", tools)
    XCTAssertTrue(atLimit.success, atLimit.text)
    XCTAssertEqual(reader.calls, ScannedPages.pageLimit)
  }

  func testAPageWithoutWordsOrThatFailsLeavesTheOthersReadable() async throws {
    let reader = PageWords(["One", " \n", nil, "Four"])
    let (_, tools) = try attached(["Scan.pdf": pages([nil, nil, nil, nil])], reader: reader)
    let result = try JSONDecoder().decode(CodexValue.self, from: Data(await Self.read("Scan.pdf", tools).text.utf8))
    XCTAssertEqual(result["text"].string, "One\n[Page 2: no words found]\n[Page 3 couldn’t be read]\nFour")
  }

  /// What Enigma tells the model about a page isn't part of the document.
  func testAChangedCopyOfAScanHasOnlyTheDocumentsOwnWords() async throws {
    let (project, tools) = try attached(["Report.pdf": pages(["Typed on 3 March", nil, nil, nil])], reader: PageWords([" ", nil, "Read words"]))
    // The second change comes after the pages were read, and goes into the same file.
    for (old, new) in [("3 March", "4 March"), ("Read", "Scanned")] {
      let result = await tools.execute(name: "save_edited_copy", arguments: .object([
        "path": .string("Report.pdf"), "old_text": .string(old), "new_text": .string(new)]))
      XCTAssertTrue(result.success, result.text)
      let told = try JSONDecoder().decode(CodexValue.self, from: Data(result.text.utf8))
      XCTAssertEqual(told["not_in_the_new_file"].string, "layout, pictures or words on page 3")
    }
    let made = try XCTUnwrap(PDFDocument(url: project.appendingPathComponent("Report edited.pdf"))?.string)
    XCTAssertEqual(made.split(whereSeparator: \.isWhitespace).joined(separator: " "), "Typed on 4 March Scanned words")
  }

  func testAScanWithNoWordsAtAllSaysSoOnce() async throws {
    let reader = PageWords(["", ""])
    let (_, tools) = try attached(["Scan.pdf": pages([nil, nil])], reader: reader)
    for _ in 0..<2 {
      let result = await Self.read("Scan.pdf", tools)
      XCTAssertFalse(result.success || result.terminal)
      XCTAssertEqual(result.text, "This PDF has no selectable text. It’s probably a scan, so its pages are pictures. No words could be read from them.")
    }
    XCTAssertEqual(reader.calls, 2, "Its pages aren't read again")
  }

  func testAScanStaysReadThroughASearchAndAnotherScanUntilItChanges() async throws {
    let reader = PageWords()
    let (project, tools) = try attached(["A.pdf": pages([nil]), "B.pdf": pages([nil, nil]), "C.pdf": pages(["Typed lamp", nil])], reader: reader)
    _ = await Self.read("A.pdf", tools)
    _ = await Self.read("B.pdf", tools)
    XCTAssertEqual(reader.calls, 3)
    var found = try await search("words 1", tools)
    XCTAssertEqual(found["matches"].array?.compactMap(\.string), ["A.pdf:1: Read words 1"], "What was read is searched")
    XCTAssertEqual(found["skipped_scanned_pdfs"], .null)
    XCTAssertEqual(found["pdfs_with_scanned_pages_not_searched"].integer, 1)
    found = try await search("lamp", tools)
    XCTAssertEqual(found["matches"].array?.compactMap(\.string), ["C.pdf:1: Typed lamp"], "Typed pages are searched")
    _ = await Self.read("A.pdf", tools)
    XCTAssertEqual(reader.calls, 3)
    try pages([nil], size: CGSize(width: 200, height: 200)).write(to: project.appendingPathComponent("A.pdf"))
    let changed = await Self.read("A.pdf", tools)
    XCTAssertTrue(changed.text.contains("Read words 4"), changed.text)
  }

  func testTwoReadsOfOneScanAtOnceReadEachPageOnce() async throws {
    let reader = PageWords()
    let (_, tools) = try attached(["Scan.pdf": pages([nil, nil, nil])], reader: reader)
    async let first = Self.read("Scan.pdf", tools)
    async let second = Self.read("Scan.pdf", tools)
    let results = await [first, second]
    XCTAssertTrue(results.allSatisfy(\.success))
    XCTAssertEqual(results[0], results[1])
    XCTAssertEqual(reader.calls, 3)
  }

  func testEndingFileAccessStopsAScan() async throws {
    let reader = PageWords(onCall: { try? await Task.sleep(for: .seconds(60)) })
    let (_, tools) = try attached(["Scan.pdf": pages([nil, nil])], reader: reader)
    async let result = Self.read("Scan.pdf", tools)
    for _ in 0..<5_000 where reader.calls == 0 { try await Task.sleep(for: .milliseconds(1)) }
    await tools.workspace.revoke()
    let ended = await result
    XCTAssertTrue(ended.terminal && !ended.success)
    XCTAssertEqual(reader.calls, 1)
  }

  func testAnOfficeNameIsNoReasonToRefuseText() async throws {
    let rich = Data(#"{\rtf1\ansi Rich words}"#.utf8)
    let (project, tools) = try attached(["Old.doc": rich, "New.docx": rich, "Big.xlsx": Data(count: WorkspaceAccess.fileLimit + 1)])
    try FileManager.default.createDirectory(at: project.appendingPathComponent("Folder.pages"), withIntermediateDirectories: true)
    for name in ["Old.doc", "New.docx"] {
      let result = await Self.read(name, tools)
      XCTAssertTrue(result.text.contains("Rich words"), "\(name): \(result.text)")
    }
    for (name, words) in [("Big.xlsx", "CSV"), ("Folder.pages", "Word"), ("Missing.xlsx", "does not exist")] {
      let result = await Self.read(name, tools)
      XCTAssertTrue(result.text.contains(words), "\(name): \(result.text)")
    }
  }

  func testAReplyReturnsToThinkingAfterAScan() async throws {
    let shown = LockedBox<[AssistantActivityEvent]>()
    let (_, tools) = try attached(["Scan.pdf": pages(["Typed", nil])])
    let params: CodexValue = .object(["tool": .string("read_file"), "turnId": .string("t"), "callId": .string("c"), "arguments": .object(["path": .string("Scan.pdf")])])
    _ = await CodexFileMode.handle(method: "item/tool/call", params: params, tools: tools.reporting { shown.append($0) })
    XCTAssertEqual(shown.value, [.readingScan(page: 1, of: 1), .phase(.thinking)])
  }
}

/// Says "Read words 1" and so on, or the given words. Nil fails.
private final class PageWords: ScreenOCRReading, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  private let words: [String?]?
  private let onCall: @Sendable () async -> Void

  init(_ words: [String?]? = nil, onCall: @escaping @Sendable () async -> Void = {}) {
    self.words = words
    self.onCall = onCall
  }

  var calls: Int { lock.withLock { count } }

  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    let call = lock.withLock { count += 1; return count }
    await onCall()
    guard let words else { return ScreenOCRResult(text: "Read words \(call)", confidence: 1) }
    guard let text = words[call - 1] else { throw CocoaError(.fileReadUnknown) }
    return ScreenOCRResult(text: text, confidence: 1)
  }
}

private actor Steps: LocalToolInference {
  private var steps: [AgentInferenceMessage]
  init(_ steps: [AgentInferenceMessage]) { self.steps = steps }
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    guard !steps.isEmpty else { throw FileModeError.inactive }
    return steps.removeFirst()
  }
}
