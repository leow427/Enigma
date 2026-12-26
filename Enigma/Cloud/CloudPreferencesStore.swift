import Foundation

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

  /// The saved model for `provider` and how it was chosen.
  func modelChoice(for provider: CloudProviderID) -> CloudModelChoice {
    let id = defaults.string(forKey: Key.preferredModel(provider)) ?? ""
    guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .automatic }
    if defaults.string(forKey: Key.typedModel(provider)) == id { return .typed(id) }
    let move = defaults.data(forKey: Key.modelMove(provider)).flatMap { try? JSONDecoder().decode(CloudModelMove.self, from: $0) }
    return .picked(id, move: move?.to == id ? move : nil)
  }

  private func save(_ choice: CloudModelChoice, for provider: CloudProviderID) {
    // Once said and answered, there is nothing left to remember.
    let move = choice.move.flatMap { $0.isAnnounced && $0.isConfirmed ? nil : $0 }
    let isTyped = if case .typed = choice { true } else { false }
    defaults.set(choice.modelID, forKey: Key.preferredModel(provider))
    defaults.set(isTyped ? choice.modelID : nil, forKey: Key.typedModel(provider))
    defaults.set(move.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.modelMove(provider))
  }

  /// The model the person chose for `provider`, or nil when none is saved.
  func chosenModel(for provider: CloudProviderID) -> String? { modelChoice(for: provider).modelID }

  /// Uses `modelID`, or the provider's default when it's empty. A different model ends what was known about
  /// the last one, and choosing a refused one tries it again. `isTyped` when it was typed by hand.
  func setPreferredModel(_ modelID: String, for provider: CloudProviderID, isTyped: Bool = false) {
    let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : modelID
    let before = modelChoice(for: provider)
    if id != before.modelID { save(refused: refusedMoves(for: provider).filter { $0.to != modelID }, for: provider) }
    guard let id else { return save(.automatic, for: provider) }
    save(isTyped ? .typed(id) : .picked(id, move: before.modelID == id ? before.move : nil), for: provider)
  }

  // MARK: Following the newest version

  /// Moves the chosen model to the newest version of its line in `models`. Requests already running keep
  /// their own model. True when it moved.
  @discardableResult
  func followNewest(for provider: CloudProviderID, in models: [CloudModel], isAnnounced: Bool = false) -> Bool {
    guard case .picked(let chosen, _) = modelChoice(for: provider) else { return false }
    let refused = refusedMoves(for: provider).map(\.to)
    let ids = models.map(\.id).filter { !refused.contains($0) }
    guard let newest = CloudModelLine.newest(of: chosen, provider: provider, in: ids) else { return false }
    func name(_ id: String) -> String {
      provider == .free ? FreeModelCatalog.displayName(id) : models.first { $0.id == id }?.displayName ?? id
    }
    // Until the newer model has answered, the one before it is the one known to work.
    let earlier = moveOnTrial(for: provider, to: chosen)
    save(.picked(newest, move: CloudModelMove(from: earlier?.from ?? chosen, fromName: earlier?.fromName ?? name(chosen),
                                              to: newest, toName: name(newest), isAnnounced: isAnnounced)), for: provider)
    return true
  }

  func modelMove(for provider: CloudProviderID) -> CloudModelMove? { modelChoice(for: provider).move }

  /// The move to `modelID` while that model hasn't answered yet. Once it has, a failure doesn't undo it.
  func moveOnTrial(for provider: CloudProviderID, to modelID: String) -> CloudModelMove? {
    modelMove(for: provider).flatMap { $0.to == modelID && !$0.isConfirmed ? $0 : nil }
  }

  /// The one line about a move, for the first reply on the newer model; nil once a reply has said it.
  func moveNotice(for route: Route) -> String? {
    unsaidMove(for: route).map { "Now using \($0.move.toName), the newest version of \($0.move.fromName)." }
  }

  /// The same line, which then counts as said.
  @discardableResult
  func takeMoveNotice(for route: Route) -> String? {
    guard let notice = moveNotice(for: route), let unsaid = unsaidMove(for: route) else { return nil }
    var move = unsaid.move
    move.isAnnounced = true
    save(.picked(move.to, move: move), for: unsaid.provider)
    return notice
  }

  private func unsaidMove(for route: Route) -> (provider: CloudProviderID, move: CloudModelMove)? {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID),
          let move = modelMove(for: provider), move.to == route.modelID, !move.isAnnounced else { return nil }
    return (provider, move)
  }

  func confirmMove(for provider: CloudProviderID, to modelID: String) {
    guard var move = moveOnTrial(for: provider, to: modelID) else { return }
    move.isConfirmed = true
    save(.picked(move.to, move: move), for: provider)
  }

  /// Goes back to the version before `modelID`, which isn't tried again until the next daily refresh.
  func undoMove(for provider: CloudProviderID, to modelID: String) {
    guard let move = modelMove(for: provider), move.to == modelID else { return }
    save(refused: refusedMoves(for: provider) + [move], for: provider)
    setPreferredModel(move.from, for: provider)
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

  /// Whether the plan refused the sign-in its program has saved. Kept in the same place, as a word that
  /// older versions read as not signed in.
  func isSignInRefused(by provider: CloudProviderID) -> Bool { defaults.string(forKey: Key.signedIn(provider)) == "refused" }

  func setSignInRefused(by provider: CloudProviderID) { defaults.set("refused", forKey: Key.signedIn(provider)) }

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
