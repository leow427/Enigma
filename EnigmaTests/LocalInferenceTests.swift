import Combine
import Foundation
import Synchronization
import XCTest
@testable import Enigma

final class LocalInferenceTests: XCTestCase {
  func testInstallationStoreCopiesGGUFAndRestoresSelection() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "LocalModelInstallationStoreTests-\(UUID().uuidString)")
    let sourceURL = root.appending(path: "source.gguf")
    let modelsURL = root.appending(path: "models", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("GGUF fixture".utf8).write(to: sourceURL)

    let store = LocalModelInstallationStore(modelsDirectory: modelsURL)
    let installed = try store.install(
      LocalModel(id: "Fixture Model", displayName: "Fixture", fileURL: sourceURL)
    )

    XCTAssertEqual(installed.displayName, "Fixture")
    XCTAssertEqual(installed.fileURL.pathExtension, "gguf")
    XCTAssertEqual(installed.fileURL.deletingLastPathComponent(), modelsURL)
    XCTAssertEqual(try Data(contentsOf: installed.fileURL), Data("GGUF fixture".utf8))
    XCTAssertEqual(store.installedModel(), installed)

    try Data("replacement fixture".utf8).write(to: sourceURL)
    let replacement = try store.install(
      LocalModel(id: "Fixture Model", displayName: "Replacement", fileURL: sourceURL)
    )
    XCTAssertEqual(
      try Data(contentsOf: replacement.fileURL),
      Data("replacement fixture".utf8)
    )
    XCTAssertNotEqual(replacement.fileURL, installed.fileURL)
    XCTAssertEqual(store.installedModels().count, 1)
    XCTAssertEqual(store.installedModel()?.displayName, "Replacement")

    let secondSourceURL = root.appending(path: "second.gguf")
    try Data("second fixture".utf8).write(to: secondSourceURL)
    let secondInstalled = try store.install(
      LocalModel(id: "Second Model", displayName: "Second", fileURL: secondSourceURL)
    )
    XCTAssertEqual(store.installedModels().map(\.id), ["Fixture Model", "Second Model"])

    try store.selectModel(id: installed.id)
    XCTAssertEqual(store.installedModel()?.id, installed.id)
    XCTAssertEqual(secondInstalled.id, "Second Model")
  }

  func testInstallationStoreRejectsNonGGUFFile() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "LocalModelInstallationStoreTests-\(UUID().uuidString)")
    let sourceURL = root.appending(path: "model.txt")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("not a model".utf8).write(to: sourceURL)

    let store = LocalModelInstallationStore(
      modelsDirectory: root.appending(path: "models")
    )

    XCTAssertThrowsError(
      try store.install(LocalModel(id: "bad", displayName: "Bad", fileURL: sourceURL))
    ) { error in
      XCTAssertEqual(error as? LocalInferenceError, .invalidModelFile)
    }
  }

  /// The chosen model can go between the last look at the library and a send.
  @MainActor
  func testAModelGoneByTheTimeAQuestionIsPreparedAsksForAnother() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel())
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    engine.forgetsSelection = true
    chat.submit("Hello")
    try await waitUntil { !chat.isBusy }
    XCTAssertEqual(chat.state, .failed(LocalInferenceError.noModelInstalled.localizedDescription))
    XCTAssertTrue(chat.messages.isEmpty)
  }

  /// An imported model's question is in the chat before the reply's first word, so a reply that never starts keeps it.
  @MainActor
  func testAQuestionToAnImportedModelJoinsTheChatOnceItIsPrepared() async throws {
    let (reply, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    let chat = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in reply }),
                             sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    var isAccepted = false
    chat.submit("Hello", onAccepted: { isAccepted = true })
    try await waitUntil { isAccepted }
    XCTAssertEqual(chat.messages.map(\.content), ["Hello", ""])
    XCTAssertNil(chat.pendingUserMessage)
    continuation.finish(throwing: MockError.failed)
    try await waitUntil { !chat.isBusy }
    XCTAssertEqual(chat.messages.first?.content, "Hello")
  }

  @MainActor
  func testViewModelStreamsPartialMarkdownIntoAssistantMessage() async throws {
    let installedModel = fixtureModel()
    let engine = MockLocalModelEngine(
      installedModel: installedModel,
      stream: { _ in
        AsyncThrowingStream { continuation in
          continuation.yield("**Local")
          continuation.yield(" response**")
          continuation.finish()
        }
      }
    )
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await viewModel.refreshInstalledModel()

    viewModel.submit("Hello")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }

    XCTAssertEqual(viewModel.messages[0].content, "Hello")
    XCTAssertEqual(viewModel.messages[1].content, "**Local response**")
    XCTAssertEqual(engine.requests.map(\.prompt), ["Hello"])
  }

  @MainActor
  func testNextReplyNoticeShowsOnTheLocalReplyOnce() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in
      AsyncThrowingStream { $0.yield("Hi"); $0.finish() }
    })
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await viewModel.refreshInstalledModel()

    viewModel.submit("Hello", notice: "Free models are out until 9:00. Answered on this Mac.")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }
    XCTAssertEqual(viewModel.messages[1].activity?.notice, "Free models are out until 9:00. Answered on this Mac.")

    viewModel.submit("Again")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 4 }
    XCTAssertNil(viewModel.messages[3].activity?.notice)
  }

  /// A request that settles its model on the way logs the change, and bug reports name the model that ran (F12).
  @MainActor
  func testRequestLogsTheModelItSettlesOn() async throws {
    let directory = scratchPath()
    let log = EnigmaLog(directory: directory, writesFile: true)
    let engine = MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in
      AsyncThrowingStream { $0.yield("Hi"); $0.finish() }
    })
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore(), log: log)
    // Before the model library loads, the request starts on a placeholder name.
    viewModel.submit("Hello")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }
    XCTAssertEqual(viewModel.lastRouteName, "Local · Fixture")
    let text = try log.files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
    XCTAssertTrue(text.contains("Request moved to: Local · imported model"), text)
    XCTAssertFalse(text.contains("Hello"), text)
  }

  @MainActor
  func testViewModelInstallsSelectedModelThroughEngine() async throws {
    let engine = MockLocalModelEngine()
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    let folder = try scratchFolder()
    let selectedURL = folder.appending(path: "My Model.gguf"), page = folder.appending(path: "Page.gguf")
    try Data("<!doctype html>".utf8).write(to: page)
    try GGUFFixture.chat.write(to: selectedURL)

    viewModel.installModel(from: page)
    try await waitUntil { viewModel.modelFailure != nil && !viewModel.isManagingModels }
    XCTAssertEqual(viewModel.modelFailure, LocalInferenceError.invalidModelFile.localizedDescription)
    XCTAssertNil(viewModel.installedModel, "A page saved as .gguf isn't a model")

    viewModel.installModel(from: selectedURL)
    try await waitUntil { viewModel.installedModel != nil && viewModel.modelOperation == nil && !viewModel.isManagingModels }

    XCTAssertEqual(viewModel.installedModel?.displayName, "My Model")
    XCTAssertEqual(viewModel.installedModel?.fileURL, selectedURL)
    XCTAssertEqual(viewModel.installedModel?.id, "import:my model")
  }

  private func importFile(_ data: Data) throws -> URL {
    let folder = try scratchFolder()
    let file = folder.appending(path: "Mine.gguf")
    try data.write(to: file)
    return file
  }

  /// A base model writes on from the text it's given; it has no format to chat in.
  @MainActor
  func testAnImportWithoutAChatTemplateIsRefusedAndTheOldModelStays() async throws {
    let old = fixtureModel()
    for file in [GGUFFixture.header + Data(repeating: 0, count: 64), GGUFFixture.header + GGUFFixture.template("")] {
      let engine = MockLocalModelEngine(installedModel: old)
      let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
      await chat.refreshInstalledModel()
      chat.installModel(from: try importFile(file))
      try await waitUntil { chat.modelFailure != nil && !chat.isManagingModels }
      XCTAssertEqual(chat.modelFailure, "This model has no chat template. Choose a GGUF instruct/chat model.")
      XCTAssertEqual(chat.installedModel, old)
      XCTAssertEqual(engine.unloadCount, 0, "Nothing changed, so the model in use stays loaded")
    }
  }

  /// Nothing on a Mac with only imports could run them, so importing brings the engine first.
  @MainActor
  func testImportingInstallsTheEngineFirstWhenNothingCanRunTheModel() async throws {
    let engine = MockLocalModelEngine(), installs = Mutex(0)
    let chat = ChatViewModel(engine: engine, localToolRuntime: { _ in installs.withLock { $0 } > 0 }, sessionStore: makeSessionStore(),
      installEngine: { progress in
        await progress(ModelDownloadProgress(receivedByteCount: 5, expectedByteCount: 10))
        let installed = await engine.installedModel()
        XCTAssertNil(installed, "The engine comes before the model")
        installs.withLock { $0 += 1 }
      })
    let file = try importFile(GGUFFixture.chat)
    XCTAssertTrue(chat.importNeedsEngine(file))
    chat.installModel(from: file, installsEngine: true)
    guard case .downloading = chat.modelOperation else { return XCTFail("\(String(describing: chat.modelOperation))") }
    XCTAssertEqual(chat.downloadedModelName, LocalFileToolsInstallation.name)
    try await waitUntil { chat.installedModel != nil && !chat.isManagingModels }
    XCTAssertEqual(chat.installedModel?.displayName, "Mine")
    XCTAssertEqual(installs.withLock { $0 }, 1)
    XCTAssertFalse(chat.importNeedsEngine(file), "The next import needs no download")
  }

  @MainActor
  func testAnImportWhoseEngineIsRefusedFailsOrIsCancelledImportsNothing() async throws {
    let old = fixtureModel(), file = try importFile(GGUFFixture.chat)
    let cases: [(name: String, allows: Bool, failure: String?)] = [
      ("refused", false, nil), ("failed", true, MockError.failed.localizedDescription), ("cancelled", true, nil)]
    for (name, allows, failure) in cases {
      let engine = MockLocalModelEngine(installedModel: old), started = Mutex(false)
      let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore(), allowsDownload: { _, _ in allows },
        installEngine: { _ in
          XCTAssertTrue(allows, name)
          started.withLock { $0 = true }
          if name == "cancelled" { try await Task.sleep(for: .seconds(60)) }
          throw MockError.failed
        })
      await chat.refreshInstalledModel()
      chat.installModel(from: file, installsEngine: true)
      if name == "cancelled" {
        try await waitUntil { started.withLock { $0 } }
        chat.cancelInstallation()
      }
      try await waitUntil { !chat.isManagingModels }
      XCTAssertEqual(chat.modelFailure, failure, name)
      XCTAssertEqual(chat.installedModel, old, name)
      XCTAssertEqual(chat.installedModels, [old], name)
      XCTAssertEqual(engine.unloadCount, 0, name)
    }
  }

  /// A download from the publisher has the catalogue's own name, and mustn't replace that package.
  @MainActor
  func testAnImportNeverTakesACatalogueModelsID() throws {
    let url = URL(fileURLWithPath: "/tmp/m.gguf"), name = "Qwen3.5-4B-Q4_K_M", id = name.lowercased()
    let package = LocalModel(id: id, displayName: name, fileURL: url, catalogDescriptor: LocalModelManifest.bundled.models[0])
    let earlier = LocalModel(id: id, displayName: name, fileURL: url)
    XCTAssertEqual(ChatViewModel.importID(for: name, vision: false, installed: [package]), "import:" + id)
    XCTAssertEqual(ChatViewModel.importID(for: name, vision: true, installed: []), "import:" + id + ":vision")
    XCTAssertEqual(ChatViewModel.importID(for: name, vision: false, installed: [earlier]), id, "Still replaces itself")
  }

  @MainActor
  func testAFailedFilePickerIsReportedAndACancelledOneIsnt() {
    let chat = ChatViewModel(engine: MockLocalModelEngine(), sessionStore: makeSessionStore())
    chat.reportImportFailure(CocoaError(.userCancelled))
    XCTAssertNil(chat.modelFailure)
    let failure = CocoaError(.fileReadNoPermission)
    chat.reportImportFailure(failure)
    XCTAssertEqual(chat.modelFailure, failure.localizedDescription)
  }

  @MainActor
  func testViewModelDeletesInstalledModelAfterUnloadingIt() async throws {
    let installed = fixtureModel()
    let engine = MockLocalModelEngine(installedModel: installed)
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await viewModel.refreshInstalledModel()

    viewModel.deleteModel(id: installed.id)
    try await waitUntil { viewModel.modelOperation == nil && !viewModel.isManagingModels && viewModel.installedModels.isEmpty }

    XCTAssertNil(viewModel.installedModel)
    XCTAssertEqual(engine.deletedIDs, [installed.id])
    XCTAssertEqual(engine.unloadCount, 1)
  }

  @MainActor
  func testViewModelPreservesPartialOutputWhenStreamFails() async throws {
    let engine = MockLocalModelEngine(
      installedModel: fixtureModel(),
      stream: { _ in
        AsyncThrowingStream { continuation in
          continuation.yield("Partial")
          continuation.finish(throwing: MockError.failed)
        }
      }
    )
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())

    viewModel.submit("Hello")
    try await waitUntil {
      if case .failed = viewModel.state { return true }
      return false
    }

    XCTAssertEqual(viewModel.messages.last?.content, "Partial")
    XCTAssertEqual(viewModel.state, .failed("The mocked stream failed."))
  }

  @MainActor
  func testStopStreamingCancelsTheUnderlyingStream() async throws {
    let cancellation = LockedBox(false)
    let engine = MockLocalModelEngine(
      installedModel: fixtureModel(),
      stream: { _ in
        AsyncThrowingStream { continuation in
          continuation.yield("First")
          continuation.onTermination = { @Sendable _ in
            cancellation.update { $0 = true }
          }
        }
      }
    )
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())

    viewModel.submit("Hello")
    try await waitUntil { viewModel.messages.last?.content == "First" }
    viewModel.stopStreaming()
    try await waitUntil { cancellation.value }

    XCTAssertEqual(viewModel.state, .idle)
    XCTAssertEqual(viewModel.messages.last?.content, "First")
  }

  @MainActor
  func testLocalFollowupReceivesHistoryAndSwitchingChatsDoesNotLeakIt() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in
      AsyncThrowingStream { $0.yield("response"); $0.finish() }
    })
    let store = makeSessionStore()
    let viewModel = ChatViewModel(engine: engine, sessionStore: store)
    viewModel.submit("First question")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }
    let firstSession = try XCTUnwrap(viewModel.selectedSessionID)
    viewModel.submit("Second question")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 4 }
    XCTAssertEqual(engine.requests[1].messages.map(\.content), ["First question", "response", "Second question"])
    XCTAssertEqual(engine.requests[1].messages.map(\.role), [.user, .assistant, .user])
    viewModel.newChat()
    viewModel.submit("Separate question")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }
    XCTAssertEqual(engine.requests[2].messages.map(\.content), ["Separate question"])
    viewModel.selectSession(id: firstSession)
    viewModel.submit("Third question")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 6 }
    XCTAssertEqual(engine.requests[3].messages.map(\.content), ["First question", "response", "Second question", "response", "Third question"])
    await viewModel.sessionWriter.waitForPendingWrites()
    let saved = try XCTUnwrap(store.load().first { $0.id == firstSession }?.messages)
    XCTAssertEqual(saved.map(\.id), viewModel.messages.map(\.id))
    XCTAssertEqual(saved.map(\.role), viewModel.messages.map(\.role))
    XCTAssertEqual(saved.map(\.content), viewModel.messages.map(\.content))
  }

  @MainActor
  func testLocalTrimmingDoesNotDeletePersistedHistory() async throws {
    let store = makeSessionStore()
    let original = [
      ChatMessage(role: .user, content: "old"),
      ChatMessage(role: .assistant, content: "old reply"),
      ChatMessage(role: .user, content: String(repeating: "big", count: 2_000)),
      ChatMessage(role: .assistant, content: "big reply"),
    ]
    try store.save([ChatSession(messages: original)])
    let persistedOriginal = store.load()[0].messages
    // F35 CP3: the summary comes back empty, so turns are dropped.
    var model = fixtureModel()
    model.runtimeContextWindow = 4_096
    let engine = MockLocalModelEngine(installedModel: model) { request in
      AsyncThrowingStream {
        if request.messages.map(\.content) == ["current"] { $0.yield("Reply.") }
        $0.finish()
      }
    }
    let viewModel = ChatViewModel(engine: engine, sessionStore: store)
    viewModel.selectSession(id: store.load()[0].id)
    viewModel.submit("current")
    try await waitUntil { viewModel.state == .idle && engine.requests.count == 2 }
    XCTAssertTrue(engine.requests[0].messages.first?.content.hasPrefix(ChatCompactor.instruction) == true)
    XCTAssertEqual(engine.requests[1].messages.map(\.content), ["current"])
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(Array(store.load()[0].messages.prefix(4)), persistedOriginal)
    XCTAssertEqual(store.load()[0].messages.count, 6)
    XCTAssertNotNil(viewModel.contextNotice)
  }

  @MainActor
  func testContextRejectionPreservesDraftAndDoesNotPersistOrGenerate() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel())
    let store = makeSessionStore()
    let probe = ChatArchiveWriteProbe(store: store)
    let viewModel = ChatViewModel(engine: engine, sessionStore: store,
      sessionWriter: ChatSessionWriter(write: probe.write))
    // F35: past every cloud route's 65,536-token cap at about three bytes a token.
    let original = "  " + String(repeating: "x", count: 200_000) + "\n"
    var draft = original
    viewModel.submit(draft, onAccepted: { draft = "" })
    try await waitUntil { if case .failed = viewModel.state { return true }; return false }
    XCTAssertEqual(draft, original)
    XCTAssertTrue(engine.requests.isEmpty)
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(store.load().isEmpty)
    for provider in CloudProviderID.allCases {
      viewModel.submitCloud(draft, provider: provider, modelID: "manual", onAccepted: { draft = "" })
      XCTAssertEqual(draft, original)
      XCTAssertTrue(viewModel.messages.isEmpty)
      await viewModel.sessionWriter.waitForPendingWrites()
      XCTAssertTrue(store.load().isEmpty)
      guard case .failed(let message) = viewModel.state else { return XCTFail("Expected context rejection") }
      XCTAssertTrue(message.contains("Shorten"))
    }
    XCTAssertTrue(probe.snapshots.isEmpty, "A rejected draft must not schedule an archive write")
  }

  @MainActor
  func testAcceptedLocalRequestClearsDraftOnlyAfterPreparation() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel())
    let viewModel = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    var draft = "Hello"
    viewModel.submit(draft, onAccepted: { draft = "" })
    XCTAssertEqual(draft, "Hello")
    try await waitUntil { viewModel.state == .idle && engine.requests.count == 1 }
    XCTAssertEqual(draft, "")
  }

  @MainActor
  func testLaunchOpensANewChatWithoutWritingOne() async throws {
    let store = makeSessionStore()
    let saved = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier"), ChatMessage(role: .assistant, content: "Reply")])
    try store.save([saved])
    let probe = ChatArchiveWriteProbe(store: store)
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store,
      sessionWriter: ChatSessionWriter(write: probe.write))
    XCTAssertNil(viewModel.selectedSessionID, "No chat is open at launch")
    XCTAssertTrue(viewModel.messages.isEmpty)
    XCTAssertNil(viewModel.files.conversationID)
    XCTAssertEqual(viewModel.historySessions.map(\.id), [saved.id], "Saved chats stay in Recents")

    viewModel.newChat()
    XCTAssertNil(viewModel.selectedSessionID, "A new chat with none open makes nothing yet")
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(probe.snapshots.isEmpty, "Nothing is written")
    XCTAssertEqual(store.load().map(\.id), [saved.id])
  }

  /// Launch, ask, come back to a new chat, three times: only the asked chats are saved.
  @MainActor
  func testRepeatedNewChatsAfterAskingSaveNoEmptyChat() async throws {
    let engine = MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in
      AsyncThrowingStream { $0.yield("response"); $0.finish() }
    })
    let store = makeSessionStore()
    let viewModel = ChatViewModel(engine: engine, sessionStore: store)
    for index in 1...3 {
      viewModel.submit("Question \(index)")
      try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 2 }
      viewModel.newChat()
      XCTAssertNil(viewModel.selectedSessionID, "A new chat is no chat selected, as at launch")
      XCTAssertNil(viewModel.files.conversationID)
      XCTAssertTrue(viewModel.messages.isEmpty)
    }
    XCTAssertEqual(viewModel.historySessions.count, 3)
    await viewModel.sessionWriter.waitForPendingWrites()
    let saved = store.load()
    XCTAssertEqual(saved.count, 3)
    XCTAssertFalse(saved.contains { $0.messages.isEmpty }, "No empty chat is saved")
  }

  /// With Recents full, leaving a chat for a new one, with nothing typed, costs no saved chat.
  @MainActor
  func testANewChatWithRecentsFullKeepsEverySavedChat() async throws {
    let store = makeSessionStore()
    let saved = (0..<ChatSessionStore.maximumRetainedSessions).map { index in
      ChatSession(messages: [ChatMessage(role: .user, content: "Chat \(index)")],
                  lastActivityAt: Date(timeIntervalSinceNow: -Double(1_000 - index)))
    }
    try store.save(saved)
    let before = store.load().map(\.id)
    let probe = ChatArchiveWriteProbe(store: store)
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store,
      sessionWriter: ChatSessionWriter(write: probe.write))
    viewModel.newChat()
    viewModel.selectSession(id: before[0])
    viewModel.newChat()
    viewModel.newChat()
    XCTAssertEqual(viewModel.historySessions.map(\.id), before)
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(probe.snapshots.isEmpty, "Nothing is written")
    XCTAssertEqual(store.load().map(\.id), before)
  }

  /// New chat, open an older chat, then New chat again and again: no empty chats.
  @MainActor
  func testNewChatsAroundAnOlderChatMakeNoEmptyChats() async throws {
    let store = makeSessionStore()
    let older = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier"), ChatMessage(role: .assistant, content: "Reply")])
    try store.save([older])
    let probe = ChatArchiveWriteProbe(store: store)
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store,
      sessionWriter: ChatSessionWriter(write: probe.write))
    viewModel.newChat()
    viewModel.selectSession(id: older.id)
    XCTAssertEqual(viewModel.messages.count, 2)
    XCTAssertEqual(viewModel.files.conversationID, older.id)
    viewModel.newChat()
    XCTAssertNil(viewModel.files.conversationID, "The new chat has no File Mode conversation yet")
    for _ in 0..<2 { viewModel.newChat() }
    XCTAssertNil(viewModel.selectedSessionID)
    XCTAssertEqual(viewModel.historySessions.map(\.id), [older.id])
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(probe.snapshots.isEmpty)
    XCTAssertEqual(store.load().map(\.id), [older.id])
  }

  /// A selection chat abandoned before its question, then New chat: nothing is written.
  @MainActor
  func testNewChatDiscardsATemporaryChatWithoutWriting() async throws {
    let store = makeSessionStore()
    let probe = ChatArchiveWriteProbe(store: store)
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store,
      sessionWriter: ChatSessionWriter(write: probe.write))
    viewModel.startTemporaryChat(context: nil)
    let temporary = try XCTUnwrap(viewModel.selectedSessionID)
    XCTAssertTrue(viewModel.isTemporaryChat)

    viewModel.newChat()
    XCTAssertNil(viewModel.selectedSessionID)
    XCTAssertFalse(viewModel.isTemporaryChat)
    XCTAssertFalse(viewModel.sessions.contains { $0.id == temporary }, "The temporary chat is gone")
    XCTAssertTrue(viewModel.historySessions.isEmpty)
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(probe.snapshots.isEmpty, "Nothing is written")
    XCTAssertTrue(store.load().isEmpty)
  }

  /// New chat while a reply streams stops it and keeps the chat it was in.
  @MainActor
  func testNewChatDuringAReplyStopsItAndKeepsItsChat() async throws {
    let stream = AsyncThrowingStream<String, Error>.makeStream()
    let engine = MockLocalModelEngine(installedModel: fixtureModel(), stream: { _ in stream.stream })
    let store = makeSessionStore()
    let viewModel = ChatViewModel(engine: engine, sessionStore: store)
    viewModel.submit("Question")
    stream.continuation.yield("Partial")
    try await waitUntil { viewModel.messages.last?.content == "Partial" }
    let asked = try XCTUnwrap(viewModel.selectedSessionID)
    XCTAssertTrue(ChatReturnState(chat: viewModel, screen: nil).isBusy, "A streaming reply holds the chat")
    viewModel.newChat()
    XCTAssertFalse(ChatReturnState(chat: viewModel, screen: nil).isBusy)
    XCTAssertFalse(viewModel.isBusy)
    XCTAssertNil(viewModel.selectedSessionID)
    stream.continuation.yield("Too late")
    stream.continuation.finish()
    await viewModel.sessionWriter.waitForPendingWrites()
    let saved = try XCTUnwrap(store.load().first { $0.id == asked })
    XCTAssertEqual(saved.messages.map(\.content), ["Question", "Partial"], "The reply stops where it was")
  }

  @MainActor
  func testLegacyEmptyChatsAreDroppedAtLoad() async throws {
    let store = makeSessionStore()
    let used = ChatSession(messages: [ChatMessage(role: .user, content: "Kept")])
    try store.save([ChatSession(), used, ChatSession(title: "New Chat")])
    XCTAssertEqual(store.load().count, 3)
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store)
    XCTAssertEqual(viewModel.sessions.map(\.id), [used.id])
    XCTAssertEqual(viewModel.historySessions.map(\.id), [used.id])
    viewModel.selectSession(id: used.id)
    viewModel.submit("Again")
    try await waitUntil { viewModel.state == .idle && viewModel.messages.count == 3 }
    await viewModel.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().map(\.id), [used.id], "The next save cleans the file")
  }

  /// A request that ends while Enigma is hidden counts as use, even when it
  /// fails, without moving its chat in Recents.
  /// An error belongs to the chat it happened in, however the next one is opened.
  @MainActor
  func testAnErrorDoesNotFollowIntoAnotherChat() async throws {
    let store = makeSessionStore()
    let saved = (0..<2).map { ChatSession(title: "Chat \($0)", messages: [ChatMessage(role: .user, content: "Hi")]) }
    try store.save(saved)
    let chat = ChatViewModel(engine: MockLocalModelEngine(installedModel: LocalModel(id: "m", displayName: "M", fileURL: URL(fileURLWithPath: "/tmp/m.gguf")),
      stream: { _ in AsyncThrowingStream { $0.finish(throwing: URLError(.badServerResponse)) } }), sessionStore: store)
    await chat.refreshInstalledModel()
    func fail() async throws {
      chat.submit("Hello")
      try await waitUntil { if case .failed = chat.state { true } else { false } }
    }
    for opens in [{ chat.selectSession(id: saved[1].id) }, { _ = chat.cycleRecentChat() }] {
      chat.selectSession(id: saved[0].id)
      try await fail()
      chat.selectSession(id: saved[0].id)
      if case .failed = chat.state {} else { XCTFail("Reselecting the open chat keeps its error") }
      opens()
      XCTAssertNotEqual(chat.selectedSessionID, saved[0].id)
      XCTAssertEqual(chat.state, .idle)
      XCTAssertNil(chat.autoRouteDecision)
    }
  }

  @MainActor
  func testDeletingAChatRemovesItFromTheSavedFileToo() async throws {
    let store = makeSessionStore()
    let saved = (0..<3).map { ChatSession(title: "Chat \($0)", messages: [ChatMessage(role: .user, content: "Hi")]) }
    try store.save(saved)
    let chat = ChatViewModel(engine: MockLocalModelEngine(), sessionStore: store)
    chat.selectSession(id: saved[0].id)
    chat.deleteChat(id: saved[1].id)
    XCTAssertEqual(chat.selectedSessionID, saved[0].id, "The open chat stays open")
    chat.deleteChat(id: saved[0].id)
    XCTAssertNil(chat.selectedSessionID, "Deleting the open one opens a new chat")
    XCTAssertEqual(chat.historySessions.map(\.id), [saved[2].id])
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().map(\.id), [saved[2].id])
    chat.startGhostChat()
    chat.deleteChat(id: try XCTUnwrap(chat.selectedSessionID))
    XCTAssertTrue(chat.isTemporaryChat, "Only saved chats")
  }

  /// The copy kept of a history that once couldn't be read in full may hold the chat too.
  @MainActor
  func testDeletingAChatRemovesItFromTheUnreadableCopyToo() async throws {
    let root = try scratchFolder()
    let store = ChatSessionStore(applicationSupportDirectory: root)
    let saved = (0..<3).map { ChatSession(title: "Chat \($0)", messages: [ChatMessage(role: .user, content: "Secret \($0)")]) }
    try store.save(saved)
    let file = root.appending(path: "chats.json")
    var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    let damaged = try XCTUnwrap(entries.firstIndex { $0["id"] as? String == saved[2].id.uuidString })
    entries[damaged]["messages"] = "damaged"
    try JSONSerialization.data(withJSONObject: entries).write(to: file)

    let chat = ChatViewModel(engine: MockLocalModelEngine(), sessionStore: store)
    XCTAssertEqual(Set(chat.historySessions.map(\.id)), [saved[0].id, saved[1].id])
    let kept = Date(timeIntervalSinceNow: -3_600)
    try FileManager.default.setAttributes([.modificationDate: kept], ofItemAtPath: store.unreadableCopyURL.path)
    chat.deleteChat(id: saved[0].id)
    var copy = String(decoding: try Data(contentsOf: store.unreadableCopyURL), as: UTF8.self)
    XCTAssertFalse(copy.contains("Secret 0"))
    XCTAssertFalse(copy.contains(saved[0].id.uuidString))
    XCTAssertTrue(copy.contains("Secret 1"))
    XCTAssertTrue(copy.contains(saved[2].id.uuidString), "The one kept for a repair stays")
    let age = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: store.unreadableCopyURL.path)[.modificationDate] as? Date)
    XCTAssertEqual(age.timeIntervalSince(kept), 0, accuracy: 1, "Its week still counts from when it was kept")

    // A chat the copy doesn't hold leaves it alone.
    store.forget(UUID())
    XCTAssertEqual(String(decoding: try Data(contentsOf: store.unreadableCopyURL), as: UTF8.self), copy)
    // A copy that can't be taken apart goes whole when it names the chat.
    try Data("[{\"id\":\"\(saved[1].id.uuidString)\", cut off".utf8).write(to: store.unreadableCopyURL)
    chat.deleteChat(id: saved[1].id)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.unreadableCopyURL.path))
    // Nor is one left with nothing in it.
    try JSONSerialization.data(withJSONObject: [["id": saved[1].id.uuidString]]).write(to: store.unreadableCopyURL)
    store.forget(saved[1].id)
    XCTAssertFalse(FileManager.default.fileExists(atPath: store.unreadableCopyURL.path))
    copy = String(decoding: try Data(contentsOf: file), as: UTF8.self)
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().count, 0)
  }

  @MainActor
  func testAFailedRequestCountsAsUseWithoutReorderingRecents() async throws {
    let store = makeSessionStore()
    let old = Date(timeIntervalSinceNow: -3_600)
    let saved = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier")], lastActivityAt: old)
    try store.save([saved])
    let viewModel = ChatViewModel(engine: MockLocalModelEngine(installedModel: fixtureModel()), sessionStore: store)
    viewModel.selectSession(id: saved.id)
    // As saved: the archive rounds the time.
    let stamp = try XCTUnwrap(viewModel.selectedSession?.lastActivityAt)
    XCTAssertEqual(stamp.timeIntervalSince(old), 0, accuracy: 1)
    XCTAssertEqual(ChatReturnState(chat: viewModel, screen: nil).lastUsedAt, stamp)
    // Too long for the context: it fails before it's accepted.
    viewModel.submit(String(repeating: "x", count: 40_000))
    try await waitUntil { if case .failed = viewModel.state { return true }; return false }
    XCTAssertEqual(viewModel.selectedSession?.lastActivityAt, stamp, "Its place in Recents is unchanged")
    let lastUsed = try XCTUnwrap(ChatReturnState(chat: viewModel, screen: nil).lastUsedAt)
    XCTAssertGreaterThan(lastUsed, Date(timeIntervalSinceNow: -60), "The failure counts as use")
  }

  private func fixtureModel() -> LocalModel {
    LocalModel(
      id: "fixture",
      displayName: "Fixture",
      fileURL: URL(fileURLWithPath: "/tmp/fixture.gguf")
    )
  }

  private func makeSessionStore() -> ChatSessionStore {
    ChatSessionStore(
      applicationSupportDirectory: FileManager.default.temporaryDirectory
        .appending(path: "LocalInferenceTests-\(UUID().uuidString)")
    )
  }
}

private enum MockError: LocalizedError {
  case failed

  var errorDescription: String? { "The mocked stream failed." }
}

/// Lets lifecycle tests fire old and current deadlines without wall-clock delays.
/// Cancellation is intentionally ignored so the production ownership checks run.
actor ControlledLocalIdleSleep {
  nonisolated let armed: [XCTestExpectation]
  private(set) var delays: [Duration] = []
  private var pending: [Int: CheckedContinuation<Void, Never>] = [:]
  private var isClosed = false

  init(expectedSleeps: Int = 1) {
    armed = (0..<expectedSleeps).map { XCTestExpectation(description: "Idle deadline \($0) armed") }
  }

  func sleep(_ duration: Duration) async throws {
    guard !isClosed else { throw CancellationError() }
    let index = delays.count
    delays.append(duration)
    await withCheckedContinuation { continuation in
      pending[index] = continuation
      if armed.indices.contains(index) { armed[index].fulfill() }
    }
  }

  func expire(_ index: Int) {
    pending.removeValue(forKey: index)?.resume()
  }

  func close() {
    isClosed = true
    let waiters = pending.values
    pending.removeAll()
    for continuation in waiters { continuation.resume() }
  }
}

private final class MockLocalModelEngine: ScriptedLocalEngine, @unchecked Sendable {
  typealias StreamFactory = @Sendable (LocalModelRequest) -> AsyncThrowingStream<String, Error>

  private let lock = NSLock()
  private let streamFactory: StreamFactory
  private var storedModel: LocalModel?
  private var storedRequests: [LocalModelRequest] = []
  private var storedUnloadCount = 0
  private var storedDeletedIDs: [String] = []
  private var storedForgets = false
  /// The library still lists the model, but none is chosen.
  var forgetsSelection: Bool {
    get { access { storedForgets } }
    set { access { storedForgets = newValue } }
  }

  init(
    installedModel: LocalModel? = nil,
    stream: @escaping StreamFactory = { _ in
      AsyncThrowingStream { $0.yield("Reply."); $0.finish() }
    }
  ) {
    storedModel = installedModel
    streamFactory = stream
  }

  var requests: [LocalModelRequest] {
    access { storedRequests }
  }

  var unloadCount: Int {
    access { storedUnloadCount }
  }

  var deletedIDs: [String] {
    access { storedDeletedIDs }
  }

  func install(_ model: LocalModel) async throws {
    access { storedModel = model }
  }

  func installedModel() async -> LocalModel? {
    access { storedForgets ? nil : storedModel }
  }

  func installedModels() async -> [LocalModel] {
    access { storedModel.map { [$0] } ?? [] }
  }

  func selectModel(id: String) async throws {
    guard access({ storedModel?.id == id }) else {
      throw LocalInferenceError.unknownInstalledModel
    }
  }

  func deleteModel(id: String) async throws {
    guard access({ storedModel?.id == id }) else {
      throw LocalInferenceError.unknownInstalledModel
    }
    access {
      storedModel = nil
      storedDeletedIDs.append(id)
    }
  }

  func download(
    _ model: LocalModelDescriptor,
    progress: @escaping @Sendable (ModelDownloadProgress) async -> Void
  ) async throws -> LocalModel {
    let localModel = LocalModel(
      id: model.id,
      displayName: model.displayName,
      fileURL: URL(fileURLWithPath: "/tmp/\(model.id).gguf")
    )
    access { storedModel = localModel }
    await progress(ModelDownloadProgress(
      receivedByteCount: model.expectedByteCount,
      expectedByteCount: model.expectedByteCount
    ))
    return localModel
  }

  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    access { storedRequests.append(request) }
    return streamFactory(request)
  }

  func unload() async {
    access { storedUnloadCount += 1 }
  }

  private func access<T>(_ operation: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return operation()
  }
}

/// Installing a model runs beside chat: only the final commit and the
/// performance check wait for, and briefly hold, an idle chat.
@MainActor
final class ConcurrentModelInstallTests: XCTestCase {
  func testCloudAndLocalChatRunWhileAModelDownloads() async throws {
    let engine = InstallingEngine()
    let cloud = InstantCloud()
    let chat = ChatViewModel(engine: engine,
      cloudProviders: CloudProviderRegistry(openAI: cloud, anthropic: cloud, chatGPT: cloud, gemini: cloud),
      sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    XCTAssertEqual(chat.modelOperation, .downloading(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2)))
    XCTAssertTrue(chat.isManagingModels)
    XCTAssertFalse(chat.isBusy, "A download must not lock the composer")

    chat.submit("Hello locally")
    try await until { chat.state == .idle && chat.messages.last?.content == "Local reply" }
    XCTAssertEqual(engine.requests.count, 1)
    chat.submitCloud("Hello cloud", provider: .openAI, modelID: "gpt-test")
    try await until { chat.state == .idle && chat.messages.last?.content == "Cloud reply" }
    XCTAssertEqual(chat.modelOperation, .downloading(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2)),
                   "Chat state changes must not overwrite download progress")

    engine.finishDownload()
    try await until { chat.modelOperation == nil && !chat.isManagingModels }
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.newID)
  }

  func testProgressRedrawsTheWindowOnlyWhenItsTextWouldChange() async throws {
    let engine = ReportingEngine(updates: (0..<1_000).map { ModelDownloadProgress(receivedByteCount: Int64(20_000 + $0 * 30), expectedByteCount: 1_000_000) }
      + [ModelDownloadProgress(receivedByteCount: 49_971, expectedByteCount: 1_000_000, phase: .verifying)])
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    var shown: [ModelDownloadProgress] = []
    let watch = chat.modelOperations.sink { if case .downloading(let progress) = $0 { shown.append(progress) } }
    defer { watch.cancel() }
    let model = LocalModelManifest.bundled.models[0]
    chat.downloadModel(model)
    try await until { !chat.isManagingModels }
    XCTAssertLessThanOrEqual(shown.count, 6, "The start, three percents, the last one and its check")
    XCTAssertEqual(shown.last?.phase, .verifying)
    XCTAssertEqual(chat.modelFailure, "Couldn't install \(model.displayName): \(URLError(.notConnectedToInternet).localizedDescription)"
      + " Install it again to go on from what has been downloaded.")
  }

  func testDownloadTextNamesItsPhase() {
    func text(_ received: Int64, _ phase: ModelDownloadProgress.Phase) -> String {
      LocalModelOperationView.text(for: ModelDownloadProgress(receivedByteCount: received, expectedByteCount: 100, phase: phase))
    }
    XCTAssertEqual(text(42, .downloading), "downloading 42%")
    func line(_ received: Int64, _ phase: ModelDownloadProgress.Phase) -> String {
      ModelDownloadLine.text(for: ModelDownloadProgress(receivedByteCount: received, expectedByteCount: 4_900_000_000, phase: phase))
    }
    XCTAssertEqual(line(2_107_000_000, .downloading), "43% of 4.9 GB")
    XCTAssertEqual(line(2_107_000_000, .waitingForNetwork), "43% of 4.9 GB, waiting to try again…")
    XCTAssertEqual(line(4_900_000_000, .verifying), "verifying and installing…")
    XCTAssertEqual(text(42, .waitingForNetwork), "42% · waiting to try again…")
    XCTAssertEqual(text(42, .verifying), "42% · verifying…")
    XCTAssertEqual(text(100, .verifying), "verifying and installing package…")
    let whole = ModelDownloadProgress(receivedByteCount: 100, expectedByteCount: 100, phase: .waitingForNetwork)
    XCTAssertEqual(whole.shownPhase, .installing, "Nothing is left to download, whatever the last update said")
    XCTAssertEqual(ModelDownloadProgress(receivedByteCount: 99, expectedByteCount: 100, phase: .verifying).shownPhase, .verifying)
  }

  func testModelChangesAreRefusedWhileAnInstallRuns() async throws {
    let engine = InstallingEngine()
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    XCTAssertFalse(chat.canChangeModels)
    chat.downloadModel(LocalModelManifest.bundled.models[1])
    chat.selectModel(id: InstallingEngine.oldID)
    chat.deleteModel(id: InstallingEngine.oldID)
    chat.installModel(from: URL(fileURLWithPath: "/tmp/imported.gguf"))
    chat.runModelBenchmark()
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(engine.downloadCount, 1)
    XCTAssertEqual(engine.managementCalls, [])
    XCTAssertEqual(chat.modelOperation, .downloading(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2)))

    chat.cancelInstallation()
    XCTAssertTrue(chat.isManagingModels, "Model changes stay refused until cancellation is acknowledged")
    XCTAssertFalse(chat.isBusy)
    engine.finishDownload()
    try await until { !chat.isManagingModels }
    XCTAssertTrue(chat.canChangeModels)
    XCTAssertEqual(engine.commitCount, 0)
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.oldID)
  }

  func testAnInstallFinishingDuringALocalReplySwitchesModelsOnlyAfterTheReply() async throws {
    let (reply, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    let engine = InstallingEngine(stream: reply)
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    chat.submit("Keep answering with the old model")
    continuation.yield("Partial")
    try await until { chat.messages.last?.content == "Partial" }

    engine.finishDownload()
    try await until { engine.isWaitingToCommit }
    try await Task.sleep(for: .milliseconds(250))
    XCTAssertEqual(engine.commitCount, 0, "The install must not switch models mid-reply")
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.oldID)
    XCTAssertEqual(chat.activeRequest?.route.modelID, InstallingEngine.oldID)
    XCTAssertTrue(chat.isManagingModels)

    continuation.yield(" and done")
    continuation.finish()
    try await until { chat.modelOperation == nil && !chat.isManagingModels }
    XCTAssertEqual(chat.messages.last?.content, "Partial and done")
    XCTAssertEqual(engine.commitCount, 1)
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.newID)
    XCTAssertFalse(chat.isBusy)
  }

  func testTheModelSheetCanCloseWhileAModelDownloads() async throws {
    let engine = InstallingEngine()
    let directory = scratchPath()
    let log = EnigmaLog(directory: directory, writesFile: true)
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore(), log: log)
    await chat.refreshInstalledModel()
    XCTAssertTrue(LocalModelSettingsLogic.canDismissModelSheet(chat: chat))
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    XCTAssertFalse(chat.canChangeModels)
    XCTAssertTrue(LocalModelSettingsLogic.canDismissModelSheet(chat: chat), "A download must not trap the sheet open")
    engine.finishDownload(failing: LocalModelCatalogError.checksumMismatch)
    try await until { !chat.isManagingModels }
    XCTAssertTrue(log.text().contains("A model install, delete or switch failed (download-checksumMismatch)"), log.text())
  }

  func testADownloadFailureDuringAReplyIsKeptApartFromTheChat() async throws {
    let (first, firstReply) = AsyncThrowingStream<String, Error>.makeStream()
    let (second, secondReply) = AsyncThrowingStream<String, Error>.makeStream()
    let engine = InstallingEngine(replies: { request in
      request.prompt == "First" ? first : request.prompt == "Second" ? second : nil
    })
    let failure = "Couldn't install \(LocalModelManifest.bundled.models[0].displayName): \(DownloadFailure().errorDescription ?? "")"
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    chat.submit("First")
    firstReply.yield("Partial")
    try await until { chat.messages.last?.content == "Partial" }
    engine.finishDownload(failing: DownloadFailure())
    try await until { !chat.isManagingModels }
    XCTAssertEqual(chat.modelFailure, failure)
    XCTAssertEqual(chat.state, .streaming)

    await chat.stopStreaming()?.value
    XCTAssertEqual(chat.state, .idle)
    XCTAssertEqual(chat.modelFailure, failure, "Stop must not drop the install failure")

    chat.submit("Second")
    secondReply.yield("Answer")
    secondReply.finish(throwing: MockError.failed)
    try await until { chat.activeRequest == nil && chat.state != .streaming }
    XCTAssertEqual(chat.state, .failed(MockError.failed.localizedDescription))
    XCTAssertEqual(chat.modelFailure, failure, "A failed reply must not drop the install failure")

    chat.submit("Third")
    try await until { chat.activeRequest == nil && chat.messages.last?.content == "Local reply" }
    XCTAssertEqual(chat.state, .idle, "An old install failure must never fail a later reply")
    XCTAssertEqual(chat.modelFailure, failure)

    chat.downloadModel(LocalModelManifest.bundled.models[0])
    XCTAssertNil(chat.modelFailure, "A new install clears the old failure")
    try await until { engine.isDownloading }
    engine.finishDownload(failing: CancellationError())
    try await until { !chat.isManagingModels }
  }

  func testADownloadChecksPerformanceUnlessSkipped() async throws {
    let gib = Int64(1 << 30)
    let mac = LocalHardwareProfile(physicalMemory: 32 * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 8,
      availableDiskBytes: 200 * gib, metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 * gib, lowPowerMode: false)
    for check in [true, false] {
      let root = try scratchFolder()
      let advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, detect: { _ in mac })
      await advisor.detectHardware()
      let engine = InstallingEngine()
      let chat = ChatViewModel(engine: engine, modelAdvisor: advisor, sessionStore: makeSessionStore())
      await chat.refreshInstalledModel()
      chat.downloadModel(LocalModelManifest.bundled.models[0], checkPerformance: check)
      try await until { engine.isDownloading }
      engine.finishDownload()
      try await until { !chat.isManagingModels }
      XCTAssertEqual(engine.managementCalls.contains("benchmark"), check)
      XCTAssertNil(chat.modelFailure)
      if !check { XCTAssertNil(chat.benchmarkNotice) }
    }
  }

  /// Updating a model that isn't in use leaves the one in use selected, and doesn't measure it.
  func testUpdatingAnotherModelKeepsTheOneInUse() async throws {
    let descriptor = LocalModelManifest.bundled.models[0]
    let engine = InstallingEngine()
    engine.addInstalled(LocalModel(id: descriptor.id, displayName: "Another", fileURL: URL(fileURLWithPath: "/tmp/another.gguf")))
    let chat = ChatViewModel(engine: engine, modelAdvisor: try await roomyAdvisor().0, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    engine.keepsSelection = true
    chat.downloadModel(descriptor)
    try await until { engine.isDownloading }
    engine.finishDownload()
    try await until { !chat.isManagingModels }
    XCTAssertEqual(engine.commitCount, 1)
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.oldID)
    XCTAssertEqual(engine.managementCalls, [], "Neither selected nor measured")
    XCTAssertNil(chat.benchmarkNotice)
  }

  /// On a hotspot or in Low Data Mode the download is asked about once, with its size.
  func testAMeteredDownloadWaitsForAYes() async throws {
    let descriptor = LocalModelManifest.bundled.models[0]
    for answer in [false, true] {
      let engine = InstallingEngine()
      var asked: [String] = []
      let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore(),
                               allowsDownload: { name, bytes in asked.append("\(name) \(bytes)"); return answer })
      await chat.refreshInstalledModel()
      chat.downloadModel(descriptor)
      try await until { engine.isDownloading || !chat.isManagingModels }
      XCTAssertEqual(asked, ["\(descriptor.displayName) \(descriptor.downloadByteCount)"])
      XCTAssertEqual(engine.downloadCount, answer ? 1 : 0)
      XCTAssertNil(chat.modelFailure, "Saying no isn't an error")
      if answer { engine.finishDownload() }
      try await until { !chat.isManagingModels }
    }
  }

  /// Deleting a model makes room for others at once, without measuring the Mac again.
  func testDeletingAModelReadsTheFreeSpaceAgain() async throws {
    let (advisor, mac) = try await roomyAdvisor(disk: 0)
    let engine = InstallingEngine()
    let chat = ChatViewModel(engine: engine, modelAdvisor: advisor, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    XCTAssertTrue(advisor.recommendations(installedModels: []).assessments.contains { $0.fit == .disk })
    mac.disk = 500 << 30
    chat.deleteModel(id: InstallingEngine.oldID)
    try await until { !chat.isManagingModels && advisor.hardware?.availableDiskBytes == 500 << 30 }
    XCTAssertFalse(advisor.recommendations(installedModels: []).assessments.contains { $0.fit == .disk })
    XCTAssertEqual(mac.measurements, 1)
  }

  /// A delete can end while the Mac is still being checked.
  func testACheckAskedForDuringAnotherRunsAfterIt() async throws {
    let (advisor, mac) = try await roomyAdvisor()
    mac.hold()
    async let first: Void = advisor.detectHardware()
    try await until { mac.isWaiting }
    mac.disk = 7 << 30
    await advisor.detectHardware()
    mac.letGo()
    await first
    XCTAssertEqual(advisor.hardware?.availableDiskBytes, 7 << 30)
    XCTAssertEqual(mac.measurements, 1)
  }

  /// An install decides by the numbers of a finished check, not by those from before the running one.
  func testAnInstallWaitsForTheRunningCheck() async throws {
    let (advisor, mac) = try await roomyAdvisor()
    let model = try XCTUnwrap(advisor.recommendations(installedModels: []).recommended?.model)
    mac.hold()
    async let first: Void = advisor.detectHardware()
    try await until { mac.isWaiting }
    mac.disk = 0
    let checks = mac.checks
    let install = Task { try await advisor.confirmDownload(model, installedModels: []) }
    try await Task.sleep(for: .milliseconds(50))
    mac.letGo()
    await first
    do {
      _ = try await install.value
      XCTFail("The disk is full")
    } catch { XCTAssertFalse(error is CancellationError) }
    XCTAssertEqual(mac.checks, checks + 1)
    XCTAssertFalse(advisor.isDetecting)
  }

  func testNothingFitsIsSaidOnlyOnceThisMacIsKnown() async throws {
    let root = try scratchFolder()
    let unchecked = LocalModelAdvisor(directory: root, modelsDirectory: root, detect: { _ in fatalError("Never asked") })
    let nothing = unchecked.recommendations(installedModels: [])
    XCTAssertTrue(nothing.roles.isEmpty)
    XCTAssertFalse(LocalModelSettingsLogic.hasNoSuitableModel(nothing, hardware: unchecked.hardware))
    let (advisor, _) = try await roomyAdvisor()
    XCTAssertTrue(LocalModelSettingsLogic.hasNoSuitableModel(nothing, hardware: advisor.hardware))
    XCTAssertFalse(LocalModelSettingsLogic.hasNoSuitableModel(advisor.recommendations(installedModels: []), hardware: advisor.hardware))
  }

  /// Check again can be pressed just as another check starts. One more check answers every request, and measures.
  func testARemeasureAskedForDuringACheckIsKept() async throws {
    let (advisor, mac) = try await roomyAdvisor()
    mac.hold()
    async let first: Void = advisor.detectHardware()
    try await until { mac.isWaiting }
    await advisor.detectHardware(remeasureBandwidth: true)
    await advisor.detectHardware()
    XCTAssertEqual(mac.measurements, 1, "The running check reuses the saved number")
    let checks = mac.checks
    mac.letGo()
    await first
    XCTAssertEqual(mac.measurements, 2)
    XCTAssertEqual(mac.checks, checks + 1)
    // The request was for that one check only.
    mac.hold()
    async let later: Void = advisor.detectHardware()
    try await until { mac.isWaiting }
    await advisor.detectHardware()
    mac.letGo()
    await later
    XCTAssertEqual(mac.measurements, 2)
  }

  /// An outdated package needs room for its update, and is named as an update, not as a better model.
  func testAnUpdateWithNoRoomIsNamedAsOne() async throws {
    let (advisor, _) = try await roomyAdvisor(disk: 1 << 30)
    let (roomy, _) = try await roomyAdvisor()
    let best = try XCTUnwrap(roomy.recommendations(installedModels: []).recommended?.model)
    let outdated = LocalModel(id: best.id, displayName: best.displayName, fileURL: URL(fileURLWithPath: "/tmp/outdated.gguf"),
                              catalogDescriptor: best)
    XCTAssertTrue(best.requiresUpdate(outdated))
    let shown = advisor.recommendations(installedModels: [outdated])
    XCTAssertEqual(shown.needsDisk?.id, best.id)
    XCTAssertTrue(try XCTUnwrap(shown.needsDiskNote).hasPrefix("\(best.displayName) has an update. Free "))
    do {
      _ = try await advisor.confirmDownload(best, installedModels: [outdated])
      XCTFail("Settings and the download must agree")
    } catch {}
    XCTAssertTrue(try XCTUnwrap(advisor.recommendations(installedModels: []).needsDiskNote).contains("would suit this Mac better"))
  }

  /// A chat's own error isn't about the models, so Settings doesn't show it as one.
  func testSettingsShowsOnlyModelWorkAndItsFailures() async throws {
    let advisor = try await roomyAdvisor().0
    let engine = InstallingEngine(stream: AsyncThrowingStream { $0.finish(throwing: URLError(.badServerResponse)) })
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.submit("Hello")
    try await until { if case .failed = chat.state { true } else { false } }
    XCTAssertFalse(LocalModelSettingsLogic.showsOperation(chat: chat, advisor: advisor))
    chat.reportImportFailure(CocoaError(.fileReadNoPermission))
    XCTAssertTrue(LocalModelSettingsLogic.showsOperation(chat: chat, advisor: advisor))
  }

  /// A Mac with room for every model, or `disk` free, that counts its checks and bandwidth measurements.
  private final class FixtureMac: @unchecked Sendable {
    private let state: Mutex<(disk: Int64, checks: Int, measurements: Int)>
    init(disk: Int64) { state = Mutex((disk, 0, 0)) }
    var disk: Int64 { get { state.withLock { $0.disk } } set { state.withLock { $0.disk = newValue } } }
    var checks: Int { state.withLock { $0.checks } }
    var measurements: Int { state.withLock { $0.measurements } }
    func measure() -> Double { state.withLock { $0.measurements += 1 }; return 100 }

    /// Between `hold` and `letGo`, a check stops just after it has read the disk.
    private let gate = Mutex<(semaphore: DispatchSemaphore?, isWaiting: Bool)>((nil, false))
    var isWaiting: Bool { gate.withLock { $0.isWaiting } }
    func hold() { gate.withLock { $0.semaphore = DispatchSemaphore(value: 0) } }
    func letGo() { gate.withLock { $0.semaphore?.signal(); $0.semaphore = nil } }
    func readDisk() -> Int64 {
      let read = state.withLock { $0.checks += 1; return $0.disk }
      let semaphore = gate.withLock { $0.isWaiting = $0.semaphore != nil; return $0.semaphore }
      _ = semaphore?.wait(timeout: .now() + 10)
      return read
    }
  }

  private func roomyAdvisor(disk: Int64 = 500 << 30) async throws -> (LocalModelAdvisor, FixtureMac) {
    let root = try scratchFolder()
    let mac = FixtureMac(disk: disk)
    let advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, detect: { _ in
      LocalHardwareProfile(physicalMemory: 32 << 30, isAppleSilicon: true, hasMetal: true, hasUnifiedMemory: true,
        chip: "Fixture chip", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 8, availableDiskBytes: mac.readDisk(),
        metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 << 30, lowPowerMode: false)
    }, measureBandwidth: { mac.measure() })
    await advisor.detectHardware()
    return (advisor, mac)
  }

  func testTheCommitUnloadsTheServerBeforeInstallingAndShowsWhatItWaitsFor() async throws {
    let (reply, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    let engine = InstallingEngine(stream: reply)
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    chat.submit("Keep answering")
    continuation.yield("Partial")
    try await until { chat.messages.last?.content == "Partial" }
    engine.finishDownload()
    try await until { chat.modelOperation == .waitingToInstall }
    XCTAssertFalse(ChatViewModel.ModelOperation.waitingToInstall.blocksChat, "Waiting must not hold chat")
    XCTAssertEqual(ChatRouteStatus.make(.init(mode: .local, modelOperation: .waitingToInstall, localModelName: "Old"))?.text,
                   "Installing after this reply…")
    continuation.finish()
    try await until { !chat.isManagingModels }
    let events = engine.events
    let commit = try XCTUnwrap(events.firstIndex(of: "commit"))
    XCTAssertTrue(events[..<commit].contains("unload"), "\(events)")
  }

  func testCancellingWhileTheCommitWaitsKeepsThePreviousModelAndChat() async throws {
    let (reply, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    let engine = InstallingEngine(stream: reply)
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    chat.downloadModel(LocalModelManifest.bundled.models[0])
    try await until { engine.isDownloading }
    chat.submit("Keep answering")
    continuation.yield("Partial")
    try await until { chat.messages.last?.content == "Partial" }
    engine.finishDownload()
    try await until { engine.isWaitingToCommit }
    chat.cancelInstallation()
    try await until { !chat.isManagingModels }
    XCTAssertNil(chat.modelOperation)
    XCTAssertNil(chat.modelFailure)
    XCTAssertEqual(engine.commitCount, 0)
    XCTAssertEqual(chat.installedModel?.id, InstallingEngine.oldID)
    XCTAssertEqual(chat.state, .streaming, "Cancelling the install leaves the reply running")
    continuation.yield(" and done")
    continuation.finish()
    try await until { chat.activeRequest == nil }
    XCTAssertEqual(chat.messages.last?.content, "Partial and done")
    XCTAssertTrue(chat.canChangeModels)
  }

  /// B21: a model picked mid-reply waits for the reply, then loads before the next request.
  func testAModelPickedDuringAReplyLoadsOnceTheReplyEnds() async throws {
    for stops in [false, true] {
      let (first, firstReply) = AsyncThrowingStream<String, Error>.makeStream()
      let engine = InstallingEngine(replies: { $0.prompt == "First" ? first : nil })
      engine.addModel(id: "other")
      let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore())
      await chat.refreshInstalledModel()
      chat.submit("First")
      firstReply.yield("Partial")
      try await until { chat.messages.last?.content == "Partial" }

      chat.selectModel(id: "other")
      XCTAssertEqual(chat.pendingModelID, "other")
      XCTAssertEqual(chat.installedModel?.id, InstallingEngine.oldID, "The reply in flight keeps its model")
      XCTAssertEqual(engine.managementCalls, [])

      if stops { chat.stopStreaming() } else { firstReply.finish() }
      try await until { chat.installedModel?.id == "other" && !chat.isBusy }
      XCTAssertNil(chat.pendingModelID)
      XCTAssertEqual(engine.managementCalls, ["select"])

      chat.submit("Second")
      try await until { chat.activeRequest == nil && chat.messages.last?.content == "Local reply" }
      XCTAssertEqual(chat.installedModel?.id, "other", "A later request keeps the pick")
    }
  }

  /// B21: a pick made while another one loads is loaded after it, and a failed reply's
  /// error stays showing when a pick made during it loads.
  func testAModelPickedDuringALoadOrAFailedReplyStillLoads() async throws {
    let (first, firstReply) = AsyncThrowingStream<String, Error>.makeStream()
    let engine = InstallingEngine(replies: { $0.prompt == "First" ? first : nil })
    engine.addModel(id: "other")
    engine.addModel(id: "third")
    engine.holdSelections()
    let directory = scratchPath()
    let log = EnigmaLog(directory: directory, writesFile: true)
    let chat = ChatViewModel(engine: engine, sessionStore: makeSessionStore(), log: log)
    await chat.refreshInstalledModel()
    chat.submit("First")
    firstReply.yield("Partial")
    try await until { chat.messages.last?.content == "Partial" }
    chat.selectModel(id: "other")
    firstReply.finish(throwing: MockError.failed)
    try await until { engine.isSelecting }
    chat.selectModel(id: "third")
    XCTAssertEqual(chat.pendingModelID, "third")
    engine.releaseSelection()
    try await until { chat.installedModel?.id == "third" && !chat.isBusy }
    XCTAssertNil(chat.pendingModelID)
    XCTAssertEqual(engine.managementCalls, ["select", "select"])
    XCTAssertEqual(chat.state, .failed(MockError.failed.localizedDescription), "The reply's error stays")
    XCTAssertTrue(log.text().contains("end=failed"), log.text())
    XCTAssertFalse(log.text().contains("refused"), "Only a reply failed: \(log.text())")
  }

  /// B21: a pick made while other chat work holds it, here the file picker, loads at the
  /// queue drain that follows, as AppShellView's busy observer runs one.
  func testAModelPickedWhileTheChatIsHeldLoadsAtTheNextDrain() async throws {
    let picker = MainWindowTestPicker(nil)
    picker.holds = true
    let files = FileModeCoordinator(picker: picker, journalDirectory: FileManager.default.temporaryDirectory
      .appending(path: "PendingPickJournal-\(UUID().uuidString)"))
    let engine = InstallingEngine()
    engine.addModel(id: "other")
    let chat = ChatViewModel(engine: engine, files: files, sessionStore: makeSessionStore())
    await chat.refreshInstalledModel()
    let picking = Task { await files.activate(from: .menu) }
    try await until { chat.isBusy }
    chat.selectModel(id: "other")
    XCTAssertEqual(chat.pendingModelID, "other")
    picker.holds = false
    await picking.value
    XCTAssertEqual(chat.pendingModelID, "other", "Nothing ended a reply")
    chat.drainQueue()
    try await until { chat.installedModel?.id == "other" && !chat.isBusy }
    XCTAssertNil(chat.pendingModelID)
  }

  func testRouteStatusShowsTheHeldInstallInsteadOfAnOldChatError() {
    let status = ChatRouteStatus.make(.init(mode: .local, state: .failed("Old reply error"), modelOperation: .installing,
                                            localModelName: "Old"))
    XCTAssertEqual(status, ChatRouteStatus(kind: .modelWork, text: "Installing local model…"))
    let failure = ChatRouteStatus.make(.init(mode: .local, modelFailure: "The download couldn't be verified.", localModelName: "Old"))
    XCTAssertEqual(failure, ChatRouteStatus(kind: .problem, text: "The download couldn't be verified.", action: .chooseModel))
  }

  private func until(_ condition: @escaping @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    for _ in 0..<300 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Condition was not met in time", file: file, line: line)
  }

  private func makeSessionStore() -> ChatSessionStore {
    ChatSessionStore(applicationSupportDirectory: FileManager.default.temporaryDirectory
      .appending(path: "ConcurrentModelInstallTests-\(UUID().uuidString)"))
  }
}

/// Reports these updates, then loses the network.
private struct ReportingEngine: ScriptedLocalEngine {
  let updates: [ModelDownloadProgress]
  func download(_ descriptor: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    for update in updates { await progress(update) }
    throw URLError(.notConnectedToInternet)
  }
  func installedModel() async -> LocalModel? { nil }
}

private final class InstallingEngine: ScriptedLocalEngine, @unchecked Sendable {
  static let oldID = "old-text"
  static let newID = "new-package"
  private let lock = NSLock()
  private let replies: @Sendable (LocalModelRequest) -> AsyncThrowingStream<String, Error>?
  private var downloadFailure: Error?
  private var storedEvents: [String] = []
  private var models = [LocalModel(id: oldID, displayName: "Old", fileURL: URL(fileURLWithPath: "/tmp/old.gguf"))]
  private var selectedID: String? = oldID
  private var gate: CheckedContinuation<Void, Never>?
  private var holdsSelections = false
  private var selectionGate: CheckedContinuation<Void, Never>?
  private var downloading = false
  private var waitingToCommit = false
  private var storedRequests: [LocalModelRequest] = []
  private var storedDownloadCount = 0
  private var storedCommitCount = 0
  private var storedManagementCalls: [String] = []
  private var storedKeepsSelection = false

  /// The commit replaces an installed package, as an update does.
  var keepsSelection: Bool {
    get { lock.withLock { storedKeepsSelection } }
    set { lock.withLock { storedKeepsSelection = newValue } }
  }
  func addInstalled(_ model: LocalModel) { lock.withLock { models.append(model) } }

  init(stream: AsyncThrowingStream<String, Error>? = nil) { replies = { _ in stream } }
  init(replies: @escaping @Sendable (LocalModelRequest) -> AsyncThrowingStream<String, Error>?) { self.replies = replies }

  /// Unloads and commits, in order, for checking what the commit waits for.
  var events: [String] { lock.withLock { storedEvents } }
  func record(_ event: String) { lock.withLock { storedEvents.append(event) } }

  var isDownloading: Bool { lock.withLock { downloading } }
  var isWaitingToCommit: Bool { lock.withLock { waitingToCommit } }
  var requests: [LocalModelRequest] { lock.withLock { storedRequests } }
  var downloadCount: Int { lock.withLock { storedDownloadCount } }
  var commitCount: Int { lock.withLock { storedCommitCount } }
  var managementCalls: [String] { lock.withLock { storedManagementCalls } }

  func finishDownload(failing error: Error? = nil) {
    let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
      downloadFailure = error
      defer { self.gate = nil }
      return self.gate
    }
    gate?.resume()
  }

  func download(_ model: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    try await download(model, beforeCommit: {}, progress: progress)
  }

  func download(_ model: LocalModelDescriptor, beforeCommit: @escaping @Sendable () async throws -> Void,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    lock.withLock { storedDownloadCount += 1 }
    await progress(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2))
    await withCheckedContinuation { continuation in
      lock.withLock { gate = continuation; downloading = true }
    }
    lock.withLock { downloading = false }
    if let failure = lock.withLock({ downloadFailure }) { throw failure }
    try Task.checkCancellation()
    lock.withLock { waitingToCommit = true }
    defer { lock.withLock { waitingToCommit = false } }
    try await beforeCommit()
    try Task.checkCancellation()
    let installed = LocalModel(id: Self.newID, displayName: "New", fileURL: URL(fileURLWithPath: "/tmp/new.gguf"))
    lock.withLock {
      if !storedKeepsSelection {
        models.append(installed)
        selectedID = installed.id
      }
      storedCommitCount += 1
      storedEvents.append("commit")
    }
    return installed
  }

  func install(_ model: LocalModel) async throws { lock.withLock { storedManagementCalls.append("install") } }
  func installedModel() async -> LocalModel? { lock.withLock { models.first { $0.id == selectedID } } }
  func installedModels() async -> [LocalModel] { lock.withLock { models } }
  func selectModel(id: String) async throws {
    if lock.withLock({ holdsSelections }) {
      await withCheckedContinuation { continuation in lock.withLock { selectionGate = continuation } }
    }
    lock.withLock {
      storedManagementCalls.append("select")
      if models.contains(where: { $0.id == id }) { selectedID = id }
    }
  }
  /// Holds each model selection until `releaseSelection()`.
  func holdSelections() { lock.withLock { holdsSelections = true } }
  var isSelecting: Bool { lock.withLock { selectionGate != nil } }
  func releaseSelection() {
    let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
      holdsSelections = false
      defer { selectionGate = nil }
      return selectionGate
    }
    gate?.resume()
  }
  func addModel(id: String) {
    lock.withLock { models.append(LocalModel(id: id, displayName: id, fileURL: URL(fileURLWithPath: "/tmp/\(id).gguf"))) }
  }
  func deleteModel(id: String) async throws { lock.withLock { storedManagementCalls.append("delete") } }
  func benchmark() async throws -> LocalBenchmarkMetrics? {
    lock.withLock { storedManagementCalls.append("benchmark") }
    return nil
  }
  func unload() async { record("unload") }

  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    lock.withLock { storedRequests.append(request) }
    return replies(request) ?? AsyncThrowingStream { $0.yield("Local reply"); $0.finish() }
  }
}

private struct DownloadFailure: LocalizedError {
  var errorDescription: String? { "The download couldn't be verified." }
}

private struct InstantCloud: ChatProvider {
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    AsyncThrowingStream { $0.yield(.token("Cloud reply")); $0.yield(.completed); $0.finish() }
  }
}
