import AppKit
import XCTest
@testable import Enigma

// What the state machine audit (docs/superpowers/plans/2026-12-26-implicit-state-machines) promises
// to fix, as a person would see it. Each test failed before its fix. The names are the audit's IDs.

extension NativeToolRequestTests {
  /// F7-17: macOS refuses Automation, so nothing is sent, and the messages an edit hid come back.
  func testAcceptance_F7_17_ARefusedSendPutsTheOldMessagesBack() async throws {
    let runner = RecordingRunner()
    runner.result = ProcessOutput(status: 1, output: "", error: "execution error: Not authorized to send Apple events to Messages. (-1743)")
    let call = #"{"recipient":"\#(MessagesFixture.aliceChat)","text":"On my way"}"#
    let inference = NativeScriptedInference(steps: [.text("Hello."), .text("Two."), .call("send_message", call)])
    let chat = makeChat(inference: inference, messagesDatabase: MessagesDatabase(url: try MessagesFixture(directory: root).url),
                        sendRunner: runner)
    await chat.refreshInstalledModel()
    let token = chat.appleMessages.$pendingSend.compactMap { $0 }.sink { _ in
      Task { @MainActor in chat.appleMessages.answer(true) }
    }
    defer { token.cancel() }
    try await send("Hi", to: chat)
    try await send("Second", to: chat)
    let before = chat.messages
    chat.resend(fromUserMessage: try XCTUnwrap(before.first?.id), text: "Tell Alice I'm on my way", send: { prompt, _ in
      chat.submitNative(prompt, route: Self.localRoute, plan: self.plan(prompt, chat: chat))
    })
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertEqual(runner.invocations.count, 1, "Enigma tried to send it")
    XCTAssertEqual(chat.messages.map(\.content), ["Hi", "Hello.", "Second", "Two."], "Nothing was sent, so nothing is lost")
    XCTAssertEqual(chat.messages.first?.turnKind, before.first?.turnKind, "and the question can still be edited")
  }

  /// X1-01: a cloud question that failed is sent again as it was, with web search still on offer.
  func testAcceptance_X1_01_TryAgainAfterAFailureStillOffersSearch() async throws {
    let provider = ScriptedSearchProvider(runs: [[.fail(.requestFailed(statusCode: 503, message: "overloaded"))], [.token("Today's news.")]])
    let chat = makeChat(cloud: provider)
    try await send("What's the latest news today?", to: chat, route: Self.cloudRoute)
    XCTAssertNotNil(chat.failure)
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), send: { prompt, _ in
      chat.submitNative(prompt, route: Self.cloudRoute, plan: self.plan(prompt, chat: chat))
    })
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertEqual(chat.messages.last?.content, "Today's news.")
    XCTAssertEqual(provider.runs.map { $0.toolNames.contains("web_search") }, [true, true])
  }

  /// X2-01: words typed in a sent message's editor keep the chat, however long Enigma was hidden.
  func testAcceptance_X2_01_AnOpenMessageEditorIsUnsentWork() async throws {
    let chat = makeChat(inference: NativeScriptedInference(steps: [.text("Hello.")]))
    await chat.refreshInstalledModel()
    try await send("Hi", to: chat)
    let now = Date.now.addingTimeInterval(3_600)
    let hidden = now.addingTimeInterval(-1_800)
    XCTAssertTrue(ChatReturnPolicy.startsNewChat(hiddenAt: hidden, now: now, chat: ChatReturnState(chat: chat, screen: nil)))
    let question = try XCTUnwrap(chat.messages.first)
    chat.edit(question.id, text: question.content)
    XCTAssertFalse(ChatReturnPolicy.startsNewChat(hiddenAt: hidden, now: now, chat: ChatReturnState(chat: chat, screen: nil)))
    XCTAssertTrue(ChatReturnState.unfinishedWork(chat: chat, screen: nil).hasUnsentMessage, "and a restart asks first")
  }
}

@MainActor
final class StateMachineAcceptanceTests: XCTestCase {
  private func saved(_ folders: SaveTestFolders, _ chat: SaveTestChat) async -> [ChatSession] {
    chat.model.saveBeforeQuit()
    await chat.model.sessionWriter.waitForPendingWrites()
    return ChatSessionStore(applicationSupportDirectory: folders.support).load()
  }

  private var savesAFile: NativeScriptedInference.Step { .call(SaveTestChat.save("calc.py").0, SaveTestChat.save("calc.py").1) }

  /// F1-05: an edited question whose reply saved a file and then failed is what a relaunch shows.
  func testAcceptance_F1_05_AnEditWhoseReplySavedAFileSurvivesAQuit() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [.text("Old answer."), savesAFile, .fail])
    try await chat.ask("Old question")
    chat.model.resend(fromUserMessage: try XCTUnwrap(chat.model.messages.first).id, text: "New question") { prompt, _ in chat.start(prompt) }
    try await chat.finish()
    XCTAssertEqual(chat.model.messages.first?.content, "New question")
    let onDisk = await saved(folders, chat).first?.messages.first?.content
    XCTAssertEqual(onDisk, "New question", "The saved chat matches the window")
  }

  /// F1-18: a reply that only saved a file, then failed, doesn't come back blank.
  func testAcceptance_F1_18_AReplyThatOnlySavedAFileIsNotBlankAfterARelaunch() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [savesAFile, .fail])
    try await chat.ask("Write calc.py")
    let reply = await saved(folders, chat).first?.messages.last
    XCTAssertEqual(reply?.role, .assistant)
    XCTAssertFalse((reply?.content ?? "").isEmpty && (reply?.saveCards ?? []).isEmpty, "The saved reply says something")
  }

  /// F7-11: Undo above the composer or in Settings reaches the reply's card.
  func testAcceptance_F7_11_UndoElsewhereUpdatesTheCard() async throws {
    let folders = try SaveTestFolders(self)
    let chat = await SaveTestChat(folders, self, steps: [savesAFile, .text("Done.")])
    try await chat.ask("Write calc.py")
    let file = folders.enigma.appending(path: "calc.py")
    XCTAssertTrue(SaveTestFolders.exists(file))
    await folders.files.undo(try XCTUnwrap(folders.files.changes.first))
    XCTAssertFalse(SaveTestFolders.exists(file), "The file is gone")
    XCTAssertFalse(try XCTUnwrap(chat.cards.first).actions.contains(.open), "so the card doesn't offer to open it")
  }

  private func key(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, _ characters: String = "", _ code: UInt16 = 0,
                   at time: TimeInterval) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: time, windowNumber: 0, context: nil,
                                   characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
  }

  /// F3-16: a refused shortcut leaves the old one alone, also when its modifiers are let go.
  func testAcceptance_F3_16_LettingGoAfterARefusedShortcutRecordsNothing() throws {
    let store = ShortcutStore(defaults: scratchDefaults())
    let recorder = ShortcutRecorder(store: store)
    let before = store.binding(.summon)
    recorder.start(.summon, in: nil)
    defer { recorder.stop() }
    _ = recorder.receive(try key(.flagsChanged, .option, at: 1))
    _ = recorder.receive(try key(.flagsChanged, [.option, .shift], at: 1.1))
    _ = recorder.receive(try key(.keyDown, [.option, .shift], " ", 49, at: 1.2))
    XCTAssertNotNil(recorder.message, "Refused, with a reason")
    _ = recorder.receive(try key(.flagsChanged, .option, at: 1.4))
    _ = recorder.receive(try key(.flagsChanged, [], at: 1.5))
    XCTAssertEqual(store.binding(.summon), before, "Nothing new was chosen")
  }
}

extension FreeModelsTests {
  /// F6-13: a model that is only busy keeps its place, so the last one isn't saved as the choice.
  func testAcceptance_F6_13_ABusyModelIsNotSkippedForGood() async throws {
    let fake = ScriptedFreeProvider([
      "gemini-3.8-flash": .fail(CloudProviderError.quotaExhausted(.gemini, resetsAt: now.addingTimeInterval(3_600))),
      "apple-pcc": .fail(CloudProviderError.requestFailed(statusCode: 503, message: "overloaded")),
    ])
    let switches = LockedStrings()
    _ = try await events(pool(fake, usage: FreeModelUsage(), switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertFalse(switches.values.contains("gemini-2.5-flash"))
  }
}

extension ComposerSenderTests {
  /// F4-01: the same words typed again while the first message waits stay in the field.
  func testAcceptance_F4_01_TypingTheSameWordsAgainIsNotWiped() async throws {
    let setup = try await Setup(self)
    setup.fixture.engine.holdPreparation()
    try await setup.send("yes")
    try await waitForUI("the request preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    try await waitForUI("the blank field", in: setup.shell.view) { setup.editor?.string == "" }
    for (letter, field) in [("y", "y"), ("e", "ye"), ("s", "yes")] {
      try XCTUnwrap(setup.editor).insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
      for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)); setup.shell.view.layoutSubtreeIfNeeded() }
      XCTAssertEqual(setup.editor?.string, field)
    }
    setup.fixture.engine.releasePreparation()
    try await setup.waitForLocalRequest()
    setup.fixture.engine.finish()
    try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 && !setup.fixture.chat.isBusy }
    XCTAssertEqual(setup.fixture.screen.draft, "yes", "What was typed since stays")
  }

  /// F4-01: Return twice on /messages sends it once, as on any question.
  func testAcceptance_F4_01_ReturnTwiceOnMessagesSendsOnce() async throws {
    let setup = try await Setup(self, model: NativeToolRequestTests.flaggedModel, isNative: true)
    try await setup.send("/messages who texted me?")
    setup.pressReturn()
    XCTAssertEqual(setup.fixture.chat.messageQueue.messages.count, 0, "The second Return sends nothing")
    try await setup.fixture.chat.stopStreaming()?.value
  }

  /// F6-23: Restore draft while a message waits doesn't call the waiting one unsent.
  func testAcceptance_F6_23_RestoreWhileAMessageWaitsKeepsTheTwoApart() async throws {
    let setup = try await Setup(self)
    let screen = setup.fixture.screen
    screen.holdFailed("An older failed question", attachment: nil)
    setup.fixture.engine.holdPreparation()
    try await setup.send("Why is the sky blue?")
    try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    try await waitForUI("the blank field", in: setup.shell.view) { setup.editor?.string == "" }
    try await setup.shell.press("Restore draft")
    XCTAssertEqual(screen.draft, "An older failed question")
    setup.fixture.engine.releasePreparation()
    try await setup.waitForLocalRequest()
    setup.fixture.engine.finish()
    try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 && !setup.fixture.chat.isBusy }
    XCTAssertEqual(screen.draft, "An older failed question")
    XCTAssertNil(screen.heldDraft, "The message that was answered isn't offered as unsent")
  }
}
