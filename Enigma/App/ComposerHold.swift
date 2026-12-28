/// What keeps the composer from sending now. Nil means it's ready.
enum ComposerHold {
  /// The welcome is open.
  case welcome
  /// A screenshot is being taken, or its text read for the command that took it.
  case capturing
  /// An attached picture's text is being read. Send waits for it.
  case reading
  /// The file picker is open.
  case picking
  /// A model is being installed, deleted or checked.
  case modelAtWork
  /// A card asks about the draft, which waits as it is.
  case asking
  /// A reply or another request is running.
  case working

  /// The first that applies.
  init?(isWelcomeOpen: Bool, isCapturing: Bool, isReading: Bool, isPicking: Bool, isModelAtWork: Bool, isAsking: Bool, isWorking: Bool) {
    if isWelcomeOpen { self = .welcome }
    else if isCapturing { self = .capturing }
    else if isReading { self = .reading }
    else if isPicking { self = .picking }
    else if isModelAtWork { self = .modelAtWork }
    else if isAsking { self = .asking }
    else if isWorking { self = .working }
    else { return nil }
  }

  /// The window's field takes the next message while a reply runs or a model is checked, and the question while its
  /// picture is read.
  var allowsTyping: Bool { self == .working || self == .reading || self == .modelAtWork }
}
