import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ScreenSettings: ObservableObject {
  static let shared = ScreenSettings()
  private let defaults: UserDefaults
  @Published var allowCloudScreenshots: Bool {
    didSet {
      defaults.set(allowCloudScreenshots, forKey: "screen.allowCloudScreenshots")
      if allowCloudScreenshots { hasExplainedCloudPermission = true }
    }
  }
  @Published private(set) var hasExplainedCloudPermission: Bool {
    didSet { defaults.set(hasExplainedCloudPermission, forKey: "screen.hasExplainedCloudPermission") }
  }
  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
    // Retire only the obsolete preference. The normal library selection and all
    // installed model/projector files are preserved; migration never downloads.
    defaults.removeObject(forKey: "screen.localVisionModelID")
    allowCloudScreenshots = defaults.bool(forKey: "screen.allowCloudScreenshots")
    hasExplainedCloudPermission = defaults.bool(forKey: "screen.hasExplainedCloudPermission")

  }

  func answerCloudPermission(allow: Bool) {
    hasExplainedCloudPermission = true
    allowCloudScreenshots = allow
  }

  static let savedPermissionExplanation = "This saves permission for future region and full-desktop screenshots, including all displays, and attached images to whichever cloud provider you select in Auto or Cloud. Turn it off in Settings → Screen. Local mode keeps images on this Mac."
  static let ocrExplanation = "OCR reads text on this Mac. In Auto or Cloud, extracted text may go to your text model without uploading an image."
  static let modelPickerNote = "The normal model picker selects the model for text and images. Install a recommended package in Settings → On this Mac for private visual analysis."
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
  static let lasts = "Enigma won't ask again for screenshots or attached images, with any cloud provider. You can turn this off in Settings → Screen."
  static let otherModes = "Local mode never sends images. In Auto or Cloud, text read from a screenshot may be sent even if the image isn't."
}
