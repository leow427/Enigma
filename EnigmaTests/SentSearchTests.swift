import XCTest
@testable import Enigma

/// What a reply's searches sent, recorded as each one goes (session-only, under the reply).
final class SentSearchTests: XCTestCase {
  private typealias Events = LockedBox<[SentSearch]>
  private func sink(_ sent: Events) -> SentSearchSink { { search in sent.update { $0.append(search) } } }
  private func unique(_ searches: [SentSearch]) -> [SentSearch] {
    searches.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
  }

  // MARK: How a search reads

  func testARowSaysTheTextAndWhoReceivedIt() {
    let rows: [(SentSearch, title: String, spoken: String)] = [
      (SentSearch(text: "ramen in Soho", service: .appleMaps), "“ramen in Soho” · Apple Maps", "Searched for ramen in Soho, sent to Apple Maps"),
      (SentSearch(text: "ramen", service: .appleMaps, hasArea: true), "“ramen” and your rough area · Apple Maps",
       "Searched for ramen, sent with your rough area to Apple Maps"),
      (SentSearch(text: nil, service: .openMeteo, hasArea: true), "Your rough area · Open-Meteo", "Your rough area, sent to Open-Meteo"),
      (SentSearch(text: "swift 6", service: .searchSites), "“swift 6” · search sites", "Searched for swift 6, sent to search sites"),
      (SentSearch(text: "swift 6", service: .brave), "“swift 6” · Brave", "Searched for swift 6, sent to Brave"),
      (SentSearch(text: "swift 6", service: .provider(.chatGPT)), "“swift 6” · ChatGPT", "Searched for swift 6, sent to ChatGPT"),
      (SentSearch(text: "a\nb\u{200B}", service: .provider(.claudeCode)), "“a b�” · Claude Code", "Searched for a b�, sent to Claude Code"),
    ]
    for (search, title, spoken) in rows {
      XCTAssertEqual(search.title, title)
      XCTAssertEqual(search.spoken, spoken)
    }
  }

  func testAReplyListsEachTextOncePerServiceInOrder() {
    var activity = AssistantActivity(id: UUID())
    let first = SentSearch(text: "ramen", service: .searchSites), maps = SentSearch(text: "ramen", service: .appleMaps)
    let nearby = SentSearch(text: "ramen", service: .appleMaps, hasArea: true), last = SentSearch(text: "noodles", service: .searchSites)
    for search in [first, maps, first, nearby, last] { activity.apply(.sent(search)) }
    XCTAssertEqual(activity.searches, [first, nearby, last], "The area joins the row it went with")
    activity.apply(.phase(.cancelled))
    activity.apply(.sent(SentSearch(text: "late", service: .brave)))
    XCTAssertEqual(activity.searches.last?.text, "late", "One that left as the reply was stopped still counts")
  }

  func testASearchWithNoSourcesKeepsItsLineUnderTheReply() {
    func line(_ searches: [SentSearch], used: [AssistantActivity.Phase] = [], sources: [WebSearchSource] = []) -> String? {
      var activity = AssistantActivity(id: UUID())
      searches.forEach { activity.apply(.sent($0)) }
      used.forEach { activity.apply(.used($0)) }
      if !sources.isEmpty { activity.apply(.sourcesSelected(sources)) }
      activity.apply(.phase(.completed))
      return activity.showsStatus ? activity.status : nil
    }
    let web = SentSearch(text: "q", service: .searchSites), maps = SentSearch(text: "q", service: .appleMaps)
    XCTAssertEqual(line([web]), "Searched the web")
    XCTAssertEqual(line([web], used: [.searching]), "Searched the web")
    XCTAssertEqual(line([maps, web, SentSearch(text: nil, service: .openMeteo, hasArea: true)]),
                   "Looked up places, searched the web, checked the weather")
    XCTAssertNil(line([web], sources: [WebSearchSource(title: "A", url: URL(string: "https://a.example/")!)]), "The sources have their button")
    XCTAssertNil(line([]))
  }

  // MARK: On this Mac

  private func onDevice(_ harness: OnDeviceSearchTests.Harness) -> OnDeviceSearchProvider {
    let quality = harness.quality
    return OnDeviceSearchProvider(
      sites: SearchSiteRunner(engines: [.duckDuckGo: DuckDuckGoEngine()], wikipedia: WikipediaSearch(), client: harness.client,
                              health: EngineHealth(), log: RecordingSearchLog()),
      reader: PageReader(client: harness.client, networkGuard: NetworkGuard(resolver: harness.resolver), isBlocked: { quality.isBlocked($0) }),
      extractor: harness.extractor, quality: { quality }, preferredLanguages: { ["en-US"] }, clock: harness.clock,
      now: { OnDeviceSearchTests.now }, places: harness.places, weather: harness.weather, geocoder: harness.geocoder, units: { .us },
      extras: ExtraSearchSources(facts: WikidataFacts(), news: GoogleNewsSearch(), client: harness.client))
  }

  private func sent(_ request: WebSearchRequest, assistant: ScriptedAssistant? = nil,
                    from harness: OnDeviceSearchTests.Harness) async -> [SentSearch] {
    let sent = Events([])
    _ = try? await onDevice(harness).search(request, assistant: assistant) { event in
      if case .sent(let search) = event { sent.update { $0.append(search) } }
    }
    return unique(sent.value)
  }

  func testRewrittenQueriesAndTheirSubjectAreReportedAsSent() async {
    let harness = OnDeviceSearchTests.Harness([])
    var request = WebSearchRequest(query: "which rust release is the newest today?", route: .web, recency: .day, maximumTokens: 2_048)
    request.isTypedQuestion = true
    let assistant = ScriptedAssistant(["query: rust newest release\nquery: rust release notes\nentity: Rust", "yes"])
    let searches = await sent(request, assistant: assistant, from: harness)
    XCTAssertEqual(Set(searches), Set(["rust newest release", "rust release notes", "Rust"].map { SentSearch(text: $0, service: .searchSites) }))
    XCTAssertFalse(searches.contains { $0.text?.contains("which") == true }, "The typed words never left")
  }

  func testAPlacesQuestionReportsWhatEachServiceGot() async {
    let harness = OnDeviceSearchTests.Harness([])
    harness.places = FakePlaces()
    let near = await sent(WebSearchRequest(query: "cafes near me", route: .places, city: "Chicago", coordinate: PlacesAndWeatherFixtures.chicago,
                                           maximumTokens: 2_048), from: harness)
    XCTAssertEqual(near.first, SentSearch(text: "cafes", service: .appleMaps, hasArea: true))
    XCTAssertEqual(near.dropFirst().map(\.service), [.searchSites])
    XCTAssertEqual(near.last?.text?.contains("Chicago"), true, "The city Enigma added is in it: \(near)")
    XCTAssertEqual(harness.places.calls.map(\.query), ["cafes"])
  }

  func testAWeatherQuestionReportsTheAreaOrThePlace() async {
    let here = OnDeviceSearchTests.Harness([])
    here.weather = FakeWeather()
    let area = await sent(WebSearchRequest(query: "rain today?", route: .weather, city: "Chicago", coordinate: PlacesAndWeatherFixtures.chicago,
                                           maximumTokens: 2_048), from: here)
    XCTAssertEqual(area, [SentSearch(text: nil, service: .openMeteo, hasArea: true)])

    let unknown = OnDeviceSearchTests.Harness([])
    unknown.geocoder = FakeGeocoder()
    let named = await sent(WebSearchRequest(query: "weather in atlantis", route: .weather, namedPlace: "atlantis", maximumTokens: 2_048), from: unknown)
    XCTAssertEqual(named, [SentSearch(text: "atlantis", service: .openMeteo), SentSearch(text: "weather atlantis", service: .searchSites)],
                   "Then the web search that stood in for it")
  }

  func testTheGeocoderReportsTheNamesItSends() async throws {
    let client = FakeSearchHTTPClient()
    client.fallback = .response(status: 200, body: Data("{}".utf8))
    let sent = Events([])
    _ = try await OpenMeteoGeocoder(client: client, language: "en").locate("São Paulo, Brazil", onSent: sink(sent))
    XCTAssertEqual(unique(sent.value), [SentSearch(text: "São Paulo", service: .openMeteo)], "Open-Meteo gets the name alone")
  }

  func testASiteThatIsSkippedOrStoppedGetsNothing() async {
    let health = EngineHealth(), client = FakeSearchHTTPClient()
    await health.recordFailure(.duckDuckGo)
    let sent = Events([])
    let query = EngineQuery(text: "q", region: SearchRegion(country: "us", language: "en"), recency: nil)
    func runner(_ health: EngineHealth) -> SearchSiteRunner {
      SearchSiteRunner(engines: [.duckDuckGo: DuckDuckGoEngine()], wikipedia: WikipediaSearch(), client: client, health: health, log: RecordingSearchLog())
    }
    _ = await runner(health).run(query, onSent: sink(sent))
    let onSent = sink(sent)
    let stopped = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      _ = await runner(EngineHealth()).run(query, onSent: onSent)
      _ = await runner(EngineHealth()).lookUpWikipedia("q", preferredLanguages: [], onSent: onSent)
    }
    await stopped.value
    XCTAssertEqual(sent.value, [])
    _ = await runner(EngineHealth()).run(query, onSent: sink(sent))
    XCTAssertEqual(sent.value, [SentSearch(text: "q", service: .searchSites)])
  }

  // MARK: Brave

  func testBraveReportsTheTextItSends() async {
    let sent = Events([])
    func search(_ request: WebSearchRequest, key: String?) async {
      _ = try? await BraveSearchClient(credentials: FixedCredentials(key: key), transport: SilentTransport()).search(request) { event in
        if case .sent(let search) = event { sent.update { $0.append(search) } }
      }
    }
    await search(WebSearchRequest(query: "q", maximumTokens: 2_048), key: nil)
    XCTAssertEqual(sent.value, [], "Nothing goes without a key")
    let words = Array(repeating: "word", count: 60).joined(separator: " ")
    await search(WebSearchRequest(query: words, city: "Chicago", coordinate: PlacesAndWeatherFixtures.chicago, maximumTokens: 2_048), key: "k")
    let expected = Array(repeating: "word", count: 46).joined(separator: " ") + " Approximate current location: Chicago"
    XCTAssertEqual(sent.value, [SentSearch(text: expected, service: .brave)], "Cut to Brave's length, with the city Enigma adds")
  }

  // MARK: The tools

  func testThePlaceAndWeatherToolsReportOnlyWhatWasAllowed() async {
    let location = ApproximateLocation(latitude: 41.8781, longitude: -87.6298, area: "Chicago")
    for allows in [true, false] {
      let sent = Events([])
      let places = PlaceSearchTool(places: FakePlaces(error: PlaceSearchError.unreachable), location: { location }, units: { .metric },
                                   mayQuery: { _ in allows }, onSources: { _ in }, onPlaces: { _ in }, onSent: sink(sent))
      let weather = WeatherTool(weather: FakeWeather(), geocoder: FakeGeocoder(), location: { location }, units: { .us },
                                mayQuery: { _ in allows }, onSources: { _ in }, onSent: sink(sent))
      _ = await places.execute(name: "find_places", arguments: .object(["query": .string("ramen"), "area": .string("Soho")]))
      _ = await places.execute(name: "find_places", arguments: .object(["query": .string("ramen")]))
      _ = await weather.execute(name: "get_weather", arguments: .object(["place": .string("Atlantis")]))
      _ = await weather.execute(name: "get_weather", arguments: .object([:]))
      XCTAssertEqual(sent.value, !allows ? [] : [
        SentSearch(text: "ramen in Soho", service: .appleMaps), SentSearch(text: "ramen", service: .appleMaps, hasArea: true),
        SentSearch(text: "Atlantis", service: .openMeteo), SentSearch(text: nil, service: .openMeteo, hasArea: true),
      ])
    }
    let sent = Events([])
    let nowhere = PlaceSearchTool(places: FakePlaces(), location: { nil }, units: { .metric }, mayQuery: { _ in true },
                                  onSources: { _ in }, onPlaces: { _ in }, onSent: sink(sent))
    _ = await nowhere.execute(name: "find_places", arguments: .object(["query": .string("ramen")]))
    XCTAssertEqual(sent.value, [], "It asks which area instead")
  }
}

private struct SilentTransport: CloudNetworkTransport {
  func data(for request: URLRequest) async throws -> CloudDataResponse { throw URLError(.timedOut) }
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> { AsyncThrowingStream { $0.finish() } }
}

/// Reports what it searched for, as the live providers do.
private struct ReportingSearch: WebSearchProvider {
  let results: [WebSearchResult]
  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] { results }
  func search(_ request: WebSearchRequest, onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    await onActivity(.sent(SentSearch(text: "rewritten " + request.query, service: .searchSites)))
    guard !results.isEmpty else { throw WebSearchError.noResults }
    return results
  }
}

/// A reply's searches in the chat: under the reply, and nowhere else.
@MainActor
final class ReplySearchesTests: XCTestCase {
  private static let secret = "zebra-secret-query"
  private static let result = WebSearchResult(source: WebSearchSource(title: "A page", url: URL(string: "https://a.example/")!), snippets: ["Fact."])

  private func chat(root: URL, steps: [NativeScriptedInference.Step], results: [WebSearchResult] = [ReplySearchesTests.result]) async -> ChatViewModel {
    let defaults = scratchDefaults()
    let settings = WebSearchSettings.offline(defaults: defaults)
    settings.automaticallySearch = true
    let chat = ChatViewModel(
      engine: NativeTestEngine(model: NativeToolRequestTests.flaggedModel),
      toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: defaults)),
      messagesAccess: {}, localToolRuntime: { _ in true }, fileInference: NativeScriptedInference(steps: steps),
      webSearch: ReportingSearch(results: results), searchSettings: settings,
      sessionStore: ChatSessionStore(applicationSupportDirectory: root), nativeToolsEnabled: true, writesTitles: false)
    chat.isOffline = { false }
    chat.placeSearch = FakePlaces()
    chat.weatherGeocoder = FakeGeocoder()
    await chat.refreshInstalledModel()
    addTeardownBlock { @MainActor in
      await chat.stopStreaming()?.value
      await chat.sessionWriter.waitForPendingWrites()
    }
    return chat
  }

  private func send(_ prompt: String, to chat: ChatViewModel) async throws {
    chat.submitNative(prompt, route: .local(NativeToolRequestTests.flaggedModel.id), plan: chat.nativeToolPlan(for: ComposerCommands(prompt)))
    try await waitUntil { chat.activeRequest == nil && !chat.isBusy }
  }

  private static let steps: [NativeScriptedInference.Step] = [
    .call("web_search", #"{"query":"\#(secret)"}"#), .call("find_places", #"{"query":"ramen","area":"Soho"}"#),
    .call("get_weather", #"{"place":"Atlantis"}"#), .text("Done."),
  ]

  func testAReplyKeepsItsSearchesInMemoryOnly() async throws {
    let root = try scratchFolder()
    let chat = await chat(root: root, steps: Self.steps)
    try await send("Hello", to: chat)
    XCTAssertEqual(chat.messages.last?.content, "Done.")
    XCTAssertEqual(chat.messages.last?.activity?.searches, [
      SentSearch(text: "rewritten " + Self.secret, service: .searchSites), SentSearch(text: "ramen in Soho", service: .appleMaps),
      SentSearch(text: "Atlantis", service: .openMeteo),
    ])
    await chat.sessionWriter.waitForPendingWrites()
    let saved = try String(decoding: Data(contentsOf: root.appending(path: "chats.json")), as: UTF8.self)
    XCTAssertTrue(saved.contains("Done."))
    for text in [Self.secret, "ramen", "Atlantis"] { XCTAssertFalse(saved.contains(text), text) }

    var report = BugReport()
    report.whatHappened = "It broke."
    report.includesConversation = true
    let diagnostics = BugReport.Diagnostics(appVersion: "1", macOS: "27", chip: "M", memory: "1", route: nil, localModel: nil, cloudModel: nil)
    let body = report.body(diagnostics: diagnostics, chat: chat.selectedSession, logs: "")
    XCTAssertTrue(body.contains("Done."))
    XCTAssertFalse(body.contains(Self.secret))
  }

  func testASearchThatFoundNothingIsStillListed() async throws {
    let chat = await chat(root: try scratchFolder(), steps: [Self.steps[0], .text("Nothing.")], results: [])
    try await send("Hello", to: chat)
    let activity = try XCTUnwrap(chat.messages.last?.activity)
    XCTAssertEqual(activity.sources, [])
    XCTAssertEqual(activity.searches.map(\.text), ["rewritten " + Self.secret])
    XCTAssertEqual(activity.status, "Searched the web")
    XCTAssertTrue(activity.showsStatus)
  }

  func testARefusedOrOfflineSearchIsNotListed() async throws {
    let refused = await chat(root: try scratchFolder(), steps: [.text("Hi.")] + Self.steps)
    try await send("Hello", to: refused)
    refused.toolPermissions.store.markMessageText(session: try XCTUnwrap(refused.selectedSessionID))
    let token = refused.toolPermissions.$pending.compactMap { $0 }.sink { request in
      Task { @MainActor in refused.toolPermissions.answer(.deny, to: request.id) }
    }
    try await send("Search", to: refused)
    token.cancel()
    XCTAssertEqual(refused.messages.last?.content, "Done.")
    XCTAssertEqual(refused.messages.last?.activity?.searches, [])

    let offline = await chat(root: try scratchFolder(), steps: Self.steps)
    offline.isOffline = { true }
    try await send("Hello", to: offline)
    XCTAssertEqual(offline.messages.last?.activity?.searches, [])
  }
}
