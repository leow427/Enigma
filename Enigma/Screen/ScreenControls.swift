import SwiftUI

/// The preview sheet is a separate window; give it the panel's existing capture exclusion.
struct ScreenConsentWindowPrivacy: NSViewRepresentable {
  func makeNSView(context: Context) -> PrivacyView { PrivacyView() }
  func updateNSView(_ view: PrivacyView, context: Context) {}

  final class PrivacyView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.sharingType = .none
    }
  }
}
