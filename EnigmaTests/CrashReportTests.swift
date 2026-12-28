import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// R5 beside its acceptance tests: the files' edge cases, the card in the window, and the form's own window.
@MainActor
final class CrashReportTests: XCTestCase {
  nonisolated private static let bundleID = "com.example.enigma"
  nonisolated private static let appPath = "/Applications/Enigma.app"
  private static let lookLabel = "Look at the Report about the crash"
  private static let dismissLabel = "Don't Send the crash report"

  // MARK: The report

  func testTheWholeText() throws {
    XCTAssertEqual(try report(CrashFixture()).text, """
      Crash
      Enigma: 1.2.3 (45)
      macOS: 27.2 (26C5033h)
      Mac: MacBookPro18,3

      Where it stopped
      libsystem_kernel.dylib + 0x2a
      Enigma + 0x1000

      Builds
      Enigma AAAAAAAA-0000-4000-8000-000000000001
      libsystem_kernel.dylib AAAAAAAA-0000-4000-8000-000000000002
      """)
  }

  func testEndlessRecursionIsCutShort() throws {
    var file = CrashFixture()
    file.setFrames((0..<5_000).map { ["imageIndex": 0, "imageOffset": $0] })
    file.body["lastExceptionBacktrace"] = (0..<5_000).map { ["imageIndex": 0, "imageOffset": $0] }
    let lines = try report(file).text.split(separator: "\n").filter { $0.contains(" + 0x") }
    XCTAssertEqual(lines.count, 2 * CrashReport.maximumFrames)
    XCTAssertEqual(lines.first, "Enigma + 0x0", "The top of the stack stays")
  }

  func testOddNumbersAreLeftOutAndNeverTrap() throws {
    var file = CrashFixture()
    file.setFrames([["imageIndex": 0, "imageOffset": -1], ["imageIndex": 0, "imageOffset": UInt64.max], ["imageIndex": 0, "imageOffset": 1.5],
                    ["imageIndex": 0, "imageOffset": "0x10"], ["imageIndex": -1, "imageOffset": Int.max], ["imageIndex": 99, "imageOffset": 3],
                    ["imageOffset": 4], ["imageIndex": 0, "imageOffset": 5]])
    XCTAssertEqual(try report(file).text.split(separator: "\n").filter { $0.contains(" + 0x") },
                   ["other + 0x7fffffffffffffff", "other + 0x3", "other + 0x4", "Enigma + 0x5"])
    for index in [-1, 1, Int.min, Int.max] {
      file.body["faultingThread"] = index
      XCTAssertFalse(try report(file).text.contains(" + 0x"), "\(index)")
    }
    for key in ["threads", "usedImages", "osVersion", "termination", "lastExceptionBacktrace", "faultingThread"] {
      for value in [NSNull(), "text", 7, [Any](), [[1, "two", [String: Any]()] as [Any]], ["frames": 1]] as [Any] {
        var file = CrashFixture()
        file.body[key] = value
        _ = try report(file)
      }
    }
  }

  /// Only macOS's own libraries are named: /System/Volumes/Data is the person's side of the disk.
  func testALibraryIsNamedOnlyWhenItComesWithMacOS() throws {
    func name(_ path: String, _ name: String) throws -> String {
      var file = CrashFixture()
      file.body["usedImages"] = [["path": path, "name": name, "uuid": "AAAAAAAA-0000-4000-8000-000000000009"]]
      file.setFrames([["imageIndex": 0, "imageOffset": 1]])
      let text = try report(file).text
      XCTAssertEqual(text.contains("000000000009"), !text.contains("other"), "Its build goes only with its name")
      return try XCTUnwrap(text.split(separator: "\n").first { $0.contains(" + 0x") }?.components(separatedBy: " + ").first)
    }
    XCTAssertEqual(try name("/usr/lib/libobjc.A.dylib", "libobjc.A.dylib"), "libobjc.A.dylib")
    XCTAssertEqual(try name("/System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/WebKit", "WebKit"), "WebKit")
    XCTAssertEqual(try name(Self.appPath + "/Contents/MacOS/Enigma", "anything at all"), "Enigma")
    for (path, title) in [
      ("/System/Volumes/Data/Users/pat/Plugin", "Plugin"), ("/System/../Users/pat/Plugin", "Plugin"), ("/Library/Input Methods/Plugin", "Plugin"),
      ("/usr/local/lib/Plugin", "Plugin"), ("/usr/lib/libobjc.A.dylib", "Plugin"), ("/usr/lib/Plug\u{0131}n", "Plug\u{0131}n"),
      ("/Applications/Other.app/Contents/MacOS/Enigma", "Enigma"),
    ] { XCTAssertEqual(try name(path, title), "other", path) }
  }

  func testWhatMeansTheCodeFailed() {
    func isCrash(_ type: String, _ signal: String?, _ namespace: String) -> Bool {
      var file = CrashFixture()
      file.body["exception"] = ["type": type, "signal": signal as Any? ?? NSNull()]
      file.body["termination"] = ["namespace": namespace]
      return CrashReport(ips: file.data, bundleID: Self.bundleID, appPath: Self.appPath) != nil
    }
    XCTAssertTrue(isCrash("EXC_BREAKPOINT", "SIGKILL", "FOUNDATION"), "How some Swift traps end")
    XCTAssertTrue(isCrash("EXC_BAD_INSTRUCTION", "SIGILL", "SIGNAL"))
    for signal in ["SIGHUP", "SIGINT", "SIGQUIT", "SIGTERM", "SIGKILL"] { XCTAssertFalse(isCrash("EXC_CRASH", signal, "SIGNAL"), signal) }
    XCTAssertFalse(isCrash("EXC_RESOURCE", nil, "PERF"))
    XCTAssertFalse(isCrash("EXC_BREAKPOINT", "SIGTRAP", "CODESIGNING"))
    XCTAssertFalse(isCrash("SOMETHING_NEW", "SIGABRT", "SIGNAL"))
  }

  func testAStarStandsForAtLeastOneFolder() {
    func matches(_ path: String, _ app: String) -> Bool {
      var file = CrashFixture()
      file.body["procPath"] = path
      return CrashReport(ips: file.data, bundleID: Self.bundleID, appPath: app) != nil
    }
    let tail = "/Contents/MacOS/Enigma"
    XCTAssertTrue(matches("/Volumes/*/Enigma.app" + tail, "/Volumes/Disk/Apps/More/Enigma.app"))
    XCTAssertTrue(matches("/Volumes/*/Apps/*/Enigma.app" + tail, "/Volumes/Disk/Apps/Apps/More/Enigma.app"))
    XCTAssertFalse(matches("/Volumes/*/Enigma.app" + tail, "/Volumes/Enigma.app"))
    XCTAssertFalse(matches("/Applications/Enigma.app", Self.appPath))
    XCTAssertFalse(matches("", Self.appPath))
    XCTAssertTrue(matches("/Users/Shared/Enigma.app" + tail, "/Users/Shared/Enigma.app"))
  }

  // MARK: Finding it

  func testACrashMacOSHasSentToAppleIsStillOfferedOnce() async throws {
    let mac = try CrashedMac(self)
    try mac.crash(CrashFixture(), "Enigma-1.ips")
    let first = mac.offers()
    await first.look()
    XCTAssertNotNil(first.offer)
    // Moved while nobody had seen the offer, then again after they had.
    let retired = mac.folder.appending(path: "Retired")
    try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: mac.folder.appending(path: "Enigma-1.ips"), to: retired.appending(path: "Enigma-1.ips"))
    let second = mac.offers()
    await second.look()
    XCTAssertNotNil(second.offer)
    second.shown()
    let third = mac.offers()
    await third.look()
    XCTAssertNil(third.offer)
  }

  func testAnOversizedFileAndOtherFilesAreSkipped() async throws {
    let mac = try CrashedMac(self)
    var huge = CrashFixture().data
    huge.append(Data(repeating: 0x20, count: CrashReport.maximumFileSize))
    XCTAssertNil(CrashReport(ips: huge, bundleID: Self.bundleID, appPath: Self.appPath))
    try huge.write(to: mac.folder.appending(path: "Enigma-huge.ips"))
    try mac.crash(CrashFixture(), "Other-1.ips")
    try mac.crash(CrashFixture(), "Enigma-1.txt")
    try FileManager.default.createDirectory(at: mac.folder.appending(path: "Enigma-folder.ips"), withIntermediateDirectories: true)
    let offers = mac.offers()
    await offers.look()
    XCTAssertNil(offers.offer)
  }

  func testNamesOfDeletedFilesAreForgotten() async throws {
    let mac = try CrashedMac(self)
    for name in ["Enigma-1.ips", "Enigma-2.ips"] { try mac.crash(CrashFixture(), name) }
    let offers = mac.offers()
    await offers.look()
    offers.shown()
    XCTAssertEqual(mac.handled, ["Enigma-1.ips", "Enigma-2.ips"])
    try FileManager.default.removeItem(at: mac.folder.appending(path: "Enigma-1.ips"))
    await mac.offers().look()
    XCTAssertEqual(mac.handled, ["Enigma-2.ips"])
  }

  func testAFolderThatCannotBeReadChangesNothing() async throws {
    let mac = try CrashedMac(self)
    try mac.crash(CrashFixture(), "Enigma-1.ips")
    let seen = mac.offers()
    await seen.look()
    seen.shown()
    let manager = FileManager.default
    try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: mac.folder.path)
    let folder = mac.folder
    addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    let denied = mac.offers()
    await denied.look()
    XCTAssertNil(denied.offer)
    XCTAssertEqual(mac.handled, ["Enigma-1.ips"], "Or it would be offered again later")
  }

  func testLaunchLooksTwice() async throws {
    let mac = try CrashedMac(self)
    let offers = mac.offers()
    var waits: [Duration] = []
    await offers.lookAfterLaunch { duration in
      waits.append(duration)
      XCTAssertNil(offers.offer)
      try mac.crash(CrashFixture(), "Enigma-late.ips")
    }
    XCTAssertEqual(waits, [.seconds(15)])
    XCTAssertNotNil(offers.offer)
  }

  // MARK: The card

  func testTheCardOpensTheReportOnlyFromItsButton() async throws {
    let offers = try await offersWithACrash()
    let crash = try XCTUnwrap(offers.offer)
    let opened = LockedBox<[CrashReport?]>()
    let observer = NotificationCenter.default.addObserver(forName: .bugReportRequested, object: nil, queue: nil) { note in
      opened.append(note.object as? CrashReport)
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let shell = try await makeShell(EnigmaMainWindowTests.Fixture(test: self), crashOffers: offers)
    try await shell.element(Self.lookLabel)
    XCTAssertTrue(shell.elements().contains { $0.value == CrashReportCard.note || $0.label == CrashReportCard.note })
    XCTAssertEqual(opened.values, [])
    try await shell.press(Self.lookLabel)
    XCTAssertEqual(opened.values, [crash])
    try await waitForUI("no card", in: shell.view) { shell.find(Self.lookLabel) == nil }
    XCTAssertNil(offers.offer)
  }

  func testDontSendOnlyPutsTheCardAway() async throws {
    let mac = try CrashedMac(self)
    try mac.crash(CrashFixture(), "Enigma-1.ips")
    let offers = mac.offers()
    await offers.look()
    let opened = LockedBox(0)
    let observer = NotificationCenter.default.addObserver(forName: .bugReportRequested, object: nil, queue: nil) { _ in opened.update { $0 += 1 } }
    defer { NotificationCenter.default.removeObserver(observer) }
    let shell = try await makeShell(EnigmaMainWindowTests.Fixture(test: self), crashOffers: offers)
    try await shell.press(Self.dismissLabel)
    try await waitForUI("no card", in: shell.view) { shell.find(Self.dismissLabel) == nil }
    XCTAssertEqual(opened.value, 0)
    XCTAssertEqual(mac.handled, ["Enigma-1.ips"])
  }

  func testTheCardWaitsForSetupTheTourAndThePanelToEnd() async throws {
    let offers = try await offersWithACrash()
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let shell = try await makeShell(fixture, crashOffers: offers)
    func card(_ isShown: Bool, _ when: String) async throws {
      try await waitForUI("the card \(isShown ? "back" : "away") \(when)", in: shell.view) { shell.shows(CrashReportCard.title) == isShown }
    }
    try await card(true, "at first")
    fixture.setup.replay()
    try await card(false, "in setup")
    fixture.setup.finish(takeTour: false)
    try await card(true, "after setup")
    GuidedTour.shared.begin()
    defer { GuidedTour.shared.end() }
    try await card(false, "in the tour")
    GuidedTour.shared.end()
    try await card(true, "after the tour")
    NotificationCenter.default.post(name: .selectionContextRequested,
                                    object: ConversationContext(kind: .selectedText, sourceName: "Notes", text: "The boat leaves at two."))
    try await card(false, "in the panel")
    XCTAssertNotNil(offers.offer)
  }

  /// A crash during setup: the card must not come and go, and use up its one offer, before setup is back.
  func testTheCardIsNeverThereBeforeAnUnfinishedSetupIsBack() async throws {
    let offers = try await offersWithACrash()
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    fixture.defaults.set(false, forKey: WelcomeSetup.completedKey)
    fixture.defaults.set(WelcomeSetup.Step.models.rawValue, forKey: WelcomeSetup.progressKey)
    let setup = WelcomeSetup(defaults: fixture.defaults)
    let shell = UnshownWindow(AnyView(AppShellView(cloudSettings: fixture.cloud, localChat: fixture.chat, screen: fixture.screen,
      screenSettings: ScreenSettings(defaults: fixture.defaults), modelAdvisor: fixture.advisor, searchSettings: fixture.search,
      startPreferences: fixture.start, welcomeSetup: setup, whatsNew: fixture.whatsNew, updater: fixture.updater, crashOffers: offers,
      appearance: fixture.appearance, character: fixture.character, selectionAccess: fixture.selectionAccess,
      selectionContext: fixture.selectionContext)
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .enigmaTestReduceMotion(true).transaction { $0.disablesAnimations = true }), fixture: fixture, test: self)
    var wasShown = shell.shows(CrashReportCard.title)
    try await waitForUI("setup", in: shell.view) {
      wasShown = wasShown || shell.shows(CrashReportCard.title)
      return setup.isPresented
    }
    XCTAssertFalse(wasShown)
    setup.finish(takeTour: false)
    try await waitForUI("the card", in: shell.view) { shell.shows(CrashReportCard.title) }
  }

  /// At login the window is laid out but hidden, and that doesn't use up the one offer.
  func testOnlyACardOnScreenCountsAsShown() async throws {
    let mac = try CrashedMac(self)
    try mac.crash(CrashFixture(), "Enigma-1.ips")
    let offers = mac.offers()
    await offers.look()
    let shell = try await makeShell(EnigmaMainWindowTests.Fixture(test: self), crashOffers: offers)
    try await shell.element(Self.lookLabel)
    try await letItSettle(shell)
    XCTAssertEqual(mac.handled, [], "Hidden")

    let window = PretendVisibleWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 200), styleMask: [.borderless],
                                      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.isPretending = true
    defer { window.isPretending = false; window.contentView = nil }
    window.contentView = NSHostingView(rootView: CrashReportCard(shown: offers.shown, look: {}, dismiss: {}).enigmaTheme(.paper))
    window.contentView?.layoutSubtreeIfNeeded()
    try await waitUntil("the offer to count") { mac.handled == ["Enigma-1.ips"] }
    XCTAssertNotNil(offers.offer, "It stays until it's answered")
  }

  // MARK: The form

  func testTheFormSaysWhatGoes() throws {
    var draft = BugReport(crash: try report(CrashFixture()))
    let what = "where Enigma's code stopped, its version, and your Mac's model and macOS version."
    let anonymous = " It's anonymous unless you add your email."
    XCTAssertEqual(BugReportView.place(draft, hasChat: true), "Goes to Enigma's developer: \(what)\(anonymous)")
    draft.whatHappened = "I pressed Stop."
    XCTAssertEqual(BugReportView.place(draft, hasChat: true), "Goes to Enigma's developer: your words, \(what)\(anonymous)")
    draft.contactEmail = "pat@example.com"
    XCTAssertEqual(BugReportView.place(draft, hasChat: true), "Goes to Enigma's developer: your words, your email address, \(what)")
    draft.whatHappened = " "
    XCTAssertEqual(BugReportView.place(draft, hasChat: true), "Goes to Enigma's developer: your email address, \(what)")
  }

  func testWordsAndAnAddressComeBeforeTheCrash() throws {
    var draft = BugReport(crash: try report(CrashFixture()))
    let nothing = BugReport.Diagnostics(appVersion: "", macOS: "", chip: "", memory: "")
    let crash = try XCTUnwrap(draft.crash).text
    XCTAssertEqual(draft.body(diagnostics: nothing, chat: nil, logs: ""), crash)
    draft.whatHappened = " I pressed Stop.\n"
    draft.contactEmail = "pat@example.com"
    XCTAssertEqual(draft.body(diagnostics: nothing, chat: nil, logs: ""),
                   "What I was doing\nI pressed Stop.\n\nContact: pat@example.com\n\n" + crash)
  }

  /// An unsent bug report is still there after a crash report, and neither has the other's words.
  func testACrashAndAnUnsentBugReportStayApart() async throws {
    let crash = try report(CrashFixture())
    let delegate = ApplicationDelegate()
    var windows: [SettingsWindowController] = []
    defer { windows.forEach { $0.close(); $0.window?.contentView = nil } }
    func open(_ crash: CrashReport? = nil) throws -> NSView {
      let controller = delegate.makeBugReportWindow(crash: crash)
      windows.append(controller)
      XCTAssertEqual(controller.window?.title, crash == nil ? "Report a Bug" : "Report a Crash")
      let view = try XCTUnwrap(controller.window?.contentView)
      view.layoutSubtreeIfNeeded()
      return view
    }
    func editors(_ view: NSView) -> [NSTextView] { ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap(editors) }
    func type(_ text: String, in view: NSView) async throws {
      try XCTUnwrap(editors(view).first).insertText(text, replacementRange: NSRange(location: 0, length: 0))
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(20))
        view.layoutSubtreeIfNeeded()
      }
    }
    try await type("The reply stopped.", in: open())
    let first = try open(crash)
    XCTAssertFalse(editors(first).contains { $0.string.contains("The reply stopped.") })
    try await type("I pressed Stop.", in: first)
    XCTAssertEqual(editors(try open()).first?.string, "The reply stopped.")
    XCTAssertFalse(editors(try open(crash)).contains { $0.string.contains("I pressed Stop.") }, "An unsent one isn't kept")
  }

  func testScreenshots() async throws {
    let folder = try EnigmaSnapshot.directory()
    let crash = try report(CrashFixture())
    try EnigmaSnapshot.save("crash-card", size: CGSize(width: 720, height: 190)) {
      CrashReportCard(shown: {}, look: {}, dismiss: {}).padding(20)
    }
    let root = scratchPath()
    let chat = ChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
      sessionStore: ChatSessionStore(applicationSupportDirectory: root), nativeToolsEnabled: false)
    try EnigmaSnapshot.save("crash-report", size: BugReportView.size) {
      BugReportView(chat: chat, diagnostics: .init(appVersion: "", macOS: "", chip: "", memory: ""), recipient: "bugs@example.com",
                    endpoint: URL(string: "https://example.com/f/abc"), draft: BugReport(crash: crash), close: {})
    }
    for appearance in [EnigmaAppearance.paper, .ink] {
      let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
      fixture.appearance.appearance = appearance
      let shell = try await makeShell(fixture, crashOffers: try await offersWithACrash())
      try await shell.element(Self.lookLabel)
      try await letItSettle(shell)
      try EnigmaSnapshot.write(shell.view, to: folder, name: "crash-card-in-window-\(appearance.rawValue)")
    }
  }

  // MARK: Helpers

  private func report(_ file: CrashFixture) throws -> CrashReport {
    try XCTUnwrap(CrashReport(ips: file.data, bundleID: Self.bundleID, appPath: Self.appPath))
  }

  private func offersWithACrash() async throws -> CrashOffers {
    let mac = try CrashedMac(self)
    try mac.crash(CrashFixture(), "Enigma-1.ips")
    let offers = mac.offers()
    await offers.look()
    XCTAssertNotNil(offers.offer)
    return offers
  }

  /// A crash folder of its own, on a Mac where Enigma has looked before.
  @MainActor private struct CrashedMac {
    let folder: URL
    let defaults: UserDefaults

    init(_ test: XCTestCase) throws {
      folder = try test.scratchFolder()
      defaults = test.scratchDefaults()
      defaults.set([String](), forKey: CrashOffers.handledKey)
    }

    var handled: [String]? { defaults.stringArray(forKey: CrashOffers.handledKey) }
    func offers() -> CrashOffers { CrashOffers(folder: folder, bundleID: bundleID, appPath: appPath, defaults: defaults) }
    func crash(_ file: CrashFixture, _ name: String) throws { try file.data.write(to: folder.appending(path: name)) }
  }
}

/// The parts of macOS's crash file that a report reads.
private struct CrashFixture {
  var header: [String: Any] = ["bug_type": "309", "bundleID": "com.example.enigma", "app_version": "1.2.3", "build_version": "45"]
  var body: [String: Any] = [
    "procPath": "/Applications/Enigma.app/Contents/MacOS/Enigma", "modelCode": "MacBookPro18,3",
    "osVersion": ["train": "macOS 27.2", "build": "26C5033h"],
    "exception": ["type": "EXC_BREAKPOINT", "signal": "SIGTRAP"], "termination": ["namespace": "SIGNAL"], "faultingThread": 0,
    "threads": [["frames": [["imageIndex": 1, "imageOffset": 42], ["imageIndex": 0, "imageOffset": 4_096]]]],
    "usedImages": [
      ["name": "Enigma", "path": "/Applications/Enigma.app/Contents/MacOS/Enigma", "uuid": "aaaaaaaa-0000-4000-8000-000000000001"],
      ["name": "libsystem_kernel.dylib", "path": "/usr/lib/system/libsystem_kernel.dylib", "uuid": "aaaaaaaa-0000-4000-8000-000000000002"],
    ],
  ]

  mutating func setFrames(_ frames: [[String: Any]]) { body["threads"] = [["frames": frames]] }

  var data: Data {
    var data = try! JSONSerialization.data(withJSONObject: header)
    data.append(0x0A)
    data.append(try! JSONSerialization.data(withJSONObject: body))
    return data
  }
}

/// Says it's on screen without being shown.
private final class PretendVisibleWindow: NSWindow {
  var isPretending = false
  override var isVisible: Bool { isPretending || super.isVisible }
  override var occlusionState: NSWindow.OcclusionState { isPretending ? .visible : super.occlusionState }
}
