import XCTest
@testable import Enigma

/// A typed `/messages` asks before it reads, on every model: the same cards as a plain message's.
@MainActor
final class MessagesAskTests: XCTestCase {
  private var root: URL!
  private var defaults: UserDefaults!

  override func setUpWithError() throws {
    root = try scratchFolder()
    defaults = scratchDefaults()
  }

  private static let search = NativeScriptedInference.Step.call("search_messages", #"{"query":"dinner"}"#)
  private static let read = NativeScriptedInference.Step.call("get_messages", #"{"chat_id":"\#(MessagesFixture.aliceChat)"}"#)
  private static let aliceWrote = "Are we still on for dinner?"

  private func chat(inference: NativeScriptedInference = NativeScriptedInference(), cloud: NativeToolProvider = NativeToolProvider(steps: []),
                    nativeToolsEnabled: Bool = true) async throws -> ChatViewModel {
    let folder = try scratchFolder()
    let database = MessagesDatabase(url: try MessagesFixture(directory: folder).url)
    let chat = ChatViewModel(
      engine: NativeTestEngine(model: NativeToolRequestTests.unflaggedModel),
      toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: defaults)),
      messagesToolbox: { MessagesTools(database: database, contacts: FixtureContacts(), confirmSend: $0) },
      messagesAccess: {},
      localToolRuntime: { _ in true },
      fileInference: inference,
      cloudProviders: CloudProviderRegistry(openAI: cloud, anthropic: cloud, chatGPT: cloud, gemini: cloud, claudeCode: cloud),
      webSearch: NativeSearchProvider(results: []),
      searchSettings: WebSearchSettings.offline(defaults: defaults),
      sessionStore: ChatSessionStore(applicationSupportDirectory: folder),
      nativeToolsEnabled: nativeToolsEnabled,
      writesTitles: false)
    await chat.refreshInstalledModel()
    addTeardownBlock { @MainActor in
      await chat.stopStreaming()?.value
      await chat.sessionWriter.waitForPendingWrites()
    }
    return chat
  }

  private func card(_ chat: ChatViewModel) async throws -> ToolPermissionRequest {
    try await waitUntil { chat.toolPermissions.pending != nil || (chat.activeRequest == nil && !chat.isBusy) }
    return try XCTUnwrap(chat.toolPermissions.pending, "The reply ended without asking")
  }

  private func finish(_ chat: ChatViewModel) async throws {
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
  }

  private func results(_ inference: NativeScriptedInference) async -> String {
    await inference.requests.flatMap(\.messages).filter { $0.role == "tool" }.compactMap(\.content).joined(separator: "\n")
  }

  func testSearchingEveryChatAsksWithNativeToolsOnOrOff() async throws {
    for nativeToolsEnabled in [true, false] {
      for mode in [ChatMode.local, .auto] {
        for answer in [ToolPermissionAnswer.deny, .conversation] {
          let name = "native \(nativeToolsEnabled), \(mode), \(answer)"
          let inference = NativeScriptedInference(steps: [Self.search, .text("Done.")])
          let chat = try await chat(inference: inference, nativeToolsEnabled: nativeToolsEnabled)
          chat.submitMessages("Search my messages for dinner", mode: mode, cloudProvider: .anthropic, cloudModelID: "")
          let request = try await card(chat)
          XCTAssertEqual(request.permission, .searchChats(query: "dinner"), name)
          XCTAssertEqual(request.destination, .thisMac, name)
          chat.toolPermissions.answer(answer, to: request.id)
          try await finish(chat)
          let after = await results(inference)
          XCTAssertEqual(after.contains(Self.aliceWrote), answer == .conversation, name)
        }
      }
    }
  }

  func testAListShowsNoMessageTextUntilAChatIsAllowed() async throws {
    let inference = NativeScriptedInference(steps: [.call("list_conversations", "{}"), .text("Done.")])
    let chat = try await chat(inference: inference)
    chat.submitMessages("Who wrote last?", mode: .local, cloudProvider: .anthropic, cloudModelID: "")
    try await finish(chat)
    let listed = await results(inference)
    XCTAssertTrue(listed.contains("Alice Smith"), listed)
    XCTAssertFalse(listed.contains("Bringing snacks"), listed)
  }

  func testAnAllowedChatIsReadAgainWithoutAskingAndTheMarkIsSaved() async throws {
    let inference = NativeScriptedInference(steps: [Self.read, Self.read, .text("Done.")])
    let chat = try await chat(inference: inference)
    chat.submitMessages("What did Alice say?", mode: .local, cloudProvider: .anthropic, cloudModelID: "")
    let request = try await card(chat)
    let session = try XCTUnwrap(chat.selectedSessionID)
    XCTAssertTrue(chat.toolPermissions.store.hasMessageText(session: session), "Marked before anything is read")
    XCTAssertEqual(request.session, session)
    chat.toolPermissions.answer(.conversation, to: request.id)
    try await finish(chat)
    XCTAssertNil(chat.toolPermissions.pending)
    let after = await results(inference)
    XCTAssertEqual(after.components(separatedBy: Self.aliceWrote).count - 1, 2 + 1, "The first read is in both later steps: \(after)")
    XCTAssertEqual(chat.selectedSession?.holdsMessageText, true)
  }

  func testStopWhileTheCardIsOpenEndsTheRequest() async throws {
    let inference = NativeScriptedInference(steps: [Self.read, .text("Done.")])
    let cloud = NativeToolProvider(steps: [[.call("get_messages", #"{"chat_id":"\#(MessagesFixture.aliceChat)"}"#), .token("Done.")]])
    for mode in [ChatMode.local, .cloud] {
      let chat = try await chat(inference: inference, cloud: cloud, nativeToolsEnabled: false)
      chat.submitMessages("What did Alice say?", mode: mode, cloudProvider: .openAI, cloudModelID: "an-unreviewed-model")
      let request = try await card(chat)
      XCTAssertEqual(request.destination, mode == .cloud ? .openAI : .thisMac)
      await chat.stopStreaming()?.value
      try await finish(chat)
      XCTAssertNil(chat.toolPermissions.pending, "\(mode)")
      XCTAssertNil(chat.appleMessages.issue, "\(mode)")
    }
    let sent = await results(inference)
    XCTAssertFalse(sent.contains(Self.aliceWrote))
  }
}
