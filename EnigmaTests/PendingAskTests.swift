import XCTest
@testable import Enigma

@MainActor
final class PendingAskTests: XCTestCase {
  private struct Question: Identifiable, Equatable, Sendable {
    let id = UUID()
    var text = "May I?"
  }
  private typealias Ask = PendingAsk<Question, String>
  private var shown: [Question?] = []

  private func makeAsk(delay: Duration = .zero) -> Ask { Ask(grantDelay: delay) { [weak self] in self?.shown.append($0) } }
  private var open: Question? { shown.last ?? nil }

  private func asking(_ question: Question, _ ask: Ask) async -> Task<String?, Never> {
    let task = Task { await ask.ask(question) }
    while open != question { await Task.yield() }
    return task
  }

  func testAnAnswerEndsTheWaitOnceAndTakesTheCardAway() async {
    let ask = makeAsk(), question = Question()
    let waiting = await asking(question, ask)
    XCTAssertTrue(ask.answer("yes", to: question.id, allows: true))
    XCTAssertFalse(ask.answer("no", to: question.id, allows: false), "Answered already")
    ask.close()
    let answer = await waiting.value
    XCTAssertEqual(answer, "yes")
    XCTAssertEqual(shown, [question, nil])
  }

  func testStoppingEndsTheWaitWithNoAnswer() async {
    let ask = makeAsk(), cancelled = Question(), closed = Question()
    let first = await asking(cancelled, ask)
    first.cancel()
    let firstAnswer = await first.value
    XCTAssertNil(firstAnswer)
    XCTAssertNil(open)
    let second = await asking(closed, ask)
    ask.close()
    let secondAnswer = await second.value
    XCTAssertNil(secondAnswer)
    XCTAssertEqual(shown, [cancelled, nil, closed, nil])
    let stopped = Task { () -> String? in
      withUnsafeCurrentTask { $0?.cancel() }
      return await ask.ask(Question())
    }
    let never = await stopped.value
    XCTAssertNil(never)
    XCTAssertEqual(shown.count, 4, "No card for a request that was stopped before it asked")
  }

  func testASecondQuestionIsRefusedWhileOneIsOpen() async {
    let ask = makeAsk(), first = Question()
    let waiting = await asking(first, ask)
    let refused = await ask.ask(Question())
    XCTAssertNil(refused)
    XCTAssertEqual(open, first)
    ask.answer("yes", to: first.id, allows: true)
    let answer = await waiting.value
    XCTAssertEqual(answer, "yes")
  }

  /// The next question opens before the last one's click, cancellation and Stop arrive.
  func testNothingMeantForOneQuestionReachesTheNext() async {
    let ask = makeAsk(), first = Question(), second = Question()
    let one = await asking(first, ask)
    let two = Task { await ask.ask(second) }
    ask.close()
    one.cancel()
    let firstAnswer = await one.value
    XCTAssertNil(firstAnswer)
    for _ in 0..<20 { await Task.yield() }
    XCTAssertEqual(open, second)
    XCTAssertFalse(ask.answer("yes", to: first.id, allows: true))
    XCTAssertFalse(ask.answer("no", to: first.id, allows: false))
    XCTAssertEqual(open, second)
    ask.answer("yes", to: second.id, allows: true)
    let secondAnswer = await two.value
    XCTAssertEqual(secondAnswer, "yes")
  }

  func testAllowingWaitsAMomentAndDecliningNeverDoes() async {
    let ask = makeAsk(delay: .seconds(600)), question = Question()
    let waiting = await asking(question, ask)
    XCTAssertFalse(ask.answer("yes", to: question.id, allows: true))
    XCTAssertEqual(open, question)
    XCTAssertTrue(ask.answer("no", to: question.id, allows: false))
    let answer = await waiting.value
    XCTAssertEqual(answer, "no")
  }

  func testAQuestionEndsWithTheCallItWaitsIn() async {
    let ask = makeAsk(), question = Question()
    let answer = await ToolDeadline.$current.withValue(.now + .milliseconds(50)) { await ask.ask(question) }
    XCTAssertNil(answer)
    XCTAssertEqual(shown, [question, nil])
    XCTAssertFalse(ask.answer("yes", to: question.id, allows: true), "Nobody waits for it any more")
    let late = await ToolDeadline.$current.withValue(.now) { await ask.ask(Question()) }
    XCTAssertNil(late)
    XCTAssertEqual(shown.count, 2, "Out of time, so no card opens")
    // The limit of the call before is gone with it.
    let next = Question(), waiting = await asking(next, ask)
    try? await Task.sleep(for: .milliseconds(80))
    XCTAssertEqual(open, next)
    ask.close()
    _ = await waiting.value
  }

  /// Whoever is shown the card may close it at once, as a Stop does.
  func testAQuestionClosedAsItOpensLeavesNoCard() async {
    var ask: Ask!
    var card: Question?
    ask = Ask { question in
      if question != nil { ask.close() }
      card = question
    }
    let answer = await ask.ask(Question())
    XCTAssertNil(answer)
    XCTAssertNil(card)
  }
}
