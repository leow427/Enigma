import Foundation
import PDFKit

/// The text of a PDF, with File Mode's limits (F6). A linked one is read with the same (F42).
enum PDFText {
  static let maximumPages = 200

  static func text(_ data: Data) throws -> String { try open(data).text }

  /// Each page's text, in order. Pages without any are empty.
  static func pages(_ data: Data) throws -> (title: String?, pages: [String]) {
    let document = try open(data).document
    let title = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
    return (title, (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" })
  }

  private static func open(_ data: Data) throws -> (document: PDFDocument, text: String) {
    guard let document = PDFDocument(data: data) else { throw FileModeError.operation("This PDF can’t be opened. It may be damaged.") }
    guard !document.isLocked else {
      throw FileModeError.operation("This PDF is locked with a password. It can be read once it’s saved without one.")
    }
    guard document.pageCount <= maximumPages else {
      throw FileModeError.operation("This PDF has \(document.pageCount) pages, and the limit is \(maximumPages). A copy with only the pages needed can be read.")
    }
    guard let text = document.string, text.contains(where: { !$0.isWhitespace }) else {
      throw FileModeError.operation("This PDF has no selectable text. It’s probably a scan, so its pages are pictures.")
    }
    return (document, text)
  }
}
