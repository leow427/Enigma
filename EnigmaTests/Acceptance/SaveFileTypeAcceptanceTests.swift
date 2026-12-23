import XCTest
@testable import Enigma

/// F39 spec §4: what each file name is saved as.
final class SaveFileTypeAcceptanceTests: XCTestCase {
  private func type(_ name: String, in location: SaveFileType.Location = .enigmaFolder) -> SaveFileType {
    SaveFileType.resolve(name: name, in: location)
  }

  private func isMarkdown(_ type: SaveFileType) -> Bool {
    if case .markdownFallback = type { return true }
    return false
  }

  private func check(_ names: [String], are expected: SaveFileType, line: UInt = #line) {
    for location in SaveFileType.Location.allCases {
      let wrong = names.filter { type($0, in: location) != expected }
      XCTAssertEqual(wrong, [], "Not \(expected) in \(location)", line: line)
    }
  }

  private func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }

  func testWordPDFAndRichTextAreMadeAsDocuments() {
    check(["Cats.docx", "CATS.DOCX"], are: .docx)
    check(["Cats.pdf"], are: .pdf)
    check(["Cats.rtf"], are: .rtf)
  }

  func testCommonCodeTypesAreSavedAsWritten() {
    check(words("py js swift c h cpp hpp m mm java go rs rb php cs sh lua pl css html json yml xml csv txt PY").map { "file.\($0)" },
          are: .text)
  }

  func testTextTypesMacOSDoesNotKnowAreSavedAsWritten() {
    let extensions = words("""
      ts tsx jsx mjs cjs vue svelte astro kt kts dart scala sc gradle groovy toml ini cfg conf env properties lock prisma
      graphql gql proto tf tfvars hcl nix zig nim jl ex exs erl hrl clj cljs edn elm fs fsx ml mli hs rkt lisp el vim ps1
      psm1 bat cmd fish zsh bash sql scss sass less styl md markdown mdx rst adoc tex bib ipynb sol v sv vhd asm s wat cu
      metal glsl hlsl wgsl cmake mk d cr pas f90 cob ada pl pm r rmd log diff patch srt vtt ics vcf svg plist
      """)
    check(extensions.map { "file.\($0)" }, are: .text)
  }

  func testKnownNamesWithoutAnExtensionAreKeptAndOthersBecomeMarkdown() {
    check(words("""
      Dockerfile Containerfile Makefile GNUmakefile Gemfile Rakefile Podfile Brewfile Procfile Justfile Vagrantfile Jenkinsfile
      LICENSE README CODEOWNERS .gitignore .gitattributes .editorconfig .dockerignore .prettierrc .eslintrc .npmrc .nvmrc
      .env.example
      """), are: .text)
    for location in SaveFileType.Location.allCases { XCTAssertTrue(isMarkdown(type("shopping list", in: location))) }
  }

  func testAnUnknownTextTypeBecomesMarkdownInEnigmasFolderAndIsKeptInAnAttachedOne() {
    for name in ["main.gleam", "notes.zzz"] {
      XCTAssertTrue(isMarkdown(type(name, in: .enigmaFolder)), name)
      XCTAssertEqual(type(name, in: .attachedFolder), .text, name)
    }
  }

  func testFormatsEnigmaCantMakeBecomeMarkdownAndSayWhy() {
    // The last row is on no list: macOS says they are images, sound, video and archives.
    for ending in words("""
      xlsx xls numbers pptx ppt key pages doc odt ods odp epub png jpg jpeg gif heic webp mp3 wav m4a mp4 mov zip tar gz dmg
      tiff bmp aiff avi iso
      """) {
      check(["Budget.\(ending)"], are: .markdownFallback(reason: "Enigma can't make .\(ending) files."))
    }
  }

  /// The safety rule: a file that runs or opens something when it's double-clicked is never saved as one.
  func testLaunchersBecomeMarkdownAndSayWhy() {
    for ending in words("""
      command tool terminal app pkg mpkg workflow scpt applescript webloc inetloc fileloc url desktop
      """) {
      let reason = "Enigma doesn't save .\(ending) files, because they can run when opened."
      check(["Setup.\(ending)"], are: .markdownFallback(reason: reason))
      for location in SaveFileType.Location.allCases {
        XCTAssertTrue(isMarkdown(type("Setup.\(ending.uppercased())", in: location)), "Capitals don't get around it: \(ending)")
      }
    }
  }

  func testEachLanguageTagGivesItsExtension() {
    let expected = """
      python:py py:py javascript:js js:js typescript:ts ts:ts tsx:tsx jsx:jsx swift:swift kotlin:kt java:java go:go rust:rs c:c
      cpp:cpp c++:cpp csharp:cs c#:cs objective-c:m objc:m ruby:rb php:php dart:dart scala:scala lua:lua r:r julia:jl perl:pl
      haskell:hs elixir:ex sql:sql bash:sh sh:sh zsh:sh shell:sh fish:fish powershell:ps1 ps1:ps1 bat:bat html:html css:css
      scss:scss vue:vue svelte:svelte json:json yaml:yml yml:yml toml:toml xml:xml graphql:graphql proto:proto terraform:tf
      hcl:tf markdown:md md:md latex:tex tex:tex csv:csv text:txt plaintext:txt txt:txt diff:diff console:txt Python:py
      """
    for pair in words(expected).map({ $0.split(separator: ":").map(String.init) }) {
      XCTAssertEqual(SaveFileType.extension(forLanguage: pair[0]), pair[1], pair[0])
    }
    XCTAssertNil(SaveFileType.extension(forLanguage: "brainfuck"))
  }
}
