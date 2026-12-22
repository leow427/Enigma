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
      case .screenRegion: "Screen region"
      case .fullDesktop: "Full desktop · All displays"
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
  let mimeType = "image/png"
  let pixelWidth: Int
  let pixelHeight: Int
  var ocrText = ""
  var ocrConfidence: Float = 0
  let source: Source
  var status = Status.captured
  var routingDecision: ScreenRoutingPolicy.Decision?
  let createdAt = Date()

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
    pixelWidth = pixels.width
    pixelHeight = pixels.height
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

enum ScreenCommand {
  static func remainder(in prompt: String) -> String? {
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.lowercased().hasPrefix("/screen") else { return nil }
    let remainder = text.dropFirst(7)
    guard remainder.isEmpty || remainder.first?.isWhitespace == true else { return nil }
    return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Resolve recognized commands anywhere in the draft, once, at submission.
struct ComposerCommands: Equatable {
  let prompt: String
  let screen: Bool
  let search: Bool
  let snapshot: Bool
  let think: Bool
  let edit: Bool
  let translate: Bool
  /// Applies to this message only, like search.
  let messages: Bool
  /// Find places with Apple Maps (F29): wins over /search.
  let maps: Bool
  /// The whole draft is `/compact` (F35).
  let compact: Bool

  init(_ draft: String) {
    let commands = Set(SlashCommand.tokens(in: draft).map(\.command))
    prompt = SlashCommand.removing(Set(SlashCommand.allCases), from: draft)
    screen = commands.contains(.screen) || commands.contains(.snapshot)
    search = commands.contains(.search)
    snapshot = commands.contains(.snapshot)
    think = commands.contains(.think)
    translate = commands.contains(.translate)
    edit = commands.contains(.edit) && !translate
    messages = commands.contains(.messages)
    maps = commands.contains(.maps)
    compact = commands.contains(.compact)
  }

  var hasPrompt: Bool { !prompt.isEmpty || edit || translate }
  var submissionPrompt: String {
    (think ? "/think " : "") + (maps ? "/maps " : "") + (translate ? "/translate " : edit ? "/edit " : "") + prompt
  }
  var captureDraft: String { (snapshot ? "/snapshot" : "/screen") + (submissionPrompt.isEmpty ? "" : " " + submissionPrompt) }
}

enum ThinkCommand {
  static let guidance = "Think carefully before answering. Check assumptions, compare possible solutions, and verify the result. Return the answer with a concise explanation."

  static func remainder(in prompt: String, command: String = "/think") -> String? {
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.lowercased().hasPrefix(command) else { return nil }
    let rest = text.dropFirst(command.count)
    guard rest.isEmpty || rest.first?.isWhitespace == true else { return nil }
    return rest.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func message(_ prompt: String) -> ChatMessage {
    let enabled = SlashCommand.tokens(in: prompt).contains { $0.command == .think }
    var message = ChatMessage(role: .user, content: enabled ? SlashCommand.removing([.think], from: prompt) : prompt)
    message.extendedThinking = enabled ? true : nil
    return message
  }

  static func enabled(in messages: [ChatMessage]) -> Bool {
    messages.last(where: { $0.role == .user })?.extendedThinking == true
  }

  static func localOutputTokens(_ messages: [ChatMessage]) -> Int {
    enabled(in: messages) ? 2_048 : 512
  }

  /// How many of those a local model may think with, so half are left for the answer.
  static let localThinkingTokens = 1_024
}

extension ThinkCommand {
  /// Whether the typed draft asks for careful reasoning ("think hard", "take your
  /// time", "step by step"), so the composer can infer `/think`. Pass the typed
  /// draft only; quoted and backticked text never matches. Opinions ("what do you
  /// think", "I think") and "think of a name" don't count.
  static func isRequested(by prompt: String) -> Bool {
    isRequested(normalized: WebSearchPolicy.questionText(prompt))
  }

  /// `isRequested(by:)` for text already normalized by `WebSearchPolicy.questionText`.
  static func isRequested(normalized text: String) -> Bool {
    // Every cue below contains one of these, so most drafts stop after one quick scan.
    guard matches(thinkWord, text), !matches(meaningQuestion, text) else { return false }
    return matches(thinkCue, text)
  }

  private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
    pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  // Fixed, tested source literals, never user-provided regexes. Each cue starts with its
  // literal word and checks what came before with a lookbehind, so long drafts stay fast.
  private static let thinkWord = try! NSRegularExpression(pattern:
    #"think|reason|consider|reflect|ponder|mull|careful|take|rush|thorough|step|check|thought|deep|method|slow|meticul|rigorous|deliberat|extra time|analysis"#)
  /// "what does think it over mean".
  private static let meaningQuestion = try! NSRegularExpression(pattern: #"^what (?:does|do)(?: [\w'-]+){1,5} mean[?.!]*$"#)
  /// Thinking said by the person or about others ("I think", "do you think", "how to think").
  private static let notARequest = #"(?<!\b(?:i|i'm|im|i'll|i'd|you|you're|we|we're|they|they're|people|me|want to|need to|have to|going to|how to|how do i|how can i|how do you|how should i) (?:think|reason|consider|reflect|ponder))"#
  private static let thinkCue = try! NSRegularExpression(pattern: [
    // think or reason, then a depth word: "think it over", "think long and hard", "reason through this".
    #"\b(?:think|reason)\b"# + notARequest + #" (?:(?:really|very|long and|it|this|that|things|everything|this one|about (?:it|this|that)(?: one)?|some|a (?:bit|little)|much) )*(?:hard|harder|carefully|deeply|deeper|through|over|longer|more(?! (?:\w+ly|like|as|of)\b)|thoroughly|critically|before (?:answering|replying|responding|you (?:answer|reply|respond)))\b"#,
    // "think about this carefully", "consider this carefully before answering".
    #"\b(?:think|reason|consider|reflect|ponder|deliberate)\b"# + notARequest + #" (?:about |on |over )?(?:[\w']+ ){0,4}?(?:carefully|deeply|hard|thoroughly|before (?:answering|replying|responding|you (?:answer|reply|respond)))\b"#,
    // A polite request isn't an opinion: "can you think this through more carefully", unlike "do you think".
    #"\b(?:can|could|would|will) (?:you|u) (?:please )?(?:think|reason)\b(?: [\w']+){0,4}? (?:hard|harder|carefully|deeply|through|over|longer)\b"#,
    #"\bmull (?:it|this|that) over\b|\bcarefully (?:think|reason|consider|reflect|analy[sz]e|work through|go through|check|review|weigh)\b"#,
    // Effort phrases. "take a while" only as a request: not "it'll take a while" or "take a minute and read this".
    #"\btake(?<!\b(?:it|it'll|will|would|does|did|can|could|should|might|may|usually|always|often|to|i|we|they|people) take) (?:a (?:while|moment|minute|second|beat)|some time|a little time|time)(?= (?:to (?:think|consider|reason|reflect|answer|respond|work|figure)|and (?:think|consider|reason|reflect|answer|respond|explain|work|figure|compare|check)|before|thinking|if (?:you|u) need)\b|[,.;:!]|$)"#,
    #"\btake (?:your|ur) time\b|\btake (?:as long as|all the time) you need\b|\b(?:don't|do not|dont) rush\b|\bno rush\b"#,
    // "be very careful with this one", "be meticulous", but not "be thorough when cleaning a bathroom",
    // which is about the person's task rather than the answer.
    #"\bbe (?:very |extra |really |super |as )?(?:careful|thorough|meticulous|rigorous|precise)\b(?! (?:when|while) \w+ing\b)"#,
    #"\bgo slow(?:ly)?\b|\bslow down and (?:think|check|verify|reason|consider|work)\b|\bverify each step\b|\bultrathink\b"#,
    #"\b(?:use|with|apply) (?:deep|careful|extended|more|step-by-step) (?:reasoning|thinking|thought)\b|\b(?:a|an) (?:thorough|careful|rigorous|in-depth|deep) (?:analysis|review|look|breakdown)\b"#,
    #"\b(?:explain|answer|check|review|analy[sz]e|research|consider|go through|work through|respond)\b.{0,30}\bthoroughly\b|\bthoroughly (?:explain|check|review|analy[sz]e|research|consider|think)\b"#,
    #"\bstep[- ]by[- ]step\b|\b(?:double|triple)[- ]?check (?:your|the \w+|everything|this|it|that|before)\b"#,
    // "give this some serious thought", "put some real thought into this". Not "deep thought" or "some thought experiments".
    #"\b(?:give|put)\b(?: [\w']+){0,3} (?:serious|real|careful|deep|some|more|a lot of) thought\b(?! (?:experiments?|leadership)\b)|\b(?:serious|real|careful|deep|more) thought (?:into|to) (?:this|it|that)\b"#,
    #"\bgo (?:deep|deeper) (?:on|into)\b|\bmethodically\b|\bextended thinking\b|\bspend (?:some |a (?:little |bit of )?|more |extra |a lot of )?time (?:thinking|reasoning|on (?:this|it|that|your answer|the answer))\b"#,
  ].joined(separator: "|"))
}
