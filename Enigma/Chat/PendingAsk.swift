import Foundation

/// The one question open on a card, and the tool that waits for its answer. Each wait ends exactly once:
/// with the person's answer, or with nil when it was stopped, ran out of time, or never got a card
/// because another question was open.
@MainActor
final class PendingAsk<Question: Identifiable & Sendable, Answer: Sendable> where Question.ID == UUID {
  private struct Open {
    /// This wait, so that its late cancellation can't end the next one.
    let wait: UUID
    let question: Question
    let opening: CardOpening
    let deadline: ContinuousClock.Instant?
    let continuation: CheckedContinuation<Answer?, Never>
  }

  private var open: Open?
  private let grantDelay: Duration
  /// Puts the open question on screen, or takes the card away.
  private let show: (Question?) -> Void

  init(grantDelay: Duration = CardOpening.standardDelay, show: @escaping (Question?) -> Void) {
    self.grantDelay = grantDelay
    self.show = show
  }

  /// Waits for the answer to `question`.
  func ask(_ question: Question) async -> Answer? {
    guard open == nil, !Task.isCancelled, !ToolDeadline.hasPassed else { return nil }
    let wait = UUID(), deadline = ToolDeadline.current
    let timeLimit = deadline.map { deadline in
      Task { [weak self] in
        guard (try? await Task.sleep(until: deadline, clock: .continuous)) != nil else { return }
        self?.end(wait)
      }
    }
    defer { timeLimit?.cancel() }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        open = Open(wait: wait, question: question, opening: CardOpening(openedNowWith: grantDelay), deadline: deadline,
                    continuation: continuation)
        show(question)
        // Whoever is told of the card may close it at once.
        if open?.wait != wait { show(open?.question) }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.end(wait) }
    }
  }

  /// The person's answer to the card for the question `id`. One that `allows` something doesn't count
  /// right after the card opened, or once nobody waits for it. False says the answer didn't count.
  @discardableResult
  func answer(_ answer: Answer, to id: UUID, allows: Bool) -> Bool {
    guard let open, open.question.id == id else { return false }
    guard !allows || (open.opening.acceptsGrants && open.deadline.map { .now < $0 } ?? true) else { return false }
    end(with: answer)
    return true
  }

  /// Takes the question back, as when its request stops.
  func close() { end(with: nil) }

  private func end(_ wait: UUID) {
    if open?.wait == wait { end(with: nil) }
  }

  private func end(with answer: Answer?) {
    guard let ended = open else { return }
    open = nil
    show(nil)
    ended.continuation.resume(returning: answer)
  }
}

/// When the program that called the running tool stops waiting for it. Only Claude Code sets one: a card
/// that outlived its call could still send or change something the reply calls failed.
enum ToolDeadline {
  @TaskLocal static var current: ContinuousClock.Instant?
  static var hasPassed: Bool { current.map { .now >= $0 } ?? false }
}
