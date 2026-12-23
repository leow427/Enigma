import Foundation
import SwiftUI
import XCTest
@testable import Enigma

@MainActor
final class CloudModelSelectionTests: XCTestCase {
  func testMixedDiscoveryNeverDefaultsToAnImageOrEmbeddingModel() async throws {
    let (settings, _, transport) = makeSettings(ids: [
      "dall-e-3", "text-embedding-3-small", "gpt-4o-mini", "gpt-5.6-luna", "gpt-audio",
    ])

    await settings.discoverModels(forceRefresh: true)

    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna")
    XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna", "gpt-4o-mini"])
    XCTAssertEqual(transport.dataRequests.count, 1)
    XCTAssertTrue(transport.streamRequests.isEmpty)
  }

  func testDefaultDoesNotDependOnProviderListOrderOrGPTNamePrefix() async throws {
    let ids = ["gpt-image-2", "gpt-unknown", "gpt-5.6-luna-audio", "gpt-4.1", "gpt-5.6-luna"]
    for offset in ids.indices {
      let shuffled = Array(ids[offset...]) + Array(ids[..<offset])
      let (settings, _, _) = makeSettings(ids: shuffled)
      await settings.discoverModels(forceRefresh: true)
      XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna")
      XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna", "gpt-4.1"])
    }
  }

  func testFallbackPrefersReviewedSmallModelInsteadOfAlphabeticalFirst() async {
    let (settings, _, _) = makeSettings(ids: ["gpt-4.1", "gpt-4o", "gpt-4.1-mini", "gpt-4o-mini"])
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-4.1-mini")
  }

  func testEmptyIncompatibleAndUnknownListsAreSuccessfulConnectionsWithoutDefaults() async {
    for ids in [[], ["dall-e-3", "text-embedding-3-small"], ["gpt-future", "ft:gpt-future:custom"]] {
      let (settings, preferences, transport) = makeSettings(ids: ids)
      await settings.testConnection(to: .openAI)
      XCTAssertEqual(settings.connectionState(for: .openAI), .connected(0))
      XCTAssertTrue(settings.models.isEmpty)
      XCTAssertNil(settings.discoveryError)
      XCTAssertNotNil(settings.modelDiscoveryNotice)
      XCTAssertEqual(settings.selectedModelCompatibility, .unselected)
      XCTAssertEqual(settings.preferredModelID, "")
      XCTAssertEqual(preferences.preferredModel(for: .openAI), "")
      XCTAssertFalse(settings.isConfigured)
      XCTAssertEqual(transport.dataRequests.map(\.httpMethod), ["GET"])
      XCTAssertEqual(transport.dataRequests.first?.url?.path, "/v1/models")
      XCTAssertTrue(transport.streamRequests.isEmpty)
      await settings.loadCachedModels()
      XCTAssertNotNil(settings.modelDiscoveryNotice)
      XCTAssertEqual(settings.preferredModelID, "")
    }
  }

  func testLegacyCacheIsFilteredOnEveryReadWithoutNetworkOrPreferenceReplacement() async throws {
    let root = temporaryDirectory()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    struct Entry: Encodable { let fetchedAt: Date; let models: [CloudModel] }
    struct Archive: Encodable { let providers: [String: Entry] }
    let rawModels = ["dall-e-3", "gpt-audio", "gpt-4o-mini", "gpt-new", "gpt-5.6-luna", "gpt-4o-mini", ""]
      .map { CloudModel(id: $0, displayName: $0, provider: .openAI) }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(Archive(providers: ["openai": Entry(fetchedAt: .now, models: rawModels)]))
      .write(to: root.appending(path: "cloud-models.json"))
    let transport = SelectionTransport(ids: [])
    let catalog = CloudModelCatalog(credentialStore: SelectionCredentials(), transport: transport, cacheDirectory: root)
    let cached = await catalog.cachedModels(for: .openAI)
    let reused = try await catalog.models(for: .openAI)
    XCTAssertEqual(cached?.map(\.id), ["gpt-5.6-luna", "gpt-4o-mini"])
    XCTAssertEqual(reused, cached)
    let (_, preferences, _) = makeSettings(ids: [], selected: "gpt-4o-mini")
    let settings = CloudSettingsModel(
      credentialStore: SelectionCredentials(), catalog: catalog, preferences: preferences, codexAvailable: { false }
    )
    await settings.loadCachedModels()
    XCTAssertEqual(settings.models, reused)
    XCTAssertEqual(settings.preferredModelID, "gpt-4o-mini")
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    XCTAssertTrue(transport.dataRequests.isEmpty)
    XCTAssertTrue(transport.streamRequests.isEmpty)
  }

  func testSupportedSavedSelectionsSurviveRefreshCacheAndReloadEvenWhenNotListed() async {
    for selected in ["gpt-4o-mini", "gpt-4.1-mini-2025-04-14", "gpt-5.6-terra"] {
      let (settings, preferences, _) = makeSettings(ids: ["gpt-5.6-luna"], selected: selected)
      await settings.discoverModels(forceRefresh: true)
      await settings.loadCachedModels()
      await settings.testConnection(to: .openAI)
      XCTAssertEqual(settings.preferredModelID, selected)
      XCTAssertEqual(preferences.preferredModel(for: .openAI), selected)
      XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
      XCTAssertTrue(settings.isConfigured)
      let restored = CloudSettingsModel(
        credentialStore: SelectionCredentials(),
        catalog: CloudModelCatalog(credentialStore: SelectionCredentials(), transport: SelectionTransport(ids: []), cacheDirectory: temporaryDirectory()),
        preferences: preferences, codexAvailable: { false }
      )
      XCTAssertEqual(restored.preferredModelID, selected)
      XCTAssertTrue(restored.isConfigured)
    }
  }

  func testManualSelectionFeedbackAndPersistenceAreIndependentOfDiscovery() async {
    let (settings, preferences, _) = makeSettings(ids: ["gpt-5.6-luna"])
    let cases: [(String, CloudModelCompatibility)] = [
      ("gpt-4o-mini", .compatible),
      ("  gpt-4.1-mini-2025-04-14 \n", .compatible),
      ("text-embedding-3-large", .unsupported),
      ("dall-e-3", .unsupported),
      ("gpt-4o-audio-preview", .unsupported),
      ("gpt-future-model", .unverified),
      ("ft:gpt-4o-mini-2024-07-18:organization:custom:id", .unverified),
    ]
    for (id, expected) in cases {
      settings.preferredModelID = id
      XCTAssertEqual(settings.selectedModelCompatibility, expected, id)
      XCTAssertEqual(settings.isConfigured, expected.allowsSending, id)
      await settings.discoverModels(forceRefresh: true)
      XCTAssertEqual(settings.preferredModelID, id, "Refresh must keep explicit input")
      XCTAssertEqual(preferences.preferredModel(for: .openAI), id.trimmingCharacters(in: .whitespacesAndNewlines))
      XCTAssertEqual(settings.selectedModelCompatibility, expected)
    }
  }

  func testAccountCheckCannotMakeUnsupportedSelectionReadyForChat() async {
    let (settings, preferences, transport) = makeSettings(ids: ["gpt-5.6-luna"], selected: "dall-e-3")
    await settings.testConnection(to: .openAI)
    XCTAssertEqual(settings.connectionState(for: .openAI), .connected(1))
    XCTAssertEqual(settings.selectedModelCompatibility, .unsupported)
    XCTAssertFalse(settings.isConfigured)
    XCTAssertEqual(preferences.preferredModel(for: .openAI), "dall-e-3")
    settings.preferredModelID = "gpt-5.6-luna"
    XCTAssertTrue(settings.isConfigured)
    settings.preferredModelID = "gpt-image-2"
    XCTAssertFalse(settings.isConfigured)
    XCTAssertEqual(settings.connectionState(for: .openAI), .connected(1), "Account reachability is a separate result")
    XCTAssertEqual(transport.dataRequests.count, 1)
    XCTAssertTrue(transport.streamRequests.isEmpty, "Connection testing must never generate a billable response")
  }

  func testAnEmptyTypedIDGoesBackToTheDefault() async {
    let (settings, _, _) = makeSettings(ids: ["gpt-5.6-luna", "gpt-6-luna"], selected: "gpt-5.6-luna")
    await settings.discoverModels(forceRefresh: true)
    settings.useTypedModel("custom")
    XCTAssertEqual(settings.preferredModelID, "custom")
    settings.useTypedModel("  ")
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna")
  }

  /// A field that closes after another account was chosen holds the last account's ID.
  func testAnIDTypedForAnotherAccountIsLeftOut() {
    let (settings, _, _) = makeSettings(ids: ["gpt-5.6-luna"], selected: "gpt-5.6-luna")
    settings.useTypedModel("claude-opus-5-6", for: .anthropic)
    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna")
    settings.useTypedModel("custom", for: .openAI)
    XCTAssertEqual(settings.preferredModelID, "custom")
  }

  func testANewKeyForgetsTheOldKeysModels() async throws {
    let (settings, _, _) = makeSettings(ids: ["gpt-6-luna"])
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models.map(\.id), ["gpt-6-luna"])
    try settings.saveAPIKey("another", for: .anthropic)
    XCTAssertFalse(settings.models.isEmpty, "Another provider's key")
    try settings.saveAPIKey("another", for: .openAI)
    XCTAssertTrue(settings.models.isEmpty)
    XCTAssertFalse(settings.hasLoadedModelList)
    await settings.loadCachedModels()
    XCTAssertTrue(settings.models.isEmpty, "The saved list was the old key's too")
  }

  /// Views ask on every redraw, and each answer was a Keychain query.
  func testWhetherThereIsAKeyIsAskedOnce() throws {
    let credentials = CountingCredentials()
    let center = NotificationCenter()
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: SelectionTransport(ids: []), cacheDirectory: temporaryDirectory()),
      preferences: makeSettings(ids: []).1, codexAvailable: { false }, notificationCenter: center)
    let start = credentials.checks
    credentials.fails = true
    XCTAssertFalse(settings.hasAPIKey(for: .openAI))
    credentials.fails = false
    for _ in 0..<3 { XCTAssertFalse(settings.hasAPIKey(for: .openAI)) }
    XCTAssertEqual(credentials.checks - start, 2, "A failed check isn't an answer")
    try settings.saveAPIKey("key", for: .openAI)
    XCTAssertTrue(settings.hasAPIKey(for: .openAI))
    credentials.key = nil
    XCTAssertTrue(settings.hasAPIKey(for: .openAI))
    center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    XCTAssertFalse(settings.hasAPIKey(for: .openAI), "Removed in Keychain Access")
  }

  /// Whether there is a key isn't published itself, so views learn of a change from what is.
  func testSavingAndRemovingAKeyRedrawsEvenForAProviderNotInUse() throws {
    let credentials = ScreenTestCredentialStore()
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: SelectionTransport(ids: []), cacheDirectory: temporaryDirectory()),
      preferences: makeSettings(ids: []).1, codexAvailable: { false })
    XCTAssertEqual(settings.preferredProvider, .openAI)
    var redraws = 0
    let observer = settings.objectWillChange.sink { redraws += 1 }
    defer { observer.cancel() }
    for provider in [CloudProviderID.openAI, .anthropic, .gemini] {
      redraws = 0
      try settings.saveAPIKey("test-only-key", for: provider)
      XCTAssertGreaterThan(redraws, 0, "Saving \(provider)")
      redraws = 0
      try settings.removeAPIKey(for: provider)
      XCTAssertGreaterThan(redraws, 0, "Removing \(provider)")
    }
  }

  /// Every row that can remove a key, drawn without and then with one. The window is never shown.
  func testRemoveIsOfferedOnlyForASavedKey() async throws {
    let suite = "CloudModelSelectionTests.\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    let credentials = ScreenTestCredentialStore()
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: SelectionTransport(ids: []), cacheDirectory: temporaryDirectory()),
      preferences: makeSettings(ids: []).1, codexAvailable: { false })
    let search = WebSearchSettings(credentials: SearchKey(), defaults: defaults)
    let rows = VStack {
      ForEach([CloudProviderID.openAI, .anthropic, .gemini]) { APIKeyRow(settings: settings, provider: $0) }
      FreeModelsConnectionControls(settings: settings)
      FreeModelsConnectionControls(settings: settings).environment(\.enigmaSettingsStyle, true)
        .environment(\.settingsOpenRow, .constant(.freeModels))
      WebSearchSettingsSection(settings: search)
    }
    let view = NSHostingView(rootView: rows.enigmaTheme(.paper)
      .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
      .transaction { $0.disablesAnimations = true })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 2_000), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    func shown(_ prefix: String) -> [String] {
      func search(_ node: NSView) -> [String] {
        if node is TestControlMarker.Marker { return [node.identifier?.rawValue ?? ""] }
        return node.subviews.flatMap(search)
      }
      return search(view).filter { $0.hasPrefix(prefix) }.sorted()
    }
    let names = [CloudProviderID.openAI, .anthropic, .gemini].map(\.displayName)
    let adds = (["Add Brave key"] + names.map { "Add \($0) API key" }).sorted()
    let removes = (["Remove Brave key", "Remove Gemini key", "Remove Gemini key"] + names.map { "Remove \($0) API key" }).sorted()

    try await waitForUI("the rows", in: view) { shown("Add ") == adds }
    XCTAssertEqual(shown("Remove "), [], "Nothing to remove")
    for provider in [CloudProviderID.openAI, .anthropic, .gemini] { try settings.saveAPIKey("test-only-key", for: provider) }
    try search.saveAPIKey("test-only-key")
    try await waitForUI("a Remove for each key", in: view) { shown("Remove ") == removes }
    for provider in [CloudProviderID.openAI, .anthropic, .gemini] { try settings.removeAPIKey(for: provider) }
    try search.removeAPIKey()
    try await waitForUI("no Remove again", in: view) { shown("Remove ").isEmpty }
  }

  /// The picker lists every connected provider from the lists on this Mac, and a pick moves to it.
  func testThePickerListsEveryConnectedProvidersSavedModels() async throws {
    let directory = temporaryDirectory()
    let credentials = MemoryCredentials()
    try credentials.setAPIKey("test-key", for: .openAI)
    let saved = CloudModelCatalog(credentialStore: credentials, transport: SelectionTransport(ids: ["gpt-5.6-luna"]), cacheDirectory: directory)
    _ = try await saved.models(for: .openAI)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: "PickerModels-\(UUID())"))
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: OfflineTransport(), cacheDirectory: directory),
      preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false })
    settings.preferredProvider = .anthropic
    await settings.loadPickerModels()
    XCTAssertEqual(settings.pickerModels.map(\.0), [.openAI], "Anthropic has no key")
    XCTAssertEqual(settings.pickerModels.first?.1.map(\.id), ["gpt-5.6-luna"])
    settings.chooseModel("gpt-5.6-luna", from: .openAI)
    XCTAssertEqual(settings.preferredProvider, .openAI)
    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna")
    XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna"], "The list it was picked from stays")
    settings.useTypedModel("typed")
    settings.chooseModel("typed", from: .openAI)
    settings.chooseModel("gpt-5.6-luna", from: .openAI)
    try settings.saveAPIKey("test-key", for: .gemini)
    await settings.loadPickerModels()
    XCTAssertEqual(settings.pickerModels.map(\.0), [.openAI, .free], "A Gemini key also brings the free models; Gemini has no list yet")
  }

  func testCompatibilityDoesNotClaimCredentialAccess() {
    let (_, preferences, _) = makeSettings(ids: [], selected: "gpt-5.6-luna")
    let credentials = SelectionCredentials(key: nil)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: SelectionTransport(ids: []), cacheDirectory: temporaryDirectory()),
      preferences: preferences, codexAvailable: { false }
    )
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    XCTAssertFalse(settings.hasCloudAccess(for: .openAI))
    XCTAssertFalse(settings.isConfigured)
  }

  func testUnknownModelsAndUnreviewedSnapshotsAreNeverCertifiedByName() {
    for id in ["gpt-5.6-luna-2099-01-01", "gpt-4o-mini-custom", "GPT-4o-mini", "gpt-future", "ft:gpt-4o-mini:custom"] {
      XCTAssertEqual(CloudModelCapabilities.compatibility(provider: .openAI, modelID: id), .unverified)
      XCTAssertEqual(ModelContextPolicy.cloud(provider: .openAI, modelID: id).contextWindow, 262_144)
    }
    XCTAssertEqual(CloudModelCapabilities.compatibility(provider: .openAI, modelID: " \n "), .unselected)
    XCTAssertEqual(CloudModelCapabilities.compatibility(provider: .anthropic, modelID: "gpt-5.6-luna"), .unverified)
    XCTAssertEqual(ModelContextPolicy.cloud(provider: .anthropic, modelID: "gpt-5.6-luna").contextWindow, 262_144)
    XCTAssertEqual(CloudModelCapabilities.compatibility(provider: .chatGPT, modelID: "gpt-5.6"), .unverified)
  }

  func testReviewedSnapshotCanBeSelectedWithoutItsAlias() async {
    let (settings, _, _) = makeSettings(ids: ["gpt-image-2", "gpt-4o-mini-2024-07-18"])
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-4o-mini-2024-07-18")
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    XCTAssertTrue(settings.isConfigured)
  }

  func testEmptyDuplicateAndWrongProviderCacheEntriesCannotBecomeDefaults() {
    let entries = [
      CloudModel(id: "", displayName: "Empty", provider: .openAI),
      CloudModel(id: " \n", displayName: "Whitespace", provider: .openAI),
      CloudModel(id: "gpt-5.6-luna", displayName: "Wrong provider", provider: .anthropic),
      CloudModel(id: "gpt-4o-mini", displayName: "First", provider: .openAI),
      CloudModel(id: "gpt-4o-mini", displayName: "Duplicate", provider: .openAI),
    ]
    XCTAssertEqual(CloudModelCapabilities.chatModels(entries, for: .openAI), [entries[3]])
  }

  func testCompatibleAndUnknownManualModelsStillReachResponsesWithBoundedRequests() async throws {
    for id in ["gpt-4o-mini-2024-07-18", "gpt-5.6", "ft:gpt-4o-mini-2024-07-18:custom"] {
      let transport = SelectionTransport(ids: [])
      let client = OpenAIResponsesClient(credentialStore: SelectionCredentials(), transport: transport)
      var events: [ChatEvent] = []
      for try await event in client.stream(request(modelID: id)) { events.append(event) }
      XCTAssertEqual(events, [.completed])
      let sent = try XCTUnwrap(transport.streamRequests.first)
      XCTAssertEqual(sent.url?.path, "/v1/responses")
      let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(sent.httpBody)) as? [String: Any])
      XCTAssertEqual(body["model"] as? String, id)
      let limits = ["gpt-4o-mini-2024-07-18": 16_384, "gpt-5.6": 32_000]
      XCTAssertEqual(body["max_output_tokens"] as? Int, limits[id] ?? 4_096, id)
      XCTAssertEqual(body["store"] as? Bool, false)
      XCTAssertEqual(body["stream"] as? Bool, true)
      XCTAssertTrue(transport.dataRequests.isEmpty)
    }
  }

  func testUnsupportedModelsFailAtRequestBoundaryBeforeAnyNetwork() async {
    let transport = SelectionTransport(ids: [])
    let client = OpenAIResponsesClient(credentialStore: SelectionCredentials(), transport: transport)
    for id in ["dall-e-3", "gpt-image-2", "text-embedding-3-small", "gpt-audio", "gpt-4o-mini-realtime-preview", "whisper-1", "sora-2", "omni-moderation-latest"] {
      do {
        for try await _ in client.stream(request(modelID: id)) {}
        XCTFail("Unsupported model was sent: \(id)")
      } catch {
        XCTAssertEqual(error as? CloudProviderError, .unsupportedModel(.openAI, modelID: id))
      }
    }
    XCTAssertTrue(transport.streamRequests.isEmpty)
    XCTAssertTrue(transport.dataRequests.isEmpty)
  }

  func testRejectedUnsupportedModelPreservesDraftAndTranscript() throws {
    let root = temporaryDirectory()
    let store = ChatSessionStore(applicationSupportDirectory: root)
    try store.save([ChatSession(messages: [
      ChatMessage(role: .user, content: "Earlier question"),
      ChatMessage(role: .assistant, content: "Earlier answer"),
    ])])
    let baseline = store.load()
    let transport = SelectionTransport(ids: [])
    let viewModel = LocalChatViewModel(
      engine: LocalModelLibrary(installationStore: LocalModelInstallationStore(modelsDirectory: root.appending(path: "models"))),
      cloudProviders: CloudProviderRegistry(credentialStore: SelectionCredentials(), transport: transport),
      sessionStore: store
    )
    viewModel.selectSession(id: baseline[0].id)
    let original = "  Keep my exact draft.\n"
    var draft = original
    viewModel.submitCloud(draft, provider: .openAI, modelID: "dall-e-3", onAccepted: { draft = "" })
    XCTAssertEqual(draft, original)
    XCTAssertEqual(viewModel.messages, baseline[0].messages)
    XCTAssertEqual(store.load(), baseline)
    XCTAssertFalse(viewModel.isBusy)
    XCTAssertNil(viewModel.activeRequest)
    guard case .failed(let message) = viewModel.state else { return XCTFail("Expected an actionable rejection") }
    XCTAssertTrue(message.contains("Choose a compatible model"))
    XCTAssertTrue(transport.streamRequests.isEmpty)
  }

  func testSelectionChangedDuringAccountCheckIsPreserved() async {
    let started = expectation(description: "Model-list request started")
    let gate = SelectionResponseGate()
    let (settings, preferences, _) = makeSettings(ids: [], dataHandler: { _ in
      started.fulfill()
      return await gate.response()
    })
    let check = Task { await settings.testConnection(to: .openAI) }
    await fulfillment(of: [started], timeout: 2)
    settings.preferredModelID = "my-manual-model"
    await gate.release(models: ["gpt-5.6-luna"])
    await check.value
    XCTAssertEqual(settings.preferredModelID, "my-manual-model")
    XCTAssertEqual(preferences.preferredModel(for: .openAI), "my-manual-model")
    XCTAssertEqual(settings.selectedModelCompatibility, .unverified)
    XCTAssertTrue(settings.isConfigured)
    // The model menu has a row for it, though the provider doesn't list it.
    let choices = ModeAndModelMenu.clouds(in: settings).first { $0.provider == .openAI }?.models ?? []
    XCTAssertEqual(choices.last?.id, "my-manual-model")
    XCTAssertEqual(choices.last?.detail, "typed by hand · unverified")
    XCTAssertEqual(choices.map(\.id).dropLast(), settings.models.map(\.id)[...])
    XCTAssertFalse(choices.dropLast().contains(where: \.isUnverified))
  }

  func testProviderChangeDuringDiscoveryDoesNotReplaceOtherProvidersPreference() async {
    let started = expectation(description: "OpenAI model-list request started")
    let gate = SelectionResponseGate()
    let (settings, preferences, _) = makeSettings(ids: [], selected: "gpt-4o-mini", dataHandler: { _ in
      started.fulfill()
      return await gate.response()
    })
    preferences.setPreferredModel("claude-manual", for: .anthropic)
    let discovery = Task { await settings.discoverModels(forceRefresh: true) }
    await fulfillment(of: [started], timeout: 2)
    settings.preferredProvider = .anthropic
    await gate.release(models: ["gpt-5.6-luna"])
    await discovery.value
    XCTAssertEqual(settings.preferredProvider, .anthropic)
    XCTAssertEqual(settings.preferredModelID, "claude-manual")
    XCTAssertTrue(settings.models.isEmpty)
    settings.preferredProvider = .openAI
    await settings.loadCachedModels()
    XCTAssertEqual(settings.preferredModelID, "gpt-4o-mini")
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
  }

  func testAFailedRefreshKeepsTheListAndARejectedKeyClearsIt() async {
    let answers = AnswerQueue([.success(#"{"data":[{"id":"gpt-5.6-luna"}]}"#), .failure(URLError(.notConnectedToInternet)),
                               .failure(CloudProviderError.authenticationFailed(.openAI))])
    let (settings, _, _) = makeSettings(ids: [], dataHandler: { _ in try answers.next() })
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna"])
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna"])
    XCTAssertEqual(settings.discoveryError, CloudProviderError.offline.localizedDescription)
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models, [])
    XCTAssertNotNil(settings.discoveryError)
  }

  func testAnOldListIsShownWhenTheRefreshFails() async throws {
    let directory = temporaryDirectory()
    let online = CloudModelCatalog(credentialStore: SelectionCredentials(), transport: SelectionTransport(ids: ["gpt-5.6-luna"]),
                                   cacheDirectory: directory)
    _ = try await online.models(for: .openAI, now: .now.addingTimeInterval(-40 * 86_400))
    let preferences = CloudPreferencesStore(defaults: UserDefaults(suiteName: "CloudModelSelectionTests.\(UUID())")!)
    preferences.setPreferredProvider(.openAI)
    let settings = CloudSettingsModel(credentialStore: SelectionCredentials(),
      catalog: CloudModelCatalog(credentialStore: SelectionCredentials(), transport: OfflineTransport(), cacheDirectory: directory),
      preferences: preferences, codexAvailable: { false })
    await settings.discoverModels()
    XCTAssertEqual(settings.models.map(\.id), ["gpt-5.6-luna"])
    XCTAssertEqual(settings.discoveryError, CloudProviderError.offline.localizedDescription)
  }

  func testAFetchedListSurvivesACacheThatCannotBeWritten() async throws {
    let file = temporaryDirectory()
    try Data().write(to: file)
    let catalog = CloudModelCatalog(credentialStore: SelectionCredentials(), transport: SelectionTransport(ids: ["gpt-5.6-luna"]),
                                    cacheDirectory: file.appending(path: "inside-a-file"))
    let models = try await catalog.models(for: .openAI)
    XCTAssertEqual(models.map(\.id), ["gpt-5.6-luna"])
  }

  func testGeminiListsOnlyTextModelsAndSaysWhenItsReplyIsUnreadable() async throws {
    let names = ["gemini-3.6-flash", "gemini-3-pro-image", "gemini-2.5-flash-preview-tts", "gemini-live-2.5-flash", "gemini-2.5-flash-live-001"]
    let models = names.map { #"{"name":"models/\#($0)","supportedGenerationMethods":["generateContent"]}"# }.joined(separator: ",")
    let answers = AnswerQueue([.success(#"{"models":[\#(models)]}"#), .success("not-json")])
    let catalog = CloudModelCatalog(credentialStore: SelectionCredentials(),
      transport: SelectionTransport(ids: [], dataHandler: { _ in try answers.next() }), cacheDirectory: temporaryDirectory())
    let listed = try await catalog.models(for: .gemini, forceRefresh: true)
    XCTAssertEqual(listed.map(\.id), ["gemini-3.6-flash"])
    do {
      _ = try await catalog.models(for: .gemini, forceRefresh: true)
      XCTFail("Expected an error")
    } catch { XCTAssertEqual(error as? CloudProviderError, .invalidResponse) }
  }

  func testDiscoveryFailuresKeepManualChoiceAndDoNotCertifyCompatibility() async {
    let responses = [
      CloudDataResponse(data: Data("{\"error\":{\"message\":\"Denied\"}}".utf8), statusCode: 401),
      CloudDataResponse(data: Data("not-json".utf8), statusCode: 200),
    ]
    for response in responses {
      let (settings, preferences, transport) = makeSettings(ids: [], selected: "manual-id", dataHandler: { _ in response })
      await settings.discoverModels(forceRefresh: true)
      XCTAssertNotNil(settings.discoveryError)
      XCTAssertNil(settings.modelDiscoveryNotice)
      await settings.testConnection(to: .openAI)
      guard case .failed = settings.connectionState(for: .openAI) else { return XCTFail("Expected connection failure") }
      XCTAssertEqual(settings.preferredModelID, "manual-id")
      XCTAssertEqual(preferences.preferredModel(for: .openAI), "manual-id")
      XCTAssertEqual(settings.selectedModelCompatibility, .unverified)
      XCTAssertTrue(transport.streamRequests.isEmpty)
    }
  }

  func testAnthropicDiscoveryRetainsProviderOrderAndManualChoices() async {
    let (settings, preferences, _) = makeSettings(ids: ["claude-newer", "claude-older"])
    settings.preferredProvider = .anthropic
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.models.map(\.id), ["claude-newer", "claude-older"])
    XCTAssertEqual(settings.preferredModelID, "claude-newer")
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    settings.preferredModelID = "claude-manual"
    await settings.testConnection(to: .anthropic)
    XCTAssertEqual(settings.preferredModelID, "claude-manual")
    XCTAssertEqual(preferences.preferredModel(for: .anthropic), "claude-manual")
    XCTAssertEqual(settings.selectedModelCompatibility, .unverified)
    XCTAssertTrue(settings.isConfigured)
  }

  func testReviewedModelsUseSharedContextLimitsAtRequestBoundaries() throws {
    for (id, window) in [
      ("gpt-4o-mini-2024-07-18", 128_000), ("gpt-4.1-mini", 1_047_576),
      ("gpt-5.4-mini", 400_000), ("gpt-5.6", 1_050_000),
    ] {
      let model = CloudModel(id: id, displayName: id, provider: .openAI)
      let budget = ModelContextPolicy.cloud(provider: model.provider, modelID: model.id)
      // Reviewed windows below the 256K minimum are raised to it (owner, 2026-11-03).
      XCTAssertEqual(budget.contextWindow, max(window, 262_144))
      XCTAssertEqual(budget.outputTokens, 4_096)
      XCTAssertEqual(budget.overheadTokens, 512)
      // F35: about three serialized bytes a token, after Enigma's own system prompt.
      let wrapper = try CloudContext.encodedMessages([ChatMessage(role: .user, content: "x")]).count - 1
      let maximum = 3 * (try CloudContext.prepare(request(modelID: id)).budget.availableInputTokens) - wrapper
      for length in [maximum - 1, maximum] {
        let prepared = try CloudContext.prepare(request(modelID: id, prompt: String(repeating: "x", count: length)))
        XCTAssertLessThanOrEqual(prepared.inputTokenCount + budget.outputTokens + budget.overheadTokens, window)
      }
      XCTAssertThrowsError(try CloudContext.prepare(request(modelID: id, prompt: String(repeating: "x", count: maximum + 1))))
    }
  }

  // MARK: Following the newest version (owner, 2026-12-21)

  private func models(_ ids: [String], _ provider: CloudProviderID) -> [CloudModel] {
    ids.map { CloudModel(id: $0, displayName: $0.uppercased(), provider: provider) }
  }

  private func store() -> CloudPreferencesStore {
    let suite = "CloudModelSelectionTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return CloudPreferencesStore(defaults: defaults)
  }

  func testTheNewestVersionStaysInItsLine() {
    let cases: [(CloudProviderID, String, [String], String?)] = [
      (.openAI, "gpt-5.6-luna", ["gpt-7-sol", "gpt-6-luna", "gpt-5.6-luna"], "gpt-6-luna"),
      (.openAI, "gpt-5.9-luna", ["gpt-5.10-luna", "gpt-5.9-luna"], "gpt-5.10-luna"),
      (.openAI, "gpt-6-luna", ["gpt-5.6-luna", "gpt-6-luna-preview", "gpt-7-luna-2027-01-02"], nil),
      (.openAI, "gpt-5.4-mini-2026-03-17", ["gpt-6-mini"], nil),
      (.openAI, "gpt-4o-mini", ["gpt-5.4-mini"], nil),
      (.chatGPT, "gpt-6-sol", ["gpt-6.2-sol", "gpt-6.3-astra"], "gpt-6.2-sol"),
      (.anthropic, "claude-opus-4-8", ["claude-sonnet-6", "claude-opus-5", "claude-opus-5-6"], "claude-opus-5-6"),
      (.anthropic, "claude-haiku-4-5", ["claude-haiku-4-5-20251001"], nil),
      (.gemini, "gemini-2.5-flash", ["gemini-3.8-flash", "gemini-4-flash-lite", "gemini-4-pro", "gemini-4-flash-preview"], "gemini-3.8-flash"),
      (.gemini, "gemini-2.5-flash-lite", ["gemini-3.8-flash", "gemini-3.5-flash-lite"], "gemini-3.5-flash-lite"),
      (.claudeCode, "opus", ["claude-opus-5-6"], nil),
    ]
    for (provider, id, listed, expected) in cases {
      XCTAssertEqual(CloudModelLine.newest(of: id, provider: provider, in: listed), expected, id)
    }
  }

  func testANewVersionInheritsItsLinesLimitsAndSupport() {
    let newer = CloudModelCapabilities.metadata(provider: .openAI, modelID: "gpt-7-luna")
    XCTAssertEqual(newer?.contextWindow, 1_050_000)
    XCTAssertTrue(CloudModelCapabilities.takesImages(provider: .openAI, modelID: "gpt-7-luna"))
    XCTAssertTrue(CloudModelCapabilities.supportsNativeTools(provider: .openAI, modelID: "gpt-7-luna"))
    XCTAssertEqual(CloudModelCapabilities.metadata(provider: .anthropic, modelID: "claude-haiku-6")?.contextWindow, 1_000_000,
                   "From Haiku 5.5, not 4.5")
    XCTAssertEqual(CloudModelCapabilities.metadata(provider: .gemini, modelID: "gemini-4-flash")?.contextWindow, 1_048_576)
    for id in ["gpt-7-nova", "gpt-5.5-luna", "gpt-7", "gpt-7-luna-preview"] {
      XCTAssertNil(CloudModelCapabilities.metadata(provider: .openAI, modelID: id), id)
    }
    XCTAssertEqual(CloudModelCapabilities.chatModels(models(["gpt-7-nova", "gpt-7-luna", "gpt-5.6-luna", "gpt-8-luna", "gpt-6.4-sol"], .openAI),
                                                     for: .openAI).map(\.id), ["gpt-8-luna", "gpt-7-luna", "gpt-5.6-luna", "gpt-6.4-sol"])
  }

  func testAChoiceFollowsItsLineAndATypedIDStays() async {
    let (settings, preferences, _) = makeSettings(ids: ["gpt-6-luna", "gpt-5.6-luna", "gpt-6.2-sol"], selected: "gpt-5.6-luna")
    await settings.refreshModelsQuietly(for: .openAI)
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna")
    XCTAssertEqual(preferences.chosenModel(for: .openAI), "gpt-6-luna")

    settings.useTypedModel(" gpt-5.6-luna ")
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna", "Typed by hand")
    settings.chooseModel("gpt-5.6-luna")
    await settings.testConnection(to: .openAI)
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna", "Picked from the list")
  }

  func testTheDefaultIsTheNewestVersionAndOfflineKeepsTheChoice() async {
    let (settings, _, _) = makeSettings(ids: ["gpt-5.6-luna", "gpt-6-luna"])
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna")
    let (offline, preferences, _) = makeSettings(ids: [], selected: "gpt-5.6-luna", dataHandler: { _ in throw URLError(.notConnectedToInternet) })
    let succeeded = await offline.refreshModelsQuietly(for: .openAI)
    XCTAssertFalse(succeeded, "Tried again in an hour")
    XCTAssertEqual(offline.preferredModelID, "gpt-5.6-luna")
    XCTAssertNil(preferences.modelMove(for: .openAI))
    let (refused, _, _) = makeSettings(ids: [], selected: "gpt-5.6-luna",
                                       dataHandler: { _ in CloudDataResponse(data: Data(), statusCode: 401) })
    let settled = await refused.refreshModelsQuietly(for: .openAI)
    XCTAssertTrue(settled, "A bad key needs the person, not another try")
  }

  func testAMoveIsSaidOnce() {
    let store = store()
    store.setPreferredModel("claude-opus-5", for: .anthropic)
    XCTAssertTrue(store.followNewest(for: .anthropic, in: models(["claude-opus-5", "claude-opus-5-6"], .anthropic)))
    func route(_ id: String) -> Route { Route(mode: .cloud, providerID: "anthropic", modelID: id, usesNetwork: true) }
    XCTAssertNil(store.takeMoveNotice(for: route("claude-opus-5")), "A request on the earlier model says nothing")
    XCTAssertEqual(store.takeMoveNotice(for: route("claude-opus-5-6")),
                   "Now using CLAUDE-OPUS-5-6, the newest version of CLAUDE-OPUS-5.")
    XCTAssertNil(store.takeMoveNotice(for: route("claude-opus-5-6")))
    XCTAssertNotNil(store.modelMove(for: .anthropic), "Kept until the model has answered")
    store.confirmMove(for: .anthropic, to: "claude-opus-5-6")
    XCTAssertNil(store.modelMove(for: .anthropic))
  }

  func testARefusedVersionGoesBackAndAnswersOnce() async throws {
    let refusals: [Error] = [CloudProviderError.requestFailed(statusCode: 404, message: "not found"),
                             CloudProviderError.requestFailed(statusCode: 403, message: "No access to this model"),
                             CloudProviderError.requestFailed(statusCode: 400, message: "Your organization must be verified"),
                             CloudProviderError.unsupportedModel(.openAI, modelID: "gpt-6-luna"), CodexError.refused("Not supported")]
    for refusal in refusals {
      let store = store()
      store.setPreferredModel("gpt-5.6-luna", for: .openAI)
      let listed = models(["gpt-5.6-luna", "gpt-6-luna"], .openAI)
      store.followNewest(for: .openAI, in: listed)
      let base = RefusingProvider(refused: "gpt-6-luna", error: refusal)
      let provider = NewestModelProvider.wrapping(base, for: .openAI, preferences: store)
      var events: [ChatEvent] = []
      for try await event in provider.stream(request(modelID: "gpt-6-luna")) { events.append(event) }
      XCTAssertEqual(base.models, ["gpt-6-luna", "gpt-5.6-luna"])
      XCTAssertEqual(events, [.activity(.notice("Answered with GPT-5.6-LUNA, because GPT-6-LUNA didn't work.")),
                              .activity(.answeredBy("GPT-5.6-LUNA")), .token("Hi"), .completed])
      XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-5.6-luna")
      XCTAssertFalse(store.followNewest(for: .openAI, in: listed), "Not again today")

      // What the same turn asks next still names the refused model.
      events = []
      for try await event in NewestModelProvider.wrapping(base, for: .openAI, preferences: store).stream(request(modelID: "gpt-6-luna")) {
        events.append(event)
      }
      XCTAssertEqual(base.models, ["gpt-6-luna", "gpt-5.6-luna", "gpt-5.6-luna"])
      XCTAssertEqual(events, [.activity(.answeredBy("GPT-5.6-LUNA")), .token("Hi"), .completed])
    }
  }

  func testRefusedVersionsAreTriedAgainAtTheNextDailyRefresh() {
    let store = store(), now = Date()
    let listed = models(["gpt-6-luna", "gpt-7-luna"], .openAI)
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    store.forgetRefusedMoves(now: now)
    for (id, next) in [("gpt-7-luna", "gpt-6-luna"), ("gpt-6-luna", "gpt-5.6-luna")] {
      XCTAssertTrue(store.followNewest(for: .openAI, in: listed))
      XCTAssertEqual(store.chosenModel(for: .openAI), id)
      store.undoMove(for: .openAI, to: id)
      XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-5.6-luna", "Then \(next)")
    }
    store.forgetRefusedMoves(now: now.addingTimeInterval(3_600))
    XCTAssertFalse(store.followNewest(for: .openAI, in: listed), "A failed refresh's retry isn't a new day")
    store.forgetRefusedMoves(now: now.addingTimeInterval(24 * 3_600))
    XCTAssertTrue(store.followNewest(for: .openAI, in: listed))

    store.undoMove(for: .openAI, to: "gpt-7-luna")
    store.setPreferredModel("gpt-7-luna", for: .openAI)
    XCTAssertEqual(store.refusedMoves(for: .openAI), [], "Choosing it tries it again")
  }

  func testAnEarlierVersionThatFailsTooKeepsTheMove() async {
    let store = store()
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    store.followNewest(for: .openAI, in: models(["gpt-6-luna"], .openAI))
    let base = RefusingProvider(refused: nil, error: CloudProviderError.requestFailed(statusCode: 400, message: "Bad image"))
    do {
      for try await _ in NewestModelProvider.wrapping(base, for: .openAI, preferences: store).stream(request(modelID: "gpt-6-luna")) {}
      XCTFail("Expected the failure")
    } catch {}
    XCTAssertEqual(base.models, ["gpt-6-luna", "gpt-5.6-luna"])
    XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-6-luna", "It wasn't the model")
  }

  func testAToolThatRanIsNotRunAgain() async {
    let store = store()
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    store.followNewest(for: .openAI, in: models(["gpt-6-luna"], .openAI))
    let base = RefusingProvider(refused: "gpt-6-luna", error: CloudProviderError.requestFailed(statusCode: 400, message: nil))
    let toolbox = CountingToolbox()
    guard let provider = NewestModelProvider.wrapping(base, for: .openAI, preferences: store) as? any ToolCallingChatProvider else {
      return XCTFail("Tools are lost")
    }
    do {
      for try await _ in provider.stream(request(modelID: "gpt-6-luna"), toolbox: toolbox) {}
      XCTFail("Expected the failure")
    } catch {}
    XCTAssertEqual(base.models, ["gpt-6-luna"])
    XCTAssertEqual(toolbox.calls, 1)
    XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-6-luna")
  }

  func testOnlyAnErrorAboutTheModelIsARefusal() {
    let others: [Error] = [
      CloudProviderError.providerMessage("Rate limit reached for gpt-6-luna"), CloudProviderError.rateLimited(.openAI),
      CloudProviderError.offline, CloudProviderError.timedOut, CloudProviderError.outOfCredit(.openAI),
      CloudProviderError.authenticationFailed(.openAI), CloudProviderError.requestFailed(statusCode: 500, message: "gpt-6-luna"),
      URLError(.serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://x/gpt-6-luna"]),
      CodexError.server("You've hit your usage limit for gpt-6-luna"),
    ]
    for error in others { XCTAssertFalse(NewestModelProvider.refuses(error), "\(error)") }

    func codex(_ kind: CodexValue, _ message: String) -> Bool {
      CodexSubscriptionClient.isRefusal(.object(["message": .string(message), "codexErrorInfo": kind]), modelID: "gpt-6-luna")
    }
    XCTAssertTrue(codex(.string("modelNotFound"), "Not found"), "Codex 0.165 and later")
    XCTAssertTrue(codex(.string("badRequest"), "Not supported"))
    XCTAssertTrue(codex(.object(["httpConnectionFailed": .object(["httpStatusCode": .number(404)])]), "Not found"))
    XCTAssertTrue(codex(.string("other"), "gpt-6-luna isn't supported"))
    XCTAssertTrue(codex(.null, "gpt-6-luna isn't supported"))
    XCTAssertFalse(codex(.string("other"), "Something else"))
    XCTAssertFalse(codex(.string("usageLimitExceeded"), "Usage limit for gpt-6-luna"))
    XCTAssertFalse(codex(.object(["httpConnectionFailed": .object(["httpStatusCode": .number(503)])]), "gpt-6-luna is busy"))
  }

  /// The newest may be listed and still not be allowed for this account.
  func testADefaultModelRemembersTheOneToGoBackTo() async {
    let (settings, preferences, _) = makeSettings(ids: ["gpt-5.6-luna", "gpt-7-luna"])
    await settings.discoverModels()
    XCTAssertEqual(settings.preferredModelID, "gpt-7-luna")
    XCTAssertEqual(preferences.chosenModel(for: .openAI), "gpt-7-luna")
    let route = Route(mode: .cloud, providerID: CloudProviderID.openAI.rawValue, modelID: "gpt-7-luna", usesNetwork: true)
    XCTAssertNil(preferences.takeMoveNotice(for: route), "Nobody chose the older one")
    preferences.undoMove(for: .openAI, to: "gpt-7-luna")
    XCTAssertEqual(preferences.chosenModel(for: .openAI), "gpt-5.6-luna")
  }

  func testAProviderThatRefusesTheListIsNotAskedAgainHourly() async {
    for (status, settles) in [(403, true), (404, true), (408, false), (429, false), (500, false)] {
      let (settings, _, _) = makeSettings(ids: [], selected: "gpt-5.6-luna", dataHandler: { _ in
        CloudDataResponse(data: Data(#"{"error":{"message":"Disabled"}}"#.utf8), statusCode: status) })
      let settled = await settings.refreshModelsQuietly(for: .openAI)
      XCTAssertEqual(settled, settles, "\(status)")
    }
  }

  func testNewerVersionsAreListedNewestFirstWithinTheirLine() {
    XCTAssertEqual(CloudModelCapabilities.chatModels(models(["gpt-7-luna", "gpt-7-sol", "gpt-8-luna"], .openAI), for: .openAI).map(\.id),
                   ["gpt-8-luna", "gpt-7-luna", "gpt-7-sol"])
  }

  func testANewerGeminiKeepsItsLinesSupport() {
    for id in ["gemini-4-flash", "gemini-5-flash", "gemini-5.2-pro", "gemini-3.1-pro-preview"] {
      XCTAssertTrue(CloudModelCapabilities.supportsNativeTools(provider: .gemini, modelID: id), id)
      XCTAssertTrue(CloudModelCapabilities.takesImages(provider: .gemini, modelID: id), id)
      XCTAssertEqual(GeminiContentClient.thinkingConfig(model: id, thinks: false) as NSDictionary?, ["thinkingLevel": "low"], id)
    }
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-5-flash-lite", thinks: false) as NSDictionary?, ["thinkingLevel": "minimal"])
    XCTAssertFalse(CloudModelCapabilities.supportsNativeTools(provider: .gemini, modelID: "gemini-5-flash-image"))
    XCTAssertFalse(CloudModelCapabilities.supportsNativeTools(provider: .gemini, modelID: "gemini-2.0-flash"))
  }

  func testOtherFailuresAndAnsweredModelsDoNotGoBack() async {
    let store = store()
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    store.followNewest(for: .openAI, in: models(["gpt-6-luna"], .openAI))
    let busy = RefusingProvider(refused: "gpt-6-luna", error: CloudProviderError.rateLimited(.openAI))
    do {
      for try await _ in NewestModelProvider.wrapping(busy, for: .openAI, preferences: store).stream(request(modelID: "gpt-6-luna")) {}
      XCTFail("Expected the failure")
    } catch { XCTAssertEqual(error as? CloudProviderError, .rateLimited(.openAI)) }
    XCTAssertEqual(busy.models, ["gpt-6-luna"])
    XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-6-luna")

    let late = RefusingProvider(refused: "gpt-6-luna", error: CloudProviderError.requestFailed(statusCode: 404, message: nil), saysFirst: true)
    do {
      for try await _ in NewestModelProvider.wrapping(late, for: .openAI, preferences: store).stream(request(modelID: "gpt-6-luna")) {}
      XCTFail("Expected the failure")
    } catch {}
    XCTAssertEqual(late.models, ["gpt-6-luna"], "Text had arrived")
    XCTAssertTrue(NewestModelProvider.wrapping(late, for: .openAI, preferences: store) is RefusingProvider, "It has answered")
  }

  func testARefusalShowsTheEarlierModelInSettings() async {
    let center = NotificationCenter()
    let store = store()
    store.setPreferredProvider(.openAI)
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    let settings = CloudSettingsModel(credentialStore: SelectionCredentials(), catalog: CloudModelCatalog(
      credentialStore: SelectionCredentials(), transport: SelectionTransport(ids: ["gpt-6-luna"]), cacheDirectory: temporaryDirectory()),
      preferences: store, codexAvailable: { false }, notificationCenter: center)
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna")
    store.undoMove(for: .openAI, to: "gpt-6-luna")
    center.post(name: .newestModelRefused, object: CloudProviderID.openAI.rawValue)
    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna")
    XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-5.6-luna")
  }

  private func request(modelID: String, prompt: String = "Hello") -> ChatRequest {
    ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: prompt)], route: Route(
      mode: .cloud, providerID: CloudProviderID.openAI.rawValue, modelID: modelID, usesNetwork: true
    ))
  }

  private func makeSettings(
    ids: [String], selected: String = "", dataHandler: SelectionTransport.DataHandler? = nil
  ) -> (CloudSettingsModel, CloudPreferencesStore, SelectionTransport) {
    let suite = "CloudModelSelectionTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    let preferences = CloudPreferencesStore(defaults: defaults)
    preferences.setPreferredProvider(.openAI)
    preferences.setPreferredModel(selected, for: .openAI)
    let credentials = SelectionCredentials()
    let transport = SelectionTransport(ids: ids, dataHandler: dataHandler)
    let catalog = CloudModelCatalog(
      credentialStore: credentials, transport: transport, cacheDirectory: temporaryDirectory()
    )
    return (CloudSettingsModel(
      credentialStore: credentials, catalog: catalog, preferences: preferences,
      codexAvailable: { false }
    ), preferences, transport)
  }

  private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "CloudModelSelection-\(UUID())")
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }
}

private final class CountingToolbox: AgentToolbox, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var calls: Int { lock.withLock { count } }
  let instructions = ""
  let definitions: [AgentToolDefinition] = []
  func execute(name: String, arguments: CodexValue) async -> AgentToolResult {
    lock.withLock { count += 1 }
    return AgentToolResult(text: "Sent", success: true)
  }
}

/// Refuses one model, or every one, and answers "Hi" on any other. With tools, it calls one first.
private final class RefusingProvider: ChatProvider, ToolCallingChatProvider, @unchecked Sendable {
  private let lock = NSLock()
  private var asked: [String] = []
  let refused: String?
  let error: Error
  let saysFirst: Bool
  init(refused: String?, error: Error, saysFirst: Bool = false) {
    self.refused = refused
    self.error = error
    self.saysFirst = saysFirst
  }
  var models: [String] { lock.withLock { asked } }
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    lock.withLock { asked.append(request.route.modelID) }
    return AsyncThrowingStream { continuation in
      guard refused == nil || request.route.modelID == refused else {
        continuation.yield(.token("Hi"))
        continuation.yield(.completed)
        return continuation.finish()
      }
      if saysFirst { continuation.yield(.token("Well")) }
      continuation.finish(throwing: error)
    }
  }

  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    CloudToolLoop.stream { continuation in
      _ = await toolbox.execute(name: "send_message", jsonArguments: "{}")
      for try await event in self.stream(request) { continuation.yield(event) }
    }
  }
}

private final class AnswerQueue: @unchecked Sendable {
  private let lock = NSLock()
  private var answers: [Result<String, Error>]
  init(_ answers: [Result<String, Error>]) { self.answers = answers }
  func next() throws -> CloudDataResponse {
    CloudDataResponse(data: Data(try lock.withLock { answers.removeFirst() }.get().utf8), statusCode: 200)
  }
}

private struct SelectionCredentials: CloudCredentialStore {
  var key: String? = "test-only-key"
  func apiKey(for provider: CloudProviderID) throws -> String? { key }
  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws {}
  func removeAPIKey(for provider: CloudProviderID) throws {}
}

private final class SelectionTransport: CloudNetworkTransport, @unchecked Sendable {
  typealias DataHandler = @Sendable (URLRequest) async throws -> CloudDataResponse
  private let lock = NSLock()
  private let ids: [String]
  private let dataHandler: DataHandler?
  private var storedDataRequests: [URLRequest] = []
  private var storedStreamRequests: [URLRequest] = []

  init(ids: [String], dataHandler: DataHandler? = nil) {
    self.ids = ids
    self.dataHandler = dataHandler
  }

  var dataRequests: [URLRequest] { lock.withLock { storedDataRequests } }
  var streamRequests: [URLRequest] { lock.withLock { storedStreamRequests } }

  func data(for request: URLRequest) async throws -> CloudDataResponse {
    lock.withLock { storedDataRequests.append(request) }
    if let dataHandler { return try await dataHandler(request) }
    return CloudDataResponse(
      data: try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0, "display_name": $0] }]),
      statusCode: 200
    )
  }

  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    lock.withLock { storedStreamRequests.append(request) }
    return AsyncThrowingStream { continuation in
      continuation.yield(.response(statusCode: 200))
      continuation.yield(.data(Data("data: {\"type\":\"response.completed\"}\n\n".utf8)))
      continuation.finish()
    }
  }
}

private actor SelectionResponseGate {
  private var continuation: CheckedContinuation<CloudDataResponse, Never>?
  private var ready: CloudDataResponse?

  func response() async -> CloudDataResponse {
    if let ready { return ready }
    return await withCheckedContinuation { continuation = $0 }
  }

  func release(models: [String]) {
    let data = try! JSONSerialization.data(withJSONObject: ["data": models.map { ["id": $0] }])
    let response = CloudDataResponse(data: data, statusCode: 200)
    ready = response
    continuation?.resume(returning: response)
    continuation = nil
  }
}

private final class CountingCredentials: CloudCredentialStore, @unchecked Sendable {
  var key: String?
  var fails = false
  private(set) var checks = 0
  func containsAPIKey(for provider: CloudProviderID) throws -> Bool {
    checks += 1
    if fails { throw CocoaError(.fileReadUnknown) }
    return key != nil
  }
  func apiKey(for provider: CloudProviderID) throws -> String? { key }
  func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws { key = apiKey }
  func removeAPIKey(for provider: CloudProviderID) throws { key = nil }
}

private final class SearchKey: WebSearchCredentialStore, @unchecked Sendable {
  private let lock = NSLock()
  private var key: String?
  func apiKey() throws -> String? { lock.withLock { key } }
  func setAPIKey(_ value: String) throws { lock.withLock { key = value } }
  func removeAPIKey() throws { lock.withLock { key = nil } }
}
