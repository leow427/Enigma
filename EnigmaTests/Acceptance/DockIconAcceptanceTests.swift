import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// F45: a Dock icon for people who want one. These use a stand-in for the Dock: the test host never gets an icon.
@MainActor
final class DockIconAcceptanceTests: XCTestCase {
  func testItIsOffUntilSwitchedOnAndRemembered() {
    let defaults = scratchDefaults()
    let preferences = StartPreferences(defaults: defaults)
    XCTAssertFalse(preferences.showsInDock)
    preferences.showsInDock = true
    XCTAssertTrue(StartPreferences(defaults: defaults).showsInDock)
    preferences.showsInDock = false
    XCTAssertFalse(StartPreferences(defaults: defaults).showsInDock)
  }

  /// At launch and at once after each change, with no relaunch.
  func testEachValueAsksForTheRightPolicy() {
    let defaults = scratchDefaults()
    let preferences = StartPreferences(defaults: defaults)
    var policies: [NSApplication.ActivationPolicy] = []
    let dock = DockIcon { policies.append($0) }
    dock.follow(preferences)
    XCTAssertEqual(policies, [.accessory], "Launch")
    preferences.showsInDock = true
    XCTAssertEqual(policies, [.accessory, .regular])
    preferences.showsInDock = true
    preferences.showsInDock = false
    XCTAssertEqual(policies, [.accessory, .regular, .accessory])

    preferences.showsInDock = true
    var nextLaunch: [NSApplication.ActivationPolicy] = []
    let next = DockIcon { nextLaunch.append($0) }
    next.follow(StartPreferences(defaults: defaults))
    XCTAssertEqual(nextLaunch, [.regular])
  }

  func testTheDockMenuHasNewChatAndSettings() throws {
    let panel = SpotlightPanelController(contentView: NSView(), reduceMotion: { true })
    let menuBar = MenuBarController(panelController: panel, updater: AppUpdater(backend: FakeUpdaterBackend()))
    let menu = menuBar.makeDockMenu()
    XCTAssertEqual(menu.items.map(\.title), ["New Chat", "Settings"])
    let opened = expectation(forNotification: .settingsRequested, object: nil)
    menu.performActionForItem(at: 1)
    wait(for: [opened], timeout: 1)
  }

  /// With a Dock icon people see the menus, so each has something in it that works.
  func testTheMenusHaveNoDeadItems() throws {
    let main = try XCTUnwrap(NSApp.mainMenu)
    XCTAssertFalse(main.items.contains { $0.submenu?.items.contains { $0.action == #selector(NSApplication.showHelp(_:)) } == true })
    for item in main.items where !item.isHidden {
      XCTAssertFalse(item.submenu?.items.filter { !$0.isHidden }.isEmpty ?? true, "\(item.title) is empty")
    }
    for (title, name) in [("About Enigma", Notification.Name.settingsRequested), ("Show or Hide Sidebar", .sidebarToggleRequested),
                          ("Report a Bug…", .bugReportRequested)] {
      let menu = try XCTUnwrap(main.items.compactMap(\.submenu).first { $0.indexOfItem(withTitle: title) >= 0 }, title)
      let asked = expectation(forNotification: name, object: nil) {
        name != .settingsRequested || SettingsView.SettingsDestination.requested($0.object) == .about
      }
      menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
      wait(for: [asked], timeout: 1)
    }
  }

  func testSettingsAndSetupHaveTheSwitch() async throws {
    for words in ["dock", "dock icon", "command tab"] {
      XCTAssertEqual(SettingsEntry.matches(words).first?.title, "Show in the Dock", words)
    }
    let preferences = StartPreferences(defaults: scratchDefaults())
    for page in try await startupPages(test: self, loginItem: FakeLoginItems().item(), preferences: preferences) {
      preferences.showsInDock = false
      try await page.view.pressSwitch("Show in the Dock")
      XCTAssertTrue(preferences.showsInDock, page.name)
    }
  }

  /// What the app says about itself stays true with the switch on.
  func testNothingSaysEnigmaIsNeverInTheDock() throws {
    for (file, text) in try EnigmaIconTests.appSources() {
      XCTAssertFalse(text.contains("never in the Dock"), file)
    }
  }
}
