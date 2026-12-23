import XCTest
@testable import Enigma

/// F39 spec §3.2 and §3.3: the `save_file` tool, through a whole chat request with a scripted model.
@MainActor
final class SaveToolAcceptanceTests: XCTestCase {
  private typealias Folders = SaveTestFolders

  private func chat(_ calls: [(String, String)], folders: Folders? = nil) async throws -> SaveTestChat {
    let steps = calls.map { NativeScriptedInference.Step.call($0.0, $0.1) } + [.text("Done.")]
    return await SaveTestChat(try folders ?? Folders(self), self, steps: steps)
  }

  /// A chat whose earlier message carried MyProject with Read & Edit.
  private func chatWithProject(_ calls: [(String, String)]) async throws -> SaveTestChat {
    let steps = [.text("A project.")] + calls.map { NativeScriptedInference.Step.call($0.0, $0.1) } + [.text("Done.")]
    let chat = await SaveTestChat(try Folders(self), self, steps: steps)
    try await chat.sendFiles([chat.folders.project])
    return chat
  }

  // MARK: Being asked for a file

  func testAskingForAFileSavesItAndShowsACard() async throws {
    let chat = try await chat([SaveTestChat.save("random_numbers.py", "import random\n")])
    try await chat.ask("write me a python file that picks two random numbers")
    XCTAssertEqual(Folders.text(chat.folders.enigma.appending(path: "random_numbers.py")), "import random\n")
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["Saved random_numbers.py in Documents › Enigma."])
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    XCTAssertEqual(card.title, "Saved random_numbers.py")
    XCTAssertEqual(card.details, ["In Documents › Enigma"])
    XCTAssertEqual(card.actions, [.open, .showInFinder, .undo])
    XCTAssertEqual(try chat.reply.content, "Done.")
    XCTAssertNil(chat.folders.saves.approval, "It never asks in Enigma's folder")
  }

  func testTwoFilesInOneReplyHaveACardEach() async throws {
    let chat = try await chat([SaveTestChat.save("a.py"), SaveTestChat.save("b.py", folder: "tests")])
    try await chat.ask()
    XCTAssertEqual(try chat.reply.saveCards?.map(\.title), ["Saved a.py", "Saved b.py"])
    XCTAssertEqual(try chat.reply.saveCards?.last?.details, ["In Documents › Enigma › tests"])
  }

  func testAWordDocumentCanBeAskedForInWords() async throws {
    let chat = try await chat([SaveTestChat.save("Cats.docx", "# Cats\n\nThey are great.")])
    try await chat.ask("write me an essay about cats as a Word document")
    let url = chat.folders.enigma.appending(path: "Cats.docx")
    XCTAssertEqual(try NSAttributedString(url: url, options: [:], documentAttributes: nil).string.contains("They are great."), true)
  }

  func testSavingTheSameNameAgainReplacesIt() async throws {
    let folders = try Folders(self)
    let chat = await SaveTestChat(folders, self, steps: [
      .call("save_file", SaveTestChat.save("random_numbers.py", "two").1), .text("Done."),
      .call("save_file", SaveTestChat.save("random_numbers.py", "three").1), .text("Done.")])
    try await chat.ask("make it a file")
    try await chat.ask("now make it add three numbers")
    XCTAssertEqual(Folders.names(in: folders.enigma), ["random_numbers.py"])
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "random_numbers.py")), "three")
    let card = try XCTUnwrap(chat.reply.saveCards?.first)
    await chat.model.perform(.undo, onSaveCard: card.id)
    XCTAssertEqual(Folders.text(folders.enigma.appending(path: "random_numbers.py")), "two")
    XCTAssertEqual(chat.cards.last?.title, "Restored the earlier random_numbers.py")
  }

  // MARK: What the model is told

  func testTheModelIsToldWhenAFileBecameMarkdown() async throws {
    let chat = try await chat([SaveTestChat.save("Budget.xlsx", "| Rent |"), SaveTestChat.save("Setup.command", "ls")])
    try await chat.ask()
    let results = await chat.toolResults()
    XCTAssertEqual(results, [
      "Saved as Budget.md in Documents › Enigma: Enigma can't make .xlsx files. Tell the user it was saved as Markdown.",
      "Saved as Setup.md in Documents › Enigma: Enigma doesn't save .command files, because they can run when opened. "
        + "Tell the user it was saved as Markdown.",
    ])
    XCTAssertEqual(try chat.reply.saveCards?.map(\.details), [
      ["In Documents › Enigma", "Enigma can't make .xlsx files."],
      ["In Documents › Enigma", "Enigma doesn't save .command files, because they can run when opened."],
    ])
  }

  func testARefusedSaveTellsTheModelWhyAndSavesNothing() async throws {
    let chat = try await chat([SaveTestChat.save("a.py", folder: "one/two")])
    let before = try chat.folders.everything()
    try await chat.ask()
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["Enigma can save into one new folder at most."])
    XCTAssertEqual(try chat.folders.everything(), before)
  }

  func testDeniedAccessTellsTheModelTheSameAsTheCard() async throws {
    let folders = try Folders(self)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.documents.path)
    let chat = try await chat([SaveTestChat.save("a.py")], folders: folders)
    try await chat.ask()
    let results = await chat.toolResults()
    XCTAssertTrue(results.first?.hasPrefix("Enigma can't save to Documents › Enigma.") == true, "\(results)")
    XCTAssertEqual(try chat.reply.saveCards?.first?.actions, [.chooseFolder])
  }

  // MARK: Who gets the tool

  func testCapableModelsGetTheToolHereAndInTheCloud() async throws {
    let folders = try Folders(self)
    let (name, arguments) = SaveTestChat.save("cloud.py")
    let provider = NativeToolProvider(steps: [[.call(name, arguments), .token("Done.")]])
    let chat = await SaveTestChat(folders, self, steps: [.text("Hi.")], cloud: provider)
    try await chat.ask("Hello")
    let offered = await chat.inference.requests.last?.tools ?? []
    XCTAssertTrue(offered.contains("save_file"), "\(offered)")
    try await chat.ask("Save it", route: NativeToolRequestTests.cloudRoute)
    XCTAssertTrue(provider.toolNames.values.contains("save_file"))
    XCTAssertEqual(Folders.names(in: folders.enigma), ["cloud.py"])
  }

  func testTheToolIsLeftOutWhenFilesOrAScreenshotAreAttached() async throws {
    let inputs = { (files: Bool, screenshot: Bool) in
      NativeToolPlan.Inputs(typed: ComposerCommands("Save it"), hasSelection: false, hasFiles: files, hasScreenshot: screenshot,
                            searchesAutomatically: false)
    }
    XCTAssertEqual(NativeToolPlan.make(inputs(true, false)), .empty)
    XCTAssertEqual(NativeToolPlan.make(inputs(false, true)), .empty)

    let chat = await SaveTestChat(try Folders(self), self, steps: [.text("A project."), .text("Hi.")])
    try await chat.sendFiles([chat.folders.project])
    let withFiles = await chat.inference.requests.last?.tools ?? []
    XCTAssertTrue(withFiles.contains("create_file") && !withFiles.contains("save_file"), "\(withFiles)")
    try await chat.ask("Hello")
    let without = await chat.inference.requests.last?.tools ?? []
    XCTAssertTrue(without.contains("save_file"), "\(without)")
  }

  /// The model may only add files: nothing it gets with `save_file` lists, reads, changes or deletes one.
  func testTheModelGetsNoOtherFileTool() async throws {
    let chat = await SaveTestChat(try Folders(self), self, steps: [.text("Hi.")])
    try await chat.ask("Hello")
    let tools = Set(await chat.inference.requests.last?.tools ?? [])
    XCTAssertTrue(tools.contains("save_file"))
    XCTAssertTrue(tools.isDisjoint(with: AgentFileTools.definitions(access: .readWrite).map(\.name)), "\(tools)")
  }

  // MARK: In an attached folder

  func testAnOrdinaryNewFileIsSavedInTheProjectWithoutAsking() async throws {
    let chat = try await chatWithProject([SaveTestChat.save("calc.py")])
    try await chat.ask()
    XCTAssertEqual(Folders.text(chat.folders.project.appending(path: "calc.py")), "print(4)")
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["Saved calc.py in MyProject."])
    XCTAssertEqual(try chat.reply.saveCards?.first?.details, ["In MyProject"])
    XCTAssertFalse(Folders.exists(chat.folders.enigma))
  }

  func testAProtectedNewFileWaitsForCreate() async throws {
    let chat = try await chatWithProject([SaveTestChat.save("config.json", "{}")])
    let file = chat.folders.project.appending(path: "config.json")
    let approval = try await chat.askUntilApproval()
    XCTAssertEqual(approval.title, "Create config.json in MyProject?")
    XCTAssertEqual(approval.detail, "config.json")
    XCTAssertFalse(Folders.exists(file), "Nothing is written before the answer")
    chat.folders.saves.answer(true, to: approval.id)
    try await chat.finish()
    XCTAssertEqual(Folders.text(file), "{}")
    XCTAssertNil(chat.folders.saves.approval)
  }

  func testDontCreateWritesNothingAndTellsTheModel() async throws {
    let chat = try await chatWithProject([SaveTestChat.save("config.json", "{}", folder: "app")])
    let before = try chat.folders.everything()
    let approval = try await chat.askUntilApproval()
    XCTAssertEqual(approval.detail, "app/config.json")
    chat.folders.saves.answer(false, to: approval.id)
    try await chat.finish()
    XCTAssertEqual(try chat.folders.everything(), before)
    let results = await chat.toolResults()
    XCTAssertEqual(results, ["The user didn't allow creating app/config.json in MyProject."])
    XCTAssertNil(try chat.reply.saveCards)
  }

  func testStopWhileAskingWritesNothing() async throws {
    let chat = try await chatWithProject([SaveTestChat.save("config.json", "{}")])
    let before = try chat.folders.everything()
    let approval = try await chat.askUntilApproval()
    await chat.model.stopStreaming()?.value
    try await chat.finish()
    XCTAssertNil(chat.folders.saves.approval, "The card goes")
    chat.folders.saves.answer(true, to: approval.id)
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(try chat.folders.everything(), before, "A late Create does nothing")
  }

  func testAProtectedNameNeverAsksInEnigmasFolder() async throws {
    let chat = try await chat([SaveTestChat.save("config.json", "{}")])
    try await chat.ask()
    XCTAssertEqual(Folders.names(in: chat.folders.enigma), ["config.json"])
  }

  func testTheActivityLineSaysSavingFile() async throws {
    let chat = try await chat([SaveTestChat.save("a.py")])
    try await chat.ask()
    let activity = try XCTUnwrap(chat.reply.activity)
    let steps = AssistantActivityView.steps(activity).map(\.phase.label)
    XCTAssertTrue(steps.contains("Saving file…"), "\(steps)")
  }
}
