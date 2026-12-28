import AppKit
import Foundation

/// Whether the one local model server runs, and who has it.
enum LocalServerState {
  case off
  /// A request has the server. No session until it has started one, unless an earlier request left its
  /// own. `warmUp` is the request itself when it's only a warm-up, which a real one waits for.
  case taken(by: UUID, LocalModelRuntimeSession?, warmUp: Task<LocalWarmUpResult, Never>?)
  /// The request's reply is being written, so stopping it can keep the server.
  case streaming(for: UUID, LocalModelRuntimeSession)
  /// Loaded until the countdown ends.
  case idle(countdown: UUID, Task<Void, Never>, LocalModelRuntimeSession)

  /// The request that has the server.
  var owner: UUID? {
    switch self {
    case .off, .idle: nil
    case .taken(let id, _, _), .streaming(let id, _): id
    }
  }

  var session: LocalModelRuntimeSession? {
    switch self {
    case .off: nil
    case .taken(_, let session, _): session
    case .streaming(_, let session), .idle(_, _, let session): session
    }
  }
}

/// What came of loading the model and reading the start of a prompt ahead of the turn that sends it.
enum LocalWarmUpResult: Sendable {
  /// The server has read it, now or before.
  case ready
  /// Another request has the server, so nothing was read.
  case busy
  /// Stopped, too long, or its server went to another request: that says nothing about the model.
  case stopped
  /// The model couldn't load or read it.
  case failed
}

/// What the server's prompt cache starts with.
enum LocalPromptPrefix: Equatable {
  /// A tool turn's system message and tools.
  case tools(system: AgentInferenceMessage?, [CodexValue])
  /// A plain turn's messages, by what the model reads of them.
  case plain([[String]], thinking: Bool)
}

/// One running llama-server with one model, and what is known of it. All of it goes with the server.
final class LocalModelRuntimeSession: @unchecked Sendable {
  let model: LocalModel
  let process = HelperProcess()
  let transport: URLSessionCloudTransport
  let key = UUID().uuidString
  let alias = "local-" + UUID().uuidString
  let base: URL
  // What follows is changed only by the engine's actor.
  /// What requests may fill.
  var contextWindow: Int
  /// An older server may lack the endpoints that count tokens.
  var tokenizerUnavailable = false
  /// What the prompt cache starts with, once a tool turn or a warm-up read it; nil after anything
  /// that replaced it.
  var cachedPrefix: LocalPromptPrefix?
  var client: LocalMultimodalClient {
    LocalMultimodalClient(endpoint: base.appendingPathComponent("v1/chat/completions"), transport: transport, apiKey: key)
  }
  private var terminationObserver: NSObjectProtocol?
  init(model: LocalModel, port: UInt16, silenceLimit: TimeInterval) {
    self.model = model
    contextWindow = model.contextWindow
    transport = URLSessionCloudTransport(session: LocalOnlyNetworking.makeSession(silenceLimit: silenceLimit), ownsSession: true)
    base = URL(string: "http://127.0.0.1:\(port)")!
    terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
      object: nil, queue: nil) { [process, transport] _ in
        // Async actor cleanup is too late once AppKit is terminating. Kill only
        // this owned child so a large model cannot outlive the app.
        transport.close()
        process.signal(SIGKILL)
      }
  }
  func close() {
    transport.close()
    // It keeps nothing to finish, and asked politely, llama.cpp often crashes on its way out: a crash report each time.
    process.signal(SIGKILL)
  }
  deinit {
    if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    close()
  }
}
