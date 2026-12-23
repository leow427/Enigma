import PDFKit
import XCTest
@testable import Enigma

/// F39 spec §3.3: new files in File Mode, whose `create_file` follows the same types and asks less.
@MainActor
final class SaveFileModeAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  /// File Mode over MyProject with a local model, which can't fall back to Codex without saying so.
  private func tools(_ folders: Folders, notices: LockedStrings = LockedStrings(), asked: LockedStrings = LockedStrings()) throws -> AgentFileTools {
    let policy = WorkspaceWritePolicy.local(cloudAvailability: { .available(modelID: "codex") },
                                            notice: { notice in notice.paths.forEach { notices.append($0) } })
    let workspace = try WorkspaceService(selection: WorkspaceSelection(attachments: [.select(folders.project)]), accessLevel: .readWrite,
                                         journalDirectory: folders.support.appending(path: "Recovery"), writePolicy: policy)
    return AgentFileTools(workspace: workspace, confirm: { asked.append($0.path); return false })
  }

  private func create(_ path: String, _ content: String, with tools: AgentFileTools) async -> AgentToolResult {
    await tools.execute(name: "create_file", arguments: .object(["path": .string(path), "content": .string(content)]))
  }

  private func path(in result: AgentToolResult) throws -> String? {
    try JSONDecoder().decode(CodexValue.self, from: Data(result.text.utf8))["path"].string
  }

  func testOnlyHiddenAgentSecretAndConfigurationNamesNeedAnAnswer() {
    for path in ["main.py", "src/app.swift", "run.sh", "data.csv", "index.html", "README", "notes.md", "unknown.zzz", "Dockerfile"] {
      XCTAssertEqual(WorkspaceWriteClassifier.classifyNewFile(path: path), .safeWrite, path)
    }
    for path in [".envrc", ".gitignore", ".github/workflows/ci.yml", "AGENTS.md", "docs/claude.md", "my-secret.txt", "credentials.json",
                 "passwords.txt", "private-key.txt", "private_key.txt", "config.json", "configuration.yml", "settings.py", "manifest.json",
                 "package.json", "project.yml", "database.sql", "config/app.py", "Settings/main.py"] {
      XCTAssertEqual(WorkspaceWriteClassifier.classifyNewFile(path: path), .protectedWrite, path)
    }
  }

  func testANewSourceFileNeedsNoCodexButChangingOneStillDoes() async throws {
    let folders = try Folders(self)
    let notices = LockedStrings()
    let tools = try tools(folders, notices: notices)
    let created = await create("calc.py", "print(1)", with: tools)
    XCTAssertTrue(created.success, created.text)
    XCTAssertEqual(Folders.text(folders.project.appending(path: "calc.py")), "print(1)")
    XCTAssertEqual(notices.values, [])

    let edited = await tools.execute(name: "append_file", arguments: .object(["path": .string("main.py"), "content": .string("x")]))
    XCTAssertTrue(edited.requiresCloudConsent, edited.text)
    let moved = await tools.execute(name: "move_file", arguments: .object(["from": .string("main.py"), "to": .string("new.py")]))
    XCTAssertTrue(moved.requiresCloudConsent, "A move's destination is new, but what's in it isn't")
    XCTAssertEqual(Folders.text(folders.project.appending(path: "main.py")), "print('theirs')\n")
    let protected = await create("config.json", "{}", with: tools)
    XCTAssertTrue(protected.requiresCloudConsent, protected.text)
    XCTAssertFalse(Folders.exists(folders.project.appending(path: "config.json")))
  }

  func testCreateFileMakesWordAndPDFDocuments() async throws {
    let folders = try Folders(self)
    let tools = try tools(folders)
    for name in ["Cats.docx", "Cats.pdf"] {
      let result = await create(name, "# Cats\n\nThey are **great**.", with: tools)
      XCTAssertTrue(result.success, result.text)
      XCTAssertEqual(try path(in: result), name)
    }
    let word = try NSAttributedString(url: folders.project.appending(path: "Cats.docx"), options: [:], documentAttributes: nil).string
    XCTAssertTrue(word.contains("They are great."), word)
    let pdf = try XCTUnwrap(PDFDocument(url: folders.project.appending(path: "Cats.pdf"))?.string)
    XCTAssertTrue(pdf.contains("They are great."), pdf)
  }

  func testCreateFileSavesLaunchersAndUnmakeableTypesAsMarkdownAndSaysWhichPath() async throws {
    let folders = try Folders(self)
    let tools = try tools(folders)
    for (asked, written) in [("Budget.xlsx", "Budget.md"), ("Setup.command", "Setup.md"), ("Link.webloc", "Link.md")] {
      let result = await create(asked, "text", with: tools)
      XCTAssertTrue(result.success, result.text)
      XCTAssertEqual(try path(in: result), written)
      XCTAssertEqual(Folders.text(folders.project.appending(path: written)), "text")
      XCTAssertFalse(Folders.exists(folders.project.appending(path: asked)))
    }
  }

  func testCreateFileStillNeverOverwrites() async throws {
    let folders = try Folders(self)
    try Data("theirs".utf8).write(to: folders.project.appending(path: "Budget.md"))
    let before = try folders.everything()
    let tools = try tools(folders)
    for name in ["main.py", "Budget.xlsx"] {
      let result = await create(name, "mine", with: tools)
      XCTAssertFalse(result.success)
      XCTAssertEqual(result.text, FileModeError.alreadyExists.localizedDescription, name)
    }
    XCTAssertEqual(try folders.everything(), before)
  }

  func testCreateFileTellsTheModelHowToWriteDocuments() {
    let description = AgentFileTools.definitions(access: .readWrite).first { $0.name == "create_file" }?.description
    XCTAssertEqual(description, "Create a new file in an existing directory; never overwrite a file. "
      + "Write .docx and .pdf content as Markdown; other types are saved exactly as written.")
  }
}
