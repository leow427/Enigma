import XCTest
@testable import Enigma

/// F39 spec §5: what a saved file is called.
final class SaveNameAcceptanceTests: XCTestCase {
  // MARK: Cleaning

  func testANameNeverCarriesAPath() {
    XCTAssertEqual(SaveName.cleaned("../../Library/LaunchAgents/notes.txt"), "notes.txt")
    XCTAssertEqual(SaveName.cleaned("/etc/hosts.txt"), "hosts.txt")
    XCTAssertEqual(SaveName.cleaned("a:b.txt"), "a-b.txt")
  }

  func testControlCharactersAndEdgeSpacesAndDotsAreDropped() {
    XCTAssertEqual(SaveName.cleaned("no\u{0}te\u{7}s\n.txt"), "notes.txt")
    XCTAssertEqual(SaveName.cleaned("  notes.txt. . "), "notes.txt")
    XCTAssertEqual(SaveName.cleaned("..notes.txt"), "notes.txt")
  }

  func testOnlyAnAllowedDotfileKeepsItsLeadingDot() {
    XCTAssertEqual(SaveName.cleaned(".gitignore"), ".gitignore")
    XCTAssertEqual(SaveName.cleaned(".env.example"), ".env.example")
    XCTAssertEqual(SaveName.cleaned(".zshrc"), "zshrc")
  }

  func testALongNameIsCutAtAWordBeforeItsExtension() {
    let name = SaveName.cleaned(Array(repeating: "elephant", count: 30).joined(separator: " ") + ".txt")
    XCTAssertLessThanOrEqual(name.count, 100)
    XCTAssertGreaterThan(name.count, 80)
    XCTAssertTrue(name.hasSuffix("elephant.txt"), name)
    let unbroken = SaveName.cleaned(String(repeating: "a", count: 300) + ".txt")
    XCTAssertLessThanOrEqual(unbroken.count, 100)
    XCTAssertTrue(unbroken.hasSuffix("a.txt"), unbroken)
  }

  func testAnEmptyNameIsUntitled() {
    for name in ["", "   ", "..."] { XCTAssertEqual(SaveName.cleaned(name), "untitled", name) }
  }

  // MARK: Code blocks

  func testACodeBlockIsNamedByACommentOnItsFirstLine() {
    XCTAssertEqual(SaveName.code("# calc.py\nprint(1)", language: "python", textAbove: nil), "calc.py")
    XCTAssertEqual(SaveName.code("// main.swift\nprint(1)", language: "swift", textAbove: nil), "main.swift")
    XCTAssertEqual(SaveName.code("<!-- index.html -->\n<p>Hi</p>", language: "html", textAbove: nil), "index.html")
    XCTAssertEqual(SaveName.code("-- query.sql\nSELECT 1", language: "sql", textAbove: nil), "query.sql")
  }

  func testACodeBlockIsElseNamedByTheLineJustAboveIt() {
    XCTAssertEqual(SaveName.code("print(1)", language: "python", textAbove: "Not `old.py`.\n\nSave this as `calc.py`:"), "calc.py")
    XCTAssertEqual(SaveName.code("print(1)", language: "python", textAbove: "**calc.py**"), "calc.py")
    XCTAssertEqual(SaveName.code("# first.py\nprint(1)", language: "python", textAbove: "`second.py`"), "first.py", "The comment wins")
    XCTAssertEqual(SaveName.code("print(1)", language: "python", textAbove: "See `old.py`.\n\nThen run this:"), "untitled.py",
                   "Only the last line counts")
  }

  func testACodeBlockWithNoNameIsUntitledWithItsLanguagesExtension() {
    XCTAssertEqual(SaveName.code("print(1)", language: "python", textAbove: nil), "untitled.py")
    XCTAssertEqual(SaveName.code("FROM alpine", language: "dockerfile", textAbove: nil), "Dockerfile")
    XCTAssertEqual(SaveName.code("all:", language: "makefile", textAbove: nil), "Makefile")
    XCTAssertEqual(SaveName.code("$ ls", language: "console", textAbove: nil), "untitled.txt")
    XCTAssertEqual(SaveName.code("+++", language: "brainfuck", textAbove: nil), "untitled.md")
    XCTAssertEqual(SaveName.code("hello", language: nil, textAbove: nil), "untitled.md")
  }

  func testAFoundNameKeepsAKnownExtensionAndTakesTheTagsForAnUnknownOne() {
    XCTAssertEqual(SaveName.code("# data.json\n{}", language: "python", textAbove: nil), "data.json")
    XCTAssertEqual(SaveName.code("# calc.zzz\nprint(1)", language: "python", textAbove: nil), "calc.py")
  }

  // MARK: Replies

  func testAReplyIsNamedByItsFirstHeadingElseItsFirstLine() {
    XCTAssertEqual(SaveName.reply("Here you go.\n\n## Why **cats** are great\n\nText"), "Why cats are great")
    XCTAssertEqual(SaveName.reply("Cats are *very* `soft`\n\nMore"), "Cats are very soft")
  }

  func testALongReplyNameIsCutAtAWordAndAnEmptyOneHasAName() {
    let line = "Cats have lived beside people for thousands of years and still do"
    let name = SaveName.reply("# \(line)")
    XCTAssertTrue((25...45).contains(name.count), name)
    XCTAssertTrue(line.hasPrefix(name + " "), "Cut between words: \(name)")
    XCTAssertEqual(SaveName.reply(""), "Enigma reply")
  }
}
