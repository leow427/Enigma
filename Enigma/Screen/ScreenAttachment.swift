import AppKit

/// Full-resolution draft data. Neither originals nor sent-message previews enter chat storage.
@MainActor
struct ScreenAttachment: Identifiable {
  enum Source: String {
    case screenRegion, fullDesktop
    /// A dropped or pasted image (F4), not a capture: it has no Retake.
    case attachedImage

    var label: String {
      switch self {
      case .screenRegion: "Part of your screen"
      case .fullDesktop: "All your displays"
      case .attachedImage: "Attached image"
      }
    }
    var captureScope: String {
      switch self {
      case .screenRegion: "the selected region"
      case .fullDesktop: "the full desktop, including all displays"
      case .attachedImage: "the attached image"
      }
    }
  }
  enum Status: String { case captured = "Screenshot", reading = "Reading text…", localOCR = "Local OCR", vision = "Vision" }
  let id = UUID()
  let originalImage: NSImage
  /// The small picture on the composer's card and in the sent message, made once.
  let messagePreview: Data?
  let previewImage: NSImage
  var ocrText = ""
  var ocrConfidence: Float = 0
  let source: Source
  var status = Status.captured
  var routingDecision: ScreenRoutingPolicy.Decision?

  /// Decodes and scales the preview off the main thread: a capture of several displays is large.
  /// The image itself, which may draw on demand, stays on it.
  static func make(image: NSImage, source: Source) async throws -> ScreenAttachment {
    guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ScreenCaptureError.invalidImage }
    let made = await Task.detached(priority: .userInitiated) { () -> Data? in ScreenAttachment.preview(of: pixels) }.value
    return try ScreenAttachment(image: image, source: source, preview: made)
  }

  init(image: NSImage, source: Source = .screenRegion, preview: Data? = nil) throws {
    self.source = source
    guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          pixels.width > 0, pixels.height > 0 else { throw ScreenCaptureError.invalidImage }
    originalImage = image
    messagePreview = preview ?? Self.preview(of: pixels)
    previewImage = messagePreview.flatMap(NSImage.init(data:)) ?? image
  }

  /// Refuses files over about 50 MB before decoding them.
  nonisolated static let imageByteLimit = 50 * 1024 * 1024
  /// A small file can still unpack to gigabytes.
  nonisolated static let imagePixelLimit = 100_000_000

  /// A dropped image file, decoded by `NSImage` (HEIC; a GIF's first frame).
  nonisolated static func image(at url: URL) throws -> NSImage {
    let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    guard (size ?? 0) <= imageByteLimit else { throw ScreenCaptureError.imageTooLarge }
    try checkPixels(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try decoded(NSImage(contentsOf: url))
  }

  /// Pasted image data (PNG or TIFF).
  nonisolated static func image(from data: Data) throws -> NSImage {
    guard data.count <= imageByteLimit else { throw ScreenCaptureError.imageTooLarge }
    try checkPixels(CGImageSourceCreateWithData(data as CFData, nil))
    return try decoded(NSImage(data: data))
  }

  /// Read from the headers, before anything is decoded. A TIFF's later pages can be larger than its first.
  nonisolated private static func checkPixels(_ source: CGImageSource?) throws {
    guard let source else { return }
    for page in 0..<CGImageSourceGetCount(source) {
      guard let properties = CGImageSourceCopyPropertiesAtIndex(source, page, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else { continue }
      let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
      if overflow || pixels > imagePixelLimit { throw ScreenCaptureError.tooManyPixels }
    }
  }

  nonisolated private static func decoded(_ image: NSImage?) throws -> NSImage {
    guard let image, let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          pixels.width > 0, pixels.height > 0 else { throw ScreenCaptureError.unreadableImage }
    return image
  }

  /// A bounded Retina preview, kept only for the current app session.
  nonisolated static func preview(of pixels: CGImage) -> Data? {
    let scale = min(1, 240.0 / Double(pixels.width), 192.0 / Double(pixels.height))
    let width = max(1, Int((Double(pixels.width) * scale).rounded()))
    let height = max(1, Int((Double(pixels.height) * scale).rounded()))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let thumbnail = context.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:])
  }
}
