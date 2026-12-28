import SwiftUI

/// Web search in Settings (spec §8, amended for D128): automatic search, on-device search as the
/// default, Brave as an optional extra with a key in the Keychain, and the blocked sites.
struct WebSearchSettingsSection: View {
  @ObservedObject var settings: WebSearchSettings
  /// Adds the location switch, which nearby places and the weather use.
  var location: LocationService?
  @State private var isAddingKey = false

  static let automaticTitle = "Search without being asked"
  static let automaticSubtitle = "When a question needs fresh information. Off, only /search does."
  static let locationTitle = "Use my location for nearby questions"
  static let braveTitle = "Search with Brave instead"
  static let braveSubtitle = "Needs your own Brave Search key with LLM Context access. Brave bills you for it, and it’s kept in your Mac’s Keychain."
  static let blockedTitle = "Blocked sites"
  static let blockedEmptyNote = "None yet. Right-click a web source in a reply and choose “Never use” with its address."
  static let blockedCloudNote = "ChatGPT and Claude Code, when they use their own search, are asked to avoid these sites, but Enigma can't enforce it."
  static let sitesNote = "No account needed. Queries go to DuckDuckGo and Wikipedia, to Wikidata for facts, and to Google News for headlines. Pages are read on this Mac, up to six at a time, without scripts or images."

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(Self.automaticTitle, subtitle: Self.automaticSubtitle) {
        EnigmaSwitch(Self.automaticTitle, isOn: $settings.automaticallySearch)
      }
      if let location { LocationSwitchRow(location: location) }
      EnigmaRow(Self.blockedTitle, subtitle: settings.blockedSites.isEmpty ? Self.blockedEmptyNote : Self.blockedCloudNote)
        .background { if settings.blockedSites.isEmpty { Color.clear.enigmaTestMarker("No blocked sites") } }
      // Most recently blocked first, as cloud models' own search gets them.
      ForEach(settings.blockedDomainsMostRecentFirst, id: \.self) { domain in
        EnigmaRow(domain) {
          Button("Remove") { settings.unblock(domain) }
            .enigmaButtonStyle(.text)
            .accessibilityLabel("Remove \(domain) from blocked sites")
            .enigmaTestMarker("Remove \(domain)")
            .settingsTrailingText()
        }
      }
      brave
      if !settings.hasAPIKey { SettingsNote(Self.sitesNote) }
    }
    // The key may have come or gone since launch, or the Keychain couldn't be read then.
    .onAppear { settings.refreshKeyState() }
  }

  private var brave: some View {
    VStack(alignment: .leading, spacing: 0) {
      EnigmaRow(Self.braveTitle, subtitle: Self.braveSubtitle) {
        if let problem = settings.apiKeyState.problem { EnigmaStatusLine(.problem, problem).padding(.top, 4) }
      } trailing: {
        HStack(spacing: 8) {
          if settings.hasAPIKey {
            EnigmaStatusLine(.on, "key saved")
            RemoveKeyButton("Remove", key: "Brave key") {
              var none = ""
              _ = settings.removeAPIKey(clearing: &none)
            }
          }
          if !isAddingKey {
            Button(settings.hasAPIKey ? "Replace…" : "Add key…") {
              // Reads it again, so an earlier Remove's problem isn't shown beside the new key.
              settings.refreshKeyState()
              isAddingKey = true
            }
              .enigmaButtonStyle(.secondary)
              .accessibilityLabel(settings.hasAPIKey ? "Replace the Brave key" : "Add a Brave key")
              .enigmaTestMarker("Add Brave key")
          }
        }
      }
      if isAddingKey {
        SettingsKeyField(label: "Brave key", save: { settings.saveAPIKey(from: &$0) }) { isAddingKey = false }
      }
    }
  }
}

/// Whether nearby questions may use this Mac's location, and whether macOS lets them.
private struct LocationSwitchRow: View {
  @ObservedObject var location: LocationService

  var body: some View {
    EnigmaRow(WebSearchSettingsSection.locationTitle, subtitle: location.status) {
      EnigmaSwitch(WebSearchSettingsSection.locationTitle, isOn: $location.isEnabled)
    }
    .onAppear { location.refreshAuthorization() }
  }
}
