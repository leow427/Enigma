import XCTest
@testable import Enigma

/// What a failed request's card says, and that it only says where the message is when that is known.
final class ReplyFailureTests: XCTestCase {
  private typealias Answer = ReplyFailure.Answer

  private func route(_ provider: CloudProviderID = .openAI, model: String = "gpt") -> Route {
    Route(mode: .cloud, providerID: provider.rawValue, modelID: model, usesNetwork: true)
  }

  private func failure(_ error: any Error, on provider: CloudProviderID = .openAI, hasText: Bool = false,
                       steps: [AssistantActivityEvent] = []) -> ReplyFailure {
    var activity = AssistantActivity(id: UUID())
    steps.forEach { activity.apply($0) }
    return ReplyFailure(error, context: .init(route: route(provider), hasText: hasText, activity: activity))
  }

  func testOfflineSaysTheMessageStayedOnlyWhenNothingWasSentBefore() {
    let offline = failure(CloudProviderError.offline)
    XCTAssertEqual(offline.sentence, "Couldn't reach OpenAI.")
    XCTAssertEqual(offline.trip, .notReached)
    XCTAssertEqual(offline.place, .init(staysHere: true, text: "Your message didn't leave this Mac."))
    XCTAssertEqual(offline.answers, [.onThisMac, .tryAgain])
    XCTAssertEqual(offline.spoken, "Couldn't reach OpenAI. Your message didn't leave this Mac. Check your internet connection.")
    XCTAssertTrue(offline.isProblem)
    // A search, a summary, or another model may already have had the words.
    for steps in [[.phase(.thinking), .phase(.searching), .phase(.thinking)], [.phase(.summarizing)], [.phase(.reconnecting)],
                  [.notice("Gemini 3.8 Flash is busy.")]] as [[AssistantActivityEvent]] {
      let later = failure(CloudProviderError.offline, steps: steps)
      XCTAssertEqual(later.sentence, "The connection to OpenAI was lost.")
      XCTAssertNil(later.trip, "\(steps)")
      XCTAssertNil(later.place, "\(steps)")
      XCTAssertEqual(later.note, "No reply arrived.")
    }
    let again = ReplyFailure(CloudProviderError.offline, context: .init(route: route(), mayHaveLeft: true))
    XCTAssertNil(again.place, "An earlier try may have sent it")
    let partial = failure(CloudProviderError.connectionLost, hasText: true)
    XCTAssertEqual(partial.trip, .brokeOff)
    XCTAssertEqual(partial.place, .init(staysHere: false, text: "OpenAI has your message."))
    XCTAssertNil(failure(CloudProviderError.connectionLost).place)
    XCTAssertNil(failure(CloudProviderError.timedOut).place)
  }

  func testEachCloudFailureHasItsWords() {
    let cases: [(CloudProviderError, CloudProviderID, String, ReplyFailure.Trip?, String?, [Answer], Bool)] = [
      (.authenticationFailed(.openAI), .openAI, "OpenAI didn't accept the API key.", .turnedAway,
       "OpenAI turned your message away.", [.openSettings], true),
      (.rateLimited(.anthropic), .anthropic, "Anthropic is limiting requests.", .turnedAway,
       "Anthropic turned your message away.", [.onThisMac, .tryAgain], false),
      (.rateLimited(.free), .free, "The free models are busy.", nil, nil, [.onThisMac, .tryAgain], false),
      (.quotaExhausted(.gemini, resetsAt: nil), .gemini, "Today's free limit is used up.", .turnedAway,
       "Gemini turned your message away.", [.onThisMac, .openSettings], false),
      (.quotaExhausted(.free, resetsAt: nil), .free, "Today's free limit is used up.", nil, nil, [.onThisMac, .openSettings], false),
      (.streamEndedUnexpectedly, .openAI, "OpenAI stopped before the reply was finished.", .brokeOff,
       "OpenAI has your message.", [.onThisMac, .tryAgain], true),
      (.invalidResponse, .openAI, "OpenAI sent something Enigma couldn't read.", .brokeOff, "OpenAI has your message.", [.tryAgain], true),
      (.requestFailed(statusCode: 500, message: "Overloaded"), .openAI, "The request failed (500).", .turnedAway,
       "It reached OpenAI.", [.tryAgain], true),
      (.missingAPIKey(.openAI), .openAI, "Add an API key for OpenAI to use it.", nil, "Nothing was sent.",
       [.onThisMac, .openSettings], false),
    ]
    for (error, provider, sentence, trip, place, answers, isProblem) in cases {
      let failure = failure(error, on: provider)
      XCTAssertEqual(failure.sentence, sentence)
      XCTAssertEqual(failure.trip, trip, sentence)
      XCTAssertEqual(failure.place?.text, place, sentence)
      XCTAssertEqual(failure.answers, answers, sentence)
      XCTAssertEqual(failure.isProblem, isProblem, sentence)
    }
    XCTAssertEqual(failure(CloudProviderError.requestFailed(statusCode: 500, message: "Overloaded")).note, "OpenAI said: “Overloaded”")
    XCTAssertEqual(failure(ReplyEndingError.empty, on: .chatGPT).sentence, "ChatGPT sent an empty reply.")
    let limit = failure(CloudProviderError.replyLimit(.openAI))
    XCTAssertEqual(limit.sentence, "OpenAI reached its reply limit before answering.")
    XCTAssertEqual(limit.place?.text, "OpenAI has your message.")
    XCTAssertEqual(ReplyFailure(ReplyEndingError.empty, context: .init(route: route(.free, model: FreeModelCatalog.applePCC))).destination, "Apple")
  }

  /// Codex and Claude Code can't say whether a message left.
  func testPlansSayOnlyWhatTheyKnow() {
    for error in [CodexError.disconnected, .timedOut, .server("Usage limit reached")] {
      let failure = failure(error, on: .chatGPT)
      XCTAssertNil(failure.trip, "\(error)")
      XCTAssertNil(failure.place, "\(error)")
      XCTAssertEqual(failure.answers, [.onThisMac, .tryAgain])
    }
    let signIn = failure(CodexError.notSignedIn, on: .chatGPT)
    XCTAssertEqual(signIn.sentence, "Sign in to ChatGPT to use your plan.")
    XCTAssertNil(signIn.place)
    XCTAssertFalse(signIn.isProblem)
    // Codex can refuse a file task before it sends anything.
    let refusedTask = failure(CloudProviderError.providerMessage("GPT-6 didn't work. Try again."), on: .chatGPT)
    XCTAssertNil(refusedTask.trip)
    XCTAssertNil(refusedTask.place)
    for error in [ReplyEndingError.empty, CloudProviderError.streamEndedUnexpectedly] as [any Error] {
      XCTAssertNil(failure(error, on: .chatGPT).place, "\(error)")
      XCTAssertNil(failure(error, on: .claudeCode).trip, "\(error)")
    }
    let partly = ReplyFailure(CloudProviderError.streamEndedUnexpectedly, context: .init(route: route(.chatGPT), hasText: true))
    XCTAssertEqual(partly.place?.text, "ChatGPT has your message.", "Part of a reply arrived")
    XCTAssertEqual(failure(CloudProviderError.providerMessage("No.")).place?.text, "It reached OpenAI.")
    XCTAssertNil(failure(ClaudeCodeError.notSignedIn, on: .claudeCode).place, "Claude Code can find out from the server")
  }

  func testALocalModelsFailureSaysNothingWasSentUnlessItSearched() {
    let local = Route(mode: .local, providerID: "local", modelID: "q", usesNetwork: false)
    let error = LocalInferenceError.bridgeFailure("It ran out of memory. Your draft has been kept.")
    var searched = AssistantActivity(id: UUID())
    searched.apply(.phase(.searching))
    let kept = ReplyFailure(error, context: .init(route: local, modelName: "Fixture 8B", isInChat: true, hasText: true))
    XCTAssertEqual(kept.sentence, "Fixture 8B couldn't answer.")
    XCTAssertEqual(kept.place, .nothingSent)
    XCTAssertEqual(kept.note, "It ran out of memory.", "The question is in the chat, so no draft was kept")
    XCTAssertEqual(kept.answers, [.chooseModel, .tryAgain])
    XCTAssertNil(ReplyFailure(error, context: .init(route: local, activity: searched)).place)
    XCTAssertEqual(ReplyFailure(error).note, "It ran out of memory. Your draft has been kept.")
    XCTAssertEqual(ReplyFailure(LocalInferenceError.noModelInstalled).answers, [.chooseModel])
  }

  func testRulesAndPlainMessages() {
    let rule = ReplyFailure(NativeToolsError.messageTextStays)
    XCTAssertEqual(rule.sentence, "This chat includes text from your messages.")
    XCTAssertEqual(rule.place, .nothingSent)
    XCTAssertEqual(rule.answers, [.newChat, .continueWithLocal])
    XCTAssertFalse(rule.isProblem)
    let plain = ReplyFailure(message: "gpt-5.6 didn't work. Try again.")
    XCTAssertEqual(plain.sentence, "gpt-5.6 didn't work.")
    XCTAssertEqual(plain.note, "Try again.")
    XCTAssertEqual(plain.spoken, "gpt-5.6 didn't work. Try again.")
    XCTAssertEqual(ReplyFailure(message: "It stopped").sentence, "It stopped")
  }

  /// The character only sags for a fault.
  func testLimitsAndRulesAreNotProblems() {
    let rules: [any Error] = [
      CodexError.server("You've hit your usage limit."), CodexError.refused("Rate limit reached"), CodexError.notInstalled,
      ClaudeCodeError.server("You've reached your limit."), ClaudeCodeError.exited(1, "Usage limit reached"),
      ChatContextError.oversizedPrompt(inputLimit: 10), ScreenRequestError.cloudUploadNotAllowed, ScreenRequestError.textOnlyModel,
      WebSearchError.noResults, WebSearchError.missingAPIKey, WebSearchError.invalidAPIKey, LocationError.unavailable, AgentToolError.stepLimit,
      FileModeError.contextExhausted, FileModeError.tooLarge, FileModeError.readOnly, CloudProviderError.replyLimit(.openAI),
    ]
    for error in rules { XCTAssertFalse(failure(error, on: .chatGPT).isProblem, "\(error)") }
    for error in [CodexError.disconnected, CodexError.server("It broke"), ClaudeCodeError.exited(1, nil), WebSearchError.unavailable] as [any Error] {
      XCTAssertTrue(failure(error, on: .chatGPT).isProblem, "\(error)")
    }
  }

  /// What would only fail the same way isn't offered.
  func testAnswersFitWhatIsMissing() {
    XCTAssertEqual(failure(LocationError.unavailable).answers, [.openPermissions])
    XCTAssertEqual(failure(WebSearchError.invalidAPIKey).answers, [.openSearchSettings])
    XCTAssertEqual(failure(WebSearchError.missingAPIKey).answers, [.openSearchSettings])
    XCTAssertEqual(ReplyFailure(WebSearchError.contextTooSmall, context: .init(route: route())).answers, [])
    let long = ChatContextError.oversizedPrompt(inputLimit: 10)
    XCTAssertEqual(ReplyFailure(long, context: .init(route: route())).answers, [])
    XCTAssertEqual(ReplyFailure(long, context: .init(route: route(), isInChat: true)).answers, [.tryAgain], "Another model may take it")
  }

  /// A server that hangs up after the request arrived; one that was never there.
  func testTheTransportKnowsWhetherARequestLeft() async throws {
    let server = try LoopbackListener(reply: Data())
    try await server.start()
    defer { server.stop() }
    func error(from origin: String) async throws -> CloudProviderError? {
      var request = URLRequest(url: try XCTUnwrap(URL(string: origin)))
      request.httpMethod = "POST"
      request.httpBody = Data("A question".utf8)
      do {
        for try await _ in URLSessionCloudTransport(privateConfiguration: .ephemeral).stream(for: request) {}
        return nil
      } catch { return normalizedCloudError(error) as? CloudProviderError }
    }
    let dropped = try await error(from: server.origin)
    XCTAssertEqual(dropped, .connectionLost)
    let refused = try await error(from: "http://127.0.0.1:1")
    XCTAssertEqual(refused, .offline)
  }

  func testARequestThatWasPartlySentDidNotStayHere() {
    for code in [URLError.Code.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed] {
      XCTAssertEqual((laterNetworkError(URLError(code)) as? URLError)?.code, .networkConnectionLost)
    }
    XCTAssertEqual((laterNetworkError(URLError(.notConnectedToInternet)) as? URLError)?.code, .networkConnectionLost)
    XCTAssertEqual((laterNetworkError(URLError(.timedOut)) as? URLError)?.code, .timedOut)
  }

  /// A connection that breaks once a request is on its way doesn't prove that nothing left.
  func testOnlyAFirstTryCanProveNothingLeft() {
    XCTAssertEqual(normalizedCloudError(URLError(.networkConnectionLost)) as? CloudProviderError, .connectionLost)
    XCTAssertEqual(normalizedCloudError(URLError(.cannotFindHost)) as? CloudProviderError, .offline)
    XCTAssertEqual(laterCloudError(URLError(.notConnectedToInternet)) as? CloudProviderError, .connectionLost)
    XCTAssertEqual(laterCloudError(CloudProviderError.timedOut) as? CloudProviderError, .timedOut)
    XCTAssertTrue(isOfflineFailure(CloudProviderError.connectionLost, isOffline: false))
  }
}
