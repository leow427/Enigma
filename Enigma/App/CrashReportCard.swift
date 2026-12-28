import SwiftUI

/// Over the composer after a crash (R5): offers the report, which opens in the form and goes only from there.
struct CrashReportCard: View {
  static let title = "Enigma quit unexpectedly"
  static let note = "You can send a report to Enigma's developer. It has the place in Enigma's code where it stopped, Enigma's version, your Mac's model and its macOS version. No chats, file names or anything you typed."

  /// It's on screen, not only laid out in a hidden window.
  let shown: () -> Void
  let look: () -> Void
  let dismiss: () -> Void

  var body: some View {
    EnigmaPlainCard(title: Self.title, place: "Nothing has been sent.", note: Self.note) {
      Button("Look at the Report…", action: look)
        .enigmaButtonStyle(.secondary)
        .accessibilityLabel("Look at the Report about the crash")
        .enigmaTestMarker("Look at the Report…")
      Button("Don't Send", action: dismiss)
        .enigmaButtonStyle(.secondary)
        .accessibilityLabel("Don't Send the crash report")
        .enigmaTestMarker("Don't Send")
    }
    .background(EnigmaWindowVisibilityReader { if $0 { shown() } })
  }
}
