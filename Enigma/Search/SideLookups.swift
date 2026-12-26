import Foundation

/// What runs beside the search sites and the reading, so pages never wait for it (D109, D110).
/// Nil: not asked for this question.
struct SideLookups: Sendable {
  let wikipedia: Task<WikipediaOutcome, Never>?
  let facts: Task<WikidataEntityFacts?, Never>?
  let news: Task<[NewsHeadline]?, Never>?

  func cancel() {
    wikipedia?.cancel()
    facts?.cancel()
    news?.cancel()
  }
}
