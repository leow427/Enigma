import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// The window's shell, its composers and Help, laid out in a window that is never shown. Buttons are
/// pressed and words read as VoiceOver does, so these need no clicks and run without windows.
@MainActor
final class UnshownShellTests: XCTestCase {
  // MARK: Messages and the one-time cloud notice

  /// Every way a Messages request can go: to a cloud model only once the notice is answered, or on a
  /// route whose per-chat card asks instead. A message sent from the queue never opens the notice.
  func testMessagesReachTheCloudOnlyOnceTheNoticeIsAnswered() async throws {
    for isQueued in [false, true] {
      for isNative in [false, true] {
        for hasAnswered in [false, true] {
          let name = "queued \(isQueued), native \(isNative), answered \(hasAnswered)"
          let provider = MessagesRouteProvider()
          let shell = try await messagesShell(mode: .cloud, isNative: isNative, provider: provider)
          if hasAnswered { answerNotice(shell) }
          let messages = shell.fixture.chat.appleMessages
          try await send("/messages who texted me?", isQueued: isQueued, in: shell)

          if isNative || hasAnswered {
            try await waitForUI("\(name): the reply", in: shell.view) {
              shell.fixture.chat.messages.last?.content == "Answered." && !shell.fixture.chat.isBusy
            }
            XCTAssertEqual(provider.sends.values, [isNative ? "native: who texted me?" : "messages: who texted me?"], name)
            XCTAssertNil(messages.cloudDisclosure, name)
            XCTAssertNil(messages.issue, name)
            XCTAssertEqual(shell.fixture.screen.draft, "", "\(name): accepted")
            XCTAssertTrue(shell.fixture.chat.messageQueue.isEmpty, "\(name): accepted")
          } else {
            try await letItSettle(shell)
            XCTAssertEqual(provider.sends.values, [], "\(name): nothing goes to the provider")
            XCTAssertTrue(shell.fixture.chat.messages.isEmpty, name)
            XCTAssertNil(shell.fixture.chat.activeRequest, name)
            XCTAssertFalse(messages.hasDisclosed(.anthropic), name)
            XCTAssertEqual(messages.cloudDisclosure, isQueued ? nil : .anthropic, name)
            XCTAssertEqual(messages.issue?.message, isQueued ? ComposerSubmission.queuedMessagesDisclosureMessage : nil, name)
            XCTAssertEqual(shell.fixture.screen.draft, isQueued ? "" : "/messages who texted me?", name)
            XCTAssertEqual(shell.fixture.chat.messageQueue.messages.map(\.text), isQueued ? ["/messages who texted me?"] : [], name)
            XCTAssertEqual(shell.fixture.chat.messageQueue.isHeld, isQueued, name)
          }
        }
      }
    }
  }

  /// Allowing the notice sends the message it asked about; declining sends nothing.
  func testAnsweringTheNoticeSendsOrKeepsTheMessage() async throws {
    for allows in [false, true] {
      let provider = MessagesRouteProvider()
      let shell = try await messagesShell(mode: .cloud, isNative: false, provider: provider)
      try await send("/messages who texted me?", isQueued: false, in: shell)
      XCTAssertEqual(shell.fixture.chat.appleMessages.cloudDisclosure, .anthropic)
      try await waitForUI("the field held while the card asks", in: shell.view) { composerEditor(in: shell.view)?.isEditable == false }
      // A press just after the card opens doesn't count.
      try await Task.sleep(for: .seconds(1))
      try await shell.press(allows ? "Continue" : "Cancel")
      if allows {
        try await waitForUI("the reply", in: shell.view) { shell.fixture.chat.messages.last?.content == "Answered." }
        XCTAssertEqual(provider.sends.values, ["messages: who texted me?"])
      } else {
        try await letItSettle(shell)
        XCTAssertEqual(provider.sends.values, [])
        XCTAssertEqual(shell.fixture.screen.draft, "/messages who texted me?")
      }
      XCTAssertEqual(shell.fixture.chat.appleMessages.hasDisclosed(.anthropic), allows)
      XCTAssertNil(shell.fixture.chat.appleMessages.cloudDisclosure)
    }
  }

  /// Local and Auto keep Messages on this Mac, so neither asks about the cloud nor uses it.
  func testMessagesOutsideCloudModeStayOnThisMac() async throws {
    for mode in [ChatMode.local, .auto] {
      for isQueued in [false, true] {
        for isNative in [false, true] {
          let name = "\(mode), queued \(isQueued), native \(isNative)"
          let provider = MessagesRouteProvider()
          let shell = try await messagesShell(mode: mode, isNative: isNative, provider: provider)
          try await send("/messages who texted me?", isQueued: isQueued, in: shell)
          if isNative {
            try await waitForUI("\(name): the reply", in: shell.view) {
              shell.fixture.chat.messages.last?.content == "Local answer." && !shell.fixture.chat.isBusy
            }
            XCTAssertNil(shell.fixture.chat.appleMessages.issue, name)
          } else {
            // The older path needs a llama-server, which the test host never finds.
            try await waitForUI("\(name): refused", in: shell.view) {
              shell.fixture.chat.appleMessages.issue?.message == LocalFileToolsInstallation.neededText
            }
          }
          XCTAssertNil(shell.fixture.chat.appleMessages.cloudDisclosure, name)
          XCTAssertEqual(provider.sends.values, [], name)
        }
      }
    }
  }

  // MARK: Settings

  /// Each way into Settings opens its own page, and sends it as the type Settings reads.
  func testEachWayIntoSettingsOpensItsPage() async throws {
    let requests = LockedStrings()
    let observer = NotificationCenter.default.addObserver(forName: .settingsRequested, object: nil, queue: nil) { note in
      let request = note.object as? SettingsView.SettingsRequest
      let page = note.object as? SettingsView.SettingsDestination
      requests.append(request.map { "request \($0.destination) advanced \($0.opensAdvanced)" }
                      ?? page.map { "\($0)" } ?? (note.object == nil ? "Settings" : "unexpected \(String(describing: note.object))"))
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    var expected: [String] = []
    func opened(_ page: String, _ way: String) async throws {
      expected.append(page)
      try? await waitUntil { requests.values.count >= expected.count }
      XCTAssertEqual(requests.values, expected, way)
    }

    let local = try await makeShell(EnigmaMainWindowTests.Fixture(test: self))
    try await local.press("Settings")
    try await opened("Settings", "the sidebar")
    try await local.press("Mode and model")
    try await local.press("Manage models…")
    try await opened("local", "Manage models… in Local")
    for (error, page) in [(WebSearchError.missingAPIKey as any Error, "search"), (LocationError.unavailable, "permissions")] {
      let count = local.fixture.engine.requestCount
      local.fixture.chat.submit("Question")
      try await waitForUI("the request", in: local.view) { local.fixture.engine.requestCount == count + 1 }
      local.fixture.engine.finish(throwing: error)
      try await local.press("Open Settings")
      try await opened(page, "the card for \(error)")
      local.fixture.chat.newChat()
    }

    let signedOut = try await EnigmaMainWindowTests.Fixture(test: self)
    signedOut.start.mode = .cloud
    let cloud = try await makeShell(signedOut)
    try await cloud.press("Open Settings")
    try await opened("cloud", "Cloud with no account")
    try await cloud.press("Mode and model")
    try await cloud.press("Manage models…")
    try await opened("request cloud advanced true", "Manage models… in Cloud")

    let picture = try await EnigmaMainWindowTests.Fixture(test: self)
    picture.start.mode = .auto
    let auto = try await makeShell(picture)
    await picture.screen.attach(imageData: try ScreenCaptureTests.png())
    picture.screen.updateDecision(.needsCloudPermission)
    try await auto.press("Screen Settings")
    try await opened("screen", "the uploads card")
  }

  /// A picture may go only when it's allowed and the question was answered, whatever a saved
  /// setting says about one alone.
  func testUploadsCountAsOnOnlyOnceAllowedAndAnswered() async throws {
    for (allowed, answered) in [(false, false), (true, false), (false, true), (true, true)] {
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
      fixture.start.mode = .cloud
      fixture.defaults.set(allowed, forKey: "screen.allowCloudScreenshots")
      fixture.defaults.set(answered, forKey: "screen.hasExplainedCloudPermission")
      let shell = try await makeShell(fixture, screenSettings: ScreenSettings(defaults: fixture.defaults))
      await fixture.screen.attach(imageData: try ScreenCaptureTests.png())
      fixture.screen.updateDecision(.needsCloudPermission)
      try await shell.element("Remove image")
      XCTAssertEqual(shell.find("Screen Settings") == nil, allowed && answered, "allowed \(allowed), answered \(answered)")
    }
  }

  // MARK: Composers

  /// What the window's composer and the panel's share, driven through each: the draft, its commands,
  /// Attach, the menu, Send and Stop.
  func testBothComposersCarryTheSameControls() async throws {
    for isPanel in [false, true] {
      let name = isPanel ? "the panel" : "the window"
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self, messagesAccess: {})
      let shell = try await makeShell(fixture, isPanel: isPanel)
      let editor = try XCTUnwrap(composerEditor(in: shell.view))

      // The draft, both ways, and Send.
      XCTAssertEqual(shell.isEnabled("Send message"), false, name)
      editor.insertText("what did Sam text me", replacementRange: NSRange(location: 0, length: 0))
      XCTAssertEqual(fixture.screen.draft, "what did Sam text me", name)
      try await waitForUI("\(name): Send", in: shell.view) { shell.isEnabled("Send message") == true }

      // A recognized command and its dismissal.
      try await waitForUI("\(name): the recognized command", in: shell.view) { shell.shows("Recognized messages") }
      try await shell.press("Recognized command: messages")
      try await waitForUI("\(name): dismissed", in: shell.view) { !shell.shows("Recognized messages") }

      // The commands offered, and one put in from outside.
      fixture.screen.draft = ""
      try await waitForUI("\(name): empty", in: shell.view) { editor.string.isEmpty }
      XCTAssertEqual(editor.completion?.availableCommands, SlashCommand.available(hasSelection: isPanel, hasChat: false), name)
      NotificationCenter.default.post(name: .commandShortcutPressed, object: SlashCommand.think)
      try await waitForUI("\(name): the command", in: shell.view) { fixture.screen.draft == "/think " }

      // The menu: what it says, what it does, and closing it.
      XCTAssertEqual(shell.value("Mode and model"), "Fixture 8B", name)
      XCTAssertTrue(shell.shows(isPanel ? "Route chip local · Fixture 8B" : "Route ● local"), name)
      shell.window.makeFirstResponder(nil)
      try await shell.press("Mode and model")
      try await waitForUI("\(name): the open menu", in: shell.view) { shell.shows("Menu item Auto") }
      try await shell.pressMenuItem("Auto")
      try await waitForUI("\(name): Auto", in: shell.view) {
        !shell.shows("Menu item Auto") && shell.value("Mode and model") == "Auto"
          && shell.shows(isPanel ? "Route chip auto · local" : "Route ● local")
      }
      try await waitForUI("\(name): the field in focus again", in: shell.view) { shell.window.firstResponder === editor }

      // Send, then Stop. Attach waits for the reply; the window's field doesn't, and the panel's does.
      fixture.screen.draft = "Why is the sky blue?"
      try await waitForUI("\(name): the question", in: shell.view) { shell.isEnabled("Send message") == true }
      try await shell.press("Send message")
      try await waitForUI("\(name): the request", in: shell.view) { fixture.engine.requestCount == 1 && shell.find("Stop response") != nil }
      XCTAssertEqual(shell.isEnabled("Attach files"), false, name)
      XCTAssertEqual(editor.isEditable, !isPanel, name)
      try await shell.press("Stop response")
      try await waitForUI("\(name): stopped", in: shell.view) { !fixture.chat.isBusy && shell.isEnabled("Attach files") == true }

      // Return sends too.
      fixture.screen.draft = "And at night?"
      try await waitForUI("\(name): the next question", in: shell.view) { editor.string == "And at night?" && editor.isEditable }
      editor.submit?()
      try await waitForUI("\(name): the second request", in: shell.view) { fixture.engine.requestCount == 2 }
      await fixture.chat.stopStreaming()?.value
      try await waitForUI("\(name): free again", in: shell.view) { !fixture.chat.isBusy && shell.isEnabled("Attach files") == true }

      // Attach opens the picker, and shows what was picked.
      XCTAssertEqual(shell.value("Attach files"), "Off", name)
      try await shell.press("Attach files")
      try await waitForUI("\(name): the folder", in: shell.view) { shell.value("Attach files") == "On" }
      XCTAssertEqual(fixture.picker.count, 1, name)
    }
  }

  /// The window's own button for `/`, which the panel doesn't have.
  func testTheCommandsButtonStartsACommand() async throws {
    let shell = try await makeShell(EnigmaMainWindowTests.Fixture(test: self))
    try await shell.press("Commands")
    try await waitForUI("the slash", in: shell.view) { shell.fixture.screen.draft == "/" }
  }

  /// What holds each composer, and with it what can be attached or dropped.
  func testWhatHoldsTheFieldAndAttaching() async throws {
    for isPanel in [false, true] {
      let name = isPanel ? "the panel" : "the window"
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
      let shell = try await makeShell(fixture, isPanel: isPanel)
      let editor = try XCTUnwrap(composerEditor(in: shell.view))
      func expect(field: Bool, attaching: Bool, _ when: String) async throws {
        try await waitForUI("\(name), \(when): field \(field), attaching \(attaching)", in: shell.view) {
          editor.isEditable == field && editor.canAttach?() == attaching
        }
      }
      try await expect(field: true, attaching: true, "idle")

      fixture.chat.submit("Question")
      try await expect(field: !isPanel, attaching: false, "a reply running")
      await fixture.chat.stopStreaming()?.value
      try await expect(field: true, attaching: true, "stopped")

      fixture.picker.holds = true
      let picking = Task { await fixture.files.activate(from: .menu) }
      try await expect(field: false, attaching: false, "the picker open")
      fixture.picker.holds = false
      await picking.value
      try await expect(field: true, attaching: true, "picked")

      fixture.chat.appleMessages.requestDisclosure(for: .openAI, prompt: "who texted me?")
      try await expect(field: false, attaching: false, "a card asking")
      fixture.chat.appleMessages.withdrawDisclosure()
      try await expect(field: true, attaching: true, "answered")
      fixture.setup.replay()
      try await expect(field: false, attaching: false, "the welcome open")
    }
  }

  /// With two selections, only the first line has the button that opens the window and the one that
  /// opens the details.
  func testOnlyTheFirstSelectionLineHasThePanelsButtons() async throws {
    let contexts = ["First", "Second"].map { ConversationContext(kind: .selectedText, sourceName: "Notes", text: $0) }
    for count in 0...2 {
      let line = EnigmaCompactSelectionLine(contexts: Array(contexts.prefix(count)), statusNeedsAttention: true,
                                            remove: { _ in }, openInWindow: {})
      let shell = UnshownWindow(AnyView(line), size: CGSize(width: 640, height: 200), test: self)
      try await shell.element("Open in window")
      let labels = shell.elements().map(\.label)
      XCTAssertEqual(labels.count { $0 == "Open in window" }, 1, "\(count) selections")
      XCTAssertEqual(labels.count { $0 == "Needs your attention" }, 1, "\(count) selections")
      XCTAssertEqual(labels.count { $0 == "Remove selected text" }, count)
      let buttons = labels.filter { ["Open in window", "Needs your attention", "Remove selected text"].contains($0) }
      XCTAssertEqual(Array(buttons.prefix(3)), count == 0 ? ["Needs your attention", "Open in window"]
                     : ["Needs your attention", "Remove selected text", "Open in window"], "\(count) selections: on the first line")
    }
  }

  // MARK: What's missing

  /// Cloud and Auto say what they're missing from the same facts about the chosen provider.
  func testCloudAndAutoSayWhatIsMissing() async throws {
    for (mode, hasKey, status, answer) in [
      (ChatMode.cloud, false, "Add a Gemini API key.", "Open Settings"),
      (.cloud, true, CloudModelCompatibility.unselected.message, "Open Settings"),
      (.auto, false, "Choose a local model or connect Cloud to use Auto.", "Choose a model…"),
      (.auto, true, CloudModelCompatibility.unselected.message, "Open Settings"),
    ] {
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self, model: nil)
      fixture.start.mode = mode
      if hasKey { try fixture.credentials.setAPIKey("key", for: .gemini) }
      fixture.cloud.preferredProvider = .gemini
      fixture.cloud.preferredModelID = ""
      let shell = try await makeShell(fixture)
      XCTAssertNotNil(shell.find(status), "\(mode), key \(hasKey): \(shell.elements().map(\.label))")
      XCTAssertNotNil(shell.find(answer), "\(mode), key \(hasKey)")
    }
  }

  /// "An OpenAI", but "a Gemini": in the status line, and in what VoiceOver reads on each provider's button.
  func testAMissingKeyIsNamedWithTheRightArticle() async throws {
    for (provider, words) in [(CloudProviderID.openAI, "Add an OpenAI API key"), (.anthropic, "Add an Anthropic API key"),
                              (.gemini, "Add a Gemini API key")] {
      XCTAssertEqual(ChatRouteStatus.make(.init(mode: .cloud, cloudProvider: provider))?.text, words + ".")
      let row = UnshownWindow(AnyView(APIKeyRow(settings: .offline(defaults: scratchDefaults()), provider: provider)),
                              size: CGSize(width: 520, height: 120), test: self)
      try await row.element(words)
    }
  }

  // MARK: Help

  func testHelpWritesModifierShortcutsTogether() {
    typealias Shortcut = KeyboardShortcutsHelp.Shortcut
    XCTAssertEqual(KeyboardShortcutsHelp.editing, [
      Shortcut("Select all", "⌘A", spoken: "⌘ A"), Shortcut("Copy", "⌘C", spoken: "⌘ C"), Shortcut("Cut", "⌘X", spoken: "⌘ X"),
      Shortcut("Paste", "⌘V", spoken: "⌘ V"), Shortcut("Undo", "⌘Z", spoken: "⌘ Z"), Shortcut("Redo", "⇧⌘Z", spoken: "⇧ ⌘ Z"),
    ])
    XCTAssertTrue(KeyboardShortcutsHelp.commandsNote().contains("anywhere in the message"))
    XCTAssertTrue(KeyboardShortcutsHelp.showOrHideNote.contains("release"))
    XCTAssertTrue(KeyboardShortcutsHelp.field.contains(Shortcut("Insert a new line", "⇧ Return")))
  }

  /// VoiceOver reads the editing shortcuts key by key.
  func testVoiceOverReadsHelpsShortcuts() async throws {
    let help = UnshownWindow(AnyView(KeyboardShortcutsList()), size: CGSize(width: 520, height: 1600), test: self)
    try await waitForUI("Help", in: help.view) { help.elements().contains { $0.value == "Redo" } }
    let read = help.elements().map(\.value)
    func keys(_ title: String) -> String? { read.firstIndex(of: title).map { read[$0 + 1] } }
    let expected = [
      ("Select all", "⌘ A"), ("Copy", "⌘ C"), ("Cut", "⌘ X"), ("Paste", "⌘ V"), ("Undo", "⌘ Z"), ("Redo", "⇧ ⌘ Z"),
      ("New chat", "⌘N"), ("Backup for selected text", "⌥⇧Space"), ("Send from the message field", "Return"),
      ("Complete a slash command", "Tab / Return"), ("Choose a command suggestion", "↑ / ↓"),
      ("Insert a new line", "⇧ Return"), ("Replace the selection with an /edit reply", "⌘ Return"),
      ("Ask about selected text", "⌥ twice"), ("Search for this message only", "/search"),
    ]
    for (title, spoken) in expected { XCTAssertEqual(keys(title), spoken, title) }
  }

  // MARK: Helpers

  /// A shell on a cloud or local model that does or doesn't get Enigma's tools, whose Messages access is allowed.
  private func messagesShell(mode: ChatMode, isNative: Bool, provider: MessagesRouteProvider) async throws -> UnshownWindow {
    let fixture = try await EnigmaMainWindowTests.Fixture(
      test: self, model: isNative ? NativeToolRequestTests.flaggedModel : NativeToolRequestTests.unflaggedModel, messagesAccess: {},
      nativeToolsEnabled: isNative, toolInference: NativeScriptedInference(steps: [.text("Local answer.")]),
      cloudProviders: CloudProviderRegistry(openAI: provider, anthropic: provider, chatGPT: provider, gemini: provider, claudeCode: provider))
    try fixture.credentials.setAPIKey("fixture", for: .anthropic)
    fixture.cloud.preferredProvider = .anthropic
    fixture.cloud.preferredModelID = "claude-sonnet-4-6"
    fixture.start.mode = mode
    return try await makeShell(fixture)
  }

  private func answerNotice(_ shell: UnshownWindow) {
    shell.fixture.defaults.set([CloudProviderID.anthropic.rawValue], forKey: "messages.cloudDisclosedProviders")
    XCTAssertTrue(shell.fixture.chat.appleMessages.hasDisclosed(.anthropic))
  }

  /// Types `text` and presses Return, or takes it from the queue.
  private func send(_ text: String, isQueued: Bool, in shell: UnshownWindow) async throws {
    if isQueued {
      XCTAssertTrue(shell.fixture.chat.queueMessage(text))
      return
    }
    shell.fixture.screen.draft = text
    try await waitForUI("the draft", in: shell.view) { composerEditor(in: shell.view)?.string == text }
    composerEditor(in: shell.view)?.submit?()
  }
}

extension XCTestCase {
  /// The app's shell over `fixture`, laid out as the window or as the panel over a selection.
  @MainActor func makeShell(_ fixture: EnigmaMainWindowTests.Fixture, isPanel: Bool = false,
                            screenSettings: ScreenSettings? = nil, crashOffers: CrashOffers = .shared) async throws -> UnshownWindow {
    let shell = UnshownWindow(AnyView(AppShellView(cloudSettings: fixture.cloud, localChat: fixture.chat, screen: fixture.screen,
      screenSettings: screenSettings ?? ScreenSettings(defaults: fixture.defaults), modelAdvisor: fixture.advisor,
      searchSettings: fixture.search, startPreferences: fixture.start, welcomeSetup: fixture.setup, whatsNew: fixture.whatsNew,
      updater: fixture.updater, crashOffers: crashOffers, appearance: fixture.appearance, character: fixture.character,
      selectionAccess: fixture.selectionAccess, selectionContext: fixture.selectionContext)
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .enigmaTestReduceMotion(true)
      .transaction { $0.disablesAnimations = true }), fixture: fixture, test: self)
    try await waitForUI("the composer", in: shell.view) {
      composerEditor(in: shell.view)?.isEditable == true && fixture.chat.queuedMessageSender != nil && shell.find("Send message") != nil
    }
    if isPanel {
      NotificationCenter.default.post(name: .selectionContextRequested,
                                      object: ConversationContext(kind: .selectedText, sourceName: "Notes", text: "The boat leaves at two."))
      try await waitForUI("the panel", in: shell.view) {
        shell.find("Remove selected text") != nil && composerEditor(in: shell.view)?.isEditable == true
      }
    }
    return shell
  }

  /// Long enough for a request that shouldn't start to have started.
  @MainActor func letItSettle(_ shell: UnshownWindow) async throws {
    for _ in 0..<10 {
      try await Task.sleep(for: .milliseconds(20))
      shell.view.layoutSubtreeIfNeeded()
    }
  }
}

/// A view in a window that is never shown, with its controls as VoiceOver finds them.
@MainActor
final class UnshownWindow {
  struct Element {
    let label: String
    let value: String
    let role: NSAccessibility.Role?
    let object: AnyObject
  }

  let view: NSView
  let window: NSWindow
  /// The sheet over the window, held without being shown. Only a window told to hold them gets any.
  var sheet: NSWindow? { (window as? SheetHoldingWindow)?.held.last }
  func holdSheets() { (window as? SheetHoldingWindow)?.holdsSheets = true }
  private let owner: EnigmaMainWindowTests.Fixture?
  var fixture: EnigmaMainWindowTests.Fixture { owner! }

  init(_ root: AnyView, size: CGSize = CGSize(width: 1000, height: 660), fixture: EnigmaMainWindowTests.Fixture? = nil, test: XCTestCase) {
    owner = fixture
    // SwiftUI builds these elements only for an app that VoiceOver has turned accessibility on in.
    let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
    view = NSHostingView(rootView: root)
    window = SheetHoldingWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    test.addTeardownBlock { @MainActor [window] in
      window.contentView = nil
      NSApplication.shared.accessibilitySetValue(false, forAttribute: enhanced)
    }
  }

  /// SwiftUI's elements answer these without conforming to NSAccessibilityProtocol.
  func elements(in root: NSView? = nil) -> [Element] {
    func walk(_ element: Any) -> [Element] {
      // Selectable text's own view crashes when it's asked outside a window on screen.
      guard !"\(type(of: element))".contains("TextInteraction") else { return [] }
      let object = element as AnyObject
      let value = (element as? NSObject).flatMap { $0.responds(to: Selector(("accessibilityValue"))) ? $0.value(forKey: "accessibilityValue") : nil }
      let children: [Any] = object.accessibilityChildren?() ?? []
      return [Element(label: object.accessibilityLabel?() ?? "", value: value as? String ?? "", role: object.accessibilityRole?(), object: object)]
        + children.flatMap(walk)
    }
    return walk(root ?? view)
  }

  func find(_ label: String, role: NSAccessibility.Role? = nil) -> Element? {
    elements().first { $0.label == label && (role == nil || $0.role == role) }
  }

  func shows(_ marker: String) -> Bool { EnigmaMainWindowTests.Host.marker(marker, in: view) != nil }
  func value(_ label: String) -> String? { find(label)?.value }
  func isEnabled(_ label: String) -> Bool? { find(label)?.object.isAccessibilityEnabled?() }

  func element(_ label: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    try? await waitForUI(label, in: view, timeout: .seconds(3)) { find(label) != nil }
    XCTAssertNotNil(find(label), "No \(label)", file: file, line: line)
  }

  func press(_ label: String, role: NSAccessibility.Role? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
    try? await waitForUI(label, in: view, timeout: .seconds(3)) { find(label, role: role) != nil }
    guard let element = find(label, role: role) else { return XCTFail("No \(label)", file: file, line: line) }
    XCTAssertEqual(element.object.accessibilityPerformPress?(), true, label, file: file, line: line)
  }

  /// Chooses from an open menu. The empty page has a row of its own with the same modes.
  func pressMenuItem(_ title: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    guard let marker = EnigmaMainWindowTests.Host.marker("Menu item \(title)", in: view) else {
      return XCTFail("No menu item \(title)", file: file, line: line)
    }
    let row = window.convertToScreen(marker.convert(marker.bounds, to: nil))
    func distance(_ element: Element) -> CGFloat {
      guard let frame = element.object.accessibilityFrame?() else { return .infinity }
      return hypot(frame.midX - row.midX, frame.midY - row.midY)
    }
    let element = elements().filter { $0.label == title && $0.role == .button }.min { distance($0) < distance($1) }
    XCTAssertEqual(element?.object.accessibilityPerformPress?(), true, title, file: file, line: line)
  }

  /// A switch says its own name.
  func pressSwitch(_ title: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    func control() -> Element? { find(title, role: .checkBox) }
    try? await waitForUI(title, in: view, timeout: .seconds(3)) { control() != nil }
    guard let element = control() else {
      return XCTFail("No \(title) switch among \(elements().filter { $0.role == .checkBox }.map(\.label))", file: file, line: line)
    }
    // It says no even when it switches, so check what the switch did.
    _ = element.object.accessibilityPerformPress?()
  }
}

/// Holds the sheets it's given without showing them.
private final class SheetHoldingWindow: NSWindow {
  private(set) var held: [NSWindow] = []
  /// SwiftUI only puts a sheet over a window that says it's visible, so SwiftUI alone is told it is.
  /// Everyone else, `WindowGuard` included, hears the truth.
  var holdsSheets = false
  private var ends: [ObjectIdentifier: (NSApplication.ModalResponse) -> Void] = [:]
  override var isVisible: Bool {
    super.isVisible || holdsSheets && Thread.callStackSymbols.dropFirst().prefix(3).contains { $0.contains(" SwiftUI ") }
  }

  override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
    held.append(sheet)
    ends[ObjectIdentifier(sheet)] = handler
  }
  override func endSheet(_ sheet: NSWindow) { endSheet(sheet, returnCode: .stop) }
  override func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) {
    held.removeAll { $0 === sheet }
    ends.removeValue(forKey: ObjectIdentifier(sheet))?(returnCode)
  }
}

/// A cloud model that records each request, and whether it came with Enigma's tools or Messages' own.
private final class MessagesRouteProvider: ChatProvider, ToolCallingChatProvider, @unchecked Sendable {
  let sends = LockedStrings()

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { reply("plain", request) }
  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    reply(toolbox is MessagesTools ? "messages" : "native", request)
  }

  private func reply(_ way: String, _ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    sends.append("\(way): \(request.messages.last?.content ?? "")")
    return AsyncThrowingStream { $0.yield(.token("Answered.")); $0.finish() }
  }
}
