import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Enigma

@MainActor
final class FileModeUITests: XCTestCase {
  private var root: URL!
  private var project: URL!
  private var sessionWriters: [ChatSessionWriter] = []
  private var coordinators: [FileModeCoordinator] = []
  override func setUp() async throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    project = root.appendingPathComponent("MyProject")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try Data("Hello".utf8).write(to: project.appendingPathComponent("hello.txt"))
  }
  override func tearDown() async throws {
    for writer in sessionWriters { await writer.waitForPendingWrites() }
    sessionWriters = []
    // Each opens its folder of earlier changes in the background.
    for files in coordinators { await files.loadChanges() }
    coordinators = []
    try FileManager.default.removeItem(at: root)
  }

  private func coordinator(_ picker: any WorkspacePicking, journal: URL? = nil) -> FileModeCoordinator {
    let files = FileModeCoordinator(picker: picker, journalDirectory: journal ?? root.appendingPathComponent("Recovery"))
    coordinators.append(files)
    return files
  }

  @MainActor
  func testInactiveFileButtonHasVisibleHitTarget() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let host = EnigmaMainWindowTests.Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer's Attach button", in: host.view) { host.shows("Attach files") }
    XCTAssertNil(fixture.files.selection)
    // The design's icon buttons are 30 × 28.
    let target = try XCTUnwrap(host.marker("Attach files"))
    XCTAssertGreaterThanOrEqual(target.frame.width, 30)
    XCTAssertGreaterThanOrEqual(target.frame.height, 28)
  }

  func testMenuActivationPresentsPickerAndAllowsFileAndFolderSelection() async throws {
    let panel = FinderWorkspacePicker.panel()
    XCTAssertTrue(panel.canChooseFiles)
    XCTAssertTrue(panel.canChooseDirectories)
    XCTAssertTrue(panel.allowsMultipleSelection)
    let picker = FileTestPicker([project.appendingPathComponent("hello.txt")])
    let files = coordinator(picker)
    XCTAssertNil(files.selection)
    XCTAssertEqual(picker.count, 0)
    await files.activate(from: .menu)
    XCTAssertEqual(picker.count, 1)
    XCTAssertEqual(files.selection?.attachments.first?.isDirectory, false)
    picker.urls = [project]
    await files.activate(from: .menu)
    XCTAssertEqual(files.selection?.attachments.count, 1, "The parent folder supersedes the overlapping file grant")
    XCTAssertEqual(files.selection?.attachments.last?.isDirectory, true)
    files.remove(id: try XCTUnwrap(files.selection?.attachments.first?.id))
    XCTAssertNil(files.selection)
  }

  func testPickerCancelPreservesExistingAttachmentAndNeverActivatesOnItsOwn() async throws {
    let picker = FileTestPicker(nil)
    let files = coordinator(picker)
    await files.activate(from: .menu)
    XCTAssertNil(files.selection)
    picker.urls = [project]
    await files.activate(from: .menu)
    let selection = files.selection
    picker.urls = nil
    await files.activate(from: .keyboard)
    XCTAssertEqual(files.selection, selection)
  }

  func testMoreThanSixteenAttachmentsShowTheLimitAndKeepTheSelection() async throws {
    let picker = FileTestPicker([project])
    let files = coordinator(picker)
    await files.activate(from: .menu)
    let previous = try XCTUnwrap(files.selection)
    let others = root.appendingPathComponent("Others")
    try FileManager.default.createDirectory(at: others, withIntermediateDirectories: true)
    picker.urls = try (1...17).map { index in
      let url = others.appendingPathComponent("file\(index).txt")
      try Data("\(index)".utf8).write(to: url)
      return url
    }
    await files.activate(from: .menu)
    XCTAssertEqual(files.error, "You can attach up to 16 files or folders.")
    XCTAssertEqual(files.selection, previous)
  }

  func testAttachKeepsTheCapDedupeAndFolderCoverageAndRejectsNonFileURLs() throws {
    let files = coordinator(FileTestPicker(nil))
    let hello = project.appendingPathComponent("hello.txt")
    var changes = 0
    files.onSelectionChange = { _ in changes += 1 }
    try files.attach([hello, hello])
    XCTAssertEqual(files.selection?.attachments.count, 1, "The same file dropped twice is one attachment")
    try files.attach([project])
    XCTAssertEqual(files.selection?.attachments.count, 1, "The folder covers the file inside it")
    XCTAssertEqual(files.selection?.attachments.first?.isDirectory, true)
    XCTAssertEqual(changes, 2)
    let previous = files.selection
    XCTAssertThrowsError(try files.attach([URL(string: "https://example.com/a.txt")!]))
    XCTAssertEqual(files.selection, previous)
    let others = root.appendingPathComponent("Others")
    try FileManager.default.createDirectory(at: others, withIntermediateDirectories: true)
    let many = try (1...16).map { index in
      let url = others.appendingPathComponent("file\(index).txt")
      try Data("\(index)".utf8).write(to: url)
      return url
    }
    XCTAssertThrowsError(try files.attach(many)) { XCTAssertEqual($0 as? FileModeError, .tooManyAttachments) }
    XCTAssertEqual(files.selection, previous, "A refused drop keeps the selection")
  }

  func testDropSplitSendsOneImageToTheImageAndEverythingElseToFileMode() throws {
    let image = project.appendingPathComponent("photo.png")
    let heic = project.appendingPathComponent("photo.heic")
    let pdf = project.appendingPathComponent("paper.pdf")
    let text = project.appendingPathComponent("hello.txt")
    for url in [image, heic, pdf] { try Data().write(to: url) }
    XCTAssertEqual(ComposerDrop.route([image]), .image(image))
    XCTAssertEqual(ComposerDrop.route([heic]), .image(heic))
    XCTAssertEqual(ComposerDrop.route([pdf]), .files([pdf], includesImages: false), "PDFs go to File Mode")
    XCTAssertEqual(ComposerDrop.route([text, project]), .files([text, project], includesImages: false))
    XCTAssertEqual(ComposerDrop.route([image, text]), .files([image, text], includesImages: true))
    XCTAssertEqual(ComposerDrop.route([image, heic]), .files([image, heic], includesImages: true))
    XCTAssertNil(ComposerDrop.route([URL(string: "https://example.com/photo.png")!]))
    XCTAssertNil(ComposerDrop.route([]))
  }

  func testDroppingImagesWithFilesNotesThatTheyWentToFileMode() throws {
    let files = coordinator(FileTestPicker(nil))
    let image = project.appendingPathComponent("photo.png")
    try Data().write(to: image)
    try files.attach([image, project.appendingPathComponent("hello.txt")], imagesAsFiles: true)
    XCTAssertEqual(files.notice, "The images were attached to File Mode as files.")
    try files.attach([project])
    XCTAssertNil(files.notice)
  }

  func testPastedImageDataAttachesAndPathTextPastesAsText() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
    editor.isRichText = false
    let box = PastedItems()
    editor.attach = { box.items.append($0); return true }
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("FileModeUITests-\(UUID())"))
    defer { pasteboard.releaseGlobally() }

    pasteboard.clearContents()
    let png = try ScreenCaptureTests.png()
    pasteboard.setData(png, forType: .png)
    XCTAssertTrue(editor.attachItems(from: pasteboard))
    XCTAssertEqual(box.items, [.image(png)])
    XCTAssertTrue(editor.readablePasteboardTypes.contains(.png), "Paste stays enabled for image data")

    let path = project.appendingPathComponent("hello.txt").path
    pasteboard.clearContents()
    pasteboard.setString(path, forType: .string)
    XCTAssertFalse(editor.attachItems(from: pasteboard), "Typed or pasted text never grants file access")
    XCTAssertTrue(editor.readSelection(from: pasteboard))
    XCTAssertEqual(editor.string, path)
    XCTAssertEqual(box.items.count, 1)

    pasteboard.clearContents()
    let file = project.appendingPathComponent("hello.txt")
    pasteboard.writeObjects([file as NSURL])
    XCTAssertTrue(editor.attachItems(from: pasteboard))
    XCTAssertEqual(box.items.last, .files([file]), "A Finder file follows the drop rules")

    pasteboard.clearContents()
    editor.string = ""
    pasteboard.setString("cell text", forType: .string)
    pasteboard.setData(png, forType: .png)
    XCTAssertFalse(editor.attachItems(from: pasteboard), "Text with image data, like a spreadsheet cell, pastes as text")
    XCTAssertTrue(editor.readSelection(from: pasteboard))
    XCTAssertEqual(editor.string, "cell text")

    pasteboard.clearContents()
    let jpeg = try XCTUnwrap(NSBitmapImageRep(data: png)?.representation(using: .jpeg, properties: [:]))
    let link = "https://www.example.com/imgres?q=cow"
    pasteboard.declareTypes([.string, .URL, NSPasteboard.PasteboardType("public.jpeg"), .tiff], owner: nil)
    pasteboard.setString(link, forType: .string)
    pasteboard.setString(link, forType: .URL)
    pasteboard.setData(jpeg, forType: NSPasteboard.PasteboardType("public.jpeg"))
    pasteboard.setData(Data(count: 10), forType: .tiff)
    XCTAssertTrue(ComposerPasteboard.hasItem(pasteboard))
    XCTAssertTrue(editor.attachItems(from: pasteboard), "A browser image drag carries its link as text, and still attaches")
    XCTAssertEqual(box.items.last, .image(jpeg), "The JPEG, not the far larger TIFF")

    editor.attach = nil
    XCTAssertFalse(editor.attachItems(from: pasteboard), "Without a handler the field behaves as before")
    XCTAssertFalse(editor.readablePasteboardTypes.contains(.png))
  }

  func testFilesInsideAnAttachedFolderDoNotCountTowardTheLimit() async throws {
    let inside = try (1...16).map { index in
      let url = project.appendingPathComponent("file\(index).txt")
      try Data("\(index)".utf8).write(to: url)
      return url
    }
    let files = coordinator(FileTestPicker([project] + inside))
    await files.activate(from: .menu)
    XCTAssertNil(files.error)
    XCTAssertEqual(files.selection?.attachments.count, 1)
    XCTAssertEqual(files.selection?.attachments.first?.isDirectory, true)
  }

  func testShiftCommandAInvokesSamePickerThroughNativePanelWhileTyping() async throws {
    let picker = FileTestPicker([project])
    let files = coordinator(picker)
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    let screen = ScreenComposerCoordinator()
    screen.draft = "Keep my draft"
    let defaults = scratchDefaults()
    defaults.set(true, forKey: WelcomeSetup.completedKey)
    // A test advisor: the shared one runs the real Metal test and writes the real hardware report.
    let mac = LocalHardwareProfile(physicalMemory: 32 * LocalHardwareProfile.gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 8,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: defaults,
                                    detect: { _ in mac })
    let view = NSHostingView(rootView: AppShellView(cloudSettings: .offline(defaults: defaults), localChat: chat, screen: screen, modelAdvisor: advisor, searchSettings: .offline(defaults: defaults),
      startPreferences: StartPreferences(defaults: defaults), welcomeSetup: WelcomeSetup(defaults: defaults),
      appearance: EnigmaAppearancePreference(defaults: defaults)))
    let controller = SpotlightPanelController(contentView: view)
    controller.show()
    defer { controller.hide() }
    await chat.refreshInstalledModel()
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    let window = try XCTUnwrap(view.window)
    let picked = expectation(description: "Finder picker invoked")
    picker.onPick = { picked.fulfill() }
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: [.command, .shift], timestamp: 0, windowNumber: window.windowNumber,
      context: nil, characters: "A", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    await fulfillment(of: [picked], timeout: 3)
    await Task.yield()
    XCTAssertEqual(picker.count, 1)
    XCTAssertEqual(files.selection?.attachments.first?.url, try WorkspaceAttachment.canonicalURL(project, isDirectory: true))
    XCTAssertEqual(screen.draft, "Keep my draft")
  }

  func testAttachmentsPersistInConversationAndNewChatHasNoFileMode() async throws {
    let picker = FileTestPicker([project])
    let files = coordinator(picker)
    let store = ChatSessionStore(applicationSupportDirectory: root)
    // A chat with messages: one with none goes, files and all, with a new chat.
    let saved = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier"), ChatMessage(role: .assistant, content: "Reply")])
    try store.save([saved])
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, sessionStore: store)
    sessionWriters.append(chat.sessionWriter)
    chat.selectSession(id: saved.id)
    await files.activate(from: .menu)
    let sessionID = try XCTUnwrap(chat.selectedSessionID)
    XCTAssertEqual(sessionID, saved.id)
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().first?.workspace, files.selection)
    chat.newChat()
    XCTAssertNil(files.selection)
    XCTAssertNil(chat.selectedSession?.workspace)
    chat.selectSession(id: sessionID)
    XCTAssertNotNil(files.selection)
    XCTAssertEqual(picker.count, 1, "Returning to a chat must not silently prompt or access its files")
  }

  /// Files attached on the new-chat page make a chat held in memory only:
  /// not written, not in Recents, and gone with a new chat.
  func testFilesOnANewChatAreHeldInMemoryUntilItsFirstMessage() async throws {
    let (chat, files, store) = makeChat()
    await files.activate(from: .menu)
    let sessionID = try XCTUnwrap(chat.selectedSessionID, "Attaching files makes the chat")
    XCTAssertEqual(files.conversationID, sessionID)
    XCTAssertNotNil(chat.selectedSession?.workspace)
    XCTAssertTrue(chat.historySessions.isEmpty, "Not listed in Recents")
    let state = ChatReturnState(chat: chat, screen: nil)
    XCTAssertNil(state.lastUsedAt, "Nothing to leave yet")
    XCTAssertTrue(state.hasUnsentWork)
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "chats.json").path), "Nothing written")
    chat.newChat()
    XCTAssertNil(chat.selectedSessionID)
    XCTAssertNil(files.selection)
    XCTAssertTrue(chat.sessions.isEmpty, "The chat with no messages goes")
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertTrue(store.load().isEmpty)
  }

  func testASelectionChatLeavesAChatWithOnlyFiles() async throws {
    let (chat, files, _) = makeChat()
    await files.activate(from: .menu)
    let attached = try XCTUnwrap(chat.selectedSessionID)
    chat.startTemporaryChat(context: nil)
    XCTAssertTrue(chat.isTemporaryChat)
    XCTAssertFalse(chat.sessions.contains { $0.id == attached }, "The chat with only files goes")
  }

  func testAttachingWithRecentsFullEvictsNothing() async throws {
    let saved = Self.fullRecents()
    let (chat, files, store) = makeChat(saved: saved)
    let before = store.load().map(\.id)
    await files.activate(from: .menu)
    XCTAssertNotNil(chat.selectedSessionID)
    XCTAssertEqual(chat.historySessions.map(\.id), before)
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().map(\.id), before, "Every saved chat is kept")
  }

  func testLeavingAChatWithOnlyFilesThroughRecentsRemovesIt() async throws {
    let saved = Self.fullRecents()
    let (chat, files, store) = makeChat(saved: saved)
    let before = store.load().map(\.id)
    await files.activate(from: .menu)
    let attached = try XCTUnwrap(chat.selectedSessionID)
    chat.selectSession(id: before[1])
    XCTAssertFalse(chat.sessions.contains { $0.id == attached }, "Picking another chat removes it")
    XCTAssertNil(files.selection, "Its files go with it")

    chat.newChat()
    await files.activate(from: .menu)
    let cycled = try XCTUnwrap(chat.selectedSessionID)
    XCTAssertTrue(chat.cycleRecentChat())
    XCTAssertEqual(chat.selectedSessionID, before[0], "Cycling goes to the newest saved chat")
    XCTAssertFalse(chat.sessions.contains { $0.id == cycled }, "Cycling away removes it")
    XCTAssertEqual(chat.historySessions.map(\.id), before)
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().map(\.id), before)
  }

  func testSendingInAChatWithFilesSavesItAtTheTopWithItsFiles() async throws {
    let saved = Self.fullRecents()
    let (chat, files, store) = makeChat(saved: saved)
    let before = store.load().map(\.id)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let sessionID = try XCTUnwrap(chat.selectedSessionID)
    let finished = expectation(description: "Ordinary chat completed")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submit("Hello there")
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    XCTAssertEqual(chat.historySessions.first?.id, sessionID, "At the top of Recents")
    await chat.sessionWriter.waitForPendingWrites()
    let stored = store.load()
    XCTAssertEqual(stored.map(\.id), [sessionID] + before.dropLast(), "Written; the oldest chat goes, as for any new chat")
    XCTAssertEqual(stored.first?.title, "Hello there")
    XCTAssertEqual(stored.first?.workspace, files.selection)
    XCTAssertNotNil(stored.first?.workspace)
  }

  private func makeChat(saved: [ChatSession] = []) -> (ChatViewModel, FileModeCoordinator, ChatSessionStore) {
    let files = coordinator(FileTestPicker([project]))
    let store = ChatSessionStore(applicationSupportDirectory: root)
    if !saved.isEmpty { try? store.save(saved) }
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, sessionStore: store)
    sessionWriters.append(chat.sessionWriter)
    return (chat, files, store)
  }

  /// Ten saved chats, newest first: Recents is full.
  private static func fullRecents() -> [ChatSession] {
    (0..<ChatSessionStore.maximumRetainedSessions).map { index in
      ChatSession(messages: [ChatMessage(role: .user, content: "Chat \(index)")],
                  lastActivityAt: Date(timeIntervalSinceNow: -Double(100 + index * 10)))
    }
  }

  func testFileModeAutoUsesLocalAndOrdinaryChatDoesNotEnterAgentLoop() async throws {
    let picker = FileTestPicker([project])
    let files = coordinator(picker)
    let inference = FileUITestInference()
    let engine = FileTestEngine()
    let chat = ChatViewModel(engine: engine, files: files, fileInference: inference,
      fileCloudAvailability: { XCTFail("Safe writes must not check cloud availability"); return .available(modelID: "unused") },
      sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let finished = expectation(description: "Local file task completed")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submitFiles("Please edit hello.txt", mode: .auto, cloudProvider: .chatGPT, cloudModelID: "unused")
    XCTAssertEqual(chat.activeRequest?.route.mode, .local)
    XCTAssertNil(files.selection, "Sending clears attachments from the next draft")
    XCTAssertNil(chat.selectedSession?.workspace)
    XCTAssertEqual(chat.presentationMessages.first?.attachments, [MessageAttachment(name: "MyProject", isDirectory: true)])
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    let calls = await inference.count
    XCTAssertEqual(calls, 2)
    XCTAssertNil(files.error)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Updated locally")
    let changes = try XCTUnwrap(files.visibleChanges.first)
    XCTAssertEqual(changes.count, 1)
    await files.undo(changes)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Hello")
    chat.newChat()
    let ordinary = expectation(description: "Ordinary chat completed")
    let ordinaryToken = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in ordinary.fulfill() }
    chat.submit("Hello")
    await fulfillment(of: [ordinary], timeout: 3)
    ordinaryToken.cancel()
    let after = await inference.count
    XCTAssertEqual(after, 2)
    XCTAssertNil(files.selection)
    XCTAssertTrue(chat.messages.contains { $0.content == "Normal chat" })
  }

  /// `hello.txt` changed by a task, and by someone else since, so its Undo is refused.
  private func refusedChange(in files: FileModeCoordinator) async throws -> WorkspaceChangeSummary {
    if files.selection == nil { try files.attach([project]) }
    let tools = try files.begin(access: .readWrite)
    try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated")])
    await files.finish(workspace: tools.workspace)
    try Data("Edited since".utf8).write(to: project.appendingPathComponent("hello.txt"))
    return try XCTUnwrap(files.changes.first)
  }

  /// F7-22: each problem has one place, whose × clears it.
  func testAFileProblemShowsInItsOwnPlaceOnly() async throws {
    let files = coordinator(FileTestPicker([project]))
    let change = try await refusedChange(in: files)
    func window(_ view: some View) -> UnshownWindow {
      UnshownWindow(AnyView(view.environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
        .enigmaTheme(.paper)), test: self)
    }
    let places = [
      ("the card", window(FileAttachmentCard(files: files, access: .readWrite, isCloud: false, isBusy: false, useCodex: {}))),
      ("the changed-files line", window(FileChangeSummary(files: files, isBusy: false))),
      ("Settings", window(FileRecoveryRow(files: files))),
    ]
    let problems: [(String, () async -> Void)] = [
      ("the card", { files.error = "Only the first 16 can be attached." }),
      ("the changed-files line", { await files.undo(change) }),
      ("Settings", { await files.undo(change, inSettings: true) }),
    ]
    for (place, fail) in problems {
      await fail()
      let text = try XCTUnwrap(files.error, place)
      for (name, window) in places {
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)); window.view.layoutSubtreeIfNeeded() }
        XCTAssertEqual(window.shows(text), name == place, "\(place)'s problem in \(name)")
      }
      let shown = try XCTUnwrap(places.first { $0.0 == place }?.1)
      try await shown.press("Dismiss")
      XCTAssertNil(files.error, place)
      try await waitForUI("no problem", in: shown.view) { !shown.shows(text) }
    }
  }

  func testSavesFileProblemScreens() async throws {
    _ = try EnigmaSnapshot.directory()
    let files = coordinator(FileTestPicker([project]))
    let change = try await refusedChange(in: files)
    files.error = "Only the first 16 can be attached."
    try EnigmaSnapshot.save("file-problem-card", size: CGSize(width: 600, height: 150)) {
      FileAttachmentCard(files: files, access: .readWrite, isCloud: false, isBusy: false, useCodex: {}).padding(16)
    }
    await files.undo(change)
    try EnigmaSnapshot.save("file-problem-change", size: CGSize(width: 600, height: 110)) {
      FileChangeSummary(files: files, isBusy: false).padding(16)
    }
    await files.undo(change, inSettings: true)
    try EnigmaSnapshot.save("file-problem-settings", size: CGSize(width: 620, height: 170)) {
      FileRecoveryRow(files: files).environment(\.enigmaSettingsStyle, true).padding(16)
    }
  }

  func testSettingsProblemOutlivesTheChatAndLeavesTheComposersAlone() async throws {
    let files = coordinator(FileTestPicker([project]))
    let change = try await refusedChange(in: files)
    await files.undo(change, inSettings: true)
    XCTAssertNotNil(files.problem(in: .settings))
    XCTAssertNil(files.problem(in: .attachments), "Nor does it count as a failed send")
    files.restoreSelection(nil)
    XCTAssertNotNil(files.problem(in: .settings), "Another chat has nothing to do with it")
    files.dismissProblem(in: .attachments)
    XCTAssertNotNil(files.problem(in: .settings))
    files.dismissProblem(in: .settings)
    XCTAssertNil(files.error)

    files.error = "Choose a local model."
    _ = await files.load(change.id, inSettings: true)
    XCTAssertEqual(files.problem(in: .attachments), "Choose a local model.", "Opening a change in Settings leaves it")
    files.restoreSelection(nil)
    XCTAssertNil(files.error)
  }

  /// Settings' sheet can still hold a change that was undone in the chat meanwhile.
  func testUndoOfAChangeThatWasAlreadyUndoneIsNoProblem() async throws {
    let files = coordinator(FileTestPicker([project]))
    try files.attach([project])
    let tools = try files.begin(access: .readWrite)
    try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated")])
    await files.finish(workspace: tools.workspace)
    let change = try XCTUnwrap(files.changes.first)
    await files.undo(change)
    XCTAssertNil(files.error)
    await files.undo(change, inSettings: true)
    XCTAssertNil(files.error)
    XCTAssertFalse(files.isWorking)
  }

  /// The line under the reply hears which page is being read (F44). The page is empty, so the model is told so.
  func testAReplyShowsThatItReadsAScan() async throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 300, height: 300)
    let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
    context.beginPDFPage(nil)
    context.endPDFPage()
    context.closePDF()
    try (data as Data).write(to: project.appendingPathComponent("scan.pdf"))
    let files = coordinator(FileTestPicker([project]))
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: ScanReadingInference(),
      sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    chat.submitFiles("What does scan.pdf say?", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    let deadline = ContinuousClock.now + .seconds(20)
    while chat.isBusy || chat.activeRequest != nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    XCTAssertTrue(chat.messages.last?.content.hasSuffix("It has no words.") == true, chat.messages.last?.content ?? "")
    XCTAssertEqual(chat.messages.last?.activity?.phases.contains(.readingScan), true)
  }

  /// The chat, not only the file mode it drives: leaving, keeping and quitting each reach the saved copies.
  func testATemporaryChatsSavedCopiesGoWithItUnlessItIsKept() async throws {
    let recovery = root.appendingPathComponent("Recovery")
    func saved() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: recovery.path).filter { $0 != ".lock" }.count }
    for (name, end, expected) in [("leaving", { $0.newChat() }, 0), ("quitting", { $0.saveBeforeQuit() }, 0),
                                  ("keeping", { $0.openTemporaryChatInWindow(); $0.newChat(); $0.saveBeforeQuit() }, 1)]
      as [(String, (ChatViewModel) -> Void, Int)] {
      try Data("Hello".utf8).write(to: project.appendingPathComponent("hello.txt"))
      let files = coordinator(FileTestPicker([project]), journal: recovery)
      let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: FileUITestInference(),
        sessionStore: .init(applicationSupportDirectory: root))
      sessionWriters.append(chat.sessionWriter)
      await chat.refreshInstalledModel()
      chat.startTemporaryChat(context: nil)
      await files.activate(from: .menu)
      let finished = expectation(description: name)
      let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
      chat.submitFiles("Please edit hello.txt", mode: .auto, cloudProvider: .chatGPT, cloudModelID: "unused")
      await fulfillment(of: [finished], timeout: 3)
      token.cancel()
      XCTAssertEqual(files.changes.map(\.isTemporary), [true], name)
      XCTAssertEqual(try saved(), 1, name)
      end(chat)
      XCTAssertEqual(try saved(), expected, name)
      XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Updated locally")
    }
  }

  /// A chat too long for the local window is summarized, as on every other route, instead of failing.
  func testALongChatWithAFileIsSummarizedFirst() async throws {
    for (turns, summarizes) in [(1, false), (30, true)] {
      let support = root.appendingPathComponent("Support\(turns)")
      let files = coordinator(FileTestPicker([project]))
      let inference = SummarizingFileInference()
      let store = ChatSessionStore(applicationSupportDirectory: support)
      var session = ChatSession(title: "Long")
      for turn in 0..<turns {
        session.append(ChatMessage(role: .user, content: "Q\(turn) " + String(repeating: "q", count: 900)))
        session.append(ChatMessage(role: .assistant, content: "A\(turn) " + String(repeating: "a", count: 900)))
      }
      try store.save([session])
      let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: inference, sessionStore: store)
      sessionWriters.append(chat.sessionWriter)
      chat.selectSession(id: session.id)
      await chat.refreshInstalledModel()
      await files.activate(from: .menu)
      chat.submitFiles("What does hello.txt say?", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
      let deadline = ContinuousClock.now + .seconds(5)
      while chat.isBusy || chat.activeRequest != nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
      XCTAssertNil(files.error, "\(turns)")
      XCTAssertTrue(chat.messages.last?.content.hasSuffix("It says Hello.") == true, "\(turns)")
      let sent = await inference.sent
      XCTAssertEqual(sent.count, 1)
      let messages = try XCTUnwrap(sent.first).dropFirst().compactMap(\.content)
      if summarizes {
        XCTAssertEqual(chat.selectedSession?.summary?.text, "Notes.")
        XCTAssertTrue(messages.first?.hasPrefix(ChatCompactor.summaryPrefix) == true)
      } else {
        XCTAssertNil(chat.selectedSession?.summary)
        XCTAssertEqual(messages, session.messages.map(\.content) + ["What does hello.txt say?"], "A short chat goes as it is")
      }
      XCTAssertNotNil(chat.contextUsage)
    }
  }

  func testTranslateKeepsFileAccessReadOnlyEvenWithEditCommand() async throws {
    let files = coordinator(FileTestPicker([project]))
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: FileTranslationInference(),
      sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let finished = expectation(description: "Read-only translation completed")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submitFiles("/edit /translate hello.txt to Spanish", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    XCTAssertNil(files.error)
    XCTAssertTrue(files.visibleChanges.isEmpty)
    XCTAssertTrue(chat.selectionRevisions.isEmpty)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Hello")
    XCTAssertTrue(chat.messages.last?.content.contains("Hola") == true)
  }

  func testLocalModeEditsThroughProductionGrantAndSupportsUndo() async throws {
    let files = coordinator(FileTestPicker([project]))
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: FileUITestInference(),
      sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let finished = expectation(description: "Local edit completed")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submitFiles("Update hello.txt", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    XCTAssertEqual(chat.activeRequest?.route.mode, .local)
    XCTAssertEqual(chat.activeRequest?.route.usesNetwork, false)
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    XCTAssertNil(files.error)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Updated locally")
    await files.undo(try XCTUnwrap(files.visibleChanges.first))
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("hello.txt"), encoding: .utf8), "Hello")
  }

  /// The server a file task used is chat's own, an imported model's too, so it stays loaded for the next message.
  func testAFileTaskKeepsTheServerChatUses() async throws {
    var catalogue = FileTestEngine.defaultModel
    catalogue.visionConfiguration = LocalVisionConfiguration(projectorURL: URL(fileURLWithPath: "/tmp/mmproj.gguf"),
                                                             serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true"))
    for model in [catalogue, FileTestEngine.defaultModel] {
      try Data("Hello".utf8).write(to: project.appendingPathComponent("hello.txt"))
      let files = FileModeCoordinator(picker: FileTestPicker([project]), journalDirectory: root.appendingPathComponent("Recovery"))
      let inference = UnloadCountingInference()
      let chat = ChatViewModel(engine: FileTestEngine(model: model), files: files, fileInference: inference,
        sessionStore: .init(applicationSupportDirectory: root))
      sessionWriters.append(chat.sessionWriter)
      await chat.refreshInstalledModel()
      await files.activate(from: .menu)
      let finished = expectation(description: "Local edit completed")
      let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
      chat.submitFiles("Update hello.txt", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
      await fulfillment(of: [finished], timeout: 3)
      token.cancel()
      XCTAssertNil(files.error)
      let counted = await inference.unloads
      XCTAssertEqual(counted, 0)
    }
  }

  func testProtectedEditOffersCloudDraftWithoutSendingOrChangingFiles() async throws {
    try Data("source before".utf8).write(to: project.appendingPathComponent("code.swift"))
    let files = coordinator(FileTestPicker([project]))
    let inference = FileUITestInference(path: "code.swift")
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: inference,
      fileCloudAvailability: { .available(modelID: "configured-codex") }, sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let finished = expectation(description: "Protected edit paused")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submitFiles("Update code.swift", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    XCTAssertEqual(files.protectedWrite, .cloudRequired(paths: ["code.swift"], modelID: "configured-codex"))
    XCTAssertNil(files.selection)
    XCTAssertTrue(ChatReturnState(chat: chat, screen: nil).hasUnsentWork, "A Use Codex card keeps the chat on return")
    XCTAssertTrue(files.visibleChanges.isEmpty)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("code.swift"), encoding: .utf8), "source before")
    let calls = await inference.count
    XCTAssertEqual(calls, 1, "Do not let the local agent retry or work around a protected edit")
    // The consent action prepares the original request; only the user's subsequent Send submits it.
    let handoff = try XCTUnwrap(files.prepareProtectedCloudDraft())
    XCTAssertEqual(handoff.prompt, "Update code.swift")
    XCTAssertEqual(handoff.modelID, "configured-codex")
    XCTAssertEqual(files.selection?.attachments.first?.name, "MyProject", "Explicit cloud handoff restores the original attachment")
    XCTAssertNil(chat.activeRequest)
    XCTAssertFalse(files.isWorking)
    XCTAssertNil(files.protectedWrite)
  }

  /// The task's send took its files from the composer, and the question is still about them.
  func testAProtectedEditAsksAboutCodexAndRestoresItsRequest() async throws {
    try Data("source before".utf8).write(to: project.appendingPathComponent("code.swift"))
    let files = FileModeCoordinator(picker: FileTestPicker([project]), journalDirectory: root.appendingPathComponent("Recovery"))
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: FileUITestInference(path: "code.swift"),
      fileCloudAvailability: { .available(modelID: "configured-codex") }, sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    let defaults = scratchDefaults()
    defaults.set(true, forKey: WelcomeSetup.completedKey)
    let mac = LocalHardwareProfile(physicalMemory: 32 * LocalHardwareProfile.gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 8,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: defaults, detect: { _ in mac })
    let screen = ScreenComposerCoordinator()
    let view = NSHostingView(rootView: AppShellView(cloudSettings: .offline(defaults: defaults), localChat: chat, screen: screen,
      modelAdvisor: advisor, searchSettings: .offline(defaults: defaults), startPreferences: StartPreferences(defaults: defaults),
      welcomeSetup: WelcomeSetup(defaults: defaults), appearance: EnigmaAppearancePreference(defaults: defaults))
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }))
    let controller = SpotlightPanelController(contentView: view)
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    func shows(_ name: String) -> Bool { EnigmaMainWindowTests.Host.marker(name, in: view) != nil }
    await files.activate(from: .menu)
    chat.submitFiles("Update code.swift", mode: .local, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await waitForUI("the offer to use Codex", in: view) { !chat.isBusy && shows("Use Codex for protected edits") }

    try await clickTestControl("Use Codex for protected edits", in: view)
    try await waitForUI("the question", in: view) { shows("Asks Can Codex edit these files?") }
    try await clickTestControl("Cancel", in: view)
    try await waitForUI("the question gone", in: view) { !shows("Asks Can Codex edit these files?") }
    XCTAssertNotNil(files.protectedWrite, "Cancel keeps the offer")
    XCTAssertNil(files.selection)

    try await clickTestControl("Use Codex for protected edits", in: view)
    try await waitForUI("the question again", in: view) { shows("Asks Can Codex edit these files?") }
    try await clickTestControl("Use Codex", in: view)
    try await waitForUI("the request back in the field", in: view) {
      screen.draft == "Update code.swift" && files.selection != nil && !shows("Asks Can Codex edit these files?")
    }
    XCTAssertNil(files.protectedWrite)
    XCTAssertNil(chat.activeRequest, "Only the person's own Send sends it")

    // The answered question doesn't come back for the next files.
    files.restoreSelection(nil)
    await files.activate(from: .menu)
    try await waitForUI("the files attached again", in: view) { files.selection != nil && shows("Remove MyProject") }
    XCTAssertFalse(shows("Asks Can Codex edit these files?"))
  }

  func testAClickMeantForOneFilesCardNeverApprovesTheNext() async throws {
    let files = FileModeCoordinator(picker: FileTestPicker([project]), journalDirectory: root.appendingPathComponent("Recovery"),
                                    grantDelay: .milliseconds(300))
    for name in ["a.txt", "b.txt"] { try Data(name.utf8).write(to: project.appendingPathComponent(name)) }
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    func delete(_ name: String) async throws -> (task: Task<AgentToolResult, Never>, asked: FileQuestion) {
      let task = Task { await tools.execute(name: "delete_file", arguments: .object(["path": .string(name)])) }
      try await waitForUI("the question about \(name)") { files.confirmation != nil }
      return (task, try XCTUnwrap(files.question))
    }
    let first = try await delete("a.txt")
    files.answerConfirmation(true, to: first.asked.id)
    XCTAssertEqual(files.question, first.asked, "It only just opened")
    files.answerConfirmation(false, to: first.asked.id)
    let kept = await first.task.value
    XCTAssertFalse(kept.success, "Keep File always counts")
    let second = try await delete("b.txt")
    try await Task.sleep(for: .milliseconds(400))
    files.answerConfirmation(true, to: first.asked.id)
    XCTAssertEqual(files.question, second.asked, "A click on the card before it")
    files.answerConfirmation(true, to: second.asked.id)
    let deleted = await second.task.value
    XCTAssertTrue(deleted.success)
    XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent("a.txt").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("b.txt").path))
    await files.finish(workspace: tools.workspace)
  }

  /// A request cancelled as its question is answered must not answer the next one, even about the same file.
  func testACancelledRequestLeavesALaterQuestionOpen() async throws {
    let files = coordinator(FileTestPicker([project]))
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    let question = WorkspaceConfirmation.delete(path: "a.txt")
    let first = Task { await files.confirm(question) }
    try await waitForUI("the first question") { files.confirmation != nil }
    // Nothing below runs until the next `await`, and then in this order: the second question opens,
    // the first request's cancellation arrives, and the first request ends.
    let second = Task { await files.confirm(question) }
    first.cancel()
    files.answerConfirmation(false)
    let firstAnswer = await first.value
    XCTAssertFalse(firstAnswer)
    XCTAssertEqual(files.confirmation, question, "The second question is still open")
    files.answerConfirmation(true)
    let secondAnswer = await second.value
    XCTAssertTrue(secondAnswer, "It got its own answer")
    await files.finish(workspace: tools.workspace)
  }

  /// Once stopped, a task asks nothing more, and it holds File Mode until it has ended.
  func testAStoppedTaskAsksNothing() async throws {
    let files = coordinator(FileTestPicker([project]))
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    let open = Task { await files.confirm(.delete(path: "a.txt")) }
    try await waitForUI("the question") { files.confirmation != nil }
    files.revoke()
    let answer = await open.value
    XCTAssertFalse(answer)
    let late = await files.confirm(.delete(path: "b.txt"))
    XCTAssertFalse(late)
    XCTAssertNil(files.confirmation)
    XCTAssertTrue(files.isWorking)
    XCTAssertThrowsError(try files.begin(access: .readWrite))
    await files.finish(workspace: tools.workspace)
    XCTAssertFalse(files.isWorking)
  }

  /// Cancelling a request still ends its own question, as no.
  func testACancelledRequestEndsItsOwnQuestion() async throws {
    let files = coordinator(FileTestPicker([project]))
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    let request = Task { await files.confirm(.delete(path: "a.txt")) }
    try await waitForUI("the question") { files.confirmation != nil }
    request.cancel()
    let answer = await request.value
    XCTAssertFalse(answer)
    XCTAssertNil(files.confirmation)
    await files.finish(workspace: tools.workspace)
  }

  // MARK: Auto after a file task

  private func session(title: String = "Files", usedLocalFiles: Bool?, attachments: [MessageAttachment]?) -> ChatSession {
    var saved = ChatSession(title: title)
    var question = ChatMessage(role: .user, content: "Summarize notes.txt")
    question.attachments = attachments
    saved.append(question)
    saved.append(ChatMessage(role: .assistant, content: "The notes say the code is 4821."))
    saved.usedLocalFiles = usedLocalFiles
    return saved
  }

  private func chat(with saved: ChatSession, provider: any ChatProvider, engine: any LocalModelEngine = FileTestEngine()) async throws -> ChatViewModel {
    let store = ChatSessionStore(applicationSupportDirectory: root.appendingPathComponent(UUID().uuidString))
    try store.save([saved])
    let chat = ChatViewModel(engine: engine,
      cloudProviders: CloudProviderRegistry(openAI: provider, anthropic: provider, chatGPT: provider, gemini: provider),
      sessionStore: store, nativeToolsEnabled: false)
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    chat.selectSession(id: saved.id)
    return chat
  }

  private static let coding = "Write a Python function that parses it"
  private static let cloud = AutoRouter.CloudConfiguration(provider: .openAI, modelID: "gpt-4o-mini")
  private static let attachment = [MessageAttachment(name: "notes.txt", isDirectory: false)]

  func testAutoKeepsAChatThatUsedLocalFilesOnThisMac() async throws {
    let files = coordinator(FileTestPicker([project]))
    let provider = FileTestCloud()
    let store = ChatSessionStore(applicationSupportDirectory: root)
    let chat = ChatViewModel(engine: FileTestEngine(),
      files: files, fileInference: FileUITestInference(),
      cloudProviders: CloudProviderRegistry(openAI: provider, anthropic: provider, chatGPT: provider, gemini: provider),
      sessionStore: store, nativeToolsEnabled: false)
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    chat.submitFiles("Please edit hello.txt", mode: .auto, cloudProvider: .chatGPT, cloudModelID: "unused")
    try await waitUntilIdle(chat)
    XCTAssertEqual(chat.selectedSession?.usedLocalFiles, true)
    chat.submitAuto(Self.coding, cloud: Self.cloud)
    try await waitUntilIdle(chat)
    XCTAssertEqual(chat.autoRouteDecision?.route?.mode, .local)
    XCTAssertEqual(chat.messages.last?.content, "Normal chat")
    XCTAssertEqual(chat.messages.last?.activity?.notice, AutoRouter.localFilesStayNotice)
    XCTAssertTrue(provider.requests.isEmpty)
    // Saved with the chat, so it holds after a relaunch.
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().first?.usedLocalFiles, true)
    // Choosing Cloud still sends it.
    chat.submitCloud("Go on", provider: .openAI, modelID: "gpt-4o-mini")
    try await waitUntilIdle(chat)
    XCTAssertEqual(provider.requests.count, 1)
  }

  func testAChatSavedBeforeTheMarkStaysHereOnlyIfItHadFiles() async throws {
    for (attachments, expected) in [(Self.attachment, ChatMode.local), (nil, .cloud)] {
      let provider = FileTestCloud()
      let chat = try await chat(with: session(usedLocalFiles: nil, attachments: attachments), provider: provider)
      chat.submitAuto(Self.coding, cloud: Self.cloud)
      try await waitUntilIdle(chat)
      XCTAssertEqual(chat.autoRouteDecision?.route?.mode, expected)
      XCTAssertEqual(provider.requests.count, expected == .cloud ? 1 : 0)
    }
  }

  func testAChatWhoseFilesWentToChatGPTRoutesNormally() async throws {
    let provider = FileTestCloud()
    let chat = try await chat(with: session(usedLocalFiles: false, attachments: Self.attachment), provider: provider)
    chat.submitAuto(Self.coding, cloud: Self.cloud)
    try await waitUntilIdle(chat)
    XCTAssertEqual(chat.autoRouteDecision?.route?.mode, .cloud)
    XCTAssertEqual(provider.requests.count, 1)
  }

  func testWithoutALocalModelAutoSaysWhyItSendsNothing() async throws {
    let provider = FileTestCloud()
    let chat = try await chat(with: session(usedLocalFiles: true, attachments: Self.attachment), provider: provider,
                              engine: EmptyEngine())
    var accepted = false
    chat.submitAuto("Thanks", cloud: Self.cloud) { accepted = true }
    XCTAssertNil(chat.autoRouteDecision?.route)
    XCTAssertEqual(chat.autoRouteDecision?.limitation, .localFilesStay)
    XCTAssertFalse(accepted, "The draft stays")
    // Nor does /compact send it to Auto's cloud.
    await chat.compactNow(route: Route(mode: .cloud, providerID: CloudProviderID.openAI.rawValue, modelID: "gpt-4o-mini",
                                       usesNetwork: true, isAuto: true))
    XCTAssertEqual(chat.state, .failed(AutoRouter.localFilesStayNotice))
    XCTAssertTrue(provider.requests.isEmpty)
  }

  private func waitUntilIdle(_ chat: ChatViewModel) async throws {
    try await waitUntil("the reply to finish") { !chat.isBusy && chat.activeRequest == nil }
  }

  func testProtectedLocalFallbackIsVisibleAndUndoableWhenCloudIsUnavailable() async throws {
    try Data("source before".utf8).write(to: project.appendingPathComponent("code.swift"))
    let files = coordinator(FileTestPicker([project]))
    let chat = ChatViewModel(engine: FileTestEngine(), files: files, fileInference: FileUITestInference(path: "code.swift"),
      fileCloudAvailability: { .unavailable(reason: "No compatible cloud model.") }, sessionStore: .init(applicationSupportDirectory: root))
    sessionWriters.append(chat.sessionWriter)
    await chat.refreshInstalledModel()
    await files.activate(from: .menu)
    let finished = expectation(description: "Fallback edit completed")
    let token = chat.states.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in finished.fulfill() }
    chat.submitFiles("Update code.swift", mode: .auto, cloudProvider: .chatGPT, cloudModelID: "unused")
    XCTAssertEqual(chat.activeRequest?.route.usesNetwork, false)
    await fulfillment(of: [finished], timeout: 3)
    token.cancel()
    XCTAssertEqual(files.protectedWrite, .localFallback(paths: ["code.swift"], reason: "No compatible cloud model."))
    XCTAssertNil(files.error)
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("code.swift"), encoding: .utf8), "Updated locally")
    await files.undo(try XCTUnwrap(files.visibleChanges.first))
    XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("code.swift"), encoding: .utf8), "source before")
  }

  func testFileCardsAndReviewStatesRender() async throws {
    let picker = FileTestPicker([project])
    let files = coordinator(picker)
    await files.activate(from: .menu)
    let tools = try files.begin(access: .readWrite)
    try await tools.workspace.apply([.write(path: "hello.txt", content: "Updated"),
      .create(path: "second.txt", content: "Second"), .create(path: "third.txt", content: "Third")])
    await files.finish(workspace: tools.workspace)
    let preview = VStack(alignment: .trailing, spacing: 18) {
      FileAttachmentCard(files: files, access: .readWrite, isCloud: false, isBusy: false, useCodex: {})
      FileAttachmentCard(files: files, access: .readWrite, isCloud: true, isBusy: false, useCodex: {})
      FileChangeSummary(files: files, isBusy: false)
    }.padding(24).frame(width: 660).background(EnigmaPalette.ink.background.color)
    let view = NSHostingView(rootView: preview.enigmaTheme(.ink))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 310),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.colorSpace = .sRGB
    window.contentView = view
    view.frame = NSRect(x: 0, y: 0, width: 660, height: 310)
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    // Two pixels a point on any screen, so the count below means the same everywhere.
    let bitmap = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    // The cards' folder glyphs draw in the palette's accent text.
    let accent = EnigmaPalette.ink.accentText
    let accentPixels = (0..<bitmap.pixelsWide).reduce(0) { total, x in
      total + (0..<bitmap.pixelsHigh).filter { y in
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
        return abs(color.redComponent - accent.red) < 0.06 && abs(color.greenComponent - accent.green) < 0.06
          && abs(color.blueComponent - accent.blue) < 0.06
      }.count
    }
    // Only the glyphs' solid cores match; their antialiased edges blend into the card.
    XCTAssertGreaterThan(accentPixels, 50)
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "File Mode · Read, Edit and Undo"
    attachment.lifetime = .keepAlways
    add(attachment)
    XCTAssertEqual(files.changes.first?.count, 3)
    await files.undo(try XCTUnwrap(files.changes.first))
    XCTAssertTrue(files.changes.isEmpty)
  }
}

@MainActor
private final class PastedItems {
  var items: [ComposerPasteboard.Item] = []
}

@MainActor
private final class FileTestPicker: WorkspacePicking {
  var urls: [URL]?
  var count = 0
  var onPick: (() -> Void)?
  init(_ urls: [URL]?) { self.urls = urls }
  func pick() async -> [URL]? { count += 1; onPick?(); return urls }
}

private actor FileUITestInference: LocalToolInference {
  private(set) var count = 0
  let path: String
  private var hasRead = false
  init(path: String = "hello.txt") { self.path = path }
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    XCTAssertTrue(tools.contains { $0.name == "write_file" })
    // A whole-file edit needs the file read first; `count` counts the edit and the answer.
    if !hasRead {
      hasRead = true
      return AgentInferenceMessage(role: "assistant", content: nil, toolCalls: [AgentToolCall(id: "read",
        function: .init(name: "read_file", arguments: String(decoding: try JSONEncoder().encode(["path": path]), as: UTF8.self)))])
    }
    count += 1
    if count == 1 {
      return AgentInferenceMessage(role: "assistant", content: nil, toolCalls: [AgentToolCall(id: "edit",
        function: .init(name: "write_file", arguments: String(decoding: try JSONEncoder().encode(
          ["path": path, "content": "Updated locally"]), as: UTF8.self)))])
    }
    let content = try XCTUnwrap(messages.last { $0.role == "tool" }?.content)
    let receipt = try JSONDecoder().decode(CodexValue.self, from: Data(content.utf8))
    XCTAssertEqual(receipt["success"].bool, true)
    XCTAssertEqual(receipt["result"]["status"].string, "edited")
    XCTAssertEqual(receipt["result"]["path"].string, path)
    XCTAssertEqual(receipt["result"]["verified"].bool, true)
    XCTAssertEqual(receipt["result"]["read_back"]["text"].string, "Updated locally")
    return AgentInferenceMessage(role: "assistant", content: "Updated the file locally. Undo is available.")
  }
}

/// Writes "Notes." for a summary request, which has no tools, and answers a file task at once.
private actor SummarizingFileInference: LocalToolInference {
  private(set) var sent: [[AgentInferenceMessage]] = []
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    if tools.isEmpty { return AgentInferenceMessage(role: "assistant", content: "Notes.") }
    sent.append(messages)
    return AgentInferenceMessage(role: "assistant", content: "It says Hello.")
  }
}

/// Reads scan.pdf, then answers.
private actor ScanReadingInference: LocalToolInference {
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    guard messages.last?.role == "tool" else {
      return AgentInferenceMessage(role: "assistant", content: nil, toolCalls: [AgentToolCall(id: "read",
        function: .init(name: "read_file", arguments: #"{"path":"scan.pdf"}"#))])
    }
    return AgentInferenceMessage(role: "assistant", content: "It has no words.")
  }
}

private actor FileTestEngine: ScriptedLocalEngine {
  /// A family reviewed to change files (F27).
  static let defaultModel = LocalModel(id: "test", displayName: "Test local model", fileURL: URL(fileURLWithPath: "/tmp/model.gguf"),
                                       catalogDescriptor: WiderCatalogue.models.first { $0.familyID == "Gemma 4 12B" })
  let model: LocalModel
  init(model: LocalModel = FileTestEngine.defaultModel) { self.model = model }
  func installedModel() async -> LocalModel? { model }
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel { self.model }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.yield("Normal chat"); $0.finish() }
  }
}

/// Counts unloads around a scripted file task.
private actor UnloadCountingInference: LocalToolInference {
  private let inner = FileUITestInference()
  private(set) var unloads = 0
  func unload() async { unloads += 1 }
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    try await inner.completeTools(messages: messages, tools: tools, model: model)
  }
}

private final class FileTestCloud: ChatProvider, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [ChatRequest] = []
  var requests: [ChatRequest] { lock.withLock { recorded } }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    lock.withLock { recorded.append(request) }
    return AsyncThrowingStream { $0.yield(.token("Cloud reply")); $0.yield(.completed); $0.finish() }
  }
}

private actor FileTranslationInference: LocalToolInference {
  func completeTools(messages: [AgentInferenceMessage], tools: [AgentToolDefinition], model: LocalModel) async throws -> AgentInferenceMessage {
    XCTAssertEqual(Set(tools.map(\.name)), Set(AgentFileTools.definitions(access: .readOnly).map(\.name)))
    XCTAssertTrue(messages.last?.content?.contains(SelectionResponseMode.translate.instructions) == true)
    return AgentInferenceMessage(role: "assistant", content: "Hola")
  }
}
