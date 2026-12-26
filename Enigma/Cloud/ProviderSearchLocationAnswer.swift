/// What a provider-search turn may do with the user's area (D87, D89).
enum ProviderSearchLocationAnswer: Equatable, Sendable {
  /// Nobody was asked, or no area was found.
  case notShared
  /// The user answered Don't allow, now or earlier in this chat.
  case declined
  case shared(ProviderSearchLocation)

  var location: ProviderSearchLocation? { if case .shared(let location) = self { location } else { nil } }
  var declined: Bool { self == .declined }
}
