import Foundation

/// A time limit around one lookup; the loser is cancelled, and the caller's cancellation wins.
enum LookupTimeLimit {
  static func run<T: Sendable>(_ limit: Duration, clock: any Clock<Duration> = ContinuousClock(),
                               timeoutError: any Error & Sendable,
                               _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T?.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await clock.sleep(for: limit)
        return nil
      }
      defer { group.cancelAll() }
      guard let first = try await group.next(), let value = first else {
        try Task.checkCancellation()
        throw timeoutError
      }
      return value
    }
  }

  /// The operation's value, or nil once `limit` passes; the loser is cancelled.
  static func value<T: Sendable>(within limit: Duration, clock: any Clock<Duration>,
                                 _ operation: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
      group.addTask { await operation() }
      group.addTask {
        try? await clock.sleep(for: limit)
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  /// One GET through search's own session, as JSON-ish data, with Open-Meteo's errors.
  static func get(_ url: URL, client: any SearchHTTPClient, maximumBytes: Int) async throws -> Data {
    var request = URLRequest(url: url)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let response: SearchHTTPResponse
    do {
      response = try await client.send(request, maximumBytes: maximumBytes)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      throw WeatherLookupError.unreachable
    }
    guard response.statusCode == 200 else { throw WeatherLookupError.failed(response.statusCode) }
    guard !response.truncated else { throw WeatherLookupError.invalidResponse }
    return response.body
  }
}
