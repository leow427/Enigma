import AppKit
import SwiftUI

// Color, type, and motion tokens for the UI revamp.
// The spec and the mockups they come from are in docs/design/ui-revamp/.

/// An sRGB color kept as plain numbers so palettes can be compared and tested.
struct EnigmaColor: Equatable, Sendable {
  let red: Double
  let green: Double
  let blue: Double
  let opacity: Double

  init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.opacity = opacity
  }

  /// `hex` is `0xRRGGBB`.
  init(hex: UInt32, opacity: Double = 1) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: opacity
    )
  }

  var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
  var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: opacity) }

  /// This color laid over an opaque background.
  func composited(over background: EnigmaColor) -> EnigmaColor {
    EnigmaColor(
      red: red * opacity + background.red * (1 - opacity),
      green: green * opacity + background.green * (1 - opacity),
      blue: blue * opacity + background.blue * (1 - opacity)
    )
  }

  /// WCAG relative luminance of the opaque color.
  var relativeLuminance: Double {
    func linear(_ channel: Double) -> Double {
      channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  /// WCAG contrast ratio, from 1 to 21. Translucent colors are first composited
  /// over `background`.
  func contrastRatio(on background: EnigmaColor) -> Double {
    let foreground = composited(over: background).relativeLuminance
    let back = background.relativeLuminance
    return (max(foreground, back) + 0.05) / (min(foreground, back) + 0.05)
  }
}

struct EnigmaPalette: Equatable, Sendable {
  let background: EnigmaColor
  let sidebar: EnigmaColor
  let surface: EnigmaColor
  let menu: EnigmaColor
  let userBubble: EnigmaColor
  let textPrimary: EnigmaColor
  let textSecondary: EnigmaColor
  private(set) var textTertiary: EnigmaColor
  let hairline: EnigmaColor
  let border: EnigmaColor
  let hover: EnigmaColor
  let accent: EnigmaColor
  let onAccent: EnigmaColor
  let accentText: EnigmaColor
  let characterBody: EnigmaColor
  let characterInk: EnigmaColor
  let warning: EnigmaColor
  // The context ring (F35): its yellow and red, and its unfilled track.
  let contextHigh: EnigmaColor
  let contextFull: EnigmaColor
  let contextTrack: EnigmaColor
  // Syntax colours in code blocks, all readable on `surface`.
  let codeKeyword: EnigmaColor
  let codeString: EnigmaColor
  let codeNumber: EnigmaColor
  let codeComment: EnigmaColor
  let codeType: EnigmaColor
  let codeVariable: EnigmaColor
  /// Outlined buttons, the message field and a switch that's off: 3:1, so a control's edge can be seen.
  let controlEdge: EnigmaColor
  // What a glyph and its short word mean, never a whole card: where words go, what's on, what a rule
  // or a setting stopped, and what failed. Each always comes with its glyph.
  let statusLocal: EnigmaColor
  let statusCloud: EnigmaColor
  let success: EnigmaColor
  let attention: EnigmaColor
  let error: EnigmaColor

  /// Under Increase Contrast the faintest text reads as well as `textSecondary`.
  func increasingContrast(_ isIncreased: Bool) -> EnigmaPalette {
    guard isIncreased else { return self }
    var palette = self
    palette.textTertiary = textSecondary
    return palette
  }

  static let paper = EnigmaPalette(
    background: EnigmaColor(hex: 0xF3EEE4),
    sidebar: EnigmaColor(hex: 0xE8E1D3),
    surface: EnigmaColor(hex: 0xFCFAF5),
    menu: EnigmaColor(hex: 0xFFFFFF),
    userBubble: EnigmaColor(hex: 0xE6DFD0),
    textPrimary: EnigmaColor(hex: 0x211E19),
    textSecondary: EnigmaColor(hex: 0x5B554A),
    textTertiary: EnigmaColor(hex: 0x827B6D),
    hairline: EnigmaColor(hex: 0x24201A, opacity: 0.10),
    border: EnigmaColor(hex: 0x24201A, opacity: 0.18),
    hover: EnigmaColor(hex: 0x24201A, opacity: 0.05),
    accent: EnigmaColor(hex: 0x3F5A12),
    onAccent: EnigmaColor(hex: 0xF5F8EA),
    accentText: EnigmaColor(hex: 0x4A6A14),
    characterBody: EnigmaColor(hex: 0xC3DE5E),
    characterInk: EnigmaColor(hex: 0x211E19),
    warning: EnigmaColor(hex: 0xE0A33B),
    contextHigh: EnigmaColor(hex: 0xB8800F),
    contextFull: EnigmaColor(hex: 0xB3261E),
    contextTrack: EnigmaColor(hex: 0x24201A, opacity: 0.14),
    codeKeyword: EnigmaColor(hex: 0x8A3B6E),
    codeString: EnigmaColor(hex: 0x3F6B1A),
    codeNumber: EnigmaColor(hex: 0xA04A12),
    codeComment: EnigmaColor(hex: 0x6E685C),
    codeType: EnigmaColor(hex: 0x1D6375),
    codeVariable: EnigmaColor(hex: 0x3A4FA0),
    controlEdge: EnigmaColor(hex: 0x857E6E),
    statusLocal: EnigmaColor(hex: 0x4A6A14),
    statusCloud: EnigmaColor(hex: 0x1F5C99),
    success: EnigmaColor(hex: 0x4A6A14),
    attention: EnigmaColor(hex: 0x87560A),
    error: EnigmaColor(hex: 0xB3261E)
  )

  /// Dark: a neutral charcoal, so the lime character and the status colours are the only bright things.
  static let ink = EnigmaPalette(
    background: EnigmaColor(hex: 0x151716),
    sidebar: EnigmaColor(hex: 0x0F1110),
    surface: EnigmaColor(hex: 0x212524),
    menu: EnigmaColor(hex: 0x2C302F),
    userBubble: EnigmaColor(hex: 0x2B2F2D),
    textPrimary: EnigmaColor(hex: 0xECEEEA),
    textSecondary: EnigmaColor(hex: 0xAEB4AE),
    textTertiary: EnigmaColor(hex: 0x949A94),
    hairline: EnigmaColor(hex: 0xECEEEA, opacity: 0.09),
    border: EnigmaColor(hex: 0xECEEEA, opacity: 0.16),
    hover: EnigmaColor(hex: 0xECEEEA, opacity: 0.06),
    accent: EnigmaColor(hex: 0xC6E85A),
    onAccent: EnigmaColor(hex: 0x14180A),
    accentText: EnigmaColor(hex: 0xC3DF6E),
    characterBody: EnigmaColor(hex: 0xA6C83E),
    characterInk: EnigmaColor(hex: 0xECEFE6),
    warning: EnigmaColor(hex: 0xE8A93A),
    contextHigh: EnigmaColor(hex: 0xE8A93A),
    contextFull: EnigmaColor(hex: 0xF28478),
    contextTrack: EnigmaColor(hex: 0xECEEEA, opacity: 0.17),
    codeKeyword: EnigmaColor(hex: 0xD9A3CC),
    codeString: EnigmaColor(hex: 0xB4D480),
    codeNumber: EnigmaColor(hex: 0xE3B083),
    codeComment: EnigmaColor(hex: 0x949A94),
    codeType: EnigmaColor(hex: 0x8CC6D6),
    codeVariable: EnigmaColor(hex: 0xB2BCF0),
    controlEdge: EnigmaColor(hex: 0x747A74),
    statusLocal: EnigmaColor(hex: 0xC3DF6E),
    statusCloud: EnigmaColor(hex: 0x8FBFF0),
    success: EnigmaColor(hex: 0xC3DF6E),
    attention: EnigmaColor(hex: 0xEBB24A),
    error: EnigmaColor(hex: 0xF68F83)
  )
}

enum EnigmaAppearance: String, CaseIterable, Identifiable, Sendable {
  // Saved by name, so the cases keep the names the palettes had before they read Light and Dark.
  case system
  case paper
  case ink

  var id: String { rawValue }

  var title: String {
    switch self {
    case .system: "System"
    case .paper: "Light"
    case .ink: "Dark"
    }
  }

  /// The scheme to force on the window, or nil to follow the Mac.
  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .paper: .light
    case .ink: .dark
    }
  }

  func palette(for systemScheme: ColorScheme) -> EnigmaPalette {
    switch colorScheme ?? systemScheme {
    case .dark: .ink
    default: .paper
    }
  }
}

enum EnigmaTypography {
  /// Chrome, labels, and headings use the system font.
  static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight)
  }

  /// Only assistant replies are set in the serif.
  static let reply = Font.system(size: 15, design: .serif)

  /// The reply serif at another size or weight, for headings and tables inside a reply.
  static func reply(size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .serif)
  }

  /// Commands, metadata, hints, and stats.
  static func mono(_ size: CGFloat = 11.5, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
  }

  /// Status, stats, and metadata: mono in the chat, the UI font in Settings.
  static func detail(_ size: CGFloat = 11.5, weight: Font.Weight = .regular, settings: Bool) -> Font {
    settings ? ui(size, weight: weight) : mono(size, weight: weight)
  }

  // MARK: SF Symbols

  /// An SF Symbol, always at `.regular`: the weight whose line matches the
  /// tool icons' 1.75 stroke on a 24 pt grid, so glyphs from every screen
  /// draw one line.
  static func symbol(_ size: CGFloat) -> Font { .system(size: size, weight: .regular) }

  /// A glyph in a 30 × 28 icon button, like Attach or the sidebar toggle.
  static let iconButtonSymbol = symbol(15)
  /// A glyph in a 24 × 22 icon button, like Remove on a card or the compact
  /// panel's status button.
  static let smallIconButtonSymbol = symbol(12)
  /// A navigation row's glyph, in the sidebar and in Settings.
  static let navigationSymbol = symbol(14)
  /// A disclosure chevron beside text. A regular chevron thins to a hairline
  /// at 9 pt, so this one is semibold, which draws about the same line as
  /// the regular glyphs around it.
  static let disclosureSymbol = Font.system(size: 9, weight: .semibold)
}

/// A spring in Apple's response and damping terms, matching the mockups.
struct EnigmaSpring: Equatable, Sendable {
  let response: Double
  let dampingFraction: Double

  var animation: Animation { .spring(response: response, dampingFraction: dampingFraction) }
}

enum EnigmaMotion {
  static let screenChange = EnigmaSpring(response: 0.5, dampingFraction: 1)
  /// The compact panel growing into the window: quicker, since every question about a selection waits for it.
  static let panelToWindow = EnigmaSpring(response: 0.34, dampingFraction: 1)
  static let composerDock = EnigmaSpring(response: 0.36, dampingFraction: 0.9)
  static let menu = EnigmaSpring(response: 0.22, dampingFraction: 1)
  static let press = EnigmaSpring(response: 0.28, dampingFraction: 1)
  static let pageChange = EnigmaSpring(response: 0.3, dampingFraction: 1)
  static let rowEnter = EnigmaSpring(response: 0.32, dampingFraction: 0.95)
  static let selectionDot = EnigmaSpring(response: 0.2, dampingFraction: 1)
  static let sidebar = EnigmaSpring(response: 0.26, dampingFraction: 1)
  static let switchKnob = EnigmaSpring(response: 0.32, dampingFraction: 0.62)
  static let characterFollow = EnigmaSpring(response: 0.5, dampingFraction: 0.8)
  static let characterSquash = EnigmaSpring(response: 0.34, dampingFraction: 0.32)

  /// The character's fall, in points per second squared.
  static let characterGravity: Double = 2600
}

extension EnvironmentValues {
  /// The palette views draw with. Set it at the window root with `.enigmaTheme(_:)`.
  @Entry var enigmaPalette: EnigmaPalette = .paper
  /// The appearance the palette came from, so a sheet can apply the same one.
  @Entry var enigmaAppearance: EnigmaAppearance = .system
}

extension View {
  /// Applies an appearance to a window's content: the palette, and the matching
  /// color scheme so native text and menus agree with it.
  func enigmaTheme(_ appearance: EnigmaAppearance) -> some View {
    modifier(EnigmaThemeModifier(appearance: appearance))
  }
}

private struct EnigmaThemeModifier: ViewModifier {
  let appearance: EnigmaAppearance
  @Environment(\.colorScheme) private var systemScheme
  @Environment(\.colorSchemeContrast) private var contrast

  func body(content: Content) -> some View {
    let scheme = appearance.colorScheme ?? systemScheme
    content
      .environment(\.enigmaPalette, appearance.palette(for: scheme).increasingContrast(contrast == .increased))
      .environment(\.enigmaAppearance, appearance)
      .environment(\.colorScheme, scheme)
      .preferredColorScheme(appearance.colorScheme)
  }
}
