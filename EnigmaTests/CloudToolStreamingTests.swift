import XCTest
@testable import Enigma

/// CP0's recorded and documented provider streams (`Fixtures/F32`).
enum F32Fixture {
  static func text(_ provider: String, _ name: String) throws -> String {
    try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appending(path: "Fixtures/F32/\(provider)/\(name).txt"), encoding: .utf8)
  }

  static func events(_ provider: String, _ name: String) throws -> [ServerSentEvent] {
    try events(in: text(provider, name))
  }

  static func events(in text: String) -> [ServerSentEvent] {
    var parser = ServerSentEventParser()
    return parser.append(Data(text.utf8)) + parser.finish()
  }
}

/// Feeds every event to the assembler and finishes it, collecting the text deltas.
private func assemble<Assembler: ToolStreamAssembler>(
  _ assembler: inout Assembler, _ events: [ServerSentEvent]
) throws -> (texts: [String], turn: CloudToolLoop.Turn) {
  var texts: [String] = []
  for event in events {
    if let text = try assembler.consume(event) { texts.append(text) }
  }
  return (texts, try assembler.finish())
}

private func object(_ json: String) throws -> [String: Any] {
  try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
}

private func assertEqualJSON(_ actual: Any?, _ expected: Any?, _ message: String = "",
                             file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(actual.map { $0 as AnyObject } as? NSObject, expected.map { $0 as AnyObject } as? NSObject,
    message, file: file, line: line)
}

private func assertInvalidResponse(file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
  XCTAssertThrowsError(try body(), file: file, line: line) { error in
    XCTAssertEqual(error as? CloudProviderError, .invalidResponse, file: file, line: line)
  }
}

private let weatherCall = CloudToolLoop.Call(id: "call-0", name: "get_weather", arguments: #"{"city":"Paris"}"#)

// MARK: - OpenAI

final class OpenAIToolStreamAssemblerTests: XCTestCase {
  func testTextOnly() throws {
    var assembler = OpenAIToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("openai", "text"))
    XCTAssertEqual(texts, ["Hello", " there", ", nice", " to meet", " you!"])
    XCTAssertEqual(turn, .init(text: "Hello there, nice to meet you!", calls: []))
  }

  func testOneCall() throws {
    var assembler = OpenAIToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("openai", "call"))
    XCTAssertEqual(texts, [])
    XCTAssertEqual(turn.calls, [weatherCall])
  }

  func testTextThenCall() throws {
    var assembler = OpenAIToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("openai", "text-then-call"))
    XCTAssertEqual(texts, ["Let me", " check the", " weather in Paris."])
    XCTAssertEqual(turn, .init(text: "Let me check the weather in Paris.", calls: [weatherCall]))
  }

  func testForcedCall() throws {
    var assembler = OpenAIToolStreamAssembler()
    XCTAssertEqual(try assemble(&assembler, F32Fixture.events("openai", "forced")).turn.calls.map(\.name), ["get_weather"])
  }

  func testStreamCutMidCallRunsNothing() throws {
    var assembler = OpenAIToolStreamAssembler()
    for event in try F32Fixture.events("openai", "cut-mid-call") { _ = try assembler.consume(event) }
    XCTAssertThrowsError(try assembler.finish()) { XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly) }
  }

  func testACallThatIsNeverFinishedRunsNothingEvenIfTheResponseCompletes() throws {
    let events = try F32Fixture.events("openai", "cut-mid-call") + F32Fixture.events(in: """
      data: {"type":"response.completed","response":{"status":"completed","output":[]}}

      """)
    var assembler = OpenAIToolStreamAssembler()
    for event in events { _ = try assembler.consume(event) }
    assertInvalidResponse { _ = try assembler.finish() }
  }

  func testReplayMatchesWholeResponse() throws {
    let events = try F32Fixture.events("openai", "text-then-call")
    var assembler = OpenAIToolStreamAssembler()
    let turn = try assemble(&assembler, events).turn
    // The completed event carries the whole response the non-streaming path parsed.
    let whole = try XCTUnwrap(object(try XCTUnwrap(events.last).data)["response"] as? [String: Any])
    XCTAssertEqual(turn, try OpenAIResponsesClient.toolTurn(whole))
    let replayed = (whole["output"] as? [[String: Any]] ?? []).compactMap(OpenAIResponsesClient.replayable)
    XCTAssertEqual(replayed.count, 2)
    assertEqualJSON(assembler.replayItems, replayed)
  }

  func testSeveralCallsKeepTheirOrderAndArguments() throws {
    var assembler = OpenAIToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events(in: """
      data: {"type":"response.output_item.added","output_index":0,"item":{"type":"function_call","id":"fc-0","call_id":"call-0","name":"get_weather","arguments":""}}

      data: {"type":"response.function_call_arguments.delta","item_id":"fc-0","output_index":0,"delta":"{\\"city\\":\\"Paris\\"}"}

      data: {"type":"response.output_item.added","output_index":1,"item":{"type":"function_call","id":"fc-1","call_id":"call-1","name":"get_time","arguments":""}}

      data: {"type":"response.output_item.done","output_index":1,"item":{"type":"function_call","id":"fc-1","status":"completed","call_id":"call-1","name":"get_time","arguments":"{\\"zone\\":\\"CET\\"}"}}

      data: {"type":"response.output_item.done","output_index":0,"item":{"type":"function_call","id":"fc-0","status":"completed","call_id":"call-0","name":"get_weather","arguments":"{\\"city\\":\\"Paris\\"}"}}

      data: {"type":"response.completed","response":{"status":"completed"}}

      """))
    XCTAssertEqual(texts, [])
    XCTAssertEqual(turn.calls, [weatherCall, .init(id: "call-1", name: "get_time", arguments: #"{"zone":"CET"}"#)],
      "Calls run in output order, whichever finished first")
    XCTAssertEqual(assembler.replayItems.compactMap { $0["call_id"] as? String }, ["call-0", "call-1"])
  }

  func testDoneSentinelIsIgnored() throws {
    var assembler = OpenAIToolStreamAssembler()
    let events = try F32Fixture.events("openai", "text") + F32Fixture.events(in: "data: [DONE]\n\n")
    XCTAssertEqual(try assemble(&assembler, events).turn.text, "Hello there, nice to meet you!")
  }

  func testReasoningIsReplayedOnlyWithItsEncryptedContent() throws {
    var assembler = OpenAIToolStreamAssembler()
    _ = try assemble(&assembler, F32Fixture.events(in: """
      data: {"type":"response.output_item.done","output_index":0,"item":{"type":"reasoning","id":"rs-0","summary":[]}}

      data: {"type":"response.output_item.done","output_index":1,"item":{"type":"reasoning","id":"rs-1","summary":[],"encrypted_content":"abc"}}

      data: {"type":"response.output_item.done","output_index":2,"item":{"type":"function_call","id":"fc-0","status":"completed","call_id":"call-0","name":"get_weather","arguments":"{}"}}

      data: {"type":"response.completed","response":{"status":"completed"}}

      """))
    assertEqualJSON(assembler.replayItems, [
      ["type": "reasoning", "summary": [], "encrypted_content": "abc"],
      ["type": "function_call", "call_id": "call-0", "name": "get_weather", "arguments": "{}"]])
  }

  func testIncompleteWithNothingSaysWhy() throws {
    for (reason, end, message) in [
      ("max_output_tokens", CloudToolLoop.EarlyEnd.Reason.length, "OpenAI reached its reply limit before answering."),
      ("content_filter", .refused, "OpenAI declined to answer this."), ("new", .other("new"), "OpenAI stopped before answering: new."),
    ] {
      var assembler = OpenAIToolStreamAssembler()
      let turn = try assemble(&assembler, F32Fixture.events(in: """
        data: {"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"\(reason)"}}}

        """)).turn
      XCTAssertEqual(turn, .init(text: "", calls: [], earlyEnd: .init(provider: .openAI, reason: end)))
      XCTAssertEqual(turn.earlyEnd?.message, message)
    }
  }

  func testFailedResponseReportsTheProviderMessage() throws {
    var assembler = OpenAIToolStreamAssembler()
    XCTAssertThrowsError(try assembler.consume(ServerSentEvent(event: nil,
      data: #"{"type":"response.failed","response":{"status":"failed","error":{"message":"Server overloaded."}}}"#))) {
      XCTAssertEqual($0 as? CloudProviderError, .providerMessage("Server overloaded."))
    }
  }

  func testMalformedEventIsAnInvalidResponse() {
    var assembler = OpenAIToolStreamAssembler()
    assertInvalidResponse { _ = try assembler.consume(ServerSentEvent(event: nil, data: #"{"type":"response.output_item.done""#)) }
  }

  func testStreamWithoutACompletionEventIsADroppedReply() throws {
    var assembler = OpenAIToolStreamAssembler()
    for event in try F32Fixture.events("openai", "text").dropLast() { _ = try assembler.consume(event) }
    XCTAssertThrowsError(try assembler.finish()) { XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly) }
  }
}

// MARK: - Anthropic

final class AnthropicToolStreamAssemblerTests: XCTestCase {
  private let readCall = CloudToolLoop.Call(id: "toolu-0", name: "Read", arguments: #"{"file_path":"\/tmp\/probe\/city.txt"}"#)

  func testTextOnly() throws {
    var assembler = AnthropicToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("anthropic", "text"))
    XCTAssertEqual(texts, ["Hello there", ", fri", "end", ",", " n", "ice day!"])
    XCTAssertEqual(turn, .init(text: "Hello there, friend, nice day!", calls: []))
  }

  func testOneCall() throws {
    var assembler = AnthropicToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("anthropic", "call"))
    XCTAssertEqual(texts, [])
    XCTAssertEqual(turn.calls, [readCall])
  }

  func testTextThenCall() throws {
    var assembler = AnthropicToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("anthropic", "text-then-call"))
    XCTAssertEqual(texts, ["I'll check the", " file now", "."])
    XCTAssertEqual(turn, .init(text: "I'll check the file now.", calls: [readCall]))
  }

  func testForcedCall() throws {
    var assembler = AnthropicToolStreamAssembler()
    XCTAssertEqual(try assemble(&assembler, F32Fixture.events("anthropic", "forced")).turn.calls.map(\.name), ["Read"])
  }

  func testStreamCutMidCallRunsNothing() throws {
    var assembler = AnthropicToolStreamAssembler()
    for event in try F32Fixture.events("anthropic", "cut-mid-call") { _ = try assembler.consume(event) }
    XCTAssertThrowsError(try assembler.finish()) { XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly) }
  }

  func testACallThatIsNeverStoppedRunsNothingEvenIfTheMessageStops() throws {
    var assembler = AnthropicToolStreamAssembler()
    let events = try F32Fixture.events("anthropic", "cut-mid-call")
      + F32Fixture.events(in: "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n")
    for event in events { _ = try assembler.consume(event) }
    assertInvalidResponse { _ = try assembler.finish() }
  }

  func testArgumentsThatNeverFormJSONRunNothing() throws {
    var assembler = AnthropicToolStreamAssembler()
    let events = F32Fixture.events(in: """
      data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu-0","name":"Read","input":{}}}

      data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"file"}}

      data: {"type":"content_block_stop","index":0}

      """)
    for event in events + F32Fixture.events(in: "data: {\"type\":\"message_stop\"}\n\n") { _ = try assembler.consume(event) }
    assertInvalidResponse { _ = try assembler.finish() }
  }

  func testReplayMatchesWholeResponse() throws {
    var assembler = AnthropicToolStreamAssembler()
    let turn = try assemble(&assembler, F32Fixture.events("anthropic", "text-then-call")).turn
    let whole: [[String: Any]] = [
      ["type": "text", "text": "I'll check the file now."],
      ["type": "tool_use", "id": "toolu-0", "name": "Read", "input": ["file_path": "/tmp/probe/city.txt"],
       "caller": ["type": "direct"]],
    ]
    XCTAssertEqual(turn, try AnthropicMessagesClient.toolTurn(["content": whole]))
    assertEqualJSON(assembler.assistantContent, whole)
  }

  func testThinkingBlocksAreReplayedWithSignature() throws {
    var assembler = AnthropicToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("anthropic", "thinking-call"))
    XCTAssertEqual(texts, [], "Thinking is never shown as reply text")
    XCTAssertEqual(turn.calls, [.init(id: "toolu-0", name: "get_weather", arguments: #"{"city":"Paris"}"#)])
    assertEqualJSON(assembler.assistantContent, [
      ["type": "thinking", "thinking": "The user wants the weather in Paris. I should call get_weather with city Paris.",
       "signature": "EqQBCgIYAhIMSynthesizedSignatureForTests0000=="],
      ["type": "tool_use", "id": "toolu-0", "name": "get_weather", "input": ["city": "Paris"]],
    ])
  }

  func testSeveralCallsWithTextBetweenKeepTheirOwnArguments() throws {
    var assembler = AnthropicToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events(in: """
      data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu-0","name":"get_weather","input":{}}}

      data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\\"city\\":"}}

      data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu-1","name":"get_time","input":{}}}

      data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"zone\\":"}}

      data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"\\"Paris\\"}"}}

      data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\\"CET\\"}"}}

      data: {"type":"content_block_stop","index":0}

      data: {"type":"content_block_stop","index":1}

      data: {"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}

      data: {"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"Both asked."}}

      data: {"type":"content_block_stop","index":2}

      data: {"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"toolu-2","name":"get_weather","input":{}}}

      data: {"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"{\\"city\\":\\"Rome\\"}"}}

      data: {"type":"content_block_stop","index":3}

      data: {"type":"message_stop"}

      """))
    XCTAssertEqual(texts, ["Both asked."])
    XCTAssertEqual(turn.calls, [
      .init(id: "toolu-0", name: "get_weather", arguments: #"{"city":"Paris"}"#),
      .init(id: "toolu-1", name: "get_time", arguments: #"{"zone":"CET"}"#),
      .init(id: "toolu-2", name: "get_weather", arguments: #"{"city":"Rome"}"#),
    ])
    assertEqualJSON(assembler.assistantContent, [
      ["type": "tool_use", "id": "toolu-0", "name": "get_weather", "input": ["city": "Paris"]],
      ["type": "tool_use", "id": "toolu-1", "name": "get_time", "input": ["zone": "CET"]],
      ["type": "text", "text": "Both asked."],
      ["type": "tool_use", "id": "toolu-2", "name": "get_weather", "input": ["city": "Rome"]],
    ])
  }

  func testErrorEventReportsTheProviderMessage() {
    var assembler = AnthropicToolStreamAssembler()
    XCTAssertThrowsError(try assembler.consume(ServerSentEvent(event: "error",
      data: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#))) {
      XCTAssertEqual($0 as? CloudProviderError, .providerMessage("Overloaded"))
    }
  }

  func testStreamWithoutMessageStopIsADroppedReply() throws {
    var assembler = AnthropicToolStreamAssembler()
    for event in try F32Fixture.events("anthropic", "text").dropLast() { _ = try assembler.consume(event) }
    XCTAssertThrowsError(try assembler.finish()) { XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly) }
  }
}

// MARK: - Gemini

final class GeminiToolStreamAssemblerTests: XCTestCase {
  private let signature = "CiQBSynthesizedThoughtSignatureForTests0000"

  func testTextOnly() throws {
    var assembler = GeminiToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("gemini", "text"))
    XCTAssertEqual(texts, ["Hello there,", " nice to meet you!"])
    XCTAssertEqual(turn, .init(text: "Hello there, nice to meet you!", calls: []))
    assertEqualJSON(assembler.modelContent, ["role": "model", "parts": [["text": "Hello there, nice to meet you!"]]])
  }

  func testOneCall() throws {
    var assembler = GeminiToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("gemini", "call"))
    XCTAssertEqual(texts, [])
    XCTAssertEqual(turn.calls, [.init(id: "gemini-call-0", name: "get_weather", arguments: #"{"city":"Paris"}"#)])
  }

  func testTextThenCall() throws {
    var assembler = GeminiToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events("gemini", "text-then-call"))
    XCTAssertEqual(texts, ["Let me check the weather in Paris."])
    XCTAssertEqual(turn, .init(text: "Let me check the weather in Paris.",
      calls: [.init(id: "gemini-call-1", name: "get_weather", arguments: #"{"city":"Paris"}"#)]))
  }

  func testForcedCall() throws {
    var assembler = GeminiToolStreamAssembler()
    XCTAssertEqual(try assemble(&assembler, F32Fixture.events("gemini", "forced")).turn.calls.map(\.name), ["get_weather"])
  }

  func testStreamCutMidCallRunsNothing() throws {
    var assembler = GeminiToolStreamAssembler()
    XCTAssertThrowsError(try assemble(&assembler, F32Fixture.events("gemini", "cut-mid-call"))) {
      XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly)
    }
  }

  func testStreamWithoutAFinishReasonIsADroppedReply() throws {
    var assembler = GeminiToolStreamAssembler()
    for event in try F32Fixture.events("gemini", "text").dropLast() { _ = try assembler.consume(event) }
    XCTAssertThrowsError(try assembler.finish()) { XCTAssertEqual($0 as? CloudProviderError, .streamEndedUnexpectedly) }
  }

  func testReplayMatchesWholeResponse() throws {
    var assembler = GeminiToolStreamAssembler()
    let turn = try assemble(&assembler, F32Fixture.events("gemini", "text-then-call")).turn
    let content: [String: Any] = ["role": "model", "parts": [
      ["text": "Let me check the weather in Paris."],
      ["functionCall": ["name": "get_weather", "args": ["city": "Paris"]], "thoughtSignature": signature],
    ]]
    let (wholeTurn, wholeContent) = try GeminiContentClient.toolTurn(["candidates": [["content": content, "finishReason": "STOP"]]])
    XCTAssertEqual(turn, wholeTurn)
    assertEqualJSON(assembler.modelContent, wholeContent)
  }

  func testThoughtSignatureOnAFinalEmptyPartIsKept() throws {
    var assembler = GeminiToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events(in: """
      data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Thinking","thought":true}]}}]}

      data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Hello"}]}}]}

      data: {"candidates":[{"content":{"role":"model","parts":[{"text":" there"}]}}]}

      data: {"candidates":[{"content":{"role":"model","parts":[{"text":"","thoughtSignature":"sig"}]},"finishReason":"STOP"}]}

      """))
    XCTAssertEqual(texts, ["Hello", " there"], "Thought parts are never shown")
    XCTAssertEqual(turn, .init(text: "Hello there", calls: []))
    assertEqualJSON(assembler.modelContent, ["role": "model", "parts": [
      ["text": "Thinking", "thought": true], ["text": "Hello there", "thoughtSignature": "sig"]]])
  }

  func testSeveralCallsStaySeparate() throws {
    var assembler = GeminiToolStreamAssembler()
    let (texts, turn) = try assemble(&assembler, F32Fixture.events(in: """
      data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Checking both."}]}}]}

      data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"get_weather","args":{"city":"Paris"}},"thoughtSignature":"sig"}]}}]}

      data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"get_time","args":{"zone":"CET"}}}]},"finishReason":"STOP"}]}

      """))
    XCTAssertEqual(texts, ["Checking both."])
    XCTAssertEqual(turn.calls, [
      .init(id: "gemini-call-1", name: "get_weather", arguments: #"{"city":"Paris"}"#),
      .init(id: "gemini-call-2", name: "get_time", arguments: #"{"zone":"CET"}"#),
    ])
    assertEqualJSON(assembler.modelContent, ["role": "model", "parts": [
      ["text": "Checking both."],
      ["functionCall": ["name": "get_weather", "args": ["city": "Paris"]], "thoughtSignature": "sig"],
      ["functionCall": ["name": "get_time", "args": ["zone": "CET"]]],
    ]])
  }

  func testOtherFinishReasonsAreEarlyEnds() throws {
    for (reason, end) in [("SAFETY", CloudToolLoop.EarlyEnd.Reason.refused), ("MAX_TOKENS", .length), ("OTHER", .other("OTHER"))] {
      var assembler = GeminiToolStreamAssembler()
      let turn = try assemble(&assembler, F32Fixture.events(in: """
        data: {"candidates":[{"content":{"role":"model","parts":[{"text":""}]},"finishReason":"\(reason)"}]}

        """)).turn
      XCTAssertEqual(turn, .init(text: "", calls: [], earlyEnd: .init(provider: .gemini, reason: end)))
    }
  }

  func testBlockedPromptFailsAsToday() {
    var assembler = GeminiToolStreamAssembler()
    XCTAssertThrowsError(try assembler.consume(ServerSentEvent(event: nil, data: #"{"promptFeedback":{"blockReason":"SAFETY"}}"#))) {
      XCTAssertEqual($0 as? CloudProviderError, .providerMessage("Gemini could not analyze this request."))
    }
  }
}

// MARK: - Transport

/// Answers every request with a status and body, or with a stream that never ends.
private final class StreamingTransport: CloudNetworkTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var terminated = false
  private var sent: [URLRequest] = []
  var requests: [URLRequest] { lock.withLock { sent } }
  let statusCode: Int
  let body: String
  let hangs: Bool
  var wasTerminated: Bool { lock.withLock { terminated } }

  init(statusCode: Int = 200, body: String = "", hangs: Bool = false) {
    self.statusCode = statusCode
    self.body = body
    self.hangs = hangs
  }

  func data(for request: URLRequest) async throws -> CloudDataResponse { throw CloudProviderError.invalidResponse }

  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    lock.withLock { sent.append(request) }
    return AsyncThrowingStream { continuation in
      continuation.onTermination = { @Sendable _ in self.lock.withLock { self.terminated = true } }
      continuation.yield(.response(statusCode: statusCode))
      continuation.yield(.data(Data(body.utf8)))
      if !hangs { continuation.finish() }
    }
  }
}

final class CloudToolStreamPostTests: XCTestCase {
  private let url = URL(string: "https://api.anthropic.com/v1/messages")!

  func testEventsArriveInOrder() async throws {
    let transport = StreamingTransport(body: try F32Fixture.text("anthropic", "text"))
    var names: [String?] = []
    for try await event in CloudToolLoop.streamPost(url, headers: [:], body: [:], provider: .anthropic, transport: transport) {
      names.append(event.event)
    }
    XCTAssertEqual(names.first, "message_start")
    XCTAssertEqual(names.last, "message_stop")
  }

  func testHTTPErrorsMapAsToday() async throws {
    let cases: [(Int, CloudProviderError)] = [
      (401, .authenticationFailed(.anthropic)), (429, .rateLimited(.anthropic)),
      (500, .requestFailed(statusCode: 500, message: "Overloaded")),
    ]
    for (status, expected) in cases {
      let transport = StreamingTransport(statusCode: status, body: #"{"error":{"message":"Overloaded"}}"#)
      do {
        for try await _ in CloudToolLoop.streamPost(url, headers: [:], body: [:], provider: .anthropic, transport: transport,
                                                    retryDelays: []) {}
        XCTFail("Expected HTTP \(status) to fail")
      } catch { XCTAssertEqual(error as? CloudProviderError, expected) }
    }
  }

  func testCancellationStopsTheByteStream() async throws {
    let transport = StreamingTransport(body: try F32Fixture.text("anthropic", "cut-mid-call"), hangs: true)
    let started = expectation(description: "first event")
    let events = CloudToolLoop.streamPost(url, headers: [:], body: [:], provider: .anthropic, transport: transport)
    let task = Task {
      var fulfilled = false
      for try await _ in events {
        if !fulfilled { started.fulfill(); fulfilled = true }
      }
    }
    await fulfillment(of: [started], timeout: 2)
    task.cancel()
    _ = await task.result
    for _ in 0..<100 where !transport.wasTerminated { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(transport.wasTerminated)
  }
}

/// How a reply ends, on each API with and without tools.
final class CloudReplyEndingTests: XCTestCase {
  private struct Credentials: CloudCredentialStore {
    func apiKey(for provider: CloudProviderID) throws -> String? { "fixture-key" }
    func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws {}
    func removeAPIKey(for provider: CloudProviderID) throws {}
  }

  private struct Outcome: Equatable {
    var text = ""
    var notice: String?
    var completed = false
    var error: CloudProviderError?
  }

  private static let partial = "Half an ans"

  private static func text(_ provider: CloudProviderID, _ text: String = partial) -> String {
    switch provider {
    case .openAI:
      """
      data: {"type":"response.output_text.delta","output_index":0,"delta":"\(text)"}

      data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","content":[{"type":"output_text","text":"\(text)"}]}}


      """
    case .gemini:
      """
      data: {"candidates":[{"content":{"role":"model","parts":[{"text":"\(text)"}]}}]}


      """
    default:
      """
      data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

      data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\(text)"}}

      data: {"type":"content_block_stop","index":0}


      """
    }
  }

  /// A call that looks whole, or whose arguments never came.
  private static func call(_ provider: CloudProviderID) -> String {
    switch provider {
    case .openAI:
      """
      data: {"type":"response.output_item.added","output_index":1,"item":{"type":"function_call","call_id":"c","name":"lookup","arguments":""}}


      """
    case .gemini:
      """
      data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"lookup","args":{}}}]}}]}


      """
    default:
      """
      data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"c","name":"lookup","input":{}}}

      data: {"type":"content_block_stop","index":1}


      """
    }
  }

  private static func end(_ provider: CloudProviderID, _ reason: String) -> String {
    switch provider {
    case .openAI:
      reason == "completed" ? "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\n\n"
        : "data: {\"type\":\"response.incomplete\",\"response\":{\"incomplete_details\":{\"reason\":\"\(reason)\"}}}\n\n"
    case .gemini: "data: {\"candidates\":[{\"finishReason\":\"\(reason)\"}]}\n\n"
    default:
      "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"\(reason)\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n"
    }
  }

  private func client(_ provider: CloudProviderID, _ transport: StreamingTransport) -> any ToolCallingChatProvider & ChatProvider {
    switch provider {
    case .openAI: OpenAIResponsesClient(credentialStore: Credentials(), transport: transport)
    case .gemini: GeminiContentClient(credentialStore: Credentials(), transport: transport)
    default: AnthropicMessagesClient(credentialStore: Credentials(), transport: transport)
    }
  }

  private func request(_ provider: CloudProviderID) -> ChatRequest {
    ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "Question")],
      route: Route(mode: .cloud, providerID: provider.rawValue, modelID: CloudModelCapabilities.reviewedModelIDs(for: provider)[0],
                   usesNetwork: true))
  }

  private func run(_ provider: CloudProviderID, _ body: String, toolbox: RecordingToolbox?) async -> Outcome {
    let transport = StreamingTransport(body: body)
    let client = client(provider, transport), request = request(provider)
    var outcome = Outcome()
    do {
      for try await event in toolbox.map({ client.stream(request, toolbox: $0) }) ?? client.stream(request) {
        switch event {
        case .token(let text): outcome.text += text
        case .activity(.cutOff(let text)): outcome.notice = text
        case .completed: outcome.completed = true
        default: break
        }
      }
    } catch { outcome.error = error as? CloudProviderError }
    for request in transport.requests {
      let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
      let limit = body?["max_output_tokens"] ?? body?["max_tokens"] ?? (body?["generationConfig"] as? [String: Any])?["maxOutputTokens"]
      XCTAssertEqual(limit as? Int, 32_000, "\(provider), \(toolbox == nil ? "plain" : "tools")")
    }
    XCTAssertFalse(transport.requests.isEmpty)
    return outcome
  }

  /// Requests nobody watches, such as a chat's summary, fail instead of passing half an answer on.
  func testACutOffReplyFailsARequestNobodyWatches() async throws {
    let reasons: [(CloudProviderID, String)] = [(.openAI, "max_output_tokens"), (.anthropic, "max_tokens"), (.gemini, "RECITATION")]
    for (provider, reason) in reasons {
      let body = Self.text(provider) + Self.end(provider, reason)
      do {
        for try await _ in client(provider, StreamingTransport(body: body)).textStream(request(provider)) {}
        XCTFail("\(provider): half a summary was accepted")
      } catch { XCTAssertNotNil(error as? CloudProviderError, "\(provider)") }
      var shown = ""
      for try await text in client(provider, StreamingTransport(body: body)).textStream(request(provider), onActivity: { _ in }) { shown += text }
      XCTAssertEqual(shown, Self.partial, "\(provider)")
    }
  }

  func testACutOffLineFollowsTheLineAlreadyThere() {
    var activity = AssistantActivity(id: UUID())
    activity.apply(.cutOff("Cut off."))
    XCTAssertEqual(activity.notice, "Cut off.")
    activity.apply(.notice("Answered in the cloud."))
    activity.apply(.phase(.completed))
    activity.apply(.cutOff("Cut off."))
    XCTAssertEqual(activity.notice, "Answered in the cloud. Cut off.")
  }

  func testEveryEndingOnEveryAPIWithAndWithoutTools() async {
    let limit = "This reply reached its length limit."
    let reasons: [(provider: CloudProviderID, whole: String, length: String, refused: String)] = [
      (.openAI, "completed", "max_output_tokens", "content_filter"), (.anthropic, "end_turn", "max_tokens", "refusal"),
      (.gemini, "STOP", "MAX_TOKENS", "SAFETY"),
    ]
    for (provider, whole, length, refused) in reasons {
      let name = provider.displayName, partial = Self.partial
      let cases: [(label: String, body: String, outcome: Outcome)] = [
        ("whole", Self.text(provider) + Self.end(provider, whole), Outcome(text: partial, completed: true)),
        ("length", Self.text(provider) + Self.end(provider, length), Outcome(text: partial, notice: limit, completed: true)),
        ("refused", Self.text(provider) + Self.end(provider, refused),
         Outcome(text: partial, notice: "\(name) stopped this reply.", completed: true)),
        ("unknown", Self.text(provider) + Self.end(provider, "novel"),
         Outcome(text: partial, notice: "\(name) stopped this reply.", completed: true)),
        ("length, no text", Self.end(provider, length), Outcome(error: .providerMessage("\(name) reached its reply limit before answering."))),
        ("refused, no text", Self.end(provider, refused), Outcome(error: .providerMessage("\(name) declined to answer this."))),
        ("dropped", Self.text(provider), Outcome(text: partial, error: .streamEndedUnexpectedly)),
        ("dropped in a line", Self.text(provider) + "data: {\"type\":\"mess", Outcome(text: partial, error: .streamEndedUnexpectedly)),
        ("error", Self.text(provider) + "data: {\"type\":\"error\",\"error\":{\"message\":\"Overloaded\"}}\n\n",
         Outcome(text: partial, error: .providerMessage("Overloaded"))),
        ("cut-off call", Self.text(provider) + Self.call(provider) + Self.end(provider, length),
         Outcome(text: partial, notice: limit, completed: true)),
      ] + (provider != .anthropic ? [] : [
        // The usual one: half-written arguments.
        ("cut-off arguments", Self.text(provider) + """
          data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"c","name":"lookup","input":{}}}

          data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"query\\":\\"x"}}

          data: {"type":"content_block_stop","index":1}


          """ + Self.end(provider, length), Outcome(text: partial, notice: limit, completed: true)),
      ])
      for (label, body, expected) in cases {
        let toolbox = RecordingToolbox()
        let withTools = await run(provider, body, toolbox: toolbox)
        XCTAssertEqual(withTools, expected, "\(name), tools, \(label)")
        XCTAssertTrue(toolbox.calls.isEmpty, "\(name), \(label): a call that may be cut off never runs")
        let plain = await run(provider, body, toolbox: nil)
        XCTAssertEqual(plain, expected, "\(name), \(label)")
      }
    }
  }

  func testOpenAIRefusalTextAndTopLevelErrorAreShown() async {
    let refusal = """
      data: {"type":"response.refusal.delta","output_index":0,"delta":"I can't help with that."}

      data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","content":[{"type":"refusal","refusal":"I can't help with that."}]}}


      """ + Self.end(.openAI, "completed")
    let error = "data: {\"type\":\"error\",\"code\":\"server_error\",\"message\":\"Try later\"}\n\n"
    for toolbox in [RecordingToolbox(), nil] {
      let refused = await run(.openAI, refusal, toolbox: toolbox)
      XCTAssertEqual(refused, Outcome(text: "I can't help with that.", completed: true))
      let failed = await run(.openAI, error, toolbox: toolbox)
      XCTAssertEqual(failed, Outcome(error: .providerMessage("Try later")))
    }
  }

  func testAnEarlyEndAfterToolsKeepsWhatTheReplySaid() async throws {
    var steps = [CloudToolLoop.Turn(text: "Checking.", calls: [.init(id: "1", name: "lookup", arguments: #"{"query":"x"}"#)]),
                 .init(text: "", calls: [], earlyEnd: .init(provider: .anthropic, reason: .length))]
    var events: [ChatEvent] = []
    try await CloudToolLoop.run(toolbox: RecordingToolbox(), emit: { events.append($0) }, step: { steps.removeFirst() }, deliver: { _ in })
    XCTAssertEqual(events.first, .token("Checking."))
    XCTAssertEqual(events.suffix(2), [.activity(.cutOff("This reply reached its length limit.")), .completed])
  }

  func testReplyLimits() {
    func limit(_ provider: CloudProviderID, _ model: String) -> Int { ModelContextPolicy.replyLimit(provider: provider, modelID: model) }
    for id in CloudModelCapabilities.reviewedModelIDs(for: .anthropic) { XCTAssertEqual(limit(.anthropic, id), 32_000, id) }
    XCTAssertEqual(limit(.gemini, "gemini-3.6-flash"), 32_000)
    XCTAssertEqual(limit(.openAI, "gpt-5.6-luna"), 32_000)
    XCTAssertEqual(limit(.openAI, "gpt-4o-mini"), 16_384, "Its own maximum")
    XCTAssertEqual(limit(.openAI, "gpt-unknown"), 4_096)
    // The chat's room is decided as before.
    XCTAssertEqual(ModelContextPolicy.cloud(provider: .anthropic, modelID: "claude-sonnet-4-6").outputTokens, 4_096)
    XCTAssertFalse(CloudProviderError.streamEndedUnexpectedly.localizedDescription.lowercased().contains("cloud"), "On-device replies say it too")
  }
}

/// Errors, and which of them are tried again.
final class CloudRetryTests: XCTestCase {
  private enum Attempt {
    case http(Int, body: String = "{}", retryAfter: TimeInterval? = nil, shouldRetry: Bool? = nil)
    case fails(URLError.Code, after: String = "")
  }

  private final class Attempts: CloudNetworkTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var left: [Attempt]
    private var sent: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { sent } }
    init(_ attempts: [Attempt]) { left = attempts }
    func data(for request: URLRequest) async throws -> CloudDataResponse { throw CloudProviderError.invalidResponse }
    func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
      let attempt = lock.withLock { sent.append(request); return left.removeFirst() }
      return AsyncThrowingStream { continuation in
        switch attempt {
        case .http(let status, let body, let retryAfter, let shouldRetry):
          continuation.yield(.response(statusCode: status, retryAfter: retryAfter, shouldRetry: shouldRetry))
          continuation.yield(.data(Data(body.utf8)))
          continuation.finish()
        case .fails(let code, let body):
          continuation.yield(.response(statusCode: 200))
          continuation.yield(.data(Data(body.utf8)))
          continuation.finish(throwing: URLError(code))
        }
      }
    }
  }

  private static let event = "data: {}\n\n"

  private func run(_ attempts: [Attempt], delays: [Duration] = [.milliseconds(1), .milliseconds(1)]) async
    -> (events: Int, requests: Int, error: CloudProviderError?) {
    let transport = Attempts(attempts)
    var events = 0
    do {
      for try await _ in CloudToolLoop.streamPost(URL(string: "https://api.anthropic.com/v1/messages")!, headers: [:], body: ["b": 1, "a": 2],
        provider: .anthropic, transport: transport, retryDelays: delays) { events += 1 }
      XCTAssertTrue(transport.requests.allSatisfy { $0.timeoutInterval == 300 && $0.httpBody == Data(#"{"a":2,"b":1}"#.utf8) })
      return (events, transport.requests.count, nil)
    } catch { return (events, transport.requests.count, error as? CloudProviderError) }
  }

  func testABriefFailureIsTriedAgain() async {
    for failure in [Attempt.http(408), .http(429), .http(500), .http(529), .http(503, retryAfter: 0.01), .http(409, shouldRetry: true),
                    .fails(.networkConnectionLost)] {
      let result = await run([failure, .http(200, body: Self.event)])
      XCTAssertEqual(result.events, 1, "\(failure)")
      XCTAssertEqual(result.requests, 2, "\(failure)")
      XCTAssertNil(result.error, "\(failure)")
    }
    let offlineLater = await run([.http(529), .fails(.notConnectedToInternet)])
    XCTAssertEqual(offlineLater.error, .connectionLost, "The first try reached the provider")
    let twice = await run([.http(529), .http(529), .http(200, body: Self.event)])
    XCTAssertEqual(twice.requests, 3)
    let thrice = await run([.http(529), .http(529), .http(529), .http(200)])
    XCTAssertEqual(thrice.requests, 3, "Two more tries at most")
    XCTAssertEqual(thrice.error, .requestFailed(statusCode: 529, message: nil))
  }

  func testOtherFailuresAreNotTriedAgain() async {
    let credit = #"{"error":{"type":"rate_limit_error","message":"m","details":{"error_code":"enforced_spend_limit_reached"}}}"#
    let cases: [(Attempt, CloudProviderError)] = [
      (.http(400), .requestFailed(statusCode: 400, message: nil)), (.http(401), .authenticationFailed(.anthropic)),
      (.http(429, body: credit), .outOfCredit(.anthropic)), (.http(429, retryAfter: 60), .rateLimited(.anthropic)),
      (.http(500, shouldRetry: false), .requestFailed(statusCode: 500, message: nil)),
      // The provider had answered, so losing the network then doesn't prove the message stayed.
      (.fails(.timedOut), .timedOut), (.fails(.notConnectedToInternet), .connectionLost),
      // A reply that has begun is never started again.
      (.fails(.networkConnectionLost, after: Self.event), .connectionLost),
    ]
    for (failure, expected) in cases {
      let result = await run([failure, .http(200, body: Self.event)])
      XCTAssertEqual(result.requests, 1, "\(failure)")
      XCTAssertEqual(result.error, expected, "\(failure)")
    }
  }

  func testStoppingDuringTheWaitEndsAtOnce() async {
    let transport = Attempts([.http(529), .http(200)])
    let started = ContinuousClock.now
    let task = Task {
      for try await _ in CloudToolLoop.streamPost(URL(string: "https://api.anthropic.com/v1/messages")!, headers: [:], body: [:],
        provider: .anthropic, transport: transport, retryDelays: [.seconds(60)]) {}
    }
    while transport.requests.isEmpty { await Task.yield() }
    task.cancel()
    _ = await task.result
    XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
    XCTAssertEqual(transport.requests.count, 1)
  }

  /// Unloading a local model used to invalidate its session, and a request about to start then quit the app.
  func testAClosedTransportRefusesARequestInsteadOfCrashing() async {
    let transport = URLSessionCloudTransport(session: URLSession(configuration: .ephemeral), ownsSession: true)
    transport.close()
    let request = URLRequest(url: URL(string: "http://127.0.0.1:9/")!)
    do {
      _ = try await transport.data(for: request)
      XCTFail("Expected a cancellation")
    } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    do {
      for try await _ in transport.stream(for: request) {}
      XCTFail("Expected a cancellation")
    } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
  }

  /// A request already waiting ends at once, and so does one that starts just as the transport closes.
  func testClosingEndsEveryRequestHoweverRecent() async throws {
    let request = URLRequest(url: URL(string: "http://127.0.0.1:9/")!)
    for streams in [false, true] {
      for attempt in 0..<300 {
        let transport = URLSessionCloudTransport(session: Self.silentSession(), ownsSession: true)
        let running = Task {
          if streams { for try await _ in transport.stream(for: request) {} } else { _ = try await transport.data(for: request) }
        }
        // 0 to 0.4 ms in, around the moment the request starts; every hundredth is well under way.
        if attempt % 100 == 99 { try await Task.sleep(for: .milliseconds(100)) } else { usleep(UInt32(attempt * 4 % 400)) }
        let closed = ContinuousClock.now
        transport.close()
        do {
          try await running.value
          XCTFail("Expected a cancellation")
        } catch {
          XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled, "\(error)")
        }
        XCTAssertLessThan(ContinuousClock.now - closed, .seconds(5), "Not left to time out")
      }
    }
  }

  func testATransportThatOwnsItsSessionEndsItWhenItGoes() async throws {
    let ended = expectation(description: "The session ended")
    var transport: URLSessionCloudTransport? = URLSessionCloudTransport(session: Self.silentSession(delegate: SessionEnd(ended)),
                                                                        ownsSession: true)
    transport?.close()
    transport = nil
    await fulfillment(of: [ended], timeout: 5)
  }

  /// A server that takes a request and never answers.
  private static func silentSession(delegate: URLSessionDelegate? = nil) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SilentURLProtocol.self]
    configuration.timeoutIntervalForRequest = 20
    return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
  }

  private final class SilentURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
  }

  private final class SessionEnd: NSObject, URLSessionDelegate {
    let ended: XCTestExpectation
    init(_ ended: XCTestExpectation) { self.ended = ended }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) { ended.fulfill() }
  }

  func testAnErrorsOwnCodeComesBeforeItsStatus() {
    let cases: [(CloudProviderID, Int, String, CloudProviderError)] = [
      (.openAI, 429, #"{"error":{"message":"m","type":"insufficient_quota","code":"insufficient_quota"}}"#, .outOfCredit(.openAI)),
      (.openAI, 429, #"{"error":{"message":"m","code":"project_spend_limit_exceeded"}}"#, .outOfCredit(.openAI)),
      (.openAI, 429, #"{"error":{"message":"m","code":"rate_limit_exceeded"}}"#, .rateLimited(.openAI)),
      (.anthropic, 402, #"{"error":{"type":"billing_error","message":"m"}}"#, .outOfCredit(.anthropic)),
      (.anthropic, 402, "", .outOfCredit(.anthropic)),
      (.anthropic, 429, #"{"error":{"type":"rate_limit_error","message":"m"}}"#, .rateLimited(.anthropic)),
      (.anthropic, 401, #"{"error":{"type":"authentication_error","message":"m"}}"#, .authenticationFailed(.anthropic)),
      (.gemini, 400, #"{"error":{"code":400,"message":"m","details":[{"reason":"API_KEY_INVALID"}]}}"#, .authenticationFailed(.gemini)),
      (.gemini, 400, #"{"error":{"code":400,"message":"Bad field"}}"#, .requestFailed(statusCode: 400, message: "Bad field")),
      (.openAI, 403, #"{"error":{"message":"Country not supported","code":"unsupported_country_region_territory"}}"#,
       .requestFailed(statusCode: 403, message: "Country not supported")),
      (.openAI, 403, "<html>", .authenticationFailed(.openAI)),
    ]
    for (provider, status, body, expected) in cases {
      XCTAssertEqual(cloudHTTPError(provider: provider, statusCode: status, data: Data(body.utf8)), expected, "\(status) \(body)")
    }
    XCTAssertEqual(CloudProviderError.requestFailed(statusCode: 403, message: "Country not supported").localizedDescription,
                   "Country not supported")
    XCTAssertEqual(normalizedCloudError(URLError(.timedOut)) as? CloudProviderError, .timedOut)
    XCTAssertEqual(normalizedCloudError(URLError(.networkConnectionLost)) as? CloudProviderError, .connectionLost)
  }
}
