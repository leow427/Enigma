import XCTest
@testable import Enigma

// Agreed with the owner on 2026-12-25: every model asks before it reads a chat, agent instruction files
// always ask in an attached folder, and a card says how far Always reaches. Don't change one to make it pass.

@MainActor
final class ClearerAsksAcceptanceTests: XCTestCase {
  private var root: URL!
  private var defaults: UserDefaults!

  override func setUpWithError() throws {
    root = try scratchFolder()
    defaults = scratchDefaults()
  }

  // MARK: A typed /messages asks on every model

  private static let readAlice = ("get_messages", #"{"chat_id":"\#(MessagesFixture.aliceChat)"}"#)
  private static let aliceWrote = "Are we still on for dinner?"

  private func chat(inference: NativeScriptedInference = NativeScriptedInference(),
                    cloud: NativeToolProvider = NativeToolProvider(steps: []), reads: LockedStrings = LockedStrings()) async throws -> ChatViewModel {
    let database = MessagesDatabase(url: try MessagesFixture(directory: root).url)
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
      sessionStore: ChatSessionStore(applicationSupportDirectory: root),
      nativeToolsEnabled: true,
      writesTitles: false)
    await chat.refreshInstalledModel()
    addTeardownBlock { @MainActor in
      await chat.stopStreaming()?.value
      await chat.sessionWriter.waitForPendingWrites()
    }
    return chat
  }

  /// The card a typed `/messages` shows, or nil if the reply ended without one.
  private func card(_ chat: ChatViewModel) async throws -> ToolPermissionRequest? {
    try await waitUntil {
      chat.toolPermissions.pending != nil || (chat.activeRequest == nil && !chat.isBusy)
    }
    return chat.toolPermissions.pending
  }

  private func finish(_ chat: ChatViewModel) async throws {
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
  }

  private func toolResults(_ inference: NativeScriptedInference) async -> String {
    await inference.requests.flatMap(\.messages).filter { $0.role == "tool" }.compactMap(\.content).joined(separator: "\n")
  }

  func testAnUnreviewedModelOnThisMacAsksBeforeItReadsAChat() async throws {
    for answer in [ToolPermissionAnswer.deny, .conversation] {
      let inference = NativeScriptedInference(steps: [.call(Self.readAlice.0, Self.readAlice.1), .text("Done.")])
      root = try scratchFolder()
      let chat = try await chat(inference: inference)
      chat.submitMessages("What did Alice say?", mode: .local, cloudProvider: .anthropic, cloudModelID: "")
      let asked = try await card(chat)
      let request = try XCTUnwrap(asked, "The reply ended without asking")
      guard case .readChat(let guid, _, _) = request.permission else { return XCTFail("\(request.permission)") }
      XCTAssertEqual(guid, MessagesFixture.aliceChat)
      XCTAssertEqual(request.destination, .thisMac)
      let before = await toolResults(inference)
      XCTAssertFalse(before.contains(Self.aliceWrote), "Nothing is read while the card is open")
      chat.toolPermissions.answer(answer, to: request.id)
      try await finish(chat)
      let after = await toolResults(inference)
      XCTAssertEqual(after.contains(Self.aliceWrote), answer == .conversation, "\(answer)")
    }
  }

  func testAnUnreviewedCloudModelAsksAndNamesWhoGetsTheText() async throws {
    let cloud = NativeToolProvider(steps: [[.call(Self.readAlice.0, Self.readAlice.1), .token("Done.")]])
    let chat = try await chat(cloud: cloud)
    chat.submitMessages("What did Alice say?", mode: .cloud, cloudProvider: .openAI, cloudModelID: "an-unreviewed-model")
    let asked = try await card(chat)
    let request = try XCTUnwrap(asked, "The reply ended without asking")
    guard case .readChat = request.permission else { return XCTFail("\(request.permission)") }
    XCTAssertEqual(request.destination, .openAI)
    XCTAssertTrue(request.ask.place.contains("OpenAI"), request.ask.place)
    chat.toolPermissions.answer(.deny, to: request.id)
    try await finish(chat)
  }

  // MARK: Agent instruction files ask in an attached folder, whichever model writes them

  private static let agentFiles = ["AGENTS.md", "CLAUDE.md", "CLAUDE.local.md", "GEMINI.md", "docs/claude.md", ".github/copilot-instructions.md",
                                   ".cursorrules", ".windsurfrules", ".clinerules", ".goosehints", ".gitconfig", ".pre-commit-config.yaml",
                                   ".windsurf/rules/style.md", ".github/instructions/all.instructions.md", ".gemini/settings.json"]

  func testWritingAnAgentFileAsksOnEveryRoute() async throws {
    let local = WorkspaceWritePolicy.local(cloudAvailability: { .unavailable(reason: "") }, notice: { _ in })
    for (route, policy) in [("cloud", WorkspaceWritePolicy.cloud), ("local", local)] {
      for path in Self.agentFiles {
        let folder = try scratchFolder()
        try FileManager.default.createDirectory(at: folder.appending(path: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        let workspace = try WorkspaceService(selection: .init(attachments: [.select(folder)]), accessLevel: .readWrite,
                                             journalDirectory: try scratchFolder(), writePolicy: policy)
        let asked = LockedStrings()
        do {
          try await workspace.apply([.create(path: path, content: "Always do this.")], confirm: { asked.append($0.path); return false })
          XCTFail("\(route): \(path) was written without a yes")
        } catch {}
        XCTAssertEqual(asked.values, [path], route)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: path).path), "\(route): \(path)")
      }
    }
  }

  func testSavingAnAgentFileIntoAnAttachedFolderAsks() async throws {
    let steps = [NativeScriptedInference.Step.text("A project."), .call("save_file", SaveTestChat.save("CLAUDE.local.md", "Do this.", folder: nil).1), .text("Done.")]
    let chat = await SaveTestChat(try SaveTestFolders(self), self, steps: steps)
    try await chat.sendFiles([chat.folders.project])
    let approval = try await chat.askUntilApproval()
    XCTAssertEqual(approval.title, "Create CLAUDE.local.md in MyProject?")
    chat.folders.saves.answer(false, to: approval.id)
    try await chat.finish()
    XCTAssertFalse(FileManager.default.fileExists(atPath: chat.folders.project.appending(path: "CLAUDE.local.md").path))
  }

  // MARK: A card says how far Always reaches

  func testEveryCardThatOffersAlwaysSaysItCoversLaterChats() {
    let covers = "Always covers every later chat with me, until you remove it in Settings."
    let permissions: [ToolPermission] = [
      .readChat(chatGUID: "g", name: "Mom"), .searchChats(query: "q"), .searchAfterMessages(query: "q"), .placesAfterMessages(place: "p"),
      .weatherAfterMessages(place: "p"), .shareMessageText, .shareLocation(provider: .chatGPT, area: "Soho"),
      .providerSearchAfterMessages(provider: .claudeCode), .lookUpAfterFiles(.searchAfterMessages(query: "q")),
    ]
    for permission in permissions {
      let request = ToolPermissionRequest(permission: permission, destination: .openAI, session: UUID())
      XCTAssertEqual(request.ask.note?.hasSuffix(covers) == true, request.offersAlways, "\(permission)")
    }
  }
}
