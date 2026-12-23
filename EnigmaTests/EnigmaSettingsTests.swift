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
  @MainActor private static let tall = CGSize(width: SettingsView.windowSize.width, height: 3000)

  // MARK: Mac capabilities

  @MainActor
  func testHardwareDetailsNameCPUsAndMetal() {
    var hardware = LocalHardwareProfile(physicalMemory: 16 * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Fixture chip", device: "Fixture Mac", cpuCount: 10, performanceCPUCount: 4,
      availableDiskBytes: 200 * gib, metalRecommendedWorkingSet: 12 * gib, metalMaximumBufferLength: 8 * gib,
      lowPowerMode: false)
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware),
                   "10 CPUs, Metal, \((12 * gib).formatted(.byteCount(style: .memory))) Metal working set, memory bandwidth not measured")
    XCTAssertEqual(LocalModelSettingsLogic.hardwareSummary(hardware),
                   "Fixture chip, \(hardware.inferenceMemoryBudget.formatted(.byteCount(style: .memory))) for models, \((200 * gib).formatted(.byteCount(style: .file))) free")
    hardware.measuredBandwidth = 267.4
    hardware.metalRecommendedWorkingSet = nil
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware), "10 CPUs, Metal, 267 GB/s memory bandwidth")
    hardware.hasMetal = false
    XCTAssertEqual(LocalModelSettingsLogic.hardwareDetails(hardware), "10 CPUs, CPU inference, 267 GB/s memory bandwidth")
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
                   "The area below the title bar is 880 × 720")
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
      // Opened cards reach 15 pt into the 40 pt margins.
      let left = SettingsView.navigationWidth + 20
      let right = size.width - 20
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
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("General", in: host.view) { host.shows("Settings page General") }
    // An old page's place, and something only its opened row shows.
    let places: [(SettingsView.SettingsDestination, String)] = [
      (.cloud, "In the cloud"), (.local, "On this Mac"), (.selection, SelectionEditingSettings.privateChatsTitle),
      (.files, "Save folder"), (.approvals, "What you always allow"), (.general, "Show the sidebar"),
    ]
    for (destination, shown) in places {
      NotificationCenter.default.post(name: .settingsDestinationRequested, object: destination)
      // The page before it goes, then only the requested page is left.
      try await waitForUI("only the \(destination) page", in: host.view) {
        host.shows(shown) && SettingsPage.allCases.allSatisfy { host.shows("Settings page \($0.title)") == ($0 == destination.page) }
      }
    }
    NotificationCenter.default.post(name: .settingsDestinationRequested, object: "not a destination")
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(host.shows("Settings page General"), "Other objects are ignored")
  }

  func testSettingsDetailsUseTheUIFont() {
    XCTAssertEqual(EnigmaTypography.detail(11.5, settings: true), EnigmaTypography.ui(11.5))
    XCTAssertEqual(EnigmaTypography.detail(11.5, settings: false), EnigmaTypography.mono(11.5))
  }

  /// Each account is one row, and opening it shows how to sign in, in one card at a time.
  @MainActor
  func testCloudSignInIsOneRowPerPlan() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("every kind of account", in: host.view) {
      ["ChatGPT", "Claude", "Free models", "API keys"].allSatisfy(host.shows)
    }
    XCTAssertFalse(host.shows("Already signed in?"))
    try await host.open("ChatGPT", showing: "Already signed in?")
    try await host.open("API keys", showing: "Add OpenAI API key")
    XCTAssertFalse(host.shows("Already signed in?"), "One card at a time")
    XCTAssertEqual(ChatGPTConnectionControls.info.contains("Codex allowance"), true)
    XCTAssertEqual(ClaudeCodeConnectionControls.info.contains("claude auth logout"), true)
  }

  /// The model menu's Advanced settings… opens the account in use at its model; Cloud alone opens nothing.
  @MainActor
  func testAdvancedSettingsOpensTheAccountInUse() async throws {
    typealias Request = SettingsView.SettingsRequest
    XCTAssertEqual(SettingsView.SettingsDestination.requested(Request(destination: .cloud, opensAdvanced: true)), .cloud)
    XCTAssertTrue(SettingsView.SettingsDestination.opensAdvanced(Request(destination: .cloud, opensAdvanced: true)))
    XCTAssertFalse(SettingsView.SettingsDestination.opensAdvanced(SettingsView.SettingsDestination.cloud))
    let fixture = try await Fixture(test: self, cloudCredentials: ScreenTestCredentialStore(keys: [.openAI: "key"]))
    fixture.cloud.preferredProvider = .openAI
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    NotificationCenter.default.post(name: .settingsDestinationRequested, object: SettingsView.SettingsDestination.cloud)
    try await waitForUI("the accounts", in: host.view) { host.shows("API keys") }
    XCTAssertFalse(host.shows("Model ID"))
    NotificationCenter.default.post(name: .settingsDestinationRequested,
                                    object: Request(destination: .cloud, opensAdvanced: true))
    try await waitForUI("the account in use, open at its model", in: host.view) {
      host.shows("Model ID") && host.shows("Landed on Model")
    }
  }

  /// Search goes word by word, so plurals, hyphens and the words people use find the setting itself.
  func testSettingsSearchFindsWhatPeopleType() {
    let expected: [String: String] = [
      "api keys": "API keys", "keys": "API keys", "keychain": "API keys", "model id": "Cloud model", "preferred model": "Cloud model",
      "thinking capacity": "Thinking", "sign in": "ChatGPT", "brave search": "Search with Brave instead",
      "double tap": "Double-tap speed", "hotkeys": "Open or hide Enigma", "theme": "How Enigma looks",
      "accessibility": "Accessibility", "local models": "On this Mac", "cloud and search": "In the cloud", "gpt": "ChatGPT",
      "context size": "Chat memory", "messages": "Read and send your texts", "  Accessibility ": "Accessibility",
    ]
    for (query, title) in expected { XCTAssertEqual(SettingsEntry.matches(query).first?.title, title, query) }
  }

  func testSettingsSearchFindsWordsFromInsideARow() {
    XCTAssertEqual(SettingsEntry.matches("brave").map(\.title), ["Search with Brave instead"])
    XCTAssertEqual(SettingsEntry.matches("brave").first?.row, .search, "It opens the row it's in")
    XCTAssertTrue(SettingsEntry.matches("api key").contains { $0.row == .apiKeys })
    for nothing in ["zzz", "", "  "] { XCTAssertTrue(SettingsEntry.matches(nothing).isEmpty, nothing) }
  }

  func testSettingsSearchFindsRowsByTheirTitles() {
    XCTAssertEqual(SettingsEntry.matches("sideb").map(\.title), ["Show the sidebar"])
    XCTAssertEqual(SettingsEntry.matches("blocked").map(\.title), ["Blocked sites"])
    XCTAssertEqual(SettingsEntry.matches("e").count, SettingsEntry.limit, "Never a longer list than that")
    XCTAssertEqual(SettingsEntry.matches("bonsai", models: [("b", "Bonsai 2 9B")]).map(\.row), [.model("b")])
    XCTAssertEqual(Set(SettingsEntry.all.map(\.title)).count, SettingsEntry.all.count, "Each title once: it's the entry's ID")
  }

  /// Every line the search offers is on its page under that title, or choosing it would land nowhere.
  @MainActor
  func testEveryRowTheSearchOffersIsOnItsPage() async throws {
    let (fixture, host) = try await contextSizeHost(cloudCredentials: ScreenTestCredentialStore(keys: [.openAI: "key"]))
    fixture.cloud.preferredProvider = .openAI
    for entry in SettingsEntry.all {
      try await search(entry.title, in: host)
      try await waitForUI("\(entry.title) found", in: host.view) { host.shows("Found \(entry.title)") }
      try host.press("Found \(entry.title)")
      // An API key's models have no thinking to choose, so that one lands on the model.
      let target = entry.title == "Thinking" ? "Model" : entry.target
      try await waitForUI("\(entry.title) on \(entry.page.title)", in: host.view) {
        host.shows("Settings page \(entry.page.title)") && host.shows("Landed on \(target)")
      }
    }
  }

  @MainActor
  func testChoosingAFoundRowOpensItsPageAndRowAndLightsIt() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await search("blocked", in: host)
    try await waitForUI("the setting, with its page", in: host.view) { host.shows("Found Blocked sites") }
    try await clickTestControl("Found Blocked sites", in: host.view)
    try await waitForUI("the setting, inside its row", in: host.view) {
      host.shows("Settings page Abilities") && host.shows("Blocked sites") && host.shows("Landed on Blocked sites")
    }
    try await waitForUI("its light gone", in: host.view) { !host.shows("Landed on Blocked sites") }
    // Closed by hand, the row opens again for the next setting found in it.
    try await clickTestControl("Search the web and find places", in: host.view)
    try await waitForUI("the row closed", in: host.view) { !host.shows("Blocked sites") }
    try await clickTestControl("Found Blocked sites", in: host.view)
    try await waitForUI("the setting again", in: host.view) { host.shows("Landed on Blocked sites") }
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
    try await waitForUI("rows found", in: host.view) { host.shows("Found Check for updates once a day") }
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
    let messages = [KeyboardShortcutsHelp.searchNote, ScreenUploadConsent.lasts,
                    WebSearchError.missingAPIKey.localizedDescription, WebSearchError.invalidAPIKey.localizedDescription,
                    CloudProviderError.missingAPIKey(.openAI).localizedDescription]
    for message in messages {
      for old in ["Cloud and search", "Local models", "Search and maps", "On this Mac", "Permissions", "Advanced"] {
        XCTAssertFalse(message.contains(old), message)
      }
    }
  }

  /// The places other parts of the app open by name.
  func testSettingsPagesKeepTheirNamesAndOrder() {
    typealias Destination = SettingsView.SettingsDestination
    XCTAssertEqual(Destination.allCases.map(\.rawValue),
      ["general", "shortcuts", "local", "cloud", "search", "selection", "screen", "files", "messages", "permissions", "approvals", "about"])
  }

  @MainActor
  func testNavigationClickSelectsAPage() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.general).enigmaTheme(.paper), test: self)
    try await waitForUI("the navigation", in: host.view) { host.shows("Settings section Abilities") }
    try host.press("Settings section Abilities")
    try await waitForUI("the Abilities page", in: host.view) { host.shows("Settings page Abilities") }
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
    try host.press("Show the sidebar switch")
    try await waitForUI("the sidebar switch", in: host.view) { fixture.start.showsSidebar }

    XCTAssertEqual(fixture.start.summonOpens, .panel, "A new question opens in the panel unless this says otherwise")
    try host.press("Open Enigma as: The full window")
    try await waitForUI("the window chosen", in: host.view) { fixture.start.summonOpens == .window }
    XCTAssertEqual(StartPreferences(defaults: fixture.defaults).summonOpens, .window)

    try host.press("Settings section Models")
    try await waitForUI("the question", in: host.view) { host.shows("New chats: Cloud") }
    try host.press("New chats: Cloud")
    try await waitForUI("Cloud chosen", in: host.view) { fixture.start.mode == .cloud }
    XCTAssertEqual(StartPreferences(defaults: fixture.defaults).mode, .cloud)
  }

  @MainActor
  func testRecognizeCommandsSwitchIsOffByDefaultAndSavesOn() async throws {
    let fixture = try await Fixture(test: self)
    let defaults = try emptyAppDefaults()
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper),
                    size: Self.tall, test: self)
    let control = "\(AbilitiesSettingsPage.inferCommandsTitle) switch"
    try await waitForUI("the recognize switch", in: host.view) { host.shows(control) }
    XCTAssertNil(defaults.object(forKey: ComposerIntent.inferCommandsKey), "Off by default, with nothing saved")
    XCTAssertFalse(ComposerIntent.infersCommandsByDefault)
    try host.press(control)
    try await waitForUI("recognition on", in: host.view) {
      defaults.object(forKey: ComposerIntent.inferCommandsKey) as? Bool == true
    }
    try host.press(control)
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
    try await waitForUI("the switch", in: host.view) { host.shows("Put edits straight back") }
    XCTAssertFalse(host.shows("Turn on Screen Recording"), "The open row is about selections only")
    try host.press("Put edits straight back switch")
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
    try await host.open("API keys", showing: "Add OpenAI API key")
    XCTAssertTrue(host.secureFields.isEmpty, "No field until it's asked for")
    try await host.open("Add OpenAI API key", showing: "Save OpenAI API key")
    try await type("  sk-test-key ", intoFieldAt: 0, of: host)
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
    let defaults = try emptyAppDefaults()
    var speed: Double { defaults.object(forKey: SelectionShortcutMonitor.intervalKey) as? Double ?? 0.35 }
    let host = Host(fixture.settings(.shortcuts).enigmaTheme(.paper), test: self)
    let trigger = "Tap speed"
    try await host.open("More for selected text", showing: trigger)
    func open() async throws {
      try await waitForUI("the trigger", in: host.view) { host.shows(trigger) }
      try host.press(trigger)
      try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Relaxed") }
      try await waitForOpenMenuToTakeFocus(in: host.view)
    }
    func assertClosedWithFocusOnTrigger(_ how: String) async throws {
      try await waitForUI("the menu to close after \(how)", in: host.view) { !host.shows("Menu item Relaxed") }
      try await waitForUI("focus back on the trigger after \(how)", in: host.view) {
        host.showsFocusRing(around: trigger, palette: .paper)
      }
    }
    XCTAssertEqual(speed, 0.35)

    try await open()
    try host.key(125, "\u{F701}")  // ↓ from Normal to Relaxed
    try host.key(36, "\r")
    try await waitForUI("Return to pick Relaxed", in: host.view) { speed == 0.5 }
    try await assertClosedWithFocusOnTrigger("Return")

    try await open()
    try host.key(126, "\u{F700}")  // ↑ from Relaxed to Normal
    try host.key(49, " ")
    try await waitForUI("Space to pick Normal", in: host.view) { speed == 0.35 }
    try await assertClosedWithFocusOnTrigger("Space")

    try await open()
    try host.key(125, "\u{F701}")
    try host.key(53, "\u{1B}")
    try await assertClosedWithFocusOnTrigger("Escape")
    XCTAssertEqual(speed, 0.35, "Escape picks nothing")

    try await open()
    try host.press("Menu item Fast")
    try await waitForUI("a click to pick Fast", in: host.view) { speed == 0.25 }
    try await assertClosedWithFocusOnTrigger("an item click")

    try await open()
    try host.press("Settings page Shortcuts")
    try await assertClosedWithFocusOnTrigger("a click outside")
    XCTAssertEqual(speed, 0.25)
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

  // MARK: F35 CP2: Chat memory, in the card of the model in use

  /// Gemma 4 31B on the fixture's 32 GB Mac: 16K is over the comfortable line, 32K over the budget.
  @MainActor
  private func contextSizeHost(saved: LocalContextWindowPreference? = nil,
                               cloudCredentials: any CloudCredentialStore = ScreenTestCredentialStore()) async throws -> (Fixture, Host) {
    let descriptor = try XCTUnwrap(WiderCatalogue.models.first { $0.id == "gemma-4-31b-iq3_xxs" })
    let model = LocalModel(id: descriptor.id, displayName: descriptor.displayName,
                           fileURL: URL(fileURLWithPath: "/tmp/m.gguf"), catalogDescriptor: descriptor)
    let fixture = try await Fixture(test: self, cloudCredentials: cloudCredentials,
                                    engine: SettingsRecordingEngine(installed: [model], selected: model))
    await fixture.chat.refreshInstalledModel()
    let defaults = try emptyAppDefaults()
    if let saved { defaults.set(saved.rawValue, forKey: LocalContextWindowPreference.key) }
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper),
                    size: Self.tall, test: self)
    return (fixture, host)
  }

  private static let memoryMenu = "Chat memory size"

  /// Opens the model in use, where Chat memory is.
  @MainActor
  private func openModelInUse(_ fixture: Fixture, in host: Host) async throws {
    try await host.open(try XCTUnwrap(fixture.chat.installedModel).displayName, showing: Self.memoryMenu)
  }

  /// Picks a size in the Chat memory menu, as a person would.
  @MainActor
  private func chooseMemory(_ preference: LocalContextWindowPreference, in host: Host) async throws {
    let item = "Menu item \(preference.title)"
    try host.press(Self.memoryMenu)
    try await waitForUI("the sizes", in: host.view) { host.shows(item) }
    try host.press(item)
    try await waitForUI("the menu to close", in: host.view) { !host.shows(item) }
  }

  @MainActor
  func testChatMemoryShowsOnlyForTheModelInUse() async throws {
    let (fixture, host) = try await contextSizeHost()
    try await waitForUI("the page", in: host.view) { host.shows("On this Mac") }
    XCTAssertFalse(host.shows(Self.memoryMenu))
    try await openModelInUse(fixture, in: host)
    XCTAssertTrue(host.shows(LocalContextSizeRow.title))
    XCTAssertEqual(LocalContextSizeRow.title, "Chat memory")
    XCTAssertEqual(LocalContextSizeRow.detail,
                   "Larger remembers more of a long chat, uses more memory and answers a little slower.")
    XCTAssertEqual(LocalContextWindowPreference.allCases.map(\.accessibilityLabel),
                   ["Smaller, 4,096 tokens", "Automatic", "Larger, 16,384 tokens", "Max, 32,768 tokens"])
    XCTAssertEqual(LocalContextSizeRow.options(model: nil, hardware: nil).compactMap(\.accessibilityLabel),
                   LocalContextWindowPreference.allCases.map(\.accessibilityLabel))
    try host.press(Self.memoryMenu)
    try await waitForUI("every size", in: host.view) {
      LocalContextWindowPreference.allCases.allSatisfy { host.shows("Menu item \($0.title)") }
    }
    // A size this Mac's memory rules out is disabled.
    XCTAssertEqual(host.isEnabled("Menu item Max (32K)"), false)
    XCTAssertEqual(host.isEnabled("Menu item Larger (16K)"), true)
    XCTAssertEqual(host.isEnabled("Menu item Smaller (4K)"), false, "Too small for a screenshot")
    // Another model's card has no chat memory: only the one in use runs.
    try host.key(53, "\u{1B}")
    let other = try XCTUnwrap(LocalModelManagerSection.listed(advisor: fixture.advisor, chat: fixture.chat).last)
    try await host.open(other.name, showing: "Facts \(other.name)")
    XCTAssertFalse(host.shows(Self.memoryMenu))
  }

  @MainActor
  func testContextSizeWarnsBeforeAnUncomfortableSize() async throws {
    let (fixture, host) = try await contextSizeHost()
    try await openModelInUse(fixture, in: host)
    try await chooseMemory(.larger, in: host)
    try await waitForUI("the warning", in: host.view) { host.shows("Use It") }
    XCTAssertEqual(LocalContextSizeRow.warning, "This size may not fit in this Mac's memory alongside other apps. Use it anyway?")
    XCTAssertTrue(host.shows("Cancel"))
    XCTAssertNil(EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key), "Nothing applies before the answer")
    try host.press("Cancel")
    try await waitForUI("the warning gone", in: host.view) { !host.shows("Use It") }
    XCTAssertNil(EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key))
    try await chooseMemory(.larger, in: host)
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
    try await chooseMemory(.automatic, in: host)
    try await waitForUI("Automatic saved", in: host.view) {
      EnigmaStorage.defaults.string(forKey: LocalContextWindowPreference.key) == "automatic"
    }
    XCTAssertFalse(host.shows("Use It"))
  }

  /// The preset is global: a model selected after it was chosen is asked before it runs over the line.
  @MainActor
  func testContextSizeAsksAgainForAModelNotYetAnswered() async throws {
    let (fixture, host) = try await contextSizeHost(saved: .larger)
    try await openModelInUse(fixture, in: host)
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
    let (fixture, host) = try await contextSizeHost(saved: .larger)
    try await openModelInUse(fixture, in: host)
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
    let (fixture, host) = try await contextSizeHost(saved: .maximum)
    try await openModelInUse(fixture, in: host)
    try await waitForUI("the note", in: host.view) { host.shows("Chat memory ruled out") }
    XCTAssertEqual(LocalContextSizeRow.ruledOutNote(.maximum),
                   "This model can't use Max (32K) on this Mac, so it runs at Automatic.")
    XCTAssertFalse(host.shows("Use It"))
  }

  @MainActor
  func testAnOpenModelRendersInPaperAndInk() async throws {
    let (fixture, _) = try await contextSizeHost()
    let size = SettingsView.windowSize
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      let host = Host(fixture.settings(.local, size: size).enigmaTheme(appearance), size: size, test: self)
      try await openModelInUse(fixture, in: host)
      let image = try EnigmaSnapshot.capture(host.view)
      try assertPixel(image, at: CGPoint(x: SettingsView.navigationWidth + 12, y: size.height / 2),
                      is: palette.background, "\(appearance)")
      // The card is a lighter surface that reaches past the lines around it.
      let row = try XCTUnwrap(host.frame(of: Self.memoryMenu))
      try assertPixel(image, at: CGPoint(x: SettingsView.navigationWidth + SettingsView.pagePadding - 8, y: row.midY),
                      is: palette.surface, "\(appearance) card")
      host.close()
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
    let listed = LocalModelManagerSection.listed(advisor: fixture.advisor, chat: fixture.chat)
    XCTAssertEqual(listed.first?.id, recommended.id, "The one to pick comes first")
    XCTAssertEqual(Set(listed.map(\.id)).count, listed.count, "Each model once")
    for shown in listed.map(\.name) + ["On this Mac", "Use your own model file", "This Mac"] {
      XCTAssertTrue(host.shows(shown), shown)
    }
    for gone in ["For this Mac", "All models", "Check performance", "Hardware details", "Check this Mac", "Facts \(recommended.model.displayName)",
                 "Detect Mac capabilities", "Refresh recommendations", "Download files", "Lightweight", "Models for other memory sizes"] {
      XCTAssertFalse(host.shows(gone), gone)
    }
    try await host.open(recommended.model.displayName, showing: "Facts \(recommended.model.displayName)")
    try await host.open("This Mac", showing: "Hardware details")
  }

  @MainActor
  func testCheckThisMacRemeasuresBandwidth() async throws {
    let fixture = try await Fixture(test: self)
    // The page checks this Mac as it appears, even when the advisor has already started. That check
    // turns the button off, so wait for it to have run and ended, not only for the button to look on.
    await fixture.advisor.start(installedModels: [], presentOnboarding: false)
    let checks = fixture.probe.checks
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.open("This Mac", showing: "Check this Mac")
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
    let package = "\(size), by \(model.maker), \(model.license). Can see images, change files and send messages."
    XCTAssertEqual(facts(.excellent), "About 26 tokens a second. Fits this Mac well. \(package)")
    XCTAssertEqual(facts(.good, measured: true), "Measured at 26 tokens a second. Fits this Mac. \(package)")
    XCTAssertEqual(facts(.slow), "About 26 tokens a second. May be slow on this Mac. \(package)")
    for fit in [LocalModelFit.memory, .disk, .unsupported] { XCTAssertEqual(facts(fit), package) }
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
    let listed = LocalModelManagerSection.listed(advisor: fixture.advisor, chat: fixture.chat)
    XCTAssertEqual(listed.first?.id, installed.id)
    XCTAssertEqual(listed.filter { $0.id == installed.id }.count, 1)
    let host = Host(fixture.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.open(installed.displayName, showing: "Delete \(installed.displayName)")
    XCTAssertTrue(host.shows("Facts \(installed.displayName)"))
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
    try await host.open("Google Gemma 4 12B", showing: "Delete Google Gemma 4 12B")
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
    try await waitForUI("the 8 GB picks", in: host.view) { host.shows("This Mac") }
    XCTAssertFalse(host.shows("Small model cloud note"))
    let large = try await Fixture(test: self)
    let largeHost = Host(large.settings(.local, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("the picks", in: largeHost.view) { largeHost.shows("This Mac") }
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
    // copy shows Update.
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

    try await host.open(name, showing: "Delete \(name)")
    try await waitForUI("the selection to settle", in: host.view) { !fixture.chat.isBusy }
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
    try await waitForUI("the row", in: host.view) { host.shows("Claude") }
    XCTAssertFalse(host.shows("Anthropic API key note"), "Out of the way until it's needed")
    // What a failed check found shows on the row even while it's closed.
    await fixture.cloud.checkClaudeCodeSignIn()
    let check = try XCTUnwrap(fixture.cloud.claudeCodeCheck)
    let problem = SignInCheckResult.message(check, product: "Claude Code", lookedIn: fixture.cloud.claudeCodeLookedIn).1
    try await waitForUI("what's wrong", in: host.view) { host.shows(problem) }
    try await host.open("Claude", showing: "Anthropic API key note")
  }

  @MainActor
  func testFailedKeySaveShowsTheSameErrorAndKeepsTheKey() async throws {
    let fixture = try await Fixture(test: self, cloudCredentials: FailingCloudCredentials())
    let host = Host(fixture.settings(.cloud, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await host.open("API keys", showing: "Add OpenAI API key")
    try await host.open("Add OpenAI API key", showing: "Save OpenAI API key")
    let field = try await type("sk-test-key", intoFieldAt: 0, of: host)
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
    try await host.open("API keys", showing: "Test OpenAI API connection")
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
    try await host.open("Add Brave key", showing: "Save Brave key")
    let field = try await type("brave-key", intoFieldAt: 0, of: host)
    try host.press("Save Brave key")
    let message = FailingSearchCredentials.Failure().localizedDescription
    try await waitForUI("the error line", in: host.view) { host.shows(message) }
    XCTAssertEqual(field.stringValue, "brave-key")
    XCTAssertFalse(host.shows("key saved"))
    XCTAssertFalse(fixture.search.hasAPIKey, "On-device search stays in use")
  }

  /// CP8 (Task 8.3, D133): the web search card's text, and the Brave row as an optional extra.
  @MainActor
  func testWebSearchSectionText() async throws {
    typealias Section = WebSearchSettingsSection
    XCTAssertEqual(Section.automaticSubtitle, "When a question needs fresh information. Off, only /search does.")
    XCTAssertTrue(Section.braveSubtitle.contains("your own") && Section.braveSubtitle.contains("bills you") && Section.braveSubtitle.contains("Keychain"))
    XCTAssertEqual(Section.blockedTitle, "Blocked sites")
    XCTAssertTrue(Section.blockedEmptyNote.contains("Never use this site"), "Names the button that blocks one")
    XCTAssertTrue(Section.sitesNote.hasPrefix("No account needed."))
    XCTAssertTrue(Section.sitesNote.contains("DuckDuckGo") && Section.sitesNote.contains("Wikipedia"))
    XCTAssertFalse(Section.sitesNote.contains("Mojeek") || Section.sitesNote.contains("Startpage"),
                   "Only the sites the lineup kept")
    let fixture = try await Fixture(test: self)
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    for text in [Section.automaticTitle, Section.locationTitle, Section.braveTitle, "Add Brave key", "Blocked sites", "No blocked sites"] {
      try await waitForUI(text, in: host.view) { host.shows(text) }
    }
    XCTAssertFalse(host.shows("key saved"))
    var key = "brave-key"
    XCTAssertNil(fixture.search.saveAPIKey(from: &key))
    try await waitForUI("the key saved", in: host.view) { host.shows("key saved") && host.shows("Remove Brave key") }
  }

  /// CP8 (Tasks 8.3, 8.5b): one row per blocked site, Remove unblocks it, and the list notes
  /// that cloud models' own search is only asked to avoid them.
  @MainActor
  func testBlockedSitesListAndRemove() async throws {
    let fixture = try await Fixture(test: self)
    fixture.search.block(URL(string: "https://example.com/a")!)
    fixture.search.block(URL(string: "https://www.sample.org/b")!)
    let host = Host(fixture.settings(.search, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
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
    struct Denied: Error {}
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccess(check: { throw Denied() }), false)
    XCTAssertNil(MessagesPermissionStatus.fullDiskAccess(check: { throw MessagesError.databaseMissing }))
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccess(check: {}), true)
    XCTAssertEqual(MessagesPermissionStatus.fullDiskAccessDetail(nil), "Messages has no history on this Mac yet.")
    XCTAssertTrue(MessagesPermissionStatus.fullDiskAccessDetail(false).hasPrefix("Required to read"))
    XCTAssertEqual(MessagesPrivacyPane.automation.settingsButtonTitle, "Open Automation Settings…")
  }

  /// A permission that's off has Turn on… wherever it matters: on Privacy, and on the ability it keeps from working.
  @MainActor
  func testAMissingPermissionCanBeTurnedOnWhereItMatters() async throws {
    let fixture = try await Fixture(test: self)
    fixture.granted = [.accessibility, .contacts]
    fixture.permissions.refresh()
    let host = Host(fixture.settings(.permissions, size: Self.tall).enigmaTheme(.paper), size: Self.tall, test: self)
    try await waitForUI("Turn on… for each that's off", in: host.view) {
      host.shows("Turn on Screen Recording") && host.shows("Turn on Full Disk Access")
    }
    XCTAssertFalse(host.shows("Turn on Accessibility"))
    XCTAssertFalse(host.shows("Turn on Contacts"))
    let missing = try XCTUnwrap(host.frame(of: "Full Disk Access")), working = try XCTUnwrap(host.frame(of: "Accessibility"))
    XCTAssertLessThan(missing.minY, working.minY, "The ones that keep something from working come first")
    try host.press("Settings section Abilities")
    try await waitForUI("the same on its ability", in: host.view) {
      host.shows("Settings page Abilities") && host.shows("Turn on Screen Recording") && host.shows("Turn on Full Disk Access")
    }
    fixture.granted.insert(.screenRecording)
    fixture.permissions.refresh()
    try await waitForUI("the screen ready", in: host.view) { !host.shows("Turn on Screen Recording") }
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
    XCTAssertEqual(CloudModelRows.compatibilityStatus(.unsupported), .attention)
    XCTAssertEqual(CloudModelRows.compatibilityStatus(.compatible), .on)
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

  /// An open menu, opened by a real click. `SettingsSnapshotTests` draws the pages.
  @MainActor
  func testSaveMenuScreenshot() async throws {
    let folder = try EnigmaSnapshot.directory()
    let fixture = try await Fixture(test: self)
    for appearance in [EnigmaAppearance.paper, .ink] {
      let host = Host(fixture.settings(.shortcuts).enigmaTheme(appearance), test: self)
      try await host.open("More for selected text", showing: "Tap speed")
      try host.press("Tap speed")
      try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Fast") }
      try await Task.sleep(for: .milliseconds(400))
      try EnigmaSnapshot.write(host.view, to: folder, name: "settings-menu-\(appearance.rawValue)")
      host.close()
    }
  }

  // MARK: Helpers

  /// The window applies a change on the main queue's next turn.
  @MainActor
  private func mainQueueTurn() async {
    await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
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
    field.currentEditor()?.selectAll(nil)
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
  fileprivate final class Fixture {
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
    /// What macOS has let the fixture do. `permissions.refresh()` after changing it.
    var granted: Set<MacPermission> = []
    private(set) lazy var permissions = MacPermissionState { [unowned self] in granted.contains($0) }
    /// Counts the hardware checks and the bandwidth tests; each test reads 267 GB/s.
    let probe = BandwidthProbeCounter()

    init(test: XCTestCase, cloudCredentials: any CloudCredentialStore = ScreenTestCredentialStore(),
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
                  size: CGSize = SettingsView.windowSize, opensAdvanced: Bool = false,
                  openRow: SettingsRowID? = nil) -> SettingsView {
      SettingsView(settings: cloud, appearance: appearance ?? self.appearance, initialDestination: destination,
                         advisor: advisor, chat: chat, search: search, screen: screen,
                         startPreferences: start, selectionEditing: selection, location: location,
                         updater: updater, permissions: self.permissions, size: size, opensAdvanced: opensAdvanced,
                         openRow: openRow)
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

    /// Presses a row or button that opens something, and waits for what it opens.
    func open(_ name: String, showing shown: String, file: StaticString = #filePath, line: UInt = #line) async throws {
      try await waitForUI(name, in: view, file: file, line: line) { self.shows(name) }
      try press(name, file: file, line: line)
      try await waitForUI("\(shown), from \(name)", in: view, file: file, line: line) { self.shows(shown) }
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
    controller.summon()
    XCTAssertTrue(controller.isVisible, "A covered panel comes forward")
    panel.level = .floating
    controller.summon()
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

private extension XCTestCase {
  @MainActor
  func makeDefaults() throws -> UserDefaults {
    let name = "EnigmaSettingsTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    return defaults
  }

  func hardware(memory: Int, bandwidth: Double? = nil) -> LocalHardwareProfile {
    let gib = LocalHardwareProfile.gib
    return LocalHardwareProfile(physicalMemory: Int64(memory) * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Apple M3 Pro", device: "MacBook Pro", cpuCount: 12, performanceCPUCount: 6,
      availableDiskBytes: 212 * gib, metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 * gib,
      lowPowerMode: false, measuredBandwidth: bandwidth)
  }

  func installedModel(for assessment: LocalModelAssessment) -> LocalModel {
    let descriptor = assessment.model
    let file = URL(fileURLWithPath: "/tmp/enigma-settings-fixture.gguf")
    return LocalModel(id: assessment.id, displayName: descriptor.displayName, fileURL: file,
      catalogDescriptor: descriptor, visionConfiguration: LocalVisionConfiguration(projectorURL: file,
        serverExecutableURL: URL(fileURLWithPath: "/bin/echo"), contextWindow: descriptor.recommendedContextSize,
        packageRevision: descriptor.packageRevision))
  }
}

/// What the pages do as things change around them, on real pages. Shows no window.
@MainActor
final class SettingsPageTests: XCTestCase {
  /// `view` laid out in a window that is never shown.
  private func host<Content: View>(_ view: Content, size: CGSize = CGSize(width: SettingsView.windowSize.width, height: 2000)) -> NSView {
    let host = NSHostingView(rootView: view.enigmaTheme(.paper).transaction { $0.disablesAnimations = true })
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    addTeardownBlock { @MainActor in window.contentView = nil }
    return host
  }

  private func fieldTexts(in view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(fieldTexts)
  }

  func testTheWindowFitsThePages() async throws {
    _ = try emptyAppDefaults()
    let fixture = try await EnigmaSettingsTests.Fixture(test: self)
    let controller = SettingsWindowController(contentView: SettingsWindowController.hostingView(fixture.settings()), appearance: fixture.appearance)
    let window = try XCTUnwrap(controller.window)
    addTeardownBlock { @MainActor in window.contentView = nil }
    XCTAssertEqual(window.contentLayoutRect.size, SettingsView.windowSize)
    XCTAssertEqual(window.maxSize.width, SettingsView.windowSize.width)
  }

  /// The model's lines belong to the account in use, so they go when another is chosen. That isn't typing its ID.
  func testChoosingAnotherAccountLeavesItsModelAlone() async throws {
    let fixture = try await EnigmaSettingsTests.Fixture(test: self,
      cloudCredentials: ScreenTestCredentialStore(keys: [.openAI: "one", .anthropic: "two"]))
    let cloud = fixture.cloud
    cloud.preferredProvider = .anthropic
    cloud.chooseModel("claude-opus-5-6")
    cloud.preferredProvider = .openAI
    cloud.chooseModel("gpt-5.6-luna")
    let view = host(fixture.settings(.cloud, size: CGSize(width: SettingsView.windowSize.width, height: 2000), openRow: .apiKeys))
    try await waitForUI("OpenAI's model", in: view) { fieldTexts(in: view).contains("gpt-5.6-luna") }
    cloud.preferredProvider = .anthropic
    // OpenAI's lines close a turn or more after the account changes, and save what they hold as they do.
    try await Task.sleep(for: .milliseconds(500))
    try await waitForUI("one account's lines", in: view) { fieldTexts(in: view).contains(cloud.preferredModelID) }
    XCTAssertEqual(cloud.preferredModelID, "claude-opus-5-6")
    XCTAssertEqual(CloudPreferencesStore(defaults: fixture.defaults).preferredModel(for: .openAI), "gpt-5.6-luna")
  }

  private final class OpenRow: ObservableObject {
    @Published var id: SettingsRowID?
    init(_ id: SettingsRowID?) { self.id = id }
  }

  private struct Shortcuts: View {
    @ObservedObject var row: OpenRow
    let recorder: ShortcutRecorder
    var body: some View { ShortcutEditor(recorder: recorder).environment(\.settingsOpenRow, $row.id) }
  }

  /// A recorder takes every key in the window, so it never runs with its line out of sight.
  func testClosingOrChangingTheOpenLineStopsRecording() async throws {
    let store = ShortcutStore(defaults: try makeDefaults())
    let recorder = ShortcutRecorder(store: store)
    addTeardownBlock { @MainActor in recorder.stop() }
    for next in [nil, SettingsRowID.moreForSelection] {
      let row = OpenRow(.commandShortcuts)
      let view = host(Shortcuts(row: row, recorder: recorder))
      recorder.start(.command(.edit), in: view.window)
      XCTAssertTrue(store.isRecording)
      row.id = next
      try await waitForUI("recording to stop", in: view) { recorder.recording == nil }
      XCTAssertFalse(store.isRecording)
    }
  }

  /// An installed copy that needs an update still works, so the update's limits aren't its own.
  func testAnOutdatedCopyIsDescribedByItself() throws {
    var full = hardware(memory: 32)
    full.availableDiskBytes = 1_000_000_000
    let model = try XCTUnwrap(LocalModelManifest.bundled.models.first { $0.displayName == "Bonsai 2 9B" })
    var stale = installedModel(for: LocalModelSelector.assess(model, hardware: hardware(memory: 32)))
    stale.visionConfiguration?.packageRevision = "old"
    XCTAssertTrue(model.requiresUpdate(stale))
    let recommendations = LocalModelSelector.select(manifest: .bundled, hardware: full)
    let listed = try XCTUnwrap(LocalModelSettingsLogic.listed(recommendations, installed: [stale], activeID: stale.id).first)
    XCTAssertEqual(listed.id, stale.id)
    XCTAssertNil(listed.assessment, "The newer package's fit isn't this copy's")
    let update = try XCTUnwrap(listed.update)
    XCTAssertEqual(update.fit, .disk)
    let problem = try XCTUnwrap(LocalModelManagerSection.problem(listed, isInUse: true))
    XCTAssertTrue(problem.text.hasPrefix("Its update can’t be installed yet."), problem.text)
    // One that reads only text says so first, whatever its update needs.
    var textOnly = stale
    textOnly.visionConfiguration = nil
    let old = try XCTUnwrap(LocalModelSettingsLogic.listed(recommendations, installed: [textOnly], activeID: stale.id).first)
    XCTAssertEqual(LocalModelManagerSection.problem(old, isInUse: true)?.text.hasPrefix("Reads only the text in pictures"), true)
    XCTAssertTrue(LocalModelSettingsLogic.abilities(of: textOnly).hasPrefix("Reads only the text in pictures."))
    // With room, the copy and its update have nothing wrong; once current, the catalogue describes it.
    let roomy = LocalModelSelector.select(manifest: .bundled, hardware: hardware(memory: 32))
    let fine = try XCTUnwrap(LocalModelSettingsLogic.listed(roomy, installed: [stale], activeID: stale.id).first)
    XCTAssertNotNil(fine.update)
    XCTAssertNil(LocalModelManagerSection.problem(fine, isInUse: true))
    let current = installedModel(for: LocalModelSelector.assess(model, hardware: hardware(memory: 32)))
    let same = try XCTUnwrap(LocalModelSettingsLogic.listed(roomy, installed: [current], activeID: current.id).first)
    XCTAssertNotNil(same.assessment)
    XCTAssertNil(same.update)
  }

  /// The backup shortcut is in a line that starts closed, so the line says when another app has it.
  func testAFailedBackupShortcutShowsOnItsClosedLine() {
    XCTAssertNil(ShortcutEditor.backupProblem([ShortcutAction.summon.id]))
    XCTAssertEqual(ShortcutEditor.backupProblem([ShortcutStore.selectionBackupID])?.text, ShortcutEditor.backupFailureNote)
  }

  /// Claude's sign-in is Claude Code's own, so with no other account to choose, Settings has a way to stop using it.
  func testClaudeCanBePutDownWhenItIsTheOnlyAccount() async throws {
    let credentials = ScreenTestCredentialStore()
    let fixture = try await EnigmaSettingsTests.Fixture(test: self, cloudCredentials: credentials)
    let cloud = fixture.cloud
    CloudPreferencesStore(defaults: fixture.defaults).setIsSignedIn(true, to: .claudeCode)
    cloud.preferredProvider = .claudeCode
    XCTAssertTrue(cloud.canStopUsingClaude)
    cloud.stopUsingClaude()
    XCTAssertFalse(cloud.hasCloudAccess(for: cloud.preferredProvider), "Nothing goes to a cloud model")
    XCTAssertNil(cloud.autoCloudConfiguration())
    XCTAssertTrue(cloud.hasCloudAccess(for: .claudeCode), "Still signed in, so Use brings it back")
    XCTAssertFalse(cloud.canStopUsingClaude)
    cloud.preferredProvider = .claudeCode
    try cloud.saveAPIKey("key", for: .openAI)
    cloud.preferredProvider = .claudeCode
    XCTAssertFalse(cloud.canStopUsingClaude, "The other account has Use")
  }
}

/// Every page whole, and every row that opens, in light and dark, for the docs and for looking at.
/// Shows no window. Written only when `ENIGMA_SNAPSHOT_DIR` is set.
@MainActor
final class SettingsSnapshotTests: XCTestCase {
  /// The row open on each page, and how tall the page is then.
  private typealias Shot = (name: String, page: SettingsView.SettingsDestination, row: SettingsRowID?, height: CGFloat)

  func testSavePagesAndOpenRows() async throws {
    let folder = try EnigmaSnapshot.directory()
    _ = try emptyAppDefaults()
    let model = try XCTUnwrap(LocalModelManifest.bundled.models.first { $0.displayName == "Bonsai 2 9B" })
    let installed = installedModel(for: LocalModelSelector.assess(model, hardware: hardware(memory: 32)))
    let transport = ScreenTestTransport(dataHandler: { _ in
      CloudDataResponse(data: Data(#"{"data":[{"id":"gpt-5.6-luna"},{"id":"gpt-5.6-sol"}]}"#.utf8), statusCode: 200)
    })
    let fixture = try await EnigmaSettingsTests.Fixture(test: self, cloudCredentials: ScreenTestCredentialStore(keys: [.openAI: "key"]),
      transport: transport, engine: SettingsRecordingEngine(installed: [installed], selected: installed))
    await fixture.chat.refreshInstalledModel()
    fixture.cloud.preferredProvider = .openAI
    let listed = await fixture.cloud.refreshModelsQuietly(for: .openAI)
    XCTAssertTrue(listed)
    fixture.granted = [.accessibility, .fullDiskAccess, .contacts]
    fixture.permissions.refresh()
    fixture.search.block(URL(string: "https://example.com/a")!)
    let normal = SettingsView.windowSize.height
    // Abilities by itself names a row it doesn't have.
    try await save([
      ("general", .general, nil, normal), ("models", .local, nil, 1000), ("abilities", .files, .thisMac, normal),
      ("privacy", .permissions, nil, 1130), ("shortcuts", .shortcuts, nil, 940), ("about", .about, nil, normal),
      ("models-in-use", .local, .model(model.id), 1500), ("models-own-file", .local, .ownModel, 1400),
      ("models-this-mac", .local, .thisMac, 1400), ("models-chatgpt", .cloud, .chatGPT, 1500), ("models-claude", .cloud, .claude, 1600),
      ("models-free", .cloud, .freeModels, 1500), ("models-api-keys", .cloud, .apiKeys, 1400),
      ("abilities-search", .search, nil, 940), ("abilities-selection", .selection, nil, 900), ("abilities-screen", .screen, nil, 900),
      ("abilities-files", .files, nil, 900), ("abilities-messages", .messages, nil, 1100),
      ("shortcuts-selection", .shortcuts, .moreForSelection, 1200), ("shortcuts-commands", .shortcuts, .commandShortcuts, 1900),
    ], fixture, to: folder)
  }

  /// A new Mac: no model, no account and no permission. Then Privacy with ChatGPT answering everything.
  func testSaveNothingSetUp() async throws {
    let folder = try EnigmaSnapshot.directory()
    _ = try emptyAppDefaults()
    let fixture = try await EnigmaSettingsTests.Fixture(test: self, cloudCredentials: ScreenTestCredentialStore())
    fixture.granted = []
    fixture.permissions.refresh()
    try await save([("new-models", .local, nil, 1000), ("new-abilities", .files, .thisMac, SettingsView.windowSize.height),
                    ("new-privacy", .permissions, nil, 1130)], fixture, to: folder)
    CloudPreferencesStore(defaults: fixture.defaults).setIsSignedIn(true, to: .chatGPT)
    fixture.cloud.preferredProvider = .chatGPT
    fixture.start.mode = .cloud
    try await save([("chatgpt-privacy", .permissions, nil, 1130)], fixture, to: folder)
  }

  private func save(_ shots: [Shot], _ fixture: EnigmaSettingsTests.Fixture, to folder: URL) async throws {
    var views: [(name: String, view: NSView, window: NSWindow)] = []
    for appearance in [EnigmaAppearance.paper, .ink] {
      let look = EnigmaAppearancePreference(defaults: try makeDefaults())
      look.appearance = appearance
      for shot in shots {
        let size = CGSize(width: SettingsView.windowSize.width, height: shot.height)
        let view = NSHostingView(rootView: fixture.settings(shot.page, appearance: look, size: size, openRow: shot.row).enigmaTheme(appearance))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        views.append(("settings-\(shot.name)-\(appearance.rawValue)", view, window))
      }
    }
    // Past the pages' own checks, and the light on the line each opened at.
    try await waitForUI("the checks to finish") { !fixture.advisor.isDetecting }
    try await Task.sleep(for: .seconds(2))
    for shot in views {
      try EnigmaSnapshot.write(shot.view, to: folder, name: shot.name)
      shot.window.contentView = nil
    }
  }
}
