import Foundation

enum CodexValue: Codable, Equatable, Sendable {
  case object([String: CodexValue])
  case array([CodexValue])
  case string(String)
  case number(Double)
  case bool(Bool)
  case null

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() { self = .null }
    else if let value = try? container.decode(Bool.self) { self = .bool(value) }
    else if let value = try? container.decode(String.self) { self = .string(value) }
    else if let value = try? container.decode(Double.self) { self = .number(value) }
    else if let value = try? container.decode([CodexValue].self) { self = .array(value) }
    else { self = .object(try container.decode([String: CodexValue].self)) }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .object(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .bool(let value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }

  subscript(_ key: String) -> CodexValue {
    guard case .object(let value) = self else { return .null }
    return value[key] ?? .null
  }

  var string: String? { if case .string(let value) = self { value } else { nil } }
  var array: [CodexValue]? { if case .array(let value) = self { value } else { nil } }
  var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
  var integer: Int? {
    guard case .number(let value) = self else { return nil }
    return Int(exactly: value)
  }
}

extension JSONEncoder {
  /// The formatting decides the bytes a model reads, its prompt cache and token counts, so each caller names its own.
  convenience init(_ formatting: OutputFormatting) {
    self.init()
    outputFormatting = formatting
  }
}

struct CodexNotification: Sendable {
  let method: String
  let params: CodexValue
}

struct CodexNotificationSubscription: Sendable {
  let stream: AsyncThrowingStream<CodexNotification, Error>
  let cancel: @Sendable () async -> Void
}

enum CodexError: LocalizedError, Equatable {
  case notInstalled
  case notSignedIn
  case invalidResponse
  case fileModePreparationFailed(Int32)
  case disconnected
  /// The person signed out while this ran.
  case signedOut
  case timedOut
  case browserUnavailable
  case server(String)
  /// The request itself, or its model, wasn't accepted.
  case refused(String)

  var errorDescription: String? {
    switch self {
    case .notInstalled:
      "Codex could not be found on this Mac. Choose Sign in in Settings to download it from OpenAI."
    case .notSignedIn:
      "Sign in with ChatGPT in Settings to use your plan's Codex allowance."
    case .invalidResponse:
      "Enigma could not read the Codex response. Try again."
    case .fileModePreparationFailed(let status):
      "Enigma could not prepare Codex File Mode (startup check exited with code \(status)). Restart Enigma and try again."
    case .disconnected:
      "The Codex connection closed. Try again; if it persists, update the Codex CLI."
    case .signedOut:
      "You signed out of ChatGPT. Sign in again in Settings to use your plan."
    case .timedOut:
      "Codex did not respond in time. Check your connection and try again."
    case .browserUnavailable:
      "The sign-in page could not be opened in your browser."
    case .server(let message), .refused(let message): message
    }
  }
}

struct CodexRuntimeConfiguration: Sendable {
  static let live = CodexRuntimeConfiguration(
    directory: EnigmaStorage.applicationSupport
      .appending(path: "AI Spotlight/Codex", directoryHint: .isDirectory)
  )

  static let fileMode = CodexRuntimeConfiguration(directory: live.directory, allowsFileTools: true)

  let directory: URL
  var allowsFileTools = false

  /// The developer override, then Enigma's pinned runtime (or, until it is
  /// upgraded, an older built-in one), then a Codex installed on this Mac, so
  /// people with a working Codex need no download.
  static func executableURL() -> URL? {
    // An isolated test host never finds, so never starts, the developer's own Codex.
    TestHost.isIsolated ? nil : search().executableURL()
  }

  static func search(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    home: String = FileManager.default.homeDirectoryForCurrentUser.path,
    runtimeDirectory: URL = CodexRuntime.directory,
    loginShellPath: String? = LoginShellToolLookup.shared.cachedPath(for: "codex")
  ) -> CommandLineToolSearch {
    CommandLineToolSearch(
      name: "codex",
      preferred: [environment["AI_SPOTLIGHT_CODEX_PATH"],
                  CodexRuntime.isPinnedDamaged(in: runtimeDirectory) ? nil
                    : runtimeDirectory.appending(path: CodexRuntime.folderName + "/bin/codex").path].compactMap { $0 }
        + CodexRuntime.fallbackExecutables(in: runtimeDirectory).map(\.path),
      usualFolders: ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin"],
      home: home, environment: environment, loginShellPath: loginShellPath)
  }

  // A separate home keeps app logins, plugins, hooks, and preferences isolated from the user's CLI.
  var environment: [String: String] {
    [
      "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      "TMPDIR": FileManager.default.temporaryDirectory.path,
      "LANG": "en_US.UTF-8",
      "CODEX_HOME": directory.path,
    ]
  }

  /// The isolated environment with `executable`'s own folder first on `PATH`,
  /// and for an OpenAI package its `codex-path` folder (which holds `rg`).
  func environment(for executable: URL) -> [String: String] {
    let packagePath = executable.deletingLastPathComponent().deletingLastPathComponent().appending(path: "codex-path")
    var isDirectory: ObjCBool = false
    let extra = executable.deletingLastPathComponent().lastPathComponent == "bin"
      && FileManager.default.fileExists(atPath: packagePath.path, isDirectory: &isDirectory) && isDirectory.boolValue
      ? [packagePath.path] : []
    var environment = environment
    environment["PATH"] = CommandLineToolSearch.path(for: executable, extra: extra)
    return environment
  }

  var arguments: [String] {
    let overrides = [
      "forced_login_method=\"chatgpt\"", "cli_auth_credentials_store=\"keyring\"",
      "model_provider=\"openai\"", "history.persistence=\"none\"", "web_search=\"disabled\"",
      "features.shell_tool=false", "features.unified_exec=false", "features.shell_snapshot=false",
      "features.apps=false", "features.plugins=false", "features.remote_plugin=false",
      "features.hooks=false", "features.multi_agent=false", "features.browser_use=false",
      "features.computer_use=false", "features.image_generation=false", "features.view_image=false",
      "features.skill_search=false", "project_doc_max_bytes=0",
      "features.skip_host_skill_discovery=true", "features.workspace_dependencies=false",
      "features.code_mode=false", "features.code_mode_host=\(allowsFileTools)", "features.artifact=false",
      "features.memories=false", "features.tool_suggest=false", "features.goals=false",
      "analytics.enabled=false",
    ]
    return ["app-server", "--listen", "stdio://"] + overrides.flatMap { ["-c", $0] }
  }
}

protocol CodexRPCTransport: Sendable {
  func request(_ method: String, params: CodexValue) async throws -> CodexValue
  func notifications() async throws -> CodexNotificationSubscription
  func prepareFileMode() async throws
  func setFileHandler(threadID: String, handler: CodexServerRequestHandler?) async throws
}

extension CodexRPCTransport {
  func prepareFileMode() async throws { throw FileModeError.operation("This Codex connection does not support File Mode.") }
  func setFileHandler(threadID: String, handler: CodexServerRequestHandler?) async throws {
    if handler != nil { throw FileModeError.inactive }
  }
}

actor CodexAppServer: CodexRPCTransport {
  static let shared = CodexAppServer()
  static let fileMode = CodexAppServer(configuration: .fileMode)

  private let configuration: CodexRuntimeConfiguration
  private let executable: @Sendable () -> URL?
  private let requestTimeout: Duration
  private let sleep: @Sendable (Duration) async throws -> Void

  /// One started Codex. What it sends is dropped once another has taken its place.
  private final class Running {
    let id: UUID
    let process: HelperProcess
    let program: CodexProgram
    let input: CodexPipeWriter
    let reader: Task<Void, Never>
    /// The start of a line whose rest hasn't arrived.
    var buffer = Data()
    /// What it calls itself, with its version.
    var userAgent: String?

    init(id: UUID, process: HelperProcess, program: CodexProgram, input: CodexPipeWriter, reader: Task<Void, Never>) {
      self.id = id
      self.process = process
      self.program = program
      self.input = input
      self.reader = reader
    }
  }

  private enum Connection {
    case off
    /// Codex runs and hasn't answered `initialize`. The task ends when it has.
    case starting(Running, Task<Void, Error>)
    case ready(Running)
  }
  private var connection = Connection.off
  private var running: Running? {
    switch connection {
    case .off: nil
    case .starting(let running, _), .ready(let running): running
    }
  }
  private var nextID = 0
  private var fileHandlers: [String: CodexServerRequestHandler] = [:]
  /// Every call of the running turns, kept so a replay can't run one again.
  private var fileCalls: [String: Task<CodexValue, Never>] = [:]
  private var unfinishedFileCalls: Set<String> = []
  /// The Codex whose schema File Mode last checked; another one is checked again.
  private var fileModeVerifiedProgram: CodexProgram?
  private var restartsWhenIdle = false
  private var pending: [Int: CheckedContinuation<CodexValue, Error>] = [:]
  private var timeouts: [Int: Task<Void, Never>] = [:]
  private var observers: [UUID: AsyncThrowingStream<CodexNotification, Error>.Continuation] = [:]

  init(
    configuration: CodexRuntimeConfiguration = .live,
    executable: @escaping @Sendable () -> URL? = { CodexRuntimeConfiguration.executableURL() },
    requestTimeout: Duration = .seconds(60),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.configuration = configuration
    self.executable = executable
    self.requestTimeout = requestTimeout
    self.sleep = sleep
  }

  func request(_ method: String, params: CodexValue) async throws -> CodexValue {
    restartIfRequestedAndIdle()
    try await start()
    return try await sendRequest(method, params: method == "thread/start" ? withoutSubAgents(params) : params)
  }

  /// Current models ask for sub-agents in their own settings, whatever `features.multi_agent` says. An older
  /// Codex refuses the setting that turns them off, so only a thread of one that knows it asks for that.
  private func withoutSubAgents(_ params: CodexValue) -> CodexValue {
    guard Self.knowsAgentsSetting(userAgent: running?.userAgent), case .object(var fields) = params else { return params }
    var config: [String: CodexValue] = if case .object(let config)? = fields["config"] { config } else { [:] }
    config["agents.enabled"] = .bool(false)
    fields["config"] = .object(config)
    return .object(fields)
  }

  /// `agents.enabled` came with 0.145. The server names its version after its client: `enigma/0.164.0 (…)`.
  private static func knowsAgentsSetting(userAgent: String?) -> Bool {
    guard let version = userAgent?.split(separator: "/", maxSplits: 1).dropFirst().first?.prefix(while: { $0.isNumber || $0 == "." })
    else { return false }
    let numbers = version.split(separator: ".").compactMap { Int($0) }
    return numbers.count >= 2 && !numbers.lexicographicallyPrecedes([0, 145])
  }

  func notifications() async throws -> CodexNotificationSubscription {
    restartIfRequestedAndIdle()
    try await start()
    let id = UUID()
    let stream = AsyncThrowingStream<CodexNotification, Error> { continuation in
      observers[id] = continuation
      continuation.onTermination = { [weak self] _ in
        Task { await self?.removeObserver(id) }
      }
    }
    return CodexNotificationSubscription(stream: stream, cancel: { [weak self] in
      await self?.removeObserver(id)
    })
  }

  func prepareFileMode() async throws {
    guard let executableURL = executable() else { throw CodexError.notInstalled }
    let program = CodexProgram(at: executableURL)
    if fileModeVerifiedProgram == program { return }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("enigma-schema-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let process = HelperProcess()
    process.executableURL = executableURL
    process.arguments = ["app-server", "generate-json-schema", "--out", directory.path, "--experimental"]
    // Match the app-server isolation. Xcode's injected libraries and the user's CLI
    // environment must not leak into this short-lived compatibility check.
    try FileManager.default.createDirectory(at: configuration.directory, withIntermediateDirectories: true)
    process.environment = configuration.environment(for: executableURL)
    process.currentDirectoryURL = directory
    try process.run()
    let deadline = ContinuousClock.now.advanced(by: .seconds(20))
    do {
      while process.isRunning {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw CodexError.timedOut }
        try await Task.sleep(for: .milliseconds(50))
      }
      guard process.terminationStatus == 0 else { throw CodexError.fileModePreparationFailed(process.terminationStatus ?? -1) }
      try CodexFileModeSupport.validateSchema(at: directory)
      fileModeVerifiedProgram = program
    } catch {
      process.terminateThenKill()
      throw error
    }
  }

  func setFileHandler(threadID: String, handler: CodexServerRequestHandler?) {
    fileHandlers[threadID] = handler
    if handler == nil {
      for key in fileCalls.keys.filter({ $0.hasPrefix(threadID + ":") }) {
        fileCalls.removeValue(forKey: key)?.cancel()
        unfinishedFileCalls.remove(key)
      }
    }
  }

  private func receiveServerRequest(_ message: CodexValue, method: String) {
    let params = message["params"]
    let threadID = params["threadId"].string ?? ""
    guard let handler = fileHandlers[threadID] else {
      try? write(.object(["id": message["id"], "error": .object([
        "code": .number(-32601), "message": .string("Unsupported by Enigma")])]))
      return
    }
    let id = running?.id
    // Deduplicate native tool call IDs so a replay cannot apply an edit twice.
    let key = threadID + ":" + (params["callId"].string ?? UUID().uuidString)
    let task: Task<CodexValue, Never>
    if let existing = fileCalls[key] { task = existing }
    else {
      guard unfinishedFileCalls.count < 256 else { close(with: FileModeError.tooLarge); return }
      unfinishedFileCalls.insert(key)
      task = Task { await handler(method, params) }
      fileCalls[key] = task
    }
    Task {
      let result = await task.value
      if id == running?.id { unfinishedFileCalls.remove(key) }
      // A call whose handler was removed (Stop, or a held-back provider-search result) isn't
      // answered: its turn is being interrupted.
      guard id == running?.id, fileHandlers[threadID] != nil else { return }
      try? write(.object(["id": message["id"], "result": result]))
    }
  }

  /// Ends the connection, and whatever runs on it with `error`.
  func disconnect(with error: CodexError = .disconnected) {
    close(with: error)
  }

  /// After a new Codex is installed: the running process keeps its binary, so the next
  /// request starts a new one, but only once nothing is in flight (no startup, request,
  /// reply streaming or sign-in waiting), so the switch never cuts off a response. The
  /// sign-in is a Keychain item tied to the code identity of the binary that created it;
  /// Enigma installs over a system Codex only when both are signed by OpenAI's Developer
  /// ID, so the new process reads it without asking.
  func restartWhenIdle() {
    restartsWhenIdle = true
    restartIfRequestedAndIdle()
  }

  /// Restarts when asked to, or when the lookup now finds a different Codex than the one
  /// running (any install path: the launch upgrade, the daily check, another build, or the
  /// person's own Codex upgraded where it was), but
  /// only while idle.
  private func restartIfRequestedAndIdle() {
    // Nothing is pending yet before the startup task sends `initialize`, and after its reply.
    if case .starting = connection { return }
    guard pending.isEmpty, observers.isEmpty, fileHandlers.isEmpty else { return }
    guard restartsWhenIdle || isRunningOutdatedExecutable else { return }
    restartsWhenIdle = false
    fileModeVerifiedProgram = nil
    if running != nil { close(with: CodexError.disconnected) }
  }

  private var isRunningOutdatedExecutable: Bool {
    guard let running else { return false }
    return executable().map(CodexProgram.init) != running.program
  }

  /// Whether the next request reaches the Codex the lookup finds now: true unless a
  /// process started from another binary must stay because something is in flight.
  func usesCurrentExecutable() -> Bool {
    restartIfRequestedAndIdle()
    return running == nil || (!restartsWhenIdle && !isRunningOutdatedExecutable)
  }

  private func start() async throws {
    // A Codex that has ended is replaced, even while something it started still holds its output open.
    if case .ready(let running) = connection, !running.process.isRunning { close(with: CodexError.disconnected) }
    switch connection {
    case .ready: return
    case .starting(_, let task): return try await task.value
    case .off: break
    }
    let running = try launch()
    let id = running.id
    let task = Task { try await initialize(id) }
    connection = .starting(running, task)
    do {
      try await task.value
    } catch {
      if id == self.running?.id { close(with: error) }
      throw error
    }
    if id == self.running?.id { connection = .ready(running) }
  }

  private func initialize(_ id: UUID) async throws {
    let server = try await sendRequest("initialize", params: .object([
      "clientInfo": .object([
        "name": .string("enigma"), "title": .string("Enigma"), "version": .string("1.0"),
      ]),
      "capabilities": .object(["experimentalApi": .bool(true)]),
    ]))
    guard let running, running.id == id else { throw CodexError.disconnected }
    running.userAgent = server["userAgent"].string
    try write(.object(["method": .string("initialized")]))
  }

  private func launch() throws -> Running {
    guard let executableURL = executable() else { throw CodexError.notInstalled }
    try FileManager.default.createDirectory(at: configuration.directory, withIntermediateDirectories: true)
    let workspace = configuration.directory.appending(path: "workspace", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    let process = HelperProcess()
    let inputPipe = Pipe()
    let outputPipe = Pipe()
    process.executableURL = executableURL
    process.arguments = configuration.arguments
    process.environment = configuration.environment(for: executableURL)
    process.currentDirectoryURL = workspace
    process.standardInput = inputPipe.fileHandleForReading
    process.standardOutput = outputPipe.fileHandleForWriting
    // Read before it starts: a Codex replaced meanwhile then counts as newer than this one.
    let program = CodexProgram(at: executableURL)
    try process.run()
    // The parent must not keep the child's pipe ends alive, or EOF is never delivered.
    try? inputPipe.fileHandleForReading.close()
    try? outputPipe.fileHandleForWriting.close()
    // A write after the server exits must fail with EPIPE rather than signal Enigma.
    _ = fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    let id = UUID()
    // Writes happen off the actor, so a Codex that stops reading can't block timeouts,
    // Stop or disconnect; a failed write closes this connection, failing its requests.
    let input = CodexPipeWriter(handle: inputPipe.fileHandleForWriting) { [weak self] in
      Task { await self?.lost(id) }
    }
    let chunks = AsyncStream<Data> { continuation in
      outputPipe.fileHandleForReading.readabilityHandler = { handle in
        let data = handle.availableData
        if data.isEmpty { continuation.finish() }
        else { continuation.yield(data) }
      }
      continuation.onTermination = { _ in
        outputPipe.fileHandleForReading.readabilityHandler = nil
      }
    }
    let reader = Task { [weak self] in
      for await data in chunks {
        await self?.receive(data, from: id)
      }
      await self?.lost(id)
    }
    return Running(id: id, process: process, program: program, input: input, reader: reader)
  }

  private func sendRequest(_ method: String, params: CodexValue) async throws -> CodexValue {
    try Task.checkCancellation()
    nextID += 1
    let id = nextID
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        pending[id] = continuation
        timeouts[id] = Task { [weak self, requestTimeout, sleep] in
          do {
            try await sleep(requestTimeout)
            await self?.finish(id, result: .failure(CodexError.timedOut))
          } catch {}
        }
        do {
          try write(.object(["id": .number(Double(id)), "method": .string(method), "params": params]))
        } catch {
          finish(id, result: .failure(error))
        }
      }
    } onCancel: {
      Task { await self.finish(id, result: .failure(CancellationError())) }
    }
  }

  /// Queues one message. Messages are written in order on the writer's queue; if a write
  /// fails (the server exited or closed its input), the connection closes and every
  /// pending request fails as `.disconnected`.
  private func write(_ value: CodexValue) throws {
    guard let running, running.process.isRunning else {
      close(with: CodexError.disconnected)
      throw CodexError.disconnected
    }
    var data = try JSONEncoder(.withoutEscapingSlashes).encode(value)
    data.append(0x0a)
    running.input.send(data)
  }

  /// A write failed, or the output ended.
  private func lost(_ id: UUID) {
    guard id == running?.id else { return }
    close(with: CodexError.disconnected)
  }

  private func receive(_ data: Data, from id: UUID) {
    guard let running, running.id == id else { return }
    running.buffer.append(data)
    guard running.buffer.count <= 8 * 1_024 * 1_024 else {
      close(with: CodexError.invalidResponse)
      return
    }
    // A message can close the connection, and what came after it goes too.
    while id == self.running?.id, let newline = running.buffer.firstIndex(of: 0x0a) {
      let line = Data(running.buffer[..<newline])
      running.buffer.removeSubrange(...newline)
      guard !line.isEmpty else { continue }
      guard let message = try? JSONDecoder().decode(CodexValue.self, from: line) else {
        close(with: CodexError.invalidResponse)
        return
      }
      if let method = message["method"].string {
        if message["id"] != .null {
          receiveServerRequest(message, method: method)
        } else {
          let notification = CodexNotification(method: method, params: message["params"])
          for observer in observers.values { observer.yield(notification) }
        }
      } else if let id = message["id"].integer {
        if message["error"] != .null {
          finish(id, result: .failure(CodexError.server(message["error"]["message"].string ?? "Codex request failed.")))
        } else {
          finish(id, result: .success(message["result"]))
        }
      }
    }
  }

  private func finish(_ id: Int, result: Result<CodexValue, Error>) {
    timeouts.removeValue(forKey: id)?.cancel()
    pending.removeValue(forKey: id)?.resume(with: result)
  }

  private func removeObserver(_ id: UUID) { observers.removeValue(forKey: id)?.finish() }

  private func close(with error: Error) {
    running?.reader.cancel()
    running?.input.close()
    running?.process.terminateThenKill()
    connection = .off
    for id in Array(pending.keys) { finish(id, result: .failure(error)) }
    for observer in observers.values { observer.finish(throwing: error) }
    observers.removeAll()
    fileHandlers.removeAll()
    for task in fileCalls.values { task.cancel() }
    fileCalls.removeAll()
    unfinishedFileCalls.removeAll()
  }
}

/// Writes to the app server's standard input on a serial queue, in order. After a failed
/// write or `close`, later messages are dropped; the handle is closed on the queue, after
/// any write in progress, so its descriptor is never reused under a pending write.
final class CodexPipeWriter: @unchecked Sendable {
  private let handle: FileHandle
  private let queue = DispatchQueue(label: "Enigma.CodexAppServer.input")
  private let onFailure: @Sendable () -> Void
  private var isClosed = false  // Only touched on `queue`.

  init(handle: FileHandle, onFailure: @escaping @Sendable () -> Void) {
    self.handle = handle
    self.onFailure = onFailure
  }

  func send(_ data: Data) {
    queue.async { [self] in
      guard !isClosed else { return }
      do {
        try handle.write(contentsOf: data)
      } catch {
        isClosed = true
        try? handle.close()
        onFailure()
      }
    }
  }

  func close() {
    queue.async { [self] in
      guard !isClosed else { return }
      isClosed = true
      try? handle.close()
    }
  }
}
