import AppKit
import Combine
import Synchronization

@MainActor
final class ScreenComposerCoordinator: ObservableObject {
  /// Any change to it is an edit, so over a message on its way it starts the next draft.
  @Published var draft = "" {
    didSet {
      if case .sent(let id) = phase { startNextDraft(leaving: oldValue, sentAs: id) }
      // A new draft gets its recognized commands back.
      if draft.allSatisfy(\.isWhitespace), !dismissed.isEmpty { dismissed = [] }
    }
  }
  /// Recognized commands turned off for the draft.
  @Published var dismissed: Set<SlashCommand> = []
  @Published private(set) var phase = DraftPhase.writing
  /// What was set aside. The last is offered first.
  @Published private var heldDrafts: [HeldDraft] = []
  var heldDraft: HeldDraft? { heldDrafts.last }
  @Published private(set) var attachment: ScreenAttachment? {
    didSet { if uploadConsent != nil, attachment?.id != uploadConsent?.attachment.id { uploadConsent = nil } }
  }
  /// The sheet that asks before a cloud model sees the attached picture. It goes when the picture does.
  @Published var uploadConsent: ScreenUploadConsent?
  var isEnabled: Bool { attachment != nil }
  private enum Work: Equatable {
    case idle, capturing
    /// A picture is being loaded, or its text read, `forCommand` when a typed /screen sends itself after it.
    case reading(forCommand: Bool)
  }
  @Published private var work = Work.idle {
    didSet { if work == .idle { sendAfterReading() } }
  }
  var isCapturing: Bool { work == .capturing }
  var isReading: Bool { if case .reading = work { true } else { false } }
  /// A picture put in the composer is being read, and the question about it can be typed meanwhile.
  var isReadingAttachment: Bool { work == .reading(forCommand: false) }
  var isBusy: Bool { work != .idle }
  @Published var problem: ScreenProblem?
  var error: String? {
    get { problem?.text }
    set { problem = newValue.map(ScreenProblem.other) }
  }
  var permissionProblem: ScreenCaptureError? {
    if case .permission(let error) = problem { error } else { nil }
  }
  private let captureService: any ScreenCapturing
  private let ocrService: any ScreenOCRReading
  /// The work whose outcome is still wanted. Removing the picture or emptying the composer gives it up.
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

  /// Send, pressed while a picture was being read.
  private var waitingSend: (draft: String, revision: UUID, send: @MainActor () -> Void)?

  /// Sends the draft once its picture has been read, unless either changes meanwhile or it can't be read.
  func sendOnceRead(_ send: @escaping @MainActor () -> Void) {
    guard isReading else { return }
    waitingSend = (draft, revision, send)
  }

  private func sendAfterReading() {
    guard let waiting = waitingSend else { return }
    waitingSend = nil
    guard waiting.draft == draft, waiting.revision == revision, attachment != nil, problem == nil else { return }
    waiting.send()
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
    work = .capturing
    problem = nil
    defer { work = .idle }
    do {
      guard let image = try await captureRegion(desktop: desktop) else { return nil }
      try Task.checkCancellation()
      guard revision == operation else { return nil }
      let captured = try await ScreenAttachment.make(image: image, source: desktop ? .fullDesktop : .screenRegion)
      guard revision == operation else { return nil }
      place(captured)
      lastCaptureWasDesktop = desktop
      work = .reading(forCommand: submittedCommand)
      guard await readText(of: image, operation: operation) else { return nil }
      guard draft == originalDraft else { return nil }
      if let remainder { draft = remainder }
      return remainder.flatMap { ComposerCommands($0).hasPrompt ? $0 : nil }
    } catch {
      report(error, from: operation)
      return nil
    }
  }

  private func report(_ error: any Error, from operation: UUID) {
    if revision == operation, !(error is CancellationError) { problem = ScreenProblem(error) }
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
    problem = nil
    work = .reading(forCommand: false)
    defer { work = .idle }
    do {
      let image = try await Task.detached(priority: .userInitiated, operation: load).value
      let attached = try await ScreenAttachment.make(image: image, source: .attachedImage)
      guard revision == operation else { return }
      place(attached)
      _ = await readText(of: image, operation: operation)
    } catch {
      report(error, from: operation)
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
    problem = nil
  }

  // MARK: A message on its way

  /// The composer's message was just sent, and waits to be accepted.
  var isDraftSent: Bool { if case .sent = phase { true } else { false } }

  /// What the field shows: blank for a draft already sent.
  var visibleDraft: String { isDraftSent ? "" : draft }

  func draftSent(as messageID: UUID) { phase = .sent(messageID: messageID) }

  /// The message on its way reached the chat. What was typed since stays.
  func sentDraftAccepted() {
    let wasInComposer = isDraftSent
    phase = .writing
    guard wasInComposer else { return }
    draft = ""
    if attachment != nil { removeAttachment() }
  }

  /// The chat's waiting message is now `messageID`, or none. If the composer's was let go without being
  /// accepted, it failed or was stopped: it shows in the field again, or is set aside if something else
  /// is there now.
  func waitingMessageChanged(to messageID: UUID?) {
    guard phase != .writing, phase.messageID != messageID else { return }
    let ended = phase
    phase = .writing
    if case .writingNext(_, let sent) = ended { hold(sent) }
  }

  /// The message on its way leaves the composer whole, with its screenshot and dismissed commands.
  private func startNextDraft(leaving text: String, sentAs id: UUID) {
    phase = .writingNext(messageID: id, sent: HeldDraft(text: text, attachment: attachment, dismissed: dismissed, outlastsSends: true))
    attachment = nil
    dismissed = []
  }

  private func place(_ new: ScreenAttachment) {
    if isDraftSent { draft = "" }
    attachment = new
  }

  // MARK: Drafts set aside

  /// The composer as a draft to set aside, or nil when it holds nothing unsent.
  private func unsentDraft(outlastsSends: Bool) -> HeldDraft? {
    guard !isDraftSent, !draft.allSatisfy(\.isWhitespace) || attachment != nil else { return nil }
    return HeldDraft(text: draft, attachment: attachment, dismissed: dismissed, outlastsSends: outlastsSends)
  }

  /// Empties the composer for a new chat, setting aside what was in it in place of the last new
  /// chat's. An empty one leaves the draft already set aside. A message on its way is set aside only
  /// if the new chat stops it. `keepingCapture` lets a capture being taken go on.
  func clearDraft(holding: Bool = true, keepingCapture: Bool = false) {
    if holding, let unsent = unsentDraft(outlastsSends: false) {
      heldDrafts.removeAll { !$0.outlastsSends }
      heldDrafts.append(unsent)
    }
    emptyComposer(keepingCapture: keepingCapture)
  }

  private func emptyComposer(keepingCapture: Bool = false) {
    draft = ""
    if !(keepingCapture && isCapturing) { removeAttachment() }
  }

  /// Sets aside a message that failed after the composer moved on to another. A screenshot of its
  /// own goes with it, not with what is typed now.
  func holdFailed(_ text: String, attachment: ScreenAttachment?) {
    if let attachment, attachment.id == self.attachment?.id { removeAttachment() }
    guard attachment != nil || !text.allSatisfy(\.isWhitespace) else { return }
    hold(HeldDraft(text: text, attachment: attachment, outlastsSends: true))
  }

  /// In place of the same draft set aside for a shorter time.
  private func hold(_ draft: HeldDraft) {
    heldDrafts.removeAll { $0 == draft }
    heldDrafts.append(draft)
  }

  /// Puts the held draft back. Anything unsent in the composer now is set aside in its place, behind any
  /// others. While a message is on its way it waits longer: that message was sent before it, so landing
  /// mustn't drop it.
  func restoreHeldDraft() {
    guard !isBusy, let held = heldDrafts.popLast() else { return }
    if let unsent = unsentDraft(outlastsSends: held.outlastsSends || phase != .writing) { heldDrafts.insert(unsent, at: 0) }
    emptyComposer()
    draft = held.text
    dismissed = held.dismissed
    attachment = held.attachment
    // Set aside while its text was being read, which stopped that read: read it again.
    guard let held = held.attachment, held.status == .reading else { return }
    let operation = UUID()
    revision = operation
    work = .reading(forCommand: false)
    Task {
      defer { work = .idle }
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
