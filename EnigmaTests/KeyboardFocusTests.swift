import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Where typing goes after launch, after another window closes and around the message editor, and ⌘W and Escape in
/// the windows beside the chat. All found by the 0.13.6 user test.
@MainActor
final class KeyboardFocusTests: XCTestCase {
  private func shell(_ sessions: [ChatSession] = [], isPanel: Bool = false) async throws -> UnshownWindow {
    try await makeShell(EnigmaMainWindowTests.Fixture(test: self, sessions: sessions), isPanel: isPanel)
  }

  private func hasField(_ shell: UnshownWindow) -> Bool { shell.window.firstResponder is SlashCommandTextView }

  func testTheMessageFieldHasTheKeyboardAtLaunch() async throws {
    let shell = try await shell()
    try await waitForUI("the field to have the keyboard", in: shell.view) { hasField(shell) }
  }

  func testTheMessageFieldTakesTheKeyboardBackAfterAnotherWindow() async throws {
    let shell = try await shell()
    try await waitForUI("the field to have the keyboard", in: shell.view) { hasField(shell) }
    shell.window.makeFirstResponder(nil)
    // The field says it lost the keyboard a moment later.
    try await letItSettle(shell)
    XCTAssertTrue(ComposerFocus.isNowhere(in: shell.window))
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: shell.window)
    try await waitForUI("the field to have it again", in: shell.view) { hasField(shell) }
    // A window without the field, such as Settings, leaves it alone.
    XCTAssertFalse(ComposerFocus.isNowhere(in: NSWindow()))
  }

  func testThePencilOpensAnEditorThatHasTheKeyboardAndGivesItBack() async throws {
    let saved = ChatSession(title: "Hello", messages: [ChatMessage(role: .user, content: "Say hi"), ChatMessage(role: .assistant, content: "Hi!")])
    let shell = try await shell([saved])
    let chat = shell.fixture.chat
    chat.selectSession(id: saved.id)
    try await shell.press(EnigmaUserMessage.editLabel)
    try await waitForUI("the editor to have the keyboard", in: shell.view) {
      (shell.window.firstResponder as? NSTextView)?.isFieldEditor == true
    }
    try await shell.press("Cancel")
    try await waitForUI("the field to have it again", in: shell.view) { !chat.isEditingMessage && hasField(shell) }
  }

  /// Not a keyboard problem, but the panel's: a file dropped on it only turned the + green.
  func testThePanelShowsAFileAttachedToIt() async throws {
    let shell = try await shell(isPanel: true)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("panel-\(UUID().uuidString).md")
    try Data("Hello".utf8).write(to: file)
    addTeardownBlock { try? FileManager.default.removeItem(at: file) }
    try shell.fixture.files.attach([file])
    let remove = "Remove \(file.lastPathComponent)"
    try await shell.element(remove)
    XCTAssertEqual(shell.elements().count { $0.label == remove }, 1)
    try await shell.press(remove)
    try await waitForUI("the card to go", in: shell.view) { shell.find(remove) == nil && shell.fixture.files.selection == nil }
  }

  func testCommandWClosesTheWindowsBesideTheChat() throws {
    final class Delegate: NSObject, NSWindowDelegate {
      var asked = 0
      func windowShouldClose(_ sender: NSWindow) -> Bool { asked += 1; return false }
    }
    let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable],
                                backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let delegate = Delegate()
    window.delegate = delegate
    func press(_ key: String, _ flags: NSEvent.ModifierFlags) throws -> Bool {
      window.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
        isARepeat: false, keyCode: 13)))
    }
    XCTAssertFalse(try press("w", [.command, .shift]))
    XCTAssertFalse(try press("e", .command))
    XCTAssertEqual(delegate.asked, 0)
    XCTAssertTrue(try press("w", .command))
    XCTAssertEqual(delegate.asked, 1)
  }

  /// VoiceOver's outlines lay beside these controls, some past the window's edge.
  func testSwitchesAndChoicesAreOutlinedWhereTheyAreDrawn() async throws {
    let view = VStack(alignment: .trailing, spacing: 20) {
      EnigmaSwitch("Show in the Dock", isOn: .constant(true))
      EnigmaSegmentedControl("Text size", selection: .constant(1),
                             options: [EnigmaOption(0, "Small"), EnigmaOption(1, "Default"), EnigmaOption(2, "Large")])
    }.frame(width: 200, height: 100, alignment: .trailing)
    let window = UnshownWindow(AnyView(view), size: CGSize(width: 200, height: 100), test: self)
    try await waitForUI("the choices", in: window.view) { window.find("Large") != nil }
    let bounds = window.window.frame.insetBy(dx: -12, dy: -4)
    var frames: [CGRect] = []
    for label in ["Small", "Default", "Large"] {
      let frame = try XCTUnwrap(window.find(label)?.object.accessibilityFrame?(), label)
      XCTAssertTrue(bounds.contains(frame), "\(label): \(frame) in \(bounds)")
      XCTAssertTrue(frames.last.map { $0.maxX <= frame.minX } ?? true, "\(label) comes after the one before")
      frames.append(frame)
    }
    let toggle = try XCTUnwrap(window.find("Show in the Dock", role: .checkBox), "A switch says its own name")
    let frame = try XCTUnwrap(toggle.object.accessibilityFrame?())
    XCTAssertTrue(bounds.contains(frame), "The switch: \(frame) in \(bounds)")
  }
}
