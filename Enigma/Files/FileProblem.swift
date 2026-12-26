import SwiftUI

/// Something that went wrong with files, and the one place that says so.
struct FileProblem: Equatable, Sendable {
  enum Place: Equatable, Sendable {
    /// Attaching or sending, in the card over the composer.
    case attachments
    /// Reviewing or undoing this change from its chat.
    case change(UUID)
    /// Reviewing, undoing or deleting saved changes in Settings.
    case settings
  }

  let text: String
  let place: Place
}

/// A file problem, with an × that clears it.
struct FileProblemLine: View {
  let text: String
  let dismiss: () -> Void

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      EnigmaStatusLine(.problem, text)
      Button(action: dismiss) {
        Image(systemName: "xmark").font(EnigmaTypography.smallIconButtonSymbol)
      }
      .enigmaIconButtonStyle(size: CGSize(width: 24, height: 22))
      .help("Dismiss")
      .accessibilityLabel("Dismiss")
      .enigmaTestMarker("Dismiss file problem")
    }
  }
}
