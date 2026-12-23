import AppKit
import Combine
import os
import XCTest
@testable import Enigma

/// Every way a message is sent, held to the same promises about the draft, the question and the reply.
/// The paths differ in when the question joins the chat, which `Path.joins` says; where one differs in
/// another way, its test names it.
@MainActor
final class SendPathTests: XCTestCase {
  private var root: URL!
  private var suiteName: String!
  private var sends: [Send] = []

  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("SendPathTests-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    suiteName = "SendPathTests-\(UUID())"
  }

  override func tearDown() async throws {
    for send in sends {
      // Nothing may still wait for a piece that never comes.
      for script in [send.models.preparation, send.models.reply, send.elsewhere.reply] { script.end() }
      await send.chat.stopStreaming()?.value
      await send.chat.sessionWriter.waitForPendingWrites()
      await send.files.loadChanges()
    }
    sends = []
    UserDefaults().removePersistentDomain(forName: suiteName)
    try FileManager.default.removeItem(at: root)
  }

  // MARK: The table

  func testEverySendIsAcceptedOnceAndAnswered() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      send.submit()
      XCTAssertEqual(send.accepted, path.joins == .atOnce ? 1 : 0, "\(path)")
      XCTAssertEqual(send.chat.presentationMessages.last { $0.role == .user }?.content, Send.question, "\(path): shown at once")
      if path.joins != .atOnce { XCTAssertEqual(send.contents, send.history, "\(path): only shown so far") }

      await prepare(send)
      await modelIsAsked(send)
      XCTAssertEqual(send.accepted, path.joins == .atFirstWord ? 0 : 1, "\(path)")
      XCTAssertEqual(send.contents, send.history + (path.joins == .atFirstWord ? [] : [Send.question, ""]), "\(path)")

      await firstWord(send)
      XCTAssertEqual(send.accepted, 1, "\(path)")
      send.models.reply.say(" second")
      send.models.reply.end()
      await finish(send)
      XCTAssertEqual(send.accepted, 1, "\(path)")
      XCTAssertEqual(send.draft, "", "\(path)")
      XCTAssertEqual(send.contents, send.history + [Send.question, path.shown("First second")], "\(path)")
      XCTAssertEqual(send.chat.messages.last?.activity?.phase, .completed, "\(path)")
      XCTAssertEqual(send.chat.state, .idle, "\(path)")
      XCTAssertNil(send.chat.pendingUserMessage, "\(path)")
      XCTAssertEqual(send.otherContents, Send.otherHistory, "\(path)")
    }
  }

  /// Files, Messages and plain cloud accept at once, so there is nothing before it to stop.
  func testStopBeforeAcceptanceKeepsTheDraftAndAddsNothing() async throws {
    for path in Path.allCases where path.joins != .atOnce {
      let send = try await make(path)
      send.submit()
      await holdBeforeAcceptance(send)
      let stopped = try XCTUnwrap(send.chat.stopStreaming(), "\(path)")
      for late in [false, true] {
        if late {
          sayLate(send)
          await stopped.value
        }
        XCTAssertEqual(send.accepted, 0, "\(path), late \(late)")
        XCTAssertEqual(send.draft, Send.question, "\(path), late \(late)")
        XCTAssertEqual(send.contents, send.history, "\(path), late \(late)")
        XCTAssertEqual(send.chat.presentationMessages.map(\.content), send.history, "\(path), late \(late)")
        XCTAssertEqual(send.chat.state, .idle, "\(path), late \(late)")
        XCTAssertFalse(send.chat.isBusy, "\(path), late \(late)")
      }
      if path.joins == .oncePrepared { XCTAssertEqual(send.models.reply.reads, 0, "\(path): the model was never asked") }
    }
  }

  func testStopAfterAcceptanceKeepsTheQuestion() async throws {
    for path in Path.allCases {
      for hasWord in [false, true] where hasWord || path.joins != .atFirstWord {
        let name = "\(path), word \(hasWord)"
        let send = try await make(path)
        send.submit()
        await prepare(send)
        await modelIsAsked(send)
        if hasWord { await firstWord(send) }
        let stopped = try XCTUnwrap(send.chat.stopStreaming(), name)
        // File Mode on this Mac shows its answer only once it's whole.
        let kept = send.history + [Send.question, hasWord && path != .filesLocal ? "First" : ""]
        XCTAssertEqual(send.contents, kept, name)
        sayLate(send)
        await stopped.value
        XCTAssertEqual(send.contents, kept, "\(name): a late word")
        XCTAssertEqual(send.accepted, 1, name)
        XCTAssertEqual(send.draft, "", name)
        XCTAssertEqual(send.chat.messages.last?.activity?.phase, .cancelled, name)
        XCTAssertEqual(send.chat.state, .idle, name)
        XCTAssertFalse(send.chat.isBusy, name)
      }
    }
  }

  /// Clearing the composer may press Stop, so there must already be something to stop.
  func testAcceptanceMayStopTheRequestItself() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      let pressed = expectation(description: "\(path): Stop pressed")
      // `accepted` counts them.
      pressed.assertForOverFulfill = false
      var stopped: Task<Void, Never>?
      send.whenAccepted = { [chat = send.chat] in
        stopped = chat.stopStreaming()
        pressed.fulfill()
      }
      send.models.reply.say("First")
      send.models.reply.end()
      send.submit()
      if path.joins != .atOnce { await prepare(send) }
      await fulfillment(of: [pressed], timeout: Self.limit)
      let task = try XCTUnwrap(stopped, "\(path): nothing to stop")
      await task.value
      XCTAssertEqual(send.accepted, 1, "\(path)")
      XCTAssertEqual(send.contents, send.history + [Send.question, ""], "\(path)")
      XCTAssertEqual(send.chat.state, .idle, "\(path)")
      XCTAssertFalse(send.chat.isBusy, "\(path)")
    }
  }

  func testAFailureBeforeAcceptanceKeepsTheDraft() async throws {
    for path in Path.allCases where path.joins != .atOnce && path != .summarizingCloud {
      let send = try await make(path)
      send.submit()
      await holdBeforeAcceptance(send)
      let message: String
      switch path {
      case .nativeCloud:
        send.chat.toolPermissions.answer(.deny)
        message = NativeToolsError.messageTextStays.localizedDescription
      default:
        (path.joins == .atFirstWord ? send.models.reply : send.models.preparation).fail(SendPathError.broken)
        message = SendPathError.broken.localizedDescription
      }
      await finish(send)
      assertFailedBeforeAcceptance(send, message)
    }
  }

  /// Nothing cancels the native cloud path here: it waits for the person's answer.
  func testACancelNobodyAskedForBeforeAcceptanceIsAFailure() async throws {
    for path in Path.allCases where path.joins != .atOnce && path != .summarizingCloud && path != .nativeCloud {
      let send = try await make(path)
      send.submit()
      await holdBeforeAcceptance(send)
      (path.joins == .atFirstWord ? send.models.reply : send.models.preparation).fail(CancellationError())
      await finish(send)
      assertFailedBeforeAcceptance(send, ReplyEndingError.interrupted.localizedDescription)
    }
  }

  /// A summary is only a way to fit more in: without one the oldest turns go, and the question is still sent.
  func testAFailedOrCancelledSummaryDoesNotFailTheSend() async throws {
    for error in [SendPathError.broken, CancellationError()] as [any Error] {
      let send = try await make(.summarizingCloud)
      send.submit()
      await holdBeforeAcceptance(send)
      send.models.preparation.fail(error)
      await modelIsAsked(send)
      XCTAssertEqual(send.accepted, 1, "\(error)")
      send.models.reply.say("First")
      send.models.reply.end()
      await finish(send)
      XCTAssertEqual(send.contents, send.history + [Send.question, "First"], "\(error)")
      XCTAssertEqual(send.chat.state, .idle, "\(error)")
      XCTAssertNil(send.chat.selectedSession?.summary, "\(error)")
    }
  }

  /// A chat with a saved summary goes as that summary, even while all of it would fit, so it's prepared first too.
  func testACloudChatWithASavedSummaryIsAcceptedOncePrepared() async throws {
    let send = try await make(.plainCloud, summary: "Notes.")
    send.submit()
    XCTAssertEqual(send.accepted, 0)
    XCTAssertEqual(send.contents, send.history)
    await modelIsAsked(send)
    XCTAssertEqual(send.accepted, 1)
    let sent = send.models.requests.map { $0.messages.map(\.content) }
    XCTAssertEqual(sent, [ChatCompactor.summaryTurn("Notes.").map(\.content) + [Send.question]])
    send.models.reply.say("First")
    send.models.reply.end()
    await finish(send)
    XCTAssertEqual(send.contents, send.history + [Send.question, "First"])
  }

  func testAFailureAfterAcceptanceKeepsTheQuestion() async throws {
    for path in Path.allCases { try await endAfterAcceptance(path, SendPathError.broken, SendPathError.broken) }
  }

  func testACancelNobodyAskedForAfterAcceptanceIsAFailure() async throws {
    for path in Path.allCases { try await endAfterAcceptance(path, CancellationError(), ReplyEndingError.interrupted) }
  }

  /// Files and Messages find out once they've accepted, so there the question stays in the chat.
  func testAQuestionTooLongToSendFails() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      let question = String(repeating: "x", count: 210_000)
      send.submit(question)
      if path.isPlainCloud {
        // Before any search, summary or request.
        XCTAssertNil(send.chat.activeRequest, "\(path)")
        XCTAssertFalse(send.chat.isBusy, "\(path)")
        guard case .failed = send.chat.state else { XCTFail("\(path): \(send.chat.state)"); continue }
      }
      if path == .nativeCloud { await prepare(send) }
      if path == .importedLocal { send.models.preparation.end() }
      await finish(send)
      guard case .failed = send.chat.state else { XCTFail("\(path): \(send.chat.state)"); continue }
      XCTAssertNotNil(send.chat.failure, "\(path)")
      let joins = path.isFiles || path.isMessages
      XCTAssertEqual(send.accepted, joins ? 1 : 0, "\(path)")
      XCTAssertEqual(send.draft, joins ? "" : question, "\(path)")
      XCTAssertEqual(send.contents, send.history + (joins ? [question, ""] : []), "\(path)")
      XCTAssertEqual(send.chat.presentationMessages.count, send.chat.messages.count, "\(path)")
      XCTAssertEqual(send.models.reply.reads, 0, "\(path): the model was never asked")
      if path.isPlainCloud { XCTAssertEqual(send.models.preparation.reads, 0, "\(path)") }
    }
  }

  /// Files and Messages say why on a card of their own, so the chat itself doesn't read as failed.
  func testFilesAndMessagesRefuseOnTheirOwnCard() async throws {
    for path in Path.allCases where path.isFiles || path.isMessages {
      let send = try await make(path, isRefused: true)
      send.submit()
      XCTAssertEqual(send.accepted, 0, "\(path)")
      XCTAssertEqual(send.draft, Send.question, "\(path)")
      XCTAssertEqual(send.contents, send.history, "\(path)")
      XCTAssertEqual(send.chat.state, .idle, "\(path)")
      XCTAssertFalse(send.chat.isBusy, "\(path)")
      XCTAssertEqual(send.files.error != nil, path.isFiles, "\(path)")
      XCTAssertEqual(send.chat.appleMessages.issue != nil, path.isMessages, "\(path)")
      if path.isFiles { XCTAssertNotNil(send.files.selection, "\(path): the attachment stays with the draft") }
    }
  }

  /// The app doesn't open another chat while a request runs. Deleting one moves the rest in the list.
  func testTheReplyLandsInTheChatThatAsked() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      send.submit()
      func tryToLeave(_ moment: String) {
        send.chat.selectSession(id: send.other)
        XCTAssertFalse(send.chat.cycleRecentChat(), "\(path), \(moment)")
        XCTAssertEqual(send.chat.selectedSessionID, send.asked, "\(path), \(moment)")
      }
      tryToLeave("before preparing")
      await prepare(send)
      await modelIsAsked(send)
      tryToLeave("before the first word")
      await firstWord(send)
      tryToLeave("while replying")
      XCTAssertEqual(send.otherContents, Send.otherHistory, "\(path)")
      send.chat.deleteChat(id: send.other)
      send.models.reply.say(" second")
      send.models.reply.end()
      await finish(send)
      XCTAssertEqual(send.contents, send.history + [Send.question, path.shown("First second")], "\(path)")
      XCTAssertEqual(send.chat.sessions.map(\.id), [send.asked], "\(path)")
    }
  }

  /// Stop frees the app to ask in another chat, before the stopped model has let go.
  func testAStoppedReplyNeverReachesAnotherChat() async throws {
    for path in Path.allCases {
      for isAccepted in [false, true] where isAccepted || path.joins != .atOnce {
        let name = "\(path), accepted \(isAccepted)"
        let send = try await make(path)
        send.submit()
        if isAccepted {
          await prepare(send)
          await modelIsAsked(send)
          await firstWord(send)
        } else {
          await holdBeforeAcceptance(send)
        }
        let stopped = try XCTUnwrap(send.chat.stopStreaming(), name)
        let left = send.contents
        if path.isFiles {
          // The files are let go of first.
          XCTAssertTrue(send.chat.isBusy, name)
          send.chat.selectSession(id: send.other)
          XCTAssertEqual(send.chat.selectedSessionID, send.asked, name)
          sayLate(send)
          await stopped.value
        }
        send.chat.selectSession(id: send.other)
        send.chat.submitCloud("Next", provider: .gemini, modelID: "gemini-3.5-flash")
        let next = try XCTUnwrap(send.chat.activeRequest, name)
        await fulfillment(of: [send.elsewhere.reply.read(1)], timeout: Self.limit)
        if !path.isFiles {
          sayLate(send)
          await stopped.value
        }
        XCTAssertEqual(send.chat.activeRequest, next, name)
        XCTAssertTrue(send.chat.isBusy, name)
        XCTAssertEqual(send.contents, left, name)
        XCTAssertEqual(send.otherContents, Send.otherHistory + ["Next", ""], name)
        XCTAssertEqual(send.accepted, isAccepted ? 1 : 0, name)
        send.elsewhere.reply.say("Elsewhere")
        send.elsewhere.reply.end()
        await finish(send)
        XCTAssertEqual(send.contents, left, name)
        XCTAssertEqual(send.otherContents, Send.otherHistory + ["Next", "Elsewhere"], name)
      }
    }
  }

  /// `submitAuto` decides and then calls the path it chose, so only Files and Messages, which it
  /// never calls, clear its decision.
  func testOnlyFilesAndMessagesClearTheAutoDecision() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      send.chat.submitAuto(String(repeating: "x", count: 210_000),
                           cloud: AutoRouter.CloudConfiguration(provider: .anthropic, modelID: "claude-sonnet-4-6"))
      let decision = try XCTUnwrap(send.chat.autoRouteDecision, "\(path)")
      XCTAssertNil(send.chat.activeRequest, "\(path): only decided")
      send.submit()
      let kept = path.isFiles || path.isMessages ? nil : decision
      XCTAssertEqual(send.chat.autoRouteDecision, kept, "\(path)")
      await prepare(send)
      await firstWord(send)
      XCTAssertEqual(send.chat.autoRouteDecision, kept, "\(path), accepted")
      send.models.reply.end()
      await finish(send)
      XCTAssertEqual(send.chat.autoRouteDecision, kept, "\(path), answered")
    }
  }

  /// After /messages the composer offers Messages for the next question, until one is accepted without it.
  func testOnlyMessagesOffersItselfForTheFollowUp() async throws {
    for path in Path.allCases {
      let send = try await make(path)
      send.chat.submitMessages("Who wrote?", mode: .cloud, cloudProvider: .anthropic, cloudModelID: "claude-sonnet-4-6")
      // A chat too long for the cloud is summarized for this one, and the summary kept for the next.
      if path == .summarizingCloud { await prepare(send) }
      send.models.reply.say("Alice")
      send.models.reply.end()
      await finish(send)
      XCTAssertEqual(send.chat.messagesFollowUpSessionID, send.asked, "\(path)")
      // These two go to OpenAI, which may have the message text as well.
      if path == .filesCloud || path == .screenCloud {
        send.chat.toolPermissions.store.record(.conversation, for: .shareMessageText, destination: .openAI, session: send.asked)
      }
      send.models.reply = Script()
      send.submit()
      if path.joins != .atOnce { XCTAssertEqual(send.chat.messagesFollowUpSessionID, send.asked, "\(path): not accepted yet") }
      await prepare(send)
      await firstWord(send)
      XCTAssertEqual(send.chat.messagesFollowUpSessionID, path.isMessages ? send.asked : nil, "\(path)")
      send.models.reply.end()
      await finish(send)
    }
  }

  /// A plain cloud reply may take minutes, and the wait holds neither the chat nor what cleared the draft.
  func testWaitingForAPlainCloudReplyDoesNotKeepTheChat() async throws {
    let (chat, reply) = try await waitingChat()
    XCTAssertNil(chat())
    reply.end()
  }

  private func waitingChat() async throws -> (chat: () -> LocalChatViewModel?, reply: Script) {
    let send = try await make(.plainCloud)
    sends.removeAll()
    send.submit()
    await modelIsAsked(send)
    await send.chat.sessionWriter.waitForPendingWrites()
    await send.files.loadChanges()
    return ({ [weak chat = send.chat] in chat }, send.models.reply)
  }

  // MARK: Steps

  private static let limit: TimeInterval = 10

  private func endAfterAcceptance(_ path: Path, _ error: any Error, _ shown: any Error) async throws {
    let send = try await make(path)
    send.submit()
    await prepare(send)
    await modelIsAsked(send)
    await firstWord(send)
    send.models.reply.fail(error)
    await finish(send)
    XCTAssertEqual(send.accepted, 1, "\(path)")
    XCTAssertEqual(send.draft, "", "\(path)")
    XCTAssertEqual(send.contents, send.history + [Send.question, path == .filesLocal ? "" : "First"], "\(path)")
    XCTAssertEqual(send.chat.state, .failed(shown.localizedDescription), "\(path)")
    XCTAssertEqual(send.chat.failure?.questionID, send.chat.messages.dropLast().last?.id, "\(path)")
    XCTAssertEqual(send.chat.messages.last?.activity?.phase, .failed, "\(path)")
    XCTAssertFalse(send.chat.isBusy, "\(path)")
  }

  private func assertFailedBeforeAcceptance(_ send: Send, _ message: String, line: UInt = #line) {
    XCTAssertEqual(send.chat.state, .failed(message), "\(send.path)", line: line)
    XCTAssertEqual(send.chat.failure?.isDraft, true, "\(send.path)", line: line)
    XCTAssertEqual(send.accepted, 0, "\(send.path)", line: line)
    XCTAssertEqual(send.draft, Send.question, "\(send.path)", line: line)
    XCTAssertEqual(send.contents, send.history, "\(send.path)", line: line)
    XCTAssertEqual(send.chat.presentationMessages.map(\.content), send.history, "\(send.path)", line: line)
    XCTAssertFalse(send.chat.isBusy, "\(send.path)", line: line)
  }

  /// Waits until the request can go no further without the test, and its question hasn't joined the chat.
  private func holdBeforeAcceptance(_ send: Send) async {
    switch send.path {
    case .nativeCloud: await card(send)
    case _ where send.path.joins == .atFirstWord: await modelIsAsked(send)
    default: await fulfillment(of: [send.models.preparation.read(1)], timeout: Self.limit)
    }
    XCTAssertEqual(send.accepted, 0, "\(send.path)")
  }

  /// Gives a path that prepares first what it waits for; the others need nothing.
  private func prepare(_ send: Send) async {
    if send.path == .nativeCloud {
      await card(send)
      send.chat.toolPermissions.answer(.conversation)
    } else {
      send.models.preparation.say("Notes.")
      send.models.preparation.end()
    }
  }

  private func card(_ send: Send) async {
    let asked = expectation(description: "\(send.path): asks to send the chat")
    let token = send.chat.toolPermissions.$pending.compactMap(\.self).prefix(1)
      .receive(on: DispatchQueue.main).sink { _ in asked.fulfill() }
    await fulfillment(of: [asked], timeout: Self.limit)
    token.cancel()
  }

  private func modelIsAsked(_ send: Send) async {
    await fulfillment(of: [send.models.reply.read(1)], timeout: Self.limit)
  }

  private func firstWord(_ send: Send) async {
    send.models.reply.say("First")
    if send.path == .filesLocal {
      await fulfillment(of: [send.models.reply.read(2)], timeout: Self.limit)
    } else {
      await wait(send, "the first word") { $0.chat.messages.last?.content == "First" }
    }
  }

  /// What a stopped request may still be told, by a model or search that hasn't noticed.
  private func sayLate(_ send: Send) {
    for script in [send.models.preparation, send.models.reply] {
      script.say("Late")
      script.end()
    }
  }

  private func finish(_ send: Send) async {
    await wait(send, "the end") { $0.chat.activeRequest == nil && !$0.chat.isBusy }
  }

  /// Looks again after each change to the chat, once that change is made.
  private func wait(_ send: Send, _ event: String, until isMet: @escaping (Send) -> Bool) async {
    let met = expectation(description: "\(send.path): \(event)")
    met.assertForOverFulfill = false
    let token = send.chat.objectWillChange.merge(with: send.files.objectWillChange).prepend(())
      .receive(on: DispatchQueue.main).sink { if isMet(send) { met.fulfill() } }
    await fulfillment(of: [met], timeout: Self.limit)
    token.cancel()
  }

  /// A chat with a saved conversation open and another beside it. `isRefused` leaves out what Files and
  /// Messages need to start.
  private func make(_ path: Path, isRefused: Bool = false, summary: String? = nil) async throws -> Send {
    let folder = root.appendingPathComponent(UUID().uuidString)
    let project = folder.appendingPathComponent("Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("Hello".utf8).write(to: project.appendingPathComponent("hello.txt"))

    let models = ScriptedModels(model: isRefused ? nil : try model(for: path, in: folder))
    models.holdsPreparation = path == .importedLocal
    let elsewhere = ScriptedModels(model: nil)
    // The long one, about 80,000 estimated tokens, is past what a cloud request takes.
    let length = path == .summarizingCloud ? 20_000 : 10
    let turns = path == .summarizingCloud ? 6 : 1
    var asked = ChatSession(title: "Asked")
    for turn in 0..<turns {
      asked.append(ChatMessage(role: .user, content: "Earlier \(turn) " + String(repeating: "q", count: length)))
      asked.append(ChatMessage(role: .assistant, content: "Answer \(turn) " + String(repeating: "a", count: length)))
    }
    asked.summary = summary.flatMap { text in
      asked.messages.last.map { ChatSummary(text: text, throughMessageID: $0.id, createdAt: .distantPast) }
    }
    var other = ChatSession(title: "Other")
    for (index, content) in Send.otherHistory.enumerated() {
      other.append(ChatMessage(role: index == 0 ? .user : .assistant, content: content))
    }
    let store = ChatSessionStore(applicationSupportDirectory: folder)
    try store.save([asked, other])

    let files = FileModeCoordinator(picker: SendPathPicker(urls: [project]), journalDirectory: folder.appendingPathComponent("Recovery"))
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    let chat = LocalChatViewModel(
      engine: models,
      selectionEditingSettings: SelectionEditingSettings(defaults: defaults),
      files: files,
      toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: defaults)),
      messagesToolbox: { MessagesTools(database: MessagesDatabase(url: folder.appendingPathComponent("none")), contacts: FixtureContacts(), confirmSend: $0) },
      messagesAccess: {},
      localToolRuntime: { _ in true },
      fileCodex: CodexSubscriptionClient(transport: ScriptedCodex(models: models)),
      cloudProviders: CloudProviderRegistry(openAI: models, anthropic: models, chatGPT: models, gemini: elsewhere, claudeCode: models),
      webSearch: models,
      sessionStore: store,
      nativeWebSearchProviders: [])
    chat.textInterval = .zero
    await chat.refreshInstalledModel()
    chat.selectSession(id: asked.id)
    if path.isFiles { await files.activate(from: .menu) }
    let send = Send(path: path, chat: chat, files: files, models: models, elsewhere: elsewhere, asked: asked, other: other.id,
                    screenshot: path.isScreen ? try screenshot() : nil, isRefused: isRefused)
    sends.append(send)
    return send
  }

  private func model(for path: Path, in folder: URL) throws -> LocalModel {
    let file = folder.appendingPathComponent("model.gguf"), projector = folder.appendingPathComponent("mmproj.gguf")
    try GGUFFixture.header.write(to: file)
    try GGUFFixture.header.write(to: projector)
    switch path {
    case .nativeLocal, .filesLocal, .messagesLocal: return NativeToolRequestTests.flaggedModel
    case .importedLocal: return LocalModel(id: "imported", displayName: "Imported", fileURL: file)
    default:
      return LocalModel(id: "visual", displayName: "Visual", fileURL: file, visionConfiguration: LocalVisionConfiguration(
        projectorURL: projector, serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true")))
    }
  }

  private func screenshot() throws -> ScreenAttachment {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    return try ScreenAttachment(image: NSImage(cgImage: XCTUnwrap(bitmap.cgImage), size: NSSize(width: 64, height: 32)))
  }
}

/// A row of the table: a path a message can take.
private enum Path: CaseIterable {
  case filesLocal, filesCloud, messagesLocal, messagesCloud, nativeLocal, nativeCloud
  case plainCloud, searchingCloud, summarizingCloud
  case screenLocal, screenCloud, plainLocal
  /// A model with no vision, which accepts as soon as it has prepared the question.
  case importedLocal

  /// When the question joins the chat, and the composer's draft goes.
  enum Joining { case atOnce, oncePrepared, atFirstWord }

  var joins: Joining {
    switch self {
    case .filesLocal, .filesCloud, .messagesLocal, .messagesCloud, .plainCloud: .atOnce
    case .nativeCloud, .searchingCloud, .summarizingCloud, .importedLocal: .oncePrepared
    case .nativeLocal, .screenLocal, .screenCloud, .plainLocal: .atFirstWord
    }
  }

  var isFiles: Bool { self == .filesLocal || self == .filesCloud }
  var isMessages: Bool { self == .messagesLocal || self == .messagesCloud }
  var isPlainCloud: Bool { [.plainCloud, .searchingCloud, .summarizingCloud].contains(self) }
  var isScreen: Bool { self == .screenLocal || self == .screenCloud }

  /// The finished reply as the chat shows it.
  func shown(_ reply: String) -> String { (self == .filesLocal ? LocalFileAgent.unchangedNotice : "") + reply }
}

/// One message on its way, with the draft it came from.
@MainActor
private final class Send {
  static let question = "What is new?"
  static let otherHistory = ["Other question", "Other answer"]

  let path: Path
  let chat: LocalChatViewModel
  let files: FileModeCoordinator
  let models: ScriptedModels
  /// Answers a question asked in the other chat.
  let elsewhere: ScriptedModels
  let asked: UUID
  let other: UUID
  let history: [String]
  private let screenshot: ScreenAttachment?
  private let isRefused: Bool

  private(set) var draft = ""
  private(set) var accepted = 0
  var whenAccepted: () -> Void = {}

  init(path: Path, chat: LocalChatViewModel, files: FileModeCoordinator, models: ScriptedModels, elsewhere: ScriptedModels,
       asked: ChatSession, other: UUID, screenshot: ScreenAttachment?, isRefused: Bool) {
    (self.path, self.chat, self.files, self.models, self.elsewhere) = (path, chat, files, models, elsewhere)
    (self.asked, self.other, history) = (asked.id, other, asked.messages.map(\.content))
    (self.screenshot, self.isRefused) = (screenshot, isRefused)
  }

  /// What each chat holds, whichever is open.
  var contents: [String] { contents(of: asked) }
  var otherContents: [String] { contents(of: other) }
  private func contents(of id: UUID) -> [String] {
    chat.sessions.first { $0.id == id }?.messages.map(\.content) ?? ["The chat is gone"]
  }

  func submit(_ question: String = Send.question) {
    draft = question
    let onAccepted: @MainActor () -> Void = { [self] in
      accepted += 1
      draft = ""
      whenAccepted()
    }
    let claude = "claude-sonnet-4-6", local = chat.installedModel
    switch path {
    case .filesLocal, .filesCloud:
      chat.submitFiles(question, mode: path == .filesLocal ? .local : .cloud, cloudProvider: isRefused ? .anthropic : .chatGPT,
                       cloudModelID: "gpt-5.6-luna", onAccepted: onAccepted)
    case .messagesLocal, .messagesCloud:
      chat.submitMessages(question, mode: path == .messagesLocal ? .local : .cloud, cloudProvider: .anthropic,
                          cloudModelID: isRefused ? "" : claude, onAccepted: onAccepted)
    case .nativeLocal, .nativeCloud:
      // It asks before text from messages read on this Mac goes to a company: this path's wait before acceptance.
      if path == .nativeCloud { chat.toolPermissions.store.markMessageText(session: asked) }
      chat.submitNative(question, route: path == .nativeLocal ? .local(local?.id ?? "") : .cloud(.anthropic, modelID: claude),
                        plan: chat.nativeToolPlan(for: ComposerCommands(question)), onAccepted: onAccepted)
    case .plainCloud, .searchingCloud, .summarizingCloud:
      chat.submitCloud(question, provider: .anthropic, modelID: claude, searchEnabled: path == .searchingCloud, onAccepted: onAccepted)
    case .screenLocal, .screenCloud:
      let model = path == .screenLocal ? local?.screenModel
        : CloudModel(id: "gpt-4o-mini", displayName: "Cloud", provider: .openAI).screenModel
      guard let model else { return XCTFail("No model for \(path)") }
      chat.submitScreen(question, attachment: screenshot, decision: .vision(model), selectedMode: path == .screenLocal ? .local : .cloud,
                        cloudUploadAllowed: { true }, onAccepted: onAccepted)
    case .plainLocal, .importedLocal:
      chat.submit(question, onAccepted: onAccepted)
    }
  }
}

private enum SendPathError: LocalizedError {
  case broken
  var errorDescription: String? { "It broke." }
}

private struct SendPathPicker: WorkspacePicking {
  let urls: [URL]
  func pick() async -> [URL]? { urls }
}

/// Words a test hands over one at a time. The reader waits for each and ignores cancellation, as work
/// that hasn't noticed Stop does, so a word can come late. Each read says the word before it was used.
private final class Script: @unchecked Sendable {
  private enum Piece { case word(String), end, failure(any Error) }
  private let lock = NSLock()
  private var pieces: [Piece] = []
  private var reader: CheckedContinuation<Piece, Never>?
  private var isOver = false
  private var readCount = 0
  private var watchers: [(count: Int, expectation: XCTestExpectation)] = []

  var reads: Int { lock.withLock { readCount } }

  /// Fulfilled once the script has been read from `count` times.
  func read(_ count: Int) -> XCTestExpectation {
    let expectation = XCTestExpectation(description: "Read \(count) times")
    lock.withLock {
      if readCount >= count { expectation.fulfill() } else { watchers.append((count, expectation)) }
    }
    return expectation
  }

  func say(_ word: String) { add(.word(word)) }
  func end() { add(.end) }
  func fail(_ error: any Error) { add(.failure(error)) }

  private func add(_ piece: Piece) {
    lock.withLock {
      guard !isOver else { return }
      if case .word = piece {} else { isOver = true }
      if let reader {
        self.reader = nil
        reader.resume(returning: piece)
      } else {
        pieces.append(piece)
      }
    }
  }

  /// The next word, or nil at the end.
  func next() async throws -> String? {
    let piece = await withCheckedContinuation { continuation in
      lock.withLock {
        readCount += 1
        for watcher in watchers where watcher.count == readCount { watcher.expectation.fulfill() }
        if !pieces.isEmpty {
          continuation.resume(returning: pieces.removeFirst())
        } else if isOver {
          continuation.resume(returning: .end)
        } else {
          reader = continuation
        }
      }
    }
    switch piece {
    case .word(let word): return word
    case .end: return nil
    case .failure(let error): throw error
    }
  }

  func stream<Element: Sendable>(ending: Element? = nil,
                                 _ element: @escaping @Sendable (String) -> Element) -> AsyncThrowingStream<Element, Error> {
    let hasEnded = OSAllocatedUnfairLock(initialState: false)
    return AsyncThrowingStream {
      guard !hasEnded.withLock({ $0 }) else { return nil }
      if let word = try await self.next() { return element(word) }
      hasEnded.withLock { $0 = true }
      return ending
    }
  }
}

/// Every model and search a send can reach, in one: `preparation` is the search, the summary or the
/// imported model's reading of the question, and `reply` is the answer.
private final class ScriptedModels: ScriptedLocalEngine, LocalToolInference, ChatProvider, ToolCallingChatProvider,
                                    WebSearchProvider, @unchecked Sendable {
  let preparation = Script()
  /// Changed only between requests.
  var reply = Script()
  /// Set before anything is sent.
  var holdsPreparation = false
  private let model: LocalModel?
  private let sent = OSAllocatedUnfairLock<[ChatRequest]>(initialState: [])
  /// What went to the cloud.
  var requests: [ChatRequest] { sent.withLock { $0 } }

  init(model: LocalModel?) { self.model = model }

  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { model }
  func installedModels() async -> [LocalModel] { model.map { [$0] } ?? [] }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw SendPathError.broken
  }
  func unload() async {}

  func prepare(_ request: LocalModelRequest) async throws -> PreparedConversation {
    if holdsPreparation { _ = try await preparation.next() }
    return try ChatContextPreparer.prepare(request.messages,
      budget: ContextBudget(contextWindow: 8_192, outputTokens: request.maximumTokenCount, overheadTokens: 256),
      countTokens: { $0.reduce(0) { $0 + $1.content.utf8.count + 32 } })
  }
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> { reply.stream { $0 } }

  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    var text = ""
    while let word = try await reply.next() { text += word }
    return AgentInferenceMessage(role: "assistant", content: text)
  }
  func streamTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                   requiredTool: String?, temperature: Double) -> AsyncThrowingStream<LocalToolStreamEvent, Error> {
    reply.stream(ending: .message(AgentInferenceMessage(role: "assistant", content: "Done"))) { .text($0) }
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    sent.withLock { $0.append(request) }
    let isSummary = request.messages.last?.content.hasPrefix(ChatCompactor.instruction) == true
    return (isSummary ? preparation : reply).stream(ending: .completed) { .token($0) }
  }
  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> { stream(request) }

  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] {
    let snippet = try await preparation.next() ?? ""
    return [WebSearchResult(source: WebSearchSource(title: "News", url: URL(string: "https://example.com/news")!), snippets: [snippet])]
  }
}

/// ChatGPT's file tasks, which go through Codex's own protocol.
private struct ScriptedCodex: CodexRPCTransport {
  let models: ScriptedModels

  func request(_ method: String, params: CodexValue) async throws -> CodexValue {
    switch method {
    case "account/read": .object(["account": .object(["type": .string("chatgpt"), "planType": .string("plus")])])
    case "thread/start": .object(["thread": .object(["id": .string("thread")])])
    case "turn/start": .object(["turn": .object(["id": .string("turn")])])
    default: .object([:])
    }
  }
  func prepareFileMode() async throws {}
  func setFileHandler(threadID: String, handler: CodexServerRequestHandler?) async throws {}
  func notifications() async throws -> CodexNotificationSubscription {
    let done = CodexNotification(method: "turn/completed", params: .object(["threadId": .string("thread"),
      "turn": .object(["id": .string("turn"), "status": .string("completed")])]))
    return CodexNotificationSubscription(stream: models.reply.stream(ending: done) { word in
      CodexNotification(method: "item/agentMessage/delta", params: .object(["threadId": .string("thread"), "turnId": .string("turn"),
        "itemId": .string("item"), "delta": .string(word)]))
    }) {}
  }
}
