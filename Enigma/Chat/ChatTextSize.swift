import SwiftUI

/// How large the chat's words are (F40): the person's messages and the replies. The rest of the
/// interface keeps its sizes. The chat's list puts the choice in the environment, so a reply drawn
/// anywhere else, as in What's new?, stays at Default.
enum ChatTextSize: String, CaseIterable, Sendable {
  case small, `default`, large

  var title: String {
    switch self {
    case .small: "Small"
    case .default: "Default"
    case .large: "Large"
    }
  }

  private var scale: CGFloat {
    switch self {
    case .small: 0.87
    case .default: 1
    case .large: 1.2
    }
  }

  /// A Default size or distance at this size, to the nearest half point.
  func points(_ usual: CGFloat) -> CGFloat { (usual * scale * 2).rounded() / 2 }

  // MARK: Messages

  var message: Font { EnigmaTypography.ui(points(14)) }

  // MARK: Replies

  var reply: Font { .system(size: points(15), design: .serif) }
  var table: Font { EnigmaTypography.reply(size: points(14)) }
  var code: Font { EnigmaTypography.mono(points(12.5)) }
  var inlineCode: Font { EnigmaTypography.mono(points(13)) }

  /// The heading font for a level. Headings in a reply stay in the reply's serif, semibold.
  func heading(level: Int) -> Font {
    let usual: CGFloat = switch level {
    case 1: 19
    case 2: 17
    default: 15.5
    }
    return EnigmaTypography.reply(size: points(usual), weight: .semibold)
  }

  /// Between lines of a reply.
  var lineSpacing: CGFloat { points(ChatMarkdownStyle.lineSpacing) }
  /// Between lines of a message, of code and of a table's cells.
  var tightLineSpacing: CGFloat { points(3) }
}

extension EnvironmentValues {
  /// The size of the chat's words. Set it on the chat's list only.
  @Entry var chatTextSize = ChatTextSize.default
}
