import Foundation

/// Why the composer has no picture, or why its picture wasn't sent.
enum ScreenProblem: Equatable {
  /// Screen Recording, which the last capture lacked or can't use until Enigma reopens.
  case permission(ScreenCaptureError)
  /// Cloud models may not see pictures, so this no longer holds once they may.
  case uploadsOff(String)
  case other(String)

  init(_ error: any Error) {
    if let error = error as? ScreenCaptureError, [.permissionDenied, .restartRequired].contains(error) {
      self = .permission(error)
    } else {
      self = .other(error.localizedDescription)
    }
  }

  var text: String {
    switch self {
    case .permission(let error): error.localizedDescription
    case .uploadsOff(let text), .other(let text): text
    }
  }
}
