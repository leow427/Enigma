import XCTest
@testable import Enigma

/// R10: each search site refuses, challenges, changes its page or doesn't answer, alone and with the
/// others. The person learns that search was limited and what to do, and no reply reads as if it had
/// searched when it hadn't. The real search code runs on a fake network: no site is contacted.
@MainActor
final class BlockedSearchAcceptanceTests: XCTestCase {
  private static let question = "who announced swift actors"

  // MARK: One site at a time

  func testABlockedSiteIsNamedAboveAReplyThatStillHasSources() async throws {
    for (site, name) in [(BlockedWeb.Site.duckDuckGo, "DuckDuckGo"), (.googleNews, "Google News"), (.wikipedia, "Wikipedia")] {
      for block in BlockedWeb.Block.allCases {
        let answer = try await BlockedWeb([site: block]).ask(Self.question)
        XCTAssertFalse(answer.results.isEmpty, "\(site) \(block): the other sites still answer")
        let line = try XCTUnwrap(answer.line, "\(site) \(block): nobody was told")
        XCTAssertTrue(line.contains("Search was limited"), line)
        XCTAssertTrue(line.contains(name), "\(site) \(block): \(line)")
        for other in ["DuckDuckGo", "Google News", "Wikipedia", "Open-Meteo"] where other != name {
          XCTAssertFalse(line.contains(other), "\(site) \(block): \(line)")
        }
        XCTAssertTrue(line.contains("Try again later"), line)
        // A Brave key stands in for the search sites; it isn't worth one for an encyclopedia's article.
        XCTAssertEqual(line.contains("Brave key"), site != .wikipedia, "\(site) \(block): \(line)")
      }
    }
  }

  func testAForecastFromWebPagesSaysTheWeatherServiceDidNotAnswer() async throws {
    for block in BlockedWeb.Block.allCases {
      let answer = try await BlockedWeb([.openMeteo: block]).ask("weather in Paris", route: .weather, place: "Paris")
      XCTAssertFalse(answer.results.isEmpty, "\(block): web pages stand in")
      XCTAssertNil(answer.results.first?.weatherCard, "\(block)")
      let line = try XCTUnwrap(answer.line, "\(block): nobody was told")
      XCTAssertTrue(line.contains("Search was limited") && line.contains("Open-Meteo") && line.contains("Try again later"), line)
      XCTAssertFalse(line.contains("Brave key"), "No key brings the forecast back: \(line)")
    }
  }

  func testNothingIsSaidWhenEverySiteAnswers() async throws {
    let answer = try await BlockedWeb([:]).ask(Self.question)
    XCTAssertFalse(answer.results.isEmpty)
    XCTAssertNil(answer.line)
    let weather = try await BlockedWeb([:]).ask("weather in Paris", route: .weather, place: "Paris")
    XCTAssertNotNil(weather.results.first?.weatherCard)
    XCTAssertNil(weather.line)
    // A site that answers with nothing found isn't blocked.
    let nothing = BlockedWeb([:])
    nothing.stub(.wikipedia, .response(status: 200, body: Data(#"{"batchcomplete":""}"#.utf8)))
    let without = try await nothing.ask(Self.question)
    XCTAssertNil(without.line)
  }

  // MARK: Every site

  /// A model without tools never answers, and the card says what to do.
  func testWithEverySiteBlockedTheQuestionStopsWithWhatToDo() async throws {
    for block in BlockedWeb.Block.allCases {
      let web = BlockedWeb(Dictionary(uniqueKeysWithValues: BlockedWeb.Site.allCases.map { ($0, block) }))
      let chat = try await LinkTestChat(self, isPlain: true, webSearch: web.provider)
      chat.model.submit(Self.question, searchEnabled: true)
      try await chat.finish()
      let answered = chat.asked.filter { !$0.hasPrefix("Turn the question into web search keywords.") }
      XCTAssertTrue(answered.isEmpty, "\(block): the model only wrote the query")
      XCTAssertTrue(chat.model.messages.allSatisfy { $0.role != .assistant }, "\(block)")
      let failure = try XCTUnwrap(chat.model.failure, "\(block)")
      XCTAssertTrue(failure.sentence.contains("Search sites"), failure.spoken)
      XCTAssertTrue(failure.spoken.contains("Brave key") && failure.spoken.contains("Settings → Abilities"), "\(block): \(failure.spoken)")
      XCTAssertTrue(failure.answers.contains(.tryAgain) && failure.answers.contains(.openSearchSettings), "\(block)")
    }
  }

  /// A model with tools goes on after a failed search, so the reply itself has to say so.
  func testAReplyThatCouldNotSearchNeverReadsAsIfItHad() async throws {
    for block in [BlockedWeb.Block.refusal, .changedLayout] {
      let web = BlockedWeb(Dictionary(uniqueKeysWithValues: BlockedWeb.Site.allCases.map { ($0, block) }))
      let chat = try await LinkTestChat(self, steps: [
        .call("web_search", #"{"query":"\#(Self.question)"}"#), .call("get_weather", #"{"place":"Paris"}"#), .text("Paris is sunny."),
      ], searchesAutomatically: true, webSearch: web.provider)
      chat.model.weatherLookup = OpenMeteoWeather(client: web.client)
      chat.model.weatherGeocoder = OpenMeteoGeocoder(client: web.client)
      try await chat.ask("What did they announce, and is it sunny in Paris?")

      let results = await chat.toolResults()
      XCTAssertEqual(results.count, 2)
      for result in results {
        XCTAssertFalse(result.contains("draft"), "The model has no draft: \(result)")
        XCTAssertTrue(result.localizedCaseInsensitiveContains("say"), "The model is told to say so: \(result)")
      }
      let activity = try XCTUnwrap(chat.reply.activity)
      let line = try XCTUnwrap(activity.notice, "\(block)")
      XCTAssertTrue(line.contains("isn’t based on a search"), line)
      XCTAssertTrue(line.contains("Open-Meteo") && line.contains("Brave key"), line)
      XCTAssertEqual(line.components(separatedBy: "Try again later").count, 2, "Said once: \(line)")
      // What was sent is still listed, and the line over it doesn't claim more.
      XCTAssertTrue(activity.showsStatus)
      XCTAssertFalse(activity.searches.isEmpty)
      XCTAssertFalse(activity.status.contains("Searched") || activity.status.contains("Checked the weather"), activity.status)
      XCTAssertNil(try chat.reply.searchSources)
    }
  }

  func testAReplyWithPartOfASearchSaysItWasLimited() async throws {
    let web = BlockedWeb([.duckDuckGo: .challenge])
    let withTools = try await LinkTestChat(self, steps: [.call("web_search", #"{"query":"\#(Self.question)"}"#), .text("Apple did.")],
                                           searchesAutomatically: true, webSearch: web.provider)
    try await withTools.ask("Who made that announcement?")
    let without = try await LinkTestChat(self, isPlain: true, webSearch: BlockedWeb([.duckDuckGo: .challenge]).provider)
    without.model.submit(Self.question, searchEnabled: true)
    try await without.finish()
    for chat in [withTools, without] {
      let line = try XCTUnwrap(chat.reply.activity?.notice)
      XCTAssertTrue(line.contains("Search was limited") && line.contains("DuckDuckGo"), line)
      XCTAssertFalse(try XCTUnwrap(chat.reply.searchSources).isEmpty)
    }
  }

  // MARK: Brave

  /// With a key saved there's nothing to add: the line names Brave, or doesn't offer a key.
  func testABraveKeyIsNotOfferedToSomeoneWhoHasOne() async throws {
    let failing = try await LinkTestChat(self, steps: [.call("web_search", #"{"query":"swift actors"}"#), .text("Apple did.")],
                                         searchesAutomatically: true, webSearch: BlockedWeb([:]).provider, brave: FailingSearch(error: .rateLimited))
    try await failing.ask("Who made that announcement?")
    let line = try XCTUnwrap(failing.reply.activity?.notice)
    XCTAssertTrue(line.contains("isn’t based on a search") && line.contains("Brave Search"), line)
    XCTAssertFalse(line.contains("add a Brave key"), line)

    // Weather stays with Open-Meteo, and its stand-in with the search sites.
    let web = BlockedWeb([.openMeteo: .refusal, .googleNews: .refusal])
    let weather = try await LinkTestChat(self, isPlain: true, webSearch: web.provider, brave: FailingSearch(error: .rateLimited))
    weather.model.submit("What is the weather forecast in Paris?", searchEnabled: true)
    try await weather.finish()
    let limited = try XCTUnwrap(weather.reply.activity?.notice)
    XCTAssertTrue(limited.contains("Open-Meteo"), limited)
    XCTAssertFalse(limited.contains("add a Brave key"), limited)
  }
}

private struct FailingSearch: WebSearchProvider {
  let error: WebSearchError
  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] { throw error }
}

/// The search sites as they usually answer, with some of them blocked.
@MainActor
final class BlockedWeb {
  enum Site: CaseIterable { case duckDuckGo, googleNews, wikipedia, openMeteo }
  enum Block: CaseIterable { case refusal, challenge, changedLayout, timeout }

  struct Answer {
    let results: [WebSearchResult]
    /// The line above a reply with these results.
    let line: String?
  }

  let client = FakeSearchHTTPClient()

  init(_ blocks: [Site: Block]) {
    client.fallback = .response(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html><body>page</body></html>".utf8))
    stub(.duckDuckGo, .response(status: 200, body: SearchFixture.data("duckduckgo-results.html")))
    stub(.googleNews, .response(status: 200, body: SearchFixture.data("google-news.xml")))
    stub(.wikipedia, .response(status: 200, body: Data(#"{"batchcomplete":"","query":{"pages":{"1":{"title":"Swift actors","extract":"Swift actors were announced by Apple in 2021 to keep shared state safe."}}}}"#.utf8)))
    stub(.openMeteo, .response(status: 200, body: SearchFixture.data("open-meteo-chicago.json")))
    client.stub(where: { $0.url?.host() == "geocoding-api.open-meteo.com" }, .response(status: 200, body: SearchFixture.data("open-meteo-geocoding-paris.json")))
    for (site, block) in blocks { stub(site, Self.reply(site, block)) }
  }

  func stub(_ site: Site, _ reply: FakeSearchHTTPClient.Reply) {
    client.stub(where: { request in
      let host = request.url?.host() ?? ""
      return switch site {
      case .duckDuckGo: host.hasSuffix("duckduckgo.com")
      case .googleNews: host == "news.google.com"
      case .wikipedia: host.hasSuffix("wikipedia.org")
      case .openMeteo: host.hasSuffix("open-meteo.com")
      }
    }, reply)
  }

  private static func reply(_ site: Site, _ block: Block) -> FakeSearchHTTPClient.Reply {
    switch (block, site) {
    case (.refusal, _): .response(status: site == .openMeteo ? 429 : 403, body: Data("Forbidden".utf8))
    case (.challenge, .duckDuckGo): .response(status: 200, body: SearchFixture.data("duckduckgo-blocked.html"))
    case (.challenge, _): .response(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html><body><form>Before you continue, show that you’re not a robot</form></body></html>".utf8))
    case (.changedLayout, .duckDuckGo): .response(status: 200, body: Data(SearchFixture.changedDuckDuckGoPage.utf8))
    case (.changedLayout, .googleNews): .response(status: 200, body: Data("<?xml version=\"1.0\"?><feed><entry><title>News</title></entry></feed>".utf8))
    case (.changedLayout, .wikipedia): .response(status: 200, body: Data(#"{"answer":{"articles":[]}}"#.utf8))
    case (.changedLayout, .openMeteo): .response(status: 200, body: Data(#"{"results":[{"name":"Paris","latitude":"north"}],"now":{"temperature":12}}"#.utf8))
    case (.timeout, _): .hang
    }
  }

  var provider: OnDeviceSearchProvider {
    let quality = SourceQualityFixture.quality()
    let article = OnDeviceSearchTests.article("actors", topic: "swift actors")
    let extractor = FakeExtractor(Dictionary(uniqueKeysWithValues:
      ["docs.swift.org", "developer.apple.com", "www.hackingwithswift.com"].map { ($0, .article(article)) }))
    return OnDeviceSearchProvider(
      sites: SearchSiteRunner(engines: [.duckDuckGo: DuckDuckGoEngine()], wikipedia: WikipediaSearch(), client: client,
                              health: EngineHealth(), log: RecordingSearchLog()),
      reader: PageReader(client: client, networkGuard: NetworkGuard(resolver: FakeHostResolver()), isBlocked: { quality.isBlocked($0) }),
      extractor: extractor, quality: { quality }, preferredLanguages: { ["en-US"] },
      places: FakePlaces(error: URLError(.notConnectedToInternet)), weather: OpenMeteoWeather(client: client),
      geocoder: OpenMeteoGeocoder(client: client), units: { .us },
      extras: ExtraSearchSources(facts: WikidataFacts(), news: GoogleNewsSearch(), client: client))
  }

  func ask(_ query: String, route: SearchRoute = .web, place: String? = nil) async throws -> Answer {
    let events = LockedBox<[AssistantActivityEvent]>()
    let request = WebSearchRequest(query: query, route: route, namedPlace: place, maximumTokens: WebSearchLimits.evidenceTokens)
    let results = try await provider.search(request) { events.append($0) }
    var activity = AssistantActivity(id: UUID())
    for event in events.value { activity.apply(event) }
    activity.apply(.sourcesSelected(results.map(\.source)))
    return Answer(results: results, line: activity.notice)
  }
}
