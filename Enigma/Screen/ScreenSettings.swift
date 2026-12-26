import AppKit
import Combine
import Foundation
import SwiftUI

/// Whether cloud models may see pictures. Until it's asked, nothing is allowed.
enum CloudPicturePermission {
  case notAsked, allowed, declined
}

@MainActor
final class ScreenSettings: ObservableObject {
  static let shared = ScreenSettings()
  private let defaults: UserDefaults
  @Published private(set) var cloudPictures: CloudPicturePermission {
    didSet { save() }
  }
  /// The switch in Settings. Turned off before it was ever on, the question is still to be asked.
  var allowCloudScreenshots: Bool {
    get { cloudPictures == .allowed }
    set {
      if newValue { cloudPictures = .allowed } else if cloudPictures == .allowed { cloudPictures = .declined }
    }
  }
  var hasExplainedCloudPermission: Bool { cloudPictures != .notAsked }
  private static let allowedKey = "screen.allowCloudScreenshots"
  private static let askedKey = "screen.hasExplainedCloudPermission"

  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
    // Retire only the obsolete preference. The normal library selection and all
    // installed model/projector files are preserved; migration never downloads.
    defaults.removeObject(forKey: "screen.localVisionModelID")
    cloudPictures = !defaults.bool(forKey: Self.askedKey) ? .notAsked
      : defaults.bool(forKey: Self.allowedKey) ? .allowed : .declined
  }

  /// In the two settings every version reads, in an order in which half a save never says allowed.
  private func save() {
    if cloudPictures != .allowed { defaults.set(false, forKey: Self.allowedKey) }
    defaults.set(hasExplainedCloudPermission, forKey: Self.askedKey)
    if cloudPictures == .allowed { defaults.set(true, forKey: Self.allowedKey) }
  }

  /// Whether a cloud model may see pictures: allowed, and never before the question was answered.
  var sendsPicturesToCloud: Bool { cloudPictures == .allowed }

  func answerCloudPermission(allow: Bool) { cloudPictures = allow ? .allowed : .declined }

  static let cloudPicturesTitle = "Let cloud models see pictures"
  static let savedPermissionExplanation = "Every later screenshot, of all your displays or a part, and attached images, with whichever cloud provider answers. Local mode keeps pictures on this Mac."
  static let ocrExplanation = "Off, pictures stay on this Mac. Text read from them here can still go with your question in Auto or Cloud."
}

@MainActor
struct ScreenUploadConsent: Identifiable {
  let id = UUID()
  let attachment: ScreenAttachment
  let provider: CloudProviderID
  /// False when the request came straight from a typed capture, which runs only typed commands.
  var recognizesCommands = true
  var title: String {
    "Send this picture to \(provider.recipientName)?"
  }
  /// What the picture shows.
  var scope: String {
    switch attachment.source {
    case .fullDesktop: "all your displays"
    case .screenRegion: "part of your screen"
    case .attachedImage: "an image you attached"
    }
  }
  var explanation: String {
    "\(provider.recipientName) will see this picture\(attachment.source == .fullDesktop ? " of all your displays" : ""), under its own data policy."
      + (provider == .free ? " On the free tier, Google may use it to improve its products." : "")
  }
  static let lasts = "Enigma won't ask again for screenshots or attached images, with any cloud provider. You can turn this off in Settings → Privacy."
  static let otherModes = "Local mode never sends images. In Auto or Cloud, text read from a screenshot may be sent even if the image isn't."
}
