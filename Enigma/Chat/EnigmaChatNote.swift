import SwiftUI

// MARK: Notes over the composer

/// A short notice over the composer, like a trimmed-context note or "Automatic replacement was not
/// sent". Its mark says what kind it is. Only live work is monospace.
struct EnigmaChatNote: View {
  enum Mark {
    case done, info, attention, problem

    var glyph: String {
      switch self {
      case .done: "●"
      case .info: "›"
      case .attention, .problem: "!"
      }
    }

    func color(in palette: EnigmaPalette) -> EnigmaColor {
      switch self {
      case .done: palette.success
      case .info: palette.textSecondary
      case .attention: palette.attention
      case .problem: palette.error
      }
    }
  }

  let text: String
  let mark: Mark
  let isLive: Bool
  @Environment(\.enigmaPalette) private var palette

  init(_ text: String, mark: Mark = .info, isLive: Bool = false) {
    self.text = text
    self.mark = mark
    self.isLive = isLive
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Text(isLive ? EnigmaStatusLine.Status.busy.glyph : mark.glyph)
        .font(EnigmaTypography.mono(12, weight: .bold))
        .foregroundStyle((isLive ? palette.textSecondary : mark.color(in: palette)).color)
        .accessibilityHidden(true)
      Text(text)
        .font(isLive ? EnigmaTypography.mono(11.5) : EnigmaTypography.ui(12.5))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
