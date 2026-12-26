import AppKit

/// The window while it's the small panel: what it's for, and where it is.
struct CompactPanel {
  enum Kind {
    case selection
    /// A new question of its own, not one about a selection.
    case question
  }

  let kind: Kind
  /// The window's frame from before, to go back to.
  let windowFrame: NSRect
  /// Its top edge at rest: an open list, menu, or details grows it from here, and closing it returns here.
  var restingTop: CGFloat
  /// The frame Enigma gave it last, to tell when someone has moved it.
  var placedFrame: NSRect
}
