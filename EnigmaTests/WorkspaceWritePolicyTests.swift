import XCTest
@testable import Enigma

final class WorkspaceWritePolicyTests: XCTestCase {
  private var root: URL!
  private var folder: URL!
  private var recovery: URL!
  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    folder = root.appendingPathComponent("Project")
    recovery = root.appendingPathComponent("Recovery")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("before".utf8).write(to: folder.appendingPathComponent("notes.md"))
    try Data("let before = true".utf8).write(to: folder.appendingPathComponent("code.swift"))
  }
  override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

  private func service(_ policy: WorkspaceWritePolicy, failure: (@Sendable (Int) throws -> Void)? = nil) throws -> WorkspaceService {
    try WorkspaceService(selection: .init(attachments: [.select(folder)]), accessLevel: .readWrite,
      journalDirectory: recovery, writePolicy: policy, failureAfterWrite: failure)
  }

  func testCentralClassificationUsesConservativeTypesAndSensitiveNames() {
    for path in ["notes.md", "PLAN.TXT", "checklist", "readme", "notes.markdown"] {
      XCTAssertEqual(WorkspaceWriteClassifier.classify(path: path, data: Data("plain notes".utf8), createdBySpotlight: false), .safeWrite, path)
    }
    for path in ["main.swift", "config.json", "project.pbxproj", "data.csv", "unknown.dat", "AGENTS.md", "secrets.txt", ".settings/notes.md", "config.md", "settings/notes.txt"] {
      XCTAssertEqual(WorkspaceWriteClassifier.classify(path: path, data: Data("plain text".utf8), createdBySpotlight: false), .protectedWrite, path)
    }
    for text in ["{\"setting\":true}", "#!/bin/sh\necho hi", "<?xml version=\"1.0\"?>"] {
      XCTAssertEqual(WorkspaceWriteClassifier.classify(path: "notes.txt", data: Data(text.utf8), createdBySpotlight: false), .protectedWrite)
    }
    XCTAssertEqual(WorkspaceWriteClassifier.classify(path: "scratch.custom", data: Data("app creation".utf8), createdBySpotlight: true), .safeWrite)
    XCTAssertEqual(WorkspaceWriteClassifier.classify(path: "credentials.txt", data: Data("app creation".utf8), createdBySpotlight: true), .protectedWrite)
  }

  func testSafeLocalWritesNeverCheckCloudAndRemainUndoable() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.available(modelID: "codex")))
    try await workspace.apply([.write(path: "notes.md", content: "edited"), .create(path: "checklist.txt", content: "one task")])
    let checks = await audit.checks
    XCTAssertEqual(checks, 0)
    let changes = await workspace.changeSet()
    XCTAssertEqual(changes.count, 2)
    _ = try await workspace.undo(changes)
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("notes.md"), encoding: .utf8), "before")
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("checklist.txt").path))
  }

  func testProtectedLocalEditWaitsForCloudPermissionWithoutWriting() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.available(modelID: "codex")))
    do {
      try await workspace.apply([.write(path: "notes.md", content: "must not partially edit"), .write(path: "code.swift", content: "changed")])
      XCTFail()
    } catch { XCTAssertEqual(error as? FileModeError, .protectedWriteRequiresCloud) }
    let notices = await audit.notices
    XCTAssertEqual(notices, [.cloudRequired(paths: ["code.swift"], modelID: "codex")])
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("notes.md"), encoding: .utf8), "before")
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("code.swift"), encoding: .utf8), "let before = true")
    XCTAssertFalse(FileManager.default.fileExists(atPath: recovery.path))
  }

  func testUnavailableCloudAllowsNoticedLocalFallbackWithSnapshotAndUndo() async throws {
    let audit = WritePolicyAudit()
    let recovery = recovery!
    let workspace = try service(audit.policy(.unavailable(reason: "Codex is offline.")), failure: { _ in
      XCTAssertEqual(WorkspaceJournalStore(directory: recovery).summaries().records.count, 1)
    })
    try await workspace.apply([.write(path: "code.swift", content: "local fallback")])
    let notices = await audit.notices
    XCTAssertEqual(notices, [.localFallback(paths: ["code.swift"], reason: "Codex is offline.")])
    XCTAssertTrue(notices.first!.message.contains("less reliable"))
    _ = try await workspace.undo(await workspace.changeSet())
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("code.swift"), encoding: .utf8), "let before = true")
  }

  func testProtectedFallbackFailureRollsBackEveryAffectedFile() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.unavailable(reason: "No compatible cloud model.")), failure: { count in
      if count == 1 { throw FileModeError.operation("Injected failure") }
    })
    do {
      try await workspace.apply([.create(path: "a.swift", content: "new"), .write(path: "code.swift", content: "changed")])
      XCTFail()
    } catch {}
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.swift").path))
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("code.swift"), encoding: .utf8), "let before = true")
  }

  func testCreatedFileProvenanceSurvivesRestartAndRejectsExternalReplacement() async throws {
    let creator = try service(.cloud)
    try await creator.apply([.create(path: "scratch.custom", content: "app created")])
    _ = await creator.finish()
    let audit = WritePolicyAudit()
    let local = try service(audit.policy(.available(modelID: "codex")))
    try await local.apply([.write(path: "scratch.custom", content: "local edit")])
    let checks = await audit.checks
    XCTAssertEqual(checks, 0)
    _ = await local.finish()
    try Data("external replacement".utf8).write(to: folder.appendingPathComponent("scratch.custom"))
    let reopened = try service(audit.policy(.available(modelID: "codex")))
    do { try await reopened.apply([.write(path: "scratch.custom", content: "no")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .protectedWriteRequiresCloud) }
  }

  func testNewUnknownFilesAndRenameDestinationsCannotBypassProtectedPolicy() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.available(modelID: "codex")))
    try await workspace.apply([.create(path: "scratch.txt", content: "created here")])
    // F39: a new source file needs no Codex, and a new settings file still does.
    try await workspace.apply([.create(path: "new.swift", content: "source")])
    for mutation in [WorkspaceMutation.create(path: "config.json", content: "{}"), .move(from: "scratch.txt", to: "moved.swift"),
      .write(path: "notes.md", content: "{\"config\":true}")] {
      do { try await workspace.apply([mutation]); XCTFail() }
      catch { XCTAssertEqual(error as? FileModeError, .protectedWriteRequiresCloud) }
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("moved.swift").path))
  }

  func testCloudEditsProtectedFilesThroughSameTransactionService() async throws {
    let workspace = try service(.cloud)
    try await workspace.apply([.patch(path: "code.swift", old: "true", new: "false")])
    _ = try await workspace.undo(await workspace.changeSet())
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("code.swift"), encoding: .utf8), "let before = true")
  }

  func testProtectedDeletionChecksCloudPolicyBeforeAskingToDeleteLocally() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.available(modelID: "codex")))
    do {
      try await workspace.apply([.delete(path: "code.swift")], confirm: { _ in
        XCTFail("Cloud permission must precede any local deletion confirmation"); return true
      })
      XCTFail()
    } catch { XCTAssertEqual(error as? FileModeError, .protectedWriteRequiresCloud) }
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("code.swift").path))
  }

  func testCloudSearchLeavesOutSecretFilesAndLocalSearchDoesNot() async throws {
    try Data("API_TOKEN=abc123".utf8).write(to: folder.appendingPathComponent(".env"))
    let cloud = try service(.cloud)
    let searched = try await cloud.searchFiles("token")
    XCTAssertEqual(searched.matches, [])
    XCTAssertEqual(searched.secretFilesSkipped, 1)
    let named = try await cloud.searchFiles(".env")
    XCTAssertEqual(named.matches, [".env"], "Its name still matches")
    let read = try await cloud.readFile(".env")
    XCTAssertEqual(read, "API_TOKEN=abc123", "A file asked for by name can be read")
    let local = try await service(.local(cloudAvailability: { .unavailable(reason: "") }, notice: { _ in })).searchFiles("token")
    XCTAssertEqual(local.matches, [".env:1: API_TOKEN=abc123"])
    XCTAssertEqual(local.secretFilesSkipped, 0)
  }

  func testSettingsThatRunCodeAskOnceEach() async throws {
    try FileManager.default.createDirectory(at: folder.appendingPathComponent(".vscode"), withIntermediateDirectories: true)
    let tasks = folder.appendingPathComponent(".vscode/tasks.json")
    try Data("{}".utf8).write(to: tasks)
    let asked = LockedStrings()
    let refusing = AgentFileTools(workspace: try service(.cloud), confirm: { asked.append("\($0)"); return false })
    func write(_ tools: AgentFileTools, _ text: String) async -> AgentToolResult {
      _ = await tools.execute(name: "read_file", arguments: .object(["path": .string(".vscode/tasks.json")]))
      return await tools.execute(name: "write_file", arguments: .object(["path": .string(".vscode/tasks.json"), "content": .string(text)]))
    }
    let refused = await write(refusing, "[1]")
    XCTAssertFalse(refused.success)
    XCTAssertEqual(try String(contentsOf: tasks, encoding: .utf8), "{}")
    XCTAssertEqual(asked.values, ["\(WorkspaceConfirmation.changeSettings(path: ".vscode/tasks.json"))"])

    let count = LockedStrings()
    let allowing = AgentFileTools(workspace: try service(.cloud), confirm: { count.append($0.path); return true })
    let first = await write(allowing, "[1]"), second = await write(allowing, "[2]")
    XCTAssertTrue(first.success && second.success)
    XCTAssertEqual(try String(contentsOf: tasks, encoding: .utf8), "[2]")
    XCTAssertEqual(count.values, [".vscode/tasks.json"], "Asked once for the task")
    let ordinary = await allowing.execute(name: "create_file", arguments: .object(["path": .string("new.swift"), "content": .string("x")]))
    XCTAssertTrue(ordinary.success)
    XCTAssertEqual(count.values.count, 1)
  }

  /// Every kind of change asks, on either policy, and "no" leaves the file as it was without asking twice.
  func testEveryChangeToASettingsFileAsks() async throws {
    let settings = folder.appendingPathComponent(".zshrc")
    try Data("export A=1".utf8).write(to: settings)
    try Data("a note".utf8).write(to: folder.appendingPathComponent("plain.md"))
    let local = WorkspaceWritePolicy.local(cloudAvailability: { .unavailable(reason: "") }, notice: { _ in })
    let changes: [(WorkspaceMutation, asks: String)] = [
      (.write(path: ".zshrc", content: "x"), ".zshrc"), (.append(path: ".zshrc", content: "x"), ".zshrc"),
      (.patch(path: ".zshrc", old: "A=1", new: "A=2"), ".zshrc"), (.create(path: ".zprofile", content: "x"), ".zprofile"),
      (.create(path: ".zſhenv", content: "x"), ".zſhenv"), (.create(path: ".MCP.json", content: "x"), ".MCP.json"),
      (.move(from: ".zshrc", to: "gone.txt"), ".zshrc"), (.move(from: "plain.md", to: ".envrc"), ".envrc"),
    ]
    for policy in [WorkspaceWritePolicy.cloud, local] {
      for (change, asks) in changes {
        let workspace = try service(policy)
        let asked = LockedStrings()
        for _ in 0..<2 {
          do {
            try await workspace.apply([change], confirm: { asked.append("\($0)"); return false })
            XCTFail("\(change)")
          } catch {}
        }
        XCTAssertEqual(asked.values, ["\(WorkspaceConfirmation.changeSettings(path: asks))"], "\(change)")
      }
    }
    XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "export A=1")
    XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)).intersection([".zprofile", ".envrc", ".MCP.json", "gone.txt"]), [])
  }

  /// Creating, changing, and moving one to or away all ask, on either policy, in the agent card's words.
  func testEveryChangeToAnAgentsInstructionsAsks() async throws {
    let files = FileManager.default
    try Data("Be kind.".utf8).write(to: folder.appendingPathComponent("claude.md"))
    try Data("a note".utf8).write(to: folder.appendingPathComponent("plain.md"))
    for name in ["docs", ".clinerules"] {
      try files.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    let local = WorkspaceWritePolicy.local(cloudAvailability: { .unavailable(reason: "") }, notice: { _ in })
    let changes: [(WorkspaceMutation, asks: String)] = [
      (.write(path: "claude.md", content: "x"), "claude.md"), (.append(path: "claude.md", content: "x"), "claude.md"),
      (.patch(path: "claude.md", old: "kind", new: "rude"), "claude.md"), (.create(path: "Agents.Override.MD", content: "x"), "Agents.Override.MD"),
      (.create(path: "docs/GEMINI.md", content: "x"), "docs/GEMINI.md"), (.create(path: ".clinerules/style.md", content: "x"), ".clinerules/style.md"),
      (.move(from: "claude.md", to: "gone.txt"), "claude.md"), (.move(from: "plain.md", to: "AGENTS.md"), "AGENTS.md"),
    ]
    for policy in [WorkspaceWritePolicy.cloud, local] {
      for (change, asks) in changes {
        let workspace = try service(policy)
        let asked = LockedStrings()
        for _ in 0..<2 {
          do {
            try await workspace.apply([change], confirm: { asked.append("\($0)"); return false })
            XCTFail("\(change)")
          } catch {}
        }
        XCTAssertEqual(asked.values, ["\(WorkspaceConfirmation.changeAgentInstructions(path: asks))"], "\(change)")
      }
    }
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("claude.md"), encoding: .utf8), "Be kind.")
    let allowing = try service(.cloud)
    let asked = LockedStrings()
    for text in ["One.", "Two."] {
      try await allowing.apply([.write(path: "claude.md", content: text)], confirm: { asked.append($0.path); return true })
    }
    XCTAssertEqual(asked.values, ["claude.md"], "Asked once for the task")
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("claude.md"), encoding: .utf8), "Two.")
  }

  func testAnAgentsInstructionsAndASettingsFileHaveTheirOwnCards() {
    let agent = FileConfirmationCard.ask(.changeAgentInstructions(path: "docs/CLAUDE.md"))
    XCTAssertEqual(agent.question, "Change this agent's instructions?")
    XCTAssertEqual(agent.box?.text, "docs/CLAUDE.md")
    XCTAssertEqual(agent.note, "Coding agents follow what it says. Allow it only if you asked for this change.")
    let settings = FileConfirmationCard.ask(.changeSettings(path: ".zshrc"))
    XCTAssertEqual(settings.question, "Change this settings file?")
    XCTAssertEqual(settings.note, "It can make this Mac run commands or decide who gets in. Allow it only if you asked for this change.")
    XCTAssertEqual(settings.place, agent.place)
  }

  func testCloudSearchLeavesOutFoldersOfSecretsButNotAProjectNamedForThem() async throws {
    let secrets = folder.appendingPathComponent("secrets")
    try FileManager.default.createDirectory(at: secrets, withIntermediateDirectories: true)
    try Data("token=abc".utf8).write(to: secrets.appendingPathComponent("prod.txt"))
    let result = try await service(.cloud).searchFiles("token")
    XCTAssertEqual(result.matches, [])
    XCTAssertEqual(result.secretFilesSkipped, 1)
    XCTAssertFalse(WorkspaceWriteClassifier.mayHoldSecrets(path: "/p/password-manager/notes.md", relativePath: "notes.md"))
    XCTAssertTrue(WorkspaceWriteClassifier.mayHoldSecrets(path: "/p/password-manager/passwords.md", relativePath: "passwords.md"))
  }

  func testWhichFilesCanRunCode() {
    for path in ["/Users/x/.zshrc", "/p/.claude/settings.json", "/p/.vscode/tasks.json", "/p/.github/workflows/ci.yml", "/p/.husky/pre-commit",
                 "/Users/x/.ssh/authorized_keys", "/p/.mcp.json", "/p/.envrc", "/Users/x/Library/LaunchAgents/a.plist",
                 "/Users/x/.zſhrc", "/Users/x/.claude.json", "/Users/x/.tcshrc", "/Users/x/.config/fish/conf.d/a.fish",
                 "/p/AGENTS.md", "/p/agents.OVERRIDE.md", "/p/docs/CLAUDE.md", "/p/Claude.local.md", "/p/GEMINI.md", "/p/.github/copilot-instructions.md",
                 "/p/.cursorrules", "/p/.windsurfrules", "/p/.clinerules", "/p/.clinerules/style.md", "/p/.goosehints", "/Users/x/.gitconfig",
                 "/p/.pre-commit-config.yaml", "/p/.claude/worktrees/fix/CLAUDE.md",
                 "/p/.windsurf/rules/style.md", "/p/.gemini/settings.json", "/Users/x/.codex/config.toml", "/p/.github/hooks/start.json",
                 "/p/.github/instructions/all.instructions.md", "/p/.GitHub/Prompts/a.prompt.md", "/p/.github/agents/a.agent.md",
                 "/p/.github/skills/deploy/SKILL.md", "/Users/x/.codex/worktrees/1a2b/app/AGENTS.md"] {
      XCTAssertTrue(WorkspaceWriteClassifier.canRunCode(path: path), path)
    }
    for path in ["/p/main.swift", "/p/.github/README.md", "/p/workflows/ci.yml", "/p/.gitignore", "/p/.claude/worktrees/fix/Sources/main.swift",
                 "/p/.cursor/worktrees/fix/main.swift", "/p/conf.d/a.fish", "/p/Makefile", "/p/package.json", "/p/setup.py",
                 "/p/agents.txt", "/p/README.md", "/p/.windsurf/worktrees/fix/main.swift", "/p/.gemini/worktrees/fix/main.swift",
                 "/Users/x/.codex/worktrees/1a2b/app/main.swift", "/p/.github/ISSUE_TEMPLATE/bug.md", "/p/instructions/setup.md"] {
      XCTAssertFalse(WorkspaceWriteClassifier.canRunCode(path: path), path)
    }
    XCTAssertTrue(WorkspaceWriteClassifier.canRunCode(path: "/p/.claude/worktrees/fix/.vscode/tasks.json"))
  }

  func testPlainTextIsNotSavedAsAnOfficeOrPDFFile() async throws {
    let workspace = try service(.cloud)
    // F39: Word and PDF files are real documents, and the others are saved as Markdown.
    for (name, written, start) in [("report.docx", "report.docx", "PK"), ("report.PDF", "report.PDF", "%PDF"),
                                   ("sheet.xlsx", "sheet.md", "text"), ("photo.png", "photo.md", "text")] {
      let result = await AgentFileTools(workspace: workspace).execute(name: "create_file",
        arguments: .object(["path": .string(name), "content": .string("text")]))
      XCTAssertTrue(result.success, name)
      XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(written)).prefix(start.utf8.count), Data(start.utf8))
      XCTAssertTrue(name == written || !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
    }
    do { try await workspace.apply([.move(from: "notes.md", to: "notes.docx")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .unsupportedNewFile) }
    // Nor written over: a real document can't be read as text, and one that holds text still says which format to use.
    try Data([0x25, 0x50, 0x44, 0x46, 0, 1]).write(to: folder.appendingPathComponent("real.pdf"))
    try Data("text".utf8).write(to: folder.appendingPathComponent("fake.pdf"))
    for path in ["real.pdf", "fake.pdf"] {
      let content: [String: CodexValue] = ["path": .string(path), "content": .string("x")]
      for (name, arguments) in [("write_file", content), ("append_file", content),
                                ("apply_patch", ["path": .string(path), "old_text": .string("text"), "new_text": .string("x")])] {
        let result = await AgentFileTools(workspace: workspace).execute(name: name, arguments: .object(arguments), requireObservedPatch: true)
        XCTAssertFalse(result.success || result.terminal, "\(name) \(path)")
        XCTAssertTrue(result.text.contains(".rtf"), result.text)
      }
    }
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("fake.pdf"), encoding: .utf8), "text")
    for name in ["a.csv", "b.foo", "c.html"] { try await workspace.apply([.create(path: name, content: "text")]) }
    // A real document can still be renamed.
    try Data([0x50, 0x4B, 0, 1]).write(to: folder.appendingPathComponent("old.docx"))
    try await workspace.apply([.move(from: "old.docx", to: "new.docx")])
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("new.docx").path))
  }

  func testRevocationWhileCheckingCloudCannotFallThroughToAWrite() async throws {
    let gate = WritePolicyGate()
    let checking = expectation(description: "Checking cloud metadata")
    let workspace = try service(.local(cloudAvailability: {
      checking.fulfill()
      return await gate.value()
    }, notice: { _ in }))
    let edit = Task { try await workspace.apply([.write(path: "code.swift", content: "must not change")]) }
    await fulfillment(of: [checking], timeout: 3)
    await workspace.revoke()
    await gate.resume()
    do { try await edit.value; XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .inactive) }
    XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("code.swift"), encoding: .utf8), "let before = true")
  }

  func testScopeValidationPrecedesAnyCloudCheck() async throws {
    let audit = WritePolicyAudit()
    let workspace = try service(audit.policy(.available(modelID: "codex")))
    do { try await workspace.apply([.create(path: "../outside.swift", content: "no")]); XCTFail() }
    catch { XCTAssertEqual(error as? FileModeError, .outsideWorkspace) }
    let checks = await audit.checks
    XCTAssertEqual(checks, 0)
  }
}

private actor WritePolicyAudit {
  private(set) var checks = 0
  private(set) var notices: [ProtectedWriteNotice] = []
  nonisolated func policy(_ availability: FileEditingCloudAvailability) -> WorkspaceWritePolicy {
    .local(cloudAvailability: { await self.check(availability) }, notice: { await self.record($0) })
  }
  func check(_ value: FileEditingCloudAvailability) -> FileEditingCloudAvailability { checks += 1; return value }
  func record(_ notice: ProtectedWriteNotice) { notices.append(notice) }
}

private actor WritePolicyGate {
  private var continuation: CheckedContinuation<FileEditingCloudAvailability, Never>?
  private var resumed = false
  func value() async -> FileEditingCloudAvailability {
    if resumed { return .unavailable(reason: "Offline") }
    return await withCheckedContinuation { continuation = $0 }
  }
  func resume() {
    resumed = true
    continuation?.resume(returning: .unavailable(reason: "Offline"))
    continuation = nil
  }
}
