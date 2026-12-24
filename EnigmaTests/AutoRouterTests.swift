import Foundation
import XCTest
@testable import Enigma

final class AutoRouterTests: XCTestCase {
  func testDemandingNaturalLanguagePromptsRouteToCloud() {
    let prompts = [
      "Design a fault-tolerant payment system that handles duplicate events and regional outages.",
      "Evaluate whether our expansion assumptions are internally consistent.",
      "Solve this problem: two trains leave opposite ends of a 300 km track at different speeds.",
      "Compare these three business strategies, assess their risks, and recommend the best option.",
      "Explain in depth how quantum tunnelling differs from classical motion.",
      "Create a comprehensive migration plan with dependencies, budget constraints, and rollback criteria.",
      "Calculate the probability of drawing three red balls without replacement.",
      "Which option is best given the trade-offs between reliability, cost, and performance?",
      "Think deeply about this question and challenge the assumptions before answering.",
      "Give me step–by–step reasoning for this decision.",
    ]
    for prompt in prompts {
      let decision = AutoRouter.decide(request(prompt: prompt))
      XCTAssertEqual(decision.route?.mode, .cloud, prompt)
      XCTAssertEqual(decision.reason, .requiresAdvancedReasoning, prompt)
    }
  }

  func testSimpleRequestsStillPreferLocal() {
    let prompts = [
      "Hi, how are you?",
      "Summarize this paragraph in three bullets.",
      "Make this email shorter and friendlier.",
      "Translate good morning into French.",
      "Explain why the sky is blue.",
      "Compare tea and coffee in one sentence.",
      "Write a story about a character called Eva.",
      "Tell me about the designer of this chair.",
    ]
    for prompt in prompts {
      let decision = AutoRouter.decide(request(prompt: prompt))
      XCTAssertEqual(decision.route?.mode, .local, prompt)
      XCTAssertEqual(decision.reason, .localPreferred, prompt)
    }
  }

  func testDetailedMultiRequirementPromptRoutesToCloudWithoutExactTriggerPhrases() {
    let prompt = """
      Help me choose between keeping our current supplier and switching to a new one.
      The current supplier has reliable delivery but charges more, requires a large
      minimum order, and only accepts payment in advance. The new supplier offers a
      lower unit price and smaller orders, but has a longer lead time and has never
      worked with our team. We only have enough cash for two months of inventory,
      and missing deliveries would put our largest customer at risk. Account for
      the effect of each option on working capital, service quality, and our ability
      to recover if something goes wrong. Include the assumptions behind your answer
      and tell me which missing facts could change it. Give me a recommendation
      with a practical sequence of next steps that our small team could carry out.
      """
    let decision = AutoRouter.decide(request(prompt: prompt))
    XCTAssertEqual(decision.route?.mode, .cloud)
    XCTAssertEqual(decision.reason, .requiresAdvancedReasoning)
    // The free pool reads this to keep Gemini's free tier out of Auto (F34).
    XCTAssertEqual(decision.route?.isAuto, true)
  }

  func testAutoMarkSurvivesTheSearchReroute() {
    let decision = AutoRouter.decide(AutoRouter.Request(
      webSearchEnabled: true,
      prompt: "Write a Swift function that parses ISO dates and debug its stack trace",
      contextMessages: [], localModel: localModel, cloud: cloud))
    XCTAssertEqual(decision.route?.mode, .cloud)
    XCTAssertEqual(decision.route?.isAuto, true)
  }

  func testLengthAloneDoesNotEscalateAnOrdinarySummary() {
    let decision = AutoRouter.decide(request(
      prompt: "Summarize this passage: " + String(repeating: "The garden is green. ", count: 60)
    ))
    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertEqual(decision.reason, .localPreferred)
  }

  func testComplexityDoesNotOverrideDisconnectedCloud() {
    let prompt = "This is private. Design a resilient payment system and evaluate its failure modes."
    let decision = AutoRouter.decide(AutoRouter.Request(
      prompt: prompt,
      contextMessages: [],
      localModel: localModel,
      cloud: nil
    ))
    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertFalse(decision.route?.usesNetwork ?? true)
    XCTAssertEqual(decision.reason, .cloudUnavailable)
  }

  func testOrdinaryWritingPrefersTheLowestLatencyLocalRoute() {
    let decision = AutoRouter.decide(request(prompt: "Draft a warm thank-you note."))

    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertFalse(decision.route?.usesNetwork ?? true)
    XCTAssertEqual(decision.reason, .localPreferred)
  }

  func testCloudDisconnectedSkipsAutomaticClassificationAndFallsBackToLocal() {
    // Each of these prompts would pick the cloud, or ask for /search, if it were examined.
    for prompt in ["Write Swift code.", "Evaluate this strategy.", "Search the web for the latest news."] {
      let unclassified = AutoRouter.decide(AutoRouter.Request(
        prompt: prompt, contextMessages: [], localModel: localModel, cloud: nil))
      XCTAssertEqual(unclassified, AutoRouter.localFallback(localModel: localModel), prompt)
    }

    let decision = AutoRouter.localFallback(localModel: localModel)

    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertEqual(decision.reason, .cloudUnavailable)
  }

  func testCodingAndComplexReasoningRouteToCloud() {
    let coding = AutoRouter.decide(request(prompt: "Implement this Swift function and debug the stack trace."))
    let reasoning = AutoRouter.decide(request(prompt: "Perform a root cause analysis and analyze the tradeoffs."))

    XCTAssertEqual(coding.route?.mode, .cloud)
    XCTAssertEqual(coding.reason, .requiresCoding)
    XCTAssertEqual(reasoning.route?.mode, .cloud)
    XCTAssertEqual(reasoning.reason, .requiresAdvancedReasoning)
  }

  func testContextBeyondTheLocalLimitRoutesToCloud() {
    var small = localModel
    small.runtimeContextWindow = 600
    let decision = AutoRouter.decide(AutoRouter.Request(
      prompt: String(repeating: "a", count: 1_000), contextMessages: [], localModel: small, cloud: cloud
    ))

    XCTAssertEqual(decision.route?.mode, .cloud)
    XCTAssertEqual(decision.reason, .exceedsLocalContext)
  }

  func testPrivacyWordingDoesNotOverrideAutoRouting() {
    let prefixes = [
      "Private information.", "This is private.", "Keep this private.",
      "Do not send this.", "Don't send this.", "Do not share this.",
      "Don't share this.", "Confidential.", "Sensitive personal information.",
    ]
    let prompts = [
      "Draft a warm thank-you note.",
      "Write Swift code for it.",
      "Evaluate the assumptions behind this strategy.",
      "Search the web for the latest news.",
    ]
    for prompt in prompts {
      let expected = AutoRouter.decide(request(prompt: prompt))
      for prefix in prefixes {
        let decision = AutoRouter.decide(request(prompt: prefix + " " + prompt))
        XCTAssertEqual(decision, expected, prefix + " " + prompt)
      }
    }
  }

  func testPrivateWordingDoesNotRequireALocalModelInAuto() {
    let decision = AutoRouter.decide(AutoRouter.Request(
      prompt: "This is private information. Draft a warm thank-you note.",
      contextMessages: [],
      localModel: nil,
      cloud: cloud
    ))

    XCTAssertEqual(decision.route?.mode, .cloud)
    XCTAssertEqual(decision.reason, .noLocalModel)
    XCTAssertTrue(decision.route?.usesNetwork ?? false)
    XCTAssertNil(decision.limitation)
  }

  func testWebRequestAsksForSearch() {
    let decision = AutoRouter.decide(request(prompt: "Search the web for the latest news."))
    XCTAssertNil(decision.route)
    XCTAssertEqual(decision.limitation, .unavailableCapability(.webSearch))
    XCTAssertEqual(decision.reason, .requiresWebSearch)
  }

  /// F35 CP0: Auto's cloud check counts the system prompt, as the request will.
  func testCloudContextCheckCountsTheSystemPrompt() throws {
    let prompt = CloudContext.promptTokens(provider: .openAI, toolbox: nil)
    let room = ModelContextPolicy.cloud(provider: .openAI, modelID: "cloud-model", promptTokens: prompt).availableInputTokens
    let wrapper = try CloudContext.encodedMessages([ChatMessage(role: .user, content: "")]).count
    // One estimated token more than the room left after the prompt, and well within the room without it.
    let fits = AutoRouter.decide(request(prompt: String(repeating: "x", count: 3 * room - wrapper), cloud: cloud))
    XCTAssertEqual(fits.reason, .exceedsLocalContext)
    XCTAssertEqual(fits.route?.mode, .cloud)
    let over = AutoRouter.decide(request(prompt: String(repeating: "x", count: 3 * room + 3 - wrapper), cloud: cloud))
    XCTAssertNil(over.route)
    XCTAssertEqual(over.limitation, .unavailableCapability(.largerContext))
  }

  func testLongHistoryIsTrimmableButOversizedCurrentPromptIsRejected() {
    let longHistory = [
      ChatMessage(role: .user, content: String(repeating: "x", count: 210_000)),
      ChatMessage(role: .assistant, content: "answer"),
    ]
    let decision = AutoRouter.decide(AutoRouter.Request(
      prompt: "Continue", contextMessages: longHistory, localModel: localModel, cloud: cloud
    ))
    XCTAssertEqual(decision.route?.mode, .cloud)
    XCTAssertEqual(decision.reason, .exceedsLocalContext)
    let rejected = AutoRouter.decide(request(prompt: String(repeating: "x", count: 210_000)))
    XCTAssertNil(rejected.route)
    XCTAssertEqual(rejected.limitation, .unavailableCapability(.largerContext))
  }

  /// F35 CP3 (owner, 2026-11-03): a long chat is compacted on this Mac, so it stays local, but Auto
  /// keeps the latest exchange whole: the newest turn, the summary and the current message must fit.
  func testOlderTurnsStayLocalButTheNewestTurnAndTheSummaryMustFit() {
    let big = String(repeating: "x", count: 30_000)
    let older = (0..<6).flatMap { _ in
      [ChatMessage(role: .user, content: big), ChatMessage(role: .assistant, content: "answer")]
    }
    let recent = (0..<2).flatMap { _ in
      [ChatMessage(role: .user, content: "short"), ChatMessage(role: .assistant, content: "answer")]
    }
    var request = AutoRouter.Request(prompt: "Continue", contextMessages: older + recent,
                                     localModel: localModel, cloud: cloud)
    XCTAssertEqual(AutoRouter.decide(request).route?.mode, .local)
    request.summary = String(repeating: "s", count: 200_000)
    XCTAssertEqual(AutoRouter.decide(request).reason, .exceedsLocalContext, "The summary goes with the request")
    let newest = AutoRouter.Request(prompt: "Continue", contextMessages: recent + older.suffix(4),
                                    localModel: localModel, cloud: cloud)
    XCTAssertEqual(AutoRouter.decide(newest).reason, .exceedsLocalContext, "The newest turn always goes")
  }

  /// A chat that fits whole stays local: the compacted estimate only matters when it doesn't.
  func testAChatThatFitsWholeStaysLocal() {
    let available = ContextBudget(contextWindow: localModel.contextWindow,
                                  outputTokens: ModelContextPolicy.localOutputTokens, overheadTokens: 256).availableInputTokens
    let history = [
      ChatMessage(role: .user, content: "Hi"), ChatMessage(role: .assistant, content: "Hello"),
      ChatMessage(role: .user, content: String(repeating: "x", count: Int(Double(available) * AutoRouter.localFitFraction) * 3 - 200)), ChatMessage(role: .assistant, content: "OK"),
    ]
    let decision = AutoRouter.decide(AutoRouter.Request(prompt: "Continue", contextMessages: history,
                                                        localModel: localModel, cloud: cloud))
    XCTAssertEqual(decision.route?.mode, .local)
  }

  /// Counted in tokens, as local requests are, not in bytes: 10 KB of English easily fits 8K.
  func testSizeIsCountedInTokensAgainstTheRoomTheLocalRouteHas() {
    var small = localModel
    small.runtimeContextWindow = 8_192
    func decide(bytes: Int, room: Int? = nil) -> AutoRouter.Decision {
      let text = String(String(repeating: "The quarterly report covers revenue. ", count: bytes / 37 + 1).prefix(bytes))
      return AutoRouter.decide(AutoRouter.Request(prompt: text, question: "Summarize it", contextMessages: [],
                                                  localModel: small, localInputTokens: room,
                                                  cloud: cloud))
    }
    XCTAssertEqual(decide(bytes: 10_000).route?.mode, .local)
    XCTAssertEqual(decide(bytes: 24_000).reason, .exceedsLocalContext)
    XCTAssertEqual(decide(bytes: 10_000, room: 3_500).reason, .exceedsLocalContext, "Tools take some of the window")
    XCTAssertEqual(decide(bytes: 10_000, room: 4_500).route?.mode, .local)
  }

  /// Only the typed question asks for code or reasoning; words in the attached text don't.
  func testWordsInTheAttachedTextDoNotPickTheCloud() {
    let selection = "Write a function in Python, then analyze the stack trace and evaluate the design."
    func decide(_ question: String) -> AutoRouter.Decision {
      AutoRouter.decide(AutoRouter.Request(prompt: question + "\n\n" + selection, question: question,
                                           contextMessages: [], localModel: localModel, cloud: cloud))
    }
    XCTAssertEqual(decide("What does this mean?").route?.mode, .local)
    XCTAssertEqual(decide("Rewrite this in Swift").reason, .requiresCoding)
    XCTAssertEqual(decide("Analyze this").reason, .requiresAdvancedReasoning)
  }

  func testCodingWordsMatchWholeWordsOnly() {
    for prompt in ["Reply swiftly and politely.", "Tell me about pythons.", "What are implements used for?"] {
      XCTAssertEqual(AutoRouter.decide(request(prompt: prompt)).route?.mode, .local, prompt)
    }
    for prompt in ["Show me a Swift function", "a SwiftUI view with a list", "Is this python3?", "Help me debug", "Write code.",
                   "Read these stack traces", "Two regular expressions for dates"] {
      XCTAssertEqual(AutoRouter.decide(request(prompt: prompt)).reason, .requiresCoding, prompt)
    }
  }

  func testOfflineAutoUsesTheLocalModelWhenThereIsOne() {
    XCTAssertNil(AutoRouter.reachableCloud(cloud, isOffline: true, localModel: localModel))
    XCTAssertEqual(AutoRouter.reachableCloud(cloud, isOffline: true, localModel: nil), cloud)
    XCTAssertEqual(AutoRouter.reachableCloud(cloud, isOffline: false, localModel: localModel), cloud)
    XCTAssertEqual(AutoRouter.reachableCloud(cloud, isOffline: false, localModel: nil), cloud)
  }

  private let localModel = LocalModel(
    id: "local-model",
    displayName: "Local Model",
    fileURL: URL(fileURLWithPath: "/tmp/local-model.gguf")
  )

  private let cloud = AutoRouter.CloudConfiguration(
    provider: .openAI,
    modelID: "cloud-model"
  )

  private func request(
    prompt: String,
    cloud: AutoRouter.CloudConfiguration? = nil
  ) -> AutoRouter.Request {
    AutoRouter.Request(
      prompt: prompt,
      contextMessages: [],
      localModel: localModel,
      cloud: cloud ?? self.cloud
    )
  }
}

// F32 CP4: a model that searches with its own tools never blocks or reroutes a lookup.
extension AutoRouterTests {
  func testAutoDoesNotBlockSearchWhenModelChooses() {
    let local = LocalModel(id: "local-model", displayName: "Local Model", fileURL: URL(fileURLWithPath: "/tmp/local-model.gguf"))
    let cloud = AutoRouter.CloudConfiguration(provider: .openAI, modelID: "cloud-model")
    for prompt in ["Search the web for the latest news.", "What is the current price of gold?", "Look this up for me: tide times"] {
      let blocked = AutoRouter.decide(AutoRouter.Request(prompt: prompt, contextMessages: [],
                                                         localModel: local, cloud: cloud))
      XCTAssertEqual(blocked.reason, .requiresWebSearch, prompt)
      let chosen = AutoRouter.decide(AutoRouter.Request(prompt: prompt, contextMessages: [],
                                                        localModel: local, cloud: cloud, modelChoosesSearch: true))
      XCTAssertNotNil(chosen.route, prompt)
      XCTAssertNil(chosen.limitation, prompt)
      XCTAssertNotEqual(chosen.reason, .requiresWebSearch, prompt)
      XCTAssertEqual(chosen.route?.mode, .local, "\(prompt): nothing else asks for the cloud")
    }
  }
}
