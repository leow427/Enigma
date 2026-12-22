import SwiftUI
import XCTest
@testable import Enigma

final class EnigmaThemeTests: XCTestCase {
  private let palettes: [(String, EnigmaPalette)] = [("Paper", .paper), ("Ink", .ink)]

  func testHexColorsParseIntoSRGBComponents() {
    let color = EnigmaColor(hex: 0x3F5A12, opacity: 0.5)
    XCTAssertEqual(color.red, 63.0 / 255, accuracy: 0.0001)
    XCTAssertEqual(color.green, 90.0 / 255, accuracy: 0.0001)
    XCTAssertEqual(color.blue, 18.0 / 255, accuracy: 0.0001)
    XCTAssertEqual(color.opacity, 0.5)
  }

  func testPalettesMatchTheStyleGuidesTable() {
    // Mirrors the color table in docs/design/UI-Style.md.
    let expected: [(KeyPath<EnigmaPalette, EnigmaColor>, paper: EnigmaColor, ink: EnigmaColor)] = [
      (\.background, EnigmaColor(hex: 0xF3EEE4), EnigmaColor(hex: 0x151716)),
      (\.sidebar, EnigmaColor(hex: 0xE8E1D3), EnigmaColor(hex: 0x0F1110)),
      (\.surface, EnigmaColor(hex: 0xFCFAF5), EnigmaColor(hex: 0x212524)),
      (\.menu, EnigmaColor(hex: 0xFFFFFF), EnigmaColor(hex: 0x2C302F)),
      (\.userBubble, EnigmaColor(hex: 0xE6DFD0), EnigmaColor(hex: 0x2B2F2D)),
      (\.textPrimary, EnigmaColor(hex: 0x211E19), EnigmaColor(hex: 0xECEEEA)),
      (\.textSecondary, EnigmaColor(hex: 0x5B554A), EnigmaColor(hex: 0xAEB4AE)),
      (\.textTertiary, EnigmaColor(hex: 0x827B6D), EnigmaColor(hex: 0x949A94)),
      (\.hairline, EnigmaColor(hex: 0x24201A, opacity: 0.10), EnigmaColor(hex: 0xECEEEA, opacity: 0.09)),
      (\.border, EnigmaColor(hex: 0x24201A, opacity: 0.18), EnigmaColor(hex: 0xECEEEA, opacity: 0.16)),
      (\.hover, EnigmaColor(hex: 0x24201A, opacity: 0.05), EnigmaColor(hex: 0xECEEEA, opacity: 0.06)),
      (\.accent, EnigmaColor(hex: 0x3F5A12), EnigmaColor(hex: 0xC6E85A)),
      (\.onAccent, EnigmaColor(hex: 0xF5F8EA), EnigmaColor(hex: 0x14180A)),
      (\.accentText, EnigmaColor(hex: 0x4A6A14), EnigmaColor(hex: 0xC3DF6E)),
      (\.characterBody, EnigmaColor(hex: 0xC3DE5E), EnigmaColor(hex: 0xA6C83E)),
      (\.characterInk, EnigmaColor(hex: 0x211E19), EnigmaColor(hex: 0xECEFE6)),
      (\.warning, EnigmaColor(hex: 0xE0A33B), EnigmaColor(hex: 0xE8A93A)),
      (\.contextHigh, EnigmaColor(hex: 0xB8800F), EnigmaColor(hex: 0xE8A93A)),
      (\.contextFull, EnigmaColor(hex: 0xB3261E), EnigmaColor(hex: 0xF28478)),
      (\.contextTrack, EnigmaColor(hex: 0x24201A, opacity: 0.14), EnigmaColor(hex: 0xECEEEA, opacity: 0.17)),
      (\.codeKeyword, EnigmaColor(hex: 0x8A3B6E), EnigmaColor(hex: 0xD9A3CC)),
      (\.codeString, EnigmaColor(hex: 0x3F6B1A), EnigmaColor(hex: 0xB4D480)),
      (\.codeNumber, EnigmaColor(hex: 0xA04A12), EnigmaColor(hex: 0xE3B083)),
      (\.codeComment, EnigmaColor(hex: 0x6E685C), EnigmaColor(hex: 0x949A94)),
      (\.codeType, EnigmaColor(hex: 0x1D6375), EnigmaColor(hex: 0x8CC6D6)),
      (\.codeVariable, EnigmaColor(hex: 0x3A4FA0), EnigmaColor(hex: 0xB2BCF0)),
      (\.controlEdge, EnigmaColor(hex: 0x857E6E), EnigmaColor(hex: 0x747A74)),
      (\.statusLocal, EnigmaColor(hex: 0x4A6A14), EnigmaColor(hex: 0xC3DF6E)),
      (\.statusCloud, EnigmaColor(hex: 0x1F5C99), EnigmaColor(hex: 0x8FBFF0)),
      (\.success, EnigmaColor(hex: 0x4A6A14), EnigmaColor(hex: 0xC3DF6E)),
      (\.attention, EnigmaColor(hex: 0x87560A), EnigmaColor(hex: 0xEBB24A)),
      (\.error, EnigmaColor(hex: 0xB3261E), EnigmaColor(hex: 0xF68F83)),
    ]
    XCTAssertEqual(expected.count, 32)
    for (token, paper, ink) in expected {
      XCTAssertEqual(EnigmaPalette.paper[keyPath: token], paper, "\(token)")
      XCTAssertEqual(EnigmaPalette.ink[keyPath: token], ink, "\(token)")
    }
  }

  func testContrastRatioMatchesWCAGExtremes() {
    let black = EnigmaColor(hex: 0x000000)
    let white = EnigmaColor(hex: 0xFFFFFF)
    XCTAssertEqual(black.contrastRatio(on: white), 21, accuracy: 0.01)
    XCTAssertEqual(white.contrastRatio(on: white), 1, accuracy: 0.01)
  }

  func testTextIsReadableOnEverySurfaceItAppearsOn() {
    for (name, palette) in palettes {
      for surface in [palette.background, palette.sidebar, palette.surface, palette.menu, palette.userBubble] {
        XCTAssertGreaterThanOrEqual(palette.textPrimary.contrastRatio(on: surface), 7, name)
      }
      for surface in [palette.background, palette.sidebar, palette.surface, palette.menu, palette.userBubble] {
        XCTAssertGreaterThanOrEqual(palette.textSecondary.contrastRatio(on: surface), 4.5, name)
        // Tertiary text is only for timestamps, hints, and placeholders.
        XCTAssertGreaterThanOrEqual(palette.textTertiary.contrastRatio(on: surface), 3, name)
      }
      for surface in [palette.background, palette.sidebar, palette.surface, palette.menu] {
        XCTAssertGreaterThanOrEqual(palette.accentText.contrastRatio(on: surface), 4.5, name)
      }
      XCTAssertGreaterThanOrEqual(palette.onAccent.contrastRatio(on: palette.accent), 4.5, name)
      // Code blocks sit on `surface`.
      for syntax in [palette.codeKeyword, palette.codeString, palette.codeNumber,
                     palette.codeComment, palette.codeType, palette.codeVariable] {
        XCTAssertGreaterThanOrEqual(syntax.contrastRatio(on: palette.surface), 4.5, name)
      }
    }
  }

  func testMeaningColoursReadAndControlEdgesShowOnEverySurface() {
    for (name, palette) in palettes {
      let surfaces = [palette.background, palette.sidebar, palette.surface, palette.menu]
      for surface in surfaces {
        for color in [palette.statusLocal, palette.statusCloud, palette.success, palette.attention, palette.error] {
          XCTAssertGreaterThanOrEqual(color.contrastRatio(on: surface), 4.5, "\(name) \(color) on \(surface)")
        }
        XCTAssertGreaterThanOrEqual(palette.controlEdge.contrastRatio(on: surface), 3, "\(name) \(surface)")
      }
      XCTAssertEqual(Set([palette.statusLocal, palette.statusCloud, palette.attention, palette.error].map { "\($0)" }).count, 4,
                     "Each meaning is its own colour")
    }
  }

  func testMenusAndSurfacesAreOpaque() {
    for (name, palette) in palettes {
      for color in [palette.background, palette.sidebar, palette.surface, palette.menu, palette.userBubble] {
        XCTAssertEqual(color.opacity, 1, name)
      }
    }
  }

  func testCharacterOutlineStandsOutOnEveryCanvas() {
    // The outline, legs, and antenna carry the silhouette; the body fill may be close to the page.
    for (name, palette) in palettes {
      for canvas in [palette.background, palette.surface] {
        XCTAssertGreaterThanOrEqual(palette.characterInk.contrastRatio(on: canvas), 3, name)
      }
    }
  }

  func testAppearanceFollowsTheMacOnlyInSystemMode() {
    XCTAssertEqual(EnigmaAppearance.system.palette(for: .light), .paper)
    XCTAssertEqual(EnigmaAppearance.system.palette(for: .dark), .ink)
    XCTAssertEqual(EnigmaAppearance.paper.palette(for: .dark), .paper)
    XCTAssertEqual(EnigmaAppearance.ink.palette(for: .light), .ink)
    XCTAssertNil(EnigmaAppearance.system.colorScheme)
    XCTAssertEqual(EnigmaAppearance.paper.colorScheme, .light)
    XCTAssertEqual(EnigmaAppearance.ink.colorScheme, .dark)
  }

  func testSpringsMatchTheirRoleInTheSpec() {
    let calm = [EnigmaMotion.screenChange, EnigmaMotion.panelToWindow, EnigmaMotion.menu, EnigmaMotion.pageChange, EnigmaMotion.sidebar,
                EnigmaMotion.selectionDot]
    let settling = [EnigmaMotion.composerDock, EnigmaMotion.rowEnter]
    let physical = [EnigmaMotion.switchKnob, EnigmaMotion.characterFollow, EnigmaMotion.characterSquash]
    for spring in calm + settling + physical {
      XCTAssertGreaterThan(spring.response, 0)
    }
    for spring in calm {
      XCTAssertEqual(spring.dampingFraction, 1)
    }
    for spring in settling {
      XCTAssertGreaterThanOrEqual(spring.dampingFraction, 0.85)
      XCTAssertLessThan(spring.dampingFraction, 1)
    }
    for spring in physical {
      XCTAssertGreaterThan(spring.dampingFraction, 0)
      XCTAssertLessThan(spring.dampingFraction, 0.85)
    }
  }
}

/// The composer's context ring (F35 CP5).
final class ContextRingTests: XCTestCase {
  private func usage(_ fraction: Double) -> ContextUsage {
    ContextUsage(usedTokens: Int((fraction * 10_000).rounded()), limitTokens: 10_000)
  }

  func testRingLevelColours() {
    for palette in [EnigmaPalette.paper, .ink] {
      XCTAssertEqual(ContextRing.color(for: usage(0.699).level, palette: palette), palette.accent)
      XCTAssertEqual(ContextRing.color(for: usage(0.70).level, palette: palette), palette.contextHigh)
      XCTAssertEqual(ContextRing.color(for: usage(0.899).level, palette: palette), palette.contextHigh)
      XCTAssertEqual(ContextRing.color(for: usage(0.90).level, palette: palette), palette.contextFull)
    }
  }

  func testRingFillIsExactFraction() {
    XCTAssertEqual(ContextUsage(usedTokens: 1_234, limitTokens: 3_328).fraction, 1_234.0 / 3_328, accuracy: 1e-12)
  }

  func testNewTokensMeetContrast() {
    // Non-text graphics: 3:1 against the composer's surface.
    for (name, palette) in [("paper", EnigmaPalette.paper), ("ink", .ink)] {
      for color in [palette.accent, palette.contextHigh, palette.contextFull] {
        XCTAssertGreaterThanOrEqual(color.contrastRatio(on: palette.surface), 3, name)
      }
    }
  }

  func testRingHelpText() {
    XCTAssertEqual(ContextRing.help(ContextUsage(usedTokens: 714, limitTokens: 1_000)), "28% of context left")
    XCTAssertEqual(ContextRing.help(ContextUsage(usedTokens: 92, limitTokens: 100)),
                   "8% of context left. Earlier messages will be summarized.")
  }

  func testRingTokenLineFormatsThousands() {
    XCTAssertEqual(ContextRing.tokenLine(ContextUsage(usedTokens: 640, limitTokens: 8_192)), "640 of 8.2K tokens used")
    XCTAssertEqual(ContextRing.tokenLine(ContextUsage(usedTokens: 12_345, limitTokens: 65_536)), "12K of 66K tokens used")
    XCTAssertEqual(ContextRing.tokens(9_999), "10K")
    XCTAssertEqual(ContextRing.tokens(9_949), "9.9K")
    XCTAssertEqual(ContextRing.tokens(1_250), "1.3K")
    XCTAssertEqual(ContextRing.tokens(999), "999")
  }

  func testRingVoiceOverValue() {
    XCTAssertEqual(ContextRing.accessibilityValue(ContextUsage(usedTokens: 640, limitTokens: 8_192)),
                   "640 of 8.2K tokens used\n92% of context left")
    XCTAssertEqual(ContextRing.accessibilityValue(ContextUsage(usedTokens: 92, limitTokens: 100)),
                   "92 of 100 tokens used\n8% of context left. Earlier messages will be summarized.")
  }
}

final class SourceBadgeTests: XCTestCase {
  private let palettes: [(String, EnigmaPalette)] = [("Paper", .paper), ("Ink", .ink)]

  private func source(_ address: String) -> WebSearchSource {
    WebSearchSource(title: "", url: URL(string: address)!)
  }

  func testSourceBadgesTakeTheSitesInitial() {
    XCTAssertEqual(SourceBadge.letter(for: source("https://en.wikipedia.org/wiki/Willis_Tower")), "W")
    XCTAssertEqual(SourceBadge.letter(for: source("https://www.bbc.co.uk/news")), "B")
    XCTAssertEqual(SourceBadge.letter(for: source("https://maps.apple.com/?q=cafe")), "A")
    XCTAssertEqual(SourceBadge.letter(for: source("https://localhost/page")), "L")
  }

  func testSourceBadgesKeepASitesColourAndShowDistinctSites() {
    let wiki = source("https://en.wikipedia.org/a"), otherWiki = source("https://de.wikipedia.org/b")
    for (name, palette) in palettes {
      XCTAssertEqual(SourceBadge.color(for: wiki, in: palette), SourceBadge.color(for: otherWiki, in: palette), name)
      XCTAssertTrue(SourceBadge.colors(in: palette).contains(SourceBadge.color(for: wiki, in: palette)), name)
    }
    let leading = SourceBadge.leading(
      [wiki, otherWiki, source("https://bbc.co.uk"), source("https://nasa.gov"), source("https://apple.com")], count: 3)
    XCTAssertEqual(leading.map(SourceBadge.letter(for:)), ["W", "B", "N"])
  }

  func testSourceBadgeLettersReadOnEveryBadgeColour() {
    for (name, palette) in palettes {
      for colour in SourceBadge.colors(in: palette) {
        XCTAssertGreaterThanOrEqual(SourceBadge.letterColor(in: palette).contrastRatio(on: colour), 4.5, "\(name) \(colour)")
      }
    }
  }
}
