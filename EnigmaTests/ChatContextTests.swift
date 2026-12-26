import Foundation
import Synchronization
import XCTest
@testable import Enigma

final class ChatContextTests: XCTestCase {
  private let budget = ContextBudget(contextWindow: 100, outputTokens: 20, overheadTokens: 10)

  func testInputBoundaryReservesOutputAndOverhead() throws {
    for length in [69, 70] {
      let current = ChatMessage(role: .user, content: String(repeating: "x", count: length))
      let prepared = try prepare([current])
      XCTAssertEqual(prepared.messages, [current])
      XCTAssertLessThanOrEqual(prepared.inputTokenCount + budget.outputTokens + budget.overheadTokens, 100)
    }
    XCTAssertThrowsError(try prepare([ChatMessage(role: .user, content: String(repeating: "x", count: 71))])) {
      XCTAssertEqual($0 as? ChatContextError, .oversizedPrompt(inputLimit: 70))
    }
  }

  func testTrimmingRetainsWholeRecentTurnsAndCurrentMessageExactlyOnce() throws {
    let messages = [
      ChatMessage(role: .user, content: String(repeating: "old", count: 20)),
      ChatMessage(role: .assistant, content: "old answer"),
      ChatMessage(role: .user, content: "recent question"),
      ChatMessage(role: .assistant, content: "recent answer"),
      ChatMessage(role: .user, content: "latest question"),
    ]
    let original = messages
    let prepared = try prepare(messages)
    XCTAssertEqual(prepared.messages, Array(messages.suffix(3)))
    XCTAssertEqual(prepared.omittedMessageCount, 2)
    XCTAssertNotNil(prepared.notice)
    XCTAssertEqual(messages, original)
  }

  func testUnansweredAndEmptyTurnsDoNotLeaveOrphanedAssistantContext() throws {
    let current = ChatMessage(role: .user, content: "current")
    let messages = [
      ChatMessage(role: .assistant, content: "orphan"),
      ChatMessage(role: .user, content: "failed"),
      ChatMessage(role: .assistant, content: ""),
      ChatMessage(role: .user, content: "unanswered"),
      ChatMessage(role: .user, content: "answered"),
      ChatMessage(role: .assistant, content: "partial but useful"),
      current,
    ]
    let prepared = try prepare(messages)
    XCTAssertEqual(prepared.messages, Array(messages.suffix(3)))
    XCTAssertEqual(prepared.omittedMessageCount, 4)
  }

  func testOversizedRecentTurnDoesNotPullInDisconnectedOlderTurns() throws {
    let messages = [
      ChatMessage(role: .user, content: "old"),
      ChatMessage(role: .assistant, content: "old answer"),
      ChatMessage(role: .user, content: "recent"),
      ChatMessage(role: .assistant, content: String(repeating: "x", count: 80)),
      ChatMessage(role: .user, content: "current"),
    ]
    XCTAssertEqual(try prepare(messages).messages, Array(messages.suffix(1)))
  }

  func testEveryCloudRouteBoundsEscapedUnicodeAndManualModels() throws {
    for provider in CloudProviderID.allCases {
      for model in ["gpt-5.6-luna", "manual-unknown-model"] {
        let messages = [
          ChatMessage(role: .user, content: String(repeating: "older 👩🏽‍💻\n\"\\", count: 10_000)),
          ChatMessage(role: .assistant, content: "older reply"),
          ChatMessage(role: .user, content: "recent"),
          ChatMessage(role: .assistant, content: "answer"),
          ChatMessage(role: .user, content: "你好 👩🏽‍💻\n\"\\ current"),
        ]
        let request = request(messages, provider: provider, model: model)
        let prepared = try CloudContext.prepare(request)
        XCTAssertEqual(prepared.messages, Array(messages.suffix(3)))
        XCTAssertEqual(request.messages, messages)
        XCTAssertLessThanOrEqual(prepared.inputTokenCount, prepared.budget.availableInputTokens)
        XCTAssertEqual(try CloudContext.prepare(self.request(prepared.messages, provider: provider, model: model)).messages, prepared.messages)
      }
      let limit = ModelContextPolicy.cloud(provider: provider, modelID: "manual").availableInputTokens
      XCTAssertThrowsError(try CloudContext.prepare(request([
        ChatMessage(role: .user, content: String(repeating: "x", count: 3 * limit + 1)),
      ], provider: provider, model: "manual")))
    }
  }

  func testCloudSerializedInputJustUnderAtAndOverBudget() throws {
    for provider in CloudProviderID.allCases {
      // F35: about three serialized bytes a token, after Enigma's own system prompt.
      let budget = ModelContextPolicy.cloud(provider: provider, modelID: "manual",
                                            promptTokens: CloudContext.promptTokens(provider: provider, toolbox: nil))
      let one = [ChatMessage(role: .user, content: "x")]
      let wrapperBytes = (provider == .chatGPT || provider == .claudeCode
        ? try CloudContext.codexPrompt(one).utf8.count : try CloudContext.encodedMessages(one).count) - 1
      let maximumLength = 3 * budget.availableInputTokens - wrapperBytes
      for length in [maximumLength - 1, maximumLength] {
        let prepared = try CloudContext.prepare(request([
          ChatMessage(role: .user, content: String(repeating: "x", count: length)),
        ], provider: provider, model: "manual"))
        XCTAssertEqual(prepared.inputTokenCount, (length + wrapperBytes + 2) / 3)
        XCTAssertEqual(prepared.budget, budget)
      }
      XCTAssertThrowsError(try CloudContext.prepare(request([
        ChatMessage(role: .user, content: String(repeating: "x", count: maximumLength + 1)),
      ], provider: provider, model: "manual")))
    }
  }

  func testModelMetadataAndAutoSharePolicyAssumeAtLeast256K() {
    for provider in CloudProviderID.allCases {
      for id in ["gpt-5.6-luna", "my-manual-model"] {
        let budget = ModelContextPolicy.cloud(provider: provider, modelID: id,
                                              promptTokens: CloudContext.promptTokens(provider: provider, toolbox: nil))
        XCTAssertGreaterThanOrEqual(budget.contextWindow, 262_144)
        // Auto accepts a message that fits the shared budget, and refuses one that doesn't.
        func decide(tokens: Int) -> AutoRouter.Decision {
          AutoRouter.decide(AutoRouter.Request(prompt: String(repeating: "x", count: 3 * tokens), contextMessages: [],
            localModel: nil, cloud: AutoRouter.CloudConfiguration(provider: provider, modelID: id)))
        }
        XCTAssertEqual(decide(tokens: budget.availableInputTokens - 200).route?.modelID, id, "\(provider)")
        XCTAssertEqual(decide(tokens: budget.availableInputTokens + 1).limitation, .unavailableCapability(.largerContext), "\(provider)")
      }
      // Every cloud model is assumed to have at least 256K (owner, 2026-11-03).
      XCTAssertEqual(ModelContextPolicy.cloud(provider: provider, modelID: "manual").contextWindow, 262_144)
    }
  }

  func testAsyncTokenizerPreservesTheSameHistoryAndThinkingPolicy() async throws {
    var current = ChatMessage(role: .user, content: "Current question")
    current.extendedThinking = true
    let messages = [ChatMessage(role: .assistant, content: "Orphan"),
      ChatMessage(role: .user, content: String(repeating: "Old text ", count: 500)),
      ChatMessage(role: .assistant, content: "Old answer"),
      ChatMessage(role: .user, content: "Recent question"),
      ChatMessage(role: .assistant, content: "Recent answer"), current]
    let budget = ContextBudget(contextWindow: 1_024, outputTokens: 512, overheadTokens: 64)
    let sync = try ChatContextPreparer.prepare(messages, budget: budget) { $0.reduce(0) { $0 + $1.content.count } }
    let async = try await ChatContextPreparer.prepareAsync(messages, budget: budget) { $0.reduce(0) { $0 + $1.content.count } }
    XCTAssertEqual(async, sync)
    XCTAssertTrue(async.messages.last?.content.hasPrefix(ThinkCommand.guidance) == true)
    XCTAssertEqual(async.messages.map(\.id), Array(messages.suffix(3)).map(\.id))
  }

  func testAChatThatFitsIsCountedOnce() async throws {
    let messages = turns(20) + [ChatMessage(role: .user, content: "Current")]
    let counts = Mutex(0)
    let prepared = try await ChatContextPreparer.prepareAsync(messages,
      budget: ContextBudget(contextWindow: 100_000, outputTokens: 512, overheadTokens: 64)) {
      counts.withLock { $0 += 1 }
      return $0.reduce(0) { $0 + $1.content.utf8.count }
    }
    XCTAssertEqual(prepared.messages.count, 41)
    XCTAssertEqual(counts.withLock { $0 }, 1)
  }

  func testAsyncTrimmingMatchesTheTurnByTurnRule() async throws {
    var random = SeededGenerator(state: 7)
    func size(_ messages: [ChatMessage]) -> Int { messages.reduce(0) { $0 + $1.content.utf8.count + 8 } }
    for round in 0..<300 {
      var messages: [ChatMessage] = []
      if round.isMultiple(of: 2) {
        messages += ChatCompactor.summaryTurn(String(repeating: "s", count: Int.random(in: 1...900, using: &random)))
      }
      messages += turns(Int.random(in: 0...12, using: &random)) { Int.random(in: 1...300, using: &random) }
      messages.append(ChatMessage(role: .user, content: String(repeating: "c", count: Int.random(in: 1...400, using: &random))))
      let budget = ContextBudget(contextWindow: Int.random(in: 300...4_000, using: &random), outputTokens: 100, overheadTokens: 0)
      let counts = Mutex(0)
      let expected = try? ChatContextPreparer.prepare(messages, budget: budget, countTokens: size)
      let actual = try? await ChatContextPreparer.prepareAsync(messages, budget: budget) {
        counts.withLock { $0 += 1 }
        return size($0)
      }
      XCTAssertEqual(actual, expected, "round \(round)")
      XCTAssertLessThanOrEqual(counts.withLock { $0 }, 7, "round \(round)")
    }
  }

  private func turns(_ count: Int, bytes: () -> Int = { 40 }) -> [ChatMessage] {
    (0..<count).flatMap { _ in
      [ChatMessage(role: .user, content: String(repeating: "q", count: bytes())),
       ChatMessage(role: .assistant, content: String(repeating: "a", count: bytes()))]
    }
  }

  private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return state ^ (state >> 33)
    }
  }

  private func prepare(_ messages: [ChatMessage]) throws -> PreparedConversation {
    try ChatContextPreparer.prepare(messages, budget: budget) { $0.reduce(0) { $0 + $1.content.utf8.count } }
  }

  // MARK: - F35 CP0: the estimate, the usage and the cloud caps

  func testEstimateIsCeilingOfBytesOverThree() {
    XCTAssertEqual(ContextEstimate.tokens(""), 0)
    XCTAssertEqual(ContextEstimate.tokens("a"), 1)
    XCTAssertEqual(ContextEstimate.tokens("abc"), 1)
    XCTAssertEqual(ContextEstimate.tokens("abcd"), 2)
    XCTAssertEqual(ContextEstimate.tokens("é"), 1, "2 UTF-8 bytes")
    XCTAssertEqual(ContextEstimate.tokens("日本語"), 3, "9 UTF-8 bytes")
    XCTAssertEqual(ContextEstimate.tokens("日本語é"), 4, "11 UTF-8 bytes")
  }

  func testCloudEstimateCountsRoleWrappersAndEscaping() throws {
    let messages = [
      ChatMessage(role: .user, content: "He said \"hi\"\nthen \"left\"\n\n"),
      ChatMessage(role: .assistant, content: "Noted.\n\"Fine\""),
      ChatMessage(role: .user, content: "And then?"),
    ]
    let plain = ContextEstimate.tokens(messages.map(\.content).joined())
    for provider in CloudProviderID.allCases {
      XCTAssertGreaterThan(try ContextEstimate.cloudTokens(messages, provider: provider), plain, "\(provider)")
    }
  }

  /// Real counts from OpenAI's tiktoken 0.12 (`o200k_base` and `cl100k_base`, the larger of the
  /// two), measured 2026-11-03. Digit-heavy text runs over ceil(bytes / 3); these kinds don't.
  func testEstimateStaysAboveRealTokenizerForSamples() {
    let samples: [(text: String, tokens: Int)] = [
      ("The quick brown fox jumps over the lazy dog. Enigma keeps chats short, private and fast, and it answers in a few sentences unless you ask for more.", 33),
      ("func greet(_ name: String) -> String {\n  let trimmed = name.trimmingCharacters(in: .whitespaces)\n  return trimmed.isEmpty ? \"Hello!\" : \"Hello, \" + trimmed + \"!\"\n}", 45),
      (#"[{"content":"What is the capital of France?","role":"user"},{"content":"Paris.","role":"assistant"},{"content":"And its population?","role":"user"}]"#, 36),
    ]
    XCTAssertEqual(samples.map(\.text.utf8.count), [147, 162, 148], "The samples are the measured ones")
    for sample in samples {
      XCTAssertGreaterThanOrEqual(ContextEstimate.tokens(sample.text), sample.tokens)
    }
  }

  func testUsageFractionLevelsAndPercentLeft() {
    let cases: [(used: Int, level: ContextUsage.Level, left: Int)] = [
      (0, .normal, 100), (699, .normal, 30), (700, .high, 30), (714, .high, 28), (899, .high, 10),
      (900, .full, 10), (1_000, .full, 0), (1_500, .full, 0),
    ]
    for item in cases {
      let usage = ContextUsage(usedTokens: item.used, limitTokens: 1_000)
      XCTAssertEqual(usage.fraction, min(1, Double(item.used) / 1_000), "\(item.used)")
      XCTAssertEqual(usage.level, item.level, "\(item.used)")
      XCTAssertEqual(usage.percentLeft, item.left, "\(item.used)")
    }
    XCTAssertEqual(ContextUsage(usedTokens: 699_999, limitTokens: 1_000_000).level, .normal)
    XCTAssertEqual(ContextUsage(usedTokens: 899_999, limitTokens: 1_000_000).level, .high)
  }

  func testPromptTokensCountAsUsedAndReduceRoom() throws {
    let budget = ContextBudget(contextWindow: 1_000, outputTokens: 100, overheadTokens: 100, promptTokens: 50)
    XCTAssertEqual(budget.availableInputTokens, 750)
    let count: ([ChatMessage]) -> Int = { $0.reduce(0) { $0 + $1.content.utf8.count } }
    let prepared = try ChatContextPreparer.prepare([ChatMessage(role: .user, content: String(repeating: "x", count: 600))],
                                                   budget: budget, countTokens: count)
    XCTAssertEqual(prepared.usage, ContextUsage(usedTokens: 650, limitTokens: 800))
    XCTAssertThrowsError(try ChatContextPreparer.prepare([ChatMessage(role: .user, content: String(repeating: "x", count: 751))],
                                                         budget: budget, countTokens: count))
    var capped = budget
    capped.inputLimit = 500
    XCTAssertEqual(capped.availableInputTokens, 450, "The cap includes the prompt")
  }

  func testZeroLimitIsFull() {
    let usage = ContextUsage(usedTokens: 0, limitTokens: 0)
    XCTAssertEqual(usage.fraction, 1)
    XCTAssertEqual(usage.level, .full)
    XCTAssertEqual(usage.percentLeft, 0)
    XCTAssertEqual(ContextBudget(contextWindow: 100, outputTokens: 50, overheadTokens: 0, promptTokens: 80).availableInputTokens, 0)
  }

  func testCloudInputCapIsLatencyCap() {
    for (provider, id) in [(CloudProviderID.openAI, "gpt-4.1"), (.chatGPT, "gpt-5.6-luna")] {
      XCTAssertGreaterThanOrEqual(ModelContextPolicy.cloud(provider: provider, modelID: id).contextWindow, 1_000_000)
      XCTAssertEqual(ModelContextPolicy.cloud(provider: provider, modelID: id, promptTokens: 1_234).availableInputTokens,
                     65_536 - 1_234, "\(provider)")
    }
  }

  func testUnreviewedCloudModelsGetTheMinimumWindowAndTheLatencyCap() {
    let budget = ModelContextPolicy.cloud(provider: .openAI, modelID: "manual-unknown-model", promptTokens: 100)
    XCTAssertEqual(budget.contextWindow, ModelContextPolicy.cloudMinimumContextWindow)
    XCTAssertEqual(ModelContextPolicy.cloudMinimumContextWindow, 262_144)
    XCTAssertEqual(budget.availableInputTokens, 65_536 - 100, "The input cap, below the window less its reserves")
    // A reviewed window above the minimum is kept.
    XCTAssertEqual(ModelContextPolicy.cloud(provider: .openAI, modelID: "gpt-4.1").contextWindow, 1_047_576)
  }

  func testCloudPrepareCountsSystemPromptAndTools() throws {
    let messages = [ChatMessage(role: .user, content: "Hello")]
    for provider in CloudProviderID.allCases {
      let plain = try CloudContext.prepare(request(messages, provider: provider, model: "manual"))
      XCTAssertGreaterThanOrEqual(plain.budget.promptTokens, ContextEstimate.tokens(EnigmaPrompt.base), "\(provider)")
      XCTAssertEqual(plain.usage.usedTokens, plain.inputTokenCount + plain.budget.promptTokens)
      let tools = try CloudContext.prepare(request(messages, provider: provider, model: "manual"), toolbox: SampleToolbox())
      let definitions = ContextEstimate.tokens(SampleToolbox.longDescription)
      XCTAssertGreaterThan(tools.budget.promptTokens, plain.budget.promptTokens + definitions, "\(provider)")
      XCTAssertEqual(tools.usage.usedTokens, tools.inputTokenCount + tools.budget.promptTokens)
      XCTAssertEqual(tools.usage.limitTokens, plain.usage.limitTokens, "The prompt moves room from free to used")
    }
  }

  /// Reported input for a one-word message less Enigma's estimate of what it sent, measured
  /// 2026-11-03 with and without a toolbox: Codex 0.164.0 2,855 and 2,702; Claude Code 2.1.312
  /// 836 and 767. The larger, rounded up to the next 1,024, plus 25%.
  func testCLIReservesMatchMeasurement() {
    func reserve(_ measured: Int) -> Int { (measured + 1_023) / 1_024 * 1_024 * 5 / 4 }
    XCTAssertEqual(ModelContextPolicy.cloud(provider: .chatGPT, modelID: "gpt-5.6-luna").overheadTokens, reserve(2_855))
    XCTAssertEqual(ModelContextPolicy.cloud(provider: .claudeCode, modelID: "sonnet").overheadTokens, reserve(836))
    XCTAssertEqual(reserve(2_855), 3_840)
    XCTAssertEqual(reserve(836), 1_280)
    for provider in [CloudProviderID.openAI, .anthropic, .gemini, .free] {
      XCTAssertEqual(ModelContextPolicy.cloud(provider: provider, modelID: "manual").overheadTokens, 512)
    }
  }

  /// The counted prompt covers what each client really sends, so a client's prompt can't grow uncounted.
  func testPromptTokensCoverWhatEachClientSends() async throws {
    func json(_ value: CodexValue) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
    func argument(_ arguments: [String], _ name: String) -> String {
      arguments.firstIndex(of: name).map { arguments[$0 + 1] } ?? ""
    }
    let toolbox = SampleToolbox()
    let codexTools = try json(.array(toolbox.definitions.map(\.codex)))

    for provider in [CloudProviderID.openAI, .anthropic, .gemini, .free] {
      XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: provider, toolbox: nil),
                                  ContextEstimate.tokens(EnigmaPrompt.base))
      XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: provider, toolbox: toolbox),
                                  ContextEstimate.tokens(CloudToolLoop.systemPrompt(toolbox)) + ContextEstimate.tokens(codexTools))
    }

    let plain = ClaudeCodeRuntime.chatArguments(model: "sonnet", effort: .automatic)
    XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: .claudeCode, toolbox: nil),
                                ContextEstimate.tokens(argument(plain, "--system-prompt")))
    let list = try await ClaudeCodeToolMode.respond(to: .object(["id": .number(1), "method": .string("tools/list")]), toolbox: toolbox)
    for search in [nil, ProviderSearch(blockedDomains: [], location: nil)] {
      let tools = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .automatic, toolbox: toolbox, providerSearch: search)
      XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: .claudeCode, toolbox: toolbox),
                                  ContextEstimate.tokens(argument(tools, "--system-prompt")) + ContextEstimate.tokens(try json(list["result"])))
    }

    let thread = CodexSubscriptionClient.threadParameters(model: "gpt-5.6-luna")
    XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: .chatGPT, toolbox: nil),
      ContextEstimate.tokens((thread["baseInstructions"].string ?? "") + (thread["developerInstructions"].string ?? "")))
    // `CodexToolMode.threadParameters` writes its workspace folder, so its text is rebuilt here from the same parts.
    let toolBase = EnigmaPrompt.base
    let toolDeveloper = toolbox.instructions + "\nUse only the supplied tools and web search. You cannot run commands or read files."
    XCTAssertGreaterThanOrEqual(CloudContext.promptTokens(provider: .chatGPT, toolbox: toolbox),
      ContextEstimate.tokens(toolBase + toolDeveloper) + ContextEstimate.tokens(codexTools))
  }

  /// One prompt whichever model answers: each route starts with it and adds only its own rules.
  func testEveryRouteStartsWithTheSamePrompt() throws {
    let toolbox = SampleToolbox()
    let selection = WorkspaceSelection(attachments: [try .select(try scratchFolder())])
    let prompts: [String: String?] = [
      "Claude Code": ClaudeCodeRuntime.systemPrompt,
      "Claude Code with tools": ClaudeCodeToolMode.systemPrompt(toolbox),
      "Cloud API with tools": CloudToolLoop.systemPrompt(toolbox),
      "Codex": CodexSubscriptionClient.threadParameters(model: "m")["baseInstructions"].string,
      "Codex File Mode": CodexFileMode.threadParameters(model: "m", selection: selection)["baseInstructions"].string,
      "Local with tools": LocalToolAgent.history([ChatMessage(role: .user, content: "Hi")], toolbox: toolbox).first?.content,
    ]
    for (route, prompt) in prompts {
      XCTAssertEqual(prompt?.hasPrefix(EnigmaPrompt.base), true, route)
      XCTAssertEqual(prompt?.components(separatedBy: "You are Enigma").count, 2, "\(route) says who it is once")
    }
  }

  /// A small model copies the reply line's words into its answers, where they could be false.
  func testPromptNeverQuotesWhereAReplyRan() {
    let local = ReplyMetaLine.place(ReplyOrigin(mode: .local, providerID: "llama.cpp", modelName: "Model"))
    XCTAssertFalse(EnigmaPrompt.base.localizedCaseInsensitiveContains(local))
  }

  func testCodexTurnIsBoundedWithItsToolbox() throws {
    let request = request(longChat(), provider: .chatGPT, model: "gpt-5.6-luna")
    let withTools = try CloudContext.prepare(request, toolbox: SampleToolbox())
    XCTAssertLessThan(withTools.messages.count, try CloudContext.prepare(request).messages.count, "The tools take a turn's room")
    let turn = try CodexSubscriptionClient.turnParameters(threadID: "t", request: request, toolbox: SampleToolbox())
    XCTAssertEqual(turn["input"], .array([.object(["type": .string("text"), "text": .string(try CloudContext.codexPrompt(withTools.messages))])]))
  }

  func testCodexFileModeCountsItsInstructionsAndTools() throws {
    let folder = try scratchFolder()
    let selection = WorkspaceSelection(attachments: [try .select(folder)])
    let thread = CodexFileMode.threadParameters(model: "gpt-5.6-luna", selection: selection)
    let sent = ContextEstimate.tokens((thread["baseInstructions"].string ?? "") + (thread["developerInstructions"].string ?? ""))
      + ContextEstimate.tokens(String(decoding: try JSONEncoder().encode(thread["dynamicTools"]), as: UTF8.self))
    XCTAssertEqual(CloudContext.promptTokens(fileMode: selection), sent)
    XCTAssertGreaterThan(sent, CloudContext.promptTokens(provider: .chatGPT, toolbox: nil) + 1_000, "Ten file tools and their instructions")
    let request = request(longChat(), provider: .chatGPT, model: "gpt-5.6-luna")
    let fileMode = try CloudContext.prepare(request, fileMode: selection)
    XCTAssertEqual(fileMode.budget.promptTokens, sent)
    XCTAssertLessThan(fileMode.messages.count, try CloudContext.prepare(request).messages.count)
    let turn = try CodexSubscriptionClient.turnParameters(threadID: "t", request: request, workspace: selection)
    XCTAssertEqual(turn["input"], .array([.object(["type": .string("text"), "text": .string(try CloudContext.codexPrompt(fileMode.messages))])]))
  }

  func testLongChatKeepsMoreTurnsThanBefore() throws {
    var messages: [ChatMessage] = []
    for turn in 0..<40 {
      messages.append(ChatMessage(role: .user, content: "Question \(turn): " + String(repeating: "about the plan ", count: 68)))
      messages.append(ChatMessage(role: .assistant, content: "Answer \(turn): " + String(repeating: "the plan holds ", count: 68)))
    }
    messages.append(ChatMessage(role: .user, content: "And now?"))
    XCTAssertGreaterThan(try CloudContext.encodedMessages(messages).count, 2 * 32_768, "One byte a token kept under half")
    for (provider, id) in [(CloudProviderID.openAI, "gpt-4.1"), (.chatGPT, "gpt-5.6-luna")] {
      let prepared = try CloudContext.prepare(request(messages, provider: provider, model: id))
      XCTAssertEqual(prepared.omittedMessageCount, 0, "\(provider)")
      XCTAssertEqual(prepared.messages.count, 81)
    }
  }

  private func request(_ messages: [ChatMessage], provider: CloudProviderID, model: String) -> ChatRequest {
    ChatRequest(sessionID: UUID(), messages: messages,
                route: Route(mode: .cloud, providerID: provider.rawValue, modelID: model, usesNetwork: true))
  }

}

final class ChatMarkdownTests: XCTestCase {
  func testRepairsClearFormattingAndWhitespace() {
    XCTAssertEqual(ChatResponseNormalizer.normalize("\\### Heading"), "### Heading")
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"\* item"#), "* item")
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"1\. item"#), "1. item")
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"\> quote"#), "> quote")
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"\*\*bold\*\* and \*italic\*"#), "**bold** and *italic*")
    XCTAssertEqual(ChatResponseNormalizer.normalize("a\u{00a0}b\u{202f}c\u{200b}\r\nd"), "a b c\nd")
  }

  func testPreservesCodePathsAndAmbiguousEscapes() {
    for input in [#"C:\Users\leo\notes.md"#, #"\\server\share\*.txt"#, #"Use \n or \d+ and an unmatched \*"#,
                  "`\\*literal\\*` and ``a ` \\###``", "    \\* code\u{00a0}  ",
                  "```swift\n\\### code\u{00a0}\n```", "~~~\n\\* code\n~~~",
                  "```\n\\### unfinished", "`\\*unfinished", "`code\n\\*literal\\*\nend`", "``code\n\\### untouched\nend``"] {
      XCTAssertEqual(ChatResponseNormalizer.normalize(input), input)
    }
  }

  /// F2-10: whatever stands before a fenced block, its code is shown and copied as the model wrote it.
  func testCodeInAFenceIsNeverRepaired() {
    let code = "let a = 1\n\nlet path = \"C:\\temp\\*\"\n/\\d+/ \\*\\*kept\\*\\*\n"
    let before = ["", "Text\n", "Press the ` key\n", "Press the ` key\n\n", "Press the `` keys\n", "A `span that\ngoes on\n", "```npm install```\n",
                  "~~~\none\n~~~\n", "    ```\n\nText\n\n", "> quoted ` tick\n\n"]
    for text in before {
      for (fence, info) in [("```", "swift"), ("```", ""), ("~~~", ""), ("~~~", "a`b"), ("`````", "")] {
        // Closed, and still open while the reply streams.
        for end in ["\(fence)\n", ""] {
          let source = text + fence + info + "\n" + code + end
          let shown = ChatMarkdown.blocks(source).last { $0.components.contains { if case .codeBlock = $0.kind { true } else { false } } }
          XCTAssertEqual(shown.map { String($0.text.characters) }, code, source.debugDescription)
        }
      }
    }
    // Inside a list or a quote, the marker comes first.
    for (first, rest) in [("- ", "  "), ("1. ", "   "), ("> ", "> "), ("> - ", ">   "), ("* a\n\n  ", "  ")] {
      let lines = ("```\n" + code + "```").split(separator: "\n", omittingEmptySubsequences: false)
      let source = first + lines.joined(separator: "\n" + rest)
      let shown = ChatMarkdown.blocks(source).last
      XCTAssertEqual(shown.map { String($0.text.characters) }, code, source.debugDescription)
    }
    // A fence shown inside the code doesn't end it.
    let nested = "```\n    ```\nC:\\temp\n> ```\nC:\\temp\n```"
    XCTAssertEqual(ChatResponseNormalizer.normalize(nested, escapingPathsForParser: true), nested)
  }

  /// A line of many bullets or quotes that opens no fence is read once, not once for every way to split it.
  func testManyMarkersBeforeAFenceTakeNoTime() {
    for marker in ["-  ", "> ", "1.  ", ">  -  "] {
      let line = String(repeating: marker, count: 14) + "``` a`"
      let start = ContinuousClock.now
      XCTAssertNil(ChatMarkdownFence(opening: line))
      XCTAssertLessThan(start.duration(to: .now), .seconds(1), marker.debugDescription)
    }
  }

  func testTextAfterCodeIsRepairedAgain() {
    for code in ["```\n\\*a\\*\n```", "Press the ` key\n```\n\\*a\\*\n\n\\*b\\*\n```", "```npm install```", "~~~\n```\n~~~", "`` a ` \\* ``",
                 "> ```\n> \\*a\\*\n", "- ```\n  \\*a\\*\n", "    ```\n", "```\r\n\\*a\\*\r\n```\r"] {
      XCTAssertEqual(ChatResponseNormalizer.normalize(code + "\n\\*\\*bold\\*\\*"), code + "\n**bold**", code.debugDescription)
    }
    // Code inside a sentence stays, on one line or across two.
    for text in ["Use `C:\\temp\\*` or ``a ` \\*``", "Use `one\n\\*two\\*` here", "Use ```\\*three\\*``` here"] {
      XCTAssertEqual(ChatResponseNormalizer.normalize(text, escapingPathsForParser: true), text)
    }
  }

  func testRenderedPathsKeepLiteralBackslashes() {
    for path in [#"C:\Users\leo\*.txt"#, #"\\server\share\_notes"#, #".\folder\file.txt"#] {
      XCTAssertEqual(ChatMarkdown.blocks("Path: " + path).map { String($0.text.characters) }.joined(), "Path: " + path)
    }
    XCTAssertEqual(ChatResponseNormalizer.normalize("\\#\\#\\# Heading"), "### Heading")
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"\[Example\]\(https://example.com\)"#), "[Example](https://example.com)")
  }

  func testLineBreakTagsBecomeLineBreaksAndOtherTagsStay() {
    func texts(_ source: String) -> [String] { ChatMarkdown.blocks(source).map { String($0.text.characters) } }
    XCTAssertEqual(texts("a<br>b<br/>c<BR />d"), ["a\nb\nc\nd"])
    XCTAssertEqual(texts("a<br><br>b"), ["a\n\nb"])
    XCTAssertEqual(texts("one<br>\ntwo"), ["one\ntwo"], "The source's own line break adds no space")
    XCTAssertEqual(texts("one<br> two"), ["one\ntwo"], "Nor does a space after the tag")
    XCTAssertEqual(texts("one\n\n<br>\n\ntwo"), ["one", "two"])
    XCTAssertEqual(texts("one\n\n<br>\n\n<div>x</div>\n\ntwo"), ["one", "<div>x</div>\n", "two"], "No blank lines are left")
    XCTAssertEqual(texts("Use `<br>` and Array<String> or <b>x</b>"), ["Use `<br>` and Array<String> or <b>x</b>".replacingOccurrences(of: "`", with: "")])
    XCTAssertEqual(texts("```html\n<br>\n```"), ["<br>\n"])
  }

  func testAnImageWithoutADescriptionIsNamed() {
    func text(_ source: String) -> String { ChatMarkdown.blocks(source).map { String($0.text.characters) }.joined() }
    XCTAssertEqual(text("See ![](https://example.com/a.png) here"), "See Image here")
    XCTAssertEqual(text("![A chart](https://example.com/a.png)"), "A chart")
  }

  func testNormalizationIsIdempotentAndStreamingSafe() {
    let source = "\\### Heading\n\n\\*\\*bold\\*\\*\n\n```swift\nlet path = #\"C:\\temp\"#\n```"
    for count in 0...source.count {
      let prefix = String(source.prefix(count))
      let normalized = ChatResponseNormalizer.normalize(prefix)
      XCTAssertEqual(ChatResponseNormalizer.normalize(normalized), normalized)
      _ = ChatMarkdown.blocks(prefix)
    }
  }

  /// Streaming blocks equal whole-reply blocks at every step: same ids, text
  /// and attributes, and presentation intents.
  @MainActor
  func testStreamingBlocksMatchParsingTheWholeReplyAtEveryPrefix() {
    var documents = Self.markdownEdgeCases
    var generator = SplitMix(seed: 7)
    for _ in 0..<20 {
      let pieces = (0..<Int.random(in: 6...12, using: &generator)).map { _ in
        Self.markdownPieces.randomElement(using: &generator)!
      }
      documents.append(pieces.reduce("") { $0 + $1 + (Bool.random(using: &generator) ? "\n\n" : "\n") })
    }
    for document in documents {
      let stream = ChatMarkdownStream()
      let characters = Array(document)
      for count in 0...characters.count {
        let prefix = String(characters.prefix(count))
        let expected = ChatMarkdown.blocks(prefix)
        let streamed = stream.blocks(prefix)
        guard streamed.count == expected.count, zip(streamed, expected).allSatisfy({
          $0.id == $1.id && $0.text == $1.text && $0.components == $1.components
        }) else {
          XCTFail("Streamed blocks differ from the whole reply's after \(count) characters of \(document.debugDescription)")
          break
        }
      }
    }
  }

  /// Each update parses only the reply's unsettled end, however long the reply is.
  @MainActor
  func testStreamingParsesOnlyTheUnsettledEndOfALongReply() {
    let paragraph = "A paragraph with **bold**, `code`, and a [link](https://example.com) that runs for a while. "
    var reply = ""
    for index in 0..<80 {
      reply += index.isMultiple(of: 10) ? "## Section \(index / 10)\n\n" : ""
      reply += String(repeating: paragraph, count: 3) + "\n\n"
      reply += index.isMultiple(of: 7) ? "```swift\nlet value = \(index)\nif row[0]: pass\n<!DOCTYPE html>\n\nprint(value)\n```\n\n" : ""
    }
    XCTAssertGreaterThan(reply.utf8.count, 20_000)
    let stream = ChatMarkdownStream()
    var largest = 0
    var shown = ""
    var characters = Substring(reply)
    while !characters.isEmpty {
      shown += characters.prefix(7)
      characters = characters.dropFirst(7)
      _ = stream.blocks(shown)
      if shown.utf8.count > 5_000 { largest = max(largest, stream.lastParsedLength) }
    }
    XCTAssertLessThan(largest, 1_000, "An update parses the last block or two, not the whole reply")
    let expected = ChatMarkdown.blocks(reply)
    let streamed = stream.blocks(reply)
    XCTAssertEqual(streamed.map(\.id), expected.map(\.id))
    XCTAssertEqual(streamed.map(\.text), expected.map(\.text))

    // A reply that changes rather than grows starts over.
    let edited = "Different text\n\nand more"
    XCTAssertEqual(stream.blocks(edited).map(\.text), ChatMarkdown.blocks(edited).map(\.text))
    XCTAssertEqual(stream.lastParsedLength, edited.utf8.count)
  }

  /// V7-13: the pair repairs take quadratic time, so a very long line of openers is left alone.
  func testAVeryLongLineOfOpenersIsLeftAlone() {
    let line = String(repeating: #"\*\*a "#, count: 3_000)
    let start = Date()
    XCTAssertEqual(ChatResponseNormalizer.normalize(line, escapingPathsForParser: false), line)
    XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    XCTAssertEqual(ChatResponseNormalizer.normalize(#"\*\*bold\*\*"#, escapingPathsForParser: false), "**bold**")
  }

  /// V7-6: a page or message a reply quotes can't put a link in it that opens an app or hides its site.
  func testOnlyWebAndMailLinksStayLinks() {
    func link(_ target: String) -> URL? {
      let blocks = ChatMarkdown.blocks("See [this](\(target)) now")
      XCTAssertEqual(blocks.map { String($0.text.characters) }, ["See this now"], target)
      return blocks.first?.text.runs.compactMap(\.link).first
    }
    for target in ["https://example.com/a?b=c", "http://example.com", "HTTPS://example.com", "mailto:a@example.com"] {
      XCTAssertNotNil(link(target), target)
    }
    for target in ["file:///etc/passwd", "shortcuts://run-shortcut?name=x", "x-apple.systempreferences:", "javascript:alert(1)",
                   "https://bank.example@evil.example/", "https://user:password@example.com", "https:///path", "/local/path", "page.html"] {
      XCTAssertNil(link(target), target)
    }
  }

  private static let markdownEdgeCases = [
    "- a\n===\n   ```\n```\n\n\n| 1 |  |\n",
    "- a\n\n  ```\n  x[0]: 1\n\nout of the list\n\n[x]: https://example.com\n\nsee [x]",
    "```html\n<!DOCTYPE html>\n\n<pre>\n```\n\nAfter\n\n~~~\na[0]:\n~~~\n\nEnd",
    "# Heading\n\n- **bold** and *italic* and `code` and [link](https://example.com)\n- second\n\n3. third\n\n> quote\n\n```swift\nlet path = #\"C:\\temp\"#\n```\n\n| A | B |\n|---|---|\n| x | y |",
    "1. one\n\n2. two\n\nPara\n\n3. three\n\n5. five",
    "- a\n\n- b\n\n  continued in b\n\n* c\n\n+ d\n\nAfter the list",
    "Para\n\n```\ncode\n\nmore code\n\n```\n\nAfter\n\n~~~\nx\n\n~~~~\n\nEnd",
    "Para\n\n    ```\n    indented\n\nNot code\n\n   ```\ninside a fence\n\n      ```\nstill inside\n   ```\n\nOut",
    "| a | b |\n|---|---|\n| 1 | 2 |\n\n| c | d |\n|---|---|\n| 3 | 4 |\n\nText",
    "> one\n\n> two\n\nTitle\n===\n\n---\n\n* * *\n\nText",
    "Start `unfinished span\ncontinues\n\nNew \\*\\*bold\\*\\* and C:\\Users\\leo\\*.txt",
    "Text with [ref][x]\n\nMore text\n\n[x]: https://example.com",
    "Text\n\n<!-- note\n\nstill a comment -->\n\nAfter",
    "- item\n  ```\n  code\n\nColumn zero ends the item\n\n1990 was a year\n\n12) twelve\n\n1.5 is a number",
    "Tab\n\n\tindented code\n\nline\r\n\r\nwindows\n\n#hashtag and # heading",
    "Press the ` key\n```js\nlet a = 1\n\n/\\d+/ C:\\temp\n```\n\nAfter \\*\\*it\\*\\*",
    "```npm install```\n\n\\*\\*bold\\*\\*\n\n- ```\n  C:\\temp\n\n  more\n  ```\n\n> ```\n> C:\\temp\n\nC:\\temp\\*.txt",
  ]

  private static let markdownPieces = [
    "Plain paragraph with **bold** text.", "Another line that wraps\nonto a second line.", "# Heading", "### Small heading",
    "- bullet", "- bullet\n  - nested", "1. first", "2. second", "10) tenth", "> quoted", "> quoted\nlazy line",
    "```\ncode\n\nmore\n```", "- ```\n  C:\\a\n  ```", "> ~~~\n> \\*a", "An odd ` tick", "```one```", "```swift\nlet x = 1\n", "~~~\ntilde\n~~~", "    indented code", "---", "Setext\n---",
    "| a | b |\n|---|---|\n| 1 | 2 |", "Inline `code` and a [link](https://example.com).", "`unfinished",
    "\\*\\*escaped\\*\\*", "C:\\Users\\leo\\notes.md", "2024 was a year.", "* star bullet", "+ plus bullet",
    "Term\n: definition-ish", "<div>html</div>", "",
    "<br>", "one<br>\ntwo <br> three", "- [ ] task",
  ]

  func testFullMarkdownParserProducesSemanticBlocksAndInlineStyles() throws {
    let blocks = ChatMarkdown.blocks("# Heading\n\n- **bold** and *italic* and `code` and [link](https://example.com)\n- second\n\n3. third\n\n> quote\n\n```swift\nlet path = #\"C:\\temp\"#\n```\n\n| A | B |\n|---|---|\n| x | y |")
    let kinds = blocks.flatMap { $0.components.map(\.kind) }
    XCTAssertTrue(kinds.contains(.header(level: 1)))
    XCTAssertTrue(kinds.contains(.unorderedList))
    XCTAssertTrue(kinds.contains(.orderedList))
    XCTAssertTrue(kinds.contains(.blockQuote))
    XCTAssertTrue(kinds.contains(.codeBlock(languageHint: "swift")))
    XCTAssertEqual(blocks.filter { $0.components.contains { if case .tableCell = $0.kind { return true }; return false } }.count, 4)
    let runs = blocks.flatMap { Array($0.text.runs) }
    XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
    XCTAssertTrue(runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
    XCTAssertTrue(runs.contains { $0.link == URL(string: "https://example.com") })
  }
}

/// A seeded generator, so generated test documents are the same every run.
struct SplitMix: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// A toolbox whose definitions are longer than a turn of `longChat`, shared by F35's tests.
struct SampleToolbox: AgentToolbox {
  static let longDescription = String(repeating: "Looks up a fact. ", count: 300)
  let instructions = "Use lookup for facts."
  var definitions: [AgentToolDefinition] {
    [AgentToolDefinition(name: "lookup", description: Self.longDescription,
                         properties: ["query": .object(["type": .string("string")])], required: ["query"])]
  }
  func execute(name: String, arguments: CodexValue) async -> AgentToolResult { AgentToolResult(text: "{}", success: true) }
}

/// 80 turns of about 1,000 estimated tokens each, past the 65,536-token cap, then a question.
func longChat() -> [ChatMessage] {
  var messages: [ChatMessage] = []
  for turn in 0..<80 {
    messages.append(ChatMessage(role: .user, content: "Question \(turn) " + String(repeating: "q", count: 1_500)))
    messages.append(ChatMessage(role: .assistant, content: "Answer \(turn) " + String(repeating: "a", count: 1_500)))
  }
  return messages + [ChatMessage(role: .user, content: "Now?")]
}
