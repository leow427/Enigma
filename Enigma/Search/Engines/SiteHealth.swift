import Foundation

/// How one search site has answered lately (spec §2). `strike` and `rest` can both hold: a challenge
/// for one query can come back while another's block already rests the site.
struct SiteHealth {
  /// The site's rest after a block sign, and its step on the ladder. It outlasts the rest, so the
  /// next block's rest is longer.
  private var rest: (step: Int, until: ContinuousClock.Instant)?
  /// A pending rate-limit strike: the challenged query's fingerprint (`String.hashValue`, seeded
  /// per launch; never logged or stored) and when its skip ends.
  private var strike: (query: Int, skipUntil: ContinuousClock.Instant)?
  /// The last booked search, which may still be to come.
  private var lastSearch: ContinuousClock.Instant?

  func isResting(at now: ContinuousClock.Instant) -> Bool { rest.map { now < $0.until } ?? false }

  /// True while this query is sitting out after its own challenge.
  func isSkipped(_ query: Int, at now: ContinuousClock.Instant) -> Bool {
    strike.map { $0.query == query && now < $0.skipUntil } ?? false
  }

  mutating func recordFailure(at now: ContinuousClock.Instant) {
    guard !isResting(at: now) else { return }
    let step = min(rest.map { $0.step + 1 } ?? 0, EngineHealth.cooldownSteps.count - 1)
    rest = (step, now.advanced(by: EngineHealth.cooldownSteps[step]))
  }

  mutating func recordRateLimited(query: Int, at now: ContinuousClock.Instant) {
    if let strike, strike.query != query {
      self.strike = nil
      recordFailure(at: now)
    } else {
      strike = (query, now.advanced(by: EngineHealth.cooldownSteps[0]))
    }
  }

  mutating func recordSuccess() {
    rest = nil
    strike = nil
  }

  func pacingDelay(at now: ContinuousClock.Instant) -> Duration {
    guard let ready = lastSearch?.advanced(by: EngineHealth.pacingInterval), ready > now else { return .zero }
    return now.duration(to: ready)
  }

  mutating func reservePacingSlot(at now: ContinuousClock.Instant) -> Duration {
    let delay = pacingDelay(at: now)
    lastSearch = now.advanced(by: delay)
    return delay
  }
}
