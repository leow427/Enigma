import Foundation

/// What Enigma knows about the account of a plan it reaches through the plan's own program.
enum PlanAccount<Account: Equatable & Sendable>: Equatable {
  /// Not asked since launch: what was saved the last time counts.
  case remembered
  case signedIn(Account)
  case notSignedIn
  /// The plan refused the sign-in that its program goes on naming. Only signing in here again undoes it.
  case refused

  var account: Account? { if case .signedIn(let account) = self { account } else { nil } }

  /// Whether what is known about the account in `other`, such as which models can search, no longer holds.
  /// The first answer since launch isn't a change.
  func isAnotherAccount(than other: Self) -> Bool {
    if case .remembered = other, case .signedIn = self { return false }
    return self != other
  }
}

/// The explicit "Check sign-in status". The checks Enigma makes by itself show nothing.
enum SignInCheckProgress: Equatable {
  case none
  case running(UUID)
  case done(CloudSettingsModel.SignInCheck)

  var isRunning: Bool { if case .running = self { true } else { false } }
  var result: CloudSettingsModel.SignInCheck? { if case .done(let result) = self { result } else { nil } }

  mutating func forgetResult() { if case .done = self { self = .none } }

  /// Nil when the check was given up. One that something else has replaced has no say.
  mutating func finish(_ id: UUID, with result: CloudSettingsModel.SignInCheck?) {
    guard self == .running(id) else { return }
    self = result.map(Self.done) ?? .none
  }
}
