import Foundation

final class URLSessionCloudTransport: CloudNetworkTransport, @unchecked Sendable {
  /// API-key requests carry prompts, replies and the key, so nothing about them may reach the disk.
  static let shared = URLSessionCloudTransport(privateConfiguration: .ephemeral)

  private let session: URLSession
  /// The settings the session runs with, for tests.
  var configuration: URLSessionConfiguration { session.configuration }

  init(session: URLSession) {
    self.session = session
  }

  /// A session with no cache, cookies, stored credentials or redirects. A redirect would forward
  /// the prompt and the key header to another address.
  convenience init(privateConfiguration: URLSessionConfiguration) {
    let configuration = privateConfiguration.copy() as! URLSessionConfiguration
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCredentialStorage = nil
    self.init(session: URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil))
  }

  func data(for request: URLRequest) async throws -> CloudDataResponse {
    let (data, response) = try await session.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw CloudProviderError.invalidResponse
    }
    return CloudDataResponse(data: data, statusCode: httpResponse.statusCode)
  }

  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let (bytes, response) = try await session.bytes(for: request)
          guard let httpResponse = response as? HTTPURLResponse else {
            throw CloudProviderError.invalidResponse
          }
          continuation.yield(.response(
            statusCode: httpResponse.statusCode,
            // A date instead of seconds counts as too long to wait.
            retryAfter: httpResponse.value(forHTTPHeaderField: "Retry-After").map { TimeInterval($0) ?? .infinity },
            shouldRetry: httpResponse.value(forHTTPHeaderField: "x-should-retry").flatMap(Bool.init)
          ))

          var buffer = [UInt8]()
          buffer.reserveCapacity(4_096)
          for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            // Forward complete SSE lines promptly, even while the connection stays open.
            // Keep long lines bounded here; the parser joins raw bytes before UTF-8 decoding.
            if byte == 0x0A || buffer.count == 4_096 {
              continuation.yield(.data(Data(buffer)))
              buffer.removeAll(keepingCapacity: true)
            }
          }
          if !buffer.isEmpty {
            continuation.yield(.data(Data(buffer)))
          }
          continuation.finish()
        } catch {
          // As it is, so the caller can tell a dropped connection from being offline.
          continuation.finish(throwing: error is CancellationError || (error as? URLError)?.code == .cancelled
            ? CancellationError() : error)
        }
      }
      continuation.onTermination = { @Sendable _ in
        task.cancel()
      }
    }
  }
}

/// The disk cache behind `URLSession.shared`. Versions up to 0.13.3 sent API-key chats through it,
/// so it could hold prompts, replies and keys in plain text.
enum NetworkDiskCache {
  /// Turns the shared cache off, then deletes what earlier versions left. Call it at launch, before
  /// anything uses the network, and never from a test: the test host shares the app's real folder.
  static func turnOffAndClear() {
    URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
    HTTPCookieStorage.shared.removeCookies(since: .distantPast)
    guard let bundleID = Bundle.main.bundleIdentifier,
          let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
    remove(from: caches.appending(path: bundleID))
  }

  /// Deletes only the cache's own files. The updater keeps its downloads in the same folder.
  static func remove(from folder: URL) {
    for name in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"] {
      try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
  }
}
