import AppKit
import Combine

/// A choice moved to a newer version of its model: what it was, for the line that says so and in case the
/// provider refuses the newer one.
struct CloudModelMove: Codable, Equatable {
  let from: String
  let fromName: String
  let to: String
  let toName: String
  var isAnnounced = false
  var isConfirmed = false
}

struct CloudPreferencesStore: @unchecked Sendable {
  private enum Key {
    static let preferredProvider = "aiSpotlight.cloud.preferredProvider"
    static let didAdoptLunaDefault = "aiSpotlight.cloud.didAdoptLunaDefault"
    static let didAdoptCodexDefault = "aiSpotlight.cloud.didAdoptCodexDefault"
    static let preferredCodexThinkingCapacity = "aiSpotlight.cloud.preferredCodexThinkingCapacity"
    static let preferredClaudeCodeEffort = "aiSpotlight.cloud.preferredClaudeCodeEffort"
    static func signedIn(_ provider: CloudProviderID) -> String { "aiSpotlight.cloud.signedIn.\(provider.rawValue)" }
    static let autoMayUseFreeGemini = "aiSpotlight.cloud.autoMayUseFreeGemini"
    static func preferredModel(_ provider: CloudProviderID) -> String {
      "aiSpotlight.cloud.preferredModel.\(provider.rawValue)"
    }
    static func typedModel(_ provider: CloudProviderID) -> String { "aiSpotlight.cloud.typedModel.\(provider.rawValue)" }
    static func modelMove(_ provider: CloudProviderID) -> String { "aiSpotlight.cloud.modelMove.\(provider.rawValue)" }
    static func refusedMoves(_ provider: CloudProviderID) -> String { "aiSpotlight.cloud.refusedMoves.\(provider.rawValue)" }
    static let refusedMovesForgotten = "aiSpotlight.cloud.refusedMovesForgotten"
    static let freeModelsBefore = "aiSpotlight.cloud.freeModelsBefore"
    static let freeModelsChecked = "aiSpotlight.cloud.freeModelsChecked"
  }

  private let defaults: UserDefaults

  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
    if !defaults.bool(forKey: Key.didAdoptCodexDefault) {
      let previousModel = defaults.string(forKey: Key.preferredModel(.chatGPT))?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      // A saved ChatGPT model is the person's choice; none means Codex's default. Older
      // versions saved models nobody chose: the first discovered model (usually Sol) before
      // the Luna migration, then the built-in Luna default whenever no choice was made.
      // Clear those once, so a later explicit choice of either is still respected.
      let lunaMigrationRan = defaults.bool(forKey: Key.didAdoptLunaDefault)
      if previousModel == CodexSubscriptionClient.defaultModelID || (!lunaMigrationRan && previousModel == "gpt-5.6-sol") {
        defaults.removeObject(forKey: Key.preferredModel(.chatGPT))
      }
      defaults.set(true, forKey: Key.didAdoptLunaDefault)
      defaults.set(true, forKey: Key.didAdoptCodexDefault)
    }
  }

  func preferredProvider() -> CloudProviderID {
    storedPreferredProvider() ?? .chatGPT
  }

  /// The provider saved by choosing one, or nil while the built-in default applies.
  func storedPreferredProvider() -> CloudProviderID? {
    defaults.string(forKey: Key.preferredProvider).flatMap(CloudProviderID.init(rawValue:))
  }

  func setPreferredProvider(_ provider: CloudProviderID) {
    defaults.set(provider.rawValue, forKey: Key.preferredProvider)
  }

  /// The saved model, or the built-in default when none is saved. For ChatGPT, prefer
  /// `chosenModel(for:)` with Codex's own default (`CodexSubscriptionClient.automaticModelID`).
  func preferredModel(for provider: CloudProviderID) -> String {
    if let model = chosenModel(for: provider) { return model }
    switch provider {
    case .chatGPT: return CodexSubscriptionClient.defaultModelID
    case .claudeCode: return ClaudeCodeSubscriptionClient.defaultModelID
    case .openAI, .anthropic, .gemini, .free: return ""
    }
  }

  /// The model the person chose for `provider`, or nil when none is saved.
  func chosenModel(for provider: CloudProviderID) -> String? {
    let model = defaults.string(forKey: Key.preferredModel(provider)) ?? ""
    return model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : model
  }

  /// A different model ends what was known about the last one, and choosing a refused one tries it again.
  func setPreferredModel(_ modelID: String, for provider: CloudProviderID) {
    if modelID != defaults.string(forKey: Key.preferredModel(provider)) {
      defaults.removeObject(forKey: Key.typedModel(provider))
      defaults.removeObject(forKey: Key.modelMove(provider))
      save(refused: refusedMoves(for: provider).filter { $0.to != modelID }, for: provider)
    }
    defaults.set(modelID, forKey: Key.preferredModel(provider))
  }

  // MARK: Following the newest version

  /// A model ID typed by hand stays exactly as typed; one picked from the list follows its line.
  func setIsTyped(_ isTyped: Bool, for provider: CloudProviderID) {
    if isTyped { defaults.set(chosenModel(for: provider), forKey: Key.typedModel(provider)) }
    else { defaults.removeObject(forKey: Key.typedModel(provider)) }
  }

  /// Moves the chosen model to the newest version of its line in `models`. Requests already running keep
  /// their own model. True when it moved.
  @discardableResult
  func followNewest(for provider: CloudProviderID, in models: [CloudModel], isAnnounced: Bool = false) -> Bool {
    guard let chosen = chosenModel(for: provider), chosen != defaults.string(forKey: Key.typedModel(provider)) else { return false }
    let refused = refusedMoves(for: provider).map(\.to)
    let ids = models.map(\.id).filter { !refused.contains($0) }
    guard let newest = CloudModelLine.newest(of: chosen, provider: provider, in: ids) else { return false }
    func name(_ id: String) -> String {
      provider == .free ? FreeModelCatalog.displayName(id) : models.first { $0.id == id }?.displayName ?? id
    }
    // Until the newer model has answered, the one before it is the one known to work.
    let earlier = modelMove(for: provider).flatMap { $0.to == chosen && !$0.isConfirmed ? $0 : nil }
    setPreferredModel(newest, for: provider)
    save(CloudModelMove(from: earlier?.from ?? chosen, fromName: earlier?.fromName ?? name(chosen),
                        to: newest, toName: name(newest), isAnnounced: isAnnounced), for: provider)
    return true
  }

  func modelMove(for provider: CloudProviderID) -> CloudModelMove? {
    defaults.data(forKey: Key.modelMove(provider)).flatMap { try? JSONDecoder().decode(CloudModelMove.self, from: $0) }
  }

  private func save(_ move: CloudModelMove, for provider: CloudProviderID) {
    // Once said and answered, there is nothing left to remember.
    let data = move.isAnnounced && move.isConfirmed ? nil : try? JSONEncoder().encode(move)
    defaults.set(data, forKey: Key.modelMove(provider))
  }

  /// The one line about a move, for the first reply on the newer model; nil after that.
  func takeMoveNotice(for route: Route) -> String? {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID),
          var move = modelMove(for: provider), move.to == route.modelID, !move.isAnnounced else { return nil }
    move.isAnnounced = true
    save(move, for: provider)
    return "Now using \(move.toName), the newest version of \(move.fromName)."
  }

  func confirmMove(for provider: CloudProviderID, to modelID: String) {
    guard var move = modelMove(for: provider), move.to == modelID, !move.isConfirmed else { return }
    move.isConfirmed = true
    save(move, for: provider)
  }

  /// Goes back to the version before `modelID`, which isn't tried again until the next daily refresh.
  func undoMove(for provider: CloudProviderID, to modelID: String) {
    guard let move = modelMove(for: provider), move.to == modelID else { return }
    save(refused: refusedMoves(for: provider) + [move], for: provider)
    if chosenModel(for: provider) == modelID { setPreferredModel(move.from, for: provider) }
  }

  /// The moves undone since the last daily refresh.
  func refusedMoves(for provider: CloudProviderID) -> [CloudModelMove] {
    defaults.data(forKey: Key.refusedMoves(provider)).flatMap { try? JSONDecoder().decode([CloudModelMove].self, from: $0) } ?? []
  }

  private func save(refused moves: [CloudModelMove], for provider: CloudProviderID) {
    defaults.set(moves.isEmpty ? nil : try? JSONEncoder().encode(moves), forKey: Key.refusedMoves(provider))
  }

  /// The daily refresh tries refused models again. One that failed runs again within the hour, which doesn't.
  func forgetRefusedMoves(now: Date = Date()) {
    guard startsNewDay(Key.refusedMovesForgotten, now: now) else { return }
    CloudProviderID.allCases.forEach { save(refused: [], for: $0) }
  }

  /// True once a day for `key`. Just under a day, so a refresh a little early still counts.
  private func startsNewDay(_ key: String, now: Date) -> Bool {
    if let last = defaults.object(forKey: key) as? Date, now >= last, now < last.addingTimeInterval(23 * 60 * 60) { return false }
    defaults.set(now, forKey: key)
    return true
  }

  /// The free models chosen because a newer one was quick, by the newer one's ID, to go back to.
  var freeModelsBefore: [String: String] {
    get { defaults.dictionary(forKey: Key.freeModelsBefore) as? [String: String] ?? [:] }
    nonmutating set { defaults.set(newValue, forKey: Key.freeModelsBefore) }
  }

  /// A check costs one of a new model's few free requests, so a failed refresh's retry doesn't repeat it.
  func startFreeModelCheck(now: Date = Date()) -> Bool { startsNewDay(Key.freeModelsChecked, now: now) }

  /// Whether a plan's last definite answer was "signed in". A check that fails, as offline, says neither.
  func isSignedIn(to provider: CloudProviderID) -> Bool { defaults.bool(forKey: Key.signedIn(provider)) }

  func setIsSignedIn(_ isSignedIn: Bool, to provider: CloudProviderID) { defaults.set(isSignedIn, forKey: Key.signedIn(provider)) }

  /// Nil uses each model's own default.
  func preferredCodexThinkingCapacity() -> CodexThinkingCapacity? {
    defaults.string(forKey: Key.preferredCodexThinkingCapacity).map(CodexThinkingCapacity.init(rawValue:))
  }

  func setPreferredCodexThinkingCapacity(_ capacity: CodexThinkingCapacity?) {
    defaults.set(capacity?.rawValue, forKey: Key.preferredCodexThinkingCapacity)
  }

  func preferredClaudeCodeEffort() -> ClaudeCodeEffort {
    defaults.string(forKey: Key.preferredClaudeCodeEffort)
      .flatMap(ClaudeCodeEffort.init(rawValue:)) ?? .automatic
  }

  func setPreferredClaudeCodeEffort(_ effort: ClaudeCodeEffort) {
    defaults.set(effort.rawValue, forKey: Key.preferredClaudeCodeEffort)
  }

  /// Off by default: on Google's free tier, prompts may be used to improve Google's products (F34).
  func autoMayUseFreeGemini() -> Bool { defaults.bool(forKey: Key.autoMayUseFreeGemini) }

  func setAutoMayUseFreeGemini(_ allowed: Bool) { defaults.set(allowed, forKey: Key.autoMayUseFreeGemini) }

  /// A Claude Code the person chose with "Choose Claude Code…", the only path saved.
  func chosenClaudeCodePath() -> String? {
    defaults.string(forKey: ClaudeCodeRuntime.chosenPathKey)
  }

  func setChosenClaudeCodePath(_ path: String?) {
    defaults.set(path, forKey: ClaudeCodeRuntime.chosenPathKey)
  }
}

@MainActor
final class CloudSettingsModel: ObservableObject {
  enum ConnectionState: Equatable {
    case idle
    case testing
    case connected(Int)
    case failed(String)
  }

  /// The outcome of an explicit "Check sign-in status".
  enum SignInCheck: Equatable {
    case signedIn(String?)
    case notSignedIn
    case notInstalled
    /// ChatGPT with no Codex yet: Sign in downloads it, so nothing is wrong.
    case notSignedInNeedsCodexDownload
    case failed(String)
  }

  static let shared: CloudSettingsModel = {
    let credentialStore = KeychainCredentialStore()
    return CloudSettingsModel(
      credentialStore: credentialStore,
      catalog: CloudModelCatalog(
        credentialStore: credentialStore,
        transport: URLSessionCloudTransport.shared
      )
    )
  }()

  @Published var preferredProvider: CloudProviderID {
    didSet {
      guard preferredProvider != oldValue else { return }
      preferences.setPreferredProvider(preferredProvider)
      models = []
      if preferredProvider == .chatGPT, preferences.chosenModel(for: .chatGPT) == nil {
        applyAutomaticChatGPTModel()
      } else {
        preferredModelID = preferences.preferredModel(for: preferredProvider)
      }
      hasLoadedModelList = false
      discoveryError = nil
      Task { await loadCachedModels() }
    }
  }

  /// The model requests use. Setting it saves it as the person's choice, except while
  /// Enigma fills in Codex's default for someone who hasn't chosen a ChatGPT model.
  @Published var preferredModelID: String {
    didSet {
      guard !isApplyingAutomaticModel else { return }
      preferences.setPreferredModel(
        preferredModelID.trimmingCharacters(in: .whitespacesAndNewlines),
        for: preferredProvider
      )
    }
  }

  @Published var codexThinkingCapacity: CodexThinkingCapacity? {
    didSet { preferences.setPreferredCodexThinkingCapacity(codexThinkingCapacity) }
  }

  @Published var claudeCodeEffort: ClaudeCodeEffort {
    didSet { preferences.setPreferredClaudeCodeEffort(claudeCodeEffort) }
  }

  /// Follows the free pool's switches for a daily limit (F34). Holds `self` weakly, so a released
  /// model leaves only an inert observer.
  private var freeSwitchObserver: NSObjectProtocol?
  private var refusalObserver: NSObjectProtocol?
  private var activationObserver: NSObjectProtocol?
  /// Whether each provider has a key: views ask on every redraw, and each answer is a Keychain query.
  private var knownKeys: [CloudProviderID: Bool] = [:]
  private let checkFreeModel: FreeModelCheck
  /// Whether a free Gemini model starts answering quickly; nil when that couldn't be learned.
  typealias FreeModelCheck = @Sendable (String) async -> Bool?

  @Published var autoMayUseFreeGemini: Bool {
    didSet { preferences.setAutoMayUseFreeGemini(autoMayUseFreeGemini) }
  }

  /// Apple's model on Private Cloud Compute (F34 Task 8). False until its client ships.
  var isApplePCCAvailable: Bool { false }

  @Published private(set) var models: [CloudModel] = []
  @Published private(set) var hasLoadedModelList = false
  /// The last known models of connected providers other than the preferred one, for the model picker.
  @Published private var otherModels: [CloudProviderID: [CloudModel]] = [:]
  private var hasCheckedOtherAccounts = false
  @Published private(set) var discoveryError: String?
  @Published private(set) var isDiscovering = false
  @Published private(set) var credentialRevision = 0
  @Published private(set) var connectionStates: [CloudProviderID: ConnectionState] = [:]
  private var connectionTests: [CloudProviderID: UUID] = [:]
  @Published private(set) var chatGPTAccount: CodexAccount?
  @Published private(set) var isSigningIn = false
  @Published private(set) var accountError: String?
  @Published private(set) var isCodexAvailable: Bool
  @Published private(set) var claudeCodeAccount: ClaudeCodeAccount?
  @Published private(set) var isClaudeCodeAvailable: Bool
  @Published private(set) var isWaitingForClaudeCodeSignIn = false
  @Published private(set) var claudeCodeError: String?
  @Published private(set) var isCheckingChatGPT = false
  @Published private(set) var chatGPTCheck: SignInCheck?
  @Published private(set) var isCheckingClaudeCode = false
  @Published private(set) var claudeCodeCheck: SignInCheck?
  @Published private(set) var isDownloadingCodex = false
  @Published private(set) var codexDownloadProgress: Double = 0
  @Published private(set) var isInstallingClaudeCode = false

  private let credentialStore: any CloudCredentialStore
  private let catalog: CloudModelCatalog
  private let preferences: CloudPreferencesStore
  private let codex: CodexSubscriptionClient
  private let codexAvailable: @Sendable () -> Bool
  /// Asks the shell where Codex is; `true` first forgets a cached "not found".
  private let prepareCodexLookup: @Sendable (Bool) async -> Void
  /// Whether the shell answered that lookup, rather than timing out.
  private let codexLookupAnswered: @Sendable () -> Bool
  private let installCodex: CodexInstall
  private let claudeCode: ClaudeCodeSubscriptionClient
  private let claudeCodeSignInPollInterval: Duration
  private var loginTask: Task<Void, Never>?
  private var claudeCodeSignInTask: Task<Void, Never>?
  private var chatGPTRefresh: Task<SignInCheck?, Never>?
  private var hasPreparedTools = false
  private var claudeCodeRefresh: Task<SignInCheck, Never>?
  private var discoveryID = UUID()
  /// Saved lists being dropped after a key changed; a load waits for it.
  private var clearingLists: Task<Void, Never>?
  private var isApplyingAutomaticModel = false

  typealias CodexInstall = @Sendable (@escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> Void

  /// Sign-in waits this many polls after the sign-in script opens, and longer
  /// after the install script, which also downloads Claude Code.
  static let claudeCodeSignInAttempts = 150
  static let claudeCodeInstallAttempts = 450

  /// `codexAvailable` replaces the live lookup; the live login-shell question is
  /// then skipped unless `codexShellLookup` is given. `installCodex` replaces the
  /// download of Enigma's pinned Codex, which a test host never runs.
  init(
    credentialStore: any CloudCredentialStore,
    catalog: CloudModelCatalog,
    preferences: CloudPreferencesStore = CloudPreferencesStore(),
    codex: CodexSubscriptionClient = .live,
    codexAvailable: (@Sendable () -> Bool)? = nil,
    codexShellLookup: LoginShellToolLookup? = nil,
    installCodex: CodexInstall? = nil,
    claudeCode: ClaudeCodeSubscriptionClient = .live,
    claudeCodeSignInPollInterval: Duration = .seconds(2),
    notificationCenter: NotificationCenter = .default,
    checkFreeModel: FreeModelCheck? = nil
  ) {
    self.checkFreeModel = checkFreeModel ?? { modelID in
      guard !TestHost.isActive else { return nil }
      var gemini = GeminiContentClient(credentialStore: credentialStore, transport: URLSessionCloudTransport.shared)
      gemini.retryDelays = []
      return await FreeModelCatalog.answersQuickly(modelID, gemini: gemini)
    }
    self.codex = codex
    self.codexAvailable = codexAvailable ?? { CodexRuntimeConfiguration.executableURL() != nil }
    if let lookup = codexShellLookup ?? (codexAvailable == nil ? .shared : nil) {
      prepareCodexLookup = { askAgain in
        if askAgain { lookup.forgetNotFound("codex") }
        _ = await lookup.resolve("codex")
      }
      codexLookupAnswered = { lookup.hasAnswered("codex") }
    } else {
      prepareCodexLookup = { _ in }
      codexLookupAnswered = { true }
    }
    if let installCodex {
      self.installCodex = installCodex
    } else if TestHost.isActive {
      self.installCodex = { @Sendable _ in throw CodexRuntimeError.installFailed("Test hosts never download Codex.") }
    } else {
      self.installCodex = { @Sendable progress in _ = try await CodexRuntime.install(progress: progress) }
    }
    isCodexAvailable = self.codexAvailable()
    self.claudeCode = claudeCode
    self.claudeCodeSignInPollInterval = claudeCodeSignInPollInterval
    isClaudeCodeAvailable = claudeCode.isInstalled
    self.credentialStore = credentialStore
    self.catalog = catalog
    self.preferences = preferences
    let provider = preferences.preferredProvider()
    preferredProvider = provider
    preferredModelID = provider == .chatGPT && preferences.chosenModel(for: .chatGPT) == nil
      ? CodexSubscriptionClient.automaticModelID(in: CodexListedModels.shared.models)
      : preferences.preferredModel(for: provider)
    codexThinkingCapacity = preferences.preferredCodexThinkingCapacity()
    claudeCodeEffort = preferences.preferredClaudeCodeEffort()
    autoMayUseFreeGemini = preferences.autoMayUseFreeGemini()
    freeSwitchObserver = notificationCenter.addObserver(
      forName: .freeModelSwitched, object: nil, queue: .main
    ) { [weak self] note in
      guard let modelID = note.object as? String else { return }
      MainActor.assumeIsolated {
        guard let self, self.preferredProvider == .free else { return }
        self.preferredModelID = modelID
      }
    }
    refusalObserver = notificationCenter.addObserver(
      forName: .newestModelRefused, object: nil, queue: .main
    ) { [weak self] note in
      guard let provider = (note.object as? String).flatMap(CloudProviderID.init(rawValue:)) else { return }
      MainActor.assumeIsolated { self?.showSavedModel(for: provider) }
    }
    // Keychain Access may have changed a key meanwhile.
    activationObserver = notificationCenter.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.knownKeys = [:] } }
  }

  /// A model picked from a list: it follows the newest version of its line.
  func chooseModel(_ modelID: String) {
    preferredModelID = modelID
    preferences.setIsTyped(false, for: preferredProvider)
  }

  /// A model picked from the model picker, which lists every connected provider's.
  func chooseModel(_ modelID: String, from provider: CloudProviderID) {
    guard provider != preferredProvider || modelID != preferredModelID else { return }
    if provider != preferredProvider {
      // Both lists stay on screen while the new provider's is read again.
      if !models.isEmpty { otherModels[preferredProvider] = models }
      preferredProvider = provider
      if models.isEmpty { models = otherModels[provider] ?? [] }
      Task { await checkAccount(of: provider) }
    }
    chooseModel(modelID)
  }

  /// Every connected provider with its last known models, always in the same order.
  var pickerModels: [(CloudProviderID, [CloudModel])] {
    CloudProviderID.selectableProviders.compactMap { provider in
      if provider == preferredProvider, !models.isEmpty { return hasCloudAccess(for: provider) ? (provider, models) : nil }
      if let list = otherModels[provider] { return (provider, list) }
      return provider == preferredProvider && hasCloudAccess(for: provider) ? (provider, []) : nil
    }
  }

  /// Reads the lists on this Mac, without a request. A plan's sign-in is only checked at launch for the
  /// preferred provider, and not in Local; a saved list means it was signed in, so that is checked once.
  func loadPickerModels() async {
    var lists: [CloudProviderID: [CloudModel]] = [:]
    var unchecked: [CloudProviderID] = []
    for provider in CloudProviderID.selectableProviders {
      let list = provider == .free
        ? FreeModelCatalog.available(hasGeminiKey: hasAPIKey(for: .gemini), appleAvailable: isApplePCCAvailable)
        : await catalog.lastModels(for: provider)
      guard !list.isEmpty else { continue }
      if hasCloudAccess(for: provider) { lists[provider] = list } else if provider.isPlan { unchecked.append(provider) }
    }
    if lists != otherModels { otherModels = lists }
    guard !hasCheckedOtherAccounts else { return }
    hasCheckedOtherAccounts = true
    for provider in unchecked { await checkAccount(of: provider) }
    await loadPickerModels()
  }

  private func checkAccount(of provider: CloudProviderID) async {
    guard !hasCloudAccess(for: provider) else { return }
    if provider == .chatGPT { await refreshChatGPTAccount() }
    if provider == .claudeCode { await refreshClaudeCodeAccount() }
  }

  /// Uses a model ID typed by hand, exactly as typed. An empty one goes back to the provider's default.
  /// Nothing when it was typed for a `provider` that's no longer the one in use.
  func useTypedModel(_ modelID: String, for provider: CloudProviderID? = nil) {
    let modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard provider ?? preferredProvider == preferredProvider, modelID != preferredModelID else { return }
    preferredModelID = modelID
    preferences.setIsTyped(!modelID.isEmpty, for: preferredProvider)
    if modelID.isEmpty { selectDefaultModelIfNeeded() }
  }

  /// A cloud model's name as its list gives it, or its ID.
  func modelName(_ modelID: String) -> String {
    models.first { $0.id == modelID }?.displayName ?? modelID
  }

  private func showSavedModel(for provider: CloudProviderID) {
    guard provider == preferredProvider, let saved = preferences.chosenModel(for: provider) else { return }
    showWithoutSaving(saved)
  }

  func forgetRefusedModels() { preferences.forgetRefusedMoves() }

  private func followNewest(for provider: CloudProviderID, in models: [CloudModel]) {
    if preferences.followNewest(for: provider, in: models) { showSavedModel(for: provider) }
  }

  var providersWithKeys: [CloudProviderID] { [.openAI, .anthropic, .gemini].filter(hasAPIKey) }

  /// Once a day, for people who use Free models: tries each line's newest version from Gemini's list and
  /// uses it while it starts answering quickly, else the version before it.
  func checkFreeModels(now: Date = Date()) async {
    guard hasAPIKey(for: .gemini), autoMayUseFreeGemini || preferredProvider == .free else { return }
    let listed = await catalog.lastModels(for: .gemini).map(\.id)
    guard !listed.isEmpty, preferences.startFreeModelCheck(now: now) else { return }
    for line in FreeModelCatalog.lines {
      let before = FreeModelCatalog.quick[line.name]
      var quick = before
      if let newest = CloudModelLine.newest(of: line.first, provider: .free, in: listed) {
        switch await checkFreeModel(newest) {
        case true?: quick = newest
        // An earlier version that passed its own check keeps its place.
        case false?: if before == newest { quick = nil }
        case nil: break
        }
      }
      if let current = quick, !listed.contains(current) { quick = nil }
      FreeModelCatalog.quick[line.name] = quick
      if let before, before != quick, let earlier = preferences.freeModelsBefore[before] {
        if preferences.chosenModel(for: .free) == before { preferences.setPreferredModel(earlier, for: .free) }
        preferences.freeModelsBefore[before] = nil
      }
      if let quick, let chosen = preferences.chosenModel(for: .free),
         preferences.followNewest(for: .free, in: [CloudModel(id: quick, displayName: quick, provider: .free)]) {
        preferences.freeModelsBefore[quick] = chosen
      }
    }
    guard preferredProvider == .free else { return }
    showSavedModel(for: .free)
    showFreeModels()
  }

  var isConfigured: Bool {
    hasCloudAccess(for: preferredProvider)
      && selectedModelCompatibility.allowsSending
  }

  var selectedModelCompatibility: CloudModelCompatibility {
    let id = preferredModelID.trimmingCharacters(in: .whitespacesAndNewlines)
    let compatibility = CloudModelCapabilities.compatibility(provider: preferredProvider, modelID: id)
    // A free model that isn't set up on this Mac would be swapped for another without a word (F34).
    if preferredProvider == .free, !models.contains(where: { $0.id == id }) { return id.isEmpty ? .unselected : .unsupported }
    if compatibility == .unverified, preferredProvider != .openAI,
       models.contains(where: { $0.id == id }) {
      return .compatible
    }
    return compatibility
  }

  var modelDiscoveryNotice: String? {
    guard hasLoadedModelList, models.isEmpty else { return nil }
    return "No verified text-chat models were found. Refresh after checking model access, or enter a model ID manually. Saved selections are kept."
  }

  /// The free models set up on this Mac, in `FreeModelCatalog.ranked` order (F34).
  private var freeModelIDs: [String] {
    FreeModelCatalog.available(hasGeminiKey: hasAPIKey(for: .gemini), appleAvailable: isApplePCCAvailable).map(\.id)
  }

  /// The free model Auto may use: the first one not out of usage, leaving out Gemini's
  /// free tier unless the user allowed it. Nil sends Auto to this Mac.
  func autoFreeModelID(now: Date = Date(), usage: FreeModelUsage = .shared) -> String? {
    freeModelIDs.first { id in
      (FreeModelCatalog.underlyingProvider(id) == nil || autoMayUseFreeGemini) && !usage.isExhausted(id, now: now)
    }
  }

  /// The cloud route Auto may take. For Free models, the model Auto may use, or none (F34).
  func autoCloudConfiguration(now: Date = Date(), usage: FreeModelUsage = .shared) -> AutoRouter.CloudConfiguration? {
    guard preferredProvider == .free ? hasCloudAccess(for: .free) : isConfigured else { return nil }
    let modelID = preferredProvider == .free ? autoFreeModelID(now: now, usage: usage) : preferredModelID
    guard let modelID else { return nil }
    let displayName = models.first(where: { $0.id == modelID })?.displayName ?? modelID
    return AutoRouter.CloudConfiguration(provider: preferredProvider, modelID: modelID, modelDisplayName: displayName)
  }

  /// With Free models chosen and every free model out of usage, the notice a reply answered on
  /// this Mac shows instead; otherwise nil.
  func freeModelsOutNotice(now: Date = Date(), usage: FreeModelUsage = .shared) -> String? {
    guard preferredProvider == .free, let reset = freeModelsAllOut(now: now, usage: usage) else { return nil }
    return "Free models are out until \(reset.formatted(date: .omitted, time: .shortened)). Answered on this Mac."
  }

  /// When every free model is out of usage, the earliest time one comes back; otherwise nil.
  func freeModelsAllOut(now: Date = Date(), usage: FreeModelUsage = .shared) -> Date? {
    usage.earliestReset(among: freeModelIDs, now: now)
  }

  var hasAnyCloudAccess: Bool { CloudProviderID.allCases.contains(where: hasCloudAccess) }

  /// Whether Settings offers to stop using Claude. The others can be signed out of or lose their key, but
  /// this sign-in is Claude Code's own, and with nothing else connected there is no other account to use.
  var canStopUsingClaude: Bool {
    preferredProvider == .claudeCode && !CloudProviderID.allCases.contains { $0 != .claudeCode && hasCloudAccess(for: $0) }
  }

  /// Back to the account Enigma starts with. It isn't connected, so nothing goes to a cloud model until one is.
  func stopUsingClaude() {
    guard canStopUsingClaude else { return }
    preferredProvider = .chatGPT
  }

  func hasCloudAccess(for provider: CloudProviderID) -> Bool {
    switch provider {
    case .chatGPT: chatGPTAccount != nil || preferences.isSignedIn(to: .chatGPT)
    case .claudeCode: claudeCodeAccount != nil || preferences.isSignedIn(to: .claudeCode)
    case .openAI, .anthropic, .gemini: hasAPIKey(for: provider)
    case .free: hasAPIKey(for: .gemini) || isApplePCCAvailable
    }
  }

  /// A definite answer about a plan's sign-in.
  private func setChatGPTAccount(_ account: CodexAccount?) {
    preferences.setIsSignedIn(account != nil, to: .chatGPT)
    chatGPTAccount = account
    guard account != nil else { hasPreparedTools = false; return }
    guard preferredProvider == .chatGPT, !hasPreparedTools else { return }
    // The first turn with tools then starts at once.
    hasPreparedTools = true
    Task { [codex] in await codex.prepareTools() }
  }

  private func setClaudeCodeAccount(_ account: ClaudeCodeAccount?) {
    preferences.setIsSignedIn(account != nil, to: .claudeCode)
    claudeCodeAccount = account
  }

  /// `asksShellAgain`, for the explicit check, re-asks the shell after a cached "not found".
  /// Otherwise a check already running answers for every view that asks.
  @discardableResult
  func refreshClaudeCodeAccount(asksShellAgain: Bool = false) async -> SignInCheck {
    if !asksShellAgain, let claudeCodeRefresh { return await claudeCodeRefresh.value }
    let refresh = Task { await checkClaudeCodeAccount(asksShellAgain: asksShellAgain) }
    claudeCodeRefresh = refresh
    defer { if claudeCodeRefresh == refresh { claudeCodeRefresh = nil } }
    return await refresh.value
  }

  private func checkClaudeCodeAccount(asksShellAgain: Bool = false) async -> SignInCheck {
    claudeCodeCheck = nil
    // The shell's answer ranks below the folders, so a found tool needs no shell.
    if asksShellAgain || !claudeCode.isInstalled { await claudeCode.prepareLookup(askAgain: asksShellAgain) }
    isClaudeCodeAvailable = claudeCode.isInstalled
    guard isClaudeCodeAvailable else {
      // A shell that timed out says nothing about the install, so nobody is signed out for it.
      guard claudeCode.runtime.lookupAnswered() else { return .failed(Self.shellTimedOut("Claude Code")) }
      setClaudeCodeAccount(nil)
      return .notInstalled
    }
    do {
      let account = try await claudeCode.account()
      setClaudeCodeAccount(account)
      claudeCodeError = nil
      return account.map { .signedIn($0.email) } ?? .notSignedIn
    } catch {
      // Any other failure, such as a timeout, says nothing about the sign-in.
      if let error = error as? ClaudeCodeError, [.notSignedIn, .notSubscription, .notInstalled].contains(error) {
        setClaudeCodeAccount(nil)
      }
      claudeCodeError = error.localizedDescription
      if let error = error as? ClaudeCodeError, error == .notSignedIn { return .notSignedIn }
      return .failed(error.localizedDescription)
    }
  }

  private static func shellTimedOut(_ product: String) -> String {
    "Your shell took too long to say where \(product) is. Check again."
  }

  /// A file chosen earlier may have stopped working, or be the wrong one.
  var hasChosenClaudeCode: Bool { preferences.chosenClaudeCodePath() != nil }

  /// The explicit button: shows progress, then always leaves a result.
  func checkClaudeCodeSignIn() async {
    guard !isCheckingClaudeCode, !isWaitingForClaudeCodeSignIn else { return }
    isCheckingClaudeCode = true
    claudeCodeCheck = nil
    defer { isCheckingClaudeCode = false }
    let result = await refreshClaudeCodeAccount(asksShellAgain: true)
    if !isWaitingForClaudeCodeSignIn { claudeCodeCheck = result }
  }

  /// Claude Code owns its browser sign-in, so it runs in Terminal while Enigma
  /// checks the shared login status until it is complete.
  func signInToClaudeCode(openScript: @escaping @MainActor (URL) -> Bool) {
    startClaudeCodeTerminal(script: { try $0.runtimeSignInScript() }, openScript: openScript,
                            attempts: Self.claudeCodeSignInAttempts, installs: false)
  }

  /// Runs Anthropic's official installer in Terminal, which then signs in, and
  /// waits as sign-in does: Enigma never downloads or bundles Claude Code.
  func installClaudeCode(openScript: @escaping @MainActor (URL) -> Bool) {
    startClaudeCodeTerminal(script: { try $0.runtimeInstallScript() }, openScript: openScript,
                            attempts: Self.claudeCodeInstallAttempts, installs: true)
  }

  /// Saves a Claude Code the person chose, when it is an executable file that answers as Claude Code does.
  @discardableResult
  func chooseClaudeCode(at url: URL) async -> Bool {
    guard !isCheckingClaudeCode, !isWaitingForClaudeCodeSignIn else { return false }
    guard CommandLineToolSearch.isExecutableFile(url.path) else {
      claudeCodeCheck = nil
      claudeCodeError = "That file is not a program Enigma can run. Choose the claude file from your Claude Code install."
      return false
    }
    let previous = preferences.chosenClaudeCodePath()
    preferences.setChosenClaudeCodePath(url.path)
    claudeCodeError = nil
    isCheckingClaudeCode = true
    defer { isCheckingClaudeCode = false }
    let check = await checkClaudeCodeAccount()
    if case .failed(let message) = check, message != ClaudeCodeError.notSubscription.localizedDescription {
      // Install and Choose come back, instead of a "Claude Code" that can't be used.
      preferences.setChosenClaudeCodePath(previous)
      isClaudeCodeAvailable = claudeCode.isInstalled
      claudeCodeError = "\(url.lastPathComponent) didn't answer as Claude Code does. Choose the claude file from your Claude Code install."
      return false
    }
    claudeCodeCheck = check
    return true
  }

  private func startClaudeCodeTerminal(script: (ClaudeCodeSubscriptionClient) throws -> URL,
                                       openScript: @escaping @MainActor (URL) -> Bool, attempts: Int, installs: Bool) {
    guard !isWaitingForClaudeCodeSignIn else { return }
    claudeCodeError = nil
    claudeCodeCheck = nil
    do {
      guard openScript(try script(claudeCode)) else {
        claudeCodeError = installs ? "Terminal could not be opened to install Claude Code."
          : "Terminal could not be opened to sign in to Claude Code."
        return
      }
    } catch {
      claudeCodeError = error.localizedDescription
      return
    }
    isWaitingForClaudeCodeSignIn = true
    isInstallingClaudeCode = installs
    claudeCodeSignInTask = Task {
      defer { isWaitingForClaudeCodeSignIn = false; isInstallingClaudeCode = false; claudeCodeSignInTask = nil }
      var wasSignedOut = false
      for _ in 0..<attempts {
        do { try await Task.sleep(for: claudeCodeSignInPollInterval) } catch { return }
        isClaudeCodeAvailable = claudeCode.isInstalled
        guard isClaudeCodeAvailable else { continue }
        do {
          guard let account = try await claudeCode.account() else {
            wasSignedOut = true
            continue
          }
          setClaudeCodeAccount(account)
          claudeCodeError = nil
          try? await catalog.clearCache(for: .claudeCode)
          preferredProvider = .claudeCode
          await discoverModels(forceRefresh: true)
          return
        } catch ClaudeCodeError.notSubscription {
          claudeCodeError = ClaudeCodeError.notSubscription.localizedDescription
          // The login that is there from before may be the one being replaced; a new one is the answer.
          if wasSignedOut { return }
        } catch {}
      }
      guard claudeCodeError == nil else { return }
      claudeCodeError = installs && !isClaudeCodeAvailable
        ? "Claude Code was not installed. Check the Terminal window, then try again."
        : "Claude Code sign-in was not completed. Try again, or check the Terminal window."
    }
  }

  func cancelClaudeCodeSignIn() { claudeCodeSignInTask?.cancel() }

  /// `asksShellAgain`, for the explicit check, re-asks the shell after a cached "not found".
  /// Otherwise a check already running answers for every view that asks.
  @discardableResult
  func refreshChatGPTAccount(asksShellAgain: Bool = false) async -> SignInCheck? {
    if !asksShellAgain, let chatGPTRefresh { return await chatGPTRefresh.value }
    let refresh = Task { await checkChatGPTAccount(asksShellAgain: asksShellAgain) }
    chatGPTRefresh = refresh
    defer { if chatGPTRefresh == refresh { chatGPTRefresh = nil } }
    return await refresh.value
  }

  private func checkChatGPTAccount(asksShellAgain: Bool) async -> SignInCheck? {
    chatGPTCheck = nil
    guard !isSigningIn else { return nil }
    // The shell's answer ranks below the folders, so a found Codex needs no shell.
    if asksShellAgain || !codexAvailable() {
      await prepareCodexLookup(asksShellAgain)
      // Sign-in may have started while the shell answered.
      guard !isSigningIn else { return nil }
    }
    isCodexAvailable = codexAvailable()
    guard isCodexAvailable else {
      guard codexLookupAnswered() else { return .failed(Self.shellTimedOut("Codex")) }
      setChatGPTAccount(nil)
      return .notSignedInNeedsCodexDownload
    }
    do {
      let account = try await codex.account()
      setChatGPTAccount(account)
      accountError = nil
      return account.map { .signedIn($0.email) } ?? .notSignedIn
    } catch {
      // Any other failure, such as a timeout, says nothing about the sign-in.
      if let error = error as? CodexError, [.notSignedIn, .notInstalled].contains(error) { setChatGPTAccount(nil) }
      accountError = error.localizedDescription
      if let error = error as? CodexError, error == .notSignedIn { return .notSignedIn }
      return .failed(error.localizedDescription)
    }
  }

  /// The explicit button: shows progress, then always leaves a result.
  func checkChatGPTSignIn() async {
    guard !isCheckingChatGPT, !isSigningIn else { return }
    isCheckingChatGPT = true
    chatGPTCheck = nil
    defer { isCheckingChatGPT = false }
    let result = await refreshChatGPTAccount(asksShellAgain: true)
    if !isSigningIn { chatGPTCheck = result }
  }

  /// Signs in through Codex's browser login. When no Codex is found, this
  /// first downloads Enigma's pinned copy and then continues without a second click.
  func signInWithChatGPT(openURL: @escaping @Sendable (URL) async -> Bool) {
    guard !isSigningIn else { return }
    isSigningIn = true
    accountError = nil
    chatGPTCheck = nil
    loginTask = Task {
      defer { isSigningIn = false; isDownloadingCodex = false; loginTask = nil }
      do {
        // The shell may know a Codex the folders don't; ask before downloading.
        await prepareCodexLookup(false)
        if !codexAvailable() {
          isDownloadingCodex = true
          codexDownloadProgress = 0
          do {
            try await installCodex { update in
              await MainActor.run { self.codexDownloadProgress = update.fractionCompleted }
            }
          } catch let error where error is CancellationError || Task.isCancelled {
            // A cancelled transfer can surface as a URL error.
            throw CancellationError()
          } catch {
            throw CodexInstallFailure(error)
          }
          isDownloadingCodex = false
          isCodexAvailable = codexAvailable()
          guard isCodexAvailable else { throw CodexInstallFailure(CodexRuntimeError.incomplete) }
        }
        try Task.checkCancellation()
        setChatGPTAccount(try await codex.signIn(openURL: openURL))
        try await catalog.clearCache(for: .chatGPT)
        preferredProvider = .chatGPT
        await discoverModels(forceRefresh: true)
      } catch is CancellationError {
        // Cancelling the download or the browser flow is not a connection error.
      } catch {
        accountError = error.localizedDescription
      }
    }
  }

  func cancelSignIn() { loginTask?.cancel() }

  func signOutOfChatGPT() async {
    guard !isSigningIn else { return }
    do {
      try await codex.signOut()
      setChatGPTAccount(nil)
      accountError = nil
      chatGPTCheck = nil
      if preferredProvider == .chatGPT { models = [] }
      try await catalog.clearCache(for: .chatGPT)
    } catch {
      accountError = error.localizedDescription
    }
  }

  func hasAPIKey(for provider: CloudProviderID) -> Bool {
    guard provider != .chatGPT, provider != .claudeCode, provider != .free else { return false }
    if let known = knownKeys[provider] { return known }
    guard let hasKey = try? credentialStore.containsAPIKey(for: provider) else { return false }
    knownKeys[provider] = hasKey
    return hasKey
  }

  func saveAPIKey(_ apiKey: String, for provider: CloudProviderID) throws {
    guard provider != .chatGPT else { throw CodexError.notSignedIn }
    guard provider != .claudeCode else { throw ClaudeCodeError.notSignedIn }
    let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedAPIKey.isEmpty else { return }
    knownKeys[provider] = nil
    try credentialStore.setAPIKey(trimmedAPIKey, for: provider)
    credentialRevision += 1
    forgetModelList(of: provider)
    connectionStates[provider] = .idle
    connectionTests[provider] = nil
    if provider == .gemini { FreeModelUsage.shared.forgetGemini() }
    if provider == .gemini, preferredProvider == .free { showFreeModels() }
  }

  func removeAPIKey(for provider: CloudProviderID) throws {
    knownKeys[provider] = nil
    try credentialStore.removeAPIKey(for: provider)
    credentialRevision += 1
    forgetModelList(of: provider)
    connectionStates[provider] = .idle
    connectionTests[provider] = nil
    if provider == .gemini { FreeModelUsage.shared.forgetGemini() }
    if provider == .gemini, preferredProvider == .free { showFreeModels() }
  }

  /// The list came with the old key, and so may one being fetched.
  private func forgetModelList(of provider: CloudProviderID) {
    clearingLists = Task { [catalog, clearingLists] in
      await clearingLists?.value
      try? await catalog.clearCache(for: provider)
    }
    guard provider == preferredProvider else { return }
    discoveryID = UUID()
    isDiscovering = false
    models = []
    hasLoadedModelList = false
    discoveryError = nil
  }

  func loadCachedModels() async {
    let provider = preferredProvider
    if provider == .free { return showFreeModels() }
    await clearingLists?.value
    if let cached = await catalog.cachedModels(for: provider), provider == preferredProvider {
      models = cached
      hasLoadedModelList = true
      selectDefaultModelIfNeeded()
    } else if provider == .chatGPT, provider == preferredProvider {
      // Reading the cache shared Codex's last list even when it is too old to show.
      selectDefaultModelIfNeeded()
    }
  }

  func discoverModels(forceRefresh: Bool = false) async {
    let provider = preferredProvider
    if provider == .free { return showFreeModels() }
    let id = UUID()
    discoveryID = id
    isDiscovering = true
    discoveryError = nil
    defer { if discoveryID == id { isDiscovering = false } }
    do {
      await clearingLists?.value
      let discovered = try await catalog.models(
        for: provider,
        forceRefresh: forceRefresh
      )
      followNewest(for: provider, in: discovered)
      guard preferredProvider == provider, discoveryID == id else { return }
      models = discovered
      hasLoadedModelList = true
      selectDefaultModelIfNeeded()
    } catch {
      let known = Self.endsAccess(error) ? [] : await catalog.lastModels(for: provider)
      guard preferredProvider == provider, discoveryID == id else { return }
      // A failed refresh leaves the list on screen, or shows the last one fetched.
      if Self.endsAccess(error) { models = [] } else if models.isEmpty { models = known }
      hasLoadedModelList = !models.isEmpty
      discoveryError = error.localizedDescription
      if hasLoadedModelList { selectDefaultModelIfNeeded() }
    }
  }

  /// Whether an error means the account can't be used, so its models shouldn't be offered.
  private static func endsAccess(_ error: Error) -> Bool {
    switch error {
    case CloudProviderError.authenticationFailed, CloudProviderError.missingAPIKey: true
    case CodexError.notSignedIn, CodexError.notInstalled: true
    case ClaudeCodeError.notSignedIn, ClaudeCodeError.notSubscription, ClaudeCodeError.notInstalled: true
    default: false
    }
  }

  /// Free models are listed from what is set up on this Mac, without a network call.
  private func showFreeModels() {
    models = FreeModelCatalog.available(hasGeminiKey: hasAPIKey(for: .gemini), appleAvailable: isApplePCCAvailable)
    // A free model dropped from the catalogue stops being the choice.
    if preferredProvider == .free, !models.isEmpty, !models.contains(where: { $0.id == preferredModelID }) { preferredModelID = "" }
    hasLoadedModelList = true
    discoveryError = nil
    selectDefaultModelIfNeeded()
  }

  /// The daily background refresh of a provider's list: no progress, no error
  /// shown, and on failure the cached list (and the one shown) stays as it was. Returns
  /// false when the refresh failed and is worth retrying soon; a route that isn't signed
  /// in or installed has nothing to refresh, which is not a failure.
  @discardableResult
  func refreshModelsQuietly(for provider: CloudProviderID) async -> Bool {
    let discovered: [CloudModel]
    do {
      discovered = try await catalog.models(for: provider, forceRefresh: true)
    } catch let error as CodexError where error == .notSignedIn || error == .notInstalled {
      return true
    } catch let error as ClaudeCodeError where [.notSignedIn, .notSubscription, .notInstalled].contains(error) {
      return true
    } catch ClaudeCodeError.exited, ClaudeCodeError.invalidResponse {
      // `auth status` printed something other than its JSON: an unexpected CLI, which an
      // hourly retry won't fix.
      return true
    } catch let error as CloudProviderError where error == .missingAPIKey(provider) || error == .authenticationFailed(provider)
      || error == .outOfCredit(provider) {
      // The key needs the person, not another try in an hour.
      return true
    } catch CloudProviderError.requestFailed(let status, _) where (400..<500).contains(status) && ![408, 429].contains(status) {
      // Nor does a request the provider refuses, such as from a blocked project.
      return true
    } catch {
      return false
    }
    followNewest(for: provider, in: discovered)
    guard provider == preferredProvider else { return true }
    models = discovered
    hasLoadedModelList = true
    discoveryError = nil
    selectDefaultModelIfNeeded()
    return true
  }

  /// A cheap, local sign that the person may use ChatGPT in Enigma, checked before the daily
  /// refresh starts Codex: ChatGPT was chosen as the provider, a ChatGPT model was chosen,
  /// or a ChatGPT list is cached (only a signed-in Codex lists models).
  func mayUseChatGPT() async -> Bool {
    await mayUse(.chatGPT)
  }

  /// The same sign for Claude Code, checked before the daily refresh runs its CLI.
  func mayUseClaudeCode() async -> Bool {
    await mayUse(.claudeCode)
  }

  private func mayUse(_ provider: CloudProviderID) async -> Bool {
    if preferences.storedPreferredProvider() == provider || preferences.chosenModel(for: provider) != nil { return true }
    return await catalog.hasCachedModels(for: provider)
  }

  func testConnection(to provider: CloudProviderID) async {
    let id = UUID()
    connectionTests[provider] = id
    connectionStates[provider] = .testing
    do {
      let discovered = try await catalog.models(for: provider, forceRefresh: true)
      followNewest(for: provider, in: discovered)
      // A newer check, or a changed or removed key, has the last word.
      guard connectionTests[provider] == id else { return }
      connectionStates[provider] = .connected(discovered.count)
      if provider == preferredProvider {
        models = discovered
        hasLoadedModelList = true
        discoveryError = nil
        selectDefaultModelIfNeeded()
      }
    } catch {
      guard connectionTests[provider] == id else { return }
      connectionStates[provider] = .failed(error.localizedDescription)
    }
  }

  func connectionState(for provider: CloudProviderID) -> ConnectionState {
    connectionStates[provider] ?? .idle
  }

  /// Where Enigma looked for Claude Code, for "not found".
  var claudeCodeLookedIn: String { claudeCode.runtime.lookedIn() }

  private func selectDefaultModelIfNeeded() {
    // Without a choice, ChatGPT follows Codex's current default as the list changes.
    if preferredProvider == .chatGPT, preferences.chosenModel(for: .chatGPT) == nil {
      applyAutomaticChatGPTModel()
      return
    }
    guard preferredModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if preferredProvider == .claudeCode {
      preferredModelID = ClaudeCodeSubscriptionClient.defaultModelID
    } else if let defaultModel = CloudModelCapabilities.chatModels(models, for: preferredProvider).first {
      // Free models are ranked by hand: the newest may be too slow to use (`FreeModelCatalog.reviewed`).
      guard preferredProvider != .free else {
        preferredModelID = defaultModel.id
        return
      }
      // From the version before the newest, as a move, so an account that can't use the newest goes
      // back to it. It isn't said to a person who chose nothing.
      preferredModelID = CloudModelLine.beforeNewest(of: defaultModel.id, provider: preferredProvider, in: models.map(\.id))
        ?? defaultModel.id
      if preferences.followNewest(for: preferredProvider, in: models, isAnnounced: true) { showSavedModel(for: preferredProvider) }
    }
  }

  /// Shows Codex's default (from the loaded list, else the last cached one) without
  /// saving it, so it never becomes a choice the person didn't make.
  private func applyAutomaticChatGPTModel() {
    showWithoutSaving(CodexSubscriptionClient.automaticModelID(in: models.isEmpty ? CodexListedModels.shared.models : models))
  }

  private func showWithoutSaving(_ modelID: String) {
    guard modelID != preferredModelID else { return }
    isApplyingAutomaticModel = true
    defer { isApplyingAutomaticModel = false }
    preferredModelID = modelID
  }

  /// Uses the ChatGPT model File Mode checked when it hands a draft to Cloud mode. That
  /// check uses the chosen model when Codex lists it and otherwise Codex's default, so the
  /// model is saved only when it is the person's choice; a fallback is shown, not saved.
  func useChatGPTModelFromFileMode(_ modelID: String) {
    preferredProvider = .chatGPT
    if preferences.chosenModel(for: .chatGPT) == modelID {
      preferredModelID = modelID
    } else {
      showWithoutSaving(modelID)
    }
  }
}

/// Getting Codex failed; Sign in can try again.
struct CodexInstallFailure: LocalizedError, Equatable {
  enum Stage: Equatable { case download, install, start }

  let stage: Stage
  let message: String

  init(_ error: Error) {
    switch error as? CodexRuntimeError {
    case .cannotStart?: stage = .start
    case .some: stage = .install
    case nil: stage = .download
    }
    message = error.localizedDescription
  }

  var errorDescription: String? {
    let what = switch stage {
    case .download: "Codex could not be downloaded from OpenAI."
    case .install: "Codex was downloaded but could not be installed."
    case .start: "Codex was downloaded but could not be started."
    }
    return "\(what) \(message) Choose Sign in to try again."
  }
}
