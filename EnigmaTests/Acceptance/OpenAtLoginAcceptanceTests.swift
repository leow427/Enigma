import AppKit
import ServiceManagement
import SwiftUI
import XCTest
@testable import Enigma

/// F41: Enigma opens when the Mac starts, only if someone switches that on, and then without a window.
@MainActor
final class OpenAtLoginAcceptanceTests: XCTestCase {
  // MARK: The switch

  func testTheSwitchShowsWhatMacOSReports() {
    for (status, isOn) in [(SMAppService.Status.enabled, true), (.notRegistered, false), (.notFound, false), (.requiresApproval, false)] {
      let macOS = FakeLoginItems(status)
      XCTAssertEqual(macOS.item().isOn, isOn, "\(status.rawValue)")
    }
    // Changed in System Settings while Enigma is open.
    let macOS = FakeLoginItems(.enabled)
    let item = macOS.item()
    macOS.status = .notRegistered
    item.refresh()
    XCTAssertFalse(item.isOn)
    XCTAssertEqual(macOS.requests, [], "Looking changes nothing")
  }

  func testTheSwitchTurnsItOnAndOff() {
    let macOS = FakeLoginItems()
    let item = macOS.item()
    item.turn(on: true)
    XCTAssertTrue(item.isOn)
    item.turn(on: false)
    XCTAssertFalse(item.isOn)
    XCTAssertEqual(macOS.requests, ["register", "unregister"])
    XCTAssertNil(item.problem)
  }

  func testARefusedChangeSaysWhyAndDoesNotLookOn() {
    let macOS = FakeLoginItems()
    macOS.refusal = "Operation not permitted"
    let item = macOS.item()
    item.turn(on: true)
    XCTAssertFalse(item.isOn)
    XCTAssertTrue(item.note.contains("Operation not permitted"), item.note)
    macOS.refusal = nil
    item.turn(on: true)
    XCTAssertTrue(item.isOn)
    XCTAssertNil(item.problem, "Gone once it works")
    macOS.refusal = "Operation not permitted"
    item.turn(on: false)
    XCTAssertTrue(item.isOn, "Still on, so it still looks on")
    XCTAssertTrue(item.note.contains("Operation not permitted"), item.note)
  }

  /// Turned off in System Settings, only the person can allow it again, there.
  func testWhenMacOSWantsApprovalTheRowSaysSoAndOpensThePane() {
    let macOS = FakeLoginItems(.requiresApproval)
    macOS.refusal = "Operation not permitted"
    let item = macOS.item()
    XCTAssertTrue(item.needsApproval)
    XCTAssertTrue(item.note.contains("System Settings"), item.note)
    item.turn(on: true)
    XCTAssertFalse(item.isOn)
    XCTAssertEqual(macOS.requests, ["register", "open Login Items"])
    XCTAssertTrue(item.note.contains("System Settings"), "Not an error: \(item.note)")
  }

  /// A login item must never point at a copy in Downloads.
  func testOnlyACopyInApplicationsOffersIt() {
    let elsewhere = FakeLoginItems().item(isInApplications: false)
    XCTAssertFalse(elsewhere.canChange)
    XCTAssertTrue(elsewhere.note.contains("Applications"), elsewhere.note)
    XCTAssertTrue(FakeLoginItems().item().canChange)
    XCTAssertTrue(FakeLoginItems(.enabled).item(isInApplications: false).canChange, "One that's on can be turned off anywhere")
  }

  /// macOS also reopens what was open at logout, as an ordinary launch, which would show the window.
  func testWhileItIsOnMacOSDoesNotAlsoReopenEnigma() {
    let macOS = FakeLoginItems()
    let item = macOS.item()
    XCTAssertEqual(macOS.reopens, [], "Off, macOS does what it always did")
    item.turn(on: true)
    item.refresh()
    XCTAssertEqual(macOS.reopens, [false])
    item.turn(on: false)
    XCTAssertEqual(macOS.reopens, [false, true])
    let alreadyOn = FakeLoginItems(.enabled)
    _ = alreadyOn.item()
    XCTAssertEqual(alreadyOn.reopens, [false], "From launch")
  }

  /// The test host has the installed app's bundle ID, so it never touches the real login item.
  func testTheTestHostIsNeverRegistered() {
    LoginItem.shared.turn(on: true)
    XCTAssertFalse(LoginItem.shared.isOn)
  }

  // MARK: Opening at login

  func testTheLaunchEventSaysItWasALogin() {
    func event(_ id: Int, _ property: UInt32?) -> NSAppleEventDescriptor {
      let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(id), targetDescriptor: nil,
                                         returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
      if let property { event.setParam(NSAppleEventDescriptor(enumCode: property), forKeyword: AEKeyword(keyAEPropData)) }
      return event
    }
    XCTAssertTrue(LoginItem.openedEnigma(event(Int(kAEOpenApplication), UInt32(keyAELaunchedAsLogInItem))))
    XCTAssertFalse(LoginItem.openedEnigma(event(Int(kAEOpenApplication), nil)), "Opened by hand")
    XCTAssertFalse(LoginItem.openedEnigma(event(Int(kAEOpenApplication), UInt32(keyAELaunchedAsServiceItem))))
    XCTAssertFalse(LoginItem.openedEnigma(event(Int(kAEReopenApplication), UInt32(keyAELaunchedAsLogInItem))))
    XCTAssertFalse(LoginItem.openedEnigma(nil))
  }

  /// No window, but everything behind it has started, so the first shortcut finds it ready. Setup that isn't
  /// finished is there for when Enigma is opened.
  func testOpenedAtLoginNothingShowsAndEverythingIsReady() async throws {
    let fixture = try await EnigmaMainWindowTests.Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let screen = NSRect(x: 100, y: 50, width: 1600, height: 1000)
    let panel = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: scratchDefaults()), contentView: view,
                                         reduceMotion: { true }, activeVisibleFrame: { screen })
    defer { GuidedTour.shared.waitsForWindow = false }
    fixture.setup.replay()
    panel.launch(atLogin: true)
    XCTAssertNotNil(fixture.chat.queuedMessageSender, "The view has started, before anyone can press a shortcut")
    XCTAssertFalse(panel.isVisible)
    XCTAssertNil(panel.hiddenAt, "Nobody hid it")
    let window = try XCTUnwrap(view.window)
    XCTAssertEqual(window.frame.midX, screen.midX, accuracy: 1, "A small panel that opens into the window goes to the middle of the screen")
    XCTAssertEqual(window.frame.midY, screen.midY, accuracy: 1)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertFalse(window.isVisible)
    XCTAssertTrue(fixture.setup.isPresented)
    window.contentView = nil
  }

  /// The tour's selection stop opens a window of its own.
  func testAnInterruptedTourWaitsForTheWindow() {
    let defaults = scratchDefaults()
    let before = GuidedTour(defaults: defaults, persists: true)
    before.begin()
    let after = GuidedTour(defaults: defaults, persists: true)
    after.waitsForWindow = true
    after.resumeIfInterrupted()
    XCTAssertNil(after.stop, "Enigma opened at login, with nothing on screen")
    XCTAssertTrue(after.isWaiting)
    after.windowOpened()
    XCTAssertEqual(after.stop, before.stop)
    XCTAssertFalse(after.isWaiting)
    after.end()
    after.windowOpened()
    XCTAssertNil(after.stop, "Once")
  }

  // MARK: Where it is

  func testSettingsAndSetupHaveTheSwitch() async throws {
    for words in ["login", "startup", "start at login", "launch"] {
      XCTAssertEqual(SettingsEntry.matches(words).first?.title, "Open at login", words)
    }
    let macOS = FakeLoginItems()
    let item = macOS.item()
    for page in try await startupPages(test: self, loginItem: item, preferences: StartPreferences(defaults: scratchDefaults())) {
      macOS.status = .notRegistered
      item.refresh()
      try await page.view.pressSwitch("Open at login")
      XCTAssertTrue(item.isOn, page.name)
    }
    XCTAssertEqual(macOS.requests, ["register", "register"])
  }

  /// Setup's last step, and the row in each of its states.
  func testSaveStartupScreenshots() async throws {
    let folder = try EnigmaSnapshot.directory()
    let refused = FakeLoginItems()
    refused.refusal = "Operation not permitted."
    let states = [("off", FakeLoginItems().item()), ("on", FakeLoginItems(.enabled).item()), ("approval", FakeLoginItems(.requiresApproval).item()),
                  ("refused", refused.item()), ("elsewhere", FakeLoginItems().item(isInApplications: false))]
    states[3].1.turn(on: true)
    for (name, item) in states {
      for page in try await startupPages(test: self, loginItem: item, preferences: StartPreferences(defaults: scratchDefaults())) {
        try await Task.sleep(for: .milliseconds(200))
        try EnigmaSnapshot.write(page.view.view, to: folder, name: "startup-\(page.name.lowercased())-\(name)")
      }
    }
  }

  func testTheRowOffersThePaneWhileMacOSWantsApproval() async throws {
    let macOS = FakeLoginItems(.requiresApproval)
    let item = macOS.item()
    let pages = try await startupPages(test: self, loginItem: item, preferences: StartPreferences(defaults: scratchDefaults()))
    for page in pages { try await page.view.press("Open Login Items…") }
    XCTAssertEqual(macOS.requests, ["open Login Items", "open Login Items"])
  }
}

/// macOS's list of login items, for one app.
@MainActor
final class FakeLoginItems {
  var status: SMAppService.Status
  /// Why a change is refused.
  var refusal: String?
  private(set) var requests: [String] = []
  private(set) var reopens: [Bool] = []

  init(_ status: SMAppService.Status = .notRegistered) { self.status = status }

  func item(isInApplications: Bool = true) -> LoginItem {
    LoginItem(service: .init(status: { self.status },
                             register: { try self.change("register", to: .enabled) },
                             unregister: { try self.change("unregister", to: .notRegistered) },
                             openSettings: { self.requests.append("open Login Items") },
                             setReopens: { self.reopens.append($0) }),
              isInApplications: isInApplications)
  }

  private func change(_ request: String, to new: SMAppService.Status) throws {
    requests.append(request)
    if let refusal { throw NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: refusal]) }
    status = new
  }
}

/// Settings → General and setup's last step, laid out in windows that are never shown.
@MainActor
func startupPages(test: XCTestCase, loginItem: LoginItem, preferences: StartPreferences) async throws -> [(name: String, view: UnshownWindow)] {
  let fixture = try await EnigmaMainWindowTests.Fixture(test: test)
  fixture.setup.replay()
  fixture.setup.step = .walkthrough
  let general = GeneralSettingsPage(appearance: fixture.appearance, startPreferences: preferences, loginItem: loginItem, chat: fixture.chat)
    .environment(\.enigmaSettingsStyle, true)
  let setup = WelcomeSetupView(setup: fixture.setup, character: fixture.character, advisor: fixture.advisor, chat: fixture.chat,
                               cloud: fixture.cloud, startPreferences: preferences, loginItem: loginItem)
  return [
    ("Settings", UnshownWindow(AnyView(general.enigmaTheme(.paper)), size: CGSize(width: 600, height: 900), fixture: fixture, test: test)),
    ("setup", UnshownWindow(AnyView(setup.enigmaTheme(.paper)), size: CGSize(width: 1280, height: 860), fixture: fixture, test: test)),
  ]
}
