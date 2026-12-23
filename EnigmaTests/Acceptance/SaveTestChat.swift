import XCTest
@testable import Enigma

/// A chat over `SaveTestFolders`, whose model answers from a script and never goes online.
@MainActor
final class SaveTestChat {
  let folders: SaveTestFolders
  let model: LocalChatViewModel
  let inference: NativeScriptedInference
  private struct TimedOut: LocalizedError { let errorDescription: String? }

  init(_ folders: SaveTestFolders, _ test: XCTestCase, steps: [NativeScriptedInference.Step] = [],
       small: Bool = false, cloud: NativeToolProvider? = nil, log: EnigmaLog = .shared) async {
    self.folders = folders
    inference = NativeScriptedInference(steps: steps)
    let provider = cloud ?? NativeToolProvider(steps: [])
    let settings = WebSearchSettings.offline(defaults: folders.defaults)
    settings.automaticallySearch = false
    model = LocalChatViewModel(
      engine: NativeTestEngine(model: small ? NativeToolRequestTests.unflaggedModel : NativeToolRequestTests.flaggedModel),
      selectionEditingSettings: SelectionEditingSettings(defaults: folders.defaults),
      replaceSelection: { _, _, _ in true },
      files: folders.files,
      toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: folders.defaults)),
      messagesAccess: { throw MessagesError.fullDiskAccessRequired },
      localToolRuntime: { _ in true },
      fileInference: inference,
      fileCloudAvailability: { .unavailable(reason: "Offline") },
      cloudProviders: CloudProviderRegistry(openAI: provider, anthropic: provider, chatGPT: provider, gemini: provider, claudeCode: provider),
      webSearch: NativeSearchProvider(results: []),
      searchSettings: settings,
      sessionStore: ChatSessionStore(applicationSupportDirectory: folders.support),
      nativeToolsEnabled: true,
      nativeWebSearchProviders: [],
      writesTitles: false,
      log: log)
    model.saves = folders.saves
    await model.refreshInstalledModel()
    test.addTeardownBlock { @MainActor [model] in
      await model.stopStreaming()?.value
      await model.sessionWriter.waitForPendingWrites()
    }
  }

  static func save(_ name: String, _ content: String = "print(4)", folder: String? = nil) -> (String, String) {
    var fields = ["name": name, "content": content]
    fields["folder"] = folder
    return ("save_file", String(decoding: try! JSONEncoder().encode(fields), as: UTF8.self))
  }

  func wait(for what: String, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
      guard ContinuousClock.now < deadline else { throw TimedOut(errorDescription: "Timed out waiting for \(what)") }
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  func start(_ prompt: String, route: Route = NativeToolRequestTests.localRoute) {
    model.submitNative(prompt, route: route, plan: model.nativeToolPlan(for: ComposerCommands(prompt)))
  }

  func finish() async throws { try await wait(for: "the reply to end") { model.activeRequest == nil && !model.isBusy } }

  func ask(_ prompt: String = "Save that as a file", route: Route = NativeToolRequestTests.localRoute) async throws {
    start(prompt, route: route)
    try await finish()
  }

  /// Asks, and waits for the card about a protected new file. Fails if the reply ends without asking.
  func askUntilApproval(_ prompt: String = "Save that as a file") async throws -> SaveApproval {
    start(prompt)
    try await wait(for: "the approval card") { folders.saves.approval != nil || (model.activeRequest == nil && !model.isBusy) }
    return try XCTUnwrap(folders.saves.approval, "The reply ended without asking")
  }

  /// Sends a message with these attached, as **+** and Send do. The next scripted step answers it.
  func sendFiles(_ urls: [URL], prompt: String = "What is in here?") async throws {
    folders.files.restoreSelection(nil)
    try folders.files.attach(urls)
    model.submitFiles(prompt, mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await finish()
  }

  var reply: ChatMessage { get throws { try XCTUnwrap(model.messages.last { $0.role == .assistant }) } }
  var cards: [SaveCard] { model.messages.flatMap { $0.saveCards ?? [] } }

  /// What the model read back from its tool calls in the last request. A local model gets them as JSON.
  func toolResults() async -> [String] {
    let contents = await inference.requests.last?.messages.filter { $0.role == "tool" }.compactMap(\.content) ?? []
    return contents.map { (try? JSONDecoder().decode(CodexValue.self, from: Data($0.utf8)))?["result"].string ?? $0 }
  }
}
