import Foundation

/// One stop of the tour, opened from Help.
enum HelpStop {
  /// Waits until Help's sheet has gone.
  case chosen(GuidedTour.Stop)
  /// On screen. It ends in the chat and mode it was opened in.
  case showing(chat: Chat, mode: ChatMode)

  enum Chat {
    case new, saved(UUID)
    /// An empty temporary chat, so the next question isn't saved.
    case ghost
  }
}
