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
}

extension ScriptedLocalEngine {
  /// Counts bytes, in the installed model's window.
  func prepare(_ request: LocalModelRequest) async throws -> PreparedConversation {
    let contextWindow = await installedModel()?.contextWindow ?? ModelContextPolicy.localContextWindow
    return try ChatContextPreparer.prepare(
      request.messages,
      budget: ContextBudget(contextWindow: contextWindow, outputTokens: request.maximumTokenCount, overheadTokens: 256),
      countTokens: { $0.reduce(0) { $0 + $1.content.utf8.count + 32 } })
  }
  func benchmark() async throws -> LocalBenchmarkMetrics? { nil }

  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation {
    try await prepare(LocalModelRequest(messages: messages, maximumTokenCount: ThinkCommand.localOutputTokens(messages)))
  }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, temperature: 0.7)
  }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
              temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(LocalModelRequest(messages: messages, maximumTokenCount: ThinkCommand.localOutputTokens(messages), temperature: temperature))
  }
  func prepare(messages: [ChatMessage], model: LocalModel, maximumTokens: Int) async throws -> PreparedConversation {
    try await prepare(LocalModelRequest(messages: messages, maximumTokenCount: maximumTokens))
  }
  func stream(messages: [ChatMessage], model: LocalModel, maximumTokens: Int, temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(LocalModelRequest(messages: messages, maximumTokenCount: maximumTokens, temperature: temperature))
  }
  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics? { try await benchmark() }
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
