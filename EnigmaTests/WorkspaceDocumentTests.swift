import AppKit
import XCTest
@testable import Enigma

final class WorkspaceDocumentTests: XCTestCase {
  private let original = Data(#"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}{\colortbl;\red255\green0\blue0;}\paperw12240\paperh15840\margl1440\margr1440\f0\fs24 Heading\par \b before\b0  and \cf1 coloured\cf0  text.}"#.utf8)

  private func fixture(policy: WorkspaceWritePolicy = .cloud,
                       failure: (@Sendable (Int) throws -> Void)? = nil) throws -> (URL, WorkspaceService) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let project = root.appendingPathComponent("Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try original.write(to: project.appendingPathComponent("note.rtf"))
    let workspace = try WorkspaceService(selection: .init(attachments: [.select(project)]), accessLevel: .readWrite,
      journalDirectory: root.appendingPathComponent("Recovery"), writePolicy: policy, failureAfterWrite: failure)
    return (root, workspace)
  }

  func testRTFReadAndSearchExposeVisibleText() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let text = try await workspace.readFile("note.rtf")
    XCTAssertEqual(text, "Heading\nbefore and coloured text.")
    let matches = try await workspace.searchFiles("before and").matches
    XCTAssertEqual(matches, ["note.rtf:2: before and coloured text."])
  }

  func testRTFAppendPreservesExistingCharacterFormattingAndExactUndo() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    var beforeAttributes: NSDictionary?
    let before = try XCTUnwrap(NSAttributedString(rtf: original, documentAttributes: &beforeAttributes))
    // AppKit materializes implicit RTF paragraph defaults on export. Compare those with an
    // unchanged export, while keeping direct equality for every explicitly supplied attribute.
    let canonicalData = try XCTUnwrap(before.rtf(from: NSRange(location: 0, length: before.length),
      documentAttributes: beforeAttributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]))
    let canonical = try XCTUnwrap(NSAttributedString(rtf: canonicalData, documentAttributes: nil))
    let result = await AgentFileTools(workspace: workspace).execute(name: "append_file",
      arguments: .object(["path": .string("note.rtf"), "content": .string("\nAdded 🌿")]))
    XCTAssertTrue(result.success, result.text)
    let data = try Data(contentsOf: root.appendingPathComponent("Project/note.rtf"))
    let after = try XCTUnwrap(NSAttributedString(rtf: data, documentAttributes: nil))
    XCTAssertEqual(after.string, before.string + "\nAdded 🌿")
    for index in 0..<before.length {
      var expected = before.attributes(at: index, effectiveRange: nil)
      if expected[.paragraphStyle] == nil { expected[.paragraphStyle] = canonical.attribute(.paragraphStyle, at: index, effectiveRange: nil) }
      XCTAssertTrue(NSDictionary(dictionary: expected).isEqual(to: after.attributes(at: index, effectiveRange: nil)), "Character \(index)")
    }
    _ = try await workspace.undo(workspace.changeSet())
    XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Project/note.rtf")), original)
  }

  func testRTFPatchPreservesFormattingAndUndoRestoresExactBytesAfterRestart() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let result = await AgentFileTools(workspace: workspace).execute(name: "apply_patch", arguments: .object([
      "path": .string("note.rtf"), "old_text": .string("before"), "new_text": .string("after 👋")]))
    XCTAssertTrue(result.success, result.text)
    let saved = try Data(contentsOf: root.appendingPathComponent("Project/note.rtf"))
    let decoded = try XCTUnwrap(NSAttributedString(rtf: saved, documentAttributes: nil))
    XCTAssertEqual(decoded.string, "Heading\nafter 👋 and coloured text.")
    let bold = try XCTUnwrap(decoded.attribute(.font, at: 8, effectiveRange: nil) as? NSFont)
    XCTAssertTrue(bold.fontDescriptor.symbolicTraits.contains(.bold))
    let colorIndex = (decoded.string as NSString).range(of: "coloured").location
    let color = try XCTUnwrap((decoded.attribute(.foregroundColor, at: colorIndex, effectiveRange: nil) as? NSColor)?.usingColorSpace(.deviceRGB))
    let beforeDocument = try XCTUnwrap(NSAttributedString(rtf: original, documentAttributes: nil))
    let beforeIndex = (beforeDocument.string as NSString).range(of: "coloured").location
    let beforeColor = try XCTUnwrap((beforeDocument.attribute(.foregroundColor, at: beforeIndex, effectiveRange: nil) as? NSColor)?.usingColorSpace(.deviceRGB))
    XCTAssertEqual(color.redComponent, beforeColor.redComponent, accuracy: 0.01)
    XCTAssertEqual(color.greenComponent, beforeColor.greenComponent, accuracy: 0.01)
    XCTAssertEqual(color.blueComponent, beforeColor.blueComponent, accuracy: 0.01)
    let id = await workspace.changeSet().id
    let record = try WorkspaceJournalStore(directory: root.appendingPathComponent("Recovery")).load(id)
    XCTAssertEqual(record.changes.first?.before.data, original)
    XCTAssertEqual(record.changes.first?.after.data, saved)
    let reopened = try WorkspaceService(selection: record.selection, accessLevel: .readWrite,
      journalDirectory: root.appendingPathComponent("Recovery"))
    _ = try await reopened.undo(record)
    XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Project/note.rtf")), original)
  }

  func testRTFReplacementAndCreationKeepRichTextFormat() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    try await workspace.apply([.write(path: "note.rtf", content: "Heading\nafter and coloured text."),
      .create(path: "new.rtf", content: "New {note} \\ café 👋")])
    let saved = try Data(contentsOf: root.appendingPathComponent("Project/note.rtf"))
    XCTAssertTrue(saved.starts(with: Data(#"{\rtf"#.utf8)))
    let text = try await workspace.readFile("new.rtf")
    XCTAssertEqual(text, "New {note} \\ café 👋")
    let record = await workspace.changeSet()
    _ = try await workspace.undo(record)
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Project/new.rtf").path))
    XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Project/note.rtf")), original)
  }

  func testLocalRTFRequiresCloudConsentOrUsesDisclosedFallback() async throws {
    for available in [true, false] {
      let notice = expectation(description: "Protected RTF policy is disclosed")
      let (root, workspace) = try fixture(policy: .local(cloudAvailability: {
        available ? .available(modelID: "codex") : .unavailable(reason: "Offline")
      }, notice: { value in
        if available { XCTAssertEqual(value, .cloudRequired(paths: ["note.rtf"], modelID: "codex")) }
        else { XCTAssertEqual(value, .localFallback(paths: ["note.rtf"], reason: "Offline")) }
        notice.fulfill()
      }))
      defer { try? FileManager.default.removeItem(at: root) }
      let result = await AgentFileTools(workspace: workspace).execute(name: "apply_patch", arguments: .object([
        "path": .string("note.rtf"), "old_text": .string("before"), "new_text": .string("after")]))
      XCTAssertEqual(result.success, !available)
      XCTAssertEqual(result.requiresCloudConsent, available)
      await fulfillment(of: [notice], timeout: 1)
      let text = try await workspace.readFile("note.rtf")
      XCTAssertTrue(text.contains(available ? "before" : "after"))
      let record = await workspace.changeSet()
      if !available { _ = try await workspace.undo(record) }
      XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Project/note.rtf")), original)
    }
    XCTAssertEqual(WorkspaceWriteClassifier.classify(path: "disguised.txt", data: original, createdBySpotlight: false), .protectedWrite)
  }

  func testEditsKeepTheByteOrderMark() throws {
    let mark = Data([0xEF, 0xBB, 0xBF])
    let data = mark + Data("a,b\n1,2\n".utf8)
    XCTAssertEqual(try WorkspaceDocument.edit(path: "x.csv", data: data, oldText: "1,2", content: "3,4"), mark + Data("a,b\n3,4\n".utf8))
    XCTAssertEqual(try WorkspaceDocument.edit(path: "x.csv", data: data, content: "c\n"), mark + Data("c\n".utf8))
  }

  func testEditsKeepWindowsLineBreaks() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("Project/windows.txt")
    try Data("one\r\ntwo\r\n".utf8).write(to: file)
    _ = try await workspace.readExcerpt("windows.txt")
    try await workspace.apply([.patch(path: "windows.txt", old: "one\ntwo", new: "1\n2")], requireObservedPatch: true)
    XCTAssertEqual(try Data(contentsOf: file), Data("1\r\n2\r\n".utf8))
    try await workspace.apply([.append(path: "windows.txt", content: "3\n")])
    XCTAssertEqual(try Data(contentsOf: file), Data("1\r\n2\r\n3\r\n".utf8))
    try await workspace.apply([.write(path: "windows.txt", content: "x\ny\n")])
    XCTAssertEqual(try Data(contentsOf: file), Data("x\r\ny\r\n".utf8))
    // A file that mixes both keeps what the model sent.
    XCTAssertEqual(try WorkspaceDocument.edit(path: "x.txt", data: Data("a\r\nb\n".utf8), oldText: "b", content: "c\nd"),
                   Data("a\r\nc\nd\n".utf8))
  }

  func testAPatchFindsAccentsStoredTheOtherWay() throws {
    let stored = "Cafe\u{301} menu\nCafe tables\n"
    XCTAssertEqual(try WorkspaceDocument.edit(path: "x.txt", data: Data(stored.utf8), oldText: "Caf\u{e9} menu", content: "Bar"),
                   Data("Bar\nCafe tables\n".utf8))
    XCTAssertThrowsError(try WorkspaceDocument.edit(path: "x.txt", data: Data((stored + stored).utf8), oldText: "Caf\u{e9} menu", content: "Bar")) {
      XCTAssertEqual($0 as? FileModeError, .patchAmbiguous)
    }
  }

  func testRTFReplacementsRespectUnicodeCharacterBoundaries() throws {
    for (before, after) in [("👨 hello", "👩 hello"), ("café 👋", "café 🌈"), ("", "New 👋"),
      ("Remove all", ""), ("heading\nbefore\nend", "heading\nafter\nend")] {
      let data = try WorkspaceDocument.create(path: "note.rtf", content: before)
      let edited = try WorkspaceDocument.edit(path: "note.rtf", data: data, content: after)
      XCTAssertEqual(try WorkspaceDocument.text(path: "note.rtf", data: edited), after)
    }
  }

  func testLocalPatchRequiresWholeLinesForStructuralChanges() throws {
    for path in ["note.txt", "note.rtf"] {
      for (text, old, replacement) in [
        ("let message = \"before\"\n", "before", "after\n"),
        ("Status: before.\n", "Status: before.", "Status: after.\n"),
        ("Size: small\nKeep: yes\n", "Size: small\n", "Size: large\nKeep: yes\n")
      ] {
        let data = try WorkspaceDocument.create(path: path, content: text)
        XCTAssertThrowsError(try WorkspaceDocument.edit(path: path, data: data, oldText: old,
          content: replacement, strictPatch: true)) { XCTAssertEqual($0 as? FileModeError, .patchBoundary) }
        XCTAssertEqual(try WorkspaceDocument.text(path: path, data: data), text)
      }
      for (text, old, replacement, expected) in [
        ("Status: before.\n", "Status: before.\n", "Status:\nafter.\n", "Status:\nafter.\n"),
        ("Size: small\nKeep: yes\n", "Size: small\nKeep: yes\n", "Size: large\nKeep: yes\nKeep: yes\n", "Size: large\nKeep: yes\nKeep: yes\n"),
        ("Same\nSame\n", "Same\nSame\n", "Same\nSame\n", "Same\nSame\n"),
        ("Before", "Before", "Before\nAdded", "Before\nAdded")
      ] {
        let data = try WorkspaceDocument.create(path: path, content: text)
        let edited = try WorkspaceDocument.edit(path: path, data: data, oldText: old,
          content: replacement, strictPatch: true)
        XCTAssertEqual(try WorkspaceDocument.text(path: path, data: edited), expected)
      }
    }
  }

  func testMalformedRTFComplexContentAndAmbiguousPatchesLeaveFileUntouched() throws {
    for data in [Data("plain text mislabeled as rich text".utf8),
      Data(#"{\rtf1\ansi before {\pict\pngblip 00}}"#.utf8),
      Data(#"{\rtf1\ansi before {\field{\*\fldinst INCLUDETEXT other.txt}}}"#.utf8)] {
      XCTAssertThrowsError(try WorkspaceDocument.edit(path: "bad.rtf", data: data, content: "replacement"))
    }
    let duplicate = try WorkspaceDocument.create(path: "note.rtf", content: "before before")
    XCTAssertThrowsError(try WorkspaceDocument.edit(path: "note.rtf", data: duplicate, oldText: "before", content: "after"))
    XCTAssertThrowsError(try WorkspaceDocument.edit(path: "note.rtf", data: original, oldText: #"\b before"#, content: "after"))
    XCTAssertThrowsError(try WorkspaceDocument.edit(path: "note.rtf", data: original, content: "bad\0text"))
    XCTAssertEqual(try WorkspaceDocument.edit(path: "note.rtf", data: original, content: "Heading\nbefore and coloured text."), original)
  }

  func testFailedPartialRTFTransactionRollsBackOriginalBytes() async throws {
    let (root, workspace) = try fixture(failure: { if $0 == 1 { throw FileModeError.operation("Injected failure") } })
    defer { try? FileManager.default.removeItem(at: root) }
    do {
      try await workspace.apply([.patch(path: "note.rtf", old: "before", new: "after"), .create(path: "z-new.rtf", content: "new")])
      XCTFail("Expected rollback")
    } catch { }
    XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Project/note.rtf")), original)
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Project/z-new.rtf").path))
  }

  // MARK: PDFs

  private func pdf(pages: Int, text: String?, password: String? = nil) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 300, height: 300)
    let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box,
      password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }))
    for _ in 0..<pages {
      context.beginPDFPage(nil)
      if let text {
        context.textPosition = CGPoint(x: 20, y: 150)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])), context)
      }
      context.endPDFPage()
    }
    context.closePDF()
    return data as Data
  }

  func testAPDFThatCannotBeReadSaysWhy() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let project = root.appendingPathComponent("Project")
    try pdf(pages: 1, text: nil).write(to: project.appendingPathComponent("scan.pdf"))
    try pdf(pages: 1, text: "Locked", password: "x").write(to: project.appendingPathComponent("locked.pdf"))
    try pdf(pages: 201, text: "Page").write(to: project.appendingPathComponent("long.pdf"))
    try Data("not a PDF".utf8).write(to: project.appendingPathComponent("broken.pdf"))
    for (name, reason) in [("scan.pdf", "no selectable text"), ("locked.pdf", "password"), ("long.pdf", "201 pages"), ("broken.pdf", "can’t be opened")] {
      let result = await AgentFileTools(workspace: workspace).execute(name: "read_file", arguments: .object(["path": .string(name)]))
      XCTAssertFalse(result.success, name)
      XCTAssertFalse(result.terminal, "The task goes on without it")
      XCTAssertTrue(result.text.contains(reason), "\(name): \(result.text)")
    }
  }

  func testLaterPagesOfALargePDFDoNotExtractItAgain() async throws {
    let (root, workspace) = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    // Over the limit for other files, which can be edited.
    let file = root.appendingPathComponent("Project/big.pdf")
    let padding = Data("\n%".utf8) + Data(repeating: 0x20, count: WorkspaceAccess.fileLimit + 1) + Data("\n".utf8)
    var data = try pdf(pages: 2, text: "Quarterly report")
    data.append(padding)
    try data.write(to: file)
    let first = try await workspace.readExcerpt("big.pdf", limit: 9)
    XCTAssertEqual(first["text"].string, "Quarterly")
    let second = try await workspace.readExcerpt("big.pdf", offset: 10, limit: 6)
    XCTAssertEqual(second["text"].string, "report")
    let count = await workspace.extractionCount
    XCTAssertEqual(count, 1)
    try pdf(pages: 1, text: "Changed").write(to: file)
    let changed = try await workspace.readExcerpt("big.pdf", limit: 7)
    XCTAssertEqual(changed["text"].string, "Changed", "A changed file is read again")
  }
}
