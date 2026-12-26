import Darwin
import Foundation
import Synchronization

/// A program from outside macOS that Enigma runs: Codex, Claude Code, the local models' server, their
/// installers' tools and the person's shell. macOS lends whatever an app starts with `Process` the privacy
/// permissions the person gave that app, such as Full Disk Access. A helper needs none of them, so this
/// starts it as a program that answers for itself. Used like `Process`, for the parts Enigma needs.
///
/// macOS's own tools that need Enigma's permissions, such as `osascript` for Messages, use `Process`.
final class HelperProcess: @unchecked Sendable {
  // Set before `run()`, and not changed after it.
  var executableURL: URL?
  var arguments: [String] = []
  /// Enigma's own when nil.
  var environment: [String: String]?
  var currentDirectoryURL: URL?
  /// `/dev/null` when nil.
  var standardInput: FileHandle?
  var standardOutput: FileHandle?
  var standardError: FileHandle?
  /// Called once, on a background queue, after the program ends.
  var terminationHandler: (@Sendable (HelperProcess) -> Void)?

  private enum State {
    case idle
    case running(pid_t)
    /// How it ended, as `waitpid` gives it.
    case ended(pid_t, Int32)
  }
  private let state = Mutex(State.idle)

  var processIdentifier: pid_t {
    state.withLock {
      switch $0 {
      case .idle: 0
      case .running(let pid), .ended(let pid, _): pid
      }
    }
  }
  var isRunning: Bool { state.withLock { if case .running = $0 { true } else { false } } }
  private var ending: Int32? { state.withLock { if case .ended(_, let ending) = $0 { ending } else { nil } } }
  /// The exit status, or the signal that ended it; nil until it has ended.
  var terminationStatus: Int32? { ending.map { $0 & 0x7F == 0 ? ($0 >> 8) & 0xFF : $0 & 0x7F } }
  var terminationReason: Process.TerminationReason? { ending.map { $0 & 0x7F == 0 ? .exit : .uncaughtSignal } }

  func run() throws {
    guard let executableURL else { throw CocoaError(.fileNoSuchFile) }
    let pid = try spawn(executableURL.path(percentEncoded: false))
    state.withLock { $0 = .running(pid) }
    // Keeps this object until the program has ended, so its exit is always collected. A program that
    // ended already is reported too.
    let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
    exit.setEventHandler {
      exit.cancel()
      self.collectExit()
      self.terminationHandler?(self)
      self.terminationHandler = nil
    }
    exit.activate()
  }

  private func collectExit() {
    // Under the lock, so `signal` never reaches another program that got the same number.
    state.withLock { state in
      guard case .running(let pid) = state else { return }
      var ending: Int32 = 0
      var result = waitpid(pid, &ending, 0)
      while result == -1, errno == EINTR { result = waitpid(pid, &ending, 0) }
      state = .ended(pid, ending)
    }
  }

  func terminate() { signal(SIGTERM) }

  /// Sends a signal while the program runs; with `group`, to everything it started too.
  func signal(_ signal: Int32, group: Bool = false) {
    state.withLock { state in
      guard case .running(let pid) = state else { return }
      if !group || Darwin.kill(-pid, signal) != 0 { Darwin.kill(pid, signal) }
    }
  }

  // MARK: Starting

  /// The private call that makes a program answer for itself, as browsers and debuggers use it. Without
  /// it, on some later macOS, helpers would start as `Process` starts them.
  private static let disclaim: (@convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32)? = {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else {
      EnigmaLog.event("Helpers start with Enigma's permissions: macOS has no call to start them without")
      return nil
    }
    return unsafeBitCast(symbol, to: (@convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32).self)
  }()

  private func spawn(_ path: String) throws -> pid_t {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    // A group of its own, ordinary signals whatever this thread blocks, and no open file but the three.
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
      | POSIX_SPAWN_CLOEXEC_DEFAULT))
    var signals = sigset_t()
    sigemptyset(&signals)
    posix_spawnattr_setsigmask(&attributes, &signals)
    sigfillset(&signals)
    posix_spawnattr_setsigdefault(&attributes, &signals)
    if let disclaim = Self.disclaim, disclaim(&attributes, 1) != 0 {
      EnigmaLog.event("A helper started with Enigma's permissions: macOS refused to start it without")
    }

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    for (target, handle) in zip(Int32(0)..., [standardInput, standardOutput, standardError]) {
      if let handle { posix_spawn_file_actions_adddup2(&actions, handle.fileDescriptor, target) }
      else { posix_spawn_file_actions_addopen(&actions, target, "/dev/null", target == 0 ? O_RDONLY : O_WRONLY, 0) }
    }
    if let currentDirectoryURL { posix_spawn_file_actions_addchdir(&actions, currentDirectoryURL.path(percentEncoded: false)) }

    let environment = environment ?? ProcessInfo.processInfo.environment
    var argv = ([path] + arguments).map { strdup($0) } + [nil]
    var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { (argv + envp).forEach { free($0) } }
    var pid: pid_t = 0
    let error = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
    withExtendedLifetime((standardInput, standardOutput, standardError)) {}
    switch error {
    case 0: return pid
    case ENOENT: throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
    case EACCES: throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: path])
    default: throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EINVAL)
    }
  }
}

extension HelperProcess {
  /// Ends a child that may ignore a polite request: SIGTERM, then SIGKILL if it's still running.
  func terminateThenKill(after delay: Duration = .seconds(2)) {
    guard isRunning else { return }
    terminate()
    Task.detached {
      try? await Task.sleep(for: delay)
      self.signal(SIGKILL)
    }
  }

  /// Runs a setup tool to its end and returns its exit status and what it printed, errors included.
  /// A tool still running at `limit`, or when the install is cancelled, is stopped and, after `grace`,
  /// killed. `output` holds the file it prints to; `failure` turns an ending into the installer's error.
  static func runTool(_ executable: URL, _ arguments: [String], output directory: URL, currentDirectory: URL? = nil,
                      environment: [String: String], limit: Duration, grace: Duration,
                      failure: (_ status: Int32, _ timedOut: Bool) -> (any Error)?)
    async throws -> (status: Int32, output: String) {
    let output = directory.appending(path: "runtime-output-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let file = try FileHandle(forWritingTo: output)
    defer { try? file.close(); try? FileManager.default.removeItem(at: output) }
    let process = HelperProcess()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = currentDirectory
    process.standardOutput = file
    process.standardError = file
    let timedOut = Mutex(false)
    let timeout = Task {
      try await Task.sleep(for: limit)
      if process.isRunning { timedOut.withLock { $0 = true }; process.terminateThenKill(after: grace) }
    }
    defer { timeout.cancel() }
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        process.terminationHandler = { _ in continuation.resume() }
        do {
          try process.run()
          if Task.isCancelled { process.terminateThenKill(after: grace) }
        } catch { continuation.resume(throwing: error) }
      }
      try Task.checkCancellation()
    } onCancel: { process.terminateThenKill(after: grace) }
    // Known by now: the wait above ends with the program.
    let status = process.terminationStatus ?? -1
    if let error = failure(status, timedOut.withLock { $0 }) { throw error }
    return (status, String(decoding: try Data(contentsOf: output), as: UTF8.self))
  }
}
