import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// R5: after a crash, the next launch offers a report that holds the crash's code addresses, Enigma's
/// version, the Mac and the macOS version, and nothing else. It all shows before anything goes, and
/// nothing goes without a click. The crash files here are stand-ins with macOS's own layout.
@MainActor
final class CrashReportAcceptanceTests: XCTestCase {
  private let bundleID = "com.leow427.AISpotlight"
  private let appPath = "/Applications/Enigma.app"

  // MARK: What a report holds

  /// Every other word in macOS's file is swapped for one that must not get out: paths, messages, names,
  /// IDs, registers, symbols, other apps' libraries and keys nobody has seen yet.
  func testNothingElseInTheFileGetsOut() throws {
    let report = try XCTUnwrap(CrashReport(ips: CrashFile().data, bundleID: bundleID, appPath: appPath))
    XCTAssertFalse(report.text.localizedCaseInsensitiveContains("SECRET"), report.text)
    XCTAssertFalse(report.text.contains("/"), "No path: \(report.text)")
    XCTAssertFalse(report.text.contains("sam"), report.text)
    XCTAssertFalse(report.text.localizedCaseInsensitiveContains(CrashFile.incident), "Not even the file's own ID")
    XCTAssertFalse(report.text.contains(CrashFile.deviceKey), "This names the Mac: \(report.text)")
  }

  func testItHoldsTheAddressesVersionMacAndMacOS() throws {
    let text = try XCTUnwrap(CrashReport(ips: CrashFile().data, bundleID: bundleID, appPath: appPath)).text
    for part in ["0.13.6 (12)", "Mac17,2", "27.2", "26C5033h",
                 // The thread that crashed: the library and how far into it, in hexadecimal.
                 "Enigma + 0x1e240", "libswiftCore.dylib + 0x10e1", "AppKit + 0x2694",
                 // What the addresses are read with: Enigma's build, as `dSYM` files name it.
                 "4C4C44A2-5555-3144-A1B0-7C1D2E3F4A5B"] {
      XCTAssertTrue(text.contains(part), "\(part) is missing from: \(text)")
    }
    XCTAssertFalse(text.contains("0xdead"), "Another thread's address isn't the crash's: \(text)")
  }

  /// A crash from an Objective-C exception keeps the addresses of where it was thrown.
  func testAnExceptionsAddressesAreInIt() throws {
    var file = CrashFile()
    file.body["lastExceptionBacktrace"] = [["imageIndex": 0, "imageOffset": 0xBEEF, "symbol": "SECRET symbol", "sourceFile": "SECRET.swift"]]
    let text = try XCTUnwrap(CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath)).text
    XCTAssertTrue(text.contains("Enigma + 0xbeef"), text)
    XCTAssertFalse(text.contains("SECRET"), text)
  }

  /// The fields a report copies are checked before they're copied: only a version may be where a version goes.
  func testAFieldThatHoldsSomethingElseIsLeftOut() throws {
    var file = CrashFile()
    file.header["app_version"] = "0.13 of /Users/sam/SECRET"
    file.header["build_version"] = "SECRET"
    file.body["modelCode"] = "Sam's SECRET Mac"
    file.body["osVersion"] = ["train": "macOS SECRET", "build": "SECRET build", "releaseType": "SECRET"]
    var images = try XCTUnwrap(file.body["usedImages"] as? [[String: Any]])
    images[0]["uuid"] = "SECRET"
    images[1]["path"] = "/usr/lib/SECRET message to sam.dylib"
    images[1]["name"] = "SECRET message to sam.dylib"
    file.body["usedImages"] = images
    let text = CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath)?.text ?? ""
    XCTAssertFalse(text.contains("SECRET"), text)
    XCTAssertFalse(text.localizedCaseInsensitiveContains("sam"), text)
  }

  func testAFileThatIsNoCrashFileIsNoReport() {
    for data in [Data(), Data("not JSON".utf8), Data("{}\n{}".utf8), Data("{}\nnot JSON".utf8), Data([0xFF, 0x0A, 0xFF]),
                 CrashFile().data.prefix(400)] {
      XCTAssertNil(CrashReport(ips: data, bundleID: bundleID, appPath: appPath))
    }
    var file = CrashFile()
    file.body["threads"] = [["frames": [["imageIndex": 99, "imageOffset": -1], ["imageIndex": -1, "imageOffset": Int.max]]]]
    file.body["faultingThread"] = 7
    _ = CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath)
  }

  // MARK: Which files are Enigma's crashes

  func testOnlyACrashOfThisCopyCounts() {
    func isCrash(_ change: (inout CrashFile) -> Void) -> Bool {
      var file = CrashFile()
      change(&file)
      return CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath) != nil
    }
    XCTAssertTrue(isCrash { _ in })
    XCTAssertTrue(isCrash { $0.end("EXC_CRASH", "SIGABRT", "SIGNAL") })
    XCTAssertTrue(isCrash { $0.end("EXC_BAD_ACCESS", "SIGSEGV", "SIGNAL") })
    XCTAssertTrue(isCrash { $0.end("EXC_BAD_ACCESS", "SIGBUS", "SIGNAL") })

    XCTAssertFalse(isCrash { $0.header["bug_type"] = "298" }, "It stopped answering and was quit by hand")
    XCTAssertFalse(isCrash { $0.header["bug_type"] = "288" })
    XCTAssertFalse(isCrash { $0.end("EXC_CRASH", "SIGKILL (Code Signature Invalid)", "CODESIGNING") }, "An update replaced it while it ran")
    XCTAssertFalse(isCrash { $0.end("EXC_BAD_ACCESS", "SIGKILL (Code Signature Invalid)", "CODESIGNING") })
    XCTAssertFalse(isCrash { $0.end("EXC_CRASH", "SIGKILL", "SIGNAL") }, "A forced quit")
    XCTAssertFalse(isCrash { $0.end("EXC_CRASH", "SIGTERM", "SIGNAL") }, "A restart")
    XCTAssertFalse(isCrash { $0.end("EXC_GUARD", nil, "LIBSYSTEM") }, "macOS noted something and it ran on")
    XCTAssertFalse(isCrash { $0.header["bundleID"] = "com.example.other" })
    XCTAssertFalse(isCrash { $0.body["procPath"] = "/private/tmp/*/Enigma.app/Contents/MacOS/Enigma" }, "A developer's test build")
  }

  /// macOS shortens a path: the person's folder is USER, and a * stands for folders it leaves out.
  func testACopyInAHomeFolderIsRecognized() {
    let home = NSHomeDirectory() + "/Applications/Enigma.app"
    var file = CrashFile()
    file.body["procPath"] = "/Users/USER/Applications/Enigma.app/Contents/MacOS/Enigma"
    XCTAssertNotNil(CrashReport(ips: file.data, bundleID: bundleID, appPath: home))
    XCTAssertNil(CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath))
    file.body["procPath"] = "/Users/USER/*/Enigma.app/Contents/MacOS/Enigma"
    XCTAssertNotNil(CrashReport(ips: file.data, bundleID: bundleID, appPath: home))
    XCTAssertNil(CrashReport(ips: file.data, bundleID: bundleID, appPath: appPath))
  }

  // MARK: When it's offered

  func testACrashIsOfferedAtTheNextLaunchAndOnlyOnce() async throws {
    let mac = try Mac(self)
    await mac.launch { XCTAssertNil($0.offer, "Nothing has crashed") }

    try mac.crash(CrashFile())
    await mac.launch { offers in
      XCTAssertNotNil(offers.offer)
      offers.shown()
      XCTAssertNotNil(offers.offer, "It stays until it's answered")
      offers.dismiss()
      XCTAssertNil(offers.offer)
      await offers.look()
      XCTAssertNil(offers.offer)
    }
    await mac.launch { XCTAssertNil($0.offer, "Offered already") }

    // Shown but not answered counts too.
    try mac.crash(CrashFile(incident: "0F0F0F0F-1111-4222-8333-444444444444"))
    await mac.launch { offers in
      XCTAssertNotNil(offers.offer)
      offers.shown()
    }
    await mac.launch { XCTAssertNil($0.offer) }
  }

  /// At login no window opens, so the offer waits for a launch that shows it.
  func testAnOfferNobodySawComesBack() async throws {
    let mac = try Mac(self)
    await mac.launch { _ in }
    try mac.crash(CrashFile())
    await mac.launch { XCTAssertNotNil($0.offer) }
    await mac.launch { XCTAssertNotNil($0.offer) }
  }

  func testSeveralCrashesMakeOneOffer() async throws {
    let mac = try Mac(self)
    await mac.launch { _ in }
    try mac.crash(CrashFile(incident: "0F0F0F0F-1111-4222-8333-444444444441", offset: 0xAAA1), at: Date(timeIntervalSinceNow: -60))
    try mac.crash(CrashFile(incident: "0F0F0F0F-1111-4222-8333-444444444442", offset: 0xAAA2), at: Date(timeIntervalSinceNow: -5))
    await mac.launch { offers in
      XCTAssertEqual(offers.offer?.text.contains("0xaaa2"), true, "The latest")
      offers.shown()
    }
    await mac.launch { XCTAssertNil($0.offer) }
  }

  /// Crashes from before this version could ask, months old perhaps, aren't news.
  func testCrashesFromBeforeTheFirstLaunchAreNotOffered() async throws {
    let mac = try Mac(self)
    try mac.crash(CrashFile(), at: Date(timeIntervalSinceNow: -3_600))
    await mac.launch { XCTAssertNil($0.offer) }
    await mac.launch { XCTAssertNil($0.offer) }
  }

  /// macOS can still be writing the file when Enigma is opened again.
  func testACrashFileThatComesLateIsStillOffered() async throws {
    let mac = try Mac(self)
    await mac.launch { _ in }
    await mac.launch { offers in
      XCTAssertNil(offers.offer)
      try? mac.crash(CrashFile())
      await offers.look()
      XCTAssertNotNil(offers.offer)
    }
  }

  func testAQuitARestartAndAnUpdateOfferNothing() async throws {
    let mac = try Mac(self)
    await mac.launch { _ in }
    // Quitting, a forced quit and a restart leave no file. An update can leave this one.
    await mac.launch { XCTAssertNil($0.offer) }
    var update = CrashFile()
    update.end("EXC_CRASH", "SIGKILL (Code Signature Invalid)", "CODESIGNING")
    try mac.crash(update)
    await mac.launch { XCTAssertNil($0.offer) }
    try FileManager.default.removeItem(at: mac.folder)
    await mac.launch { XCTAssertNil($0.offer, "No folder is no crash") }
  }

  // MARK: Sending it

  /// The existing form, holding the crash alone: all of it on screen, nothing to switch on, and no words needed.
  func testTheFormShowsAllOfItAndSendsOnlyThatOnAClick() async throws {
    let crash = try XCTUnwrap(CrashReport(ips: CrashFile().data, bundleID: bundleID, appPath: appPath))
    let transport = RecordingReportTransport()
    let form = try makeForm(BugReport(crash: crash), transport: transport)
    try await waitForUI("the report", in: form.view) { shown(in: form).contains(crash.text) }
    XCTAssertNil(form.elements().first { $0.value == "Include logs" || $0.label == "Include logs" })
    XCTAssertNil(form.elements().first { $0.value == "Include this conversation" || $0.label == "Include this conversation" })
    for word in ["Last route", "Local model", "Cloud model", "Memory", "SECRET"] {
      XCTAssertFalse(shown(in: form).contains(word), word)
    }
    XCTAssertEqual(transport.bodies.values, [], "Nothing goes before a click")

    try await form.press("Send Report")
    try await waitUntil("the report to go") { !transport.bodies.values.isEmpty }
    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(transport.bodies.values[0].utf8)) as? [String: String])
    XCTAssertEqual(Set(fields.keys), ["_subject", "message"])
    XCTAssertEqual(fields["_subject"], BugReport.subject)
    let message = try XCTUnwrap(fields["message"])
    XCTAssertTrue(message.contains(crash.text), message)
    XCTAssertTrue(shown(in: form).contains(message), "What was sent is what was shown")
    XCTAssertFalse(message.contains("What happened"), "Nothing was typed: \(message)")
  }

  /// Words and an email address go only when the person types them for this report.
  func testTheirOwnWordsAreOptional() throws {
    let crash = try XCTUnwrap(CrashReport(ips: CrashFile().data, bundleID: bundleID, appPath: appPath))
    var report = BugReport(crash: crash)
    XCTAssertTrue(report.canSend)
    // What a form without these switches can still be handed: a draft that had them on.
    report.includesLogs = true
    report.includesConversation = true
    let diagnostics = BugReport.Diagnostics(appVersion: "SECRET", macOS: "SECRET", chip: "SECRET", memory: "SECRET", route: "SECRET",
                                            localModel: "SECRET", cloudModel: "SECRET")
    let chat = ChatSession(title: "SECRET", messages: [ChatMessage(role: .user, content: "SECRET")])
    XCTAssertFalse(report.body(diagnostics: diagnostics, chat: chat, logs: "SECRET").contains("SECRET"))
    report.whatHappened = "I pressed Stop."
    XCTAssertTrue(report.body(diagnostics: diagnostics, chat: nil, logs: "").contains("I pressed Stop."))
  }

  private func shown(in form: UnshownWindow) -> String {
    form.elements().flatMap { [$0.label, $0.value] }.joined(separator: "\n")
  }

  private func makeForm(_ draft: BugReport, transport: RecordingReportTransport) throws -> UnshownWindow {
    let root = scratchPath()
    let chat = ChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
      sessionStore: ChatSessionStore(applicationSupportDirectory: root), nativeToolsEnabled: false)
    return UnshownWindow(AnyView(BugReportView(
      chat: chat,
      diagnostics: BugReport.Diagnostics(appVersion: "SECRET", macOS: "SECRET", chip: "SECRET", memory: "SECRET", route: "SECRET",
                                         localModel: "SECRET", cloudModel: "SECRET"),
      recipient: "bugs@example.com", endpoint: URL(string: "https://example.com/f/abc"), transport: transport, draft: draft, close: {})
      .enigmaTheme(.paper).transaction { $0.disablesAnimations = true }), size: BugReportView.size, test: self)
  }
}

// MARK: Stand-ins

/// A folder like ~/Library/Logs/DiagnosticReports, and the settings that last from one launch to the next.
@MainActor private struct Mac {
  let folder: URL
  let defaults: UserDefaults

  init(_ test: XCTestCase) throws {
    folder = try test.scratchFolder()
    defaults = test.scratchDefaults()
  }

  func launch(_ use: (CrashOffers) async -> Void) async {
    let offers = CrashOffers(folder: folder, bundleID: "com.leow427.AISpotlight", appPath: "/Applications/Enigma.app", defaults: defaults)
    await offers.look()
    await use(offers)
  }

  func crash(_ file: CrashFile, at date: Date = .now) throws {
    let url = folder.appending(path: "Enigma-2026-12-28-\(UUID().uuidString.prefix(6)).ips")
    var file = file
    file.header["timestamp"] = DateFormatter.fixed("yyyy-MM-dd HH:mm:ss", .gmt).string(from: date) + ".00 +0000"
    try file.data.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
  }
}

/// macOS's crash file: one line of JSON about it, then the crash itself. Everything a report has no use for
/// says SECRET.
private struct CrashFile {
  static let incident = "9E1C7A32-0A0B-4C0D-8E0F-112233445566"
  static let deviceKey = "0A1B2C3D-AAAA-BBBB-CCCC-DDDDEEEEFFFF"
  var header: [String: Any]
  var body: [String: Any]

  init(incident: String = Self.incident, offset: Int = 0x1E240) {
    header = [
      "app_name": "Enigma", "timestamp": "2026-12-28 01:02:03.00 +0000", "app_version": "0.13.6", "slice_uuid": "4c4c44a2-5555-3144-a1b0-7c1d2e3f4a5b",
      "build_version": "12", "platform": 1, "bundleID": "com.leow427.AISpotlight", "share_with_app_devs": 0, "is_first_party": 0,
      "bug_type": "309", "os_version": "macOS 27.2 (26C5033h)", "roots_installed": 0, "name": "Enigma", "incident_id": incident,
      "SECRETkey": "SECRET", "isSimulated": 0,
    ]
    let secretFrame: [String: Any] = ["imageOffset": 0xDEAD, "symbol": "SECRETother", "symbolLocation": 4, "imageIndex": 0]
    body = [
      "uptime": 1_000, "procRole": "SECRET", "version": 2, "userID": 501, "deployVersion": 210, "modelCode": "Mac17,2",
      "coalitionID": 1, "osVersion": ["train": "macOS 27.2", "build": "26C5033h", "releaseType": "SECRET"],
      "captureTime": "2026-12-28 01:02:03.0000 +0000", "codeSigningMonitor": 2, "incident": incident, "pid": 4_242, "translated": false,
      "cpuType": "ARM-64", "procLaunch": "2026-12-28 01:00:00.0000 +0000", "procName": "Enigma",
      "procPath": "/Applications/Enigma.app/Contents/MacOS/Enigma",
      "bundleInfo": ["CFBundleShortVersionString": "0.13.6", "CFBundleVersion": "12", "CFBundleIdentifier": "com.leow427.AISpotlight"],
      "storeInfo": ["deviceIdentifierForVendor": Self.deviceKey, "thirdParty": true], "parentProc": "SECRETparent", "parentPid": 1,
      "coalitionName": "SECRET.coalition", "crashReporterKey": Self.deviceKey, "sleepWakeUUID": "SECRETwake", "wakeTime": 4,
      "exception": ["codes": "SECRET 0x1", "rawCodes": [1, 2], "type": "EXC_BREAKPOINT", "signal": "SIGTRAP", "message": "SECRET"],
      "termination": ["flags": 0, "code": 5, "namespace": "SIGNAL", "indicator": "SECRET Trace/BPT trap: 5", "byProc": "SECRETproc", "byPid": 4_242,
                      "reasons": ["Library not loaded: /Users/sam/SECRET/library.dylib"]],
      "asi": ["libswiftCore.dylib": ["SECRET fatal error reading /Users/sam/Documents/SECRET taxes.pdf: Dear Sam"]],
      "extMods": ["caller": ["thread_create": 0], "SECRET": "SECRET"],
      "vmSummary": "SECRET VM summary /Users/sam/SECRET", "vmRegionInfo": "SECRET /Users/sam/SECRET", "vmregioninfo": "SECRET",
      "reportNotes": ["SECRET note"], "legacyInfo": ["threadTriggered": ["name": "SECRETname", "queue": "SECRETqueue"]],
      "logWritingSignature": "SECRET", "trialInfo": ["rollouts": [["rolloutId": "SECRET"]]], "instructionByteStream": ["atPC": "SECRET"],
      "faultingThread": 1,
      "threads": [
        ["id": 1, "name": "SECRET thread", "frames": [secretFrame]],
        ["triggered": true, "id": 2, "name": "SECRET thread of Sam", "queue": "SECRET queue",
         "threadState": ["x": [["value": 7, "symbol": "SECRET register", "description": "SECRET"]], "pc": ["value": 9, "matchesCrashFrame": 1]],
         "frames": [
           ["imageOffset": 0x10E1, "symbol": "SECRET _assertionFailure", "symbolLocation": 172, "imageIndex": 1],
           ["imageOffset": offset, "sourceLine": 42, "sourceFile": "SECRETChat.swift", "symbol": "SECRET closure", "imageIndex": 0, "symbolLocation": 8],
           ["imageOffset": 0x77, "symbol": "SECRETplugin", "imageIndex": 3],
           ["imageOffset": 0x2694, "symbol": "SECRET -[NSApplication run]", "imageIndex": 2, "inline": true],
         ]],
      ],
      "usedImages": [
        ["source": "P", "arch": "arm64", "base": 4_300_000_000, "CFBundleShortVersionString": "0.13.6", "CFBundleIdentifier": "com.leow427.AISpotlight",
         "size": 100, "uuid": "4c4c44a2-5555-3144-a1b0-7c1d2e3f4a5b", "path": "/Applications/Enigma.app/Contents/MacOS/Enigma", "name": "Enigma",
         "CFBundleVersion": "12"],
        ["source": "P", "arch": "arm64e", "base": 6_500_000_000, "size": 100, "uuid": "11111111-2222-3333-8444-555555555555",
         "path": "/usr/lib/swift/libswiftCore.dylib", "name": "libswiftCore.dylib"],
        ["source": "P", "arch": "arm64e", "base": 6_600_000_000, "size": 100, "uuid": "22222222-2222-3333-8444-555555555555",
         "path": "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", "name": "AppKit", "CFBundleIdentifier": "com.apple.AppKit"],
        // Something of the person's own that was loaded into Enigma, such as an input method.
        ["source": "P", "arch": "arm64", "base": 6_700_000_000, "size": 100, "uuid": "33333333-2222-3333-8444-555555555555",
         "path": "/Users/USER/Library/*/SECRET Sam and Partners.bundle/Contents/MacOS/SECRET Sam", "name": "SECRET Sam", "CFBundleIdentifier": "SECRET.sam"],
      ],
      "sharedCache": ["base": 6_400_000_000, "size": 5_000, "uuid": "44444444-2222-3333-8444-555555555555"],
      "SECRETnewKey": ["SECRET": ["SECRET"]],
    ]
  }

  mutating func end(_ type: String, _ signal: String?, _ namespace: String) {
    var exception: [String: Any] = ["type": type, "codes": "SECRET"]
    exception["signal"] = signal
    body["exception"] = exception
    body["termination"] = ["namespace": namespace, "code": 1, "indicator": "SECRET", "byProc": "SECRET"]
  }

  var data: Data {
    var data = try! JSONSerialization.data(withJSONObject: header)
    data.append(0x0A)
    data.append(try! JSONSerialization.data(withJSONObject: body, options: .prettyPrinted))
    return data
  }
}

private final class RecordingReportTransport: CloudNetworkTransport, @unchecked Sendable {
  let bodies = LockedStrings()

  func data(for request: URLRequest) async throws -> CloudDataResponse {
    bodies.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
    return CloudDataResponse(data: Data(), statusCode: 200)
  }

  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> { AsyncThrowingStream { $0.finish() } }
}
