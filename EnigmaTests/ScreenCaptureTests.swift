import AppKit
import Synchronization
import XCTest
@testable import Enigma

@MainActor
final class ScreenCaptureTests: XCTestCase {
  func testSnapshotAndThinkingCommandsComposeAnywhere() {
    let commands = ComposerCommands("/think /snapshot /search explain /screen literally")
    XCTAssertTrue(commands.screen)
    XCTAssertTrue(commands.snapshot)
    XCTAssertTrue(commands.think)
    XCTAssertTrue(commands.search)
    XCTAssertEqual(commands.prompt, "explain  literally")
    XCTAssertEqual(commands.captureDraft, "/snapshot /think explain  literally")
    XCTAssertFalse(ComposerCommands("/snapshotting hi").screen)
    XCTAssertFalse(ComposerCommands("/thinker hi").think)
    XCTAssertTrue(ComposerCommands("explain /think").think)
  }

  func testDesktopAndSnapshotUseDifferentCapturePathsAndRetakeMatches() async throws {
    let capture = CaptureModeProbe()
    let coordinator = ScreenComposerCoordinator(captureService: capture)
    coordinator.draft = "/screen /think explain"
    let prompt = await coordinator.capture(submittedCommand: true)
    XCTAssertEqual(prompt, "/think explain")
    XCTAssertEqual(capture.desktopCount, 1)
    _ = await coordinator.capture()
    XCTAssertEqual(capture.desktopCount, 2)
    coordinator.draft = "/snapshot explain"
    _ = await coordinator.capture(submittedCommand: true)
    XCTAssertEqual(capture.regionCount, 1)
    _ = await coordinator.capture()
    XCTAssertEqual(capture.regionCount, 2)
  }

  func testDesktopCaptureWaitsForPanelAndPreflightsPermission() async throws {
    var environment = ScreenCaptureService.Environment()
    var waited = false
    environment.preflight = { true }
    environment.waitForPanel = { waited = true }
    environment.desktop = { XCTAssertTrue(waited); return NSImage(size: NSSize(width: 20, height: 20)) }
    environment.run = { _ in XCTFail("Desktop must not select a region") }
    let image = try await ScreenCaptureService(environment: environment).captureDesktop()
    XCTAssertNotNil(image)
  }

  func testCommandParsing() {
    XCTAssertEqual(ScreenCommand.remainder(in: "/screen what is the answer?"), "what is the answer?")
    XCTAssertEqual(ScreenCommand.remainder(in: " /SCREEN\ncode? "), "code?")
    XCTAssertEqual(ScreenCommand.remainder(in: "/screen"), "")
    XCTAssertNil(ScreenCommand.remainder(in: "/screenshots"))
    XCTAssertNil(ScreenCommand.remainder(in: "explain /screen"))
    XCTAssertNil(ScreenCommand.remainder(in: "`/screen`"))
  }

  func testPermissionFailureDoesNotHideThePanel() async {
    let probe = CaptureNotificationProbe()
    NotificationCenter.default.addObserver(probe, selector: #selector(CaptureNotificationProbe.began),
      name: .screenCaptureBegan, object: nil)
    NotificationCenter.default.addObserver(probe, selector: #selector(CaptureNotificationProbe.ended),
      name: .screenCaptureEnded, object: nil)
    defer { NotificationCenter.default.removeObserver(probe) }
    let screen = ScreenComposerCoordinator(captureService: PermissionFailingCapture())
    screen.draft = "keep this question"
    _ = await screen.capture()
    XCTAssertEqual(probe.beginCount, 0)
    XCTAssertEqual(probe.endCount, 0)
    XCTAssertEqual(screen.draft, "keep this question")
    XCTAssertNotNil(screen.error)
    XCTAssertTrue(screen.needsScreenRecordingSettings)
    screen.clearDraft()
    XCTAssertFalse(screen.needsScreenRecordingSettings)
  }

  func testOnlyPermissionFailuresOfferScreenRecordingSettings() async {
    for failure in [ScreenCaptureError.permissionDenied, .restartRequired, .invalidImage] {
      var environment = ScreenCaptureService.Environment()
      environment.preflight = { true }
      environment.waitForPanel = {}
      environment.desktop = { throw failure }
      let screen = ScreenComposerCoordinator(captureService: ScreenCaptureService(environment: environment))
      screen.draft = "/screen keep this question"
      _ = await screen.capture(submittedCommand: true)
      XCTAssertEqual(screen.needsScreenRecordingSettings, failure == .permissionDenied || failure == .restartRequired)
      XCTAssertEqual(screen.draft, "/screen keep this question")
      XCTAssertNil(screen.attachment)
    }
  }

  func testCancellationPreservesDraftAndPreviousAttachment() async throws {
    let capture = CaptureStub()
    let screen = ScreenComposerCoordinator(captureService: capture)
    screen.draft = "existing question"
    _ = await screen.capture()
    let id = try XCTUnwrap(screen.attachment?.id)
    screen.draft = "/screen my unsent question"
    capture.image = nil
    let automatic = await screen.capture(submittedCommand: true)
    XCTAssertNil(automatic)
    XCTAssertEqual(screen.draft, "/screen my unsent question")
    XCTAssertEqual(screen.attachment?.id, id)
    XCTAssertFalse(screen.isCapturing)
  }

  func testCommandCapturesThenAutomaticallySubmitsOnlyWithQuestion() async {
    let screen = ScreenComposerCoordinator(captureService: CaptureStub())
    screen.draft = "/screen explain this code"
    let automatic = await screen.capture(submittedCommand: true)
    XCTAssertEqual(automatic, "explain this code")
    XCTAssertEqual(screen.draft, "explain this code")
    screen.draft = "/screen"
    let empty = await screen.capture(submittedCommand: true)
    XCTAssertNil(empty)
    XCTAssertEqual(screen.draft, "")
    XCTAssertNotNil(screen.attachment)
    screen.removeAttachment()
    XCTAssertNil(screen.attachment)
    XCTAssertFalse(screen.isEnabled)
  }

  func testANewChatSetsTheDraftAsideAndRestoringLosesNothing() async {
    let screen = ScreenComposerCoordinator(captureService: CaptureStub())
    screen.clearDraft()
    XCTAssertNil(screen.heldDraft, "Nothing to set aside")
    _ = await screen.capture()
    screen.draft = "A long question"
    let id = screen.attachment?.id
    XCTAssertNotNil(id)
    screen.clearDraft()
    XCTAssertEqual(screen.draft, "")
    XCTAssertNil(screen.attachment)
    screen.clearDraft()
    XCTAssertEqual(screen.heldDraft?.text, "A long question", "An empty composer leaves it set aside")

    screen.draft = "Typed since"
    screen.restoreHeldDraft()
    XCTAssertEqual(screen.draft, "A long question")
    XCTAssertEqual(screen.attachment?.id, id)
    XCTAssertEqual(screen.heldDraft?.text, "Typed since")
    XCTAssertNil(screen.heldDraft?.attachment)
    screen.forgetHeldDraft()
    screen.clearDraft(holding: false)
    XCTAssertNil(screen.heldDraft, "The tour's own typing is never kept")
  }

  func testCaptureKeepsSearchVisibleUntilThisTurnIsAcceptedOrEdited() async {
    let screen = ScreenComposerCoordinator(captureService: CaptureStub())
    for draft in ["/screen /search explain this", "/search /snapshot explain this", "/SCREEN /SEARCH explain this"] {
      screen.draft = draft
      let automatic = await screen.capture(submittedCommand: true)
      XCTAssertNotNil(automatic)
      XCTAssertTrue(ComposerCommands(screen.draft).search)
      XCTAssertFalse(ComposerCommands(screen.draft).screen)
      screen.draft = SlashCommand.removing([.search], from: screen.draft)
      XCTAssertFalse(ComposerCommands(screen.draft).search)
    }
    screen.draft = "/screen /search"
    let automatic = await screen.capture(submittedCommand: true)
    XCTAssertNil(automatic, "A search command alone must not submit an empty question")
    XCTAssertEqual(screen.draft, "/search")
    XCTAssertNotNil(screen.attachment)
    screen.clearDraft()
    XCTAssertFalse(ComposerCommands(screen.draft).search)
  }

  func testCaptureDeletesTemporaryFileAndUsesUniquePNGPaths() async throws {
    var urls: [URL] = []
    var environment = ScreenCaptureService.Environment()
    environment.preflight = { true }
    environment.waitForPanel = {}
    environment.run = { url in
      urls.append(url)
      try Self.png().write(to: url)
    }
    let service = ScreenCaptureService(environment: environment)
    for _ in 0..<2 {
      let image = try await service.capture()
      XCTAssertNotNil(image)
    }
    XCTAssertNotEqual(urls[0], urls[1])
    XCTAssertTrue(urls.allSatisfy { $0.pathExtension == "png" && !FileManager.default.fileExists(atPath: $0.path) })
  }

  func testPermissionDeniedAndGrantedButRestartRequired() async {
    for granted in [false, true] {
      var environment = ScreenCaptureService.Environment()
      environment.preflight = { false }
      environment.requestAccess = { granted }
      environment.run = { _ in XCTFail("Capture must not launch without pixels available") }
      do {
        _ = try await ScreenCaptureService(environment: environment).capture()
        XCTFail("Expected permission failure")
      } catch {
        XCTAssertEqual(error as? ScreenCaptureError, granted ? .restartRequired : .permissionDenied)
      }
    }
  }

  func testNoFileMeansCancellationAndFailureDeletesFile() async throws {
    var environment = ScreenCaptureService.Environment()
    environment.preflight = { true }
    environment.waitForPanel = {}
    environment.run = { _ in }
    let cancelled = try await ScreenCaptureService(environment: environment).capture()
    XCTAssertNil(cancelled)
    var path: URL?
    environment.run = { url in path = url; try Data("broken".utf8).write(to: url) }
    do {
      _ = try await ScreenCaptureService(environment: environment).capture()
      XCTFail("Invalid image must fail")
    } catch {
      XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(path).path))
    }
  }

  /// Escape writes no file, and neither does a permission that has gone meanwhile.
  func testNoFileWithoutPermissionSaysSo() async {
    for desktop in [false, true] {
      var allowed = true
      var environment = ScreenCaptureService.Environment()
      environment.preflight = { allowed }
      environment.waitForPanel = {}
      environment.run = { _ in allowed = false }
      environment.desktop = { allowed = false; throw ScreenCaptureError.invalidImage }
      let service = ScreenCaptureService(environment: environment)
      do {
        _ = try await desktop ? service.captureDesktop() : service.capture()
        XCTFail("Expected permission failure, desktop: \(desktop)")
      } catch { XCTAssertEqual(error as? ScreenCaptureError, .permissionDenied, "desktop: \(desktop)") }
    }
  }

  /// Enigma's windows are hidden during a capture, so a stuck one can't be waited for forever.
  func testAStuckDesktopCaptureEndsAndBringsThePanelBack() async {
    let probe = CaptureNotificationProbe()
    NotificationCenter.default.addObserver(probe, selector: #selector(CaptureNotificationProbe.ended),
      name: .screenCaptureEnded, object: nil)
    defer { NotificationCenter.default.removeObserver(probe) }
    var environment = ScreenCaptureService.Environment()
    environment.preflight = { true }
    environment.waitForPanel = {}
    environment.desktopTimeout = .milliseconds(20)
    environment.desktop = { try await Task.sleep(for: .seconds(3_600)); return nil }
    let screen = ScreenComposerCoordinator(captureService: ScreenCaptureService(environment: environment))
    screen.draft = "/screen keep this question"
    _ = await screen.capture(submittedCommand: true)
    XCTAssertEqual(screen.error, ScreenCaptureError.timedOut.localizedDescription)
    XCTAssertEqual(probe.endCount, 1)
    XCTAssertFalse(screen.isBusy)
    XCTAssertEqual(screen.draft, "/screen keep this question")
  }

  func testDesktopCompositeKeepsTheDisplaysArrangement() throws {
    func display(_ color: NSColor, _ width: Int, _ height: Int) throws -> CGImage {
      let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.setFillColor(color.cgColor)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      return try XCTUnwrap(context.makeImage())
    }
    // A Retina laptop, and an ordinary display to its left that starts 10 points higher.
    let image = try ScreenCaptureService.composite([display(NSColor(red: 1, green: 0, blue: 0, alpha: 1), 200, 100),
                                                    display(NSColor(red: 0, green: 0, blue: 1, alpha: 1), 60, 50)],
      frames: [CGRect(x: 0, y: 0, width: 100, height: 50), CGRect(x: -60, y: 10, width: 60, height: 50)], scale: 2)
    XCTAssertEqual([image.width, image.height], [320, 120])
    let bitmap = NSBitmapImageRep(cgImage: image)
    func pixel(_ x: Int, _ y: Int) -> [Int] {
      var values = [Int](repeating: 0, count: 4)
      bitmap.getPixel(&values, atX: x, y: y)
      return values
    }
    // Counted from the top left.
    XCTAssertEqual(pixel(10, 10), [0, 0, 255, 255])
    XCTAssertEqual(pixel(300, 110), [255, 0, 0, 255])
    XCTAssertEqual(pixel(10, 110), [0, 0, 0, 0], "Nothing is below the left display")
    XCTAssertEqual(pixel(300, 5), [0, 0, 0, 0], "Nothing is above the laptop")
  }

  func testLeftoversOfACrashAreRemoved() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("enigma-leftovers-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let old = Date(timeIntervalSinceNow: -3_600)
    for name in ["enigma-screen-1.png", "enigma-screen-new.png", "enigma-screen-notes.txt", "other.png"] {
      let file = directory.appendingPathComponent(name)
      try Data("x".utf8).write(to: file)
      if !name.contains("new") { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path) }
    }
    let desktop = directory.appendingPathComponent("enigma-desktop-1")
    try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: desktop.appendingPathComponent("display-0.png"))
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: desktop.path)
    ScreenCaptureService.removeLeftovers(in: directory)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
                   ["enigma-screen-new.png", "enigma-screen-notes.txt", "other.png"])
  }

  /// A tiny file can unpack to gigabytes, so the size in its header decides.
  func testAnImageWithTooManyPixelsIsRefusedBeforeDecoding() async throws {
    let context = try XCTUnwrap(CGContext(data: nil, width: 20_000, height: 5_001, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:]))
    XCTAssertLessThan(png.count, ScreenAttachment.imageByteLimit)
    let screen = ScreenComposerCoordinator(captureService: CaptureStub())
    await screen.attach(imageData: png)
    XCTAssertEqual(screen.error, ScreenCaptureError.tooManyPixels.localizedDescription)
    XCTAssertNil(screen.attachment)
    XCTAssertFalse(screen.isBusy)
  }

  func testPanelIsRemovedDuringCaptureAndRestoresItsContentAndFrame() throws {
    let view = NSTextField(string: "draft")
    let panel = SpotlightPanelController(contentView: view)
    panel.show()
    let window = try XCTUnwrap(view.window)
    let frame = window.frame
    defer { panel.hide() }
    for _ in 0..<3 {
      NotificationCenter.default.post(name: .screenCaptureBegan, object: nil)
      XCTAssertFalse(panel.isVisible)
      XCTAssertFalse(window.isVisible, "The panel must leave the window server while the user selects a region")
      XCTAssertEqual(window.alphaValue, 1)
      XCTAssertFalse(window.ignoresMouseEvents)
      panel.toggle()
      XCTAssertFalse(panel.isVisible)
      NotificationCenter.default.post(name: .screenCaptureEnded, object: nil)
      XCTAssertTrue(panel.isVisible)
      XCTAssertEqual(window.alphaValue, 1)
      XCTAssertFalse(window.ignoresMouseEvents)
      XCTAssertEqual(window.frame, frame)
      XCTAssertEqual(view.stringValue, "draft")
    }
  }

  func testOverlappingCaptureIsRejectedAndCancellationBalancesPanelNotifications() async throws {
    let capture = SuspendedPanelCapture()
    let screen = ScreenComposerCoordinator(captureService: capture)
    let probe = CaptureNotificationProbe()
    NotificationCenter.default.addObserver(probe, selector: #selector(CaptureNotificationProbe.began), name: .screenCaptureBegan, object: nil)
    NotificationCenter.default.addObserver(probe, selector: #selector(CaptureNotificationProbe.ended), name: .screenCaptureEnded, object: nil)
    defer { NotificationCenter.default.removeObserver(probe) }
    let view = NSTextField(string: "draft")
    let controller = SpotlightPanelController(contentView: view)
    controller.show()
    defer { controller.hide() }
    let window = try XCTUnwrap(view.window)
    screen.draft = "/screen keep this question"
    let task = Task { await screen.capture(submittedCommand: true) }
    await fulfillment(of: [capture.started], timeout: 3)
    XCTAssertTrue(controller.isCapturingScreen)
    XCTAssertFalse(window.isVisible)
    let overlapping = await screen.capture(submittedCommand: true)
    XCTAssertNil(overlapping)
    XCTAssertEqual(probe.beginCount, 1)
    XCTAssertEqual(probe.endCount, 0)
    XCTAssertEqual(capture.calls, 1)
    task.cancel()
    capture.complete()
    let cancelled = await task.value
    XCTAssertNil(cancelled)
    XCTAssertEqual(probe.endCount, 1)
    XCTAssertEqual(screen.draft, "/screen keep this question")
    XCTAssertNil(screen.attachment)
    XCTAssertFalse(screen.isBusy)
    XCTAssertFalse(controller.isCapturingScreen)
    try await waitForUI("cancelled capture to restore keyboard focus") { window.isKeyWindow }
    XCTAssertTrue(window.isVisible)
    XCTAssertTrue(window.isKeyWindow)
    NotificationCenter.default.post(name: .screenCaptureEnded, object: nil)
    XCTAssertTrue(controller.isVisible, "A duplicate end must not hide the restored panel")
  }

  func testRemovingAttachmentDuringOCRDiscardsLateResultAndAutomaticSubmission() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr)
    screen.draft = "/screen original question"
    let task = Task { await screen.capture(submittedCommand: true) }
    await fulfillment(of: [ocr.started], timeout: 3)
    XCTAssertNotNil(screen.attachment)
    XCTAssertTrue(screen.isReading)
    screen.removeAttachment()
    screen.draft = "replacement draft"
    await ocr.complete()
    let automatic = await task.value
    XCTAssertNil(automatic)
    XCTAssertNil(screen.attachment)
    XCTAssertEqual(screen.draft, "replacement draft")
    XCTAssertFalse(screen.isBusy)
    XCTAssertFalse(screen.isEnabled)
  }

  func testAScreenshotSetAsideWhileItsTextIsReadIsReadAgainWhenRestored() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr, ocrTimeout: .seconds(60))
    screen.draft = "explain this"
    let task = Task { await screen.capture() }
    await fulfillment(of: [ocr.started], timeout: 3)
    screen.clearDraft()
    await ocr.complete()
    _ = await task.value
    XCTAssertFalse(screen.isBusy)

    screen.restoreHeldDraft()
    XCTAssertTrue(screen.isReading)
    for _ in 0..<1_000 where ocr.callCount < 2 { await Task.yield() }
    try await Task.sleep(for: .milliseconds(20))
    await ocr.complete()
    for _ in 0..<200 where screen.isReading { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertFalse(screen.isBusy)
    XCTAssertEqual(screen.draft, "explain this")
    XCTAssertNotEqual(screen.attachment?.status, .reading)
    XCTAssertEqual(screen.attachment?.ocrText, "late extracted text")
  }

  func testAttachingAnImageReadsItLocallyLikeACapture() async throws {
    let usable = String(repeating: "readable words ", count: 6)
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(),
      ocrService: ImmediateOCR(result: ScreenOCRResult(text: usable, confidence: 0.9)), ocrTimeout: .seconds(30))
    screen.draft = "keep this draft"
    await screen.attach(imageData: try Self.png())
    XCTAssertEqual(screen.attachment?.source, .attachedImage)
    XCTAssertEqual(screen.attachment?.status, .localOCR)
    XCTAssertEqual(screen.attachment?.ocrText, usable)
    XCTAssertEqual(screen.draft, "keep this draft", "Attaching an image never touches the draft")
    XCTAssertFalse(screen.isBusy)
    XCTAssertNil(screen.error)
  }

  func testAttachingAnImageShowsReadingAndANewImageReplacesTheOld() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr, ocrTimeout: .seconds(60))
    let capture = Task { await screen.capture() }
    await fulfillment(of: [ocr.started], timeout: 3)
    await ocr.complete()
    _ = await capture.value
    let captured = try XCTUnwrap(screen.attachment?.id)
    let png = try Self.png()
    let task = Task { await screen.attach(imageData: png) }
    try await waitForUI("the second read to start") { ocr.callCount == 2 }
    XCTAssertTrue(screen.isReading)
    XCTAssertEqual(screen.attachment?.status, .reading)
    XCTAssertNotEqual(screen.attachment?.id, captured, "One image at a time: the new one replaces the screenshot")
    await screen.attach(imageData: try Self.png())
    XCTAssertEqual(ocr.callCount, 2, "An image is refused while another is being read")
    await ocr.complete()
    await task.value
    XCTAssertEqual(screen.attachment?.source, .attachedImage)
    XCTAssertEqual(screen.attachment?.ocrText, "late extracted text")
    XCTAssertFalse(screen.isBusy)
  }

  func testOversizedAndUnreadableImagesAreRefusedBeforeDecoding() async throws {
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(),
      ocrService: ImmediateOCR(result: .empty), ocrTimeout: .seconds(30))
    await screen.attach(imageData: Data(count: ScreenAttachment.imageByteLimit + 1))
    XCTAssertNil(screen.attachment)
    XCTAssertEqual(screen.error, ScreenCaptureError.imageTooLarge.localizedDescription)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: file) }
    XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(ScreenAttachment.imageByteLimit + 1)) // Sparse: no 50 MB written.
    try handle.close()
    await screen.attach(imageAt: file)
    XCTAssertNil(screen.attachment)
    XCTAssertEqual(screen.error, ScreenCaptureError.imageTooLarge.localizedDescription)

    await screen.attach(imageData: Data("not an image".utf8))
    XCTAssertNil(screen.attachment)
    XCTAssertEqual(screen.error, ScreenCaptureError.unreadableImage.localizedDescription)

    let png = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: png) }
    try Self.png().write(to: png)
    await screen.attach(imageAt: png)
    XCTAssertEqual(screen.attachment?.source, .attachedImage)
    XCTAssertNil(screen.error)
  }

  func testSlowOCRStopsBlockingTheTurnAtTheCapAndLetsVisionReadTheImage() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr, ocrTimeout: .milliseconds(50))
    screen.draft = "/screen explain this"
    let started = ContinuousClock.now
    let automatic = await screen.capture(submittedCommand: true)
    XCTAssertLessThan(ContinuousClock.now - started, .seconds(2), "Capture must stop waiting at the cap")
    XCTAssertEqual(automatic, "explain this", "A timed-out read proceeds like a failed one")
    XCTAssertEqual(screen.draft, "explain this")
    XCTAssertFalse(screen.isBusy)
    XCTAssertFalse(screen.isReading)
    XCTAssertEqual(screen.attachment?.status, .vision)
    XCTAssertEqual(screen.attachment?.ocrText, "")
    let wasCancelled = ocr.wasCancelled
    XCTAssertFalse(wasCancelled, "The cap must leave recognition running so its model finishes loading")
    let attachmentID = screen.attachment?.id
    await ocr.complete()
    try await waitForUI("the late read to return") { ocr.returnedCount == 1 }
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(screen.attachment?.id, attachmentID)
    XCTAssertEqual(screen.attachment?.ocrText, "", "A read that finishes after the cap must not change the attachment")
    XCTAssertEqual(screen.attachment?.status, .vision)
  }

  func testCapturesDuringASlowReadNeverStackAnotherBackgroundRead() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr, ocrTimeout: .milliseconds(50))
    _ = await screen.capture()
    _ = await screen.capture()
    _ = await screen.capture()
    XCTAssertEqual(ocr.callCount, 1, "Captures while the first read still runs go straight to vision")
    XCTAssertEqual(ocr.maximumInFlight, 1)
    XCTAssertEqual(screen.attachment?.status, .vision)
    XCTAssertEqual(screen.attachment?.ocrText, "")
    await ocr.complete()
    try await waitForUI("the background read to finish") { ocr.returnedCount == 1 }
    try await Task.sleep(for: .milliseconds(50))
    let next = Task { await screen.capture() }
    try await waitForUI("a new read once the old one finished") { ocr.callCount == 2 }
    await ocr.complete()
    _ = await next.value
    XCTAssertEqual(ocr.maximumInFlight, 1)
  }

  func testFastOCRWithinTheCapStillDecidesTheAttachmentStatus() async throws {
    let usable = String(repeating: "readable words ", count: 6)
    let fast = ScreenComposerCoordinator(captureService: CaptureStub(),
      ocrService: ImmediateOCR(result: ScreenOCRResult(text: usable, confidence: 0.9)), ocrTimeout: .seconds(30))
    _ = await fast.capture()
    XCTAssertEqual(fast.attachment?.status, .localOCR)
    XCTAssertEqual(fast.attachment?.ocrText, usable)
    let sparse = ScreenComposerCoordinator(captureService: CaptureStub(),
      ocrService: ImmediateOCR(result: ScreenOCRResult(text: "tiny", confidence: 0.9)), ocrTimeout: .seconds(30))
    _ = await sparse.capture()
    XCTAssertEqual(sparse.attachment?.status, .vision)
    XCTAssertEqual(sparse.attachment?.ocrText, "tiny")
  }

  func testCancellingCaptureDuringOCRCancelsRecognition() async throws {
    let ocr = SuspendedPanelOCR()
    let screen = ScreenComposerCoordinator(captureService: CaptureStub(), ocrService: ocr, ocrTimeout: .seconds(60))
    screen.draft = "/screen keep this question"
    let task = Task { await screen.capture(submittedCommand: true) }
    await fulfillment(of: [ocr.started], timeout: 3)
    task.cancel()
    let cancelled = await task.value
    XCTAssertNil(cancelled)
    XCTAssertEqual(screen.draft, "/screen keep this question")
    XCTAssertFalse(screen.isBusy)
    let wasCancelled = ocr.wasCancelled
    XCTAssertTrue(wasCancelled)
    await ocr.complete()
  }

  static func png() throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 10,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
  }
}

@MainActor
private final class CaptureNotificationProbe: NSObject {
  var beginCount = 0
  var endCount = 0
  @objc func began() { beginCount += 1 }
  @objc func ended() { endCount += 1 }
}

@MainActor
private struct PermissionFailingCapture: ScreenCapturing {
  func prepareForCapture() throws { throw ScreenCaptureError.permissionDenied }
  func capture() async throws -> NSImage? {
    XCTFail("Capture must not start after permission preparation fails")
    return nil
  }
}

@MainActor
private final class CaptureStub: ScreenCapturing {
  var image: NSImage? = NSImage(size: NSSize(width: 20, height: 10), flipped: false) { rect in
    NSColor.white.setFill(); rect.fill(); return true
  }
  func capture() async throws -> NSImage? { image }
}

@MainActor
private final class SuspendedPanelCapture: ScreenCapturing {
  let started = XCTestExpectation(description: "Capture is selecting")
  private var continuation: CheckedContinuation<NSImage?, Never>?
  private(set) var calls = 0
  func capture() async throws -> NSImage? {
    calls += 1
    return await withCheckedContinuation {
      continuation = $0
      started.fulfill()
    }
  }
  func complete() {
    continuation?.resume(returning: CaptureStub().image)
    continuation = nil
  }
}

private actor SuspendedPanelOCR: ScreenOCRReading {
  nonisolated let started = XCTestExpectation(description: "OCR is reading")
  private var continuation: CheckedContinuation<ScreenOCRResult, Never>?
  private nonisolated let cancelled = Mutex(false)
  private nonisolated let counts = Mutex((calls: 0, inFlight: 0, maximum: 0, returned: 0))
  nonisolated var wasCancelled: Bool { cancelled.withLock { $0 } }
  nonisolated var callCount: Int { counts.withLock { $0.calls } }
  nonisolated var maximumInFlight: Int { counts.withLock { $0.maximum } }
  nonisolated var returnedCount: Int { counts.withLock { $0.returned } }
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult {
    counts.withLock { $0.calls += 1; $0.inFlight += 1; $0.maximum = max($0.maximum, $0.inFlight) }
    defer { counts.withLock { $0.inFlight -= 1; $0.returned += 1 } }
    // Like a cold Vision model load, this read ignores cancellation until it finishes.
    return await withTaskCancellationHandler {
      await withCheckedContinuation {
        continuation = $0
        if callCount == 1 { started.fulfill() }
      }
    } onCancel: {
      cancelled.withLock { $0 = true }
    }
  }
  func complete() {
    continuation?.resume(returning: ScreenOCRResult(text: "late extracted text", confidence: 0.99))
    continuation = nil
  }
}

private struct ImmediateOCR: ScreenOCRReading {
  let result: ScreenOCRResult
  func recognize(_ image: CGImage) async throws -> ScreenOCRResult { result }
}

@MainActor
private final class CaptureModeProbe: ScreenCapturing {
  var desktopCount = 0
  var regionCount = 0
  func capture() async throws -> NSImage? { regionCount += 1; return image() }
  func captureDesktop() async throws -> NSImage? { desktopCount += 1; return image() }
  private func image() -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 20))
    image.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 20, height: 20).fill(); image.unlockFocus()
    return image
  }
}

@MainActor
final class SlashCommandTests: XCTestCase {
  func testCommandsAtEveryPositionAndCase() {
    // /compact is a command only on its own (F35); `testCompactIsListedWithDescription` covers it.
    for command in SlashCommand.allCases where command != .compact {
      for draft in [command.token + " hello", "hello " + command.token + " world", "hello " + command.token.uppercased()] {
        XCTAssertEqual(SlashCommand.tokens(in: draft).map(\.command), [command])
        XCTAssertFalse(ComposerCommands(draft).prompt.lowercased().contains(command.token))
      }
    }
    XCTAssertTrue(ThinkCommand.message("solve this /think").extendedThinking == true)
    XCTAssertEqual(ThinkCommand.message("solve this /think").content, "solve this")
    XCTAssertTrue(ComposerCommands("hello /snapshot, please /search!").snapshot)
  }

  func testLiteralsAndUnknownCommandsRemainUntouched() {
    for text in ["https://example.com/search", "/tmp/screen", "`/think`", "\"/screen /search\"", "\\/think", "/thinker", "/unknown", "hello/think"] {
      XCTAssertTrue(SlashCommand.tokens(in: text).isEmpty, text)
      XCTAssertEqual(ComposerCommands(text).prompt, text)
    }
  }

  func testEditAndTranslateComposeWithToolsAndStandaloneCommands() throws {
    let edit = ComposerCommands("/search /think /edit make it shorter")
    XCTAssertTrue(edit.search)
    XCTAssertTrue(edit.think)
    XCTAssertTrue(edit.edit)
    XCTAssertEqual(edit.submissionPrompt, "/think /edit make it shorter")
    XCTAssertEqual(SelectionResponseMode(prompt: edit.submissionPrompt), .edit)
    let translation = ComposerCommands("/screen /edit /translate to Spanish")
    XCTAssertTrue(translation.screen)
    XCTAssertTrue(translation.translate)
    XCTAssertFalse(translation.edit)
    XCTAssertEqual(translation.captureDraft, "/screen /translate to Spanish")
    XCTAssertEqual(SelectionResponseMode(prompt: translation.submissionPrompt), .translate)
    XCTAssertTrue(ComposerCommands("/translate").hasPrompt)
    XCTAssertTrue(ComposerCommands("/edit").hasPrompt)
    XCTAssertFalse(ComposerCommands("/think /search").hasPrompt)
    for literal in ["`/edit`", "\"/edit\"", "```swift\n/edit\n```", "/editor", "/edit/file", "https://example.com/edit", "\\/edit"] {
      XCTAssertEqual(SelectionResponseMode(prompt: literal), .answer, literal)
    }
    XCTAssertEqual(SlashCommand.completion(in: "/ed", selection: NSRange(location: 3, length: 0))?.commands, [.edit])
    XCTAssertEqual(SlashCommand.completion(in: "/tr", selection: NSRange(location: 3, length: 0))?.commands, [.translate])
    XCTAssertEqual(SelectionResponseMode(prompt: "/EDIT make it shorter"), .edit)
    XCTAssertEqual(SelectionResponseMode(prompt: "/TRANSLATE"), .translate)
  }

  func testScreenCapturePreservesTranslationIntent() async {
    let capture = CaptureModeProbe()
    let coordinator = ScreenComposerCoordinator(captureService: capture)
    coordinator.draft = "/screen /translate to Spanish"
    let prompt = await coordinator.capture(submittedCommand: true)
    XCTAssertEqual(prompt, "/translate to Spanish")
    XCTAssertEqual(SelectionResponseMode(prompt: coordinator.draft), .translate)
  }

  func testCompletionUsesCaretAndReplacesWholeToken() throws {
    let text = "🙂 explain /sn here"
    let range = (text as NSString).range(of: "/sn")
    let completion = try XCTUnwrap(SlashCommand.completion(in: text,
      selection: NSRange(location: NSMaxRange(range), length: 0)))
    XCTAssertEqual(completion.range, range)
    XCTAssertEqual(completion.commands, [.snapshot])
    XCTAssertEqual(SlashCommand.completion(in: "/S", selection: NSRange(location: 2, length: 0))?.commands,
                   [.search, .screen, .snapshot])
    XCTAssertEqual(SlashCommand.completion(in: "/", selection: NSRange(location: 1, length: 0))?.commands, SlashCommand.allCases)
    XCTAssertNil(SlashCommand.completion(in: "/unknown", selection: NSRange(location: 8, length: 0)))
    XCTAssertNil(SlashCommand.completion(in: text, selection: NSRange(location: range.location, length: 2)))
    XCTAssertNil(SlashCommand.completion(in: "`/sn`", selection: NSRange(location: 4, length: 0)))
    XCTAssertEqual(SlashCommand.completion(in: "/snapshot", selection: NSRange(location: 3, length: 0))?.range,
                   NSRange(location: 0, length: 9))
  }

  func testRemovingSearchAvailabilityRejectsStaleCompletion() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
    let model = CommandCompletionModel()
    model.editor = editor
    editor.completion = model
    editor.string = "/se"
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    model.refresh()
    XCTAssertEqual(model.commands, [.search])
    // Retargeted (CP8): /search is always available now, so a list without it stands in for a
    // menu whose commands changed under it.
    model.availableCommands = SlashCommand.available().filter { $0 != .search }
    // A queued click or key event cannot use the old menu before its refresh.
    model.accept(.search)
    XCTAssertEqual(editor.string, "/se")
    model.refresh()
    XCTAssertTrue(model.commands.isEmpty)
    model.availableCommands = SlashCommand.available()
    model.refresh()
    XCTAssertEqual(model.commands, [.search])
    model.accept(.search)
    XCTAssertEqual(editor.string, "/search ")
  }

  func testKeyboardCompletionDismissalAndNewlines() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
    let model = CommandCompletionModel()
    model.editor = editor
    editor.completion = model
    editor.string = "/s"
    editor.setSelectedRange(NSRange(location: 2, length: 0))
    model.refresh()
    var submissions = 0
    editor.submit = { submissions += 1 }
    func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
      let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
        modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
        characters: code == 36 ? "\r" : "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
      editor.keyDown(with: event)
    }
    try key(125)
    XCTAssertEqual(model.selected, 1)
    try key(48)
    XCTAssertEqual(editor.string, "/screen ")
    XCTAssertEqual(submissions, 0)
    try key(36, .shift)
    XCTAssertEqual(editor.string, "/screen \n")
    XCTAssertEqual(submissions, 0)
    try key(36)
    XCTAssertEqual(submissions, 1)
    editor.string = "/th"
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    model.refresh()
    try key(53)
    XCTAssertTrue(model.commands.isEmpty)
    XCTAssertEqual(editor.string, "/th")
  }

  func testCaptureCommandAtEndAndCancellationPreservesExactDraft() async {
    let capture = CaptureStub()
    let coordinator = ScreenComposerCoordinator(captureService: capture)
    coordinator.draft = "explain this /snapshot"
    let prompt = await coordinator.capture(submittedCommand: true)
    XCTAssertEqual(prompt, "explain this")
    coordinator.draft = "keep /snapshot this /think"
    capture.image = nil
    _ = await coordinator.capture(submittedCommand: true)
    XCTAssertEqual(coordinator.draft, "keep /snapshot this /think")
  }

  func testHighlightingAndCompletionPreserveDraftSelectionAndUndo() throws {
    let editor = SlashCommandTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
    let model = CommandCompletionModel()
    model.editor = editor
    editor.completion = model
    editor.allowsUndo = true
    let window = NSWindow(contentRect: editor.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = editor
    editor.string = "🙂 /think explain /sn please"
    let range = (editor.string as NSString).range(of: "/sn")
    editor.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
    let selection = editor.selectedRange()
    editor.highlightCommands()
    XCTAssertEqual(editor.selectedRange(), selection)
    let think = (editor.string as NSString).range(of: "/think")
    // Commands take the palette's accentText and plain text its textPrimary.
    XCTAssertEqual(editor.textStorage?.attribute(.foregroundColor, at: think.location, effectiveRange: nil) as? NSColor,
                   EnigmaPalette.paper.accentText.nsColor)
    XCTAssertEqual(editor.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                   EnigmaPalette.paper.textPrimary.nsColor)
    model.refresh()
    model.accept(.snapshot)
    XCTAssertEqual(editor.string, "🙂 /think explain /snapshot please")
    XCTAssertTrue(model.commands.isEmpty)
    editor.undoManager?.undo()
    XCTAssertEqual(editor.string, "🙂 /think explain /sn please")
  }
}
