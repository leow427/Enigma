import Foundation

enum LocalFileRuntime {
  static func executable(for model: LocalModel, environment: [String: String] = ProcessInfo.processInfo.environment,
                         tools: URL = LocalFileRuntimeSetup.directory) -> URL? {
    let system = TestHost.isIsolated ? [] : ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
    // One Enigma installed comes first, even an older one: Homebrew's may be any version.
    return first(own(model, environment)) ?? first(ofInstalledModels())
      ?? first(LocalFileRuntimeSetup.olderExecutables(in: tools)) ?? first(system)
  }

  /// Whether today's server, or the one an installed model came with, can run it. One from Homebrew may
  /// be any version, so Settings still offers Enigma's own, as it does over older file tools.
  static func hasOwnRuntime(for model: LocalModel, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
    (first(own(model, environment)) ?? first(ofInstalledModels())) != nil
  }

  private static func own(_ model: LocalModel, _ environment: [String: String]) -> [String] {
    [model.visionConfiguration?.serverExecutableURL.path, LocalFileRuntimeSetup.executable.path,
     environment["AI_SPOTLIGHT_LLAMA_SERVER_PATH"]].compactMap { $0 }
  }

  /// Reads the library from the disk, so it is asked after the model's own.
  private static func ofInstalledModels() -> [String] {
    LocalModelInstallationStore().installedModels().compactMap { $0.visionConfiguration?.serverExecutableURL.path }
  }

  private static func first(_ candidates: [String]) -> URL? {
    candidates.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
  }

  static func textArguments(model: LocalModel, port: UInt16, alias: String) throws -> [String] {
    guard model.fileURL.isFileURL, model.fileURL.pathExtension.lowercased() == "gguf",
          FileManager.default.isReadableFile(atPath: model.fileURL.path), executable(for: model) != nil else {
      throw FileModeError.operation("Local File Mode needs llama-server. Open Settings → On this Mac → Files → Local file tools → Install, or choose a recommended model with its included runtime. Your files stay on this Mac.")
    }
    return ["-m", model.fileURL.path, "--host", "127.0.0.1", "--port", String(port),
      "--alias", alias, "--ctx-size", String(contextWindow(for: model)), "--parallel", "1", "--offline",
      "--no-webui", "--jinja", "--no-context-shift", "--cache-ram", "0", "--ctx-checkpoints", String(contextCheckpoints),
      "--reasoning-budget", "-1", "--fit", "off"]
  }

  /// How many copies of a sliding-window or hybrid model's memory the server keeps, to go back to
  /// where a chat's next turn starts. Its own default of 32 can hold several GB on Gemma 4.
  /// `LocalMultimodalProfile.runtimeReserve` covers two, except on Gemma 4 31B.
  static let contextCheckpoints = 2

  static func contextWindow(for model: LocalModel) -> Int {
    // The window chosen for this Mac (F35), else the package's.
    model.runtimeContextWindow ?? model.visionConfiguration?.contextWindow
      ?? max(4_096, min(16_384, model.catalogDescriptor?.recommendedContextSize ?? 8_192))
  }

  static func validateBudget(promptTokens: Int, maximumTokens: Int, contextWindow: Int) throws {
    guard promptTokens >= 0, (128...4_096).contains(maximumTokens), (4_096...32_768).contains(contextWindow) else {
      throw FileModeError.invalidArguments
    }
    guard promptTokens < contextWindow - maximumTokens - 64 else { throw FileModeError.contextExhausted }
  }

  /// `cachePrompt` lets the server reuse what it read last: a chat's system prompt and tools, or
  /// a File Mode task's earlier steps. `stream` is for chat turns only.
  static func payload(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], alias: String,
                      maximumTokens: Int = 1_024, stream: Bool = false, cachePrompt: Bool = false,
                      requiresTool: Bool = false, temperature: Double = 0) throws -> CodexValue {
    let encoded = try JSONEncoder().encode(messages)
    let thinks = messages.first?.extendedThinking == true
    var body: [String: CodexValue] = ["model": .string(alias), "messages": try JSONDecoder().decode(CodexValue.self, from: encoded),
      "tools": .array(tools.map(\.llama)), "tool_choice": .string(requiresTool ? "required" : "auto"), "parallel_tool_calls": .bool(false),
      "chat_template_kwargs": .object(["enable_thinking": .bool(thinks)]),
      "stream": .bool(stream), "max_tokens": .number(Double(maximumTokens)), "temperature": .number(temperature), "cache_prompt": .bool(cachePrompt)]
    // Half the reply's tokens, so an answer always has room. Without /think, `enable_thinking` is enough.
    if thinks { body["reasoning_budget_tokens"] = .number(Double(ThinkCommand.localThinkingTokens)) }
    return .object(body)
  }

  static func response(_ data: Data) throws -> AgentInferenceMessage {
    let value = try JSONDecoder().decode(CodexValue.self, from: data)
    guard let choice = value["choices"].array?.first else { throw FileModeError.invalidArguments }
    if choice["finish_reason"].string == "length" { throw FileModeError.incompleteResponse }
    guard ["stop", "tool_calls"].contains(choice["finish_reason"].string ?? "") else {
      throw FileModeError.operation("The local runtime stopped with an unsupported finish reason. No calls from that response were executed. Review keeps earlier edits.")
    }
    let message = try JSONDecoder().decode(AgentInferenceMessage.self, from: JSONEncoder().encode(choice["message"]))
    guard message.role == "assistant",
          !(message.content ?? "").isEmpty || !(message.toolCalls ?? []).isEmpty else { throw FileModeError.invalidArguments }
    return message
  }
}

/// Assembles a streamed chat completion into one assistant message. Reasoning is dropped,
/// and a call is returned only from a stream the server finished.
struct LocalToolStreamAssembler {
  private var content = ""
  private var calls: [Int: (id: String?, name: String, arguments: String)] = [:]
  private var finishReason: String?

  /// Whether the server finished its reply, usable or not.
  var isComplete: Bool { finishReason != nil }

  /// Whether the reply ended at its length limit.
  var wasCutOff: Bool { finishReason == "length" }

  /// Takes one server-sent event's data and returns the answer text it adds, if any.
  mutating func consume(_ data: String) throws -> String? {
    if data == "[DONE]" { return nil }
    let value = try JSONDecoder().decode(CodexValue.self, from: Data(data.utf8))
    guard value["error"] == .null else {
      throw LocalInferenceError.serverError()
    }
    guard let choice = value["choices"].array?.first else { return nil }
    if let reason = choice["finish_reason"].string { finishReason = reason }
    let delta = choice["delta"]
    for call in delta["tool_calls"].array ?? [] {
      guard let index = call["index"].integer else { throw FileModeError.invalidArguments }
      var entry = calls[index] ?? (nil, "", "")
      if let id = call["id"].string { entry.id = id }
      entry.name += call["function"]["name"].string ?? ""
      entry.arguments += call["function"]["arguments"].string ?? ""
      calls[index] = entry
    }
    guard let text = delta["content"].string, !text.isEmpty else { return nil }
    content += text
    return text
  }

  /// The finished message. A stream that never finished (cut, or still mid-call) throws.
  /// As on plain turns, an answer that reaches the output limit simply ends there; a call
  /// it cut off never runs. One with neither text nor a call can still end a turn that proposed a
  /// revision; whether the whole reply is empty is the chat's to say (`finishGeneration`).
  func finish() throws -> AgentInferenceMessage {
    guard let finishReason else { throw CloudProviderError.streamEndedUnexpectedly }
    guard ["stop", "tool_calls", "length"].contains(finishReason) else {
      throw AgentToolError.invalidResponse("The local model stopped for an unexpected reason. Nothing from that reply was run.")
    }
    if finishReason == "length" && !calls.isEmpty {
      throw AgentToolError.invalidResponse("The local model reached its reply limit in the middle of a tool call. Nothing from that reply was run.")
    }
    let toolCalls = try calls.keys.sorted().map { index in
      let call = calls[index]!
      guard !call.name.isEmpty else {
        throw AgentToolError.invalidResponse("The local model sent a tool call without a name. Nothing from that reply was run.")
      }
      return AgentToolCall(id: call.id ?? "call\(index)", function: .init(name: call.name, arguments: call.arguments))
    }
    return AgentInferenceMessage(role: "assistant", content: content.isEmpty ? nil : content,
                                 toolCalls: toolCalls.isEmpty ? nil : toolCalls)
  }
}
