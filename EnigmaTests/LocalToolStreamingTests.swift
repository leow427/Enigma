import Darwin
import Synchronization
import XCTest
@testable import Enigma

/// F32 CP3: streamed tool calls on the `llama-server` every catalogue model already runs
/// on. A stub server replays CP0's recorded `Fixtures/F32/llama` streams.
final class LocalToolStreamingTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("LocalToolStreamingTests-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private let weather = AgentToolDefinition(name: "get_weather", description: "Get the current weather for a city.",
    properties: ["city": .object(["type": .string("string")])], required: ["city"])

  private func messages(_ prompt: String = "What's the weather in Paris?") -> [AgentInferenceMessage] {
    [AgentInferenceMessage(role: "system", content: "You can look up the weather."),
     AgentInferenceMessage(role: "user", content: prompt)]
  }

  func testLocalTextStreams() async throws {
    for family in ["", "qwen38/"] {
      let model = try stubModel(serving: family + "text")
      let runtime = LlamaServerVisionEngine()
      let events = try await Self.collect(runtime.streamTools(messages: messages("Say hello."), tools: [weather],
                                                         model: model, requiredTool: nil))
      let expected = try Self.fixtureText(family + "text")
      XCTAssertFalse(expected.isEmpty)
      XCTAssertGreaterThan(events.texts.count, 1, "Text arrives as several deltas, not at the end")
      XCTAssertEqual(events.texts.joined(), expected)
      XCTAssertEqual(events.messages.count, 1)
      guard case .message(let message) = events.last else { return XCTFail("The finished message comes last") }
      XCTAssertEqual(message.role, "assistant")
      XCTAssertEqual(message.content, expected)
      XCTAssertTrue(message.toolCalls?.isEmpty ?? true)
      await runtime.unload()
    }
  }

  func testLocalCallIsAssembled() async throws {
    for family in ["", "qwen38/"] {
      for name in ["call", "text-then-call", "thinking-call"] {
        if family == "qwen38/" && name == "thinking-call" { continue }
        let model = try stubModel(serving: family + name)
        let runtime = LlamaServerVisionEngine()
        let events = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
        let expectedText = try Self.fixtureText(family + name)
        XCTAssertEqual(events.texts.joined(), expectedText, "\(family)\(name): reasoning is never shown")
        XCTAssertEqual(events.messages.count, 1)
        guard case .message(let message) = events.last else { XCTFail("\(family)\(name): no message"); continue }
        XCTAssertEqual(message.toolCalls?.count, 1, "\(family)\(name)")
        XCTAssertEqual(message.toolCalls?.first?.function.name, "get_weather")
        XCTAssertEqual(message.toolCalls?.first?.function.arguments, #"{"city":"Paris"}"#)
        XCTAssertEqual(message.content ?? "", expectedText)
        await runtime.unload()
      }
    }
  }

  func testLocalStreamCutMidCallRunsNothing() async throws {
    for family in ["", "qwen38/"] {
      let model = try stubModel(serving: family + "cut-mid-call")
      let runtime = LlamaServerVisionEngine()
      var events: [LocalToolStreamEvent] = []
      do {
        for try await event in runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil) {
          events.append(event)
        }
        XCTFail("A stream cut mid-call must fail")
      } catch {
        XCTAssertEqual(error as? LocalInferenceError,
                       .bridgeFailure("The local model stopped before finishing its reply. Try again."))
      }
      XCTAssertTrue(events.messages.isEmpty, "A half-built call never reaches the loop")
      // A failed request stops the server, as a failed plain turn does.
      try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
    }
  }

  func testStreamPayload() async throws {
    let model = try stubModel(serving: "call")
    let runtime = LlamaServerVisionEngine()
    _ = try await runtime.completeTools(messages: messages(), tools: [weather], model: model)
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: "get_weather"))
    await runtime.unload()

    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(completions.count, 3)
    let (whole, streamed, forced) = (completions[0], completions[1], completions[2])
    XCTAssertEqual(whole["stream"], .bool(false))
    XCTAssertEqual(whole["cache_prompt"], .bool(true), "Each File Mode step repeats the one before")
    XCTAssertEqual(streamed["stream"], .bool(true))
    XCTAssertEqual(streamed["cache_prompt"], .bool(true))
    XCTAssertEqual(streamed["tool_choice"], .string("auto"))
    XCTAssertEqual(forced["tool_choice"], .string("required"))
    func without(_ value: CodexValue, _ keys: [String]) -> [String: CodexValue] {
      guard case .object(var object) = value else { return [:] }
      for key in keys { object[key] = nil }
      return object
    }
    XCTAssertEqual(without(streamed, ["stream"]), without(whole, ["stream"]),
                   "Apart from streaming, a streamed step sends what completeTools sends")

    // A forced tool also gets an instruction (Qwen ignores `required`), on the last user
    // message of that request only, so the system prompt and tools stay a cacheable prefix.
    XCTAssertEqual(forced["tools"], streamed["tools"])
    let forcedMessages = try XCTUnwrap(forced["messages"].array)
    let streamedMessages = try XCTUnwrap(streamed["messages"].array)
    XCTAssertEqual(forcedMessages.first, streamedMessages.first)
    XCTAssertEqual(forcedMessages.last?["content"].string,
                   (streamedMessages.last?["content"].string ?? "") + "\n\n" + LlamaServerVisionEngine.requiredToolInstruction("get_weather"))
    XCTAssertEqual(without(forced, ["tool_choice", "messages"]), without(streamed, ["tool_choice", "messages"]))

    // The budget check renders and tokenizes the exact streamed request first.
    let templates = try requestLog().filter { $0["path"].string == "/apply-template" }.map { $0["body"] }
    XCTAssertEqual(templates.count, 3)
    XCTAssertEqual(templates[1], streamed)
  }

  /// The server's chat template and prompt cache see the bytes: sorted keys, with slashes escaped.
  func testRequestIsSentAsSortedJSON() async throws {
    let runtime = LlamaServerVisionEngine()
    _ = try await runtime.completeTools(messages: [AgentInferenceMessage(role: "user", content: "a/b")], tools: [weather],
                                        model: try stubModel(serving: "call"))
    await runtime.unload()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let request = try XCTUnwrap(requestLog().first { $0["path"].string == "/v1/chat/completions" })
    let raw = try XCTUnwrap(request["raw"].string)
    XCTAssertTrue(raw.contains(#"a\/b"#))
    XCTAssertEqual(raw, String(decoding: try encoder.encode(request["body"]), as: UTF8.self))
  }

  func testThinkingLimitAndTemperatureReachTheRequest() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    var thinking = messages()
    thinking[0].extendedThinking = true
    _ = try await Self.collect(runtime.streamTools(messages: thinking, tools: [weather], model: model, requiredTool: nil))
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil,
                                                   temperature: 0.7))
    await runtime.unload()

    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(completions.count, 2)
    XCTAssertEqual(completions[0]["reasoning_budget_tokens"], .number(1_024))
    XCTAssertEqual(completions[0]["temperature"], .number(0))
    XCTAssertEqual(completions[1]["temperature"], .number(0.7))
    guard case .object(let plain) = completions[1] else { return XCTFail("No body") }
    XCTAssertEqual(plain["reasoning_budget_tokens"], .number(512), "This model is an import, which may think when told not to")
    XCTAssertEqual(try LocalFileRuntime.payload(messages: messages(), tools: [], alias: "a")["reasoning_budget_tokens"], .null,
                   "enable_thinking is enough for a catalogue model without /think")
    for body in completions {
      guard case .object(let keys) = body else { return XCTFail("No body") }
      XCTAssertNil(keys["reasoning_budget"], "llama-server ignores this name")
    }
  }

  func testNoReloadBetweenTurns() async throws {
    let model = try stubModel(serving: "call")
    let runtime = LlamaServerVisionEngine()
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    let plain = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(plain)
    for _ in 0..<2 {
      _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
      let pid = await runtime.runtimeProcessIdentifier()
      XCTAssertEqual(pid, plain, "A tool turn reuses the server a plain turn loaded")
    }
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    let afterPlain = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(afterPlain, plain, "A plain turn reuses the server a tool turn used")

    let other = LocalModel(id: "other", displayName: "Other", fileURL: model.fileURL, visionConfiguration: model.visionConfiguration)
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: other, requiredTool: nil))
    let switched = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(switched)
    XCTAssertNotEqual(switched, plain, "A different model restarts the server")
    await runtime.unload()
    if let plain { try await waitFor { Darwin.kill(plain, 0) != 0 } }
  }

  func testToolStreamSchedulesIdleUnload() async throws {
    let model = try stubModel(serving: "text")
    let deadline = ControlledLocalIdleSleep()
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    let delays = await deadline.delays
    XCTAssertEqual(delays, [LocalModelIdlePolicy.unloadDelay])
    let identifier = await runtime.runtimeProcessIdentifier()
    let pid = try XCTUnwrap(identifier)
    await deadline.expire(0)
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
    try await waitFor { Darwin.kill(pid, 0) != 0 }
  }

  func testCancelledToolStreamStopsTheRequestAndKeepsTheServerWarm() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    try Data("hold".utf8).write(to: directory.appending(path: "mode"))
    let held = Task {
      try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil))
    }
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "request-started").path) }
    let identifier = await runtime.runtimeProcessIdentifier()
    let pid = try XCTUnwrap(identifier)
    held.cancel()
    do { _ = try await held.value; XCTFail("Expected cancellation") }
    catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    // The HTTP request is closed, so the server stops generating...
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "disconnected").path) }
    // ...and stays loaded for the next turn.
    let warm = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(warm, pid)
    try FileManager.default.removeItem(at: directory.appending(path: "mode"))
    let events = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    XCTAssertEqual(events.texts.joined(), try Self.fixtureText("text"))
    let reused = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(reused, pid)
  }

  func testCancellingBeforeTheStreamStartsStopsTheServer() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    try Data("hold-tokenizer".utf8).write(to: directory.appending(path: "mode"))
    let held = Task {
      try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil))
    }
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "tokenizer-started").path) }
    held.cancel()
    do { _ = try await held.value; XCTFail("Expected cancellation") } catch { }
    // Cancelling while the request is being prepared stops the server, as plain turns do.
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
  }

  /// A chat turn and File Mode count a tool prompt alike, and each says in its own words when it can't.
  func testAToolPromptThatCannotBeCountedSaysWhatItWasFor() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let cases = [("no-count", "The local runtime did not return a token count for this request.",
                  "The local runtime did not return a token count for this file task."),
                 ("refuse-count", "It could not complete this request.", "It could not complete this file inference.")]
    for (mode, turn, file) in cases {
      try Data(mode.utf8).write(to: directory.appending(path: "mode"))
      do {
        _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
        XCTFail(mode)
      } catch { XCTAssertTrue(error.localizedDescription.contains(turn), error.localizedDescription) }
      do {
        _ = try await runtime.completeTools(messages: messages(), tools: [weather], model: model)
        XCTFail(mode)
      } catch { XCTAssertTrue(error.localizedDescription.contains(file), error.localizedDescription) }
    }
  }

  // MARK: Keeping a healthy server

  /// Stop, then ask again: the model is still loaded, and unloads a minute later as after any turn.
  func testAStoppedPlainStreamKeepsTheServer() async throws {
    let model = try stubModel(serving: "text")
    let deadline = ControlledLocalIdleSleep()
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    try Data("hold".utf8).write(to: directory.appending(path: "mode"))
    let held = Task {
      try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model),
                                            maximumBytes: 100)
    }
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "request-started").path) }
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(pid)
    held.cancel()
    do { _ = try await held.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "disconnected").path) }
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    let kept = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(kept, pid)
    await deadline.expire(0)
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
  }

  /// A message that is too long and a step cut off by its length limit say nothing bad about the server.
  func testATooLongMessageAndACutOffStepKeepTheServer() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let short = [ChatMessage(role: .user, content: "Hello")]
    _ = try await runtime.prepare(messages: short, image: nil, model: model)
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(pid)
    let long = String(repeating: "word ", count: 40_000)
    do {
      _ = try await runtime.prepare(messages: [ChatMessage(role: .user, content: long)], image: nil, model: model)
      XCTFail("Expected it not to fit")
    } catch { XCTAssertTrue(error is ChatContextError, "\(error)") }
    do {
      _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: long)], image: nil, model: model),
                                                maximumBytes: 100)
      XCTFail("Expected it not to fit")
    } catch { XCTAssertTrue(error is ChatContextError, "\(error)") }
    do {
      _ = try await Self.collect(runtime.streamTools(messages: messages(long), tools: [weather], model: model, requiredTool: nil))
      XCTFail("Expected it not to fit")
    } catch { XCTAssertTrue(error is ChatContextError, "\(error)") }
    do {
      _ = try await runtime.completeTools(messages: messages(long), tools: [weather], model: model)
      XCTFail("Expected it not to fit")
    } catch { XCTAssertEqual(error as? FileModeError, .contextExhausted) }
    try Data("length".utf8).write(to: directory.appending(path: "mode"))
    do {
      _ = try await runtime.completeTools(messages: messages(), tools: [weather], model: model)
      XCTFail("Expected the step to be cut off")
    } catch { XCTAssertEqual(error as? FileModeError, .incompleteResponse) }
    let kept = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(kept, pid)
  }

  /// A plain turn reads only what's new; a picture is read afresh, and a benchmark starts cold.
  func testPlainTurnsUseThePromptCacheExceptWithAPicture() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let image = PreparedScreenImage(data: Data([0xff, 0xd8, 0xff, 0xd9]), mimeType: "image/jpeg", pixelWidth: 10, pixelHeight: 10)
    for picture in [nil, image] {
      _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")], image: picture,
                                                               model: model), maximumBytes: 100)
    }
    _ = try? await runtime.benchmark(model: model)
    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(completions.map { $0["cache_prompt"] }, [.bool(true), .bool(false), .bool(false)])
  }

  func testStoppedToolStreamSchedulesIdleUnload() async throws {
    let model = try stubModel(serving: "text")
    let deadline = ControlledLocalIdleSleep()
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    try Data("hold".utf8).write(to: directory.appending(path: "mode"))
    let held = Task {
      try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil))
    }
    try await waitFor { FileManager.default.fileExists(atPath: self.directory.appending(path: "request-started").path) }
    let identifier = await runtime.runtimeProcessIdentifier()
    let pid = try XCTUnwrap(identifier)
    held.cancel()
    _ = try? await held.value
    // The kept server still goes after the usual idle delay.
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    let delays = await deadline.delays
    XCTAssertEqual(delays, [LocalModelIdlePolicy.unloadDelay])
    await deadline.expire(0)
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
    try await waitFor { Darwin.kill(pid, 0) != 0 }
  }

  func testOverlongToolStreamFailsWithTheChatContextError() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    do {
      _ = try await Self.collect(runtime.streamTools(messages: messages(String(repeating: "word ", count: 10_000)),
                                                     tools: [weather], model: model, requiredTool: nil))
      XCTFail("A request over the context window must fail")
    } catch {
      let window = model.contextWindow
      XCTAssertEqual(error as? ChatContextError, .oversizedPrompt(inputLimit: window - 1_024 - 64),
                     "A chat turn gets the chat's context error, not File Mode's")
    }
    XCTAssertFalse(try requestLog().contains { $0["path"].string == "/v1/chat/completions" }, "Nothing is generated")
  }

  func testLengthAfterTextEndsTheAnswerAndKeepsTheServer() async throws {
    // A plain turn ends at its limit without an error; so does a streamed tool step.
    let model = try stubModel(serving: "text", finishReason: ("stop", "length"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let events = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    let expected = try Self.fixtureText("text")
    XCTAssertEqual(events.texts.joined(), expected)
    XCTAssertTrue(events.contains { if case .cutOff = $0 { true } else { false } }, "It says it was cut off")
    guard case .message(let message) = events.last else { return XCTFail("The truncated answer still finishes") }
    XCTAssertEqual(message.content, expected)
    XCTAssertTrue(message.toolCalls?.isEmpty ?? true)
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(pid, "A server that answered stays loaded")
  }

  func testACallCutByTheLimitFailsInChatWordingAndKeepsTheServer() async throws {
    let model = try stubModel(serving: "call", finishReason: ("tool_calls", "length"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
      image: nil, model: model), maximumBytes: 100)
    let before = await runtime.runtimeProcessIdentifier()
    var events: [LocalToolStreamEvent] = []
    do {
      for try await event in runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil) {
        events.append(event)
      }
      XCTFail("An unusable answer must fail")
    } catch {
      guard case .invalidResponse = error as? AgentToolError else { return XCTFail("\(error)") }
      XCTAssertFalse(error.localizedDescription.contains("Review"), "Chat wording, not File Mode's")
    }
    XCTAssertTrue(events.messages.isEmpty, "No call runs")
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(after)
    XCTAssertEqual(after, before, "The server answered, so it stays loaded")
  }

  // MARK: Helpers

  // MARK: Warm-up while typing

  func testWarmUpLoadsTheServerAndReadsTheTurnsPrefix() async throws {
    let model = try stubModel(serving: "text")
    let deadline = ControlledLocalIdleSleep()
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    let ready = await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    XCTAssertEqual(ready, .ready)
    let warmed = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(warmed)
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(pid, warmed, "The turn uses the warmed server")

    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(completions.count, 2)
    let (warm, turn) = (completions[0], completions[1])
    XCTAssertEqual(warm["stream"], .bool(false))
    XCTAssertEqual(warm["max_tokens"], .number(1))
    XCTAssertEqual(warm["cache_prompt"], .bool(true))
    XCTAssertEqual(warm["tools"], turn["tools"])
    XCTAssertEqual(warm["chat_template_kwargs"], turn["chat_template_kwargs"])
    XCTAssertEqual(warm["messages"].array?.first, turn["messages"].array?.first, "The same system prompt, so the cache holds it")
  }

  /// A model that answers without tools is warmed with the plain turn's own prompt.
  func testAPlainWarmUpReadsWhatThePlainTurnSends() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let history = [ChatMessage(role: .user, content: "Hi"), ChatMessage(role: .assistant, content: "Hello.")]
    func typed(_ text: String) -> [ChatMessage] { history + [ChatMessage(role: .user, content: text)] }
    for _ in 0..<2 {
      let ready = await runtime.warm(messages: typed("."), model: model)
      XCTAssertEqual(ready, .ready)
    }
    let warmed = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(warmed)
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: typed("How are you?"), image: nil, model: model), maximumBytes: 100)
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(pid, warmed, "The turn uses the warmed server")

    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }
    XCTAssertEqual(completions.count, 2, "Warming the same prompt twice reads it once")
    let (warm, turn) = (completions[0], completions[1])
    XCTAssertEqual(warm["max_tokens"], .number(1))
    XCTAssertEqual(warm["cache_prompt"], .bool(true))
    XCTAssertEqual(warm["chat_template_kwargs"], turn["chat_template_kwargs"])
    XCTAssertEqual(warm["messages"].array?.dropLast(), turn["messages"].array?.dropLast(), "The same prompt up to the draft")

    let tooLong = await runtime.warm(messages: typed(String(repeating: "word ", count: 40_000)), model: model)
    XCTAssertEqual(tooLong, .stopped, "A chat that doesn't fit says nothing about the model")
    let kept = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(kept, pid)
  }

  func testWarmUpOnALoadedServerOnlyKeepsItLoaded() async throws {
    let model = try stubModel(serving: "text")
    let deadline = ControlledLocalIdleSleep(expectedSleeps: 2)
    let runtime = LlamaServerVisionEngine(idleSleep: { try await deadline.sleep($0) })
    addTeardownBlock { await runtime.unload(); await deadline.close() }
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    await fulfillment(of: [deadline.armed[0]], timeout: 2)
    let pid = await runtime.runtimeProcessIdentifier()
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    await fulfillment(of: [deadline.armed[1]], timeout: 2)
    await deadline.expire(0)
    try await Task.sleep(for: .milliseconds(100))
    let kept = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(kept, pid, "Typing restarts the idle timer instead of letting the old one unload the server")
    let completions = try requestLog().filter { $0["path"].string == "/v1/chat/completions" }
    XCTAssertEqual(completions.count, 1, "A loaded server isn't sent a warm-up")
    await deadline.expire(1)
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
  }

  /// A step with neither text nor a call ends the turn: whether the whole reply is empty is the chat's to say.
  func testAStepWithoutTextOrACallIsAnEmptyMessage() async throws {
    let model = try stubModel(serving: "text", finishReason: nil, raw: """
      data: {"choices":[{"finish_reason":null,"index":0,"delta":{"role":"assistant","content":null}}]}

      data: {"choices":[{"finish_reason":"stop","index":0,"delta":{}}]}

      data: [DONE]

      """)
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let events = try await collectToolEvents(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    XCTAssertEqual(events.messages.count, 1)
    XCTAssertTrue(events.messages.first?.content?.isEmpty ?? true)
    XCTAssertTrue(events.messages.first?.toolCalls?.isEmpty ?? true)
  }

  /// V1-15: a turn stopped while it waits for a warm-up leaves the server to the turn after it,
  /// whichever of the two goes on first once the warm-up ends.
  func testATurnStoppedDuringAWarmUpDoesNotTakeTheNextTurnsServer() async throws {
    let model = try stubModel(serving: "text")
    try Data("hold-warm".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let started = directory.appending(path: "warm-started")
    let hello = [ChatMessage(role: .user, content: "Hello")]
    let requests: [(String, @Sendable () async throws -> Void)] = [
      ("prepare", { _ = try await runtime.prepare(messages: hello, image: nil, model: model) }),
      ("a plain turn", {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: hello, image: nil, model: model), maximumBytes: 100)
      }),
      ("File Mode", { _ = try await runtime.completeTools(messages: heldMessages, tools: [heldTool], model: model) }),
      ("a tool turn", {
        for try await _ in runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil) {}
      }),
    ]
    for (name, request) in requests {
      for stoppedFirst in [true, false] {
        await runtime.unload()
        try? FileManager.default.removeItem(at: started)
        let warming = Task { await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model) }
        try await waitFor { FileManager.default.fileExists(atPath: started.path) }
        @Sendable func next() async throws -> Int {
          try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model,
                                                          requiredTool: nil)).messages.count
        }
        let stopped: Task<Void, any Error>, after: Task<Int, any Error>
        if stoppedFirst {
          stopped = Task { try await request() }
          try await Task.sleep(for: .milliseconds(50))
          after = Task { try await next() }
        } else {
          after = Task { try await next() }
          try await Task.sleep(for: .milliseconds(50))
          stopped = Task { try await request() }
        }
        try await Task.sleep(for: .milliseconds(50))
        stopped.cancel()
        _ = try? await stopped.value
        let answers = try? await after.value
        _ = await warming.value
        XCTAssertEqual(answers, 1, "\(name), stopped \(stoppedFirst ? "before" : "after") the next turn began waiting")
      }
    }
  }

  func testATurnSentDuringAWarmUpWaitsForItInsteadOfRestartingTheServer() async throws {
    let model = try stubModel(serving: "text")
    try Data("hold-warm".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let started = directory.appending(path: "warm-started")
    let warming = Task { await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model) }
    try await waitFor { FileManager.default.fileExists(atPath: started.path) }
    let warmed = await runtime.runtimeProcessIdentifier()
    XCTAssertNotNil(warmed)
    let turn = Task { try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool],
                                                                      model: model, requiredTool: nil)) }
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertTrue(try requestLog().filter { $0["body"]["stream"] == .bool(true) }.isEmpty, "The turn waits for the warm-up")
    let during = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(during, warmed, "The turn never restarts the server under the warm-up")
    try Data().write(to: directory.appending(path: "release"))
    let events = try await turn.value
    _ = await warming.value
    XCTAssertEqual(events.messages.count, 1)
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(after, warmed)
  }

  func testStoppingATurnThatWaitsForAWarmUpStopsBoth() async throws {
    let model = try stubModel(serving: "text")
    try Data("hold-warm".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let started = directory.appending(path: "warm-started")
    let warming = Task { await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model) }
    try await waitFor { FileManager.default.fileExists(atPath: started.path) }
    let identifier = await runtime.runtimeProcessIdentifier()
    let pid = try XCTUnwrap(identifier)
    let turn = Task { try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool],
                                                                      model: model, requiredTool: nil)) }
    try await Task.sleep(for: .milliseconds(100))
    turn.cancel()
    // Promptly, not when the held warm-up's request times out.
    try await waitFor { await runtime.runtimeProcessIdentifier() == nil }
    try await waitFor { Darwin.kill(pid, 0) != 0 }
    _ = try? await turn.value
    _ = await warming.value
    XCTAssertTrue(try requestLog().filter { $0["body"]["stream"] == .bool(true) }.isEmpty, "The stopped turn never ran")
  }

  func testPlainTurnsAndFileModeAlsoWaitForAWarmUp() async throws {
    let model = try stubModel(serving: "text")
    try Data("hold-warm".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let started = directory.appending(path: "warm-started"), release = directory.appending(path: "release")
    let requests: [(String, @Sendable () async throws -> Void)] = [
      ("prepare", { _ = try await runtime.prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model) }),
      ("a plain turn", {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
                                                                 image: nil, model: model), maximumBytes: 100)
      }),
      ("File Mode", { _ = try await runtime.completeTools(messages: heldMessages, tools: [heldTool], model: model) }),
    ]
    for (name, request) in requests {
      await runtime.unload()
      try? FileManager.default.removeItem(at: started)
      try? FileManager.default.removeItem(at: release)
      let warming = Task { await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model) }
      try await waitFor { FileManager.default.fileExists(atPath: started.path) }
      let warmed = await runtime.runtimeProcessIdentifier()
      let logged = try requestLog().count
      let turn = Task { try await request() }
      try await Task.sleep(for: .milliseconds(300))
      XCTAssertEqual(try requestLog().count, logged, "\(name) waits for the warm-up")
      let during = await runtime.runtimeProcessIdentifier()
      XCTAssertEqual(during, warmed, "\(name) never restarts the server under the warm-up")
      try Data().write(to: release)
      try await turn.value
      _ = await warming.value
      let after = await runtime.runtimeProcessIdentifier()
      XCTAssertEqual(after, warmed, name)
    }
  }

  /// A summary and the search's own questions say how long their replies may be; a turn's stays its own.
  func testAStepsOwnReplyLimitReachesTheServer() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let hello = [ChatMessage(role: .user, content: "Hello")]
    let prepared = try await runtime.prepare(messages: hello, image: nil, model: model,
                                             maximumTokens: ChatCompactor.summaryOutputTokens)
    XCTAssertEqual(prepared.budget.outputTokens, ChatCompactor.summaryOutputTokens)
    for try await _ in runtime.stream(messages: hello, model: model, maximumTokens: ChatCompactor.summaryOutputTokens, temperature: 0) {}
    for try await _ in runtime.stream(messages: hello, model: model, maximumTokens: 60, temperature: 0) {}
    for try await _ in runtime.stream(messages: hello, image: nil, model: model) {}
    let limits = try requestLog().filter { $0["path"] == .string("/v1/chat/completions") }.map { $0["body"]["max_tokens"] }
    XCTAssertEqual(limits, [.number(Double(ChatCompactor.summaryOutputTokens)), .number(60), .number(512)])
  }

  // MARK: Taking the server

  /// One of each request that waits its turn for the server.
  private func requests(on runtime: LlamaServerVisionEngine, model: LocalModel) -> [(String, @Sendable () async throws -> Void)] {
    let hello = [ChatMessage(role: .user, content: "Hello")]
    return [
      ("prepare", { _ = try await runtime.prepare(messages: hello, image: nil, model: model) }),
      ("a plain turn", {
        _ = try await ScreenSearchContext.collect(runtime.stream(messages: hello, image: nil, model: model), maximumBytes: 100)
      }),
      ("File Mode", { _ = try await runtime.completeTools(messages: heldMessages, tools: [heldTool], model: model) }),
      ("a tool turn", {
        for try await _ in runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil) {}
      }),
    ]
  }

  /// The newer request gets the server: the one still running loses its own, and the newer one a fresh one.
  func testARequestReplacesOneThatIsStillRunning() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let mode = directory.appending(path: "mode"), started = directory.appending(path: "request-started")
    for (name, request) in requests(on: runtime, model: model) {
      try? FileManager.default.removeItem(at: started)
      try Data("hold".utf8).write(to: mode)
      let running = Task {
        try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil))
      }
      try await waitFor { FileManager.default.fileExists(atPath: started.path) }
      let old = await runtime.runtimeProcessIdentifier()
      XCTAssertNotNil(old)
      try Data().write(to: mode)
      do { try await request() } catch { XCTFail("\(name) lost the server it took: \(error)") }
      let new = await runtime.runtimeProcessIdentifier()
      XCTAssertNotNil(new, name)
      XCTAssertNotEqual(new, old, name)
      do { _ = try await running.value; XCTFail("\(name) left the replaced request running") } catch {}
    }
  }

  /// Every request ends the countdown it found, rather than leaving it to run out beside its own.
  func testARequestEndsTheIdleCountdownItFound() async throws {
    let model = try stubModel(serving: "text")
    let started = Mutex(0), ended = Mutex(0)
    let runtime = LlamaServerVisionEngine(idleSleep: { _ in
      started.withLock { $0 += 1 }
      do { try await Task.sleep(for: .seconds(600)) } catch { ended.withLock { $0 += 1 }; throw error }
    })
    addTeardownBlock { await runtime.unload() }
    _ = try await runtime.prepare(messages: [ChatMessage(role: .user, content: "Hello")], image: nil, model: model)
    for (index, (name, request)) in requests(on: runtime, model: model).enumerated() {
      try await waitFor { started.withLock { $0 } == index + 1 }
      try await request()
      try await waitFor { started.withLock { $0 } == index + 2 }
      try await waitFor { ended.withLock { $0 } > index }
      XCTAssertEqual(ended.withLock { $0 }, index + 1, name)
    }
  }

  /// A tool turn that never got as far as reading its prompt leaves the cache, and what is known of it, alone.
  func testATooLongToolTurnLeavesThePromptCacheAsItWas() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    do {
      _ = try await Self.collect(runtime.streamTools(messages: messages(String(repeating: "word ", count: 40_000)), tools: [weather],
                                                     model: model, requiredTool: nil))
      XCTFail("Expected it not to fit")
    } catch { XCTAssertTrue(error is ChatContextError, "\(error)") }
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    XCTAssertTrue(try requestLog().filter { $0["body"]["max_tokens"] == .number(1) }.isEmpty, "The cache still starts with this prefix")
  }

  /// F8-14: a turn stopped while the server reads its prompt leaves the prompt unread, so the next
  /// warm-up reads it. While the turn has the server, a warm-up does nothing.
  func testATurnStoppedWhileItsPromptIsReadIsNotTakenForRead() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let mode = directory.appending(path: "mode"), started = directory.appending(path: "request-started")
    try Data("hold".utf8).write(to: mode)
    let turn = Task { try await collectToolEvents(runtime.streamTools(messages: heldMessages, tools: [heldTool], model: model, requiredTool: nil)) }
    try await waitFor { FileManager.default.fileExists(atPath: started.path) }
    let pid = await runtime.runtimeProcessIdentifier()
    let during = await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model)
    XCTAssertEqual(during, .busy)
    try Data().write(to: mode)
    turn.cancel()
    _ = try? await turn.value
    try await waitFor { await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model) == .ready }
    XCTAssertEqual(try requestLog().filter { $0["body"]["max_tokens"] == .number(1) }.count, 1)
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(after, pid, "Stopping it kept the server")
  }

  /// A performance check replaces what the cache starts with.
  func testAPerformanceCheckLeavesNoPrefixRead() async throws {
    let model = try stubModel(serving: "text")
    try Data("timings".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    func warms() throws -> Int { try requestLog().filter { $0["body"]["max_tokens"] == .number(1) }.count }
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    XCTAssertEqual(try warms(), 1)
    let pid = await runtime.runtimeProcessIdentifier()
    _ = try await runtime.benchmark(model: model)
    let result = await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    XCTAssertEqual(result, .ready)
    XCTAssertEqual(try warms(), 2)
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(after, pid)
  }

  // MARK: What each of the chat's requests asks for

  /// The real chat on the real engine, so what is checked is what the server receives: a setting
  /// lost between the two shows here, and not in a fake that never sees it.
  @MainActor
  private func chat(with model: LocalModel, runtime: LlamaServerVisionEngine, history: [ChatMessage] = [],
                    writesTitles: Bool = false) async throws -> ChatViewModel {
    let store = ChatSessionStore(applicationSupportDirectory: directory.appending(path: UUID().uuidString))
    if !history.isEmpty {
      var session = ChatSession(title: "Saved")
      history.forEach { session.append($0) }
      try store.save([session])
    }
    let chat = ChatViewModel(engine: NativeTestEngine(model: model), visionEngine: runtime, webSearch: AskingSearch(),
                             sessionStore: store, nativeToolsEnabled: false, writesTitles: writesTitles)
    if let saved = store.load().first { chat.selectSession(id: saved.id) }
    await chat.refreshInstalledModel()
    return chat
  }

  @MainActor
  private func finish(_ chat: ChatViewModel) async throws {
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
    XCTAssertEqual(chat.state, .idle)
  }

  /// The reply limit and temperature of each reply asked for since `start`, in order.
  private func settings(from start: Int = 0) throws -> [String] {
    try requestLog().dropFirst(start).filter { $0["path"].string == "/v1/chat/completions" }.map { $0["body"] }.map { body in
      guard case .number(let temperature) = body["temperature"] else { return "no temperature" }
      return "\(body["max_tokens"].integer ?? 0) at \((temperature * 100).rounded() / 100)"
    }
  }

  @MainActor
  func testAChatReplyKeepsItsLimitTemperatureAndCutOffNotice() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let chat = try await chat(with: model, runtime: runtime)
    chat.submit("Hello")
    try await finish(chat)
    XCTAssertEqual(chat.messages.last?.content, "fixture answer")
    XCTAssertNil(chat.messages.last?.activity?.notice)
    chat.submit("/think Hello again")
    try await finish(chat)
    XCTAssertEqual(try settings(), ["512 at 0.7", "2048 at 0.7"])

    try Data("length".utf8).write(to: directory.appending(path: "mode"))
    chat.submit("Write a long story")
    try await finish(chat)
    XCTAssertEqual(chat.messages.last?.activity?.notice, "This reply reached its length limit.")
  }

  /// A query is greedy, whether it's written from a screenshot or from attached text; the answer isn't.
  @MainActor
  func testASearchQueryAndItsAnswerKeepTheirTemperatures() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let chat = try await chat(with: model, runtime: runtime)
    var screenshot = try ScreenAttachment(image: NSImage(size: NSSize(width: 64, height: 32), flipped: false) { rect in
      NSColor.white.setFill(); rect.fill(); return true
    })
    screenshot.ocrText = "59.7 MB"
    chat.submitScreen("Is this a lot of RAM?", attachment: screenshot, decision: .text(model.screenModel), selectedMode: .local,
                      searchEnabled: true, cloudUploadAllowed: { false })
    try await finish(chat)
    XCTAssertEqual(try settings(), ["512 at 0.0", "512 at 0.2"])

    let logged = try requestLog().count
    chat.startTemporaryChat(context: ConversationContext(sourceName: "Notes", text: "The M9 chip has 40 cores."))
    chat.submit("Is that fast?", searchEnabled: true)
    try await finish(chat)
    XCTAssertEqual(try settings(from: logged), ["512 at 0.0", "512 at 0.2"])
  }

  /// An imported text model also helps with the search, in as many words as the search allows.
  @MainActor
  func testASearchHelpersLimitReachesTheServer() async throws {
    let stub = try stubModel(serving: "text")
    try GGUFFixture.chat.write(to: stub.fileURL)
    let installed = LocalFileRuntimeSetup.executable
    try FileManager.default.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexec '\(directory.appending(path: "stub-server").path)' \"$@\"\n".utf8).write(to: installed)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.path)
    addTeardownBlock { try? FileManager.default.removeItem(at: LocalFileRuntimeSetup.directory) }
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let chat = try await chat(with: LocalModel(id: "import:mine", displayName: "Mine", fileURL: stub.fileURL), runtime: runtime)
    chat.submit("Which phone is newest?", searchEnabled: true)
    try await finish(chat)
    XCTAssertEqual(try settings(), ["\(AskingSearch.maximumTokens) at 0.0", "512 at 0.2"])
  }

  /// A summary has its own limit, whether a send needs it or the person asks for one.
  @MainActor
  func testASummaryKeepsItsOwnLimitAndTemperature() async throws {
    var model = try stubModel(serving: "text")
    model.visionConfiguration?.contextWindow = 4_096
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let history = (0..<12).map {
      ChatMessage(role: $0 % 2 == 0 ? .user : .assistant, content: "Turn \($0) " + String(repeating: "word ", count: 320))
    }
    let sending = try await chat(with: model, runtime: runtime, history: history)
    sending.submit("Now?")
    try await finish(sending)
    let sent = try settings()
    XCTAssertGreaterThan(sent.count, 1)
    XCTAssertEqual(Set(sent.dropLast()), ["1024 at 0.2"])
    XCTAssertEqual(sent.last, "512 at 0.7")

    let logged = try requestLog().count
    let compacting = try await chat(with: model, runtime: runtime, history: history)
    await compacting.compactNow(route: model.screenModel.route)
    XCTAssertEqual(Set(try settings(from: logged)), ["1024 at 0.2"])
  }

  @MainActor
  func testATitleIsAGreedyToolStep() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let chat = try await chat(with: model, runtime: runtime, writesTitles: true)
    chat.submit("Can you help me plan a long weekend in Lisbon?")
    try await finish(chat)
    try await waitUntil { (try? self.settings().count) == 2 }
    XCTAssertEqual(try settings(), ["512 at 0.7", "1024 at 0.0"])
    let title = try XCTUnwrap(try requestLog().last { $0["path"].string == "/v1/chat/completions" })
    XCTAssertEqual(title["body"]["stream"], .bool(true))
    XCTAssertEqual(title["body"]["tools"], .array([]))
  }

  /// Greedy, except when the same question is asked for another answer.
  @MainActor
  func testAToolStepKeepsItsLimitAndTemperature() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let chat = try await chat(with: model, runtime: runtime)
    let route = model.screenModel.route
    chat.submitNative("Hello", route: route, plan: chat.nativeToolPlan(for: ComposerCommands("Hello")))
    try await finish(chat)
    chat.resend(fromUserMessage: try XCTUnwrap(chat.messages.first?.id), send: { prompt, _ in
      chat.submitNative(prompt, route: route, plan: chat.nativeToolPlan(for: ComposerCommands(prompt)))
    })
    try await finish(chat)
    XCTAssertEqual(try settings(), ["1024 at 0.0", "1024 at 0.7"])
  }

  func testWarmUpRereadsALoadedServerWhosePrefixChanged() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
    let pid = await runtime.runtimeProcessIdentifier()
    func warms() throws -> Int { try requestLog().filter { $0["body"]["max_tokens"] == .number(1) }.count }
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    XCTAssertEqual(try warms(), 0, "The cache already starts with this prefix")
    let clock = AgentToolDefinition(name: "get_time", description: "Get the time.", properties: [:], required: [])
    await runtime.warmTools(messages: messages(""), tools: [weather, clock], model: model)
    XCTAssertEqual(try warms(), 1, "Other tools, such as a typed command's: read again on the loaded server")
    _ = try await ScreenSearchContext.collect(runtime.stream(messages: [ChatMessage(role: .user, content: "Hello")],
                                                             image: nil, model: model), maximumBytes: 100)
    await runtime.warmTools(messages: messages(""), tools: [weather, clock], model: model)
    XCTAssertEqual(try warms(), 2, "A plain turn replaced the cache")
    let after = await runtime.runtimeProcessIdentifier()
    XCTAssertEqual(after, pid, "Reading again never restarts the server")
  }

  func testWarmingTheSamePrefixTwiceReadsItOnce() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    await runtime.warmTools(messages: messages(""), tools: [weather], model: model)
    let warms = try requestLog().filter { $0["body"]["max_tokens"] == .number(1) }
    XCTAssertEqual(warms.count, 1, "The second finds the cache already starting with the prefix")
  }

  /// An unload that lands between a warm-up taking the server and its task starting must not
  /// leave a server nothing owns. The window is short, so this tries several timings; a server
  /// still running afterwards is only right if a warm-up request reached it.
  func testAWarmUpUnloadedBeforeItStartsLeavesNoServer() async throws {
    let model = try stubModel(serving: "text")
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    // A long tool list keeps the actor busy comparing prefixes, which widens the window.
    let tools = (0..<6_000).map { AgentToolDefinition(name: "tool\($0)", description: "A tool.", properties: [:], required: []) }
    let prefix = messages("")
    for delay in [0, 1, 2, 4, 8, 16, 32] {
      _ = try await Self.collect(runtime.streamTools(messages: messages(), tools: [weather], model: model, requiredTool: nil))
      let logged = try requestLog().count
      let warming = Task { await runtime.warmTools(messages: prefix, tools: tools, model: model) }
      try await Task.sleep(for: .milliseconds(delay))
      await runtime.unload()
      _ = await warming.value
      let pid = await runtime.runtimeProcessIdentifier()
      let warmed = try requestLog().dropFirst(logged).contains { $0["body"]["max_tokens"] == .number(1) }
      XCTAssertTrue(pid == nil || warmed, "After \(delay) ms: a server is running that no request owns")
      await runtime.unload()
    }
  }

  func testAWarmUpThatCannotLoadSaysSo() async throws {
    let model = try stubModel(serving: "text")
    try Data("exit".utf8).write(to: directory.appending(path: "mode"))
    let runtime = LlamaServerVisionEngine()
    addTeardownBlock { await runtime.unload() }
    let ready = await runtime.warmTools(messages: heldMessages, tools: [heldTool], model: model)
    XCTAssertEqual(ready, .failed)
    let pid = await runtime.runtimeProcessIdentifier()
    XCTAssertNil(pid)
  }

  private static func collect(_ stream: AsyncThrowingStream<LocalToolStreamEvent, Error>) async throws -> [LocalToolStreamEvent] {
    try await collectToolEvents(stream)
  }

  private func requestLog() throws -> [CodexValue] {
    try String(contentsOf: directory.appending(path: "requests.jsonl"), encoding: .utf8)
      .split(separator: "\n").map { try JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)) }
  }

  private static func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/F32/llama/\(name).txt")
  }

  /// The answer text of a recorded stream: every `delta.content`, joined.
  private static func fixtureText(_ name: String) throws -> String {
    try String(contentsOf: fixtureURL(name), encoding: .utf8).split(separator: "\n").compactMap { line -> String? in
      guard line.hasPrefix("data: {"),
            let object = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
            let choice = (object["choices"] as? [[String: Any]])?.first,
            let delta = choice["delta"] as? [String: Any] else { return nil }
      return delta["content"] as? String
    }.joined()
  }

  /// A model whose `llama-server` is a stub that replays a recorded tool stream, answers
  /// plain streams and whole tool completions, and logs every request.
  /// `finishReason` swaps the recorded stream's finish reason; `raw` replaces the stream.
  private func stubModel(serving fixture: String, finishReason: (String, String)? = nil, raw: String? = nil) throws -> LocalModel {
    var stream = try String(contentsOf: Self.fixtureURL(fixture), encoding: .utf8)
    if let (old, new) = finishReason {
      XCTAssertTrue(stream.contains(#""finish_reason":"\#(old)""#))
      stream = stream.replacingOccurrences(of: #""finish_reason":"\#(old)""#, with: #""finish_reason":"\#(new)""#)
    }
    try Data((raw ?? stream).utf8).write(to: directory.appending(path: "stream.txt"))
    let header = Data([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]) + Data(repeating: 0, count: 24)
    let file = directory.appending(path: "model.gguf"), projector = directory.appending(path: "mmproj.gguf")
    if !FileManager.default.fileExists(atPath: file.path) {
      try header.write(to: file)
      try header.write(to: projector)
    }
    let server = directory.appending(path: "stub-server")
    let script = #"""
    #!/usr/bin/python3
    import http.server, json, sys, pathlib, threading, time
    port = int(sys.argv[sys.argv.index('--port') + 1])
    alias = sys.argv[sys.argv.index('--alias') + 1]
    root = pathlib.Path(__file__).parent
    def mode():
        path = root / 'mode'
        return path.read_text() if path.exists() else ''
    if mode() == 'exit': sys.exit(1)
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_GET(self):
            self.send_response(200); self.end_headers()
            self.wfile.write(json.dumps({'data': [{'id': alias}]} if self.path == '/v1/models' else {'status': 'ok'}).encode())
        def do_POST(self):
            raw = self.rfile.read(int(self.headers['Content-Length'])).decode()
            body = json.loads(raw)
            with (root / 'requests.jsonl').open('a') as log:
                log.write(json.dumps({'path': self.path, 'body': body, 'raw': raw}) + '\n')
            if self.path in ['/apply-template', '/tokenize']:
                if self.path == '/tokenize' and mode() == 'hold-tokenizer':
                    (root / 'tokenizer-started').write_text('ready')
                    threading.Event().wait()
                result = {'prompt': json.dumps(body['messages'])} if self.path == '/apply-template' else {'tokens': list(range((len(body['content']) + 3) // 4))}
                if mode() == 'no-count': result.pop('tokens', None)
                self.send_response(500 if mode() == 'refuse-count' else 200); self.send_header('Content-Type', 'application/json'); self.end_headers()
                self.wfile.write(json.dumps(result).encode()); return
            if not body.get('stream'):
                if body.get('max_tokens') == 1 and mode() == 'hold-warm':
                    (root / 'warm-started').write_text('ready')
                    while not (root / 'release').exists(): time.sleep(0.02)
                self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers()
                self.wfile.write(json.dumps({'choices': [{'finish_reason': 'length' if mode() == 'length' else 'stop', 'message': {'role': 'assistant', 'content': 'whole'}}]}).encode())
                return
            self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
            if 'tools' not in body and mode() != 'hold':
                reason = b'length' if mode() == 'length' else b'stop'
                timings = b',"timings":{"prompt_n":40,"predicted_n":32,"prompt_per_second":100,"predicted_per_second":20}' if mode() == 'timings' else b''
                self.wfile.write(b'data: {"choices":[{"delta":{"content":"fixture answer"},"finish_reason":"' + reason + b'"}]' + timings + b'}\n\ndata: [DONE]\n\n')
                return
            if mode() == 'hold':
                (root / 'request-started').write_text('ready')
                try:
                    while True:
                        self.wfile.write(b': waiting\n\n'); self.wfile.flush(); time.sleep(0.02)
                except Exception:
                    (root / 'disconnected').write_text('closed')
                return
            for line in (root / 'stream.txt').read_bytes().splitlines(keepends=True):
                self.wfile.write(line); self.wfile.flush()
    http.server.ThreadingHTTPServer(('127.0.0.1', port), Handler).serve_forever()
    """#
    try Data(script.utf8).write(to: server)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
    return LocalModel(id: "stub", displayName: "Stub", fileURL: file,
      visionConfiguration: LocalVisionConfiguration(projectorURL: projector, serverExecutableURL: server))
  }
}

/// Asks the chat's local model one thing, when there is one to ask, as the on-device search does.
private struct AskingSearch: WebSearchProvider {
  static let maximumTokens = 40
  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] {
    [WebSearchResult(source: WebSearchSource(title: "News", url: URL(string: "https://example.com/news")!), snippets: ["A fact."])]
  }
  func search(_ request: WebSearchRequest, assistant: (any SearchModelAssistant)?,
              onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    _ = try await assistant?.complete("Which words should I search for?", maximumTokens: Self.maximumTokens)
    return try await search(request, onActivity: onActivity)
  }
}

// File-level, so tasks can use them without capturing the test class (CI's Xcode 26.6
// region checker rejects a `Self` reference inside those closures).
private let heldTool = AgentToolDefinition(name: "get_weather", description: "Get the current weather for a city.",
  properties: ["city": .object(["type": .string("string")])], required: ["city"])
private let heldMessages = [AgentInferenceMessage(role: "user", content: "What's the weather in Paris?")]

private func collectToolEvents(_ stream: AsyncThrowingStream<LocalToolStreamEvent, Error>) async throws -> [LocalToolStreamEvent] {
  var events: [LocalToolStreamEvent] = []
  for try await event in stream { events.append(event) }
  try Task.checkCancellation()
  return events
}

private extension Array where Element == LocalToolStreamEvent {
  var texts: [String] { compactMap { if case .text(let text) = $0 { text } else { nil } } }
  var messages: [AgentInferenceMessage] { compactMap { if case .message(let message) = $0 { message } else { nil } } }
}
