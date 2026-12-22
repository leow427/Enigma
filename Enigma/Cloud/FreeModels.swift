import Foundation

/// The free cloud models (F34): Gemini's free tier on the user's own key and Apple's model on
/// Private Cloud Compute, ranked by capability.
enum FreeModelCatalog {
  static let applePCC = "apple-pcc"

  /// The default first, then the step-downs. 3.8 Flash is the most capable but comes last: live on
  /// 2026-10-31 its free tier took 8–91 s for "hi" against 0.8 s for 3.6 Flash (owner chose 3.6).
  static let reviewed = ["gemini-3.6-flash", applePCC, "gemini-3.5-flash-lite", "gemini-3.8-flash"]

  /// `reviewed`, with each line's newest version in front of it once the daily check found it quick.
  static var ranked: [String] {
    var ids = reviewed
    for id in quick.values {
      guard let line = CloudModelLine(id, provider: .free) else { continue }
      ids.removeAll { $0 == id }
      ids.insert(id, at: ids.firstIndex { CloudModelLine($0, provider: .free)?.name == line.name } ?? 0)
    }
    return ids
  }

  /// The lines whose newest version is checked, with the model each starts from.
  static let lines = [(name: "flash", first: "gemini-3.6-flash"), (name: "flash-lite", first: "gemini-3.5-flash-lite")]
  private static let quickKey = "aiSpotlight.cloud.quickFreeModels"
  /// By line, the newest version that answered quickly when last checked.
  static var quick: [String: String] {
    get { EnigmaStorage.defaults.dictionary(forKey: quickKey) as? [String: String] ?? [:] }
    set { EnigmaStorage.defaults.set(newValue, forKey: quickKey) }
  }

  /// Whether `modelID` starts answering "hi" within `limit`. Nil when that couldn't be learned, such as
  /// offline or out of free usage. Nothing of the person's is sent.
  static func answersQuickly(_ modelID: String, gemini: any ChatProvider, limit: Duration = .seconds(3)) async -> Bool? {
    let request = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "hi")],
      route: Route(mode: .cloud, providerID: CloudProviderID.gemini.rawValue, modelID: modelID, usesNetwork: true))
    return await withTaskGroup(of: Bool?.self) { group in
      group.addTask {
        do {
          for try await event in gemini.stream(request) { if case .token = event { return true } }
          return nil
        } catch CloudProviderError.requestFailed(let status, _) where status != 403 { return false } catch { return nil }
      }
      group.addTask {
        do { try await Task.sleep(for: limit) } catch { return nil }
        return false
      }
      let answer = await group.next() ?? nil
      group.cancelAll()
      return answer
    }
  }

  /// Whether Settings and welcome setup mention Apple's model, including the macOS 26 upgrade line.
  /// Off until the Private Cloud Compute entitlement is granted and the client ships.
  static let showsApple = false

  private static let displayNames = [
    "gemini-3.8-flash": "Gemini 3.8 Flash", applePCC: "Apple's cloud model",
    "gemini-3.6-flash": "Gemini 3.6 Flash", "gemini-3.5-flash-lite": "Gemini 3.5 Flash-Lite",
  ]

  static func displayName(_ modelID: String) -> String {
    if let name = displayNames[modelID] { return name }
    guard let line = CloudModelLine(modelID, provider: .free) else { return modelID }
    let name = line.name.split(separator: "-").map(\.capitalized).joined(separator: "-")
    return "Gemini \(line.version.map(String.init).joined(separator: ".")) \(name)"
  }

  static func available(hasGeminiKey: Bool, appleAvailable: Bool) -> [CloudModel] {
    ranked.filter { $0 == applePCC ? appleAvailable : hasGeminiKey }
      .map { CloudModel(id: $0, displayName: displayName($0), provider: .free) }
  }

  /// The provider that answers for a free model ID or its display name: Gemini, or nil for Apple's model.
  static func underlyingProvider(_ model: String) -> CloudProviderID? {
    model == applePCC || model == displayName(applePCC) ? nil : .gemini
  }
}

/// When each free model that ran out comes back. Kept in memory only: a relaunch tries again.
final class FreeModelUsage: @unchecked Sendable {
  static let shared = FreeModelUsage()

  private let lock = NSLock()
  private var resets: [String: Date] = [:]

  /// With no reset time from the provider, the model is skipped for an hour.
  func markExhausted(_ modelID: String, until: Date?, now: Date = Date()) {
    lock.withLock { resets[modelID] = until ?? now.addingTimeInterval(3_600) }
  }

  /// Google counts per project, so another key has its own limits.
  func forgetGemini() {
    lock.withLock { resets = resets.filter { FreeModelCatalog.underlyingProvider($0.key) != .gemini } }
  }

  func isExhausted(_ modelID: String, now: Date) -> Bool {
    lock.withLock { resets[modelID].map { $0 > now } ?? false }
  }

  func resetTime(_ modelID: String) -> Date? {
    lock.withLock { resets[modelID] }
  }

  /// The earliest reset among `modelIDs`, when every one of them is out at `now`.
  func earliestReset(among modelIDs: [String], now: Date) -> Date? {
    guard !modelIDs.isEmpty, modelIDs.allSatisfy({ isExhausted($0, now: now) }) else { return nil }
    return modelIDs.compactMap(resetTime).min()
  }
}
