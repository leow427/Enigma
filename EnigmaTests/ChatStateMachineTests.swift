import Combine
import XCTest
@testable import Enigma

// The chat core's states with no single value of their own (docs/superpowers/plans/2026-12-26-implicit-state-machines):
// a turn that may have sent something, a question asked again, and the line above a reply.

extension NativeToolRequestTests {
  private static var sendCall: String { #"{"recipient":"\#(MessagesFixture.aliceChat)","text":"On my way"}"# }

  // MARK: Quitting before the reply begins

  /// The question is in its chat when Enigma opens again, on this Mac's model and a cloud one, in a new
  /// chat and an old one. A temporary chat's isn't written.
  func testAQuestionWhoseReplyHasNotBegunIsSavedByQuitting() async throws {
    for (name, isTemporary, hasChat) in [("new", false, false), ("old", false, true), ("temporary", true, false)] {
      let folder = root.appendingPathComponent(name)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let store = ChatSessionStore(applicationSupportDirectory: folder)
      let chat = makeChat(cloud: ScriptedSearchProvider(runs: (hasChat ? [[.token("Hello.")]] : []) + [[.hang]]), sessionStore: store)
      if isTemporary { chat.startTemporaryChat(context: nil) }
      if hasChat { try await send("Hi", to: chat, route: Self.cloudRoute) }
      chat.submitNative("When is high tide?", route: Self.cloudRoute, plan: plan("When is high tide?", chat: chat))
      XCTAssertNotNil(chat.pendingUserMessage, name)
      chat.saveBeforeQuit()
      XCTAssertEqual(store.load().map { $0.messages.map(\.content) },
                     isTemporary ? [] : [(hasChat ? ["Hi", "Hello."] : []) + ["When is high tide?"]], name)
      await chat.stopStreaming()?.value
    }
  }

  // MARK: A turn that may have sent an iMessage (F7-17)

  private enum Send: CaseIterable { case refused, failed, sent, stoppedBefore, stoppedDuring }

  /// Only a send that may have gone out keeps the edited turn; after any other the chat comes back.
  func testOnlyASendThatMayHaveGoneOutKeepsTheTurn() async throws {
    for route in [Self.localRoute, Self.cloudRoute] {
      for send in Send.allCases {
        let name = "\(route.mode), \(send)"
        let folder = root.appendingPathComponent("\(route.mode)-\(send)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ChatSessionStore(applicationSupportDirectory: folder)
        let runner = RecordingRunner(), gate = AsyncStream<Void>.makeStream()
        switch send {
        case .refused: runner.result = ProcessOutput(status: 1, output: "", error: "Not authorized to send Apple events to Messages. (-1743)")
        case .failed: runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Service unavailable. (-1)")
        case .stoppedDuring: runner.whileSending = { for await _ in gate.stream { break } }
        case .sent, .stoppedBefore: break
        }
        let chat = makeChat(
          inference: NativeScriptedInference(steps: [.text("Hello."), .text("Two."), .call("send_message", Self.sendCall), .text("")]),
          cloud: NativeToolProvider(steps: [[.token("Hello.")], [.token("Two.")], [.call("send_message", Self.sendCall)]]),
          messagesDatabase: MessagesDatabase(url: try MessagesFixture(directory: folder).url), sessionStore: store, sendRunner: runner)
        await chat.refreshInstalledModel()
        try await self.send("Hi", to: chat, route: route)
        try await self.send("Second", to: chat, route: route)
        let question = try XCTUnwrap(chat.messages.first)
        chat.resend(fromUserMessage: question.id, text: "Tell Alice I'm on my way", send: { prompt, _ in
          chat.submitNative(prompt, route: route, plan: self.plan(prompt, chat: chat))
        })
        try await waitUntil { chat.appleMessages.pendingSend != nil }
        if send == .stoppedBefore {
          await chat.stopStreaming()?.value
        } else {
          chat.appleMessages.answer(true)
        }
        if send == .stoppedDuring {
          try await waitUntil { runner.invocations.count == 1 }
          let task = chat.stopStreaming()
          XCTAssertEqual(chat.messages.first?.content, "Tell Alice I'm on my way", "\(name): at once")
          gate.continuation.finish()
          await task?.value
        }
        try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
        let isKept = send == .sent || send == .stoppedDuring
        XCTAssertEqual(runner.invocations.count, send == .stoppedBefore ? 0 : 1, name)
        XCTAssertEqual(chat.messages.map(\.content),
                       isKept ? ["Tell Alice I'm on my way", ""] : ["Hi", "Hello.", "Second", "Two."], name)
        XCTAssertEqual(chat.messages.first?.turnKind, isKept ? .messages : .chat, name)
        XCTAssertEqual(chat.messageEdit?.text, isKept ? nil : "Tell Alice I'm on my way", name)
        chat.saveBeforeQuit()
        XCTAssertEqual(store.load().first?.messages.map(\.content), chat.messages.map(\.content), "\(name): and on disk")
      }
    }
  }

  /// The turn is kept from the moment Messages has the text, so a crash after that still shows it.
  func testASentTurnIsSavedAsSoonAsItMayHaveGoneOut() async throws {
    let database = MessagesDatabase(url: try MessagesFixture(directory: root).url)
    let provider = ScriptedSearchProvider(runs: [[.token("Hello.")], [.call("send_message", Self.sendCall), .hang]])
    let chat = makeChat(cloud: provider, messagesDatabase: database, sendRunner: RecordingRunner())
    try await send("Hi", to: chat, route: Self.cloudRoute)
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), text: "Tell Alice I'm on my way", send: { prompt, _ in
      chat.submitNative(prompt, route: Self.cloudRoute, plan: self.plan(prompt, chat: chat))
    })
    try await waitUntil { chat.appleMessages.pendingSend != nil }
    chat.appleMessages.answer(true)
    try await waitUntil { provider.delivered.map(\.name) == ["send_message"] }
    XCTAssertNotNil(chat.activeRequest, "The reply is still being written")
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(ChatSessionStore(applicationSupportDirectory: root).load().first?.messages.first?.content, "Tell Alice I'm on my way")
    await chat.stopStreaming()?.value
  }

  /// A plain question whose send failed did nothing, so it can still be edited and asked again.
  func testAPlainQuestionWhoseSendFailedCanStillBeEdited() async throws {
    for route in [Self.localRoute, Self.cloudRoute] {
      for error in ["Not authorized to send Apple events to Messages. (-1743)", "execution error: Service unavailable. (-1)"] {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let runner = RecordingRunner()
        runner.result = ProcessOutput(status: 1, output: "", error: error)
        let chat = makeChat(
          inference: NativeScriptedInference(steps: [.call("send_message", Self.sendCall), .text("It didn't go.")]),
          cloud: NativeToolProvider(steps: [[.call("send_message", Self.sendCall), .token("It didn't go.")]]),
          messagesDatabase: MessagesDatabase(url: try MessagesFixture(directory: folder).url), sendRunner: runner)
        await chat.refreshInstalledModel()
        let token = chat.appleMessages.$pendingSend.compactMap { $0 }.sink { _ in
          Task { @MainActor in chat.appleMessages.answer(true) }
        }
        try await send("Tell Alice I'm on my way", to: chat, route: route)
        token.cancel()
        XCTAssertEqual(runner.invocations.count, 1)
        XCTAssertEqual(chat.messages.first?.turnKind, .chat, "\(route.mode), \(error)")
      }
    }
  }

  /// A request that ends while a send still runs may have sent it.
  func testARequestThatFailsWhileASendRunsKeepsTheTurn() async throws {
    let runner = RecordingRunner(), gate = AsyncStream<Void>.makeStream()
    runner.whileSending = { for await _ in gate.stream { break } }
    let chat = makeChat(cloud: FailsWhileSending(call: Self.sendCall, isSending: { !runner.invocations.isEmpty }),
                        messagesDatabase: MessagesDatabase(url: try MessagesFixture(directory: root).url), sendRunner: runner)
    try await send("Hi", to: chat, route: Self.cloudRoute)
    let token = chat.appleMessages.$pendingSend.compactMap { $0 }.sink { _ in
      Task { @MainActor in chat.appleMessages.answer(true) }
    }
    defer { token.cancel() }
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), text: "Tell Alice I'm on my way", send: { prompt, _ in
      chat.submitNative(prompt, route: Self.cloudRoute, plan: self.plan(prompt, chat: chat))
    })
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertNotNil(chat.failure)
    XCTAssertEqual(chat.messages.map(\.content), ["Tell Alice I'm on my way", ""])
    XCTAssertEqual(chat.messages.first?.turnKind, .messages)
    gate.continuation.finish()
    try await waitUntil { chat.messages.last?.messageReceipts?.map(\.outcome) == [.handedOver] }
  }

  // MARK: What a dropped turn leaves on disk (F1-05, F1-18)

  /// Stop after a file was saved and before a word: the new turn, saying what was saved, is what a relaunch shows.
  func testStoppingAfterASavedFileKeepsTheNewTurnAndNamesTheFile() async throws {
    let folders = try SaveTestFolders(self)
    let (tool, arguments) = SaveTestChat.save("calc.py")
    let chat = await SaveTestChat(folders, self, steps: [.text("Old answer."), .call(tool, arguments), .hang])
    try await chat.ask("Old question")
    chat.model.resend(fromUserMessage: try XCTUnwrap(chat.model.messages.first).id, text: "New question") { prompt, _ in chat.start(prompt) }
    try await chat.wait(for: "the saved file") { chat.model.messages.last?.saveCards?.isEmpty == false }
    await chat.model.stopStreaming()?.value
    chat.model.saveBeforeQuit()
    XCTAssertEqual(ChatSessionStore(applicationSupportDirectory: folders.support).load().first?.messages.map(\.content),
                   ["New question", "Saved calc.py in Documents › Enigma."])
  }

  /// A failure names the file too, and so does a card that lands once its request has ended.
  func testAFileSavedByAReplyThatFailedOrHasEndedIsNamed() async throws {
    let folders = try SaveTestFolders(self)
    let (tool, arguments) = SaveTestChat.save("calc.py")
    let failed = await SaveTestChat(folders, self, steps: [.call(tool, arguments), .fail])
    try await failed.ask()
    XCTAssertNotNil(failed.model.failure)
    let card = try XCTUnwrap(failed.model.messages.last?.saveCards?.first)
    XCTAssertEqual(failed.model.messages.last?.content, "Saved calc.py in Documents › Enigma.")

    let stopped = await SaveTestChat(folders, self, steps: [.call("no_such_tool", "{}"), .hang])
    stopped.start("Save that as a file")
    try await stopped.wait(for: "the reply") { stopped.model.messages.count == 2 }
    await stopped.model.stopStreaming()?.value
    let reply = try XCTUnwrap(stopped.model.messages.last)
    XCTAssertEqual(reply.content, "")
    stopped.model.showSaveCard(card, on: reply.id)
    XCTAssertEqual(stopped.model.messages.last?.content, "Saved calc.py in Documents › Enigma.")
  }

  // MARK: Asking again (X1-01)

  private func askAgain(_ chat: ChatViewModel, route: Route) async throws -> Bool {
    var searches = false
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), send: { prompt, asked in
      searches = asked
      chat.submitNative(prompt, route: route, plan: self.plan((asked ? "/search " : "") + prompt, chat: chat))
    })
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    return searches
  }

  /// A reply that was stopped, or whose search failed, doesn't show that the model chose not to search.
  func testAReplyThatNeverFinishedOrWhoseSearchFailedKeepsSearchOnOffer() async throws {
    // Stopped while it was thinking.
    var provider = ScriptedSearchProvider(runs: [[.hang], [.token("Today's news.")]])
    var chat = makeChat(cloud: provider)
    chat.submitNative("What's new?", route: Self.cloudRoute, plan: plan("What's new?", chat: chat))
    try await waitUntil { provider.runs.count == 1 }
    await chat.stopStreaming()?.value
    XCTAssertEqual(chat.messages.count, 2)
    var searches = try await askAgain(chat, route: Self.cloudRoute)
    XCTAssertFalse(searches, "On offer, not asked for")
    XCTAssertEqual(provider.runs.map { $0.toolNames.contains("web_search") }, [true, true])

    // Its search found nothing, and the reply said so.
    provider = ScriptedSearchProvider(runs: [[.activity(.phase(.searching)), .call("web_search", #"{"query":"news"}"#), .token("I couldn't search.")],
                                             [.token("Today's news.")]])
    chat = makeChat(cloud: provider, search: NativeSearchProvider(results: []))
    try await send("What's new?", to: chat, route: Self.cloudRoute)
    XCTAssertEqual(chat.messages.last?.content, "I couldn't search.")
    _ = try await askAgain(chat, route: Self.cloudRoute)
    XCTAssertEqual(provider.runs.map { $0.toolNames.contains("web_search") }, [true, true])

    // The search went out and brought no sources back: it did search.
    provider = ScriptedSearchProvider(runs: [[.activity(.sent(SentSearch(text: "news", service: .searchSites))), .token("Nothing found.")],
                                             [.token("Today's news.")]])
    chat = makeChat(cloud: provider)
    try await send("What's new?", to: chat, route: Self.cloudRoute)
    searches = try await askAgain(chat, route: Self.cloudRoute)
    XCTAssertTrue(searches)
  }

  /// A typed /search isn't in the message's text, so it is remembered until the message is answered.
  func testATypedSearchThatFailedIsAskedForAgain() async throws {
    let provider = ScriptedSearchProvider(runs: [[.fail(.requestFailed(statusCode: 503, message: "overloaded"))], [.token("Blue.")], [.token("Still blue.")]])
    let chat = makeChat(cloud: provider, automaticSearch: false)
    chat.submitNative("Why is the sky blue?", route: Self.cloudRoute, plan: plan("/search Why is the sky blue?", chat: chat))
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertNotNil(chat.failure)
    var searches = try await askAgain(chat, route: Self.cloudRoute)
    XCTAssertTrue(searches)
    XCTAssertEqual(provider.runs.last?.requiredTool, "web_search")
    // Answered without a search after all, it adds none.
    searches = try await askAgain(chat, route: Self.cloudRoute)
    XCTAssertFalse(searches)
    XCTAssertEqual(provider.runs.last?.toolNames.contains("web_search"), false)
  }

  /// The warmer temperature is for another answer, and a stopped reply was none.
  func testOnlyAFinishedReplyIsAskedForDifferentWords() async throws {
    let inference = NativeScriptedInference(steps: [.call("web_search", #"{"query":"news"}"#), .hang, .text("One."), .text("Two.")])
    let chat = makeChat(inference: inference)
    await chat.refreshInstalledModel()
    chat.submitNative("What's new?", route: Self.localRoute, plan: plan("What's new?", chat: chat))
    try await waitUntil { inference.temperatures.withLock { $0.count } == 2 }
    await chat.stopStreaming()?.value
    XCTAssertEqual(chat.messages.count, 2)
    _ = try await askAgain(chat, route: Self.localRoute)
    XCTAssertEqual(chat.messages.last?.content, "One.")
    XCTAssertEqual(inference.temperatures.withLock { $0.last }, 0)
    _ = try await askAgain(chat, route: Self.localRoute)
    XCTAssertEqual(inference.temperatures.withLock { $0.last }, 0.7)
  }

  /// A model without tools is told whether to search, so a question no reply finished decides again, as
  /// an edit does: by its text, unless its search chip was dismissed.
  func testWithoutToolsAnUnansweredQuestionDecidesAboutSearchAgain() async throws {
    let news = "What's the latest news today?"
    for (question, isNative, isAutomatic, expected) in [(news, true, true, 1), ("Why is the sky blue?", true, true, 0),
                                                        (news, true, false, 0), (news, false, true, 0)] {
      let name = "\(question), native \(isNative), automatic \(isAutomatic)"
      let failure = CloudProviderError.requestFailed(statusCode: 503, message: "overloaded")
      let search = NativeSearchProvider(results: Self.searchResults)
      let chat = makeChat(model: Self.unflaggedModel, cloud: isNative ? ScriptedSearchProvider(runs: [[.fail(failure)]]) : FailingProvider(error: failure),
                          search: search, automaticSearch: isAutomatic)
      await chat.refreshInstalledModel()
      if isNative {
        chat.submitNative(question, route: Self.cloudRoute, plan: plan(question, chat: chat))
      } else {
        chat.submitCloud(question, provider: .anthropic, modelID: "claude-sonnet-4-6", searchEnabled: false)
      }
      try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
      XCTAssertNotNil(chat.failure, name)
      chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), send: { prompt, searches in
        chat.submit(prompt, searchEnabled: searches)
      })
      try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
      XCTAssertEqual(chat.messages.last?.content, "Normal chat", name)
      XCTAssertEqual(search.queries.values.count, expected, name)
    }
  }

  // MARK: The line above a reply (F1-19, X1-02, X1-03, X3-07)

  /// Moves Anthropic's saved choice as a daily refresh does, in the test host's own settings.
  private func moveModel() -> (store: CloudPreferencesStore, route: Route, line: String) {
    let store = CloudPreferencesStore()
    store.setPreferredModel("claude-opus-9", for: .anthropic)
    store.setPreferredModel("claude-opus-4-8", for: .anthropic)
    store.followNewest(for: .anthropic, in: [CloudModel(id: "claude-opus-9", displayName: "Claude Opus 9", provider: .anthropic)])
    addTeardownBlock { store.setPreferredModel("", for: .anthropic) }
    return (store, Self.cloudRoute.using("claude-opus-9"), "Now using Claude Opus 9, the newest version of claude-opus-4-8.")
  }

  /// The line says which model answers, not that another one was tried, so being offline still means nothing left.
  func testALineAboutTheModelDoesNotSayTheMessageMayHaveLeft() async throws {
    let (_, route, line) = moveModel()
    let chat = makeChat(cloud: ScriptedSearchProvider(runs: [[.fail(.offline)]]))
    try await send("Hi", to: chat, route: route)
    XCTAssertEqual(chat.messages.last?.activity?.notice, line)
    XCTAssertEqual(chat.failure?.sentence, "Couldn't reach Anthropic.")
    XCTAssertEqual(chat.failure?.place?.text, "Your message didn't leave this Mac.")
  }

  /// Only a reply says that the model changed: `/compact` has none, and one put back is gone.
  func testTheModelsMoveIsSaidByTheFirstReplyThatStays() async throws {
    let provider = ScriptedSearchProvider(runs: [[.token("Hello.")], [.fail(.offline)], [.token("Again.")], [.token("Once more.")]])
    let chat = makeChat(cloud: provider)
    try await send("Hi", to: chat, route: Self.cloudRoute)
    let (store, route, line) = moveModel()
    await chat.compactNow(route: route)
    XCTAssertNotNil(chat.selectedSession?.summary)
    XCTAssertEqual(store.modelMove(for: .anthropic)?.isAnnounced, false, "/compact has no reply to say it")
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), send: { prompt, _ in
      chat.submitNative(prompt, route: route, plan: self.plan(prompt, chat: chat))
    })
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertEqual(chat.messages.last?.content, "Hello.", "It failed, so the old reply is back")
    XCTAssertEqual(store.modelMove(for: .anthropic)?.isAnnounced, false, "The reply that said it is gone")
    try await send("Second", to: chat, route: route)
    XCTAssertEqual(chat.messages.last?.activity?.notice, line)
    try await send("Third", to: chat, route: route)
    XCTAssertNil(chat.messages.last?.activity?.notice, "Said once")
  }

  func testARestartedReplyKeepsItsLine() async throws {
    let (_, route, line) = moveModel()
    let provider = ScriptedSearchProvider(runs: [[.token("Let me look."), .call("get_messages", Self.aliceRead)], [.token("Done.")]])
    let chat = makeChat(cloud: provider, messagesDatabase: MessagesDatabase(url: try MessagesFixture(directory: root).url),
                        nativeWebSearchProviders: [.anthropic])
    try await send("What did Alice say?", to: chat, route: route, answers: [.conversation, .conversation])
    XCTAssertEqual(provider.runs.count, 2)
    XCTAssertEqual(chat.messages.last?.content, "Done.")
    XCTAssertEqual(chat.messages.last?.activity?.notice, line)
  }

  /// A send that waits for Full Disk Access starts nothing, so its line goes with it.
  func testALineNeverOutlivesASendThatStartsNothing() async throws {
    let provider = ScriptedSearchProvider(runs: [[.token("Hello.")]])
    let chat = makeChat(cloud: provider, hasFullDiskAccess: false)
    await chat.refreshInstalledModel()
    chat.submitNative("Who texted?", route: Self.localRoute, plan: plan("/messages Who texted?", chat: chat),
                      notice: "Free models are out until 9:00. Answered on this Mac.")
    XCTAssertNil(chat.activeRequest)
    try await send("Hi", to: chat, route: Self.cloudRoute)
    XCTAssertEqual(chat.messages.last?.content, "Hello.")
    XCTAssertNil(chat.messages.last?.activity?.notice, "The cloud answered")
  }

  // MARK: Auto's last decision (F1-20) and file work (X1-06)

  /// Auto's decision named the model it would run on, so it goes with that model.
  func testAutosDecisionGoesWhenTheModelChanges() async throws {
    let other = LocalModel(id: "gemma-2", displayName: "Gemma 2", fileURL: Self.flaggedModel.fileURL, catalogDescriptor: Self.flaggedDescriptor)
    let chat = makeChat(otherModels: [other], inference: NativeScriptedInference(steps: [.text("Hello.")]))
    await chat.refreshInstalledModel()
    chat.submitAuto("Hi", cloud: nil)
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertEqual(chat.autoRouteDecision?.route?.modelID, "gemma")
    await chat.refreshInstalledModel()
    XCTAssertNotNil(chat.autoRouteDecision, "Nothing changed")
    chat.selectModel(id: other.id)
    try await waitUntil { chat.installedModel?.id == other.id && !chat.isBusy }
    XCTAssertNil(chat.autoRouteDecision)
  }

  /// The same for a limit: installing the model it asked for ends it.
  func testAutosLimitGoesWhenAModelIsInstalled() async throws {
    let chat = makeChat()
    chat.submitAuto("Hi", cloud: nil)
    XCTAssertEqual(chat.autoRouteDecision?.limitation, .noLocalModel)
    await chat.refreshInstalledModel()
    XCTAssertNil(chat.autoRouteDecision)
  }

  /// "No model" comes from what can run now, whatever Auto last chose.
  func testAutosLastRouteCountsOnlyWhileItCanRun() {
    func shown(_ decision: ChatMode, local: Bool, cloud: Bool) -> ComposerRouteIndicator? {
      ComposerRouteIndicator.make(mode: .auto, requestMode: nil, autoDecisionMode: decision, hasLocalModel: local, hasAutoCloud: cloud)
    }
    XCTAssertEqual(shown(.cloud, local: true, cloud: true), .cloud)
    XCTAssertEqual(shown(.local, local: false, cloud: true), .cloud)
    XCTAssertEqual(shown(.cloud, local: true, cloud: false), .local)
    XCTAssertNil(shown(.cloud, local: false, cloud: false))
    var context = ChatRouteStatus.Context(mode: .auto)
    for route in [Self.localRoute, Self.cloudRoute] {
      context.autoDecision = AutoRouter.Decision(route: route, reason: .cloudUnavailable, limitation: nil)
      XCTAssertEqual(ChatRouteStatus.make(context)?.kind, .missing, "\(route.mode)")
    }
  }

  /// An Undo holds the chat, but there is no reply to stop.
  func testFileWorkWithoutAReplyIsNotCalledAReply() async throws {
    let folders = try SaveTestFolders(self)
    let (tool, arguments) = SaveTestChat.save("calc.py")
    let chat = await SaveTestChat(folders, self, steps: [.call(tool, arguments), .text("Done.")])
    try await chat.ask("Write calc.py")
    let change = try XCTUnwrap(folders.files.changes.first)
    var words: [String?] = [], losses: [String?] = []
    let token = folders.files.$activity.map(\.isWorking).filter { $0 }.receive(on: ImmediateScheduler.shared).sink { [model = chat.model] _ in
      // After the change is made, and before the work ends: it is waiting for the disk.
      Task { @MainActor in
        guard folders.files.isWorking else { return }
        words.append(model.chatSwitchBlock)
        losses.append(ChatReturnState.unfinishedWork(chat: model, screen: nil).losses)
      }
    }
    await folders.files.undo(change)
    token.cancel()
    XCTAssertEqual(words, ["You can switch chats once Enigma is done"])
    XCTAssertEqual(losses, ["The change being made to your files may stop partway."], "A restart still asks")
    XCTAssertNil(ChatReturnState.unfinishedWork(chat: chat.model, screen: nil).losses)
  }
}

/// Fails its second reply as soon as the send it asked for is under way.
private final class FailsWhileSending: ChatProvider, ToolCallingChatProvider, @unchecked Sendable {
  let call: String
  let isSending: @Sendable () -> Bool
  private let runs = LockedBox(0)
  init(call: String, isSending: @escaping @Sendable () -> Bool) { (self.call, self.isSending) = (call, isSending) }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { AsyncThrowingStream { $0.finish() } }

  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    let isFirst = runs.update { $0 += 1; return $0 == 1 }
    return AsyncThrowingStream { [call, isSending] continuation in
      guard !isFirst else {
        continuation.yield(.token("Hello."))
        return continuation.finish()
      }
      // Not tied to the stream, as a tool run by ChatGPT's server isn't.
      Task { _ = await toolbox.execute(name: "send_message", jsonArguments: call) }
      Task {
        while !isSending() { try? await Task.sleep(for: .milliseconds(5)) }
        continuation.finish(throwing: CloudProviderError.connectionLost)
      }
    }
  }
}

/// A cloud model that never answers.
private struct FailingProvider: ChatProvider, ToolCallingChatProvider {
  let error: CloudProviderError
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { AsyncThrowingStream { $0.finish(throwing: error) } }
  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> { stream(request) }
}
