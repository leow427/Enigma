import AppKit
import CoreGraphics

protocol ScreenCapturing: Sendable {
  @MainActor func prepareForCapture() throws
  @MainActor func capture() async throws -> NSImage?
  @MainActor func captureDesktop() async throws -> NSImage?
}

extension ScreenCapturing {
  @MainActor func prepareForCapture() throws {}
  @MainActor func captureDesktop() async throws -> NSImage? { try await capture() }
}

enum ScreenCaptureError: LocalizedError, Equatable {
  case permissionDenied, restartRequired, invalidImage, alreadyCapturing, unreadableImage, imageTooLarge, tooManyPixels, timedOut
  var errorDescription: String? {
    switch self {
    case .permissionDenied:
      "macOS is not granting Screen Recording to this copy of Enigma. If Enigma is already enabled in System Settings, remove that stale entry, add the currently running app, then quit and reopen Enigma. Your draft has been kept."
    case .restartRequired:
      "Screen Recording permission was granted. Quit and reopen Enigma to make screenshot pixels available, then try again. Your draft has been kept."
    case .invalidImage: "The screenshot could not be read. Please retake it."
    case .alreadyCapturing: "Finish the current screen selection first."
    case .unreadableImage: "This image couldn't be read. Try a PNG, JPEG or HEIC image."
    case .imageTooLarge: "Images over 50 MB can't be attached."
    case .tooManyPixels: "Images over 100 megapixels can't be attached."
    case .timedOut: "The screenshot took too long. Please try again. Your draft has been kept."
    }
  }
}

@MainActor
final class ScreenCaptureService: ScreenCapturing {
  struct Environment {
    var preflight: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var requestAccess: () -> Bool = { CGRequestScreenCaptureAccess() }
    var waitForPanel: () async throws -> Void = { try await Task.sleep(for: .milliseconds(200)) }
    var run: (URL) async throws -> Void = ScreenCaptureService.runSelection
    var desktop: () async throws -> NSImage? = ScreenCaptureService.runDesktop
    var temporaryDirectory = FileManager.default.temporaryDirectory
    /// Enigma's windows are hidden meanwhile. A region has no limit: the person is choosing it.
    var desktopTimeout: Duration = .seconds(10)
  }
  private let environment: Environment
  private var isCapturing = false
  private var hasPreparedCapture = false

  init(environment: Environment = Environment()) { self.environment = environment }

  func prepareForCapture() throws {
    guard !isCapturing else { throw ScreenCaptureError.alreadyCapturing }
    try ensurePermission()
    hasPreparedCapture = true
  }

  func capture() async throws -> NSImage? { try await capture(fullDesktop: false) }

  func captureDesktop() async throws -> NSImage? { try await capture(fullDesktop: true) }

  private func capture(fullDesktop: Bool) async throws -> NSImage? {
    guard !isCapturing else { throw ScreenCaptureError.alreadyCapturing }
    let wasPrepared = hasPreparedCapture
    hasPreparedCapture = false
    isCapturing = true
    defer { isCapturing = false }
    if !wasPrepared { try ensurePermission() }
    try await environment.waitForPanel()
    try Task.checkCancellation()
    if fullDesktop { return try await timedDesktop() }
    let url = environment.temporaryDirectory.appendingPathComponent("enigma-screen-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    try await environment.run(url)
    try Task.checkCancellation()
    guard FileManager.default.fileExists(atPath: url.path) else {
      // Escape writes no file either, so only a permission that has gone is an error.
      guard environment.preflight() else { throw ScreenCaptureError.permissionDenied }
      return nil
    }
    let pixels = try await Task.detached(priority: .userInitiated) { try Self.pixels(at: url) }.value
    return NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
  }

  private func timedDesktop() async throws -> NSImage? {
    let limit = environment.desktopTimeout
    let work = Task { try await environment.desktop() }
    let timer = Task {
      try await Task.sleep(for: limit)
      work.cancel()
    }
    defer { timer.cancel() }
    do {
      return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    } catch is CancellationError where !Task.isCancelled {
      throw ScreenCaptureError.timedOut
    } catch ScreenCaptureError.invalidImage where !environment.preflight() {
      throw ScreenCaptureError.permissionDenied
    }
  }

  /// Decoded at once, since the file is deleted straight after.
  nonisolated static func pixels(at url: URL) throws -> CGImage {
    guard let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
      throw ScreenCaptureError.invalidImage
    }
    return image
  }

  /// Removes captures a crash left behind. Recent ones may belong to a capture under way.
  nonisolated static func removeLeftovers(in directory: URL = FileManager.default.temporaryDirectory, now: Date = .now) {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in files {
      let name = file.lastPathComponent
      guard name.hasPrefix("enigma-desktop-") || (name.hasPrefix("enigma-screen-") && name.hasSuffix(".png")),
            let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            now.timeIntervalSince(changed) > 60 else { continue }
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func ensurePermission() throws {
    guard !environment.preflight() else { return }
    guard environment.requestAccess() else { throw ScreenCaptureError.permissionDenied }
    guard environment.preflight() else { throw ScreenCaptureError.restartRequired }
  }

  /// Capture every attached display and preserve their desktop arrangement.
  private static func runDesktop() async throws -> NSImage? {
    let screens = NSScreen.screens
    guard !screens.isEmpty else { throw ScreenCaptureError.invalidImage }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("enigma-desktop-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let urls = screens.indices.map { directory.appendingPathComponent("display-\($0).png") }
    try await runCapture(["-x"] + urls.map(\.path))
    try Task.checkCancellation()
    let frames = screens.map(\.frame)
    let scale = screens.map(\.backingScaleFactor).max() ?? 1
    let image = try await Task.detached(priority: .userInitiated) {
      try composite(urls.map(pixels(at:)), frames: frames, scale: scale)
    }.value
    return NSImage(cgImage: image, size: frames.reduce(NSRect.null) { $0.union($1) }.size)
  }

  /// The displays in their arrangement, at the sharpest one's scale.
  nonisolated static func composite(_ images: [CGImage], frames: [CGRect], scale: CGFloat) throws -> CGImage {
    let bounds = frames.reduce(CGRect.null) { $0.union($1) }
    guard let context = CGContext(data: nil, width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()),
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: images.first?.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ScreenCaptureError.invalidImage }
    context.interpolationQuality = .high
    for (image, frame) in zip(images, frames) {
      context.draw(image, in: CGRect(x: (frame.minX - bounds.minX) * scale, y: (frame.minY - bounds.minY) * scale,
                                     width: frame.width * scale, height: frame.height * scale))
    }
    guard let result = context.makeImage() else { throw ScreenCaptureError.invalidImage }
    return result
  }

  private static func runSelection(_ url: URL) async throws {
    try await runCapture(["-i", "-x", url.path])
  }

  private static func runCapture(_ arguments: [String]) async throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        process.terminationHandler = { _ in continuation.resume() }
        do {
          try process.run()
          if Task.isCancelled && process.isRunning { process.terminate() }
        }
        catch { continuation.resume(throwing: error) }
      }
    } onCancel: {
      // Process is thread-safe. Termination causes the continuation above to resume.
      if process.isRunning { process.terminate() }
    }
  }
}
