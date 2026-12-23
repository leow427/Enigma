import XCTest
@testable import Enigma

/// `OnDeviceSearchProvider` on the web route (F29 CP5): sites, ranking, reading within the window,
/// checks, passages and the snippet fallback. Everything is faked: no network, no WebKit.
final class OnDeviceSearchTests: XCTestCase {
  static let question = "solar panel cost"
  static let now = Date(timeIntervalSince1970: 1_793_000_000)

  // MARK: Fixtures

  /// A page of distinct English prose about `topic`, so it passes the checks and doesn't
  /// near-duplicate another page.
  static func prose(_ name: String, topic: String = question, paragraphs: Int = 4) -> [ArticleBlock] {
    (0..<paragraphs).map { paragraph in
      ArticleBlock(kind: .paragraph, text: (0..<3).map { sentence in
        // The name every few words keeps each page's 5-word shingles its own.
        "Writer \(name) explains \(name) note \(paragraph * 3 + sentence) that \(name) the \(topic) \(name) changed for \(name) households across \(name) the region."
      }.joined(separator: " "))
    }
  }

  static func article(_ name: String, topic: String = question, paragraphs: Int = 4, siteName: String? = nil,
                      published: Date? = nil, modified: Date? = nil) -> ExtractedArticle {
    ExtractedArticle(title: "Article \(name)", siteName: siteName, published: published,
                     modified: modified, blocks: prose(name, topic: topic, paragraphs: paragraphs), isReaderable: true)
  }

  static let wall = ExtractedArticle(title: "Subscribe", siteName: nil, published: nil,
    blocks: [ArticleBlock(kind: .paragraph, text: "Subscribe to continue reading this story about solar panels.")],
    isReaderable: false)

  static func host(_ name: String) -> String { "\(name).example" }
  static func url(_ name: String) -> URL { URL(string: "https://\(host(name))/page")! }

  static func result(_ name: String, position: Int) -> EngineResult {
    EngineResult(title: "Title \(name)", url: url(name), snippet: "Snippet \(name) about solar panel cost.",
                 position: position, engine: .duckDuckGo)
  }

  /// Keeps the trace events of one search, in the order they were recorded.
  final class SearchTraceRecorder: SearchTracing, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [SearchTraceEvent] = []
    private var sites: [String: String] = [:]

    func record(_ event: SearchTraceEvent) {
      lock.lock()
      defer { lock.unlock() }
      recorded.append(event)
    }

    private var recordedSteps: [String: (milliseconds: Int, outcome: String)] = [:]

    func recordSites(_ outcomes: [String: String]) {
      lock.lock()
      defer { lock.unlock() }
      sites.merge(outcomes) { $1 }
    }

    func recordStep(_ step: String, milliseconds: Int, outcome: String) {
      lock.lock()
      defer { lock.unlock() }
      recordedSteps[step] = (milliseconds, outcome)
    }

    /// Each helper step's time and outcome, as "<outcome>:<milliseconds>".
    var steps: [String: String] {
      lock.lock()
      defer { lock.unlock() }
      return recordedSteps.mapValues { "\($0.outcome):\($0.milliseconds)" }
    }

    var siteOutcomes: [String: String] {
      lock.lock()
      defer { lock.unlock() }
      return sites
    }

    var events: [SearchTraceEvent] {
      lock.lock()
      defer { lock.unlock() }
      return recorded
    }
  }

  final class Harness: @unchecked Sendable {
    let client = FakeSearchHTTPClient()
    let clock = ManualClock()
    let extractor: FakeExtractor
    let engine: RecordingEngine
    var quality = SourceQualityFixture.quality()
    var resolver = FakeHostResolver()
    let health = EngineHealth()
    let activity = LockedEvents()
    var places = FakePlaces(error: URLError(.notConnectedToInternet))
    var weather = FakeWeather(error: URLError(.notConnectedToInternet))
    var geocoder = FakeGeocoder(error: URLError(.notConnectedToInternet))

    /// `pages` in search order: each is read, then extracted with its behavior.
    init(_ pages: [(name: String, behavior: FakeExtractor.Behavior)], engineOutcome: EngineOutcome? = nil,
         recent: [String]? = nil) {
      extractor = FakeExtractor(Dictionary(uniqueKeysWithValues: pages.map { (OnDeviceSearchTests.host($0.name), $0.behavior) }))
      let results = pages.enumerated().map { OnDeviceSearchTests.result($0.element.name, position: $0.offset + 1) }
      let all = engineOutcome ?? (results.isEmpty ? .noResults : .results(results))
      let dated = recent.map { names in EngineOutcome.results(results.filter { result in names.contains { $0 == result.url.host()?.components(separatedBy: ".").first } }) }
      engine = RecordingEngine(dated ?? all, undated: all)
      for page in pages {
        let host = OnDeviceSearchTests.host(page.name)
        client.stub(where: { $0.url?.host == host }, .response(status: 200, headers: ["Content-Type": "text/html"],
                                                               body: Data("<html><body>\(page.name)</body></html>".utf8)))
      }
    }

    func provider(trace: (any SearchTracing)? = nil) -> OnDeviceSearchProvider {
      let quality = self.quality
      let sites = SearchSiteRunner(engines: [.duckDuckGo: engine], wikipedia: WikipediaSearch(), client: client,
                                   health: health, log: RecordingSearchLog())
      let reader = PageReader(client: client, networkGuard: NetworkGuard(resolver: resolver),
                              isBlocked: { quality.isBlocked($0) })
      return OnDeviceSearchProvider(sites: sites, reader: reader, extractor: extractor, quality: { quality },
                                    preferredLanguages: { ["en-US"] }, clock: clock, now: { OnDeviceSearchTests.now },
                                    places: places, weather: weather, geocoder: geocoder, units: { .us }, trace: trace)
    }

    func search(_ query: String = OnDeviceSearchTests.question, route: SearchRoute = .web, recency: SearchRecency? = nil,
                city: String? = nil, coordinate: SearchCoordinate? = nil, distanceOrigin: SearchCoordinate? = nil,
                namedPlace: String? = nil, weatherDays: WeatherDays = .today,
                maximumTokens: Int = WebSearchLimits.evidenceTokens) async throws -> [WebSearchResult] {
      var request = WebSearchRequest(query: query, route: route, city: city, coordinate: coordinate, namedPlace: namedPlace,
                                     recency: recency, maximumTokens: maximumTokens)
      request.distanceOrigin = distanceOrigin
      request.weatherDays = weatherDays
      let events = activity
      return try await provider().search(request) { events.append($0) }
    }

    func stubWikipedia(title: String, text: String, query: String = OnDeviceSearchTests.question) {
      let body = try! JSONSerialization.data(withJSONObject:
        ["batchcomplete": "", "query": ["pages": ["1": ["title": title, "extract": text]]]])
      client.stub(WikipediaSearch.topArticleRequest(for: query, language: "en").url!, .response(status: 200, body: body))
    }
  }

  /// The verdict of every candidate the ranking saw (F29 CP7). A wall page's verdict is "wall"
  /// even when its snippet is used, and a blocked site is never read.
  func testTraceRecordsVerdicts() async throws {
    let recorder = SearchTraceRecorder()
    let harness = Harness([("read", .article(Self.article("read"))), ("wall", .article(Self.wall)),
                           ("blocked", .article(Self.article("blocked")))])
    harness.quality = SourceQualityFixture.quality(userBlocked: [Self.host("blocked")])
    let request = WebSearchRequest(query: OnDeviceSearchTests.question, route: .web,
                                   maximumTokens: WebSearchLimits.evidenceTokens)
    _ = try await harness.provider(trace: recorder).search(request)
    let verdicts = Dictionary(uniqueKeysWithValues: recorder.events.map { ($0.domain, $0.verdict) })
    XCTAssertEqual(verdicts[Self.host("read")], "read")
    XCTAssertEqual(verdicts[Self.host("wall")], "wall")
    XCTAssertEqual(verdicts[Self.host("blocked")], "blocked")
    XCTAssertEqual(recorder.events.first { $0.domain == Self.host("read") }?.positions, ["duckDuckGo": 1])
  }

  private func names(_ results: [WebSearchResult]) -> [String] {
    results.map { $0.source.url.host()?.replacingOccurrences(of: ".example", with: "") ?? "" }
  }

  // MARK: The pipeline

  func testPipelineReturnsReadPagesBestFirst() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))), ("beta", .article(Self.article("beta"))),
                           ("gamma", .article(Self.article("gamma")))])
    let results = try await harness.search()
    XCTAssertEqual(names(results), ["alpha", "beta", "gamma"])
    XCTAssertEqual(results.map(\.kind), [.article, .article, .article])
    for result in results {
      XCTAssertEqual(result.snippets.count, 1, "One string of passages")
    }
    XCTAssertTrue(results[0].snippets[0].contains("Writer alpha explains alpha note"))
    XCTAssertEqual(results[0].source.title, "Article alpha")
    XCTAssertEqual(harness.extractor.warmUps, 1, "The web view warms up when a search starts")
  }

  /// A `text/plain` page skips the extractor: its paragraphs end at blank lines, and the line breaks
  /// inside one fold into spaces.
  func testPlainTextPageIsReadAsParagraphs() async throws {
    let harness = Harness([("notes", .fail(.scriptFailed))])
    let paragraphs = Self.prose("notes", paragraphs: 5).map(\.text)
    let wrapped = paragraphs.map { $0.replacingOccurrences(of: ". Writer", with: ".\nWriter") }.joined(separator: "\n\n")
    XCTAssertEqual(wrapped.components(separatedBy: "\n").count, 5 * 3 + 4, "Hard-wrapped, with blank lines between")
    harness.client.stub(where: { $0.url?.host == Self.host("notes") },
                        .response(status: 200, headers: ["Content-Type": "text/plain"], body: Data(wrapped.utf8)))
    let results = try await harness.search()
    XCTAssertEqual(results.map(\.kind), [.article])
    XCTAssertEqual(results[0].source.title, "Title notes", "A text page has no title of its own")
    let passages = results[0].snippets[0].components(separatedBy: "\n…\n")
    XCTAssertEqual(passages.count, 3, "Two paragraphs of 66 words fit a passage")
    XCTAssertEqual(passages.flatMap { $0.components(separatedBy: "\n") }.sorted(), paragraphs.sorted())
    XCTAssertEqual(harness.extractor.extractions, 0)
  }

  func testResultsCarrySiteDateKind() async throws {
    let published = Self.now.addingTimeInterval(-86_400)
    let harness = Harness([("alpha", .article(Self.article("alpha", siteName: "Alpha News", published: published))),
                           ("beta", .article(Self.article("beta"))), ("gamma", .article(Self.article("gamma")))])
    let results = try await harness.search()
    let alpha = try XCTUnwrap(results.first { $0.source.url == Self.url("alpha") })
    XCTAssertEqual(alpha.site, "Alpha News")
    XCTAssertEqual(alpha.published, published)
    XCTAssertEqual(alpha.kind, .article)
    let beta = try XCTUnwrap(results.first { $0.source.url == Self.url("beta") })
    XCTAssertEqual(beta.site, "beta.example", "The registrable domain without a site name")
    XCTAssertNil(beta.published)
  }

  func testEarlyStopAfterEnoughPassingPages() async throws {
    let names = ["a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8"]
    let harness = Harness(names.map { ($0, .article(Self.article($0))) })
    let results = try await harness.search()
    XCTAssertEqual(results.count, OnDeviceSearchTiming.earlyStopPages)
    // Passing pages never start another read: only the first batch was requested.
    let requested = Set(harness.client.requests.compactMap { $0.url?.host() })
    XCTAssertFalse(requested.contains(Self.host("a7")))
    XCTAssertFalse(requested.contains(Self.host("a8")))
  }

  func testFailedPageIsReplacedFromQueue() async throws {
    let names = ["b1", "b2", "b3", "b4", "b5", "b6", "b7"]
    let harness = Harness(names.map { ($0, .article(Self.article($0))) })
    // Two of the first six fail, so a fifth passing page can only come from the seventh.
    harness.client.stub(where: { ["b1.example", "b2.example"].contains($0.url?.host ?? "") }, .response(status: 500, body: Data()))
    let results = try await harness.search()
    XCTAssertTrue(self.names(results).contains("b7"), "The seventh candidate replaced a failed one")
    XCTAssertFalse(self.names(results).contains("b1"))
    XCTAssertEqual(results.filter { $0.kind == .article }.count, OnDeviceSearchTiming.earlyStopPages)
  }

  func testHangingPageEndsAtWindow() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))), ("slow", .article(Self.article("slow"))),
                           ("gamma", .article(Self.article("gamma")))])
    harness.client.stub(where: { $0.url?.host == Self.host("slow") }, .hang)
    let task = Task { try await harness.search() }
    await harness.clock.waitForSleepers(1)
    for _ in 0..<5_000 where harness.extractor.finished < 2 { try await Task.sleep(for: .milliseconds(1)) }
    // The two finished pages still go through the checks before the window may end.
    try await Task.sleep(for: .milliseconds(300))
    harness.clock.advance(by: OnDeviceSearchTiming.readingWindow)
    let results = try await task.value
    XCTAssertEqual(names(results), ["alpha", "gamma"])
    XCTAssertEqual(harness.client.cancellations, 1, "The hanging download saw cancellation")
  }

  func testHangingExtractionEndsAtWindow() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))), ("slow", .hang),
                           ("gamma", .article(Self.article("gamma")))])
    let task = Task { try await harness.search() }
    await harness.clock.waitForSleepers(1)
    for _ in 0..<5_000 where harness.extractor.finished < 2 { try await Task.sleep(for: .milliseconds(1)) }
    // The two finished pages still go through the checks before the window may end.
    try await Task.sleep(for: .milliseconds(300))
    harness.clock.advance(by: OnDeviceSearchTiming.readingWindow)
    let results = try await task.value
    XCTAssertEqual(names(results), ["alpha", "gamma"])
    XCTAssertEqual(harness.extractor.cancellations, 1)
  }

  func testAllPagesFailingUseSnippets() async throws {
    let names = ["w1", "w2", "w3", "w4", "w5", "w6"]
    let harness = Harness(names.map { ($0, .article(Self.wall)) })
    let results = try await harness.search()
    XCTAssertLessThanOrEqual(results.count, OnDeviceSearchTiming.snippetFallbackSources)
    XCTAssertEqual(results.count, 4)
    XCTAssertTrue(results.allSatisfy { $0.kind == .snippet })
    XCTAssertEqual(results.first?.snippets, ["Snippet w1 about solar panel cost."])
    XCTAssertEqual(self.names(results), ["w1", "w2", "w3", "w4"])
  }

  func testExtractorUnavailableUsesSnippets() async throws {
    let harness = Harness(["u1", "u2", "u3"].map { ($0, .fail(ArticleExtractorError.unavailable)) })
    let results = try await harness.search()
    XCTAssertEqual(results.map(\.kind), [.snippet, .snippet, .snippet])
  }

  func testSnippetsFillUpToFourWithOnePassingPage() async throws {
    let harness = Harness([("ok", .article(Self.article("ok"))), ("x1", .article(Self.wall)), ("x2", .article(Self.wall)),
                           ("x3", .article(Self.wall)), ("x4", .article(Self.wall))])
    let results = try await harness.search()
    XCTAssertEqual(results.map(\.kind), [.article, .snippet, .snippet, .snippet])
    XCTAssertEqual(names(results), ["ok", "x1", "x2", "x3"])
  }

  func testRefusedPageLosesItsSnippet() async throws {
    let harness = Harness([("ok", .article(Self.article("ok"))), ("local", .article(Self.article("local"))),
                           ("wall", .article(Self.wall))])
    harness.resolver.table[Self.host("local")] = ["192.168.1.10"]
    let results = try await harness.search()
    XCTAssertFalse(names(results).contains("local"), "A refused page gives neither its text nor its snippet")
    XCTAssertEqual(names(results), ["ok", "wall"])
  }

  func testStopCancelsEverything() async throws {
    let harness = Harness([("h1", .article(Self.article("h1"))), ("h2", .article(Self.article("h2")))])
    harness.client.stub(where: { $0.url?.host?.hasPrefix("h") == true }, .hang)
    let task = Task { try await harness.search() }
    for _ in 0..<5_000 where harness.client.requests.filter({ $0.url?.host?.hasPrefix("h") == true }).count < 2 {
      try await Task.sleep(for: .milliseconds(1))
    }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch is CancellationError {}
    XCTAssertEqual(harness.client.cancellations, 2)
    XCTAssertEqual(harness.clock.sleeperCount, 0, "The window's timer ended too")
  }

  // MARK: Wikipedia

  func testWikipediaLaneAddedWhenRelevant() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))), ("beta", .article(Self.article("beta")))])
    let text = (0..<6).map { "Solar panel cost has fallen sharply over the decade, according to study \($0)." }
      .joined(separator: "\n")
    harness.stubWikipedia(title: "Solar panel", text: text)
    let results = try await harness.search()
    let wikipedia = try XCTUnwrap(results.first { $0.kind == .wikipedia })
    XCTAssertEqual(wikipedia.source.url.absoluteString, "https://en.wikipedia.org/wiki/Solar_panel")
    XCTAssertEqual(wikipedia.site, "Wikipedia")
    XCTAssertTrue(wikipedia.snippets[0].contains("Solar panel cost has fallen"))

    let unrelated = Harness([("alpha", .article(Self.article("alpha"))), ("beta", .article(Self.article("beta")))])
    unrelated.stubWikipedia(title: "Tennis", text: "Tennis is a racket sport played between two players.")
    let without = try await unrelated.search()
    XCTAssertFalse(without.contains { $0.kind == .wikipedia })
  }

  func testWikipediaSkippedForDayAndWeekRecency() async throws {
    for recency in [SearchRecency.day, .week] {
      let harness = Harness([("alpha", .article(Self.article("alpha", published: Self.now)))])
      harness.stubWikipedia(title: "Solar panel", text: "Solar panel cost text.")
      _ = try await harness.search(recency: recency)
      XCTAssertFalse(harness.client.requests.contains { $0.url?.host()?.hasSuffix("wikipedia.org") == true })
      XCTAssertEqual(harness.engine.queries.map(\.recency), [nil], "Not news: older pages aren't hidden")
    }
    let monthly = Harness([("alpha", .article(Self.article("alpha")))])
    _ = try? await monthly.search(recency: .month)
    XCTAssertTrue(monthly.client.requests.contains { $0.url?.host()?.hasSuffix("wikipedia.org") == true })
  }

  /// News keeps to its window, and asks again without it when hardly anything is that recent.
  func testNewsIsFilteredByDateUnlessLittleIsThatRecent() async throws {
    let names = ["alpha", "beta", "gamma"]
    let query = "solar panel news"
    let many = Harness(names.map { ($0, .article(Self.article($0, published: Self.now))) })
    _ = try? await many.search(query, recency: .week)
    XCTAssertEqual(many.engine.queries.map(\.recency), [.week])
    let few = Harness(names.map { ($0, .article(Self.article($0))) }, recent: ["alpha"])
    let results = try await few.search(query, recency: .week)
    XCTAssertEqual(few.engine.queries.map(\.recency), [.week, nil])
    XCTAssertTrue(Set(names.map(Self.url)).isSubset(of: Set(results.map(\.source.url))), "The older pages count: \(results.map(\.source.url))")
    let blocked = Harness([], engineOutcome: .blocked)
    _ = try? await blocked.search(query, recency: .week)
    XCTAssertFalse(blocked.engine.queries.contains { $0.recency == nil }, "Asking again wouldn't help")
  }

  // MARK: Failures

  func testAllSitesFailedIsUnavailable() async {
    for outcome in [EngineOutcome.failed, .unrecognized] {
      let harness = Harness([], engineOutcome: outcome)
      do {
        _ = try await harness.search()
        XCTFail("Expected unavailable")
      } catch {
        XCTAssertEqual(error as? WebSearchError, .unavailable, "\(outcome)")
      }
    }
  }

  /// A challenge page, like a rate limit, is the site holding back, not the Mac's connection.
  func testAnyRateLimitIsRateLimited() async {
    for outcome in [EngineOutcome.rateLimited, .blocked] {
      let harness = Harness([], engineOutcome: outcome)
      do {
        _ = try await harness.search()
        XCTFail("Expected rateLimited")
      } catch {
        XCTAssertEqual(error as? WebSearchError, .rateLimited, "\(outcome)")
      }
    }
    let every: [[SearchEngineID: EngineOutcome]] = [[.duckDuckGo: .failed], [.duckDuckGo: .rateLimited]]
    XCTAssertEqual(OnDeviceSearchProvider.failure(every), .rateLimited, "The second query counts too")
  }

  /// A search while DuckDuckGo cools down says it's limiting requests.
  func testCoolingDownSiteIsReportedAsRateLimited() async {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    await harness.health.recordFailure(.duckDuckGo)
    do {
      _ = try await harness.search()
      XCTFail("Expected rateLimited")
    } catch {
      XCTAssertEqual(error as? WebSearchError, .rateLimited)
    }
    XCTAssertTrue(harness.engine.queries.isEmpty)
  }

  // MARK: Not waiting

  func testPagesAreReadWhileWikipediaHangs() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))), ("beta", .article(Self.article("beta")))])
    harness.client.stub(where: { $0.url?.host()?.hasSuffix("wikipedia.org") == true }, .hang)
    let task = Task { try await harness.search() }
    for _ in 0..<5_000 where harness.extractor.finished < 2 { try await Task.sleep(for: .milliseconds(1)) }
    XCTAssertEqual(harness.extractor.finished, 2, "Both pages were read while Wikipedia hadn't answered")
    XCTAssertEqual(harness.client.cancellations, 0, "Read before Wikipedia's time ran out, not after")
    task.cancel()
    _ = try? await task.value
  }

  func testStopCancelsTheWikipediaLookup() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    harness.client.stub(where: { $0.url?.host()?.hasSuffix("wikipedia.org") == true || $0.url?.host == Self.host("alpha") }, .hang)
    let task = Task { try await harness.search() }
    for _ in 0..<5_000 where harness.client.requests.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
    task.cancel()
    for _ in 0..<1_000 where harness.client.cancellations < 2 { try await Task.sleep(for: .milliseconds(1)) }
    XCTAssertEqual(harness.client.cancellations, 2, "The page and Wikipedia both stop")
    _ = try? await task.value
  }

  /// Three good pages are enough once no other passes for a while: one slow site can't hold the
  /// search for the whole window.
  func testASlowPageIsLeftBehindOnceThreePass() async throws {
    let names = ["s1", "s2", "s3"]
    let harness = Harness((names + ["slow"]).map { ($0, .article(Self.article($0))) })
    harness.client.stub(where: { $0.url?.host == Self.host("slow") }, .hang)
    let task = Task { try await harness.search() }
    // The third page to pass starts the settling timer.
    await harness.clock.waitForSleep(of: OnDeviceSearchTiming.settleTime)
    harness.clock.advance(by: OnDeviceSearchTiming.settleTime)
    // Without the rule the search waits for the window's end, which never comes on this clock.
    for _ in 0..<3_000 where harness.client.cancellations < 1 { try await Task.sleep(for: .milliseconds(1)) }
    guard harness.client.cancellations == 1 else {
      task.cancel()
      return XCTFail("The slow page still holds the search")
    }
    let results = try await task.value
    XCTAssertEqual(Set(self.names(results)), Set(names))
    XCTAssertEqual(harness.client.cancellations, 1)
    XCTAssertEqual(harness.clock.now.offset, OnDeviceSearchTiming.settleTime, "Well before the window's end")
  }

  func testNothingUsableIsNoResults() async {
    let empty = Harness([], engineOutcome: .noResults)
    do {
      _ = try await empty.search()
      XCTFail("Expected noResults")
    } catch {
      XCTAssertEqual(error as? WebSearchError, .noResults)
    }
    // Every result is on a blocked site.
    let blocked = Harness([("malware", .article(Self.article("malware")))])
    do {
      _ = try await blocked.search()
      XCTFail("Expected noResults")
    } catch {
      XCTAssertEqual(error as? WebSearchError, .noResults)
    }
  }

  func testSiteOutageWithUnrelatedWikipediaReportsTheOutage() async {
    for (outcome, expected) in [(EngineOutcome.rateLimited, WebSearchError.rateLimited), (.failed, .unavailable)] {
      let harness = Harness([], engineOutcome: outcome)
      harness.stubWikipedia(title: "Tennis", text: "Tennis is a racket sport played between two players.")
      do {
        _ = try await harness.search()
        XCTFail("Expected \(expected)")
      } catch {
        XCTAssertEqual(error as? WebSearchError, expected, "\(outcome)")
      }
    }
  }

  func testUserBlockedWikipediaNeverAppears() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    harness.quality = SourceQuality(data: SourceQualityFixture.bundle(), userBlocked: ["wikipedia.org"])
    harness.stubWikipedia(title: "Solar panel", text: "Solar panel cost has fallen sharply over the decade.")
    let results = try await harness.search()
    XCTAssertFalse(results.contains { $0.kind == .wikipedia || $0.source.url.host()?.hasSuffix("wikipedia.org") == true })
    XCTAssertEqual(names(results), ["alpha"])
  }

  func testSnippetFallbackLeavesOutWrongLanguagePages() async throws {
    let french = ExtractedArticle(title: "Barrière", siteName: nil, published: nil,
      blocks: (0..<12).map { ArticleBlock(kind: .paragraph, text:
        "Le conseil municipal a voté mardi soir pour le nouveau projet de barrière contre les marées, selon le rapport numéro \($0) publié hier.") },
      isReaderable: true)
    let harness = Harness([("ok", .article(Self.article("ok"))), ("french", .article(french)), ("wall", .article(Self.wall))])
    let results = try await harness.search()
    XCTAssertEqual(names(results), ["ok", "wall"])
    XCTAssertEqual(results.map(\.kind), [.article, .snippet])
  }

  // MARK: Query, privacy and checks

  func testNearMeUsesCityNotCoordinates() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha", topic: "cafes near Chicago")))])
    _ = try? await harness.search("cafes near me", city: "Chicago",
                                  coordinate: SearchCoordinate(latitude: 41.88, longitude: -87.63))
    XCTAssertEqual(harness.engine.queries.map(\.text), ["cafes near Chicago"])
    for request in harness.client.requests {
      XCTAssertFalse(request.url?.absoluteString.contains("41.88") == true)
      XCTAssertFalse(request.url?.absoluteString.contains("87.63") == true)
    }
  }

  func testSiteQueryIsCappedAt50WordsAnd400Characters() {
    let long = (0..<80).map { "w\($0)" }.joined(separator: " ")
    XCTAssertEqual(OnDeviceSearchProvider.siteQuery(long).split(separator: " ").count, 50)
    let wide = String(repeating: "abcdefghij ", count: 45)
    let capped = OnDeviceSearchProvider.siteQuery(wide)
    XCTAssertLessThanOrEqual(capped.count, 400)
    XCTAssertFalse(capped.hasSuffix(" "))
    XCTAssertEqual(OnDeviceSearchProvider.siteQuery("  solar   panels \n cost "), "solar panels cost")
  }

  func testDuplicatePageDropped() async throws {
    // reliable.example (trust 1.15) and plain.example carry the same text; the trusted one stays.
    let copy = Self.article("same")
    let harness = Harness([("plain", .article(copy)), ("reliable", .article(copy)), ("other", .article(Self.article("other")))])
    let results = try await harness.search()
    XCTAssertTrue(names(results).contains("reliable"))
    XCTAssertFalse(names(results).contains("plain"))
    XCTAssertTrue(names(results).contains("other"))
  }

  func testOffTopicPageDropped() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))),
                           ("hose", .article(Self.article("hose", topic: "garden hose repair"))),
                           ("beta", .article(Self.article("beta"))), ("gamma", .article(Self.article("gamma")))])
    let results = try await harness.search()
    XCTAssertEqual(names(results), ["alpha", "beta", "gamma"])
  }

  func testOffTopicNeedsTwoOtherPages() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha"))),
                           ("hose", .article(Self.article("hose", topic: "garden hose repair")))])
    let results = try await harness.search()
    XCTAssertEqual(names(results), ["alpha", "hose"])
  }

  func testStalePageRanksLower() async throws {
    // alpha is first in search, reliable.example second (trust 1.15). With a week's recency,
    // alpha's month-old date halves its score, and reliable moves ahead.
    let old = Self.now.addingTimeInterval(-30 * 86_400)
    let pages: [(name: String, behavior: FakeExtractor.Behavior)] = [
      ("alpha", .article(Self.article("alpha", published: old))),
      ("reliable", .article(Self.article("reliable", published: Self.now))),
    ]
    let timeless = try await Harness(pages).search()
    XCTAssertEqual(names(timeless), ["alpha", "reliable"])
    let recent = try await Harness(pages).search(recency: .week)
    XCTAssertEqual(names(recent), ["reliable", "alpha"])
    // The modified date counts when there's no publish date (D74).
    let modified: [(name: String, behavior: FakeExtractor.Behavior)] = [
      ("alpha", .article(Self.article("alpha", modified: old))), ("reliable", .article(Self.article("reliable"))),
    ]
    let byModified = try await Harness(modified).search(recency: .week)
    XCTAssertEqual(names(byModified), ["reliable", "alpha"])
  }

  func testBudgetStopsCollectingPassages() async throws {
    let pages: [(name: String, behavior: FakeExtractor.Behavior)] = ["c1", "c2", "c3"].map {
      ($0, .article(Self.article($0, paragraphs: 40)))
    }
    let full = try await Harness(pages).search()
    let small = try await Harness(pages).search(maximumTokens: 400)
    func words(_ results: [WebSearchResult]) -> Int { results.reduce(0) { $0 + TextWords.count(in: $1.snippets.joined()) } }
    let budget = Double(400) * OnDeviceSearchTiming.collectionAllowance / OnDeviceSearchTiming.tokensPerWord
    XCTAssertLessThan(words(small), words(full))
    XCTAssertLessThanOrEqual(Double(words(small)), budget + Double(PassageRanker.targetWords))
    XCTAssertEqual(small.count, 3, "Every source keeps its best passage")
    XCTAssertTrue(small.allSatisfy { !$0.snippets[0].isEmpty })
    // Each source is capped at the per-source token limit.
    let perSource = Double(WebSearchLimits.tokensPerSource) / OnDeviceSearchTiming.tokensPerWord
    XCTAssertTrue(full.allSatisfy { Double(TextWords.count(in: $0.snippets[0])) <= perSource + Double(PassageRanker.targetWords) })
    XCTAssertTrue(full[0].snippets[0].contains("\n…\n"), "Passages are joined with an ellipsis line")
  }

  func testDiscoveredSourcesReported() async throws {
    let names = ["d1", "d2", "d3", "d4", "d5", "d6", "d7"]
    let harness = Harness(names.map { ($0, .article(Self.article($0))) })
    harness.stubWikipedia(title: "Solar panel", text: "Solar panel cost has fallen.")
    _ = try await harness.search()
    let reported = harness.activity.values.compactMap { event -> [WebSearchSource]? in
      if case .sourcesDiscovered(let sources) = event { return sources }
      return nil
    }
    XCTAssertEqual(reported.first?.map(\.url), names.prefix(OnDeviceSearchTiming.readLimit).map(Self.url),
                   "The pages first, without waiting for Wikipedia")
    XCTAssertEqual(reported.dropFirst().first?.map(\.url), [URL(string: "https://en.wikipedia.org/wiki/Solar_panel")!])
  }
}

// MARK: Fakes

// MARK: Places and weather (F29 CP6)

extension OnDeviceSearchTests {
  private static let chicago = PlacesAndWeatherFixtures.chicago

  private static func place(_ name: String) -> PlaceResult {
    PlaceResult(place: MapPlace(id: name, name: name, coordinate: chicago, distanceMeters: nil), category: "Cafe",
                address: nil, phone: nil, website: nil)
  }

  func testWeatherRouteSkipsWebSearch() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    harness.weather = FakeWeather()
    let results = try await harness.search("will it rain tomorrow", route: .weather, city: "Chicago", coordinate: Self.chicago)
    XCTAssertEqual(results.map(\.kind), [.weather])
    XCTAssertEqual(results.first?.source.title, "Open-Meteo forecast")
    XCTAssertTrue(results.first?.snippets.first?.hasPrefix("Forecast for Chicago (local times).") == true)
    XCTAssertEqual(harness.weather.calls.map(\.coordinate), [Self.chicago])
    XCTAssertEqual(harness.weather.calls.map(\.units), [.us])
    XCTAssertTrue(harness.engine.queries.isEmpty)
    XCTAssertTrue(harness.client.requests.isEmpty)
    XCTAssertTrue(harness.geocoder.calls.isEmpty)
  }

  func testWeatherWithoutCityIsYourArea() async throws {
    let harness = Harness([])
    harness.weather = FakeWeather()
    let results = try await harness.search("will it rain tomorrow", route: .weather, coordinate: Self.chicago)
    XCTAssertTrue(results.first?.snippets.first?.hasPrefix("Forecast for your area (local times).") == true)
  }

  func testNamedPlaceIsGeocodedWithOpenMeteo() async throws {
    let harness = Harness([])
    harness.weather = FakeWeather()
    harness.geocoder = FakeGeocoder((PlacesAndWeatherFixtures.paris, "Paris, Île-de-France Region, France"))
    let results = try await harness.search("weather in paris this weekend", route: .weather, namedPlace: "paris")
    XCTAssertEqual(harness.geocoder.calls, ["paris"])
    XCTAssertEqual(harness.weather.calls.map(\.coordinate), [PlacesAndWeatherFixtures.paris])
    XCTAssertTrue(results.first?.snippets.first?.hasPrefix("Forecast for Paris, Île-de-France Region, France") == true)
    XCTAssertTrue(harness.places.calls.isEmpty, "Weather never asks MapKit")
  }

  /// F36: the wording route's weather result carries the card for the question's days.
  func testWeatherRouteCarriesTheCardForTheQuestionsDays() async throws {
    let harness = Harness([])
    harness.weather = FakeWeather()
    let tomorrow = try await harness.search("will it rain tomorrow", route: .weather, city: "Chicago", coordinate: Self.chicago,
                                            weatherDays: .tomorrow)
    XCTAssertEqual(tomorrow.first?.weatherCard?.caption, "Tomorrow · Wed 28 Oct")
    let lines = tomorrow.first?.snippets.first?.components(separatedBy: "\n") ?? []
    XCTAssertEqual(lines.first, "Forecast for Chicago (local times).")
    XCTAssertEqual(lines.dropFirst().first, "A weather card above your reply already shows the figures for Chicago, Tomorrow, Wed 28 Oct. Write a short, friendly description under it: what it's like, and what to bring or plan for. Don't recite every figure.",
                   "Small models are told the card shows the figures too")
    let weekend = try await harness.search("rain this weekend", route: .weather, city: "Chicago", coordinate: Self.chicago,
                                           weatherDays: .weekend)
    guard case .days(let days)? = weekend.first?.weatherCard?.content else { return XCTFail("A multi-day card") }
    XCTAssertEqual(days.map(\.weekday), ["Sat", "Sun"])
    let christmas = try await harness.search("weather on december 25", route: .weather, city: "Chicago", coordinate: Self.chicago,
                                             weatherDays: .dates(start: "2026-12-25", end: "2026-12-25"))
    XCTAssertNil(christmas.first?.weatherCard, "The forecast ends before then")
    XCTAssertTrue(christmas.first?.snippets.first?.contains("those dates are outside the forecast") == true, "The model is told")
    let failed = Harness([("alpha", .article(Self.article("alpha")))])
    let fallback = try await failed.search("will it rain tomorrow", route: .weather, city: "Chicago", coordinate: Self.chicago)
    XCTAssertTrue(fallback.allSatisfy { $0.weatherCard == nil }, "A lookup that falls back to the web has no card")
    XCTAssertFalse(fallback.contains { $0.snippets.joined().contains("weather card") })
  }

  func testWeatherFailureFallsBackToWeb() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    let results = try await harness.search("will it rain tomorrow", route: .weather, city: "Chicago", coordinate: Self.chicago)
    XCTAssertEqual(harness.weather.calls.count, 1)
    XCTAssertEqual(harness.engine.queries.map(\.text), ["weather Chicago"])
    XCTAssertFalse(results.contains { $0.kind == .weather })
    XCTAssertFalse(results.isEmpty)
  }

  func testUnknownPlaceFallsBackToWeb() async throws {
    for geocoder in [FakeGeocoder(), FakeGeocoder(error: WeatherLookupError.timedOut)] {
      let harness = Harness([("alpha", .article(Self.article("alpha")))])
      harness.weather = FakeWeather()
      harness.geocoder = geocoder
      _ = try await harness.search("weather in atlantis tomorrow", route: .weather, namedPlace: "atlantis")
      XCTAssertTrue(harness.weather.calls.isEmpty)
      XCTAssertEqual(harness.engine.queries.map(\.text), ["weather atlantis"])
    }
  }

  func testPlacesRouteRunsMapsAndWeb() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha", topic: "cafes near Chicago")))])
    harness.places = FakePlaces([Self.place("Blue Bottle"), Self.place("Intelligentsia")])
    let results = try await harness.search("cafes near me", route: .places, city: "Chicago", coordinate: Self.chicago)
    XCTAssertEqual(results.first?.kind, .places)
    XCTAssertEqual(results.first?.places?.map(\.name), ["Blue Bottle", "Intelligentsia"])
    XCTAssertEqual(results.first?.source.url.absoluteString, "https://maps.apple.com/?q=cafes")
    XCTAssertTrue(results.dropFirst().contains { $0.kind == .article })
    XCTAssertEqual(harness.places.calls.map(\.query), ["cafes"])
    XCTAssertEqual(harness.places.calls.map(\.coordinate), [Self.chicago])
    XCTAssertEqual(harness.engine.queries.map(\.text), ["cafes near Chicago"])
  }

  /// Apple Maps searches around the rounded location; the model's distances come from the exact one
  /// (owner, 2026-10-31).
  func testPlacesDistancesComeFromTheExactLocation() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha", topic: "cafes near Chicago")))])
    harness.places = FakePlaces([Self.place("Blue Bottle")])
    let exact = SearchCoordinate(latitude: 41.8781136, longitude: -87.6297982)
    let results = try await harness.search("cafes near me", route: .places, city: "Chicago", coordinate: Self.chicago,
                                           distanceOrigin: exact)
    XCTAssertEqual(harness.places.calls.map(\.coordinate), [Self.chicago])
    let place = try XCTUnwrap(results.first?.places?.first)
    XCTAssertEqual(try XCTUnwrap(place.distanceMeters), MapKitPlaceSearch.distance(from: exact, to: place.coordinate), accuracy: 0.5)
  }

  func testNamedAreaPlacesHaveNoRegion() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha", topic: "ramen in soho")))])
    harness.places = FakePlaces([Self.place("Ramen House")])
    _ = try await harness.search("ramen in soho", route: .places)
    XCTAssertEqual(harness.places.calls.map(\.query), ["ramen in soho"])
    XCTAssertNil(harness.places.calls.first?.coordinate ?? nil)
  }

  func testPlacesFailureUsesWebOnly() async throws {
    for places in [FakePlaces(error: PlaceSearchError.timedOut), FakePlaces([])] {
      let harness = Harness([("alpha", .article(Self.article("alpha", topic: "cafes near Chicago")))])
      harness.places = places
      let results = try await harness.search("cafes near me", route: .places, city: "Chicago", coordinate: Self.chicago)
      XCTAssertFalse(results.isEmpty)
      XCTAssertFalse(results.contains { $0.kind == .places })
    }
  }

  func testPlacesSurviveAWebFailure() async throws {
    let harness = Harness([], engineOutcome: .failed)
    harness.places = FakePlaces([Self.place("Blue Bottle")])
    let results = try await harness.search("cafes near me", route: .places, city: "Chicago", coordinate: Self.chicago)
    XCTAssertEqual(results.map(\.kind), [.places])
  }

  func testPlacesWithoutCityStillSearchMaps() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha", topic: "cafes")))])
    harness.places = FakePlaces([Self.place("Blue Bottle")])
    _ = try? await harness.search("cafes near me", route: .places, coordinate: Self.chicago)
    XCTAssertEqual(harness.places.calls.map(\.query), ["cafes"])
    XCTAssertEqual(harness.places.calls.map(\.coordinate), [Self.chicago])
    // No "near current area" for the search sites: the cue is dropped.
    XCTAssertEqual(harness.engine.queries.map(\.text), ["cafes"])
    for request in harness.client.requests {
      XCTAssertFalse(request.url?.absoluteString.contains("41.88") == true)
    }
  }

  func testWeatherTimeoutFallsBackToWeb() async throws {
    let harness = Harness([("alpha", .article(Self.article("alpha")))])
    harness.weather = FakeWeather(error: WeatherLookupError.timedOut)
    _ = try await harness.search("will it rain tomorrow", route: .weather, city: "Chicago", coordinate: Self.chicago)
    XCTAssertEqual(harness.engine.queries.map(\.text), ["weather Chicago"])
  }
}

final class FakeExtractor: ArticleExtracting, @unchecked Sendable {
  enum Behavior: Sendable { case article(ExtractedArticle), fail(ArticleExtractorError), hang }

  private let behaviors: [String: Behavior]
  private let lock = NSLock()
  private var warmed = 0, started = 0, done = 0, cancelled = 0

  init(_ behaviors: [String: Behavior]) { self.behaviors = behaviors }

  var warmUps: Int { lock.withLock { warmed } }
  var extractions: Int { lock.withLock { started } }
  /// Extractions that returned an article.
  var finished: Int { lock.withLock { done } }
  var cancellations: Int { lock.withLock { cancelled } }

  @MainActor func warmUp() { lock.withLock { warmed += 1 } }

  @MainActor func extract(html: String, url: URL) async throws -> ExtractedArticle {
    lock.withLock { started += 1 }
    switch behaviors[url.host() ?? ""] {
    case .article(let article)?:
      lock.withLock { done += 1 }
      return article
    case .fail(let error)?: throw error
    case .hang?:
      do { try await Task.sleep(for: .seconds(3_600)) } catch { lock.withLock { cancelled += 1 } }
      throw CancellationError()
    case nil: throw ArticleExtractorError.scriptFailed
    }
  }
}

final class RecordingEngine: SearchEngine, @unchecked Sendable {
  let id = SearchEngineID.duckDuckGo
  private let outcome: EngineOutcome
  /// The answer to a search with no date filter, when it differs.
  private let undated: EngineOutcome?
  private let lock = NSLock()
  private var recorded: [EngineQuery] = []

  init(_ outcome: EngineOutcome, undated: EngineOutcome? = nil) {
    self.outcome = outcome
    self.undated = undated
  }

  var queries: [EngineQuery] { lock.withLock { recorded } }

  func search(_ query: EngineQuery, using client: any SearchHTTPClient) async -> EngineOutcome {
    lock.withLock { recorded.append(query) }
    return query.recency == nil ? undated ?? outcome : outcome
  }
}

final class LockedEvents: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [AssistantActivityEvent] = []
  func append(_ event: AssistantActivityEvent) { lock.withLock { storage.append(event) } }
  var values: [AssistantActivityEvent] { lock.withLock { storage } }
}
