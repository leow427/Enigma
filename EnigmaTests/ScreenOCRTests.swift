import AppKit
import XCTest
@testable import Enigma

final class ScreenOCRTests: XCTestCase {
  func testOrdersRowsTopToBottomThenLeftToRight() {
    let lines = [line("bottom", 0.6, 0.1, 0.1), line("right", 0.8, 0.6, 0.805), line("left", 1, 0.1, 0.8)]
    let result = ScreenOCRResult.assemble(lines)
    XCTAssertEqual(result.text, "left | right\nbottom")
    XCTAssertEqual(result.confidence, 0.8, accuracy: 0.0001)
    XCTAssertEqual(ScreenOCRResult.assemble([]), .empty)
    XCTAssertEqual(ScreenOCRResult.assemble([line("  ", 1, 0, 0)]), .empty)
  }

  /// Two windows side by side stay apart on their row; pieces of one line don't.
  func testRowsShowWhatIsSideBySide() {
    func item(_ text: String, _ x: Double, _ width: Double, _ y: Double) -> ScreenOCRLine {
      ScreenOCRLine(text: text, confidence: 1, bounds: CGRect(x: x / 2_000, y: y / 1_000, width: width / 2_000, height: 0.03))
    }
    let size = CGSize(width: 2_000, height: 1_000)
    let result = ScreenOCRResult.assemble([
      item("Total", 40, 120, 900), item("42", 1_200, 60, 901), item("Due", 40, 80, 800), item("Friday", 1_200, 120, 800),
      item("the invoice", 40, 200, 700), item("is late", 252, 120, 700),
    ], imageSize: size)
    XCTAssertEqual(result.text, "Total | 42\nDue | Friday\nthe invoice is late")
  }

  func testTilesCoverEveryPixelOnce() {
    XCTAssertEqual(ScreenOCRTile.tiles(width: 3_024, height: 1_964).count, 1, "A laptop's screen is read whole")
    for (width, height) in [(3_457, 200), (3_840, 2_160), (5_120, 2_880), (6_864, 2_160), (10_240, 2_880), (1_080, 9_000)] {
      let tiles = ScreenOCRTile.tiles(width: width, height: height)
      XCTAssertEqual(tiles.reduce(0) { $0 + $1.area.width * $1.area.height }, CGFloat(width * height), "\(width)x\(height)")
      for (index, tile) in tiles.enumerated() {
        XCTAssertTrue(tile.frame.contains(tile.area), "\(width)x\(height): \(tile)")
        XCTAssertTrue(CGRect(x: 0, y: 0, width: width, height: height).contains(tile.frame))
        for other in tiles.dropFirst(index + 1) { XCTAssertTrue(tile.area.intersection(other.area).isEmpty) }
      }
    }
  }

  /// Vision reads a large image whole without an error, and loses most of its text.
  @MainActor
  func testLargeDesktopsKeepEveryLine() async throws {
    for (width, height, columns) in [(3_840, 2_160, 2), (5_120, 2_880, 3), (6_864, 2_160, 4)] {
      let result = try await ScreenOCRService().recognize(Self.page(width: width, height: height, columns: columns))
      let lines = height / 120
      let found = result.text.components(separatedBy: "total is due on Friday").count - 1
      XCTAssertEqual(found, columns * lines, "\(width)x\(height): each line once")
      XCTAssertEqual(result.text.components(separatedBy: "\n").count, lines, "\(width)x\(height): the columns share their rows")
    }
  }

  /// Longer than the overlap, so both parts see it cut off: neither may keep it twice or drop it.
  @MainActor
  func testAWordLongerThanTheOverlapIsReadOnce() async throws {
    let path = "/Users/sam/Developer/the-command-line-tools/Sources/ScreenCaptureService/ScreenOCRService.swift:128:"
    let sentence = "今天下午我们在会议室讨论了新的产品计划并决定下周一开始测试所有功能"
    let image = try Self.canvas(width: 6_864, height: 2_160) { height in
      for row in 0..<8 {
        (path as NSString).draw(at: NSPoint(x: 1_300 + row * 90, y: height - 200 - row * 120),
          withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 26, weight: .regular), .foregroundColor: NSColor.black])
        (sentence as NSString).draw(at: NSPoint(x: 1_800 + row * 40, y: height - 1_200 - row * 100),
          withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black])
      }
    }
    let lines = try await ScreenOCRService().recognize(image).text.components(separatedBy: "\n").map { $0.filter { !$0.isWhitespace } }
    let paths = lines.filter { $0.contains("Developer") }, sentences = lines.filter { $0.contains("今天") }
    XCTAssertEqual(paths.count, 8)
    XCTAssertEqual(sentences.count, 8)
    for line in paths { XCTAssertEqual(line.count, path.count, accuracy: 4, line) }
    for line in sentences { XCTAssertEqual(line.count, sentence.count, accuracy: 3, line) }
  }

  private static func page(width: Int, height: Int, columns: Int) throws -> CGImage {
    try canvas(width: width, height: height) { height in
      for column in 0..<columns {
        for line in 0..<(height / 120) {
          ("Section \(column) row \(line) total is due on Friday" as NSString).draw(
            at: NSPoint(x: column * width / columns + 40, y: height - 90 - line * 120),
            withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
        }
      }
    }
  }

  private static func canvas(width: Int, height: Int, draw: (Int) -> Void) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(.white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw(height)
    return try XCTUnwrap(context.makeImage())
  }

  func testThresholdsCountNonWhitespaceCharacters() {
    XCTAssertFalse(ScreenOCRResult(text: String(repeating: "x", count: 39) + " \n\t", confidence: 1).isUsable)
    XCTAssertTrue(ScreenOCRResult(text: String(repeating: "x ", count: 40), confidence: 0.55).isUsable)
    let axis = (10...16).map { "\($0):00" }.joined(separator: " | ")
    XCTAssertEqual(ScreenOCRResult(text: axis, confidence: 1).nonWhitespaceCharacterCount, 35, "A chart's labels aren't enough text")
    XCTAssertFalse(ScreenOCRResult(text: String(repeating: "x", count: 40), confidence: 0.549).isUsable)
    XCTAssertFalse(ScreenOCRResult(text: String(repeating: "x", count: 40), confidence: .nan).isUsable)
  }

  @MainActor
  func testPreprocessingPreservesAspectRatioAndOriginalPixels() throws {
    for size in [NSSize(width: 3200, height: 1600), NSSize(width: 1000, height: 3000), NSSize(width: 200, height: 100)] {
      let image = fixture(size: size)
      let original = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
      let result = try ScreenImagePreprocessor.prepare(original)
      XCTAssertLessThanOrEqual(max(result.pixelWidth, result.pixelHeight), 1568)
      XCTAssertEqual(Double(result.pixelWidth) / Double(result.pixelHeight), Double(original.width) / Double(original.height), accuracy: 0.002)
      XCTAssertEqual(result.mimeType, "image/jpeg")
      XCTAssertEqual(Array(result.data.prefix(2)), [0xff, 0xd8])
      let decoded = try XCTUnwrap(NSBitmapImageRep(data: result.data))
      XCTAssertEqual(decoded.pixelsWide, result.pixelWidth)
      XCTAssertEqual(decoded.pixelsHigh, result.pixelHeight)
      XCTAssertEqual(original.width, Int(size.width))
    }
  }

  @MainActor
  func testNativeVisionReadsOriginalCodeAndTerminalFixture() async throws {
    let image = fixture(size: NSSize(width: 2200, height: 600), text: "let total_count = values.count\nerror: cannot find variable in scope\n/Users/example/project/main.swift:42")
    let pixels = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let result = try await ScreenOCRService().recognize(pixels)
    XCTAssertTrue(result.isUsable, result.text)
    XCTAssertTrue(result.text.contains("total_count"), result.text)
    XCTAssertTrue(result.text.contains("scope"), result.text)
    XCTAssertEqual(pixels.width, 2200)
  }

  private func line(_ text: String, _ confidence: Float, _ x: Double, _ y: Double) -> ScreenOCRLine {
    ScreenOCRLine(text: text, confidence: confidence, bounds: CGRect(x: x, y: y, width: 0.2, height: 0.04))
  }

  @MainActor
  private func fixture(size: NSSize, text: String = "") -> NSImage {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.white.setFill()
    NSRect(origin: .zero, size: size).fill()
    (text as NSString).draw(in: NSRect(x: 40, y: 50, width: size.width - 80, height: size.height - 100), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 44, weight: .regular), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    return NSImage(cgImage: bitmap.cgImage!, size: size)
  }
}
