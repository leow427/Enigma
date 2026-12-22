import Foundation

struct CloudProviderRegistry: Sendable {
  static let live = CloudProviderRegistry(
    credentialStore: KeychainCredentialStore(),
    transport: URLSessionCloudTransport.shared
  )

  let openAI: any ChatProvider
  let anthropic: any ChatProvider
  let chatGPT: any ChatProvider
  let claudeCode: any ChatProvider
  let gemini: any ChatProvider
  let free: any ChatProvider

  init(
    openAI: any ChatProvider, anthropic: any ChatProvider, chatGPT: any ChatProvider,
    gemini: (any ChatProvider)? = nil, claudeCode: (any ChatProvider)? = nil
  ) {
    self.openAI = openAI
    self.anthropic = anthropic
    self.chatGPT = chatGPT
    self.claudeCode = claudeCode ?? ClaudeCodeSubscriptionClient.live
    self.gemini = gemini ?? GeminiContentClient(credentialStore: KeychainCredentialStore(), transport: URLSessionCloudTransport.shared)
    free = FreeModelPool.live(gemini: self.gemini, credentialStore: KeychainCredentialStore())
  }

  init(
    credentialStore: any CloudCredentialStore,
    transport: any CloudNetworkTransport,
    chatGPT: any ChatProvider = CodexSubscriptionClient.live,
    claudeCode: any ChatProvider = ClaudeCodeSubscriptionClient.live,
    free: (any ChatProvider)? = nil
  ) {
    self.chatGPT = chatGPT
    self.claudeCode = claudeCode
    gemini = GeminiContentClient(credentialStore: credentialStore, transport: transport)
    self.free = free ?? FreeModelPool.live(gemini: gemini, credentialStore: credentialStore)
    openAI = OpenAIResponsesClient(
      credentialStore: credentialStore,
      transport: transport
    )
    anthropic = AnthropicMessagesClient(
      credentialStore: credentialStore,
      transport: transport
    )
  }

  func provider(for id: CloudProviderID) -> any ChatProvider {
    NewestModelProvider.wrapping(client(for: id), for: id)
  }

  private func client(for id: CloudProviderID) -> any ChatProvider {
    switch id {
    case .chatGPT: chatGPT
    case .claudeCode: claudeCode
    case .openAI: openAI
    case .anthropic: anthropic
    case .gemini: gemini
    case .free: free
    }
  }
}

struct OpenAIResponsesClient: ChatProvider {
  let credentialStore: any CloudCredentialStore
  let transport: any CloudNetworkTransport
  let responsesURL: URL

  init(
    credentialStore: any CloudCredentialStore,
    transport: any CloudNetworkTransport,
    responsesURL: URL = URL(string: "https://api.openai.com/v1/responses")!
  ) {
    self.credentialStore = credentialStore
    self.transport = transport
    self.responsesURL = responsesURL
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    CloudToolLoop.stream { continuation in
      guard request.route.providerID == CloudProviderID.openAI.rawValue else {
        throw CloudProviderError.invalidResponse
      }
      guard let apiKey = try credentialStore.apiKey(for: .openAI), !apiKey.isEmpty else {
        throw CloudProviderError.missingAPIKey(.openAI)
      }

      let prepared = try CloudContext.prepare(request)
      var body: [String: Any] = [
        "model": request.route.modelID,
        "instructions": ChatResponseStyle.instructions,
        "input": try MultimodalSerialization.messages(prepared.messages, image: request.image, format: .openAIResponses),
        "stream": true, "store": false, "max_output_tokens": ModelContextPolicy.replyLimit(provider: .openAI, modelID: request.route.modelID),
      ]
      if ThinkCommand.enabled(in: prepared.messages), CloudModelCapabilities.reasons(openAIModel: request.route.modelID) {
        body["reasoning"] = ["effort": "high"]
      }
      try await CloudToolLoop.streamReply(OpenAIToolStreamAssembler(), CloudToolLoop.streamPost(responsesURL,
        headers: ["Authorization": "Bearer \(apiKey)"], body: body, provider: .openAI, transport: transport)) {
        continuation.yield($0)
      }
    }
  }
}

struct AnthropicMessagesClient: ChatProvider {
  let credentialStore: any CloudCredentialStore
  let transport: any CloudNetworkTransport
  let messagesURL: URL

  init(
    credentialStore: any CloudCredentialStore,
    transport: any CloudNetworkTransport,
    messagesURL: URL = URL(string: "https://api.anthropic.com/v1/messages")!
  ) {
    self.credentialStore = credentialStore
    self.transport = transport
    self.messagesURL = messagesURL
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    CloudToolLoop.stream { continuation in
      guard request.route.providerID == CloudProviderID.anthropic.rawValue else {
        throw CloudProviderError.invalidResponse
      }
      guard let apiKey = try credentialStore.apiKey(for: .anthropic), !apiKey.isEmpty else {
        throw CloudProviderError.missingAPIKey(.anthropic)
      }

      let prepared = try CloudContext.prepare(request)
      var body: [String: Any] = [
        "model": request.route.modelID,
        "max_tokens": ModelContextPolicy.replyLimit(provider: .anthropic, modelID: request.route.modelID),
        "system": ChatResponseStyle.instructions,
        "messages": try MultimodalSerialization.messages(prepared.messages, image: request.image, format: .anthropic),
        "stream": true,
      ]
      // Writing the cache costs more than reading it saves on a question with no follow-up.
      if prepared.messages.contains(where: { $0.role == .assistant }) { body["cache_control"] = Self.cacheControl }
      if ThinkCommand.enabled(in: prepared.messages) { body.merge(Self.thinking(modelID: request.route.modelID)) { $1 } }
      try await CloudToolLoop.streamReply(AnthropicToolStreamAssembler(), CloudToolLoop.streamPost(messagesURL,
        headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
        body: body, provider: .anthropic, transport: transport)) { continuation.yield($0) }
    }
  }

  /// Keeps the request so far in Anthropic's memory for five minutes, so the next step or
  /// question doesn't have it read again at full price.
  static let cacheControl = ["type": "ephemeral"]

  static func thinking(modelID: String) -> [String: Any] {
    let manual = ["claude-3", "claude-sonnet-4-202", "claude-opus-4-202", "claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1", "claude-opus-4-5"].contains { modelID.hasPrefix($0) }
    return manual ? ["thinking": ["type": "enabled", "budget_tokens": 2_048]]
      : ["thinking": ["type": "adaptive"], "output_config": ["effort": "high"]]
  }

  /// Whether `tool_choice` `tool` (and `any`) is allowed. Claude Opus 5.5, Sonnet 5.5, Fable 5.1
  /// and Mythos 5.1 return a 400 for it whatever the thinking settings (define-tools docs,
  /// "Forcing tool use", checked 2026-10-29); later versions of those families are assumed to too.
  static func acceptsForcedToolChoice(modelID: String) -> Bool {
    let firstRejecting: [String: (Int, Int)] = ["opus": (5, 5), "sonnet": (5, 5), "fable": (5, 1), "mythos": (5, 1)]
    let parts = modelID.split(separator: "-")
    guard parts.count >= 3, parts[0] == "claude", let first = firstRejecting[String(parts[1])],
          let major = Int(parts[2]) else { return true }
    // A dated snapshot such as claude-opus-5-20261001 has no minor version.
    let minor = parts.count > 3 ? Int(parts[3]).flatMap { $0 < 1_000 ? $0 : nil } ?? 0 : 0
    return (major, minor) < first
  }
}
