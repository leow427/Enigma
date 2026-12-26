import AppKit

/// The row Return picks in an open list. The pointer takes it over only by moving: a row that opens or
/// scrolls under a resting pointer isn't chosen by it.
struct ListHighlight<Row: Equatable> {
  private(set) var row: Row?
  /// Where the pointer was when the rows last changed under it.
  private var restingPointer: CGPoint

  @MainActor
  init(_ row: Row? = nil, pointer: CGPoint = NSEvent.mouseLocation) {
    self.row = row
    restingPointer = pointer
  }

  @MainActor
  mutating func move(to row: Row?, pointer: CGPoint = NSEvent.mouseLocation) {
    self = Self(row, pointer: pointer)
  }

  @MainActor
  mutating func hover(_ row: Row, pointer: CGPoint = NSEvent.mouseLocation) {
    if pointer != restingPointer { self.row = row }
  }
}
