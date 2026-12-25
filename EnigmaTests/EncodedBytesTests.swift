import XCTest
@testable import Enigma

/// The exact JSON models and command-line tools are sent. Its key order and slashes decide the prompt
/// cache and the token counts, and each place has its own formatting.
final class EncodedBytesTests: XCTestCase {
  private var root: URL!
  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appending(path: "EncodedBytesTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

  func testChatTranscript() throws {
    let messages = [ChatMessage(role: .user, content: "a/b"), ChatMessage(role: .assistant, content: "c")]
    XCTAssertEqual(String(decoding: try CloudContext.encodedMessages(messages), as: UTF8.self),
                   #"[{"content":"a\/b","role":"user"},{"content":"c","role":"assistant"}]"#)
  }

  func testSummarysLatestMessages() {
    let summary = ChatSummary(text: "Notes.", throughMessageID: UUID(), createdAt: .now, recentMessages: ["a/b", "c"])
    XCTAssertTrue(ChatCompactor.rendered(summary).hasSuffix(#"["a/b","c"]"#))
  }

  func testSearchExcerpts() throws {
    let result = WebSearchResult(source: WebSearchSource(title: "T", url: URL(string: "https://example.com/a")!),
                                 snippets: ["x/y"], site: "Example", kind: .article)
    XCTAssertEqual(try WebSearchExcerpts.json([result], timeZone: .gmt),
      #"[{"id":1,"kind":"article","site":"Example","text":"x/y","title":"T","url":"https://example.com/a"}]"#)
  }

  func testSearchExcerptsGiveTheReadersOwnDay() throws {
    var result = WebSearchResult(source: WebSearchSource(title: "T", url: URL(string: "https://example.com/a")!), snippets: ["x"])
    result.published = Date(timeIntervalSince1970: 1_793_143_800)  // 2026-10-27 23:30 UTC
    XCTAssertTrue(try WebSearchExcerpts.json([result], timeZone: .gmt).contains(#""published":"2026-10-27""#))
    XCTAssertTrue(try WebSearchExcerpts.json([result], timeZone: TimeZone(secondsFromGMT: 3_600)!).contains(#""published":"2026-10-28""#))
  }

  func testPlacesAndWeather() {
    XCTAssertEqual(PlacesAndWeatherTools.json(["e": "1/2", "d": "", "c": "", "b": "", "a": ""]),
                   #"{"a":"","b":"","c":"","d":"","e":"1/2"}"#)
  }

  func testMessagesToolResult() async throws {
    let database = MessagesDatabase(url: try MessagesFixture(directory: root).url)
    let date = AppleMessageDate.nanoseconds(MessagesFixture.start.addingTimeInterval(600))
    MessagesFixture.execute("""
      INSERT INTO message (ROWID, guid, text, handle_id, date, is_from_me) VALUES (30, 'g30', 'See https://example.com/a', 1, \(date), 0);
      INSERT INTO chat_message_join VALUES (1, 30, \(date));
      """, at: database.url)
    let tools = MessagesTools(database: database, contacts: FixtureContacts(), confirmSend: { _ in false }, gate: AllowingMessagesGate())
    let result = await tools.execute(name: "get_messages", arguments: .object(["chat_id": .string(MessagesFixture.aliceChat)]))
    XCTAssertTrue(result.success, result.text)
    try assertFormatted(result.text, [.sortedKeys, .withoutEscapingSlashes])
  }

  func testLocalToolResultAndToolCount() throws {
    let result = AgentToolResult(text: #"{"d":"1/2","c":"","b":"","a":""}"#, success: true)
    XCTAssertEqual(try LocalToolAgent.resultMessage(result, callID: "c").content,
                   #"{"result":{"a":"","b":"","c":"","d":"1\/2"},"success":true}"#)
    func overhead(_ description: String) -> Int {
      LocalToolAgent.budget([], model: LocalModel(id: "m", displayName: "M", fileURL: root), system: "",
        tools: [AgentToolDefinition(name: "t", description: description, properties: [:], required: [])]).overheadTokens
    }
    XCTAssertEqual(overhead("////////////") - overhead("xxxxxxxxxxxx"), 4, "12 escapes, 3 bytes a token")
  }

  func testLineWrittenToClaudeCode() async throws {
    let process = try ClaudeCodeProcess(executableURL: URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", "IFS= read -r line; /usr/bin/printf '%s' \"$line\""], environment: [:], currentDirectory: root,
      input: nil, interactive: true)
    try await process.send(.object(["text": .string("a/b")]))
    var written = Data()
    for await chunk in process.output { written += chunk }
    try await process.waitForExit()
    XCTAssertEqual(String(decoding: written, as: UTF8.self), #"{"text":"a/b"}"#)
  }
}

extension XCTestCase {
  /// `text` is JSON exactly as an encoder with `formatting` writes it, and has a slash to show how.
  func assertFormatted(_ text: String, _ formatting: JSONEncoder.OutputFormatting,
                       file: StaticString = #filePath, line: UInt = #line) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = formatting
    let value = try JSONDecoder().decode(CodexValue.self, from: Data(text.utf8))
    XCTAssertEqual(text, String(decoding: try encoder.encode(value), as: UTF8.self), file: file, line: line)
    XCTAssertTrue(text.contains("/"), "Nothing to show whether slashes are escaped", file: file, line: line)
  }
}
