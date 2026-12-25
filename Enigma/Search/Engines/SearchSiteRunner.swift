import Foundation

/// Queries the search sites for one search (spec §2). Every engine it's given starts at once with
/// its own time limit; Wikipedia is asked separately, so pages never wait for it. The owner's
/// lineup has no backup site, so there is no Startpage rule (decision D33).
struct SearchSiteRunner: Sendable {
  static let primaryTimeout: Duration = .seconds(2)

  private let engines: [SearchEngineID: any SearchEngine]
  private let wikipedia: WikipediaSearch
  private let client: any SearchHTTPClient
  private let health: EngineHealth
  private let log: any SearchLogging
  private let clock: any Clock<Duration>

  init(engines: [SearchEngineID: any SearchEngine], wikipedia: WikipediaSearch, client: any SearchHTTPClient,
       health: EngineHealth, log: any SearchLogging, clock: any Clock<Duration> = ContinuousClock()) {
    self.engines = engines
    self.wikipedia = wikipedia
    self.client = client
    self.health = health
    self.log = log
    self.clock = clock
  }

  /// `onSent` hears the query as a site is asked: one that is skipped or stopped gets nothing.
  func run(_ query: EngineQuery, onSent: @escaping SentSearchSink = { _ in }) async -> [SearchEngineID: EngineOutcome] {
    await withTaskGroup(of: (SearchEngineID, EngineOutcome).self) { group in
      for (id, engine) in engines {
        group.addTask { (id, await runEngine(id, engine, query, onSent: onSent)) }
      }
      return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }
  }

  func lookUpWikipedia(_ query: String, preferredLanguages: [String],
                       onSent: @escaping SentSearchSink = { _ in }) async -> WikipediaOutcome {
    await LookupTimeLimit.value(within: Self.primaryTimeout, clock: clock) {
      await wikipedia.lookup(query, preferredLanguages: preferredLanguages,
                             using: ReportingSearchClient.searchSites(client, sending: query, onSent: onSent))
    } ?? .failed
  }

  /// One site: skipped while cooling down, paced, timed out, and its outcome recorded. A run
  /// cancelled from outside, a skip, a timeout and a network error record nothing (D37, D41, D45, D47).
  private func runEngine(_ id: SearchEngineID, _ engine: any SearchEngine, _ query: EngineQuery,
                         onSent: @escaping SentSearchSink) async -> EngineOutcome {
    // Both skips are reported as rate limited, so the user hears "limiting requests" rather than to
    // check their connection, and nothing is recorded.
    if await health.isCoolingDown(id) { return .rateLimited }
    // A query the site just challenged isn't sent again for a minute (D45).
    let fingerprint = query.text.hashValue
    if await health.isSkipped(id, query: fingerprint) { return .rateLimited }
    let delay = await health.reservePacingSlot(id)
    if delay > .zero {
      do { try await clock.sleep(for: delay) } catch { return .failed }
      // Another search may have hit a block, or challenged this query, while this one waited.
      if await health.isCoolingDown(id) { return .rateLimited }
      if await health.isSkipped(id, query: fingerprint) { return .rateLimited }
    }
    guard !Task.isCancelled else { return .failed }

    let observer = ObservingClient(base: ReportingSearchClient.searchSites(client, sending: query.text, onSent: onSent))
    let outcome = await LookupTimeLimit.value(within: Self.primaryTimeout, clock: clock) {
      await engine.search(query, using: observer)
    } ?? .failed
    guard !Task.isCancelled else { return outcome }

    switch outcome {
    case .results, .noResults:
      await health.recordSuccess(id)
    case .unrecognized:
      let page = observer.lastResponse
      log.unrecognizedPage(engine: id, status: page?.status ?? 0, bytes: page?.bytes ?? 0)
      await health.recordFailure(id)
    case .blocked:
      await health.recordFailure(id)
    case .rateLimited:
      await health.recordRateLimited(id, query: fingerprint)
    case .failed:
      // A timeout or network error isn't a block sign (spec §2); with DuckDuckGo the only web index,
      // a slow network mustn't take it away for a minute or more (decision D41). A server error
      // that did answer is logged (D47).
      if let page = observer.lastResponse {
        log.failedPage(engine: id, status: page.status, bytes: page.bytes)
      }
    }
    return outcome
  }
}

/// Remembers the status and size of the last response, so an unrecognized page can be logged
/// without the engine passing them back.
private final class ObservingClient: SearchHTTPClient, @unchecked Sendable {
  private let base: any SearchHTTPClient
  private let lock = NSLock()
  private var last: (status: Int, bytes: Int)?

  init(base: any SearchHTTPClient) { self.base = base }

  var lastResponse: (status: Int, bytes: Int)? { lock.withLock { last } }

  func send(_ request: URLRequest, maximumBytes: Int) async throws -> SearchHTTPResponse {
    let response = try await base.send(request, maximumBytes: maximumBytes)
    lock.withLock { last = (response.statusCode, response.body.count) }
    return response
  }
}
