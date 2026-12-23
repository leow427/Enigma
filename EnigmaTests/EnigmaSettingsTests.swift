import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// Settings: the appearance setting, the window that follows it, every
/// destination's rendering, deep links, the shared logic behind the pages, and
/// their failure paths.
final class EnigmaSettingsTests: XCTestCase {
  private let gib = LocalHardwareProfile.gib
  /// Tall enough to show a whole page without scrolling.
  private static let tall = CGSize(width: 820, height: 3000)

  // MARK: Mac capabilities

  @MainActor
  func testSettingsCardsGroupRowsBetweenHeadingsAndClosingLines() {
    // A heading (end), two rows, a closing line, a stray line, then one row closed by the next heading.
    let cards = SettingsCardsBackground.cards([(.end, 0), (.row, 50), (.row, 10), (.end, 90),
                                               (.end, 91), (.row, 120), (.end, 160)])
    XCTAssertEqual(cards, [.init(top: 10, bottom: 90, dividers: [50]), .init(top: 120, bottom: 160, dividers: [])])
  }

  @MainActor
  func testHardwareDetailsNameCPUsAndMetal() {
    var hardware = LocalHardwareProfile(physicalMemory: 16 * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 10, performanceCPUCount: 4,
      availableDiskBytes: 200 * gib, metalRecommendedWorkingSet: 12 * gib, metalMaximumBufferLength: 8 * gib,
      lowPowerMode: false)
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware),
                   "10 CPUs · Metal · \((12 * gib).formatted(.byteCount(style: .memory))) Metal working set · memory bandwidth not measured")
    XCTAssertEqual(LocalModelSettingsLogic.hardwareSummary(hardware),
                   "Fixture chip · \(hardware.inferenceMemoryBudget.formatted(.byteCount(style: .memory))) for models · \((200 * gib).formatted(.byteCount(style: .file))) free")
    hardware.measuredBandwidth = 267.4
    hardware.metalRecommendedWorkingSet = nil
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware), "10 CPUs · Metal · 267 GB/s memory bandwidth")
    hardware.hasMetal = false
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware), "10 CPUs · CPU inference · 267 GB/s memory bandwidth")
  }

  // MARK: Appearance setting

  @MainActor
  func testAppearanceFollowsTheMacUntilChosenAndIsSaved() throws {
    let defaults = try makeDefaults()
    let preference = EnigmaAppearancePreference(defaults: defaults)
    XCTAssertEqual(preference.appearance, .system)
    preference.appearance = .ink
    XCTAssertEqual(defaults.string(forKey: EnigmaAppearancePreference.appearanceKey), "ink")
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).appearance, .ink, "A new launch reads it back")
    defaults.set("sepia", forKey: EnigmaAppearancePreference.appearanceKey)
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).appearance, .system, "Unknown values fall back")
    defaults.set("paper", forKey: EnigmaAppearancePreference.appearanceKey)
    XCTAssertEqual(EnigmaAppearancePreference(defaults: defaults).appearance, .paper, "An earlier choice is kept")
  }

  @MainActor
  func testAppearanceMapsToColorSchemeWindowAppearanceAndBackground() throws {
    XCTAssertNil(EnigmaAppearance.system.colorScheme)
    XCTAssertEqual(EnigmaAppearance.paper.colorScheme, .light)
    XCTAssertEqual(EnigmaAppearance.ink.colorScheme, .dark)
    XCTAssertNil(EnigmaAppearance.system.windowAppearanceName)
    XCTAssertEqual(EnigmaAppearance.paper.windowAppearanceName, .aqua)
    XCTAssertEqual(EnigmaAppearance.ink.windowAppearanceName, .darkAqua)
    XCTAssertNil(EnigmaAppearance.system.windowAppearance)
    XCTAssertEqual(EnigmaAppearance.ink.windowAppearance?.name, .darkAqua)
    XCTAssertTrue(matches(EnigmaAppearance.windowBackground, under: .aqua, EnigmaPalette.paper.background))
    XCTAssertTrue(matches(EnigmaAppearance.windowBackground, under: .darkAqua, EnigmaPalette.ink.background))
  }

  @MainActor
  func testWindowChromeFollowsTheAppearance() {
    for appearance in EnigmaAppearance.allCases {
      let chrome = SettingsWindowChrome.chrome(appearance: appearance)
      XCTAssertEqual(chrome.appearanceName, appearance.windowAppearanceName)
      XCTAssertTrue(chrome.backgroundColor === EnigmaAppearance.windowBackground)
    }
  }

  @MainActor
  func testSettingsWindowFollowsTheAppearanceLive() async throws {
    let defaults = try makeDefaults()
    let appearance = EnigmaAppearancePreference(defaults: defaults)
    let controller = SettingsWindowController(contentView: NSView(), appearance: appearance)
    let window = try XCTUnwrap(controller.window)
    defer { window.close() }
    XCTAssertNil(window.appearance, "Follows the Mac by default")
    XCTAssertTrue(window.backgroundColor === EnigmaAppearance.windowBackground)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    XCTAssertEqual(window.titleVisibility, .hidden)
    XCTAssertTrue(window.titlebarAppearsTransparent)
    XCTAssertEqual(window.sharingType, .none)
    XCTAssertEqual(window.contentLayoutRect.size, SettingsWindowController.contentSize,
                   "The area below the title bar is 820 × 680")
    let frame = window.frame

    appearance.appearance = .paper
    await mainQueueTurn()
    XCTAssertEqual(window.appearance?.name, .aqua)
    XCTAssertTrue(matches(window.backgroundColor, under: .aqua, EnigmaPalette.paper.background))
    appearance.appearance = .ink
    await mainQueueTurn()
    XCTAssertEqual(window.appearance?.name, .darkAqua)
    XCTAssertTrue(matches(window.backgroundColor, under: .darkAqua, EnigmaPalette.ink.background))
    appearance.appearance = .system
    await mainQueueTurn()
    XCTAssertNil(window.appearance)
    XCTAssertEqual(window.frame, frame, "The window keeps its size and place")
    XCTAssertEqual(window.contentLayoutRect.size, SettingsWindowController.contentSize)
  }

  @MainActor
  func testSettingsWindowStartsInTheSavedAppearance() throws {
    let defaults = try makeDefaults()
    let appearance = EnigmaAppearancePreference(defaults: defaults)
    appearance.appearance = .ink
    let controller = SettingsWindowController(contentView: NSView(), appearance: appearance)
    let window = try XCTUnwrap(controller.window)
    defer { window.close() }
    XCTAssertEqual(window.appearance?.name, .darkAqua)
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    XCTAssertEqual(window.contentLayoutRect.size, SettingsWindowController.contentSize)
  }

  /// With SwiftUI content, the window keeps its size through appearance
  /// changes, the navigation's background runs under the title bar, and
  /// SwiftUI's own color-scheme preference doesn't override the window's
  /// appearance.
  @MainActor
  func testHostedSettingsWindowKeepsItsSizeAndAppearanceAcrossAppearanceChanges() async throws {
    let fixture = try await Fixture(test: self)
    let appearance = EnigmaAppearancePreference(defaults: fixture.defaults)
    let content = SettingsWindowContent(appearance: appearance, settings: { fixture.settings(appearance: appearance) })
    let host = SettingsWindowController.hostingView(content.transaction { $0.disablesAnimations = true })
    let controller = SettingsWindowController(contentView: host, appearance: appearance)
    let window = try XCTUnwrap(controller.window)
    window.colorSpace = .sRGB
    // On screen, as Settings always is, so SwiftUI keeps drawing it.
    window.orderFrontRegardless()
    defer { window.close() }
    func settle() async throws {
      for _ in 0..<10 {
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
    }
    try await settle()
    let frame = window.frame
    XCTAssertEqual(window.contentLayoutRect.size, SettingsWindowController.contentSize, "At launch")

    for choice in [EnigmaAppearance.paper, .ink, .system] {
      appearance.appearance = choice
      try await settle()
      XCTAssertEqual(window.frame, frame, "\(choice): the window keeps its size and place")
      XCTAssertEqual(window.contentLayoutRect.size, SettingsWindowController.contentSize, "\(choice)")
      XCTAssertEqual(window.appearance?.name, choice.windowAppearanceName, "\(choice)")
      let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      let palette = choice.palette(for: isDark ? .dark : .light)
      // Under the title bar, the navigation's color, not the window's.
      try await waitForUI("the navigation under the title bar in \(choice)", in: host) {
        guard let image = try? EnigmaSnapshot.capture(host),
              let color = try? EnigmaSnapshot.pixel(image, at: CGPoint(x: 100, y: 12)) else { return false }
        return EnigmaSnapshot.matches(color, palette.sidebar)
      }
    }
  }

  @MainActor
  func testAppearanceSwitchesTheWelcomeLive() async throws {
    let fixture = try await Fixture(test: self)
    let appearance = EnigmaAppearancePreference(defaults: fixture.defaults)
    appearance.appearance = .paper
    let setup = WelcomeSetup(defaults: fixture.defaults)
    let size = CGSize(width: 900, height: 620)
    let view = NSHostingView(rootView: AppShellView(cloudSettings: fixture.cloud, localChat: fixture.chat, modelAdvisor: fixture.advisor,
      searchSettings: fixture.search, startPreferences: fixture.start, welcomeSetup: setup,
      appearance: appearance).transaction { $0.disablesAnimations = true })
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.colorSpace = .sRGB
    window.contentView = view
    defer { window.contentView = nil }
    setup.replay()
    func canvas() throws -> EnigmaColor {
      try EnigmaSnapshot.pixel(try EnigmaSnapshot.capture(view), at: CGPoint(x: 14, y: size.height / 2))
    }
    try await waitForUI("the welcome in Paper", in: view) {
      (try? canvas()).map { EnigmaSnapshot.matches($0, EnigmaPalette.paper.background) } ?? false
    }
    appearance.appearance = .ink
    try await waitForUI("the welcome in Ink", in: view) {
      (try? canvas()).map { EnigmaSnapshot.matches($0, EnigmaPalette.ink.background) } ?? false
    }
    XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua,
                   "The window follows Ink")
  }

  // MARK: Rendering

  @MainActor
  func testEveryDestinationRendersAtWindowSizeInPaperAndInk() async throws {
    let fixture = try await Fixture(test: self)
    let size = SettingsView.windowSize
    for destination in SettingsView.SettingsDestination.allCases {
      try EnigmaSnapshot.save("settings-\(destination)", size: size) { fixture.settings(destination) }
      for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
        let label = "\(destination) in \(appearance)"
        let image = try EnigmaSnapshot.render(fixture.settings(destination).enigmaTheme(appearance), size: size)
        try assertPixel(image, at: CGPoint(x: 20, y: size.height - 20), is: palette.sidebar, label)
        try assertPixel(image, at: CGPoint(x: SettingsView.navigationWidth + 12, y: size.height / 2),
                        is: palette.background, label)
      }
    }
  }

  /// Nothing on any page is wider than its column: the page's side margins
  /// stay the bare canvas all the way down.
  @MainActor
  func testNoPageSpillsIntoItsMargins() async throws {
    let fixture = try await Fixture(test: self)
    let size = CGSize(width: SettingsView.windowSize.width, height: 3400)
    for destination in SettingsView.SettingsDestination.allCases {
      let image = try EnigmaSnapshot.render(fixture.settings(destination, size: size).enigmaTheme(.paper),
                                            size: size, scale: 1)
      // Cards reach 14 pt into the 30 pt margins.
      let left = SettingsView.navigationWidth + 10
      let right = size.width - 10
      for y in stride(from: 4.0, to: size.height - 4, by: 6) {
        for x in [left, right] {
          let color = try EnigmaSnapshot.pixel(image, at: CGPoint(x: x, y: y))
          XCTAssertTrue(EnigmaSnapshot.matches(color, EnigmaPalette.paper.background),
                        "\(destination) draws into its margin at \(x), \(y): \(color)")
          if !EnigmaSnapshot.matches(color, EnigmaPalette.paper.background) { return }
        }
      }
    }
  }

  // MARK: Deep links

  @MainActor
  func testDeepLinksSelectTheRequestedDestination() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    try await waitForUI("General", in: host.view) { host.shows("Settings page General") }
    for destination in [SettingsView.SettingsDestination.cloud, .local, .selection, .general] {
      NotificationCenter.default.post(name: .settingsDestinationRequested, object: destination)
      // The page before it fades out, then only the requested page is left.
      try await waitForUI("only the \(destination) page", in: host.view) {
        SettingsView.SettingsDestination.allCases.allSatisfy {
          host.shows("Settings page \($0.title)") == ($0 == destination)
        }
      }
    }
    NotificationCenter.default.post(name: .settingsDestinationRequested, object: "not a destination")
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(host.shows("Settings page General"), "Other objects are ignored")
    NotificationCenter.default.post(name: .settingsDestinationRequested, object: "discover")
    try await waitForUI("Local models for the removed Discover page", in: host.view) {
      SettingsView.SettingsDestination.allCases.allSatisfy {
        host.shows("Settings page \($0.title)") == ($0 == .local)
      }
    }
  }

  func testSettingsDetailsUseTheUIFont() {
    XCTAssertEqual(EnigmaTypography.detail(11.5, settings: true), EnigmaTypography.ui(11.5))
    XCTAssertEqual(EnigmaTypography.detail(11.5, settings: false), EnigmaTypography.mono(11.5))
  }

  /// Each plan is one row; its longer explanation is behind the row's ⓘ.
  @MainActor
  func testCloudSignInIsOneRowPerPlan() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("both plans", in: host.view) { host.shows("ChatGPT") && host.shows("Claude") }
    XCTAssertTrue(host.shows("About ChatGPT"))
    XCTAssertTrue(host.shows("About Claude"))
    XCTAssertEqual(ChatGPTConnectionControls.info.contains("Codex allowance"), true)
    XCTAssertEqual(ClaudeCodeConnectionControls.info.contains("claude auth logout"), true)
  }

  /// The model menu's Advanced settings… lands on Cloud with Advanced open; Cloud alone keeps it closed.
  @MainActor
  func testAdvancedSettingsOpensCloudWithAdvancedOpen() async throws {
    typealias Request = SettingsView.SettingsRequest
    XCTAssertEqual(SettingsView.SettingsDestination.requested(Request(destination: .cloud, opensAdvanced: true)), .cloud)
    XCTAssertTrue(SettingsView.SettingsDestination.opensAdvanced(Request(destination: .cloud, opensAdvanced: true)))
    XCTAssertFalse(SettingsView.SettingsDestination.opensAdvanced(SettingsView.SettingsDestination.cloud))
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    NotificationCenter.default.post(name: .settingsDestinationRequested, object: SettingsView.SettingsDestination.cloud)
    try await waitForUI("Cloud", in: host.view) { host.shows("Advanced") }
    XCTAssertFalse(host.shows("Save OpenAI API key"))
    NotificationCenter.default.post(name: .settingsDestinationRequested,
                                    object: Request(destination: .cloud, opensAdvanced: true))
    try await waitForUI("Cloud with Advanced open", in: host.view) { host.shows("Save OpenAI API key") }
  }

  /// Search goes word by word, so plurals, hyphens and the words people use
  /// find their page; Return prefers the page a word names.
  func testSettingsSearchFindsWhatPeopleType() {
    typealias Destination = SettingsView.SettingsDestination
    let expected: [String: Destination] = [
      "api keys": .cloud, "keys": .cloud, "keychain": .cloud, "model id": .cloud, "preferred model": .cloud,
      "thinking capacity": .cloud, "sign in": .cloud, "brave search": .search, "double tap": .shortcuts,
      "hotkeys": .shortcuts, "theme": .general, "accessibility": .permissions, "local models": .local,
      "cloud and search": .cloud, "gpt": .cloud, "context size": .local,
    ]
    for (query, page) in expected {
      XCTAssertTrue(page.matches(query), "\(query) should find \(page)")
      XCTAssertEqual(Destination.firstMatch(query), page, query)
    }
  }

  func testSettingsSearchFindsWordsFromDetailsAndAdvanced() {
    typealias Destination = SettingsView.SettingsDestination
    XCTAssertEqual(Destination.allCases.filter { $0.matches("brave") }, [.search])
    XCTAssertTrue(Destination.allCases.filter { $0.matches("api key") }.contains(.cloud))
    XCTAssertTrue(Destination.allCases.filter { $0.matches("zzz") }.isEmpty)
    XCTAssertEqual(Destination.firstMatch("messages"), .messages)
    XCTAssertEqual(Destination.firstMatch("  Accessibility "), .permissions)
    XCTAssertNil(Destination.firstMatch("zzz"))
  }

  @MainActor
  func testSettingsSearchFindsRowsByTheirTitles() {
    typealias Destination = SettingsView.SettingsDestination
    XCTAssertEqual(Destination.general.matchingRows("sideb").map(\.title), ["Show sidebar"])
    XCTAssertEqual(Destination.search.matchingRows("blocked").map(\.inAdvanced), [true])
    XCTAssertEqual(Destination.cloud.matchingRows("api").count, 3)
    XCTAssertTrue(Destination.shortcuts.matchingRows("e").count <= 3, "Three at most")
    XCTAssertTrue(Destination.general.matchingRows("  ").isEmpty)
    XCTAssertTrue(Destination.allCases.allSatisfy { $0.matchingRows("zzz").isEmpty })
  }

  /// Every row the search offers is on its page under that title, or choosing it would land nowhere.
  @MainActor
  func testEveryRowTheSearchOffersIsOnItsPage() async throws {
    let fixture = try await Fixture(test: self)
    for page in SettingsView.SettingsDestination.allCases where !page.rows.isEmpty {
      let host = Host(fixture.settings(page, size: Self.tall, opensAdvanced: true).enigmaTheme(.paper), size: Self.tall, test: self)
      for row in page.rows {
        try await waitForUI("\(row.title) on \(page.title)", in: host.view) { host.shows(row.title) }
      }
    }
  }

  @MainActor
  func testChoosingAFoundRowOpensItsPageAndAdvancedAndLightsIt() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await search("blocked", in: host)
    try await waitForUI("the row under its page", in: host.view) { host.shows("Found Blocked sites") }
    try await clickTestControl("Found Blocked sites", in: host.view)
    try await waitForUI("the row, inside Advanced", in: host.view) {
      host.shows("Settings page Search and maps") && host.shows("Blocked sites") && host.shows("Landed on Blocked sites")
    }
    try await waitForUI("its light gone", in: host.view) { !host.shows("Landed on Blocked sites") }
    // Closed by hand, Advanced opens again for the next row found in it.
    try await clickTestControl("Advanced", in: host.view)
    try await waitForUI("Advanced closed", in: host.view) { !host.shows("Blocked sites") }
    try await clickTestControl("Found Blocked sites", in: host.view)
    try await waitForUI("the row again", in: host.view) { host.shows("Landed on Blocked sites") }
  }

  /// A check of the account that gets no answer leaves "connected", so it leaves the way out too.
  @MainActor
  func testChatGPTCanBeSignedOutOfWithoutAnAnswerAboutTheAccount() async throws {
    let credentials = ScreenTestCredentialStore()
    let preferences = CloudPreferencesStore(defaults: try makeDefaults())
    preferences.setIsSignedIn(true, to: .chatGPT)
    let cloud = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "SignOut-\(UUID())")),
      preferences: preferences, codexAvailable: { false },
      codexShellLookup: LoginShellToolLookup(shell: "/bin/sh") { _, _, _ in nil })
    let host = Host(ChatGPTConnectionControls(settings: cloud).frame(width: 520).enigmaTheme(.paper), test: self)
    guard case .failed = await cloud.refreshChatGPTAccount() else { return XCTFail("The check got an answer") }
    XCTAssertNil(cloud.chatGPTAccount)
    try await waitForUI("Sign out", in: host.view) { host.shows("Sign out of ChatGPT") }
  }

  /// A letter can find more rows than the window has room for: the field stays, and the list scrolls.
  @MainActor
  func testALongListOfFoundRowsLeavesTheSearchFieldInPlace() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), size: SettingsView.windowSize, test: self)
    let field = try XCTUnwrap(host.frame(of: "Search Settings"))
    try await search("a", in: host)
    try await waitForUI("rows found", in: host.view) { host.shows("Found Appearance") }
    XCTAssertEqual(host.frame(of: "Search Settings"), field)
  }

  @MainActor
  func testTheSettingsWindowOpensAtTheHeightItWasLeftAt() {
    XCTAssertEqual(SettingsWindowController.height(saved: 0, smallest: 700, screen: 1000), 700)
    XCTAssertEqual(SettingsWindowController.height(saved: 900, smallest: 700, screen: 1000), 900)
    XCTAssertEqual(SettingsWindowController.height(saved: 1400, smallest: 700, screen: 1000), 1000, "Never taller than the screen")
  }

  /// Messages elsewhere in the app name the pages as they are now.
  @MainActor
  func testAppMessagesUseTheNewPageNames() {
    let messages = [KeyboardShortcutsHelp.searchNote, ScreenSettings.modelPickerNote,
                    WebSearchError.missingAPIKey.localizedDescription, WebSearchError.invalidAPIKey.localizedDescription,
                    CloudProviderError.missingAPIKey(.openAI).localizedDescription]
    for message in messages {
      XCTAssertFalse(message.contains("Cloud and search") || message.contains("Local models"), message)
    }
  }

  func testOldDestinationNamesStillOpenTheirPages() {
    typealias Destination = SettingsView.SettingsDestination
    XCTAssertEqual(Destination.requested("general"), .general)
    XCTAssertEqual(Destination.requested("local"), .local)
    XCTAssertEqual(Destination.requested("cloud"), .cloud)
    XCTAssertEqual(Destination.requested("selection"), .selection)
    XCTAssertEqual(Destination.requested("discover"), .local)
    XCTAssertEqual(Destination.allCases.map(\.rawValue),
      ["general", "shortcuts", "local", "cloud", "search", "selection", "screen", "files", "messages", "permissions", "approvals", "about"])
  }


  @MainActor
  func testNavigationClickSelectsAPage() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    try await waitForUI("the navigation", in: host.view) { host.shows("Settings section Selection") }
    try host.press("Settings section Selection")
    try await waitForUI("the Selection page", in: host.view) { host.shows("Settings page Selection") }
  }

  // MARK: Settings take effect

  @MainActor
  func testAppearanceStartModeAndSwitchesChangeTheirSettings() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    try await waitForUI("the appearance control", in: host.view) { host.shows("Appearance: Dark") }
    try host.press("Appearance: Dark")
    try await waitForUI("Ink saved", in: host.view) { fixture.appearance.appearance == .ink }
    XCTAssertEqual(fixture.defaults.string(forKey: EnigmaAppearancePreference.appearanceKey), "ink")

    XCTAssertFalse(fixture.start.showsSidebar)
    try host.press("Show sidebar switch")
    try await waitForUI("the sidebar switch", in: host.view) { fixture.start.showsSidebar }

    XCTAssertEqual(fixture.start.summonOpens, .panel, "A new question opens in the panel unless this says otherwise")
    try host.press("Open Enigma as: Window")
    try await waitForUI("the window chosen", in: host.view) { fixture.start.summonOpens == .window }
    XCTAssertEqual(StartPreferences(defaults: fixture.defaults).summonOpens, .window)

    try host.press("Prefer Start Mode")
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") }
    try host.press("Menu item Cloud")
    try await waitForUI("Cloud chosen", in: host.view) { fixture.start.mode == .cloud }
    try await waitForUI("the menu to close", in: host.view) { !host.shows("Menu item Cloud") }
  }

  @MainActor
  func testRecognizeCommandsSwitchIsOffByDefaultAndSavesOn() async throws {
    let fixture = try await Fixture(test: self)
    let defaults = try emptyAppDefaults()
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper),
                    size: Self.tall, test: self)
    try await waitForUI("the recognize switch", in: host.view) {
      host.shows("Recognize commands from your wording switch")
    }
    XCTAssertNil(defaults.object(forKey: ComposerIntent.inferCommandsKey), "Off by default, with nothing saved")
    XCTAssertFalse(ComposerIntent.infersCommandsByDefault)
    try host.press("Recognize commands from your wording switch")
    try await waitForUI("recognition on", in: host.view) {
      defaults.object(forKey: ComposerIntent.inferCommandsKey) as? Bool == true
    }
    try host.press("Recognize commands from your wording switch")
    try await waitForUI("recognition off", in: host.view) {
      defaults.object(forKey: ComposerIntent.inferCommandsKey) as? Bool == false
    }
  }

  @MainActor
  func testUpdateSwitchesAndCheckNowReachTheUpdater() async throws {
    let fixture = try await Fixture(test: self)
    let backend = fixture.updaterBackend
    let host = Host(fixture.settings(.about, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the update switches", in: host.view) { host.shows("Check for updates automatically switch") }
    try host.press("Check for updates automatically switch")
    try await waitForUI("automatic checks off", in: host.view) { !backend.automaticallyChecksForUpdates }
    try await waitForUI("the download switch disabled", in: host.view) {
      host.isEnabled("Download and install updates automatically switch") == false
    }
    try host.press("Download and install updates automatically switch")
    XCTAssertTrue(backend.automaticallyDownloadsUpdates, "The download switch is disabled while checks are off.")

    try host.press("Check for updates automatically switch")
    try await waitForUI("automatic checks on", in: host.view) { backend.automaticallyChecksForUpdates }
    fixture.updater.backendCanCheckChanged(true)
    try await waitForUI("Check Now enabled", in: host.view) { host.isEnabled("Check for Updates Now") == true }
    try host.press("Check for Updates Now")
    try await waitForUI("a check", in: host.view) { backend.checkCount == 1 }
  }

  @MainActor
  func testSelectionSwitchTurnsOnAutomaticReplace() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.selection).enigmaTheme(.paper), test: self)
    try await waitForUI("the switch", in: host.view) { host.shows("Automatically replace selected text") }
    XCTAssertFalse(host.shows("Screen Recording"), "Selection lists Accessibility only")
    try host.press("Automatically replace selected text switch")
    try await waitForUI("automatic replace", in: host.view) { fixture.selection.automaticallyReplace }
  }

  @MainActor
  func testSelectionPageKeepsSelectionChatsPrivateWhenSwitchedOn() async throws {
    let fixture = try await Fixture(test: self)
    XCTAssertFalse(fixture.selection.keepsChatsPrivate, "Off by default")
    let host = Host(fixture.settings(.selection).enigmaTheme(.paper), test: self)
    try await waitForUI("the private chats row", in: host.view) {
      host.shows(SelectionEditingSettings.privateChatsTitle)
        && host.shows("\(SelectionEditingSettings.privateChatsTitle) switch")
    }
    try host.press("\(SelectionEditingSettings.privateChatsTitle) switch")
    try await waitForUI("private chats on", in: host.view) { fixture.selection.keepsChatsPrivate }
    XCTAssertTrue(fixture.defaults.bool(forKey: SelectionEditingSettings.privateChatsKey))
    try host.press("\(SelectionEditingSettings.privateChatsTitle) switch")
    try await waitForUI("private chats off", in: host.view) { !fixture.selection.keepsChatsPrivate }
    XCTAssertFalse(fixture.defaults.bool(forKey: SelectionEditingSettings.privateChatsKey))
    // General doesn't hold it.
    let general = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    try await waitForUI("General", in: general.view) { general.shows("Appearance: Dark") }
    XCTAssertFalse(general.shows(SelectionEditingSettings.privateChatsTitle))
  }

  @MainActor
  func testAPIKeySavesToTheKeychainAndRemoves() async throws {
    let credentials = ScreenTestCredentialStore()
    let fixture = try await Fixture(test: self, cloudCredentials: credentials)
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    // Field 0 is the Free models row's Gemini key; the OpenAI key field comes next.
    try await type("  sk-test-key ", intoFieldAt: 1, of: host)
    try host.press("Save OpenAI API key")
    try await waitForUI("the key in the Keychain", in: host.view) {
      (try? credentials.apiKey(for: .openAI)) == "sk-test-key"
    }
    try await waitForUI("the stored status", in: host.view) { host.shows("API key stored in Keychain") }
    try host.press("Remove OpenAI API key")
    try await waitForUI("the question", in: host.view) { host.shows("Keep OpenAI API key") }
    try host.press("Keep OpenAI API key")
    try await waitForUI("the button again", in: host.view) { host.shows("Remove OpenAI API key") }
    XCTAssertTrue(fixture.cloud.hasAPIKey(for: .openAI))
    try host.press("Remove OpenAI API key")
    try await waitForUI("the question again", in: host.view) { host.shows("Remove OpenAI API key for good") }
    try host.press("Remove OpenAI API key for good")
    try await waitForUI("the key removed", in: host.view) { (try? credentials.apiKey(for: .openAI)) == nil }
    XCTAssertFalse(fixture.cloud.hasAPIKey(for: .openAI))
  }

  // MARK: Menus

  @MainActor
  func testMenuKeysPickAndCloseAndFocusReturnsToTheTrigger() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    let trigger = "Prefer Start Mode"
    func open() async throws {
      try await waitForUI("the trigger", in: host.view) { host.shows(trigger) }
      try host.press(trigger)
      try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Local") }
      try await waitForOpenMenuToTakeFocus(in: host.view)
    }
    func assertClosedWithFocusOnTrigger(_ how: String) async throws {
      try await waitForUI("the menu to close after \(how)", in: host.view) { !host.shows("Menu item Local") }
      try await waitForUI("focus back on the trigger after \(how)", in: host.view) {
        host.showsFocusRing(around: trigger, palette: .paper)
      }
    }
    XCTAssertEqual(fixture.start.mode, .auto)

    try await open()
    try host.key(125, "\u{F701}")  // ↓ from Auto to Local
    try host.key(36, "\r")
    try await waitForUI("Return to pick Local", in: host.view) { fixture.start.mode == .local }
    try await assertClosedWithFocusOnTrigger("Return")

    try await open()
    try host.key(126, "\u{F700}")  // ↑ from Local to Auto
    try host.key(49, " ")
    try await waitForUI("Space to pick Auto", in: host.view) { fixture.start.mode == .auto }
    try await assertClosedWithFocusOnTrigger("Space")

    try await open()
    try host.key(125, "\u{F701}")
    try host.key(53, "\u{1B}")
    try await assertClosedWithFocusOnTrigger("Escape")
    XCTAssertEqual(fixture.start.mode, .auto, "Escape picks nothing")

    try await open()
    try host.press("Menu item Cloud")
    try await waitForUI("a click to pick Cloud", in: host.view) { fixture.start.mode == .cloud }
    try await assertClosedWithFocusOnTrigger("an item click")

    try await open()
    try host.press("Settings page General")
    try await assertClosedWithFocusOnTrigger("a click outside")
    XCTAssertEqual(fixture.start.mode, .cloud)
  }

  /// An open menu follows its trigger, shows rows that change while it's open,
  /// and closes when its trigger goes away.
  @MainActor
  func testOpenMenuFollowsItsTriggerAndItsRows() async throws {
    let model = MenuHarnessModel()
    let host = Host(MenuHarness(model: model).enigmaTheme(.paper), test: self)
    try await waitForUI("the trigger", in: host.view) { host.shows("Harness") }
    try host.press("Harness")
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item A") }
    XCTAssertFalse(host.shows("Menu item C"))

    model.options.append("C")
    try await waitForUI("the new row", in: host.view) { host.shows("Menu item C") }

    let before = try XCTUnwrap(host.frame(of: "Menu item A")).minY
    model.offset = 120
    try await waitForUI("the menu to move with its trigger", in: host.view) {
      guard let after = host.frame(of: "Menu item A")?.minY else { return false }
      return abs(after - before - 120) < 1
    }

    model.selection = "B"
    try host.press("Menu item C")
    try await waitForUI("C picked from the refreshed rows", in: host.view) { model.selection == "C" }

    try host.press("Harness")
    try await waitForUI("the menu open again", in: host.view) { host.shows("Menu item A") }
    model.showsTrigger = false
    try await waitForUI("the menu to close with its trigger", in: host.view) { !host.shows("Menu item A") }
  }

  @MainActor
  func testPresenterKeepsAnOpenMenuInStepAndHandsFocusBack() {
    let presenter = EnigmaMenuPresenter()
    let id = UUID()
    var focusReturns = 0
    let first = EnigmaMenuSection(items: [EnigmaMenuItem(id: "a", title: "A") {}])
    presenter.present(.init(id: id, label: "Menu", anchor: CGRect(x: 0, y: 0, width: 100, height: 20),
                            minimumWidth: 160, sections: [first], onDismiss: { focusReturns += 1 }))
    presenter.update(UUID(), anchor: CGRect(x: 50, y: 50, width: 100, height: 20))
    XCTAssertEqual(presenter.presentation?.anchor.minX, 0, "Another menu's trigger can't move this one")
    presenter.update(id, anchor: CGRect(x: 50, y: 60, width: 200, height: 20))
    XCTAssertEqual(presenter.presentation?.anchor, CGRect(x: 50, y: 60, width: 200, height: 20))
    XCTAssertEqual(presenter.presentation?.minimumWidth, 200)
    let second = EnigmaMenuSection(items: [EnigmaMenuItem(id: "b", title: "B") {}])
    presenter.update(id, sections: [second])
    XCTAssertEqual(presenter.presentation?.sections.first?.items.map(\.title), ["B"])
    XCTAssertNotEqual(EnigmaMenuSection.signature(of: [first]), EnigmaMenuSection.signature(of: [second]))

    presenter.dismiss(id)
    XCTAssertNil(presenter.presentation)
    XCTAssertEqual(focusReturns, 1)
    presenter.present(.init(id: id, label: "Menu", anchor: .zero, minimumWidth: 160, sections: [first],
                            onDismiss: { focusReturns += 1 }))
    presenter.dismiss(id, restoringFocus: false)
    XCTAssertEqual(focusReturns, 1, "A trigger that went away doesn't take focus")
  }

  // MARK: Local models

  @MainActor
  func testInstallReachesTheEngine() async throws {
    let engine = SettingsRecordingEngine()
    let fixture = try await Fixture(test: self, engine: engine)
    let recommended = try XCTUnwrap(fixture.advisor.recommendations(installedModels: []).recommended)
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    let install = "Install \(recommended.model.displayName)"
    try await waitForUI("the Install button", in: host.view) { host.shows(install) }
    try host.press(install)
    var downloads: [String] = []
    for _ in 0..<200 where downloads.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
      downloads = await engine.downloads
    }
    XCTAssertEqual(downloads, [recommended.id])
  }

  // MARK: F35 CP2: Context size under Advanced

  /// Gemma 4 31B on the fixture's 32 GB Mac: 16K is over the comfortable line, 32K over the budget.
  @MainActor
  private func contextSizeHost(saved: LocalContextWindowPreference? = nil) async throws -> (Fixture, Host) {
    let descriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-31b-iq3_xxs" })
    let model = LocalModel(id: descriptor.id, displayName: descriptor.displayName,
                           fileURL: URL(fileURLWithPath: "/tmp/m.gguf"), catalogDescriptor: descriptor)
    let fixture = try await Fixture(test: self, engine: SettingsRecordingEngine(installed: [model], selected: model))
    await fixture.chat.refreshInstalledModel()
    let defaults = try emptyAppDefaults()
    if let saved { defaults.set(saved.rawValue, forKey: LocalContextWindowPreference.key) }
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper),
                    size: Self.tall, test: self)
    return (fixture, host)
  }

  @MainActor
  func testContextSizeShowsOnlyUnderAdvanced() async throws {
    let (_, host) = try await contextSizeHost()
    try await waitForUI("the page", in: host.view) { host.shows("Check this Mac") }
    XCTAssertFalse(host.shows("Context size: Automatic"))
    try await host.openAdvanced()
    try await waitForUI("the Context size row", in: host.view) { host.shows("Context size: Automatic") }
    for preference in LocalContextWindowPreference.allCases {
      XCTAssertTrue(host.shows("Context size: \(preference.title)"), preference.title)
    }
    XCTAssertEqual(LocalContextSizeRow.title, "Context size")
    XCTAssertEqual(LocalContextSizeRow.detail,
                   "Larger sizes remember more of a long chat but use more memory and answer a little slower.")
    XCTAssertEqual(LocalContextWindowPreference.allCases.map(\.accessibilityLabel),
                   ["Smaller, 4,096 tokens", "Automatic", "Larger, 16,384 tokens", "Max, 32,768 tokens"])
    XCTAssertEqual(LocalContextSizeRow.options(model: nil, hardware: nil).compactMap(\.accessibilityLabel),
                   LocalContextWindowPreference.allCases.map(\.accessibilityLabel))
    // A preset this Mac's memory rules out is disabled.
    XCTAssertEqual(host.isEnabled("Context size: Max (32K)"), false)
    XCTAssertEqual(host.isEnabled("Context size: Larger (16K)"), true)
    XCTAssertEqual(host.isEnabled("Context size: Smaller (4K)"), false, "Too small for a screenshot")
  }

  @MainActor
  func testContextSizeWarnsBeforeAnUncomfortableSize() async throws {
    let (fixture, host) = try await contextSizeHost()
    try await host.openAdvanced()
    try await waitForUI("the Context size row", in: host.view) { host.shows("Context size: Larger (16K)") }
    try host.press("Context size: Larger (16K)")
    try await waitForUI("the warning", in: host.view) { host.shows("Use It") }
    XCTAssertEqual(LocalContextSizeRow.warning, "This size may not fit in this Mac's memory alongside other apps. Use it anyway?")
    XCTAssertTrue(host.shows("Cancel"))
    XCTAssertNil(EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key), "Nothing applies before the answer")
    try host.press("Cancel")
    try await waitForUI("the warning gone", in: host.view) { !host.shows("Use It") }
    XCTAssertNil(EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key))
    try host.press("Context size: Larger (16K)")
    try await waitForUI("the warning again", in: host.view) { host.shows("Use It") }
    try host.press("Use It")
    try await waitForUI("the choice saved", in: host.view) {
      EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key) == "larger"
    }
    XCTAssertFalse(host.shows("Use It"))
    XCTAssertTrue(LocalContextWindowPreference.isAccepted(.larger, modelID: "gemma-4-31b-iq3_xxs",
      in: EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.acceptedKey) ?? ""))
    // A size not measured yet gets the performance check; the row waits for it.
    try await waitForUI("the check finished", in: host.view) { fixture.chat.canChangeModels }
    // A comfortable size applies at once.
    try host.press("Context size: Automatic")
    try await waitForUI("Automatic saved", in: host.view) {
      EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key) == "automatic"
    }
    XCTAssertFalse(host.shows("Use It"))
  }

  /// The preset is global: a model selected after it was chosen is asked before it runs over the line.
  @MainActor
  func testContextSizeAsksAgainForAModelNotYetAnswered() async throws {
    let (_, host) = try await contextSizeHost(saved: .larger)
    try await host.openAdvanced()
    try await waitForUI("the warning", in: host.view) { host.shows("Use It") }
    XCTAssertEqual(LocalContextSizeRow.waitingNote, "Until you choose Use It, this model runs at Automatic.")
    try host.press("Cancel")
    try await waitForUI("back to Automatic", in: host.view) {
      EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key) == "automatic"
    }
    XCTAssertFalse(host.shows("Use It"))
  }

  @MainActor
  func testContextSizeUseItForAModelNotYetAnswered() async throws {
    let (_, host) = try await contextSizeHost(saved: .larger)
    try await host.openAdvanced()
    try await waitForUI("the warning", in: host.view) { host.shows("Use It") }
    try host.press("Use It")
    try await waitForUI("the warning answered", in: host.view) { !host.shows("Use It") }
    XCTAssertEqual(LocalContextWindowPreference.saved(in: EnigmaStorage.defaults), .larger, "The preset is kept")
    XCTAssertTrue(LocalContextWindowPreference.isAccepted(.larger, modelID: "gemma-4-31b-iq3_xxs",
      in: EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.acceptedKey) ?? ""))
  }

  /// A saved preset the selected model rules out says why it runs at Automatic.
  @MainActor
  func testContextSizeExplainsARuledOutPreset() async throws {
    let (_, host) = try await contextSizeHost(saved: .maximum)
    try await host.openAdvanced()
    try await waitForUI("the note", in: host.view) { host.shows("Context size ruled out") }
    XCTAssertEqual(LocalContextSizeRow.ruledOutNote(.maximum),
                   "This model can't use Max (32K) on this Mac, so it runs at Automatic.")
    XCTAssertFalse(host.shows("Use It"))
  }

  @MainActor
  func testContextSizeRendersInPaperAndInk() async throws {
    let (fixture, _) = try await contextSizeHost()
    let size = SettingsView.windowSize
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      let image = try EnigmaSnapshot.render(fixture.settings(.local, size: size, opensAdvanced: true)
        .enigmaTheme(appearance), size: size)
      try assertPixel(image, at: CGPoint(x: SettingsView.navigationWidth + 12, y: size.height / 2),
                      is: palette.background, "\(appearance)")
    }
  }

  @MainActor
  func testLocalModelsPageHasOneSetOfChoices() async throws {
    let fixture = try await Fixture(test: self)
    let recommended = try XCTUnwrap(fixture.advisor.recommendations(installedModels: []).recommended)
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the recommended package", in: host.view) {
      host.shows("Install \(recommended.model.displayName)")
    }
    for shown in ["For this Mac", "All models", "Check this Mac", "This Mac", "Facts \(recommended.model.displayName)"] {
      XCTAssertTrue(host.shows(shown), shown)
    }
    for gone in ["Check performance", "Hardware details", "Detect Mac capabilities", "Refresh recommendations", "Download files", "Lightweight",
                 "Models for other memory sizes", "On this Mac"] {
      XCTAssertFalse(host.shows(gone), gone)
    }
  }

  @MainActor
  func testCheckThisMacRemeasuresBandwidth() async throws {
    let fixture = try await Fixture(test: self)
    // The page checks this Mac as it appears, even when the advisor has already started. That check
    // turns the button off, so wait for it to have run and ended, not only for the button to look on.
    await fixture.advisor.start(installedModels: [], presentOnboarding: false)
    let checks = fixture.probe.checks
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the page's own check to end", in: host.view) {
      fixture.probe.checks > checks && !fixture.advisor.isDetecting && host.isEnabled("Check this Mac") == true
    }
    let before = fixture.probe.count
    try host.press("Check this Mac")
    try await waitForUI("the bandwidth test", in: host.view) {
      fixture.probe.count > before && !fixture.advisor.isDetecting
    }
    XCTAssertEqual(fixture.probe.count, before + 1)
  }

  @MainActor
  func testAModelsFactsAreItsSizeSpeedAndFit() throws {
    let model = try XCTUnwrap(LocalModelManifest.bundled.models.first)
    let size = model.downloadByteCount.formatted(.byteCount(style: .file))
    func facts(_ fit: LocalModelFit, measured: Bool = false) -> String {
      LocalModelSettingsLogic.facts(LocalModelAssessment(model: model, fit: fit, reason: "Why", tokensPerSecond: 25.6,
                                                         timeToFirstToken: 1, isMeasured: measured))
    }
    XCTAssertEqual(facts(.excellent), "\(size) · about 26 tokens a second · fits well")
    XCTAssertEqual(facts(.good, measured: true), "\(size) · 26 tokens a second · fits")
    XCTAssertEqual(facts(.slow), "\(size) · about 26 tokens a second · may be slow")
    for fit in [LocalModelFit.memory, .disk, .unsupported] { XCTAssertEqual(facts(fit), size) }
  }

  /// An installed model is listed once, with its details, and its performance check is there.
  @MainActor
  func testAnInstalledChoiceMovesToTheTopWithItsDetails() async throws {
    let probe = try await Fixture(test: self)
    let recommended = try XCTUnwrap(probe.advisor.recommendations(installedModels: []).recommended).model
    let file = URL(fileURLWithPath: "/tmp/enigma-settings-fixture.gguf")
    // Whole, so it doesn't count as needing an update, which would keep it among the choices.
    let installed = LocalModel(id: recommended.id, displayName: recommended.displayName, fileURL: file, catalogDescriptor: recommended,
      visionConfiguration: LocalVisionConfiguration(projectorURL: file, serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true"),
        contextWindow: recommended.recommendedContextSize, packageRevision: recommended.packageRevision))
    XCTAssertFalse(recommended.requiresUpdate(installed))
    let fixture = try await Fixture(test: self, engine: SettingsRecordingEngine(installed: [installed]))
    await fixture.chat.refreshInstalledModel()
    let roles = fixture.advisor.recommendations(installedModels: fixture.chat.installedModels).roles
    XCTAssertTrue(roles.contains { $0.id == installed.id })
    XCTAssertFalse(LocalModelSettingsLogic.notInstalled(roles, installed: [installed]).contains { $0.id == installed.id })
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the installed model", in: host.view) {
      host.shows("On this Mac") && host.shows("Facts \(installed.displayName)") && host.shows("Delete \(installed.displayName)")
    }
    XCTAssertFalse(host.shows("Install \(installed.displayName)"))
  }

  @MainActor
  func testOnThisMacKeepsPackagesThatLeftTheCatalogue() async throws {
    let file = URL(fileURLWithPath: "/tmp/enigma-settings-fixture.gguf")
    let legacy = LocalModel(id: "gemma-4-12b-it-qat-q4_0-gguf", displayName: "Google Gemma 4 12B", fileURL: file,
      visionConfiguration: LocalVisionConfiguration(projectorURL: file,
        serverExecutableURL: URL(fileURLWithPath: "/bin/echo")))
    let engine = SettingsRecordingEngine(installed: [legacy])
    let fixture = try await Fixture(test: self, engine: engine)
    await fixture.chat.refreshInstalledModel()
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the installed package", in: host.view) { host.shows("Use Google Gemma 4 12B") }
    XCTAssertTrue(host.shows("On this Mac"))
    XCTAssertTrue(host.shows("Delete Google Gemma 4 12B"))
    XCTAssertEqual(LocalModelSettingsLogic.installedSubtitle(for: legacy, inCatalogue: false),
                   "Imported or older model")
    let current = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-12b-q5_k_m" })
    let installed = LocalModel(id: current.id, displayName: current.displayName, fileURL: file,
                               catalogDescriptor: current)
    XCTAssertEqual(LocalModelSettingsLogic.installedSubtitle(for: installed, inCatalogue: true),
                   current.summary)
  }

  /// F27 (was F6): the smallest Mac's model can act too (owner, 2026-12-22), so nothing sends it to the cloud.
  @MainActor
  func testTheSmallestMacIsNotPointedAtTheCloudInSettings() async throws {
    let small = try await Fixture(test: self, memory: 8)
    XCTAssertFalse(LocalModelSettingsLogic.suggestsCloud(roles: small.advisor.recommendations(installedModels: []).roles,
                                                        cloudConnected: false))
    let host = Host(small.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the 8 GB picks", in: host.view) { host.shows("For this Mac") || host.shows("Check this Mac") }
    XCTAssertFalse(host.shows("Small model cloud note"))
    let large = try await Fixture(test: self)
    let largeHost = Host(large.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the picks", in: largeHost.view) { largeHost.shows("For this Mac") || largeHost.shows("Check this Mac") }
    XCTAssertFalse(largeHost.shows("Small model cloud note"))
  }

  /// F27 (was F6): only when every model picked for this Mac is too small to act, and no cloud is connected.
  @MainActor
  func testSmallModelMacsAreSuggestedTheCloud() throws {
    func role(_ family: String) throws -> LocalModelRoleChoice {
      let model = try XCTUnwrap(WiderCatalogue.models.first { $0.familyID == family })
      let assessment = LocalModelAssessment(model: model, fit: .good, reason: "", tokensPerSecond: 20,
                                            timeToFirstToken: 1, isMeasured: false)
      return LocalModelRoleChoice(role: .recommended, assessment: assessment)
    }
    let small = [try role("Qwen3.5 4B"), try role("Gemma 4 E4B")]
    XCTAssertTrue(LocalModelSettingsLogic.suggestsCloud(roles: small, cloudConnected: false))
    XCTAssertFalse(LocalModelSettingsLogic.suggestsCloud(roles: small, cloudConnected: true))
    XCTAssertFalse(LocalModelSettingsLogic.suggestsCloud(roles: small + [try role("Gemma 4 12B")], cloudConnected: false))
    XCTAssertFalse(LocalModelSettingsLogic.suggestsCloud(roles: [], cloudConnected: false),
                   "No model fits: the empty-list note already offers Cloud")
  }

  @MainActor
  func testInstalledPackageNeedingUpdateCanStillBeUsed() async throws {
    // The fixture Mac (32 GB at 267 GB/s) recommends Bonsai 2.5 27B, so its stale
    // copy shows Update under For this Mac.
    let mac = hardware(memory: 32, bandwidth: 267)
    let assessment = try XCTUnwrap(LocalModelSelector.select(manifest: .bundled, hardware: mac).assessments
      .first { $0.id == "bonsai-2-27b-q2_0" })
    var stale = installedModel(for: assessment)
    stale.visionConfiguration?.packageRevision = "old"
    let engine = SettingsRecordingEngine(installed: [stale])
    let fixture = try await Fixture(test: self, engine: engine)
    await fixture.chat.refreshInstalledModel()
    XCTAssertEqual(fixture.advisor.recommendations(installedModels: fixture.chat.installedModels).recommended?.id,
                   assessment.id)
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the Update button", in: host.view) { host.shows("Update Bonsai 2.5 27B") }
    XCTAssertTrue(host.shows("Use Bonsai 2.5 27B"), "The installed copy stays usable")
  }

  @MainActor
  func testUseAndDeleteReachTheEngineAndDeleteAsksFirst() async throws {
    let recommendations = LocalModelSelector.select(manifest: .bundled, hardware: hardware(memory: 32))
    let recommended = try XCTUnwrap(recommendations.recommended)
    let engine = SettingsRecordingEngine(installed: [installedModel(for: recommended)])
    let fixture = try await Fixture(test: self, engine: engine)
    await fixture.chat.refreshInstalledModel()
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    let name = recommended.model.displayName
    try await waitForUI("the Use button", in: host.view) { host.shows("Use \(name)") }
    try host.press("Use \(name)")
    var selections: [String] = []
    for _ in 0..<200 where selections.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
      selections = await engine.selections
    }
    XCTAssertEqual(selections, [recommended.id])

    try await waitForUI("Delete, once the selection settles", in: host.view) {
      host.shows("Delete \(name)") && !fixture.chat.isBusy
    }
    try host.press("Delete \(name)")
    var confirm: NSButton?
    try await waitForUI("the delete confirmation", in: host.view) {
      confirm = Self.button(titled: "Delete", outside: host.view)
      return confirm != nil
    }
    var deletions = await engine.deletions
    XCTAssertTrue(deletions.isEmpty, "Nothing is deleted before the confirmation")
    try XCTUnwrap(confirm).performClick(nil)
    for _ in 0..<200 where deletions.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
      deletions = await engine.deletions
    }
    XCTAssertEqual(deletions, [recommended.id])
  }

  /// A push button with `title` in any window but the host's, like an alert's.
  @MainActor
  private static func button(titled title: String, outside host: NSView) -> NSButton? {
    func search(_ node: NSView) -> NSButton? {
      if let button = node as? NSButton, button.title == title, !button.isHiddenOrHasHiddenAncestor { return button }
      return node.subviews.lazy.compactMap(search).first
    }
    let windows = NSApp.windows.filter { $0 !== host.window && $0.isVisible }
      + [host.window?.attachedSheet].compactMap { $0 }
    return windows.lazy.compactMap { $0.contentView.flatMap(search) }.first
  }

  // MARK: Failure paths

  @MainActor
  func testCloudPageShowsTheAnthropicAPIKeyRouteWhenClaudeCodeIsMissing() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("one button and its help", in: host.view) { host.shows("Having trouble?") }
    XCTAssertFalse(host.shows("Anthropic API key note"), "Out of the way until it's needed")
    await fixture.cloud.checkClaudeCodeSignIn()
    try await waitForUI("the help, opened by the failed check", in: host.view) { host.shows("Anthropic API key note") }
  }

  @MainActor
  func testFailedKeySaveShowsTheSameErrorAndKeepsTheKey() async throws {
    let fixture = try await Fixture(test: self, cloudCredentials: FailingCloudCredentials())
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    let field = try await type("sk-test-key", intoFieldAt: 1, of: host)
    try host.press("Save OpenAI API key")
    let message = FailingCloudCredentials.Failure().localizedDescription
    try await waitForUI("the error line", in: host.view) { host.shows(message) }
    XCTAssertEqual(field.stringValue, "sk-test-key", "A failed save keeps what was typed")
    var typed = "sk-test-key"
    XCTAssertEqual(CloudSettingsForm.saveAPIKey(&typed, for: .openAI, in: fixture.cloud), message,
                   "The shared form logic returns the same message")
  }

  @MainActor
  func testFailedConnectionTestShowsTheSameMessage() async throws {
    let transport = ScreenTestTransport(dataHandler: { _ in
      CloudDataResponse(data: Data(#"{"error":{"message":"Incorrect API key provided."}}"#.utf8), statusCode: 401)
    })
    let fixture = try await Fixture(test: self, cloudCredentials: ScreenTestCredentialStore(keys: [.openAI: "bad"]),
                                    transport: transport)
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    try await waitForUI("the test button", in: host.view) { host.shows("Test OpenAI API connection") }
    try host.press("Test OpenAI API connection")
    try await waitForUI("the failed test", in: host.view) {
      if case .failed = fixture.cloud.connectionState(for: .openAI) { return true }
      return false
    }
    let status = try XCTUnwrap(CloudSettingsForm.connectionStatus(for: .openAI, in: fixture.cloud))
    XCTAssertEqual(status.kind, .failed)
    try await waitForUI("the failure message", in: host.view) { host.shows(status.text) }
    XCTAssertFalse(transport.dataRequests.isEmpty, "The test reached the provider")
  }

  @MainActor
  func testMissingKeysKeepSaveAndTestOff() async throws {
    let fixture = try await Fixture(test: self)
    XCTAssertFalse(CloudSettingsForm.canSave(""))
    XCTAssertFalse(CloudSettingsForm.canSave(" \n "))
    XCTAssertTrue(CloudSettingsForm.canSave(" key "))
    XCTAssertFalse(CloudSettingsForm.canTestConnection(to: .openAI, in: fixture.cloud), "No key, no test")
    XCTAssertFalse(CloudSettingsForm.canRemoveAPIKey(for: .openAI, in: fixture.cloud))
    XCTAssertNil(CloudSettingsForm.connectionStatus(for: .openAI, in: fixture.cloud), "Nothing to report without a key")
    XCTAssertFalse(WebSearchSettings.canSaveAPIKey("   "))
    var empty = ""
    XCTAssertEqual(fixture.search.saveAPIKey(from: &empty), WebSearchError.missingAPIKey.localizedDescription)
  }

  @MainActor
  func testFailedBraveKeySaveShowsTheError() async throws {
    let fixture = try await Fixture(test: self, searchCredentials: FailingSearchCredentials())
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    let field = try await type("brave-key", intoFieldAt: 0, of: host)
    try host.press("Save Brave key")
    let message = FailingSearchCredentials.Failure().localizedDescription
    try await waitForUI("the error line", in: host.view) { host.shows(message) }
    XCTAssertEqual(field.stringValue, "brave-key")
    XCTAssertTrue(host.shows("not used"), "Retargeted (CP8): the optional Brave row reads not used")
    XCTAssertTrue(host.shows("ready"), "On-device search stays ready")
  }

  /// CP8 (Task 8.3, D133): the Web search section's text, and the Brave row as an optional extra.
  @MainActor
  func testWebSearchSectionText() async throws {
    typealias Section = WebSearchSettingsSection
    XCTAssertEqual(Section.header, "Web search")
    XCTAssertEqual(Section.automaticSubtitle, "On by default. Questions about news, recent events and changing facts search automatically, in every mode. Turn this off to search only when you type /search.")
    XCTAssertEqual(Section.statusTitle, "Web search")
    XCTAssertEqual(Section.statusSubtitle, "Runs on this Mac. No account or key needed.")
    XCTAssertEqual(Section.searchStatus(hasAPIKey: false).1, "ready")
    XCTAssertEqual(Section.searchStatus(hasAPIKey: true).1, "Brave in use")
    XCTAssertEqual(Section.keyStatus(hasAPIKey: false).1, "not used")
    XCTAssertEqual(Section.keyStatus(hasAPIKey: true).1, "key saved")
    XCTAssertEqual(Section.blockedTitle, "Blocked sites")
    XCTAssertEqual(Section.blockedEmptyNote, "Use Never use this site in a reply's sources to stop Enigma using a site.")
    XCTAssertTrue(Section.sitesNote.contains("DuckDuckGo") && Section.sitesNote.contains("Wikipedia"))
    XCTAssertFalse(Section.sitesNote.contains("Mojeek") || Section.sitesNote.contains("Startpage"),
                   "Only the sites the lineup kept")
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    for text in ["Web search", "ready", "Use Brave Search instead", "not used", "Blocked sites", "No blocked sites"] {
      try await waitForUI(text, in: host.view) { host.shows(text) }
    }
    XCTAssertFalse(host.shows("Web search · Brave"))
  }

  /// CP8 (Tasks 8.3, 8.5b): one row per blocked site, Remove unblocks it, and the list notes
  /// that cloud models' own search is only asked to avoid them.
  @MainActor
  func testBlockedSitesListAndRemove() async throws {
    let fixture = try await Fixture(test: self)
    fixture.search.block(URL(string: "https://example.com/a")!)
    fixture.search.block(URL(string: "https://www.sample.org/b")!)
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.openAdvanced()
    try await waitForUI("two blocked rows", in: host.view) { host.shows("example.com") && host.shows("sample.org") }
    XCTAssertFalse(host.shows("No blocked sites"))
    try host.press("Remove example.com")
    try await waitForUI("one row left", in: host.view) { !host.shows("example.com") }
    try host.press("Remove sample.org")
    try await waitForUI("the empty note", in: host.view) { host.shows("No blocked sites") }
    XCTAssertEqual(fixture.search.blockedSites, [])
  }

  @MainActor
  func testBlockedSitesNoteMentionsCloudSearch() {
    XCTAssertEqual(WebSearchSettingsSection.blockedCloudNote,
                   "ChatGPT and Claude Code, when they use their own search, are asked to avoid these sites, but Enigma can't enforce it.")
  }

  /// Snapshots of the section, empty and with two blocked sites, in Paper and Ink (CP8).
  @MainActor
  func testSaveWebSearchSectionScreenshots() async throws {
    let fixture = try await Fixture(test: self)
    try EnigmaSnapshot.save("settings-web-search-empty", size: CGSize(width: 620, height: 620)) {
      WebSearchSettingsSection(settings: fixture.search).padding(16)
    }
    fixture.search.block(URL(string: "https://example.com/a")!)
    fixture.search.block(URL(string: "https://sample.org/b")!)
    try EnigmaSnapshot.save("settings-web-search-blocked", size: CGSize(width: 620, height: 700)) {
      WebSearchSettingsSection(settings: fixture.search).padding(16)
    }
  }

  @MainActor
  func testDeniedPermissionsReadAsActionNeeded() {
    XCTAssertEqual(MacPermissionRows.status(isEnabled: false).1, "action needed")
    XCTAssertEqual(MacPermissionRows.status(isEnabled: true).1, "enabled")
    struct Denied: Error {}
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccess(check: { throw Denied() }), false)
    XCTAssertNil(MessagesPermissionStatus.fullDiskAccess(check: { throw MessagesError.databaseMissing }))
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccess(check: {}), true)
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccessDetail(nil), "Messages has no history on this Mac yet.")
    XCTAssertTrue(MessagesPermissionStatus.fullDiskAccessDetail(false).hasPrefix("Required to read"))
    XCTAssertEqual(MessagesPrivacyPane.automation.settingsButtonTitle, "Open Automation Settings…")
  }

  /// An update from a differently signed copy clears, once, only the
  /// permissions that aren't working, and only for someone who used Enigma
  /// before; a new install, the same signer, or an unsigned build clear nothing.
  @MainActor
  func testUpdateCleanupClearsOnlyStalePermissionsOncePerSigner() async throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    defer { defaults.removePersistentDomain(forName: #function) }
    var resets: [MacPermission] = []
    let granted: [MacPermission: Bool?] = [.accessibility: true, .screenRecording: false, .fullDiskAccess: false,
                                           .contacts: true, .automation: nil]
    func run(signer: String?, usedBefore: Bool) async -> [MacPermission] {
      await PermissionUpdateCleanup.run(defaults: defaults, signer: signer, usedBefore: usedBefore,
                                  isGranted: { granted[$0] ?? nil }, reset: { resets.append($0) })
    }
    let run1 = await run(signer: nil, usedBefore: true)
    XCTAssertEqual(run1, [], "An unsigned build clears nothing")
    XCTAssertNil(defaults.string(forKey: PermissionUpdateCleanup.signerKey))
    let run2 = await run(signer: "TEAM", usedBefore: false)
    XCTAssertEqual(run2, [], "A new install clears nothing")
    XCTAssertEqual(resets, [])
    let run3 = await run(signer: "TEAM", usedBefore: true)
    XCTAssertEqual(run3, [], "The same signer again clears nothing")

    defaults.removePersistentDomain(forName: #function)
    let run4 = await run(signer: "TEAM", usedBefore: true)
    XCTAssertEqual(run4, [.screenRecording, .fullDiskAccess],
                   "An updater's stale entries; working ones and Automation stay")
    XCTAssertEqual(resets, [.screenRecording, .fullDiskAccess])
    let run5 = await run(signer: "TEAM", usedBefore: true)
    XCTAssertEqual(run5, [], "Once per signer")
    let run6 = await run(signer: "OTHER", usedBefore: true)
    XCTAssertEqual(run6, [.screenRecording, .fullDiskAccess], "A new signer again")
  }

  /// Turn on… clears an Automation entry only when it says no, and a tool that runs doesn't hold up the window.
  @MainActor
  func testTurningOnAutomationKeepsAWorkingPermission() async {
    XCTAssertFalse(MacPermission.shouldReset(status: noErr))
    XCTAssertFalse(MacPermission.shouldReset(status: OSStatus(procNotFound)), "Messages isn't open")
    XCTAssertFalse(MacPermission.shouldReset(status: OSStatus(errAEEventWouldRequireUserConsent)), "Never asked")
    XCTAssertTrue(MacPermission.shouldReset(status: OSStatus(errAEEventNotPermitted)))
    var ended = false
    let tool = Task { await MacPermission.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["0.3"]); ended = true }
    await Task.yield()
    XCTAssertFalse(ended, "The main actor is free meanwhile")
    await tool.value
    await MacPermission.run(URL(fileURLWithPath: "/nonexistent/tool"), arguments: [])
  }

  @MainActor
  func testEachPermissionResetsItsOwnService() {
    XCTAssertEqual(MacPermission.allCases.map(\.tccService),
                   ["Accessibility", "ScreenCapture", "SystemPolicyAllFiles", "AddressBook", "AppleEvents"])
    XCTAssertNotNil(MacPermission.screenRecording.nextStep)
    XCTAssertNotNil(MacPermission.fullDiskAccess.nextStep)
    XCTAssertNil(MacPermission.contacts.nextStep, "Contacts asks in its own dialog")
    XCTAssertNil(MacPermission.automation.nextStep, "Automation asks in its own dialog")
  }

  // MARK: Shared Cloud logic

  @MainActor
  func testConnectionStatusCoversEveryState() {
    typealias Form = CloudSettingsForm
    XCTAssertNil(Form.connectionStatus(state: .idle, hasAPIKey: false))
    XCTAssertEqual(Form.connectionStatus(state: .idle, hasAPIKey: true)?.text, "API key stored in Keychain")
    XCTAssertEqual(Form.connectionStatus(state: .testing, hasAPIKey: true)?.kind, .testing)
    let connected = Form.connectionStatus(state: .connected(12), hasAPIKey: true)
    XCTAssertEqual(connected?.text, "API reachable · Compatible chat models: 12")
    XCTAssertEqual(connected?.detail, "Model-list check only. Sending and billing were not tested.")
    XCTAssertEqual(Form.connectionStatus(state: .failed("Nope"), hasAPIKey: true),
                   Form.ConnectionStatus(kind: .failed, text: "Nope"))
    XCTAssertEqual(APIKeyRow.status(Form.ConnectionStatus(kind: .failed, text: "x")), .problem)
    XCTAssertEqual(AdvancedCloudSettings.compatibilityStatus(.unsupported), .attention)
    XCTAssertEqual(AdvancedCloudSettings.compatibilityStatus(.compatible), .on)
  }

  @MainActor
  func testModelChoicesKeepABlankAndAManualSelection() {
    let models = [CloudModel(id: "a", displayName: "Model A", provider: .openAI),
                  CloudModel(id: "b", displayName: "Model B", provider: .openAI)]
    XCTAssertEqual(CloudSettingsForm.modelChoices(models: models, preferredModelID: "").map(\.title),
                   ["Choose a model", "Model A", "Model B"])
    XCTAssertEqual(CloudSettingsForm.modelChoices(models: models, preferredModelID: "a").map(\.id), ["a", "b"])
    XCTAssertEqual(CloudSettingsForm.modelChoices(models: models, preferredModelID: "custom").last,
                   CloudSettingsForm.ModelChoice(id: "custom", title: "Manual · custom"))
    XCTAssertEqual(CloudSettingsForm.refreshTitle(isDiscovering: true), "Refreshing…")
    XCTAssertEqual(CloudSettingsForm.refreshTitle(isDiscovering: false), "Refresh Models")
  }

  @MainActor
  func testSavingAndRemovingClearTheFields() async throws {
    let credentials = ScreenTestCredentialStore()
    let fixture = try await Fixture(test: self, cloudCredentials: credentials)
    var key = " sk-1 "
    XCTAssertNil(CloudSettingsForm.saveAPIKey(&key, for: .gemini, in: fixture.cloud))
    XCTAssertEqual(key, "")
    XCTAssertEqual(try credentials.apiKey(for: .gemini), "sk-1")
    XCTAssertTrue(CloudSettingsForm.canTestConnection(to: .gemini, in: fixture.cloud))
    XCTAssertNil(CloudSettingsForm.removeAPIKey(for: .gemini, in: fixture.cloud))
    XCTAssertFalse(fixture.cloud.hasAPIKey(for: .gemini))

    var brave = " brave "
    XCTAssertNil(fixture.search.saveAPIKey(from: &brave))
    XCTAssertEqual(brave, "")
    XCTAssertTrue(fixture.search.hasAPIKey)
    var leftover = "typed"
    XCTAssertNil(fixture.search.removeAPIKey(clearing: &leftover))
    XCTAssertEqual(leftover, "")
    XCTAssertFalse(fixture.search.hasAPIKey)
  }

  // MARK: Shared model logic

  @MainActor
  func testTheWelcomeMovesOnWhileAModelDownloads() {
    let progress = ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2)
    XCTAssertTrue(WelcomeSetup.continuesDuringDownload(.downloading(progress)), "The download keeps going behind the tour")
    XCTAssertTrue(WelcomeSetup.continuesDuringDownload(.waitingToInstall))
    XCTAssertFalse(WelcomeSetup.continuesDuringDownload(.installing), "Installing is a moment; it waits")
    XCTAssertFalse(WelcomeSetup.continuesDuringDownload(nil))
  }

  @MainActor
  func testModelActionsFollowEachModelsState() throws {
    let recommendations = LocalModelSelector.select(manifest: .bundled, hardware: hardware(memory: 32))
    let assessment = try XCTUnwrap(recommendations.assessments.first { $0.canInstall })
    let current = installedModel(for: assessment)
    var stale = current
    stale.visionConfiguration?.packageRevision = "old"
    typealias Logic = LocalModelSettingsLogic
    XCTAssertEqual(Logic.managerAction(for: assessment, installed: [], activeID: nil, isBusy: false),
                   LocalModelActionState(action: .install, isEnabled: true))
    XCTAssertFalse(Logic.managerAction(for: assessment, installed: [], activeID: nil, isBusy: true).isEnabled)
    XCTAssertEqual(Logic.managerAction(for: assessment, installed: [current], activeID: nil, isBusy: false),
                   LocalModelActionState(action: .use(isSelected: false), isEnabled: true))
    XCTAssertEqual(Logic.managerAction(for: assessment, installed: [current], activeID: assessment.id, isBusy: false),
                   LocalModelActionState(action: .use(isSelected: true), isEnabled: false))
    XCTAssertEqual(Logic.managerAction(for: assessment, installed: [stale], activeID: nil, isBusy: false).action, .update)
    var full = hardware(memory: 32)
    full.availableDiskBytes = 0
    let noRoom = LocalModelSelector.assess(assessment.model, hardware: full)
    XCTAssertFalse(noRoom.canInstall)
    XCTAssertEqual(Logic.managerAction(for: noRoom, installed: [], activeID: nil, isBusy: false),
                   LocalModelActionState(action: .install, isEnabled: false))
    let largest = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "qwen3.8-27b-q8_0" })
    let overBudget = LocalModelSelector.assess(largest, hardware: hardware(memory: 32))
    XCTAssertEqual(overBudget.fit, .memory)
    XCTAssertTrue(overBudget.permitsMemoryOverride)
    XCTAssertEqual(Logic.managerAction(for: overBudget, installed: [], activeID: nil, isBusy: false),
                   LocalModelActionState(action: .install, isEnabled: true))
  }

  @MainActor
  func testFileToolsInstallationReportsProgressFailureAndCancellation() async throws {
    struct Broken: LocalizedError { var errorDescription: String? { "The runtime couldn't be verified." } }
    let working = LocalFileToolsInstallation { progress in
      await progress(ModelDownloadProgress(receivedByteCount: 5, expectedByteCount: 10))
    }
    working.start()
    try await waitForUI("the install to finish") { working.didInstall }
    XCTAssertEqual(working.progress, 0.5)
    XCTAssertFalse(working.isInstalling)
    XCTAssertEqual(working.isReady(for: nil), true)
    working.start()
    XCTAssertEqual(working.progress, 0, "Each install counts from the start")
    try await waitForUI("the second install to finish") { !working.isInstalling }

    let failing = LocalFileToolsInstallation { _ in throw Broken() }
    failing.start()
    try await waitForUI("the failure") { failing.error != nil }
    XCTAssertEqual(failing.error, Broken().localizedDescription)
    XCTAssertNil(failing.isReady(for: nil), "Nothing has looked yet")
    await failing.check(nil)
    XCTAssertEqual(failing.isReady(for: nil), false)

    let slow = LocalFileToolsInstallation { _ in try await Task.sleep(for: .seconds(30)) }
    slow.start()
    XCTAssertTrue(slow.isInstalling)
    slow.cancel()
    try await waitForUI("the cancellation") { !slow.isInstalling }
    XCTAssertNil(slow.error, "Cancelling isn't an error")
    XCTAssertFalse(slow.didInstall)
  }

  // MARK: Screenshots

  @MainActor
  func testSaveSettingsScreenshots() async throws {
    _ = try EnigmaSnapshot.directory()
    let fixture = try await Fixture(test: self)
    for destination in SettingsView.SettingsDestination.allCases {
      try await EnigmaSnapshot.save("settings-\(destination.rawValue.lowercased().split(separator: " ").first!)",
                                    size: SettingsView.windowSize, until: { !fixture.advisor.isDetecting }) {
        fixture.settings(destination)
      }
    }
    // Whole pages: Cloud and search's web search, advanced settings, and API
    // keys; General's location, Messages and Updates.
    // Every Advanced section, open: its rows sit on cards like the rest.
    for destination in [SettingsView.SettingsDestination.cloud, .search] {
      let size = CGSize(width: SettingsView.windowSize.width, height: 1680)
      try await EnigmaSnapshot.save("settings-\(destination)-advanced", size: size, until: { !fixture.advisor.isDetecting }) {
        fixture.settings(destination, size: size, opensAdvanced: true)
      }
    }
    for (destination, height) in [(SettingsView.SettingsDestination.cloud, 1680.0), (.general, 1400.0)] {
      let size = CGSize(width: SettingsView.windowSize.width, height: height)
      try await EnigmaSnapshot.save("settings-\(destination.rawValue.lowercased().split(separator: " ").first!)-full",
                                    size: size, until: { !fixture.advisor.isDetecting }) {
        fixture.settings(destination, size: size)
      }
    }
    // An open menu, opened by a real click.
    for appearance in [EnigmaAppearance.paper, .ink] {
      let host = Host(fixture.settings(.general).enigmaTheme(appearance), test: self)
      try await waitForUI("the start mode menu", in: host.view) { host.shows("Prefer Start Mode") }
      try host.press("Prefer Start Mode")
      try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Local") }
      try await Task.sleep(for: .milliseconds(400))
      try save(try EnigmaSnapshot.capture(host.view), name: "settings-menu-\(appearance.rawValue)")
      host.close()
    }
  }

  @MainActor
  private func save(_ image: NSBitmapImageRep, name: String) throws {
    let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
    try png.write(to: try EnigmaSnapshot.directory().appending(path: "\(name).png"))
  }

  // MARK: Helpers

  /// The window applies a change on the main queue's next turn.
  @MainActor
  private func mainQueueTurn() async {
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
  }

  @MainActor
  private func makeDefaults() throws -> UserDefaults {
    let name = "EnigmaSettingsTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    return defaults
  }

  private func hardware(memory: Int, bandwidth: Double? = nil) -> LocalHardwareProfile {
    LocalHardwareProfile(physicalMemory: Int64(memory) * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Apple M3 Pro", device: "MacBook Pro", cpuCount: 12, performanceCPUCount: 6,
      availableDiskBytes: 212 * gib, metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 * gib,
      lowPowerMode: false, measuredBandwidth: bandwidth)
  }

  private func installedModel(for assessment: LocalModelAssessment) -> LocalModel {
    let descriptor = assessment.model
    let file = URL(fileURLWithPath: "/tmp/enigma-settings-fixture.gguf")
    return LocalModel(id: assessment.id, displayName: descriptor.displayName, fileURL: file,
      catalogDescriptor: descriptor, visionConfiguration: LocalVisionConfiguration(projectorURL: file,
        serverExecutableURL: URL(fileURLWithPath: "/bin/echo"), contextWindow: descriptor.recommendedContextSize,
        packageRevision: descriptor.packageRevision))
  }

  private func matches(_ color: NSColor, under name: NSAppearance.Name, _ expected: EnigmaColor) -> Bool {
    var resolved: NSColor?
    NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
      resolved = color.usingColorSpace(.sRGB)
    }
    guard let resolved else { return false }
    return EnigmaSnapshot.matches(EnigmaColor(red: resolved.redComponent, green: resolved.greenComponent,
                                              blue: resolved.blueComponent), expected)
  }

  private func assertPixel(_ image: NSBitmapImageRep, at point: CGPoint, is expected: EnigmaColor, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) throws {
    let color = try EnigmaSnapshot.pixel(image, at: point)
    XCTAssertTrue(EnigmaSnapshot.matches(color, expected), "\(message): \(color) at \(point)", file: file, line: line)
  }

  /// Types into the Settings search field.
  @MainActor
  private func search(_ text: String, in host: Host) async throws {
    try await waitForUI("the search field", in: host.view) { host.plainFields.first != nil }
    let field = try XCTUnwrap(host.plainFields.first)
    XCTAssertTrue(host.window.makeFirstResponder(field))
    try await waitForUI("the field's editor", in: host.view) { field.currentEditor() != nil }
    field.currentEditor()?.insertText(text)
  }

  /// Types into the `index`th secure field on the page, as a person would.
  @MainActor @discardableResult
  private func type(_ text: String, intoFieldAt index: Int, of host: Host,
                    file: StaticString = #filePath, line: UInt = #line) async throws -> NSSecureTextField {
    try await waitForUI("secure field \(index)", in: host.view, file: file, line: line) {
      host.secureFields.count > index
    }
    let field = host.secureFields[index]
    XCTAssertTrue(host.window.makeFirstResponder(field), file: file, line: line)
    try await waitForUI("the field's editor", in: host.view, file: file, line: line) { field.currentEditor() != nil }
    field.currentEditor()?.insertText(text)
    try await waitForUI("the typed key", in: host.view, file: file, line: line) { field.stringValue == text }
    return field
  }

  /// Real Settings models with offline fixtures: a 32 GB Mac with no models,
  /// no Codex or Claude Code, and the given key stores.
  @MainActor
  private final class Fixture {
    let defaults: UserDefaults
    let advisor: LocalModelAdvisor
    let chat: LocalChatViewModel
    let cloud: CloudSettingsModel
    let search: WebSearchSettings
    let screen: ScreenSettings
    let start: StartPreferences
    let selection: SelectionEditingSettings
    let location: LocationService
    let appearance: EnigmaAppearancePreference
    let updaterBackend = FakeUpdaterBackend()
    let updater: AppUpdater
    /// Counts the hardware checks and the bandwidth tests; each test reads 267 GB/s.
    let probe = BandwidthProbeCounter()

    init(test: EnigmaSettingsTests, cloudCredentials: any CloudCredentialStore = ScreenTestCredentialStore(),
         transport: ScreenTestTransport = ScreenTestTransport(),
         searchCredentials: any WebSearchCredentialStore = MemorySearchCredentials(),
         engine: any LocalModelEngine = SettingsTestEngine(), memory: Int = 32) async throws {
      let root = FileManager.default.temporaryDirectory.appending(path: "EnigmaSettingsTests-\(UUID())")
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defaults = try test.makeDefaults()
      let profile = test.hardware(memory: memory, bandwidth: 267)
      let probe = probe
      advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: defaults, trust: nil,
                                  detect: { _ in probe.countCheck(); return profile },
                                  measureBandwidth: { probe.measure() })
      await advisor.detectHardware()
      let chat = LocalChatViewModel(engine: engine, sessionStore: ChatSessionStore(applicationSupportDirectory: root))
      self.chat = chat
      cloud = CloudSettingsModel(credentialStore: cloudCredentials,
        catalog: CloudModelCatalog(credentialStore: cloudCredentials, transport: transport, cacheDirectory: root),
        preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
        claudeCode: ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: { nil })))
      search = WebSearchSettings(credentials: searchCredentials, defaults: defaults)
      screen = ScreenSettings(defaults: defaults)
      start = StartPreferences(defaults: defaults)
      selection = SelectionEditingSettings(defaults: defaults)
      location = LocationService(defaults: defaults)
      appearance = EnigmaAppearancePreference(defaults: defaults)
      // System would follow the appearance of the Mac the tests run on.
      appearance.appearance = .paper
      updater = AppUpdater(backend: updaterBackend)
      test.addTeardownBlock { @MainActor in
        await chat.stopStreaming()?.value
        await chat.sessionWriter.waitForPendingWrites()
        try? FileManager.default.removeItem(at: root)
      }
    }

    func settings(_ destination: SettingsView.SettingsDestination = .general,
                  appearance: EnigmaAppearancePreference? = nil,
                  size: CGSize = SettingsView.windowSize, opensAdvanced: Bool = false) -> SettingsView {
      SettingsView(settings: cloud, appearance: appearance ?? self.appearance, initialDestination: destination,
                         advisor: advisor, chat: chat, search: search, screen: screen,
                         startPreferences: start, selectionEditing: selection, location: location,
                         updater: updater, size: size, opensAdvanced: opensAdvanced)
    }
  }

  /// Settings in a window that can take clicks, with test markers on.
  @MainActor
  private final class Host {
    let view: NSView
    let window: NSWindow

    /// Pages are shown in full, without scrolling, at a tall `size`.
    init<Content: View>(_ content: Content, size: CGSize = SettingsView.windowSize, test: XCTestCase) {
      let root = content
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
        .transaction { $0.disablesAnimations = true }
      view = NSHostingView(rootView: root)
      window = SettingsKeyableTestWindow(contentRect: NSRect(origin: .zero, size: size),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.hidesOnDeactivate = false
      window.colorSpace = .sRGB
      window.contentView = view
      window.orderFrontRegardless()
      window.makeKey()
      view.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      test.addTeardownBlock { @MainActor [window] in
        window.orderOut(nil)
        window.contentView = nil
      }
    }

    func close() {
      window.orderOut(nil)
      window.contentView = nil
    }

    /// The visible marker named `name`, in the window or a sheet on it.
    func marker(_ name: String) -> NSView? {
      func search(_ node: NSView) -> NSView? {
        if node is TestControlMarker.Marker, node.identifier?.rawValue == name, !node.isHiddenOrHasHiddenAncestor,
           node.visibleRect.width > 1, node.visibleRect.height > 1 { return node }
        return node.subviews.lazy.compactMap(search).first
      }
      let roots = [view] + [window.attachedSheet?.contentView].compactMap { $0 }
      return roots.lazy.compactMap(search).first
    }

    /// The frame of marker `name` in the host view's top-left coordinates.
    func frame(of name: String) -> CGRect? {
      guard let target = marker(name), target.window === window else { return nil }
      let rect = target.convert(target.bounds, to: view)
      return view.isFlipped ? rect : CGRect(x: rect.minX, y: view.bounds.height - rect.maxY,
                                            width: rect.width, height: rect.height)
    }

    /// A key press as AppKit delivers it.
    func key(_ code: UInt16, _ characters: String) throws {
      for type: NSEvent.EventType in [.keyDown, .keyUp] {
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
          characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
      }
    }

    /// Whether the `accent` focus ring is drawn just outside control `name`.
    func showsFocusRing(around name: String, palette: EnigmaPalette) -> Bool {
      guard let frame = frame(of: name), let image = try? EnigmaSnapshot.capture(view),
            let color = try? EnigmaSnapshot.pixel(image, at: CGPoint(x: frame.minX - 2, y: frame.midY)) else {
        return false
      }
      return EnigmaSnapshot.matches(color, palette.accent)
    }

    func shows(_ name: String) -> Bool { marker(name) != nil }

    /// Opens the page's "› Advanced" disclosure.
    func openAdvanced(file: StaticString = #filePath, line: UInt = #line) async throws {
      try await waitForUI("the Advanced disclosure", in: view) { self.shows("Advanced") }
      try press("Advanced", file: file, line: line)
    }

    /// Whether SwiftUI has control `name` enabled, or nil when it isn't shown.
    func isEnabled(_ name: String) -> Bool? { (marker(name) as? TestControlMarker.Marker)?.isEnabled }

    /// Clicks the real control behind a marker with a mouse down and up.
    func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
      let target = try XCTUnwrap(marker(name), "No control \(name)", file: file, line: line)
      let targetWindow = try XCTUnwrap(target.window, file: file, line: line)
      let location = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
      for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: targetWindow.windowNumber, context: nil,
          eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
        targetWindow.sendEvent(event)
      }
    }

    /// The fields people type ordinary text in, top to bottom.
    var plainFields: [NSTextField] {
      func search(_ node: NSView) -> [NSTextField] {
        if let field = node as? NSTextField, field.isEditable, !(field is NSSecureTextField) { return [field] }
        return node.subviews.flatMap(search)
      }
      return search(view)
    }

    var secureFields: [NSSecureTextField] {
      func search(_ node: NSView) -> [NSSecureTextField] {
        if let field = node as? NSSecureTextField { return [field] }
        return node.subviews.flatMap(search)
      }
      return search(view)
    }
  }
  /// System Settings is the one app allowed in front of Enigma: its floating windows drop to the normal
  /// level while it's active and get their own level back when any other app is.
  @MainActor
  func testSystemSettingsIsTheOnlyAppInFrontOfEnigma() {
    let panel = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    panel.level = .floating
    let tourDocument = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    tourDocument.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
    let plain = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let order = SystemSettingsWindowOrder(windows: { [panel, tourDocument, plain] })
    order.applicationActivated(bundleID: "com.apple.finder")
    XCTAssertEqual(panel.level, .floating, "Other apps never come in front")
    order.applicationActivated(bundleID: SystemSettingsWindowOrder.systemSettingsBundleID)
    order.applicationActivated(bundleID: SystemSettingsWindowOrder.systemSettingsBundleID)
    XCTAssertEqual([panel.level, tourDocument.level, plain.level], [.normal, .normal, .normal])
    order.applicationActivated(bundleID: Bundle.main.bundleIdentifier)
    XCTAssertEqual(panel.level, .floating)
    XCTAssertEqual(tourDocument.level.rawValue, NSWindow.Level.floating.rawValue - 1)
    XCTAssertEqual(plain.level, .normal)
    let menu = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    menu.level = .popUpMenu
    SystemSettingsWindowOrder(windows: { [menu] }).applicationActivated(bundleID: SystemSettingsWindowOrder.systemSettingsBundleID)
    XCTAssertEqual(menu.level, .popUpMenu, "Only Enigma's floating windows drop behind System Settings")
  }

  /// Left behind System Settings, the chat window comes forward on the summon shortcut instead of hiding.
  @MainActor
  func testSummonBringsForwardAPanelBehindSystemSettings() throws {
    let view = NSTextField(string: "draft")
    let controller = SpotlightPanelController(contentView: view)
    controller.show()
    defer { controller.hide() }
    let panel = try XCTUnwrap(view.window)
    panel.level = .normal
    let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: false)
    other.makeKeyAndOrderFront(nil)
    defer { other.orderOut(nil) }
    XCTAssertFalse(panel.isKeyWindow)
    controller.toggle()
    XCTAssertTrue(controller.isVisible, "A covered panel comes forward")
    panel.level = .floating
    controller.toggle()
    XCTAssertFalse(controller.isVisible, "In front, the shortcut hides it")
  }
}

/// A panel that can be key even while another app is active, which happens on
/// CI runners mid-run: a plain window then can't be key, and an open menu
/// can't take keyboard focus.
private final class SettingsKeyableTestWindow: NSPanel {
  override var canBecomeKey: Bool { true }
}

private actor SettingsTestEngine: ScriptedLocalEngine {
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { nil }
  func installedModels() async -> [LocalModel] { [] }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.invalidModelFile
  }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

private final class MemorySearchCredentials: WebSearchCredentialStore, @unchecked Sendable {
  private var key: String?
  func apiKey() throws -> String? { key }
  func setAPIKey(_ value: String) throws { key = value }
  func removeAPIKey() throws { key = nil }
}

private struct FailingSearchCredentials: WebSearchCredentialStore {
  struct Failure: LocalizedError {
    var errorDescription: String? { "The keychain refused the Brave key." }
  }
  func apiKey() throws -> String? { nil }
  func setAPIKey(_ value: String) throws { throw Failure() }
  func removeAPIKey() throws {}
}

private struct FailingCloudCredentials: CloudCredentialStore {
  struct Failure: LocalizedError {
    var errorDescription: String? { "The keychain refused the API key." }
  }
  func apiKey(for provider: CloudProviderID) throws -> String? { nil }
  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws { throw Failure() }
  func removeAPIKey(for provider: CloudProviderID) throws { throw Failure() }
}

private final class TransferLog: @unchecked Sendable {
  private let lock = NSLock()
  private var names: [String] = []
  var files: [String] { lock.withLock { names.sorted() } }
  func append(_ name: String) { lock.withLock { names.append(name) } }
}

/// Records what the Local models page asks of the engine. Downloads fail, so nothing installs.
private actor SettingsRecordingEngine: ScriptedLocalEngine {
  private(set) var downloads: [String] = []
  private(set) var selections: [String] = []
  private(set) var deletions: [String] = []
  private var installed: [LocalModel]
  private let selected: LocalModel?

  init(installed: [LocalModel] = [], selected: LocalModel? = nil) {
    self.installed = installed
    self.selected = selected
  }
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { selected }
  func installedModels() async -> [LocalModel] { installed }
  func selectModel(id: String) async throws { selections.append(id) }
  func deleteModel(id: String) async throws {
    deletions.append(id)
    installed.removeAll { $0.id == id }
  }
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    downloads.append(model.id)
    throw LocalInferenceError.invalidModelFile
  }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

@MainActor
private final class MenuHarnessModel: ObservableObject {
  @Published var options = ["A", "B"]
  @Published var selection = "A"
  @Published var offset: CGFloat = 0
  @Published var showsTrigger = true
}

private struct MenuHarness: View {
  @ObservedObject var model: MenuHarnessModel
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if model.showsTrigger {
        EnigmaMenu("Harness", selection: $model.selection,
                   options: model.options.map { EnigmaOption($0, $0) })
          .padding(.top, model.offset)
      }
      Spacer(minLength: 0)
    }
    .padding(40)
    .frame(width: SettingsView.windowSize.width, height: SettingsView.windowSize.height,
           alignment: .topLeading)
    .background(palette.background.color)
    .enigmaMenuHost()
  }
}

/// A bandwidth test that reads 267 GB/s and counts how often it runs.
private final class BandwidthProbeCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0
  private var checkCalls = 0
  var count: Int { lock.withLock { calls } }
  var checks: Int { lock.withLock { checkCalls } }
  func countCheck() { lock.withLock { checkCalls += 1 } }
  func measure() -> Double? {
    lock.withLock { calls += 1 }
    return 267
  }
}
