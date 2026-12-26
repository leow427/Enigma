import AppKit
import QuartzCore

/// The window on its way to another frame, on its spring.
struct PanelMove {
  /// Steps it on the display's refresh, so each frame lands on time.
  let link: CADisplayLink
  /// Ends it on time when the display isn't refreshing, asleep or locked.
  let deadline: Task<Void, Never>
  let start: NSRect
  let target: NSRect
  let duration: Double
  /// Runs once it reaches its target.
  let completion: (() -> Void)?
  /// When its first frame was drawn: a slow first tick starts the spring there, not partway in.
  var began: CFTimeInterval?

  func cancel() {
    link.invalidate()
    deadline.cancel()
  }
}
