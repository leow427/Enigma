import XCTest
@testable import Enigma

final class ScreenRoutingTests: XCTestCase {
  private let ocr = ScreenOCRResult(text: String(repeating: "let answer = 42;\n", count: 5), confidence: 0.9)
  private let local = ScreenModel(id: "text", provider: "local", isLocal: true, capabilities: .textOnly)
  private let cloud = ScreenModel(id: "text", provider: "openai", isLocal: false, capabilities: .textOnly)
  private let vision = ScreenModel(id: "visual", provider: "openai", isLocal: false, capabilities: .textAndVision)
  private let localVision = ScreenModel(id: "offline-visual", provider: "llama.cpp", isLocal: true, capabilities: .textAndVision, visionProjectorPath: "/models/mmproj.gguf")

  func testTextHeavyScreensUseTextModelsWithoutImagePermission() {
    for prompt in ["explain this code", "fix the compiler error", "summarize this document", "solve this equation", "explain this stack trace", "what is the answer to this piece of code?",
                   "is this code right?", "what's left to do here?", "explain this object", "where is the bug in this code?",
                   "what is the square root here?", "what position is the parameter in?", "is the total right"] {
      for mode in ChatMode.allCases {
        let result = ScreenRoutingPolicy.decide(request(prompt, mode: mode))
        XCTAssertEqual(result, .text(mode == .cloud ? cloud : local))
        XCTAssertFalse(result.sendsImage)
      }
    }
  }

  func testVisualIntentOverridesGoodOCRAndLowOCRRequiresVision() {
    for prompt in ["explain the chart", "describe this diagram", "what color is it?", "where is the button?", "fix this visual bug", "describe the photo", "is the layout aligned?", "Which shape is above the circle?", "Are the arrows connected?",
                   "what is on the left?", "what's in the top right corner", "what's to the right of the logo",
                   "how many red squares are there", "what is above the menu?", "summarize the left window",
                   "what's on my left screen?", "what's in the top-right?", "what is left of the logo?", "what's above it?"] {
      XCTAssertTrue(ScreenRoutingPolicy.requiresVision(prompt: prompt, ocr: ocr), prompt)
    }
    XCTAssertFalse(ScreenRoutingPolicy.requiresVision(prompt: "transcribe the text in this chart", ocr: ocr))
    XCTAssertTrue(ScreenRoutingPolicy.requiresVision(prompt: "what is this?", ocr: .empty))
  }

  func testLocalModeNeverRoutesToCloudAcrossPermissionMatrix() {
    for allowed in [false, true] {
      var input = request("describe this chart", mode: .local)
      input.cloudPictures = allowed ? .allowed : .declined
      XCTAssertNil(ScreenRoutingPolicy.decide(input).model)
      input.localText = localVision
      XCTAssertEqual(ScreenRoutingPolicy.decide(input), .vision(localVision))
    }
  }

  func testCloudPermissionAndOfflineFallback() {
    for mode in [ChatMode.auto, .cloud] {
      var input = request("describe the diagram", mode: mode)
      input.cloudText = vision
      input.autoRoute = vision.route
      XCTAssertEqual(ScreenRoutingPolicy.decide(input), .needsCloudPermission)
      input.cloudPictures = .declined
      XCTAssertNil(ScreenRoutingPolicy.decide(input).model)
      input.localText = localVision
      if mode == .auto { XCTAssertEqual(ScreenRoutingPolicy.decide(input), .vision(localVision)) }
      else { XCTAssertNil(ScreenRoutingPolicy.decide(input).model) }
      input.cloudPictures = .allowed
      XCTAssertEqual(ScreenRoutingPolicy.decide(input), .vision(vision))
      input.isOffline = true
      if mode == .auto { XCTAssertEqual(ScreenRoutingPolicy.decide(input), .vision(localVision)) }
      else { XCTAssertNil(ScreenRoutingPolicy.decide(input).model) }
    }
  }

  func testAutoUsesNormalRouterForOCRAndVisualRequestsWithSearchOnAndOff() {
    let model = LocalModel(id: "selected", displayName: "Selected", fileURL: URL(fileURLWithPath: "/tmp/model.gguf"),
      visionConfiguration: LocalVisionConfiguration(projectorURL: URL(fileURLWithPath: "/tmp/mmproj.gguf"),
        serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true")))
    for search in [false, true] {
      for prompt in ["Summarize this text", "Analyze this diagram", "What color is the square?"] {
        let automatic = AutoRouter.decide(.init(webSearchEnabled: search, prompt: prompt,
          contextMessages: [], localModel: model, cloud: .init(provider: .openAI, modelID: "gpt-4o-mini")))
        let cloudModel = CloudModel(id: "gpt-4o-mini", displayName: "Cloud", provider: .openAI).screenModel
        let input = ScreenRoutingPolicy.Request(prompt: prompt, ocr: ocr, mode: .auto,
          localText: model.screenModel, cloudText: cloudModel, autoRoute: automatic.route,
          cloudPictures: .allowed)
        XCTAssertEqual(ScreenRoutingPolicy.decide(input).model?.id, automatic.route?.modelID)
      }
    }
  }

  func testAutoAccountsForScreenshotContextWhenChoosingItsNormalModel() {
    let model = LocalModel(id: "selected", displayName: "Selected", fileURL: URL(fileURLWithPath: "/tmp/model.gguf"),
      visionConfiguration: LocalVisionConfiguration(projectorURL: URL(fileURLWithPath: "/tmp/mmproj.gguf"),
        serverExecutableURL: URL(fileURLWithPath: "/usr/bin/true")))
    let decision = AutoRouter.decide(.init(prompt: "Summarize this", contextMessages: [],
      localModel: model, additionalInputTokens: 8000, cloud: .init(provider: .openAI, modelID: "gpt-4o-mini")))
    XCTAssertEqual(decision.reason, .exceedsLocalContext)
    XCTAssertEqual(decision.route?.modelID, "gpt-4o-mini")
  }

  func testTextOnlyModelsAndMissingProjectorsNeverGetImages() {
    var input = request("describe the chart", mode: .auto)
    input.cloudPictures = .allowed
    input.cloudText = cloud
    input.localText = ScreenModel(id: "fake", provider: "llama.cpp", isLocal: true, capabilities: .textAndVision)
    XCTAssertNil(ScreenRoutingPolicy.decide(input).model)
  }

  func testCapabilitiesAreExplicitAndLegacyLocalModelsStayTextOnly() throws {
    let model = try JSONDecoder().decode(LocalModel.self, from: Data(#"{"id":"vision-in-name","displayName":"Vision","fileURL":"file:///tmp/model.gguf"}"#.utf8))
    XCTAssertFalse(model.supportsVision)
    XCTAssertNil(model.visionProjectorPath)
    XCTAssertTrue(CloudModel(id: "gpt-4o-mini", displayName: "test", provider: .openAI).supportsVision)
    XCTAssertFalse(CloudModel(id: "gpt-future-vision", displayName: "test", provider: .openAI).supportsVision)
  }

  /// The models Enigma picks by default, and every reviewed one, take screenshots.
  func testCurrentCloudModelsTakeImages() {
    func takes(_ provider: CloudProviderID, _ id: String) -> Bool {
      CloudModel(id: id, displayName: id, provider: provider).supportsVision
    }
    for provider in [CloudProviderID.openAI, .anthropic, .gemini] {
      for id in CloudModelCapabilities.reviewedModelIDs(for: provider) { XCTAssertTrue(takes(provider, id), id) }
    }
    for id in ["gpt-5.6-luna", "gpt-5.6-terra", "gpt-5.6-sol", "gpt-5.6", "gpt-6-luna", "gpt-6.2-sol", "gpt-6.3-astra"] {
      XCTAssertTrue(takes(.openAI, id), id)
    }
    // Claude and Gemini go by family (owner, 2026-12-21), so a model works the day it ships.
    for id in ["claude-opus-5-6", "claude-sonnet-7", "claude-haiku-5-5"] { XCTAssertTrue(takes(.anthropic, id), id) }
    for id in ["gemini-3.9-flash", "gemini-3.1-pro-preview", "gemini-flash-latest"] { XCTAssertTrue(takes(.gemini, id), id) }
    for id in ["claude-2.1", "claude-instant-1.2", "gpt-5.6-luna"] { XCTAssertFalse(takes(.anthropic, id), id) }
    for id in ["gemma-3-27b-it", "gemini-2.5-flash-preview-tts", "gemini-embedding-001"] { XCTAssertFalse(takes(.gemini, id), id) }
    // The Free pool runs only its own models, and Apple's is text-only until checked.
    XCTAssertTrue(takes(.free, "gemini-3.6-flash"))
    XCTAssertFalse(takes(.free, "gemini-3.9-flash"))
    XCTAssertFalse(takes(.free, FreeModelCatalog.applePCC))
  }

  func testSubscriptionModelsTakeScreenshotsOnlyWhenAllowedAndImageCapable() throws {
    CodexListedModels.shared.replace(with: [
      CloudModel(id: "gpt-6-sol", displayName: "GPT-6 Sol", provider: .chatGPT, inputModalities: ["text", "image"]),
      CloudModel(id: "gpt-6-text", displayName: "Text", provider: .chatGPT, inputModalities: ["text"]),
    ])
    addTeardownBlock { CodexListedModels.shared.replace(with: []) }
    // Routing builds models from the saved ID alone, so Codex's last list answers for ChatGPT.
    let claude = CloudModel(id: "opus", displayName: "opus", provider: .claudeCode).screenModel
    let codex = CloudModel(id: "gpt-6-sol", displayName: "gpt-6-sol", provider: .chatGPT).screenModel
    let codexText = CloudModel(id: "gpt-6-text", displayName: "gpt-6-text", provider: .chatGPT).screenModel
    XCTAssertTrue(claude.supportsVision)
    XCTAssertTrue(codex.supportsVision)
    XCTAssertFalse(codexText.supportsVision)
    XCTAssertFalse(CloudModel(id: "gpt-unlisted", displayName: "x", provider: .chatGPT).supportsVision)
    XCTAssertFalse(CloudModel(id: "gpt-6-sol", displayName: "x", provider: .chatGPT, inputModalities: ["text"]).supportsVision,
                   "A model's own list entry wins")

    for model in [claude, codex] {
      var input = request("describe the diagram", mode: .cloud)
      input.cloudText = model
      input.cloudPictures = .declined
      XCTAssertEqual(ScreenRoutingPolicy.decide(input), .blocked(ScreenRoutingPolicy.screenshotUploadDisabledMessage),
                     "Cloud screenshots stay off until allowed")
      input.cloudPictures = .allowed
      XCTAssertEqual(ScreenRoutingPolicy.decide(input), .vision(model))
    }
    var textOnly = request("describe the diagram", mode: .cloud)
    textOnly.cloudText = codexText
    textOnly.cloudPictures = .allowed
    XCTAssertNil(ScreenRoutingPolicy.decide(textOnly).model)

    // The request guard applies the same rules just before sending.
    let image = PreparedScreenImage(data: Data([0xFF, 0xD8, 0xFF]), mimeType: "image/jpeg", pixelWidth: 2, pixelHeight: 2)
    for (provider, modelID) in [(CloudProviderID.claudeCode, "sonnet"), (.chatGPT, "gpt-6-sol")] {
      var send = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "What is this?")],
        route: Route(mode: .cloud, providerID: provider.rawValue, modelID: modelID, usesNetwork: true), image: image)
      XCTAssertThrowsError(try ScreenRequestGuard.validateCloud(send)) {
        XCTAssertEqual($0 as? ScreenRequestError, .cloudUploadNotAllowed)
      }
      send.allowsCloudImages = true
      XCTAssertNoThrow(try ScreenRequestGuard.validateCloud(send))
    }
    let textOnlySend = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "What is this?")],
      route: Route(mode: .cloud, providerID: CloudProviderID.chatGPT.rawValue, modelID: "gpt-6-text", usesNetwork: true),
      image: image, allowsCloudImages: true)
    XCTAssertThrowsError(try ScreenRequestGuard.validateCloud(textOnlySend)) {
      XCTAssertEqual($0 as? ScreenRequestError, .textOnlyModel)
    }
  }

  @MainActor
  func testCloudScreenshotPermissionDefaultsOffAndPersistsExplicitAnswer() {
    let defaults = scratchDefaults()
    let settings = ScreenSettings(defaults: defaults)
    XCTAssertFalse(settings.allowCloudScreenshots)
    XCTAssertFalse(settings.hasExplainedCloudPermission)
    settings.answerCloudPermission(allow: false)
    XCTAssertTrue(ScreenSettings(defaults: defaults).hasExplainedCloudPermission)
    XCTAssertFalse(ScreenSettings(defaults: defaults).allowCloudScreenshots)
    settings.answerCloudPermission(allow: true)
    XCTAssertTrue(ScreenSettings(defaults: defaults).allowCloudScreenshots)
    settings.allowCloudScreenshots = false
    XCTAssertFalse(ScreenSettings(defaults: defaults).allowCloudScreenshots)
  }

  /// What earlier versions saved means the same, and a permission nobody was asked for is never allowed.
  @MainActor
  func testSavedPicturePermissionKeepsItsMeaning() {
    let allowed = "screen.allowCloudScreenshots", asked = "screen.hasExplainedCloudPermission"
    let saved: [([String: Bool], CloudPicturePermission)] = [
      ([:], .notAsked), ([allowed: false, asked: false], .notAsked), ([allowed: true], .notAsked),
      ([allowed: true, asked: false], .notAsked), ([asked: true], .declined), ([allowed: false, asked: true], .declined),
      ([allowed: true, asked: true], .allowed),
    ]
    for (values, meaning) in saved {
      let defaults = scratchDefaults()
      for (key, value) in values { defaults.set(value, forKey: key) }
      let settings = ScreenSettings(defaults: defaults)
      XCTAssertEqual(settings.cloudPictures, meaning, "\(values)")
      XCTAssertEqual(settings.sendsPicturesToCloud, meaning == .allowed, "\(values)")
      settings.allowCloudScreenshots = false
      XCTAssertEqual(settings.cloudPictures, meaning == .notAsked ? .notAsked : .declined, "Turned off: \(values)")
      for allow in [true, false] {
        settings.answerCloudPermission(allow: allow)
        // As earlier versions read it.
        XCTAssertEqual(defaults.bool(forKey: allowed), allow)
        XCTAssertTrue(defaults.bool(forKey: asked))
        XCTAssertEqual(ScreenSettings(defaults: defaults).cloudPictures, allow ? .allowed : .declined)
      }
    }
  }

  private func request(_ prompt: String, mode: ChatMode) -> ScreenRoutingPolicy.Request {
    ScreenRoutingPolicy.Request(prompt: prompt, ocr: ocr, mode: mode, localText: local, cloudText: cloud)
  }
}
