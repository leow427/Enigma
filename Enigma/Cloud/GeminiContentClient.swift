import Foundation

struct GeminiContentClient: ChatProvider {
  /// Gemini 3 thinks at medium unless told otherwise, which held free replies for up to 40 s,
  /// so it gets low (the lowest every 3.x Flash accepts) and high only for /think. 3.5 Flash-Lite
  /// gets minimal, Google's own default for it (owner, 2026-12-21).
  static func thinkingConfig(model: String, thinks: Bool) -> [String: Any]? {
    if let version = CloudModelCapabilities.geminiVersion(model), version >= 3 {
      return ["thinkingLevel": thinks ? "high" : version >= 3.5 && model.contains("-flash-lite") ? "minimal" : "low"]
    }
    return thinks ? ["thinkingBudget": 2_048] : nil
  }

  let credentialStore: any CloudCredentialStore
  let transport: any CloudNetworkTransport

  /// The free pool moves on to another model instead of trying a busy one again.
  var retryDelays = CloudToolLoop.retryDelays

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    CloudToolLoop.stream { continuation in
      guard request.route.providerID == CloudProviderID.gemini.rawValue else { throw CloudProviderError.invalidResponse }
      let prepared = try CloudContext.prepare(request)
      guard let key = try credentialStore.apiKey(for: .gemini), !key.isEmpty else { throw CloudProviderError.missingAPIKey(.gemini) }
      let model = request.route.modelID
      var generationConfig: [String: Any] = ["maxOutputTokens": ModelContextPolicy.replyLimit(provider: .gemini, modelID: model)]
      generationConfig["thinkingConfig"] = Self.thinkingConfig(model: model, thinks: ThinkCommand.enabled(in: prepared.messages))
      try await CloudToolLoop.streamReply(GeminiToolStreamAssembler(), CloudToolLoop.streamPost(Self.streamURL(model: model),
        headers: ["x-goog-api-key": key], body: [
          "contents": MultimodalSerialization.messages(prepared.messages, image: request.image, format: .gemini),
          "generationConfig": generationConfig,
          "systemInstruction": ["parts": [["text": ChatResponseStyle.instructions]]],
        ], provider: .gemini, transport: transport, retryDelays: retryDelays)) { continuation.yield($0) }
    }
  }

  static func streamURL(model: String) throws -> URL {
    guard model.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil,
          let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse") else {
      throw CloudProviderError.invalidResponse
    }
    return url
  }
}
