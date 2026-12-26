import CoreGraphics

/// How the window shows the page and the tour's card. The window sets it, and changes it back only once it has
/// grown or shrunk, so the page never squeezes on the way.
enum TourWindowLayout: Equatable {
  /// No tour: the page fills the window.
  case page
  /// The page keeps this width, and the window's edge uncovers or covers the card beside it.
  case pageAndCard(pageWidth: CGFloat)
  /// At the permissions stop only the card shows, so System Settings has the rest of the screen. The page keeps
  /// its width off the window's left edge.
  case card(pageWidth: CGFloat)

  var pageWidth: CGFloat? {
    switch self {
    case .page: nil
    case .pageAndCard(let width), .card(let width): width
    }
  }

  var showsOnlyCard: Bool { if case .card = self { true } else { false } }

  /// The tour's page takes another width; only the card stays only the card.
  mutating func setPageWidth(_ width: CGFloat) {
    self = showsOnlyCard ? .card(pageWidth: width) : .pageAndCard(pageWidth: width)
  }

  /// The window has room for the page again.
  mutating func showPage() {
    if case .card(let width) = self { self = .pageAndCard(pageWidth: width) }
  }
}
