import Darwin
import Synchronization
import XCTest
@testable import Enigma

/// Programs from outside macOS don't get the Mac permissions given to Enigma.
final class HelperProcessTests: XCTestCase {
  /// The process macOS asks about privacy permissions for `pid`: the app that started it, or itself.
  private func responsible(for pid: pid_t) throws -> pid_t {
    let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"))
    return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)(pid)
  }

  private func shell(_ script: String, _ arguments: [String] = []) -> HelperProcess {
    let process = HelperProcess()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "sh"] + arguments
    return process
  }

  private func ends(_ process: HelperProcess, within limit: Duration = .seconds(10)) async throws {
    let deadline = ContinuousClock.now.advanced(by: limit)
    while process.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertFalse(process.isRunning)
  }

  private func waitForPID(at url: URL) async throws -> pid_t {
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while ContinuousClock.now < deadline {
      if let text = try? String(contentsOf: url, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw CancellationError()
  }

  func testAHelperAnswersForItselfToMacOS() async throws {
    let helper = shell("exec /bin/sleep 20")
    try helper.run()
    let own = Process()
    own.executableURL = URL(fileURLWithPath: "/bin/sleep")
    own.arguments = ["20"]
    try own.run()
    defer { own.terminate() }
    XCTAssertEqual(try responsible(for: helper.processIdentifier), helper.processIdentifier)
    XCTAssertEqual(try responsible(for: own.processIdentifier), try responsible(for: getpid()), "What `Process` does instead")
    helper.terminate()
    try await ends(helper)
    XCTAssertEqual(helper.terminationReason, .uncaughtSignal)
    XCTAssertEqual(helper.terminationStatus, SIGTERM)
  }

  /// Every way Enigma starts Codex, Claude Code, the person's shell and a downloaded tool.
  func testEveryHelperIsStartedThatWay() async throws {
    let root = try scratchFolder()
    let script = root.appending(path: "helper")
    try Data("#!/bin/sh\necho $$ > \"$0.pid.new\"; mv \"$0.pid.new\" \"$0.pid\"; exec /bin/sleep 20\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let mine = try responsible(for: getpid())
    var borrows: [String: Bool] = [:]
    func check(_ name: String, _ start: @escaping @Sendable () async throws -> Void) async throws {
      let run = Task { try await start() }
      let pid = try await waitForPID(at: root.appending(path: "helper.pid"))
      borrows[name] = try responsible(for: pid) == mine
      kill(pid, SIGKILL)
      _ = try? await run.value
      try FileManager.default.removeItem(at: root.appending(path: "helper.pid"))
    }
    try await check("Codex") {
      let server = CodexAppServer(configuration: CodexRuntimeConfiguration(directory: root.appending(path: "Codex")), executable: { script })
      _ = try await server.request("model/list", params: .object([:]))
    }
    try await check("Codex's File Mode check") {
      let server = CodexAppServer(configuration: CodexRuntimeConfiguration(directory: root.appending(path: "Codex")), executable: { script })
      try await server.prepareFileMode()
    }
    try await check("Claude Code") {
      let process = try ClaudeCodeProcess(executableURL: script, arguments: [], environment: [:], currentDirectory: root, input: nil)
      try await process.waitForExit()
    }
    try await check("The login shell") { _ = await LoginShellToolLookup.run(script, [], .seconds(10)) }
    try await check("An installer's tool") {
      _ = try await HelperProcess.runTool(script, [], output: root, environment: [:], limit: .seconds(10), grace: .seconds(1)) { _, _ in nil }
    }
    XCTAssertEqual(borrows, ["Codex": false, "Codex's File Mode check": false, "Claude Code": false, "The login shell": false,
                             "An installer's tool": false])
  }

  /// `Process` lends a program Enigma's permissions. Only macOS's own tools may have them: osascript to
  /// control Messages, screencapture, tccutil, and the shell line that opens Enigma again.
  func testOnlyMacOSsOwnToolsAreStartedWithEnigmasPermissions() throws {
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Enigma")
    guard FileManager.default.fileExists(atPath: sources.path) else { throw XCTSkip("The sources aren't here") }
    var found: Set<String> = []
    for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)) where file.pathExtension == "swift" {
      if try String(contentsOf: file, encoding: .utf8).contains(/\bProcess\(\)/) { found.insert(file.lastPathComponent) }
    }
    XCTAssertEqual(found, ["MessagesSender.swift", "ScreenCaptureService.swift", "MacPermissionRows.swift", "GuidedTour.swift",
                           "MoveToApplicationsPrompt.swift"])
  }

  func testAHelperGetsWhatItWasGiven() async throws {
    let folder = try scratchFolder()
    try Data().write(to: folder.appending(path: "a file here"))
    let input = Pipe(), output = Pipe(), errors = Pipe()
    let process = shell("cat; ls; printf '%s|' \"$@\" \"$ONE\" \"${HOME-none}\"; echo problem >&2; exit 7", ["a b", "", "é"])
    process.environment = ["ONE": "1=2"]
    process.currentDirectoryURL = folder
    process.standardInput = input.fileHandleForReading
    process.standardOutput = output.fileHandleForWriting
    process.standardError = errors.fileHandleForWriting
    let ended = Mutex(0)
    let exit = expectation(description: "It ended")
    process.terminationHandler = { _ in ended.withLock { $0 += 1 }; exit.fulfill() }
    try process.run()
    for handle in [input.fileHandleForReading, output.fileHandleForWriting, errors.fileHandleForWriting] { try handle.close() }
    try input.fileHandleForWriting.write(contentsOf: Data("typed\n".utf8))
    try input.fileHandleForWriting.close()
    let printed = String(decoding: try XCTUnwrap(output.fileHandleForReading.readToEnd()), as: UTF8.self)
    XCTAssertEqual(printed, "typed\na file here\na b||é|1=2|none|")
    XCTAssertEqual(try errors.fileHandleForReading.readToEnd(), Data("problem\n".utf8))
    await fulfillment(of: [exit], timeout: 10)
    XCTAssertEqual([process.terminationStatus, Int32(ended.withLock { $0 })], [7, 1])
    XCTAssertEqual(process.terminationReason, .exit)
    XCTAssertFalse(process.isRunning)
  }

  /// Nothing else Enigma has open reaches a helper, and it starts with ordinary signals.
  func testAHelperInheritsNothingElse() async throws {
    let folder = try scratchFolder()
    let secret = open(folder.path, O_RDONLY)
    XCTAssertEqual(fcntl(secret, F_SETFD, 0), 0, "Open across an ordinary start")
    defer { close(secret) }
    let output = Pipe()
    let process = shell("[ -e /dev/fd/\(secret) ] && echo open || echo closed; ps -o pgid= -p $$ | tr -d ' '; kill -PIPE $$; echo survived")
    process.standardOutput = output.fileHandleForWriting
    // Dispatch's threads block signals, and a child starts with its thread's mask.
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
      DispatchQueue.global().async { done.resume(with: Result { try process.run() }) }
    }
    let pid = process.processIdentifier
    try output.fileHandleForWriting.close()
    let printed = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
    XCTAssertEqual(printed, "closed\n\(pid)\n", "It leads its own group, so what it starts can be ended with it")
    try await ends(process)
    XCTAssertEqual(process.terminationStatus, SIGPIPE)
  }

  func testAProgramThatCannotStartSaysWhy() throws {
    let folder = try scratchFolder()
    let process = HelperProcess()
    process.executableURL = folder.appending(path: "missing")
    XCTAssertThrowsError(try process.run()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileNoSuchFile) }
    XCTAssertFalse(process.isRunning)
    let plain = folder.appending(path: "plain")
    try Data("text".utf8).write(to: plain)
    process.executableURL = plain
    XCTAssertThrowsError(try process.run()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission) }
    process.terminate()
  }

  /// A helper that ends at once is still noticed, every time.
  func testQuickHelpersAreAllNoticed() async throws {
    try await withThrowingTaskGroup(of: Int32.self) { group in
      for index in 0..<60 {
        group.addTask {
          let process = HelperProcess()
          process.executableURL = URL(fileURLWithPath: "/bin/sh")
          process.arguments = ["-c", "exit \(index)"]
          return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus ?? -1) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
          }
        }
      }
      let statuses = try await group.reduce(into: Set<Int32>()) { $0.insert($1) }
      XCTAssertEqual(statuses, Set(0..<60))
    }
  }
}
