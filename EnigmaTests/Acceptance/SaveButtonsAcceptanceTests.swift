import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// F39 spec §1, §3.3 and §6 in the app's own window: the buttons, the menu, the cards and the Settings
/// row. These show windows, so they run on GitHub, not on the owner's Mac.
@MainActor
final class SaveButtonsAcceptanceTests: XCTestCase {
  private typealias Fixture = EnigmaMainWindowTests.Fixture
  private typealias Host = EnigmaMainWindowTests.Host

  private struct Window {
    let folders: SaveTestFolders
    let fixture: Fixture
    let host: Host
    @MainActor func names() -> [String] { SaveTestFolders.names(in: folders.enigma) }
    @MainActor func click(_ control: String, file: StaticString = #filePath, line: UInt = #line) async throws {
      try await waitForControlToSettle(control, in: host.view, file: file, line: line)
      try await clickTestControl(control, in: host.view, file: file, line: line)
    }
  }

  /// The main window with a finished chat open.
  private func open(_ reply: String, steps: [NativeScriptedInference.Step] = []) async throws -> Window {
    var session = ChatSession(title: "Saving")
    session.append(ChatMessage(role: .user, content: "Write something"))
    session.append(ChatMessage(role: .assistant, content: reply))
    let fixture = try await Fixture(test: self, model: NativeToolRequestTests.flaggedModel, sessions: [session],
                                    nativeToolsEnabled: true, toolInference: NativeScriptedInference(steps: steps))
    let folders = try SaveTestFolders(self, files: fixture.files)
    fixture.chat.saves = folders.saves
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    fixture.chat.selectSession(id: session.id)
    try await waitForUI("the reply", in: host.view) { host.shows("Copy reply") }
    return Window(folders: folders, fixture: fixture, host: host)
  }

  /// What VoiceOver would read in the window: each element's label or text.
  private func spoken(in view: NSView, until needed: String) -> [String] {
    let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
    defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced) }
    var found: [String] = []
    func walk(_ element: Any) {
      func read(_ name: String) -> Any? {
        guard let object = element as? NSObject, object.responds(to: Selector((name))) else { return nil }
        return object.perform(Selector((name)))?.takeUnretainedValue()
      }
      for name in ["accessibilityLabel", "accessibilityValue"] {
        if let text = read(name) as? String, !text.isEmpty { found.append(text) }
      }
      (read("accessibilityChildren") as? [Any])?.forEach(walk)
    }
    let end = Date.now + 5
    repeat {
      RunLoop.main.run(until: .now + 0.05)
      found = []
      walk(view)
    } while !found.contains(where: { $0.contains(needed) }) && Date.now < end
    return found
  }

  func testSaveCodeSavesAtOnceAndItsCardOpensShowsAndUndoes() async throws {
    let window = try await open("Here it is:\n\n```python\n# calc.py\nprint(1)\n```")
    try await window.click("Save code")
    try await waitForUI("the check mark", in: window.host.view) { window.host.shows("Saved") }
    XCTAssertEqual(window.names(), ["calc.py"])
    XCTAssertEqual(window.fixture.chat.messages.last?.saveCards?.map(\.title), ["Saved calc.py"])
    let file = window.folders.enigma.appending(path: "calc.py").path
    try await window.click("Open")
    try await waitForUI("the file opened", in: window.host.view) { window.folders.opened.map(\.path) == [file] }
    try await window.click("Show in Finder")
    try await waitForUI("the file in Finder", in: window.host.view) { window.folders.shownInFinder.map(\.path) == [file] }
    try await window.click("Undo")
    try await waitForUI("the file gone and the card's buttons with it", in: window.host.view) {
      window.names() == [] && !window.host.shows("Undo") && !window.host.shows("Open")
    }
  }

  func testSaveReplyOffersFourTypesAndSavesTheOnePicked() async throws {
    let window = try await open("# Cats\n\nThey are great.")
    for (row, name) in [("Word Document", "Cats.docx"), ("PDF", "Cats.pdf"), ("Markdown", "Cats.md"), ("Plain Text", "Cats.txt")] {
      try await window.click("Save reply")
      try await waitForUI("the menu", in: window.host.view) {
        ["Word Document", "PDF", "Markdown", "Plain Text"].allSatisfy { window.host.shows("Menu item \($0)") }
      }
      try await window.click("Menu item \(row)")
      try await waitForUI(name, in: window.host.view) { window.names().contains(name) }
    }
    XCTAssertEqual(window.names().count, 4)
  }

  func testNoSaveButtonsWhileTheReplyIsBeingWritten() async throws {
    let fixture = try await Fixture(test: self)
    let folders = try SaveTestFolders(self, files: fixture.files)
    fixture.chat.saves = folders.saves
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    fixture.chat.submit("Write code")
    try await waitForUI("the reply's stream", in: host.view) { fixture.engine.requestCount == 1 }
    fixture.engine.send("```python\nprint(1)\n```\n\nThere.")
    try await waitForUI("the reply", in: host.view) { host.shows("Copy code") }
    XCTAssertFalse(host.shows("Save code"))
    XCTAssertFalse(host.shows("Save reply"))
    fixture.engine.finish()
    try await waitForUI("both buttons once it's done", in: host.view) { host.shows("Save code") && host.shows("Save reply") }
  }

  func testVoiceOverReadsTheButtonsAndTheCard() async throws {
    let window = try await open("```python\n# calc.py\nprint(1)\n```")
    let reply = try XCTUnwrap(window.fixture.chat.messages.last)
    await window.fixture.chat.saveCode("# calc.py\nprint(1)", language: "python", textAbove: nil, in: reply.id)
    let text = spoken(in: window.host.view, until: "Saved calc.py")
    for part in ["Save code", "Save reply", "Saved calc.py", "In Documents › Enigma", "Open", "Show in Finder", "Undo"] {
      XCTAssertTrue(text.contains { $0.contains(part) }, "\(part) isn't in \(text)")
    }
  }

  func testChooseFolderOnAFailedSaveSavesThere() async throws {
    let window = try await open("Text")
    let essays = window.folders.root.appending(path: "Essays", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: essays, withIntermediateDirectories: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: window.folders.documents.path)
    window.folders.picker.urls = [essays]
    let reply = try XCTUnwrap(window.fixture.chat.messages.last)
    await window.fixture.chat.saveReply(reply.id, as: .plainText)
    try await window.click("Choose Folder…")
    try await waitForUI("the save in the chosen folder", in: window.host.view) { SaveTestFolders.names(in: essays) == ["Text.txt"] }
  }

  func testTheApprovalCardCreatesOrDoesNot() async throws {
    let call = SaveTestChat.save("config.json", "{}")
    let window = try await open("Text", steps: [
      .text("A project."), .call(call.0, call.1), .text("I didn't."), .call(call.0, call.1), .text("Nor now."),
      .call(call.0, call.1), .text("Done.")])
    let (chat, folders) = (window.fixture.chat, window.folders)
    try folders.files.attach([folders.project])
    chat.submitFiles("Look", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await waitForUI("the file reply", in: window.host.view) { chat.activeRequest == nil && !chat.isBusy }
    let file = folders.project.appending(path: "config.json")
    func ask() async throws {
      chat.submitNative("Save it", route: NativeToolRequestTests.localRoute, plan: chat.nativeToolPlan(for: ComposerCommands("Save it")))
      try await waitForUI("the card", in: window.host.view) { window.host.shows("Create") && window.host.shows("Don't Create") }
      XCTAssertFalse(SaveTestFolders.exists(file))
    }
    func finished() async throws {
      try await waitForUI("the reply's end", in: window.host.view) { chat.activeRequest == nil && !chat.isBusy && !window.host.shows("Create") }
    }
    try await ask()
    try await window.click("Don't Create")
    try await finished()
    XCTAssertFalse(SaveTestFolders.exists(file))

    try await ask()
    NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: window.host.window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
      isARepeat: false, keyCode: 53)))
    try await finished()
    XCTAssertFalse(SaveTestFolders.exists(file), "Escape is Don't Create")

    try await ask()
    try await window.click("Create")
    try await finished()
    XCTAssertEqual(SaveTestFolders.text(file), "{}")
  }

  func testTheSettingsRowChangesTheFolderAndGoesBack() async throws {
    let fixture = try await Fixture(test: self)
    let folders = try SaveTestFolders(self, files: fixture.files)
    let essays = folders.root.appending(path: "Essays", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: essays, withIntermediateDirectories: false)
    folders.picker.urls = [essays]
    let marker: @MainActor @Sendable (String) -> AnyView = { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }
    let host = Host(fixture, size: CGSize(width: 640, height: 400), test: self,
                    root: AnyView(FilesSettingsPage(saveFolder: folders.folder).environment(\.enigmaTestMarker, marker).enigmaTheme(.paper)))
    try await waitForUI("the row", in: host.view) { host.shows("Change…") }
    XCTAssertFalse(host.shows("Use Default"), "Only once another folder is chosen")
    XCTAssertTrue(spoken(in: host.view, until: "Save folder").contains { $0.contains("Save folder") })
    try await clickTestControl("Change…", in: host.view)
    try await waitForUI("the chosen folder", in: host.view) { folders.folder.isCustom && host.shows("Use Default") }
    try await waitForControlToSettle("Use Default", in: host.view)
    try await clickTestControl("Use Default", in: host.view)
    try await waitForUI("the default again", in: host.view) { !folders.folder.isCustom && !host.shows("Use Default") }
  }
}
