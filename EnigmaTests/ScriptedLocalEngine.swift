import Foundation
@testable import Enigma

/// A plain local turn as scripted engines see it.
struct LocalModelRequest: Sendable, Equatable {
  let messages: [ChatMessage]
  var maximumTokenCount = ModelContextPolicy.localOutputTokens
  var temperature: Float = 0.7
  var prompt: String { messages.last?.content ?? "" }
}

/// A test's local engine: the library of models and the server that runs them in one. The chat uses
/// it for both, so a script only says what is installed and how it answers.
protocol ScriptedLocalEngine: LocalModelEngine, LocalVisionServing {
  func prepare(_ request: LocalModelRequest) async throws -> PreparedConversation
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error>
  func unload() async
  func benchmark() async throws -> LocalBenchmarkMetrics?
  /// A download that installs with no word to the chat first.
  func download(_ model: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel
}

/// What a script says nothing about: one model at most, nothing recorded, no reply and no download.
///
/// A fake's method with a slightly different signature from the one here isn't used, and nothing
/// says so. After writing one, delete the default for a moment and check that the fake still compiles.
extension ScriptedLocalEngine {
  func install(_ model: LocalModel) async throws {}
  func installedModels() async -> [LocalModel] { await installedModel().map { [$0] } ?? [] }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.invalidModelFile
  }
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } }
  func checkLibrary() async throws {}
  func startNewLibrary() async throws {}
  func deleteModel(id: String) async throws {
    throw LocalInferenceError.bridgeFailure("This model cannot be deleted by the current local engine.")
  }
  func download(_ model: LocalModelDescriptor, beforeCommit: @escaping @Sendable () async throws -> Void,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    try await download(model, progress: progress)
  }

  /// Counts bytes, in the installed model's window.
  func prepare(_ request: LocalModelRequest) async throws -> PreparedConversation {
    let contextWindow = await installedModel()?.contextWindow ?? ModelContextPolicy.localContextWindow
    return try ChatContextPreparer.prepare(
      request.messages,
      budget: ContextBudget(contextWindow: contextWindow, outputTokens: request.maximumTokenCount, overheadTokens: 256),
      countTokens: { $0.reduce(0) { $0 + $1.content.utf8.count + 32 } })
  }
  func benchmark() async throws -> LocalBenchmarkMetrics? { nil }

  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
               maximumTokens: Int?) async throws -> PreparedConversation {
    try await prepare(LocalModelRequest(messages: messages, maximumTokenCount: maximumTokens ?? ThinkCommand.localOutputTokens(messages)))
  }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, maximumTokens: Int?, temperature: Float,
              onCutOff: @escaping @Sendable () async -> Void) -> AsyncThrowingStream<String, Error> {
    stream(LocalModelRequest(messages: messages, maximumTokenCount: maximumTokens ?? ThinkCommand.localOutputTokens(messages),
                             temperature: temperature))
  }
  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics? { try await benchmark() }
}

/// A Mac with no model installed.
struct EmptyEngine: ScriptedLocalEngine {
  func installedModel() async -> LocalModel? { nil }
}

extension LocalVisionServing {
  /// Counts bytes, as the real engine does when its server has no tokenizer.
  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
               maximumTokens: Int?) async throws -> PreparedConversation {
    try LlamaServerVisionEngine.prepare(messages: messages, image: image, model: model, outputTokens: maximumTokens)
  }
  func warm(messages: [ChatMessage], model: LocalModel) async -> LocalWarmUpResult { .ready }
  func unload() async {}
  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics? { nil }
}

extension LocalToolInference {
  func unload() async {}
  /// With no prompt cache there is nothing to warm.
  func warmTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async -> LocalWarmUpResult { .ready }
  /// A script that doesn't stream answers its step whole.
  func streamTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                   requiredTool: String?, temperature: Double) -> AsyncThrowingStream<LocalToolStreamEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let message = try await completeTools(messages: messages, tools: tools, model: model)
          if let content = message.content, !content.isEmpty { continuation.yield(.text(content)) }
          continuation.yield(.message(message))
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
      continuation.onTermination = { @Sendable _ in task.cancel() }
    }
  }
}

/// Short forms for the tests of the engine itself. They belong to it and not to its protocols, so a
/// script can't answer one by mistake and miss what the app asks for.
extension LlamaServerVisionEngine {
  nonisolated func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation {
    try await prepare(messages: messages, image: image, model: model, maximumTokens: nil)
  }
  nonisolated func stream(messages: [ChatMessage], image: PreparedScreenImage? = nil, model: LocalModel, maximumTokens: Int? = nil,
                          temperature: Float = 0.7) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, maximumTokens: maximumTokens, temperature: temperature, onCutOff: {})
  }
  nonisolated func streamTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                               requiredTool: String?) -> AsyncThrowingStream<LocalToolStreamEvent, Error> {
    streamTools(messages: messages, tools: tools, model: model, requiredTool: requiredTool, temperature: 0)
  }
}

/// The start of a GGUF file, which is all the app reads itself.
enum GGUFFixture {
  static let header = Data([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0])
  /// One that says how a chat is written, as an instruct model's does.
  static let chat = header + Data(repeating: 0, count: 16) + template("{{ messages }}")

  /// The number of tokens it was trained on, as the file says it.
  static func trained(on tokens: UInt32) -> Data {
    let name = "llama.context_length"
    return length(name) + Data(name.utf8) + Data([4, 0, 0, 0]) + withUnsafeBytes(of: tokens.littleEndian) { Data($0) }
  }

  static func template(_ text: String) -> Data {
    let name = "tokenizer.chat_template"
    return length(name) + Data(name.utf8) + Data([8, 0, 0, 0]) + length(text) + Data(text.utf8)
  }
  private static func length(_ text: String) -> Data { withUnsafeBytes(of: UInt64(text.utf8.count).littleEndian) { Data($0) } }
}
