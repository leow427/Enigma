/// One permission as Settings shows it. macOS itself only ever says yes, no or, for Automation, nothing.
enum MacPermissionStatus: Equatable {
  case on
  case off
  /// Off, after Turn on… was pressed: the row says what to do in System Settings.
  case waiting
  /// Screen Recording after Turn on…: once it's switched on, macOS goes on saying no until Enigma reopens.
  /// Turn on… again would clear that switch.
  case needsReopen
  /// macOS can't say yet.
  case unknown

  /// What macOS says now. A no doesn't end the wait for the person.
  func checked(_ isGranted: Bool?) -> Self {
    switch (isGranted, self) {
    case (true?, _): .on
    case (nil, _): .unknown
    case (false?, .waiting), (false?, .needsReopen): self
    case (false?, _): .off
    }
  }
}
