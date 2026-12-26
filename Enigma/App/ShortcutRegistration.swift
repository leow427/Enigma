/// What became of a shortcut that works in any app. macOS can refuse one with a key.
enum ShortcutRegistration: Equatable {
  case works(KeyBinding)
  /// Refused, with none from before to go back to.
  case refused
  /// The new one was refused, so this one, from before, works again.
  case kept(KeyBinding)

  var working: KeyBinding? {
    switch self {
    case .works(let binding), .kept(let binding): binding
    case .refused: nil
    }
  }

  /// Settings says the last choice couldn't be set.
  var hasNote: Bool { if case .works = self { false } else { true } }

  /// `binding` was tried, after `before`. A kept one that registers again keeps its note.
  static func next(after before: Self?, _ binding: KeyBinding, worked: Bool) -> Self {
    if worked { return before == .kept(binding) ? .kept(binding) : .works(binding) }
    guard let previous = before?.working, previous != binding else { return .refused }
    return .kept(previous)
  }
}
