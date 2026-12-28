import Foundation
import NaturalLanguage

/// Every number the pipeline runs on, for the evaluation (CP7) to measure and change. Spec
/// starting values, moved within the owner's speed bar (median 4.0 s, p90 6.0 s; D2, D73).
enum OnDeviceSearchTiming {
  /// From when the candidates are known (spec 2.5 s).
  static let readingWindow: Duration = .milliseconds(3_000)
  /// Reads running at once (spec §7: at most 6 downloads).
  static let readLimit = 6
  /// Reading stops once this many pages pass the checks (spec 4).
  static let earlyStopPages = 5
  /// Once this many pages pass, reading also stops when no other passes within `settleTime`, so
  /// one slow site can't hold the whole window.
  static let settledPages = 3
  static let settleTime: Duration = .milliseconds(700)
  /// How long Wikidata's facts may still take once the pages and Wikipedia are in.
  static let factsGrace: Duration = .milliseconds(700)
  /// One page's extraction (spec 500 ms; 1 MB pages missed it in CP4's live check).
  static let extractionTimeout: Duration = .milliseconds(800)
  /// Candidates under this share of the top score are dropped (spec 0.15).
  static let rankingCutoff = 0.08
  /// The snippet fallback's total, read pages and Wikipedia included (spec §3.5).
  static let snippetFallbackSources = 4
  static let tokensPerWord = 1.4
  /// Passages are collected up to this multiple of the request's tokens; `WebSearchContext`
  /// trims with the model's tokenizer (spec §5).
  static let collectionAllowance = 1.5
  /// Words lemmatized and scored per page; later passages score 0.
  static let maximumWordsScoredPerPage = 15_000
  /// Spec §2's cap on what goes to the search sites.
  static let maximumQueryWords = 50
  static let maximumQueryCharacters = 400
}

/// One candidate's outcome in a search, for the evaluation (F29 CP7). Production passes no
/// recorder, so nothing is recorded or kept.
struct SearchTraceEvent: Codable, Equatable, Sendable {
  let url: String
  let domain: String
  /// The engine's best position, by engine ID.
  let positions: [String: Int]
  /// The merged score before the trust factor, and the trust factor.
  let score: Double
  let trustFactor: Double
  /// "read", "snippet", "blocked", "cutoff", "notArticle", "wall", "offTopic", "duplicate",
  /// "wrongLanguage" or "unread".
  let verdict: String
}

protocol SearchTracing: Sendable {
  func record(_ event: SearchTraceEvent)
  /// What each lane answered, merged into what earlier calls recorded: "duckDuckGo",
  /// "duckDuckGo#2" (the second query), "retry", "wikipedia", "wikidata", "googleNews" →
  /// "results:N" or the outcome's name. No query or result text (D111).
  func recordSites(_ outcomes: [String: String])
  /// A helper step's time and outcome: "rewrite" (model, fallback, timeout, junk, failed,
  /// asWritten) and "check" (yes, no, junk, timeout, failed, skipped). No query text (D111).
  func recordStep(_ step: String, milliseconds: Int, outcome: String)
}

extension SearchTracing {
  func recordSites(_ outcomes: [String: String]) {}
  func recordStep(_ step: String, milliseconds: Int, outcome: String) {}
}

/// Wikidata's facts and Google News's headlines, with the client they use (D109, D110).
struct ExtraSearchSources: Sendable {
  let facts: WikidataFacts
  let news: GoogleNewsSearch
  let client: any SearchHTTPClient
  /// Wikidata's lookup takes up to four requests, two for a Wikipedia title.
  var factsTimeout: Duration = .milliseconds(2_500)
  var newsTimeout: Duration = SearchSiteRunner.primaryTimeout
}

/// Searches the web from the Mac (spec §1, §3, §5): the search sites, ranking, reading pages
/// within a window, the checks after reading, and passages. Weather comes from Open-Meteo alone,
/// and places from Apple Maps with a web search beside it (spec §6.4, §6.5).
struct OnDeviceSearchProvider: WebSearchProvider {
  private let sites: SearchSiteRunner
  private let reader: PageReader
  private let extractor: any ArticleExtracting
  private let quality: @Sendable () async throws -> SourceQuality
  private let preferredLanguages: @Sendable () -> [String]
  private let clock: any Clock<Duration>
  private let now: @Sendable () -> Date
  private let places: any PlaceSearching
  private let weather: any WeatherLooking
  private let geocoder: any Geocoding
  private let units: @Sendable () -> MeasurementUnits
  private let trace: (any SearchTracing)?
  private let extras: ExtraSearchSources?
  /// Queries the model's rewrite may send to DuckDuckGo. The product value is the default; the
  /// evaluation overrides it to measure one query against two (D116).
  private let maximumSiteQueries: Int

  init(sites: SearchSiteRunner, reader: PageReader, extractor: any ArticleExtracting,
       quality: @escaping @Sendable () async throws -> SourceQuality,
       preferredLanguages: @escaping @Sendable () -> [String] = { Locale.preferredLanguages },
       clock: any Clock<Duration> = ContinuousClock(),
       now: @escaping @Sendable () -> Date = Date.init,
       places: any PlaceSearching = MapKitPlaceSearch(),
       weather: any WeatherLooking = OpenMeteoWeather(),
       geocoder: any Geocoding = OpenMeteoGeocoder(),
       units: @escaping @Sendable () -> MeasurementUnits = { .current },
       trace: (any SearchTracing)? = nil, extras: ExtraSearchSources? = nil,
       maximumSiteQueries: Int = SearchAssistTuning.maximumSiteQueries) {
    self.sites = sites
    self.reader = reader
    self.extractor = extractor
    self.quality = quality
    self.preferredLanguages = preferredLanguages
    self.clock = clock
    self.now = now
    self.places = places
    self.weather = weather
    self.geocoder = geocoder
    self.units = units
    self.trace = trace
    self.extras = extras
    self.maximumSiteQueries = maximumSiteQueries
  }

  /// The app's provider, the default for everyone (D128). `offline` (the test host's default)
  /// fails every request at once and never asks Apple Maps; opt-in live tests pass false (D139).
  @MainActor static func live(trace: (any SearchTracing)? = nil,
                              offline: Bool = TestHost.isActive) -> OnDeviceSearchProvider {
    let client: any SearchHTTPClient = offline ? OfflineSearchHTTPClient() : URLSessionSearchHTTPClient.live
    let sites = SearchSiteRunner(engines: [.duckDuckGo: DuckDuckGoEngine()], wikipedia: WikipediaSearch(),
                                 client: client, health: .shared, log: OSSearchLog())
    let quality: @Sendable () async throws -> SourceQuality = {
      guard let bundle = SearchDataBundle.bundled else { throw WebSearchError.unavailable }
      let blocked = await MainActor.run { Set(WebSearchSettings.shared.blockedSites) }
      return SourceQuality(data: bundle, userBlocked: blocked)
    }
    // The reader asks the same lists, loaded with the user's blocked sites at each search.
    let blockedCheck = BlockedCheck()
    let reader = PageReader(client: client, networkGuard: NetworkGuard(isProxied: NetworkGuard.usesSystemProxy),
                            isBlocked: { blockedCheck.isBlocked($0) })
    return OnDeviceSearchProvider(sites: sites, reader: reader, extractor: ArticleExtractor.shared, quality: {
      let current = try await quality()
      blockedCheck.set(current)
      return current
    }, places: offline ? MapKitPlaceSearch.offline : MapKitPlaceSearch(), weather: OpenMeteoWeather(client: client), geocoder: OpenMeteoGeocoder(client: client),
       trace: trace, extras: ExtraSearchSources(facts: WikidataFacts(), news: GoogleNewsSearch(), client: client))
  }

  func search(_ request: WebSearchRequest) async throws -> [WebSearchResult] {
    try await search(request, assistant: nil, onActivity: { _ in })
  }

  func search(_ request: WebSearchRequest,
              onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    try await search(request, assistant: nil, onActivity: onActivity)
  }

  func search(_ request: WebSearchRequest, assistant: (any SearchModelAssistant)?,
              onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    switch request.route {
    case .web: return try await searchWeb(request, assistant: assistant, onActivity: onActivity)
    case .weather: return try await searchWeather(request, onActivity: onActivity)
    case .places: return try await searchPlaces(request, assistant: assistant, onActivity: onActivity)
    }
  }

  // MARK: Weather and places

  /// Open-Meteo only, for the location's coordinate or the geocoded named place; no search site is
  /// contacted. Any failure, or a place the geocoder can't find, web-searches "weather <place>".
  private func searchWeather(_ request: WebSearchRequest,
                             onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    let place = request.namedPlace ?? request.city
    var fallback = request
    fallback.route = .web
    fallback.namedPlace = nil
    fallback.query = place.map { "weather " + $0 } ?? request.query
    fallback.isTypedQuestion = place == nil && request.isTypedQuestion
    let found: WebSearchResult?
    do { found = try await forecast(request, onSent: { await onActivity(.sent($0)) }) } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      await onActivity(.searchLimited(SearchLimits([.openMeteo])))
      found = nil
    }
    // Outside the `do`, so that a web search that fails isn't taken for Open-Meteo's failure and run again.
    guard let found else { return try await searchWeb(fallback, assistant: nil, onActivity: onActivity) }
    await onActivity(.sourcesDiscovered([found.source]))
    return [found]
  }

  /// Open-Meteo's forecast, or nil without a place it knows.
  private func forecast(_ request: WebSearchRequest, onSent: @escaping SentSearchSink) async throws -> WebSearchResult? {
    let coordinate: SearchCoordinate
    let name: String
    if let known = request.coordinate {
      coordinate = known
      name = request.city ?? "your area"
      try Task.checkCancellation()
      await onSent(SentSearch(text: nil, service: .openMeteo, hasArea: true))
    } else if let namedPlace = request.namedPlace, let found = try await geocoder.locate(namedPlace, onSent: onSent) {
      coordinate = found.coordinate
      name = found.name
    } else {
      return nil
    }
    let forecast = try await weather.forecast(at: coordinate, units: units())
    try Task.checkCancellation()
    let moment = now()
    let result = WeatherLookup.excerpt(forecast, placeName: name, now: moment)
    let card = WeatherCardModel(forecast: forecast, placeName: name, isNamed: request.coordinate == nil, days: request.weatherDays,
                                now: moment)
    guard card != nil || request.weatherDays.runPast(forecast.daily.time) else { return result }
    // As get_weather tells capable models: the card shows the figures, so the reply needn't recite
    // them, or the days asked for are past the forecast.
    var lines = result.snippets.joined(separator: "\n").components(separatedBy: "\n")
    lines.insert(WeatherTool.cardNote(card, days: request.weatherDays, forecast: forecast), at: min(1, lines.count))
    return WebSearchResult(source: result.source, snippets: [lines.joined(separator: "\n")], site: result.site,
                           kind: result.kind, weatherCard: card)
  }

  /// Apple Maps and the web route at the same time; the places result comes first. MapKit gets the
  /// question without its nearby cues and the rounded location, or the named area in the query;
  /// the search sites get only the city. A MapKit failure or no places leaves the web results.
  private func searchPlaces(_ request: WebSearchRequest, assistant: (any SearchModelAssistant)?,
                            onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    let mapQuery = SearchRouting.webQuery(request.query, city: nil)
    var web = request
    web.route = .web
    try Task.checkCancellation()
    if !mapQuery.isEmpty {
      await onActivity(.sent(SentSearch(text: mapQuery, service: .appleMaps, hasArea: request.coordinate != nil)))
    }
    async let found: [PlaceResult]? = { [places] in
      guard !mapQuery.isEmpty else { return nil }
      return try? await places.places(matching: mapQuery, near: request.coordinate)
    }()
    let webResults: Result<[WebSearchResult], any Error>
    do {
      webResults = .success(try await searchWeb(web, assistant: assistant, onActivity: onActivity))
    } catch {
      webResults = .failure(error)
    }
    let answer = await found
    let mapResults = MapKitPlaceSearch.nearest(answer ?? [], from: request.distanceOrigin)
    try Task.checkCancellation()
    if answer == nil, !mapQuery.isEmpty { await onActivity(.searchLimited(SearchLimits([.appleMaps]))) }
    guard !mapResults.isEmpty else { return try webResults.get() }
    if case .failure(let error) = webResults, let limits = SearchLimits(error, step: .searching) {
      await onActivity(.searchLimited(SearchLimits(limits.services)))
    }
    let excerpt = PlaceSearch.excerpt(mapResults, query: mapQuery, units: units())
    await onActivity(.sourcesDiscovered([excerpt.source]))
    return [excerpt] + ((try? webResults.get()) ?? [])
  }

  // MARK: The web route

  /// One question for the web, with what every step needs to know about it.
  private struct WebQuestion: Sendable {
    let request: WebSearchRequest
    let plan: SearchQueryPlan
    let quality: SourceQuality
    let languages: [String]
    let region: SearchRegion
    let lemmas: Set<String>
    let onActivity: AssistantActivitySink

    var onSent: SentSearchSink { { [onActivity] in await onActivity(.sent($0)) } }

    /// The article, when it isn't blocked and shares a content word with the question.
    func usable(_ outcome: WikipediaOutcome) -> WikipediaArticle? {
      guard case .article(let article) = outcome, !quality.isBlocked(article.url),
            OnDeviceSearchProvider.shares(article, lemmas) else { return nil }
      return article
    }
  }

  /// What the search sites answered, ranked.
  private struct FoundPages {
    let runs: [[SearchEngineID: EngineOutcome]]
    /// Nil once the search was widened to any date.
    let dateFilter: SearchRecency?
    let isEmpty: Bool
    let merged: [RankedCandidate]
    let selection: ResultRanking.Selection
  }

  private func searchWeb(_ request: WebSearchRequest, assistant: (any SearchModelAssistant)?,
                         onActivity: @escaping AssistantActivitySink) async throws -> [WebSearchResult] {
    let question = try await prepare(request, assistant: assistant, onActivity: onActivity)
    var siteOutcomes: [String: String] = [:]
    let side = startSideLookups(for: question)
    defer { side.cancel() }
    let found = try await askSites(question, siteOutcomes: &siteOutcomes)

    // 5. Report.
    let toRead = found.selection.readQueue
    if !toRead.isEmpty {
      await onActivity(.sourcesDiscovered(toRead.prefix(OnDeviceSearchTiming.readLimit).map(Self.source)))
    }
    try Task.checkCancellation()

    // 6. Read within the window.
    let allowed = Self.allowedLanguages(question: request.query, preferred: question.languages)
    let outcomes = await read(toRead, allowedLanguages: allowed, window: OnDeviceSearchTiming.readingWindow)
    try Task.checkCancellation()

    let (sources, excerpts) = try await collect(side, for: question, found: found, allowedLanguages: allowed,
                                                articles: Self.articles(toRead, outcomes: outcomes), siteOutcomes: &siteOutcomes)

    // 7–9. Near-duplicates, passages, the off-topic check, the order and the snippet fallback.
    func assembled(_ sources: [Source]) -> (ordered: [(source: Source, passages: [Passage])], deduplicated: Set<String>) {
      assemble(sources, toRead: toRead, outcomes: outcomes, snippetOnly: found.selection.snippetOnly,
               request: request, questionLemmas: question.lemmas, quality: question.quality)
    }
    var evidence = assembled(sources)
    // The "enough?" check and its one retry, on the small-model path only (D108).
    if let assistant, request.isTypedQuestion,
       let missing = await check(request.query, ordered: evidence.ordered, excerpts: excerpts, assistant: assistant) {
      let added = try await retry(question, missing: missing, found: found, allowedLanguages: allowed, siteOutcomes: &siteOutcomes)
      if !added.isEmpty { evidence = assembled(sources + added) }
    }
    let ordered = evidence.ordered

    // Nothing left: when the sites themselves failed, say so rather than "no results" (D77).
    guard !ordered.isEmpty || !excerpts.isEmpty else { throw await failure(found, siteOutcomes, onActivity) }
    await reportLimits(found, siteOutcomes, onActivity)
    if !excerpts.isEmpty { await onActivity(.sourcesDiscovered(excerpts.map(\.source))) }

    // 10. Results within the budget; Wikidata's facts and the headlines first.
    if let trace {
      func keys(_ kind: EvidenceKind) -> Set<String> {
        Set(ordered.compactMap { entry in
          entry.source.kind == kind ? entry.source.candidate.map { URLNormalizer.key($0.url) } : nil
        })
      }
      Self.record(trace, merged: found.merged, quality: question.quality, selection: found.selection, toRead: toRead,
                  outcomes: outcomes, deduplicated: evidence.deduplicated, kept: keys(.article), snippets: keys(.snippet))
    }
    return excerpts + Self.collect(ordered, maximumTokens: request.maximumTokens)
  }

  /// 0. The queries: the typed question as keywords, by the model or the clean-up (D107).
  private func prepare(_ request: WebSearchRequest, assistant: (any SearchModelAssistant)?,
                       onActivity: @escaping AssistantActivitySink) async throws -> WebQuestion {
    await extractor.warmUp()
    let quality = try await self.quality()
    let languages = preferredLanguages()
    let text = Self.siteQuery(SearchRouting.webQuery(request.query, city: request.city))
    guard !text.isEmpty else { throw WebSearchError.emptyQuery }
    let plan = await queryPlan(request, siteText: text, assistant: assistant)
    // A stop during the rewrite sends nothing further (D124).
    try Task.checkCancellation()
    return WebQuestion(request: request, plan: plan, quality: quality, languages: languages, region: SearchRegion.current(),
                       lemmas: PassageRanker.contentLemmas(request.query), onActivity: onActivity)
  }

  /// Wikipedia gets the first query, and isn't asked for day or week questions. Wikidata starts now
  /// when the rewrite named an entity, or from Wikipedia's article.
  private func startSideLookups(for question: WebQuestion) -> SideLookups {
    let request = question.request, plan = question.plan, onSent = question.onSent
    let asksWikipedia = request.recency != .day && request.recency != .week
    let wikipediaTask: Task<WikipediaOutcome, Never>? = asksWikipedia ? Task { [sites] in
      await sites.lookUpWikipedia(plan.queries[0], preferredLanguages: question.languages, onSent: onSent)
    } : nil
    let factsTask: Task<WikidataEntityFacts?, Never>? = extras.flatMap { extras in
      guard plan.entity != nil || wikipediaTask != nil else { return nil }
      return Task { [clock] in
        var title: String?
        if plan.entity == nil {
          guard let outcome = await wikipediaTask?.value, let article = question.usable(outcome), !Task.isCancelled else { return nil }
          title = article.title
        }
        return await LookupTimeLimit.value(within: extras.factsTimeout, clock: clock) { [title] in
          await extras.facts.lookup(entity: plan.entity, wikipediaTitle: title, preferredLanguages: question.languages,
                                    using: ReportingSearchClient.reading(["search", "titles"], in: extras.client,
                                                                         service: .searchSites, onSent: onSent))
        } ?? nil
      }
    }
    let newsTask: Task<[NewsHeadline]?, Never>? = extras.flatMap { extras in
      // Google never receives a location: a request with a city skips the headlines (D122).
      // A user who blocked Google News never has it asked (D125).
      guard request.city == nil, !question.quality.isBlocked(GoogleNewsSearch.homeURL),
            GoogleNewsSearch.applies(question: request.query, recency: request.recency) else {
        return nil
      }
      let query = plan.queries[0]
      return Task { [clock] in
        await LookupTimeLimit.value(within: extras.newsTimeout, clock: clock) {
          await extras.news.search(query, region: question.region,
                                   using: ReportingSearchClient.searchSites(extras.client, sending: query, onSent: onSent))
        } ?? nil
      }
    }
    return SideLookups(wikipedia: wikipediaTask, facts: factsTask, news: newsTask)
  }

  /// 1–4. The sites, one run per query at once (the sites pace themselves), and the ranking.
  private func askSites(_ question: WebQuestion, siteOutcomes: inout [String: String]) async throws -> FoundPages {
    let plan = question.plan, region = question.region, onSent = question.onSent
    var dateFilter = question.request.dateFilter
    var runs = await withTaskGroup(of: (Int, [SearchEngineID: EngineOutcome]).self) { [dateFilter] group in
      for (index, query) in plan.queries.enumerated() {
        group.addTask { [sites] in
          (index, await sites.run(EngineQuery(text: query, region: region, recency: dateFilter), onSent: onSent))
        }
      }
      var results: [Int: [SearchEngineID: EngineOutcome]] = [:]
      for await (index, run) in group { results[index] = run }
      return plan.queries.indices.compactMap { results[$0] }
    }
    try Task.checkCancellation()
    for (index, run) in runs.enumerated() {
      for (engine, outcome) in run {
        siteOutcomes[engine.rawValue + (index == 0 ? "" : "#\(index + 1)")] = Self.outcomeName(outcome)
      }
    }
    // Hardly anything that recent: older pages still beat no answer.
    let siteAnswers = runs.flatMap(\.values)
    if dateFilter != nil, siteAnswers.contains(where: { $0 == .noResults || !Self.results($0).isEmpty }),
       Set(siteAnswers.flatMap(Self.results).map { URLNormalizer.key($0.url) }).count < WebSearchPolicy.fewestFilteredResults {
      dateFilter = nil
      let anyDate = await sites.run(EngineQuery(text: plan.queries[0], region: region, recency: nil), onSent: onSent)
      try Task.checkCancellation()
      for (engine, outcome) in anyDate { siteOutcomes[engine.rawValue + "#anyDate"] = Self.outcomeName(outcome) }
      runs.append(anyDate)
    }
    trace?.recordSites(siteOutcomes)

    let lists = runs.map { $0.values.flatMap(Self.results) }
    let merged = Self.fuse(lists.map { ResultRanking.merge($0, weights: RankingTuning.engineWeights, quality: question.quality) })
    return FoundPages(runs: runs, dateFilter: dateFilter, isEmpty: lists.allSatisfy(\.isEmpty), merged: merged,
                      selection: ResultRanking.select(merged, quality: question.quality, cutoff: OnDeviceSearchTiming.rankingCutoff))
  }

  /// The read pages with Wikipedia's article, and the facts and headlines. Throws when every site
  /// failed and nothing else can help.
  private func collect(_ side: SideLookups, for question: WebQuestion, found: FoundPages, allowedLanguages: Set<String>,
                       articles: [Source], siteOutcomes: inout [String: String]) async throws
    -> (sources: [Source], excerpts: [WebSearchResult]) {
    var sources = articles
    // Wikipedia's lane, when it shares a content word with the question.
    var wikipedia: WikipediaArticle?
    if let task = side.wikipedia {
      let outcome = await Self.value(of: task)
      switch outcome {
      case .article: siteOutcomes["wikipedia"] = "results:1"
      case .none: siteOutcomes["wikipedia"] = "noResults"
      case .failed: siteOutcomes["wikipedia"] = "failed"
      }
      wikipedia = question.usable(outcome)
    } else {
      siteOutcomes["wikipedia"] = "skipped"
    }
    trace?.recordSites(siteOutcomes)
    try Task.checkCancellation()
    if found.isEmpty, wikipedia == nil, question.plan.entity == nil || side.facts == nil, side.news == nil {
      throw await failure(found, siteOutcomes, question.onActivity)
    }
    if let article = wikipedia {
      await question.onActivity(.sourcesDiscovered([WebSearchSource(title: article.title, url: article.url)]))
      if let page = Self.wikipediaPage(article, allowedLanguages: allowedLanguages) {
        sources.append(Source(kind: .wikipedia, candidate: nil, page: page))
      }
    }

    // Wikidata's facts when the entity shares a content word with the question; the headlines.
    var excerpts: [WebSearchResult] = []
    if let task = side.facts {
      // With no page read, the facts matter more and get their whole time.
      let facts = articles.isEmpty ? await Self.value(of: task)
        : await LookupTimeLimit.value(within: OnDeviceSearchTiming.factsGrace, clock: clock) { await Self.value(of: task) } ?? nil
      siteOutcomes["wikidata"] = facts.map { "results:\($0.facts.count)" } ?? "noResults"
      if let facts, !question.quality.isBlocked(facts.url),
         !PassageRanker.contentLemmas(facts.label).isDisjoint(with: question.lemmas) {
        excerpts.append(WikidataFacts.excerpt(facts))
      }
    }
    if let task = side.news {
      let headlines = await Self.value(of: task)
      siteOutcomes["googleNews"] = headlines.map { $0.isEmpty ? "noResults" : "results:\($0.count)" } ?? "failed"
      // Headlines from a blocked or unsafe publisher are dropped (D125).
      let kept = (headlines ?? []).filter { headline in headline.publisherURL.map { !question.quality.isBlocked($0) } ?? true }
      if !kept.isEmpty { excerpts.append(GoogleNewsSearch.excerpt(kept)) }
    }
    trace?.recordSites(siteOutcomes)
    try Task.checkCancellation()
    return (sources, excerpts)
  }

  /// One more search with the missing words: the new pages it read.
  private func retry(_ question: WebQuestion, missing: String, found: FoundPages, allowedLanguages: Set<String>,
                     siteOutcomes: inout [String: String]) async throws -> [Source] {
    let query = Self.siteQuery(question.plan.queries[0] + " " + missing)
    let run = await sites.run(EngineQuery(text: query, region: question.region, recency: found.dateFilter), onSent: question.onSent)
    try Task.checkCancellation()
    for outcome in run.values { siteOutcomes["retry"] = Self.outcomeName(outcome) }
    trace?.recordSites(siteOutcomes)
    let seen = Set(found.merged.map { URLNormalizer.key($0.url) })
    let fresh = ResultRanking.select(ResultRanking.merge(run.values.flatMap(Self.results), weights: RankingTuning.engineWeights,
                                                         quality: question.quality),
                                     quality: question.quality, cutoff: OnDeviceSearchTiming.rankingCutoff)
      .readQueue.filter { !seen.contains(URLNormalizer.key($0.url)) }
    guard !fresh.isEmpty else { return [] }
    await question.onActivity(.sourcesDiscovered(fresh.prefix(OnDeviceSearchTiming.readLimit).map(Self.source)))
    let outcomes = await read(fresh, allowedLanguages: allowedLanguages, window: SearchAssistTuning.retryReadingWindow)
    try Task.checkCancellation()
    return Self.articles(fresh, outcomes: outcomes)
  }

  // MARK: The helper calls (D107, D108)

  /// The typed question's keyword queries; any other query as written.
  private func queryPlan(_ request: WebSearchRequest, siteText: String,
                         assistant: (any SearchModelAssistant)?) async -> SearchQueryPlan {
    // A query a model wrote, and the places route's "near <city>" query, go as written.
    guard request.isTypedQuestion, request.city == nil else {
      return SearchQueryPlan(queries: [siteText], entity: nil)
    }
    let cleaned = Self.siteQuery(SearchQueryRewrite.keywords(siteText))
    let fallback = cleaned.isEmpty ? siteText : cleaned
    guard let assistant else {
      trace?.recordStep("rewrite", milliseconds: 0, outcome: "fallback")
      return SearchQueryPlan(queries: [fallback], entity: nil)
    }
    let started = ContinuousClock.now
    let reply = await SearchAssistCall.run(assistant, prompt: SearchQueryRewrite.prompt(question: siteText, today: now()),
                                           maximumTokens: SearchAssistTuning.rewriteTokens,
                                           timeout: SearchAssistTuning.rewriteTimeout, clock: clock)
    let milliseconds = Self.milliseconds(since: started)
    var parsed: (queries: [String], entity: String?)?
    let outcome: String
    switch reply {
    case .value(let output):
      parsed = SearchQueryRewrite.parse(output, question: siteText)
      outcome = parsed == nil ? "junk" : "model"
    case .timeout: outcome = "timeout"
    case .failed: outcome = "failed"
    }
    trace?.recordStep("rewrite", milliseconds: milliseconds, outcome: outcome)
    let queries = (parsed?.queries ?? []).prefix(maximumSiteQueries).map(Self.siteQuery).filter { !$0.isEmpty }
    return SearchQueryPlan(queries: queries.isEmpty ? [fallback] : queries, entity: parsed?.entity)
  }

  /// The missing words when the model says the passages don't answer the question; nil otherwise.
  private func check(_ question: String, ordered: [(source: Source, passages: [Passage])], excerpts: [WebSearchResult],
                     assistant: any SearchModelAssistant) async -> String? {
    // Page passages fill the word budget first, then the facts and headlines (D122).
    var shown: [(title: String, text: String)] = ordered.map { entry in
      (entry.source.page?.article.title ?? entry.source.candidate?.title ?? "",
       entry.passages.prefix(2).map(\.text).joined(separator: " "))
    }
    shown += excerpts.map { ($0.source.title, $0.snippets.joined(separator: " ")) }
    guard !shown.isEmpty else {
      trace?.recordStep("check", milliseconds: 0, outcome: "skipped")
      return nil
    }
    let started = ContinuousClock.now
    let reply = await SearchAssistCall.run(assistant, prompt: SearchSufficiencyCheck.prompt(question: question, sources: shown),
                                           maximumTokens: SearchAssistTuning.checkTokens,
                                           timeout: SearchAssistTuning.checkTimeout, clock: clock)
    let milliseconds = Self.milliseconds(since: started)
    var missing: String?
    let outcome: String
    switch reply {
    case .value(let output):
      switch SearchSufficiencyCheck.parse(output, question: question) {
      case .enough?: outcome = "yes"
      case .missing(let words)?: (outcome, missing) = ("no", words)
      case nil: outcome = "junk"
      }
    case .timeout: outcome = "timeout"
    case .failed: outcome = "failed"
    }
    trace?.recordStep("check", milliseconds: milliseconds, outcome: outcome)
    return missing
  }

  /// Steps 7–9 over the read sources: near-duplicates, passages and order, and snippets when fewer
  /// than 2 pages pass.
  private func assemble(_ sources: [Source], toRead: [RankedCandidate], outcomes: [Int: ReadOutcome],
                        snippetOnly: [RankedCandidate], request: WebSearchRequest, questionLemmas: Set<String>,
                        quality: SourceQuality)
    -> (ordered: [(source: Source, passages: [Passage])], deduplicated: Set<String>) {
    // 7. Near-duplicates: the less trusted copy goes, or the lower score; Wikipedia stays.
    let kept = dropDuplicates(sources, quality: quality)
    let deduplicated = Set(kept.compactMap { $0.candidate.map { URLNormalizer.key($0.url) } })

    // 8. Passages, the off-topic check and the order.
    var ordered = order(kept, question: request.query, questionLemmas: questionLemmas, recency: request.recency)

    // 9. Snippets when fewer than 2 pages pass.
    let passingPages = ordered.filter { $0.source.kind == .article }.count
    if passingPages < 2 {
      let excluded = Set(ordered.compactMap { $0.source.candidate.map { URLNormalizer.key($0.url) } })
      let snippets = Self.snippetCandidates(toRead, outcomes: outcomes, snippetOnly: snippetOnly)
        .filter { !excluded.contains(URLNormalizer.key($0.url)) }
      for candidate in snippets.prefix(max(0, OnDeviceSearchTiming.snippetFallbackSources - ordered.count)) {
        ordered.append((source: Source(kind: .snippet, candidate: candidate, page: nil),
                        passages: [Passage(text: candidate.snippet, order: 0)]))
      }
    }
    return (ordered, deduplicated)
  }

  /// Several queries' merged lists as one: positions merged, scores summed per URL — reciprocal-rank
  /// fusion with k = 0, matching each list's own `weight / position` score — so one list keeps its
  /// order and scores exactly (D107).
  static func fuse(_ lists: [[RankedCandidate]]) -> [RankedCandidate] {
    guard lists.count > 1 else { return lists.first ?? [] }
    var order: [String] = []
    var fused: [String: RankedCandidate] = [:]
    for list in lists {
      for candidate in list {
        let key = URLNormalizer.key(candidate.url)
        guard var existing = fused[key] else {
          fused[key] = candidate
          order.append(key)
          continue
        }
        existing.score += candidate.score
        if candidate.title.count > existing.title.count { existing.title = candidate.title }
        if candidate.snippet.count > existing.snippet.count { existing.snippet = candidate.snippet }
        for (engine, position) in candidate.positions {
          existing.positions[engine] = min(existing.positions[engine] ?? .max, position)
        }
        fused[key] = existing
      }
    }
    return order.enumerated().compactMap { offset, key in fused[key].map { (offset, $0) } }
      .sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0 < $1.0 }
      .map(\.1)
  }

  /// The task's value; cancelling the search cancels the task too (D124).
  private static func value<T: Sendable>(of task: Task<T, Never>) async -> T {
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
  }

  private static func results(_ outcome: EngineOutcome) -> [EngineResult] {
    if case .results(let results) = outcome { return results }
    return []
  }

  private static func outcomeName(_ outcome: EngineOutcome) -> String {
    if case .results(let results) = outcome { return "results:\(results.count)" }
    return "\(outcome)"
  }

  private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
    let elapsed = start.duration(to: .now).components
    return Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000)
  }

  // MARK: Steps

  /// One event per candidate the ranking saw. Verdicts are the pipeline's own outcomes.
  private static func record(_ trace: any SearchTracing, merged: [RankedCandidate], quality: SourceQuality,
                             selection: ResultRanking.Selection, toRead: [RankedCandidate],
                             outcomes: [Int: ReadOutcome], deduplicated: Set<String>, kept: Set<String>,
                             snippets: Set<String>) {
    var readIndex: [String: Int] = [:]
    for (index, candidate) in toRead.enumerated() { readIndex[URLNormalizer.key(candidate.url)] = index }
    let snippetOnly = Set(selection.snippetOnly.map { URLNormalizer.key($0.url) })
    for candidate in merged {
      let key = URLNormalizer.key(candidate.url)
      let verdict: String
      if quality.isBlocked(candidate.url) {
        verdict = "blocked"
      } else if let index = readIndex[key] {
        switch outcomes[index] {
        case .passed?:
          verdict = kept.contains(key) ? "read" : (deduplicated.contains(key) ? "offTopic" : "duplicate")
        case .rejected(let page)?:
          verdict = verdictName(page)
        case .refused?:
          verdict = "blocked"
        case .unread?, nil:
          verdict = snippets.contains(key) ? "snippet" : "unread"
        }
      } else if snippetOnly.contains(key) {
        verdict = snippets.contains(key) ? "snippet" : "unread"
      } else {
        verdict = "cutoff"
      }
      var positions: [String: Int] = [:]
      for (engine, position) in candidate.positions { positions[engine.rawValue] = position }
      trace.record(SearchTraceEvent(url: candidate.url.absoluteString, domain: candidate.domain, positions: positions,
                                    score: candidate.score, trustFactor: quality.trustFactor(for: candidate.url),
                                    verdict: verdict))
    }
  }

  private static func verdictName(_ verdict: PageVerdict) -> String {
    switch verdict {
    case .keep: "read"
    case .notArticle: "notArticle"
    case .wall: "wall"
    case .wrongLanguage: "wrongLanguage"
    }
  }

  /// A read page or Wikipedia's article, ready for passages.
  struct ReadPage: Sendable {
    let url: URL
    let article: ExtractedArticle
    let passages: [Passage]
    /// Prepared once per page, where pages are read side by side: scoring runs again on a retry.
    let lemmas: [[String]]
    let shingles: Set<UInt64>

    init(url: URL, article: ExtractedArticle, passages: [Passage]) {
      self.url = url
      self.article = article
      self.passages = passages
      lemmas = PassageRanker.passageLemmas(passages, wordLimit: OnDeviceSearchTiming.maximumWordsScoredPerPage)
      shingles = PageChecks.shingles(article.blocks.map(\.text).joined(separator: "\n"))
    }
  }

  enum ReadOutcome: Sendable {
    case passed(ReadPage)
    /// The checks turned it down; its snippet stays usable for a wall or a non-article.
    case rejected(PageVerdict)
    /// Not read: a network or HTTP failure, a skipped type, an extraction failure. Snippet usable.
    case unread
    /// The guard or the blocklist refused it: neither the page nor its snippet (D64).
    case refused
  }

  struct Source: Sendable {
    let kind: EvidenceKind
    let candidate: RankedCandidate?
    let page: ReadPage?
  }

  private enum ReadEvent: Sendable {
    case read(Int, ReadOutcome)
    case windowEnded
    /// `settleTime` went by since this many pages had passed.
    case settled(Int)
  }

  /// Keeps up to `readLimit` reads running, within `readingWindow`. A failure starts the next
  /// candidate; `earlyStopPages` passes, `settledPages` passes and then a quiet `settleTime`, the
  /// window's end or cancellation stops every read.
  private func read(_ queue: [RankedCandidate], allowedLanguages: Set<String>,
                    window: Duration) async -> [Int: ReadOutcome] {
    guard !queue.isEmpty else { return [:] }
    return await withTaskGroup(of: ReadEvent.self) { group in
      group.addTask { [clock] in
        try? await clock.sleep(for: window)
        return .windowEnded
      }
      var outcomes: [Int: ReadOutcome] = [:]
      var next = 0, running = 0, passed = 0
      while next < queue.count, running < OnDeviceSearchTiming.readLimit {
        let index = next, candidate = queue[index]
        group.addTask { .read(index, await readPage(candidate, allowedLanguages: allowedLanguages)) }
        next += 1
        running += 1
      }
      while let event = await group.next() {
        if case .settled(let count) = event, count < passed { continue }
        guard case .read(let index, let outcome) = event else { break }
        running -= 1
        outcomes[index] = outcome
        if case .passed = outcome {
          passed += 1
          if passed >= OnDeviceSearchTiming.earlyStopPages { break }
          if passed >= OnDeviceSearchTiming.settledPages, running > 0 {
            group.addTask { [clock, passed] in
              try? await clock.sleep(for: OnDeviceSearchTiming.settleTime)
              return .settled(passed)
            }
          }
        } else if next < queue.count, !Task.isCancelled {
          let start = next, candidate = queue[start]
          group.addTask { .read(start, await readPage(candidate, allowedLanguages: allowedLanguages)) }
          next += 1
          running += 1
        }
        if running == 0 { break }
      }
      group.cancelAll()
      return outcomes
    }
  }

  /// The candidates whose page passed, as sources.
  private static func articles(_ candidates: [RankedCandidate], outcomes: [Int: ReadOutcome]) -> [Source] {
    candidates.indices.compactMap { index in
      guard case .passed(let page)? = outcomes[index] else { return nil }
      return Source(kind: .article, candidate: candidates[index], page: page)
    }
  }

  private func readPage(_ candidate: RankedCandidate, allowedLanguages: Set<String>) async -> ReadOutcome {
    let fetched: FetchedPage
    switch await reader.fetch(candidate.url) {
    case .page(let page): fetched = page
    case .refused: return .refused
    case .failed, .skipped: return .unread
    }
    guard !Task.isCancelled else { return .unread }
    let article: ExtractedArticle
    switch fetched.format {
    case .html:
      do { article = try await extractor.extract(html: fetched.content, url: fetched.finalURL) } catch { return .unread }
    case .text:
      article = ExtractedArticle(title: candidate.title, siteName: nil, published: nil,
                                 blocks: PassageRanker.paragraphBlocks(fetched.content), isReaderable: true)
    }
    let verdict = PageChecks.basic(article, isWikipedia: false, allowedLanguages: allowedLanguages)
    guard verdict == .keep else { return .rejected(verdict) }
    let passages = PassageRanker.passages(from: article.blocks)
    guard !Task.isCancelled else { return .unread }
    return .passed(ReadPage(url: fetched.finalURL, article: article, passages: passages))
  }

  private static func wikipediaPage(_ article: WikipediaArticle, allowedLanguages: Set<String>) -> ReadPage? {
    let blocks = PassageRanker.paragraphBlocks(article.text, lineBreaks: true)
    let extracted = ExtractedArticle(title: article.title, siteName: "Wikipedia", published: nil, blocks: blocks, isReaderable: true)
    guard PageChecks.basic(extracted, isWikipedia: true, allowedLanguages: allowedLanguages) == .keep else { return nil }
    return ReadPage(url: article.url, article: extracted, passages: PassageRanker.passages(from: blocks))
  }

  private func dropDuplicates(_ sources: [Source], quality: SourceQuality) -> [Source] {
    let shingles = sources.map { $0.page?.shingles ?? [] }
    var dropped = Set<Int>()
    for first in sources.indices where !dropped.contains(first) {
      for second in sources.indices where second > first && !dropped.contains(second) {
        guard PageChecks.jaccard(shingles[first], shingles[second]) >= PageChecks.duplicateThreshold else { continue }
        dropped.insert(loser(sources[first], first, sources[second], second, quality: quality))
        if dropped.contains(first) { break }
      }
    }
    return sources.indices.filter { !dropped.contains($0) }.map { sources[$0] }
  }

  /// Wikipedia always stays; otherwise the lower trust factor, then the lower score, then the
  /// later one goes.
  private func loser(_ a: Source, _ aIndex: Int, _ b: Source, _ bIndex: Int, quality: SourceQuality) -> Int {
    if a.kind == .wikipedia { return bIndex }
    if b.kind == .wikipedia { return aIndex }
    let aTrust = a.page.map { quality.trustFactor(for: $0.url) } ?? 1
    let bTrust = b.page.map { quality.trustFactor(for: $0.url) } ?? 1
    if aTrust != bTrust { return aTrust > bTrust ? bIndex : aIndex }
    let aScore = a.candidate?.score ?? 0, bScore = b.candidate?.score ?? 0
    if aScore != bScore { return aScore > bScore ? bIndex : aIndex }
    return bIndex
  }

  /// Scores passages over every source, drops off-topic pages while 2 others remain, and orders
  /// sources by (search score) × (best passage ÷ overall best) × (stale factor).
  private func order(_ sources: [Source], question: String, questionLemmas: Set<String>,
                     recency: SearchRecency?) -> [(source: Source, passages: [Passage])] {
    guard !sources.isEmpty else { return [] }
    let scored = PassageRanker.scoreWithLemmas(sources.map { $0.page?.passages ?? [] },
                                               lemmas: sources.map { $0.page?.lemmas ?? [] }, question: question)
    let bests = scored.pages.map { $0.map(\.score).max() ?? 0 }
    let overallBest = bests.max() ?? 0
    var kept = Array(sources.indices)
    // Worst-ranked first, so the check never drops below 2 other pages.
    for index in sources.indices.reversed() where kept.count - 1 >= 2 {
      if PageChecks.isOffTopic(bestPassageScore: bests[index], overallBestScore: overallBest,
                               pageLemmas: scored.pageLemmas[index], questionLemmas: questionLemmas) {
        kept.removeAll { $0 == index }
      }
    }
    let topScore = sources.compactMap { $0.candidate?.score }.max() ?? 1
    let date = now()
    let ranked = kept.map { index -> (index: Int, score: Double) in
      let source = sources[index]
      let match = overallBest > 0 ? bests[index] / overallBest : 1
      let article = source.page?.article
      let stale = PageChecks.staleFactor(published: article?.published ?? article?.modified, recency: recency, now: date)
      return (index, (source.candidate?.score ?? topScore) * match * stale)
    }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
    return ranked.map { (source: sources[$0.index], passages: PassageRanker.ordered(scored.pages[$0.index])) }
  }

  /// Unread, failed, wall and not-an-article candidates, and snippet-only ones, best first;
  /// never refused, off-topic, duplicate or wrong-language ones (D74).
  private static func snippetCandidates(_ queue: [RankedCandidate], outcomes: [Int: ReadOutcome],
                                        snippetOnly: [RankedCandidate]) -> [RankedCandidate] {
    let fromQueue = queue.indices.compactMap { index -> RankedCandidate? in
      switch outcomes[index] {
      case nil, .unread?: return queue[index]
      case .rejected(let verdict)? where verdict == .wall || verdict == .notArticle: return queue[index]
      default: return nil
      }
    }
    return (fromQueue + snippetOnly)
      .filter { !$0.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      .enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
      .map(\.element)
  }

  /// Round-robin: each source's best passage, then each one's second, and so on, until the
  /// estimated tokens reach `collectionAllowance` × the budget; each source stops at
  /// `WebSearchLimits.tokensPerSource` (D74).
  static func collect(_ ordered: [(source: Source, passages: [Passage])], maximumTokens: Int) -> [WebSearchResult] {
    let budget = Double(maximumTokens) * OnDeviceSearchTiming.collectionAllowance / OnDeviceSearchTiming.tokensPerWord
    let perSource = Double(WebSearchLimits.tokensPerSource) / OnDeviceSearchTiming.tokensPerWord
    var taken = Array(repeating: [String](), count: ordered.count)
    var sourceWords = Array(repeating: 0, count: ordered.count)
    var total = 0
    var round = 0
    var progressed = true
    collecting: while progressed {
      progressed = false
      for index in ordered.indices where round < ordered[index].passages.count {
        guard Double(total) < budget else { break collecting }
        let passage = ordered[index].passages[round].text
        let words = TextWords.count(in: passage)
        guard sourceWords[index] == 0 || Double(sourceWords[index] + words) <= perSource else { continue }
        taken[index].append(passage)
        sourceWords[index] += words
        total += words
        progressed = true
      }
      round += 1
    }
    return ordered.indices.compactMap { index in
      guard !taken[index].isEmpty else { return nil }
      let (source, _) = ordered[index]
      let text = taken[index].joined(separator: "\n…\n")
      switch source.kind {
      case .snippet:
        let candidate = source.candidate!
        return WebSearchResult(source: Self.source(candidate), snippets: [text], site: candidate.domain, kind: .snippet)
      default:
        let page = source.page!
        let title = page.article.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let site = page.article.siteName.flatMap { $0.isEmpty ? nil : $0 } ?? source.candidate?.domain
        return WebSearchResult(source: WebSearchSource(title: title.isEmpty ? (source.candidate?.title ?? "") : title,
                                                       url: page.url),
                               snippets: [text], site: site, published: page.article.published, kind: source.kind)
      }
    }
  }

  // MARK: Helpers

  /// At most 50 words and 400 characters, whitespace collapsed (spec §2).
  static func siteQuery(_ query: String) -> String {
    var text = query.split(whereSeparator: \.isWhitespace).prefix(OnDeviceSearchTiming.maximumQueryWords)
      .joined(separator: " ")
    if text.count > OnDeviceSearchTiming.maximumQueryCharacters {
      text = String(text.prefix(OnDeviceSearchTiming.maximumQueryCharacters))
      if let space = text.lastIndex(of: " ") { text = String(text[..<space]) }
    }
    return text.trimmingCharacters(in: .whitespaces)
  }

  /// Names the sites that gave nothing because they refused, changed or didn't answer (R10).
  private func reportLimits(_ found: FoundPages, _ siteOutcomes: [String: String], _ onActivity: AssistantActivitySink) async {
    var services: Set<SearchLimits.Service> = []
    if found.isEmpty, Self.failure(found.runs) != .noResults { services.insert(.duckDuckGo) }
    if siteOutcomes["wikipedia"] == "failed" { services.insert(.wikipedia) }
    if siteOutcomes["googleNews"] == "failed" { services.insert(.googleNews) }
    if !services.isEmpty { await onActivity(.searchLimited(SearchLimits(services))) }
  }

  /// Why nothing came back. The error itself covers sites that all failed.
  private func failure(_ found: FoundPages, _ siteOutcomes: [String: String], _ onActivity: AssistantActivitySink) async -> WebSearchError {
    let error = found.isEmpty ? Self.failure(found.runs) : .noResults
    if error == .noResults { await reportLimits(found, siteOutcomes, onActivity) }
    return error
  }

  /// Rate limited if any site was, or asked for a challenge; unavailable if every site failed;
  /// otherwise nothing found.
  static func failure(_ runs: [[SearchEngineID: EngineOutcome]]) -> WebSearchError {
    let outcomes = runs.flatMap(\.values)
    if outcomes.contains(.rateLimited) || outcomes.contains(.blocked) { return .rateLimited }
    if outcomes.allSatisfy({ $0 == .failed || $0 == .unrecognized }) { return .unavailable }
    return .noResults
  }

  /// Wikipedia's title or first 300 characters share a content word with the question.
  private static func shares(_ article: WikipediaArticle, _ questionLemmas: Set<String>) -> Bool {
    !PassageRanker.contentLemmas(article.title + "\n" + article.text.prefix(300)).isDisjoint(with: questionLemmas)
  }

  /// The Mac's preferred languages plus the question's, when the recognizer can tell.
  private static func allowedLanguages(question: String, preferred: [String]) -> Set<String> {
    var languages = Set(preferred)
    if let language = NLLanguageRecognizer.dominantLanguage(for: question), language != .undetermined {
      languages.insert(language.rawValue)
    }
    return languages
  }

  private static func source(_ candidate: RankedCandidate) -> WebSearchSource {
    WebSearchSource(title: candidate.title, url: candidate.url)
  }
}

/// The reader's blocklist check, following the lists the current search loaded.
private final class BlockedCheck: @unchecked Sendable {
  private let lock = NSLock()
  private var quality: SourceQuality?
  func set(_ quality: SourceQuality) { lock.withLock { self.quality = quality } }
  /// Blocked until a search has loaded the lists.
  func isBlocked(_ url: URL) -> Bool { lock.withLock { quality?.isBlocked(url) ?? true } }
}

extension MapKitPlaceSearch {
  /// Fails at once, for the test host (D139).
  static let offline = MapKitPlaceSearch(run: { _, _, _ in throw URLError(.notConnectedToInternet) })
}

/// The test host's network for `OnDeviceSearchProvider.live()`: every request fails at once,
/// so no test reaches a search site, a page, Open-Meteo or Apple Maps by accident (CP8).
struct OfflineSearchHTTPClient: SearchHTTPClient {
  func send(_ request: URLRequest, maximumBytes: Int) async throws -> SearchHTTPResponse {
    throw URLError(.notConnectedToInternet)
  }
}
