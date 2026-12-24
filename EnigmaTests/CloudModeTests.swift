import Foundation
import XCTest
@testable import Enigma

final class CloudModeTests: XCTestCase {
  func testSSEParserHandlesChunkBoundariesCommentsAndMultipleDataLines() {
    var parser = ServerSentEventParser()
    var events = parser.append(Data("event: message\ndata: first".utf8))
    XCTAssertTrue(events.isEmpty)

    events += parser.append(Data("\ndata: second\n\n: ping\ndata: final\n\n".utf8))

    XCTAssertEqual(events, [
      ServerSentEvent(event: "message", data: "first\nsecond"),
      ServerSentEvent(event: nil, data: "final"),
    ])
  }

  func testOpenAIStreamsResponsesStatelesslyWithStorageDisabled() async throws {
    let credentials = ScreenTestCredentialStore(keys: [.openAI: "openai-secret"])
    let transport = ScreenTestTransport(streamHandler: { _ in
      AsyncThrowingStream { continuation in
        continuation.yield(.response(statusCode: 200))
        continuation.yield(.data(Data("event: response.output_text.delta\ndata: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello\"}\n\n".utf8)))
        continuation.yield(.data(Data("event: response.output_text.delta\ndata: {\"type\":\"response.output_text.delta\",\"delta\":\" cloud\"}\n\nevent: response.completed\ndata: {\"type\":\"response.completed\"}\n\n".utf8)))
        continuation.finish()
      }
    })
    let client = OpenAIResponsesClient(
      credentialStore: credentials,
      transport: transport
    )

    let events = try await collect(client.stream(makeRequest(provider: .openAI)))

    XCTAssertEqual(events, [.token("Hello"), .token(" cloud"), .completed])
    let sentRequest = try XCTUnwrap(transport.streamRequests.first)
    XCTAssertEqual(sentRequest.value(forHTTPHeaderField: "Authorization"), "Bearer openai-secret")
    let body = try XCTUnwrap(sentRequest.httpBody)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(object["instructions"] as? String, ChatResponseStyle.instructions)
    XCTAssertEqual(object["store"] as? Bool, false)
    XCTAssertEqual(object["stream"] as? Bool, true)
    XCTAssertNil(object["previous_response_id"])
    XCTAssertEqual((object["input"] as? [[String: Any]])?.count, 3)
    XCTAssertEqual(object["max_output_tokens"] as? Int, 4_096)
  }

  func testAnthropicStreamsMessagesWithRequiredHeaders() async throws {
    let credentials = ScreenTestCredentialStore(keys: [.anthropic: "anthropic-secret"])
    let transport = ScreenTestTransport(streamHandler: { _ in
      AsyncThrowingStream { continuation in
        continuation.yield(.response(statusCode: 200))
        continuation.yield(.data(Data("event: message_start\ndata: {\"type\":\"message_start\"}\n\nevent: ping\ndata: {\"type\":\"ping\"}\n\nevent: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\nevent: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Claude\"}}\n\nevent: content_block_stop\ndata: {\"type\":\"content_block_stop\",\"index\":0}\n\nevent: message_stop\ndata: {\"type\":\"message_stop\"}\n\n".utf8)))
        continuation.finish()
      }
    })
    let client = AnthropicMessagesClient(
      credentialStore: credentials,
      transport: transport
    )

    let events = try await collect(client.stream(makeRequest(provider: .anthropic)))

    XCTAssertEqual(events, [.token("Claude"), .completed])
    let sentRequest = try XCTUnwrap(transport.streamRequests.first)
    XCTAssertEqual(sentRequest.value(forHTTPHeaderField: "x-api-key"), "anthropic-secret")
    XCTAssertEqual(sentRequest.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    let body = try XCTUnwrap(sentRequest.httpBody)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(object["stream"] as? Bool, true)
    XCTAssertEqual(object["system"] as? String, ChatResponseStyle.instructions)
    XCTAssertEqual(object["max_tokens"] as? Int, 4_096)
  }

  func testMissingCredentialsDoNotStartANetworkRequest() async {
    let transport = ScreenTestTransport()
    let client = OpenAIResponsesClient(
      credentialStore: ScreenTestCredentialStore(),
      transport: transport
    )

    do {
      _ = try await collect(client.stream(makeRequest(provider: .openAI)))
      XCTFail("Expected a missing credential error")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .missingAPIKey(.openAI))
    }
    XCTAssertTrue(transport.streamRequests.isEmpty)
  }

  func testAuthenticationAndRateLimitResponsesAreTyped() async {
    let credentials = ScreenTestCredentialStore(keys: [
      .openAI: "openai-secret",
      .anthropic: "anthropic-secret",
    ])
    let authenticationTransport = ScreenTestTransport(streamHandler: { _ in
      Self.failedStream(statusCode: 401, message: "Invalid key")
    })
    let rateLimitTransport = ScreenTestTransport(streamHandler: { _ in
      Self.failedStream(statusCode: 429, message: "Slow down")
    })

    do {
      _ = try await collect(OpenAIResponsesClient(
        credentialStore: credentials,
        transport: authenticationTransport
      ).stream(makeRequest(provider: .openAI)))
      XCTFail("Expected authentication failure")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .authenticationFailed(.openAI))
    }

    do {
      _ = try await collect(AnthropicMessagesClient(
        credentialStore: credentials,
        transport: rateLimitTransport
      ).stream(makeRequest(provider: .anthropic)))
      XCTFail("Expected rate limiting")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .rateLimited(.anthropic))
    }
  }

  func testPartialOutputIsDeliveredBeforeUnexpectedStreamFailure() async {
    let transport = ScreenTestTransport(streamHandler: { _ in
      AsyncThrowingStream { continuation in
        continuation.yield(.response(statusCode: 200))
        continuation.yield(.data(Data("data: {\"type\":\"response.output_text.delta\",\"delta\":\"Partial\"}\n\n".utf8)))
        continuation.finish()
      }
    })
    let client = OpenAIResponsesClient(
      credentialStore: ScreenTestCredentialStore(keys: [.openAI: "secret"]),
      transport: transport
    )
    var events: [ChatEvent] = []

    do {
      for try await event in client.stream(makeRequest(provider: .openAI)) {
        events.append(event)
      }
      XCTFail("Expected an incomplete stream error")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .streamEndedUnexpectedly)
    }
    XCTAssertEqual(events, [.token("Partial")])
  }

  func testOfflineModelDiscoveryReturnsAnOfflineError() async throws {
    let root = try scratchFolder()
    let catalog = CloudModelCatalog(
      credentialStore: ScreenTestCredentialStore(keys: [.openAI: "secret"]),
      transport: ScreenTestTransport(dataHandler: { _ in
        throw URLError(.notConnectedToInternet)
      }),
      cacheDirectory: root
    )

    do {
      _ = try await catalog.models(for: .openAI)
      XCTFail("Expected an offline error")
    } catch {
      XCTAssertEqual(error as? CloudProviderError, .offline)
    }
  }

  func testModelDiscoveryCacheIsReusedForTwentyFourHours() async throws {
    let root = try scratchFolder()
    let transport = ScreenTestTransport(dataHandler: { _ in
      CloudDataResponse(
        data: Data("{\"data\":[{\"id\":\"gpt-4o-mini\"}]}".utf8),
        statusCode: 200
      )
    })
    let catalog = CloudModelCatalog(
      credentialStore: ScreenTestCredentialStore(keys: [.openAI: "secret"]),
      transport: transport,
      cacheDirectory: root
    )
    let now = Date(timeIntervalSince1970: 1_000)

    let first = try await catalog.models(for: .openAI, now: now)
    let cached = try await catalog.models(
      for: .openAI,
      now: now.addingTimeInterval(23 * 60 * 60)
    )
    let refreshed = try await catalog.models(
      for: .openAI,
      now: now.addingTimeInterval(25 * 60 * 60)
    )

    XCTAssertEqual(first.map(\.id), ["gpt-4o-mini"])
    XCTAssertEqual(cached, first)
    XCTAssertEqual(refreshed, first)
    XCTAssertEqual(transport.dataRequests.count, 2)
  }

  func testCancellingCloudStreamCancelsUnderlyingNetworkStream() async throws {
    let cancellation = LockedBox(false)
    let transport = ScreenTestTransport(streamHandler: { _ in
      AsyncThrowingStream { continuation in
        continuation.yield(.response(statusCode: 200))
        continuation.onTermination = { @Sendable _ in cancellation.update { $0 = true } }
      }
    })
    let client = OpenAIResponsesClient(
      credentialStore: ScreenTestCredentialStore(keys: [.openAI: "secret"]),
      transport: transport
    )
    let request = makeRequest(provider: .openAI)
    let task = Task {
      for try await _ in client.stream(request) {}
    }

    try await waitFor { !transport.streamRequests.isEmpty }
    task.cancel()
    _ = await task.result
    try await waitFor { cancellation.value }

    XCTAssertTrue(cancellation.value)
  }

  func testManualPreferredModelIsPersistedPerProvider() {
    let suiteName = scratchSuite()
    let defaults = UserDefaults(suiteName: suiteName)!
    let preferences = CloudPreferencesStore(defaults: defaults)

    preferences.setPreferredModel("gpt-manual", for: .openAI)
    preferences.setPreferredModel("claude-manual", for: .anthropic)

    XCTAssertEqual(preferences.preferredModel(for: .openAI), "gpt-manual")
    XCTAssertEqual(preferences.preferredModel(for: .anthropic), "claude-manual")
    XCTAssertFalse(
      (defaults.persistentDomain(forName: suiteName) ?? [:]).values
        .contains { ($0 as? String) == "secret" }
    )
  }

  func testDirectProvidersBoundRequestsAndReserveOutputAtSerializationBoundary() async throws {
    for provider in [CloudProviderID.openAI, .anthropic] {
      let transport = ScreenTestTransport(streamHandler: { _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.response(statusCode: 200))
          let event = provider == .openAI ? "response.completed" : "message_stop"
          continuation.yield(.data(Data("data: {\"type\":\"\(event)\"}\n\n".utf8)))
          continuation.finish()
        }
      })
      let registry = CloudProviderRegistry(
        credentialStore: ScreenTestCredentialStore(keys: [provider: "fixture-key"]), transport: transport
      )
      let base = makeRequest(provider: provider)
      let messages = [
        ChatMessage(role: .user, content: String(repeating: "old", count: 70_000)),
        ChatMessage(role: .assistant, content: "old answer"),
      ] + base.messages
      let request = ChatRequest(sessionID: base.sessionID, messages: messages, route: base.route)
      _ = try await collect(registry.provider(for: provider).stream(request))
      let sent = try XCTUnwrap(transport.streamRequests.first?.httpBody)
      let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
      let outgoing = try XCTUnwrap(body[provider == .openAI ? "input" : "messages"] as? [[String: String]])
      XCTAssertEqual(outgoing.map { $0["content"] }, base.messages.map(\.content))
      XCTAssertEqual(outgoing.map { $0["role"] }, ["user", "assistant", "user"])
      XCTAssertEqual(body[provider == .openAI ? "max_output_tokens" : "max_tokens"] as? Int, 4_096)
      XCTAssertEqual(request.messages.count, 5)
    }
  }

  func testDirectProvidersRejectOversizedPromptBeforeNetwork() async {
    for provider in [CloudProviderID.openAI, .anthropic] {
      let transport = ScreenTestTransport()
      let registry = CloudProviderRegistry(
        credentialStore: ScreenTestCredentialStore(keys: [provider: "fixture-key"]), transport: transport
      )
      let base = makeRequest(provider: provider)
      let request = ChatRequest(sessionID: base.sessionID, messages: [
        ChatMessage(role: .user, content: String(repeating: "x", count: 210_000)),
      ], route: base.route)
      do {
        _ = try await collect(registry.provider(for: provider).stream(request))
        XCTFail("Oversized request was accepted")
      } catch { XCTAssertTrue(error is ChatContextError) }
      XCTAssertTrue(transport.streamRequests.isEmpty)
    }
  }

  @MainActor
  func testFreeReplyLabelNamesTheModelThatAnswered() async throws {
    let root = scratchPath()
    let gemini = ScriptedFreeProvider(["gemini-2.5-flash": .fail(CloudProviderError.rateLimited(.gemini))])
    let registry = CloudProviderRegistry(
      credentialStore: ScreenTestCredentialStore(keys: [:]), transport: ScreenTestTransport(),
      free: FreeModelPool(gemini: gemini, apple: nil, models: { ["gemini-2.5-flash", "gemini-3.8-flash"] },
                          allowsGeminiInAuto: { false }, onSwitch: { _ in }))
    let viewModel = LocalChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
      cloudProviders: registry, sessionStore: ChatSessionStore(applicationSupportDirectory: root), nativeToolsEnabled: false)
    viewModel.submitCloud("hello", provider: .free, modelID: "gemini-2.5-flash")
    for _ in 0..<300 where viewModel.isBusy || viewModel.messages.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertEqual(viewModel.messages.last?.origin?.modelName, "Gemini 3.8 Flash")
  }

  @MainActor
  func testAutoCloudSendReachesFreeModelsMarkedAuto() async throws {
    let root = scratchPath()
    let marked = expectation(description: "Free models received the request")
    let registry = CloudProviderRegistry(
      credentialStore: ScreenTestCredentialStore(keys: [:]), transport: ScreenTestTransport(),
      free: ContextCompletionProvider(onRequest: { request in
        XCTAssertTrue(request.route.isAuto)
        marked.fulfill()
      }))
    let viewModel = LocalChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
      cloudProviders: registry, sessionStore: ChatSessionStore(applicationSupportDirectory: root), nativeToolsEnabled: false)
    viewModel.submitAuto("Write a Swift function that parses ISO dates",
      cloud: AutoRouter.CloudConfiguration(provider: .free, modelID: "gemini-3.8-flash"))
    await fulfillment(of: [marked], timeout: 2)
  }

  @MainActor
  func testCloudTrimmingPreservesStoredTranscriptForEveryProvider() async throws {
    for provider in CloudProviderID.allCases {
      let root = scratchPath()
      let store = ChatSessionStore(applicationSupportDirectory: root)
      let original = [
        ChatMessage(role: .user, content: "old"),
        ChatMessage(role: .assistant, content: "old reply"),
        // F35: past every route's 65,536-token cap at about three bytes a token.
        ChatMessage(role: .user, content: String(repeating: "big", count: 70_000)),
        ChatMessage(role: .assistant, content: "big reply"),
      ]
      try store.save([ChatSession(messages: original)])
      let persistedOriginal = store.load()[0].messages
      // The summary comes back empty, so turns are dropped and the message is sent.
      let ended = expectation(description: "Summary, then the message")
      ended.expectedFulfillmentCount = 2
      let sent: @Sendable (ChatRequest) -> Void = { request in
        let contents = request.messages.map(\.content)
        XCTAssertTrue(contents == ["current"] || contents.count == 1 && contents[0].hasPrefix(ChatCompactor.instruction), "\(contents.count)")
        ended.fulfill()
      }
      let transport = ScreenTestTransport(streamHandler: { _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.response(statusCode: 200))
          let event = provider == .openAI ? "response.completed" : "message_stop"
          continuation.yield(.data(Data("data: {\"type\":\"\(event)\"}\n\n".utf8)))
          continuation.finish()
          ended.fulfill()
        }
      })
      let registry = CloudProviderRegistry(
        // Free models run on the Gemini key (F34).
        credentialStore: ScreenTestCredentialStore(keys: [provider == .free ? .gemini : provider: "fixture-key"]),
        transport: transport,
        chatGPT: ContextCompletionProvider(onRequest: sent),
        claudeCode: ContextCompletionProvider(onRequest: sent)
      )
      let viewModel = LocalChatViewModel(
        engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
        cloudProviders: registry, sessionStore: store
      )
      viewModel.selectSession(id: store.load()[0].id)
      var draft = "current"
      // Free models only send a model that is set up (F34).
      viewModel.submitCloud(draft, provider: provider, modelID: provider == .free ? "gemini-3.8-flash" : "manual",
                            onAccepted: { draft = "" })
      // F35 CP3: compaction is tried first, so acceptance is async.
      await fulfillment(of: [ended], timeout: 2)
      XCTAssertEqual(draft, "")
      await viewModel.sessionWriter.waitForPendingWrites()
      XCTAssertEqual(Array(store.load()[0].messages.prefix(4)), persistedOriginal)
      XCTAssertEqual(store.load()[0].messages.count, 6)
      XCTAssertNotNil(viewModel.contextNotice)
      XCTAssertNil(store.load()[0].summary, "Nothing was summarized")
    }
  }

  private func makeRequest(provider: CloudProviderID) -> ChatRequest {
    ChatRequest(
      sessionID: UUID(),
      messages: [
        ChatMessage(role: .user, content: "Previous question"),
        ChatMessage(role: .assistant, content: "Previous answer"),
        ChatMessage(role: .user, content: "Current question"),
      ],
      route: Route(
        mode: .cloud,
        providerID: provider.rawValue,
        modelID: provider == .openAI ? "gpt-test" : "claude-test",
        usesNetwork: true
      )
    )
  }

  private func collect(
    _ stream: AsyncThrowingStream<ChatEvent, Error>
  ) async throws -> [ChatEvent] {
    var events: [ChatEvent] = []
    for try await event in stream { events.append(event) }
    return events
  }

  private static func failedStream(
    statusCode: Int,
    message: String
  ) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    AsyncThrowingStream { continuation in
      continuation.yield(.response(statusCode: statusCode))
      continuation.yield(.data(Data("{\"error\":{\"message\":\"\(message)\"}}".utf8)))
      continuation.finish()
    }
  }

}

private struct ContextCompletionProvider: ChatProvider {
  let onRequest: @Sendable (ChatRequest) -> Void

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    onRequest(request)
    return AsyncThrowingStream { $0.yield(.completed); $0.finish() }
  }
}
