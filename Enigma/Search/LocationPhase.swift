import CoreLocation

/// Where a request for this Mac's location has got to.
enum LocationPhase {
  case idle
  /// macOS's own prompt is up.
  case prompt
  case finding(until: ContinuousClock.Instant)
  /// The best fix so far isn't good enough; a better one may come until then.
  case settling(CLLocation, until: ContinuousClock.Instant)
  /// A fix was chosen, and its address is looked up.
  case address(lookup: Task<Void, Never>)

  var isUnderWay: Bool { if case .idle = self { false } else { true } }
}

/// How a request for this Mac's location ended.
enum LocationResult { case used, cancelled, unavailable }
