import AppKit
import Combine
import LocalAuthentication
import Security
import SwiftUI
import XCTest
import Vision
@testable import Enigma

@MainActor
final class ScreenViewTests: XCTestCase {
  func testSlashCommandSuggestionsRenderWithHighlightedDraft() async throws {
    let text = "Explain /think using /"
    let view = NSHostingView(rootView: SlashCommandComposer(text: .constant(text),
      isFocused: .constant(true), isEnabled: true, availableCommands: SlashCommand.allCases, submit: {})
      .padding(.top, 360).padding(16).frame(width: 480).enigmaTheme(.ink))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = view
    window.orderFront(nil)
    defer { window.orderOut(nil) }
    view.layoutSubtreeIfNeeded()
    let editor = try composerField(in: view)
    editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    editor.completion?.refresh()
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    XCTAssertEqual(editor.string, text)
    // The draft has other text, so /compact isn't offered (F35).
    XCTAssertEqual(editor.completion?.commands, SlashCommand.allCases.filter { $0 != .compact })
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Slash command suggestions"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testMarkdownResponseRendersInBothAppearances() throws {
    let content = ####"""
      \### A cleaner response

      \* **Bold**, *italic*, `inline code`, and [a link](https://example.com).
      \* Another bullet with a longer sentence that wraps naturally in the chat.

      1. First step
      2. Second step

      > A useful quote with **emphasis**.

      ```swift
      let path = #"C:\Users\leo\notes.md"#
      ```

      | Model | Output |
      | --- | --- |
      | Local | Clean Markdown |
      | ChatGPT | Clean Markdown |
      """####
    for appearance in [EnigmaAppearance.paper, .ink] {
      let palette = appearance == .paper ? EnigmaPalette.paper : EnigmaPalette.ink
      let view = NSHostingView(rootView: TranscriptPreview(messages: [ChatMessage(role: .assistant, content: content)])
        .padding(24).frame(width: 620).background(palette.background.color).enigmaTheme(appearance))
      let size = view.fittingSize
      XCTAssertGreaterThan(size.height, 300)
      let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
      window.contentView = view
      defer { window.contentView = nil }
      view.frame = NSRect(origin: .zero, size: size)
      view.layoutSubtreeIfNeeded()
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
      attachment.name = "Markdown response"
      attachment.lifetime = .keepAlways
      add(attachment)
    }
  }

  func testSettingsPagesRender() throws {
    let credentials = ScreenTestCredentialStore()
    let settings = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "ModelCache-\(UUID())")),
      codexAvailable: { false })
    // A test advisor: the shared one runs the real Metal test and writes the real hardware report.
    let root = FileManager.default.temporaryDirectory.appending(path: "ScreenViewSettings-\(UUID())")
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let mac = LocalHardwareProfile(physicalMemory: 32 * LocalHardwareProfile.gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 12, performanceCPUCount: 8,
      availableDiskBytes: 200 * LocalHardwareProfile.gib, metalRecommendedWorkingSet: nil,
      metalMaximumBufferLength: 8 * LocalHardwareProfile.gib, lowPowerMode: false)
    let advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, trust: nil, detect: { _ in mac })
    let chat = LocalChatViewModel(engine: RepeatedPanelEngine(model: LocalModel(id: "text", displayName: "Text",
      fileURL: root.appending(path: "text.gguf"))), sessionStore: ChatSessionStore(applicationSupportDirectory: root))
    for destination in SettingsView.SettingsDestination.allCases {
      let view = NSHostingView(rootView: SettingsView(settings: settings, initialDestination: destination,
        advisor: advisor, chat: chat, search: .offline(defaults: EnigmaStorage.defaults),
        updater: AppUpdater(backend: FakeUpdaterBackend())).enigmaTheme(.ink))
      let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.windowSize), styleMask: [.borderless], backing: .buffered, defer: false)
      window.contentView = view
      defer { window.contentView = nil }
      view.layoutSubtreeIfNeeded()
      XCTAssertEqual(view.fittingSize, SettingsView.windowSize)
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
      attachment.name = "Settings · \(destination.rawValue)"
      attachment.lifetime = .keepAlways
      add(attachment)
    }
  }

  func testConversationBubblesAndSentAttachmentRender() throws {
    var outgoing = ChatMessage(role: .user, content: "Could you review the notes I attached and suggest a clearer introduction?")
    outgoing.attachments = [MessageAttachment(name: "Project notes.txt", isDirectory: false)]
    let encoded = try JSONEncoder().encode(outgoing)
    XCTAssertEqual(try JSONDecoder().decode(ChatMessage.self, from: encoded).attachments, outgoing.attachments)
    let preview = TranscriptPreview(messages: [
      outgoing,
      ChatMessage(role: .assistant, content: "Start with the purpose of the project, then explain who it helps. Keep the first paragraph focused on the reader.\n\nHere is a more direct opening you can build on."),
      ChatMessage(role: .user, content: "That feels much clearer. Thank you."),
    ], spacing: 24).padding(28).frame(width: 620, height: 390).background(EnigmaPalette.ink.background.color)
    let view = NSHostingView(rootView: preview.enigmaTheme(.ink))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 390), styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = view
    defer { window.contentView = nil }
    view.frame = NSRect(x: 0, y: 0, width: 620, height: 390)
    view.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Chat bubbles and sent attachments"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testRemovingWaitingRowKeepsFollowingButLiveScrollStillReleases() {
    let document = ConversationTestDocument(flipped: true)
    document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
    let observer = ConversationScrollObserver.ObserverView()
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = document
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = scroll
    defer { window.contentView = nil }
    observer.scrollToBottomIfFollowing()
    document.setFrameSize(NSSize(width: 400, height: 1500))
    // Simulate the offset adjustment SwiftUI makes after removing the waiting row.
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 1150))
    XCTAssertTrue(observer.followsLatest)
    observer.scrollToBottomIfFollowing()
    XCTAssertEqual(scroll.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1)
    document.setFrameSize(NSSize(width: 400, height: 1450))
    NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 1000))
    NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    observer.scrollToBottomIfFollowing()
    XCTAssertFalse(observer.followsLatest)
    XCTAssertEqual(scroll.contentView.bounds.minY, 1000, accuracy: 1)
  }

  /// Well above the end, a button goes back there, and the list follows again.
  func testGoingBackToTheEndFollowsAgain() async throws {
    let document = ConversationTestDocument(flipped: true)
    document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
    let observer = ConversationScrollObserver.ObserverView()
    let end = ChatEnd()
    observer.end = end
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = document
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = scroll
    defer { window.contentView = nil }
    observer.scrollToBottomIfFollowing()
    NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 700))
    NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    try await waitForScreenshotState { end.isAway }
    XCTAssertFalse(observer.followsLatest)
    // Close to the end on the way back is the end; the same place on the way up isn't.
    let bottom = document.bounds.maxY - scroll.contentView.bounds.height
    for (start, stop, follows) in [(CGFloat(700), bottom - 20, true), (bottom, bottom - 20, false)] {
      scroll.contentView.scroll(to: NSPoint(x: 0, y: start))
      NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: stop))
      NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
      XCTAssertEqual(observer.followsLatest, follows, "from \(start)")
    }
    observer.returnToTheEnd()
    try await waitForScreenshotState { !end.isAway && abs(scroll.contentView.bounds.maxY - document.bounds.maxY) < 2 }
    XCTAssertTrue(observer.followsLatest)
  }

  func testStreamRevisionFollowsEvenWithoutObserverFrameChanges() async throws {
    let document = ConversationTestDocument(flipped: true)
    document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
    let observer = ConversationScrollObserver.ObserverView()
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = document
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = scroll
    defer { window.contentView = nil }
    observer.scrollToBottomIfFollowing()
    // Bounds-only growth deliberately does not send the document frame notification.
    document.setBoundsSize(NSSize(width: 400, height: 1900))
    observer.contentChanged("new streamed text")
    let followed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      abs(scroll.contentView.bounds.maxY - document.bounds.maxY) < 2
    }, object: nil)
    await fulfillment(of: [followed], timeout: 2)
    XCTAssertTrue(observer.followsLatest)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY - 8))
    observer.contentChanged("more streamed text")
    observer.scrollToBottomIfFollowing()
    XCTAssertFalse(observer.followsLatest)
    XCTAssertGreaterThan(document.bounds.maxY - scroll.contentView.bounds.maxY, 2)
  }

  /// A card opening over the composer (attached files, an approval) makes the
  /// list shorter without changing its content. A reader at the end stays at
  /// the end, rather than the latest messages, and a queued message's Send
  /// now, going out of view under the card.
  func testShorterListKeepsAReaderAtTheEndThere() async throws {
    let document = ConversationTestDocument(flipped: true)
    document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
    let observer = ConversationScrollObserver.ObserverView()
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 200, width: 400, height: 300))
    scroll.documentView = document
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
    container.addSubview(scroll)
    let window = NSWindow(contentRect: container.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = container
    defer { window.contentView = nil }
    observer.scrollToBottomIfFollowing()
    XCTAssertEqual(scroll.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1)

    scroll.frame = NSRect(x: 0, y: 320, width: 400, height: 180)
    let followed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      abs(scroll.contentView.bounds.maxY - document.bounds.maxY) < 2
    }, object: nil)
    await fulfillment(of: [followed], timeout: 2)
    XCTAssertTrue(observer.followsLatest)
    scroll.frame = NSRect(x: 0, y: 200, width: 400, height: 300)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(scroll.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1, "Taller again, still at the end")

    // A reader who scrolled up keeps their place.
    NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
    NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    XCTAssertFalse(observer.followsLatest)
    scroll.frame = NSRect(x: 0, y: 320, width: 400, height: 180)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertFalse(observer.followsLatest)
    XCTAssertEqual(scroll.contentView.bounds.minY, 400, accuracy: 1)
  }

  func testOnlyANewSendBringsTheReaderBackToTheEnd() {
    let document = ConversationTestDocument(flipped: true)
    document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
    let observer = ConversationScrollObserver.ObserverView()
    observer.frame = document.bounds
    document.addSubview(observer)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    scroll.documentView = document
    let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = scroll
    defer { window.contentView = nil }
    observer.sendChanged("opened")
    observer.scrollToBottomIfFollowing()
    func scrollAway() {
      NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
      NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
      XCTAssertFalse(observer.followsLatest)
    }
    func assertStaysAway(_ revision: String, _ message: String) {
      observer.sendChanged(revision)
      observer.scrollToBottomIfFollowing()
      XCTAssertFalse(observer.followsLatest, message)
      XCTAssertEqual(scroll.contentView.bounds.minY, 400, accuracy: 1, message)
    }
    scrollAway()
    assertStaysAway("opened", "The chat as it opened isn't a send")
    observer.sendChanged("sent")
    XCTAssertTrue(observer.followsLatest, "A new send follows again")
    observer.scrollToBottomIfFollowing()
    XCTAssertEqual(scroll.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1)
    scrollAway()
    assertStaysAway("sent", "The same send again doesn't move the reader")
    assertStaysAway("opened", "Going back to an earlier send (a failed one removed) doesn't move the reader")
  }

  func testConversationScrollPreservesReadingPositionAcrossLayoutAndStreaming() throws {
    for flipped in [true, false] {
      let document = ConversationTestDocument(flipped: flipped)
      document.frame = NSRect(x: 0, y: 0, width: 400, height: 1600)
      let observer = ConversationScrollObserver.ObserverView()
      observer.frame = document.bounds
      document.addSubview(observer)
      let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
      scroll.documentView = document
      let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.contentView = scroll
      defer { window.contentView = nil }
      observer.scrollToBottomIfFollowing()
      XCTAssertTrue(observer.followsLatest)
      let bottom = scroll.contentView.bounds.minY

      // A tiny wheel/keyboard movement cancels a layout correction already queued.
      observer.setFrameSize(NSSize(width: 400, height: 1601))
      scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom + (flipped ? -8 : 8)))
      let readingPosition = scroll.contentView.bounds.minY
      XCTAssertFalse(observer.followsLatest)
      observer.scrollToBottomIfFollowing()
      XCTAssertEqual(scroll.contentView.bounds.minY, readingPosition, accuracy: 0.5)

      document.setFrameSize(NSSize(width: 400, height: 2000))
      observer.setFrameSize(document.bounds.size)
      observer.scrollToBottomIfFollowing()
      XCTAssertFalse(observer.followsLatest)
      XCTAssertEqual(scroll.contentView.bounds.minY, readingPosition, accuracy: 0.5)

      // Returning to the bottom restores following for the next streamed growth.
      let newBottom = flipped ? document.bounds.maxY - scroll.contentView.bounds.height : 0
      scroll.contentView.scroll(to: NSPoint(x: 0, y: newBottom))
      XCTAssertTrue(observer.followsLatest)
      document.setFrameSize(NSSize(width: 400, height: 2200))
      observer.setFrameSize(document.bounds.size)
      observer.scrollToBottomIfFollowing()
      XCTAssertEqual(scroll.contentView.bounds.minY,
                     flipped ? document.bounds.maxY - scroll.contentView.bounds.height : 0, accuracy: 0.5)

      // Trackpad gestures suspend following even before their first offset change.
      NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
      observer.setFrameSize(NSSize(width: 400, height: 2201))
      observer.scrollToBottomIfFollowing()
      XCTAssertFalse(observer.followsLatest)
      scroll.contentView.scroll(to: NSPoint(x: 0, y: flipped ? 100 : 1000))
      NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
      XCTAssertFalse(observer.followsLatest)
      let olderPosition = scroll.contentView.bounds.minY
      observer.scrollToBottomIfFollowing()
      XCTAssertEqual(scroll.contentView.bounds.minY, olderPosition, accuracy: 0.5)
    }
  }

  func testSentImagesStaySmallAndPreserveTheirProportions() throws {
    let sizes: [NSSize] = [
      NSSize(width: 1600, height: 800),
      NSSize(width: 800, height: 1600),
      NSSize(width: 1000, height: 1000),
    ]
    let expected: [NSSize] = [
      NSSize(width: 120, height: 60),
      NSSize(width: 48, height: 96),
      NSSize(width: 96, height: 96),
    ]
    var messages: [ChatMessage] = []
    for (index, size) in sizes.enumerated() {
      let source = NSImage(size: size, flipped: false) { bounds in
        NSColor.systemTeal.setFill()
        bounds.fill()
        NSColor.systemYellow.setFill()
        NSBezierPath(ovalIn: NSRect(x: size.width * 0.15, y: size.height * 0.25,
          width: min(size.width, size.height) * 0.4, height: min(size.width, size.height) * 0.4)).fill()
        return true
      }
      let data = try XCTUnwrap(try ScreenAttachment(image: source).messagePreview)
      let image = try XCTUnwrap(NSImage(data: data))
      let view = NSHostingView(rootView: SentImagePreview(image: image))
      XCTAssertEqual(view.fittingSize.width, expected[index].width, accuracy: 0.5)
      XCTAssertEqual(view.fittingSize.height, expected[index].height, accuracy: 0.5)
      let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
      XCTAssertLessThanOrEqual(bitmap.pixelsWide, 240)
      XCTAssertLessThanOrEqual(bitmap.pixelsHigh, 192)
      var message = ChatMessage(role: .user, content: ["What is in this image?", "Describe this portrait image.", "And this square image?"][index])
      message.imagePreview = data
      messages.append(message)
    }
    let preview = TranscriptPreview(messages: messages + [
      ChatMessage(role: .assistant, content: "Each image shows a yellow circle on a teal background."),
    ])
    .padding(24).frame(width: 440).background(EnigmaPalette.paper.background.color).enigmaTheme(.paper)
    let renderer = ImageRenderer(content: preview)
    renderer.scale = 2
    let image = try XCTUnwrap(renderer.cgImage)
    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Sent image thumbnails above message text"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testKeychainAvailabilityUsesAttributesWithoutAuthentication() throws {
    let store = KeychainCredentialStore(copyMatching: { query, _ in
      let query = query as NSDictionary
      XCTAssertNil(query[kSecReturnData])
      XCTAssertEqual(query[kSecReturnAttributes] as? Bool, true)
      XCTAssertEqual((query[kSecUseAuthenticationContext] as? LAContext)?.interactionNotAllowed, true)
      return errSecSuccess
    })
    XCTAssertTrue(try store.containsAPIKey(for: .openAI))
    for status in [errSecItemNotFound, errSecInteractionNotAllowed] {
      let unavailable = KeychainCredentialStore(copyMatching: { _, _ in status })
      XCTAssertFalse(try unavailable.containsAPIKey(for: .openAI))
    }
  }

  func testCloudAvailabilityDoesNotReadTheSecretDuringScreenRouting() throws {
    let credentials = PresenceOnlyCredentials()
    let settings = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "ModelCache-\(UUID())")),
      codexAvailable: { false })
    XCTAssertTrue(settings.hasCloudAccess(for: .openAI))
  }

  func testComposerSearchSettingsDoNotReadTheSecret() {
    XCTAssertTrue(WebSearchSettings(credentials: PresenceOnlyCredentials()).hasAPIKey)
  }

  func testFullPanelRetainsContentDuringScreenSubmission() async throws {
    try await verifyFullPanelScreenSubmission(searchEnabled: false)
  }

  func testFullPanelCombinesScreenAndSearchDuringRapidStreaming() async throws {
    try await verifyFullPanelScreenSubmission(searchEnabled: true)
  }

  func testCombinedCommandsSearchBeforeAutomaticScreenSubmission() async throws {
    for commands in ["/screen /search", "/search /screen", "/SCREEN /SEARCH", "/screen /search /screen /search"] {
      try await verifyFullPanelScreenSubmission(searchEnabled: true, commands: commands)
    }
  }

  /// What the 5-minute return reads from the chat and the composer.
  @MainActor
  func testChatReturnStateCountsTheDraftScreenshotAndFiles() async throws {
    let used = Date(timeIntervalSince1970: 1_800_000_000)
    let directory = FileManager.default.temporaryDirectory.appending(path: "ChatReturnState-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ChatSessionStore(applicationSupportDirectory: directory)
    let saved = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier")], lastActivityAt: used)
    try store.save([saved])
    let chat = LocalChatViewModel(engine: RepeatedPanelEngine(model: LocalModel(id: "text", displayName: "Text", fileURL: directory.appending(path: "text.gguf"))), sessionStore: store)
    let screen = ScreenComposerCoordinator(captureService: PreviewCapture(), ocrService: PreviewOCR())
    XCTAssertEqual(ChatReturnState(chat: chat, screen: screen), ChatReturnState(lastUsedAt: nil), "No chat open")
    chat.startTemporaryChat(context: ConversationContext(sourceName: "Editor", text: "Selected"))
    XCTAssertNotNil(chat.selectedSessionID)
    XCTAssertNil(ChatReturnState(chat: chat, screen: screen).lastUsedAt, "An empty selection chat: nothing to leave")
    chat.selectSession(id: saved.id)
    XCTAssertEqual(ChatReturnState(chat: chat, screen: screen), ChatReturnState(lastUsedAt: used))
    screen.draft = "  "
    XCTAssertFalse(ChatReturnState(chat: chat, screen: screen).hasUnsentWork, "Only spaces")
    screen.draft = "Half a question"
    XCTAssertTrue(ChatReturnState(chat: chat, screen: screen).hasUnsentWork)
    screen.draft = ""
    _ = await screen.capture()
    XCTAssertNotNil(screen.attachment)
    XCTAssertTrue(ChatReturnState(chat: chat, screen: screen).hasUnsentWork, "A screenshot")
    screen.removeAttachment()
    chat.files.restoreSelection(WorkspaceSelection(attachments: [try .select(directory)]))
    XCTAssertTrue(ChatReturnState(chat: chat, screen: screen).hasUnsentWork, "Attached files")
  }

  func testLongScreenSearchConversationSettlesAtBottom() async throws {
    try await verifyFullPanelScreenSubmission(searchEnabled: true, historyCount: 40)
  }

  private func verifyFullPanelScreenSubmission(searchEnabled: Bool, commands: String? = nil, historyCount: Int = 0) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenPanel-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let suite = "ScreenPanel-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "localModelOnboardingDismissed")
    defaults.set(ChatMode.auto.rawValue, forKey: StartPreferences.modeKey)
    addTeardownBlock {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults().removePersistentDomain(forName: suite)
    }
    let stream = AsyncThrowingStream<String, Error>.makeStream()
    let started = expectation(description: "Screen request reaches local text model")
    var model = LocalModel(id: "text", displayName: "Qwen2.5 3B Instruct Q8_0", fileURL: directory.appendingPathComponent("text.gguf"))
    // F35 CP3: room for the whole long history, so it isn't summarized (that would use the reply's stream).
    model.runtimeContextWindow = 32_768
    let engine = PanelScreenEngine(model: model, response: stream.stream, started: { started.fulfill() })
    let search = PanelSearch()
    let store = ChatSessionStore(applicationSupportDirectory: directory)
    if historyCount > 0 {
      let history = (0..<historyCount).map { index in
        ChatMessage(role: index.isMultiple(of: 2) ? .user : .assistant,
          content: "Earlier message \(index). " + String(repeating: "A longer reply with wrapping text. ", count: 1 + index % 12))
      }
      try store.save([ChatSession(messages: history)])
    }
    let chat = LocalChatViewModel(engine: engine, webSearch: search,
                                 sessionStore: store)
    // Launch opens a new chat; continue the saved one.
    if let saved = store.load().first { chat.selectSession(id: saved.id) }
    await chat.refreshInstalledModel()
    let screen = ScreenComposerCoordinator(captureService: PreviewCapture(), ocrService: PreviewOCR())
    let credentials = ScreenTestCredentialStore()
    let cloud = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: directory),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false })
    let advisor = LocalModelAdvisor(directory: directory, modelsDirectory: directory, defaults: defaults, trust: nil)
    await advisor.start(installedModels: [model])
    let view = NSHostingView(rootView: AppShellView(cloudSettings: cloud,
      localChat: chat, screen: screen, modelAdvisor: advisor,
      searchSettings: WebSearchSettings(credentials: PresenceOnlyCredentials(), defaults: defaults),
      startPreferences: StartPreferences(defaults: defaults), welcomeSetup: WelcomeSetup(defaults: defaults),
      appearance: EnigmaAppearancePreference(defaults: defaults))
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .transaction { if historyCount == 0 { $0.disablesAnimations = true } })
    let sizes = PanelSizeStore(defaults: defaults)
    sizes.save(NSSize(width: 752, height: 462))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view)
    controller.show()
    defer { controller.hide() }
    let prompt = "What is the answer to this piece of code?"
    if let commands {
      view.layoutSubtreeIfNeeded()
      screen.draft = commands + " " + prompt
      // Submit in the same turn, before SwiftUI can run an onChange action.
      try submitComposer(in: view)
    } else {
      _ = await screen.capture()
      screen.draft = (searchEnabled ? "/search " : "") + prompt
      try await renderPanel(view, state: "attached")
      XCTAssertEqual(screen.draft, (searchEnabled ? "/search " : "") + prompt)
      try submitComposer(in: view)
    }
    await fulfillment(of: [started], timeout: 5)
    try await renderPanel(view, state: "loading")
    let reply = expectation(description: "First reply appears")
    let replyToken = chat.$sessions.filter { $0.flatMap(\.messages).contains { $0.content == "The answer is values.count." } }
      .prefix(1).sink { _ in reply.fulfill() }
    stream.continuation.yield("The answer is values.count.")
    await fulfillment(of: [reply], timeout: 5)
    replyToken.cancel()
    try await renderPanel(view, state: "reply")
    if searchEnabled && historyCount == 0 && commands == nil {
      try await verifyActivityExpansion(in: view, chat: chat)
    }
    if searchEnabled {
      // The chat's own list: the scroll view whose content follows the end of the chat.
      let scroll = try XCTUnwrap(descendants(view).compactMap { $0 as? NSScrollView }
        .first { descendants($0).contains { $0 is ConversationScrollObserver.ObserverView } })
      let suffix = String(repeating: " More detail.", count: 80)
      let bottom = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        guard let document = scroll.documentView,
              chat.messages.last?.content == "The answer is values.count." + suffix else { return false }
        return document.bounds.height > scroll.contentView.bounds.height
          // The last message ends before the list's bottom padding.
          && abs(scroll.documentVisibleRect.maxY - document.bounds.maxY) <= 25
      }, object: nil)
      let burst = expectation(description: "All rapid reply fragments appear")
      let burstToken = chat.$sessions.filter {
        $0.flatMap(\.messages).last?.content == "The answer is values.count." + suffix
      }.prefix(1).sink { _ in burst.fulfill() }
      for _ in 0..<80 { stream.continuation.yield(" More detail.") }
      // 80 fragments with a layout each: 5 s was too short on CI's runners (failed on F29 and F30).
      await fulfillment(of: [burst, bottom], timeout: 15)
      XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0,
                           "Expected a scroll, visible: \(scroll.documentVisibleRect), document: \(String(describing: scroll.documentView?.bounds))")
      burstToken.cancel()
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      if historyCount > 0 {
        let observer = try XCTUnwrap(descendants(view).compactMap { $0 as? ConversationScrollObserver.ObserverView }.first)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY - 8))
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(observer.followsLatest, "Even a small scroll must let the reader leave the bottom")
        let readingPosition = scroll.contentView.bounds.minY
        let extra = String(repeating: " Additional streamed detail.", count: 40)
        let received = expectation(description: "Reply grows while reading history")
        let receivedToken = chat.$sessions.filter { $0.flatMap(\.messages).last?.content.hasSuffix(extra) == true }
          .prefix(1).sink { _ in received.fulfill() }
        stream.continuation.yield(extra)
        await fulfillment(of: [received], timeout: 5)
        receivedToken.cancel()
        view.layoutSubtreeIfNeeded()
        observer.scrollToBottomIfFollowing()
        XCTAssertFalse(observer.followsLatest)
        XCTAssertEqual(scroll.contentView.bounds.minY, readingPosition, accuracy: 2,
                       "Streaming must not pull the reader back to the newest reply")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        view.layoutSubtreeIfNeeded()
        observer.scrollToBottomIfFollowing()
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 2, "The oldest messages remain reachable")
      }
    }
    let done = expectation(description: "Request finished")
    let token = chat.$state.filter { $0 == .idle }.prefix(1).sink { _ in done.fulfill() }
    stream.continuation.finish()
    await fulfillment(of: [done], timeout: 5)
    token.cancel()
    if !searchEnabled { try await renderPanel(view, state: "finished") }
    XCTAssertNil(screen.attachment)
    XCTAssertFalse(chat.isBusy)
    let queries = await search.queries
    XCTAssertEqual(queries, searchEnabled ? ["Swift values.count meaning"] : [])
    XCTAssertEqual(chat.messages.count, historyCount + 2)
    XCTAssertEqual(chat.messages[historyCount].content, prompt)
    XCTAssertEqual(chat.messages.last?.searchSources, searchEnabled ? [PanelSearch.source] : nil)
    XCTAssertEqual(screen.draft, "")
  }

  func testRepeatedScreenSubmissionsKeepFullPanelInsideWindow() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RepeatedScreenPanel-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let suite = "RepeatedScreenPanel-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "localModelOnboardingDismissed")
    defaults.set(ChatMode.auto.rawValue, forKey: StartPreferences.modeKey)
    addTeardownBlock {
      try? FileManager.default.removeItem(at: directory)
      UserDefaults().removePersistentDomain(forName: suite)
    }
    let model = LocalModel(id: "text", displayName: "Text", fileURL: directory.appendingPathComponent("text.gguf"))
    let engine = RepeatedPanelEngine(model: model)
    let store = ChatSessionStore(applicationSupportDirectory: directory)
    let chat = LocalChatViewModel(engine: engine, sessionStore: store)
    await chat.refreshInstalledModel()
    // Launch opens no chat: the first request makes one, and the next stays in it.
    var session: UUID?
    let screen = ScreenComposerCoordinator(captureService: PreviewCapture(), ocrService: PreviewOCR())
    let credentials = ScreenTestCredentialStore()
    let cloud = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: directory),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false })
    let advisor = LocalModelAdvisor(directory: directory, modelsDirectory: directory, defaults: defaults, trust: nil)
    await advisor.start(installedModels: [model])
    let view = NSHostingView(rootView: AppShellView(cloudSettings: cloud,
      localChat: chat, screen: screen, modelAdvisor: advisor,
      searchSettings: WebSearchSettings(credentials: PanelSearchCredentials(), defaults: defaults),
      startPreferences: StartPreferences(defaults: defaults), welcomeSetup: WelcomeSetup(defaults: defaults),
      appearance: EnigmaAppearancePreference(defaults: defaults))
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }))
    let sizes = PanelSizeStore(defaults: defaults)
    sizes.save(NSSize(width: 752, height: 462))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view)
    controller.show()
    defer { controller.hide() }
    let window = try XCTUnwrap(view.window)

    for size in [NSSize(width: 1200, height: 780), NSSize(width: 640, height: 420)] {
      window.setContentSize(size)
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      let field = try composerField(in: view)
      XCTAssertTrue(view.bounds.contains(view.convert(field.bounds, from: field)))
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
      attachment.name = "Main window \(Int(size.width))"
      attachment.lifetime = .keepAlways
      add(attachment)

      let composerFrame = view.convert(field.bounds, from: field)
      screen.draft = "Explain /think using /"
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      XCTAssertTrue(window.makeFirstResponder(field))
      await Task.yield()
      field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
      field.completion?.refresh()
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      // Retargeted (CP8): /search and /maps are offered with no key.
      XCTAssertEqual(field.completion?.commands, SlashCommand.available(hasChat: false))
      XCTAssertEqual(view.convert(field.bounds, from: field), composerFrame,
                     "Suggestions must not resize or move the compact composer")
      XCTAssertEqual(field.font?.pointSize, 15, "The composer's field is 15 pt at every width")
      let deadline = ContinuousClock.now.advanced(by: .seconds(2))
      var menuText = ""
      var menuPNG = Data()
      repeat {
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let menuBitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: menuBitmap)
        menuText = try await ScreenOCRService().recognize(XCTUnwrap(menuBitmap.cgImage)).text.lowercased()
        menuPNG = try XCTUnwrap(menuBitmap.representation(using: .png, properties: [:]))
      } while !menuText.contains("search the web") && ContinuousClock.now < deadline
      XCTAssertTrue(menuText.contains("search the web"), "Suggestions must be visibly rendered, search first, with no key: \(menuText)")
      let menuAttachment = XCTAttachment(data: menuPNG, uniformTypeIdentifier: "public.png")
      menuAttachment.name = "Enigma slash commands \(Int(size.width))"
      menuAttachment.lifetime = .keepAlways
      add(menuAttachment)
      field.completion?.dismiss()
      screen.draft = ""
    }
    window.setContentSize(NSSize(width: 752, height: 462))

    view.layoutSubtreeIfNeeded()
    XCTAssertFalse(descendants(view).compactMap { $0 as? NSScrollView }.contains {
      let frame = view.convert($0.bounds, from: $0)
      return frame.minX < 30 && frame.width >= 176 && frame.width < 270
    }, "History must be hidden when the app starts")
    NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
    try await assertPanelControls(view, phase: "history opened from hidden startup")

    screen.draft = "Preserve this draft while toggling history"
    NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    let hiddenBitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: hiddenBitmap)
    XCTAssertNotNil(EnigmaMainWindowTests.Host.marker("Bar help", in: view), "Help must remain visible without the sidebar")
    XCTAssertEqual(screen.draft, "Preserve this draft while toggling history")
    XCTAssertEqual(chat.selectedSessionID, session)
    let hiddenPNG = try XCTUnwrap(hiddenBitmap.representation(using: .png, properties: [:]))
    let hiddenAttachment = XCTAttachment(data: hiddenPNG, uniformTypeIdentifier: "public.png")
    hiddenAttachment.name = "Hidden history with accessible Help"
    hiddenAttachment.lifetime = .keepAlways
    add(hiddenAttachment)
    NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
    await Task.yield()
    try await assertPanelControls(view, phase: "sidebar restored")
    XCTAssertEqual(chat.selectedSessionID, session)
    screen.draft = ""

    // The layout failure is also reachable on a first blocked request; it
    // depends on the detail's measurement, not a global submission counter.
    screen.draft = "Describe the colors in this diagram."
    _ = await screen.capture()
    try await assertPanelControls(view, phase: "fresh attachment")
    try submitComposer(in: view)
    try await assertPanelControls(view, phase: "first blocked request")
    XCTAssertNotNil(screen.error)
    XCTAssertTrue(chat.messages.isEmpty)
    XCTAssertNil(chat.selectedSessionID, "A blocked request makes no chat")
    XCTAssertTrue(engine.requests.isEmpty)
    screen.removeAttachment()

    for cycle in 1...2 {
      screen.draft = "Explain the code in capture \(cycle)."
      if cycle == 1 {
        _ = await screen.capture()
        let original = screen.attachment?.id
        _ = await screen.capture() // Two captures without two submissions.
        XCTAssertNotEqual(screen.attachment?.id, original)
        XCTAssertTrue(engine.requests.isEmpty)
      } else {
        screen.draft = "/screen " + screen.draft
      }
      try await assertPanelControls(view, phase: "before request \(cycle)")
      let completed = expectation(description: "Request \(cycle) completed")
      let token = chat.$state.dropFirst().filter { $0 == .idle }.prefix(1).sink { _ in completed.fulfill() }
      try submitComposer(in: view)
      await fulfillment(of: [completed], timeout: 5)
      token.cancel()
      try await assertPanelControls(view, phase: "submission \(cycle)")
      if cycle == 1 { session = try XCTUnwrap(chat.selectedSessionID) }
      XCTAssertEqual(chat.selectedSessionID, session)
      XCTAssertEqual(chat.messages.filter { $0.role == .user }.count, cycle)
      XCTAssertEqual(engine.requests.count, cycle)
      XCTAssertNil(screen.attachment)
      XCTAssertEqual(screen.draft, "")
      XCTAssertFalse(screen.isEnabled)
      XCTAssertFalse(screen.isBusy)
      XCTAssertNil(chat.activeRequest)
      XCTAssertEqual(chat.state, .idle)
      XCTAssertFalse(chat.isBusy)
      XCTAssertTrue(controller.isVisible)
      XCTAssertTrue(window.isKeyWindow)
      XCTAssertTrue(window.firstResponder === (try composerField(in: view)), "The completed request must return keyboard focus to the composer")
      XCTAssertFalse(window.ignoresMouseEvents)
    }
    await chat.sessionWriter.waitForPendingWrites()
    XCTAssertEqual(store.load().first?.messages.filter { $0.role == .user }.map(\.content),
      ["Explain the code in capture 1.", "Explain the code in capture 2."])

    // A blocked vision route adds a wrapped error without starting a producer.
    // This was the exact second-send reflow observed in the signed app.
    _ = await screen.capture()
    screen.draft = "Describe the image."
    screen.error = "Visual analysis requires a local vision model or screenshot-upload permission in Settings → Privacy."
    try await assertPanelControls(view, phase: "blocked vision")
    XCTAssertEqual(engine.requests.count, 2)
    XCTAssertNotNil(screen.attachment)
    screen.removeAttachment()
    try await assertPanelControls(view, phase: "removed attachment")
  }

  private func pressActivityStatus(in view: NSView) throws {
    view.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
    let label = try XCTUnwrap(request.results?.filter {
      $0.topCandidates(1).first?.string.lowercased().contains("generating response") == true
    }.max { $0.boundingBox.midY < $1.boundingBox.midY })
    let point = NSPoint(x: label.boundingBox.midX * view.bounds.width,
      y: (view.isFlipped ? 1 - label.boundingBox.midY : label.boundingBox.midY) * view.bounds.height)
    let window = try XCTUnwrap(view.window)
    let location = view.convert(point, to: nil)
    for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
      window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location,
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }
  }

  private func verifyActivityExpansion(in view: NSView, chat: LocalChatViewModel) async throws {
    let originalSize = view.bounds.size
    view.window?.setContentSize(NSSize(width: 752, height: 760))
    await Task.yield()
    view.layoutSubtreeIfNeeded()
    try pressActivityStatus(in: view)
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    // The sources themselves open from the finished reply's meta line (F11).
    let expectedLabels = ["selected 1 source"]
    var text = ""
    var png = Data()
    // The panel can take a moment to expand into view.
    repeat {
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      view.window?.displayIfNeeded()
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      text = try await ScreenOCRService().recognize(XCTUnwrap(bitmap.cgImage)).text.lowercased()
    } while !expectedLabels.allSatisfy(text.contains) && ContinuousClock.now < deadline
    for label in expectedLabels { XCTAssertTrue(text.contains(label), "Expected \(label): \(text)") }
    XCTAssertEqual(chat.messages.last?.activity?.sources, [PanelSearch.source])
    let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    attachment.name = "Live activity in the app"
    attachment.lifetime = .keepAlways
    add(attachment)
    try pressActivityStatus(in: view)
    await Task.yield()
    view.window?.setContentSize(originalSize)
  }

  private func submitComposer(in view: NSView) throws {
    let window = try XCTUnwrap(view.window)
    XCTAssertTrue(window.makeFirstResponder(try composerField(in: view)))
    let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
  }

  private func composerField(in view: NSView) throws -> SlashCommandTextView {
    try XCTUnwrap(descendants(view).compactMap { $0 as? SlashCommandTextView }.first)
  }

  private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(descendants)
  }

  private func assertPanelControls(_ view: NSView, phase: String) async throws {
    try await waitForUI("visible, editable composer during \(phase)", in: view) {
      guard let editor = composerEditor(in: view) else { return false }
      return editor.isEditable && !editor.isHiddenOrHasHiddenAncestor
        && view.bounds.contains(view.convert(editor.bounds, from: editor))
    }
    let field = try composerField(in: view)
    let fieldFrame = view.convert(field.bounds, from: field)
    XCTAssertTrue(view.bounds.contains(fieldFrame), "Composer outside panel during \(phase): \(fieldFrame)")
    XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
    XCTAssertTrue(field.isEditable)
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let rendered = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    rendered.name = "Repeated Screen · \(phase)"
    rendered.lifetime = .keepAlways
    add(rendered)
    let text = try await ScreenOCRService().recognize(try XCTUnwrap(bitmap.cgImage)).text.lowercased()
    // Verify the actual sidebar, its scroll content, and its position in the
    // panel: flush with the window's left, top, and bottom edges.
    func sidebarScroll() -> NSScrollView? {
      descendants(view).compactMap { $0 as? NSScrollView }.first { view.convert($0.bounds, from: $0).minX < 30 }
    }
    // Settled, not just close: the sidebar slides in, and its last frames sit a fraction of a point off.
    try await waitForUI("the sidebar in place during \(phase)", in: view) {
      sidebarScroll().map { view.bounds.contains(view.convert($0.bounds, from: $0)) } ?? false
    }
    let history = try XCTUnwrap(sidebarScroll())
    let historyFrame = view.convert(history.bounds, from: history)
    XCTAssertFalse(history.isHiddenOrHasHiddenAncestor)
    XCTAssertGreaterThanOrEqual(historyFrame.width, 176)
    XCTAssertLessThan(historyFrame.width, 270)
    XCTAssertEqual(historyFrame.minY, 0, accuracy: 1, "Sidebar moved during \(phase)")
    XCTAssertEqual(historyFrame.height, view.bounds.height, accuracy: 1)
    XCTAssertTrue(view.bounds.contains(historyFrame), "History outside panel during \(phase)")
    XCTAssertGreaterThan(try XCTUnwrap(history.documentView).frame.height, 0)
    XCTAssertTrue(text.contains("auto"), "Composer mode missing during \(phase): \(text)")
  }

  private func renderPanel(_ view: NSView, state: String) async throws {
    let expected = switch state {
    case "attached": ["part of your screen", "what is the answer"]
    case "loading": ["thinking", "what is the answer"]
    case "reply": ["the answer is", "generating response"]
    default: ["the answer is", "local ocr"]
    }
    // Real animations can leave labels temporarily transparent. Wait for the
    // same required pixels instead of assuming one main-actor yield is enough.
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    var text = ""
    var png = Data()
    repeat {
      await Task.yield()
      view.layoutSubtreeIfNeeded()
      view.window?.displayIfNeeded()
      let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      text = try await ScreenOCRService().recognize(XCTUnwrap(bitmap.cgImage)).text.lowercased()
    } while !expected.allSatisfy(text.contains) && ContinuousClock.now < deadline
    // While a request runs, Send becomes the Stop glyph.
    if state == "loading" || state == "reply" {
      XCTAssertNotNil(EnigmaMainWindowTests.Host.marker("Stop response", in: view), "Stop is offered during \(state)")
    }
    let rendered = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
    rendered.name = "Screen panel · \(state)"
    rendered.lifetime = .keepAlways
    add(rendered)
    XCTAssertEqual(view.bounds.size, NSSize(width: 752, height: 462))
    if state == "reply" || state == "finished" {
      // OCR can merge the placeholder with adjacent tool icons. Inspect the
      // native field and its visible bounds to verify the actual composer instead.
      let field = try composerField(in: view)
      XCTAssertEqual(field.string, "")
      XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
      XCTAssertTrue(view.bounds.contains(view.convert(field.bounds, from: field)))
    }
    for phrase in expected {
      XCTAssertTrue(text.contains(phrase), "Visible panel content missing during \(state): \(phrase)")
    }
  }

  func testCompactCaptureShowsRetakeAndRemoveAndExcludesRemovedImageFromNextRequest() async throws {
    for command in ["/screen", "/snapshot"] {
      let fixture = try await makeScreenshotComposer(compact: true, mode: .cloud)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      try await editScreenshotComposer(command, in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment != nil && !fixture.screen.isBusy }
      XCTAssertEqual(fixture.screen.draft, "")
      XCTAssertTrue(fixture.chat.isTemporaryChat)
      XCTAssertTrue(fixture.controller.isSelectionComposer, "A standalone capture must wait for a question")
      XCTAssertTrue(fixture.engine.requests.isEmpty)
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      XCTAssertNil(fixture.window.attachedSheet)
      XCTAssertEqual(fixture.screen.attachment?.source, command == "/screen" ? .fullDesktop : .screenRegion)
      let originalID = try XCTUnwrap(fixture.screen.attachment?.id)
      let text = try screenshotText(in: fixture.view, name: "compact-\(command.dropFirst())")
      XCTAssertTrue(text.contains(command == "/screen" ? "all your displays" : "part of your screen"), text)
      XCTAssertTrue(text.contains("only its text goes to"), text)
      XCTAssertTrue(text.contains("retake"), text)
      XCTAssertNotNil(EnigmaMainWindowTests.Host.marker("Remove", in: fixture.view))
      let editor = try composerField(in: fixture.view)
      XCTAssertTrue(fixture.view.bounds.contains(fixture.view.convert(editor.bounds, from: editor)))

      try await editScreenshotComposer("Explain the attached passage", in: fixture)
      await settleScreenshotView(fixture.view)
      XCTAssertEqual(fixture.screen.attachment?.id, originalID)
      try await pressScreenshotControl("Retake", in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment?.id != originalID && !fixture.screen.isBusy }
      XCTAssertEqual(fixture.capture.desktopCount, command == "/screen" ? 2 : 0)
      XCTAssertEqual(fixture.capture.regionCount, command == "/snapshot" ? 2 : 0)
      XCTAssertEqual(fixture.screen.draft, "Explain the attached passage")
      await settleScreenshotView(fixture.view)
      try await pressScreenshotControl("Remove", in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment == nil }
      XCTAssertFalse(fixture.screen.isEnabled)
      XCTAssertEqual(fixture.screen.draft, "Explain the attached passage")
      await settleScreenshotView(fixture.view)
      XCTAssertFalse(try screenshotText(in: fixture.view).contains("retake"))
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { !fixture.cloudProvider.requests.isEmpty && !fixture.chat.isBusy }
      let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
      XCTAssertNil(request.image)
      XCTAssertFalse(request.allowsCloudImages)
      XCTAssertTrue(request.messages.last?.content.contains("Selected passage fixture") == true)
      XCTAssertFalse(request.messages.contains { $0.content.contains("values.count") || $0.imagePreview != nil })
      XCTAssertNil(fixture.chat.messages.first?.imagePreview)
      XCTAssertTrue(fixture.engine.requests.isEmpty)
      XCTAssertFalse(fixture.settings.allowCloudScreenshots)
    }
  }

  func testRealComposerAttachesPastedImageAndRefusesItDuringAReply() async throws {
    let stream = AsyncThrowingStream<String, Error>.makeStream()
    let started = expectation(description: "The reply streams")
    let fixture = try await makeScreenshotComposer(response: stream.stream, streamStarted: { started.fulfill() })
    defer { fixture.controller.hide(); fixture.window.contentView = nil; stream.continuation.finish() }
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ScreenViewTests-\(UUID())"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    pasteboard.setData(try ScreenCaptureTests.png(), forType: .png)
    let field = try composerField(in: fixture.view)
    XCTAssertTrue(field.attachItems(from: pasteboard))
    try await waitForScreenshotState { fixture.screen.attachment?.source == .attachedImage && !fixture.screen.isBusy }
    let attachedID = fixture.screen.attachment?.id

    fixture.screen.removeAttachment()
    try await editScreenshotComposer("Stream a response", in: fixture)
    try submitComposer(in: fixture.view)
    await fulfillment(of: [started], timeout: 3)
    XCTAssertTrue(fixture.chat.isBusy)
    _ = try composerField(in: fixture.view).attachItems(from: pasteboard)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertNil(fixture.screen.attachment, "Pastes are refused while a reply runs")
    XCTAssertEqual(fixture.chat.appleMessages.issue?.message, ComposerSubmission.attachWhileBusyMessage, "and say so")
    XCTAssertEqual(try composerField(in: fixture.view).canAttach?(), false, "A drag isn't offered a drop it would refuse")
    XCTAssertNotNil(attachedID)
  }

  /// The picture's row may only say it stays when nothing of it, its text included, could go.
  func testAnAttachedPictureSaysWhereItGoes() {
    func place(_ mode: ChatMode, local: Bool = true, to recipient: String? = "OpenAI", pictures: Bool = true) -> ScreenAttachmentPlace {
      .make(mode: mode, hasLocalModel: local, recipient: recipient, sendsPictures: pictures)
    }
    let here = ScreenAttachmentPlace(staysHere: true, text: "stays on this Mac")
    XCTAssertEqual(place(.local), here)
    XCTAssertEqual(place(.auto, to: nil), here)
    XCTAssertEqual(place(.cloud), .init(staysHere: false, text: "goes to OpenAI when you send"))
    XCTAssertEqual(place(.cloud, pictures: false), .init(staysHere: false, text: "only its text goes to OpenAI when you send"))
    XCTAssertEqual(place(.auto), .init(staysHere: false, text: "may go to OpenAI when you send"))
    XCTAssertEqual(place(.auto, local: false), .init(staysHere: false, text: "goes to OpenAI when you send"))
    XCTAssertEqual(place(.auto, pictures: false), .init(staysHere: false, text: "only its text may go to OpenAI when you send"))
  }

  func testAttachedImageLabelsNameTheImageAndTheCardHasNoRetake() async throws {
    let image = try XCTUnwrap(NSImage(data: try ScreenCaptureTests.png()))
    let attached = try ScreenAttachment(image: image, source: .attachedImage)
    XCTAssertEqual(attached.source.label, "Attached image")
    let consent = ScreenUploadConsent(attachment: attached, provider: .gemini)
    XCTAssertEqual(consent.title, "Send this picture to Gemini?")
    XCTAssertEqual(consent.scope, "an image you attached")
    XCTAssertEqual(consent.explanation, "Gemini will see this picture, under its own data policy.")
    XCTAssertTrue(ScreenSettings.savedPermissionExplanation.contains("and attached images"))
    XCTAssertTrue(ScreenUploadConsent.lasts.contains("Settings → Privacy"), "Where the switch is")
    let region = ScreenUploadConsent(attachment: try ScreenAttachment(image: image, source: .screenRegion), provider: .gemini)
    XCTAssertEqual(region.scope, "part of your screen")
    let free = ScreenUploadConsent(attachment: attached, provider: .free)
    XCTAssertTrue(free.explanation.hasSuffix("On the free tier, Google may use it to improve its products."))

    for source in [ScreenAttachment.Source.attachedImage, .screenRegion] {
      let card = ScreenAttachmentCard(attachment: try ScreenAttachment(image: image, source: source),
        place: .init(staysHere: true, text: "stays on this Mac"), isBusy: false,
        remove: {}, retake: {})
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      let view = NSHostingView(rootView: card.frame(width: 480))
      view.frame = NSRect(x: 0, y: 0, width: 480, height: 90)
      view.layoutSubtreeIfNeeded()
      try await waitForUI("the image card", in: view) { EnigmaMainWindowTests.Host.marker("Remove", in: view) != nil }
      XCTAssertEqual(EnigmaMainWindowTests.Host.marker("Retake", in: view) != nil, source != .attachedImage,
        "Retake captures the screen again, so an attached image has none")
    }
  }

  func testRealComposerConsentNamesCaptureAndProviderAndDenialKeepsDraft() async throws {
    // The words are read from the sheet's own markers, not by OCR, which can take one letter for
    // another. OCR only checks that the captured image itself is previewed.
    for (command, provider) in [("/screen", CloudProviderID.gemini), ("/snapshot", .anthropic)] {
      let fixture = try await makeScreenshotComposer(compact: command == "/snapshot", mode: .cloud, provider: provider)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      try await editScreenshotComposer(command + " What color is this?", in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { fixture.window.attachedSheet != nil }
      let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
      await settleScreenshotView(sheet)
      XCTAssertEqual(sheet.window?.sharingType, .none as NSWindow.SharingType)
      let text = try screenshotText(in: sheet, name: "consent-\(command.dropFirst())")
      for words in [
        "Send this picture to \(provider.recipientName)?", command == "/screen" ? "all your displays" : "part of your screen",
        command == "/screen" ? "Gemini will see this picture of all your displays, under its own data policy."
          : "Anthropic will see this picture, under its own data policy.",
        ScreenUploadConsent.lasts, ScreenUploadConsent.otherModes,
      ] {
        XCTAssertNotNil(EnigmaMainWindowTests.Host.marker(words, in: sheet), words)
      }
      let previewText = text.filter { !$0.isWhitespace }
      XCTAssertTrue(previewText.contains("letanswer=values.count") && previewText.contains("print(answer)"),
        "Both lines of the actual captured image must be previewed: \(text)")
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      XCTAssertFalse(fixture.settings.allowCloudScreenshots)
      let attachmentID = fixture.screen.attachment?.id
      try await pressScreenshotControl("Keep Screenshots Local", in: sheet)
      try await waitForScreenshotState { fixture.window.attachedSheet == nil }
      XCTAssertFalse(fixture.settings.allowCloudScreenshots)
      XCTAssertTrue(fixture.settings.hasExplainedCloudPermission)
      XCTAssertEqual(fixture.screen.attachment?.id, attachmentID)
      XCTAssertEqual(fixture.screen.draft, "What color is this?")
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      try submitComposer(in: fixture.view)
      XCTAssertEqual(fixture.screen.attachment?.routingDecision, .blocked(ScreenRoutingPolicy.screenshotUploadDisabledMessage))
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      XCTAssertNil(fixture.window.attachedSheet)
      let isOff = { EnigmaMainWindowTests.Host.marker("Screenshot uploads are off", in: fixture.view) != nil }
      try await waitForUI("the card that says uploads are off", in: fixture.view) { isOff() }
      // Turned on in Settings meanwhile: the picture would go now.
      fixture.settings.allowCloudScreenshots = true
      try await waitForUI("no card once uploads are on", in: fixture.view) { !isOff() && fixture.screen.error == nil }
    }
  }

  func testRealComposerConsentAllowsImageAndRevocationBlocksNextCapture() async throws {
    let fixture = try await makeScreenshotComposer(mode: .cloud, provider: .openAI)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/screen What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.window.attachedSheet != nil }
    let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
    await settleScreenshotView(sheet)
    XCTAssertNotNil(EnigmaMainWindowTests.Host.marker("Send this picture to OpenAI?", in: sheet))
    try await pressScreenshotControl("Allow & Send", in: sheet)
    try await waitForScreenshotState { fixture.cloudProvider.requests.count == 1 && !fixture.chat.isBusy }
    XCTAssertTrue(fixture.settings.allowCloudScreenshots)
    XCTAssertTrue(fixture.settings.hasExplainedCloudPermission)
    let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
    XCTAssertNotNil(request.image)
    XCTAssertTrue(request.allowsCloudImages)
    XCTAssertEqual(request.route.providerID, CloudProviderID.openAI.rawValue)
    XCTAssertNil(fixture.screen.attachment)
    XCTAssertEqual(fixture.screen.draft, "")
    fixture.settings.allowCloudScreenshots = false
    try await editScreenshotComposer("/snapshot What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.screen.error != nil && !fixture.screen.isBusy }
    XCTAssertEqual(fixture.cloudProvider.requests.count, 1)
    XCTAssertNotNil(fixture.screen.attachment)
    XCTAssertEqual(fixture.screen.draft, "What color is this?")
    XCTAssertNil(fixture.window.attachedSheet)
  }

  func testRealComposerNeverApprovesAReplacedCaptureOrDestination() async throws {
    for replaceImage in [false, true] {
      let fixture = try await makeScreenshotComposer(mode: .cloud)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      try await editScreenshotComposer("/snapshot What color is this?", in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { fixture.window.attachedSheet != nil }
      let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
      await settleScreenshotView(sheet)
      if replaceImage {
        _ = await fixture.screen.capture()
      } else {
        fixture.cloud.preferredProvider = .anthropic
        fixture.cloud.preferredModelID = "claude-sonnet-4-6"
      }
      try await pressScreenshotControl("Allow & Send", in: sheet)
      try await waitForScreenshotState { fixture.window.attachedSheet == nil }
      XCTAssertFalse(fixture.settings.allowCloudScreenshots)
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      XCTAssertNotNil(fixture.screen.attachment)
      XCTAssertEqual(fixture.screen.draft, "What color is this?")
    }
  }

  // The consent sheet in the window: its copy, its capture exclusion, and its
  // refusals.
  func testWindowConsentNamesCaptureAndProviderAndDenialKeepsDraft() async throws {
    let fixture = try await makeScreenshotComposer(mode: .cloud, provider: .gemini)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/screen What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.window.attachedSheet != nil }
    let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
    await settleScreenshotView(sheet)
    XCTAssertEqual(sheet.window?.sharingType, .none as NSWindow.SharingType)
    let text = try screenshotText(in: sheet)
    XCTAssertTrue(text.contains("send this picture to gemini"), text)
    XCTAssertTrue(text.contains("will see this picture of all your displays"), text)
    XCTAssertTrue(text.contains("won't ask again for screenshots or attached images, with any cloud provider"), text)
    XCTAssertTrue(text.contains("may be sent even if the image isn't"), text)
    XCTAssertTrue(text.contains("keep screenshots local") && text.contains("allow & send"), text)
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    let attachmentID = fixture.screen.attachment?.id
    try await pressScreenshotControl("Keep Screenshots Local", in: sheet)
    try await waitForScreenshotState { fixture.window.attachedSheet == nil }
    XCTAssertFalse(fixture.settings.allowCloudScreenshots)
    XCTAssertTrue(fixture.settings.hasExplainedCloudPermission)
    XCTAssertEqual(fixture.screen.attachment?.id, attachmentID)
    XCTAssertEqual(fixture.screen.draft, "What color is this?")
    XCTAssertEqual(fixture.screen.error, "Screenshot kept on this Mac. Use a local vision model, or let cloud models see pictures in Settings → Privacy.")
    try submitComposer(in: fixture.view)
    XCTAssertEqual(fixture.screen.attachment?.routingDecision, .blocked(ScreenRoutingPolicy.screenshotUploadDisabledMessage))
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertNil(fixture.window.attachedSheet)
  }

  func testWindowConsentAllowsTheImageAndNeverApprovesAReplacedCaptureOrDestination() async throws {
    for replaceImage in [false, true] {
      let replaced = try await makeScreenshotComposer(mode: .cloud)
      try await editScreenshotComposer("/snapshot What color is this?", in: replaced)
      try submitComposer(in: replaced.view)
      try await waitForScreenshotState { replaced.window.attachedSheet != nil }
      let staleSheet = try XCTUnwrap(replaced.window.attachedSheet?.contentView)
      await settleScreenshotView(staleSheet)
      if replaceImage {
        _ = await replaced.screen.capture()
      } else {
        replaced.cloud.preferredProvider = .anthropic
        replaced.cloud.preferredModelID = "claude-sonnet-4-6"
      }
      try await pressScreenshotControl("Allow & Send", in: staleSheet)
      try await waitForScreenshotState { replaced.window.attachedSheet == nil }
      XCTAssertFalse(replaced.settings.allowCloudScreenshots, "replaced image: \(replaceImage)")
      XCTAssertTrue(replaced.cloudProvider.requests.isEmpty)
      XCTAssertNotNil(replaced.screen.attachment)
      XCTAssertEqual(replaced.screen.draft, "What color is this?")
      replaced.controller.hide(); replaced.window.contentView = nil
    }

    let fixture = try await makeScreenshotComposer(mode: .cloud, provider: .openAI)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/screen What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.window.attachedSheet != nil }
    let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
    await settleScreenshotView(sheet)
    try await pressScreenshotControl("Allow & Send", in: sheet)
    try await waitForScreenshotState { fixture.cloudProvider.requests.count == 1 && !fixture.chat.isBusy }
    XCTAssertTrue(fixture.settings.allowCloudScreenshots)
    let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
    XCTAssertNotNil(request.image)
    XCTAssertTrue(request.allowsCloudImages)
    XCTAssertNil(fixture.screen.attachment)
    XCTAssertEqual(fixture.screen.draft, "")
  }

  func testRealComposerOCRDoesNotRequestImageConsentAndLocalCannotUpload() async throws {
    for mode in [ChatMode.local, .cloud] {
      let fixture = try await makeScreenshotComposer(mode: mode)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      if mode == .local { fixture.settings.answerCloudPermission(allow: true) }
      try await editScreenshotComposer("/snapshot Read the text", in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState {
        (mode == .local ? !fixture.engine.requests.isEmpty : !fixture.cloudProvider.requests.isEmpty) && !fixture.chat.isBusy
      }
      XCTAssertNil(fixture.window.attachedSheet)
      if mode == .cloud {
        let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
        XCTAssertNil(request.image)
        XCTAssertFalse(request.allowsCloudImages)
        XCTAssertTrue(request.messages.last?.content.contains("values.count") == true)
        XCTAssertFalse(fixture.settings.hasExplainedCloudPermission)
      } else {
        XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
        try await editScreenshotComposer("/screen What color is this?", in: fixture)
        try submitComposer(in: fixture.view)
        try await waitForScreenshotState { fixture.screen.error != nil && !fixture.screen.isBusy }
        XCTAssertTrue(fixture.screen.error?.contains("selected local model is text-only") == true)
        XCTAssertNotNil(fixture.screen.attachment)
        XCTAssertEqual(fixture.screen.draft, "What color is this?")
        XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
        XCTAssertNil(fixture.window.attachedSheet)
      }
    }
  }

  func testTypedCaptureSendsOnlyItsTypedCommands() async throws {
    let fixture = try await makeScreenshotComposer(mode: .cloud)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/snapshot think hard and read the text", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { !fixture.cloudProvider.requests.isEmpty && !fixture.chat.isBusy }
    let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
    XCTAssertFalse(ThinkCommand.enabled(in: request.messages), "A capture never picks up a recognized /think")
    XCTAssertFalse(request.messages.contains { $0.content.contains(ThinkCommand.guidance) })
    XCTAssertTrue(request.messages.last?.content.contains("think hard and read the text") == true)
  }

  func testTypedCaptureNeverSearchesAutomatically() async throws {
    let fixture = try await makeScreenshotComposer(mode: .cloud, hasSearchKey: true)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    let question = "What is the latest news about this?"
    XCTAssertTrue(ComposerIntent.resolve(.init(draft: question, hasScreenshot: true, searchesAutomatically: true)).search,
                  "With a chip showing, this question would search automatically")
    try await editScreenshotComposer("/screen " + question, in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { !fixture.cloudProvider.requests.isEmpty && !fixture.chat.isBusy }
    var queries = await fixture.webSearch.queries
    XCTAssertEqual(queries, [], "No chip showed after the capture, so the screenshot's text must not reach a search")
    XCTAssertNil(fixture.chat.messages.last?.searchSources)
    XCTAssertTrue(fixture.cloudProvider.requests.last?.messages.last?.content.contains(question) == true)

    // A typed /search still runs after the capture.
    let answered = fixture.cloudProvider.requests.count
    try await editScreenshotComposer("/search /screen " + question, in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.cloudProvider.requests.count > answered && !fixture.chat.isBusy }
    queries = await fixture.webSearch.queries
    XCTAssertEqual(queries.count, 1)
    XCTAssertEqual(fixture.chat.messages.last?.searchSources, [PanelSearch.source])
  }

  func testTypedCaptureInAutoAsksForSearchInsteadOfSearching() async throws {
    let fixture = try await makeScreenshotComposer(mode: .auto, hasSearchKey: true)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/screen What is the latest news about this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.screen.error != nil && !fixture.screen.isBusy && !fixture.chat.isBusy }
    // Auto won't answer a fresh question without search, and nothing may search automatically.
    XCTAssertEqual(fixture.screen.error, AutoRouter.Limitation.unavailableCapability(.webSearch).message)
    let queries = await fixture.webSearch.queries
    XCTAssertEqual(queries, [])
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertTrue(fixture.engine.requests.isEmpty)
    XCTAssertNotNil(fixture.screen.attachment)
  }

  /// A screenshot in Auto follows the chat: one that used files on this Mac stays here.
  func testAScreenshotInAutoStaysOnThisMacAfterALocalFileTask() async throws {
    for usedFiles in [true, false] {
      var saved = ChatSession(title: "Files")
      saved.append(ChatMessage(role: .user, content: "Summarize notes.txt"))
      saved.append(ChatMessage(role: .assistant, content: "The notes say the code is 4821."))
      saved.usedLocalFiles = usedFiles
      let fixture = try await makeScreenshotComposer(mode: .auto, savedChat: saved)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      fixture.chat.selectSession(id: saved.id)
      try await editScreenshotComposer("/screen Write a Python function that prints this text", in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { fixture.chat.messages.count == 4 && !fixture.chat.isBusy }
      XCTAssertEqual(fixture.cloudProvider.requests.isEmpty, usedFiles)
      XCTAssertEqual(fixture.engine.requests.isEmpty, !usedFiles)
      XCTAssertEqual(fixture.chat.messages.last?.activity?.notice, usedFiles ? AutoRouter.localFilesStayNotice : nil)
    }
  }

  /// An Auto question in the panel that Auto can't route starts no request:
  /// the chat stays in the panel, and its details open with the limitation.
  func testAutoLimitationInThePanelOpensTheDetailsWithTheProblem() async throws {
    // Retargeted (CP8): with no key, a fresh question now searches automatically; automatic search
    // off keeps the pre-CP8 conditions this limitation needs.
    let fixture = try await makeScreenshotComposer(compact: true, mode: .auto, automaticSearch: false)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("What is the latest news on this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForUI("the limitation in the panel's details", in: fixture.view) {
      guard let limitation = fixture.chat.autoRouteDecision?.limitation else { return false }
      return EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) != nil
        && EnigmaMainWindowTests.Host.marker("Route status \(limitation.message)", in: fixture.view) != nil
    }
    XCTAssertTrue(fixture.controller.isSelectionComposer, "No request started, so the chat stays in the panel")
    XCTAssertNotNil(EnigmaMainWindowTests.Host.marker("Compact panel", in: fixture.view))
    XCTAssertNil(fixture.chat.activeRequest)
    XCTAssertTrue(fixture.chat.isTemporaryChat)
    XCTAssertTrue(fixture.engine.requests.isEmpty)
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)

    // Closed, the details open again with the same limitation on the next send.
    try await clickTestControl("Selection details", in: fixture.view)
    try await waitForUI("the details closed", in: fixture.view) {
      EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) == nil
    }
    XCTAssertEqual(fixture.screen.draft, "What is the latest news on this?", "The question waits in the field")
    try submitComposer(in: fixture.view)
    try await waitForUI("the details open again", in: fixture.view) {
      EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) != nil
    }
    XCTAssertTrue(fixture.controller.isSelectionComposer)
  }

  /// A typed /screen in the panel captures first: an earlier problem, closed,
  /// doesn't reopen the details as the capture begins.
  func testScreenCommandInThePanelDoesNotReopenAnEarlierProblem() async throws {
    let fixture = try await makeScreenshotComposer(compact: true)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    fixture.screen.error = "An earlier problem"
    try await waitForUI("the details with the earlier problem", in: fixture.view) {
      EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) != nil
    }
    try await clickTestControl("Selection details", in: fixture.view)
    try await waitForUI("the details closed", in: fixture.view) {
      EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) == nil
    }
    try await editScreenshotComposer("/screen", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.screen.attachment != nil && !fixture.screen.isBusy }
    await settleScreenshotView(fixture.view)
    XCTAssertNil(EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view),
                 "Not reopened by the capture")
    XCTAssertTrue(fixture.controller.isSelectionComposer)
  }

  func testRealComposerScreenRecordingDenialKeepsCompactDraft() async throws {
    let fixture = try await makeScreenshotComposer(compact: true)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    fixture.capture.denied = true
    try await editScreenshotComposer("/screen What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.screen.permissionProblem != nil && !fixture.screen.isBusy }
    XCTAssertTrue(fixture.controller.isSelectionComposer)
    XCTAssertTrue(fixture.window.isVisible)
    XCTAssertNil(fixture.screen.attachment)
    XCTAssertEqual(fixture.screen.draft, "/screen What color is this?")
    XCTAssertEqual(fixture.capture.desktopCount, 0)
    XCTAssertTrue(fixture.engine.requests.isEmpty)
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertNil(fixture.window.attachedSheet)
  }

  // The compact panel: the capture, consent, and denial steps, with the
  // screenshot under the panel's input.
  func testCompactPanelCaptureShowsRetakeAndRemoveAndExcludesRemovedImageFromNextRequest() async throws {
    for command in ["/screen", "/snapshot"] {
      let fixture = try await makeScreenshotComposer(compact: true, mode: .cloud)
      defer { fixture.controller.hide(); fixture.window.contentView = nil }
      try await editScreenshotComposer(command, in: fixture)
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment != nil && !fixture.screen.isBusy }
      XCTAssertEqual(fixture.screen.draft, "")
      XCTAssertTrue(fixture.chat.isTemporaryChat)
      XCTAssertTrue(fixture.controller.isSelectionComposer, "A standalone capture must wait for a question")
      XCTAssertTrue(fixture.engine.requests.isEmpty)
      XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
      XCTAssertNil(fixture.window.attachedSheet)
      let originalID = try XCTUnwrap(fixture.screen.attachment?.id)
      try await waitForUI("the screenshot card inside the panel", in: fixture.view) {
        ["Retake", "Remove"].allSatisfy { name in
          guard let marker = EnigmaMainWindowTests.Host.marker(name, in: fixture.view) else { return false }
          return fixture.view.bounds.contains(fixture.view.convert(marker.bounds, from: marker))
        } && EnigmaMainWindowTests.Host.marker("Compact panel", in: fixture.view) != nil
      }
      let text = try screenshotText(in: fixture.view, name: "new-compact-\(command.dropFirst())")
      XCTAssertTrue(text.contains("only its text goes to"), text)
      XCTAssertTrue(text.contains("selected passage fixture"), text)
      let editor = try composerField(in: fixture.view)
      XCTAssertTrue(fixture.view.bounds.contains(fixture.view.convert(editor.bounds, from: editor)))

      try await editScreenshotComposer("Explain the attached passage", in: fixture)
      try await pressScreenshotControl("Retake", in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment?.id != originalID && !fixture.screen.isBusy }
      XCTAssertEqual(fixture.capture.desktopCount, command == "/screen" ? 2 : 0)
      XCTAssertEqual(fixture.capture.regionCount, command == "/snapshot" ? 2 : 0)
      XCTAssertEqual(fixture.screen.draft, "Explain the attached passage")
      await settleScreenshotView(fixture.view)
      try await pressScreenshotControl("Remove", in: fixture.view)
      try await waitForScreenshotState { fixture.screen.attachment == nil }
      XCTAssertFalse(fixture.screen.isEnabled)
      XCTAssertEqual(fixture.screen.draft, "Explain the attached passage")
      try submitComposer(in: fixture.view)
      try await waitForScreenshotState { !fixture.cloudProvider.requests.isEmpty && !fixture.chat.isBusy }
      let request = try XCTUnwrap(fixture.cloudProvider.requests.first)
      XCTAssertNil(request.image)
      XCTAssertFalse(request.allowsCloudImages)
      XCTAssertTrue(request.messages.last?.content.contains("Selected passage fixture") == true)
      XCTAssertFalse(request.messages.contains { $0.content.contains("values.count") || $0.imagePreview != nil })
      XCTAssertFalse(fixture.settings.allowCloudScreenshots)
      XCTAssertFalse(fixture.controller.isSelectionComposer, "The started request moves the chat to the window")
    }
  }

  func testCompactPanelConsentNamesCaptureAndProviderAndDenialKeepsDraft() async throws {
    let fixture = try await makeScreenshotComposer(compact: true, mode: .cloud, provider: .anthropic)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("/snapshot What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.window.attachedSheet != nil }
    XCTAssertTrue(fixture.controller.isSelectionComposer)
    let sheet = try XCTUnwrap(fixture.window.attachedSheet?.contentView)
    await settleScreenshotView(sheet)
    XCTAssertEqual(sheet.window?.sharingType, .none as NSWindow.SharingType)
    let text = try screenshotText(in: sheet)
    XCTAssertTrue(text.contains("send this picture to anthropic"), text)
    XCTAssertTrue(text.contains("part of your screen"), text)
    XCTAssertTrue(text.contains("won't ask again for screenshots or attached images, with any cloud provider"), text)
    XCTAssertTrue(text.contains("may be sent even if the image isn't"), text)
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    let attachmentID = fixture.screen.attachment?.id
    try await pressScreenshotControl("Keep Screenshots Local", in: sheet)
    try await waitForScreenshotState { fixture.window.attachedSheet == nil }
    XCTAssertFalse(fixture.settings.allowCloudScreenshots)
    XCTAssertTrue(fixture.settings.hasExplainedCloudPermission)
    XCTAssertEqual(fixture.screen.attachment?.id, attachmentID)
    XCTAssertEqual(fixture.screen.draft, "What color is this?")
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertTrue(fixture.controller.isSelectionComposer)
    // The kept-local error opens the details, where it can be read.
    try await waitForUI("the details with the screenshot notice", in: fixture.view) {
      EnigmaMainWindowTests.Host.marker("Selection details panel", in: fixture.view) != nil
    }
    try submitComposer(in: fixture.view)
    XCTAssertEqual(fixture.screen.attachment?.routingDecision, .blocked(ScreenRoutingPolicy.screenshotUploadDisabledMessage))
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertNil(fixture.window.attachedSheet)
  }

  func testCompactPanelScreenRecordingDenialKeepsDraftAndOffersSettings() async throws {
    let fixture = try await makeScreenshotComposer(compact: true)
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    fixture.capture.denied = true
    try await editScreenshotComposer("/screen What color is this?", in: fixture)
    try submitComposer(in: fixture.view)
    try await waitForScreenshotState { fixture.screen.permissionProblem != nil && !fixture.screen.isBusy }
    XCTAssertTrue(fixture.controller.isSelectionComposer)
    XCTAssertTrue(fixture.window.isVisible)
    XCTAssertNil(fixture.screen.attachment)
    XCTAssertEqual(fixture.screen.draft, "/screen What color is this?")
    XCTAssertEqual(fixture.capture.desktopCount, 0)
    XCTAssertTrue(fixture.engine.requests.isEmpty)
    XCTAssertTrue(fixture.cloudProvider.requests.isEmpty)
    XCTAssertNil(fixture.window.attachedSheet)
    try await waitForUI("the details offering Screen Recording settings", in: fixture.view) {
      guard let button = EnigmaMainWindowTests.Host.marker("Open Screen Recording Settings…", in: fixture.view)
      else { return false }
      return fixture.view.bounds.contains(fixture.view.convert(button.bounds, from: button))
    }
  }

  func testRealComposerStopAndTypingRemainResponsiveWhileArchiveWriteIsBlocked() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "StreamingComposer-\(UUID())")
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let probe = ChatArchiveWriteProbe(store: ChatSessionStore(applicationSupportDirectory: directory), blockFirst: true)
    defer { probe.release() }
    let writer = ChatSessionWriter(write: probe.write)
    let stream = AsyncThrowingStream<String, Error>.makeStream()
    let cancelled = expectation(description: "Stop cancels the producer while disk is blocked")
    let started = expectation(description: "Composer starts its stream")
    stream.continuation.onTermination = { if case .cancelled = $0 { cancelled.fulfill() } }
    let fixture = try await makeScreenshotComposer(sessionWriter: writer, response: stream.stream,
      streamStarted: { started.fulfill() })
    defer { fixture.controller.hide(); fixture.window.contentView = nil }
    try await editScreenshotComposer("Stream a response", in: fixture)
    try submitComposer(in: fixture.view)
    await fulfillment(of: [probe.started, started], timeout: 2)
    let visible = expectation(description: "Fast stream is visible while disk is blocked")
    var lengths: [Int] = []
    let observation = fixture.chat.$sessions.sink {
      let count = $0.first?.messages.last?.content.count ?? 0
      guard lengths.last != count else { return }
      lengths.append(count)
      if count == 500 { visible.fulfill() }
    }
    defer { observation.cancel() }
    // Let the first response create the transcript and the composer as it is
    // during a reply before testing the burst. Cold view creation is a separate
    // readiness step.
    stream.continuation.yield("x")
    try await waitForUI("first fragment, with the composer still taking typing", in: fixture.view) {
      fixture.chat.messages.last?.content == "x" && composerEditor(in: fixture.view)?.isEditable == true
    }
    for _ in 1..<500 { stream.continuation.yield("x") }
    // The first archive write stays blocked until `probe.release()` below, so
    // the burst can only finish if streaming never waits for the disk; a
    // regression would never finish, however long the wait. The limit only
    // bounds how fast the runner re-renders the shell for each update,
    // which is not what this test checks.
    await fulfillment(of: [visible], timeout: 60)
    observation.cancel()
    XCTAssertFalse(probe.firstWriteFinished, "The burst finished while the first archive write was still blocked")
    XCTAssertEqual(lengths, lengths.sorted(), "The reply never goes backwards")
    XCTAssertTrue(Set(lengths).isSuperset(of: [0, 1, 500]), "All of it shows while the archive is blocked: \(lengths)")
    await settleScreenshotView(fixture.view)
    let field = try composerField(in: fixture.view)
    XCTAssertTrue(field.isEditable, "The field takes typing during a reply, so the next message can be queued")
    field.insertText("Typed during the reply", replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
    XCTAssertEqual(fixture.screen.draft, "Typed during the reply", "Typing works while the archive is blocked")

    // Exercise the actual shell's Stop command and native editor binding. No
    // archive release or wall-clock latency threshold is needed to prove progress.
    NotificationCenter.default.post(name: .stopStreamingRequested, object: nil)
    await fulfillment(of: [cancelled], timeout: 2)
    try await waitForUI("Stop to end the request", in: fixture.view) { !fixture.chat.isBusy }
    try await editScreenshotComposer("Typing works before the archive finishes", in: fixture)
    XCTAssertFalse(fixture.chat.isBusy)
    XCTAssertEqual(probe.snapshots.count, 1)
    XCTAssertEqual(fixture.chat.messages.last?.content, String(repeating: "x", count: 500))
    XCTAssertEqual(fixture.screen.draft, "Typing works before the archive finishes")

    probe.release()
    await writer.waitForPendingWrites()
    XCTAssertEqual(probe.snapshots.count, 2)
    XCTAssertEqual(probe.store.load().first?.messages.last?.content, String(repeating: "x", count: 500))
  }

  private func makeScreenshotComposer(compact: Bool = false, mode: ChatMode = .local,
                                      provider: CloudProviderID = .openAI,
                                      sessionWriter: ChatSessionWriter? = nil,
                                      response: AsyncThrowingStream<String, Error>? = nil, hasSearchKey: Bool = false,
                                      automaticSearch: Bool = true, savedChat: ChatSession? = nil,
                                      streamStarted: @escaping @Sendable () -> Void = {}) async throws -> ScreenshotComposerFixture {
    let suite = "ScreenshotComposer-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: WelcomeSetup.completedKey)
    defaults.set(true, forKey: "localModelOnboardingDismissed")
    defaults.set(mode.rawValue, forKey: StartPreferences.modeKey)
    let directory = FileManager.default.temporaryDirectory.appending(path: suite)
    addTeardownBlock {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let model = LocalModel(id: "text", displayName: "Fixture text model", fileURL: directory.appending(path: "text.gguf"))
    let engine = RepeatedPanelEngine(model: model, response: response, started: streamStarted)
    let cloudProvider = ComposerScreenProvider()
    let search = WebSearchSettings(credentials: hasSearchKey ? PresenceOnlyCredentials() as any WebSearchCredentialStore
      : PanelSearchCredentials(), defaults: defaults)
    search.automaticallySearch = automaticSearch
    let webSearch = PanelSearch()
    let store = ChatSessionStore(applicationSupportDirectory: directory)
    if let savedChat { try store.save([savedChat]) }
    // Today's plain cloud request: `ComposerScreenProvider` records `stream` only, not a tool loop.
    let chat = LocalChatViewModel(engine: engine,
      cloudProviders: CloudProviderRegistry(openAI: cloudProvider, anthropic: cloudProvider, chatGPT: cloudProvider, gemini: cloudProvider),
      webSearch: webSearch, searchSettings: search, sessionStore: store,
      sessionWriter: sessionWriter, nativeToolsEnabled: false)
    addTeardownBlock { @MainActor in
      await chat.stopStreaming()?.value
      await chat.sessionWriter.waitForPendingWrites()
    }
    await chat.refreshInstalledModel()
    let capture = ComposerCapture()
    let screen = ScreenComposerCoordinator(captureService: capture, ocrService: PreviewOCR())
    let settings = ScreenSettings(defaults: defaults)
    let credentials = ScreenTestCredentialStore(keys: [provider: "fixture"])
    let cloud = CloudSettingsModel(credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: directory),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false })
    cloud.preferredProvider = provider
    cloud.preferredModelID = provider == .gemini ? "gemini-2.5-flash" : provider == .anthropic ? "claude-sonnet-4-6" : "gpt-4o-mini"
    let advisor = LocalModelAdvisor(directory: directory, modelsDirectory: directory, defaults: defaults, trust: nil)
    await advisor.start(installedModels: [model], presentOnboarding: false)
    let view = NSHostingView(rootView: AppShellView(cloudSettings: cloud,
      localChat: chat, screen: screen, screenSettings: settings, modelAdvisor: advisor, searchSettings: search,
      startPreferences: StartPreferences(defaults: defaults), welcomeSetup: WelcomeSetup(defaults: defaults),
      appearance: EnigmaAppearancePreference(defaults: defaults))
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .transaction { $0.disablesAnimations = true })
    let sizes = PanelSizeStore(defaults: defaults)
    sizes.save(NSSize(width: 752, height: 462))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view, reduceMotion: { true })
    addTeardownBlock { @MainActor in
      controller.hide()
      view.window?.contentView = nil
    }
    controller.show()
    try await waitForUI("screenshot composer to become editable", in: view) {
      composerEditor(in: view)?.isEditable == true
    }
    let window = try XCTUnwrap(view.window)
    if compact {
      let visible = try XCTUnwrap(window.screen?.visibleFrame)
      controller.presentSelectionContext(ConversationContext(sourceName: "Test editor", text: "Selected passage fixture"),
        cursor: NSPoint(x: visible.midX, y: visible.midY), selection: nil, visible: visible)
      try await waitForUI("compact selection context in the composer", in: view) {
        chat.isTemporaryChat && chat.attachedContexts.count == 1 && composerAcceptsClicks(in: view)
      }
    }
    return ScreenshotComposerFixture(controller: controller, window: window, view: view, screen: screen,
      capture: capture, chat: chat, engine: engine, cloud: cloud, cloudProvider: cloudProvider, settings: settings,
      webSearch: webSearch)
  }

  private func editScreenshotComposer(_ text: String, in fixture: ScreenshotComposerFixture) async throws {
    try await waitForUI("idle composer before entering a draft", in: fixture.view) {
      !fixture.chat.isBusy && !fixture.screen.isBusy && composerEditor(in: fixture.view)?.isEditable == true
    }
    let editor = try composerField(in: fixture.view)
    XCTAssertTrue(editor.isEditable)
    editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    XCTAssertEqual(fixture.screen.draft, text)
    await settleScreenshotView(fixture.view)
  }

  private func settleScreenshotView(_ view: NSView) async {
    for _ in 0..<5 { await Task.yield(); view.layoutSubtreeIfNeeded(); view.window?.displayIfNeeded() }
  }

  private func waitForScreenshotState(file: StaticString = #filePath, line: UInt = #line,
                                      _ condition: () -> Bool) async throws {
    try await waitForUI("screenshot state", file: file, line: line, until: condition)
  }

  private func screenshotLabels(in view: NSView, name: String? = nil, candidates: Int = 1) throws -> [VNRecognizedText] {
    view.layoutSubtreeIfNeeded()
    view.window?.displayIfNeeded()
    // CI can use a 1× display. Render native content at a fixed scale so caption
    // and provider-name verification does not depend on the runner's screen.
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
      pixelsWide: Int((view.bounds.width * 3).rounded()), pixelsHigh: Int((view.bounds.height * 3).rounded()),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    if let name {
      let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
      let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
    return (request.results ?? []).flatMap { $0.topCandidates(candidates) }
  }

  private func screenshotText(in view: NSView, name: String? = nil) throws -> String {
    try screenshotLabels(in: view, name: name).map(\.string).joined(separator: " ").lowercased()
  }

  private func pressScreenshotControl(_ title: String, in view: NSView) async throws {
    try await clickTestControl(title, in: view)
  }

}

private struct PresenceOnlyCredentials: CloudCredentialStore, WebSearchCredentialStore {
  func containsAPIKey(for provider: CloudProviderID) -> Bool { true }
  func containsAPIKey() -> Bool { true }
  func apiKey(for provider: CloudProviderID) -> String? { apiKey() }
  func apiKey() -> String? {
    XCTFail("Checking availability must not decrypt a secret or open a Keychain prompt")
    return nil
  }
  func setAPIKey(_ value: String, for provider: CloudProviderID) {}
  func removeAPIKey(for provider: CloudProviderID) {}
  func setAPIKey(_ value: String) {}
  func removeAPIKey() {}
}

private struct PanelSearchCredentials: WebSearchCredentialStore {
  func apiKey() -> String? { nil }
  func setAPIKey(_ value: String) {}
  func removeAPIKey() {}
}

private actor PanelSearch: WebSearchProvider {
  static let source = WebSearchSource(title: "Code reference", url: URL(string: "https://example.com/code")!)
  private(set) var requests: [WebSearchRequest] = []
  var queries: [String] { requests.map(\.query) }
  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] {
    requests.append(request)
    return [WebSearchResult(source: Self.source, snippets: ["The count property returns the number of elements."])]
  }
}

private actor PanelScreenEngine: ScriptedLocalEngine {
  let model: LocalModel
  nonisolated let response: AsyncThrowingStream<String, Error>
  nonisolated let started: @Sendable () -> Void
  init(model: LocalModel, response: AsyncThrowingStream<String, Error>, started: @escaping @Sendable () -> Void) {
    self.model = model; self.response = response; self.started = started
  }
  func installedModel() -> LocalModel? { model }
  func installedModels() -> [LocalModel] { [model] }
  func install(_ model: LocalModel) {}
  func selectModel(id: String) {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) -> LocalModel { self.model }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    if request.prompt.hasPrefix("Read the attached screenshot") {
      return AsyncThrowingStream { $0.yield("Swift values.count meaning"); $0.finish() }
    }
    started()
    return response
  }
  func unload() {}
}

@MainActor
private struct PreviewCapture: ScreenCapturing {
  func capture() async throws -> NSImage? {
    NSImage(size: NSSize(width: 600, height: 200), flipped: false) { rect in
      NSColor(white: 0.12, alpha: 1).setFill(); rect.fill()
      ("let answer = values.count\nprint(answer)" as NSString).draw(at: NSPoint(x: 20, y: 60), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 28, weight: .regular), .foregroundColor: NSColor.systemGreen])
      return true
    }
  }
}

private struct PreviewOCR: ScreenOCRReading {
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    ScreenOCRResult(text: "let answer = values.count\nprint(answer)\n// explain this code", confidence: 0.95)
  }
}

private final class RepeatedPanelEngine: ScriptedLocalEngine, @unchecked Sendable {
  let model: LocalModel
  private let response: AsyncThrowingStream<String, Error>?
  private let started: @Sendable () -> Void
  private let lock = NSLock()
  private var captured: [LocalModelRequest] = []
  var requests: [LocalModelRequest] { lock.withLock { captured } }
  init(model: LocalModel, response: AsyncThrowingStream<String, Error>? = nil,
       started: @escaping @Sendable () -> Void = {}) {
    self.model = model
    self.response = response
    self.started = started
  }
  func installedModel() async -> LocalModel? { model }
  func installedModels() async -> [LocalModel] { [model] }
  func install(_ model: LocalModel) async throws {}
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel { self.model }
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    lock.withLock { captured.append(request) }
    started()
    if let response { return response }
    return AsyncThrowingStream { $0.yield("The answer is values.count."); $0.finish() }
  }
  func unload() async {}
}

private final class ConversationTestDocument: NSView {
  private let usesFlippedCoordinates: Bool
  init(flipped: Bool) {
    self.usesFlippedCoordinates = flipped
    super.init(frame: .zero)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override var isFlipped: Bool { usesFlippedCoordinates }
}

@MainActor
private struct ScreenshotComposerFixture {
  let controller: SpotlightPanelController
  let window: NSWindow
  let view: NSView
  let screen: ScreenComposerCoordinator
  let capture: ComposerCapture
  let chat: LocalChatViewModel
  let engine: RepeatedPanelEngine
  let cloud: CloudSettingsModel
  let cloudProvider: ComposerScreenProvider
  let settings: ScreenSettings
  let webSearch: PanelSearch
}

@MainActor
private final class ComposerCapture: ScreenCapturing {
  var denied = false
  private(set) var regionCount = 0
  private(set) var desktopCount = 0
  func prepareForCapture() throws {
    if denied { throw ScreenCaptureError.permissionDenied }
  }
  func capture() async throws -> NSImage? {
    regionCount += 1
    return try await PreviewCapture().capture()
  }
  func captureDesktop() async throws -> NSImage? {
    desktopCount += 1
    return try await PreviewCapture().capture()
  }
}

private final class ComposerScreenProvider: ChatProvider, @unchecked Sendable {
  private let lock = NSLock()
  private var captured: [ChatRequest] = []
  var requests: [ChatRequest] { lock.withLock { captured } }
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    lock.withLock { captured.append(request) }
    return AsyncThrowingStream { $0.yield(.token("Fixture answer")); $0.yield(.completed); $0.finish() }
  }
}
