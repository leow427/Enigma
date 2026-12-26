import Foundation

/// Loading the local model while the user types (F32): one at a time, not too often, and not again for
/// a model that failed until the next send.
struct WarmUp {
  struct Draft {
    let text: String
    let mode: ChatMode
    let hasScreenshot: Bool
  }

  /// When a warm-up started, its model, and the typed commands it read. Another model or other
  /// commands need another prefix, so they warm at once.
  private struct Start {
    let at: ContinuousClock.Instant
    let modelID: String
    let commands: Set<SlashCommand>
  }

  private enum Phase {
    case cold
    /// `later` is the latest draft change meanwhile, looked at again once it ends. `start` is nil once a
    /// title took the server's prompt cache.
    case warming(Start?, later: Draft?)
    case warm(Start)
  }

  /// How often typing may warm the model. Well inside the minute after which an idle server unloads,
  /// so it stays loaded while the user types.
  static let interval: Duration = .seconds(10)

  private var phase = Phase.cold
  private var failedModelID: String?

  var isRunning: Bool { if case .warming = phase { true } else { false } }

  func mayStart(modelID: String, commands: Set<SlashCommand>, now: ContinuousClock.Instant = .now) -> Bool {
    guard modelID != failedModelID else { return false }
    switch phase {
    case .cold: return true
    case .warming: return false
    case .warm(let last):
      return last.modelID != modelID || last.commands != commands || last.at.duration(to: now) >= Self.interval
    }
  }

  mutating func start(modelID: String, commands: Set<SlashCommand>, now: ContinuousClock.Instant = .now) {
    phase = .warming(Start(at: now, modelID: modelID, commands: commands), later: nil)
  }

  /// Keeps a draft for when the running warm-up ends.
  mutating func lookAgain(at draft: Draft) {
    if case .warming(let start, _) = phase { phase = .warming(start, later: draft) }
  }

  /// Returns the draft to look at now. One that found the server busy read nothing, so it doesn't count.
  mutating func end(modelID: String, with result: LocalWarmUpResult) -> Draft? {
    guard case .warming(let start, let later) = phase else { return nil }
    phase = if let start, result != .busy { .warm(start) } else { .cold }
    if result == .failed { failedModelID = modelID }
    return later
  }

  /// Something else took the server's one prompt cache.
  mutating func cool() {
    switch phase {
    case .cold, .warm: phase = .cold
    case .warming(_, let later): phase = .warming(nil, later: later)
    }
  }

  /// A send tries a model whose warm-up failed again; its error, if any, then shows.
  mutating func forgetFailure() { failedModelID = nil }
}
