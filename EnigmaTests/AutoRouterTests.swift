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
      selectedMode: .auto, webSearchEnabled: true,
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

  func testComplexityDoesNotOverrideLocalModeOrDisconnectedCloud() {
    let prompt = "This is private. Design a resilient payment system and evaluate its failure modes."
    let localDecision = AutoRouter.decide(request(selectedMode: .local, prompt: prompt))
    let disconnectedDecision = AutoRouter.decide(AutoRouter.Request(
      selectedMode: .auto,
      prompt: prompt,
      contextMessages: [],
      localModel: localModel,
      cloud: nil
    ))
    for decision in [localDecision, disconnectedDecision] {
      XCTAssertEqual(decision.route?.mode, .local)
      XCTAssertFalse(decision.route?.usesNetwork ?? true)
    }
    XCTAssertEqual(localDecision.reason, .explicitMode)
    XCTAssertEqual(disconnectedDecision.reason, .cloudUnavailable)
  }

  func testComplexityStillRequiresAnAvailableReasoningCapableModel() {
    let basicCloud = AutoRouter.CloudConfiguration(
      provider: .openAI,
      modelID: "basic-cloud-model",
      capabilities: .localDefault
    )
    let decision = AutoRouter.decide(request(
      prompt: "Evaluate the assumptions behind this strategy.", cloud: basicCloud
    ))
    let capableLocal = AutoRouter.ModelCapabilities(
      maximumContextTokens: 4_096,
      supportsCoding: false,
      supportsWebSearch: false,
      reasoningLevel: .advanced
    )
    let localDecision = AutoRouter.decide(request(
      prompt: "Evaluate the assumptions behind this strategy.",
      localCapabilities: capableLocal,
      cloud: basicCloud
    ))
    XCTAssertNil(decision.route)
    XCTAssertEqual(decision.limitation, .unavailableCapability(.advancedReasoning))
    XCTAssertEqual(localDecision.route?.mode, .local)
  }

  func testOrdinaryWritingPrefersTheLowestLatencyLocalRoute() {
    let decision = AutoRouter.decide(request(prompt: "Draft a warm thank-you note."))

    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertFalse(decision.route?.usesNetwork ?? true)
    XCTAssertEqual(decision.reason, .localPreferred)
  }

  func testExplicitModesOverrideAutoRouting() {
    let localDecision = AutoRouter.decide(request(selectedMode: .local, prompt: "Write Swift code."))
    let cloudDecision = AutoRouter.decide(request(selectedMode: .cloud, prompt: "Summarize this."))

    XCTAssertEqual(localDecision.route?.mode, .local)
    XCTAssertEqual(localDecision.reason, .explicitMode)
    XCTAssertEqual(cloudDecision.route?.mode, .cloud)
    XCTAssertEqual(cloudDecision.reason, .explicitMode)
  }

  func testCloudDisconnectedSkipsAutomaticClassificationAndFallsBackToLocal() {
    XCTAssertFalse(AutoRouter.shouldRun(for: .auto, cloud: nil))

    let decision = AutoRouter.localFallback(localModel: localModel)

    XCTAssertEqual(decision.route?.mode, .local)
    XCTAssertEqual(decision.reason, .cloudUnavailable)
  }

  func testLocalModeNeverRunsAutomaticClassification() {
    XCTAssertFalse(AutoRouter.shouldRun(for: .local, cloud: cloud))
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
    let localCapabilities = AutoRouter.ModelCapabilities(
      maximumContextTokens: 600,
      supportsCoding: false,
      supportsWebSearch: false,
      reasoningLevel: .basic
    )
    let decision = AutoRouter.decide(request(
      prompt: String(repeating: "a", count: 1_000),
      localCapabilities: localCapabilities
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
      selectedMode: .auto,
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

  func testWebRequestNeedsAWebCapableCloudModel() {
    let noWebDecision = AutoRouter.decide(request(prompt: "Search the web for the latest news."))
    let webCapabilities = AutoRouter.ModelCapabilities(
      maximumContextTokens: 128_000,
      supportsCoding: true,
      supportsWebSearch: true,
      reasoningLevel: .advanced
    )
    let webCloud = AutoRouter.CloudConfiguration(
      provider: .openAI,
      modelID: "web-model",
      capabilities: webCapabilities
    )
    let webDecision = AutoRouter.decide(request(
      prompt: "Search the web for the latest news.",
      cloud: webCloud
    ))

    XCTAssertNil(noWebDecision.route)
    XCTAssertEqual(noWebDecision.limitation, .unavailableCapability(.webSearch))
    XCTAssertEqual(webDecision.route?.mode, .cloud)
    XCTAssertEqual(webDecision.reason, .requiresWebSearch)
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
      selectedMode: .auto, prompt: "Continue", contextMessages: longHistory, localModel: localModel, cloud: cloud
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
    var request = AutoRouter.Request(selectedMode: .auto, prompt: "Continue", contextMessages: older + recent,
                                     localModel: localModel, cloud: cloud)
    XCTAssertEqual(AutoRouter.decide(request).route?.mode, .local)
    request.summary = String(repeating: "s", count: 200_000)
    XCTAssertEqual(AutoRouter.decide(request).reason, .exceedsLocalContext, "The summary goes with the request")
    let newest = AutoRouter.Request(selectedMode: .auto, prompt: "Continue", contextMessages: recent + older.suffix(4),
                                    localModel: localModel, cloud: cloud)
    XCTAssertEqual(AutoRouter.decide(newest).reason, .exceedsLocalContext, "The newest turn always goes")
  }

  /// A chat that fits whole stays local: the compacted estimate only matters when it doesn't.
  func testAChatThatFitsWholeStaysLocal() {
    let probe = AutoRouter.Request(selectedMode: .auto, prompt: "Continue", contextMessages: [], localModel: localModel, cloud: cloud)
    let available = ContextBudget(contextWindow: probe.localCapabilities.maximumContextTokens,
                                  outputTokens: ModelContextPolicy.localOutputTokens, overheadTokens: 256).availableInputTokens
    let history = [
      ChatMessage(role: .user, content: "Hi"), ChatMessage(role: .assistant, content: "Hello"),
      ChatMessage(role: .user, content: String(repeating: "x", count: Int(Double(available) * AutoRouter.localFitFraction) * 3 - 200)), ChatMessage(role: .assistant, content: "OK"),
    ]
    let decision = AutoRouter.decide(AutoRouter.Request(selectedMode: .auto, prompt: "Continue", contextMessages: history,
                                                        localModel: localModel, cloud: cloud))
    XCTAssertEqual(decision.route?.mode, .local)
  }

  /// Counted in tokens, as local requests are, not in bytes: 10 KB of English easily fits 8K.
  func testSizeIsCountedInTokensAgainstTheRoomTheLocalRouteHas() {
    let small = AutoRouter.ModelCapabilities(maximumContextTokens: 8_192, supportsCoding: false, supportsWebSearch: false,
                                             reasoningLevel: .basic)
    func decide(bytes: Int, room: Int? = nil) -> AutoRouter.Decision {
      let text = String(String(repeating: "The quarterly report covers revenue. ", count: bytes / 37 + 1).prefix(bytes))
      return AutoRouter.decide(AutoRouter.Request(selectedMode: .auto, prompt: text, question: "Summarize it", contextMessages: [],
                                                  localModel: localModel, localCapabilities: small, localInputTokens: room,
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
      AutoRouter.decide(AutoRouter.Request(selectedMode: .auto, prompt: question + "\n\n" + selection, question: question,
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

  func testInstallsOnAnOlderRuntimeKeepCodingAndReasoningRouting() throws {
    let file = URL(fileURLWithPath: "/tmp/router-fixture.gguf")
    let current = try XCTUnwrap(LocalModelManifest.bundled.models.first { $0.id == "gemma-4-12b-q5_k_m" })
    var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
    json["runtimeBuild"] = 10797
    json["minimumLlamaBuild"] = 10797
    let legacy = try JSONDecoder().decode(LocalModelDescriptor.self, from: JSONSerialization.data(withJSONObject: json))
    XCTAssertFalse(legacy.supportsVision, "The descriptor is pinned to the old runtime")
    let vision = LocalVisionConfiguration(projectorURL: file, serverExecutableURL: URL(fileURLWithPath: "/bin/echo"))
    for descriptor in [current, legacy] {
      let installed = LocalModel(id: descriptor.id, displayName: descriptor.displayName, fileURL: file,
                                 catalogDescriptor: descriptor, visionConfiguration: vision)
      let request = AutoRouter.Request(selectedMode: .auto, prompt: "Hi", contextMessages: [],
                                       localModel: installed, cloud: cloud)
      XCTAssertTrue(request.localCapabilities.supportsCoding, "runtime \(descriptor.runtimeBuild ?? 0)")
      XCTAssertEqual(request.localCapabilities.reasoningLevel, .advanced)
    }
    let imported = LocalModel(id: "imported", displayName: "Imported", fileURL: file)
    let request = AutoRouter.Request(selectedMode: .auto, prompt: "Hi", contextMessages: [],
                                     localModel: imported, cloud: cloud)
    XCTAssertFalse(request.localCapabilities.supportsCoding)
    XCTAssertEqual(request.localCapabilities.reasoningLevel, .basic)
  }

  private let cloud = AutoRouter.CloudConfiguration(
    provider: .openAI,
    modelID: "cloud-model"
  )

  private func request(
    selectedMode: ChatMode = .auto,
    prompt: String,
    localCapabilities: AutoRouter.ModelCapabilities = .localDefault,
    cloud: AutoRouter.CloudConfiguration? = nil
  ) -> AutoRouter.Request {
    AutoRouter.Request(
      selectedMode: selectedMode,
      prompt: prompt,
      contextMessages: [],
      localModel: localModel,
      localCapabilities: localCapabilities,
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
      let blocked = AutoRouter.decide(AutoRouter.Request(selectedMode: .auto, prompt: prompt, contextMessages: [],
                                                         localModel: local, cloud: cloud))
      XCTAssertEqual(blocked.reason, .requiresWebSearch, prompt)
      let chosen = AutoRouter.decide(AutoRouter.Request(selectedMode: .auto, prompt: prompt, contextMessages: [],
                                                        localModel: local, cloud: cloud, modelChoosesSearch: true))
      XCTAssertNotNil(chosen.route, prompt)
      XCTAssertNil(chosen.limitation, prompt)
      XCTAssertNotEqual(chosen.reason, .requiresWebSearch, prompt)
      XCTAssertEqual(chosen.route?.mode, .local, "\(prompt): nothing else asks for the cloud")
    }
  }
}
