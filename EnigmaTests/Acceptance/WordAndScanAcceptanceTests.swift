import AppKit
import PDFKit
import XCTest
@testable import Enigma

/// F44, first part: File Mode reads Word files and scanned PDFs, and never changes them.
extension WorkspaceDocumentTests {
  // MARK: Word

  func testAWordFileIsRead() async throws {
    let files = try Folder(self)
    try files.write("Plan.docx", Data(contentsOf: Self.fixture("study-room.docx")))
    let result = await files.read("Plan.docx")
    XCTAssertTrue(result.success, result.text)
    let text = try Self.text(result)
    for part in ["Study room plan", "The room opens on 3 March, and costs 250 in all.", "Paint the walls", "Move the desk in",
                 "Item", "Cost", "Lamp", "40", "Desk", "210", "Ask Sam about the café keys — 鍵."] {
      XCTAssertTrue(text.contains(part), "\(part) is missing: \(text)")
    }
    XCTAssertFalse(text.contains("<w:") || text.contains("PK"), "The words, not the file's own format")
    let paragraphs = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
    XCTAssertTrue(paragraphs.contains("Study room plan"), "Paragraphs stay apart: \(text)")
  }

  /// A picture, a template and a linked file on another server or this Mac: none is asked for.
  func testNothingAWordFileLinksToIsLoaded() async throws {
    let listener = try LoopbackListener()
    try await listener.start()
    defer { listener.stop() }
    let files = try Folder(self)
    let secret = files.root.appendingPathComponent("secret.txt")
    try Data("the secret words".utf8).write(to: secret)
    let body = """
    <w:p><w:r><w:t>Before the picture.</w:t></w:r></w:p>
    <w:p><w:r><w:drawing><wp:inline><wp:extent cx="900000" cy="900000"/><wp:docPr id="1" name="a"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="1" name="a"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:link="rId5"/></pic:blipFill><pic:spPr/></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
    <w:p><w:r><w:pict><v:shape xmlns:v="urn:schemas-microsoft-com:vml" style="width:10pt;height:10pt"><v:imagedata r:id="rId5"/></v:shape></w:pict></w:r></w:p>
    <w:p><w:hyperlink r:id="rId6"><w:r><w:t>A link’s own words.</w:t></w:r></w:hyperlink></w:p>
    <w:altChunk r:id="rId7"/><w:subDoc r:id="rId8"/>
    <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText>INCLUDETEXT "\(secret.path)"</w:instrText></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>
    <w:p><w:r><w:t>After the picture.</w:t></w:r></w:p>
    """
    let external = [("rId5", "image", listener.origin + "/a.png"), ("rId6", "hyperlink", listener.origin + "/page"),
                    ("rId7", "aFChunk", listener.origin + "/chunk.html"), ("rId8", "subDocument", secret.absoluteString),
                    ("rId9", "attachedTemplate", listener.origin + "/template.dotm")]
    let word = WordZip(body: body, relationships: external.map { WordZip.relationship($0.0, $0.1, $0.2, external: true) })
    try files.write("Links.docx", word.data)
    let result = await files.read("Links.docx")
    XCTAssertTrue(result.success, result.text)
    let text = try Self.text(result)
    XCTAssertTrue(text.contains("Before the picture.") && text.contains("A link’s own words.") && text.contains("After the picture."), text)
    XCTAssertFalse(text.contains("secret words"), "A file it points at isn't read")
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertEqual(listener.connectionCount, 0, "Nothing was asked for")
  }

  /// A few hundred kilobytes that unpack to 200 MB, honestly labelled or not.
  func testASmallWordFileThatUnpacksToSomethingHugeIsRefused() async throws {
    let huge = Data("<?xml version=\"1.0\"?><w:document><w:body><w:p><w:r><w:t>".utf8) + Data(repeating: 0x61, count: 200_000_000)
    let packed = try WordZip.deflated(huge)
    XCTAssertLessThan(packed.count, 1_000_000)
    let files = try Folder(self)
    for (name, declared) in [("Honest.docx", huge.count), ("Lying.docx", 900)] {
      var word = WordZip(body: "")
      word.replace("word/document.xml", packed: packed, declaredSize: declared)
      try files.write(name, word.data)
      let started = ContinuousClock.now
      let result = await files.read(name)
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, "The task goes on without it")
      XCTAssertTrue(result.text.localizedCaseInsensitiveContains("too large") || result.text.localizedCaseInsensitiveContains("too big"), "\(name): \(result.text)")
      XCTAssertLessThan(started.duration(to: .now), .seconds(5), name)
    }
  }

  func testAWordFileThatCannotBeReadSaysWhy() async throws {
    let files = try Folder(self)
    // Word locks a file by wrapping it in its older container.
    try files.write("Locked.docx", Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(repeating: 0, count: 2_000))
    try files.write("Broken.docx", Data("not a Word file".utf8))
    try files.write("Cut.docx", WordZip(body: "<w:p><w:r><w:t>Words</w:t></w:r></w:p>").data.prefix(300))
    for (name, reason) in [("Locked.docx", "password"), ("Broken.docx", "can’t be opened"), ("Cut.docx", "can’t be opened")] {
      let result = await files.read(name)
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, "The task goes on without it")
      XCTAssertTrue(result.text.contains(reason), "\(name): \(result.text)")
    }
  }

  /// Pictures make most Word files bigger than the limit for text.
  func testAWordFileMayBeAsLargeAsAPDF() async throws {
    let files = try Folder(self)
    var word = WordZip(body: "<w:p><w:r><w:t>Short words, large picture.</w:t></w:r></w:p>")
    word.add("word/media/image1.png", stored: Data((0..<3_000_000).map { _ in UInt8.random(in: 0...255) }))
    try files.write("Pictures.docx", word.data)
    let result = await files.read("Pictures.docx")
    XCTAssertTrue(result.success, result.text)
    XCTAssertTrue(try Self.text(result).contains("Short words, large picture."))
    try files.write("Over.docx", Data(count: WorkspaceAccess.pdfLimit + 1))
    let over = await files.read("Over.docx")
    XCTAssertFalse(over.success)
  }

  func testARequestToEditAWordFileOffersANewOne() async throws {
    let files = try Folder(self)
    let original = try Data(contentsOf: Self.fixture("study-room.docx"))
    try files.write("Plan.docx", original)
    _ = await files.read("Plan.docx")
    let path = CodexValue.string("Plan.docx")
    for (name, arguments) in [
      ("apply_patch", CodexValue.object(["path": path, "old_text": .string("3 March"), "new_text": .string("4 March")])),
      ("write_file", .object(["path": path, "content": .string("New words")])),
      ("append_file", .object(["path": path, "content": .string("More words")])),
    ] {
      let result = await files.tools.execute(name: name, arguments: arguments)
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, "\(name): the model can still offer the new file")
      XCTAssertTrue(result.text.contains("No file was changed"), "\(name): \(result.text)")
      XCTAssertTrue(result.text.contains("create_file"), "\(name): \(result.text)")
      XCTAssertEqual(try Data(contentsOf: files.url("Plan.docx")), original, "\(name) left the file as it was")
    }
    let made = await files.tools.execute(name: "create_file", arguments: .object(["path": .string("Plan 2.docx"), "content": .string("# Plan\n\nOpens on 4 March.")]))
    XCTAssertTrue(made.success, made.text)
    XCTAssertTrue(made.text.contains("Opens on 4 March."), "The new file is read back: \(made.text)")
  }

  func testSearchFindsWordTextAndSaysWhenItLeavesScansOut() async throws {
    let files = try Folder(self)
    try files.write("Plan.docx", Data(contentsOf: Self.fixture("study-room.docx")))
    try files.write("Scan.pdf", Self.pdf([.picture("Lamp for the desk")]))
    let result = await files.tools.execute(name: "search_files", arguments: .object(["query": .string("lamp")]))
    XCTAssertTrue(result.success, result.text)
    XCTAssertTrue(result.text.contains("Plan.docx:"), result.text)
    XCTAssertTrue(result.text.contains("scan"), "It says a scan wasn't searched: \(result.text)")
    XCTAssertEqual(files.scans.calls, 0, "A search never starts reading pictures")
  }

  // MARK: Scanned PDFs

  func testAScanIsReadPageByPageAndShowsItsProgress() async throws {
    let files = try Folder(self)
    try files.write("Scan.pdf", Self.pdf([.picture("One"), .picture("Two"), .picture("Three")]))
    let result = await files.read("Scan.pdf")
    XCTAssertTrue(result.success, result.text)
    let text = try Self.text(result)
    let places = ["Scanned words 1", "Scanned words 2", "Scanned words 3"].map { text.range(of: $0)?.lowerBound }
    XCTAssertFalse(places.contains(nil), text)
    XCTAssertEqual(places.compactMap(\.self), places.compactMap(\.self).sorted(), "In page order")
    for page in 1...3 { XCTAssertTrue(files.statuses.contains("Reading page \(page) of 3…"), "\(files.statuses)") }
    // Its next part comes from what was already read.
    _ = await files.tools.execute(name: "read_file", arguments: .object(["path": .string("Scan.pdf"), "offset": .number(5)]))
    XCTAssertEqual(files.scans.calls, 3, "Each page is read once")
  }

  func testStopEndsAScanBetweenPages() async throws {
    let files = try Folder(self, hangingAt: 2)
    try files.write("Scan.pdf", Self.pdf((1...6).map { .picture("Page \($0)") }))
    let reading = Task { await files.read("Scan.pdf") }
    for _ in 0..<5_000 where files.scans.calls < 2 { try await Task.sleep(for: .milliseconds(1)) }
    XCTAssertEqual(files.scans.calls, 2)
    reading.cancel()
    let result = await reading.value
    XCTAssertFalse(result.success)
    XCTAssertEqual(files.scans.calls, 2, "No page after the one being read")
  }

  func testAScanOverThePageLimitIsRefusedBeforeAnyPageIsRead() async throws {
    let files = try Folder(self)
    try files.write("Long.pdf", Self.pdf(Array(repeating: .picture("Page"), count: 150)))
    let result = await files.read("Long.pdf")
    XCTAssertFalse(result.success)
    XCTAssertFalse(result.terminal)
    XCTAssertTrue(result.text.contains("150 pages") && result.text.contains("scan"), result.text)
    XCTAssertEqual(files.scans.calls, 0)
  }

  /// A signed form: typed pages with a scanned one between them.
  func testOnlyThePagesWithoutTextAreReadAsPictures() async throws {
    let files = try Folder(self)
    try files.write("Mixed.pdf", Self.pdf([.typed("First typed page"), .picture("Signed"), .typed("Last typed page")]))
    let result = await files.read("Mixed.pdf")
    let text = try Self.text(result)
    let places = ["First typed page", "Scanned words 1", "Last typed page"].map { text.range(of: $0)?.lowerBound }
    XCTAssertFalse(places.contains(nil), text)
    XCTAssertEqual(places.compactMap(\.self), places.compactMap(\.self).sorted(), "In page order")
    XCTAssertEqual(files.scans.calls, 1)
  }

  /// Vision itself, on a page drawn as a picture.
  func testARealScanIsReadOnThisMac() async throws {
    let files = try Folder(self, reader: ScreenOCRService())
    try files.write("Scan.pdf", Self.pdf([.picture("Quarterly revenue rose by twelve percent")]))
    let result = await files.read("Scan.pdf")
    XCTAssertTrue(result.success, result.text)
    XCTAssertTrue(try Self.text(result).localizedCaseInsensitiveContains("revenue rose by twelve"), result.text)
  }

  // MARK: Other files

  func testOtherOfficeFilesSayWhatToExport() async throws {
    let files = try Folder(self)
    let old = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(repeating: 0, count: 600)
    let zipped = WordZip(body: "").data
    for (name, data, export) in [
      ("Old.doc", old, ".docx"), ("Old.xls", old, "CSV"), ("Sheet.xlsx", zipped, "CSV"), ("Old.ppt", old, "PDF"), ("Talk.pptx", zipped, "PDF"),
      ("Notes.pages", zipped, "Word"), ("Sums.numbers", zipped, "CSV"), ("Talk.key", zipped, "PDF"),
    ] {
      try files.write(name, data)
      let result = await files.read(name)
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, "\(name): the task goes on without it")
      XCTAssertTrue(result.text.localizedCaseInsensitiveContains("export") || result.text.localizedCaseInsensitiveContains("save it as"), "\(name): \(result.text)")
      XCTAssertTrue(result.text.contains(export), "\(name): \(result.text)")
    }
    // A text key keeps opening.
    try files.write("words.key", Data("plain words".utf8))
    let key = await files.read("words.key")
    XCTAssertTrue(key.success, key.text)
  }

  // MARK: Helpers

  private static func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/Files/\(name)")
  }

  private static func text(_ result: AgentToolResult) throws -> String {
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
    return try XCTUnwrap(object["text"] as? String, result.text)
  }

  private enum Page { case typed(String), picture(String) }

  /// A PDF whose pictures hold drawn words and no text, like a scanner's.
  private static func pdf(_ pages: [Page]) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
    func draw(_ words: String, in context: CGContext, scale: CGFloat) {
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 18 * scale)]))
      context.textPosition = CGPoint(x: 60 * scale, y: 700 * scale)
      CTLineDraw(line, context)
    }
    for page in pages {
      context.beginPDFPage(nil)
      switch page {
      case .typed(let words): draw(words, in: context, scale: 1)
      case .picture(let words):
        let picture = try XCTUnwrap(CGContext(data: nil, width: 1_190, height: 1_684, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        picture.setFillColor(gray: 1, alpha: 1)
        picture.fill(CGRect(x: 0, y: 0, width: 1_190, height: 1_684))
        picture.setFillColor(gray: 0, alpha: 1)
        draw(words, in: picture, scale: 2)
        context.draw(try XCTUnwrap(picture.makeImage()), in: box)
      }
      context.endPDFPage()
    }
    context.closePDF()
    return data as Data
  }
}

/// An attached folder with File Mode's tools over it.
private final class Folder: Sendable {
  let root: URL
  let scans: FakeScanReader
  let tools: AgentFileTools
  private let shown = LockedBox<[AssistantActivityEvent]>()

  init(_ test: XCTestCase, hangingAt page: Int? = nil, reader: (any ScreenOCRReading)? = nil) throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let project = root.appendingPathComponent("Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    scans = FakeScanReader(hangingAt: page)
    let workspace = try WorkspaceService(selection: .init(attachments: [.select(project)]), accessLevel: .readWrite,
                                         journalDirectory: root.appendingPathComponent("Recovery"), scanReader: reader ?? scans)
    var tools = AgentFileTools(workspace: workspace, confirm: { _ in true })
    let shown = shown
    tools.onActivity = { shown.append($0) }
    self.tools = tools
    let root = root
    test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
  }

  /// What the line under the reply said, in order.
  var statuses: [String] {
    var activity = AssistantActivity(id: UUID())
    return shown.value.map { activity.apply($0); return activity.status }
  }

  func url(_ name: String) -> URL { root.appendingPathComponent("Project/\(name)") }
  func write(_ name: String, _ data: Data) throws { try data.write(to: url(name)) }
  func read(_ name: String) async -> AgentToolResult { await tools.execute(name: "read_file", arguments: .object(["path": .string(name)])) }
}

private final class FakeScanReader: ScreenOCRReading, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  private let hangingAt: Int?

  init(hangingAt: Int?) { self.hangingAt = hangingAt }

  var calls: Int { lock.withLock { count } }

  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    let call = lock.withLock { count += 1; return count }
    if call == hangingAt { try await Task.sleep(for: .seconds(3_600)) }
    return ScreenOCRResult(text: "Scanned words \(call)", confidence: 1)
  }
}

/// A `.docx` built part by part, so a test can make one that lies.
private struct WordZip {
  private struct Part { let name: String; let packed: Data; let method: UInt16; let size: Int; let checksum: UInt32 }
  private var parts: [Part] = []

  static let relationshipType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

  static func relationship(_ id: String, _ type: String, _ target: String, external: Bool = false) -> String {
    "<Relationship Id=\"\(id)\" Type=\"\(relationshipType)\(type)\" Target=\"\(target)\"\(external ? " TargetMode=\"External\"" : "")/>"
  }

  init(body: String, relationships: [String] = []) {
    let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
    let package = "http://schemas.openxmlformats.org/package/2006/"
    add("[Content_Types].xml", head + "<Types xmlns=\"\(package)content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>")
    add("_rels/.rels", head + "<Relationships xmlns=\"\(package)relationships\">" + Self.relationship("rId1", "officeDocument", "word/document.xml") + "</Relationships>")
    add("word/document.xml", head + """
    <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)</w:body></w:document>
    """)
    add("word/_rels/document.xml.rels", head + "<Relationships xmlns=\"\(package)relationships\">" + relationships.joined() + "</Relationships>")
  }

  static func deflated(_ data: Data) throws -> Data { try (data as NSData).compressed(using: .zlib) as Data }

  private mutating func add(_ name: String, _ text: String) {
    let data = Data(text.utf8)
    parts.append(Part(name: name, packed: try! Self.deflated(data), method: 8, size: data.count, checksum: Self.crc(data)))
  }

  mutating func add(_ name: String, stored data: Data) {
    parts.append(Part(name: name, packed: data, method: 0, size: data.count, checksum: Self.crc(data)))
  }

  mutating func replace(_ name: String, packed: Data, declaredSize: Int) {
    parts.removeAll { $0.name == name }
    parts.append(Part(name: name, packed: packed, method: 8, size: declaredSize, checksum: 0))
  }

  var data: Data {
    var file = Data(), directory = Data()
    func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    for part in parts {
      let offset = UInt32(file.count), name = Data(part.name.utf8)
      let shared = bytes(UInt16(20)) + bytes(UInt16(0)) + bytes(part.method) + bytes(UInt16(0)) + bytes(UInt16(0x5B9C))
        + bytes(part.checksum) + bytes(UInt32(part.packed.count)) + bytes(UInt32(part.size)) + bytes(UInt16(name.count)) + bytes(UInt16(0))
      file += bytes(UInt32(0x0403_4B50)) + shared + name + part.packed
      directory += bytes(UInt32(0x0201_4B50)) + bytes(UInt16(20)) + shared + bytes(UInt16(0)) + bytes(UInt16(0)) + bytes(UInt16(0))
        + bytes(UInt32(0)) + bytes(offset) + name
    }
    let start = UInt32(file.count)
    return file + directory + bytes(UInt32(0x0605_4B50)) + bytes(UInt16(0)) + bytes(UInt16(0)) + bytes(UInt16(parts.count)) + bytes(UInt16(parts.count))
      + bytes(UInt32(directory.count)) + bytes(start) + bytes(UInt16(0))
  }

  private static let table: [UInt32] = (0..<256).map { value in (0..<8).reduce(UInt32(value)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 } }
  private static func crc(_ data: Data) -> UInt32 { ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }
}
