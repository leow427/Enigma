import AppKit
import PDFKit
import XCTest
@testable import Enigma

/// F39 spec §4: Word, PDF and rich-text files, read back as another app would.
@MainActor
final class SaveDocumentAcceptanceTests: XCTestCase {
  private let essay = "# Why cats are great\n\nCats are **very** soft, and *quiet*.\n\n- They purr\n- They nap\n\n1. Feed them\n\nThe end."

  func testAWordDocumentKeepsItsTextHeadingListsAndEmphasis() async throws {
    let folders = try SaveTestFolders(self)
    for (name, content) in [("Reply.docx", SaveContent.markdown(essay)), ("Tool.docx", .text(essay))] {
      let saved = try await folders.save(name, content)
      XCTAssertEqual(saved.name, name)
      XCTAssertEqual(try Data(contentsOf: saved.url).prefix(2), Data("PK".utf8), "A real .docx is a zip file")
      let document = try NSAttributedString(url: saved.url, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                            documentAttributes: nil)
      let text = document.string
      for part in ["Why cats are great", "Cats are very soft, and quiet.", "They purr", "They nap", "Feed them", "The end."] {
        XCTAssertTrue(text.contains(part), "\(name) lost \(part)")
      }
      XCTAssertFalse(text.contains("**") || text.contains("# "), "No Markdown marks: \(text)")
      XCTAssertTrue(text.contains("•") && text.contains("1."), "List markers: \(text)")
      func font(_ part: String) throws -> NSFont {
        let range = (text as NSString).range(of: part)
        return try XCTUnwrap(document.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
      }
      let (heading, body) = (try font("Why cats"), try font("The end"))
      XCTAssertTrue(heading.fontDescriptor.symbolicTraits.contains(.bold))
      XCTAssertGreaterThan(heading.pointSize, body.pointSize)
      XCTAssertTrue(try font("very").fontDescriptor.symbolicTraits.contains(.bold))
      XCTAssertTrue(try font("quiet").fontDescriptor.symbolicTraits.contains(.italic))
      XCTAssertFalse(body.fontDescriptor.symbolicTraits.contains(.bold))
    }
  }

  func testAPDFHasTheTextOnPaperSizedPagesWithMargins() async throws {
    let folders = try SaveTestFolders(self)
    let short = try await folders.save("Short.pdf", .markdown(essay))
    let page = try XCTUnwrap(PDFDocument(url: short.url)?.page(at: 0))
    XCTAssertEqual(PDFDocument(url: short.url)?.pageCount, 1)
    XCTAssertTrue(page.string?.contains("Why cats are great") == true)
    let paper = NSPrintInfo.shared.paperSize, bounds = page.bounds(for: .mediaBox)
    XCTAssertEqual(bounds.width, paper.width, accuracy: 1)
    XCTAssertEqual(bounds.height, paper.height, accuracy: 1)

    let paragraphs = (1...200).map { "Paragraph \($0) says that cats are good company on a cold evening at home." }
    let long = try await folders.save("Long.pdf", .markdown(paragraphs.joined(separator: "\n\n")))
    let document = try XCTUnwrap(PDFDocument(url: long.url))
    XCTAssertGreaterThan(document.pageCount, 1)
    let text = try XCTUnwrap(document.string)
    for number in 1...200 { XCTAssertTrue(text.contains("Paragraph \(number) says"), "Paragraph \(number) is missing") }
    for index in 0..<document.pageCount {
      let page = try XCTUnwrap(document.page(at: index))
      let ink = try XCTUnwrap(page.selection(for: page.bounds(for: .mediaBox))).bounds(for: page)
      XCTAssertGreaterThanOrEqual(ink.minX, 70, "Page \(index + 1)")
      XCTAssertLessThanOrEqual(ink.maxX, paper.width - 70, "Page \(index + 1)")
      XCTAssertGreaterThanOrEqual(ink.minY, 60, "Page \(index + 1)")
      XCTAssertLessThanOrEqual(ink.maxY, paper.height - 60, "Page \(index + 1)")
    }
  }

  func testARichTextFileHoldsThePlainText() async throws {
    let folders = try SaveTestFolders(self)
    let saved = try await folders.save("Note.rtf", .text("**Not** bold\nLine two"))
    let document = try NSAttributedString(url: saved.url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
    XCTAssertEqual(document.string.trimmingCharacters(in: .newlines), "**Not** bold\nLine two")
  }
}
