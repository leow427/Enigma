import CoreGraphics
import Foundation
import PDFKit

/// Reads the pages of a PDF that are pictures, one at a time, with the text recognition `/screen` uses (F44).
enum ScannedPages {
  /// A dense A4 page took Vision 0.15 to 0.3 s on an M5 Pro. An older Mac is 2 to 4 times slower, so
  /// this many can take it a minute.
  static let pageLimit = 50
  static let dotsPerInch: CGFloat = 200

  static func overLimit(pages: Int) -> FileModeError {
    .operation("This PDF is a scan with \(pages) pages, and the limit for pages that are pictures is \(pageLimit). A copy with only the pages needed can be read.")
  }
  static let noWords = FileModeError.operation(PDFText.onlyPictures + " No words could be read from them.")

  /// Every page's text in order, with the words of `pictures` (page indexes) read from their images, or nil
  /// if the PDF has no words at all. `onPage` hears the number of each picture and can stop before it.
  static func text(_ data: Data, pages: [String], pictures: [Int], reader: any ScreenOCRReading,
                   onPage: @Sendable (Int) async throws -> Void) async throws -> DocumentText? {
    guard let document = PDFDocument(data: data) else { throw PDFText.damaged }
    var pages = pages
    var hasWords = pages.contains(where: PDFText.hasWords)
    var wordless = Set<Int>(), unread: [String] = []
    for (number, index) in pictures.enumerated() {
      try Task.checkCancellation()
      try await onPage(number + 1)
      let words = try await words(on: document.page(at: index), reader: reader)
      try Task.checkCancellation()
      if let words, PDFText.hasWords(words) {
        pages[index] = words
        hasWords = true
      } else {
        pages[index] = words == nil ? "[Page \(index + 1) couldn’t be read]" : "[Page \(index + 1): no words found]"
        wordless.insert(index)
        if words == nil { unread.append("\(index + 1)") }
      }
    }
    guard hasWords else { return nil }
    let missing = "words on page\(unread.count == 1 ? "" : "s") " + unread.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    return DocumentText(text: pages.joined(separator: "\n"), leftOut: unread.isEmpty ? [] : [missing],
                        ownWords: pages.indices.filter { !wordless.contains($0) }.map { pages[$0] }.joined(separator: "\n"))
  }

  /// The typed text of a PDF with more pictures than the limit, which says what is missing.
  static func typedText(_ pages: [String], leavingOut pictures: [Int]) -> String {
    let list = IndexSet(pictures).rangeView.map { $0.count == 1 ? "\($0.lowerBound + 1)" : "\($0.lowerBound + 1)–\($0.upperBound)" }
    return "[These pages are pictures and weren’t read, because there are more than \(pageLimit) of them: \(list.joined(separator: ", ")). "
      + "A copy with only the pages needed can be read.]\n" + pages.joined(separator: "\n")
  }

  /// Nil if the page couldn't be read. Its image is gone when this returns.
  private static func words(on page: PDFPage?, reader: any ScreenOCRReading) async throws -> String? {
    guard let page, let image = image(of: page) else { return nil }
    do { return try await reader.recognize(image).text } catch {
      if error is CancellationError || Task.isCancelled { throw CancellationError() }
      return nil
    }
  }

  static func image(of page: PDFPage) -> CGImage? {
    let box = page.bounds(for: .cropBox)
    let isTurned = page.rotation % 180 != 0
    let width = isTurned ? box.height : box.width, height = isTurned ? box.width : box.height
    guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
    // Above this size the reader would cut the page into parts, and a page can claim any size.
    let longest = CGFloat(ScreenOCRTile.longestWholeImage)
    let scale = min(dotsPerInch / 72, longest / max(width, height))
    let pixels = (width: Int(min(longest, max(1, width * scale))), height: Int(min(longest, max(1, height * scale))))
    return autoreleasepool {
      guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
      context.interpolationQuality = .high
      context.scaleBy(x: scale, y: scale)
      page.draw(with: .cropBox, to: context)
      return context.makeImage()
    }
  }
}

/// What a task has read from scans, in memory only, so that each page is read once.
struct ScannedTextCache {
  /// `text` is nil for one without words.
  private var scans: [(path: String, hash: Data, text: DocumentText?)] = []
  static let scanLimit = 16
  static let sizeLimit = 16 * 1_024 * 1_024

  /// Nil if these contents haven't been read. A file that changed since is forgotten.
  mutating func text(path: String, hash: Data) -> DocumentText?? {
    scans.removeAll { $0.path == path && $0.hash != hash }
    return scans.first { $0.path == path }.map(\.text)
  }

  mutating func keep(_ text: DocumentText?, path: String, hash: Data) {
    scans.removeAll { $0.path == path }
    scans.append((path, hash, text))
    while scans.count > 1, scans.count > Self.scanLimit || scans.reduce(0, { $0 + ($1.text?.text.utf8.count ?? 0) }) > Self.sizeLimit {
      scans.removeFirst()
    }
  }
}
