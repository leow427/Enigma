import AppKit
import Combine

@MainActor
final class CloudSettingsModel: ObservableObject {
  enum ConnectionState: Equatable {
    case idle
    case testing(UUID)
    case connected(Int)
    case failed(String)

    var isTesting: Bool { if case .testing = self { true } else { false } }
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
      modelList = .notLoaded
      if preferredProvider == .chatGPT, preferences.modelChoice(for: .chatGPT) == .automatic {
        showAutomaticChatGPTModel()
      } else {
        shownModelID = preferences.preferredModel(for: preferredProvider)
      }
      Task { await loadCachedModels() }
    }
  }

  /// The model requests use: the saved choice, or the provider's default while nobody chose one.
  @Published private var shownModelID: String

  /// Setting it saves it as the person's choice.
  var preferredModelID: String {
    get { shownModelID }
    set {
      shownModelID = newValue
      preferences.setPreferredModel(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: preferredProvider)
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
  private var signInEndedObservers: [NSObjectProtocol] = []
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

  @Published private var modelList = CloudModelList.notLoaded
  var models: [CloudModel] { modelList.models }
  var hasLoadedModelList: Bool { modelList.hasLoaded }
  var discoveryError: String? { modelList.error }
  var isDiscovering: Bool { modelList.load != nil }
  /// The last known models of connected providers other than the preferred one, for the model picker.
  @Published private var otherModels: [CloudProviderID: [CloudModel]] = [:]
  private var hasCheckedOtherAccounts = false
  @Published private(set) var connectionStates: [CloudProviderID: ConnectionState] = [:]

  @Published private var chatGPT: PlanAccount<CodexAccount>
  var chatGPTAccount: CodexAccount? { chatGPT.account }
  @Published private(set) var isCodexAvailable: Bool
  @Published private(set) var chatGPTSignIn = ChatGPTSignIn.idle
  var isSigningIn: Bool { chatGPTSignIn.isUnderWay }
  var accountError: String? { chatGPTSignIn.error }
  @Published private var chatGPTCheckProgress = SignInCheckProgress.none
  var isCheckingChatGPT: Bool { chatGPTCheckProgress.isRunning }
  var chatGPTCheck: SignInCheck? { chatGPTCheckProgress.result }

  @Published private var claudePlan = PlanAccount<ClaudeCodeAccount>.remembered
  var claudeCodeAccount: ClaudeCodeAccount? { claudePlan.account }
  @Published private(set) var isClaudeCodeAvailable: Bool
  @Published private(set) var claudeCodeSignIn = ClaudeCodeSignIn.idle
  var isWaitingForClaudeCodeSignIn: Bool { claudeCodeSignIn.isWaiting }
  var isInstallingClaudeCode: Bool { claudeCodeSignIn.installs }
  var claudeCodeError: String? { claudeCodeSignIn.error }
  @Published private var claudeCodeCheckProgress = SignInCheckProgress.none
  var isCheckingClaudeCode: Bool { claudeCodeCheckProgress.isRunning }
  var claudeCodeCheck: SignInCheck? { claudeCodeCheckProgress.result }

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
  private let notificationCenter: NotificationCenter
  private var loginTask: Task<Void, Never>?
  private var claudeCodeSignInTask: Task<Void, Never>?
  private var chatGPTRefresh: Task<SignInCheck?, Never>?
  private var hasPreparedTools = false
  /// When the person last signed in to each plan here. A request from before that says nothing about this sign-in.
  private var signedInAt: [CloudProviderID: ContinuousClock.Instant] = [:]
  /// How often each provider's account or key changed: a list asked for before the last change isn't this account's.
  private var accountChanges: [CloudProviderID: Int] = [:]
  private var claudeCodeRefresh: Task<SignInCheck, Never>?
  /// Saved lists being dropped after a key changed; a load waits for it.
  private var clearingLists: Task<Void, Never>?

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
      self.installCodex = { @Sendable progress in try await CodexRuntime.installForSignIn(progress: progress) }
    }
    isCodexAvailable = self.codexAvailable()
    self.claudeCode = claudeCode
    self.claudeCodeSignInPollInterval = claudeCodeSignInPollInterval
    isClaudeCodeAvailable = claudeCode.isInstalled
    self.credentialStore = credentialStore
    self.catalog = catalog
    self.preferences = preferences
    self.notificationCenter = notificationCenter
    chatGPT = preferences.isSignInRefused(by: .chatGPT) ? .refused : .remembered
    let provider = preferences.preferredProvider()
    preferredProvider = provider
    shownModelID = provider == .chatGPT && preferences.modelChoice(for: .chatGPT) == .automatic
      ? CodexSubscriptionClient.automaticModelID(in: CodexListedModels.shared.models)
      : preferences.preferredModel(for: provider)
    codexThinkingCapacity = preferences.preferredCodexThinkingCapacity()
    claudeCodeEffort = preferences.preferredClaudeCodeEffort()
    autoMayUseFreeGemini = preferences.autoMayUseFreeGemini()
    freeSwitchObserver = notificationCenter.addObserver(
      forName: .freeModelSwitched, object: nil, queue: .main
    ) { [weak self] note in
      guard let change = note.object as? FreeSwitch else { return }
      MainActor.assumeIsolated {
        guard let self, self.preferredProvider == .free, self.preferredModelID == change.from else { return }
        self.preferredModelID = change.to
      }
    }
    refusalObserver = notificationCenter.addObserver(
      forName: .newestModelRefused, object: nil, queue: .main
    ) { [weak self] note in
      guard let provider = (note.object as? String).flatMap(CloudProviderID.init(rawValue:)) else { return }
      MainActor.assumeIsolated { self?.showSavedModel(for: provider) }
    }
    for (name, provider) in [(Notification.Name.chatGPTSignInEnded, CloudProviderID.chatGPT), (.claudeCodeSignInEnded, .claudeCode)] {
      signInEndedObservers.append(notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
        guard let began = note.object as? ContinuousClock.Instant else { return }
        MainActor.assumeIsolated { self?.endSignIn(to: provider, refusedRequestBegan: began) }
      })
    }
    // Keychain Access may have changed a key meanwhile. A test's result is about the key it had.
    activationObserver = notificationCenter.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.forgetKeys() } }
  }

  /// A model picked from a list: it follows the newest version of its line.
  func chooseModel(_ modelID: String) {
    preferredModelID = modelID
  }

  /// A model picked from the model picker, which lists every connected provider's.
  func chooseModel(_ modelID: String, from provider: CloudProviderID) {
    if provider != preferredProvider {
      // Both lists stay on screen while the new provider's is read again.
      if !models.isEmpty { otherModels[preferredProvider] = models }
      preferredProvider = provider
      if let known = otherModels[provider] { modelList = .loaded(known) }
      Task { await checkAccount(of: provider) }
    }
    chooseModel(modelID)
  }

  /// Every connected provider with its last known models, always in the same order.
  var pickerModels: [(CloudProviderID, [CloudModel])] {
    CloudProviderID.allCases.compactMap { provider in
      let list = provider == preferredProvider ? models.isEmpty ? otherModels[provider] ?? [] : models : otherModels[provider]
      return list.flatMap { hasCloudAccess(for: provider) ? (provider, $0) : nil }
    }
  }

  /// Reads the lists on this Mac, without a request. A plan's sign-in is only checked at launch for the
  /// preferred provider, and not in Local; a saved list means it was signed in, so that is checked once.
  func loadPickerModels() async {
    var lists: [CloudProviderID: [CloudModel]] = [:]
    var unchecked: [CloudProviderID] = []
    for provider in CloudProviderID.allCases {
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
    shownModelID = modelID
    preferences.setPreferredModel(modelID, for: preferredProvider, isTyped: true)
    if modelID.isEmpty { selectDefaultModelIfNeeded() }
  }

  /// A cloud model's name as its list gives it, or its ID.
  func modelName(_ modelID: String) -> String {
    models.first { $0.id == modelID }?.displayName ?? modelID
  }

  private func showSavedModel(for provider: CloudProviderID) {
    guard provider == preferredProvider, let saved = preferences.chosenModel(for: provider) else { return }
    shownModelID = saved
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
    var checked: [(line: String, before: String?, quick: String?)] = []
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
      checked.append((line.name, before, quick))
    }
    // All at once: a check can take a while, and the model shown must be one of the models offered meanwhile.
    for (line, before, quick) in checked {
      FreeModelCatalog.quick[line] = quick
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
    return AutoRouter.CloudConfiguration(provider: preferredProvider, modelID: modelID)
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
    case .chatGPT: isSignedIn(chatGPT, to: provider)
    case .claudeCode: isSignedIn(claudePlan, to: provider)
    case .openAI, .anthropic, .gemini: hasAPIKey(for: provider)
    case .free: hasAPIKey(for: .gemini) || isApplePCCAvailable
    }
  }

  private func isSignedIn<Account>(_ plan: PlanAccount<Account>, to provider: CloudProviderID) -> Bool {
    switch plan {
    case .remembered: preferences.isSignedIn(to: provider)
    case .signedIn: true
    case .notSignedIn, .refused: false
    }
  }

  /// Whether ChatGPT refused the sign-in Codex goes on naming, so asking Codex would only find it again.
  var isChatGPTRefused: Bool { chatGPT == .refused }

  /// A definite answer about a plan's sign-in.
  private func setChatGPT(_ account: PlanAccount<CodexAccount>) {
    let isAnotherAccount = account.isAnotherAccount(than: chatGPT)
    chatGPT = account
    if account == .refused { preferences.setSignInRefused(by: .chatGPT) }
    else { preferences.setIsSignedIn(account.account != nil, to: .chatGPT) }
    if isAnotherAccount { accountChanged(for: .chatGPT) }
    guard account.account != nil else { hasPreparedTools = false; return }
    guard preferredProvider == .chatGPT, !hasPreparedTools else { return }
    // The first turn with tools then starts at once.
    hasPreparedTools = true
    Task { [codex] in await codex.prepareTools() }
  }

  /// What a check of Codex found. A refused account that Codex goes on naming stays refused.
  private func noteCodex(_ account: CodexAccount?) {
    if account != nil, chatGPT == .refused { return }
    setChatGPT(account.map { .signedIn($0) } ?? .notSignedIn)
  }

  private func setClaudeCodeAccount(_ account: ClaudeCodeAccount?) {
    let plan = account.map { PlanAccount.signedIn($0) } ?? .notSignedIn
    let isAnotherAccount = plan.isAnotherAccount(than: claudePlan)
    claudePlan = plan
    preferences.setIsSignedIn(account != nil, to: .claudeCode)
    if isAnotherAccount { accountChanged(for: .claudeCode) }
  }

  /// A plan refused the saved sign-in. Claude Code itself knows when it's signed out, so its next answer counts.
  private func endSignIn(to provider: CloudProviderID, refusedRequestBegan began: ContinuousClock.Instant) {
    if let signedIn = signedInAt[provider], began < signedIn { return }
    if provider == .chatGPT {
      setChatGPT(.refused)
      chatGPTCheckProgress = .none
    } else {
      setClaudeCodeAccount(nil)
      claudeCodeCheckProgress = .none
    }
    if preferredProvider == provider { modelList = .notLoaded }
  }

  /// What was learned with the last account or key says nothing about this one.
  private func accountChanged(for provider: CloudProviderID) {
    accountChanges[provider, default: 0] += 1
    notificationCenter.post(name: .cloudAccountChanged, object: provider.rawValue)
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
    claudeCodeCheckProgress.forgetResult()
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
      claudeCodeSignIn.note(nil)
      return account.map { .signedIn($0.email) } ?? .notSignedIn
    } catch {
      // Any other failure, such as a timeout, says nothing about the sign-in.
      if let error = error as? ClaudeCodeError, [.notSignedIn, .notSubscription, .notInstalled].contains(error) {
        setClaudeCodeAccount(nil)
      }
      claudeCodeSignIn.note(error.localizedDescription)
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
    let id = UUID()
    claudeCodeCheckProgress = .running(id)
    claudeCodeCheckProgress.finish(id, with: await refreshClaudeCodeAccount(asksShellAgain: true))
  }

  /// Claude Code owns its browser sign-in, so it runs in Terminal while Enigma
  /// checks the shared login status until it is complete.
  func signInToClaudeCode(openScript: @escaping @MainActor (URL) -> Bool) {
    startClaudeCodeTerminal(script: { try $0.runtime.signInScript() }, openScript: openScript,
                            attempts: Self.claudeCodeSignInAttempts, installs: false)
  }

  /// Runs Anthropic's official installer in Terminal, which then signs in, and
  /// waits as sign-in does: Enigma never downloads or bundles Claude Code.
  func installClaudeCode(openScript: @escaping @MainActor (URL) -> Bool) {
    startClaudeCodeTerminal(script: { try $0.runtime.installScript() }, openScript: openScript,
                            attempts: Self.claudeCodeInstallAttempts, installs: true)
  }

  /// Saves a Claude Code the person chose, once it has answered as Claude Code does. Until then, and when it
  /// doesn't, the one from before stays in use.
  @discardableResult
  func chooseClaudeCode(at url: URL) async -> Bool {
    guard !isCheckingClaudeCode, !isWaitingForClaudeCodeSignIn else { return false }
    guard CommandLineToolSearch.isExecutableFile(url.path) else {
      claudeCodeCheckProgress = .none
      claudeCodeSignIn = .failed("That file is not a program Enigma can run. Choose the claude file from your Claude Code install.")
      return false
    }
    var runtime = claudeCode.runtime
    runtime.executable = { url }
    let chosen = ClaudeCodeSubscriptionClient(runtime: runtime, statusTimeout: claudeCode.statusTimeout)
    let id = UUID()
    claudeCodeCheckProgress = .running(id)
    claudeCodeSignIn = .idle
    let check: SignInCheck
    do {
      let account = try await chosen.account()
      preferences.setChosenClaudeCodePath(url.path)
      setClaudeCodeAccount(account)
      check = account.map { .signedIn($0.email) } ?? .notSignedIn
    } catch ClaudeCodeError.notSubscription {
      // It is Claude Code, and definitely not a plan.
      let message = ClaudeCodeError.notSubscription.localizedDescription
      preferences.setChosenClaudeCodePath(url.path)
      setClaudeCodeAccount(nil)
      claudeCodeSignIn.note(message)
      check = .failed(message)
    } catch {
      claudeCodeCheckProgress = .none
      claudeCodeSignIn = .failed("\(url.lastPathComponent) didn't answer as Claude Code does. Choose the claude file from your Claude Code install.")
      return false
    }
    isClaudeCodeAvailable = claudeCode.isInstalled
    claudeCodeCheckProgress.finish(id, with: check)
    return true
  }

  private func startClaudeCodeTerminal(script: (ClaudeCodeSubscriptionClient) throws -> URL,
                                       openScript: @escaping @MainActor (URL) -> Bool, attempts: Int, installs: Bool) {
    guard !isWaitingForClaudeCodeSignIn else { return }
    claudeCodeCheckProgress = .none
    do {
      guard openScript(try script(claudeCode)) else {
        claudeCodeSignIn = .failed(installs ? "Terminal could not be opened to install Claude Code."
          : "Terminal could not be opened to sign in to Claude Code.")
        return
      }
    } catch {
      claudeCodeSignIn = .failed(error.localizedDescription)
      return
    }
    claudeCodeSignIn = .waiting(installs: installs)
    let providerBefore = preferredProvider
    claudeCodeSignInTask = Task {
      // Nothing more to say, unless one of the endings below did.
      defer { if claudeCodeSignIn.isWaiting { claudeCodeSignIn.stopWaiting() } }
      var wasSignedOut = false
      for _ in 0..<attempts {
        do { try await Task.sleep(for: claudeCodeSignInPollInterval) } catch { return }
        isClaudeCodeAvailable = claudeCode.isInstalled
        guard isClaudeCodeAvailable else { continue }
        do {
          let answer = try await claudeCode.account()
          guard !Task.isCancelled else { return }
          guard let account = answer else {
            wasSignedOut = true
            continue
          }
          signedInAt[.claudeCode] = .now
          setClaudeCodeAccount(account)
          claudeCodeSignIn.note(nil)
          clearLists(for: .claudeCode)
          await finishSignIn(to: .claudeCode, providerBefore: providerBefore)
          return
        } catch ClaudeCodeError.notSubscription {
          guard !Task.isCancelled else { return }
          claudeCodeSignIn.note(ClaudeCodeError.notSubscription.localizedDescription)
          // The login that is there from before may be the one being replaced; a new one is the answer.
          if wasSignedOut { return }
        } catch {}
      }
      claudeCodeSignIn.stopWaiting(failure: installs && !isClaudeCodeAvailable
        ? "Claude Code was not installed. Check the Terminal window, then try again."
        : "Claude Code sign-in was not completed. Try again, or check the Terminal window.")
    }
  }

  /// Uses the plan just signed in to, unless the person chose another provider meanwhile: then only its
  /// list is read, for the model picker.
  private func finishSignIn(to provider: CloudProviderID, providerBefore: CloudProviderID) async {
    if preferredProvider == providerBefore { preferredProvider = provider }
    if preferredProvider == provider { await discoverModels(forceRefresh: true) } else { await refreshModelsQuietly(for: provider) }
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
    chatGPTCheckProgress.forgetResult()
    guard !isSigningIn else { return nil }
    // The shell's answer ranks below the folders, so a found Codex needs no shell.
    if asksShellAgain || !codexAvailable() {
      await prepareCodexLookup(asksShellAgain)
      // Signing in or out ends the check.
      guard !Task.isCancelled else { return nil }
    }
    isCodexAvailable = codexAvailable()
    guard isCodexAvailable else {
      guard codexLookupAnswered() else { return .failed(Self.shellTimedOut("Codex")) }
      // A refused account comes back with Codex, so only Codex can say it's gone.
      if chatGPT != .refused { setChatGPT(.notSignedIn) }
      return .notSignedInNeedsCodexDownload
    }
    do {
      let account = try await codex.account()
      guard !Task.isCancelled else { return nil }
      noteCodex(account)
      chatGPTSignIn = .idle
      return chatGPTAccount.map { .signedIn($0.email) } ?? .notSignedIn
    } catch {
      guard !Task.isCancelled else { return nil }
      // Any other failure, such as a timeout, says nothing about the sign-in.
      if let error = error as? CodexError, [.notSignedIn, .signedOut, .notInstalled].contains(error), chatGPT != .refused { setChatGPT(.notSignedIn) }
      chatGPTSignIn = .failed(error.localizedDescription)
      if let error = error as? CodexError, error == .notSignedIn { return .notSignedIn }
      return .failed(error.localizedDescription)
    }
  }

  /// The explicit button: shows progress, then always leaves a result.
  func checkChatGPTSignIn() async {
    guard !isCheckingChatGPT, !isSigningIn else { return }
    let id = UUID()
    chatGPTCheckProgress = .running(id)
    chatGPTCheckProgress.finish(id, with: await refreshChatGPTAccount(asksShellAgain: true))
  }

  /// An answer from before signing in or out would be about the other account.
  private func endChatGPTCheck() {
    chatGPTRefresh?.cancel()
    chatGPTRefresh = nil
    chatGPTCheckProgress = .none
  }

  /// Signs in through Codex's browser login. When no Codex is found, this
  /// first downloads Enigma's pinned copy and then continues without a second click.
  func signInWithChatGPT(openURL: @escaping @Sendable (URL) async -> Bool) {
    guard !isSigningIn else { return }
    endChatGPTCheck()
    chatGPTSignIn = .findingCodex
    let providerBefore = preferredProvider
    loginTask = Task {
      do {
        // The shell may know a Codex the folders don't; ask before downloading.
        await prepareCodexLookup(false)
        if !codexAvailable() {
          chatGPTSignIn = .downloadingCodex(0)
          do {
            try await installCodex { update in await MainActor.run { self.showDownload(update.fractionCompleted) } }
          } catch let error where error is CancellationError || Task.isCancelled {
            // A cancelled transfer can surface as a URL error.
            throw CancellationError()
          } catch {
            throw CodexInstallFailure(error)
          }
          isCodexAvailable = codexAvailable()
          guard isCodexAvailable else { throw CodexInstallFailure(CodexRuntimeError.incomplete) }
        }
        try Task.checkCancellation()
        chatGPTSignIn = .inBrowser
        let account = try await codex.signIn(openURL: openURL)
        signedInAt[.chatGPT] = .now
        setChatGPT(.signedIn(account))
        chatGPTSignIn = .idle
      } catch is CancellationError {
        // Cancelling the download or the browser flow is not a connection error.
        chatGPTSignIn = .idle
        return
      } catch {
        chatGPTSignIn = .failed(error.localizedDescription)
        return
      }
      clearLists(for: .chatGPT)
      await finishSignIn(to: .chatGPT, providerBefore: providerBefore)
    }
  }

  private func showDownload(_ fraction: Double) {
    guard chatGPTSignIn.isDownloading else { return }
    chatGPTSignIn = fraction >= 1 ? .installingCodex : .downloadingCodex(fraction)
  }

  func cancelSignIn() {
    if isSigningIn { loginTask?.cancel() }
  }

  func signOutOfChatGPT() async {
    guard !isSigningIn else { return }
    do {
      try await codex.signOut()
      endChatGPTCheck()
      setChatGPT(.notSignedIn)
      chatGPTSignIn = .idle
      if preferredProvider == .chatGPT { modelList = .notLoaded }
      clearLists(for: .chatGPT)
      await clearingLists?.value
    } catch {
      chatGPTSignIn = .failed(error.localizedDescription)
    }
  }

  func hasAPIKey(for provider: CloudProviderID) -> Bool {
    guard provider != .chatGPT, provider != .claudeCode, provider != .free else { return false }
    if let known = knownKeys[provider] { return known }
    guard let hasKey = try? credentialStore.containsAPIKey(for: provider) else { return false }
    knownKeys[provider] = hasKey
    return hasKey
  }

  private func forgetKeys() {
    knownKeys = [:]
    for (provider, state) in connectionStates where state != .idle && !provider.isPlan && !hasAPIKey(for: provider) {
      connectionStates[provider] = .idle
    }
  }

  func saveAPIKey(_ apiKey: String, for provider: CloudProviderID) throws {
    guard provider != .chatGPT else { throw CodexError.notSignedIn }
    guard provider != .claudeCode else { throw ClaudeCodeError.notSignedIn }
    let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedAPIKey.isEmpty else { return }
    knownKeys[provider] = nil
    try credentialStore.setAPIKey(trimmedAPIKey, for: provider)
    keyChanged(for: provider)
  }

  func removeAPIKey(for provider: CloudProviderID) throws {
    knownKeys[provider] = nil
    try credentialStore.removeAPIKey(for: provider)
    keyChanged(for: provider)
  }

  /// The model list and the last connection check came with the old key, and so may one being fetched.
  private func keyChanged(for provider: CloudProviderID) {
    connectionStates[provider] = .idle
    if provider == .gemini { FreeModelUsage.shared.forgetGemini() }
    if provider == .gemini, preferredProvider == .free { showFreeModels() }
    accountChanged(for: provider)
    clearLists(for: provider)
    if provider == preferredProvider { modelList = .notLoaded }
  }

  private func clearLists(for provider: CloudProviderID) {
    clearingLists = Task { [catalog, clearingLists] in
      await clearingLists?.value
      try? await catalog.clearCache(for: provider)
    }
  }

  func loadCachedModels() async {
    let provider = preferredProvider
    if provider == .free { return showFreeModels() }
    await clearingLists?.value
    if let cached = await catalog.cachedModels(for: provider), provider == preferredProvider {
      modelList.fill(from: cached)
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
    modelList.startLoading(id)
    do {
      await clearingLists?.value
      let discovered = try await catalog.models(
        for: provider,
        forceRefresh: forceRefresh
      )
      // Choosing another provider, or another account or key, ended this load.
      guard modelList.load == id else { return }
      followNewest(for: provider, in: discovered)
      modelList = .loaded(discovered)
      selectDefaultModelIfNeeded()
    } catch {
      let known = Self.endsAccess(error) ? [] : await catalog.lastModels(for: provider)
      guard modelList.load == id else { return }
      // A failed refresh leaves the list on screen, or shows the last one fetched.
      modelList = .failed(error.localizedDescription, showing: Self.endsAccess(error) || models.isEmpty ? known : models)
      if hasLoadedModelList { selectDefaultModelIfNeeded() }
    }
  }

  /// Whether an error means the account can't be used, so its models shouldn't be offered.
  private static func endsAccess(_ error: Error) -> Bool {
    switch error {
    case CloudProviderError.authenticationFailed, CloudProviderError.missingAPIKey: true
    case CodexError.notSignedIn, CodexError.signedOut, CodexError.notInstalled: true
    case ClaudeCodeError.notSignedIn, ClaudeCodeError.notSubscription, ClaudeCodeError.notInstalled: true
    default: false
    }
  }

  /// Free models are listed from what is set up on this Mac, without a network call.
  private func showFreeModels() {
    let models = FreeModelCatalog.available(hasGeminiKey: hasAPIKey(for: .gemini), appleAvailable: isApplePCCAvailable)
    // A free model dropped from the catalogue stops being the choice.
    if preferredProvider == .free, !models.isEmpty, !models.contains(where: { $0.id == preferredModelID }) { preferredModelID = "" }
    modelList = .loaded(models)
    selectDefaultModelIfNeeded()
  }

  /// A list just fetched for the provider in use, by something other than its own load.
  private func show(_ models: [CloudModel]) {
    modelList.refresh(with: models)
    selectDefaultModelIfNeeded()
  }

  /// The daily background refresh of a provider's list: no progress, no error
  /// shown, and on failure the cached list (and the one shown) stays as it was. Returns
  /// false when the refresh failed and is worth retrying soon; a route that isn't signed
  /// in or installed has nothing to refresh, which is not a failure.
  @discardableResult
  func refreshModelsQuietly(for provider: CloudProviderID) async -> Bool {
    let discovered: [CloudModel]
    await clearingLists?.value
    let account = accountChanges[provider]
    do {
      discovered = try await catalog.models(for: provider, forceRefresh: true)
    } catch let error as CodexError where [.notSignedIn, .signedOut, .notInstalled].contains(error) {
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
    // Another account's or key's list says nothing about this one, which is worth asking for soon.
    guard accountChanges[provider] == account else { return false }
    followNewest(for: provider, in: discovered)
    guard provider == preferredProvider else { return true }
    show(discovered)
    return true
  }

  /// A cheap, local sign that the person may use a plan in Enigma, checked before the daily refresh
  /// starts its tool: it was chosen as the provider, one of its models was chosen, or its list is
  /// cached (only a signed-in tool lists models).
  func mayUse(_ provider: CloudProviderID) async -> Bool {
    if preferences.storedPreferredProvider() == provider || preferences.chosenModel(for: provider) != nil { return true }
    return await catalog.hasCachedModels(for: provider)
  }

  func testConnection(to provider: CloudProviderID) async {
    let id = UUID()
    connectionStates[provider] = .testing(id)
    do {
      await clearingLists?.value
      let discovered = try await catalog.models(for: provider, forceRefresh: true)
      // A newer check, or a changed or removed key, has the last word.
      guard connectionStates[provider] == .testing(id) else { return }
      followNewest(for: provider, in: discovered)
      connectionStates[provider] = .connected(discovered.count)
      if provider == preferredProvider { show(discovered) }
    } catch {
      guard connectionStates[provider] == .testing(id) else { return }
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
    if preferredProvider == .chatGPT, preferences.modelChoice(for: .chatGPT) == .automatic {
      showAutomaticChatGPTModel()
      return
    }
    guard preferredModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if preferredProvider == .claudeCode {
      shownModelID = ClaudeCodeSubscriptionClient.defaultModelID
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
  private func showAutomaticChatGPTModel() {
    let automatic = CodexSubscriptionClient.automaticModelID(in: models.isEmpty ? CodexListedModels.shared.models : models)
    if automatic != shownModelID { shownModelID = automatic }
  }

  /// Uses the ChatGPT model File Mode checked when it hands a draft to Cloud mode. That
  /// check uses the chosen model when Codex lists it and otherwise Codex's default, so the
  /// model is either already saved or a fallback, which is shown and not saved.
  func useChatGPTModelFromFileMode(_ modelID: String) {
    preferredProvider = .chatGPT
    shownModelID = modelID
  }
}

extension Notification.Name {
  /// Posted with a provider's ID when its account or key is another one, or gone.
  static let cloudAccountChanged = Notification.Name("CloudSettingsModel.accountChanged")
}
