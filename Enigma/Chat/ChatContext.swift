import Foundation

struct ContextBudget: Equatable, Sendable {
  let contextWindow: Int
  let outputTokens: Int
  let overheadTokens: Int
  var inputLimit: Int = .max
  /// Enigma's own system prompt and tool definitions for this request, counted as used.
  var promptTokens: Int = 0

  var availableInputTokens: Int {
    max(0, min(inputLimit, contextWindow - outputTokens - overheadTokens) - promptTokens)
  }
}

/// Cloud requests have no tokenizer here; local routes keep their exact tokenizer counts.
enum ContextEstimate {
  /// ceil(bytes / 3) of `text`: conservative for English, code and JSON on current tokenizers.
  static func tokens(_ text: String) -> Int {
    (text.utf8.count + 2) / 3
  }

  /// The cloud request's messages as the client serializes them (roles, JSON escaping).
  static func cloudTokens(_ messages: [ChatMessage], provider: CloudProviderID) throws -> Int {
    if provider == .chatGPT || provider == .claudeCode { return tokens(try CloudContext.codexPrompt(messages)) }
    return tokens(String(decoding: try CloudContext.encodedMessages(messages), as: UTF8.self))
  }
}

/// The share of a route's input budget a prepared request fills. Requests, compaction and
/// the context ring all read this, so they agree.
struct ContextUsage: Equatable, Sendable {
  enum Level: Equatable, Sendable { case normal, high, full }

  static let highFraction = 0.70
  static let fullFraction = 0.90

  let usedTokens: Int
  let limitTokens: Int
  /// What the chat itself may fill, where a tool turn keeps some of the budget for results.
  var historyLimitTokens: Int? = nil

  /// Whether the chat, with `replyTokens` more, is close enough to its limit to be summarized next.
  func needsSummary(adding replyTokens: Int = 0) -> Bool {
    Double(usedTokens + replyTokens) >= Double(historyLimitTokens ?? limitTokens) * Self.fullFraction
  }

  var fraction: Double {
    guard limitTokens > 0 else { return 1 }
    return min(1, max(0, Double(usedTokens) / Double(limitTokens)))
  }

  var level: Level {
    fraction >= Self.fullFraction ? .full : fraction >= Self.highFraction ? .high : .normal
  }

  /// Rounded down; integer arithmetic so 28.6% left is 28, never 29 from a rounding error.
  var percentLeft: Int {
    guard limitTokens > 0 else { return 0 }
    return max(0, (limitTokens - usedTokens) * 100 / limitTokens)
  }
}

/// Shared by request preparation, Auto, and model-selection metadata. Limits for
/// unverified IDs are application policy, not claims about provider capabilities.
enum ModelContextPolicy {
  /// The window of a local model whose package doesn't give one: every imported model.
  static let localContextWindow = 8_192
  static let localOutputTokens = 512

  /// Cloud input is capped for latency, well below the largest windows.
  static let cloudInputLimit = 65_536
  /// Every cloud model is assumed to have at least this window (owner, 2026-11-03), reviewed or not.
  static let cloudMinimumContextWindow = 262_144
  /// The longest reply asked of a reviewed API model, thinking included (owner, 2026-12-21).
  static let cloudReplyLimit = 32_000
  /// What an API reply sets aside when deciding how much of the chat fits, and the limit of a
  /// model whose own isn't known.
  static let cloudReplyReserve = 4_096
  /// Text each CLI adds that Enigma never sees, measured 2026-11-03 (Codex 0.164.0: 2,855
  /// tokens; Claude Code 2.1.312: 836), rounded up to the next 1,024, plus 25%.
  static let codexReserve = 3_840
  static let claudeCodeReserve = 1_280

  static func cloud(provider: CloudProviderID, modelID: String, promptTokens: Int = 0) -> ContextBudget {
    let metadata = CloudModelCapabilities.metadata(provider: provider, modelID: modelID)
    if provider == .chatGPT {
      return ContextBudget(
        contextWindow: max(cloudMinimumContextWindow, metadata?.contextWindow ?? 0),
        outputTokens: metadata?.maximumOutputTokens ?? 16_384,
        overheadTokens: codexReserve,
        inputLimit: cloudInputLimit, promptTokens: promptTokens
      )
    }
    if provider == .claudeCode {
      // Claude Code adds its own protocol text even with a replacement system prompt.
      return ContextBudget(
        contextWindow: max(cloudMinimumContextWindow, metadata?.contextWindow ?? 0),
        outputTokens: metadata?.maximumOutputTokens ?? 8_192,
        overheadTokens: claudeCodeReserve,
        inputLimit: cloudInputLimit, promptTokens: promptTokens
      )
    }
    return ContextBudget(
      contextWindow: max(cloudMinimumContextWindow, metadata?.contextWindow ?? 0),
      outputTokens: min(cloudReplyReserve, metadata?.maximumOutputTokens ?? cloudReplyReserve),
      overheadTokens: 512,
      inputLimit: cloudInputLimit, promptTokens: promptTokens
    )
  }

  /// The limit an API request sends. The budget reserves less: input is capped far enough below
  /// every reviewed window to leave room for all of it.
  static func replyLimit(provider: CloudProviderID, modelID: String) -> Int {
    CloudModelCapabilities.metadata(provider: provider, modelID: modelID)
      .map { min(cloudReplyLimit, $0.maximumOutputTokens) } ?? cloudReplyReserve
  }
}

extension CloudModel {
  var contextBudget: ContextBudget {
    ModelContextPolicy.cloud(provider: provider, modelID: id)
  }
}

enum ChatContextError: LocalizedError, Equatable {
  case missingCurrentPrompt
  case oversizedPrompt(inputLimit: Int)
  case invalidText

  var errorDescription: String? {
    switch self {
    case .missingCurrentPrompt:
      "Enter a message before sending."
    case .oversizedPrompt(let inputLimit):
      "This message and its attached context exceed the selected model's input budget (\(inputLimit) tokens after reserving reply space). Shorten it or choose a model with a larger context. Your draft has been kept."
    case .invalidText:
      "This message contains a null character that the local model cannot read. Remove it and try again. Your draft has been kept."
    }
  }
}

struct PreparedConversation: Equatable, Sendable {
  let messages: [ChatMessage]
  let inputTokenCount: Int
  let omittedMessageCount: Int
  let budget: ContextBudget
  /// The input tokens the chat was trimmed to, where that is less than the budget.
  var historyLimitTokens: Int? = nil

  var notice: String? {
    guard omittedMessageCount > 0 else { return nil }
    return "\(omittedMessageCount) earlier messages were omitted from this request to fit the model's context or keep complete turns. Saved chat history is unchanged."
  }

  var usage: ContextUsage {
    ContextUsage(usedTokens: inputTokenCount + budget.promptTokens,
                 limitTokens: budget.availableInputTokens + budget.promptTokens,
                 historyLimitTokens: historyLimitTokens.map { $0 + budget.promptTokens })
  }
}

enum ChatContextPreparer {
  /// Uses the same complete-turn selection policy with an asynchronous runtime tokenizer.
  static func prepareAsync(
    _ messages: [ChatMessage], budget: ContextBudget,
    countTokens: ([ChatMessage]) async throws -> Int
  ) async throws -> PreparedConversation {
    var canonical = try prepare(messages, budget: budget, countTokens: { _ in 0 }).messages
    // Each count renders and tokenizes the request, so a chat that fits whole, as most do, is counted once.
    try Task.checkCancellation()
    let whole = try await countTokens(canonical)
    if whole >= 0, whole <= budget.availableInputTokens {
      return PreparedConversation(messages: canonical, inputTokenCount: whole,
        omittedMessageCount: messages.count - canonical.count, budget: budget)
    }
    var retained = [canonical[canonical.count - 1]]
    var count = canonical.count == 1 ? whole : try await countTokens(retained)
    guard count >= 0, count <= budget.availableInputTokens else {
      throw ChatContextError.oversizedPrompt(inputLimit: budget.availableInputTokens)
    }
    // As in `prepare`, a compacted chat's summary turn is the last thing dropped.
    var head: [ChatMessage] = []
    var droppedSummary = false
    if canonical.count > 2, ChatCompactor.isSummaryTurn(Array(canonical.prefix(2))) {
      let summary = Array(canonical.prefix(2))
      canonical.removeFirst(2)
      let candidateCount = try await countTokens(summary + retained)
      if candidateCount >= 0, candidateCount <= budget.availableInputTokens {
        head = summary
        count = candidateCount
      } else {
        droppedSummary = true
      }
    }
    // The most turns that fit, as more turns never count fewer tokens. All of them were too many
    // above, unless that was with a summary that has since been dropped.
    let turns = (canonical.count - 1) / 2
    var fits = 0
    var tooMany = droppedSummary ? turns + 1 : turns
    while tooMany - fits > 1 {
      try Task.checkCancellation()
      let middle = (fits + tooMany) / 2
      let candidate = Array(canonical.suffix(middle * 2 + 1))
      let candidateCount = try await countTokens(head + candidate)
      if candidateCount >= 0, candidateCount <= budget.availableInputTokens {
        fits = middle
        retained = candidate
        count = candidateCount
      } else {
        tooMany = middle
      }
    }
    retained = head + retained
    try Task.checkCancellation()
    return PreparedConversation(messages: retained, inputTokenCount: count,
      omittedMessageCount: messages.count - retained.count, budget: budget)
  }

  /// For a tool turn: drops older turns first so `reserve` tokens stay free for the turn's tool
  /// results (F35), at most half the budget so a small window still keeps some history. A current message too big for that goes alone, with the whole budget, so
  /// older turns never take the room left. The result carries the real budget, so the loop
  /// measures against all of it.
  static func prepare(
    _ messages: [ChatMessage], budget: ContextBudget, reserving reserve: Int,
    countTokens: ([ChatMessage]) throws -> Int
  ) throws -> PreparedConversation {
    var reserved = budget
    reserved.promptTokens += min(reserve, budget.availableInputTokens / 2)
    do {
      let prepared = try prepare(messages, budget: reserved, countTokens: countTokens)
      return PreparedConversation(messages: prepared.messages, inputTokenCount: prepared.inputTokenCount,
                                  omittedMessageCount: prepared.omittedMessageCount, budget: budget,
                                  historyLimitTokens: reserved.availableInputTokens)
    } catch ChatContextError.oversizedPrompt {
      guard let current = messages.last else { throw ChatContextError.missingCurrentPrompt }
      let alone = try prepare([current], budget: budget, countTokens: countTokens)
      return PreparedConversation(messages: alone.messages, inputTokenCount: alone.inputTokenCount,
                                  omittedMessageCount: messages.count - alone.messages.count, budget: budget)
    }
  }

  /// A request is a suffix of complete user/assistant turns plus the current user
  /// message. Empty placeholders and unanswered/otherwise orphaned turns stay on
  /// disk, but cannot become misleading context for a later question.
  static func prepare(
    _ messages: [ChatMessage],
    budget: ContextBudget,
    countTokens: ([ChatMessage]) throws -> Int
  ) throws -> PreparedConversation {
    let messages = messages.map(ConversationContextPrompt.expand)
    guard var current = messages.last, current.role == .user,
          !current.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ChatContextError.missingCurrentPrompt
    }
    if current.extendedThinking == true, !current.content.hasPrefix(ThinkCommand.guidance) {
      current.content = ThinkCommand.guidance + "\n\n" + current.content
    }
    var retained = [current]
    var tokenCount = try countTokens(retained)
    guard budget.outputTokens > 0, tokenCount <= budget.availableInputTokens else {
      throw ChatContextError.oversizedPrompt(inputLimit: budget.availableInputTokens)
    }

    // A compacted chat's summary turn (F35) is the last thing dropped, not the first: it stands
    // for the whole earlier chat.
    var ranges = turnRanges(messages)
    var head: [ChatMessage] = []
    if let first = ranges.first, ChatCompactor.isSummaryTurn(Array(messages[first])) {
      ranges.removeFirst()
      let candidate = Array(messages[first]) + retained
      let candidateCount = try countTokens(candidate)
      if candidateCount <= budget.availableInputTokens {
        head = Array(messages[first])
        tokenCount = candidateCount
      }
    }
    for turn in ranges.reversed().map({ Array(messages[$0]) }) {
      let candidate = head + turn + retained
      let candidateCount = try countTokens(candidate)
      guard candidateCount <= budget.availableInputTokens else { break }
      retained = turn + retained
      tokenCount = candidateCount
    }
    retained = head + retained
    return PreparedConversation(
      messages: retained,
      inputTokenCount: tokenCount,
      omittedMessageCount: messages.count - retained.count,
      budget: budget
    )
  }
}

extension ChatContextPreparer {
  /// The complete user/assistant turns before the current (last) message, oldest first, by
  /// position in `messages` (expanded, as requests are counted).
  static func turnRanges(_ messages: [ChatMessage]) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var index = 0
    while index + 1 < messages.count - 1 {
      let user = messages[index]
      let assistant = messages[index + 1]
      if user.role == .user, assistant.role == .assistant,
         !user.content.isEmpty, !assistant.content.isEmpty {
        ranges.append(index..<index + 2)
        index += 2
      } else {
        index += 1
      }
    }
    return ranges
  }
}

enum CloudContext {
  private struct Message: Encodable {
    let role: String
    let content: String
  }

  /// Sorted keys make the transcript identical for identical messages.
  static func encodedMessages(_ messages: [ChatMessage]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(messages.map { Message(role: $0.role.rawValue, content: $0.content) })
  }

  static func codexPrompt(_ messages: [ChatMessage]) throws -> String {
    if messages.count == 1 { return messages[0].content }
    return "Continue this conversation:\n" + String(decoding: try encodedMessages(messages), as: UTF8.self)
  }

  static func inputTokenCount(_ messages: [ChatMessage], provider: CloudProviderID) throws -> Int {
    try ContextEstimate.cloudTokens(messages, provider: provider)
  }

  /// The system prompt and tool definitions the provider's client sends with `toolbox` (or
  /// without tools). Claude Code's prompts hold every line of Codex's, so they bound both CLIs;
  /// text the CLIs add themselves is the policy's reserve.
  static func promptTokens(provider: CloudProviderID, toolbox: (any AgentToolbox)?) -> Int {
    let system = switch (provider, toolbox) {
    case (.chatGPT, nil), (.claudeCode, nil): ClaudeCodeRuntime.systemPrompt
    case (.chatGPT, let toolbox?), (.claudeCode, let toolbox?): ClaudeCodeToolMode.systemPrompt(toolbox, providerSearch: true)
    case (_, nil): ChatResponseStyle.instructions
    case (_, let toolbox?): CloudToolLoop.systemPrompt(toolbox)
    }
    let tools = toolbox.map { toolbox in
      (try? JSONEncoder().encode(CodexValue.array(toolbox.definitions.map(\.codex)))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    } ?? ""
    return ContextEstimate.tokens(system) + ContextEstimate.tokens(tools)
  }

  /// Codex File Mode's thread: its instructions, the attached selection and the file tools.
  static func promptTokens(fileMode selection: WorkspaceSelection) -> Int {
    let thread = CodexFileMode.threadParameters(model: "", selection: selection)
    let tools = (try? JSONEncoder().encode(thread["dynamicTools"])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    return ContextEstimate.tokens((thread["baseInstructions"].string ?? "") + (thread["developerInstructions"].string ?? ""))
      + ContextEstimate.tokens(tools)
  }

  static func prepare(_ request: ChatRequest, toolbox: (any AgentToolbox)? = nil,
                      fileMode: WorkspaceSelection? = nil) throws -> PreparedConversation {
    try ScreenRequestGuard.validateCloud(request)
    guard let provider = CloudProviderID(rawValue: request.route.providerID) else {
      throw CloudProviderError.invalidResponse
    }
    if CloudModelCapabilities.compatibility(provider: provider, modelID: request.route.modelID) == .unsupported {
      throw CloudProviderError.unsupportedModel(provider, modelID: request.route.modelID)
    }
    let budget = ModelContextPolicy.cloud(provider: provider, modelID: request.route.modelID,
                                          promptTokens: fileMode.map { promptTokens(fileMode: $0) }
                                            ?? promptTokens(provider: provider, toolbox: toolbox))
    let count = { (messages: [ChatMessage]) in try inputTokenCount(messages, provider: provider) + (request.image == nil ? 0 : 4096) }
    // A tool turn keeps room for one full-size search result (F35).
    guard toolbox != nil else { return try ChatContextPreparer.prepare(request.messages, budget: budget, countTokens: count) }
    return try ChatContextPreparer.prepare(request.messages, budget: budget,
      reserving: ToolStepBudget.reserve(cap: WebSearchLimits.evidenceTokens), countTokens: count)
  }
}

/// Shared response style guidance, independent of provider and persisted history.
enum ChatResponseStyle {
  static let instructions = """
    Be quick and helpful. Lead with the answer or requested edit. For everyday questions, aim for one short paragraph or 3–5 brief bullets, usually under 150 words. Include the details needed to act, but skip preambles, repeated conclusions, unsolicited follow-up offers, and unnecessary headings. For edits, return the revised text with only essential explanation. Expand when the user asks for depth or when accuracy, safety, or a complete deliverable requires it; never omit essential steps or truncate code to meet a length target.
    For nearby or local-weather questions, use a place named by the user or approximate location supplied for this request. If neither is available, ask for a city or area; never guess the user's location or invent current weather or opening hours.
    Use clean standard Markdown, with headings, lists, links and tables when useful. Do not put backslashes before Markdown formatting characters. Preserve literal backslashes in paths and code; put code and paths in code spans or fenced code blocks. Write math as plain text (x², √2), not LaTeX.
    """
}
