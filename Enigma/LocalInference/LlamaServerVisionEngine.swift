import AppKit
import Darwin
import Foundation
import Synchronization

protocol LocalVisionServing: Sendable {
  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) -> AsyncThrowingStream<String, Error>
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, temperature: Float) -> AsyncThrowingStream<String, Error>
  /// Loads `model` and reads `messages` as a plain turn would send them, so that turn starts
  /// quickly. False when the model failed to load or read them.
  func warm(messages: [ChatMessage], model: LocalModel) async -> Bool
  /// `onCutOff` runs before the stream ends when the reply reached its length limit.
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, temperature: Float,
              onCutOff: @escaping @Sendable () async -> Void) -> AsyncThrowingStream<String, Error>
  /// These two for a step with its own reply limit, such as a chat's summary, not a turn's.
  func prepare(messages: [ChatMessage], model: LocalModel, maximumTokens: Int) async throws -> PreparedConversation
  func stream(messages: [ChatMessage], model: LocalModel, maximumTokens: Int, temperature: Float) -> AsyncThrowingStream<String, Error>
  func unload() async
  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics?
}

extension LocalVisionServing {
  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation {
    try LlamaServerVisionEngine.prepare(messages: messages, image: image, model: model)
  }
  func warm(messages: [ChatMessage], model: LocalModel) async -> Bool { true }
  func unload() async { }
  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics? { nil }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model)
  }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, temperature: Float,
              onCutOff: @escaping @Sendable () async -> Void) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, temperature: temperature)
  }
  func prepare(messages: [ChatMessage], model: LocalModel, maximumTokens: Int) async throws -> PreparedConversation {
    try await prepare(messages: messages, image: nil, model: model)
  }
  func stream(messages: [ChatMessage], model: LocalModel, maximumTokens: Int, temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: nil, model: model, temperature: temperature)
  }
}

enum LocalVisionModelValidation {
  static func validate(_ model: LocalModel) throws {
    guard let config = model.visionConfiguration,
          (4096...32768).contains(config.contextWindow), (4096...32768).contains(model.contextWindow),
          model.fileURL.resolvingSymlinksInPath() != config.projectorURL.resolvingSymlinksInPath(),
          FileManager.default.isExecutableFile(atPath: config.serverExecutableURL.path) else {
      throw LocalInferenceError.bridgeFailure("Choose a local vision GGUF, its matching mmproj GGUF, and a current llama-server executable.")
    }
    for url in [model.fileURL, config.projectorURL] { try validateGGUF(url) }
  }

  /// Refuses a model file that names no chat format. The server would answer in one it makes up, which
  /// a model that isn't made for chat can't follow.
  static func validateChatTemplate(_ url: URL) throws {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    // The file's description comes first, with the model's whole vocabulary: about 20 MB at most.
    let start = try file.read(upToCount: 64 * 1_024 * 1_024) ?? Data()
    // As GGUF stores it: the length of the key, the key, then 8, which says its value is text.
    let name = "tokenizer.chat_template"
    let key = withUnsafeBytes(of: UInt64(name.utf8.count).littleEndian) { Data($0) } + Data(name.utf8) + Data([8, 0, 0, 0])
    // After it, the length of the text.
    guard let found = start.range(of: key), start[found.upperBound...].prefix(8).contains(where: { $0 != 0 }) else {
      throw LocalInferenceError.bridgeFailure("This model has no chat template. Choose a GGUF instruct/chat model.")
    }
  }

  /// The most tokens a model file says it was trained on, or nil when it doesn't say near its start,
  /// where the model's sizes come before its vocabulary.
  static func trainedWindow(_ url: URL) -> Int? {
    guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    // The end of the key ("llama.context_length"), then 4, which says its value is a 32-bit number.
    let key = Data(".context_length".utf8) + Data([4, 0, 0, 0])
    guard let start = try? file.read(upToCount: 1_024 * 1_024), let found = start.range(of: key) else { return nil }
    let value = start[found.upperBound...].prefix(4)
    guard value.count == 4 else { return nil }
    let window = value.reversed().reduce(0) { $0 << 8 | Int($1) }
    return window > 0 ? window : nil
  }

  /// A GGUF by its first bytes, whatever its name says.
  static func validateGGUF(_ url: URL) throws {
    guard url.isFileURL, url.pathExtension.lowercased() == "gguf" else { throw LocalInferenceError.invalidModelFile }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let header = try file.read(upToCount: 8), header.count == 8,
          Array(header.prefix(4)) == [0x47, 0x47, 0x55, 0x46],
          header[4] == 2 || header[4] == 3, header[5...7].allSatisfy({ $0 == 0 }) else {
      throw LocalInferenceError.invalidModelFile
    }
  }
}

/// One resident main model, the catalogue's or an imported one, serves text, images, planning and
/// answers. The child owns no conversation state: every call supplies the complete prepared messages.
actor LlamaServerVisionEngine: LocalVisionServing, LocalToolInference {
  private var runtime: LocalModelRuntimeSession?
  private var activeID: UUID?
  /// The request whose reply is streaming, so stopping it can keep the server.
  private var streamingID: UUID?
  private var tokenizerUnavailable = false
  private var idleTask: Task<Void, Never>?
  private var idleID: UUID?
  private var warmUp: Task<Bool, Never>?
  /// What the prompt cache starts with, once a tool turn or a warm-up read it; nil after
  /// anything that replaced it, or a new server.
  private var cachedPrefix: CachedPrefix?

  private enum CachedPrefix: Equatable {
    /// A tool turn's system message and tools.
    case tools(system: AgentInferenceMessage?, [CodexValue])
    /// A plain turn's messages, by what the model reads of them.
    case plain([[String]], thinking: Bool)
  }

  /// What a warm-up reads into the prompt cache.
  private enum WarmUp {
    case tools([AgentInferenceMessage], [AgentToolDefinition])
    case plain([ChatMessage])

    var prefix: CachedPrefix {
      switch self {
      case .tools(let messages, let tools): .tools(system: messages.first, tools.map(\.llama))
      case .plain(let messages):
        .plain(messages.map { [$0.role.rawValue, ConversationContextPrompt.expand($0).content] },
               thinking: ThinkCommand.enabled(in: messages))
      }
    }
  }
  private let idleDelay: Duration
  private let idleSleep: @Sendable (Duration) async throws -> Void
  private let fileMaximumTokens: Int
  private let fileContextOverride: Int?
  private let fileDiagnostics: (@Sendable (CodexValue) async -> Void)?
  /// The server's timings for each plain turn, for the live cache check.
  private let plainTimings: (@Sendable ([String: Double]) -> Void)?
  private let benchmarkLimit: Duration
  private let silenceLimit: TimeInterval
  /// The performance check that was stopped for taking too long, not by the person.
  private var timedOutID: UUID?
  init(idleDelay: Duration = LocalModelIdlePolicy.unloadDelay, benchmarkLimit: Duration = .seconds(60),
       silenceLimit: TimeInterval = 180, fileMaximumTokens: Int = 1_024, fileContextOverride: Int? = nil, fileDiagnostics: (@Sendable (CodexValue) async -> Void)? = nil,
       plainTimings: (@Sendable ([String: Double]) -> Void)? = nil,
       idleSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.idleDelay = idleDelay
    self.benchmarkLimit = benchmarkLimit
    self.silenceLimit = silenceLimit
    self.idleSleep = idleSleep
    self.fileMaximumTokens = fileMaximumTokens
    self.fileContextOverride = fileContextOverride
    self.fileDiagnostics = fileDiagnostics
    self.plainTimings = plainTimings
  }

  func runtimeProcessIdentifier() -> Int32? {
    guard let runtime, runtime.process.isRunning else { return nil }
    return runtime.process.processIdentifier
  }

  func unload() async {
    idleTask?.cancel()
    idleTask = nil
    idleID = nil
    activeID = nil
    streamingID = nil
    cachedPrefix = nil
    runtime?.close()
    runtime = nil
  }

  private func unloadIfIdle(id: UUID) async {
    guard activeID == nil, idleID == id else { return }
    await unload()
  }

  private func cancel(id: UUID) async {
    guard activeID == id else { return }
    await unload()
  }

  /// Ends a request whose server is still healthy: the model stays loaded for the next one.
  private func release(id: UUID) async {
    guard activeID == id else { return }
    guard runtime?.process.isRunning == true else { return await unload() }
    activeID = nil
    streamingID = nil
    scheduleIdleUnload(id: id)
  }

  /// A stopped request keeps a server that is already streaming its reply: closing the request ends
  /// its generation, and the next turn reuses the loaded model and its prompt cache. One stopped
  /// while the server loads or checks the budget unloads it.
  private func stop(id: UUID) async {
    guard activeID == id else { return }
    if streamingID == id { await release(id: id) } else { await unload() }
  }

  /// Ends a request that threw. A stop, a message that is too long and a step cut off by its length
  /// limit say nothing bad about the server; after anything else a new one starts.
  private func fail(id: UUID, _ error: Error) async {
    if Task.isCancelled { return await stop(id: id) }
    let keepsServer = switch error {
    case is ChatContextError, FileModeError.incompleteResponse, FileModeError.contextExhausted: true
    default: false
    }
    if keepsServer { await release(id: id) } else { await cancel(id: id) }
  }

  private func timeOut(id: UUID) async {
    guard activeID == id else { return }
    timedOutID = id
    await unload()
  }

  /// What a request's failure is called. The server is on this Mac, so a broken or silent connection
  /// says nothing about the internet or a provider. Asked before `cancel` lets the server go.
  private func localError(_ error: Error, id: UUID) async -> Error {
    let error = normalizedCloudError(error)
    let isConnection = error is URLError
      || [.offline, .connectionLost, .timedOut, .streamEndedUnexpectedly, .invalidResponse].contains(error as? CloudProviderError)
    guard isConnection, activeID == id, let process = runtime?.process else { return error }
    if error as? CloudProviderError == .timedOut {
      EnigmaLog.event("The local model's server took too long to answer")
      return LocalInferenceError.bridgeFailure("The local model took too long to answer. Try again, or choose a smaller model in Settings → On this Mac.")
    }
    // The connection breaks a moment before the exit is reported.
    for _ in 0..<10 where process.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
    // Stopped meanwhile: the exit is Enigma's own doing.
    guard !Task.isCancelled, activeID == id else { return CancellationError() }
    guard !process.isRunning else {
      EnigmaLog.event("The local model's server broke off a reply")
      return LocalInferenceError.bridgeFailure("The local model stopped before finishing its reply. Try again.")
    }
    EnigmaLog.event("The local model's server ended during a request (\(Self.ending(process)))")
    return LocalInferenceError.bridgeFailure("The local model stopped working. It may have run out of memory. Try again, or choose a smaller model in Settings → On this Mac.")
  }

  private static func ending(_ process: Process) -> String {
    "\(process.terminationReason == .exit ? "status" : "signal") \(process.terminationStatus)"
  }

  static func arguments(model: LocalModel, port: UInt16, alias: String) throws -> [String] {
    if !model.supportsVision { return try LocalFileRuntime.textArguments(model: model, port: port, alias: alias) }
    try LocalVisionModelValidation.validate(model)
    let config = model.visionConfiguration!
    return ["-m", model.fileURL.path, "--mmproj", config.projectorURL.path,
            "--host", "127.0.0.1", "--port", String(port), "--alias", alias,
            "--ctx-size", String(model.contextWindow), "--parallel", "1", "--offline", "--no-webui",
            "--jinja", "--no-context-shift", "--cache-ram", "0",
            "--ctx-checkpoints", String(LocalFileRuntime.contextCheckpoints), "--reasoning-budget", "-1",
            "--fit", "off"] + imageArguments(for: imageProfile(model)) + leanArguments(for: model)
  }

  /// Halves the chat's memory (`q8_0` cache) and drafts from text already in the chat, which makes
  /// edits and quotes faster and needs no second model. Only for the packages measured with them
  /// (docs/Local-Model-Selection.md, Runtimes), on a runtime that knows the options.
  private static func leanArguments(for model: LocalModel) -> [String] {
    guard let package = model.catalogDescriptor, (package.runtimeBuild ?? 0) >= 11_734,
          package.resolvedProfile?.isTernary == true else { return [] }
    return ["--cache-type-k", "q8_0", "--cache-type-v", "q8_0", "--spec-type", "ngram-simple"]
  }

  /// Installs still on a runtime before the image-batch cap keep its defaults.
  private static func imageProfile(_ model: LocalModel) -> LocalMultimodalProfile? {
    model.catalogDescriptor.flatMap { ($0.runtimeBuild ?? 0) >= imageBatchCapBuild ? $0.resolvedProfile : nil }
  }

  /// The most tokens an image can take, as `imageArguments` caps it.
  static func imageTokens(for model: LocalModel) -> Int {
    guard let profile = imageProfile(model), profile.usesNonCausalImageAttention else { return 4_096 }
    return profile.imageMaxTokens
  }

  /// llama.cpp caps non-causal image tokens at the physical batch from this build.
  static let imageBatchCapBuild = 11327

  /// Models whose image tokens attend to each other cap an image at the
  /// physical batch, so they get a batch large enough for a whole screenshot.
  static func imageArguments(for profile: LocalMultimodalProfile?) -> [String] {
    guard let profile, profile.usesNonCausalImageAttention else { return ["--image-max-tokens", "4096"] }
    return ["--ubatch-size", String(profile.physicalBatchSize), "--image-max-tokens", String(profile.imageMaxTokens)]
  }

  private static func runtimeModel(_ model: LocalModel, session: LocalModelRuntimeSession) -> ScreenModel {
    ScreenModel(id: session.alias, provider: "llama.cpp", isLocal: true,
                capabilities: model.screenModel.capabilities, visionProjectorPath: model.visionProjectorPath,
                mayAlwaysThink: model.catalogDescriptor == nil)
  }

  /// `window` is the one the server gave the model, once it is loaded.
  /// `outputTokens` is a step's own reply limit; nil is a turn's.
  private static func preparationBudget(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
                                        window: Int? = nil, outputTokens: Int? = nil) throws -> ContextBudget {
    guard image == nil || model.supportsVision else { throw ScreenRequestError.textOnlyModel }
    if image != nil, model.id == "smolvlm-2b-q4:vision",
       model.visionConfiguration?.packageRevision != "1bc3c9f74ceafd4c8d4411cc9cf188bba3798f91" {
      throw LocalInferenceError.bridgeFailure("This legacy SmolVLM package cannot process images with its runtime. Install and select a recommended model in Settings → On this Mac. Your draft has been kept.")
    }
    if let image { try ScreenRequestGuard.validateImage(image) }
    return ContextBudget(contextWindow: window ?? model.contextWindow,
                         outputTokens: outputTokens ?? ThinkCommand.localOutputTokens(messages), overheadTokens: 256)
  }

  static func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, window: Int? = nil,
                      outputTokens: Int? = nil, countText: (String) -> Int = { $0.utf8.count }) throws -> PreparedConversation {
    try ChatContextPreparer.prepare(messages,
      budget: preparationBudget(messages: messages, image: image, model: model, window: window, outputTokens: outputTokens),
      countTokens: { $0.reduce(image == nil ? 0 : imageTokens(for: model)) { $0 + countText($1.content) + 32 } })
  }

  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation {
    try await prepare(messages: messages, image: image, model: model, outputTokens: nil)
  }

  func prepare(messages: [ChatMessage], model: LocalModel, maximumTokens: Int) async throws -> PreparedConversation {
    try await prepare(messages: messages, image: nil, model: model, outputTokens: maximumTokens)
  }

  private func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
                       outputTokens: Int?) async throws -> PreparedConversation {
    _ = try Self.preparationBudget(messages: messages, image: image, model: model)
    let id = UUID()
    await finishWarmUp()
    // A request stopped meanwhile must not take the server from the one after it.
    try Task.checkCancellation()
    if activeID != nil { await unload() }
    idleTask?.cancel()
    idleID = nil
    activeID = id
    cachedPrefix = nil
    return try await withTaskCancellationHandler {
      do {
        let session = try await load(model, requestID: id)
        let prepared = try await prepare(messages: messages, image: image, model: model, session: session, outputTokens: outputTokens)
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        activeID = nil
        scheduleIdleUnload(id: id)
        return prepared
      } catch {
        let failure = await localError(error, id: id)
        await fail(id: id, error)
        throw failure
      }
    } onCancel: { Task { await self.cancel(id: id) } }
  }

  private func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
                       session: LocalModelRuntimeSession, outputTokens: Int?) async throws -> PreparedConversation {
    let budget = try Self.preparationBudget(messages: messages, image: image, model: model, window: session.contextWindow,
                                            outputTokens: outputTokens)
    let client = LocalMultimodalClient(endpoint: session.base.appendingPathComponent("v1/chat/completions"),
      api: .openAICompatible, transport: session.transport, apiKey: session.key)
    let runtimeModel = Self.runtimeModel(model, session: session)
    if !tokenizerUnavailable {
      do {
        return try await ChatContextPreparer.prepareAsync(messages, budget: budget) {
          try await client.countChatTokens(messages: $0, model: runtimeModel) + (image == nil ? 0 : Self.imageTokens(for: model))
        }
      } catch {
        try Task.checkCancellation()
        if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
        if error is ChatContextError { throw error }
        guard runtime === session else { throw CancellationError() }
        // One that was slow or failed this time is asked again next time; this once, an estimate will do.
        var isPassing = error is URLError
        if case CloudProviderError.requestFailed(let status, _) = error { isPassing = status != 404 && status != 501 }
        if isPassing {
          return try Self.prepare(messages: messages, image: image, model: model, window: session.contextWindow,
                                  outputTokens: outputTokens, countText: ContextEstimate.tokens)
        }
        // Older servers may lack these endpoints. Keep one counting policy per preparation
        // and avoid retrying an unavailable tokenizer for every evidence candidate.
        tokenizerUnavailable = true
      }
    }
    return try Self.prepare(messages: messages, image: image, model: model, window: session.contextWindow, outputTokens: outputTokens)
  }

  nonisolated func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, temperature: 0.7)
  }

  nonisolated func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel,
                          temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, temperature: temperature, onCutOff: {})
  }

  nonisolated func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, temperature: Float,
                          onCutOff: @escaping @Sendable () async -> Void) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: image, model: model, outputTokens: nil, temperature: temperature, onCutOff: onCutOff)
  }

  nonisolated func stream(messages: [ChatMessage], model: LocalModel, maximumTokens: Int,
                          temperature: Float) -> AsyncThrowingStream<String, Error> {
    stream(messages: messages, image: nil, model: model, outputTokens: maximumTokens, temperature: temperature, onCutOff: {})
  }

  private nonisolated func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, outputTokens: Int?,
                                  temperature: Float,
                                  onCutOff: @escaping @Sendable () async -> Void) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      let task = Task { await self.generate(messages: messages, image: image, model: model, outputTokens: outputTokens,
                                            temperature: temperature, onCutOff: onCutOff, continuation: continuation) }
      continuation.onTermination = { @Sendable _ in task.cancel() }
    }
  }

  private func generate(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel, outputTokens: Int?,
                        temperature: Float, onCutOff: @Sendable () async -> Void,
                        continuation: AsyncThrowingStream<String, Error>.Continuation) async {
    let id = UUID()
    await finishWarmUp()
    // A request stopped meanwhile must not take the server from the one after it.
    guard !Task.isCancelled else { continuation.finish(throwing: CancellationError()); return }
    // Replacing a cancelled consumer cannot race its cleanup into the new child.
    if activeID != nil { await unload() }
    idleTask?.cancel()
    idleID = nil
    activeID = id
    cachedPrefix = nil
    await withTaskCancellationHandler {
      do {
        try Task.checkCancellation()
        _ = try Self.preparationBudget(messages: messages, image: image, model: model)
        let session = try await load(model, requestID: id)
        let prepared = try await prepare(messages: messages, image: image, model: model, session: session, outputTokens: outputTokens)
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        let runtimeModel = Self.runtimeModel(model, session: session)
        let client = LocalMultimodalClient(endpoint: session.base.appendingPathComponent("v1/chat/completions"),
          api: .openAICompatible, transport: session.transport, apiKey: session.key)
        streamingID = id
        let wasCutOff = Mutex(false)
        // The next turn repeats this one, so only what's new is read. Images are read afresh.
        for try await text in client.stream(messages: prepared.messages, image: image, model: runtimeModel,
                                            maximumTokens: prepared.budget.outputTokens, temperature: temperature,
                                            cachePrompt: image == nil, timings: plainTimings,
                                            onCutOff: { wasCutOff.withLock { $0 = true } }) {
          try Task.checkCancellation()
          guard activeID == id else { throw CancellationError() }
          continuation.yield(text)
        }
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        await release(id: id)
        if wasCutOff.withLock({ $0 }) { await onCutOff() }
        continuation.finish()
      } catch {
        let failure = await localError(error, id: id)
        await fail(id: id, error)
        continuation.finish(throwing: failure)
      }
    } onCancel: { Task { await self.stop(id: id) } }
  }

  func benchmark(model: LocalModel) async throws -> LocalBenchmarkMetrics? {
    let id = UUID()
    // It measures loading, so it takes the server from a warm-up as from any request.
    if activeID != nil { await unload() }
    idleTask?.cancel()
    idleID = nil
    activeID = id
    cachedPrefix = nil
    return try await withTaskCancellationHandler {
      do {
        let loadStart = ProcessInfo.processInfo.systemUptime
        let session = try await load(model, requestID: id)
        let loadSeconds = ProcessInfo.processInfo.systemUptime - loadStart
        let probe = LocalRuntimeBenchmarkProbe()
        let pid = session.process.processIdentifier
        let sampler = Task.detached {
          while !Task.isCancelled {
            probe.sample(pid: pid)
            do { try await Task.sleep(for: .milliseconds(20)) } catch { break }
          }
        }
        let limit = benchmarkLimit
        let deadline = Task { [weak self] in
          do {
            try await Task.sleep(for: limit)
            await self?.timeOut(id: id)
          } catch { }
        }
        defer { sampler.cancel(); deadline.cancel() }
        let prompt = "Write a detailed numbered list of twenty practical ways to organize a home office. Explain each suggestion in a full sentence, covering the desk, lighting, documents, cables, storage and daily routines."
        let runtimeModel = Self.runtimeModel(model, session: session)
        let client = LocalMultimodalClient(endpoint: session.base.appendingPathComponent("v1/chat/completions"),
          api: .openAICompatible, transport: session.transport, apiKey: session.key)
        let start = ProcessInfo.processInfo.systemUptime
        var firstTokenSeconds: Double?
        for try await fragment in client.stream(messages: [ChatMessage(role: .user, content: prompt)], image: nil,
          model: runtimeModel, maximumTokens: 64, temperature: 0, timings: { probe.record($0) }) {
          try Task.checkCancellation()
          guard activeID == id else { throw CancellationError() }
          if !fragment.isEmpty && firstTokenSeconds == nil { firstTokenSeconds = ProcessInfo.processInfo.systemUptime - start }
        }
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        probe.sample(pid: pid)
        let metrics = try probe.metrics(firstToken: firstTokenSeconds, loadSeconds: loadSeconds)
        activeID = nil
        scheduleIdleUnload(id: id)
        return metrics
      } catch {
        if timedOutID == id {
          timedOutID = nil
          throw LocalInferenceError.bridgeFailure("The performance check took too long, so it was stopped. This model may be too large for this Mac.")
        }
        let error = await localError(error, id: id)
        await cancel(id: id)
        throw error
      }
    } onCancel: { Task { await self.cancel(id: id) } }
  }

  /// llama.cpp's native function calling endpoint performs template rendering and structured parsing.
  /// The controller owns the tool loop; this method only performs one inference step.
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition],
                     model: LocalModel) async throws -> AgentInferenceMessage {
    let fileMaximumTokens = messages.first?.extendedThinking == true ? max(self.fileMaximumTokens, 2_048) : self.fileMaximumTokens
    let id = UUID()
    let started = ProcessInfo.processInfo.systemUptime
    var diagnostic: [String: CodexValue] = ["limit": .number(Double(fileMaximumTokens)),
      "context": .number(Double(fileContextOverride ?? model.contextWindow))]
    await finishWarmUp()
    // A request stopped meanwhile must not take the server from the one after it.
    try Task.checkCancellation()
    if activeID != nil { await unload() }
    idleTask?.cancel()
    idleID = nil
    activeID = id
    cachedPrefix = nil
    return try await withTaskCancellationHandler {
      do {
        try Task.checkCancellation()
        guard (128...4_096).contains(fileMaximumTokens),
              fileContextOverride == nil || (4_096...32_768).contains(fileContextOverride!) else {
          throw FileModeError.invalidArguments
        }
        let session = try await load(model, requestID: id)
        if fileDiagnostics != nil,
           let properties = try? await toolJSON(path: "props", payload: .object([:]), session: session, method: "GET") {
          diagnostic["runtime_settings"] = properties["default_generation_settings"]
        }
        let payload = try LocalFileRuntime.payload(messages: messages, tools: tools, alias: session.alias, mayAlwaysThink: model.catalogDescriptor == nil,
          maximumTokens: fileMaximumTokens, cachePrompt: true)
        // Render and tokenize the exact tool-aware template before inference. This avoids silently
        // truncating a tool result or dropping the user's request when the agent reaches its budget.
        let template = try await toolJSON(path: "apply-template", payload: payload, session: session)
        guard let prompt = template["prompt"].string else {
          throw FileModeError.operation("The local runtime did not return a rendered tool template.")
        }
        let tokens = try await toolJSON(path: "tokenize", payload: .object([
          "content": .string(prompt), "add_special": .bool(true)]), session: session)
        guard let count = tokens["tokens"].array?.count else {
          throw FileModeError.operation("The local runtime did not return a token count for this file task.")
        }
        diagnostic["rendered_prompt_tokens"] = .number(Double(count))
        try LocalFileRuntime.validateBudget(promptTokens: count, maximumTokens: fileMaximumTokens,
          contextWindow: fileContextOverride ?? session.contextWindow)
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        // Not streamed, so nothing arrives until the whole step is written.
        let response = try await toolJSON(path: "v1/chat/completions", payload: payload, session: session, timeout: 600)
        diagnostic["usage"] = response["usage"]
        diagnostic["timings"] = response["timings"]
        diagnostic["finish_reason"] = response["choices"].array?.first?["finish_reason"] ?? .null
        // Opt-in synthetic evaluations only. No production logger receives file text or arguments.
        if fileDiagnostics != nil {
          diagnostic["response_preview"] = .string(String(String(decoding: try JSONEncoder().encode(response), as: UTF8.self).prefix(8_000)))
        }
        let message = try LocalFileRuntime.response(JSONEncoder().encode(response))
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        activeID = nil
        scheduleIdleUnload(id: id)
        diagnostic["seconds"] = .number(ProcessInfo.processInfo.systemUptime - started)
        await fileDiagnostics?(.object(diagnostic))
        return message
      } catch {
        let error = await localError(error, id: id)
        diagnostic["error"] = .string(error.localizedDescription)
        diagnostic["seconds"] = .number(ProcessInfo.processInfo.systemUptime - started)
        await fileDiagnostics?(.object(diagnostic))
        await fail(id: id, error)
        throw error
      }
    } onCancel: { Task { await self.cancel(id: id) } }
  }

  /// Said on the last user message when a step must call a tool. llama-server's `required`
  /// can't name the tool, and Qwen3.8 ignores it (CP0), so the instruction goes with it.
  static func requiredToolInstruction(_ name: String) -> String {
    "Call the \(name) tool before you answer."
  }

  /// One streamed tool step on the server plain turns use: the same load, reuse and idle
  /// unload, with the prompt cache on so the system prompt and tools are read once.
  /// Stopping a step that is already streaming closes its request and keeps the server.
  nonisolated func streamTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                               requiredTool: String?) -> AsyncThrowingStream<LocalToolStreamEvent, Error> {
    streamTools(messages: messages, tools: tools, model: model, requiredTool: requiredTool, temperature: 0)
  }

  nonisolated func streamTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                               requiredTool: String?, temperature: Double) -> AsyncThrowingStream<LocalToolStreamEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task { await self.generateTools(messages: messages, tools: tools, model: model, requiredTool: requiredTool,
                                                 temperature: temperature, continuation: continuation) }
      continuation.onTermination = { @Sendable _ in task.cancel() }
    }
  }

  private func generateTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel,
                             requiredTool: String?, temperature: Double,
                             continuation: AsyncThrowingStream<LocalToolStreamEvent, Error>.Continuation) async {
    let maximumTokens = messages.first?.extendedThinking == true ? max(fileMaximumTokens, 2_048) : fileMaximumTokens
    let required = requiredTool.flatMap { name in tools.contains { $0.name == name } ? name : nil }
    let prefix = WarmUp.tools(messages, tools).prefix
    var messages = messages
    if let required, let last = messages.lastIndex(where: { $0.role == "user" }) {
      messages[last].content = (messages[last].content ?? "") + "\n\n" + Self.requiredToolInstruction(required)
    }
    let id = UUID()
    await finishWarmUp()
    // A request stopped meanwhile must not take the server from the one after it.
    guard !Task.isCancelled else { continuation.finish(throwing: CancellationError()); return }
    if activeID != nil { await unload() }
    idleTask?.cancel()
    idleID = nil
    activeID = id
    await withTaskCancellationHandler {
      do {
        try Task.checkCancellation()
        guard (128...4_096).contains(maximumTokens),
              fileContextOverride == nil || (4_096...32_768).contains(fileContextOverride!) else {
          throw FileModeError.invalidArguments
        }
        let session = try await load(model, requestID: id)
        let payload = try LocalFileRuntime.payload(messages: messages, tools: tools, alias: session.alias, mayAlwaysThink: model.catalogDescriptor == nil,
          maximumTokens: maximumTokens, stream: true, cachePrompt: true, requiresTool: required != nil, temperature: temperature)
        let template = try await toolJSON(path: "apply-template", payload: payload, session: session, task: "request")
        guard let prompt = template["prompt"].string else {
          throw FileModeError.operation("The local runtime did not return a rendered tool template.")
        }
        let tokens = try await toolJSON(path: "tokenize", payload: .object([
          "content": .string(prompt), "add_special": .bool(true)]), session: session, task: "request")
        guard let count = tokens["tokens"].array?.count else {
          throw FileModeError.operation("The local runtime did not return a token count for this request.")
        }
        let contextWindow = fileContextOverride ?? session.contextWindow
        do {
          try LocalFileRuntime.validateBudget(promptTokens: count, maximumTokens: maximumTokens, contextWindow: contextWindow)
        } catch FileModeError.contextExhausted {
          // A chat turn says what plain turns say, not File Mode's wording.
          throw ChatContextError.oversizedPrompt(inputLimit: contextWindow - maximumTokens - 64)
        }
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        streamingID = id
        cachedPrefix = prefix
        var parser = ServerSentEventParser()
        var assembler = LocalToolStreamAssembler()
        var status: Int?
        func consume(_ events: [ServerSentEvent]) throws {
          for event in events {
            if let text = try assembler.consume(event.data) { continuation.yield(.text(text)) }
          }
        }
        let request = try toolRequest(path: "v1/chat/completions", payload: payload, session: session)
        for try await event in session.transport.stream(for: request) {
          try Task.checkCancellation()
          guard activeID == id else { throw CancellationError() }
          switch event {
          case .response(let code, _, _): status = code
          case .data(let data):
            guard status == 200 else {
              throw LocalInferenceError.serverError()
            }
            try consume(parser.append(data))
          }
        }
        try Task.checkCancellation()
        guard activeID == id else { throw CancellationError() }
        guard status == 200 else {
          throw LocalInferenceError.serverError()
        }
        try consume(parser.finish())
        // A server that finished its reply is healthy even when the reply is unusable,
        // so it stays loaded; only a request that broke off unloads it.
        if assembler.isComplete {
          activeID = nil
          streamingID = nil
          scheduleIdleUnload(id: id)
        }
        let message = try assembler.finish()
        if assembler.wasCutOff { continuation.yield(.cutOff) }
        continuation.yield(.message(message))
        continuation.finish()
      } catch {
        let failure = Task.isCancelled ? normalizedCloudError(error) : await localError(error, id: id)
        await fail(id: id, error)
        continuation.finish(throwing: failure)
      }
    } onCancel: { Task { await self.stop(id: id) } }
  }

  /// Loads `model` and reads `messages` and `tools` into the prompt cache, so the flagged turn
  /// that follows, starting with the same prefix, answers without reading it (F32). It never
  /// takes the server from a request. A loaded server whose cache already starts with this system
  /// message and these tools only restarts its idle timer, which keeps it while the user types;
  /// one whose cache holds something else reads the prefix again. False when the model failed to
  /// load or read it.
  @discardableResult
  func warmTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async -> Bool {
    await warm(.tools(messages, tools), model: model)
  }

  /// `warmTools` for a plain turn: its system prompt and messages, with a stand-in for the draft.
  @discardableResult
  func warm(messages: [ChatMessage], model: LocalModel) async -> Bool {
    await warm(.plain(messages), model: model)
  }

  private func warm(_ request: WarmUp, model: LocalModel) async -> Bool {
    guard activeID == nil, warmUp == nil else { return true }
    if let runtime, runtime.model == model, runtime.process.isRunning, cachedPrefix == request.prefix {
      if let idleID {
        idleTask?.cancel()
        scheduleIdleUnload(id: idleID)
      }
      return true
    }
    let id = UUID()
    idleTask?.cancel()
    idleID = nil
    activeID = id
    let task = Task { await self.read(request, id: id, model: model) }
    warmUp = task
    let ready = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    if warmUp == task { warmUp = nil }
    return ready
  }

  /// One token: the prompt is read into the cache, and the answer is thrown away.
  private func read(_ request: WarmUp, id: UUID, model: LocalModel) async -> Bool {
    do {
      let session = try await load(model, requestID: id)
      switch request {
      case .tools(let messages, let tools):
        let payload = try LocalFileRuntime.payload(messages: messages, tools: tools, alias: session.alias, mayAlwaysThink: model.catalogDescriptor == nil,
                                                   maximumTokens: 1, cachePrompt: true)
        try beginReading(id: id)
        _ = try await toolJSON(path: "v1/chat/completions", payload: payload, session: session, task: "warm-up")
      case .plain(let messages):
        let prepared = try await prepare(messages: messages, image: nil, model: model, session: session, outputTokens: nil)
        try beginReading(id: id)
        let client = LocalMultimodalClient(endpoint: session.base.appendingPathComponent("v1/chat/completions"),
          api: .openAICompatible, transport: session.transport, apiKey: session.key)
        let runtimeModel = Self.runtimeModel(model, session: session)
        for try await _ in client.stream(messages: prepared.messages, image: nil, model: runtimeModel,
                                         maximumTokens: 1, cachePrompt: true) { }
        try Task.checkCancellation()
      }
      guard activeID == id else { return true }
      cachedPrefix = request.prefix
      await release(id: id)
      return true
    } catch {
      // Stopped, too long, or the server was taken or unloaded: that says nothing about the model.
      let saysNothing = Task.isCancelled || error is CancellationError || error is ChatContextError || activeID != id
      await fail(id: id, error)
      return saysNothing
    }
  }

  private func beginReading(id: UUID) throws {
    try Task.checkCancellation()
    guard activeID == id else { throw CancellationError() }
    cachedPrefix = nil
  }

  /// A request waits for a warm-up rather than restarting the server under it: the warm-up loads
  /// the server the request needs and reads the prefix it starts with. Stopping the request
  /// stops the warm-up.
  private func finishWarmUp() async {
    guard let warmUp else { return }
    _ = await withTaskCancellationHandler { await warmUp.value } onCancel: { warmUp.cancel() }
  }

  private func toolRequest(path: String, payload: CodexValue, session: LocalModelRuntimeSession,
                           method: String = "POST", timeout: TimeInterval = 180) throws -> URLRequest {
    var request = URLRequest(url: session.base.appendingPathComponent(path), timeoutInterval: timeout)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(session.key)", forHTTPHeaderField: "Authorization")
    // Stable schema/property order keeps native chat templates consistent across launches.
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    if method == "POST" { request.httpBody = try encoder.encode(payload) }
    guard (request.httpBody?.count ?? 0) <= 2 * 1_024 * 1_024 else { throw FileModeError.tooLarge }
    return request
  }

  private func toolJSON(path: String, payload: CodexValue, session: LocalModelRuntimeSession, method: String = "POST",
                        task: String = "file inference", timeout: TimeInterval = 180) async throws -> CodexValue {
    let request = try toolRequest(path: path, payload: payload, session: session, method: method, timeout: timeout)
    let result = try await session.transport.data(for: request)
    guard result.statusCode == 200 else {
      throw FileModeError.operation(task == "file inference"
        ? "The local runtime returned HTTP \(result.statusCode) for \(path). It could not complete this file inference. Review keeps any earlier edits; ordinary model text is never executed."
        : "The local runtime returned HTTP \(result.statusCode) for \(path). It could not complete this \(task).")
    }
    guard result.data.count <= 4 * 1_024 * 1_024 else { throw FileModeError.tooLarge }
    return try JSONDecoder().decode(CodexValue.self, from: result.data)
  }

  private func scheduleIdleUnload(id: UUID) {
    idleID = id
    idleTask = Task { [weak self, idleDelay, idleSleep] in
      do {
        try await idleSleep(idleDelay)
        try Task.checkCancellation()
        await self?.unloadIfIdle(id: id)
      } catch { }
    }
  }

  private func load(_ model: LocalModel, requestID: UUID) async throws -> LocalModelRuntimeSession {
    // A request replaced before it got here, such as a warm-up unloaded before its task ran,
    // must not start a server nothing owns.
    guard activeID == requestID else { throw CancellationError() }
    if let runtime, runtime.model == model, runtime.process.isRunning { return runtime }
    do { return try await start(model, requestID: requestID) } catch is ExitedWhileLoading {}
    // Once more on another port: something else may have taken the first one.
    do { return try await start(model, requestID: requestID) } catch is ExitedWhileLoading {
      throw LocalInferenceError.bridgeFailure("The local model could not load. Try again, or choose a model that fits this Mac. If it keeps failing, reinstall its package in Settings → On this Mac.")
    }
  }

  private struct ExitedWhileLoading: Error {}

  private func start(_ model: LocalModel, requestID: UUID) async throws -> LocalModelRuntimeSession {
    guard activeID == requestID else { throw CancellationError() }
    runtime?.close()
    runtime = nil
    cachedPrefix = nil
    tokenizerUnavailable = false
    if let descriptor = model.catalogDescriptor, descriptor.supportsVision {
      let hardware = LocalHardwareProfile.detect(modelsDirectory: model.fileURL.deletingLastPathComponent())
      let assessment = LocalModelSelector.assess(descriptor, hardware: hardware, installed: true)
      guard assessment.canInstall else { throw LocalInferenceError.bridgeFailure(assessment.reason) }
    }
    if !model.supportsVision { try LocalVisionModelValidation.validateChatTemplate(model.fileURL) }
    guard let executable = LocalFileRuntime.executable(for: model) else {
      throw LocalInferenceError.bridgeFailure(model.catalogDescriptor == nil ? LocalFileToolsInstallation.neededText
        : "This model's engine is missing. Reinstall the model in Settings → On this Mac.")
    }
    let port = try Self.availablePort()
    let session = LocalModelRuntimeSession(model: model, port: port, silenceLimit: silenceLimit)
    session.process.executableURL = executable
    session.process.arguments = try Self.arguments(model: model, port: port, alias: session.alias)
    if let fileContextOverride, let index = session.process.arguments?.firstIndex(of: "--ctx-size") {
      session.process.arguments?[index + 1] = String(fileContextOverride)
    }
    // Out of the arguments, which ordinary process listings show. A program of the same account can still read it.
    session.process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8", "LLAMA_API_KEY": session.key]
    session.process.standardOutput = FileHandle.nullDevice
    session.process.standardError = FileHandle.nullDevice
    try Task.checkCancellation()
    let started = ContinuousClock.now
    try session.process.run()
    runtime = session
    let deadline = ContinuousClock.now.advanced(by: .seconds(180))
    while ContinuousClock.now < deadline {
      try Task.checkCancellation()
      guard activeID == requestID else { throw CancellationError() }
      guard session.process.isRunning else {
        let process = session.process
        EnigmaLog.event("The local model's server ended while loading (\(Self.ending(process)))")
        guard process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGKILL else { throw ExitedWhileLoading() }
        throw LocalInferenceError.bridgeFailure("macOS stopped the local model while it was loading, usually because memory ran out. Close some apps, or choose a smaller model in Settings → On this Mac. If it keeps happening, reinstall the model.")
      }
      if LocalOnlyNetworking.isListening(on: port) {
        var check = URLRequest(url: session.base.appendingPathComponent("health"), timeoutInterval: 1)
        check.setValue("Bearer \(session.key)", forHTTPHeaderField: "Authorization")
        if let response = try? await session.transport.data(for: check), response.statusCode == 200 {
          check.url = session.base.appendingPathComponent("v1/models")
          if let models = try? await session.transport.data(for: check), models.statusCode == 200,
             let object = try? JSONSerialization.jsonObject(with: models.data) as? [String: Any],
             let entries = object["data"] as? [[String: Any]],
             entries.contains(where: { $0["id"] as? String == session.alias }) {
            if model.catalogDescriptor == nil, let window = await Self.window(of: session) {
              session.contextWindow = min(session.contextWindow, window)
            }
            guard activeID == requestID else { throw CancellationError() }
            EnigmaLog.event("Local model loaded in \(Int(started.duration(to: .now) / .milliseconds(1))) ms")
            return session
          }
        }
      }
      try await Task.sleep(for: .milliseconds(150))
    }
    EnigmaLog.event("The local model's server took too long to load")
    throw LocalInferenceError.bridgeFailure("The local model took too long to load. Choose a smaller recommended model. Your draft has been kept.")
  }

  /// The window the server gave the model: an imported one trained on less than Enigma asked for gets
  /// what it was trained on. Nil when the server doesn't say.
  private static func window(of session: LocalModelRuntimeSession) async -> Int? {
    var request = URLRequest(url: session.base.appendingPathComponent("props"), timeoutInterval: 5)
    request.setValue("Bearer \(session.key)", forHTTPHeaderField: "Authorization")
    guard let response = try? await session.transport.data(for: request), response.statusCode == 200,
          let properties = try? JSONDecoder().decode(CodexValue.self, from: response.data),
          let window = properties["default_generation_settings"]["n_ctx"].integer, window > 0 else { return nil }
    return window
  }

  private static func availablePort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw ScreenRequestError.invalidLocalEndpoint }
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let named = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &size) }
    }
    guard bound == 0, named == 0 else { throw ScreenRequestError.invalidLocalEndpoint }
    return UInt16(bigEndian: address.sin_port)
  }
}

/// Actual server token/timing counters and sampled combined resident memory.
/// RSS is deliberately conservative and may count shared library pages twice.
private final class LocalRuntimeBenchmarkProbe: @unchecked Sendable {
  private let lock = NSLock()
  private var timings: [String: Double] = [:]
  private var peak: Int64 = 0
  func record(_ value: [String: Double]) { lock.withLock { timings = value } }
  func sample(pid: Int32) {
    let memory = Self.residentBytes(pid) + Self.residentBytes(getpid())
    lock.withLock { peak = max(peak, memory) }
  }
  func metrics(firstToken: Double?, loadSeconds: Double) throws -> LocalBenchmarkMetrics {
    try lock.withLock {
      guard let firstToken, let prompt = timings["prompt_n"], let predicted = timings["predicted_n"],
            let promptSpeed = timings["prompt_per_second"], let speed = timings["predicted_per_second"],
            prompt.isFinite, predicted.isFinite, prompt > 0, prompt <= 131_072, predicted >= 16, predicted <= 128 else {
        throw LocalInferenceError.bridgeFailure("The runtime did not return enough timing data. Retry Check Performance.")
      }
      let result = LocalBenchmarkMetrics(timeToFirstToken: firstToken, generationTokensPerSecond: speed,
        promptTokensPerSecond: promptSpeed, peakMemoryBytes: peak, promptTokenCount: Int(prompt),
        generatedTokenCount: Int(predicted), modelLoadSeconds: loadSeconds)
      guard result.isValid else { throw LocalInferenceError.bridgeFailure("The runtime returned invalid performance measurements.") }
      return result
    }
  }
  private static func residentBytes(_ pid: Int32) -> Int64 {
    var info = proc_taskinfo()
    let size = Int32(MemoryLayout<proc_taskinfo>.size)
    let read = withUnsafeMutablePointer(to: &info) { proc_pidinfo(pid, PROC_PIDTASKINFO, 0, $0, size) }
    return read == size ? Int64(clamping: info.pti_resident_size) : 0
  }
}

private final class LocalModelRuntimeSession: @unchecked Sendable {
  let model: LocalModel
  let process = Process()
  let transport: URLSessionCloudTransport
  let key = UUID().uuidString
  let alias = "local-" + UUID().uuidString
  let base: URL
  /// What requests may fill; only the engine's actor changes it, before the first request.
  var contextWindow: Int
  private var terminationObserver: NSObjectProtocol?
  init(model: LocalModel, port: UInt16, silenceLimit: TimeInterval) {
    self.model = model
    contextWindow = model.contextWindow
    transport = URLSessionCloudTransport(session: LocalOnlyNetworking.makeSession(silenceLimit: silenceLimit), ownsSession: true)
    base = URL(string: "http://127.0.0.1:\(port)")!
    terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
      object: nil, queue: nil) { [process, transport] _ in
        // Async actor cleanup is too late once AppKit is terminating. Kill only
        // this owned child so a large model cannot outlive the app.
        transport.close()
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
      }
  }
  func close() {
    transport.close()
    process.terminateThenKill()
  }
  deinit {
    if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    close()
  }
}

final class LocalOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

enum LocalOnlyNetworking {
  static func isListening(on port: UInt16) -> Bool {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    // Even loopback connect can wait for TCP retries. Keep readiness polling
    // bounded so startup and cancellation cannot stall on a half-open listener.
    guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { return false }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    let connected = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    if connected == 0 { return true }
    guard errno == EINPROGRESS else { return false }
    var pending = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
    guard Darwin.poll(&pending, 1, 50) > 0 else { return false }
    var socketError: Int32 = 0
    var size = socklen_t(MemoryLayout<Int32>.size)
    return getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &size) == 0 && socketError == 0
  }

  static func makeSession(silenceLimit: TimeInterval = 180) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.urlCache = nil
    config.httpCookieStorage = nil
    // Between bytes: the server pings every 30 s while it works. The whole reply has no limit.
    config.timeoutIntervalForRequest = silenceLimit
    return URLSession(configuration: config, delegate: LocalOnlyRedirectDelegate(), delegateQueue: nil)
  }
}

/// A pinned runtime is installed beside the model library, including its dynamic libraries.
/// Nothing depends on a temporary folder or shell PATH. It is PrismML's build of llama.cpp, because
/// llama.cpp's own can't open the smallest Bonsai files (`PTQ1_0`) on a Mac's GPU.
struct LocalVisionRuntime: Sendable {
  let archive: VerifiedModelArtifact
  static let build = 12387
  static let release = "prism-b12387-38ae4ab"
  static let directoryName = "llama-" + release

  static var bundled: LocalVisionRuntime {
    #if arch(arm64)
    let architecture = "arm64"
    let size: Int64 = 13240331
    let checksum = "e1673fe2afdef071361bbd7315e066b500b4e654dcf0c6493ab57eef0486ad52"
    #else
    let architecture = "x64"
    let size: Int64 = 12648350
    let checksum = "c6edd4b2ff0265806c4a7944e051e7c2dd311f4080ea407c986a0aa86b3d5dd2"
    #endif
    return LocalVisionRuntime(archive: VerifiedModelArtifact(
      url: URL(string: "https://github.com/PrismML-Eng/llama.cpp/releases/download/\(release)/\(directoryName)-bin-macos-\(architecture).tar.gz")!,
      expectedByteCount: size, checksumSHA256: checksum))
  }

  func validate() throws {
    try archive.validate()
    guard archive.url == Self.bundled.archive.url else {
      throw LocalModelCatalogError.invalidManifest("vision runtime")
    }
  }

  func install(archive: URL, staging: URL, destination: URL) async throws -> URL {
    let unpacked = staging.appending(path: "unpacked", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
    let listing = try await Self.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-tzf", archive.path], in: staging)
    // PrismML's archive also lists the folder it was made in, as "./".
    let paths = listing.split(whereSeparator: \.isNewline).map(String.init).filter { $0 != "./" }
    guard !paths.isEmpty, paths.allSatisfy({ path in
      (path == Self.directoryName || path.hasPrefix(Self.directoryName + "/"))
        && !path.split(separator: "/").contains("..")
    }) else { throw LocalInferenceError.bridgeFailure("The local engine download contains invalid paths.") }
    _ = try await Self.run(URL(fileURLWithPath: "/usr/bin/tar"),
      ["-xzf", archive.path, "--no-same-owner", "-C", unpacked.path], in: staging)
    let root = unpacked.resolvingSymlinksInPath().path + "/"
    let entries = FileManager.default.enumerator(at: unpacked, includingPropertiesForKeys: nil)
    while let url = entries?.nextObject() as? URL {
      guard url.resolvingSymlinksInPath().path.hasPrefix(root) else {
        throw LocalInferenceError.bridgeFailure("The local engine download contains an invalid link.")
      }
    }
    let relativeServer = Self.directoryName + "/llama-server"
    let server = unpacked.appending(path: relativeServer)
    guard FileManager.default.isExecutableFile(atPath: server.path) else {
      throw LocalInferenceError.bridgeFailure("The local engine download is incomplete. Try downloading again.")
    }
    let help = try await Self.run(server, ["--help"], in: staging)
    guard help.contains("--mmproj"), help.contains("--offline") else {
      throw LocalInferenceError.bridgeFailure("The downloaded local engine could not start on this Mac.")
    }
    try Task.checkCancellation()
    try FileManager.default.moveItem(at: unpacked, to: destination)
    return destination.appending(path: relativeServer)
  }

  static func run(_ executable: URL, _ arguments: [String], in directory: URL,
                  timeout limit: Duration = .seconds(30), grace: Duration = .seconds(3)) async throws -> String {
    let output = directory.appending(path: "runtime-output-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let file = try FileHandle(forWritingTo: output)
    defer { try? file.close(); try? FileManager.default.removeItem(at: output) }
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
    process.standardOutput = file
    process.standardError = file
    let timeout = Task {
      try await Task.sleep(for: limit)
      guard process.isRunning else { return }
      process.terminate()
      // A process may ignore that; without this the install would wait for it forever.
      try await Task.sleep(for: grace)
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    defer { timeout.cancel() }
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        process.terminationHandler = { _ in continuation.resume() }
        do {
          try process.run()
          if Task.isCancelled && process.isRunning { process.terminate() }
        } catch { continuation.resume(throwing: error) }
      }
      try Task.checkCancellation()
      guard process.terminationStatus == 0 else {
        throw LocalInferenceError.bridgeFailure("The local engine could not be installed. Try downloading again.")
      }
    } onCancel: { if process.isRunning { process.terminate() } }
    return String(decoding: try Data(contentsOf: output), as: UTF8.self)
  }
}

/// Servers an Enigma that crashed or was force-quit left behind: macOS doesn't stop a child when
/// its parent dies, so launchd adopts it and it keeps its context memory. A live Enigma's servers
/// keep it as their parent, so only adopted ones under Enigma's own folder are stopped.
enum OrphanedServers {
  static var root: String {
    EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight").path
  }

  static func reap() {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return }
    var pids = [pid_t](repeating: 0, count: Int(count) + 32)
    let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    let root = root
    for pid in pids.prefix(Int(max(found, 0))) where pid > 1 {
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.size)
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
      var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
      guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
      if isOrphan(path: String(cString: path), parent: info.pbi_ppid, root: root) { Darwin.kill(pid, SIGKILL) }
    }
  }

  static func isOrphan(path: String, parent: UInt32, root: String) -> Bool {
    parent == 1 && path.hasPrefix(root + "/") && (path as NSString).lastPathComponent == "llama-server"
  }
}
