import SwiftUI

/// The chats and other requests Enigma never asks about again, each with Remove.
struct MessagesSettingsSection: View {
  @ObservedObject var grants: ToolGrantStore = .shared

  static let alwaysAllowedHeading = "Always allowed"

  /// One Always grant's row in the list.
  static func rowText(for grant: ToolAlwaysGrant) -> String {
    let destination = grant.destination?.displayName ?? ""
    return switch grant.kind {
    case .readChat: "Read your chat with \(grant.chatName ?? grant.chatGUID ?? "") · \(destination)"
    case .searchChats: "Search all your messages · \(destination)"
    case .searchAfterMessages: "Search the web after reading messages"
    case .placesAfterMessages: "Find places after reading messages"
    case .weatherAfterMessages: "Check the weather after reading messages"
    case .shareMessageText: "Send text from your messages · \(destination)"
    case .shareLocation: "Share your location with web search · \(grant.provider?.shortName ?? "")"
    case .providerSearchAfterMessages: "Let \(grant.provider?.shortName ?? "a provider") search the web in chats with your messages, contacts or files"
    // Never saved: its card offers no Always.
    case .lookUpAfterFiles: "Look things up after using files"
    }
  }

  var body: some View {
    if grants.alwaysGrants.isEmpty {
      EnigmaRow("Nothing yet", subtitle: "Choose Always on an approval card and it’s listed here.")
    }
    ForEach(grants.alwaysGrants) { grant in
      let text = Self.rowText(for: grant)
      EnigmaRow(text) {
        Button("Remove") { grants.remove(grant) }
          .enigmaButtonStyle(.secondary)
          .accessibilityLabel("Remove \(text)")
      }
    }
  }
}
