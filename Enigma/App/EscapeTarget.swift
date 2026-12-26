import AppKit

/// What Escape does in a window: it goes to the first of these there is. The window hides only with
/// nothing open in it.
@MainActor
enum EscapeTarget {
  /// Escape cancels what an input method is composing.
  case inputMethod
  case commandList(CommandCompletionModel)
  case menu(EnigmaMenuPresenter)
  /// A question, or something open like the compact panel's details.
  case opened(EnigmaEscapeDismissal)
  case window

  static func current(in window: NSWindow) -> Self {
    if let field = window.firstResponder as? SlashCommandTextView {
      if field.isComposing { return .inputMethod }
      if let completion = field.completion, !completion.commands.isEmpty { return .commandList(completion) }
    } else if let text = window.firstResponder as? NSTextView, text.hasMarkedText() {
      return .inputMethod
    }
    if let menu = EnigmaMenuPresenter.open(in: window) { return .menu(menu) }
    if let opened = EnigmaEscapeDismissal.latest(in: window) { return .opened(opened) }
    return .window
  }
}
