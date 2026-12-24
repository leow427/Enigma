import Foundation
import XCTest
@testable import Enigma

final class ScreenTestCredentialStore: CloudCredentialStore, @unchecked Sendable {
  private let lock = NSLock()
  private var keys: [CloudProviderID: String]

  init(keys: [CloudProviderID: String] = [:]) {
    self.keys = keys
  }

  func apiKey(for provider: CloudProviderID) throws -> String? {
    lock.withLock { keys[provider] }
  }

  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws {
    lock.withLock { keys[provider] = apiKey }
  }

  func removeAPIKey(for provider: CloudProviderID) throws {
    _ = lock.withLock { keys.removeValue(forKey: provider) }
  }
}

final class ScreenTestTransport: CloudNetworkTransport, @unchecked Sendable {
  typealias DataHandler = @Sendable (URLRequest) async throws -> CloudDataResponse
  typealias StreamHandler = @Sendable (URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error>

  private let lock = NSLock()
  private let dataHandler: DataHandler
  private let streamHandler: StreamHandler
  private var storedDataRequests: [URLRequest] = []
  private var storedStreamRequests: [URLRequest] = []

  init(
    dataHandler: @escaping DataHandler = { _ in
      CloudDataResponse(data: Data(), statusCode: 200)
    },
    streamHandler: @escaping StreamHandler = { _ in
      AsyncThrowingStream { $0.finish() }
    }
  ) {
    self.dataHandler = dataHandler
    self.streamHandler = streamHandler
  }

  var dataRequests: [URLRequest] { lock.withLock { storedDataRequests } }
  var streamRequests: [URLRequest] { lock.withLock { storedStreamRequests } }

  func data(for request: URLRequest) async throws -> CloudDataResponse {
    lock.withLock { storedDataRequests.append(request) }
    return try await dataHandler(request)
  }

  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    lock.withLock { storedStreamRequests.append(request) }
    return streamHandler(request)
  }
}

/// Hands out one key, or none, whatever is saved or removed.
struct FixedCredentials: CloudCredentialStore, WebSearchCredentialStore {
  var key: String? = "test-key"
  func apiKey(for provider: CloudProviderID) -> String? { key }
  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) {}
  func removeAPIKey(for provider: CloudProviderID) {}
  func apiKey() -> String? { key }
  func setAPIKey(_ value: String) {}
  func removeAPIKey() {}
}

/// A web search key kept in memory, where a test can save and remove it.
final class MemorySearchCredentials: WebSearchCredentialStore, @unchecked Sendable {
  private let key: LockedBox<String?>
  init(_ key: String? = nil) { self.key = LockedBox(key) }
  func apiKey() -> String? { key.value }
  func setAPIKey(_ value: String) { key.update { $0 = value } }
  func removeAPIKey() { key.update { $0 = nil } }
}

/// A Mac with no connection.
struct OfflineTransport: CloudNetworkTransport {
  func data(for request: URLRequest) async throws -> CloudDataResponse { throw URLError(.notConnectedToInternet) }
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    AsyncThrowingStream { $0.finish(throwing: URLError(.notConnectedToInternet)) }
  }
}

/// Fails the test, saying `failure`, if anything asks for the network.
struct NoNetworkTransport: CloudNetworkTransport {
  var failure = "Unexpected network request"
  func data(for request: URLRequest) async throws -> CloudDataResponse {
    XCTFail(failure)
    return try await OfflineTransport().data(for: request)
  }
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    XCTFail(failure)
    return OfflineTransport().stream(for: request)
  }
}
