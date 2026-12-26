import Foundation
import XCTest
@testable import Enigma

final class ClaudeCodeSubscriptionTests: XCTestCase {
  func testRuntimeUsesSubscriptionLoginAndDisablesCustomizationsAndTools() {
    let runtime = ClaudeCodeRuntime(directory: URL(fileURLWithPath: "/tmp/enigma-claude-code"))
    XCTAssertEqual(runtime.environment["USER"], NSUserName())
    XCTAssertNotNil(runtime.environment["HOME"])
    XCTAssertEqual(runtime.environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"], "1")
    for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN",
                "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"] {
      XCTAssertNil(runtime.environment[key], key)
    }
    let arguments = ClaudeCodeRuntime.chatArguments(model: "opus", effort: .automatic)
    for flag in ["-p", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                 "--include-partial-messages", "--verbose"] {
      XCTAssertTrue(arguments.contains(flag), flag)
    }
    XCTAssertEqual(value(after: "--tools", in: arguments), "")
    XCTAssertEqual(value(after: "--output-format", in: arguments), "stream-json")
    XCTAssertEqual(value(after: "--model", in: arguments), "opus")
    XCTAssertEqual(value(after: "--system-prompt", in: arguments), ClaudeCodeRuntime.systemPrompt)
    XCTAssertFalse(arguments.contains("--effort"))
    XCTAssertEqual(value(after: "--effort", in: ClaudeCodeRuntime.chatArguments(model: "opus", effort: .xhigh)), "xhigh")
    XCTAssertFalse(arguments.contains("--dangerously-skip-permissions"))
  }

  func testThinkRaisesEffortWithoutLoweringAHigherChoice() {
    XCTAssertEqual(ClaudeCodeEffort.automatic.forExtendedThinking, .high)
    XCTAssertEqual(ClaudeCodeEffort.low.forExtendedThinking, .high)
    XCTAssertEqual(ClaudeCodeEffort.max.forExtendedThinking, .max)
  }

  func testParserStreamsTextDeltasAcrossChunkBoundariesAndIgnoresThinking() throws {
    var parser = ClaudeCodeStreamParser()
    let lines = [
      #"{"type":"system","subtype":"init","model":"claude"}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"secret"}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hello 👋"}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":" there"}}}"#,
      #"{"type":"result","subtype":"success","is_error":false,"result":"Hello 👋 there"}"#,
    ].joined(separator: "\n") + "\n"
    let data = Data(lines.utf8)
    let split = data.count / 2
    var events = try parser.consume(data.prefix(split))
    events += try parser.consume(data.suffix(from: split))
    XCTAssertEqual(events, [.token("Hello 👋"), .token(" there"), .completed(result: "Hello 👋 there")])
  }

  func testParserReportsErrorResultsAndRejectsInvalidJSON() throws {
    var parser = ClaudeCodeStreamParser()
    XCTAssertEqual(
      try parser.consume(Data(#"{"type":"result","subtype":"success","is_error":true,"result":"Usage limit reached"}"#.utf8 + [0x0a])),
      [.failed("Usage limit reached")]
    )
    var invalid = ClaudeCodeStreamParser()
    XCTAssertThrowsError(try invalid.consume(Data("not json\n".utf8))) {
      XCTAssertEqual($0 as? ClaudeCodeError, .invalidResponse)
    }
  }

  func testAccountReadsSubscriptionStatus() async throws {
    let root = try scratchFolder()
    let signedIn = try client(root: root, script: """
      #!/bin/sh
      [ "$1" = "auth" ] && [ "$2" = "status" ] || exit 9
      /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"max"}'
      """)
    let account = try await signedIn.account()
    XCTAssertEqual(account, ClaudeCodeAccount(email: "person@example.com", plan: "max"))
    let models = try await signedIn.models()
    XCTAssertEqual(models.map(\.id), ["sonnet", "opus", "fable", "haiku"])

    let signedOut = try client(root: root, name: "signed-out", script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      exit 1
      """)
    let missingAccount = try await signedOut.account()
    XCTAssertNil(missingAccount)
    await assertThrows(ClaudeCodeError.notSignedIn) { _ = try await signedOut.models() }

    let console = try client(root: root, name: "console", script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"console"}'
      """)
    await assertThrows(ClaudeCodeError.notSubscription) { _ = try await console.account() }
  }

  func testMissingClaudeCodeReturnsActionableErrorWithoutLaunching() async {
    let client = ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: FileManager.default.temporaryDirectory, executable: { nil }))
    XCTAssertFalse(client.isInstalled)
    await assertThrows(ClaudeCodeError.notInstalled) { _ = try await client.account() }
    await assertThrows(ClaudeCodeError.notInstalled) { _ = try await self.events(client.stream(self.request())) }
  }

  func testStreamSendsConversationOnStandardInputAndStreamsTokens() async throws {
    let root = try scratchFolder()
    let client = try client(root: root, effort: .low, script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' "$@" > '\(root.path)/arguments'
      /bin/cat > '\(root.path)/input'
      /usr/bin/printf '%s\\n' '{"type":"system","subtype":"init"}'
      /usr/bin/printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}'
      /usr/bin/printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":" there"}}}'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Hi there"}'
      """)
    let received = try await events(client.stream(request(modelID: "opus", latest: "/think Latest question")))
    XCTAssertEqual(received, [.token("Hi"), .token(" there"), .completed])
    let arguments = try String(contentsOf: root.appending(path: "arguments"), encoding: .utf8)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    XCTAssertEqual(value(after: "--model", in: arguments), "opus")
    XCTAssertEqual(value(after: "--effort", in: arguments), "high")
    let input = try String(contentsOf: root.appending(path: "input"), encoding: .utf8)
    XCTAssertTrue(input.hasPrefix("Continue this conversation:"))
    XCTAssertTrue(input.contains("Previous answer"))
    XCTAssertTrue(input.contains("Latest question"))
  }

  func testScreenshotIsSentAsOneStreamJSONUserMessage() async throws {
    let root = try scratchFolder()
    let client = try client(root: root, script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' "$@" > '\(root.path)/arguments'
      /bin/cat > '\(root.path)/input'
      /usr/bin/printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"A chart"}}}'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"A chart"}'
      """)
    let image = PreparedScreenImage(data: Data([0xFF, 0xD8, 0xFF]), mimeType: "image/jpeg", pixelWidth: 2, pixelHeight: 2)
    var send = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "What is in this picture?")],
      route: Route(mode: .cloud, providerID: CloudProviderID.claudeCode.rawValue, modelID: "opus", usesNetwork: true),
      image: image)
    send.allowsCloudImages = false
    await assertThrowsScreenError(.cloudUploadNotAllowed) { _ = try await self.events(client.stream(send)) }
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "input").path), "Nothing ran")

    send.allowsCloudImages = true
    let received = try await events(client.stream(send))
    XCTAssertEqual(received, [.token("A chart"), .completed])
    let arguments = try String(contentsOf: root.appending(path: "arguments"), encoding: .utf8)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    XCTAssertEqual(Array(arguments.prefix(3)), ["-p", "--input-format", "stream-json"])
    XCTAssertEqual(value(after: "--output-format", in: arguments), "stream-json")
    XCTAssertEqual(value(after: "--tools", in: arguments), "")
    XCTAssertEqual(value(after: "--model", in: arguments), "opus")
    let input = try String(contentsOf: root.appending(path: "input"), encoding: .utf8)
    XCTAssertEqual(input, #"{"message":{"content":[{"source":{"data":"/9j/","media_type":"image/jpeg","type":"base64"},"type":"image"},{"text":"What is in this picture?","type":"text"}],"role":"user"},"parent_tool_use_id":null,"session_id":"","type":"user"}"# + "\n")
    XCTAssertEqual(try ClaudeCodeSubscriptionClient.standardInput(prompt: "Hi", image: nil), Data("Hi".utf8),
                   "Text-only requests keep plain text")
    XCTAssertFalse(ClaudeCodeRuntime.chatArguments(model: "opus", effort: .automatic).contains("--input-format"))
    XCTAssertFalse(ClaudeCodeRuntime.systemPrompt.contains("text-only"))
  }

  func testALargeScreenshotSurvivesACLIThatExitsWithoutReadingIt() async throws {
    let root = try scratchFolder()
    let client = try client(root: root, script: """
      #!/bin/sh
      echo 'error: unknown option' >&2
      exit 2
      """)
    await assertThrows(.exited(2, "error: unknown option")) {
      _ = try await self.events(client.stream(self.largeScreenshotRequest()))
    }
  }

  func testToolModeWriteToAnExitedCLIReportsItsExit() async throws {
    let root = try scratchFolder()
    let process = try ClaudeCodeProcess(executableURL: URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", "echo 'bad flag' >&2; exit 3"], environment: [:], currentDirectory: root,
      input: nil, interactive: true)
    for await _ in process.output {}
    try await process.waitForExit()
    await assertThrows(.exited(3, "bad flag")) { try await process.send(.object(["type": .string("user")])) }
  }

  /// The program chosen as Claude Code may never answer, such as an app that just opens.
  func testAHungSignInCheckTimesOutAndCanBeCancelled() async throws {
    let root = try scratchFolder()
    let script = """
      #!/bin/sh
      trap '' TERM
      /bin/sleep 8
      """
    let slow = try client(root: root, name: "slow", statusTimeout: .milliseconds(200), script: script)
    let start = ContinuousClock.now
    await assertThrows(.timedOut) { _ = try await slow.account() }
    XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))

    let patient = try client(root: root, name: "patient", script: script)
    let check = Task { try await patient.account() }
    try await Task.sleep(for: .milliseconds(200))
    let cancelled = ContinuousClock.now
    check.cancel()
    let result = await check.result
    XCTAssertThrowsError(try result.get())
    XCTAssertLessThan(ContinuousClock.now - cancelled, .seconds(3))
  }

  func testStopEndsAWriteTheCLIIsNotReading() async throws {
    let root = try scratchFolder()
    let process = try ClaudeCodeProcess(executableURL: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"],
      environment: [:], currentDirectory: root, input: nil, interactive: true)
    let write = Task { try await process.send(.object(["text": .string(String(repeating: "a", count: 1_000_000))])) }
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertTrue(process.isRunning)
    let start = ContinuousClock.now
    write.cancel()
    let result = await write.result
    XCTAssertThrowsError(try result.get())
    XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))
    let deadline = start.advanced(by: .seconds(4))
    while process.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertFalse(process.isRunning)
  }

  /// "Reconnecting…" ends as the next response starts, though the model may think for a while first.
  func testReconnectingEndsBeforeTheModelsNextThinking() async throws {
    let lines = [
      #"{"type":"system","subtype":"init","tools":[]}"#,
      #"{"type":"system","subtype":"api_retry","attempt":1}"#,
      #"{"type":"stream_event","event":{"type":"message_start","message":{"role":"assistant"}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Hm"}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Fine."}}}"#,
      #"{"type":"result","subtype":"success","is_error":false,"result":"Fine."}"#,
    ]
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      exec /bin/sleep 10
      """)
    let expected: [ChatEvent] = [.activity(.phase(.reconnecting)), .activity(.phase(.thinking)), .token("Fine."), .completed]
    let plain = try await events(client.stream(request()))
    XCTAssertEqual(plain, expected)
    let tools = try await events(client.stream(request(), toolbox: SampleToolbox()))
    XCTAssertEqual(tools, expected)
  }

  /// Claude's own search is a break too: what comes after it is a new paragraph.
  func testTextAroundClaudesOwnSearchIsSeparateParagraphs() async throws {
    let lines = [
      #"{"type":"system","subtype":"init","tools":["WebSearch","mcp__enigma__lookup"]}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"See https://a.example/page"}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu-1","name":"WebSearch","input":{}}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"More follows."}}}"#,
      #"{"type":"result","subtype":"success","is_error":false,"result":"More follows."}"#,
    ]
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      exec /bin/sleep 10
      """)
    let received = try await events(client.stream(searchRequest(), toolbox: RecordingToolbox()))
    let reply = received.compactMap { if case .token(let text) = $0 { text } else { nil } }.joined()
    XCTAssertEqual(reply, "See https://a.example/page\n\nMore follows.")
  }

  func testAChildThatIgnoresTerminationIsKilled() async throws {
    let root = try scratchFolder()
    let ready = root.appending(path: "ready")
    let process = HelperProcess()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "trap '' TERM; echo $$ > '\(ready.path)'; i=0; while [ $i -lt 100 ]; do /bin/sleep 0.1; i=$((i + 1)); done"]
    try process.run()
    _ = try await waitForPID(at: ready)
    process.terminateThenKill(after: .milliseconds(300))
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while process.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertFalse(process.isRunning)
  }

  func testTextAroundAToolCallIsSeparateParagraphsAndARetryShows() async throws {
    let root = try scratchFolder()
    func text(_ value: String) -> String {
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(value)"}}}"#
    }
    let lines = [
      text("Let me "), text("check."),
      #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t1","name":"mcp__enigma__lookup","input":{}}}}"#,
      #"{"type":"system","subtype":"api_retry","attempt":1}"#,
      text("The weather"), text(" is fine."),
      #"{"type":"result","subtype":"success","is_error":false,"result":"The weather is fine."}"#,
    ]
    let output = root.appending(path: "output.jsonl")
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: output)
    let client = try client(root: root, script: """
      #!/bin/sh
      /bin/cat '\(output.path)'
      exec /bin/sleep 10
      """)
    let received = try await events(client.stream(request(), toolbox: SampleToolbox()))
    let reply = received.compactMap { if case .token(let text) = $0 { text } else { nil } }.joined()
    XCTAssertEqual(reply, "Let me check.\n\nThe weather is fine.")
    let retry = try XCTUnwrap(received.firstIndex(of: .activity(.phase(.reconnecting))))
    XCTAssertEqual(received[retry + 1], .activity(.phase(.generating)), "The next text ends it")
  }

  func testClosedInputReportsTheCLIsExitWhenItFollows() async throws {
    let root = try scratchFolder()
    let process = try ClaudeCodeProcess(executableURL: URL(fileURLWithPath: "/bin/sh"),
      arguments: ["-c", "exec 0<&-; /bin/sleep 0.3; echo 'stopped early' >&2; exit 4"], environment: [:],
      currentDirectory: root, input: nil, interactive: true)
    var sendError: ClaudeCodeError?
    for _ in 0..<50 where sendError == nil {
      do { try await process.send(.object(["type": .string("user")])) } catch { sendError = error as? ClaudeCodeError }
      if sendError == nil { try await Task.sleep(for: .milliseconds(10)) }
    }
    XCTAssertEqual(sendError, .inputClosed, "Still running when the write fails")
    let reported = await process.errorAfterClosedInput()
    XCTAssertEqual(reported, .exited(4, "stopped early"), "The reason the CLI gave")
  }

  func testStoppingWhileTheCLIStartsWithALargeScreenshotIsSafe() async throws {
    let root = try scratchFolder()
    let client = try client(root: root, script: """
      #!/bin/sh
      exec /bin/sleep 5
      """)
    let stream = client.stream(largeScreenshotRequest())
    let task = Task {
      var received: [ChatEvent] = []
      for try await event in stream { received.append(event) }
      return received
    }
    try await Task.sleep(for: .milliseconds(300))
    task.cancel()
    // A cancelled stream ends (or throws CancellationError) without completing.
    do {
      let received = try await task.value
      XCTAssertFalse(received.contains(.completed))
    } catch {
      XCTAssertTrue(error is CancellationError, "\(error)")
    }
    // Give the blocked writer time to see the closed pipe; a SIGPIPE would end the test host here.
    try await Task.sleep(for: .milliseconds(300))
  }

  func testCompletedResultWithoutDeltasIsStillShown() async throws {
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      /bin/cat > /dev/null
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Whole answer"}'
      """)
    let received = try await events(client.stream(request()))
    XCTAssertEqual(received, [.token("Whole answer"), .completed])
  }

  func testSignedOutAndUnexpectedExitBecomeErrors() async throws {
    let root = try scratchFolder()
    let signedOut = try client(root: root, script: """
      #!/bin/sh
      /bin/cat > /dev/null
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login"}'
      """)
    await assertThrows(ClaudeCodeError.notSignedIn) { _ = try await self.events(signedOut.stream(self.request())) }

    let crashed = try client(root: root, name: "crashed", script: """
      #!/bin/sh
      /bin/cat > /dev/null
      echo "unknown option" >&2
      exit 3
      """)
    await assertThrows(ClaudeCodeError.exited(3, "unknown option")) { _ = try await self.events(crashed.stream(self.request())) }
  }

  func testStopTerminatesTheClaudeCodeProcess() async throws {
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    let client = try client(root: root, script: """
      #!/bin/sh
      echo $$ > '\(pidFile.path)'
      /bin/cat > /dev/null
      /usr/bin/printf '%s\\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Partial"}}}'
      exec /bin/sleep 30
      """)
    let stream = client.stream(request())
    let task = Task {
      var tokens: [String] = []
      for try await event in stream {
        if case .token(let text) = event { tokens.append(text) }
      }
      return tokens
    }
    let pid = try await waitForPID(at: pidFile)
    task.cancel()
    _ = try? await task.value
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running after Stop")
  }

  func testTerminalToolResultStopsTheProcessWithTheMessagesError() async throws {
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    let call = #"{"type":"control_request","request_id":"req-1","request":{"subtype":"mcp_message","server_name":"enigma","message":{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"lookup","arguments":{"query":"x"}}}}}"#
    let client = try client(root: root, script: """
      #!/bin/sh
      echo $$ > '\(pidFile.path)'
      /usr/bin/printf '%s\\n' '\(call)'
      /usr/bin/printf '%s\\n' '\(call)'
      exec /bin/sleep 10
      """)
    let toolbox = StoppingToolbox(.automationDenied)
    do {
      _ = try await events(client.stream(request(), toolbox: toolbox))
      XCTFail("Expected the request to stop")
    } catch { XCTAssertEqual(error as? MessagesError, .automationDenied) }
    XCTAssertEqual(toolbox.callCount, 1, "A second call must not run the tool again")
    let pid = try await waitForPID(at: pidFile)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running after the stop")
  }

  @MainActor
  func testSettingsUseClaudeCodeAccessAndDefaultModel() async throws {
    let root = try scratchFolder()
    let claudeCode = try client(root: root, script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"pro"}'
      """)
    let defaults = scratchDefaults()
    let preferences = CloudPreferencesStore(defaults: defaults)
    preferences.setPreferredProvider(.claudeCode)
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: preferences, codexAvailable: { false }, claudeCode: claudeCode
    )
    XCTAssertEqual(settings.preferredModelID, "sonnet")
    XCTAssertFalse(settings.hasCloudAccess(for: .claudeCode))
    XCTAssertFalse(settings.hasAPIKey(for: .claudeCode))
    await settings.refreshClaudeCodeAccount()
    XCTAssertEqual(settings.claudeCodeAccount?.plan, "pro")
    XCTAssertTrue(settings.hasCloudAccess(for: .claudeCode))
    XCTAssertTrue(settings.isConfigured)
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models.map(\.id), ["sonnet", "opus", "fable", "haiku"])
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    XCTAssertEqual(settings.modelName("opus"), "Opus (latest)")
    XCTAssertEqual(settings.modelName("unlisted"), "unlisted")

    settings.claudeCodeEffort = .max
    XCTAssertEqual(preferences.preferredClaudeCodeEffort(), .max)
    settings.preferredModelID = "claude-sonnet-5-5"
    XCTAssertEqual(settings.selectedModelCompatibility, .unverified)
    XCTAssertTrue(settings.isConfigured)
  }

  @MainActor
  func testCheckSignInReportsEveryOutcomeAndClearsRunningFlag() async throws {
    let root = try scratchFolder()
    func model(script: String?, name: String) throws -> CloudSettingsModel {
      let claudeCode: ClaudeCodeSubscriptionClient
      if let script {
        claudeCode = try client(root: root, name: name, script: script)
      } else {
        let runtime = ClaudeCodeRuntime(directory: root.appending(path: "none"), executable: { nil })
        claudeCode = ClaudeCodeSubscriptionClient(runtime: runtime)
      }
      let credentials = FixedCredentials(key: nil)
      let defaults = scratchDefaults()
      return CloudSettingsModel(
        credentialStore: credentials,
        catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                   cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
        preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false }, claudeCode: claudeCode
      )
    }
    let missing = try model(script: nil, name: "missing")
    await missing.checkClaudeCodeSignIn()
    XCTAssertEqual(missing.claudeCodeCheck, .notInstalled)
    XCTAssertFalse(missing.isCheckingClaudeCode)

    let out = try model(script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      """, name: "out")
    await out.checkClaudeCodeSignIn()
    XCTAssertEqual(out.claudeCodeCheck, .notSignedIn)
    XCTAssertFalse(out.isCheckingClaudeCode)

    let signedIn = try model(script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"pro"}'
      """, name: "in")
    await signedIn.checkClaudeCodeSignIn()
    XCTAssertEqual(signedIn.claudeCodeCheck, .signedIn("person@example.com"))
    XCTAssertFalse(signedIn.isCheckingClaudeCode)

    let broken = try model(script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' 'not json'
      """, name: "broken")
    await broken.checkClaudeCodeSignIn()
    guard case .failed(let message) = broken.claudeCodeCheck else { return XCTFail("Expected a failure") }
    XCTAssertFalse(message.isEmpty)
    XCTAssertFalse(broken.isCheckingClaudeCode)

    let quiet = try model(script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      """, name: "quiet")
    await quiet.refreshClaudeCodeAccount()
    XCTAssertNil(quiet.claudeCodeCheck)

    // A later refresh clears a result it may contradict.
    await quiet.checkClaudeCodeSignIn()
    XCTAssertEqual(quiet.claudeCodeCheck, .notSignedIn)
    await quiet.refreshClaudeCodeAccount()
    XCTAssertNil(quiet.claudeCodeCheck)
  }

  @MainActor
  func testSignInOpensTerminalScriptAndSelectsClaudeOnceStatusReportsLogin() async throws {
    let root = try scratchFolder()
    let marker = root.appending(path: "signed-in")
    let claudeCode = try client(root: root, script: """
      #!/bin/sh
      if [ -e '\(marker.path)' ]; then
        /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"max"}'
      else
        /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      fi
      """)
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
      claudeCode: claudeCode, claudeCodeSignInPollInterval: .milliseconds(20)
    )
    var openedScript: URL?
    settings.signInToClaudeCode { url in
      openedScript = url
      return true
    }
    XCTAssertTrue(settings.isWaitingForClaudeCodeSignIn)
    let script = try String(contentsOf: try XCTUnwrap(openedScript), encoding: .utf8)
    XCTAssertTrue(script.contains("auth login --claudeai"))
    try Data().write(to: marker)
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while settings.isWaitingForClaudeCodeSignIn, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(settings.claudeCodeAccount?.email, "person@example.com")
    XCTAssertEqual(settings.preferredProvider, .claudeCode)
    XCTAssertEqual(settings.models.map(\.id), ["sonnet", "opus", "fable", "haiku"])
  }

  @MainActor
  func testSigningInWithConsoleBillingSaysSoInsteadOfWaiting() async throws {
    let root = try scratchFolder()
    let marker = root.appending(path: "signed-in")
    let claudeCode = try client(root: root, script: """
      #!/bin/sh
      if [ -e '\(marker.path)' ]; then
        /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"api_key"}'
      else
        /usr/bin/printf '%s\\n' '{"loggedIn":false}'
        : > '\(marker.path)'
      fi
      """)
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: scratchDefaults()),
      codexAvailable: { false }, claudeCode: claudeCode, claudeCodeSignInPollInterval: .milliseconds(20))
    settings.signInToClaudeCode { _ in true }
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while settings.isWaitingForClaudeCodeSignIn, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertFalse(settings.isWaitingForClaudeCodeSignIn)
    XCTAssertEqual(settings.claudeCodeError, ClaudeCodeError.notSubscription.localizedDescription)
    XCTAssertFalse(settings.hasCloudAccess(for: .claudeCode))
  }

  @MainActor
  func testInstallRunsTheOfficialInstallerThenWaitsForSignIn() async throws {
    let root = try scratchFolder()
    let installedMarker = root.appending(path: "installed")
    let signedInMarker = root.appending(path: "signed-in")
    let executable = root.appending(path: "fake-claude")
    try Data("""
      #!/bin/sh
      if [ -e '\(signedInMarker.path)' ]; then
        /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"pro"}'
      else
        /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      fi
      """.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let runtime = ClaudeCodeRuntime(directory: root.appending(path: "runtime"), executable: {
      FileManager.default.fileExists(atPath: installedMarker.path) ? executable : nil
    })
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: runtime, statusTimeout: .seconds(10))
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
      claudeCode: claudeCode, claudeCodeSignInPollInterval: .milliseconds(20)
    )
    XCTAssertFalse(settings.isClaudeCodeAvailable)
    var openedScript: URL?
    settings.installClaudeCode { url in
      openedScript = url
      return true
    }
    XCTAssertTrue(settings.isWaitingForClaudeCodeSignIn)
    XCTAssertTrue(settings.isInstallingClaudeCode)
    let scriptURL = try XCTUnwrap(openedScript)
    XCTAssertEqual(scriptURL.pathExtension, "command")
    let script = try String(contentsOf: scriptURL, encoding: .utf8)
    XCTAssertTrue(script.hasPrefix("#!/bin/bash\nset -o pipefail\n"))
    XCTAssertTrue(script.contains("if \(ClaudeCodeRuntime.installCommand); then"))
    XCTAssertEqual(ClaudeCodeRuntime.installCommand, "curl -fsSL https://claude.ai/install.sh | bash")
    XCTAssertTrue(script.contains("\"$claude\" auth login --claudeai"))
    let attributes = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/bin/bash")
    check.arguments = ["-n", scriptURL.path]
    try check.run()
    check.waitUntilExit()
    XCTAssertEqual(check.terminationStatus, 0, "The install script is valid bash")

    // Installed but not signed in yet: Enigma keeps waiting.
    try Data().write(to: installedMarker)
    try await waitUntil { settings.isClaudeCodeAvailable }
    XCTAssertTrue(settings.isWaitingForClaudeCodeSignIn)
    try Data().write(to: signedInMarker)
    try await waitUntil { !settings.isWaitingForClaudeCodeSignIn }
    XCTAssertFalse(settings.isInstallingClaudeCode)
    XCTAssertEqual(settings.claudeCodeAccount?.email, "person@example.com")
    XCTAssertEqual(settings.preferredProvider, .claudeCode)
    XCTAssertEqual(settings.models.map(\.id), ["sonnet", "opus", "fable", "haiku"])
    XCTAssertGreaterThan(CloudSettingsModel.claudeCodeInstallAttempts, CloudSettingsModel.claudeCodeSignInAttempts)
  }

  @MainActor
  func testCancellingTheInstallWaitStopsWaitingAndTerminalFailureIsReported() async throws {
    let root = try scratchFolder()
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: { nil }))
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
      claudeCode: claudeCode, claudeCodeSignInPollInterval: .milliseconds(20)
    )
    settings.installClaudeCode { _ in false }
    XCTAssertFalse(settings.isWaitingForClaudeCodeSignIn)
    XCTAssertEqual(settings.claudeCodeError, "Terminal could not be opened to install Claude Code.")

    settings.installClaudeCode { _ in true }
    XCTAssertTrue(settings.isWaitingForClaudeCodeSignIn)
    settings.cancelClaudeCodeSignIn()
    try await waitUntil { !settings.isWaitingForClaudeCodeSignIn }
    XCTAssertFalse(settings.isInstallingClaudeCode)
    XCTAssertNil(settings.claudeCodeAccount)
  }

  @MainActor
  func testChoosingClaudeCodeSavesOnlyAnExecutableFile() async throws {
    let root = try scratchFolder()
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: { nil }))
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let preferences = CloudPreferencesStore(defaults: defaults)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: preferences, codexAvailable: { false }, claudeCode: claudeCode
    )
    let document = root.appending(path: "notes.txt")
    try Data("text".utf8).write(to: document)
    let rejected = await settings.chooseClaudeCode(at: document)
    XCTAssertFalse(rejected)
    XCTAssertNotNil(settings.claudeCodeError)
    XCTAssertNil(preferences.chosenClaudeCodePath())

    let program = root.appending(path: "claude")
    try Data("#!/bin/sh\necho '{\"loggedIn\":false}'\n".utf8).write(to: program)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let accepted = await settings.chooseClaudeCode(at: program)
    XCTAssertTrue(accepted)
    XCTAssertFalse(settings.isCheckingClaudeCode)
    XCTAssertNotNil(settings.claudeCodeCheck, "Choosing a file checks it, like Check again")
    XCTAssertEqual(preferences.chosenClaudeCodePath(), program.path)
    XCTAssertEqual(defaults.dictionaryRepresentation().keys.filter { $0.contains("claudeCodePath") }.count, 1)
    XCTAssertEqual(ClaudeCodeRuntime.search(environment: [:], home: root.appending(path: "home").path,
                                            loginShellPath: nil, chosenPath: program.path).executableURL(), program)
  }

  @MainActor
  func testChoosingAFileThatIsNotClaudeCodeKeepsTheLastChoice() async throws {
    let root = try scratchFolder()
    let defaults = scratchDefaults()
    let preferences = CloudPreferencesStore(defaults: defaults)
    let suite = SendableDefaults(defaults)
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: {
      CloudPreferencesStore(defaults: suite.value).chosenClaudeCodePath().map { URL(fileURLWithPath: $0) }
    }))
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: preferences, codexAvailable: { false }, claudeCode: claudeCode)
    func program(_ name: String, printing output: String) throws -> URL {
      let url = root.appending(path: name)
      try Data("#!/bin/sh\n/usr/bin/printf '%s\\n' '\(output)'\n".utf8).write(to: url)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
      return url
    }
    var accepted = await settings.chooseClaudeCode(at: try program("wrong", printing: "hello"))
    XCTAssertFalse(accepted)
    XCTAssertNil(preferences.chosenClaudeCodePath())
    XCTAssertFalse(settings.isClaudeCodeAvailable, "Install and Choose come back")
    let right = try program("right", printing: #"{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com"}"#)
    accepted = await settings.chooseClaudeCode(at: right)
    XCTAssertTrue(accepted)
    accepted = await settings.chooseClaudeCode(at: try program("other", printing: "hello"))
    XCTAssertFalse(accepted)
    XCTAssertEqual(preferences.chosenClaudeCodePath(), right.path)
    XCTAssertTrue(settings.claudeCodeError?.contains("other didn't answer") == true)
    XCTAssertTrue(settings.hasCloudAccess(for: .claudeCode))
    // Signed in with Console billing: still Claude Code, and definitely not a plan.
    accepted = await settings.chooseClaudeCode(at: try program("billing", printing: #"{"loggedIn":true,"authMethod":"api_key"}"#))
    XCTAssertTrue(accepted)
    XCTAssertFalse(settings.hasCloudAccess(for: .claudeCode))
  }

  func testPromptFilesLeftByACrashGoAtLaunchAndTheRestAtQuit() throws {
    let runtime = ClaudeCodeRuntime(directory: try scratchFolder())
    let folder = runtime.directory.appending(path: "prompts")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let launch = Date()
    for (name, age) in [("left.txt", -60.0), ("running.txt", 60)] {
      let file = folder.appending(path: name)
      try Data("prompt".utf8).write(to: file)
      try FileManager.default.setAttributes([.modificationDate: launch.addingTimeInterval(age)], ofItemAtPath: file.path)
    }
    runtime.removePromptFiles(before: launch)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["running.txt"])
    runtime.removePromptFiles()
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
  }

  /// Other accounts on the Mac can read a process's arguments.
  func testTheSystemPromptIsInAPrivateFileThatGoesWithTheProcess() async throws {
    let root = try scratchFolder()
    let seen = root.appending(path: "seen")
    let claudeCode = try client(root: root, script: """
      #!/bin/sh
      echo "$@" > '\(seen.path)'
      while [ $# -gt 0 ]; do
        if [ "$1" = "--system-prompt-file" ]; then /usr/bin/stat -f %Lp "$2" >> '\(seen.path)'; /bin/cat "$2" >> '\(seen.path)'; fi
        shift
      done
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Hi"}'
      """)
    _ = try await events(claudeCode.stream(request()))
    let text = try String(contentsOf: seen, encoding: .utf8)
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    XCTAssertTrue(lines[0].contains("--system-prompt-file "))
    XCTAssertFalse(lines[0].contains(String(ClaudeCodeRuntime.systemPrompt.prefix(30))))
    XCTAssertEqual(lines[1], "600")
    XCTAssertTrue(text.contains(ClaudeCodeRuntime.systemPrompt))
    let prompts = claudeCode.runtime.directory.appending(path: "prompts").path
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while try !FileManager.default.contentsOfDirectory(atPath: prompts).isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: prompts), [])
  }

  @MainActor
  func testBackgroundRefreshSkipsTheShellWhenClaudeCodeIsFound() async throws {
    let root = try scratchFolder()
    let executable = root.appending(path: "fake-claude")
    try Data("""
      #!/bin/sh
      /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      """.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let asked = LockedBox(0)
    let runtime = ClaudeCodeRuntime(directory: root.appending(path: "runtime"), executable: { executable },
                                    prepareLookup: { _ in asked.update { $0 += 1 } })
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: runtime, statusTimeout: .seconds(10))
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false }, claudeCode: claudeCode
    )
    let result = await settings.refreshClaudeCodeAccount()
    XCTAssertEqual(result, .notSignedIn)
    XCTAssertEqual(asked.value, 0, "The shell ranks below a found Claude Code, so it isn't asked")
    await settings.checkClaudeCodeSignIn()
    XCTAssertEqual(asked.value, 1, "The explicit check still asks")
  }

  @MainActor
  func testCheckAgainAsksTheShellAgainAfterACachedNotFound() async throws {

    let root = try scratchFolder()
    let asked = LockedBox(0)
    let lookup = LoginShellToolLookup(shell: "/bin/sh") { _, _, _ in asked.update { $0 += 1 }; return "" }
    let runtime = ClaudeCodeRuntime(directory: root, executable: { nil }, prepareLookup: { askAgain in
      if askAgain { lookup.forgetNotFound("claude") }
      _ = await lookup.resolve("claude")
    }, lookedIn: { "~/somewhere and PATH" })
    let claudeCode = ClaudeCodeSubscriptionClient(runtime: runtime)
    let defaults = scratchDefaults()
    let credentials = FixedCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false }, claudeCode: claudeCode
    )
    await settings.refreshClaudeCodeAccount()
    await settings.refreshClaudeCodeAccount()
    XCTAssertEqual(asked.value, 1, "Background refreshes use the cached \"not found\"")
    await settings.checkClaudeCodeSignIn()
    XCTAssertEqual(asked.value, 2, "Check again asks the shell again")
    XCTAssertEqual(settings.claudeCodeCheck, .notInstalled)
    XCTAssertEqual(settings.claudeCodeLookedIn, "~/somewhere and PATH", "\"Looked in\" comes from the injected runtime")
  }

  /// F35 CP0: tool mode sends the history trimmed with its toolbox's prompt and tools counted.
  func testToolModeSendsHistoryTrimmedWithItsToolbox() async throws {
    let root = try scratchFolder()
    let input = root.appending(path: "input")
    let client = try client(root: root, script: """
      #!/bin/sh
      /usr/bin/head -n 2 > '\(input.path)'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Fine"}'
      exec /bin/sleep 10
      """)
    let request = ChatRequest(sessionID: UUID(), messages: longChat(),
      route: Route(mode: .cloud, providerID: CloudProviderID.claudeCode.rawValue, modelID: "sonnet", usesNetwork: true))
    _ = try await events(client.stream(request, toolbox: SampleToolbox()))
    let prompt = try ClaudeCodeSubscriptionClient.prompt(for: request, toolbox: SampleToolbox())
    XCTAssertEqual(prompt, try CloudContext.codexPrompt(CloudContext.prepare(request, toolbox: SampleToolbox()).messages))
    XCTAssertLessThan(prompt.utf8.count, try ClaudeCodeSubscriptionClient.prompt(for: request).utf8.count)
    let lines = try String(contentsOf: input, encoding: .utf8).split(separator: "\n")
    let message = try JSONDecoder().decode(CodexValue.self, from: Data(try XCTUnwrap(lines.last).utf8))
    XCTAssertEqual(message["message"]["content"], .array([.object(["type": .string("text"), "text": .string(prompt)])]))
  }

  func testClaudeCodeBudgetLeavesRoomForReplies() {
    let budget = ModelContextPolicy.cloud(provider: .claudeCode, modelID: "sonnet")
    XCTAssertEqual(budget.availableInputTokens, 65_536)
    let manual = ModelContextPolicy.cloud(provider: .claudeCode, modelID: "claude-future-model")
    XCTAssertEqual(manual.contextWindow, 262_144, "An unlisted model gets the 256K minimum")
    XCTAssertEqual(manual.availableInputTokens, 65_536, "The input cap")
    for alias in ["sonnet", "opus", "fable", "haiku"] {
      XCTAssertTrue(CloudModelCapabilities.takesImages(provider: .claudeCode, modelID: alias), alias)
    }
    XCTAssertFalse(CloudModelCapabilities.takesImages(provider: .claudeCode, modelID: "claude-unlisted"))
    XCTAssertFalse(CloudModel(id: "claude-future-model", displayName: "x", provider: .claudeCode).supportsVision,
                   "Full model names typed in stay text-only")
  }

  // MARK: - Plain chat: no tools, no control messages

  /// Tool turns hold back outer whitespace, split paragraphs at a search and collect its sources.
  /// Plain chat shows exactly what Claude Code sent, even when the request allows provider search.
  func testPlainChatShowsEachTokenAsItIsAndCollectsNoSources() async throws {
    let tokens = ["\n  See ", "https://example.com/a", " ", "\n\n", "then more \n"]
    let search = [
      #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t1","name":"WebSearch","input":{}}}}"#,
      #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"t1","type":"tool_result","content":"…"}]},"tool_use_result":{"query":"q","results":[{"tool_use_id":"s1","content":[{"title":"Found","url":"https://example.com/found"}]}]}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t2","name":"mcp__enigma__lookup","input":{}}}}"#,
    ]
    let lines = [#"{"type":"system","subtype":"init","tools":[]}"#] + tokens.prefix(2).map(textLine) + search
      + tokens.dropFirst(2).map(textLine) + [#"{"type":"result","subtype":"success","is_error":false,"result":"The whole text"}"#]
    let client = try plainClient(printing: lines, then: "exec /bin/sleep 10")
    for request in [request(), searchRequest()] {
      let received = try await events(client.stream(request))
      XCTAssertEqual(received, tokens.map(ChatEvent.token) + [.completed])
    }
  }

  func testPlainChatShowsAWholeResultAsItIs() async throws {
    let client = try plainClient(printing: [#"{"type":"result","subtype":"success","is_error":false,"result":"\n Whole answer \n"}"#])
    let received = try await events(client.stream(request()))
    XCTAssertEqual(received, [.token("\n Whole answer \n"), .completed])
  }

  func testPlainChatLaunchArgumentsAndStandardInputAreExact() async throws {
    let root = try scratchFolder()
    let client = try client(root: root, effort: .medium, script: """
      #!/bin/sh
      for argument in "$@"; do /usr/bin/printf '%s\\n' "[$argument]"; done > '\(root.path)/arguments'
      echo "${MCP_TOOL_TIMEOUT-unset}" > '\(root.path)/tool-timeout'
      while [ "$1" != "--system-prompt-file" ]; do shift; done
      /bin/cat "$2" > '\(root.path)/system-prompt'
      /bin/cat > '\(root.path)/input'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Hi"}'
      """)
    func read(_ name: String) throws -> String { try String(contentsOf: root.appending(path: name), encoding: .utf8) }
    func arguments() throws -> [String] {
      var arguments = try read("arguments").split(separator: "\n").map { String($0.dropFirst().dropLast()) }
      let file = try XCTUnwrap(arguments.firstIndex(of: "--system-prompt-file")) + 1
      XCTAssertTrue(arguments[file].hasPrefix(client.runtime.directory.path + "/prompts/"), arguments[file])
      arguments[file] = "FILE"
      return arguments
    }
    let shared = ["--output-format", "stream-json", "--verbose", "--include-partial-messages", "--safe-mode", "--tools", "",
                  "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence", "--model", "opus",
                  "--system-prompt-file", "FILE", "--effort", "medium"]

    let text = request(modelID: "opus")
    _ = try await events(client.stream(text))
    XCTAssertEqual(try arguments(), ["-p"] + shared)
    XCTAssertEqual(try read("input"), try ClaudeCodeSubscriptionClient.prompt(for: text))
    XCTAssertTrue(try read("input").hasPrefix("Continue this conversation:\n"))
    XCTAssertEqual(try read("system-prompt"), ClaudeCodeRuntime.systemPrompt)
    XCTAssertEqual(try read("tool-timeout"), "unset\n", "Only tool turns wait for the person")

    let screenshot = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "What is this?")],
      route: text.route, image: PreparedScreenImage(data: Data([0xFF, 0xD8, 0xFF]), mimeType: "image/jpeg", pixelWidth: 2, pixelHeight: 2),
      allowsCloudImages: true)
    _ = try await events(client.stream(screenshot))
    XCTAssertEqual(try arguments(), ["-p", "--input-format", "stream-json"] + shared)
    XCTAssertEqual(try read("input"), #"{"message":{"content":[{"source":{"data":"/9j/","media_type":"image/jpeg","type":"base64"},"type":"image"},{"text":"What is this?","type":"text"}],"role":"user"},"parent_tool_use_id":null,"session_id":"","type":"user"}"# + "\n")
    XCTAssertEqual(try read("system-prompt"), ClaudeCodeRuntime.systemPrompt)
    XCTAssertEqual(try read("tool-timeout"), "unset\n")
  }

  /// X3-04: Claude Code gives a tool call up after a while, so Enigma's card ends first, unanswered, and
  /// a click after that sends nothing.
  @MainActor
  func testASendCardEndsBeforeClaudeCodeGivesTheCallUp() async throws {
    let root = try scratchFolder(), runner = RecordingRunner()
    let coordinator = MessagesCoordinator(defaults: scratchDefaults())
    let receipts = LockedBox<[MessagesReceipt.Outcome?]>([])
    var tools = MessagesTools(database: MessagesDatabase(url: try MessagesFixture(directory: root).url),
                              sender: MessagesSender(run: runner.run), confirmSend: { await coordinator.confirm($0) })
    tools.onReceipt = { receipts.append($1?.outcome) }
    let call = #"{"type":"control_request","request_id":"req-1","request":{"subtype":"mcp_message","server_name":"enigma","message":{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"send_message","arguments":{"recipient":"\#(MessagesFixture.aliceChat)","text":"Hi"}}}}}"#
    var client = try client(root: root, script: """
      #!/bin/sh
      echo "$MCP_TOOL_TIMEOUT" > '\(root.path)/tool-timeout'
      /usr/bin/printf '%s\\n' '\(call)'
      while read -r line; do
        case "$line" in *req-1*) /usr/bin/printf '%s\\n' "$line" > '\(root.path)/answer'; break;; esac
      done
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Not sent."}'
      """)
    // Long enough for the card to open on a busy machine.
    client.answerLimit = .seconds(2)
    var asked: UUID?
    let token = coordinator.$pendingSend.compactMap { $0 }.sink { asked = $0.id }
    defer { token.cancel() }
    for try await _ in client.stream(request(), toolbox: tools) {}
    XCTAssertNil(coordinator.pendingSend, "The card is gone")
    XCTAssertFalse(coordinator.answer(true, to: try XCTUnwrap(asked)))
    XCTAssertEqual(runner.invocations.count, 0)
    XCTAssertEqual(receipts.value, [.unanswered])
    let answer = try String(contentsOf: root.appending(path: "answer"), encoding: .utf8)
    XCTAssertTrue(answer.contains("didn't answer in time"), answer)
    XCTAssertEqual(try String(contentsOf: root.appending(path: "tool-timeout"), encoding: .utf8), "900000\n")
    XCTAssertGreaterThan(ClaudeCodeRuntime.toolTimeout - ClaudeCodeRuntime.answerLimit, .seconds(125),
                         "A yes at the last moment still has time to send")
  }

  /// A second call's time runs while the first one's card is open, as Claude Code counts it.
  func testOutputKeepsTheTimeItCame() async throws {
    let process = try ClaudeCodeProcess(executableURL: URL(fileURLWithPath: "/bin/echo"), arguments: ["hi"], environment: [:],
                                        currentDirectory: try scratchFolder(), input: nil)
    try await process.waitForExit()
    try await Task.sleep(for: .milliseconds(500))
    for await chunk in process.chunks { XCTAssertGreaterThan(ContinuousClock.now - chunk.arrived, .milliseconds(100)) }
  }

  /// Without tools there is nothing to initialize or answer: the prompt is all that is ever written.
  func testPlainChatSendsNoControlMessageAndIgnoresAControlRequest() async throws {
    let root = try scratchFolder()
    let call = #"{"type":"control_request","request_id":"req-1","request":{"subtype":"mcp_message","server_name":"enigma","message":{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"lookup","arguments":{}}}}}"#
    let permission = #"{"type":"control_request","request_id":"req-2","request":{"subtype":"can_use_tool","tool_name":"Bash"}}"#
    let client = try client(root: root, script: """
      #!/bin/sh
      /usr/bin/printf '%s\\n' '\(call)' '\(textLine("One"))' '\(permission)' '\(textLine(" two"))'
      /bin/cat > '\(root.path)/input'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"One two"}'
      """)
    let request = request()
    let received = try await events(client.stream(request))
    XCTAssertEqual(received, [.token("One"), .token(" two"), .completed])
    XCTAssertEqual(try String(contentsOf: root.appending(path: "input"), encoding: .utf8),
                   try ClaudeCodeSubscriptionClient.prompt(for: request))
  }

  func testStoppingPlainChatHalfwayEndsAProcessThatIgnoresIt() async throws {
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    let client = try client(root: root, script: """
      #!/bin/sh
      trap '' TERM
      echo $$ > '\(pidFile.path)'
      /usr/bin/printf '%s\\n' '\(textLine("Partial"))'
      i=0; while [ $i -lt 200 ]; do /bin/sleep 0.1; i=$((i + 1)); done
      """)
    let stream = client.stream(request())
    let first = expectation(description: "the first words")
    let task = Task {
      var received: [ChatEvent] = []
      for try await event in stream {
        received.append(event)
        if event == .token("Partial") { first.fulfill() }
      }
      return received
    }
    await fulfillment(of: [first], timeout: 10)
    let pid = try await waitForPID(at: pidFile)
    XCTAssertEqual(kill(pid, 0), 0)
    task.cancel()
    do {
      let received = try await task.value
      XCTAssertEqual(received, [.token("Partial")])
    } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    let deadline = ContinuousClock.now.advanced(by: .seconds(8))
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running after Stop")
  }

  func testPlainChatThatEndsWithoutAResultReportsHowItEnded() async throws {
    let died = try plainClient(printing: [textLine("Partial")], then: "echo 'out of memory' >&2; exit 7")
    let quiet = try plainClient(printing: [textLine("Partial")])
    // Its output closes, but it goes on running.
    let stuck = try plainClient(printing: [textLine("Partial")], then: "trap '' TERM; exec 1>&-; /bin/sleep 4")
    for (client, expected) in [(died, ClaudeCodeError.exited(7, "out of memory")), (quiet, .exited(0, nil)), (stuck, .exited(-1, nil))] {
      var received: [ChatEvent] = []
      await assertThrows(expected) {
        for try await event in client.stream(self.request()) { received.append(event) }
      }
      XCTAssertEqual(received, [.token("Partial")], "The text so far, and not completed")
    }
  }

  func testPlainChatFailuresKeepTheirMessageOrSaySignInIsNeeded() async throws {
    func failure(_ message: String) -> String { #"{"type":"result","subtype":"success","is_error":true,"result":"\#(message)"}"# }
    // A failure ends the process too, so Claude Code can't go on unseen.
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    for (message, expected) in [("Error: NOT LOGGED IN", ClaudeCodeError.notSignedIn), ("Usage limit reached", .server("Usage limit reached"))] {
      let client = try client(root: root, script: """
        #!/bin/sh
        echo $$ > '\(pidFile.path)'
        /usr/bin/printf '%s\\n' '\(textLine("Partial"))' '\(failure(message))'
        exec /bin/sleep 20
        """)
      var received: [ChatEvent] = []
      await assertThrows(expected) {
        for try await event in client.stream(self.request()) { received.append(event) }
      }
      XCTAssertEqual(received, [.token("Partial")])
      let pid = try await waitForPID(at: pidFile)
      let deadline = ContinuousClock.now.advanced(by: .seconds(5))
      while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
      XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running after \(message)")
    }
  }

  func testPlainChatShowsARetryUntilTheReplyGoesOn() async throws {
    let retry = #"{"type":"system","subtype":"api_retry","attempt":1}"#
    let start = #"{"type":"stream_event","event":{"type":"message_start","message":{"role":"assistant"}}}"#
    let client = try plainClient(printing: [
      start, textLine("One"), retry, textLine(" two"), textLine(" three"), retry, start, textLine(" four"),
      #"{"type":"result","subtype":"success","is_error":false,"result":"One two three four"}"#,
    ])
    let received = try await events(client.stream(request()))
    XCTAssertEqual(received, [
      .token("One"), .activity(.phase(.reconnecting)), .activity(.phase(.generating)), .token(" two"), .token(" three"),
      .activity(.phase(.reconnecting)), .activity(.phase(.thinking)), .token(" four"), .completed,
    ])
  }

  /// The line Claude Code prints for one piece of text.
  private func textLine(_ text: String) -> String {
    let text = text.replacingOccurrences(of: "\n", with: "\\n")
    return #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"#
  }

  /// A Claude Code that prints `lines` once it has read its input, then runs `command`.
  private func plainClient(printing lines: [String], then command: String = "") throws -> ClaudeCodeSubscriptionClient {
    try client(root: try scratchFolder(), script: """
      #!/bin/sh
      /bin/cat > /dev/null
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      \(command)
      """)
  }

  // MARK: - Helpers

  private func client(
    root: URL, name: String = "fake-claude", effort: ClaudeCodeEffort = .automatic, statusTimeout: Duration = .seconds(10),
    script: String
  ) throws -> ClaudeCodeSubscriptionClient {
    let executable = root.appending(path: name)
    try Data(script.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let runtime = ClaudeCodeRuntime(directory: root.appending(path: "runtime-\(name)"), executable: { executable })
    return ClaudeCodeSubscriptionClient(runtime: runtime, effort: { effort }, statusTimeout: statusTimeout)
  }

  private func request(modelID: String = "sonnet", latest: String = "Latest question") -> ChatRequest {
    ChatRequest(sessionID: UUID(), messages: [
      ChatMessage(role: .user, content: "Previous question"),
      ChatMessage(role: .assistant, content: "Previous answer"),
      ThinkCommand.message(latest),
    ], route: Route(mode: .cloud, providerID: CloudProviderID.claudeCode.rawValue, modelID: modelID, usesNetwork: true))
  }

  /// A screenshot payload far larger than a pipe buffer, so the write to the CLI blocks.
  private func largeScreenshotRequest() -> ChatRequest {
    var bytes = Data([0xFF, 0xD8, 0xFF])
    bytes.append(Data(repeating: 0x42, count: 400_000))
    return ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "What is this?")],
      route: Route(mode: .cloud, providerID: CloudProviderID.claudeCode.rawValue, modelID: "opus", usesNetwork: true),
      image: PreparedScreenImage(data: bytes, mimeType: "image/jpeg", pixelWidth: 800, pixelHeight: 600),
      allowsCloudImages: true)
  }

  private func events(_ stream: AsyncThrowingStream<ChatEvent, Error>) async throws -> [ChatEvent] {
    var events: [ChatEvent] = []
    for try await event in stream { events.append(event) }
    return events
  }

  private func assertThrowsScreenError(
    _ expected: ScreenRequestError, file: StaticString = #filePath, line: UInt = #line,
    _ body: () async throws -> Void
  ) async {
    do {
      try await body()
      XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
      XCTAssertEqual(error as? ScreenRequestError, expected, file: file, line: line)
    }
  }

  private func assertThrows(
    _ expected: ClaudeCodeError, file: StaticString = #filePath, line: UInt = #line,
    _ body: () async throws -> Void
  ) async {
    do {
      try await body()
      XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, expected, file: file, line: line)
    }
  }

  private func waitForPID(at url: URL) async throws -> pid_t {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while ContinuousClock.now < deadline {
      if let text = try? String(contentsOf: url, encoding: .utf8),
         let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw ClaudeCodeError.timedOut
  }

  private func value(after flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
  }
}

// MARK: - Provider search (F30 CP5)

extension ClaudeCodeSubscriptionTests {
  func testClaudeCodeSearchArguments() {
    let toolbox = RecordingToolbox()
    let plain = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .automatic, toolbox: toolbox)
    let search = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .automatic, toolbox: toolbox,
                                                 providerSearch: ProviderSearch())
    XCTAssertEqual(value(after: "--tools", in: search), "WebSearch")
    XCTAssertEqual(value(after: "--allowedTools", in: search), "WebSearch,mcp__enigma__lookup")
    for flag in ["-p", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                 "--include-partial-messages", "--verbose"] {
      XCTAssertTrue(search.contains(flag), flag)
    }
    for flag in ["--mcp-config", "--input-format", "--output-format", "--model"] {
      XCTAssertEqual(value(after: flag, in: search), value(after: flag, in: plain), flag)
    }
    XCTAssertFalse(search.contains("--dangerously-skip-permissions"))
    XCTAssertFalse(search.joined(separator: " ").contains("WebFetch"), "WebFetch stays off")
    // Only the tools and their permission list change.
    XCTAssertEqual(search.count, plain.count)
    let changed = search.indices.filter { search[$0] != plain[$0] }.map { plain[$0 - 1] }
    XCTAssertEqual(Set(changed), ["--tools", "--allowedTools", "--system-prompt"])
  }

  func testClaudeCodeArgumentsWithoutSearchUnchanged() {
    let toolbox = RecordingToolbox()
    let arguments = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .high, toolbox: toolbox)
    XCTAssertEqual(arguments, ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .high, toolbox: toolbox,
                                                              providerSearch: nil))
    XCTAssertEqual(value(after: "--tools", in: arguments), "")
    XCTAssertEqual(value(after: "--allowedTools", in: arguments), "mcp__enigma__lookup")
    XCTAssertEqual(value(after: "--system-prompt", in: arguments), ClaudeCodeToolMode.systemPrompt(toolbox))
    XCTAssertTrue(ClaudeCodeToolMode.systemPrompt(toolbox).contains(
      "Use only the Enigma tools. You cannot read local files, run commands, or browse."))
    XCTAssertFalse(arguments.joined(separator: " ").contains("WebSearch"))
  }

  func testClaudeCodeSearchSystemPrompt() throws {
    let toolbox = AssistantToolbox(parts: [RecordingToolbox(), ProviderSearchPart()], requiredTool: nil, extraInstructions: [])
    let arguments = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .automatic, toolbox: toolbox,
                                                    providerSearch: ProviderSearch())
    let prompt = try XCTUnwrap(value(after: "--system-prompt", in: arguments))
    XCTAssertEqual(prompt, ClaudeCodeToolMode.systemPrompt(toolbox, providerSearch: true))
    XCTAssertTrue(prompt.contains("Use only the Enigma tools and WebSearch. You cannot read local files or run commands."))
    XCTAssertFalse(prompt.contains("or browse"), "Browsing would contradict web search")
    // Spec §4's instruction, from the toolbox, before the tools line.
    let instruction = try XCTUnwrap(prompt.range(of: "You can search the web with your web search tool."))
    let tools = try XCTUnwrap(prompt.range(of: "Use only the Enigma tools and WebSearch."))
    XCTAssertLessThan(instruction.lowerBound, tools.lowerBound)
    XCTAssertTrue(prompt.contains("Search at most 5 times."))
    XCTAssertTrue(prompt.contains("Link the pages you rely on."))
    XCTAssertTrue(prompt.contains("ask which city they mean"), "No location: ask which city")
  }

  func testClaudeCodeSearchSystemPromptWithLocation() throws {
    let location = ProviderSearchLocation(city: "Springfield", region: "IL", countryCode: "US", timeZone: "America/Chicago")
    let toolbox = AssistantToolbox(parts: [RecordingToolbox(), ProviderSearchPart(location: location)],
                                   requiredTool: nil, extraInstructions: [])
    let arguments = ClaudeCodeRuntime.toolArguments(model: "sonnet", effort: .automatic, toolbox: toolbox,
                                                    providerSearch: ProviderSearch(location: location))
    let prompt = try XCTUnwrap(value(after: "--system-prompt", in: arguments))
    XCTAssertTrue(prompt.contains(
      "The user's approximate location is Springfield, IL, United States; your web search tool uses it for places and weather near them."))
    XCTAssertFalse(prompt.contains("ask which city they mean"))
    // Claude Code has no location field: the area goes only in the system prompt, never coordinates or the time zone.
    let others = arguments.filter { $0 != prompt }.joined(separator: " ")
    XCTAssertFalse(others.contains("Springfield"))
    XCTAssertFalse(arguments.joined(separator: " ").contains("America/Chicago"))
  }

  func testParserSearchEventsFromFixture() throws {
    var parser = ClaudeCodeStreamParser()
    let events = try parser.consume(Data(contentsOf: CloudSearchFixture.url("claude-code-web-search.jsonl")))
    XCTAssertEqual(events.first { if case .toolsListed = $0 { true } else { false } },
                   .toolsListed(["WebSearch", "mcp__enigma__propose_edit"]))
    XCTAssertEqual(events.filter { $0 == .searchStarted }.count, 2, "Two WebSearch calls")
    let batches = events.compactMap { event -> [WebSearchSource]? in
      if case .searchResults(let sources) = event { sources } else { nil }
    }
    XCTAssertEqual(batches.count, 2)
    XCTAssertTrue(batches.allSatisfy { !$0.isEmpty })
    XCTAssertEqual(batches.first?.first?.title, "Grab Huge Savings Today on Apple MacBook Air From $799")
    XCTAssertTrue(batches.joined().allSatisfy(\.isSafeWebLink))
    // The toolsListed event comes before any search, and the searches before the answer.
    let listed = try XCTUnwrap(events.firstIndex { if case .toolsListed = $0 { true } else { false } })
    let started = try XCTUnwrap(events.firstIndex(of: .searchStarted))
    let text = try XCTUnwrap(events.firstIndex { if case .token = $0 { true } else { false } })
    XCTAssertLessThan(listed, started)
    XCTAssertLessThan(started, text)
    XCTAssertEqual(events.last.map { if case .completed = $0 { true } else { false } }, true)
  }

  /// The searches Claude Code says it ran, on the reply only when it was let search.
  func testClaudeCodeReportsWhatItSearchedFor() async throws {
    let fixture = CloudSearchFixture.url("claude-code-web-search.jsonl")
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      /bin/cat '\(fixture.path)'
      exec /bin/sleep 10
      """)
    func queries(_ request: ChatRequest) async throws -> [SentSearch] {
      try await events(client.stream(request, toolbox: RecordingToolbox())).compactMap {
        if case .activity(.sent(let search)) = $0 { search } else { nil }
      }
    }
    let searched = try await queries(searchRequest())
    XCTAssertEqual(searched, [
      SentSearch(text: "cheapest MacBook Air price US Apple.com starting price", service: .provider(.claudeCode)),
      SentSearch(text: "cheapest MacBook Pro price US starting price Apple", service: .provider(.claudeCode)),
    ])
    let plain = try await queries(request())
    XCTAssertEqual(plain, [])
    // A tool of Enigma's with a query isn't a web search.
    var parser = ClaudeCodeStreamParser()
    let other = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"mcp__enigma__lookup","input":{"query":"mine"}},{"type":"tool_use","id":"u","name":"WebSearch","input":{}}]}}"#
    XCTAssertEqual(try parser.consume(Data((other + "\n").utf8)), [])
  }

  func testParserSkipsMalformedSearchResults() throws {
    var parser = ClaudeCodeStreamParser()
    let start = #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu-9","name":"WebSearch","input":{}}}}"#
    let results = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-9","type":"tool_result","content":"…"}]},"tool_use_result":{"query":"q","results":["A prose summary.",{"tool_use_id":"srvtoolu-1"},{"tool_use_id":"srvtoolu-2","content":"not a list"},{"tool_use_id":"srvtoolu-3","content":[{"title":"Script","url":"javascript:alert(1)"},{"title":"Login","url":"https://user:pass@example.com/"},{"title":"Relative","url":"/path"},{"title":"No URL"},{"title":7,"url":"https://numbers.example/"},{"title":"Good","url":"https://example.com/good"},{"url":"https://untitled.example/page"}]}]}}"#
    let failed = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-9","type":"tool_result","content":"Error","is_error":true}]},"tool_use_result":"Error: API Error: 400"}"#
    // Another tool's result never becomes sources.
    let other = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-other","type":"tool_result","content":"x"}]},"tool_use_result":{"results":[{"content":[{"title":"Mine","url":"https://other.example/"}]}]}}"#
    // An Enigma tool's call is not a search, even with a search-shaped result.
    let mcpStart = #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu-mcp","name":"mcp__enigma__lookup","input":{}}}}"#
    let mcpResult = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-mcp","type":"tool_result","content":"x"}]},"tool_use_result":{"results":[{"content":[{"title":"Tool","url":"https://tool.example/"}]}]}}"#
    let lines = [start, results, failed, other, mcpStart, mcpResult]
    let events = try parser.consume(Data((lines.joined(separator: "\n") + "\n").utf8))
    XCTAssertEqual(events, [
      .searchStarted,
      .searchResults([
        WebSearchSource(title: "numbers.example", url: URL(string: "https://numbers.example/")!),
        WebSearchSource(title: "Good", url: URL(string: "https://example.com/good")!),
        WebSearchSource(title: "untitled.example", url: URL(string: "https://untitled.example/page")!),
      ]),
      .searchResults([]),
      .toolStarted,
    ])
  }

  func testInitWithoutWebSearchIsUnavailable() async throws {
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    let fixture = CloudSearchFixture.url("claude-code-init-without-websearch.jsonl")
    let text = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Too early"}}}"#
    let client = try client(root: root, script: """
      #!/bin/sh
      echo $$ > '\(pidFile.path)'
      /usr/bin/printf '%s\\n' '\(text)'
      /bin/cat '\(fixture.path)'
      exec /bin/sleep 10
      """)
    var received: [ChatEvent] = []
    do {
      for try await event in client.stream(searchRequest(), toolbox: RecordingToolbox()) { received.append(event) }
      XCTFail("Expected web search to be unavailable")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .webSearchUnavailable(.claudeCode))
    }
    XCTAssertFalse(received.contains { if case .token = $0 { true } else { false } }, "No text before the check")
    let pid = try await waitForPID(at: pidFile)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running")

    // Without provider search the same start-up is fine: no WebSearch was asked for.
    let plain = try self.client(root: root, name: "plain", script: """
      #!/bin/sh
      /bin/cat '\(fixture.path)'
      /usr/bin/printf '%s\\n' '{"type":"result","subtype":"success","is_error":false,"result":"Fine"}'
      exec /bin/sleep 10
      """)
    let events = try await events(plain.stream(request(), toolbox: RecordingToolbox()))
    XCTAssertEqual(events.filter { if case .activity = $0 { false } else { true } }, [.token("Fine"), .completed])
  }

  func testClaudeCodeSourcesFromAnswerLinks() async throws {
    let root = try scratchFolder()
    let fixture = CloudSearchFixture.url("claude-code-web-search.jsonl")
    let client = try client(root: root, script: """
      #!/bin/sh
      /bin/cat '\(fixture.path)'
      exec /bin/sleep 10
      """)
    let received = try await events(client.stream(searchRequest(), toolbox: RecordingToolbox()))
    XCTAssertEqual(received.filter { $0 == .activity(.phase(.searching)) }.count, 2)
    let discovered = received.compactMap { event -> [WebSearchSource]? in
      if case .activity(.sourcesDiscovered(let sources)) = event { sources } else { nil }
    }
    XCTAssertEqual(discovered.count, 2)
    let selected = received.compactMap { event -> [WebSearchSource]? in
      if case .activity(.sourcesSelected(let sources)) = event { sources } else { nil }
    }
    XCTAssertEqual(selected.count, 1)
    let sources = try XCTUnwrap(selected.first)
    // The answer's links, in order, as the citations; capped at 8.
    XCTAssertEqual(sources.map(\.url.absoluteString), [
      "https://www.apple.com/macbook-air/",
      "https://9to5mac.com/2026/10/29/you-can-now-spend-between-1999-and-14549-on-a-macbook-pro/",
      "https://www.macprices.net/15-macbook-air/",
      "https://www.macrumors.com/2026/10/28/new-macbook-pro-maxed-out-cost/",
      "https://tech-insider.org/macbook-20-years-history-lineup-prices-2026/",
      "https://appleinsider.com/deals/best-macbook-air-deals",
      "https://www.theapplepost.com/2026/10/28/73731/new-macbook-pro-starts-at-2899-as-apple-opens-pre-orders/",
    ])
    XCTAssertTrue(sources.allSatisfy { !$0.title.isEmpty && $0.isSafeWebLink })
    // Selected before completing, after the last text.
    let selectedIndex = try XCTUnwrap(received.firstIndex { if case .activity(.sourcesSelected) = $0 { true } else { false } })
    XCTAssertEqual(received.last, .completed)
    XCTAssertEqual(selectedIndex, received.count - 2)
    let answer = received.compactMap { if case .token(let text) = $0 { text } else { nil } }.joined()
    XCTAssertTrue(answer.hasSuffix("as-apple-opens-pre-orders/)"), "The closing Sources: list stays in the reply")

    // Without provider search, no search events are reported.
    let plain = try self.client(root: root, name: "plain", script: """
      #!/bin/sh
      /bin/cat '\(fixture.path)'
      exec /bin/sleep 10
      """)
    let plainEvents = try await events(plain.stream(request(), toolbox: RecordingToolbox()))
    XCTAssertFalse(plainEvents.contains { if case .activity(.sourcesSelected) = $0 { true } else { false } })
    XCTAssertFalse(plainEvents.contains(.activity(.phase(.searching))))
  }

  func testClaudeCodeRestartDeliversNothing() async throws {
    let root = try scratchFolder()
    let pidFile = root.appending(path: "pid")
    let inputLog = root.appending(path: "input")
    let initLine = #"{"type":"system","subtype":"init","tools":["WebSearch","mcp__enigma__lookup"]}"#
    let call = #"{"type":"control_request","request_id":"req-call","request":{"subtype":"mcp_message","server_name":"enigma","message":{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"lookup","arguments":{"query":"x"}}}}}"#
    let client = try client(root: root, script: """
      #!/bin/sh
      echo $$ > '\(pidFile.path)'
      /usr/bin/printf '%s\\n' '\(initLine)'
      /usr/bin/printf '%s\\n' '\(call)'
      exec /bin/cat > '\(inputLog.path)'
      """)
    let toolbox = RestartingToolbox()
    do {
      _ = try await events(client.stream(searchRequest(), toolbox: toolbox))
      XCTFail("Expected a restart")
    } catch {
      XCTAssertEqual(error as? ProviderSearchRestart, ProviderSearchRestart())
    }
    XCTAssertEqual(toolbox.callCount, 1)
    let pid = try await waitForPID(at: pidFile)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while kill(pid, 0) == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertNotEqual(kill(pid, 0), 0, "Claude Code kept running after the restart")
    // The restart can stop the script before it opens the log, and then nothing was written either.
    let written = (try? String(contentsOf: inputLog, encoding: .utf8)) ?? ""
    XCTAssertFalse(written.contains("req-call"), "The held-back call is never answered")
    XCTAssertFalse(written.contains("The request was restarted."))
    XCTAssertFalse(written.contains("control_response"))
  }

  func testClaudeCodeFailureAfterSearchKeepsSources() async throws {
    let root = try scratchFolder()
    let lines = [
      #"{"type":"system","subtype":"init","tools":["WebSearch","mcp__enigma__lookup"]}"#,
      #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu-1","name":"WebSearch","input":{}}}}"#,
      #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-1","type":"tool_result","content":"…"}]},"tool_use_result":{"query":"q","results":[{"tool_use_id":"srvtoolu-1","content":[{"title":"Found","url":"https://example.com/found"}]},"Summary."]}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Partly "}}}"#,
      #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Overloaded"}"#,
    ]
    let client = try client(root: root, script: """
      #!/bin/sh
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      exec /bin/sleep 10
      """)
    var received: [ChatEvent] = []
    do {
      for try await event in client.stream(searchRequest(), toolbox: RecordingToolbox()) { received.append(event) }
      XCTFail("Expected the failure")
    } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .server("Overloaded"))
    }
    let found = [WebSearchSource(title: "Found", url: URL(string: "https://example.com/found")!)]
    XCTAssertEqual(received, [
      .activity(.phase(.searching)), .activity(.sourcesDiscovered(found)), .token("Partly"),
      .activity(.sourcesSelected(found)),
    ])
  }

  /// Every search failed (CP0 Q4: the model chose domains it couldn't reach), but the answer still links
  /// pages: the failed search counts, so the links become sources.
  func testClaudeCodeFailedSearchStillSelectsAnswerLinks() async throws {
    let lines = [
      #"{"type":"system","subtype":"init","tools":["WebSearch","mcp__enigma__lookup"]}"#,
      #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu-1","name":"WebSearch","input":{}}}}"#,
      #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu-1","type":"tool_result","content":"Error","is_error":true}]},"tool_use_result":"Error: API Error: 400"}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"See [Example](https://example.com/page)."}}}"#,
      #"{"type":"result","subtype":"success","is_error":false,"result":"See [Example](https://example.com/page)."}"#,
    ]
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      exec /bin/sleep 10
      """)
    let received = try await events(client.stream(searchRequest(), toolbox: RecordingToolbox()))
    XCTAssertEqual(received, [
      .activity(.phase(.searching)), .token("See [Example](https://example.com/page)."),
      .activity(.sourcesSelected([WebSearchSource(title: "example.com", url: URL(string: "https://example.com/page")!)])),
      .completed,
    ])
  }

  /// A CLI whose `init` has no tools list can't be checked; its text is released at the result, once.
  func testClaudeCodeTextWithoutInitToolsIsReleasedAtTheResult() async throws {
    let lines = [
      #"{"type":"system","subtype":"init","model":"claude"}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello "}}}"#,
      #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"there"}}}"#,
      #"{"type":"result","subtype":"success","is_error":false,"result":"Hello there"}"#,
    ]
    let client = try client(root: try scratchFolder(), script: """
      #!/bin/sh
      \(lines.map { "/usr/bin/printf '%s\\n' '\($0)'" }.joined(separator: "\n"))
      exec /bin/sleep 10
      """)
    let received = try await events(client.stream(searchRequest(), toolbox: RecordingToolbox()))
    // Trailing space waits for the text after it, as on the API-key routes.
    XCTAssertEqual(received, [.token("Hello"), .token(" there"), .completed])
  }

  private func searchRequest() -> ChatRequest {
    var request = request()
    request.providerSearch = ProviderSearch()
    return request
  }
}

/// A Messages-like tool whose result the gate held back from a provider-search request (F30).
private final class RestartingToolbox: AgentToolbox, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var callCount: Int { lock.withLock { count } }
  let instructions = "Use lookup for facts."
  let definitions = RecordingToolbox().definitions

  func execute(name: String, arguments: CodexValue) async -> AgentToolResult {
    lock.withLock { count += 1 }
    return AgentToolResult(text: "The request was restarted.", success: false, terminal: true, stop: .restart)
  }
}

private final class SendableDefaults: @unchecked Sendable {
  let value: UserDefaults
  init(_ value: UserDefaults) { self.value = value }
}
