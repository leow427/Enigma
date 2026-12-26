/// The model saved for one provider, and how it got there.
enum CloudModelChoice: Equatable {
  /// Nobody chose one: the provider's default is used.
  case automatic
  /// Picked from a list, so it follows the newest version of its line. `move` is the last one it made,
  /// until a reply has said it and the newer model has answered.
  case picked(String, move: CloudModelMove? = nil)
  /// Typed by hand, so it stays exactly as typed.
  case typed(String)

  var modelID: String? {
    switch self {
    case .automatic: nil
    case .picked(let id, _), .typed(let id): id
    }
  }

  var move: CloudModelMove? { if case .picked(_, let move) = self { move } else { nil } }
}
