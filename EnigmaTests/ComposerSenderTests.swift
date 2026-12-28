import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// What Send does with each kind of draft, driven through the window that is never shown: what goes and
/// where, and what is left in the composer once it went, or when it didn't.
@MainActor
final class ComposerSenderTests: XCTestCase {
  typealias Fixture = EnigmaMainWindowTests.Fixture

  // MARK: Nothing to send

  /// With no model ready a question stays where it was typed, and the panel opens on what's missing.
  func testADraftWithNoModelReadyStays() async throws {
    for isPanel in [false, true] {
      for draft in [Self.thoughtful, "/compact "] {
        let name = "\(isPanel ? "the panel" : "the window"), \(draft)"
        let setup = try await Setup(self, model: nil, isPanel: isPanel)
        try await setup.type(draft)
        if draft == Self.thoughtful { try await setup.dismiss("think") }
        setup.pressReturn()
        try await setup.expectNothingSent(draft: draft, name)
        XCTAssertFalse(setup.shell.shows("Recognized think"), name)
        XCTAssertEqual(setup.detailsAreOpen, isPanel, name)
      }
    }
  }

  func testAnEmptyDraftSendsNothing() async throws {
    let setup = try await Setup(self)
    for draft in ["", "   ", "/"] {
      setup.fixture.screen.draft = draft
      setup.pressReturn()
      try await setup.expectNothingSent(draft: draft, "“\(draft)”")
    }
  }

  // MARK: Refusals

  /// Each draft that can't be sent says why, and keeps its text, picture, files and dismissed command.
  func testARefusedDraftKeepsEverythingInTheComposer() async throws {
    struct Refusal {
      var draft: String
      var hasPicture = false
      var hasFiles = false
      var issue: String?
      var fileError: String?
    }
    let refusals = [
      Refusal(draft: "/search " + Self.thoughtful, hasFiles: true, fileError: ComposerSubmission.fileConflictMessage),
      Refusal(draft: "/messages " + Self.thoughtful, hasPicture: true, issue: ComposerSubmission.messagesConflictMessage),
      Refusal(draft: "/messages /search " + Self.thoughtful, issue: ComposerSubmission.messagesConflictMessage),
      Refusal(draft: "/maps ", issue: ComposerSubmission.nothingToFindMessage),
      Refusal(draft: "/search ", issue: ComposerSubmission.needsPromptMessage),
      Refusal(draft: "/think ", hasPicture: true, issue: ComposerSubmission.needsPromptMessage),
      Refusal(draft: "/maps " + Self.thoughtful, hasPicture: true, issue: ComposerSubmission.mapsConflictMessage),
    ]
    for isPanel in [false, true] {
      for refusal in refusals {
        let name = "\(isPanel ? "the panel" : "the window"), \(refusal.draft)"
        let setup = try await Setup(self, isPanel: isPanel)
        if refusal.hasFiles { await setup.fixture.files.activate(from: .menu) }
        if refusal.hasPicture { try await setup.attachPicture() }
        let (picture, files) = (setup.fixture.screen.attachment?.id, setup.fixture.files.selection)
        XCTAssertEqual(picture != nil, refusal.hasPicture, name)
        XCTAssertEqual(files != nil, refusal.hasFiles, name)
        try await setup.type(refusal.draft)
        let hasChip = refusal.draft.contains(Self.thoughtful)
        if hasChip { try await setup.dismiss("think") }
        setup.pressReturn()
        try await waitForUI("\(name): why", in: setup.shell.view) {
          setup.fixture.chat.appleMessages.issue?.message == refusal.issue && setup.fixture.files.error == refusal.fileError
        }
        try await setup.expectNothingSent(draft: refusal.draft, name)
        XCTAssertEqual(setup.fixture.screen.attachment?.id, picture, name)
        XCTAssertEqual(setup.fixture.files.selection, files, name)
        XCTAssertFalse(setup.shell.shows("Recognized think"), "\(name): still dismissed")
        // The attached files' card says why itself, on the panel too. Any other reason is in the panel's details.
        XCTAssertEqual(setup.shell.shows("Dismiss file problem"), refusal.hasFiles, name)
        XCTAssertEqual(setup.detailsAreOpen, isPanel && !refusal.hasFiles, name)
      }
    }
  }

  /// The words a refusal put up go with the next Send.
  func testTheNextSendWithdrawsWhatTheLastOneAskedFor() async throws {
    let setup = try await Setup(self)
    try await setup.type("/search ")
    setup.pressReturn()
    XCTAssertEqual(setup.fixture.chat.appleMessages.issue?.message, ComposerSubmission.needsPromptMessage)
    try await setup.type("Why is the sky blue?")
    setup.pressReturn()
    XCTAssertNil(setup.fixture.chat.appleMessages.issue)
    try await setup.waitForLocalRequest()
  }

  // MARK: Chat

  /// A question goes to the mode's model, or in Auto to this Mac's, through the older path or the one
  /// with Enigma's tools, and leaves the composer empty.
  func testAQuestionGoesWhereTheModeSays() async throws {
    for mode in [ChatMode.local, .cloud, .auto] {
      for isNative in [false, true] {
        for isPanel in [false, true] {
          let name = "\(mode), native \(isNative), panel \(isPanel)"
          let setup = try await Setup(self, mode: mode, model: isNative ? NativeToolRequestTests.flaggedModel : Setup.model,
                                      isNative: isNative, isPanel: isPanel)
          setup.provider.behavior = .hold
          try await setup.send("Why is the sky blue?")
          if mode == .cloud {
            try await waitForUI("\(name): the cloud", in: setup.shell.view) { setup.provider.sends.values.count == 1 }
            let sent = "anthropic claude-sonnet-4-6 \(isNative ? "native" : "plain"): Why is the sky blue?"
            XCTAssertTrue(setup.provider.sends.values.first?.hasPrefix(sent) == true, "\(name): \(setup.provider.sends.values)")
            XCTAssertEqual(setup.fixture.engine.requestCount, 0, name)
          } else {
            try await waitForUI("\(name): this Mac", in: setup.shell.view) {
              setup.fixture.chat.messages.contains { $0.role == .user } || setup.fixture.engine.requestCount == 1
            }
            let asked = await setup.tools.requests.count
            XCTAssertEqual(setup.fixture.engine.requestCount, isNative ? 0 : 1, name)
            if isNative { XCTAssertLessThanOrEqual(asked, 1, name) }
            XCTAssertEqual(setup.provider.sends.values, [], name)
            setup.fixture.engine.finish()
          }
          try await waitForUI("\(name): accepted", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty }
          XCTAssertEqual(setup.fixture.chat.messages.first?.content, "Why is the sky blue?", name)
          XCTAssertEqual(setup.openings.values.count, isPanel ? 1 : 0, "\(name): opens in the window")
          if isPanel { XCTAssertFalse(setup.detailsAreOpen, name) }
        }
      }
    }
  }

  /// While a sent question waits to be accepted, the field is blank for it and keeps anything typed since.
  func testAcceptanceClearsOnlyTheDraftThatWasSent() async throws {
    for next in [nil, "And at night?"] {
      let setup = try await Setup(self)
      setup.fixture.engine.holdPreparation()
      try await setup.type(Self.thoughtful)
      try await setup.dismiss("think")
      setup.pressReturn()
      try await waitForUI("the request preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
      XCTAssertEqual(setup.fixture.screen.draft, Self.thoughtful, "Kept until it's accepted")
      try await waitForUI("the blank field", in: setup.shell.view) { setup.editor?.string == "" }
      // Return again never sends the same message twice.
      setup.pressReturn()
      XCTAssertTrue(setup.fixture.chat.messageQueue.isEmpty)
      if let next { setup.fixture.screen.draft = next }
      setup.fixture.engine.releasePreparation()
      try await setup.waitForLocalRequest()
      setup.fixture.engine.finish()
      try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 && !setup.fixture.chat.isBusy }
      XCTAssertEqual(setup.fixture.chat.messages.first?.content, Self.thoughtful)
      XCTAssertNil(setup.fixture.chat.messages.first?.extendedThinking, "Dismissed")
      XCTAssertEqual(setup.fixture.screen.draft, next ?? "")
      guard next == nil else { continue }
      // An empty draft brings the dismissed command back for the next one.
      try await setup.type(Self.thoughtful)
      try await waitForUI("the command again", in: setup.shell.view) { setup.shell.shows("Recognized think") }
      setup.pressReturn()
      try await setup.waitForLocalRequest(2)
      setup.fixture.engine.finish()
      try await waitForUI("the second reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 4 }
      XCTAssertEqual(setup.fixture.chat.messages[2].extendedThinking, true, "Recognized")
    }
  }

  /// A draft a new chat set aside goes with the next question that lands.
  func testAcceptanceForgetsTheDraftSetAside() async throws {
    let setup = try await Setup(self)
    try await setup.type("Something else")
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("set aside", in: setup.shell.view) { setup.fixture.screen.heldDraft != nil && setup.fixture.screen.draft.isEmpty }
    setup.fixture.engine.holdPreparation()
    try await setup.send("Why is the sky blue?")
    try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    XCTAssertNotNil(setup.fixture.screen.heldDraft, "Kept until the question lands")
    setup.fixture.engine.releasePreparation()
    try await waitForUI("forgotten", in: setup.shell.view) { setup.fixture.screen.heldDraft == nil }
  }

  // MARK: Messages

  /// Without permission to read Messages nothing goes, and the request stays to be sent again.
  func testMessagesWithoutAccessKeepTheDraft() async throws {
    for isPanel in [false, true] {
      let setup = try await Setup(self, model: NativeToolRequestTests.flaggedModel, isNative: true, isPanel: isPanel,
                                  messagesAccess: { throw MessagesError.fullDiskAccessRequired })
      try await setup.send("/messages who texted me?")
      try await waitForUI("why", in: setup.shell.view) { setup.fixture.chat.appleMessages.issue != nil }
      try await setup.expectNothingSent(draft: "/messages who texted me?", "panel \(isPanel)")
      XCTAssertEqual(setup.detailsAreOpen, isPanel)
    }
  }

  /// A recognized Messages request is one until its command is dismissed.
  func testADismissedMessagesCommandSendsAQuestion() async throws {
    for isDismissed in [false, true] {
      let setup = try await Setup(self, mode: .cloud)
      setup.fixture.defaults.set([CloudProviderID.anthropic.rawValue], forKey: "messages.cloudDisclosedProviders")
      try await setup.type("what did Sam text me")
      try await waitForUI("the command", in: setup.shell.view) { setup.shell.shows("Recognized messages") }
      if isDismissed { try await setup.dismiss("messages") }
      setup.pressReturn()
      try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.last?.content == "Answered." }
      XCTAssertEqual(setup.provider.sends.values,
                     ["anthropic claude-sonnet-4-6 \(isDismissed ? "plain" : "messages"): what did Sam text me"])
      XCTAssertEqual(setup.fixture.screen.draft, "")
    }
  }

  // MARK: Files

  /// Files go to this Mac's model with the draft, which clears at once.
  func testAFileRequestTakesTheDraftAndTheFiles() async throws {
    for isPanel in [false, true] {
      let setup = try await Setup(self, isPanel: isPanel)
      await setup.fixture.files.activate(from: .menu)
      let attached = try XCTUnwrap(setup.fixture.files.selection)
      try await setup.type(Self.thoughtful)
      try await setup.dismiss("think")
      setup.pressReturn()
      XCTAssertEqual(setup.fixture.screen.draft, "", "Accepted at once")
      XCTAssertNil(setup.fixture.files.selection)
      let question = try XCTUnwrap(setup.fixture.chat.messages.first)
      XCTAssertEqual(question.content, Self.thoughtful)
      XCTAssertEqual(question.turnKind, .files)
      XCTAssertNil(question.extendedThinking, "Dismissed")
      XCTAssertEqual(question.attachments?.map(\.name), attached.attachments.map(\.name))
      XCTAssertEqual(setup.fixture.chat.activeRequest?.route.mode, .local)
      XCTAssertEqual(setup.openings.values.count, isPanel ? 1 : 0)
      try await waitForUI("done", in: setup.shell.view) { !setup.fixture.chat.isBusy && !setup.fixture.files.isWorking }
      XCTAssertEqual(setup.provider.sends.values, [])
    }
  }

  /// A provider that can't take files keeps the files and the draft.
  func testFilesAreRefusedByAProviderThatCantTakeThem() async throws {
    let setup = try await Setup(self, mode: .cloud)
    await setup.fixture.files.activate(from: .menu)
    let attached = try XCTUnwrap(setup.fixture.files.selection)
    try await setup.type(Self.thoughtful)
    try await setup.dismiss("think")
    setup.pressReturn()
    try await waitForUI("why", in: setup.shell.view) { setup.fixture.files.error?.contains("Codex") == true }
    try await setup.expectNothingSent(draft: Self.thoughtful, "Anthropic")
    XCTAssertEqual(setup.fixture.files.selection, attached)
    XCTAssertFalse(setup.shell.shows("Recognized think"), "Still dismissed")
  }

  // MARK: Captures

  /// A typed capture is taken first; then its question goes with the picture, both kept until accepted.
  func testATypedCaptureSendsItsQuestionWithThePicture() async throws {
    for (command, isDesktop) in [("/screen", true), ("/snapshot", false)] {
      for isPanel in [false, true] {
        let name = "\(command), panel \(isPanel)"
        let setup = try await Setup(self, isPanel: isPanel)
        setup.fixture.engine.holdPreparation()
        try await setup.send("\(command) \(Self.thoughtful)")
        try await waitForUI("\(name): preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
        XCTAssertEqual(setup.capture.taken, [isDesktop ? "desktop" : "region"], name)
        XCTAssertEqual(setup.fixture.screen.draft, Self.thoughtful, "\(name): without its command")
        XCTAssertNotNil(setup.fixture.screen.attachment, name)
        XCTAssertEqual(setup.openings.values.count, isPanel ? 1 : 0, name)
        setup.fixture.engine.releasePreparation()
        try await setup.waitForLocalRequest()
        XCTAssertTrue(setup.fixture.engine.lastRequest?.prompt.contains(Setup.readable.text) == true, name)
        setup.fixture.engine.finish()
        try await waitForUI("\(name): accepted", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty && setup.fixture.screen.attachment == nil }
        XCTAssertEqual(setup.fixture.chat.messages.first?.content, Self.thoughtful, name)
        XCTAssertNil(setup.fixture.chat.messages.first?.extendedThinking, "\(name): only typed commands run")
      }
    }
  }

  /// A capture with no question only attaches its picture; one that fails or is given up sends nothing.
  func testACaptureThatEndsWithNothingToAskSendsNothing() async throws {
    let bare = try await Setup(self)
    try await bare.send("/screen ")
    try await waitForUI("the picture", in: bare.shell.view) { bare.fixture.screen.attachment != nil && !bare.fixture.screen.isBusy }
    try await bare.expectNothingSent(draft: "", "no question")

    for isDenied in [false, true] {
      let setup = try await Setup(self)
      setup.capture.isDenied = isDenied
      setup.capture.isGivenUp = !isDenied
      try await setup.send("/snapshot What is this?")
      try await setup.expectNothingSent(draft: "/snapshot What is this?", "denied \(isDenied)")
      XCTAssertNil(setup.fixture.screen.attachment)
      XCTAssertEqual(setup.fixture.screen.error != nil, isDenied)
    }
  }

  /// The mode, provider and model a capture's question goes to are the ones chosen when it's finished.
  func testAModeChosenDuringTheCaptureIsTheOneUsed() async throws {
    for isPanel in [false, true] {
      let toCloud = try await Setup(self, isPanel: isPanel)
      toCloud.capture.holds = true
      try await toCloud.send("/snapshot What is this?")
      try await waitForUI("the capture", in: toCloud.shell.view) { toCloud.capture.isHolding }
      try await toCloud.choose("Cloud")
      toCloud.fixture.cloud.preferredModelID = "claude-opus-4-6"
      toCloud.capture.finish()
      try await waitForUI("the cloud's reply", in: toCloud.shell.view) { toCloud.fixture.chat.messages.last?.content == "Answered." }
      XCTAssertEqual(toCloud.provider.sends.values.count, 1)
      XCTAssertTrue(toCloud.provider.sends.values.first?.hasPrefix("anthropic claude-opus-4-6 plain: ") == true, "\(toCloud.provider.sends.values)")
      XCTAssertEqual(toCloud.fixture.engine.requestCount, 0)
      XCTAssertEqual(toCloud.fixture.screen.draft, "")
      XCTAssertNil(toCloud.fixture.screen.attachment)

      let toLocal = try await Setup(self, mode: .cloud, isPanel: isPanel)
      toLocal.capture.holds = true
      try await toLocal.send("/snapshot What is this?")
      try await waitForUI("the capture", in: toLocal.shell.view) { toLocal.capture.isHolding }
      try await toLocal.choose("Local")
      toLocal.capture.finish()
      try await toLocal.waitForLocalRequest()
      XCTAssertEqual(toLocal.provider.sends.values, [], "Nothing leaves once Local is chosen")
      XCTAssertEqual(toLocal.openings.values.count, isPanel ? 1 : 0)
    }
  }

  /// What's typed while a capture is taken isn't sent with it, and a command dismissed meanwhile stays off.
  func testADraftChangedDuringTheCaptureIsKept() async throws {
    let setup = try await Setup(self)
    setup.capture.holds = true
    try await setup.send("/snapshot What is this?")
    try await waitForUI("the capture", in: setup.shell.view) { setup.capture.isHolding }
    try await setup.type(Self.thoughtful)
    try await setup.dismiss("think")
    setup.capture.finish()
    try await waitForUI("the picture", in: setup.shell.view) { setup.fixture.screen.attachment != nil && !setup.fixture.screen.isBusy }
    try await setup.expectNothingSent(draft: Self.thoughtful, "changed")
    XCTAssertFalse(setup.shell.shows("Recognized think"))
    setup.pressReturn()
    try await setup.waitForLocalRequest()
    setup.fixture.engine.finish()
    try await waitForUI("accepted", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 }
    XCTAssertEqual(setup.fixture.chat.messages.first?.content, Self.thoughtful)
    XCTAssertNil(setup.fixture.chat.messages.first?.extendedThinking, "Still dismissed")
  }

  /// What would have stopped Send stops a capture's question too: the welcome, a card that asks, or
  /// the tour, whose own message it must not become.
  func testACaptureDoesNotSendPastWhatOpenedMeanwhile() async throws {
    for opened in ["the welcome", "a card", "the tour"] {
      let setup = try await Setup(self)
      setup.capture.holds = true
      try await setup.send("/snapshot What is this?")
      try await waitForUI("the capture", in: setup.shell.view) { setup.capture.isHolding }
      switch opened {
      case "the welcome": setup.fixture.setup.replay()
      case "a card": setup.fixture.chat.appleMessages.requestDisclosure(for: .anthropic, prompt: "who texted me?")
      default:
        GuidedTour.shared.begin()
        // Until its first question is typed.
        var (typed, since) = ("", ContinuousClock.now)
        try await waitForUI("the tour's question", in: setup.shell.view, timeout: .seconds(15)) {
          if setup.fixture.screen.draft != typed { (typed, since) = (setup.fixture.screen.draft, .now) }
          return typed != "/snapshot What is this?" && !typed.isEmpty && ContinuousClock.now - since > .seconds(1)
        }
      }
      defer { if opened == "the tour" { GuidedTour.shared.end() } }
      try await letItSettle(setup.shell)
      // The capture only goes on with the draft it began with, which the tour's question replaced.
      setup.fixture.screen.draft = "/snapshot What is this?"
      setup.capture.finish()
      try await waitForUI("\(opened): the picture", in: setup.shell.view) { setup.fixture.screen.attachment != nil && !setup.fixture.screen.isBusy }
      try await letItSettle(setup.shell)
      XCTAssertEqual(setup.fixture.engine.requestCount, 0, opened)
      XCTAssertNil(setup.fixture.chat.activeRequest, opened)
      // The tour takes a Send as its own next step, which empties the field.
      XCTAssertEqual(setup.fixture.screen.draft, opened == "the tour" ? "" : "What is this?", opened)
      XCTAssertNotNil(setup.fixture.screen.attachment, opened)
    }
  }

  // MARK: Attached pictures

  /// An attached picture goes with the draft, whose recognized commands count, unless dismissed.
  func testAnAttachedPictureGoesWithTheDraft() async throws {
    for isDismissed in [false, true] {
      let setup = try await Setup(self)
      try await setup.attachPicture()
      try await setup.type(Self.thoughtful)
      try await waitForUI("the command", in: setup.shell.view) { setup.shell.shows("Recognized think") }
      if isDismissed { try await setup.dismiss("think") }
      setup.pressReturn()
      try await setup.waitForLocalRequest()
      setup.fixture.engine.finish()
      try await waitForUI("accepted", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 }
      XCTAssertEqual(setup.fixture.chat.messages.first?.extendedThinking, isDismissed ? nil : true)
      XCTAssertEqual(setup.fixture.screen.draft, "")
      XCTAssertNil(setup.fixture.screen.attachment)
    }
  }

  /// Another picture attached before the first is accepted stays for the next question.
  func testAcceptanceRemovesOnlyThePictureThatWasSent() async throws {
    let setup = try await Setup(self)
    try await setup.attachPicture()
    setup.fixture.engine.holdPreparation()
    try await setup.send("What is this?")
    try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    try await setup.attachPicture()
    let next = try XCTUnwrap(setup.fixture.screen.attachment?.id)
    setup.fixture.engine.releasePreparation()
    try await setup.waitForLocalRequest()
    setup.fixture.engine.finish()
    try await waitForUI("accepted", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 }
    XCTAssertEqual(setup.fixture.screen.draft, "")
    XCTAssertEqual(setup.fixture.screen.attachment?.id, next)
  }

  /// A picture no model here can read is refused with both kept.
  func testAPictureTheModelCantReadIsKept() async throws {
    for (mode, model) in [(ChatMode.local, Setup.model), (.auto, nil)] {
      for isPanel in [false, true] {
        let name = "\(mode), panel \(isPanel)"
        let setup = try await Setup(self, mode: mode, model: model, hasKey: false, isPanel: isPanel, reads: .empty)
        try await setup.attachPicture()
        let picture = try XCTUnwrap(setup.fixture.screen.attachment?.id)
        try await setup.type(Self.thoughtful)
        try await setup.dismiss("think")
        setup.pressReturn()
        try await waitForUI("\(name): why", in: setup.shell.view) { setup.fixture.screen.error != nil }
        try await setup.expectNothingSent(draft: Self.thoughtful, name)
        XCTAssertEqual(setup.fixture.screen.attachment?.id, picture, name)
        XCTAssertFalse(setup.shell.shows("Recognized think"), "\(name): still dismissed")
        XCTAssertEqual(setup.detailsAreOpen, isPanel, name)
      }
    }
  }

  // MARK: Uploads

  /// A picture for a cloud model waits for the answer about uploads, and goes only on a yes.
  func testAPictureWaitsForTheAnswerAboutUploads() async throws {
    for isPanel in [false, true] {
      for allows in [false, true] {
        let name = "panel \(isPanel), allowed \(allows)"
        let setup = try await Setup(self, mode: .cloud, isPanel: isPanel, reads: .empty)
        setup.shell.holdSheets()
        try await setup.send("/snapshot What is this?")
        try await waitForUI("\(name): the question", in: setup.shell.view) { setup.shell.sheet != nil }
        try await setup.expectNothingSent(draft: "What is this?", name)
        let picture = try XCTUnwrap(setup.fixture.screen.attachment)
        XCTAssertEqual(picture.routingDecision, .needsCloudPermission, name)
        XCTAssertNil(setup.fixture.screen.error, name)
        XCTAssertFalse(setup.detailsAreOpen, "\(name): it asks over the panel")
        try await setup.answerSheet(allows ? "Allow & Send" : "Keep Screenshots Local")
        XCTAssertEqual(setup.settings.allowCloudScreenshots, allows, name)
        XCTAssertTrue(setup.settings.hasExplainedCloudPermission, name)
        guard allows else {
          try await setup.expectNothingSent(draft: "What is this?", name)
          XCTAssertEqual(setup.fixture.screen.attachment?.id, picture.id, name)
          XCTAssertEqual(setup.fixture.screen.error, "Screenshot kept on this Mac. Use a local vision model, or let cloud models see pictures in Settings → Privacy.", name)
          // Asked and answered: the next Send says why instead of asking again.
          setup.pressReturn()
          try await setup.expectNothingSent(draft: "What is this?", name)
          XCTAssertNil(setup.shell.sheet, name)
          XCTAssertEqual(setup.fixture.screen.error, ScreenRoutingPolicy.screenshotUploadDisabledMessage, name)
          continue
        }
        try await waitForUI("\(name): the reply", in: setup.shell.view) { setup.fixture.chat.messages.last?.content == "Answered." }
        XCTAssertEqual(setup.provider.sends.values.count, 1, name)
        XCTAssertTrue(setup.provider.sends.values.first?.hasSuffix("[picture]") == true, name)
        XCTAssertEqual(setup.fixture.screen.draft, "", name)
        XCTAssertNil(setup.fixture.screen.attachment, name)
        XCTAssertEqual(setup.openings.values.count, isPanel ? 1 : 0, name)
      }
    }
  }

  /// A yes covers only the picture and provider it was asked about.
  func testAnswerAboutUploadsNeverCoversAnotherPictureOrProvider() async throws {
    for changesPicture in [false, true] {
      let setup = try await Setup(self, mode: .cloud, reads: .empty)
      setup.shell.holdSheets()
      try await setup.send("/snapshot What is this?")
      try await waitForUI("the question", in: setup.shell.view) { setup.shell.sheet != nil }
      if changesPicture {
        // The question goes with its picture, so there is no answer left to give.
        try await setup.attachPicture()
        XCTAssertNil(setup.fixture.screen.uploadConsent)
        try await waitForUI("the question gone", in: setup.shell.view) { setup.shell.sheet == nil }
      } else {
        setup.fixture.cloud.preferredProvider = .openAI
        try await setup.answerSheet("Allow & Send")
      }
      try await setup.expectNothingSent(draft: "What is this?", "another \(changesPicture ? "picture" : "provider")")
      XCTAssertFalse(setup.settings.allowCloudScreenshots)
      XCTAssertFalse(setup.settings.hasExplainedCloudPermission)
      XCTAssertNotNil(setup.fixture.screen.attachment)
    }
  }

  /// The answer resends as the first try did: after a typed capture nothing is recognized, and for an
  /// attached picture what is recognized counts.
  func testTheAnswerAboutUploadsKeepsHowTheDraftIsRead() async throws {
    for isTyped in [false, true] {
      let setup = try await Setup(self, mode: .cloud, reads: .empty)
      setup.shell.holdSheets()
      if !isTyped { try await setup.attachPicture() }
      try await setup.send((isTyped ? "/snapshot " : "") + Self.thoughtful)
      try await waitForUI("the question", in: setup.shell.view) { setup.shell.sheet != nil }
      try await setup.answerSheet("Allow & Send")
      try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.last?.content == "Answered." }
      XCTAssertEqual(setup.fixture.chat.messages.first?.extendedThinking, isTyped ? nil : true, "typed \(isTyped)")
    }
  }

  // MARK: The queue

  /// During a reply Send queues the draft, with the command dismissed for it, and it goes in turn to the
  /// mode chosen by then.
  func testADraftQueuedDuringAReplyGoesInTurn() async throws {
    for next in ["Local", "Cloud"] {
      let setup = try await Setup(self)
      try await setup.send("Why is the sky blue?")
      try await setup.waitForLocalRequest()
      setup.fixture.engine.send("Because")
      try await waitForUI("the reply starting", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty }
      try await setup.type("what did Sam text me")
      try await setup.dismiss("messages")
      setup.pressReturn()
      XCTAssertEqual(setup.fixture.screen.draft, "", "Taken by the queue")
      XCTAssertEqual(setup.fixture.chat.messageQueue.messages.map(\.text), ["what did Sam text me"])
      XCTAssertEqual(setup.fixture.chat.messageQueue.messages.map(\.dismissed), [[.messages]])
      XCTAssertEqual(setup.fixture.engine.requestCount, 1)
      if next == "Cloud" { try await setup.choose("Cloud") }
      // A new draft, and its commands, are not the queued message's.
      try await setup.type(Self.thoughtful)
      setup.fixture.engine.finish()
      if next == "Cloud" {
        try await waitForUI("the cloud's reply", in: setup.shell.view) { setup.fixture.chat.messages.last?.content == "Answered." }
        XCTAssertEqual(setup.provider.sends.values, ["anthropic claude-sonnet-4-6 plain: what did Sam text me"])
      } else {
        try await setup.waitForLocalRequest(2)
        XCTAssertEqual(setup.fixture.engine.lastRequest?.prompt, "what did Sam text me")
        setup.fixture.engine.finish()
      }
      try await waitForUI("both answered", in: setup.shell.view) { setup.fixture.chat.messages.count == 4 && !setup.fixture.chat.isBusy }
      XCTAssertTrue(setup.fixture.chat.messageQueue.isEmpty)
      XCTAssertNil(setup.fixture.chat.appleMessages.issue)
      XCTAssertEqual(setup.fixture.screen.draft, Self.thoughtful, "The field's own draft stays")
    }
  }

  /// A draft that needs the field's picture, or takes one, isn't queued.
  func testADraftWithAPictureIsNotQueued() async throws {
    let setup = try await Setup(self)
    try await setup.send("Why is the sky blue?")
    try await setup.waitForLocalRequest()
    setup.fixture.engine.send("Because")
    try await waitForUI("the reply starting", in: setup.shell.view) { setup.fixture.screen.draft.isEmpty }
    try await setup.type("/snapshot What is this?")
    setup.pressReturn()
    XCTAssertEqual(setup.fixture.screen.draft, "/snapshot What is this?")
    XCTAssertEqual(setup.capture.taken, [])
    try await setup.attachPicture()
    try await setup.type("What is this?")
    setup.pressReturn()
    XCTAssertEqual(setup.fixture.screen.draft, "What is this?")
    XCTAssertNotNil(setup.fixture.screen.attachment)
    XCTAssertTrue(setup.fixture.chat.messageQueue.isEmpty)
    setup.fixture.engine.finish()
  }

  /// A queued message that can't go waits at the front, and leaves the field's draft alone.
  func testAQueuedMessageThatCantGoWaits() async throws {
    for text in ["/messages /search who texted me?", "/maps cafes /snapshot", "Why?"] {
      let setup = try await Setup(self, model: text == "Why?" ? nil : Setup.model)
      try await setup.type("Something else")
      XCTAssertTrue(setup.fixture.chat.queueMessage(text))
      try await setup.expectNothingSent(draft: "Something else", text)
      XCTAssertEqual(setup.fixture.chat.messageQueue.messages.map(\.text), [text])
      XCTAssertTrue(setup.fixture.chat.messageQueue.isHeld)
      XCTAssertEqual(setup.fixture.chat.appleMessages.issue?.message,
                     text.hasPrefix("/messages") ? ComposerSubmission.messagesConflictMessage : nil, text)
      XCTAssertEqual(setup.capture.taken, [], text)
    }
  }

  /// The queue waits, unsent, while the welcome is open or a capture is taken.
  func testAQueuedMessageWaitsBehindTheWelcomeAndACapture() async throws {
    for isCapture in [false, true] {
      let setup = try await Setup(self)
      if isCapture {
        setup.capture.holds = true
        try await setup.send("/snapshot ")
        try await waitForUI("the capture", in: setup.shell.view) { setup.capture.isHolding }
      } else {
        setup.fixture.setup.replay()
      }
      let draft = setup.fixture.screen.draft
      XCTAssertTrue(setup.fixture.chat.queueMessage("Why?"))
      try await setup.expectNothingSent(draft: draft, "capture \(isCapture)")
      XCTAssertEqual(setup.fixture.chat.messageQueue.messages.map(\.text), ["Why?"])
      XCTAssertTrue(setup.fixture.chat.messageQueue.isHeld)
    }
  }

  // MARK: /compact

  /// `/compact` leaves the field at once and summarizes with the mode's model, or says there's nothing to.
  func testCompactClearsTheDraftAndSummarizesWhereTheModeSays() async throws {
    let empty = try await Setup(self)
    try await empty.send("/compact ")
    XCTAssertEqual(empty.fixture.screen.draft, "")
    try await waitForUI("nothing to summarize", in: empty.shell.view) { empty.fixture.chat.contextNotice == ChatViewModel.nothingToSummarize }
    try await empty.expectNothingSent(draft: "", "an empty chat")

    for mode in [ChatMode.local, .cloud] {
      var session = ChatSession(title: "Chat")
      for turn in 0..<4 {
        session.append(ChatMessage(role: .user, content: "Question \(turn)"))
        session.append(ChatMessage(role: .assistant, content: "Answer \(turn)"))
      }
      let setup = try await Setup(self, mode: mode, sessions: [session])
      setup.fixture.chat.selectSession(id: session.id)
      try await waitForUI("the chat", in: setup.shell.view) { setup.fixture.chat.messages.count == 8 }
      setup.provider.behavior = .hold
      try await setup.send("/compact ")
      XCTAssertEqual(setup.fixture.screen.draft, "")
      try await waitForUI("\(mode): the summary", in: setup.shell.view) {
        setup.fixture.engine.requestCount + setup.provider.sends.values.count == 1
      }
      XCTAssertEqual(setup.fixture.engine.requestCount, mode == .local ? 1 : 0)
      XCTAssertEqual(setup.fixture.chat.messages.count, 8, "Not sent as a message")
      await setup.fixture.chat.stopStreaming()?.value
    }
  }

  // MARK: Trying again

  /// A question that failed before it landed stays in the field, and Try again sends it as it was: with
  /// its dismissed command and picture, on this Mac if it failed here, whatever the mode is now.
  func testTryAgainSendsWhatFailed() async throws {
    for hasPicture in [false, true] {
      for changesMode in [false, true] where !(hasPicture && changesMode) {
        let name = "picture \(hasPicture), mode changed \(changesMode)"
        let setup = try await Setup(self)
        setup.fixture.engine.preparationError = Failure()
        if hasPicture { try await setup.attachPicture() }
        try await setup.type(Self.thoughtful)
        try await setup.dismiss("think")
        setup.pressReturn()
        try await waitForUI("\(name): the failure", in: setup.shell.view) { setup.fixture.chat.failure != nil }
        XCTAssertEqual(setup.fixture.screen.draft, Self.thoughtful, name)
        XCTAssertEqual(setup.fixture.screen.attachment != nil, hasPicture, name)
        XCTAssertFalse(setup.shell.shows("Recognized think"), "\(name): still dismissed")
        if changesMode { try await setup.choose("Cloud") }
        setup.fixture.engine.preparationError = nil
        try await setup.shell.press("Try again")
        try await setup.waitForLocalRequest()
        setup.fixture.engine.finish()
        try await waitForUI("\(name): the reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 }
        XCTAssertEqual(setup.fixture.chat.messages.first?.content, Self.thoughtful, name)
        XCTAssertNil(setup.fixture.chat.messages.first?.extendedThinking, name)
        XCTAssertEqual(setup.fixture.chat.messages.first?.turnKind, hasPicture ? .screen : .chat, name)
        XCTAssertEqual(setup.provider.sends.values, [], name)
        XCTAssertEqual(setup.fixture.screen.draft, "", name)
        XCTAssertNil(setup.fixture.screen.attachment, name)
      }
    }
  }

  /// Once something else is in the field, the failure doesn't offer to send that: what failed is set
  /// aside, and once put back it can be tried again.
  func testTryAgainNeverSendsAnotherDraft() async throws {
    let setup = try await Setup(self)
    setup.fixture.engine.holdPreparation()
    try await setup.send("Why is the sky blue?")
    try await waitForUI("preparing", in: setup.shell.view) { setup.fixture.engine.isHoldingPreparation }
    setup.fixture.screen.draft = "Something else"
    setup.fixture.engine.preparationError = Failure()
    setup.fixture.engine.releasePreparation()
    try await waitForUI("the failure", in: setup.shell.view) { setup.fixture.chat.failure != nil && setup.shell.find("Restore draft") != nil }
    XCTAssertNil(setup.shell.find("Try again"), "It would send something else")
    XCTAssertEqual(setup.fixture.screen.draft, "Something else")
    XCTAssertEqual(setup.fixture.screen.heldDraft?.text, "Why is the sky blue?")
    setup.fixture.engine.preparationError = nil
    try await setup.shell.press("Restore draft")
    try await setup.shell.press("Try again")
    try await setup.waitForLocalRequest()
    XCTAssertEqual(setup.fixture.engine.lastRequest?.prompt, "Why is the sky blue?")
    setup.fixture.engine.finish()
    try await waitForUI("the reply", in: setup.shell.view) { setup.fixture.chat.messages.count == 2 }
  }

  /// A question that failed in the cloud goes there again, or to this Mac, and never takes the field's draft.
  func testACloudFailureIsTriedAgainThereOrHere() async throws {
    for answer in ["Try again", "Answer on this Mac"] {
      let setup = try await Setup(self, mode: .cloud)
      setup.provider.behavior = .fail
      try await setup.send("Why is the sky blue?")
      try await waitForUI("the failure", in: setup.shell.view) { setup.fixture.chat.failure != nil }
      XCTAssertEqual(setup.fixture.screen.draft, "", "It's in the chat")
      setup.fixture.screen.draft = "Something else"
      setup.provider.behavior = .answer
      try await setup.shell.press(answer)
      if answer == "Try again" {
        try await waitForUI("the cloud's reply", in: setup.shell.view) { setup.fixture.chat.messages.last?.content == "Answered." }
        XCTAssertEqual(setup.provider.sends.values, Array(repeating: "anthropic claude-sonnet-4-6 plain: Why is the sky blue?", count: 2))
        XCTAssertEqual(setup.fixture.engine.requestCount, 0)
      } else {
        try await setup.waitForLocalRequest()
        XCTAssertEqual(setup.fixture.engine.lastRequest?.prompt, "Why is the sky blue?")
        XCTAssertEqual(setup.provider.sends.values.count, 1)
        setup.fixture.engine.finish()
      }
      XCTAssertEqual(setup.fixture.screen.draft, "Something else")
    }
  }

  /// Words that recognize `/think`, which the older path shows a dismissable command for.
  static let thoughtful = "Think carefully about the tides."

  private struct Failure: Error {}

  // MARK: The setup

  /// A shell whose models, captures and reading of pictures are scripted, with an Anthropic key.
  @MainActor
  final class Setup {
    static let model = LocalModel(id: "fixture", displayName: "Fixture 8B", fileURL: URL(fileURLWithPath: "/tmp/enigma-main-fixture.gguf"))
    static let readable = ScreenOCRResult(text: "The tide table for the harbour lists two high tides and two low tides today.", confidence: 0.95)

    let fixture: Fixture
    let shell: UnshownWindow
    let settings: ScreenSettings
    let provider = SenderTestProvider()
    let capture = SenderTestCapture()
    let tools: NativeScriptedInference
    /// Each request to open the panel's chat in the window.
    let openings = LockedStrings()

    init(_ test: XCTestCase, mode: ChatMode = .local, model: LocalModel? = Setup.model, hasKey: Bool = true, isNative: Bool = false,
         isPanel: Bool = false, reads: ScreenOCRResult = Setup.readable, reading: Gate? = nil, sessions: [ChatSession] = [],
         messagesAccess: @escaping @Sendable () throws -> Void = {}) async throws {
      tools = NativeScriptedInference(steps: [.text("Local answer.")])
      fixture = try await Fixture(test: test, model: model, sessions: sessions, messagesAccess: messagesAccess,
        nativeToolsEnabled: isNative, toolInference: tools,
        cloudProviders: CloudProviderRegistry(openAI: provider, anthropic: provider, chatGPT: provider, gemini: provider, claudeCode: provider),
        capture: capture, ocr: SenderTestReader(result: reads, gate: reading))
      if hasKey { try fixture.credentials.setAPIKey("fixture", for: .anthropic) }
      fixture.cloud.preferredProvider = .anthropic
      fixture.cloud.preferredModelID = "claude-sonnet-4-6"
      fixture.start.mode = mode
      settings = ScreenSettings(defaults: fixture.defaults)
      shell = try await test.makeShell(fixture, isPanel: isPanel, screenSettings: settings)
      let observer = NotificationCenter.default.addObserver(forName: .selectionChatOpenInWindowRequested, object: nil, queue: nil) { [openings] _ in
        openings.append("opened")
      }
      test.addTeardownBlock { @MainActor [capture] in
        NotificationCenter.default.removeObserver(observer)
        capture.finish()
      }
    }

    var editor: SlashCommandTextView? { composerEditor(in: shell.view) }
    var detailsAreOpen: Bool { shell.shows("Selection details panel") }

    func type(_ draft: String) async throws {
      fixture.screen.draft = draft
      try await waitForUI("the draft", in: shell.view) { editor?.string == draft }
    }

    /// Return in the message field.
    func pressReturn() { editor?.submit?() }

    func send(_ draft: String) async throws {
      try await type(draft)
      pressReturn()
    }

    func dismiss(_ command: String) async throws {
      try await waitForUI("the recognized command", in: shell.view) { shell.shows("Recognized \(command)") }
      try await shell.press("Recognized command: \(command)")
      try await waitForUI("dismissed", in: shell.view) { !shell.shows("Recognized \(command)") }
    }

    func choose(_ mode: String) async throws {
      try await shell.press("Mode and model")
      try await waitForUI("the open menu", in: shell.view) { shell.shows("Menu item \(mode)") }
      try await shell.pressMenuItem(mode)
      try await waitForUI("the menu closed", in: shell.view) { !shell.shows("Menu item \(mode)") }
    }

    func attachPicture() async throws {
      await fixture.screen.attach(imageData: try ScreenCaptureTests.png())
      try await waitForUI("the picture", in: shell.view) { fixture.screen.attachment != nil && !fixture.screen.isBusy }
    }

    /// Presses `answer` on the sheet that asks about uploads, once it takes answers.
    func answerSheet(_ answer: String) async throws {
      let sheet = try XCTUnwrap(shell.sheet?.contentView)
      func button() -> UnshownWindow.Element? { shell.elements(in: sheet).first { $0.label == answer } }
      try await waitForUI(answer, in: sheet) { button() != nil }
      try await Task.sleep(for: .seconds(1))
      XCTAssertEqual(button()?.object.accessibilityPerformPress?(), true, answer)
      try await waitForUI("the sheet gone", in: shell.view) { shell.sheet == nil }
    }

    func waitForLocalRequest(_ count: Int = 1, file: StaticString = #filePath, line: UInt = #line) async throws {
      try await waitForUI("request \(count) on this Mac", in: shell.view, file: file, line: line) { fixture.engine.requestCount == count }
    }

    /// Nothing reached a model, the panel stayed, and `draft` is in the field.
    func expectNothingSent(draft: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) async throws {
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(20))
        shell.view.layoutSubtreeIfNeeded()
      }
      XCTAssertEqual(fixture.engine.requestCount, 0, name, file: file, line: line)
      XCTAssertEqual(provider.sends.values, [], name, file: file, line: line)
      let asked = await tools.requests.count
      XCTAssertEqual(asked, 0, name, file: file, line: line)
      XCTAssertNil(fixture.chat.activeRequest, name, file: file, line: line)
      XCTAssertTrue(fixture.chat.messages.isEmpty, name, file: file, line: line)
      XCTAssertEqual(openings.values, [], name, file: file, line: line)
      XCTAssertEqual(fixture.screen.draft, draft, name, file: file, line: line)
    }
  }
}

/// A cloud provider that records where each request went, how, and whether a picture went with it.
final class SenderTestProvider: ChatProvider, ToolCallingChatProvider, @unchecked Sendable {
  enum Behavior { case answer, fail, hold }
  let sends = LockedStrings()
  private let lock = NSLock()
  private var current = Behavior.answer
  var behavior: Behavior {
    get { lock.withLock { current } }
    set { lock.withLock { current = newValue } }
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { reply("plain", request) }
  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    reply(toolbox is MessagesTools ? "messages" : "native", request)
  }

  private func reply(_ way: String, _ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    sends.append("\(request.route.providerID) \(request.route.modelID) \(way): \(request.messages.last?.content ?? "")"
                 + (request.image == nil ? "" : " [picture]"))
    let behavior = behavior
    return AsyncThrowingStream {
      switch behavior {
      case .answer: $0.yield(.token("Answered.")); $0.yield(.completed); $0.finish()
      case .fail: $0.finish(throwing: CloudProviderError.timedOut)
      case .hold: break
      }
    }
  }
}

/// Captures that can be held open, given up or denied.
@MainActor
final class SenderTestCapture: ScreenCapturing {
  var isDenied = false
  var isGivenUp = false
  var holds = false
  private(set) var taken: [String] = []
  private var held: CheckedContinuation<Void, Never>?
  var isHolding: Bool { held != nil }

  func prepareForCapture() throws { if isDenied { throw ScreenCaptureError.permissionDenied } }
  func capture() async throws -> NSImage? { await take("region") }
  func captureDesktop() async throws -> NSImage? { await take("desktop") }
  func finish() {
    held?.resume()
    held = nil
  }

  private func take(_ kind: String) async -> NSImage? {
    taken.append(kind)
    if holds { await withCheckedContinuation { held = $0 } }
    return isGivenUp ? nil : (try? ScreenCaptureTests.png()).flatMap(NSImage.init(data:))
  }
}

struct SenderTestReader: ScreenOCRReading {
  let result: ScreenOCRResult
  /// Holds the read until it's opened.
  var gate: Gate?
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    await gate?.wait()
    return result
  }
}
