import SwiftUI
import XCTest
@testable import Enigma

/// Pictures of the cards and lists that say what leaves this Mac. Skipped unless a folder is named.
@MainActor
final class ClearerAsksSnapshotTests: XCTestCase {
  func testCards() throws {
    let long = "https://example.com/reservations/table-for-two?" + (1...24).map { "field\($0)=dinner%20on%20Saturday" }.joined(separator: "&")
    try EnigmaSnapshot.save("link-card", size: CGSize(width: 640, height: 620)) {
      VStack(spacing: 24) {
        ForEach(["https://example.com/menu", long], id: \.self) { address in
          ReplyLinkCard(request: .init(url: URL(string: address)!)) { _ in }
        }
      }.padding(24)
    }
    try EnigmaSnapshot.save("always-card", size: CGSize(width: 640, height: 260)) {
      ToolPermissionCard(request: ToolPermissionRequest(permission: .searchAfterMessages(query: "ramen in Soho"), destination: .openAI, session: UUID())) { _ in }
        .padding(24)
    }
    try EnigmaSnapshot.save("agent-file-card", size: CGSize(width: 640, height: 260)) {
      FileConfirmationCard(confirmation: .changeAgentInstructions(path: "docs/CLAUDE.md")) { _ in }.padding(24)
    }
  }

  func testSearches() throws {
    var activity = AssistantActivity(id: UUID())
    activity.apply(.phase(.searching))
    for search in [SentSearch(text: "best ramen Soho London open late", service: .searchSites), SentSearch(text: "ramen in Soho", service: .appleMaps),
                   SentSearch(text: "ramen", service: .appleMaps, hasArea: true), SentSearch(text: nil, service: .openMeteo, hasArea: true),
                   SentSearch(text: "a much longer question about which of the many places nearby stays open past midnight on a Sunday in winter", service: .provider(.chatGPT))] {
      activity.apply(.sent(search))
    }
    var withSources = activity
    withSources.apply(.sourcesSelected(["https://example.com/ramen", "https://example.org/soho"].map { WebSearchSource(title: "Ramen in Soho", url: URL(string: $0)!) }))
    withSources.apply(.phase(.completed))
    activity.apply(.phase(.completed))
    try EnigmaSnapshot.save("sources-list", size: CGSize(width: 560, height: 320)) { ReplySourceList(activity: withSources).padding(20) }
    try EnigmaSnapshot.save("searched-without-sources", size: CGSize(width: 560, height: 260)) {
      AssistantActivityView(activity: activity, expanded: .constant(true)).padding(20)
    }
  }

  /// A reply that ran again and then failed, with what its first run sent beside the failure's card.
  func testAFailedReplyThatSearched() throws {
    var activity = AssistantActivity(id: UUID(), keeping: [SentSearch(text: "coffee near the station", service: .provider(.claudeCode))])
    activity.apply(.phase(.thinking))
    activity.apply(.phase(.failed))
    let reply = ConversationTranscript.Reply(id: UUID(), message: ChatMessage(role: .assistant, content: ""), activity: activity,
                                             isLatest: true, isInProgress: false)
    let failure = ReplyFailure(CloudProviderError.timedOut, context: .init(isInChat: true, activity: activity))
    try EnigmaSnapshot.save("failed-reply-searches", size: CGSize(width: 640, height: 300)) {
      EnigmaReplyView(reply: reply, expandedActivity: .constant(true), failure: EnigmaFailureCard(failure: failure) { _ in }) { EmptyView() }.padding(24)
    }
  }
}
