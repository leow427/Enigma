import Foundation
import PDFKit

/// The text of a PDF, with File Mode's limits (F6). A linked one is read with the same (F42).
enum PDFText {
  static let maximumPages = 200
  static let onlyPictures = "This PDF has no selectable text. It’s probably a scan, so its pages are pictures."
  static let damaged = FileModeError.operation("This PDF can’t be opened. It may be damaged.")

  static func hasWords(_ text: String) -> Bool { text.contains { !$0.isWhitespace } }

  /// Each page's text, in order. Pages without any, which are probably pictures, are empty.
  static func typedPages(_ data: Data) throws -> [String] { pages(of: try open(data)) }

  /// The same, for a PDF that has text on at least one page.
  static func pages(_ data: Data) throws -> (title: String?, pages: [String]) {
    let document = try open(data)
    let pages = pages(of: document)
    guard pages.contains(where: hasWords) else { throw FileModeError.operation(onlyPictures) }
    return (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, pages)
  }

  private static func pages(of document: PDFDocument) -> [String] {
    (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
  }

  private static func open(_ data: Data) throws -> PDFDocument {
    guard let document = PDFDocument(data: data) else { throw damaged }
    guard !document.isLocked else {
      throw FileModeError.operation("This PDF is locked with a password. It can be read once it’s saved without one.")
    }
    guard document.pageCount <= maximumPages else {
      throw FileModeError.operation("This PDF has \(document.pageCount) pages, and the limit is \(maximumPages). A copy with only the pages needed can be read.")
    }
    return document
  }
}
