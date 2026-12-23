import Combine
import Foundation
import XCTest
@testable import Enigma

/// How the chat controller changes a message that's already in a chat, and what it forgets on leaving one.
@MainActor
final class ChatStateTests: XCTestCase {
  private var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("ChatStateTests-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

  /// Two saved chats of a question and a reply, and no model.
  private func makeChat() throws -> LocalChatViewModel {
    let store = ChatSessionStore(applicationSupportDirectory: root)
    try store.save(["One", "Two"].map {
      ChatSession(title: $0, messages: [ChatMessage(role: .user, content: $0), ChatMessage(role: .assistant, content: "Reply \($0)")])
    })
    return LocalChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appendingPathComponent("models"))),
      sessionStore: store)
  }

  private func card(_ name: String) -> SaveCard {
    SaveCard(SavedFile(name: name, folderName: "Documents › Enigma", url: root.appendingPathComponent(name), changeSetID: UUID()))
  }

  /// How often `sessions` changes and what is announced while `body` runs.
  private func watch(_ chat: LocalChatViewModel, _ body: () -> Void) -> (updates: Int, spoken: [String]) {
    var updates = 0
    var spoken: [String] = []
    let observation = chat.$sessions.dropFirst().sink { _ in updates += 1 }
    SpokenStatus.onAnnounce = { spoken.append($0) }
    defer { SpokenStatus.onAnnounce = nil }
    body()
    observation.cancel()
    return (updates, spoken)
  }

  func testChangingAMessageUpdatesTheChatsOnce() throws {
    let chat = try makeChat()
    let (open, other) = (chat.sessions[0], chat.sessions[1])
    chat.selectSession(id: open.id)
    let first = card("a.txt"), second = card("b.txt"), replacement = card("c.txt")

    var seen = watch(chat) { chat.showSaveCard(first, on: open.messages[1].id) }
    XCTAssertEqual(seen.updates, 1)
    XCTAssertEqual(seen.spoken, ["Saved a.txt. In Documents › Enigma"])
    seen = watch(chat) { chat.showSaveCard(second, on: open.messages[1].id) }
    XCTAssertEqual(seen.updates, 1)
    seen = watch(chat) { chat.showSaveCard(replacement, on: open.messages[1].id, replacing: first.id) }
    XCTAssertEqual(seen.updates, 1)
    XCTAssertEqual(chat.messages.last?.saveCards, [replacement, second], "In the earlier card's place")

    // A button's save can end after another chat was opened: its card still lands, without a word.
    seen = watch(chat) { chat.showSaveCard(first, on: other.messages[1].id) }
    XCTAssertEqual(seen.updates, 1)
    XCTAssertEqual(seen.spoken, [])
    let changed = try XCTUnwrap(chat.sessions.first { $0.id == other.id })
    XCTAssertEqual(changed.messages.map(\.saveCards), [nil, [first]])
    XCTAssertEqual(changed.messages.map(\.content), other.messages.map(\.content))
    XCTAssertEqual(changed.lastActivityAt, other.lastActivityAt)
  }

  func testAChangeToAMessageThatIsGoneDoesNothing() throws {
    let chat = try makeChat()
    let before = chat.sessions
    for select in [false, true] {
      // With no chat open too, where "no chat found" must not pass for the open one.
      if select { chat.selectSession(id: before[0].id) } else { chat.newChat() }
      let seen = watch(chat) { chat.showSaveCard(card("a.txt"), on: UUID()) }
      XCTAssertEqual(seen.updates, 0)
      XCTAssertEqual(seen.spoken, [])
      XCTAssertEqual(chat.sessions, before)
    }
  }

  /// A message is found by its ID alone, so no two chats may hold the same one.
  func testNoMessageIsInTwoChats() async throws {
    let chat = try makeChat()
    func check(_ step: String) {
      let ids = chat.sessions.flatMap(\.messages).map(\.id)
      XCTAssertEqual(Set(ids).count, ids.count, step)
    }
    func exchange(_ text: String) async {
      await withCheckedContinuation { done in
        chat.tourAppend(ChatMessage(role: .user, content: text), script: TourScript(reply: "Answer", phases: [], sources: [], phaseDuration: 0)) {
          done.resume()
        }
      }
    }
    chat.startGhostChat()
    await exchange("Ghost")
    check("a ghost chat")
    chat.startTemporaryChat(context: nil)
    await exchange("Selection")
    check("a selection's chat")
    chat.openTemporaryChatInWindow()
    XCTAssertEqual(chat.sessions.filter { $0.messages.first?.content == "Selection" }.count, 1, "Moved, not copied")
    check("opened in the window")
    chat.selectSession(id: chat.sessions[1].id)
    chat.resend(fromUserMessage: chat.messages[0].id, text: "Edited", send: { _, _ in })
    check("an edit that started nothing")
    chat.sessionWriter.flushSynchronously()
    let reopened = LocalChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appendingPathComponent("models"))),
      sessionStore: ChatSessionStore(applicationSupportDirectory: root))
    XCTAssertEqual(reopened.sessions.count, 3)
    let ids = reopened.sessions.flatMap(\.messages).map(\.id)
    XCTAssertEqual(Set(ids).count, ids.count, "after a relaunch")
  }

  /// Every way out of a chat, so a new thing a chat shows is dropped by all of them.
  func testLeavingAChatForgetsWhatItShowed() throws {
    let ways: [(name: String, leave: @MainActor (LocalChatViewModel) -> Void)] = [
      ("new chat", { $0.newChat() }), ("temporary chat", { $0.startTemporaryChat(context: nil) }), ("ghost chat", { $0.startGhostChat() }),
      ("another chat", { $0.selectSession(id: $0.sessions[1].id) }), ("the next chat", { $0.cycleRecentChat() })]
    for way in ways {
      let chat = try makeChat()
      let open = chat.sessions[0].id
      chat.selectSession(id: open)
      chat.submitAuto("Hello", cloud: nil)
      chat.submitNative("Hello", route: Route(mode: .local, providerID: "local", modelID: "none", usesNetwork: false), plan: .empty)
      chat.appleMessages.report("A problem")
      chat.selectionNotCaptured("A notice")
      func showsAll() -> [Bool] {
        [chat.autoRouteDecision != nil, chat.failure != nil, chat.state != .idle, chat.appleMessages.issue != nil]
      }
      XCTAssertEqual(showsAll(), [true, true, true, true], way.name)
      chat.selectSession(id: open)
      XCTAssertEqual(showsAll(), [true, true, true, true], "Opening the open chat again keeps them")
      XCTAssertNil(chat.contextNotice, "but not its notice")
      chat.selectionNotCaptured("A notice")
      way.leave(chat)
      XCTAssertNotEqual(chat.selectedSessionID, open, way.name)
      XCTAssertEqual(showsAll(), [false, false, false, false], way.name)
      XCTAssertNil(chat.contextNotice, way.name)
    }
  }
}
