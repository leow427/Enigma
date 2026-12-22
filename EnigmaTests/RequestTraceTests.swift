import Foundation
import XCTest
@testable import Enigma

@MainActor
final class RequestTraceTests: XCTestCase {
  private var directory: URL!
  private var log: EnigmaLog!

  override func setUp() async throws {
    directory = FileManager.default.temporaryDirectory.appending(path: "RequestTrace-\(UUID())")
    log = EnigmaLog(directory: directory.appending(path: "logs"), writesFile: true)
  }

  override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

  private var finished: [String] {
    log.text().split(separator: "\n").map(String.init).filter { $0.contains("Request finished") }
  }

  func testTheLineHasFixedWordsAndTimesOnly() {
    var now = ContinuousClock.now
    let trace = RequestTrace(requestID: UUID(), now: { now })
    trace.mark(.waited)
    now += .milliseconds(38)
    trace.mark(.prepared)
    now += .milliseconds(2_172)
    trace.mark(.firstText)
    now += .milliseconds(6_910)
    trace.mark(.firstText)
    let route = Route(mode: .cloud, providerID: CloudProviderID.openAI.rawValue, modelID: "MARKER", usesNetwork: true)
    XCTAssertEqual(trace.finish(.failed, error: CloudProviderError.requestFailed(statusCode: 429, message: "MARKER"),
                                route: route, messageCount: 12),
      "Request finished: route=cloud-\(CloudProviderID.openAI.rawValue) end=failed error=requestFailed-429 "
        + "waited=0 prepared=38 firstText=2210 total=9120 messages=12")
    let local = Route(mode: .local, providerID: "MARKER", modelID: "MARKER", usesNetwork: false)
    XCTAssertEqual(RequestTrace(requestID: UUID(), now: { now }).finish(.ok, route: local, messageCount: 2),
                   "Request finished: route=local end=ok total=0 messages=2")
    XCTAssertEqual(RequestTrace(requestID: UUID(), now: { now })
      .finish(.failed, error: URLError(.timedOut), route: local, messageCount: 0),
      "Request finished: route=local end=failed error=NSURLErrorDomain--1001 total=0 messages=0")
  }

  func testNoErrorsTextIsInItsCategory() {
    let marker = "MARKER"
    let errors: [(any Error, String)] = [
      (CloudProviderError.unsupportedModel(.openAI, modelID: marker), "unsupportedModel"),
      (CloudProviderError.requestFailed(statusCode: 500, message: marker), "requestFailed-500"),
      (CloudProviderError.providerMessage(marker), "providerMessage"), (CodexError.refused(marker), "codex-refused"),
      (CodexError.server(marker), "codex-server"),
      (CodexError.fileModePreparationFailed(3), "codex-fileModePreparationFailed-3"),
      (ClaudeCodeError.exited(2, marker), "claude-exited-2"),
      (ClaudeCodeError.server(marker), "claude-server"),
      (LocalInferenceError.bridgeFailure(marker), "localModelFailure"),
      (LocalModelCatalogError.invalidManifest(marker), "catalogue-invalidManifest"),
      (FileModeError.operation(marker), "files-operation"),
      (WebSearchError.requestFailed(503), "search-requestFailed-503"),
      (ScreenRequestError.textOnlyModel, "screen-textOnlyModel"),
      (ChatContextError.oversizedPrompt(inputLimit: 9), "context-oversizedPrompt"),
      (AgentToolError.invalidResponse(marker), "tools-invalidResponse"),
      (MessagesError.ambiguousRecipient(marker, candidates: [marker]), "messages-ambiguousRecipient"),
      (ScreenCaptureError.imageTooLarge, "capture-imageTooLarge"),
      (NativeToolsError.messageTextStays, "messageTextStays"),
      (NSError(domain: "Domain", code: 4, userInfo: [NSLocalizedDescriptionKey: marker, NSFilePathErrorKey: marker]), "Domain 4"),
    ]
    for (error, category) in errors {
      XCTAssertEqual(EnigmaLog.category(for: error), category)
      log.record("Something failed", error: error)
    }
    XCTAssertFalse(log.text().contains(marker), log.text())
  }

  func testAStoppedRequestIsLoggedOnceEvenWhenItsTaskEndsLater() async throws {
    let stream = AsyncThrowingStream<String, Error>.makeStream()
    let engine = OneReplyEngine(model: LocalModel(id: "secret plan", displayName: "Secret Plan",
      fileURL: URL(fileURLWithPath: "/tmp/Secret Plan.gguf")), reply: stream.stream)
    let chat = LocalChatViewModel(engine: engine,
      sessionStore: ChatSessionStore(applicationSupportDirectory: directory), log: log)
    await chat.refreshInstalledModel()
    chat.submit("PROMPT-MARKER")
    stream.continuation.yield("REPLY-MARKER")
    await waitUntil { chat.hasReceivedResponse }
    let task = try XCTUnwrap(chat.stopStreaming())
    XCTAssertEqual(finished.count, 1)
    stream.continuation.finish(throwing: LocalInferenceError.bridgeFailure("FAILURE-MARKER"))
    await task.value
    XCTAssertEqual(finished.count, 1, log.text())
    XCTAssertNotNil(finished[0].wholeMatch(of:
      /\S+ Request finished: route=local end=stopped waited=\d+ prepared=\d+ firstText=\d+ total=\d+ messages=2/), finished[0])
    XCTAssertTrue(log.text().contains("Request started: Local · imported model"), log.text())
    XCTAssertFalse(log.text().localizedCaseInsensitiveContains("secret") || log.text().contains("MARKER"), log.text())
  }

  func testTheLineSaysHowTheRequestReallyEnded() async throws {
    // A reply that finished, and one cancelled without a Stop, such as by the provider.
    for (failure, end) in [(nil, "ok"), (CancellationError(), "interrupted")] as [((any Error)?, String)] {
      let stream = AsyncThrowingStream<String, Error>.makeStream()
      let chat = await makeChat(reply: stream.stream)
      chat.submit("Hello")
      stream.continuation.yield("Hi")
      await waitUntil { chat.hasReceivedResponse }
      stream.continuation.finish(throwing: failure)
      await waitUntil { !chat.isBusy }
      XCTAssertEqual(finished.last?.contains(" end=\(end) "), true, log.text())
    }
    XCTAssertEqual(finished.count, 2)
    let empty = await makeChat(reply: AsyncThrowingStream { $0.finish() })
    empty.submit("Hello")
    await waitUntil { !empty.isBusy }
    XCTAssertEqual(finished.last?.contains(" end=failed error=emptyReply "), true, log.text())
  }

  func testAFailedCompactIsNotLoggedAsOK() async throws {
    let store = ChatSessionStore(applicationSupportDirectory: directory)
    var session = ChatSession(title: "Long")
    for turn in 0..<4 {
      session.append(ChatMessage(role: .user, content: "Question \(turn)"))
      session.append(ChatMessage(role: .assistant, content: "Answer \(turn)"))
    }
    try store.save([session])
    let chat = await makeChat(reply: AsyncThrowingStream { $0.finish(throwing: LocalInferenceError.bridgeFailure("MARKER")) })
    chat.selectSession(id: session.id)
    await chat.compactNow(route: Route(mode: .local, providerID: "local", modelID: "model", usesNetwork: false))
    XCTAssertEqual(chat.contextNotice, LocalChatViewModel.summaryFailed)
    XCTAssertEqual(finished.count, 1, log.text())
    XCTAssertEqual(finished.first?.contains("Request finished: kind=compact route=local end=failed "), true, log.text())
  }

  func testARefusalIsNotARequest() async {
    let chat = LocalChatViewModel(engine: OneReplyEngine(model: nil, reply: AsyncThrowingStream { $0.finish() }),
      sessionStore: ChatSessionStore(applicationSupportDirectory: directory), log: log)
    chat.submitNative("Hello", route: Route(mode: .local, providerID: "local", modelID: "missing", usesNetwork: false),
                      plan: chat.nativeToolPlan(for: ComposerCommands("Hello")))
    XCTAssertEqual(chat.state, .failed(LocalInferenceError.noModelInstalled.localizedDescription))
    XCTAssertTrue(log.text().contains("A request was refused"), log.text())
    XCTAssertEqual(finished, [])
  }

  private func makeChat(reply: AsyncThrowingStream<String, Error>) async -> LocalChatViewModel {
    let model = LocalModel(id: "model", displayName: "Model", fileURL: URL(fileURLWithPath: "/tmp/model.gguf"))
    let chat = LocalChatViewModel(engine: OneReplyEngine(model: model, reply: reply),
      sessionStore: ChatSessionStore(applicationSupportDirectory: directory), log: log)
    await chat.refreshInstalledModel()
    return chat
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(condition())
  }
}

private struct OneReplyEngine: ScriptedLocalEngine {
  let model: LocalModel?
  let reply: AsyncThrowingStream<String, Error>
  func download(_ descriptor: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.unknownInstalledModel
  }
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { model }
  func installedModels() async -> [LocalModel] { model.map { [$0] } ?? [] }
  func selectModel(id: String) async throws {}
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> { reply }
  func unload() async {}
}
