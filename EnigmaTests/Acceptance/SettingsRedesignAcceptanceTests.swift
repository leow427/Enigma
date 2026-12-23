import XCTest
@testable import Enigma

/// What the approved Settings design (`docs/design/settings-redesign/`) promises, without a window.
/// `EnigmaSettingsTests` presses the same pages in one.
@MainActor
final class SettingsRedesignAcceptanceTests: XCTestCase {
  // MARK: Six pages

  func testSettingsHasSixPages() {
    XCTAssertEqual(SettingsPage.allCases.map(\.title), ["General", "Models", "Abilities", "Privacy", "Shortcuts", "About"])
  }

  /// A button or message that names an old page still opens the right place.
  func testEveryOldPageOpensItsNewPlace() {
    let places: [(SettingsView.SettingsDestination, SettingsPage, SettingsRowID?)] = [
      (.general, .general, nil), (.shortcuts, .shortcuts, nil), (.local, .models, nil), (.cloud, .models, nil),
      (.search, .abilities, .search), (.selection, .abilities, .selection), (.screen, .abilities, .screen),
      (.files, .abilities, .files), (.messages, .abilities, .messages),
      (.permissions, .privacy, nil), (.approvals, .privacy, nil), (.about, .about, nil),
    ]
    XCTAssertEqual(places.count, SettingsView.SettingsDestination.allCases.count)
    for (destination, page, row) in places {
      XCTAssertEqual(destination.page, page, "\(destination)")
      XCTAssertEqual(destination.row, row, "\(destination)")
    }
  }

  // MARK: One row open at a time

  func testOpeningARowClosesTheOneBefore() {
    var place = SettingsPlace()
    place.page = .abilities
    place.toggle(.search)
    XCTAssertEqual(place.openRow, .search)
    place.toggle(.screen)
    XCTAssertEqual(place.openRow, .screen)
    place.toggle(.screen)
    XCTAssertNil(place.openRow)
  }

  func testAPageKeepsItsOpenRowWhileYouLookAtAnother() {
    var place = SettingsPlace()
    place.page = .abilities
    place.toggle(.files)
    place.page = .models
    XCTAssertNil(place.openRow)
    place.page = .abilities
    XCTAssertEqual(place.openRow, .files)
  }

  // MARK: Search lands on the setting

  func testSearchFindsASettingByTheWordsPeopleUse() {
    let cases: [(String, String, SettingsPage)] = [
      ("theme", "How Enigma looks", .general), ("dark", "How Enigma looks", .general),
      ("start mode", "Who should answer new chats?", .models), ("api keys", "API keys", .models),
      ("context size", "Chat memory", .models), ("gguf", "Use your own model file", .models),
      ("brave", "Search with Brave instead", .abilities), ("screenshots", "Ask about what’s on your screen", .abilities),
      ("upload", "Let cloud models see pictures", .abilities),
      ("accessibility", "Accessibility", .privacy), ("double tap", "Double-tap speed", .shortcuts),
      ("updates", "Check for updates once a day", .about),
    ]
    for (words, title, page) in cases {
      let found = SettingsEntry.matches(words)
      XCTAssertEqual(found.first?.title, title, words)
      XCTAssertEqual(found.first?.page, page, words)
    }
    XCTAssertTrue(SettingsEntry.matches("zebra").isEmpty)
  }

  /// Every message that sends people to a page of Settings names one that exists.
  func testMessagesNamePagesThatExist() throws {
    let titles = Set(SettingsPage.allCases.map(\.title))
    var named = 0
    for (file, text) in try EnigmaIconTests.appSources() {
      for match in text.matches(of: /(System )?Settings → (\w+)/) where match.1 == nil {
        named += 1
        XCTAssertTrue(titles.contains(String(match.2)), "\(file): \(match.0)")
      }
    }
    XCTAssertGreaterThan(named, 20)
    for (file, text) in try EnigmaIconTests.appSources() {
      XCTAssertFalse(text.contains("Screen settings"), "\(file) names a page that is gone")
    }
  }

  // MARK: What leaves this Mac

  private func routes(_ mode: ChatMode, hasLocal: Bool = true, cloud: String? = "ChatGPT", autoUsesCloud: Bool = true) -> SettingsRoutes {
    SettingsRoutes(answers: SettingsAnswers(mode: mode, localModel: hasLocal ? "Bonsai 2 9B" : nil, cloud: cloud, autoUsesCloud: autoUsesCloud))
  }

  func testQuestionsFollowWhoAnswersNewChats() {
    XCTAssertEqual(routes(.local).questions.way, .stays)
    XCTAssertEqual(routes(.auto).questions.way, .goes)
    XCTAssertEqual(routes(.auto).questions.to, "ChatGPT")
    XCTAssertTrue(routes(.auto).questions.note.contains("The rest stays here"))
    XCTAssertEqual(routes(.cloud).questions.way, .goes)
    XCTAssertTrue(routes(.cloud).questions.note.hasPrefix("Every question"))
  }

  /// The drawing never says words stay when they'd go, or go when nothing can answer there.
  func testQuestionsAreTrueWithoutAModelOrAnAccount() {
    XCTAssertTrue(routes(.auto, hasLocal: false).questions.note.hasPrefix("Every question"), "No model here, so all of them go")
    XCTAssertEqual(routes(.auto, cloud: nil, autoUsesCloud: false).questions.way, .stays)
    XCTAssertEqual(routes(.auto, autoUsesCloud: false).questions.way, .stays, "Free models kept out of Auto")
    XCTAssertEqual(routes(.cloud, cloud: nil, autoUsesCloud: false).questions.way, .stays)
  }

  func testPicturesSayWhetherACloudModelSeesThem() {
    var routes = routes(.auto)
    XCTAssertEqual(routes.pictures.way, .asks, "Until you have answered, Enigma asks")
    routes.hasAnsweredPictures = true
    XCTAssertEqual(routes.pictures.way, .stays)
    routes.picturesAllowed = true
    XCTAssertEqual(routes.pictures.way, .goes)
  }

  func testLocationAndSearchesFollowTheirSwitches() {
    var routes = routes(.auto)
    XCTAssertEqual(routes.location.way, .stays)
    routes.macOSAsksForLocation = true
    XCTAssertEqual(routes.location.way, .asks, "Switched on, macOS still asks first")
    routes.locationAllowed = true
    XCTAssertEqual(routes.location.way, .goes)
    XCTAssertEqual(routes.searches.way, .goes, "Automatic search starts on")
    for site in ["DuckDuckGo", "Wikipedia", "Wikidata", "Google News"] {
      XCTAssertTrue(WebSearchSettingsSection.sitesNote.contains(site), site)
      XCTAssertTrue(routes.searches.note.contains(site), "Privacy names every site that gets the words: \(site)")
    }
    routes.usesBrave = true
    XCTAssertTrue(routes.searches.note.contains("Brave"))
    XCTAssertFalse(routes.searches.note.contains("DuckDuckGo"))
    routes.searchesAutomatically = false
    XCTAssertEqual(routes.searches.way, .asks)
    XCTAssertTrue(routes.searches.note.contains("/search or /maps"), "Both turn searching on for one message")
  }

  /// ChatGPT and Claude search on their own servers, so the search sites and Brave aren't who gets those words.
  func testSearchesNameTheAccountThatSearchesItself() {
    for account in ["ChatGPT", "Claude Code"] {
      for usesBrave in [false, true] {
        for mode in ChatMode.allCases {
          var routes = routes(mode, cloud: account)
          routes.usesBrave = usesBrave
          XCTAssertTrue(routes.searches.note.contains("\(account) uses its own search"), "\(account), \(mode)")
          XCTAssertTrue(routes.searches.note.contains(usesBrave ? "Brave" : "DuckDuckGo"), "Still used by models on this Mac")
          XCTAssertEqual(routes.searches.to, mode == .cloud ? account : "search sites")
        }
      }
    }
    for account in ["OpenAI", "Anthropic", "Gemini", "Free models", nil] {
      let searches = routes(.cloud, cloud: account).searches
      XCTAssertFalse(searches.note.contains("its own search"), account ?? "no account")
      XCTAssertEqual(searches.to, "search sites", account ?? "no account")
    }
  }

  func testMessagesAndFilesAskFirst() {
    XCTAssertEqual(routes(.auto).messages.way, .asks)
    var always = routes(.auto)
    always.hasAlwaysAllowed = true
    for routes in [routes(.auto), always] {
      XCTAssertTrue(routes.messages.note.contains("names, numbers and times without asking"), "Only the text of messages asks first")
    }
    XCTAssertEqual(routes(.auto).files.way, .asks)
    XCTAssertEqual(routes(.cloud).files.way, .goes, "In Cloud with ChatGPT, attached files go to Codex when you send")
    XCTAssertEqual(routes(.cloud, cloud: "Claude Code").files.way, .asks)
  }

  // MARK: The sidebar says how each page is set

  func testTheModelsLineNamesWhoAnswers() {
    XCTAssertEqual(SettingsAnswers(mode: .auto, localModel: "Bonsai 2 9B", cloud: "ChatGPT", autoUsesCloud: true).line, "Auto: Bonsai 2 9B, ChatGPT")
    XCTAssertEqual(SettingsAnswers(mode: .local, localModel: "Bonsai 2 9B", cloud: "ChatGPT", autoUsesCloud: true).line, "Local: Bonsai 2 9B")
    XCTAssertEqual(SettingsAnswers(mode: .local, localModel: nil, cloud: nil, autoUsesCloud: false).line, "Local: no model yet")
    XCTAssertEqual(SettingsAnswers(mode: .cloud, localModel: nil, cloud: nil, autoUsesCloud: false).line, "Cloud: no account yet")
    XCTAssertEqual(SettingsAnswers(mode: .auto, localModel: nil, cloud: nil, autoUsesCloud: false).line, "Auto: nothing to answer yet")
  }

  func testTheAbilitiesLineCountsWhatIsReady() {
    XCTAssertEqual(SettingsAbility.line(ready: 5), "All five are ready")
    XCTAssertEqual(SettingsAbility.line(ready: 4), "4 of 5 are ready")
    var granted: Set<MacPermission> = [.accessibility, .fullDiskAccess]
    let permissions = MacPermissionState { granted.contains($0) }
    XCTAssertEqual(SettingsAbility.allCases.filter { $0.missing(permissions) == nil }.count, 4)
    XCTAssertEqual(SettingsAbility.screen.missing(permissions), .screenRecording)
    granted.insert(.screenRecording)
    permissions.refresh()
    XCTAssertNil(SettingsAbility.screen.missing(permissions))
  }
}
