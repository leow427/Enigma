import AppKit

/// Makes a document from Markdown (F39 spec §4), styled as Copy styles it: no colours, so it reads on paper.
struct SaveDocumentRenderer: Sendable {
  var word: @Sendable (_ markdown: String) throws -> Data = { markdown in try wordFile(ChatCopy.richText(ChatMarkdown.blocks(markdown))) }
  var pdf: @Sendable (_ markdown: String) throws -> Data = { markdown in
    try pages(ChatCopy.richText(ChatMarkdown.blocks(markdown)), paper: paperSize)
  }

  static func document(_ type: SaveFileType, markdown: String, with renderer: Self = Self()) throws -> Data {
    try document(type, .markdown(markdown), with: renderer)
  }

  static func document(_ type: SaveFileType, _ content: SaveContent, with renderer: Self = Self()) throws -> Data {
    let isWord = type == .docx
    do {
      if case .words(let words, let hasParagraphs) = content {
        let text = ChatCopy.richText(words: words, hasParagraphs: hasParagraphs)
        return try isWord ? wordFile(text) : pages(text, paper: paperSize)
      }
      return try isWord ? renderer.word(content.raw) : renderer.pdf(content.raw)
    } catch {
      throw FileModeError.operation("Enigma couldn't make this \(isWord ? "Word document" : "PDF").")
    }
  }

  private static func wordFile(_ text: NSAttributedString) throws -> Data {
    try text.data(from: NSRange(location: 0, length: text.length),
                  documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
  }

  private struct Failed: Error {}
  private static let margin: CGFloat = 72

  /// A4 or Letter, from this Mac's settings, which only the main thread may read.
  private static var paperSize: CGSize {
    let read: @MainActor @Sendable () -> CGSize = { NSPrintInfo.shared.paperSize }
    return Thread.isMainThread ? MainActor.assumeIsolated(read) : DispatchQueue.main.sync { MainActor.assumeIsolated(read) }
  }

  private static func pages(_ text: NSAttributedString, paper: CGSize) throws -> Data {
    let storage = NSTextStorage(attributedString: text)
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)
    let data = NSMutableData()
    var box = CGRect(origin: .zero, size: paper)
    guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw Failed() }
    let area = box.insetBy(dx: margin, dy: margin)
    var drawn = 0
    repeat {
      let container = NSTextContainer(size: area.size)
      container.lineFragmentPadding = 0
      layout.addTextContainer(container)
      let glyphs = layout.glyphRange(for: container)
      // Text that can't fit on a whole page would otherwise add pages forever.
      guard glyphs.length > 0 || layout.numberOfGlyphs == 0 else { throw Failed() }
      context.beginPDFPage(nil)
      context.translateBy(x: 0, y: paper.height)
      context.scaleBy(x: 1, y: -1)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
      layout.drawBackground(forGlyphRange: glyphs, at: area.origin)
      layout.drawGlyphs(forGlyphRange: glyphs, at: area.origin)
      NSGraphicsContext.restoreGraphicsState()
      context.endPDFPage()
      drawn = NSMaxRange(glyphs)
    } while drawn < layout.numberOfGlyphs
    context.closePDF()
    return data as Data
  }
}
