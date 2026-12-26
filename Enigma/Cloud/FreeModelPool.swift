import Foundation
import os

extension Notification.Name {
  /// Posted with a `FreeSwitch` when the free pool switches models for a daily limit (F34).
  static let freeModelSwitched = Notification.Name("FreeModelPool.switched")
}

/// The free pool's change of the saved choice. A pick made while the next model was still silent is
/// newer than `from`, so it stays.
struct FreeSwitch: Equatable, Sendable {
  let from: String
  let to: String
}

/// The Free models provider (F34): runs the chosen free model and, when one runs out before its
/// reply starts, retries the same request on the next ranked model.
struct FreeModelPool: ChatProvider, ToolCallingChatProvider {
  let gemini: any ChatProvider
  let apple: (any ChatProvider)?
  var usage: FreeModelUsage = .shared
  /// The free model IDs set up on this Mac, default first.
  let models: @Sendable () -> [String]
  let allowsGeminiInAuto: @Sendable () -> Bool
  let onSwitch: @Sendable (FreeSwitch) -> Void
  var now: @Sendable () -> Date = Date.init
  /// How long a model may say nothing before it counts as busy and the next one answers.
  var firstEventDeadline: Duration = .seconds(12)
  /// The same with /think: Gemini says nothing until it has finished thinking.
  var thinkingDeadline: Duration = .seconds(90)

  /// Why the pool left a model.
  private enum Reason { case dailyLimit, busy, missing }

  /// The pool the app uses: models from the saved Gemini key, the Auto toggle from preferences,
  /// and switches announced to `CloudSettingsModel`.
  static func live(gemini: any ChatProvider, credentialStore: any CloudCredentialStore) -> FreeModelPool {
    // Trying a busy model again would only delay the next model's answer.
    var once = gemini as? GeminiContentClient
    once?.retryDelays = []
    return FreeModelPool(
      gemini: once ?? gemini, apple: nil,
      models: {
        let hasKey = (try? credentialStore.containsAPIKey(for: .gemini)) ?? false
        return FreeModelCatalog.available(hasGeminiKey: hasKey, appleAvailable: false).map(\.id)
      },
      allowsGeminiInAuto: { CloudPreferencesStore().autoMayUseFreeGemini() },
      onSwitch: { NotificationCenter.default.post(name: .freeModelSwitched, object: $0) })
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    run(request) { provider, request in provider.stream(request) }
  }

  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    run(request) { provider, request in
      guard let tools = provider as? any ToolCallingChatProvider else {
        return AsyncThrowingStream { $0.finish(throwing: CloudProviderError.invalidResponse) }
      }
      return tools.stream(request, toolbox: toolbox)
    }
  }

  private func run(
    _ request: ChatRequest,
    start: @escaping @Sendable (any ChatProvider, ChatRequest) -> AsyncThrowingStream<ChatEvent, Error>
  ) -> AsyncThrowingStream<ChatEvent, Error> {
    CloudToolLoop.stream { continuation in
      let chosen = request.route.modelID
      let available = models().filter { id in
        !request.route.isAuto || FreeModelCatalog.underlyingProvider(id) == nil || allowsGeminiInAuto()
      }
      guard !available.isEmpty else { throw CloudProviderError.missingAPIKey(.gemini) }
      // Another model, maybe another company's, never stands in for a choice that isn't set up.
      // Auto's pick may be left out for privacy; Auto then takes the next one it may use.
      guard available.contains(chosen) || request.route.isAuto else {
        throw CloudProviderError.unsupportedModel(.free, modelID: chosen)
      }
      let order = (available.contains(chosen) ? [chosen] : []) + available.filter { $0 != chosen }
      let deadline = ThinkCommand.enabled(in: request.messages) ? thinkingDeadline : firstEventDeadline
      // The model the user chose and why the pool left it, for the notice.
      var left: (model: String, reason: Reason)?
      // Whether each model passed over is out for the day. One that was only busy keeps its place, so
      // nothing further down becomes the saved choice.
      var areAllOut = true
      // Models Google no longer has for this key, with its answer.
      var missing: [String: CloudProviderError] = [:]
      for id in order {
        try Task.checkCancellation()
        if usage.isExhausted(id, now: now()) {
          left = left ?? (id, .dailyLimit)
          continue
        }
        guard let provider = FreeModelCatalog.underlyingProvider(id) == nil ? apple : gemini else { continue }
        let route = FreeModelCatalog.underlyingProvider(id).map {
          Route(mode: request.route.mode, providerID: $0.rawValue, modelID: id, usesNetwork: request.route.usesNetwork)
        } ?? Route(mode: request.route.mode, providerID: CloudProviderID.free.rawValue, modelID: id,
                   usesNetwork: request.route.usesNetwork)
        let attempt = ChatRequest(sessionID: request.sessionID, messages: request.messages, route: route,
                              image: request.image, allowsCloudImages: request.allowsCloudImages,
                              providerSearch: request.providerSearch)
        if let left { continuation.yield(.activity(.notice(notice(for: id, left: left, isSwitch: areAllOut)))) }
        if id != chosen { continuation.yield(.activity(.answeredBy(FreeModelCatalog.displayName(id)))) }
        var started = false
        do {
          for try await event in Self.busyIfSilent(start(provider, attempt), for: deadline) {
            // Daily limits move the user's choice; a busy model, or Auto's pick, only this request.
            if !started, left != nil, areAllOut, !request.route.isAuto { onSwitch(FreeSwitch(from: chosen, to: id)) }
            started = true
            continuation.yield(event)
          }
          return
        } catch let error as CloudProviderError where !started {
          switch error {
          case .quotaExhausted(_, let resetsAt):
            usage.markExhausted(id, until: resetsAt, now: now())
            left = left ?? (id, .dailyLimit)
          case .rateLimited:
            areAllOut = false
            left = left ?? (id, .busy)
          case .requestFailed(let status, _) where (500...599).contains(status):
            // Google's free tier answers an overloaded model with 503.
            areAllOut = false
            left = left ?? (id, .busy)
          case .requestFailed(404, _):
            areAllOut = false
            left = left ?? (id, .missing)
            missing[id] = error
          default:
            throw error
          }
        }
      }
      let offered = available.filter { missing[$0] == nil }
      if offered.isEmpty, let error = missing[order[0]] { throw error }
      // Only a daily limit on every model is "limits reached"; otherwise a model is just busy.
      if let reset = usage.earliestReset(among: offered, now: now()) { throw CloudProviderError.quotaExhausted(.free, resetsAt: reset) }
      throw CloudProviderError.rateLimited(.free)
    }
  }

  private enum FirstEvent { case waiting, arrived, gaveUp }

  /// Ends `stream` as a busy model when it yields nothing within `deadline`, cancelling it;
  /// once it has yielded, it runs to the end however slowly.
  private static func busyIfSilent(_ stream: AsyncThrowingStream<ChatEvent, Error>,
                                   for deadline: Duration) -> AsyncThrowingStream<ChatEvent, Error> {
    AsyncThrowingStream { continuation in
      // Whichever comes first, an event or the deadline, decides once: text is never followed by "busy".
      let state = OSAllocatedUnfairLock(initialState: FirstEvent.waiting)
      let pump = Task {
        do {
          for try await event in stream {
            guard state.withLock({ if $0 == .waiting { $0 = .arrived }; return $0 == .arrived }) else { return }
            continuation.yield(event)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      let timer = Task {
        try await Task.sleep(for: deadline)
        guard state.withLock({ if $0 == .waiting { $0 = .gaveUp }; return $0 == .gaveUp }) else { return }
        // Ending the stream cancels the pump. Cancelled first, it could end the stream itself, as a finished reply.
        continuation.finish(throwing: CloudProviderError.rateLimited(.free))
      }
      continuation.onTermination = { _ in pump.cancel(); timer.cancel() }
    }
  }

  /// `isSwitch`: `id` becomes the choice, rather than answering this request only.
  private func notice(for id: String, left: (model: String, reason: Reason), isSwitch: Bool) -> String {
    let next = FreeModelCatalog.displayName(id), previous = FreeModelCatalog.displayName(left.model)
    switch left.reason {
    case .busy: return "Answered with \(next): \(previous) is busy right now."
    case .missing: return "Answered with \(next): \(previous) isn't available."
    case .dailyLimit: break
    }
    let reset = usage.resetTime(left.model).map { " (resets \($0.formatted(date: .omitted, time: .shortened)))" } ?? ""
    return "\(isSwitch ? "Switched to" : "Answered with") \(next): \(previous) reached its free daily limit\(reset)."
  }
}
