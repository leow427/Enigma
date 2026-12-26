import Foundation
import Synchronization

/// Runs work shortly after launch and then once a day while Enigma runs. The due time is
/// checked against the wall clock every `checkInterval`, so a run that fell due while the
/// Mac slept happens once soon after wake (the sleep's continuous clock ends then), never
/// as a burst of missed runs: the next one is due a full `interval` after a run finishes,
/// or `retryInterval` after one that failed (for example offline at login).
struct DailySchedule: Sendable {
  var initialDelay: TimeInterval = 2 * 60
  var interval: TimeInterval = 24 * 60 * 60
  var retryInterval: TimeInterval = 60 * 60
  var checkInterval: TimeInterval = 10 * 60
  var now: @Sendable () -> Date = { Date() }
  var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

  /// Runs until the task is cancelled (or `sleep` throws). `work` returns false when it
  /// failed and should be retried after `retryInterval`.
  func run(_ work: @Sendable () async -> Bool) async {
    var due = now().addingTimeInterval(initialDelay)
    while !Task.isCancelled {
      let remaining = due.timeIntervalSince(now())
      // A clock set back by more than a day would otherwise delay the next run.
      if remaining > interval { due = now().addingTimeInterval(interval); continue }
      if remaining > 0 {
        do { try await sleep(min(remaining, checkInterval)) } catch { return }
        continue
      }
      let succeeded = await work()
      due = now().addingTimeInterval(succeeded ? interval : retryInterval)
    }
  }
}

/// The daily upkeep of the subscription routes (ChatGPT via Codex, Claude via Claude Code),
/// for the ones that are set up. Metadata only: `account/read`, `model/list` and
/// `claude auth status`, never a model turn. A route
/// whose CLI isn't found runs nothing, and Codex isn't started unless a local sign says the
/// person may use ChatGPT. Failures are silent and keep the cached lists. Providers with a saved
/// key refresh their lists too, and a newer free Gemini model is tried once.
struct SubscriptionModelRefresh: Sendable {
  var codexIsInstalled: @Sendable () -> Bool
  /// A cheap local check (no process) that ChatGPT may be in use, before Codex is started.
  var mayUseChatGPT: @Sendable () async -> Bool
  /// Whether Codex is signed in with ChatGPT, the sign that the person uses the route. Nil when the
  /// check failed, as offline.
  var codexIsSignedIn: @Sendable () async -> Bool?
  /// Runs Codex runtime maintenance; true when it installed a new Codex.
  var maintainCodex: @Sendable (_ usesChatGPT: Bool) async -> Bool
  /// Lets running Codex app servers switch to a newly installed Codex once idle.
  var restartCodexWhenIdle: @Sendable () async -> Void
  /// Whether Codex requests now reach the Codex the lookup finds. False while a process
  /// from an older binary must stay because a reply is streaming.
  var codexIsCurrent: @Sendable () async -> Bool
  var claudeCodeIsInstalled: @Sendable () -> Bool
  /// A cheap local check that Claude Code may be in use, before its CLI is run.
  var mayUseClaudeCode: @Sendable () async -> Bool
  /// Force-refreshes one route's model list, keeping the cached list on failure. False
  /// when it failed and is worth retrying soon.
  var refreshModels: @Sendable (CloudProviderID) async -> Bool
  /// The API providers with a saved key.
  var providersWithKeys: @Sendable () async -> [CloudProviderID]
  /// Finds the newest free Gemini models that answer quickly, from the Gemini list just fetched.
  var checkFreeModels: @Sendable () async -> Void
  /// Lets a newer version that was refused be tried again.
  var forgetRefusedModels: @Sendable () async -> Void

  /// False when a refresh failed, so the schedule retries sooner.
  func run() async -> Bool {
    var succeeded = true
    await forgetRefusedModels()
    if codexIsInstalled(), await mayUseChatGPT() {
      let isSignedIn = await codexIsSignedIn()
      if isSignedIn == nil { succeeded = false }
      let usesChatGPT = isSignedIn == true
      // Maintenance first, so the list comes from the newer Codex when one was installed.
      if await maintainCodex(usesChatGPT) { await restartCodexWhenIdle() }
      if usesChatGPT {
        // An old process would list (and cache for a day) the old binary's models; retry
        // in an hour instead, once the reply has finished and the new Codex runs.
        if !(await codexIsCurrent()) { succeeded = false }
        else if !(await refreshModels(.chatGPT)) { succeeded = false }
      }
    }
    // The catalog checks Claude Code's sign-in before listing its models.
    if claudeCodeIsInstalled(), await mayUseClaudeCode(), !(await refreshModels(.claudeCode)) { succeeded = false }
    for provider in await providersWithKeys() {
      let refreshed = await refreshModels(provider)
      // Offline, a check would learn nothing and still count as today's.
      if refreshed, provider == .gemini { await checkFreeModels() }
      if !refreshed { succeeded = false }
    }
    return succeeded
  }

  @MainActor
  static func live(settings: CloudSettingsModel = .shared) -> SubscriptionModelRefresh {
    SubscriptionModelRefresh(
      codexIsInstalled: { CodexRuntimeConfiguration.executableURL() != nil },
      mayUseChatGPT: { await settings.mayUse(.chatGPT) },
      codexIsSignedIn: {
        if await settings.isChatGPTRefused { return false }
        do { return try await CodexSubscriptionClient.live.account() != nil }
        catch CodexError.notSignedIn, CodexError.signedOut, CodexError.notInstalled { return false }
        catch { return nil }
      },
      maintainCodex: { usesChatGPT in
        await CodexRuntime.maintainDaily(usesChatGPT: usesChatGPT,
                                         systemExecutable: CodexRuntime.systemExecutable()).installed
      },
      restartCodexWhenIdle: {
        await CodexAppServer.shared.restartWhenIdle()
        await CodexAppServer.fileMode.restartWhenIdle()
      },
      // The list is read through the shared server; File Mode lists models on its own.
      codexIsCurrent: { await CodexAppServer.shared.usesCurrentExecutable() },
      claudeCodeIsInstalled: { ClaudeCodeSubscriptionClient.live.isInstalled },
      mayUseClaudeCode: { await settings.mayUse(.claudeCode) },
      refreshModels: { provider in await settings.refreshModelsQuietly(for: provider) },
      providersWithKeys: { await settings.providersWithKeys },
      checkFreeModels: { await settings.checkFreeModels() },
      forgetRefusedModels: { await settings.forgetRefusedModels() }
    )
  }
}

extension Notification.Name {
  /// Posted with a provider's ID when a newer model was refused and the choice went back.
  static let newestModelRefused = Notification.Name("NewestModelProvider.refused")
}

/// Runs a request on the newer version a choice was moved to and, when the provider refuses it before the
/// reply starts, answers with the version before it. Once that has worked, the choice goes back.
struct NewestModelProvider: ChatProvider, ToolCallingChatProvider {
  let base: any ChatProvider
  let provider: CloudProviderID
  let preferences: CloudPreferencesStore

  /// `base`, unless the choice was moved to a model that hasn't answered yet, or a newer version was refused.
  static func wrapping(_ base: any ChatProvider, for provider: CloudProviderID,
                       preferences: CloudPreferencesStore = CloudPreferencesStore()) -> any ChatProvider {
    preferences.moveOnTrial(for: provider, to: preferences.preferredModel(for: provider)) != nil || !preferences.refusedMoves(for: provider).isEmpty
      ? NewestModelProvider(base: base, provider: provider, preferences: preferences) : base
  }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    run(request) { request, _ in base.stream(request) }
  }

  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> {
    run(request) { request, start in
      guard let tools = base as? any ToolCallingChatProvider else {
        return AsyncThrowingStream { $0.finish(throwing: CloudProviderError.invalidResponse) }
      }
      return tools.stream(request, toolbox: StartingToolbox(base: toolbox, start: start))
    }
  }

  private func run(_ request: ChatRequest,
                   stream: @escaping @Sendable (ChatRequest, ReplyStart) -> AsyncThrowingStream<ChatEvent, Error>)
    -> AsyncThrowingStream<ChatEvent, Error> {
    let modelID = request.route.modelID
    // A turn keeps its route, so what follows a refusal in the same turn still names the refused model.
    if let refused = preferences.refusedMoves(for: provider).first(where: { $0.to == modelID }) {
      return CloudToolLoop.stream { continuation in
        continuation.yield(.activity(.answeredBy(refused.fromName)))
        for try await event in stream(request.using(refused.from), ReplyStart {}) { continuation.yield(event) }
      }
    }
    guard let move = preferences.moveOnTrial(for: provider, to: modelID) else { return stream(request, ReplyStart {}) }
    return CloudToolLoop.stream { continuation in
      let start = ReplyStart { preferences.confirmMove(for: provider, to: move.to) }
      do {
        for try await event in stream(request, start) {
          if case .token = event { start.begin() }
          continuation.yield(event)
        }
      } catch where !start.hasBegun && Self.refuses(error) {
        try Task.checkCancellation()
        let earlier = ReplyStart {
          goBack(from: move)
          continuation.yield(.activity(.notice("Answered with \(move.fromName), because \(move.toName) didn't work.")))
          continuation.yield(.activity(.answeredBy(move.fromName)))
        }
        do {
          for try await event in stream(request.using(move.from), earlier) {
            if case .token = event { earlier.begin() }
            continuation.yield(event)
          }
        } catch { throw laterCloudError(error) }
      }
    }
  }

  /// A file task on ChatGPT. A failed one has already given up its access to the files, so it isn't sent
  /// again: the choice goes back and the person is told to.
  static func streamFiles(_ codex: CodexSubscriptionClient, _ request: ChatRequest, fileTools: AgentFileTools,
                          preferences: CloudPreferencesStore = CloudPreferencesStore()) -> AsyncThrowingStream<ChatEvent, Error> {
    let wrapper = NewestModelProvider(base: codex, provider: .chatGPT, preferences: preferences)
    guard let move = preferences.moveOnTrial(for: .chatGPT, to: request.route.modelID) else {
      return codex.stream(request, fileTools: fileTools)
    }
    return CloudToolLoop.stream { continuation in
      let start = ReplyStart { preferences.confirmMove(for: .chatGPT, to: move.to) }
      do {
        for try await event in codex.stream(request, fileTools: fileTools) {
          if case .token = event { start.begin() }
          continuation.yield(event)
        }
      } catch where !start.hasBegun && refuses(error) {
        try Task.checkCancellation()
        wrapper.goBack(from: move)
        throw CloudProviderError.providerMessage("\(move.toName) didn't work, so Enigma went back to \(move.fromName). Try again.")
      }
    }
  }

  private func goBack(from move: CloudModelMove) {
    preferences.undoMove(for: provider, to: move.to)
    NotificationCenter.default.post(name: .newestModelRefused, object: provider.rawValue)
  }

  /// Whether `error` may be about the model or how it's asked: another version may answer. A limit, the
  /// connection, the key and the account aren't, even when the error names the model.
  static func refuses(_ error: Error) -> Bool {
    switch error {
    case CloudProviderError.requestFailed(let status, _): [400, 403, 404].contains(status)
    case CloudProviderError.unsupportedModel, CodexError.refused: true
    default: false
    }
  }
}

/// Runs its closure once, when a reply starts: at its first text or its first tool call, since a tool
/// that has run can't be run again.
private final class ReplyStart: Sendable {
  private let began = Mutex(false)
  private let onBegin: @Sendable () -> Void

  init(_ onBegin: @escaping @Sendable () -> Void) { self.onBegin = onBegin }

  var hasBegun: Bool { began.withLock { $0 } }

  func begin() {
    let isFirst = began.withLock { began in
      defer { began = true }
      return !began
    }
    if isFirst { onBegin() }
  }
}

/// `base`, reporting the first call.
private struct StartingToolbox: AgentToolbox {
  let base: any AgentToolbox
  let start: ReplyStart
  var instructions: String { base.instructions }
  var definitions: [AgentToolDefinition] { base.definitions }
  var requiredTool: String? { base.requiredTool }
  var stepBudget: ToolStepBudget? { base.stepBudget }
  func phase(for name: String) -> AssistantActivity.Phase { base.phase(for: name) }
  func execute(name: String, arguments: CodexValue) async -> AgentToolResult {
    start.begin()
    return await base.execute(name: name, arguments: arguments)
  }
}

private extension ChatRequest {
  func using(_ modelID: String) -> ChatRequest {
    ChatRequest(sessionID: sessionID, messages: messages, route: route.using(modelID), image: image,
                allowsCloudImages: allowsCloudImages, providerSearch: providerSearch)
  }
}
