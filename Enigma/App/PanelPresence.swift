import AppKit

/// Whether Enigma's window is on screen, and if not, why.
enum PanelPresence {
  /// What takes the window off the screen for a moment, and brings it back.
  enum Errand {
    /// A screenshot, with the other windows to put back after it.
    case capture([NSWindow])
    case paste
    /// The tour's pretend document has the screen: its selection stop, and the paste into it.
    case tour
  }

  /// Not opened since launch.
  case unopened
  case shown
  /// By the person, as with Escape. The five-minute rule counts from then.
  case hidden(since: Date)
  /// `hiddenSince` is set when the person had hidden it before, as when a revision pastes itself later.
  case aside(Errand, hiddenSince: Date?)

  var hiddenSince: Date? {
    switch self {
    case .unopened, .shown: nil
    case .hidden(let since): since
    case .aside(_, let since): since
    }
  }

  var isCapturing: Bool { if case .aside(.capture, _) = self { true } else { false } }
  var isAsideForTour: Bool { if case .aside(.tour, _) = self { true } else { false } }

  /// During a capture nothing else moves the window: the capture's end brings it back.
  mutating func stepAside(for errand: Errand) {
    guard !isCapturing else { return }
    self = .aside(errand, hiddenSince: hiddenSince)
  }

  /// Hiding a hidden window keeps the first time. One on screen again starts over, if macOS brought it
  /// back after ⌘H.
  mutating func hide(at now: Date, isOnScreen: Bool) {
    guard !isCapturing else { return }
    self = .hidden(since: isOnScreen ? now : hiddenSince ?? now)
  }
}
