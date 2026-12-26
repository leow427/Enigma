/// Signing in with ChatGPT, from the press to the account, downloading Codex on the way when there is none.
enum ChatGPTSignIn: Equatable {
  case idle
  /// The shell may know a Codex the usual folders don't.
  case findingCodex
  case downloadingCodex(Double)
  /// The download is complete, and is checked and installed.
  case installingCodex
  case inBrowser
  /// What went wrong the last time, when signing in, checking or signing out.
  case failed(String)

  var isUnderWay: Bool {
    switch self {
    case .idle, .failed: false
    case .findingCodex, .downloadingCodex, .installingCodex, .inBrowser: true
    }
  }

  var isDownloading: Bool {
    switch self {
    case .downloadingCodex, .installingCodex: true
    default: false
    }
  }

  var error: String? { if case .failed(let message) = self { message } else { nil } }
}

/// Installing or signing in to Claude Code, which happens in Terminal while Enigma asks how it went.
enum ClaudeCodeSignIn: Equatable {
  case idle
  /// `problem` is what the last answer said while the wait goes on, such as an account without a plan.
  case waiting(installs: Bool, problem: String? = nil)
  /// What went wrong the last time, when signing in, checking or choosing a file.
  case failed(String)

  var isWaiting: Bool { if case .waiting = self { true } else { false } }
  var installs: Bool { if case .waiting(true, _) = self { true } else { false } }

  var error: String? {
    switch self {
    case .idle: nil
    case .waiting(_, let problem): problem
    case .failed(let message): message
    }
  }

  /// What a check found; nil when all is well. It doesn't end the wait.
  mutating func note(_ problem: String?) {
    if case .waiting(let installs, _) = self { self = .waiting(installs: installs, problem: problem) }
    else { self = problem.map(Self.failed) ?? .idle }
  }

  /// The wait is over. What the last answer said stays, else `failure`.
  mutating func stopWaiting(failure: String? = nil) { self = (error ?? failure).map(Self.failed) ?? .idle }
}
