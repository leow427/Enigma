import XCTest
@testable import Enigma

/// The small types behind `ChatViewModel`: which states there are, and the moves between them.
@MainActor
final class ChatStateTypesTests: XCTestCase {
  private let route = Route(mode: .local, providerID: "local", modelID: "m", usesNetwork: false)

  private func request() -> ActiveRequest {
    let id = UUID()
    return ActiveRequest(id: id, route: route, modelDisplayName: "M", activity: AssistantActivity(id: id),
                         trace: RequestTrace(), mayHaveLeft: false, source: ([], nil))
  }

  func testWorkIsWhatTheWindowDraws() {
    let task = Task<Void, Never> {}
    var streaming = request()
    streaming.phase = .streaming
    let kept = ReplyFailure(message: "Offline.", isProblem: true)
    let cases: [(work: ChatWork, state: ChatViewModel.State, isBusy: Bool)] = [
      (.idle, .idle, false), (.failed(kept), .failed("Offline."), false), (.loadingModel(keeping: kept), .preparing, true),
      (.request(request()), .preparing, true), (.request(streaming), .streaming, true),
      (.tour(task, isWriting: false), .searching, true), (.tour(task, isWriting: true), .streaming, true),
    ]
    for (work, state, isBusy) in cases {
      XCTAssertEqual(work.state, state)
      XCTAssertEqual(work.isBusy, isBusy, "\(state)")
    }
    XCTAssertNil(ChatWork.loadingModel(keeping: kept).failure, "Its card waits until the model has loaded")
  }

  func testAFailureIsAboutOneMessage() {
    let (question, reply) = (UUID(), UUID())
    var failure = ReplyFailure(message: "No.", isProblem: true)
    XCTAssertNil(failure.questionID)
    XCTAssertFalse(failure.isDraft)
    failure.subject = .question(question, reply: reply)
    XCTAssertEqual([failure.questionID, failure.replyID], [question, reply])
    XCTAssertFalse(failure.isDraft)
    failure.subject = .draft
    XCTAssertTrue(failure.isDraft)
    XCTAssertNil(failure.questionID)
  }

  func testOnlyAChatOpenedWithoutPrivacyIsSaved() {
    let id = UUID()
    XCTAssertEqual(SpecialChat.ghost(id).temporaryID, id)
    XCTAssertNil(SpecialChat.ghost(id).selectionID)
    for (place, isTemporary) in [(SpecialChat.Place.panel, true), (.window(isPrivate: true, isNews: true), true),
                                 (.window(isPrivate: false, isNews: true), false)] {
      var chat = SpecialChat.selection(id, place)
      XCTAssertEqual(chat.temporaryID, isTemporary ? id : nil)
      XCTAssertEqual(chat.selectionID, id)
      chat.forgetNews()
      XCTAssertEqual(chat.temporaryID, isTemporary ? id : nil, "The note's end doesn't change what is saved")
    }
  }

  func testWhatIsNotKnownToHaveStayedMayHaveLeft() {
    let (first, second) = (UUID(), UUID())
    var here = StayedHere()
    XCTAssertFalse(here.contains(first))
    here.insert(first)
    here.insert(second)
    here.mayHaveLeft([first], isUnsent: false)
    XCTAssertFalse(here.contains(first))
    XCTAssertTrue(here.contains(second))
    XCTAssertTrue(here.areUnsentHere)
    here.mayHaveLeft([], isUnsent: true)
    here.mayHaveLeft([], isUnsent: false)
    XCTAssertFalse(here.areUnsentHere, "It stays that way")
  }

  func testWarmUpRunsOneAtATimeAndNotTooOften() {
    let start = ContinuousClock.now
    var warmUp = WarmUp()
    func mayStart(_ model: String = "a", _ commands: Set<SlashCommand> = [], after seconds: Int = 1) -> Bool {
      warmUp.mayStart(modelID: model, commands: commands, now: start + .seconds(seconds))
    }
    XCTAssertTrue(mayStart())
    warmUp.start(modelID: "a", commands: [], now: start)
    XCTAssertTrue(warmUp.isRunning)
    XCTAssertFalse(mayStart("b", after: 60))
    warmUp.lookAgain(at: .init(text: "first", mode: .local, hasScreenshot: false))
    warmUp.lookAgain(at: .init(text: "latest", mode: .local, hasScreenshot: false))
    XCTAssertEqual(warmUp.end(modelID: "a", with: .ready)?.text, "latest")
    XCTAssertFalse(warmUp.isRunning)
    XCTAssertFalse(mayStart())
    XCTAssertTrue(mayStart(after: 10))
    XCTAssertTrue(mayStart("b"))
    XCTAssertTrue(mayStart("a", [.search]))
    warmUp.cool()
    XCTAssertTrue(mayStart(), "A title took the prompt cache")
    warmUp.start(modelID: "a", commands: [], now: start)
    XCTAssertNil(warmUp.end(modelID: "a", with: .busy))
    XCTAssertTrue(mayStart(), "Another request had the server, so nothing was read")
  }

  func testAModelThatFailedToWarmWaitsForTheNextSend() {
    var warmUp = WarmUp()
    warmUp.start(modelID: "a", commands: [])
    warmUp.cool()
    XCTAssertTrue(warmUp.isRunning)
    XCTAssertNil(warmUp.end(modelID: "a", with: .failed))
    XCTAssertFalse(warmUp.mayStart(modelID: "a", commands: []))
    XCTAssertTrue(warmUp.mayStart(modelID: "b", commands: []))
    warmUp.forgetFailure()
    XCTAssertTrue(warmUp.mayStart(modelID: "a", commands: []))
  }

  func testARevisionsCardIsHiddenOnlyWhileItPastesByItself() {
    func revision(automatic: Bool) -> SelectionRevision {
      SelectionRevision(id: UUID(), contextID: UUID(), text: "New", automatic: automatic)
    }
    var pasted = revision(automatic: true)
    XCTAssertTrue(pasted.automatic && pasted.isWaiting)
    pasted.apply()
    XCTAssertTrue(pasted.automatic && pasted.isApplying)
    pasted.applied(sent: true, problem: nil, startedByItself: true)
    XCTAssertTrue(pasted.automatic && pasted.isSent)
    pasted.showCard()
    XCTAssertTrue(pasted.automatic, "What is done stays as it was")

    var refused = revision(automatic: true)
    refused.apply()
    refused.showCard()
    XCTAssertEqual(refused.status, .applying(byItself: false), "The setting was turned off meanwhile")
    refused.applied(sent: false, problem: "No.", startedByItself: true)
    XCTAssertEqual(refused.status, .ready)
    XCTAssertEqual(refused.problem, "No.")

    var clicked = revision(automatic: false)
    clicked.apply()
    clicked.applied(sent: false, problem: "No.", startedByItself: false)
    XCTAssertEqual(clicked.status, .failed)
    XCTAssertTrue(clicked.isWaiting, "It can be tried again")
  }

  func testATitlesStageComesFromTheTitle() {
    var session = ChatSession()
    XCTAssertEqual(session.titleStage, .none)
    session.append(ChatMessage(role: .user, content: "Why is the sky blue?"))
    XCTAssertEqual(session.titleStage, .placeholder)
    session.title = "Sky colour"
    XCTAssertEqual(session.titleStage, .final)
  }

  func testASummaryCoversMessagesUpToItsLast() {
    let messages = (0..<3).map { ChatMessage(role: .user, content: "\($0)") }
    func summary(_ id: UUID) -> ChatSummary { ChatSummary(text: "", throughMessageID: id, createdAt: .now) }
    XCTAssertEqual(summary(messages[1].id).covered(in: messages), 2)
    XCTAssertNil(summary(UUID()).covered(in: messages))
  }
}
