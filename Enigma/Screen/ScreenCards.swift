import SwiftUI

// Screen cards: the attached screenshot over the composer, the upload consent
// sheet, and the uploads-off and error cards. They carry hosted-test markers.

/// Where an attached picture would go. Auto decides when it's sent, so there it only may go.
struct ScreenAttachmentPlace: Equatable {
  var staysHere: Bool
  var text: String

  /// `recipient` is the cloud provider the route could use, and `sendsPictures` whether it may get
  /// pictures. Without that only the text read from them goes. A search's words are written from the picture.
  static func make(mode: ChatMode, hasLocalModel: Bool, searches: Bool = false, recipient: String?, sendsPictures: Bool) -> Self {
    guard mode != .local, let recipient else {
      return Self(staysHere: true, text: searches ? "the picture stays on this Mac, the words searched for don't" : "stays on this Mac")
    }
    let goes = mode == .auto && hasLocalModel ? "may go" : "goes"
    return Self(staysHere: false, text: "\(sendsPictures ? "" : "only its text ")\(goes) to \(recipient) when you send")
  }
}

/// A screenshot or attached image waiting to be sent, in one row: what it shows, where it goes, and
/// Retake (screenshots only) and Remove.
struct ScreenAttachmentCard: View {
  @Environment(\.enigmaPalette) private var palette
  let attachment: ScreenAttachment
  let place: ScreenAttachmentPlace
  let isBusy: Bool
  let remove: () -> Void
  let retake: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    HStack(spacing: 10) {
      Image(nsImage: attachment.previewImage)
        .resizable().scaledToFit().frame(width: 58, height: 40)
        .background(palette.background.color, in: shape)
        .clipShape(shape)
        .enigmaEdge(shape)
        .accessibilityHidden(true)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 10) { words }
        VStack(alignment: .leading, spacing: 3) { words }
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 0)
      if !isAttachedImage {
        Button("Retake", action: retake)
          .enigmaButtonStyle(.text)
          .disabled(isBusy)
          .accessibilityLabel("Retake screenshot")
          .enigmaTestMarker("Retake")
      }
      Button(action: remove) { Image(systemName: "xmark").font(EnigmaTypography.smallIconButtonSymbol) }
        .enigmaIconButtonStyle(size: CGSize(width: 24, height: 22))
        .help(removeTitle)
        .accessibilityLabel(removeTitle)
        .disabled(isBusy)
        .enigmaTestMarker("Remove")
    }
    .enigmaCard(padding: 10)
  }

  @ViewBuilder private var words: some View {
    Text(attachment.source.label)
      .font(EnigmaTypography.ui(12.5, weight: .medium))
      .foregroundStyle(palette.textPrimary.color)
      .fixedSize()
    if attachment.status == .reading {
      Text(attachment.status.rawValue)
        .font(EnigmaTypography.ui(12))
        .foregroundStyle(palette.textSecondary.color)
    } else {
      EnigmaSmallPlace(staysHere: place.staysHere, text: place.text)
    }
  }

  private var isAttachedImage: Bool { attachment.source == .attachedImage }
  private var removeTitle: String { isAttachedImage ? "Remove image" : "Remove screenshot" }
}

/// The question before a screenshot is first uploaded: who would see it, the real image, and what the
/// answer covers. One answer covers every later picture, so neither is the button Return presses.
/// The sheet's window is kept out of screen captures.
struct ScreenUploadConsentView: View {
  @Environment(\.enigmaPalette) private var palette
  let consent: ScreenUploadConsent
  let allow: () -> Void
  let decline: () -> Void

  static let width: CGFloat = 500

  /// Words and their test marker from one string, so a test that finds the marker has checked the words.
  private func line(_ text: String, font: Font, color: EnigmaColor? = nil) -> some View {
    Text(text)
      .font(font)
      .foregroundStyle((color ?? palette.textPrimary).color)
      .enigmaTestMarker(text)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 6) {
        line(consent.title, font: EnigmaTypography.ui(15, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        line(consent.scope, font: EnigmaTypography.mono(11), color: palette.textSecondary)
        EnigmaPlaceLine(staysHere: false, text: consent.explanation)
          .enigmaTestMarker(consent.explanation)
      }
      Image(nsImage: consent.attachment.originalImage)
        .resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 160)
        .background(palette.surface.color, in: shape)
        .enigmaEdge(shape)
        .accessibilityLabel("The picture, of \(consent.attachment.source.captureScope)")
      line(ScreenUploadConsent.lasts, font: EnigmaTypography.ui(13))
      line(ScreenUploadConsent.otherModes, font: EnigmaTypography.ui(12.5), color: palette.textSecondary)
      EnigmaAnswerRow(answers: [
        EnigmaAnswer(title: "Keep Screenshots Local", kind: .safe, action: decline),
        EnigmaAnswer(title: "Allow & Send", action: allow),
      ])
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(24)
    .frame(width: Self.width)
    .background(palette.background.color)
    .tint(palette.accent.color)
    .background(ScreenConsentWindowPrivacy())
  }
}

/// Screenshot uploads are off for the attached capture's cloud route.
struct ScreenUploadsOffCard: View {
  /// The cloud provider that doesn't get the picture.
  let recipient: String
  let review: () -> Void
  let openSettings: () -> Void

  var body: some View {
    EnigmaPlainCard(title: "Screenshot uploads are off",
                    place: "\(recipient) gets no picture. Text can still be read on this Mac.") {
      Button("Screen Settings", action: openSettings)
        .enigmaButtonStyle(.secondary)
        .enigmaTestMarker("Screen Settings")
      Button("Review permission…", action: review)
        .enigmaButtonStyle(.compactPrimary)
        .enigmaTestMarker("Review permission…")
    }
  }
}

/// A capture that failed, or the macOS permission it needs.
struct ScreenErrorCard: View {
  let error: String
  /// The permission that is missing, or not in use until Enigma reopens.
  var permission: ScreenCaptureError?
  let openSettings: () -> Void
  let reopen: () -> Void

  static func title(_ permission: ScreenCaptureError) -> String {
    permission == .restartRequired ? "Reopen Enigma to use Screen Recording" : "Turn on Screen Recording?"
  }

  /// `error` alone doesn't name the permission.
  static func spoken(_ error: String, permission: ScreenCaptureError?) -> String {
    [permission.map { title($0) + ($0 == .restartRequired ? "." : "") }, error].compactMap(\.self).joined(separator: " ")
  }

  var body: some View {
    if let permission {
      EnigmaPlainCard(title: Self.title(permission),
                      place: permission == .restartRequired ? "Reopening sends nothing by itself." : MacPermission.placeLine, note: error) {
        // It's on already, so Settings has nothing left to turn on.
        if permission == .restartRequired {
          Button("Reopen Enigma", action: reopen)
            .enigmaButtonStyle(.compactPrimary)
            .enigmaTestMarker("Reopen Enigma")
        } else {
          Button("Open Screen Recording Settings…", action: openSettings)
            .enigmaButtonStyle(.compactPrimary)
            .enigmaTestMarker("Open Screen Recording Settings…")
        }
      }
    } else {
      EnigmaStatusLine(.problem, error).enigmaCard(padding: 12)
    }
  }
}
