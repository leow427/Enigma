import SwiftUI

/// How Enigma starts and where its icon is, in Settings → General and on setup's last step.
struct StartupRows: View {
  @ObservedObject var loginItem: LoginItem
  @ObservedObject var startPreferences: StartPreferences

  var body: some View {
    EnigmaRow("Open at login", subtitle: loginItem.note) {
      HStack(spacing: 12) {
        if loginItem.needsApproval {
          Button("Open Login Items…") { loginItem.openSettings() }.enigmaButtonStyle(.secondary)
        }
        EnigmaSwitch("Open at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.turn(on: $0) }))
          .disabled(!loginItem.canChange)
      }
    }
    .refreshesFromMacOS { loginItem.refresh() }
    EnigmaRow("Show in the Dock", subtitle: "Also in ⌘Tab, with its own menus at the top of the screen while it’s in front.") {
      EnigmaSwitch("Show in the Dock", isOn: $startPreferences.showsInDock)
    }
  }
}
