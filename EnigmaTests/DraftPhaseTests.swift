import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// The composer's one draft through a send: what is kept apart from a message still on its way, and what
/// comes back. Driven through the window that is never shown.
extension ComposerSenderTests {
  /// Holds the request so its message waits, and the field shows blank for it.
  private func sendHeld(_ text: String, _ setup: Setup) async throws {
    setup.fixture.engine.holdPreparation()
    try await setup.send(text)
    try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    try await waitForUI("the blank field", in: setup.shell.view) { setup.editor?.string == "" }
  }

  /// The held request fails before its message reaches the chat.
  private func failHeld(_ setup: Setup) async throws {
    setup.fixture.engine.preparationError = Refused()
    setup.fixture.engine.releasePreparation()
    try await waitForUI("the failure", in: setup.shell.view) { setup.fixture.chat.failure != nil }
    setup.fixture.engine.preparationError = nil
  }

  private struct Refused: Error {}

  private func answer(_ setup: Setup, requests: Int, messages: Int) async throws {
    try await setup.waitForLocalRequest(requests)
    setup.fixture.engine.finish()
    try await waitForUI("the reply", in: setup.shell.view) {
      setup.fixture.chat.messages.count == messages && !setup.fixture.chat.isBusy
    }
  }

  // MARK: The picture that was sent

  /// X1-04: a picture already sent isn't the next draft's, so the next draft can be queued.
  func testAFollowUpToAPictureQuestionIsQueued() async throws {
    let setup = try await Setup(self)
    try await setup.attachPicture()
    try await sendHeld("What is this?", setup)
    try await setup.type("And why?")
    setup.pressReturn()
    XCTAssertEqual(setup.fixture.chat.messageQueue.messages.map(\.text), ["And why?"])
    XCTAssertEqual(setup.fixture.screen.draft, "")
    setup.fixture.engine.releasePreparation()
    try await setup.waitForLocalRequest()
    // The queue goes on by itself.
    setup.fixture.engine.finish()
    try await answer(setup, requests: 2, messages: 4)
    XCTAssertEqual(setup.fixture.chat.messages.first?.turnKind, .screen)
    XCTAssertEqual(setup.fixture.chat.messages[2].turnKind, .chat, "The picture went with its own question only")
  }

  /// Stopped or failed after something else was typed, a message waits whole under Restore draft.
  func testASentPictureQuestionComesBackWhole() async throws {
    for isStopped in [false, true] {
      let setup = try await Setup(self)
      try await setup.attachPicture()
      let picture = try XCTUnwrap(setup.fixture.screen.attachment?.id)
      try await setup.type(Self.thoughtful)
      try await setup.dismiss("think")
      setup.fixture.engine.holdPreparation()
      setup.pressReturn()
      try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
      try await setup.type("Something else")
      if isStopped {
        let stopped = setup.fixture.chat.stopStreaming()
        setup.fixture.engine.releasePreparation()
        await stopped?.value
      } else {
        try await failHeld(setup)
      }
      let name = "stopped \(isStopped)"
      try await waitForUI("\(name): the offer", in: setup.shell.view) { setup.shell.find("Restore draft") != nil }
      XCTAssertEqual(setup.fixture.screen.draft, "Something else", name)
      XCTAssertNil(setup.fixture.screen.attachment, "\(name): the picture isn't the new draft's")
      try await setup.shell.press("Restore draft")
      XCTAssertEqual(setup.fixture.screen.draft, Self.thoughtful, name)
      XCTAssertEqual(setup.fixture.screen.attachment?.id, picture, name)
      try await letItSettle(setup.shell)
      XCTAssertFalse(setup.shell.shows("Recognized think"), "\(name): still dismissed")
      XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Something else", name)
    }
  }

  /// A message refused or stopped before the window next draws is back in the field, as any other is.
  func testAMessageThatEndsAtOnceIsBackInTheField() async throws {
    for isStopped in [false, true] {
      let setup = try await Setup(self)
      try await setup.attachPicture()
      try await setup.type("What is this?")
      if !isStopped { setup.fixture.engine.preparationError = Refused() }
      setup.pressReturn()
      if isStopped { setup.fixture.chat.stopStreaming() }
      let name = "stopped \(isStopped)"
      try await waitForUI("\(name): the end", in: setup.shell.view) { !setup.fixture.chat.isBusy }
      try await letItSettle(setup.shell)
      XCTAssertEqual(setup.fixture.chat.messages.count, 0, name)
      XCTAssertEqual(setup.editor?.string, "What is this?", name)
      XCTAssertEqual(setup.fixture.screen.phase, .writing, name)
      XCTAssertNotNil(setup.fixture.screen.attachment, name)
    }
  }

  // MARK: Restore draft while a message waits

  /// F6-23: the waiting message fails after another draft was put back. It waits until it's restored,
  /// however many messages are sent meanwhile.
  func testAMessageThatFailsBehindARestoredDraftIsKept() async throws {
    let setup = try await Setup(self)
    try await setup.type("Set aside by a new chat")
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("set aside", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty && setup.editor?.string == "" }
    try await sendHeld("Why is the sky blue?", setup)
    try await setup.shell.press("Restore draft")
    XCTAssertEqual(setup.fixture.screen.draft, "Set aside by a new chat")
    XCTAssertNil(setup.fixture.screen.heldDraft, "The message on its way isn't unsent")
    try await failHeld(setup)
    try await waitForUI("held", in: setup.shell.view) { setup.fixture.screen.heldDraft != nil }
    setup.pressReturn()
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Why is the sky blue?")
  }

  /// F6-23: what was typed since is set aside by Restore draft, and isn't dropped as the earlier message lands.
  func testWhatMadeWayForARestoredDraftOutlastsTheMessageOnItsWay() async throws {
    let setup = try await Setup(self)
    try await setup.type("Set aside by a new chat")
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("set aside", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty && setup.editor?.string == "" }
    try await sendHeld("Why is the sky blue?", setup)
    try await setup.type("Typed since")
    try await setup.shell.press("Restore draft")
    setup.fixture.engine.releasePreparation()
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(setup.fixture.screen.draft, "Set aside by a new chat")
    XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Typed since", "It was never sent")
  }

  // MARK: Dismissed commands

  /// F4-03: commands turned off for one draft stay with it when it's set aside, and leave the next alone.
  func testARestoredDraftHasItsOwnDismissedCommands() async throws {
    for heldIsDismissed in [false, true] {
      let setup = try await Setup(self)
      try await setup.type(Self.thoughtful)
      if heldIsDismissed { try await setup.dismiss("think") }
      NotificationCenter.default.post(name: .newChatRequested, object: nil)
      try await waitForUI("set aside", in: setup.shell.view) { setup.fixture.screen.heldDraft != nil && setup.editor?.string == "" }
      let other = "Think carefully about the wind."
      try await setup.type(other)
      if !heldIsDismissed { try await setup.dismiss("think") }
      try await setup.shell.press("Restore draft")
      try await waitForUI("the draft back", in: setup.shell.view) { setup.editor?.string == Self.thoughtful }
      try await letItSettle(setup.shell)
      XCTAssertEqual(setup.shell.shows("Recognized think"), !heldIsDismissed, "The draft put back")
      try await setup.shell.press("Restore draft")
      try await waitForUI("the other one", in: setup.shell.view) { setup.editor?.string == other }
      try await letItSettle(setup.shell)
      XCTAssertEqual(setup.shell.shows("Recognized think"), heldIsDismissed, "What made way for it")
    }
  }

  // MARK: Captures

  /// F4-02: with another chat open by the time the picture is read, nothing is sent into it.
  func testACaptureIsSentOnlyIntoTheChatItWasAskedIn() async throws {
    let sessions = [Fixture.savedSession("Tides"), Fixture.savedSession("Boats")]
    let gate = Gate()
    let setup = try await Setup(self, reading: gate, sessions: sessions)
    setup.fixture.chat.selectSession(id: sessions[0].id)
    try await setup.send("/screen What is this?")
    try await waitForUI("reading", in: setup.shell.view) { setup.fixture.screen.isReading && setup.fixture.screen.attachment != nil }
    setup.fixture.chat.selectSession(id: sessions[1].id)
    await gate.open()
    try await waitForUI("read", in: setup.shell.view) { !setup.fixture.screen.isBusy }
    try await letItSettle(setup.shell)
    XCTAssertNil(setup.fixture.chat.activeRequest)
    XCTAssertEqual(setup.fixture.engine.requestCount, 0)
    XCTAssertEqual(setup.fixture.screen.draft, "What is this?", "The question waits in the field")
    XCTAssertNotNil(setup.fixture.screen.attachment, "with its picture")
  }

  // MARK: A picture still being read

  /// Return before the picture is read keeps the words in the field, and sends them once it is.
  func testAPictureQuestionSentEarlyGoesOnceThePictureIsRead() async throws {
    let gate = Gate()
    let setup = try await Setup(self, reading: gate)
    let screen = setup.fixture.screen
    let png = try ScreenCaptureTests.png()
    let reading = Task { await screen.attach(imageData: png) }
    try await waitForUI("reading", in: setup.shell.view) { screen.isReading && screen.attachment != nil }
    try await waitForUI("a field to type in", in: setup.shell.view) { setup.editor?.isEditable == true }
    try await setup.type("What is this?")
    setup.pressReturn()
    setup.pressReturn()
    try await letItSettle(setup.shell)
    XCTAssertEqual(screen.draft, "What is this?")
    XCTAssertEqual(setup.editor?.string, "What is this?", "The words stay in sight")
    XCTAssertNil(setup.fixture.chat.activeRequest)
    await gate.open()
    await reading.value
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(setup.fixture.chat.messages.first?.content, "What is this?")
    XCTAssertEqual(setup.fixture.chat.messages.first?.turnKind, .screen, "with the picture")
    XCTAssertEqual(setup.fixture.engine.requestCount, 1, "once")
    XCTAssertEqual(screen.draft, "")
  }

  func testThePanelsFieldTakesTheQuestionWhileItsPictureIsRead() async throws {
    let gate = Gate()
    let setup = try await Setup(self, isPanel: true, reading: gate)
    let screen = setup.fixture.screen
    let png = try ScreenCaptureTests.png()
    let reading = Task { await screen.attach(imageData: png) }
    try await waitForUI("reading", in: setup.shell.view) { screen.isReading && screen.attachment != nil }
    try await letItSettle(setup.shell)
    XCTAssertEqual(setup.editor?.isEditable, true)
    try await setup.type("What is this?")
    setup.pressReturn()
    try await letItSettle(setup.shell)
    XCTAssertEqual(setup.editor?.string, "What is this?", "The words stay in sight")
    XCTAssertNil(setup.fixture.chat.activeRequest)
    await gate.open()
    await reading.value
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(setup.fixture.chat.messages.first?.content, "What is this?")
    XCTAssertEqual(setup.fixture.chat.messages.first?.turnKind, .screen, "with the picture")
  }

  /// What was asked to go waits in the field if anything changed before the picture was read.
  func testAnEarlySendIsDroppedOnceAnythingChanges() async throws {
    let sessions = [Fixture.savedSession("Tides"), Fixture.savedSession("Boats")]
    let changes: [(String, @MainActor (Setup) async throws -> Void)] = [
      ("more words", { try await $0.type("What is this? And why?") }),
      ("another chat", { $0.fixture.chat.selectSession(id: sessions[1].id) }),
      ("no picture", { $0.fixture.screen.removeAttachment() }),
    ]
    for (name, change) in changes {
      let gate = Gate()
      let setup = try await Setup(self, reading: gate, sessions: sessions)
      setup.fixture.chat.selectSession(id: sessions[0].id)
      let screen = setup.fixture.screen
      let png = try ScreenCaptureTests.png()
      let reading = Task { await screen.attach(imageData: png) }
      try await waitForUI("\(name): reading", in: setup.shell.view) { screen.isReading && screen.attachment != nil }
      try await setup.type("What is this?")
      setup.pressReturn()
      try await change(setup)
      await gate.open()
      await reading.value
      try await letItSettle(setup.shell)
      XCTAssertNil(setup.fixture.chat.activeRequest, name)
      XCTAssertEqual(setup.fixture.engine.requestCount, 0, name)
      XCTAssertTrue(screen.draft.hasPrefix("What is this?"), name)
    }
  }

  // MARK: The tour

  /// X2-01: the tour types its examples in the field, so what was there is offered again afterwards.
  func testTheTourSetsTheDraftAside() async throws {
    let setup = try await Setup(self)
    addTeardownBlock { @MainActor in GuidedTour.shared.end() }
    try await setup.attachPicture()
    let picture = try XCTUnwrap(setup.fixture.screen.attachment?.id)
    try await setup.type("A long unsent question")
    GuidedTour.shared.begin()
    try await waitForUI("the tour's question", in: setup.shell.view, timeout: .seconds(15)) {
      !setup.fixture.screen.draft.isEmpty && setup.fixture.screen.draft != "A long unsent question"
    }
    XCTAssertNil(setup.fixture.screen.attachment)
    GuidedTour.shared.requestFinish()
    try await waitForUI("the offer", in: setup.shell.view) { setup.shell.find("Restore draft") != nil }
    XCTAssertEqual(setup.fixture.screen.draft, "")
    try await setup.shell.press("Restore draft")
    XCTAssertEqual(setup.fixture.screen.draft, "A long unsent question")
    XCTAssertEqual(setup.fixture.screen.attachment?.id, picture)
    XCTAssertNil(setup.fixture.screen.heldDraft, "None of the tour's own typing is kept")
  }

  /// X2-04: a stop chosen in Help goes back to a chat that isn't saved, if that's what was open.
  func testAStopFromHelpGoesBackToAGhostChat() async throws {
    let setup = try await Setup(self)
    addTeardownBlock { @MainActor in GuidedTour.shared.end() }
    setup.shell.holdSheets()
    try await setup.shell.press("Start temporary chat")
    try await waitForUI("the ghost chat", in: setup.shell.view) { setup.fixture.chat.isTemporaryChat }
    try await setup.shell.press("Help")
    try await waitForUI("the Help sheet", in: setup.shell.view) { setup.shell.sheet != nil }
    try await setup.answerSheet("Show me: \(GuidedTour.Stop.files.title)")
    try await waitForUI("the stop", in: setup.shell.view, timeout: .seconds(10)) { GuidedTour.shared.stop == .files }
    GuidedTour.shared.requestFinish()
    try await waitForUI("the end", in: setup.shell.view) { GuidedTour.shared.stop == nil }
    XCTAssertTrue(setup.fixture.chat.isTemporaryChat, "The next question would be saved")
    XCTAssertFalse(setup.fixture.chat.isSelectionChat)
  }

  // MARK: Which model reads the draft

  /// Every free model is out, so an imported model without tools answers here.
  private func freeModelsOut() async throws -> Setup {
    let setup = try await Setup(self, mode: .cloud, isNative: true)
    try setup.fixture.credentials.setAPIKey("fixture", for: .gemini)
    addTeardownBlock { FreeModelUsage.shared.forgetGemini() }
    for model in FreeModelCatalog.available(hasGeminiKey: true, appleAvailable: false) {
      FreeModelUsage.shared.markExhausted(model.id, until: .now.addingTimeInterval(3_600))
    }
    setup.fixture.cloud.preferredProvider = .free
    setup.fixture.cloud.preferredModelID = "gemini-3.6-flash"
    XCTAssertNotNil(setup.fixture.cloud.freeModelsOutNotice())
    return setup
  }

  /// X1-05: this Mac's model answers, so its rules read the draft: commands are recognized, as in Local.
  func testADraftIsReadForTheModelThatAnswers() async throws {
    let setup = try await freeModelsOut()
    try await setup.type(Self.thoughtful)
    try await waitForUI("the command", in: setup.shell.view) { setup.shell.shows("Recognized think") }
    setup.pressReturn()
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(setup.fixture.chat.messages.first?.extendedThinking, true)
    XCTAssertEqual(setup.provider.sends.values, [])
  }

  /// X1-05: "Answer on this Mac" reads a draft meant for a cloud model with tools by this Mac's rules.
  func testAnswerOnThisMacReadsTheDraftForThisMac() async throws {
    let setup = try await Setup(self, mode: .cloud, isNative: true)
    let fixture = setup.fixture
    let sender = ComposerSender(localChat: fixture.chat, screen: fixture.screen, files: fixture.files, messages: fixture.chat.appleMessages,
      cloudSettings: fixture.cloud, screenSettings: setup.settings, searchSettings: fixture.search, connectivity: .shared,
      shell: .constant(ShellPresentation(mode: .cloud, showsSidebar: true)), lastAttempt: .constant(nil),
      composerCanType: { true }, submitAgain: { _ in })
    fixture.screen.draft = Self.thoughtful
    sender.sendDraftHere()
    try await answer(setup, requests: 1, messages: 2)
    XCTAssertEqual(fixture.chat.messages.first?.extendedThinking, true)
  }

  // MARK: ⌘R

  /// X2-05: ⌘R does nothing over a card that asks about a link.
  func testRegeneratingWaitsForALinkCard() async throws {
    let session = Fixture.savedSession("Tides")
    let setup = try await Setup(self, sessions: [session])
    setup.fixture.chat.selectSession(id: session.id)
    setup.fixture.chat.replyLinks.asksFirst = { true }
    XCTAssertTrue(setup.fixture.chat.replyLinks.holds(URL(string: "https://example.com")!))
    try await waitForUI("the card", in: setup.shell.view) { setup.shell.find("Don't open") != nil }
    NotificationCenter.default.post(name: .regenerateReplyRequested, object: nil)
    try await letItSettle(setup.shell)
    XCTAssertNil(setup.fixture.chat.activeRequest)
    XCTAssertEqual(setup.fixture.engine.requestCount, 0)
    setup.fixture.chat.replyLinks.close()
    NotificationCenter.default.post(name: .regenerateReplyRequested, object: nil)
    try await setup.waitForLocalRequest()
    setup.fixture.engine.finish()
  }

  // MARK: Editing a sent message

  /// The open editor of a sent message, typed in as a person would.
  private func openEditor(_ setup: Setup, typing text: String) async throws {
    try await setup.shell.press(EnigmaUserMessage.editLabel)
    func field(in view: NSView) -> NSTextField? { (view as? NSTextField) ?? view.subviews.lazy.compactMap(field).first }
    try await waitForUI("the editor", in: setup.shell.view) {
      setup.shell.shows("Message editor") && field(in: setup.shell.view)?.isEditable == true
    }
    let editor = try XCTUnwrap(field(in: setup.shell.view))
    setup.shell.window.makeFirstResponder(editor)
    let typing = try XCTUnwrap(editor.currentEditor() as? NSTextView)
    typing.selectAll(nil)
    typing.insertText(text, replacementRange: typing.selectedRange())
    try await letItSettle(setup.shell)
  }

  /// F2-14: a message that stops being editable, as another chat opens, leaves what was typed to restore.
  func testWhatWasTypedInAnEditorIsSetAsideWhenItCloses() async throws {
    let sessions = [Fixture.savedSession("Tides"), Fixture.savedSession("Boats")]
    let setup = try await Setup(self, sessions: sessions)
    setup.fixture.chat.selectSession(id: sessions[0].id)
    try await openEditor(setup, typing: "Tell me about spring tides.")
    XCTAssertTrue(setup.fixture.chat.isEditingMessage)
    setup.fixture.chat.selectSession(id: sessions[1].id)
    try await waitForUI("the other chat", in: setup.shell.view) { !setup.shell.shows("Message editor") }
    XCTAssertFalse(setup.fixture.chat.isEditingMessage)
    XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Tell me about spring tides.")
    XCTAssertEqual(setup.fixture.screen.draft, "")
  }

  /// F2-14: `/compact` covers the message being edited, and the tour takes the window: neither loses the words.
  func testACoveredEditAndOneTheTourInterruptsAreSetAside() async throws {
    for isTour in [false, true] {
      var session = ChatSession(title: "Chat")
      for turn in 0..<4 {
        session.append(ChatMessage(role: .user, content: "Question \(turn)"))
        session.append(ChatMessage(role: .assistant, content: "Answer \(turn)"))
      }
      let setup = try await Setup(self, sessions: [session])
      setup.fixture.chat.selectSession(id: session.id)
      try await openEditor(setup, typing: "Rewritten")
      XCTAssertEqual(setup.fixture.chat.messageEdit?.messageID, session.messages[0].id)
      if isTour {
        GuidedTour.shared.begin()
        try await letItSettle(setup.shell)
        GuidedTour.shared.requestFinish()
      } else {
        try await setup.send("/compact ")
        try await setup.waitForLocalRequest()
        setup.fixture.engine.send("A summary.")
        setup.fixture.engine.finish()
      }
      try await waitForUI("tour \(isTour): set aside", in: setup.shell.view) { setup.fixture.screen.heldDraft?.text == "Rewritten" }
      XCTAssertNil(setup.fixture.chat.messageEdit)
      XCTAssertFalse(setup.shell.shows("Message editor"))
    }
  }

  /// F2-14: one editor at a time. Opening another keeps the first one's words, and an editor left as it
  /// was, or cancelled, leaves nothing behind.
  func testOpeningAnotherEditorKeepsTheFirstOnesWords() async throws {
    let setup = try await Setup(self)
    let chat = setup.fixture.chat
    let (first, second) = (UUID(), UUID())
    chat.edit(first, text: "One")
    chat.edit(second, text: "Two")
    XCTAssertNil(setup.fixture.screen.heldDraft, "Nothing was typed in the first")
    chat.edit(second, text: "Two, longer")
    chat.edit(first, text: "One")
    XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Two, longer")
    XCTAssertEqual(chat.messageEdit?.messageID, first)
    setup.fixture.screen.restoreHeldDraft()
    chat.edit(first, text: "One, longer")
    chat.edit(first, text: nil)
    XCTAssertFalse(chat.isEditingMessage)
    XCTAssertNil(setup.fixture.screen.heldDraft, "Cancelled")
  }

  /// F2-14: Cancel and Send close the editor for good, though the field writes back as it ends editing.
  func testACancelledOrSentEditorStaysClosed() async throws {
    for isSent in [false, true] {
      let session = Fixture.savedSession("Tides")
      let setup = try await Setup(self, sessions: [session])
      setup.fixture.chat.selectSession(id: session.id)
      try await openEditor(setup, typing: "Tell me about spring tides.")
      try await setup.shell.press(isSent ? "Send" : "Cancel", role: .button)
      try await letItSettle(setup.shell)
      XCTAssertFalse(setup.shell.shows("Message editor"), "sent \(isSent)")
      XCTAssertNil(setup.fixture.chat.messageEdit)
      XCTAssertNil(setup.fixture.screen.heldDraft)
      guard isSent else { continue }
      try await setup.waitForLocalRequest()
      XCTAssertEqual(setup.fixture.engine.lastRequest?.prompt, "Tell me about spring tides.")
      await setup.fixture.chat.stopStreaming()?.value
      try await waitForUI("handed back", in: setup.shell.view) { setup.shell.shows("Message editor") }
      XCTAssertEqual(setup.fixture.chat.messageEdit?.text, "Tell me about spring tides.")
    }
  }

  // MARK: Auto

  /// F1-20: an account connected since answers "no model on this Mac", so that line goes.
  func testAutosLimitGoesWhenAnAccountIsConnected() async throws {
    let setup = try await Setup(self, mode: .auto, model: nil, hasKey: false)
    let chat = setup.fixture.chat
    chat.submitAuto("Hi", cloud: nil)
    XCTAssertEqual(chat.autoRouteDecision?.limitation, .noLocalModel)
    try await letItSettle(setup.shell)
    XCTAssertNotNil(chat.autoRouteDecision, "It says so until something changes")
    try setup.fixture.cloud.saveAPIKey("fixture", for: .anthropic)
    try await waitForUI("no limit", in: setup.shell.view) { chat.autoRouteDecision == nil }
  }
}
