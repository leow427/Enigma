import AppKit
import Combine
import Synchronization

@MainActor
final class ScreenComposerCoordinator: ObservableObject {
  @Published var draft = ""
  /// What was set aside. The last is offered first.
  @Published private var heldDrafts: [HeldDraft] = []
  var heldDraft: HeldDraft? { heldDrafts.last }
  @Published private(set) var attachment: ScreenAttachment?
  var isEnabled: Bool { attachment != nil }
  @Published private(set) var isCapturing = false
  @Published private(set) var isReading = false
  var isBusy: Bool { isCapturing || isReading }
  @Published var error: String?
  @Published private(set) var needsScreenRecordingSettings = false
  private let captureService: any ScreenCapturing
  private let ocrService: any ScreenOCRReading
  private var revision = UUID()
  private var lastCaptureWasDesktop = false
  private let ocrTimeout: Duration
  /// A read that outlasted the cap and still runs. Captures meanwhile go
  /// straight to vision instead of stacking another cold Vision start.
  private var lingeringRead: UUID?

  init(captureService: any ScreenCapturing = ScreenCaptureService(), ocrService: any ScreenOCRReading = ScreenOCRService(),
       ocrTimeout: Duration = .seconds(3)) {
    self.captureService = captureService
    self.ocrService = ocrService
    self.ocrTimeout = ocrTimeout
  }

  /// Consume capture commands only; search stays visible and editable until this turn is accepted.
  func capture(submittedCommand: Bool = false) async -> String? {
    guard !isBusy else { return nil }
    let originalDraft = draft
    let commands = ComposerCommands(draft)
    let desktop = submittedCommand ? !commands.snapshot : lastCaptureWasDesktop
    let remainder = submittedCommand && commands.screen
      ? SlashCommand.removing([.screen, .snapshot], from: draft) : nil
    let operation = UUID()
    revision = operation
    isCapturing = true
    error = nil
    needsScreenRecordingSettings = false
    defer { isCapturing = false; isReading = false }
    do {
      guard let image = try await captureRegion(desktop: desktop) else { return nil }
      try Task.checkCancellation()
      guard revision == operation else { return nil }
      let captured = try await ScreenAttachment.make(image: image, source: desktop ? .fullDesktop : .screenRegion)
      guard revision == operation else { return nil }
      attachment = captured
      lastCaptureWasDesktop = desktop
      isCapturing = false
      isReading = true
      guard await readText(of: image, operation: operation) else { return nil }
      guard draft == originalDraft else { return nil }
      if let remainder { draft = remainder }
      return remainder.flatMap { ComposerCommands($0).hasPrompt ? $0 : nil }
    } catch is CancellationError {
      return nil
    } catch {
      if let captureError = error as? ScreenCaptureError {
        switch captureError {
        case .permissionDenied, .restartRequired: needsScreenRecordingSettings = true
        default: break
        }
      }
      self.error = error.localizedDescription
      return nil
    }
  }

  /// Attach a dropped image file (F4) like a screenshot, replacing any image.
  func attach(imageAt url: URL) async {
    await attach { try ScreenAttachment.image(at: url) }
  }

  /// Attach pasted image data (F4) like a screenshot, replacing any image.
  func attach(imageData data: Data) async {
    await attach { try ScreenAttachment.image(from: data) }
  }

  private func attach(_ load: @escaping @Sendable () throws -> NSImage) async {
    guard !isBusy else { return }
    let operation = UUID()
    revision = operation
    error = nil
    needsScreenRecordingSettings = false
    isReading = true
    defer { isReading = false }
    do {
      let image = try await Task.detached(priority: .userInitiated, operation: load).value
      let attached = try await ScreenAttachment.make(image: image, source: .attachedImage)
      guard revision == operation else { return }
      attachment = attached
      _ = await readText(of: image, operation: operation)
    } catch {
      guard revision == operation else { return }
      self.error = error.localizedDescription
    }
  }

  /// Reads the attachment's text on this Mac and sets its status. False when
  /// the read was cancelled or the attachment changed meanwhile.
  private func readText(of image: NSImage, operation: UUID) async -> Bool {
    attachment?.status = .reading
    guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return true }
    let result: ScreenOCRResult
    do { result = try await recognize(pixels) ?? .empty } // A slow read is handled by vision, like a failed one.
    catch is CancellationError { return false }
    catch { result = .empty } // An OCR failure can still be handled by vision.
    guard revision == operation else { return false }
    attachment?.ocrText = result.text
    attachment?.ocrConfidence = result.confidence
    attachment?.status = result.isUsable ? .localOCR : .vision
    return true
  }

  /// Returns nil when OCR outlasts `ocrTimeout`. The read keeps running then:
  /// a cold Vision start loads its model once, and stopping it would keep the
  /// next capture cold too. Only real cancellation cancels it.
  private func recognize(_ pixels: CGImage) async throws -> ScreenOCRResult? {
    guard lingeringRead == nil else { return nil }
    let ocrService = ocrService
    let reading = Task.detached(priority: .userInitiated) { try await ocrService.recognize(pixels) }
    let race = FirstOutcome<ScreenOCRResult?>()
    let timeout = ocrTimeout
    let timer = Task.detached {
      try? await Task.sleep(for: timeout)
      race.finish(.success(nil))
    }
    defer { timer.cancel() }
    Task.detached {
      do { race.finish(.success(try await reading.value)) }
      catch { race.finish(.failure(error)) }
    }
    let result = try await withTaskCancellationHandler {
      try await race.value()
    } onCancel: {
      reading.cancel()
      race.finish(.failure(CancellationError()))
    }
    if result == nil {
      let token = UUID()
      lingeringRead = token
      Task { [weak self] in
        _ = try? await reading.value
        if self?.lingeringRead == token { self?.lingeringRead = nil }
      }
    }
    return result
  }

  private func captureRegion(desktop: Bool) async throws -> NSImage? {
    // Permission UI belongs in front of the visible panel. Hide only once the
    // process is authorized and interactive region selection is about to start.
    try captureService.prepareForCapture()
    NotificationCenter.default.post(name: .screenCaptureBegan, object: nil)
    defer { NotificationCenter.default.post(name: .screenCaptureEnded, object: nil) }
    return try await desktop ? captureService.captureDesktop() : captureService.capture()
  }

  func updateDecision(_ decision: ScreenRoutingPolicy.Decision) {
    attachment?.routingDecision = decision
    if case .text = decision { attachment?.status = .localOCR }
    if case .vision = decision { attachment?.status = .vision }
  }

  func removeAttachment() {
    revision = UUID()
    attachment = nil
    error = nil
    needsScreenRecordingSettings = false
  }

  /// Text and a screenshot taken out of the composer, in memory only.
  struct HeldDraft: Equatable {
    let text: String
    let attachment: ScreenAttachment?
    /// A message that failed to send, or what made way for it, waits until it's restored. A draft a
    /// new chat set aside waits only until the next send.
    var outlastsSends = false
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text && lhs.attachment?.id == rhs.attachment?.id }
  }

  /// Empties the composer for a new chat, setting aside what was in it in place of the last new
  /// chat's. An empty one leaves the draft already set aside.
  func clearDraft(holding: Bool = true) {
    if holding, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachment != nil {
      heldDrafts.removeAll { !$0.outlastsSends }
      heldDrafts.append(HeldDraft(text: draft, attachment: attachment))
    }
    emptyComposer()
  }

  private func emptyComposer() {
    removeAttachment()
    draft = ""
  }

  /// Sets aside a message that failed after the composer moved on to another. A screenshot of its
  /// own goes with it, not with what is typed now.
  func holdFailed(_ text: String, attachment: ScreenAttachment?) {
    if let attachment, attachment.id == self.attachment?.id { removeAttachment() }
    let failed = HeldDraft(text: text, attachment: attachment, outlastsSends: true)
    guard !heldDrafts.contains(failed), attachment != nil || !text.allSatisfy(\.isWhitespace) else { return }
    heldDrafts.append(failed)
  }

  /// Puts the held draft back. Anything in the composer now is set aside in its place, behind any others.
  func restoreHeldDraft() {
    guard !isBusy, let held = heldDrafts.popLast() else { return }
    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachment != nil {
      heldDrafts.insert(HeldDraft(text: draft, attachment: attachment, outlastsSends: held.outlastsSends), at: 0)
    }
    emptyComposer()
    draft = held.text
    attachment = held.attachment
    // Set aside while its text was being read, which stopped that read: read it again.
    guard let held = held.attachment, held.status == .reading else { return }
    let operation = UUID()
    revision = operation
    isReading = true
    Task {
      defer { isReading = false }
      _ = await readText(of: held.originalImage, operation: operation)
    }
  }

  /// After a send: only what a new chat set aside goes.
  func forgetHeldDraft() { heldDrafts.removeAll { !$0.outlastsSends } }
}

/// Delivers whichever outcome arrives first; later ones are ignored.
private final class FirstOutcome<Value: Sendable>: Sendable {
  private struct State: ~Copyable {
    var outcome: Result<Value, any Error>?
    var waiter: CheckedContinuation<Value, any Error>?
  }
  private let state = Mutex(State())

  func finish(_ outcome: Result<Value, any Error>) {
    state.withLock { state in
      guard state.outcome == nil else { return }
      state.outcome = outcome
      state.waiter?.resume(with: outcome)
      state.waiter = nil
    }
  }

  func value() async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
      state.withLock { state in
        if let outcome = state.outcome { continuation.resume(with: outcome) }
        else { state.waiter = continuation }
      }
    }
  }
}

extension Notification.Name {
  static let screenCaptureBegan = Notification.Name("aiSpotlight.screenCaptureBegan")
  static let screenCaptureEnded = Notification.Name("aiSpotlight.screenCaptureEnded")
}
