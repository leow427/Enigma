import Foundation

/// The pages linked in a question, read before a model that can't open one itself answers it (F42).
struct LinkedEvidence: Sendable {
  var results: [WebSearchResult] = []
  /// For the model: what couldn't be read.
  var notes: [String] = []
  /// The same for the person, in the line above the reply.
  var lines: [String] = []

  var isEmpty: Bool { results.isEmpty && notes.isEmpty }
}

/// A question about a page that couldn't be read, which no model could answer.
struct LinkedPageError: LocalizedError, Equatable {
  let lines: [String]
  var errorDescription: String? { lines.joined(separator: " ") + " Your draft has been kept." }
}

extension LinkedPageReader {
  /// More words than this beside the links hold the page's text, as a line about one that couldn't be read suggests.
  private static let maximumQuestionCharacters = 300

  /// Reads the links `prompt` asks about, in order. Throws a `LinkedPageError` when none could be read
  /// and there's nothing else to answer from. `hasMore` is a screenshot, attached text or a search.
  func evidence(for prompt: String, hasMore: Bool = false, onActivity: AssistantActivitySink) async throws -> LinkedEvidence {
    let links = PastedLinks.asked(in: prompt)
    var evidence = LinkedEvidence()
    guard !links.isEmpty else { return evidence }
    let question = LinkQuestion(prompt)
    for url in links.prefix(PastedLinks.maximumAsked) {
      await onActivity(.readingPage(url.siteName))
      do { evidence.results.append(try await read(url, for: question).result) } catch let failure as LinkedPageFailure {
        evidence.notes.append(failure.result(for: url))
        evidence.lines.append(failure.line(for: url))
      }
    }
    if links.count > PastedLinks.maximumAsked {
      evidence.notes.append("Only the first \(PastedLinks.maximumAsked) of the user's \(links.count) links were opened. Say so.")
      evidence.lines.append("Only the first \(PastedLinks.maximumAsked) links were opened.")
    }
    let hasText = PastedLinks.removed(from: prompt).count > Self.maximumQuestionCharacters
    if evidence.results.isEmpty, question.needsPage, !hasMore, !hasText { throw LinkedPageError(lines: evidence.lines) }
    return evidence
  }
}
