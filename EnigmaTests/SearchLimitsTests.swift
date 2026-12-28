import XCTest
@testable import Enigma

/// How a reply says that search was limited (R10): the words, once per reply, and only when a
/// service didn't answer. `BlockedSearchAcceptanceTests` blocks the sites themselves.
final class SearchLimitsTests: XCTestCase {
  private func limits(_ services: Set<SearchLimits.Service>, brave: Bool = false, offline: Bool = false) -> SearchLimits {
    var limits = SearchLimits(services)
    limits.hasBraveKey = brave
    limits.isOffline = offline
    return limits
  }

  func testTheLineNamesEachServiceAndWhatToDo() {
    let cases: [(Set<SearchLimits.Service>, Bool, Bool, String)] = [
      ([.duckDuckGo], false, true, "Search was limited: DuckDuckGo wasn’t available. Try again later, or add a Brave key in Settings → Abilities."),
      ([.wikipedia, .googleNews, .duckDuckGo], false, true, "Search was limited: DuckDuckGo, Google News, and Wikipedia weren’t available. Try again later, or add a Brave key in Settings → Abilities."),
      ([.wikipedia], false, true, "Search was limited: Wikipedia wasn’t available. Try again later."),
      ([.openMeteo, .appleMaps], false, true, "Search was limited: Apple Maps and Open-Meteo weren’t available. Try again later."),
      ([.duckDuckGo], true, true, "Search was limited: DuckDuckGo wasn’t available. Try again later."),
      ([.searchSites], false, false, "This reply isn’t based on a search: the search sites weren’t available. Try again later, or add a Brave key in Settings → Abilities."),
      // The sites together cover each of them.
      ([.searchSites, .duckDuckGo, .wikipedia, .openMeteo], false, false, "This reply isn’t based on a search: the search sites and Open-Meteo weren’t available. Try again later, or add a Brave key in Settings → Abilities."),
      ([.brave], true, false, "This reply isn’t based on a search: Brave Search wasn’t available. Try again later, or check your Brave key in Settings → Abilities."),
    ]
    for (services, brave, found, line) in cases {
      XCTAssertEqual(limits(services, brave: brave).line(foundAnything: found), line)
    }
    XCTAssertEqual(limits([.searchSites, .openMeteo], offline: true).line(foundAnything: false),
                   "This reply isn’t based on a search: this Mac isn’t connected to the internet.", "No site is to blame")
  }

  func testOnlyAServiceThatDidNotAnswerIsALimit() {
    for error in [WebSearchError.noResults, .emptyQuery, .contextTooSmall, .missingAPIKey] {
      XCTAssertNil(SearchLimits(error, step: .searching), "\(error)")
    }
    XCTAssertNil(SearchLimits(CancellationError(), step: .checkingWeather))
    XCTAssertNil(SearchLimits(LocationError.unavailable, step: .searching))
    for error in [WebSearchError.rateLimited, .unavailable, .invalidResponse] {
      XCTAssertEqual(SearchLimits(error, step: .searching)?.services, [.searchSites], "\(error)")
    }
    for error in [WebSearchError.braveRateLimited, .braveUnavailable, .braveInvalidResponse, .invalidAPIKey, .requestFailed(500)] {
      XCTAssertEqual(SearchLimits(error, step: .searching)?.services, [.brave], "\(error)")
    }
    XCTAssertEqual(SearchLimits(WeatherLookupError.timedOut, step: .checkingWeather)?.services, [.openMeteo])
    XCTAssertEqual(SearchLimits(URLError(.timedOut), step: .findingPlaces)?.services, [.appleMaps])
  }

  func testAReplySaysItOnceBesideItsOtherLines() throws {
    var activity = AssistantActivity(id: UUID(), line: ReplyNotice(text: "Answered on this Mac.", kind: .chosenHere))
    for _ in 0..<2 {
      activity.apply(.searchLimited(limits([.duckDuckGo])))
      activity.apply(.searchLimited(limits([.wikipedia])))
    }
    activity.apply(.sourcesSelected([WebSearchSource(title: "Page", url: URL(string: "https://example.com")!)]))
    activity.apply(.cutOff("Cut off."))
    activity.apply(.pageNote("Only part of example.com was read."))
    activity.apply(.phase(.completed))
    let limited = "Search was limited: DuckDuckGo and Wikipedia weren’t available. Try again later, or add a Brave key in Settings → Abilities."
    XCTAssertEqual(activity.notice, "Answered on this Mac. Cut off. Only part of example.com was read. " + limited)
    // The words chosen before the reply stay apart, for what counts as announced.
    XCTAssertEqual(activity.line?.text, "Answered on this Mac. Cut off. Only part of example.com was read.")
    // Starting over searches again, and says again only what is true then.
    let again = AssistantActivity(id: UUID(), keeping: activity.searches, line: activity.line)
    XCTAssertEqual(again.notice, activity.line?.text)
    XCTAssertNil(AssistantActivity(id: UUID()).notice)
  }

  func testAFailedStepIsNeverShownAsDone() throws {
    var activity = AssistantActivity(id: UUID())
    for (error, step, search) in [
      (WebSearchError.rateLimited as any Error, AssistantActivity.Phase.searching, SentSearch(text: "swift", service: .searchSites)),
      (WeatherLookupError.unreachable, .checkingWeather, SentSearch(text: "Paris", service: .openMeteo)),
      (PlaceSearchError.unreachable, .findingPlaces, SentSearch(text: "ramen", service: .appleMaps)),
    ] {
      activity.apply(.sent(search))
      activity.apply(.searchLimited(try XCTUnwrap(SearchLimits(error, step: step))))
    }
    var tried = activity
    tried.apply(.phase(.completed))
    XCTAssertEqual(tried.status, "Tried to search the web, tried to check the weather, tried to look up places")
    XCTAssertTrue(tried.notice?.hasPrefix("This reply isn’t based on a search: ") == true)

    // One that worked later did search; the line still names what was missing.
    activity.apply(.used(.searching))
    activity.apply(.phase(.completed))
    XCTAssertEqual(activity.status, "Searched the web, tried to check the weather, tried to look up places")
    XCTAssertTrue(activity.notice?.hasPrefix("Search was limited: ") == true)
  }

  @MainActor
  func testOfflineIsSaidPlainly() async throws {
    let search = OnDeviceSearchTests.Harness([], engineOutcome: .failed).provider()
    let chat = try await LinkTestChat(self, steps: [.call("web_search", #"{"query":"swift news"}"#), .text("I couldn’t search.")],
                                      searchesAutomatically: true, webSearch: search)
    chat.model.isOffline = { true }
    try await chat.ask("What is the latest Swift news?")
    XCTAssertEqual(try chat.reply.activity?.notice, "This reply isn’t based on a search: this Mac isn’t connected to the internet.")
  }

  func testMissingMapsAndEmptySearchesAreNamedToo() async throws {
    func services(_ harness: OnDeviceSearchTests.Harness, _ route: SearchRoute = .web) async -> (Set<SearchLimits.Service>, (any Error)?) {
      let found = LockedBox<[SearchLimits.Service]>()
      var failure: (any Error)?
      do {
        _ = try await harness.provider().search(WebSearchRequest(query: OnDeviceSearchTests.question, route: route, maximumTokens: 2_048)) { event in
          if case .searchLimited(let limits) = event { for service in limits.services { found.append(service) } }
        }
      } catch { failure = error }
      return (Set(found.value), failure)
    }
    let article = OnDeviceSearchTests.article("one", topic: "swift actors")
    let noWikipedia = FakeSearchHTTPClient.Reply.response(status: 200, body: Data(#"{"batchcomplete":""}"#.utf8))
    func harness(_ pages: [(name: String, behavior: FakeExtractor.Behavior)], places: FakePlaces = FakePlaces(),
                 wikipedia: FakeSearchHTTPClient.Reply, outcome: EngineOutcome? = nil) -> OnDeviceSearchTests.Harness {
      let harness = OnDeviceSearchTests.Harness(pages, engineOutcome: outcome)
      harness.places = places
      harness.client.stub(where: { $0.url?.host()?.hasSuffix("wikipedia.org") == true }, wikipedia)
      return harness
    }
    let noMaps = await services(harness([("one", .article(article))], places: FakePlaces(error: URLError(.timedOut)), wikipedia: noWikipedia), .places)
    XCTAssertEqual(noMaps.0, [.appleMaps])
    let noPlaces = await services(harness([("one", .article(article))], wikipedia: noWikipedia), .places)
    XCTAssertEqual(noPlaces.0, [], "Apple Maps answered: there's nothing there")
    let onlyMaps = await services(harness([], places: FakePlaces([testPlace(1)]), wikipedia: noWikipedia, outcome: .blocked), .places)
    XCTAssertEqual(onlyMaps.0, [.searchSites], "The places came without web pages")
    XCTAssertNil(onlyMaps.1)
    // Nothing found, but one site never answered.
    let nothing = await services(harness([], wikipedia: .response(status: 503, body: Data())))
    XCTAssertEqual(nothing.0, [.wikipedia])
    XCTAssertEqual(nothing.1 as? WebSearchError, .noResults)
    let nothingAtAll = await services(harness([], wikipedia: noWikipedia))
    XCTAssertEqual(nothingAtAll.0, [])
  }

  func testAChangedPlaceAnswerIsNotAnUnknownPlace() async throws {
    let client = FakeSearchHTTPClient()
    let geocoder = OpenMeteoGeocoder(client: client, language: "en")
    client.fallback = .response(status: 200, body: Data(#"{"results":[{"name":"Paris","where":[48.8,2.3]}]}"#.utf8))
    do {
      _ = try await geocoder.locate("Paris")
      XCTFail("Nothing in the answer could be read")
    } catch { XCTAssertEqual(error as? WeatherLookupError, .invalidResponse) }
    client.fallback = .response(status: 200, body: Data(#"{"generationtime_ms":0.5}"#.utf8))
    let unknown = try await geocoder.locate("Nowhereville")
    XCTAssertNil(unknown)
  }

  func testTheCardOffersABraveKeyOnlyWithoutOne() {
    let limited = ReplyFailure(WebSearchError.rateLimited)
    XCTAssertEqual(limited.sentence, "Search sites are limiting requests right now.")
    XCTAssertEqual(limited.note, "Try again later, or add a Brave key in Settings → Abilities. Your draft has been kept.")
    XCTAssertEqual(limited.answers, [.tryAgain, .openSearchSettings])
    let unreachable = ReplyFailure(WebSearchError.unavailable, context: .init(isInChat: true))
    XCTAssertEqual(unreachable.note, "Check your connection and try again. If it keeps happening, add a Brave key in Settings → Abilities.")
    let withKey = ReplyFailure(WebSearchError.rateLimited, context: .init(hasBraveKey: true))
    XCTAssertEqual(withKey.note, "Try again shortly. Your draft has been kept.")
    XCTAssertEqual(withKey.answers, [.tryAgain])
  }
}
