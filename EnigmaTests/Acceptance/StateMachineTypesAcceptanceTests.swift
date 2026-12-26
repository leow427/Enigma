import XCTest
@testable import Enigma

// The second half of the state machine audit (docs/superpowers/plans/2026-12-26-implicit-state-machines):
// the machines rated fragile or tidy whose wrong state a person could see. Each test failed first.

@MainActor
final class StateMachineTypesAcceptanceTests: XCTestCase {
  /// X3-06: a sign-in that ends minutes later doesn't replace a provider picked since.
  func testAcceptance_X3_06_ALateSignInLeavesTheProviderPickedSince() async throws {
    let root = try scratchFolder()
    let marker = root.appending(path: "signed-in"), program = root.appending(path: "claude")
    try """
      #!/bin/sh
      if [ -e '\(marker.path)' ]; then
        /usr/bin/printf '%s\\n' '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"max"}'
      else
        /usr/bin/printf '%s\\n' '{"loggedIn":false}'
      fi
      """.write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let claudeCode = ClaudeCodeSubscriptionClient(
      runtime: ClaudeCodeRuntime(directory: root.appending(path: "runtime"), executable: { program }), effort: { .automatic })
    let credentials = FixedCredentials(key: "fixture")
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: URLSessionCloudTransport.shared,
                                 cacheDirectory: root.appending(path: "cache"), claudeCode: claudeCode),
      preferences: CloudPreferencesStore(defaults: scratchDefaults()), codexAvailable: { false },
      claudeCode: claudeCode, claudeCodeSignInPollInterval: .milliseconds(20))
    settings.preferredProvider = .openAI
    settings.signInToClaudeCode { _ in true }
    settings.preferredProvider = .gemini
    try Data().write(to: marker)
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while settings.isWaitingForClaudeCodeSignIn, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertEqual(settings.claudeCodeAccount?.email, "person@example.com", "Signed in")
    XCTAssertEqual(settings.preferredProvider, .gemini, "and the provider picked since stays")
  }

  /// F7-18: a model that changes a file, changes it back and changes it again really changes it.
  func testAcceptance_F7_18_AnEditMadeAgainAfterItWasTakenBackIsRun() async throws {
    let root = try scratchFolder(), project = root.appending(path: "Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("Before".utf8).write(to: project.appending(path: "file.txt"))
    let workspace = try WorkspaceService(selection: WorkspaceSelection(attachments: [.select(project)]),
                                         accessLevel: .readWrite, journalDirectory: root.appending(path: "Recovery"))
    func call(_ id: String, _ name: String, _ arguments: String) -> AgentInferenceMessage {
      AgentInferenceMessage(role: "assistant", content: nil, toolCalls: [AgentToolCall(id: id, function: .init(name: name, arguments: arguments))])
    }
    let there = #"{"path":"file.txt","old_text":"Before","new_text":"After"}"#
    let back = #"{"path":"file.txt","old_text":"After","new_text":"Before"}"#
    let inference = ListedFileSteps([
      call("1", "read_file", #"{"path":"file.txt"}"#), call("2", "apply_patch", there), call("3", "apply_patch", back),
      call("4", "apply_patch", there), AgentInferenceMessage(role: "assistant", content: "It says After now.")])
    try await LocalFileAgent(inference: inference).run(
      messages: [], model: LocalModel(id: "fixture", displayName: "Fixture", fileURL: root.appending(path: "model.gguf")),
      tools: AgentFileTools(workspace: workspace)) { _ in }
    let text = try await workspace.readFile("file.txt")
    XCTAssertEqual(text, "After")
  }

  /// F8-10: Check again asks the shell anew, also while a check from before the install still runs.
  func testAcceptance_F8_10_CheckAgainNeverGetsAnAnswerFromBeforeTheInstall() async throws {
    let tool = try scratchFolder().appending(path: "codex")
    try Data("#!/bin/sh\n".utf8).write(to: tool)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    let asked = LockedBox(0), slow = AsyncStream<Void>.makeStream()
    let lookup = LoginShellToolLookup(shell: "/bin/sh") { _, _, _ in
      let isFirst = asked.update { $0 += 1; return $0 == 1 }
      guard isFirst else { return tool.path }
      for await _ in slow.stream { break }
      return ""
    }
    let before = Task { await lookup.resolve("codex") }
    try await waitUntil { asked.value == 1 }
    lookup.forgetNotFound("codex")
    let again = Task { await lookup.resolve("codex") }
    try await Task.sleep(for: .milliseconds(50))
    slow.continuation.finish()
    let found = await again.value
    XCTAssertEqual(found, tool.path)
    _ = await before.value
    XCTAssertEqual(lookup.cachedPath(for: "codex"), tool.path, "and the old answer doesn't replace it")
  }
}

/// The model's steps, in order.
private actor ListedFileSteps: LocalToolInference {
  private var steps: [AgentInferenceMessage]
  init(_ steps: [AgentInferenceMessage]) { self.steps = steps }
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    guard !steps.isEmpty else { throw FileModeError.inactive }
    return steps.removeFirst()
  }
}
