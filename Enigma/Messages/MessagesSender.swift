import Foundation

struct ProcessOutput: Sendable, Equatable {
  let status: Int32
  let output: String
  let error: String
}

/// Sends through Messages.app with AppleScript. The script is a constant argument; the recipient
/// and text reach it only as data on standard input, so message content can never change what the
/// script does.
struct MessagesSender: Sendable {
  enum Target: Sendable, Equatable {
    /// An existing conversation, by `chat.guid`. Keeps its service (iMessage, SMS, or RCS).
    case chat(String)
    /// A handle with no conversation yet, sent over iMessage.
    case iMessage(String)

    fileprivate var kind: String { if case .chat = self { "chat" } else { "imessage" } }
    fileprivate var value: String { switch self { case .chat(let value), .iMessage(let value): value } }
  }

  typealias Runner = @Sendable (_ executable: URL, _ arguments: [String], _ input: String) async throws -> ProcessOutput

  /// The recipient and the text arrive on standard input: every account on this Mac can read a
  /// process's arguments. The sizes are arguments, so a cut-off text is never sent. Neither ever
  /// becomes part of the script.
  static let script = """
    use framework "Foundation"
    use scripting additions
    on run argv
      if (count of argv) is not 3 then error "Enigma expected exactly three arguments." number 1
      set targetKind to item 1 of argv
      set targetSize to (item 2 of argv) as integer
      set textSize to (item 3 of argv) as integer
      set input to current application's NSFileHandle's fileHandleWithStandardInput()'s readDataToEndOfFile()
      if ((input's |length|()) as integer) is not targetSize + textSize then error "The message arrived incomplete." number 3
      set targetValue to my decoded(input's subdataWithRange:{0, targetSize})
      set messageText to my decoded(input's subdataWithRange:{targetSize, textSize})
      tell application "Messages"
        if targetKind is "chat" then
          send messageText to chat id targetValue
        else if targetKind is "imessage" then
          send messageText to participant targetValue of (1st account whose service type = iMessage)
        else
          error "Unknown target kind." number 2
        end if
      end tell
      return "sent"
    end run

    on decoded(bytes)
      return (current application's NSString's alloc()'s initWithData:bytes encoding:4) as text
    end decoded
    """

  static let osascript = URL(fileURLWithPath: "/usr/bin/osascript")

  /// A test that gives no runner of its own never sends anything.
  var run: Runner = TestHost.isActive ? MessagesSender.refuse : MessagesSender.runProcess

  private static let refuse: Runner = { _, _, _ in throw MessagesError.sendFailed("Tests never send.") }

  static func arguments(for target: Target, text: String) -> [String] {
    ["-e", script, target.kind, "\(target.value.utf8.count)", "\(text.utf8.count)"]
  }

  func send(_ text: String, to target: Target) async throws {
    let result = try await run(Self.osascript, Self.arguments(for: target, text: text), target.value + text)
    guard result.status == 0 else {
      // Stopped midway: Messages may already have the text.
      if Task.isCancelled { throw MessagesError.sendUncertain }
      let error = Self.error(from: result.error)
      if error == .chatNotFound, case .iMessage(let handle) = target { throw MessagesError.unreachable(handle) }
      throw error
    }
  }

  static func error(from output: String) -> MessagesError {
    let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
    // -1743: the user denied (or never answered) the Automation prompt for Messages.
    if detail.contains("-1743") || detail.localizedCaseInsensitiveContains("not authorized to send apple events") {
      return .automationDenied
    }
    if detail.contains("-1728") { return .chatNotFound }
    // -1712: Messages didn't answer in time. -609: it quit midway. Neither says whether it sent.
    if detail.contains("-1712") || detail.contains("-609") || detail.localizedCaseInsensitiveContains("timed out") { return .sendUncertain }
    let message = detail.replacingOccurrences(of: #"^.*execution error: "#, with: "", options: .regularExpression)
    return .sendFailed(message.isEmpty ? "osascript failed without a message." : String(message.prefix(300)))
  }

  static let runProcess: Runner = { executable, arguments, input in
    let process = Process()
    let output = Pipe(), error = Pipe(), stdin = Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.standardInput = stdin
    process.standardOutput = output
    process.standardError = error
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        // Not `waitUntilExit()`: called away from the thread that started the process, it can miss the exit and wait forever.
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do {
          try process.run()
          // Read while it runs: a pipe holds little, and a process waiting to write more never ends.
          DispatchQueue.global().async {
            let errors = DispatchQueue(label: "Enigma.osascript.errors")
            nonisolated(unsafe) var err = Data()
            errors.async { err = error.fileHandleForReading.readDataToEndOfFile() }
            let out = output.fileHandleForReading.readDataToEndOfFile()
            errors.sync {}
            ended.wait()
            continuation.resume(returning: ProcessOutput(status: process.terminationStatus, output: String(decoding: out, as: UTF8.self),
                                                         error: String(decoding: err, as: UTF8.self)))
          }
          // Cancelled while it started, when there was nothing running to stop yet.
          if Task.isCancelled, process.isRunning { process.terminate() }
          // If osascript exits early, the write fails with EPIPE instead of signalling Enigma.
          _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
          try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
          try? stdin.fileHandleForWriting.close()
        } catch {
          process.terminationHandler = nil
          continuation.resume(throwing: MessagesError.sendFailed(error.localizedDescription))
        }
      }
    } onCancel: {
      if process.isRunning { process.terminate() }
    }
  }
}
