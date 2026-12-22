import AppKit
import Combine
import Foundation
import Synchronization

@MainActor
final class LocalChatViewModel: ObservableObject {
  static let shared = LocalChatViewModel(engine: LlamaCPPModelEngine(), modelAdvisor: .shared,
                                         webSearch: OnDeviceSearchProvider.live(), braveSearch: BraveSearchClient(),
                                         searchSettings: .shared,
                                         locationProvider: LocationService.shared, nativeToolsEnabled: NativeTools.isEnabled)

  /// The chat's request lifecycle. Model installs report through `modelOperation`.
  enum State: Equatable {
    case idle
    case preparing
    case refiningSearch
    case searching
    case streaming
    case failed(String)
  }

  /// Installing, deleting or measuring a local model, separate from chat.
  enum ModelOperation: Equatable {
    case downloading(ModelDownloadProgress)
    case waitingToInstall
    case installing
    case deleting
    case benchmarking

    /// A download runs beside chat. Committing an install, deleting and the
    /// performance check change or measure the engines, so chat waits for them.
    var blocksChat: Bool {
      switch self {
      case .downloading, .waitingToInstall: false
      case .installing, .deleting, .benchmarking: true
      }
    }
  }

  struct ActiveRequest: Equatable {
    let id: UUID
    let route: Route
    let modelDisplayName: String

    var displayName: String {
      if route.mode == .local { return "Local · \(modelDisplayName)" }
      let provider = CloudProviderID(rawValue: route.providerID)?.displayName ?? route.providerID
      return "Cloud · \(provider) · \(modelDisplayName)"
    }
  }

  typealias Sleep = @Sendable (Duration) async throws -> Void

  @Published private(set) var sessions: [ChatSession]
  /// The tour's scripted reply while it plays.
  private var tourReply: Task<Void, Never>?
  @Published private(set) var selectedSessionID: UUID? {
    // Another chat has its own usage, known after its next preparation.
    didSet {
      guard selectedSessionID != oldValue else { return }
      if oldValue != nil { contextUsage = nil }
      // An edit handed back is for the chat it was typed in, while it's still open (F9).
      returnedEdit = nil
    }
  }
  /// The chat whose last accepted request used Messages, typed or recognized. It lets a
  /// follow-up like "send her a message saying …" carry Messages over. In memory only:
  /// cleared by any other accepted request, a new chat, and switching chats.
  @Published private(set) var messagesFollowUpSessionID: UUID?
  var previousTurnUsedMessages: Bool {
    messagesFollowUpSessionID != nil && messagesFollowUpSessionID == selectedSessionID
  }
  @Published private(set) var installedModel: LocalModel?
  /// The model downloading, or the last one downloaded this launch.
  @Published private(set) var downloadedModelName: String?
  /// A local model picked while a reply ran, loaded once the chat is free (B21).
  @Published private(set) var pendingModelID: String?
  @Published private(set) var installedModels: [LocalModel] = []
  @Published private(set) var contextNotice: String?
  /// The selected chat's share of its route's budget, after its last preparation (F35).
  @Published private(set) var contextUsage: ContextUsage?
  private let compactor = ChatCompactor()
  @Published private(set) var activity: AssistantActivity?
  /// Shown above the next reply, then cleared, such as free models running out (F34).
  var nextReplyNotice: String?
  static let longContextNotice = "Answered in the cloud: the latest messages are too long for this Mac."
  private var activityMessageID: UUID?
  @Published private(set) var activeRequest: ActiveRequest? {
    didSet {
      lastRequestActivityAt = .now
      // A request can change route on the way, such as an offline screen request answered on this Mac.
      if let activeRequest, activeRequest != oldValue {
        lastRouteName = activeRequest.displayName
        if activeRequest.displayName != oldValue?.displayName || activeRequest.id != oldValue?.id {
          log.record("Request \(activeRequest.id == oldValue?.id ? "moved to" : "started"): \(logName(of: activeRequest))")
        }
      }
    }
  }
  /// The route and model of the last request this launch, for bug reports (F12).
  private(set) var lastRouteName: String?
  /// Events only: never a prompt, a reply or a failure's text.
  private let log: EnigmaLog
  /// The running request's timings, until its line is in the log.
  private var trace: RequestTrace?
  /// Whether `state` is getting back the failure it had before a deferred model switch.
  private var isRestoringFailure = false
  /// That failure, while the model switches. Leaving the chat drops it.
  private var failureToRestore: (state: State, failure: ReplyFailure?)?
  @Published private(set) var autoRouteDecision: AutoRouter.Decision?
  @Published private(set) var screenRouteDecision: ScreenRoutingPolicy.Decision?
  @Published private(set) var state: State = .idle {
    didSet {
      lastRequestActivityAt = .now
      // The failure's text can quote a provider's reply, so only the fact is logged. A request
      // that started has its own line (`endTrace`).
      if case .failed = state, state != oldValue, trace == nil, !isRestoringFailure { log.record("A request was refused") }
      // A notice is about the reply it was set for; one that never started mustn't label a later one.
      if case .failed = state { nextReplyNotice = nil } else { failure = nil }
    }
  }
  /// What the failure's card says, while `state` is failed.
  @Published private(set) var failure: ReplyFailure?
  /// The running request's message may have left this Mac before now, in an earlier try or on another
  /// route, so its failure can't say that nothing was sent.
  private var mayHaveLeft = false
  /// Questions in the open chats known not to have left this Mac. One from before this launch isn't
  /// here, since nothing says where it went.
  private var questionsKeptHere: Set<UUID> = []
  /// A message that never reached its chat may have left, and may be sent again from the composer at
  /// any time, so this stays true.
  private var unsentMayHaveLeft = false
  /// When a request last started, streamed, or ended, failed or not. In
  /// memory only: a failure doesn't move its chat in Recents, but it still
  /// counts as use for the 5-minute return.
  private(set) var lastRequestActivityAt: Date?
  @Published private(set) var modelOperation: ModelOperation?
  /// The last install, delete or model switch failure, apart from the chat's
  /// own `state`. Cleared when the next model operation starts.
  @Published private(set) var modelFailure: String?
  /// `modelFailure` is that the list of installed models can't be read, which `startNewModelList` ends.
  @Published private(set) var needsNewModelList = false
  @Published private(set) var benchmarkNotice: String?
  private let modelAdvisor: LocalModelAdvisor?

  @Published private(set) var attachedContexts: [ConversationContext] = []
  @Published private(set) var selectionRevisions: [UUID: SelectionRevision] = [:]
  @Published private(set) var isApplyingSelection = false
  let selectionEditingSettings: SelectionEditingSettings
  /// Pastes a revision: its text, its selection, and whether it's automatic.
  private let replaceSelection: @MainActor (String, UUID, Bool) async -> Bool
  /// Why the last replacement wasn't sent, when that is known.
  var replacementProblem: @MainActor () -> String? = { SelectionContextService.shared.replacementProblem }
  private var selectionEditRequest: (id: UUID, contextID: UUID, automatic: Bool)?
  /// The source material the active request carries, for refining its search query.
  private var requestSource: (contexts: [ConversationContext], draft: String?) = ([], nil)
  private var replacementTask: Task<Void, Never>?
  private var selectionSettingsObservation: AnyCancellable?
  /// The panel's chat while it's still temporary: kept in memory, never saved.
  private var temporarySessionID: UUID?
  /// The chat the attached selection belongs to: the panel's temporary chat,
  /// and the same chat once it opens in the full window, where it's written
  /// once its first question lands, unless it's kept private.
  private var selectionSessionID: UUID?
  var isTemporaryChat: Bool { selectedSessionID != nil && selectedSessionID == temporarySessionID }
  /// The open chat is the one the selection was captured for.
  var isSelectionChat: Bool { selectedSessionID != nil && selectedSessionID == selectionSessionID }
  /// The chat just opened in the window from the panel, which says once
  /// whether it's now saved or stays private.
  struct OpenedSelectionChat: Equatable {
    let id: UUID
    let isPrivate: Bool
  }
  @Published private(set) var openedSelectionChat: OpenedSelectionChat?
  /// The chats Recents lists: every chat but a temporary one and one with no
  /// messages, apart from the selection's chat that just moved to the window.
  var historySessions: [ChatSession] {
    sessions.filter { $0.id != temporarySessionID && (!$0.messages.isEmpty || $0.id == selectionSessionID) }
  }
  /// The open chat's messages. While a reply is regenerated, the turn it replaces is left out
  /// (F3): it stays in the chat, and on disk, until the new reply's first token.
  var messages: [ChatMessage] {
    let all = selectedSession?.messages ?? []
    guard let pendingResend, pendingResend.saved.id == selectedSessionID else { return all }
    return all.filter { !pendingResend.replacedIDs.contains($0.id) }
  }

  /// A resend under way (F3): the chat as saved before it, the messages it replaces, and
  /// whether the replaced turn searched (nil for an edit, which decides as typed text does).
  private struct PendingResend {
    let saved: ChatSession
    let replacedIDs: Set<UUID>
    let searched: Bool?
    /// An edit's message and text (F9), handed back if the edit's reply never starts.
    let edit: ReturnedEdit?
    let removed: @MainActor (Set<UUID>) -> Void
  }
  private var pendingResend: PendingResend?
  /// An edit in the open chat whose reply never started (F9): its message reopens its editor with
  /// this text. Leaving the chat drops it.
  struct ReturnedEdit: Equatable {
    let messageID: UUID
    let text: String
  }
  @Published private(set) var returnedEdit: ReturnedEdit?

  /// The text of an edit to `messageID` that never started, once.
  func takeReturnedEdit(for messageID: UUID) -> String? {
    guard let returnedEdit, returnedEdit.messageID == messageID else { return nil }
    self.returnedEdit = nil
    return returnedEdit.text
  }

  /// The selected chat's summary, as requests send it.
  var appliedSummary: ChatSummary? { selectedSession?.summary }

  private var requestMessages: [ChatMessage] { messages.map { message in
    var copy = message
    // Earlier messages keep the selection they were sent with, as part of the
    // chat: removing it later only stops /edit and /translate using it (B22).
    // Request-only instructions never carry over.
    copy.selectionResponseMode = nil
    copy.selectionDraft = nil
    return copy
  } }

  /// The attached contexts the model has seen: carried by an earlier message
  /// that has a reply. Request preparation leaves out a turn whose reply is
  /// empty, failed or stopped before any text, so its selection doesn't count.
  var sentContextIDs: Set<UUID> { Self.sentContextIDs(in: messages) }

  static func sentContextIDs(in messages: [ChatMessage]) -> Set<UUID> {
    var sent = Set<UUID>()
    for (index, message) in messages.enumerated() where message.role == .user && index + 1 < messages.count {
      let reply = messages[index + 1]
      guard let contexts = message.contexts, reply.role == .assistant,
            !message.content.isEmpty, !reply.content.isEmpty else { continue }
      sent.formUnion(contexts.map(\.id))
    }
    return sent
  }

  /// The history Auto estimates a request's size from: what the model will
  /// receive, with the selection an earlier message carried.
  var autoRoutingContextMessages: [ChatMessage] { requestMessages.map(ConversationContextPrompt.expand) }

  /// The latest proposed revision of an attached selection, and the reply it came from.
  private var latestSelectionRevision: (revision: SelectionRevision, message: ChatMessage)? {
    for message in messages.reversed() {
      if let revision = selectionRevisions[message.id], attachedContexts.contains(where: { $0.id == revision.contextID }) {
        return (revision, message)
      }
    }
    return nil
  }

  private var latestSelectionDraft: String? { latestSelectionRevision?.revision.text }

  /// A revision card still waiting to be applied or dismissed, ready or
  /// failed. An automatic revision shows no card unless its paste failed.
  var hasPendingSelectionRevision: Bool {
    messages.contains { message in
      guard let revision = selectionRevisions[message.id], !revision.automatic else { return false }
      return (revision.status == .ready || revision.status == .failed)
        && attachedContexts.contains { $0.id == revision.contextID }
    }
  }

  /// The latest draft, when the user changed it by hand: the model hasn't seen
  /// those changes, while its own revision is already in the conversation.
  private var manuallyEditedSelectionDraft: String? {
    guard let latest = latestSelectionRevision,
          latest.revision.text != SelectionRevisionResponse.parse(latest.message.content)?.text else { return nil }
    return latest.revision.text
  }

  /// The user's message with the source material this request needs. The
  /// selection goes with the first message only; later messages are ordinary
  /// turns that can refer back to it in the history. `/edit` is the exception:
  /// it always gets the selection, and the latest draft, to revise. So is a
  /// `/translate` with no text of its own, which translates the selection.
  private func contextualMessage(_ prompt: String, responseInstructions: Bool = true) -> ChatMessage {
    var message = ThinkCommand.message(prompt)
    let mode = SelectionResponseMode(prompt: prompt)
    let contexts = Self.requestContexts(attached: attachedContexts, sent: sentContextIDs,
                                        resendsSelection: SelectionResponseMode.usesSelectionAgain(prompt: prompt))
    message.contexts = contexts.isEmpty ? nil : contexts
    message.turnKind = contexts.isEmpty ? .chat : .selection
    if responseInstructions {
      message.selectionResponseMode = Self.responseMode(mode, attached: attachedContexts, request: contexts)
    }
    message.selectionDraft = mode == .edit ? latestSelectionDraft : manuallyEditedSelectionDraft
    return message
  }

  /// The attached contexts a request carries: those the model hasn't seen,
  /// or all of them for `/edit` and a standalone `/translate`.
  static func requestContexts(attached: [ConversationContext], sent: Set<UUID>,
                              resendsSelection: Bool) -> [ConversationContext] {
    resendsSelection ? attached : attached.filter { !sent.contains($0.id) }
  }

  /// Which Selection Context instructions a request gets: the request's own
  /// command when it carries the selection, the follow-up guidance once the
  /// selection is only in the history, and translation guidance for `/translate`.
  static func responseMode(_ mode: SelectionResponseMode, attached: [ConversationContext],
                           request: [ConversationContext]) -> SelectionResponseMode? {
    if request.contains(where: { $0.kind == .selectedText }) || mode == .translate { return mode }
    return attached.contains { $0.kind == .selectedText } ? .followUp : nil
  }

  func removeContext(id: UUID) {
    replacementTask?.cancel()
    selectionEditRequest = nil
    attachedContexts.removeAll { $0.id == id }
    SelectionContextService.shared.discardTarget()
  }

  /// F27: the selected model turned file edits and sending messages off or on. Cleared on the next send.
  func noteSensitiveTools(allowed: Bool) {
    contextNotice = allowed ? SensitiveTools.backOn : installedModel.map { SensitiveTools.offNotice($0.displayName) }
  }

  /// The selection shortcut found nothing to ask about, so this chat stayed open.
  func selectionNotCaptured(_ notice: String) { contextNotice = notice }

  /// F10: the ghost button's temporary chat. Temporary like a selection's, but not a selection
  /// chat, so none of the selection's behaviour, such as the Accessibility card.
  func startGhostChat() {
    SelectionContextService.shared.discardTarget()
    startTemporaryChat(context: nil, isSelectionChat: false)
  }

  func startTemporaryChat(context: ConversationContext?, isSelectionChat: Bool = true) {
    stopStreaming()
    clearQueue()
    leaveEmptyChat(for: nil)
    discardTemporaryChat()
    files.restoreSelection(nil)
    contextNotice = nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    failureToRestore = nil
    let session = ChatSession(title: "Temporary chat")
    temporarySessionID = session.id
    selectionSessionID = isSelectionChat ? session.id : nil
    sessions.append(session)
    selectedSessionID = session.id
    messagesFollowUpSessionID = nil
    appleMessages.issue = nil
    files.conversationID = session.id
    attachedContexts = context.map { [$0] } ?? []
    if case .failed = state { state = .idle }
  }

  /// Leaving the selection's chat: the selection and its drafts go, and so
  /// does the chat itself while it's still temporary. A chat that moved to
  /// the window goes too while it's still empty, as when its first question
  /// was stopped or failed before reaching it, so abandoned sends don't fill
  /// Recents with empty chats. An empty one was never written, so the saved
  /// file needs no change.
  private func discardTemporaryChat() {
    replacementTask?.cancel(); replacementTask = nil
    selectionEditRequest = nil
    selectionRevisions = [:]
    if let temporarySessionID {
      sessions.removeAll { $0.id == temporarySessionID }
      endToolSessions([temporarySessionID])
      files.discardChanges(inTemporaryChat: temporarySessionID)
    }
    if let selectionSessionID, selectionSessionID != temporarySessionID,
       sessions.first(where: { $0.id == selectionSessionID })?.messages.isEmpty == true {
      sessions.removeAll { $0.id == selectionSessionID }
      endToolSessions([selectionSessionID])
    }
    temporarySessionID = nil
    selectionSessionID = nil
    openedSelectionChat = nil
    attachedContexts = []
  }

  /// The panel's chat opened in the full window: a request for its first
  /// question started, or ⌘O or Open in window was used before that. By
  /// default it becomes an ordinary chat at the top of Recents, written and
  /// titled from its first question once that lands; until now nothing of it
  /// was written. With "Keep selection chats private" on, read now, it stays
  /// temporary: never saved, out of Recents, and gone with the next chat. The selection stays
  /// attached for /edit and Replace text, in memory only: selected text is
  /// never written to disk.
  func openTemporaryChatInWindow() {
    guard let id = temporarySessionID, let index = sessions.firstIndex(where: { $0.id == id }) else { return }
    guard !selectionEditingSettings.keepsChatsPrivate else {
      openedSelectionChat = OpenedSelectionChat(id: id, isPrivate: true)
      return
    }
    temporarySessionID = nil
    files.keepChanges(ofTemporaryChat: id)
    // Titled like any new chat: from its first question once that's in it. A
    // question still being prepared isn't, and may never be, if it fails.
    let question = sessions[index].messages.first { $0.role == .user }?.content
    sessions[index].title = question.map(ChatSession.title(for:)) ?? "New Chat"
    // It goes to the top of Recents, selected.
    sessions[index].lastActivityAt = .now
    openedSelectionChat = OpenedSelectionChat(id: id, isPrivate: false)
    sortAndPersistSessions(changed: id)
    // Its first reply finished while it was temporary, so it's titled now (F38).
    if let pending = untitledTemporaryChat, pending.id == id, activeRequest == nil {
      titleInBackground(sessionID: id, route: pending.route)
    }
  }

  // Presentation is immediate; persistence still waits for successful preparation.
  @Published private(set) var pendingUserMessage: ChatMessage?
  @Published private(set) var hasReceivedResponse = false
  private struct HeldText {
    let text: String
    let messageID: UUID
    let sessionID: UUID
  }
  /// Reply text received but not shown yet, for at most `textInterval`.
  private var heldText: HeldText?
  private var heldTextTask: Task<Void, Never>?
  private var lastTextShownAt: ContinuousClock.Instant?
  /// About 30 updates a second (owner, 2026-12-21). Tests change it.
  var textInterval: Duration = .milliseconds(33)
  var presentationMessages: [ChatMessage] {
    guard let pendingUserMessage, !messages.contains(where: { $0.id == pendingUserMessage.id }) else { return messages }
    return messages + [pendingUserMessage]
  }
  var isWaitingForResponse: Bool { activeRequest != nil && !hasReceivedResponse }

  /// Messages typed while a reply ran, for the open chat. Memory only: a
  /// message is saved once it's sent, by the usual path.
  @Published private(set) var messageQueue = MessageQueue()
  /// Sends a queued message on the route selected now, calling the closure
  /// once its request is accepted. AppShellView owns routing and commands.
  var queuedMessageSender: (@MainActor (QueuedMessage, _ onAccepted: @escaping @MainActor () -> Void) -> Void)?
  /// The queued message whose request is running, and whether it reached the chat.
  private var queuedInFlight: (message: QueuedMessage, accepted: Bool)?

  var selectedSession: ChatSession? {
    guard let selectedSessionID else { return nil }
    return sessions.first(where: { $0.id == selectedSessionID })
  }

  /// Whether the composer and chat controls must wait. A model download does not count.
  var isBusy: Bool { isChatActive || modelOperation?.blocksChat == true }

  /// A request, or other chat work, is running.
  var isChatActive: Bool {
    if isApplyingSelection || activeRequest != nil || generationTask != nil || files.isWorking || files.isPicking { return true }
    switch state {
    case .preparing, .refiningSearch, .searching, .streaming: return true
    case .idle, .failed: return false
    }
  }

  /// A model install, delete or performance check is running, until it acknowledges cancellation.
  /// A reply, or File Mode's work, is under way. False while a model loads, a file is picked or `/compact` runs.
  var isWritingReply: Bool { (activeRequest != nil || files.isWorking) && !(activeRequest != nil && trace?.isCompact == true) }

  /// A model is being downloaded or installed. False while one is checked or deleted.
  var isInstallingModel: Bool {
    switch modelOperation {
    case .downloading, .waitingToInstall, .installing: true
    case .deleting, .benchmarking, nil: false
    }
  }

  var isManagingModels: Bool { installationTask != nil || modelOperation != nil }

  /// Installing, selecting, deleting, importing and measuring models wait for
  /// any model operation and for the current request.
  var canChangeModels: Bool { !isBusy && !isManagingModels }

  let files: FileModeCoordinator
  let appleMessages: MessagesCoordinator
  /// The open permission card for tools a capable model calls on its own (F32).
  let toolPermissions: ToolPermissionCoordinator
  /// Fires when something starts to wait for the person: a request ended, or a card asks. For the menu bar's dot.
  var waitingMoments: AnyPublisher<Void, Never> {
    let ended = $activeRequest.map { $0 != nil }.removeDuplicates().dropFirst().filter { !$0 }.map { _ in }
    let asks = [appleMessages.$pendingSend.map { $0 != nil }.eraseToAnyPublisher(),
                appleMessages.$pendingChoice.map { $0 != nil }.eraseToAnyPublisher(),
                toolPermissions.$pending.map { $0 != nil }.eraseToAnyPublisher(),
                files.$confirmation.map { $0 != nil }.eraseToAnyPublisher()]
    return Publishers.MergeMany(asks).filter { $0 }.map { _ in }.merge(with: ended).eraseToAnyPublisher()
  }
  /// F32's switch for this chat: flagged routes take `submitNative` only while it's on.
  let nativeToolsEnabled: Bool
  /// F38's model-written titles. Off in the test host unless a test asks, so other tests' stub engines see only their own requests.
  private let writesTitles: Bool
  private var warmUpTask: Task<Void, Never>?
  /// When the last warm-up started, its model, and the typed commands it read. Another model or
  /// other commands need another prefix, so they warm at once.
  private var lastWarmUp: (at: ContinuousClock.Instant, modelID: String, commands: Set<SlashCommand>)?
  /// A model whose warm-up failed isn't loaded in the background again until the next send.
  private var unwarmableModelID: String?
  /// The latest draft change while a warm-up ran, looked at again once it ends.
  private var draftDuringWarmUp: (draft: String, mode: ChatMode, hasScreenshot: Bool)?
  var isWarmingUp: Bool { warmUpTask != nil }
  /// What the selection tools proposed during the running flagged request, for its reply.
  private var nativeProposals: NativeProposals?
  /// The providers whose own web search flagged cloud turns may use (F30). Tests pin either backend.
  private let nativeWebSearchProviders: Set<CloudProviderID>
  /// Providers and models whose search was unavailable this run. Never saved.
  private var nativeWebSearchAvailability = NativeWebSearchAvailability()
  typealias MessagesToolboxFactory = @MainActor (@escaping @Sendable (MessagesSendApproval) async -> Bool) -> any AgentToolbox
  private let makeMessagesToolbox: MessagesToolboxFactory
  private let messagesAccess: @Sendable () throws -> Void
  private let localToolRuntime: @Sendable (LocalModel) -> Bool
  private let fileInference: any LocalToolInference
  private let fileCodex: CodexSubscriptionClient
  private let fileCloudAvailability: WorkspaceWritePolicy.CloudCheck
  private let engine: any LocalModelEngine
  private let visionEngine: any LocalVisionServing
  private let searchSettings: WebSearchSettings?
  private let locationProvider: (any LocationProviding)?
  private var requestLocationContext: String?
  /// Whether this Mac has no network now, for errors that don't say so themselves.
  var isOffline: @MainActor () -> Bool = { ScreenConnectivity.shared.isOffline }
  /// `find_places` and `get_weather` on capable turns (F29 CP6); replaceable in tests.
  /// Offline in the test host, so a default-built chat never reaches Apple Maps or Open-Meteo (D139).
  var placeSearch: any PlaceSearching = TestHost.isActive ? MapKitPlaceSearch.offline : MapKitPlaceSearch()
  var weatherLookup: any WeatherLooking = TestHost.isActive ? OpenMeteoWeather(client: OfflineSearchHTTPClient())
    : OpenMeteoWeather()
  var weatherGeocoder: any Geocoding = TestHost.isActive ? OpenMeteoGeocoder(client: OfflineSearchHTTPClient())
    : OpenMeteoGeocoder()
  /// Chats and providers whose share-location card was declined (D89): their places, weather and
  /// web_search tools get no location until a later Allow. In memory only: never saved.
  private var declinedLocations: Set<String> = []
  /// The running request's places for its reply's map card, by message, until the reply ends.
  /// In memory only: never saved.
  private var replyPlaces: [UUID: [MapPlace]] = [:]
  /// Weather cards for a reply that isn't in the chat yet; they go on it as it lands (F36).
  private var pendingWeatherCards: [UUID: [WeatherCardModel]] = [:]
  /// On-device search, the default for everyone (D128).
  private let webSearch: any WebSearchProvider
  /// Brave, used only while a Brave key is saved (D128, D129). Nil in tests unless one injects it,
  /// so a test can't reach Brave's network.
  private let braveSearch: (any WebSearchProvider)?
  private let cloudProviders: CloudProviderRegistry
  let sessionWriter: ChatSessionWriter
  private let idleUnloadDelay: Duration
  private let sleep: Sleep
  private var generationTask: Task<Void, Never>?
  private var installationTask: Task<Void, Never>?
  /// Asks before a model is downloaded over a connection that may cost money. Takes its name and bytes.
  typealias AllowsDownload = @MainActor @Sendable (String, Int64) async -> Bool
  private let allowsDownload: AllowsDownload
  private var idleUnloadTask: Task<Void, Never>?

  init(
    engine: any LocalModelEngine,
    selectionEditingSettings: SelectionEditingSettings = .shared,
    replaceSelection: @escaping @MainActor (String, UUID, Bool) async -> Bool = {
      await SelectionContextService.shared.replace(with: $0, contextID: $1, automatic: $2)
    },
    files: FileModeCoordinator? = nil,
    appleMessages: MessagesCoordinator? = nil,
    toolPermissions: ToolPermissionCoordinator? = nil,
    messagesToolbox: MessagesToolboxFactory? = nil,
    messagesAccess: (@Sendable () throws -> Void)? = nil,
    localToolRuntime: (@Sendable (LocalModel) -> Bool)? = nil,
    fileInference: (any LocalToolInference)? = nil,
    fileCodex: CodexSubscriptionClient = .fileMode,
    fileCloudAvailability: WorkspaceWritePolicy.CloudCheck? = nil,
    visionEngine: any LocalVisionServing = LlamaServerVisionEngine(),
    modelAdvisor: LocalModelAdvisor? = nil,
    cloudProviders: CloudProviderRegistry = .live,
    webSearch: any WebSearchProvider = OnDeviceSearchProvider.live(),
    braveSearch: (any WebSearchProvider)? = nil,
    searchSettings: WebSearchSettings? = nil,
    locationProvider: (any LocationProviding)? = nil,
    sessionStore: ChatSessionStore = ChatSessionStore(),
    sessionWriter: ChatSessionWriter? = nil,
    idleUnloadDelay: Duration = LocalModelIdlePolicy.unloadDelay,
    sleep: @escaping Sleep = { duration in try await Task.sleep(for: duration) },
    nativeToolsEnabled: Bool = NativeTools.isEnabled,
    nativeWebSearchProviders: Set<CloudProviderID> = CloudProviderID.nativeWebSearchProviders,
    writesTitles: Bool = !TestHost.isActive,
    allowsDownload: @escaping AllowsDownload = { name, bytes in
      TestHost.isActive ? true : await MeteredDownloadPrompt.allows(name, bytes: bytes)
    },
    log: EnigmaLog = .shared
  ) {
    self.log = log
    self.selectionEditingSettings = selectionEditingSettings
    self.replaceSelection = replaceSelection
    self.engine = engine
    self.files = files ?? FileModeCoordinator()
    self.appleMessages = appleMessages ?? MessagesCoordinator()
    self.toolPermissions = toolPermissions ?? ToolPermissionCoordinator(store: .shared)
    self.nativeToolsEnabled = nativeToolsEnabled
    self.writesTitles = writesTitles
    self.allowsDownload = allowsDownload
    self.nativeWebSearchProviders = nativeWebSearchProviders
    makeMessagesToolbox = messagesToolbox ?? { confirm in MessagesTools(confirmSend: confirm) }
    self.messagesAccess = messagesAccess ?? { try MessagesDatabase().checkAccess() }
    self.localToolRuntime = localToolRuntime ?? { LocalFileRuntime.executable(for: $0) != nil }
    self.fileInference = fileInference ?? (visionEngine as? any LocalToolInference) ?? LlamaServerVisionEngine()
    self.fileCodex = fileCodex
    self.fileCloudAvailability = fileCloudAvailability ?? {
      if await ScreenConnectivity.shared.isOffline { return .unavailable(reason: "This Mac is offline.") }
      guard CodexRuntimeConfiguration.executableURL() != nil else { return .unavailable(reason: "Sign in to ChatGPT in Settings → Cloud to use Codex.") }
      return await fileCodex.fileEditingAvailability(preferredModelID: CloudPreferencesStore().chosenModel(for: .chatGPT))
    }
    self.visionEngine = visionEngine
    self.modelAdvisor = modelAdvisor
    self.webSearch = webSearch
    self.braveSearch = braveSearch
    self.searchSettings = searchSettings
    self.locationProvider = locationProvider
    self.cloudProviders = cloudProviders
    self.sessionWriter = sessionWriter ?? ChatSessionWriter { try sessionStore.save($0) }
    self.idleUnloadDelay = idleUnloadDelay
    self.sleep = sleep
    // Launch opens a new chat: saved chats stay in Recents, and the new one
    // is made, and written, only once something needs it.
    // A chat with no messages is never saved; one left by an older version goes.
    sessions = sessionStore.load().filter { !$0.messages.isEmpty }
    // Gate 3 keeps asking in a chat that held message text before a relaunch.
    for session in sessions where session.holdsMessageText == true {
      self.toolPermissions.store.markMessageText(session: session.id)
    }
    for session in sessions where session.holdsContactDetails == true {
      self.toolPermissions.store.markContactDetails(session: session.id)
    }
    self.files.onSelectionChange = { [weak self] selection in
      guard let self else { return }
      let sessionID = self.ensureSelectedSession()
      self.files.conversationID = sessionID
      guard let index = self.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
      self.sessions[index].workspace = selection
      // Files on a chat with no messages are held in memory only.
      if !self.isUnsaved(self.sessions[index]) { self.persistSessions(changed: sessionID) }
    }
    selectionSettingsObservation = selectionEditingSettings.$automaticallyReplace.dropFirst().sink { [weak self] enabled in
      guard !enabled, let self else { return }
      self.replacementTask?.cancel()
      for id in Array(self.selectionRevisions.keys) where self.selectionRevisions[id]?.status != .sent {
        self.selectionRevisions[id]?.automatic = false
      }
    }
  }

  func refreshInstalledModel() async {
    installedModel = await engine.installedModel()
    installedModels = await engine.installedModels()
    // Without this, an unreadable list looks like no models.
    do { try await engine.checkLibrary() } catch LocalInferenceError.unreadableLibrary {
      if modelFailure == nil { showModelFailure(LocalInferenceError.unreadableLibrary) }
    } catch {}
  }

  /// Sets an unreadable list of installed models aside, so models can be installed again.
  func startNewModelList() {
    guard canChangeModels, needsNewModelList else { return }
    clearModelFailure()
    Task { [weak self, engine] in
      do { try await engine.startNewLibrary() } catch {
        self?.showModelFailure(error)
        // The list still can't be read, so the button stays.
        self?.needsNewModelList = true
      }
      await self?.refreshInstalledModel()
    }
  }

  /// An import never takes a catalogue model's ID, which would replace it. One installed under the
  /// bare name by an older version keeps it, so importing that file again still replaces it.
  static func importID(for name: String, vision: Bool, installed: [LocalModel]) -> String {
    let bare = name.lowercased() + (vision ? ":vision" : "")
    return installed.contains { $0.id == bare && $0.catalogDescriptor == nil } ? bare : "import:" + bare
  }

  /// The file picker itself failed.
  func reportImportFailure(_ error: Error) {
    guard canChangeModels, (error as? CocoaError)?.code != .userCancelled else { return }
    showModelFailure(error)
  }

  /// Importing copies and commits in one step, so it holds chat like a commit.
  func installModel(from sourceURL: URL, vision: LocalVisionConfiguration? = nil) {
    guard canChangeModels else { return }
    cancelIdleUnload()
    clearModelFailure()
    modelOperation = .installing
    let didAccessSecurityScope = sourceURL.startAccessingSecurityScopedResource()
    let modelName = sourceURL.deletingPathExtension().lastPathComponent
    let accessedProjector = vision?.projectorURL.startAccessingSecurityScopedResource() ?? false
    let model = LocalModel(id: Self.importID(for: modelName, vision: vision != nil, installed: installedModels), displayName: modelName, fileURL: sourceURL, visionConfiguration: vision)

    installationTask = Task { [weak self, engine] in
      defer {
        if didAccessSecurityScope { sourceURL.stopAccessingSecurityScopedResource() }
        if accessedProjector { vision?.projectorURL.stopAccessingSecurityScopedResource() }
      }
      do {
        try LocalVisionModelValidation.validateGGUF(sourceURL)
        try await engine.checkLibrary()
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        try await engine.install(model)
        guard let self else { return }
        await self.refreshInstalledModel()
        try Task.checkCancellation()
        if vision == nil { await self.benchmarkInstalledModel(prediction: nil) }
        self.finishInstallation()
      } catch is CancellationError {
        self?.finishInstallation()
      } catch {
        self?.failInstallation(error)
      }
    }
  }

  /// Chat keeps working while the package downloads, verifies and unpacks.
  /// Only the commit, which may select the new model, and the performance
  /// check wait for the current request to end and hold chat while they run.
  /// `checkPerformance: false` installs without the check, for setup's later installs.
  func downloadModel(_ descriptor: LocalModelDescriptor, checkPerformance: Bool = true) {
    guard canChangeModels else { return }
    clearModelFailure()
    // Updating a model you aren't using leaves the one you are using alone.
    let updatesAnother = installedModel != nil && installedModel?.id != descriptor.id
      && installedModels.contains { $0.id == descriptor.id }
    downloadedModelName = descriptor.displayName
    modelOperation = .downloading(ModelDownloadProgress(receivedByteCount: 0, expectedByteCount: descriptor.downloadByteCount))
    installationTask = Task { [weak self, engine] in
      do {
        try await engine.checkLibrary()
        let prediction = try await self?.modelAdvisor?.confirmDownload(descriptor, installedModels: self?.installedModels ?? [])
        try Task.checkCancellation()
        guard await self?.allowsDownload(descriptor.displayName, prediction?.downloadByteCount ?? descriptor.downloadByteCount) == true else {
          throw CancellationError()
        }
        try Task.checkCancellation()
        _ = try await engine.download(descriptor, beforeCommit: { @MainActor [weak self] in
          try await self?.holdChatForModelCommit()
        }, progress: { [weak self] progress in
          await self?.updateDownloadProgress(progress)
        })
        guard let self else { return }
        await self.refreshInstalledModel()
        // An engine without a commit hook has installed already; still measure only an idle chat.
        try await self.holdChatForModelCommit()
        // The model just downloaded is the one chat uses, in Auto too.
        if !updatesAnother, self.installedModel?.id != descriptor.id, self.installedModels.contains(where: { $0.id == descriptor.id }) {
          await self.visionEngine.unload()
          try await engine.selectModel(id: descriptor.id)
          await self.refreshInstalledModel()
        }
        if !checkPerformance || updatesAnother {
          self.benchmarkNotice = nil
        } else if prediction?.permitsMemoryOverride == true {
          self.benchmarkNotice = "Installed. Memory use may be high; choose Check Performance when you are ready to test it."
        } else {
          await self.benchmarkInstalledModel(prediction: prediction)
        }
        self.finishInstallation()
      } catch is CancellationError {
        self?.finishInstallation()
      } catch {
        self?.failInstallation(error, of: descriptor.displayName)
      }
    }
  }

  func cancelInstallation() {
    // Keep submission blocked until the downloader/benchmark acknowledges cancellation.
    installationTask?.cancel()
  }

  func runModelBenchmark() {
    guard canChangeModels, let installedModel else { return }
    cancelIdleUnload()
    clearModelFailure()
    modelOperation = .benchmarking
    installationTask = Task { [weak self] in
      guard let self else { return }
      await stopLocalBackgroundRuns()
      await modelAdvisor?.detectHardware()
      let prediction = modelAdvisor?.recommendations(installedModels: installedModels)
        .assessments.first { $0.id == installedModel.id }
      await benchmarkInstalledModel(prediction: prediction)
      finishInstallation()
    }
  }

  private func benchmarkInstalledModel(prediction: LocalModelAssessment?) async {
    guard let modelAdvisor, let model = installedModel else { return }
    modelOperation = .benchmarking
    benchmarkNotice = nil
    do {
      try Task.checkCancellation()
      if modelAdvisor.hardware == nil { await modelAdvisor.detectHardware() }
      let measured = model.supportsVision ? try await visionEngine.benchmark(model: model) : try await engine.benchmark()
      if let metrics = measured {
        try Task.checkCancellation()
        modelAdvisor.record(metrics, model: model, prediction: prediction)
        benchmarkNotice = "Performance check complete. Results are saved on this Mac."
      }
    } catch is CancellationError {
      benchmarkNotice = "Performance check cancelled. The installed model is ready to use."
    } catch {
      // An optional benchmark failure must not undo a verified installation.
      benchmarkNotice = "Model installed. Performance check: \(error.localizedDescription)"
    }
  }

  func selectModel(id: String) {
    selectModel(id: id, keepsFailure: false)
  }

  /// `keepsFailure`: a pick deferred past a failed reply leaves that reply's error showing.
  private func selectModel(id: String, keepsFailure: Bool) {
    guard canChangeModels else {
      if !isManagingModels { pendingModelID = id == installedModel?.id ? nil : id }
      return
    }
    pendingModelID = nil
    cancelIdleUnload()
    clearModelFailure()
    failureToRestore = if keepsFailure, case .failed = state { (state, failure) } else { nil }
    let settle = { (chat: LocalChatViewModel) in
      let kept = chat.failureToRestore
      chat.failureToRestore = nil
      chat.isRestoringFailure = true
      defer { chat.isRestoringFailure = false }
      chat.state = kept?.state ?? .idle
      chat.failure = kept?.failure
    }
    // Keep submission blocked until the engine and the displayed selection agree.
    state = .preparing
    Task { [weak self, engine] in
      do {
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        try await engine.selectModel(id: id)
        guard let self else { return }
        await self.refreshInstalledModel()
        settle(self)
        self.scheduleIdleUnload()
      } catch {
        if let self { settle(self) }
        self?.showModelFailure(error)
        self?.scheduleIdleUnload()
      }
      // A later pick made while this one loaded, then messages queued behind the reply.
      self?.applyPendingModelSelection()
      self?.drainQueueSoon()
    }
  }

  /// Runs wherever the chat may have just freed up: the end of a reply, Stop, a model load
  /// and every queue drain, which follows each end of busy work.
  private func applyPendingModelSelection() {
    guard let pendingModelID, canChangeModels else { return }
    selectModel(id: pendingModelID, keepsFailure: true)
  }

  func deleteModel(id: String) {
    guard canChangeModels, installedModels.contains(where: { $0.id == id }) else { return }
    cancelIdleUnload()
    benchmarkNotice = nil
    clearModelFailure()
    modelOperation = .deleting
    installationTask = Task { [weak self, engine] in
      do {
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        await engine.unload()
        try await engine.deleteModel(id: id)
        guard let self else { return }
        await self.refreshInstalledModel()
        self.finishInstallation()
      } catch {
        self?.failInstallation(error)
      }
    }
  }

  /// File Mode has its own explicit route. Auto stays local; a write request never causes upload.
  func submitFiles(_ prompt: String, mode: ChatMode, cloudProvider: CloudProviderID,
                   cloudModelID: String, onAccepted: @escaping @MainActor () -> Void = {}) {
    guard !isBusy, !files.isWorking, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          files.selection != nil else { return }
    let local = mode != .cloud
    if local && installedModel == nil {
      files.error = "Choose a local model, or choose Use Codex to work with these files in the cloud. Auto keeps File Mode on this Mac."
      return
    }
    if !local && cloudProvider != .chatGPT {
      files.error = "Cloud File Mode uses Codex. Choose Use Codex to continue; relevant file contents may be sent to the cloud."
      return
    }
    let model = installedModel
    let route = Route(mode: local ? .local : .cloud,
      providerID: local ? "llama.cpp" : CloudProviderID.chatGPT.rawValue,
      modelID: local ? model!.id : cloudModelID, usesNetwork: !local)
    guard messageTextMayGo(to: route) else {
      files.error = NativeToolsError.messageTextStays.localizedDescription
      return
    }
    let level: FileAccessLevel = SelectionResponseMode(prompt: prompt) == .translate ? .readOnly
      : local ? model.map { LocalFileCapabilities.production.access(for: $0) } ?? .readOnly : .readWrite
    let fileTools: AgentFileTools
    do { fileTools = try files.begin(access: level, isLocal: local, prompt: prompt,
      isTemporary: temporarySessionID != nil && temporarySessionID == selectedSessionID, cloudAvailability: fileCloudAvailability) }
    catch { files.error = error.localizedDescription; return }
    var userMessage = contextualMessage(prompt)
    userMessage.turnKind = .files
    userMessage.attachments = files.selection?.attachments.map { MessageAttachment(name: $0.name, isDirectory: $0.isDirectory) }
    let history = requestMessages + [userMessage]
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : cloudModelID, userMessage: userMessage)
    let sessionID = ensureSelectedSession()
    let responseID = UUID()
    state = .preparing
    contextNotice = nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    // Before the message lands, whose attachments would make an unmarked chat count as one that did.
    if let index = sessions.firstIndex(where: { $0.id == sessionID }) {
      sessions[index].usedLocalFiles = local || sessions[index].mayHoldLocalFileText
    }
    append(history.last!, to: sessionID)
    files.consumeSelection(for: fileTools.workspace)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    generationTask = Task { [weak self, fileInference, fileCodex, engine, files] in
      var failure: Error?
      do {
        try Task.checkCancellation()
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        if local, let model {
          // The engine may be busy with this chat's background run (F35).
          await self?.waitBeforeEngine(sessionID, requestID: active.id)
          // The inference-only bridge releases its model before the tool-capable runtime loads it.
          await engine.unload()
          guard let owner = self else { throw CancellationError() }
          let workspace = fileTools.workspace
          let prepared = try await owner.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try LocalFileAgent.prepare($0, model: model, workspace: workspace) },
            summary: { owner.toolRuntimeSummary($0, model: model) }).prepared
          owner.show(prepared)
          try await LocalFileAgent(inference: fileInference).run(messages: prepared.messages, model: model, tools: fileTools) { [weak owner] text in
            await owner?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
          }
        } else {
          let request = ChatRequest(sessionID: sessionID, messages: history.map(ConversationContextPrompt.expand), route: route)
          // As the client prepares it.
          self?.show(try CloudContext.prepare(request, fileMode: fileTools.workspace.selection))
          for try await event in NewestModelProvider.streamFiles(fileCodex, request, fileTools: fileTools) {
            try Task.checkCancellation()
            if case .activity(let update) = event { self?.receiveActivity(update, requestID: active.id) }
            if case .token(let text) = event {
              self?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
            }
          }
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      // Finish closes the authority before enabling the composer, including Stop and late events.
      // An imported model's own server goes, as chat runs it elsewhere; chat's server stays for the next turn.
      if local, model?.supportsVision != true { await fileInference.unload() }
      let changedFiles = await files.finish(workspace: fileTools.workspace)
      // An edit without a word is still an answer: the files, or the card asking about one, show it.
      await self?.finishGeneration(id: active.id, error: failure,
                                   needsReply: !changedFiles && files.protectedWrite == nil)
    }
    messagesFollowUpSessionID = nil
    onAccepted()
  }

  /// `/messages` gives the model the Messages tools for this request only. Auto stays on this
  /// Mac; only an explicitly selected cloud model receives what the tools return.
  func submitMessages(_ prompt: String, mode: ChatMode, cloudProvider: CloudProviderID,
                      cloudModelID: String, onAccepted: @escaping @MainActor () -> Void = {}) {
    guard !isBusy, !files.isWorking,
          !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    appleMessages.issue = nil
    do { try messagesAccess() } catch {
      appleMessages.report(error)
      return
    }
    let local = mode != .cloud
    let model = installedModel
    var provider: (any ToolCallingChatProvider)?
    if local {
      guard let model else {
        appleMessages.report(mode == .auto
          ? "Messages in Auto stays on this Mac, so it needs a local model. Choose a local model, or choose Cloud to use your cloud model."
          : "Choose a local model to use Messages, or choose Cloud.")
        return
      }
      guard localToolRuntime(model) else {
        appleMessages.report("Messages with a local model needs llama-server. Open Settings → On this Mac → Files → Local file tools → Install, or choose Cloud.")
        return
      }
    } else {
      guard !cloudModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        appleMessages.report("Choose a cloud model in Settings to use Messages in the cloud.")
        return
      }
      provider = (cloudProvider == .chatGPT ? NewestModelProvider.wrapping(fileCodex, for: .chatGPT)
        : cloudProviders.provider(for: cloudProvider)) as? any ToolCallingChatProvider
      guard provider != nil else {
        appleMessages.report("\(cloudProvider.displayName) can't use Messages tools. Choose another provider or a local model.")
        return
      }
    }
    let route = Route(mode: local ? .local : .cloud, providerID: local ? "llama.cpp" : cloudProvider.rawValue,
      modelID: local ? model!.id : cloudModelID, usesNetwork: !local)
    guard messageTextMayGo(to: route) else {
      appleMessages.report(NativeToolsError.messageTextStays.localizedDescription)
      return
    }
    var userMessage = contextualMessage(prompt)
    userMessage.turnKind = .messages
    let history = requestMessages + [ConversationContextPrompt.expand(userMessage)]
    var toolbox = makeMessagesToolbox { [weak appleMessages, weak self] approval in
      let approved = await appleMessages?.confirm(approval) ?? false
      if approved { await self?.noteApprovedSend() }
      return approved
    }
    let sendingOff = local && model?.allowsSensitiveTools != true
    let responseID = UUID()
    if var messages = toolbox as? MessagesTools {
      messages.allowsSending = !sendingOff
      messages.stepBudget = ToolStepBudget()
      messages.chooseRecipient = { [weak appleMessages] in await appleMessages?.choose($0) }
      messages.onReceipt = { [weak self] id, receipt in await self?.noteReceipt(receipt, id: id, messageID: responseID) }
      toolbox = messages
    }
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : cloudModelID, userMessage: userMessage)
    let sessionID = ensureSelectedSession()
    state = .preparing
    // Says why before the model can't send (F27); the shell offers Switch to Cloud beside it.
    contextNotice = sendingOff ? model.map { SensitiveTools.offNotice($0.displayName) } : nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    // A typed /messages reads freely, so later searches by a capable model ask first (gate 3).
    markMessageText(in: sessionID, destination: ToolDestination(route: route) ?? .thisMac)
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    generationTask = Task { [weak self, fileInference, engine] in
      var failure: Error?
      do {
        try Task.checkCancellation()
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        if local, let model {
          // The engine may be busy with this chat's background run (F35).
          await self?.waitBeforeEngine(sessionID, requestID: active.id)
          // The inference-only bridge releases its model before the tool-capable runtime loads it.
          await engine.unload()
          let owner = self
          guard let chat = owner else { throw CancellationError() }
          // Older turns go before the tools do (F35).
          let prepared = try await chat.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try LocalToolAgent.prepare($0, model: model, toolbox: toolbox) },
            summary: { chat.toolRuntimeSummary($0, model: model) }).prepared
          chat.show(prepared)
          try await LocalToolAgent(inference: fileInference).runStreaming(messages: prepared.messages, model: model, toolbox: toolbox,
            onActivity: { event in await owner?.receiveActivity(event, requestID: active.id) }) { text in
            await owner?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
          }
        } else if let provider, let owner = self, let providerID = CloudProviderID(rawValue: route.providerID) {
          let plain = owner.cloudProviders.provider(for: providerID)
          let compaction = try await owner.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try CloudContext.prepare(ChatRequest(sessionID: sessionID, messages: $0, route: route), toolbox: toolbox) },
            summary: { plain.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
          owner.show(compaction.prepared)
          let request = ChatRequest(sessionID: sessionID, messages: compaction.messages, route: route)
          for try await event in provider.stream(request, toolbox: toolbox) {
            try Task.checkCancellation()
            switch event {
            case .activity(let update): self?.receiveActivity(update, requestID: active.id)
            case .token(let text): self?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
            case .completed: break
            }
          }
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      // The server may already be the next request's.
      if local, model?.supportsVision != true, self?.activeRequest?.id == active.id { await fileInference.unload() }
      // A request that ends while an approval is open never sends. One that was stopped declined
      // it then, and a card open now belongs to the next.
      if self?.activeRequest?.id == active.id { self?.appleMessages.decline() }
      // A permission macOS withheld mid-request gets the card with its settings button, which
      // says everything the status line would; the reply still reads Request failed.
      let settingsError = (failure as? MessagesError).flatMap { $0.privacyPane == nil ? nil : $0 }
      if let settingsError, self?.activeRequest?.id == active.id { self?.appleMessages.report(settingsError) }
      await self?.finishGeneration(id: active.id, error: failure, showsProblem: settingsError == nil)
    }
    messagesFollowUpSessionID = sessionID
    onAccepted()
  }

  // MARK: Native tool calling (F32)

  /// The commands and attachments a flagged turn's tools follow, with this Mac's settings.
  func nativeToolPlan(for typed: ComposerCommands, hasFiles: Bool = false, hasScreenshot: Bool = false) -> NativeToolPlan {
    guard !hasFiles, !hasScreenshot else { return .empty }
    return NativeToolPlan.make(.init(typed: typed, hasSelection: attachedContexts.contains { $0.kind == .selectedText },
      hasFiles: false, hasScreenshot: false, searchesAutomatically: searchSettings?.automaticallySearch ?? false))
  }

  /// How often typing may warm the local model. Well inside the minute after which an idle
  /// server unloads, so it stays loaded while the user types.
  static let warmUpInterval: Duration = .seconds(10)

  /// Warms the local model while the user types (F32): starts its server and reads the next
  /// turn's system prompt, tools if it has any, and earlier messages into the prompt cache, so the
  /// reply after a pause doesn't wait for them. Only where a local turn would run: Local, and Auto,
  /// which starts local. An imported model, which runs on another engine, isn't warmed. The draft is read for its typed commands only, which shape that prompt; its text
  /// is never sent, as it may never be. Returns whether a warm-up started.
  @discardableResult
  func warmNativeTurn(draft: String, mode: ChatMode, hasScreenshot: Bool) -> Bool {
    guard nativeToolsEnabled else { return false }
    guard warmUpTask == nil else {
      draftDuringWarmUp = (draft, mode, hasScreenshot)
      return false
    }
    guard mode != .cloud, !hasScreenshot, !isBusy, !files.isWorking, files.selection == nil,
          !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !Self.endsInPartialCommand(draft),
          let model = installedModel, model.id != unwarmableModelID else { return false }
    let route = Route(mode: .local, providerID: "local", modelID: model.id, usesNetwork: false)
    let typed = ComposerCommands(draft)
    let usesTools = NativeTools.isCapable(route: route, localModel: model)
    guard usesTools || model.supportsVision, !typed.screen, !typed.compact,
          let destination = ToolDestination(route: route) else { return false }
    let commands = Set(SlashCommand.tokens(in: draft).map(\.command))
    if let lastWarmUp, lastWarmUp.modelID == model.id, lastWarmUp.commands == commands,
       lastWarmUp.at.duration(to: .now) < Self.warmUpInterval {
      return false
    }
    guard usesTools else {
      // A plain turn, with a stand-in for the draft, which is never read.
      var message = ThinkCommand.message(draft)
      message.content = "."
      let messages = ChatCompactor.applying(appliedSummary, to: requestMessages + [message])
      startWarmUp(model: model, commands: commands) { [visionEngine] in await visionEngine.warm(messages: messages, model: model) }
      return true
    }
    // Built as the turn builds it; its tools never run.
    let toolbox = nativeToolbox(plan: nativeToolPlan(for: typed), destination: destination, sessionID: UUID(),
                                responseID: UUID(), requestID: UUID(), evidenceTokens: ToolStepBudget.localEvidenceTokens)
    // A stand-in prompt, removed again after trimming: the preparer needs one, and the draft is
    // never read. Whatever the preparer puts before it, such as /think's guidance, stays.
    let standIn = "."
    var message = ThinkCommand.message(draft)
    message.content = standIn
    guard !toolbox.definitions.isEmpty,
          // As the turn will send it, with the chat's summary in place of the turns it covers (F35).
          var messages = try? LocalToolAgent.prepare(ChatCompactor.applying(appliedSummary, to: requestMessages + [message]),
                                                     model: model, toolbox: toolbox).messages,
          let last = messages.indices.last, messages[last].content.hasSuffix(standIn) else { return false }
    messages[last].content.removeLast(standIn.count)
    startWarmUp(model: model, commands: commands) { [fileInference, messages] in
      await LocalToolAgent(inference: fileInference).warm(messages: messages, model: model, toolbox: toolbox)
    }
    return true
  }

  private func startWarmUp(model: LocalModel, commands: Set<SlashCommand>, _ warm: @escaping @MainActor () async -> Bool) {
    lastWarmUp = (.now, model.id, commands)
    warmUpTask = Task { [weak self] in
      let ready = await warm()
      guard let self else { return }
      warmUpTask = nil
      if !ready { unwarmableModelID = model.id }
      // The user may have typed a command meanwhile, which needs another prefix.
      if let later = draftDuringWarmUp {
        draftDuringWarmUp = nil
        warmNativeTurn(draft: later.draft, mode: later.mode, hasScreenshot: later.hasScreenshot)
      }
    }
  }

  /// Whether the draft ends in a command still being typed, such as "/thi": the finished one may
  /// change the prefix, so warming waits for it.
  static func endsInPartialCommand(_ draft: String) -> Bool {
    guard let character = draft.last, !character.isWhitespace,
          let word = draft.split(whereSeparator: \.isWhitespace).last, word.hasPrefix("/") else { return false }
    return SlashCommand(rawValue: String(word.dropFirst()).lowercased()) == nil
  }

  /// A flagged route: the model gets the plan's tools on the route's streaming tool loop and
  /// decides itself when to search, read Messages or propose a selection edit. Cards gate message
  /// text, and searches once a chat holds it. A local turn keeps the server, and its prompt
  /// cache, for the next turn.
  func submitNative(_ prompt: String, route: Route, plan: NativeToolPlan,
                    onAccepted: @escaping @MainActor () -> Void = {}) {
    let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, !files.isWorking, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    appleMessages.issue = nil
    screenRouteDecision = nil
    if plan.messagesRequested {
      do { try messagesAccess() } catch {
        appleMessages.report(error)
        return
      }
    }
    let local = route.mode == .local
    let model = installedModel
    // Sending tries a model whose warm-up failed again; its error, if any, now shows.
    if local { unwarmableModelID = nil }
    var provider: (any ToolCallingChatProvider)?
    guard let destination = ToolDestination(route: route) else {
      fail(CloudProviderError.invalidResponse)
      return
    }
    if local {
      guard let model, model.id == route.modelID else {
        fail(LocalInferenceError.noModelInstalled)
        return
      }
    } else {
      guard let providerID = CloudProviderID(rawValue: route.providerID) else {
        fail(CloudProviderError.invalidResponse)
        return
      }
      provider = (providerID == .chatGPT ? NewestModelProvider.wrapping(fileCodex, for: .chatGPT)
        : cloudProviders.provider(for: providerID)) as? any ToolCallingChatProvider
      guard provider != nil else {
        fail(ReplyFailure(message: "\(providerID.displayName) can't use tools. Choose another provider or a local model.",
                          isProblem: false))
        return
      }
    }
    // The selection tools replace the revision-block instructions a typed /edit gets today. The
    // latest draft still goes along, since it can hold the user's own changes to the card.
    let selection = plan.parts.contains(.selection) ? attachedContexts.first { $0.kind == .selectedText } : nil
    var userMessage = contextualMessage(prompt, responseInstructions: selection == nil)
    if plan.messagesRequested { userMessage.turnKind = .messages } else if selection != nil { userMessage.turnKind = .selection }
    var requestMessage = ConversationContextPrompt.expand(userMessage)
    if selection != nil, let draft = userMessage.selectionDraft, let note = ConversationContextPrompt.draftNote(draft) {
      requestMessage.content += note
    }
    // Earlier turns stay unexpanded, so compaction can keep their attached context apart (F35).
    let history = requestMessages + [requestMessage]
    // Greedy, as the tool choice was evaluated, except for another answer to the same question.
    let asksAgain = pendingResend.map { resend in
      resend.edit.map { edit in resend.saved.messages.first { $0.id == edit.messageID }?.content == edit.text } ?? true
    } ?? false
    let temperature = asksAgain ? 0.7 : 0
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : route.modelID, userMessage: userMessage)
    let sessionID = ensureSelectedSession()
    let responseID = UUID()
    let remade = local ? plan : plan.remade(providerSearch: providerSearchAllowed(route: route))
    // A regenerated reply never searches when the reply it replaces didn't (F3).
    let plan = pendingResend?.searched == false ? remade.withoutSearch() : remade
    if let selection {
      nativeProposals = NativeProposals(requestID: active.id, messageID: responseID, sessionID: sessionID,
                                        contextID: selection.id, editRequested: plan.editRequested)
    }
    let evidenceTokens = local ? ToolStepBudget.localEvidenceTokens : WebSearchLimits.evidenceTokens
    // Shared by every run of this turn, so a run that starts again can't send the same text twice.
    let sendLedger = MessagesSendLedger()
    // Each run measures it again before its first step.
    let stepBudget = ToolStepBudget()
    let toolbox = nativeToolbox(plan: plan, destination: destination, sessionID: sessionID, responseID: responseID,
                                requestID: active.id, evidenceTokens: evidenceTokens, stepBudget: stepBudget,
                                sendLedger: sendLedger)
    let toolNames = toolbox.definitions.map(\.name).joined(separator: ",")
    NativeTools.logger.info("Native turn: \(route.mode.rawValue, privacy: .public) \(route.providerID, privacy: .public); tools \(toolNames, privacy: .public); required \(toolbox.offeredRequiredTool ?? "none", privacy: .public); provider search \(plan.searchBackend == .provider, privacy: .public)")
    state = .preparing
    // A typed /messages on a model that can't send says why (F27); other turns offer Messages quietly.
    contextNotice = plan.messagesRequested && local && model?.allowsSensitiveTools != true
      ? model.map { SensitiveTools.offNotice($0.displayName) } : nil
    // Shown at once; it lands in the chat, and the draft clears, only once the request is under
    // way, as on plain turns. A failure before that keeps the draft.
    pendingUserMessage = userMessage
    generationTask = Task { [weak self, fileInference, engine] in
      var failure: Error?
      do {
        try Task.checkCancellation()
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        let owner = self
        let accept = { @MainActor in
          owner?.acceptNative(userMessage, responseID: responseID, sessionID: sessionID, requestID: active.id,
                              onAccepted: onAccepted)
        }
        if local, let model {
          guard let chat = owner else { throw CancellationError() }
          await chat.waitBeforeEngine(sessionID, requestID: active.id)
          // The inference-only bridge lets go of its model before the server summarizes or answers.
          await engine.unload()
          let prepared = try await chat.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try LocalToolAgent.prepare($0, model: model, toolbox: toolbox) },
            summary: { chat.toolRuntimeSummary($0, model: model) }).prepared
          chat.show(prepared)
          // A local request is under way at the model's first text or tool call.
          try await LocalToolAgent(inference: fileInference, temperature: temperature).runStreaming(messages: prepared.messages, model: model,
            toolbox: toolbox, onActivity: { event in
              await accept()
              await owner?.receiveActivity(event, requestID: active.id)
            }) { text in
            await accept()
            await owner?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
          }
        } else if let provider {
          // A chat whose message text was allowed somewhere else asks before it goes to this company.
          guard let permissions = owner?.toolPermissions else { throw CancellationError() }
          if !permissions.store.messageTextAllowed(session: sessionID, destination: destination) {
            let allowed = await permissions.authorize(.shareMessageText, destination: destination, session: sessionID)
            try Task.checkCancellation()
            guard allowed else { throw NativeToolsError.messageTextStays }
          }
          // Compacted once, after the chat may go to this company; each run below prepares it again.
          guard let chat = owner, let providerID = CloudProviderID(rawValue: route.providerID) else { throw CancellationError() }
          let plain = chat.cloudProviders.provider(for: providerID)
          let compacted = try await chat.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try CloudContext.prepare(ChatRequest(sessionID: sessionID, messages: $0, route: route), toolbox: toolbox) },
            summary: { plain.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
          let compactedHistory = compacted.messages
          var plan = plan, toolbox = toolbox
          // In a chat holding message text, contact details or text from local files, or on a typed
          // /messages turn, the provider's search runs only once the user allows it for this provider;
          // declined, the turn doesn't search (owner, 2026-10-29 and 2026-12-21). Allowed, a Messages read no longer restarts the request.
          var searchApproved = false, asked = false
          if plan.searchBackend == .provider, let owner {
            if let holding = plan.messagesRequested ? .messageText : owner.lookUpHolding(sessionID) {
              asked = true
              searchApproved = try await owner.allowsProviderSearch(route: route, destination: destination,
                                                                    sessionID: sessionID, holding: holding)
              if !searchApproved {
                plan = plan.withoutSearch()
                NativeTools.logger.info("Provider search declined: \(route.providerID, privacy: .public)")
              }
            } else {
              // A grant already given lets a read partway through go to the provider, with no card.
              searchApproved = owner.providerSearchGranted(route: route, destination: destination, sessionID: sessionID)
            }
          }
          // F30, spec §2a: a nearby question asks, per provider, before the area goes to its search.
          let locationAnswer = plan.searchBackend == .provider
            ? try await owner?.providerSearchLocation(for: prompt, route: route, destination: destination, sessionID: sessionID)
            : nil
          let location = locationAnswer?.location
          // Declined on the card, this turn or earlier in this chat: no tool gets the location (D87, D89).
          let locationDeclined = locationAnswer?.declined ?? owner?.isLocationDeclined(route: route, sessionID: sessionID) ?? false
          if location != nil || asked || searchApproved || locationDeclined, let owner {
            toolbox = owner.nativeToolbox(plan: plan, destination: destination, sessionID: sessionID, responseID: responseID,
                                          requestID: active.id, evidenceTokens: evidenceTokens, stepBudget: stepBudget,
                                          location: location,
                                          locationDeclined: locationDeclined,
                                          providerSearchApproved: searchApproved, sendLedger: sendLedger)
          }
          // A turn runs again at most once for each reason (F30): its provider search was
          // unavailable before the reply started (made again with Enigma's search), or message text
          // was about to enter its request (made again after asking whether the provider may search).
          var fellBack = false, restarted = false
          while true {
            let providerSearch = plan.searchBackend == .provider
              ? ProviderSearch(blockedDomains: owner?.searchSettings?.blockedDomainsMostRecentFirst ?? [], location: location)
              : nil
            // Codex, Claude Code, Anthropic with /think and Anthropic's newest models can't force a
            // tool, so the request also asks in words. The local server adds the same line itself.
            // On provider search, `web_search` names the provider's own tool, which isn't among the
            // definitions.
            var history = compactedHistory
            if let required = toolbox.offeredRequiredTool ?? (providerSearch == nil ? nil : toolbox.requiredTool) {
              history[history.count - 1].content += "\n\n" + LlamaServerVisionEngine.requiredToolInstruction(required)
            }
            let prepared = try CloudContext.prepare(ChatRequest(sessionID: sessionID, messages: history, route: route), toolbox: toolbox)
            chat.show(prepared)
            // As on plain cloud turns, a prepared request is under way.
            accept()
            owner?.recordReplySearch(provider: providerSearch != nil, messageID: responseID, sessionID: sessionID,
                                     requestID: active.id)
            var request = ChatRequest(sessionID: sessionID, messages: prepared.messages, route: route)
            request.providerSearch = providerSearch
            // The reply starts at its first text or tool call; only before that may it fall back.
            let started = NativeReplyStart()
            toolbox.onCall = started.mark
            do {
              for try await event in provider.stream(request, toolbox: toolbox) {
                try Task.checkCancellation()
                switch event {
                case .activity(.sourcesSelected(let sources)) where providerSearch != nil:
                  owner?.addNativeSources(sources, messageID: responseID, sessionID: sessionID, requestID: active.id,
                                          limit: NativeWebSearch.maximumSources)
                case .activity(let update):
                  // ChatGPT and Claude Code name the sources they used only after the whole answer.
                  if providerSearch != nil, case .sourcesDiscovered(let sources) = update, !sources.isEmpty,
                     owner?.activeRequest?.id == active.id { owner?.trace?.mark(.searched) }
                  owner?.receiveActivity(update, requestID: active.id)
                case .token(let text):
                  started.mark()
                  owner?.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
                case .completed: break
                }
              }
              break
            } catch {
              try Task.checkCancellation()
              guard providerSearch != nil, let providerID = CloudProviderID(rawValue: route.providerID) else { throw error }
              let unavailable = if case CloudProviderError.webSearchUnavailable = error { true } else { false }
              // Remembered either way, so later turns skip it; only a reply not yet started falls back.
              if unavailable { owner?.nativeWebSearchAvailability.markUnavailable(providerID, modelID: route.modelID) }
              let restarting: Bool
              if unavailable, !fellBack, !started.isStarted {
                fellBack = true
                restarting = false
                NativeTools.logger.info("Provider search unavailable: \(providerID.rawValue, privacy: .public); falling back")
              } else if error is ProviderSearchRestart, !restarted {
                restarted = true
                restarting = true
                NativeTools.logger.info("Provider search restart: \(providerID.rawValue, privacy: .public)")
              } else {
                throw error
              }
              owner?.restartNativeReply(messageID: responseID, sessionID: sessionID, requestID: active.id)
              try Task.checkCancellation()
              guard let owner else { throw CancellationError() }
              if restarting {
                // The chat now holds message text: the provider searches again only if allowed.
                searchApproved = try await owner.allowsProviderSearch(route: route, destination: destination,
                                                                      sessionID: sessionID,
                                                                      holding: .messageText)
                if !searchApproved { plan = plan.withoutSearch() }
              } else {
                plan = plan.remade(providerSearch: false)
              }
            }
            toolbox = owner?.nativeToolbox(plan: plan, destination: destination, sessionID: sessionID,
                                           responseID: responseID, requestID: active.id, evidenceTokens: evidenceTokens,
                                           stepBudget: stepBudget,
                                           location: plan.searchBackend == .provider ? location : nil,
                                           locationDeclined: locationDeclined, providerSearchApproved: searchApproved, sendLedger: sendLedger) ?? toolbox
          }
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      // A request that ends while a send approval is open never sends. One that was stopped
      // declined it then, and a card open now belongs to the next.
      if self?.activeRequest?.id == active.id { self?.appleMessages.decline() }
      let settingsError = (failure as? MessagesError).flatMap { $0.privacyPane == nil ? nil : $0 }
      if let settingsError, self?.activeRequest?.id == active.id { self?.appleMessages.report(settingsError) }
      await self?.finishGeneration(id: active.id, error: failure, showsProblem: settingsError == nil)
    }
  }

  /// The question and an empty reply land in the chat, once per request.
  private func acceptNative(_ userMessage: ChatMessage, responseID: UUID, sessionID: UUID, requestID: UUID,
                            onAccepted: @MainActor () -> Void) {
    guard activeRequest?.id == requestID,
          sessions.first(where: { $0.id == sessionID })?.messages.contains(where: { $0.id == responseID }) == false else { return }
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    messagesFollowUpSessionID = nil
    onAccepted()
  }

  /// The plan's parts, in a fixed order so a chat's tool prefix stays the same turn after turn.
  private func nativeToolbox(plan: NativeToolPlan, destination: ToolDestination, sessionID: UUID, responseID: UUID,
                             requestID: UUID, evidenceTokens: Int, stepBudget: ToolStepBudget? = nil,
                             location: ProviderSearchLocation? = nil, locationDeclined: Bool = false,
                             providerSearchApproved: Bool = false,
                             sendLedger: MessagesSendLedger? = nil) -> AssistantToolbox {
    let coordinator = toolPermissions
    var parts: [any AgentToolbox] = []
    if plan.parts.contains(.search(.provider)) {
      parts.append(ProviderSearchPart(blockedDomains: searchSettings?.blockedDomainsMostRecentFirst ?? [],
                                      location: location,
                                      offersPlacesAndWeather: plan.offersPlacesAndWeather && !locationDeclined))
    }
    if plan.parts.contains(.search(.enigma)) {
      parts.append(WebSearchTool(
        search: { [weak self] query, recency, maximumTokens in
          guard let self else { throw CancellationError() }
          let found = try await self.searchReportingProvider(query, writtenQuery: query, maximumTokens: maximumTokens,
                                              requestID: requestID, refinesQuery: false, toolRecency: .some(recency),
                                              skipsLocation: locationDeclined)
          // `WebSearchTool` fits whatever comes back to the size it asked for (F35).
          return found.results
        },
        evidenceCap: evidenceTokens, stepBudget: stepBudget,
        mayQuery: { @MainActor [weak self] query in
          guard let self else { return false }
          let service = self.usesBraveSearch ? "Brave" : ToolPermission.searchSitesService
          return await self.mayLookUp(.searchAfterMessages(query: query, service: service), destination: destination,
                                      sessionID: sessionID)
        },
        onSources: { [weak self] sources in
          await self?.addNativeSources(sources, messageID: responseID, sessionID: sessionID, requestID: requestID)
        }))
    }
    if plan.offeredParts.contains(.places) || plan.offeredParts.contains(.weather) {
      // Location never goes to a provider's search: these tools look it up on the Mac (spec §6.2).
      let location: @Sendable () async -> ApproximateLocation? = { @MainActor [weak self] in
        guard !locationDeclined, let provider = self?.locationProvider else { return nil }
        return try? await provider.currentLocation()
      }
      // Each tool has its own grant: allowing web search never lets places or weather through (gate 3).
      let mayLookUp: @Sendable (ToolPermission) async -> Bool = { @MainActor [weak self] permission in
        await self?.mayLookUp(permission, destination: destination, sessionID: sessionID) ?? false
      }
      let onSources: @Sendable ([WebSearchSource]) async -> Void = { [weak self] sources in
        await self?.addNativeSources(sources, messageID: responseID, sessionID: sessionID, requestID: requestID)
      }
      if plan.offeredParts.contains(.places) {
        parts.append(PlaceSearchTool(places: placeSearch, location: location, units: { .current },
                                     mayQuery: { await mayLookUp(.placesAfterMessages(place: $0)) }, onSources: onSources,
                                     onPlaces: { @MainActor [weak self] places in
                                       self?.addReplyPlaces(places, messageID: responseID, requestID: requestID)
                                     }))
      }
      if plan.offeredParts.contains(.weather) {
        parts.append(WeatherTool(weather: weatherLookup, geocoder: weatherGeocoder, location: location, units: { .current },
                                 mayQuery: { await mayLookUp(.weatherAfterMessages(place: $0)) }, onSources: onSources,
                                 onCard: { @MainActor [weak self] card in
                                   self?.addWeatherCards([card], messageID: responseID, requestID: requestID)
                                 }))
      }
    }
    if plan.parts.contains(.messages),
       var messages = makeMessagesToolbox({ [weak appleMessages, weak self] approval in
         let approved = await appleMessages?.confirm(approval) ?? false
         // A plain message that sent an iMessage acted, which editing or regenerating can't undo (F9).
         if approved { await self?.markSentMessages(sessionID: sessionID) }
         return approved
       }) as? MessagesTools {
      // Flagged routes always gate message text; a toolbox that can't take the gate isn't offered.
      messages.gate = SavingMessagesGate(gate: CoordinatorMessagesGate(coordinator: coordinator, destination: destination,
                                                                      session: sessionID),
                                         restartsProviderSearch: plan.searchBackend == .provider && !providerSearchApproved) {
        [weak self] in
        await self?.saveToolMarks(sessionID)
      }
      if let sendLedger { messages.ledger = sendLedger }
      messages.chooseRecipient = { [weak appleMessages] in await appleMessages?.choose($0) }
      messages.onReceipt = { [weak self] id, receipt in await self?.noteReceipt(receipt, id: id, messageID: responseID) }
      messages.stepBudget = stepBudget
      // Every local route runs on the installed model (F27).
      messages.allowsSending = destination != .thisMac || installedModel?.allowsSensitiveTools == true
      parts.append(messages)
    }
    if plan.parts.contains(.selection) {
      parts.append(SelectionTools(allowsEdit: plan.selectionAllowsEdit) { [weak self] proposal in
        await self?.receiveNativeProposal(proposal, requestID: requestID)
      })
    }
    var toolbox = AssistantToolbox(parts: parts, requiredTool: plan.requiredTool, extraInstructions: plan.extraInstructions)
    toolbox.stepBudget = stepBudget
    return toolbox
  }

  /// The running request sent an iMessage, which is its answer even if no text follows: a failed
  /// request that says to try again would send it twice.
  private var approvedSendRequestID: UUID?

  private func noteApprovedSend() { approvedSendRequestID = activeRequest?.id }

  /// The running turn's question becomes a Messages turn: no pencil or Regenerate on it, and edits
  /// before it say its iMessages stay sent. Session-only, like every turn kind.
  private func markSentMessages(sessionID: UUID) {
    noteApprovedSend()
    // A sent iMessage can't be put back, so a resend's reply has started even with no text yet.
    if pendingResend?.saved.id == sessionID { commitResend() }
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
          let question = sessions[index].messages.lastIndex(where: { $0.role == .user }) else { return }
    sessions[index].messages[question].turnKind = .messages
    persistSessions(changed: sessionID)
  }

  /// Merges a search's sources onto the reply and saves them; a provider's are capped at `limit` (F30).
  private func addNativeSources(_ sources: [WebSearchSource], messageID: UUID, sessionID: UUID, requestID: UUID,
                                limit: Int? = nil) {
    guard activeRequest?.id == requestID, let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
          let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
    var all = sessions[sessionIndex].messages[messageIndex].searchSources ?? []
    for source in sources where !all.contains(where: { $0.url == source.url }) { all.append(source) }
    if let limit { all = Array(all.prefix(limit)) }
    sessions[sessionIndex].messages[messageIndex].searchSources = all
    receiveActivity(.sourcesSelected(all), requestID: requestID)
    persistSessions(immediately: false, changed: sessionID)
  }

  /// The area a provider-search turn may send, looked up on the Mac (F30, spec §2a): only for a nearby
  /// question in the user's own words, with Location on and an area found, once this provider is
  /// allowed on its card. Nil otherwise, and the instruction says to ask which city. Stop ends the turn.
  /// `declined` is true when the user answered Don't allow on the card.
  private func providerSearchLocation(for prompt: String, route: Route, destination: ToolDestination,
                                      sessionID: UUID) async throws -> (location: ProviderSearchLocation?, declined: Bool) {
    guard let provider = CloudProviderID(rawValue: route.providerID), let locationProvider,
          LocationIntent.needsLocation(ScreenSearchContext.question(prompt)) else {
      return (nil, isLocationDeclined(route: route, sessionID: sessionID))
    }
    let declinedBefore = isLocationDeclined(route: route, sessionID: sessionID)
    let found: ApproximateLocation
    do {
      found = try await locationProvider.currentLocation()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return (nil, declinedBefore)
    }
    try Task.checkCancellation()
    let location = found.providerSearchLocation
    guard !location.displayName.isEmpty else { return (nil, declinedBefore) }
    let allowed = await toolPermissions.authorize(.shareLocation(provider: provider, area: location.displayName),
                                                  destination: destination, session: sessionID)
    try Task.checkCancellation()
    // Remembered for this chat and provider until a later Allow (D89).
    let key = Self.locationDeclineKey(provider: provider, sessionID: sessionID)
    if allowed { declinedLocations.remove(key) } else { declinedLocations.insert(key) }
    return allowed ? (location, false) : (nil, true)
  }

  private static func locationDeclineKey(provider: CloudProviderID, sessionID: UUID) -> String {
    "\(sessionID.uuidString)|\(provider.rawValue)"
  }

  /// Whether this chat declined sharing its location with the route's provider (D89).
  private func isLocationDeclined(route: Route, sessionID: UUID) -> Bool {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return declinedLocations.contains(Self.locationDeclineKey(provider: provider, sessionID: sessionID))
  }

  /// Whether a flagged cloud turn may use its provider's own web search (F30). In a chat holding
  /// message text, `allowsProviderSearch` asks first.
  private func providerSearchAllowed(route: Route) -> Bool {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return NativeWebSearch.isAllowed(provider: provider, modelID: route.modelID,
                                     enabledProviders: nativeWebSearchProviders, availability: nativeWebSearchAvailability)
  }

  private func chatHoldsMessageText(_ sessionID: UUID) -> Bool {
    toolPermissions.store.hasMessageText(session: sessionID) || sessions.first { $0.id == sessionID }?.holdsMessageText == true
  }

  /// What a chat holds that a search could repeat, the most private first.
  private func lookUpHolding(_ sessionID: UUID) -> ToolPermissionRequest.Holding? {
    if chatHoldsMessageText(sessionID) { return .messageText }
    if toolPermissions.store.hasContactDetails(session: sessionID) { return .contactDetails }
    return sessions.first { $0.id == sessionID }?.mayHoldLocalFileText == true ? .files : nil
  }

  /// The provider-search card (owner, 2026-10-29): the provider's queries run on its servers, where
  /// no card can ask, so in a chat with something private the user allows the search itself, per
  /// provider. A grant answers without a card; Stop while it shows ends the turn.
  private func allowsProviderSearch(route: Route, destination: ToolDestination, sessionID: UUID,
                                    holding: ToolPermissionRequest.Holding) async throws -> Bool {
    guard let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    let allowed = await toolPermissions.authorize(.providerSearchAfterMessages(provider: provider),
                                                  destination: destination, session: sessionID, holding: holding)
    try Task.checkCancellation()
    return allowed
  }

  private func providerSearchGranted(route: Route, destination: ToolDestination, sessionID: UUID) -> Bool {
    guard let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return toolPermissions.store.isGranted(.providerSearchAfterMessages(provider: provider), destination: destination,
                                           session: sessionID)
  }

  /// A search's places, for its reply's map card (spec §6.6): only a places result whose source
  /// survived context fitting, so the card never shows places the model never saw.
  private func addReplyPlaces(_ results: [WebSearchResult], kept sources: [WebSearchSource], messageID: UUID,
                              requestID: UUID) {
    let kept = Set(sources.map(\.url))
    let places = results.filter { kept.contains($0.source.url) }.compactMap(\.places).flatMap { $0 }
    addReplyPlaces(places, messageID: messageID, requestID: requestID)
  }

  /// A search's weather card (F36), on the wording route: only when its result survived context
  /// fitting. A fallback that grounds again replaces the first attempt's.
  func addWeatherCards(_ results: [WebSearchResult], kept sources: [WebSearchSource], messageID: UUID,
                               requestID: UUID) {
    let kept = Set(sources.map(\.url))
    let cards = results.filter { kept.contains($0.source.url) }.compactMap(\.weatherCard)
    pendingWeatherCards[messageID] = nil
    addWeatherCards(cards, messageID: messageID, requestID: requestID)
  }

  /// Puts weather cards on their reply at once, one per place (a later lookup for the same place
  /// replaces its card). A reply that isn't in the chat yet gets them as it lands. Session-only.
  func addWeatherCards(_ cards: [WeatherCardModel], messageID: UUID, requestID: UUID) {
    guard !cards.isEmpty, activeRequest?.id == requestID else { return }
    func merged(_ existing: [WeatherCardModel]?) -> [WeatherCardModel] {
      var all = existing ?? []
      for card in cards {
        if let index = all.firstIndex(where: { $0.id == card.id }) { all[index] = card } else { all.append(card) }
      }
      return all
    }
    for sessionIndex in sessions.indices {
      if let index = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) {
        sessions[sessionIndex].messages[index].weatherCards = merged(sessions[sessionIndex].messages[index].weatherCards)
        return
      }
    }
    pendingWeatherCards[messageID] = merged(pendingWeatherCards[messageID])
  }

  /// Puts what became of a send on its reply. Not only while its request runs: Stop can come after
  /// Messages has the message, and what happened to it still counts.
  private func noteReceipt(_ receipt: MessagesReceipt?, id: UUID, messageID: UUID) {
    // A reply that has sent something can't give its place back to the one it replaces.
    if receipt?.outcome == .sending { commitResend() }
    for sessionIndex in sessions.indices {
      guard let index = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) else { continue }
      var all = sessions[sessionIndex].messages[index].messageReceipts ?? []
      if let place = all.firstIndex(where: { $0.id == id }) {
        if let receipt { all[place] = receipt } else { all.remove(at: place) }
      } else if let receipt, receipt.outcome != .duplicate || !all.contains(where: { $0.outcome == .duplicate }) {
        // A model that keeps repeating itself is told of once.
        all.append(receipt)
      }
      sessions[sessionIndex].messages[index].messageReceipts = all.isEmpty ? nil : all
      if let receipt, sessions[sessionIndex].id == selectedSessionID { SpokenStatus.announce(MessagesReceiptCard.spoken(receipt)) }
      return
    }
  }

  /// Merges places in arrival order without duplicates. They stay in memory until the reply ends;
  /// places for a request that's no longer running are dropped.
  func addReplyPlaces(_ places: [MapPlace], messageID: UUID, requestID: UUID) {
    guard !places.isEmpty, activeRequest?.id == requestID else { return }
    var merged = replyPlaces[messageID] ?? []
    for place in places where !merged.contains(where: { $0.id == place.id }) { merged.append(place) }
    replyPlaces[messageID] = merged
  }

  /// Puts the places on their replies once the request ends, so the card's pins match the finished
  /// text. `mapPlaces` is session-only and never saved.
  private func attachReplyPlaces() {
    defer { replyPlaces = [:] }
    for (messageID, places) in replyPlaces {
      for sessionIndex in sessions.indices {
        guard let index = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }),
              !sessions[sessionIndex].messages[index].content.allSatisfy(\.isWhitespace) else { continue }
        sessions[sessionIndex].messages[index].mapPlaces = places
      }
    }
  }

  /// Whether the reply's searches ran on the provider's own search (F30).
  private func recordReplySearch(provider: Bool, messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID, let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
          let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
    sessions[sessionIndex].messages[messageIndex].origin?.providerSearch = provider
  }

  /// Clears a reply whose request runs again (F30): its text, sources, proposals and activity
  /// belong to the request that stopped.
  private func restartNativeReply(messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    discardHeldText()
    if let sessionIndex = sessions.firstIndex(where: { $0.id == sessionID }),
       let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) {
      sessions[sessionIndex].messages[messageIndex].content = ""
      sessions[sessionIndex].messages[messageIndex].searchSources = nil
      sessions[sessionIndex].messages[messageIndex].weatherCards = nil
      persistSessions(immediately: false, changed: sessionID)
    }
    // The activity that says so starts again below.
    mayHaveLeft = true
    replyPlaces[messageID] = nil
    pendingWeatherCards[messageID] = nil
    if nativeProposals?.requestID == requestID {
      nativeProposals?.edit = nil
      nativeProposals?.endsWithTranslation = false
    }
    hasReceivedResponse = false
    state = .preparing
    activity = AssistantActivity(id: requestID)
    receiveActivity(.phase(.thinking), requestID: requestID)
  }

  private func receiveNativeProposal(_ proposal: SelectionProposal, requestID: UUID) {
    guard activeRequest?.id == requestID, nativeProposals?.requestID == requestID else { return }
    showHeldText()
    if proposal.language == nil {
      nativeProposals?.edit = proposal.text
    } else if let proposals = nativeProposals,
              let written = sessions.first(where: { $0.id == proposals.sessionID })?.messages
                .first(where: { $0.id == proposals.messageID })?.content {
      // Shown at once: the model's next step can take as long as the translation did.
      append((written.allSatisfy(\.isWhitespace) ? "" : "\n\n") + proposal.text, to: proposals.messageID, in: proposals.sessionID)
      showHeldText()
      nativeProposals?.endsWithTranslation = true
    }
  }

  /// Puts a flagged request's proposed edit in its reply when it ends, as today's revision block,
  /// so the card, the saved chat and later edits read it as they read a typed /edit's revision. A
  /// translation is there already (`receiveNativeProposal`). Replacing the selection still takes a
  /// click, or the automatic-replace setting. After a failure a finished edit is kept, but it never
  /// pastes on its own.
  private func applyNativeProposals(requestID: UUID, failed: Bool) {
    guard let proposals = nativeProposals, proposals.requestID == requestID,
          let sessionIndex = sessions.firstIndex(where: { $0.id == proposals.sessionID }),
          let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == proposals.messageID }) else { return }
    var content = sessions[sessionIndex].messages[messageIndex].content.trimmingCharacters(in: .whitespacesAndNewlines)
    if let edit = proposals.edit, attachedContexts.contains(where: { $0.id == proposals.contextID }) {
      let acknowledgement = content.isEmpty || content.contains("```") || content.contains("<enigma-") ? "Revision ready." : content
      content = SelectionRevisionResponse(acknowledgement: acknowledgement, text: edit).formatted
      // Only a typed /edit pastes on its own; a proposal the model made unasked waits for a click.
      let automatic = !failed && proposals.editRequested && selectionEditingSettings.automaticallyReplace
      selectionRevisions[proposals.messageID] = SelectionRevision(id: proposals.messageID, contextID: proposals.contextID,
                                                                  text: edit, automatic: automatic)
      if automatic {
        replacementTask = Task { [weak self] in await self?.applySelectionRevision(messageID: proposals.messageID) }
      }
    }
    guard content != sessions[sessionIndex].messages[messageIndex].content else { return }
    sessions[sessionIndex].messages[messageIndex].content = content
    // A regenerated reply that only proposed has started, like one that wrote (F3).
    if !content.isEmpty, pendingResend?.saved.id == proposals.sessionID { commitResend() }
    persistSessions(immediately: false, changed: proposals.sessionID)
  }

  /// F32: whether the selected chat's history may go to `route`. A chat holding message text
  /// goes only to a company all of that text was allowed for, and never to one Enigma can't name.
  func messageTextMayGo(to route: Route) -> Bool {
    guard nativeToolsEnabled, route.mode == .cloud, let session = selectedSessionID else { return true }
    guard let destination = ToolDestination(route: route) else {
      return !toolPermissions.store.hasMessageText(session: session)
    }
    return toolPermissions.store.messageTextAllowed(session: session, destination: destination)
  }

  /// Whether Auto must keep the selected chat on this Mac instead of sending it on `route`, its own
  /// pick: a reply about files read here may quote them. Choosing Cloud still sends the chat.
  func localFilesStay(from route: Route) -> Bool {
    route.mode == .cloud && route.isAuto && selectedSession?.mayHoldLocalFileText == true
  }

  /// Whether Auto may send the selected chat, earlier messages included, on `route`.
  func autoMayUse(_ route: Route) -> Bool {
    messageTextMayGo(to: route) && !localFilesStay(from: route)
  }

  /// The room a flagged local turn has for messages beside its system prompt and tools, or nil for
  /// a model without tools. With earlier turns or a summary to keep it is smaller, because
  /// `LocalToolAgent.prepare` drops those first to leave room for tool results; a message on its
  /// own may use it all.
  func localToolInputTokens(for prompt: String) -> Int? {
    guard nativeToolsEnabled, let model = installedModel else { return nil }
    let route = Route(mode: .local, providerID: "local", modelID: model.id, usesNetwork: false)
    guard NativeTools.isCapable(route: route, localModel: model), let destination = ToolDestination(route: route) else { return nil }
    // Built as the turn builds it; its tools never run.
    let toolbox = nativeToolbox(plan: nativeToolPlan(for: ComposerCommands(prompt)), destination: destination, sessionID: UUID(),
                                responseID: UUID(), requestID: UUID(), evidenceTokens: ToolStepBudget.localEvidenceTokens)
    let message = ThinkCommand.message(prompt)
    let room = LocalToolAgent.budget([message], model: model, toolbox: toolbox).availableInputTokens
    // The turns before the current message, which `turnRanges` leaves out.
    let isAlone = appliedSummary == nil && ChatContextPreparer.turnRanges(autoRoutingContextMessages + [message]).isEmpty
    return isAlone ? room : room - ToolStepBudget.historyReserve(of: room)
  }

  /// Marks that a chat holds message text allowed for `destination`, in memory and with the saved chat.
  private func markMessageText(in sessionID: UUID, destination: ToolDestination) {
    toolPermissions.store.markMessageText(session: sessionID, destination: destination)
    if let index = sessions.firstIndex(where: { $0.id == sessionID }) { sessions[index].holdsMessageText = true }
  }

  /// Gate 3: whether one of Enigma's own lookups may run with a query a model wrote. It asks in a chat
  /// that holds message text or contact details, once per kind of lookup, and in one that used files on
  /// this Mac, once for all of them.
  private func mayLookUp(_ permission: ToolPermission, destination: ToolDestination, sessionID: UUID) async -> Bool {
    let store = toolPermissions.store
    let hasMessageText = store.hasMessageText(session: sessionID)
    if hasMessageText || store.hasContactDetails(session: sessionID) {
      guard await toolPermissions.authorize(permission, destination: destination, session: sessionID,
                                            holding: hasMessageText ? .messageText : .contactDetails) else { return false }
    }
    guard sessions.first(where: { $0.id == sessionID })?.mayHoldLocalFileText == true,
          permission.lookUpService != nil else { return true }
    return await toolPermissions.authorize(.lookUpAfterFiles(permission), destination: destination,
                                           session: sessionID)
  }

  /// Saves that a chat holds message text or contact details as soon as a tool returns some, before
  /// any reply can quote it, so gate 3 still asks after a relaunch.
  private func saveToolMarks(_ sessionID: UUID) {
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
    let store = toolPermissions.store
    let addsText = store.hasMessageText(session: sessionID) && sessions[index].holdsMessageText != true
    let addsDetails = store.hasContactDetails(session: sessionID) && sessions[index].holdsContactDetails != true
    guard addsText || addsDetails else { return }
    if addsText { sessions[index].holdsMessageText = true }
    if addsDetails { sessions[index].holdsContactDetails = true }
    if !isUnsaved(sessions[index]) { persistSessions(changed: sessionID) }
  }

  /// Ends what the permission cards granted for chats that are gone.
  private func endToolSessions(_ ids: [UUID]) {
    for id in ids { toolPermissions.store.endSession(id) }
  }

  private func appendFileText(_ text: String, messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    var text = text
    if nativeProposals?.endsWithTranslation == true {
      // Its own line breaks may come in pieces, so they're replaced by one blank line.
      text = String(text.drop(while: \.isNewline))
      guard !text.isEmpty else { return }
      nativeProposals?.endsWithTranslation = false
      text = "\n\n" + text
    }
    append(text, to: messageID, in: sessionID)
  }

  /// `allowsAutomaticSearch` is false when the caller already decided, as the composer does
  /// from its resolved draft: a dismissed search chip must stay off.
  func shouldSearch(_ prompt: String, explicitlyEnabled: Bool, allowsAutomaticSearch: Bool = true) -> Bool {
    // Source material may refine an authorized query, but cannot authorize network access.
    // A typed /maps searches like /search (spec §6.3).
    explicitlyEnabled || ComposerCommands(prompt).maps || (allowsAutomaticSearch && searchSettings?.canSearchAutomatically == true
      && WebSearchPolicy.needsFreshInformation(prompt))
  }

  func submit(_ prompt: String, searchEnabled: Bool = false, allowsAutomaticSearch: Bool = true,
              onAccepted: @escaping @MainActor () -> Void = {}) {
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ThinkCommand.message(trimmedPrompt).content.isEmpty, !isBusy else { return }
    let searchEnabled = shouldSearch(trimmedPrompt, explicitlyEnabled: searchEnabled,
                                     allowsAutomaticSearch: allowsAutomaticSearch)
    if let model = installedModel, model.supportsVision {
      submitScreen(trimmedPrompt, attachment: nil, decision: .text(model.screenModel), selectedMode: .local,
                   searchEnabled: searchEnabled, allowsAutomaticSearch: false, cloudUploadAllowed: { false },
                   onAccepted: onAccepted)
      return
    }
    screenRouteDecision = nil
    let responseID = UUID()
    let userMessage = contextualMessage(trimmedPrompt)
    let request = LocalModelRequest(messages: requestMessages + [userMessage])
    let active = beginGeneration(
      route: Route(mode: .local, providerID: "local", modelID: installedModel?.id ?? "", usesNetwork: searchEnabled),
      modelDisplayName: installedModel?.displayName ?? "Local model", userMessage: userMessage
    )
    contextNotice = nil
    state = .preparing
    pendingUserMessage = userMessage
    let compactedSession = selectedSessionID

    generationTask = Task { [weak self, engine] in
      do {
        try Task.checkCancellation()
        // The engine may be busy with this chat's background run, so wait for it first.
        await self?.waitBeforeEngine(compactedSession, requestID: active.id)
        let model = await engine.installedModel()
        try Task.checkCancellation()
        guard let owner = self, owner.activeRequest?.id == active.id else { return }
        guard let model else { throw LocalInferenceError.noModelInstalled }
        // Resolve the engine's selection before preparation, including when the
        // initial model-library refresh has not finished yet.
        owner.activeRequest = ActiveRequest(
          id: active.id,
          route: Route(mode: .local, providerID: "local", modelID: model.id, usesNetwork: searchEnabled),
          modelDisplayName: model.displayName
        )
        let maximumTokens = request.maximumTokenCount
        let compaction = try await owner.compactedRequest(request.messages, sessionID: compactedSession, requestID: active.id,
          prepare: { try await engine.prepare(LocalModelRequest(messages: $0, maximumTokenCount: maximumTokens)) },
          prepareSummary: { try await engine.prepare(LocalModelRequest(messages: $0, maximumTokenCount: ChatCompactor.summaryOutputTokens)) },
          summary: { engine.stream(LocalModelRequest(messages: $0.messages, maximumTokenCount: ChatCompactor.summaryOutputTokens,
                                                     temperature: 0.2)) })
        var prepared = compaction.prepared
        var sources: [WebSearchSource]?
        if searchEnabled {
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          owner.state = .searching
          let results = try await owner.search(trimmedPrompt, maximumTokens: WebSearchLimits.evidenceTokens, requestID: active.id,
                                               assistantModel: model)
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          owner.state = .preparing
          let grounded = try await WebSearchContext.prepare(messages: owner.locationGrounded(compaction.messages), results: results) {
            try await engine.prepare(LocalModelRequest(messages: $0))
          }
          prepared = grounded.prepared
          sources = grounded.sources
          owner.addReplyPlaces(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
          owner.addWeatherCards(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
          owner.receiveActivity(.sourcesSelected(grounded.sources), requestID: active.id)
        }
        try Task.checkCancellation()
        guard owner.activeRequest?.id == active.id else { return }
        let sessionID = owner.ensureSelectedSession()
        owner.show(prepared)
        owner.append(userMessage, to: sessionID)
        owner.append(ChatMessage(id: responseID, role: .assistant, content: "", searchSources: sources), to: sessionID)
        owner.messagesFollowUpSessionID = nil
        onAccepted()
        try Task.checkCancellation()
        guard owner.activeRequest?.id == active.id else { return }
        let boundedRequest = LocalModelRequest(
          messages: prepared.messages,
          maximumTokenCount: request.maximumTokenCount,
          temperature: request.temperature
        )
        owner.receiveActivity(.phase(.thinking), requestID: active.id)
        for try await fragment in engine.stream(boundedRequest) {
          try Task.checkCancellation()
          guard let self, self.activeRequest?.id == active.id else { return }
          self.append(fragment, to: responseID, in: sessionID)
        }
        try Task.checkCancellation()
        await self?.finishGeneration(id: active.id)
      } catch {
        await self?.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
  }

  func submitScreen(
    _ prompt: String,
    attachment: ScreenAttachment?,
    decision: ScreenRoutingPolicy.Decision,
    selectedMode: ChatMode,
    searchEnabled: Bool = false,
    allowsAutomaticSearch: Bool = true,
    cloudUploadAllowed: @escaping @MainActor () -> Bool,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ThinkCommand.message(prompt).content.isEmpty, !isBusy, let model = decision.model else { return }
    let searchEnabled = shouldSearch(prompt, explicitlyEnabled: searchEnabled, allowsAutomaticSearch: allowsAutomaticSearch)
    guard selectedMode != .local || model.isLocal else {
      fail(ScreenRequestError.cloudUploadNotAllowed)
      return
    }
    if decision.sendsImage && !model.canUseVision {
      fail(ScreenRequestError.textOnlyModel)
      return
    }
    if !messageTextMayGo(to: model.route) {
      fail(NativeToolsError.messageTextStays)
      return
    }
    var userMessage = contextualMessage(prompt)
    if attachment != nil { userMessage.turnKind = .screen }
    let preferOCR = attachment.map {
      ScreenRoutingPolicy.hasConfidentTextForLookup(prompt: prompt,
        ocr: ScreenOCRResult(text: $0.ocrText, confidence: $0.ocrConfidence))
    } ?? false
    let requestText = attachment.map { ScreenPromptContext.text(userPrompt: userMessage.content, ocr: $0.ocrText, preferOCR: preferOCR) } ?? userMessage.content
    var current = userMessage
    current.content = requestText
    let history = requestMessages + [current]
    let pixels = decision.sendsImage ? attachment?.originalImage.cgImage(forProposedRect: nil, context: nil, hints: nil) : nil
    if decision.sendsImage && pixels == nil { fail(ScreenCaptureError.invalidImage); return }
    // Sending tries a model whose warm-up failed again; its error, if any, now shows.
    if model.isLocal { unwarmableModelID = nil }
    let localName = model.isLocal && installedModel?.id == model.id ? installedModel?.displayName : nil
    let active = beginGeneration(route: model.route(searchEnabled: searchEnabled), modelDisplayName: localName ?? model.id, userMessage: userMessage)
    state = .preparing
    contextNotice = nil
    screenRouteDecision = attachment == nil ? nil : decision
    var pending = userMessage
    pending.imagePreview = attachment?.messagePreview
    pendingUserMessage = pending
    let compactedSession = selectedSessionID
    generationTask = Task { [weak self, engine] in
      guard let owner = self else { return }
      var acceptedSession: UUID?
      let responseID = UUID()
      do {
        let image: PreparedScreenImage?
        if let pixels {
          image = try await Task.detached(priority: .userInitiated) { try ScreenImagePreprocessor.prepare(pixels) }.value
        } else { image = nil }
        try Task.checkCancellation()
        guard owner.activeRequest?.id == active.id else { return }
        await owner.waitBeforeEngine(compactedSession, requestID: active.id)
        var target = model
        let requestImage = image
        var requestHistory = history
        var searchQuery: String?
        // Reuse retrieved evidence if an offline cloud attempt falls back to local vision.
        var searchResults: [WebSearchResult]?
        while true {
          do {
            let route = target.route(searchEnabled: searchEnabled)
            let prepare: ([ChatMessage], PreparedScreenImage?) async throws -> PreparedConversation
            let localModel: LocalModel?
            if target.isLocal {
              let installed = await engine.installedModels()
              try Task.checkCancellation()
              guard let installedModel = installed.first(where: { $0.id == target.id }) else { throw LocalInferenceError.noModelInstalled }
              guard await engine.installedModel()?.id == target.id else {
                throw LocalInferenceError.bridgeFailure("The selected local model changed. Please send your draft again.")
              }
              localModel = installedModel
              if installedModel.supportsVision {
                try LocalVisionModelValidation.validate(installedModel)
                await engine.unload()
                try Task.checkCancellation()
                guard owner.activeRequest?.id == active.id else { return }
                prepare = { try await owner.visionEngine.prepare(messages: $0, image: $1, model: installedModel) }
              } else {
                guard requestImage == nil else { throw ScreenRequestError.textOnlyModel }
                guard await engine.installedModel()?.id == target.id else {
                  throw LocalInferenceError.bridgeFailure("The selected local model changed. Please send your draft again.")
                }
                prepare = { messages, _ in try await engine.prepare(LocalModelRequest(messages: messages)) }
              }
            } else {
              localModel = nil
              guard CloudProviderID(rawValue: target.provider) != nil else { throw CloudProviderError.invalidResponse }
              let request = ChatRequest(sessionID: owner.selectedSessionID ?? UUID(), messages: history,
                                        route: route, image: requestImage, allowsCloudImages: requestImage != nil && cloudUploadAllowed())
              try ScreenRequestGuard.validateCloud(request)
              prepare = { messages, image in
                try CloudContext.prepare(ChatRequest(sessionID: request.sessionID, messages: messages,
                  route: route, image: image, allowsCloudImages: request.allowsCloudImages))
              }
            }
            // Validate the full question and screenshot budget before contacting a search provider.
            // The original history: an offline retry must not compact the compacted copy again.
            let compaction = try await owner.compactedRequest(history, sessionID: compactedSession, requestID: active.id,
              prepare: { try await prepare($0, requestImage) },
              prepareSummary: { try await prepare($0, nil) },
              summary: { try await owner.screenOutput($0, image: nil, target: target, localModel: localModel, activeID: active.id,
                                                      cloudUploadAllowed: cloudUploadAllowed, temperature: 0.2) })
            var prepared = compaction.prepared
            requestHistory = compaction.messages
            var sources: [WebSearchSource]?
            if searchEnabled {
              try Task.checkCancellation()
              guard owner.activeRequest?.id == active.id else { return }
              if searchResults == nil {
                if let attachment, searchQuery == nil {
                  owner.activeRequest = ActiveRequest(id: active.id, route: route,
                                                      modelDisplayName: owner.displayName(localModel?.displayName ?? target.id, on: route))
                  owner.state = .refiningSearch
                  owner.receiveActivity(.phase(.refiningSearch), requestID: active.id)
                  let queryRequest = [ChatMessage(role: .user, content:
                    ScreenSearchContext.queryPrompt(question: ScreenSearchContext.question(prompt), material: .screen(ocr: attachment.ocrText)))]
                  let queryContext = try await prepare(queryRequest, requestImage)
                  let queryStream = try await owner.screenOutput(queryContext, image: requestImage,
                    target: target, localModel: localModel, activeID: active.id, cloudUploadAllowed: cloudUploadAllowed,
                    temperature: 0)
                  searchQuery = try ScreenSearchContext.query(from:
                    await ScreenSearchContext.collect(queryStream, maximumBytes: 1_024))
                }
                try Task.checkCancellation()
                guard owner.activeRequest?.id == active.id else { return }
                if requestImage != nil && !target.isLocal && !cloudUploadAllowed() {
                  throw ScreenRequestError.cloudUploadNotAllowed
                }
                owner.state = .searching
                // Screen queries resolve the user's references with relevant observed facts.
                // Pixels, raw OCR, and conversation history are never attached to a search.
                searchResults = try await owner.search(prompt, writtenQuery: searchQuery, maximumTokens: WebSearchLimits.evidenceTokens, requestID: active.id)
              }
              try Task.checkCancellation()
              guard owner.activeRequest?.id == active.id else { return }
              owner.state = .preparing
              if let attachment, let searchQuery {
                requestHistory[requestHistory.count - 1].content = ScreenPromptContext.text(userPrompt: prompt,
                  ocr: attachment.ocrText, preferOCR: preferOCR)
                  + "\n\nSearch query used to retrieve the evidence: " + searchQuery
              }
              let grounded = try await WebSearchContext.prepare(messages: owner.locationGrounded(requestHistory), results: searchResults!) {
                try await prepare($0, requestImage)
              }
              prepared = grounded.prepared
              sources = grounded.sources
              // A fallback grounds again: its places replace the first attempt's.
              owner.replyPlaces[responseID] = nil
              owner.addReplyPlaces(searchResults!, kept: grounded.sources, messageID: responseID, requestID: active.id)
              owner.addWeatherCards(searchResults!, kept: grounded.sources, messageID: responseID, requestID: active.id)
              owner.receiveActivity(.sourcesSelected(grounded.sources), requestID: active.id)
            }
            try Task.checkCancellation()
            guard owner.activeRequest?.id == active.id else { return }
            owner.receiveActivity(.phase(.thinking), requestID: active.id)
            let output = try await owner.screenOutput(prepared, image: requestImage, target: target,
              localModel: localModel, activeID: active.id, cloudUploadAllowed: cloudUploadAllowed,
              temperature: searchEnabled ? 0.2 : 0.7,
              onCutOff: { [weak owner] in await owner?.receiveActivity(.lengthLimit, requestID: active.id) })
            owner.show(prepared)
            owner.activeRequest = ActiveRequest(id: active.id, route: route,
                                                      modelDisplayName: owner.displayName(localModel?.displayName ?? target.id, on: route))
            for try await fragment in output {
              try Task.checkCancellation()
              guard owner.activeRequest?.id == active.id else { return }
              guard !fragment.isEmpty else { continue }
              if acceptedSession == nil {
                let session = owner.ensureSelectedSession()
                acceptedSession = session
                // The preview is UI-only; persistence still saves just the user's question.
                var displayedMessage = userMessage
                displayedMessage.imagePreview = attachment?.messagePreview
                owner.append(displayedMessage, to: session)
                owner.append(ChatMessage(id: responseID, role: .assistant, content: "", searchSources: sources), to: session)
                owner.messagesFollowUpSessionID = nil
                onAccepted()
                try Task.checkCancellation()
                guard owner.activeRequest?.id == active.id else { return }
              }
              owner.append(fragment, to: responseID, in: acceptedSession!)
            }
            guard acceptedSession != nil else {
              throw target.isLocal ? ReplyEndingError.empty : CloudProviderError.streamEndedUnexpectedly
            }
            break
          } catch {
            // A genuinely offline cloud attempt can fall back before any reply is accepted.
            if !target.isLocal, requestImage != nil, acceptedSession == nil,
               isOfflineFailure(error, isOffline: owner.isOffline()),
               let fallback = await engine.installedModel(), fallback.supportsVision, selectedMode == .auto {
              try Task.checkCancellation()
              target = fallback.screenModel
              owner.screenRouteDecision = .vision(target)
              // From here a failure is this Mac's. Only being offline from the start proves the picture stayed.
              if normalizedCloudError(error) as? CloudProviderError != .offline { owner.mayHaveLeft = true }
              owner.activeRequest = ActiveRequest(id: active.id, route: target.route,
                                                  modelDisplayName: owner.displayName(fallback.displayName, on: target.route))
              continue
            }
            throw error
          }
        }
        await owner.finishGeneration(id: active.id)
      } catch {
        await owner.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
  }

  private func screenOutput(
    _ prepared: PreparedConversation, image: PreparedScreenImage?, target: ScreenModel,
    localModel: LocalModel?, activeID: UUID, cloudUploadAllowed: @MainActor () -> Bool,
    temperature: Float = 0.7, onCutOff: @escaping @Sendable () async -> Void = {}
  ) async throws -> AsyncThrowingStream<String, Error> {
    try Task.checkCancellation()
    guard activeRequest?.id == activeID else { throw CancellationError() }
    if let localModel {
      if localModel.supportsVision {
        // The embedded engine was released before loading the tokenizer for preparation.
        return visionEngine.stream(messages: prepared.messages, image: image, model: localModel, temperature: temperature,
                                   onCutOff: onCutOff)
      }
      guard await engine.installedModel()?.id == target.id else {
        throw LocalInferenceError.bridgeFailure("The selected local model changed. Please send your draft again.")
      }
      try Task.checkCancellation()
      guard activeRequest?.id == activeID else { throw CancellationError() }
      return engine.stream(LocalModelRequest(messages: prepared.messages, temperature: temperature))
    }
    guard let providerID = CloudProviderID(rawValue: target.provider) else { throw CloudProviderError.invalidResponse }
    let request = ChatRequest(sessionID: selectedSessionID ?? UUID(), messages: prepared.messages,
      route: target.route, image: image, allowsCloudImages: image != nil && cloudUploadAllowed())
    // Recheck consent at every image-bearing stage, including after search.
    try ScreenRequestGuard.validateCloud(request)
    return cloudProviders.provider(for: providerID).textStream(request) { [weak self] event in
      await self?.receiveActivity(event, requestID: activeID)
    }
  }

  func submitCloud(
    _ prompt: String,
    provider providerID: CloudProviderID,
    modelID: String,
    searchEnabled: Bool = false,
    allowsAutomaticSearch: Bool = true,
    isAuto: Bool = false,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    let searchEnabled = shouldSearch(trimmedPrompt, explicitlyEnabled: searchEnabled,
                                     allowsAutomaticSearch: allowsAutomaticSearch)
    screenRouteDecision = nil
    guard !ThinkCommand.message(trimmedPrompt).content.isEmpty, !trimmedModelID.isEmpty, !isBusy else { return }
    let route = Route(
      mode: .cloud,
      providerID: providerID.rawValue,
      modelID: trimmedModelID,
      usesNetwork: true,
      isAuto: isAuto
    )
    // F32: a cloud model without native tools can't show the card, so it doesn't take a chat whose
    // message text wasn't allowed for its company.
    if !messageTextMayGo(to: route) {
      fail(NativeToolsError.messageTextStays)
      return
    }
    let userMessage = contextualMessage(trimmedPrompt)
    let prepared: PreparedConversation
    contextNotice = nil
    do {
      prepared = try CloudContext.prepare(ChatRequest(
        sessionID: selectedSessionID ?? UUID(), messages: requestMessages + [userMessage], route: route
      ))
    } catch {
      fail(error)
      return
    }
    // Searching, a saved summary and a chat compaction could fit need the asynchronous preparation (F35).
    let history = requestMessages + [userMessage]
    if searchEnabled || selectedSession?.summary != nil
      || (!ChatCompactor.keepsEveryTurn(prepared, of: history) && ChatCompactor.canCompact(history, existing: nil)) {
      submitCloudPreparing(userMessage, route: route, searches: searchEnabled, onAccepted: onAccepted)
      return
    }
    let sessionID = ensureSelectedSession()
    let responseID = UUID()
    let active = beginGeneration(route: route, modelDisplayName: trimmedModelID, userMessage: userMessage)
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    show(prepared)
    state = .preparing
    let provider = cloudProviders.provider(for: providerID)
    let request = ChatRequest(sessionID: sessionID, messages: prepared.messages, route: route)
    generationTask = Task { [weak self] in
      do {
        try Task.checkCancellation()
        guard self?.activeRequest?.id == active.id else { return }
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        for try await event in provider.stream(request) {
          try Task.checkCancellation()
          guard let self, self.activeRequest?.id == active.id else { return }
          switch event {
          case .activity(let update):
            self.receiveActivity(update, requestID: active.id)
          case .token(let fragment):
            self.append(fragment, to: responseID, in: sessionID)
          case .completed:
            break
          }
        }
        try Task.checkCancellation()
        await self?.finishGeneration(id: active.id)
      } catch {
        await self?.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
    // Install the handle before calling out: acceptance may synchronously Stop or start a new chat.
    messagesFollowUpSessionID = nil
    onAccepted()
  }

  /// A cloud send that compacts its chat, and searches, before it's accepted.
  private func submitCloudPreparing(
    _ userMessage: ChatMessage, route: Route, searches: Bool, onAccepted: @escaping @MainActor () -> Void
  ) {
    let history = requestMessages + [userMessage]
    let compactedSession = selectedSessionID
    let active = beginGeneration(route: route, modelDisplayName: route.modelID, userMessage: userMessage)
    state = searches ? .searching : .preparing
    pendingUserMessage = userMessage
    generationTask = Task { [weak self] in
      do {
        try Task.checkCancellation()
        guard let owner = self, owner.activeRequest?.id == active.id,
              let providerID = CloudProviderID(rawValue: route.providerID) else { return }
        let provider = owner.cloudProviders.provider(for: providerID)
        let prepare = { (messages: [ChatMessage]) in
          try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: messages, route: route))
        }
        let compaction = try await owner.compactedRequest(history, sessionID: compactedSession, requestID: active.id,
          prepare: prepare,
          summary: { provider.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
        var prepared = compaction.prepared
        let responseID = UUID()
        var sources: [WebSearchSource]?
        if searches {
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          owner.state = .searching
          let results = try await owner.search(userMessage.content, maximumTokens: WebSearchLimits.evidenceTokens, requestID: active.id)
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          let grounded = try await WebSearchContext.prepare(
            messages: owner.locationGrounded(compaction.messages), results: results) { try prepare($0) }
          prepared = grounded.prepared
          sources = grounded.sources
          owner.addReplyPlaces(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
          owner.addWeatherCards(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
          owner.receiveActivity(.sourcesSelected(grounded.sources), requestID: active.id)
        }
        try Task.checkCancellation()
        guard owner.activeRequest?.id == active.id else { return }
        let sessionID = owner.ensureSelectedSession()
        owner.show(prepared)
        owner.state = .preparing
        owner.append(userMessage, to: sessionID)
        owner.append(ChatMessage(id: responseID, role: .assistant, content: "", searchSources: sources), to: sessionID)
        owner.messagesFollowUpSessionID = nil
        onAccepted()
        try Task.checkCancellation()
        guard owner.activeRequest?.id == active.id else { return }
        let request = ChatRequest(sessionID: sessionID, messages: prepared.messages, route: route)
        owner.receiveActivity(.phase(.thinking), requestID: active.id)
        for try await event in provider.stream(request) {
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          if case .activity(let update) = event { owner.receiveActivity(update, requestID: active.id) }
          if case .token(let fragment) = event {
            owner.append(fragment, to: responseID, in: sessionID)
          }
        }
        try Task.checkCancellation()
        await owner.finishGeneration(id: active.id)
      } catch {
        await self?.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
  }

  func submitAuto(
    _ prompt: String,
    cloud: AutoRouter.CloudConfiguration?,
    searchEnabled: Bool = false,
    allowsAutomaticSearch: Bool = true,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    guard !isBusy, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    state = .idle
    contextNotice = nil
    // Auto starts local: with a flagged local model, its own tools decide about search.
    let localFlagged = nativeToolsEnabled && installedModel.map {
      NativeTools.isCapable(route: Route(mode: .local, providerID: "local", modelID: $0.id, usesNetwork: false), localModel: $0)
    } == true
    let searchEnabled = localFlagged ? searchEnabled
      : shouldSearch(prompt, explicitlyEnabled: searchEnabled, allowsAutomaticSearch: allowsAutomaticSearch)
    var decision = (searchEnabled || AutoRouter.shouldRun(for: .auto, cloud: cloud))
      ? AutoRouter.decide(AutoRouter.Request(
        selectedMode: .auto, webSearchEnabled: searchEnabled,
        prompt: ConversationContextPrompt.expand(contextualMessage(prompt, responseInstructions: false)).content,
        question: prompt, contextMessages: autoRoutingContextMessages,
        localModel: installedModel, localInputTokens: localToolInputTokens(for: (searchEnabled ? "/search " : "") + prompt),
        cloud: cloud, modelChoosesSearch: localFlagged,
        summary: appliedSummary.map(ChatCompactor.rendered)
      ))
      : AutoRouter.localFallback(localModel: installedModel)
    // A chat holding message text stays where that text was allowed, as Auto /messages stays on this Mac.
    // So does one that used files on this Mac; that one says so.
    if let route = decision.route, !autoMayUse(route) {
      decision = AutoRouter.localFallback(localModel: installedModel)
      if localFilesStay(from: route) {
        if decision.route == nil {
          decision = AutoRouter.Decision(route: nil, modelDisplayName: nil, reason: decision.reason, limitation: .localFilesStay)
        } else {
          nextReplyNotice = AutoRouter.localFilesStayNotice
        }
      }
    }
    autoRouteDecision = decision
    guard let route = decision.route else { return }
    // A send that never started, such as one waiting for a permission, leaves no reply to label.
    defer { if activeRequest == nil { nextReplyNotice = nil } }
    // Owner, 2026-11-03: say why a long chat left this Mac.
    if decision.reason == .exceedsLocalContext, route.mode == .cloud { nextReplyNotice = Self.longContextNotice }
    if nativeToolsEnabled, NativeTools.isCapable(route: route, localModel: installedModel) {
      // A search chip shown for an unflagged local model counts as a typed /search here.
      let typed = ComposerCommands((searchEnabled ? "/search " : "") + prompt)
      submitNative(prompt, route: route, plan: nativeToolPlan(for: typed), onAccepted: onAccepted)
      return
    }
    switch route.mode {
    // The search decision is made; the route it picked must not make it again.
    case .local:
      submit(prompt, searchEnabled: searchEnabled, allowsAutomaticSearch: false, onAccepted: onAccepted)
    case .cloud:
      guard let provider = CloudProviderID(rawValue: route.providerID) else { return }
      submitCloud(prompt, provider: provider, modelID: route.modelID, searchEnabled: searchEnabled,
                  allowsAutomaticSearch: false, isAuto: route.isAuto, onAccepted: onAccepted)
    case .auto:
      break
    }
  }

  func clearAutoRouteDecision() {
    autoRouteDecision = nil
  }

  // MARK: Resend (F3, F9)

  /// Sends the user message `id` again, as `text` or, when nil, as it was with its /think choice,
  /// on the route `send` picks; `send` gets the prompt and whether the replaced turn searched, which
  /// only a regenerate repeats: an edit is new text, so it's always false and the route decides.
  /// The message and everything after it are hidden, and left out of the request, but stay in the
  /// chat and on disk until the new reply's first token. A failure, or Stop, before that puts
  /// them back. `removed` gets the ids, and activity ids, of the messages dropped then.
  func resend(fromUserMessage id: UUID, text: String? = nil,
              send: (_ prompt: String, _ searches: Bool) -> Void,
              removed: @escaping @MainActor (Set<UUID>) -> Void = { _ in }) {
    guard !isBusy, pendingResend == nil, let session = selectedSession,
          let index = session.messages.firstIndex(where: { $0.id == id && $0.role == .user }) else { return }
    let question = session.messages[index]
    let replaced = session.messages[index...]
    // Only the replaced turn's own reply decides, not the later turns it drops.
    let searched = session.messages[(index + 1)...].prefix { $0.role != .user }
      .contains { !($0.searchSources?.isEmpty ?? true) }
    returnedEdit = nil
    pendingResend = PendingResend(saved: session, replacedIDs: Set(replaced.map(\.id)), searched: text == nil ? searched : nil,
                                  edit: text.map { ReturnedEdit(messageID: id, text: $0) }, removed: removed)
    send((question.extendedThinking == true ? "/think " : "") + (text ?? question.content), text == nil && searched)
    // A route that started nothing leaves the chat as it was.
    if activeRequest == nil {
      returnedEdit = pendingResend?.edit
      pendingResend = nil
    }
  }

  /// The new reply's first token: the replaced messages go, in memory and on disk.
  private func commitResend() {
    guard let resend = pendingResend else { return }
    pendingResend = nil
    guard let index = sessions.firstIndex(where: { $0.id == resend.saved.id }) else { return }
    let dropped = sessions[index].messages.filter { resend.replacedIDs.contains($0.id) }
    sessions[index].messages.removeAll { resend.replacedIDs.contains($0.id) }
    // A summary that covered a dropped message no longer matches the chat (F35).
    if let through = sessions[index].summary?.throughMessageID, resend.replacedIDs.contains(through) {
      sessions[index].summary = nil
    }
    for message in dropped { selectionRevisions[message.id] = nil }
    // An edited first message retitles the chat, unless it was renamed or titled already (F38).
    if let first = dropped.first(where: { $0.role == .user }), first.id == resend.saved.messages.first(where: { $0.role == .user })?.id,
       sessions[index].title == ChatSession.title(for: first.content),
       let new = sessions[index].messages.first(where: { $0.role == .user }) {
      sessions[index].title = ChatSession.title(for: new.content)
    }
    resend.removed(Set(dropped.flatMap { [$0.id, $0.activity?.id].compactMap { $0 } }))
  }

  /// Before the first token: the chat goes back to how it was saved.
  private func restoreResend() {
    guard let resend = pendingResend else { return }
    pendingResend = nil
    returnedEdit = resend.edit
    guard let index = sessions.firstIndex(where: { $0.id == resend.saved.id }) else { return }
    let kept = Set(resend.saved.messages.map(\.id))
    sessions[index].messages.removeAll { !kept.contains($0.id) }
    sessions[index].lastActivityAt = resend.saved.lastActivityAt
    sortAndPersistSessions(changed: resend.saved.id)
  }

  /// Stops the running request and holds the message queue. The returned
  /// consumer task can be awaited to observe its shutdown.
  @discardableResult
  func stopStreaming() -> Task<Void, Never>? {
    guard let task = generationTask else { return nil }
    showHeldText()
    files.revoke()
    appleMessages.decline()
    holdQueue()
    if let id = activeRequest?.id { receiveActivity(.phase(.cancelled), requestID: id) }
    endTrace(.stopped)
    noteWhatMayHaveLeft()
    // A stopped reply with text keeps its card (D146); finishGeneration won't run for it.
    attachReplyPlaces()
    restoreResend()
    // Revoke ownership before cancellation can release any queued events or cleanup.
    activeRequest = nil
    activity = nil
    activityMessageID = nil
    pendingUserMessage = nil
    generationTask = nil
    state = .idle
    task.cancel()
    sessionWriter.flush()
    scheduleIdleUnload()
    applyPendingModelSelection()
    return task
  }

  /// Opens a fresh chat: no chat selected, as at launch. Nothing is written
  /// for it; `ensureSelectedSession()` makes it once it's used.
  func newChat() {
    cancelTourReply()
    // Stopping first: a question still being prepared never reached its
    // chat, so a chat it was the first of is left empty and goes.
    stopStreaming()
    clearQueue()
    leaveEmptyChat(for: nil)
    discardTemporaryChat()
    SelectionContextService.shared.discardTarget()
    files.restoreSelection(nil)
    contextNotice = nil
    appleMessages.issue = nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    messagesFollowUpSessionID = nil
    if case .failed = state { state = .idle }
    failureToRestore = nil
    selectedSessionID = nil
    files.conversationID = nil
  }

  /// Leaving the open chat for `next`, or for a new chat: a chat that never
  /// got a message, as one that only had files attached, goes. It was never
  /// written. Temporary and selection chats go through `discardTemporaryChat()`.
  private func leaveEmptyChat(for next: UUID?) {
    guard let id = selectedSessionID, id != next, id != temporarySessionID, id != selectionSessionID,
          let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].messages.isEmpty else { return }
    sessions.remove(at: index)
    endToolSessions([id])
  }

  func selectSession(id: UUID) {
    guard sessions.contains(where: { $0.id == id }), !isBusy else { return }
    openChat(id)
  }

  /// Opens a saved chat. What the last one showed, such as its error and how it was routed, stays with it.
  private func openChat(_ id: UUID) {
    leaveEmptyChat(for: id)
    if id != selectionSessionID { discardTemporaryChat(); SelectionContextService.shared.discardTarget() }
    if id != selectedSessionID {
      messagesFollowUpSessionID = nil
      appleMessages.issue = nil
      clearQueue()
      autoRouteDecision = nil
      screenRouteDecision = nil
      if case .failed = state { state = .idle }
      failureToRestore = nil
    }
    selectedSessionID = id
    files.restoreSelection(selectedSession?.workspace)
    files.conversationID = selectedSessionID
    contextNotice = nil
  }

  /// Returns whether another chat is open now.
  @discardableResult
  func cycleRecentChat() -> Bool {
    let order = historySessions
    guard !isBusy, !order.isEmpty else { return false }
    let selectedIndex = selectedSessionID.flatMap { id in order.firstIndex(where: { $0.id == id }) }
    let nextID = order[selectedIndex.map { ($0 + 1) % order.count } ?? 0].id
    let changes = nextID != selectedSessionID
    openChat(nextID)
    return changes
  }

  /// Why another chat can't be opened now, for the sidebar's rows; nil when it can.
  var chatSwitchBlock: String? {
    if isWritingReply { return "Stop the reply to switch chats" }
    if activeRequest != nil || files.isPicking || isApplyingSelection { return "You can switch chats once Enigma is done" }
    return isBusy ? "You can switch chats once the model is ready" : nil
  }

  /// Deletes a saved chat for good. Deleting the open one opens a new chat; what's in the composer stays.
  func deleteChat(id: UUID) {
    guard historySessions.contains(where: { $0.id == id }) else { return }
    guard !isBusy || id != selectedSessionID else {
      contextNotice = "Enigma is busy, so this chat wasn't deleted. Try again in a moment."
      return
    }
    compactions[id]?.task.cancel()
    if titleRun?.sessionID == id { titleRun?.task.cancel() }
    if id == selectedSessionID { newChat() }
    sessions.removeAll { $0.id == id }
    endToolSessions([id])
    persistSessions(changed: id)
  }

  /// Everything not yet written, on this thread: the app quits as soon as this returns.
  func saveBeforeQuit() {
    showHeldText()
    sessionWriter.flushSynchronously()
    if let temporarySessionID { files.discardChanges(inTemporaryChat: temporarySessionID) }
    files.saveBeforeQuit()
  }

  func applicationBecameActive() {
    scheduleIdleUnload()
  }

  func applicationBecameInactive() {
    showHeldText()
    sessionWriter.flush()
    scheduleIdleUnload()
  }

  private func cancelIdleUnload() {
    idleUnloadTask?.cancel()
    idleUnloadTask = nil
  }

  private func scheduleIdleUnload() {
    // Focus changes and reading an open chat do not extend the model's lifetime.
    // File picking and applying a finished selection also do not use inference.
    // A download doesn't use the engine, so it doesn't keep the model loaded.
    guard idleUnloadTask == nil, activeRequest == nil, generationTask == nil, compactions.isEmpty, titleRun == nil,
          modelOperation?.blocksChat != true else { return }
    switch state {
    case .idle, .failed: break
    default: return
    }
    idleUnloadTask = Task { [weak self, engine, idleUnloadDelay, sleep] in
      do {
        try await sleep(idleUnloadDelay)
        try Task.checkCancellation()
        guard let self else { return }
        self.idleUnloadTask = nil
        guard self.activeRequest == nil, self.generationTask == nil, self.compactions.isEmpty, self.titleRun == nil,
              self.modelOperation?.blocksChat != true else { return }
        // The server manages its own idle timer on its actor, where it can check
        // active inference atomically. A UI timer must not terminate a new request.
        await engine.unload()
      } catch {
        // A new request or model operation superseded this idle period.
      }
    }
  }

  private func ensureSelectedSession() -> UUID {
    if let selectedSessionID { return selectedSessionID }
    // Not written until its first message lands; it goes to the top of
    // Recents then, by its activity.
    let session = ChatSession()
    sessions.insert(session, at: 0)
    selectedSessionID = session.id
    files.conversationID = session.id
    return session.id
  }

  private func append(_ message: ChatMessage, to sessionID: UUID) {
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
    var message = message
    if message.role == .assistant, let activeRequest {
      activityMessageID = message.id
      message.activity = activity
      // The free pool may answer on another model than the one chosen (F34).
      message.origin = ReplyOrigin(mode: activeRequest.route.mode, providerID: activeRequest.route.providerID,
                                   modelName: activity?.answeredBy.map { cloudModelName?($0) ?? $0 } ?? activeRequest.modelDisplayName,
                                   braveSearch: braveSearchRequest == activeRequest.id)
      if let cards = pendingWeatherCards.removeValue(forKey: message.id) { message.weatherCards = cards }
    }
    if message.role == .user, activeRequest != nil, !mayHaveLeft { questionsKeptHere.insert(message.id) }
    sessions[index].append(message)
    if pendingUserMessage?.id == message.id { pendingUserMessage = nil }
    sortAndPersistSessions(changed: sessionID)
  }

  /// Adds a piece of the reply. The first shows at once and later ones at most every
  /// `textInterval`: each update lays out the whole chat, so a fast model would outrun the window.
  private func append(_ fragment: String, to messageID: UUID, in sessionID: UUID) {
    lastRequestActivityAt = .now
    if state != .streaming { state = .streaming }
    guard !fragment.isEmpty else { return }
    // Blank space isn't a reply yet: one that never gets further puts the old one back.
    if !fragment.allSatisfy(\.isWhitespace), pendingResend?.saved.id == sessionID,
       pendingResend?.replacedIDs.contains(messageID) == false {
      commitResend()
    }
    if !hasReceivedResponse {
      trace?.mark(.firstText)
      hasReceivedResponse = true
    }
    if heldText?.messageID != messageID { showHeldText() }
    heldText = HeldText(text: (heldText?.text ?? "") + fragment, messageID: messageID, sessionID: sessionID)
    if let id = activeRequest?.id, activity?.phase != .generating { receiveActivity(.phase(.generating), requestID: id) }
    let wait = lastTextShownAt.map { textInterval - $0.duration(to: .now) } ?? .zero
    if wait <= .zero {
      showHeldText()
    } else if heldTextTask == nil {
      heldTextTask = Task { [weak self] in
        guard (try? await Task.sleep(for: wait)) != nil else { return }
        self?.showHeldText()
      }
    }
  }

  /// Puts the text received since the last update in its reply. Runs before anything reads the
  /// reply, ends it, or shows a step that came after the text.
  private func showHeldText() {
    heldTextTask?.cancel()
    heldTextTask = nil
    guard let held = heldText else { return }
    heldText = nil
    lastTextShownAt = .now
    guard let sessionIndex = sessions.firstIndex(where: { $0.id == held.sessionID }),
          let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == held.messageID }) else { return }
    // One change to `sessions`, so one update of the window.
    var session = sessions[sessionIndex]
    session.messages[messageIndex].content.append(held.text)
    session.lastActivityAt = .now
    sessions[sessionIndex] = session
    // Appending the assistant message already put this session first and applied retention.
    persistSessions(immediately: false, changed: held.sessionID)
  }

  private func discardHeldText() {
    heldTextTask?.cancel()
    heldTextTask = nil
    heldText = nil
  }

  /// A chat kept out of retention and of the saved file: the temporary chat,
  /// and any chat with no messages yet, such as a new one with files
  /// attached, or the selection's chat after moving to the window, which is
  /// in Recents straight away. It's written once its first question lands,
  /// so an empty or abandoned chat never costs an older saved chat.
  private func isUnsaved(_ session: ChatSession) -> Bool {
    session.id == temporarySessionID || session.messages.isEmpty
  }

  private func sortAndPersistSessions(changed: UUID) {
    sessions.sort { $0.lastActivityAt > $1.lastActivityAt }
    // The open chat and the changed one stay whatever their dates: after the clock moves back,
    // ten others can look newer.
    let saved = sessions.filter { !isUnsaved($0) }
    let inUse = saved.filter { $0.id == selectedSessionID || $0.id == changed }
    let retained = Set((inUse + saved.filter { !inUse.contains($0) })
      .prefix(ChatSessionStore.maximumRetainedSessions).map(\.id))
    let evicted = sessions.filter { !isUnsaved($0) && !retained.contains($0.id) }.map(\.id)
    sessions.removeAll { !isUnsaved($0) && !retained.contains($0.id) }
    endToolSessions(evicted)
    persistSessions(changed: changed)
  }

  /// `changed` is the chat with something new to save, which may not be the open one.
  private func persistSessions(immediately: Bool = true, changed: UUID) {
    guard changed != temporarySessionID else { return }
    sessionWriter.schedule(immediately: immediately) { [weak self] in
      guard let self else { return nil }
      // A chat whose reply is being regenerated stays as it was until the new reply's first token (F3).
      let saved = self.pendingResend?.saved
      return self.sessions.filter { !self.isUnsaved($0) }.map { $0.id == saved?.id ? saved! : $0 }
    }
  }

  private func finishInstallation() {
    modelOperation = nil
    installationTask = nil
    scheduleIdleUnload()
    drainQueueSoon()
    // The free space changed, and with it which models fit.
    if let modelAdvisor, modelAdvisor.hardware != nil { Task { await modelAdvisor.detectHardware() } }
  }

  private func updateDownloadProgress(_ progress: ModelDownloadProgress) {
    guard !Task.isCancelled, case .downloading(let shown) = modelOperation else { return }
    // The whole window observes this, and shows whole percents.
    func percent(_ progress: ModelDownloadProgress) -> Int { Int(progress.fractionCompleted * 100) }
    guard percent(progress) != percent(shown) || progress.phase != shown.phase
      || progress.expectedByteCount != shown.expectedByteCount else { return }
    modelOperation = .downloading(progress)
  }

  /// Waits for the current request to end, then holds chat for the commit
  /// and the performance check. The wait ends with cancellation.
  private func holdChatForModelCommit() async throws {
    while isChatActive {
      if case .downloading = modelOperation { modelOperation = .waitingToInstall }
      try await Task.sleep(for: .milliseconds(100))
    }
    try Task.checkCancellation()
    cancelIdleUnload()
    guard modelOperation?.blocksChat != true else { return }
    modelOperation = .installing
    await stopLocalBackgroundRuns()
    // The old model leaves memory before the new package is installed and measured.
    await engine.unload()
    await visionEngine.unload()
    try Task.checkCancellation()
  }

  private func failInstallation(_ error: Error, of name: String? = nil) {
    if Task.isCancelled { finishInstallation(); return }
    showModelFailure(error, installing: name)
    finishInstallation()
  }

  private func showModelFailure(_ error: Error, installing name: String? = nil) {
    modelFailure = name.map { name in
      "Couldn't install \(name): \(error.localizedDescription)"
        + (error is URLError ? " Install it again to go on from what has been downloaded." : "")
    } ?? error.localizedDescription
    needsNewModelList = error as? LocalInferenceError == .unreadableLibrary
    log.record("A model install, delete or switch failed", error: error)
  }

  private func clearModelFailure() {
    modelFailure = nil
    needsNewModelList = false
  }

  /// `prompt` is the user's text; `writtenQuery`, a query the screen path's model already wrote from it.
  /// `refinesQuery` is false for a query a capable model wrote with its tools: it's searched as written.
  /// `toolRecency` is set for `web_search` (F29 CP5): the web route with the tool's recency, never
  /// a route the recognizers chose from the model's query.
  /// `assistantModel` is the small-model path's loaded model: the on-device provider asks it to
  /// rewrite the typed question and check the passages (D107, D108).
  private func search(_ prompt: String, writtenQuery: String? = nil, maximumTokens: Int,
                      requestID: UUID, refinesQuery: Bool = true,
                      toolRecency: SearchRecency?? = nil, skipsLocation: Bool = false,
                      assistantModel: LocalModel? = nil) async throws -> [WebSearchResult] {
    try await searchReportingProvider(prompt, writtenQuery: writtenQuery, maximumTokens: maximumTokens,
                                      requestID: requestID, refinesQuery: refinesQuery, toolRecency: toolRecency,
                                      skipsLocation: skipsLocation, assistantModel: assistantModel).results
  }

  /// `search`, also saying whether Brave answered (D131, D141).
  private func searchReportingProvider(_ prompt: String, writtenQuery: String? = nil, maximumTokens: Int,
                                       requestID: UUID, refinesQuery: Bool = true,
                                       toolRecency: SearchRecency?? = nil, skipsLocation: Bool = false,
                                       assistantModel: LocalModel? = nil) async throws
    -> (results: [WebSearchResult], usedBrave: Bool) {
    receiveActivity(.phase(.searching), requestID: requestID)
    // The user's text loses its slash commands here on every route, before refining, routing
    // and the provider. A model-written query is used as written.
    let question = writtenQuery ?? ScreenSearchContext.question(prompt)
    var contextualQuery = question
    var refined = false
    // Only the source material this request carries refines its query.
    let source = requestSource
    if refinesQuery, !source.contexts.isEmpty || source.draft != nil, let active = activeRequest, active.id == requestID {
      state = .refiningSearch
      receiveActivity(.phase(.refiningSearch), requestID: requestID)
      var contexts = source.contexts
      if let draft = source.draft {
        contexts.append(ConversationContext(sourceName: "Proposed revision", text: draft))
      }
      let message = ChatMessage(role: .user, content: ScreenSearchContext.queryPrompt(question: question, material: .attachedText(contexts)))
      let prepared: PreparedConversation
      let stream: AsyncThrowingStream<String, Error>
      if active.route.mode == .local {
        guard let model = await engine.installedModel() else { throw LocalInferenceError.noModelInstalled }
        if model.supportsVision {
          prepared = try await visionEngine.prepare(messages: [message], image: nil, model: model)
          stream = visionEngine.stream(messages: prepared.messages, image: nil, model: model, temperature: 0)
        } else {
          prepared = try await engine.prepare(LocalModelRequest(messages: [message]))
          stream = engine.stream(LocalModelRequest(messages: prepared.messages, maximumTokenCount: 128, temperature: 0))
        }
      } else {
        guard let providerID = CloudProviderID(rawValue: active.route.providerID) else { throw CloudProviderError.invalidResponse }
        prepared = try CloudContext.prepare(ChatRequest(sessionID: selectedSessionID ?? UUID(), messages: [message], route: active.route))
        stream = cloudProviders.provider(for: providerID).textStream(ChatRequest(
          sessionID: selectedSessionID ?? UUID(), messages: prepared.messages, route: active.route))
      }
      do {
        contextualQuery = try ScreenSearchContext.query(from:
          await ScreenSearchContext.collect(stream, maximumBytes: 1_024), source: .attachedText)
        refined = true
      } catch ScreenSearchError.outputTooLong {
        throw ScreenSearchError.outputTooLong(.attachedText)
      }
      try Task.checkCancellation()
      guard activeRequest?.id == requestID else { throw CancellationError() }
      state = .searching
      receiveActivity(.phase(.searching), requestID: requestID)
    }
    guard !contextualQuery.isEmpty else { throw WebSearchError.emptyQuery }
    // The route, location and recency come from the typed question, never from a written query.
    let typedQuestion = ScreenSearchContext.question(prompt)
    // /maps picks places on small models; a capable model's web_search keeps the question's own route.
    let decision = SearchRouting.decide(question: typedQuestion, maps: toolRecency == nil && ComposerCommands(prompt).maps)
    var request = WebSearchRequest(query: contextualQuery, route: decision.route, namedPlace: decision.namedPlace,
      recency: WebSearchPolicy.recency(typedQuestion), maximumTokens: maximumTokens)
    request.weatherDays = WeatherDays(question: typedQuestion)
    if let toolRecency {
      request.route = .web
      request.namedPlace = nil
      request.recency = toolRecency
    }
    // Only the typed question itself is rewritten; a query a model wrote goes as written (D107).
    request.isTypedQuestion = writtenQuery == nil && toolRecency == nil && !refined
    // A declined share-location card keeps web_search from the location too (D89).
    // Nor does a query a model wrote ask for it without "near me": get_weather answers the weather here.
    let needsLocation = decision.needsCurrentLocation
      && (toolRecency == nil || LocationIntent.hasNearbyCue(normalized: WebSearchPolicy.questionText(typedQuestion)))
    if needsLocation, !skipsLocation, let locationProvider {
      do {
        let location = try await locationProvider.currentLocation()
        try Task.checkCancellation()
        guard activeRequest?.id == requestID else { throw CancellationError() }
        // The model gets the exact location, local or cloud; the search sites only the city (owner, 2026-10-31).
        requestLocationContext = location.modelContext
        request.city = location.searchCity
        request.coordinate = location.coordinate
        request.distanceOrigin = location.exactCoordinate
      } catch is LocationError where toolRecency != nil {
        // Location is off or not found: the model's own search still runs, without a city.
        try Task.checkCancellation()
      }
    }
    // Only the embedded text engine's models: a vision model on this path gets the code-only
    // clean-up and no check (D120, D124).
    let assistant = assistantModel.flatMap {
      $0.supportsVision ? nil : LocalModelSearchAssistant(engine: engine) as any SearchModelAssistant
    }
    let onActivity: AssistantActivitySink = { [weak self] event in
      // Retrieval candidates are not citation sources until context fitting selects them.
      if case .sourcesDiscovered = event {
        await self?.receiveActivity(.phase(.readingSources), requestID: requestID)
      }
    }
    var results: [WebSearchResult]
    var usedBrave = false
    // Brave answers web searches only: places and weather stay on Apple Maps and Open-Meteo (D138).
    if request.route == .web, usesBraveSearch, let braveSearch {
      do {
        results = try await braveSearch.search(request, assistant: nil, onActivity: onActivity)
        // Brave never sees the blocked sites, so they're dropped here (D132).
        results = results.filter { searchSettings?.isBlocked($0.source.url) != true }
        guard !results.isEmpty else { throw WebSearchError.noResults }
        usedBrave = true
        recordBraveSearch(requestID: requestID)
      } catch WebSearchError.missingAPIKey {
        // The key went outside Enigma, as in Keychain Access: no key means on-device (D130), and
        // Settings and gate 3 stop naming Brave (D141).
        try Task.checkCancellation()
        searchSettings?.refreshKeyState()
        results = try await webSearch.search(request, assistant: assistant, onActivity: onActivity)
      } catch let error as WebSearchError {
        throw error.namingBrave
      }
    } else {
      results = try await webSearch.search(request, assistant: assistant, onActivity: onActivity)
    }
    try Task.checkCancellation()
    receiveActivity(.phase(.readingSources), requestID: requestID)
    return (results, usedBrave)
  }

  /// Brave runs the next search while a Brave key is saved; otherwise on-device (D128, D129).
  var usesBraveSearch: Bool { braveSearch != nil && searchSettings?.hasAPIKey == true }

  /// The current request, once Brave answered one of its searches, for the reply's footer (D131).
  /// One request at a time, so it never grows (D141).
  private var braveSearchRequest: UUID?

  private func recordBraveSearch(requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    braveSearchRequest = requestID
    for sessionIndex in sessions.indices {
      for messageIndex in sessions[sessionIndex].messages.indices
      where sessions[sessionIndex].messages[messageIndex].id == activityMessageID {
        sessions[sessionIndex].messages[messageIndex].origin?.braveSearch = true
      }
    }
  }

  private func receiveActivity(_ event: AssistantActivityEvent, requestID: UUID) {
    guard activeRequest?.id == requestID, var updated = activity else { return }
    if case .sourcesSelected(let sources) = event, !sources.isEmpty { trace?.mark(.searched) }
    updated.apply(event)
    guard updated != activity else { return }
    // Text that came before this step shows before it.
    showHeldText()
    activity = updated
    guard activeRequest?.id == requestID, let messageID = activityMessageID,
          let sessionIndex = sessions.firstIndex(where: { $0.messages.contains(where: { $0.id == messageID }) }),
          let messageIndex = sessions[sessionIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
    sessions[sessionIndex].messages[messageIndex].activity = updated
    // The free pool answered on another model than the chosen one (F34).
    if case .answeredBy(let model) = event, let origin = sessions[sessionIndex].messages[messageIndex].origin {
      sessions[sessionIndex].messages[messageIndex].origin = ReplyOrigin(
        mode: origin.mode, providerID: origin.providerID, modelName: cloudModelName?(model) ?? model,
        providerSearch: origin.providerSearch, braveSearch: origin.braveSearch)
    }
  }

  private func locationGrounded(_ messages: [ChatMessage]) -> [ChatMessage] {
    guard let context = requestLocationContext, !messages.isEmpty else { return messages }
    var result = messages
    result[result.count - 1].content += "\n\n" + context + "\nUse this location for this question only; mention the area in your answer, but don't repeat the coordinates."
    return result
  }

  /// Names a cloud model from its ID, where its list does.
  var cloudModelName: ((String) -> String?)?

  private func displayName(_ name: String, on route: Route) -> String {
    route.mode == .cloud && name == route.modelID ? cloudModelName?(name) ?? name : name
  }

  private func beginGeneration(route: Route, modelDisplayName: String, userMessage: ChatMessage) -> ActiveRequest {
    cancelIdleUnload()
    toolPermissions.startTurn()
    // A title still being written gives way to the new message (F38).
    titleRun?.task.cancel()
    requestLocationContext = nil
    let request = ActiveRequest(id: UUID(), route: route, modelDisplayName: displayName(modelDisplayName, on: route))
    mayHaveLeft = earlierTryMayHaveLeft
    replyPlaces = [:]
    pendingWeatherCards = [:]
    pendingUserMessage = nil
    hasReceivedResponse = false
    lastTextShownAt = nil
    activeRequest = request
    trace = RequestTrace(requestID: request.id)
    requestSource = (userMessage.contexts ?? [], userMessage.selectionDraft)
    nativeProposals = nil
    // The note that a chat opened in the window is saved, or private, is said
    // once, under its first exchange: the next message ends it.
    if messages.contains(where: { $0.role == .user }) { openedSelectionChat = nil }
    selectionEditRequest = nil
    if userMessage.selectionResponseMode == .edit,
       let context = userMessage.contexts?.first(where: { $0.kind == .selectedText }) {
      selectionEditRequest = (request.id, context.id, selectionEditingSettings.automaticallyReplace)
    }
    activityMessageID = nil
    braveSearchRequest = nil
    activity = AssistantActivity(id: request.id)
    if let notice = nextReplyNotice ?? CloudPreferencesStore().takeMoveNotice(for: request.route) {
      activity?.apply(.notice(notice))
      nextReplyNotice = nil
    }
    return request
  }

  /// Whether the running request's reply has nothing to show: no text, which a proposal has
  /// become by now, and no weather card. A message that wasn't sent is worth a receipt, but not the
  /// reply this one would replace.
  private var isReplyEmpty: Bool {
    guard let messageID = activityMessageID,
          let reply = sessions.lazy.flatMap(\.messages).first(where: { $0.id == messageID }) else { return true }
    return reply.content.allSatisfy(\.isWhitespace) && reply.weatherCards?.isEmpty != false
      && !(reply.messageReceipts ?? []).contains { pendingResend == nil || $0.outcome.mayBeSent }
  }

  /// The request's one line in the log: how it ended, and how long each part took.
  private func endTrace(_ end: RequestTrace.End, error: (any Error)? = nil) {
    guard let trace, let activeRequest, trace.requestID == activeRequest.id else { return }
    log.record(trace.finish(end, error: error, route: activeRequest.route, messageCount: messages.count))
    // A failure is still to be shown, and isn't a refusal.
    if end != .failed { self.trace = nil }
  }

  /// A request's name in the log. An imported model is named after its file, and the log has no file names.
  private func logName(of request: ActiveRequest) -> String {
    guard request.route.mode == .local, !request.route.modelID.isEmpty else { return request.displayName }
    let known = installedModels.compactMap(\.catalogDescriptor) + LocalModelManifest.bundled.models
    return "Local · " + (known.first { $0.id == request.route.modelID }?.displayName ?? "imported model")
  }

  func selectionDisplayMessage(_ message: ChatMessage) -> ChatMessage {
    guard message.role == .assistant else { return message }
    guard isSelectionChat else {
      // A kept selection chat, reopened once its selection has gone: show the
      // revised text as text, without the card's protocol.
      guard let response = SelectionRevisionResponse.parse(message.content) else { return message }
      var copy = message
      copy.content = response.acknowledgement + "\n\n" + response.text
        .split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
      return copy
    }
    let request = messages.prefix { $0.id != message.id }.last { $0.role == .user }
    guard request?.selectionResponseMode == .edit || selectionRevisions[message.id] != nil else { return message }
    var copy = message
    copy.content = SelectionRevisionResponse.visibleText(message.content, streaming: activeRequest != nil)
    return copy
  }

  func updateSelectionRevision(messageID: UUID, text: String) {
    guard selectionRevisions[messageID]?.status == .ready || selectionRevisions[messageID]?.status == .failed else { return }
    selectionRevisions[messageID]?.text = text
  }

  func applySelectionRevision(messageID: UUID) async {
    guard !Task.isCancelled, activeRequest == nil, !isApplyingSelection, let revision = selectionRevisions[messageID],
          revision.status == .ready || revision.status == .failed,
          attachedContexts.contains(where: { $0.id == revision.contextID }), !revision.text.isEmpty else { return }
    if revision.automatic && !selectionEditingSettings.automaticallyReplace { return }
    isApplyingSelection = true
    selectionRevisions[messageID]?.status = .applying
    defer { isApplyingSelection = false; drainQueueSoon() }
    let sent = await replaceSelection(revision.text, revision.contextID, revision.automatic)
    guard selectionRevisions[messageID]?.contextID == revision.contextID else { return }
    selectionRevisions[messageID]?.status = sent ? .sent : .failed
    selectionRevisions[messageID]?.problem = sent ? nil : replacementProblem()
    if !sent && revision.automatic {
      // Its text would otherwise be hidden, and the request have to run again. The notice says why it
      // waits, often because the person moved on, so the card is a fresh one and not a failure.
      selectionRevisions[messageID]?.automatic = false
      selectionRevisions[messageID]?.status = .ready
      contextNotice = "Automatic replacement was not sent. The revised text is in the card."
    }
  }

  private func recoverSelectionResponse(active: ActiveRequest) async throws -> SelectionRevisionResponse.Recovery? {
    // One bounded model recovery, using the same provider and context. Never retry a paste.
    // Recovery belongs to the current /edit request, so it has the selection and the latest draft.
    var instruction = ThinkCommand.message(SelectionRevisionResponse.recoveryInstructions)
    var contexts = attachedContexts
    if let draft = latestSelectionDraft {
      contexts.append(ConversationContext(kind: .file, sourceName: "Latest proposed revision", text: draft))
    }
    instruction.contexts = contexts.isEmpty ? nil : contexts
    let history = requestMessages + [instruction]
    let stream: AsyncThrowingStream<String, Error>
    if active.route.mode == .local {
      guard let model = await engine.installedModel(), model.id == active.route.modelID else {
        throw LocalInferenceError.noModelInstalled
      }
      if model.supportsVision {
        let prepared = try await visionEngine.prepare(messages: history, image: nil, model: model)
        stream = visionEngine.stream(messages: prepared.messages, image: nil, model: model, temperature: 0)
      } else {
        let prepared = try await engine.prepare(LocalModelRequest(messages: history))
        stream = engine.stream(LocalModelRequest(messages: prepared.messages, temperature: 0))
      }
    } else {
      guard let providerID = CloudProviderID(rawValue: active.route.providerID) else { throw CloudProviderError.invalidResponse }
      let prepared = try CloudContext.prepare(ChatRequest(sessionID: selectedSessionID ?? UUID(), messages: history, route: active.route))
      stream = cloudProviders.provider(for: providerID).textStream(ChatRequest(
        sessionID: selectedSessionID ?? UUID(), messages: prepared.messages, route: active.route))
    }
    return SelectionRevisionResponse.recover(try await ScreenSearchContext.collect(stream, maximumBytes: 300_000))
  }

  /// Shows why a request failed, or was refused.
  /// `context` and `request` are those of a request that ran; one refused at once is still being sent.
  private func fail(_ error: any Error, _ context: ReplyFailure.Context? = nil, request: FailedRequest? = nil) {
    let context = context ?? .init(isInChat: pendingResend != nil, mayHaveLeft: earlierTryMayHaveLeft)
    fail(ReplyFailure(error, context: context), message: error.localizedDescription, request: request)
  }

  private func fail(_ failure: ReplyFailure, message: String? = nil, request: FailedRequest? = nil) {
    let request = request ?? failedRequest()
    var failure = failure
    failure.questionID = request.questionID
    failure.isDraft = request.isDraft
    let all = selectedSession?.messages ?? []
    if let question = all.firstIndex(where: { $0.id == request.questionID }) {
      let after = all[(question + 1)...]
      failure.replyID = after.first.flatMap { $0.role == .assistant ? $0.id : nil }
      if after.contains(where: { $0.role == .user }), failure.answers.contains(where: { [.tryAgain, .onThisMac].contains($0) }) {
        failure.note = [failure.note, ReplyFailure.removesLater].compactMap(\.self).joined(separator: " ")
      }
    }
    self.failure = failure
    state = .failed(message ?? failure.spoken)
  }

  /// Puts away the failure's card.
  func dismissFailure() {
    if case .failed = state { state = .idle }
  }

  /// What the running request did, for the words of its failure.
  private func failureContext() -> ReplyFailure.Context {
    let reply = messages.last.flatMap { $0.id == activityMessageID ? $0 : nil }
    return .init(route: activeRequest?.route, modelName: activeRequest?.modelDisplayName,
                 isInChat: reply != nil || pendingResend != nil,
                 hasText: reply?.content.allSatisfy(\.isWhitespace) == false, activity: activity, mayHaveLeft: mayHaveLeft)
  }

  /// Which message a failed request was about: a question in the chat, the draft, or neither.
  private struct FailedRequest {
    var questionID: UUID?
    var isDraft = false
  }

  private func failedRequest() -> FailedRequest {
    if let resend = pendingResend {
      // An edit goes back to its field.
      return .init(questionID: resend.edit == nil ? resend.saved.messages.first { resend.replacedIDs.contains($0.id) }?.id : nil)
    }
    if let activityMessageID, messages.last?.id == activityMessageID {
      return .init(questionID: messages.last { $0.role == .user }?.id)
    }
    // A queued message goes back to the queue.
    return .init(isDraft: queuedInFlight == nil)
  }

  /// Whether the message about to be sent may have left this Mac already.
  private var earlierTryMayHaveLeft: Bool {
    guard let resend = pendingResend else { return unsentMayHaveLeft }
    return resend.saved.messages.contains {
      $0.role == .user && resend.replacedIDs.contains($0.id) && !questionsKeptHere.contains($0.id)
    }
  }

  /// Remembers, as the running request ends, whether it may have sent words somewhere. A request
  /// takes the chat's earlier messages along, so that counts for all of them.
  private func noteWhatMayHaveLeft(error: (any Error)? = nil) {
    let context = failureContext()
    let stayed = activeRequest?.route.mode == .local ? !context.mayHaveSentElsewhere
      : error.map { ReplyFailure($0, context: context).place?.staysHere == true } ?? false
    guard !stayed else { return }
    questionsKeptHere.subtract((messages + (pendingResend?.saved.messages ?? [])).map(\.id))
    if activityMessageID == nil, pendingResend == nil, !isCompactRequest { unsentMayHaveLeft = true }
  }

  /// `showsProblem` is false when a card already explains the error.
  /// `needsReply` is false where the answer isn't text: File Mode's edits and `/compact`.
  /// `compactsAfter` is false after `/compact`: one that failed would only do the same work again.
  private func finishGeneration(id: UUID, error: Error? = nil, showsProblem: Bool = true, needsReply: Bool = true,
                                compactsAfter: Bool = true) async {
    var error = error
    // Also after Stop, which returns early below: File Mode's workspace and
    // the replaced request's cleanup have let go only now.
    defer { drainQueueSoon() }
    showHeldText()
    if error == nil, !Task.isCancelled, let active = activeRequest, active.id == id,
       let editing = selectionEditRequest, editing.id == id,
       attachedContexts.contains(where: { $0.id == editing.contextID }),
       let message = messages.last, message.role == .assistant, !message.content.isEmpty,
       !message.content.contains(SelectionRevisionResponse.opening) {
      do {
        let recovery = try await recoverSelectionResponse(active: active)
        try Task.checkCancellation()
        guard activeRequest?.id == id else { return }
        if selectionEditRequest?.id == id, attachedContexts.contains(where: { $0.id == editing.contextID }) {
          switch recovery {
          case .revision(let response):
            if let sessionIndex = sessions.firstIndex(where: { $0.id == selectedSessionID }),
               let index = sessions[sessionIndex].messages.firstIndex(where: { $0.id == message.id }) {
              sessions[sessionIndex].messages[index].content = response.formatted
              persistSessions(changed: sessions[sessionIndex].id)
            }
          case .answer: break
          case nil: contextNotice = "The model could not prepare a revised-text card. Ask it to try again."
          }
        }
      } catch {
        if !Task.isCancelled, activeRequest?.id == id, selectionEditRequest?.id == id {
          contextNotice = "The revised-text card could not be prepared. Please try again."
        }
      }
    }
    guard activeRequest?.id == id else { return }
    if !Task.isCancelled { applyNativeProposals(requestID: id, failed: error != nil) }
    nativeProposals = nil
    if error == nil, !Task.isCancelled, let editing = selectionEditRequest, editing.id == id,
       attachedContexts.contains(where: { $0.id == editing.contextID }), let message = messages.last, message.role == .assistant {
      if let response = SelectionRevisionResponse.parse(message.content) {
        let automatic = editing.automatic && selectionEditingSettings.automaticallyReplace
        selectionRevisions[message.id] = SelectionRevision(id: message.id, contextID: editing.contextID,
          text: response.text, automatic: automatic)
        if automatic {
          replacementTask = Task { [weak self] in await self?.applySelectionRevision(messageID: message.id) }
        }
      } else if message.content.contains(SelectionRevisionResponse.opening) {
        contextNotice = "The model did not return a complete revision. Ask it to try again."
      }
    }
    selectionEditRequest = nil
    attachReplyPlaces()
    // The one check for every route: a reply with nothing in it isn't an answer.
    if error == nil, needsReply, !Task.isCancelled, isReplyEmpty, approvedSendRequestID != id { error = ReplyEndingError.empty }
    receiveActivity(.phase(error == nil ? .completed : .failed), requestID: id)
    let failed = failureContext()
    let request = failedRequest()
    noteWhatMayHaveLeft(error: error)
    // A regenerated reply that is only a card replaces the old one; one with nothing puts it back.
    if error == nil, !Task.isCancelled, !isReplyEmpty { commitResend() }
    restoreResend()
    let finishedRoute = activeRequest?.route
    endTrace(error == nil ? (Task.isCancelled ? .stopped : .ok) : .failed, error: error)
    activeRequest = nil
    activity = nil
    activityMessageID = nil
    pendingUserMessage = nil
    generationTask = nil
    if let error, showsProblem { fail(error, failed, request: request) } else { state = .idle }
    trace = nil
    sessionWriter.flush()
    scheduleIdleUnload()
    if error == nil, !Task.isCancelled { queuedInFlight = nil } else { holdQueue() }
    // A model pick waiting for this reply (B21) changes the route, so nothing compacts on the old one.
    let switchesModel = pendingModelID != nil
    applyPendingModelSelection()
    if error == nil, !Task.isCancelled, !switchesModel, let finishedRoute {
      if compactsAfter { compactInBackground(route: finishedRoute) }
      if let sessionID = selectedSessionID { titleInBackground(sessionID: sessionID, route: finishedRoute) }
    }
  }

  // MARK: Compaction (F35)

  /// The one preparation every send path runs: compacts `history` with the route's own `prepare`,
  /// summarizing with the route's model (`summary` streams a prepared request, with no tools),
  /// and keeps a new summary with the chat. The path shows what it sends with `show(_:)`.
  private func compactedRequest(
    _ history: [ChatMessage], sessionID: UUID?, requestID: UUID, force: Bool = false,
    prepare: ([ChatMessage]) async throws -> PreparedConversation,
    summary: (PreparedConversation) async throws -> AsyncThrowingStream<String, Error>
  ) async throws -> ChatCompactor.Result {
    try await compactedRequest(history, sessionID: sessionID, requestID: requestID, force: force, prepare: prepare,
                               prepareSummary: prepare, summary: summary)
  }

  /// `prepareSummary` prepares the summary request: no image, the summary's own output allowance.
  private func compactedRequest(
    _ history: [ChatMessage], sessionID: UUID?, requestID: UUID, force: Bool = false,
    prepare: ([ChatMessage]) async throws -> PreparedConversation,
    prepareSummary: ([ChatMessage]) async throws -> PreparedConversation,
    summary: (PreparedConversation) async throws -> AsyncThrowingStream<String, Error>
  ) async throws -> ChatCompactor.Result {
    // A background compaction still running is waited for; if it failed or timed out, this
    // request drops turns instead of summarizing again.
    var waited: Bool?
    if let sessionID { waited = await waitForCompaction(of: sessionID, requestID: requestID) }
    if waited == nil, skipsSummary.remove(requestID) != nil { waited = false }
    try Task.checkCancellation()
    guard activeRequest?.id == requestID else { throw CancellationError() }
    let existing = sessionID.flatMap { id in sessions.first { $0.id == id }?.summary }
    let result = try await compactor.compact(history, existing: existing, force: force, prepare: prepare,
                                             prepareSummary: prepareSummary) { messages, existing in
      if waited == false { throw CompactionSkipped() }
      receiveActivity(.phase(.summarizing), requestID: requestID)
      let request = try await prepareSummary([ChatCompactor.summaryRequest(messages, existing: existing)])
      return try await Self.summaryText(summary(request))
    }
    try Task.checkCancellation()
    guard activeRequest?.id == requestID else { throw CancellationError() }
    // The request itself is next: the status no longer says it's summarizing.
    if !force, activity?.phase == .summarizing { receiveActivity(.phase(.thinking), requestID: requestID) }
    if let summary = result.newSummary, let sessionID { keep(summary, in: sessionID) }
    return result
  }

  static let nothingToSummarize = "Nothing to summarize yet."
  static let summaryFailed = "Couldn't summarize earlier messages. Try again."

  /// The running request is `/compact`, which writes no reply.
  var isCompactRequest: Bool { activeRequest != nil && trace?.isCompact == true }

  /// `/compact`: summarizes the selected chat's turns on `route`, whatever its usage. Nothing is sent to the model but the summary request.
  func compactNow(route: Route) async {
    guard !isBusy else { return }
    let history = requestMessages
    guard let sessionID = selectedSessionID, ChatCompactor.canSummarize(history, existing: selectedSession?.summary) else {
      contextNotice = Self.nothingToSummarize
      return
    }
    // As on every send: a chat holding message text goes only where that was allowed, and Auto
    // sends no chat that used files on this Mac.
    guard messageTextMayGo(to: route) else {
      // `/compact` is neither a question nor a draft to send again.
      fail(NativeToolsError.messageTextStays, request: FailedRequest())
      return
    }
    guard !localFilesStay(from: route) else {
      fail(ReplyFailure(message: AutoRouter.localFilesStayNotice, isProblem: false), request: FailedRequest())
      return
    }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    let active = beginGeneration(route: route, modelDisplayName: localModel?.displayName ?? route.modelID,
                                 userMessage: ChatMessage(role: .user, content: ""))
    trace?.isCompact = true
    contextNotice = nil
    state = .preparing
    receiveActivity(.phase(.summarizing), requestID: active.id)
    // The preparer needs a current message; this one is never sent.
    let standIn = ChatMessage(role: .user, content: ".")
    let summaryBefore = selectedSession?.summary
    let task = Task { [weak self] in
      guard let owner = self else { return }
      do {
        if route.mode == .local { await owner.waitBeforeEngine(sessionID, requestID: active.id) }
        try Task.checkCancellation()
        let steps = try owner.compactionSteps(route: route, localModel: localModel, sessionID: sessionID, requestID: active.id)
        if steps.unloadsEngine { await owner.engine.unload() }
        let result = try await owner.compactedRequest(history + [standIn], sessionID: sessionID, requestID: active.id,
                                                      force: true, prepare: steps.prepare,
                                                      prepareSummary: steps.prepareSummary, summary: steps.summary)
        owner.contextUsage = result.prepared.usage
        // A background run waited for may have summarized everything already.
        if result.newSummary == nil, owner.sessions.first(where: { $0.id == sessionID })?.summary == summaryBefore {
          owner.contextNotice = Self.summaryFailed
          owner.trace?.problem = .failed
        }
      } catch is CancellationError {
        if owner.trace?.requestID == active.id { owner.trace?.problem = .interrupted }
      } catch {
        if owner.activeRequest?.id == active.id {
          owner.contextNotice = Self.summaryFailed
          owner.trace?.problem = .failed
        }
      }
      await owner.finishGeneration(id: active.id, needsReply: false, compactsAfter: false)
    }
    generationTask = task
    await task.value
  }

  private struct CompactionSteps {
    /// The local model summarizes on another runtime, so the embedded one is unloaded first.
    let unloadsEngine: Bool
    /// Counts as the next send does.
    let prepare: ([ChatMessage]) async throws -> PreparedConversation
    /// Prepares the summary request as it goes: no image, the summary's own allowance.
    let prepareSummary: ([ChatMessage]) async throws -> PreparedConversation
    let summary: (PreparedConversation) async throws -> AsyncThrowingStream<String, Error>
  }

  /// How a chat on `route` is counted and summarized.
  /// `outputTokens` and `temperature` default to a summary's; a title (F38) asks for less.
  private func compactionSteps(route: Route, localModel: LocalModel?, sessionID: UUID, requestID: UUID,
                               outputTokens: Int = ChatCompactor.summaryOutputTokens,
                               temperature: Float = 0.2) throws -> CompactionSteps {
    // A route whose turns have tools is counted with the toolbox its next turn would get, so the
    // usage shown is the next send's; a local one summarizes on the tool runtime, so the model
    // isn't loaded twice.
    let destination = nativeToolsEnabled && NativeTools.isCapable(route: route, localModel: localModel)
      ? ToolDestination(route: route) : nil
    let nextToolbox = destination.map {
      nativeToolbox(plan: nativeToolPlan(for: ComposerCommands("")), destination: $0, sessionID: sessionID, responseID: UUID(),
                    requestID: requestID, evidenceTokens: localModel == nil ? WebSearchLimits.evidenceTokens : ToolStepBudget.localEvidenceTokens)
    }
    let noTools = destination.map { nativeToolbox(plan: .empty, destination: $0, sessionID: sessionID, responseID: UUID(),
                                                  requestID: requestID, evidenceTokens: ToolStepBudget.localEvidenceTokens) }
    let (engine, visionEngine) = (engine, visionEngine)
    if let model = localModel, let toolbox = nextToolbox, let noTools {
      return CompactionSteps(unloadsEngine: true,
                             prepare: { try LocalToolAgent.prepare($0, model: model, toolbox: toolbox) },
                             prepareSummary: { try LocalToolAgent.prepare($0, model: model, toolbox: noTools) },
                             summary: { [unowned self] in toolRuntimeSummary($0, model: model) })
    } else if let model = localModel, model.supportsVision {
      let prepare: ([ChatMessage]) async throws -> PreparedConversation = {
        try await visionEngine.prepare(messages: $0, image: nil, model: model)
      }
      return CompactionSteps(unloadsEngine: true, prepare: prepare, prepareSummary: prepare,
                             summary: { visionEngine.stream(messages: $0.messages, image: nil, model: model, temperature: temperature) })
    } else if localModel != nil {
      return CompactionSteps(
        unloadsEngine: false,
        prepare: { try await engine.prepare(LocalModelRequest(messages: $0)) },
        prepareSummary: { try await engine.prepare(LocalModelRequest(messages: $0, maximumTokenCount: outputTokens)) },
        summary: { engine.stream(LocalModelRequest(messages: $0.messages, maximumTokenCount: outputTokens,
                                                   temperature: temperature)) })
    }
    guard let providerID = CloudProviderID(rawValue: route.providerID) else { throw CloudProviderError.invalidResponse }
    let provider = cloudProviders.provider(for: providerID)
    return CompactionSteps(
      unloadsEngine: false,
      prepare: { try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: $0, route: route), toolbox: nextToolbox) },
      prepareSummary: { try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: $0, route: route)) },
      summary: { provider.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
  }

  // MARK: Background compaction (F35 CP4)

  private struct BackgroundCompaction {
    let id = UUID()
    /// Runs on this Mac's model, so it holds the local engine another chat's send or a model switch needs.
    let isLocal: Bool
    /// True when a summary was kept with the chat.
    let task: Task<Bool, Never>
  }

  /// One per chat, by session ID.
  @Published private var compactions: [UUID: BackgroundCompaction] = [:]
  /// The selected chat is compacting in the background.
  var isCompacting: Bool { selectedSessionID.map { compactions[$0] != nil } ?? false }
  nonisolated static let compactionWait: Duration = .seconds(30)
  private struct CompactionSkipped: Error {}

  /// After a reply: a chat that fills 90% or more of what it may, the reply included, is summarized
  /// now, so the next send needn't wait.
  func compactInBackground(route: Route) {
    let reply = requestMessages.last.map { ContextEstimate.tokens($0.content) } ?? 0
    guard contextUsage?.needsSummary(adding: reply) == true, let sessionID = selectedSessionID, compactions[sessionID] == nil,
          tourReply == nil, let session = selectedSession, messageTextMayGo(to: route) else { return }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    let history = requestMessages + [ChatMessage(role: .user, content: ".")]
    // The result is kept only while the chat still starts with what was summarized.
    let prefix = session.messages
    let existing = session.summary
    let run = BackgroundCompaction(isLocal: localModel != nil, task: Task { [weak self] in
      guard let self else { return false }
      let started = ContinuousClock.now
      log.record("Background compaction started")
      var kept = false
      do {
        let steps = try compactionSteps(route: route, localModel: localModel, sessionID: sessionID, requestID: UUID())
        if steps.unloadsEngine { await engine.unload() }
        let result = try await compactor.compact(history, existing: existing, force: true, prepare: steps.prepare,
                                                 prepareSummary: steps.prepareSummary) { messages, existing in
          let request = try await steps.prepareSummary([ChatCompactor.summaryRequest(messages, existing: existing)])
          return try await Self.summaryText(steps.summary(request))
        }
        try Task.checkCancellation()
        if let summary = result.newSummary,
           let current = sessions.first(where: { $0.id == sessionID }), current.messages.starts(with: prefix) {
          keep(summary, in: sessionID)
          if selectedSessionID == sessionID { contextUsage = result.prepared.usage }
          kept = true
        }
        log.record("Background compaction \(kept ? "finished" : "discarded") in \(started.duration(to: .now)), \(result.prepared.inputTokenCount) tokens")
      } catch is CancellationError {
        log.record("Background compaction cancelled after \(started.duration(to: .now))")
      } catch {
        log.record("Background compaction failed after \(started.duration(to: .now))")
      }
      return kept
    })
    compactions[sessionID] = run
    cancelIdleUnload()
    Task { [weak self] in
      _ = await run.task.value
      guard let self, compactions[sessionID]?.id == run.id else { return }
      compactions[sessionID] = nil
      scheduleIdleUnload()
    }
  }

  /// Requests whose early wait (`waitBeforeEngine`) found the run failed or timed out.
  private var skipsSummary: Set<UUID> = []

  /// Waits for the chat's background run before a send's first engine call, which would
  /// otherwise queue silently behind it on the engine actor.
  private func waitBeforeEngine(_ sessionID: UUID?, requestID: UUID) async {
    defer { if trace?.requestID == requestID { trace?.mark(.waited) } }
    // Another chat's run gives way: that chat compacts on its own next send instead.
    await cancelLocalCompactions(except: sessionID)
    // A cancelled title call lets go of the engine first (F38).
    if let run = titleRun, run.isLocal { await run.task.value }
    guard let sessionID, let waited = await waitForCompaction(of: sessionID, requestID: requestID) else { return }
    if !waited { skipsSummary.insert(requestID) }
  }

  /// Cancels the local runs of chats other than `sessionID`, and waits for them to let go of the engine.
  private func cancelLocalCompactions(except sessionID: UUID? = nil) async {
    let runs = compactions.filter { $0.key != sessionID && $0.value.isLocal }.values
    for run in runs { run.task.cancel() }
    for run in runs { _ = await run.task.value }
  }

  /// Installing, switching, deleting and measuring models need the engine: a title or summary running in the
  /// background is cancelled, and waited for, first.
  private func stopLocalBackgroundRuns() async {
    if let run = titleRun, run.isLocal {
      run.task.cancel()
      await run.task.value
    }
    await cancelLocalCompactions()
  }

  /// Waits up to 30 s for the chat's background compaction, cancelling it on timeout or Stop.
  /// True when its summary was kept, false when it failed or timed out, nil when none ran.
  private func waitForCompaction(of sessionID: UUID, requestID: UUID) async -> Bool? {
    guard let run = compactions[sessionID] else { return nil }
    receiveActivity(.phase(.summarizing), requestID: requestID)
    let timeout = Task { [sleep, log] in
      guard (try? await sleep(Self.compactionWait)) != nil else { return }
      log.record("Background compaction timed out")
      run.task.cancel()
    }
    defer { timeout.cancel() }
    return await withTaskCancellationHandler { await run.task.value } onCancel: { run.task.cancel() }
  }

  /// A summary's text, stopped past 8 KB: that is over its limit anyway.
  private static func summaryText(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
    var text = ""
    for try await fragment in stream {
      try Task.checkCancellation()
      text += fragment
      if text.utf8.count > 8_192 { break }
    }
    return text
  }

  /// A summary on the runtime tool turns use, with no tools, so the model isn't loaded twice.
  private func toolRuntimeSummary(_ prepared: PreparedConversation, model: LocalModel) -> AsyncThrowingStream<String, Error> {
    let messages = prepared.messages.map { AgentInferenceMessage(role: $0.role.rawValue, content: $0.content) }
    return AsyncThrowingStream { [fileInference] continuation in
      let task = Task {
        do {
          let reply = try await fileInference.completeTools(messages: messages, tools: [], model: model)
          continuation.yield(reply.content ?? "")
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  /// Saved with the chat, unless it's temporary; a chat whose messages changed meanwhile keeps its old one.
  private func keep(_ summary: ChatSummary, in sessionID: UUID) {
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
          sessions[index].messages.contains(where: { $0.id == summary.throughMessageID }) else { return }
    sessions[index].summary = summary
    persistSessions(changed: sessionID)
  }

  /// The request a send prepared: its omitted-messages notice, and its usage for the context ring.
  private func show(_ prepared: PreparedConversation) {
    trace?.mark(.prepared)
    // The send's own F27 notice stays unless the request has one of its own.
    contextNotice = prepared.notice ?? (SensitiveTools.isNotice(contextNotice) ? contextNotice : nil)
    contextUsage = prepared.usage
  }

  // MARK: Chat titles (F38)

  private struct TitleRun {
    let id = UUID()
    /// Runs on this Mac's model, so a send waits for it to let go of the engine once cancelled.
    let isLocal: Bool
    /// On the local server, whose one prompt cache the title takes from the chat.
    let onServer: Bool
    let sessionID: UUID
    let task: Task<Void, Never>
  }

  /// At most one: only a chat's first reply is titled, and a new send cancels it.
  private var titleRun: TitleRun?
  /// A temporary chat's first exchange, titled only if it's opened in the window as an ordinary chat.
  private var untitledTemporaryChat: (id: UUID, route: Route)?
  static let titleOutputTokens = 24

  /// The request for a title: the question the first reply answered and its start, nothing else.
  static func titleRequest(question: String, reply: String) -> String {
    """
    Write a title of 2 to 6 words for a chat that starts with the message below. \
    Reply with the title only: no quotes and no punctuation at the end.

    Message:
    \(question.prefix(1_000))

    Start of the reply:
    \(reply.prefix(300))
    """
  }

  /// A title's text, read until it's past 200 characters: a usable title is far shorter, and the
  /// routes that can't cap their output (the local server's, the cloud's) stop there.
  private static func titleText<Fragments: AsyncSequence>(_ fragments: Fragments) async throws -> String
  where Fragments.Element == String {
    var text = ""
    for try await fragment in fragments {
      try Task.checkCancellation()
      text += fragment
      if text.count > 200 { break }
    }
    return text
  }

  /// After a chat's first reply: its own model, on `route`, writes a short title that replaces
  /// the first-question one. Any failure keeps that one.
  private func titleInBackground(sessionID: UUID, route: Route) {
    // A queued message sends next, and would only cancel it.
    guard writesTitles, tourReply == nil, messageQueue.isEmpty,
          let session = sessions.first(where: { $0.id == sessionID }) else { return }
    // The chat's first finished reply: an earlier one that failed or was stopped, with or without
    // text, doesn't count. Replies restored after a relaunch carry no activity, so they count.
    let finished = session.messages.filter {
      $0.role == .assistant && !$0.content.isEmpty && ![.cancelled, .failed].contains($0.activity?.phase)
    }
    guard let reply = session.messages.last, reply.role == .assistant, finished.map(\.id) == [reply.id],
          let first = session.messages.first(where: { $0.role == .user }),
          let question = session.messages.last(where: { $0.role == .user }) else { return }
    // Never saved, so never titled; unless it's opened in the window as an ordinary chat.
    if isUnsaved(session) {
      untitledTemporaryChat = (sessionID, route)
      return
    }
    guard session.title == ChatSession.title(for: first.content), messageTextMayGo(to: route) else { return }
    if untitledTemporaryChat?.id == sessionID { untitledTemporaryChat = nil }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    // A local summary running now would share the local server, and each would unload it under the other.
    if localModel != nil, compactions.values.contains(where: \.isLocal) { return }
    let prompt = ChatMessage(role: .user, content: Self.titleRequest(question: question.content, reply: reply.content))
    titleRun?.task.cancel()
    let onServer = localModel != nil
      && (try? compactionSteps(route: route, localModel: localModel, sessionID: sessionID, requestID: UUID()).unloadsEngine) == true
    let run = TitleRun(isLocal: localModel != nil, onServer: onServer, sessionID: sessionID, task: Task { [weak self] in
      guard let self else { return }
      do {
        let steps = try compactionSteps(route: route, localModel: localModel, sessionID: sessionID, requestID: UUID(),
                                        outputTokens: Self.titleOutputTokens, temperature: 0)
        try Task.checkCancellation()
        let text: String
        if onServer, let localModel {
          // The model runs on the local server the chat's turns use. A streamed step, stopped by a
          // send or once read, keeps that server loaded rather than restarting it.
          await engine.unload()
          let events = fileInference.streamTools(messages: [AgentInferenceMessage(role: "user", content: prompt.content)],
                                                 tools: [], model: localModel, requiredTool: nil)
          text = try await Self.titleText(events.compactMap { event -> String? in
            if case .text(let fragment) = event { fragment } else { nil }
          })
        } else {
          let request = try await steps.prepareSummary([prompt])
          text = try await Self.titleText(steps.summary(request))
        }
        try Task.checkCancellation()
        guard let title = ChatSession.generatedTitle(from: text),
              let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].applyGeneratedTitle(title) else {
          log.record("Chat title not used")
          return
        }
        persistSessions(changed: sessionID)
        log.record("Chat title written")
      } catch is CancellationError {
        log.record("Chat title cancelled")
      } catch {
        log.record("Chat title failed")
      }
    })
    titleRun = run
    cancelIdleUnload()
    Task { [weak self] in
      await run.task.value
      guard let self, titleRun?.id == run.id else { return }
      titleRun = nil
      scheduleIdleUnload()
      // The title took the server's prompt cache: the chat's next turn is read into it again now,
      // as typing would. Only typed commands shape that prefix; "." stands in for a draft with none.
      if run.onServer {
        lastWarmUp = nil
        if selectedSessionID == sessionID { warmNativeTurn(draft: ".", mode: .local, hasScreenshot: false) }
      }
    }
  }

  // MARK: Message queue

  /// Adds a message to the end of the queue. It sends at once if nothing
  /// holds the chat and the queue isn't held. Returns false for blank text or
  /// at the cap.
  @discardableResult
  func queueMessage(_ text: String, dismissed: Set<SlashCommand> = []) -> Bool {
    guard messageQueue.enqueue(text, dismissed: dismissed) != nil else { return false }
    drainQueue()
    return true
  }

  func cancelQueuedMessage(id: UUID) {
    messageQueue.cancel(id: id)
  }

  /// Stops the running reply, if any, and sends this message at once, ahead
  /// of the others, which then drain after it.
  func sendQueuedMessageNow(id: UUID) {
    guard let message = messageQueue.take(id: id) else { return }
    stopStreaming()
    messageQueue.resume()
    guard !isBusy else {
      // Something else still holds the chat, such as File Mode closing its
      // workspace after Stop or a performance check: it goes first once
      // that ends, which drains the queue.
      messageQueue.returnToHead(message)
      return
    }
    send(message)
  }

  /// Sends the next queued message if nothing holds the chat. Safe to call any time.
  func drainQueue() {
    applyPendingModelSelection()
    guard !isBusy, queuedMessageSender != nil, let message = messageQueue.popNext() else { return }
    send(message)
  }

  /// Drains on a fresh turn, once whatever just ended has let go of the chat.
  private func drainQueueSoon() {
    guard !messageQueue.isEmpty else { return }
    Task { @MainActor [weak self] in self?.drainQueue() }
  }

  private func send(_ message: QueuedMessage) {
    guard let sender = queuedMessageSender else {
      messageQueue.returnToHead(message)
      return
    }
    queuedInFlight = (message, false)
    sender(message) { [weak self] in
      guard let self, self.queuedInFlight?.message.id == message.id else { return }
      self.queuedInFlight?.accepted = true
    }
    // Nothing started, as when no model is ready or a check failed at once:
    // it goes back in front, and the queue waits.
    if !isChatActive, queuedInFlight?.message.id == message.id {
      queuedInFlight = nil
      messageQueue.returnToHead(message)
      messageQueue.hold()
    }
  }

  /// A reply failed or was stopped. A queued message that never reached the
  /// chat goes back in front; nothing else sends until Send now.
  private func holdQueue() {
    if let inFlight = queuedInFlight, !inFlight.accepted { messageQueue.returnToHead(inFlight.message) }
    queuedInFlight = nil
    messageQueue.hold()
  }

  private func clearQueue() {
    messageQueue.clear()
    queuedInFlight = nil
  }
}

// MARK: Scripted tour replies

extension LocalChatViewModel {
  /// Appends the person's message and a reply that plays `script`: its
  /// activity steps, then words streamed in, then the map card. The open chat
  /// is temporary, so none of it is saved.
  func tourAppend(_ message: ChatMessage, script: TourScript,
                  confirm: (@MainActor (MessagesSendApproval) async -> Bool)? = nil,
                  onFinish: @escaping @MainActor () -> Void) {
    guard let sessionID = selectedSessionID, sessions.contains(where: { $0.id == sessionID }) else { onFinish(); return }
    func update(_ change: (inout ChatMessage) -> Void, id: UUID) {
      guard let s = sessions.firstIndex(where: { $0.id == sessionID }),
            let m = sessions[s].messages.firstIndex(where: { $0.id == id }) else { return }
      change(&sessions[s].messages[m])
    }
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { onFinish(); return }
    sessions[index].messages.append(message)
    var reply = ChatMessage(role: .assistant, content: "")
    var activity = AssistantActivity(id: reply.id)
    reply.activity = activity
    reply.origin = ReplyOrigin(mode: .local, providerID: "tour", modelName: "example reply")
    sessions[index].messages.append(reply)
    let replyID = reply.id
    state = .searching
    tourReply?.cancel()
    tourReply = Task { @MainActor [weak self] in
      guard let self else { return }
      var approved = true
      for phase in script.phases {
        guard !Task.isCancelled else { return }
        activity.apply(.phase(phase))
        if phase == .readingSources { activity.apply(.sourcesDiscovered(script.sources)) }
        update({ $0.activity = activity }, id: replyID)
        // The reply waits on the approval card, as a real send does.
        if phase == .awaitingApproval, let approval = script.approval, let confirm {
          approved = await confirm(approval)
          continue
        }
        try? await Task.sleep(for: .milliseconds(script.phaseDuration))
      }
      // A cancel wakes the last phase's sleep; the reply must not take the chat back.
      guard !Task.isCancelled else { return }
      activity.apply(.phase(.generating))
      update({
        $0.activity = activity
        if let card = script.weatherCard { $0.weatherCards = [card] }
      }, id: replyID)
      state = .streaming
      var text = ""
      let replyText = approved ? script.reply : script.declined ?? script.reply
      for word in replyText.split(separator: " ", omittingEmptySubsequences: false) {
        guard !Task.isCancelled else { return }
        text += (text.isEmpty ? "" : " ") + word
        update({ $0.content = text }, id: replyID)
        try? await Task.sleep(for: .milliseconds(45))
      }
      guard !Task.isCancelled else { return }
      activity.apply(.phase(.completed))
      update({
        $0.activity = activity
        $0.searchSources = script.sources.isEmpty ? nil : script.sources
        $0.mapPlaces = script.places
      }, id: replyID)
      if let revision = script.revision {
        selectionRevisions[replyID] = SelectionRevision(id: replyID, contextID: TourScene.context.id,
                                                        text: revision, automatic: false)
      }
      state = .idle
      tourReply = nil
      onFinish()
    }
  }

  /// Stops a tour reply partway, freeing the chat; its finish never runs.
  func cancelTourReply() {
    guard let tourReply else { return }
    tourReply.cancel()
    self.tourReply = nil
    state = .idle
  }
}

/// A flagged request's selection proposals, applied to its reply when it finishes.
private struct NativeProposals {
  let requestID: UUID
  let messageID: UUID
  let sessionID: UUID
  let contextID: UUID
  let editRequested: Bool
  var edit: String?
  /// The reply ends with a translation it was given, so text after it starts a new paragraph.
  var endsWithTranslation = false
}

/// A reply that ended without an error of its own but isn't an answer.
enum ReplyEndingError: LocalizedError, Equatable {
  case empty, interrupted

  var errorDescription: String? {
    switch self {
    case .empty: "The model finished without writing a reply. Try again."
    case .interrupted: "The reply was interrupted before it finished. Try again."
    }
  }

  /// What a request reports for `error`: nothing for one the user stopped. A cancellation nobody
  /// asked for, such as the local server going to other work, is a failure like any other.
  static func reported(_ error: any Error) -> (any Error)? {
    guard error is CancellationError else { return error }
    return Task.isCancelled ? nil : ReplyEndingError.interrupted
  }
}

enum NativeToolsError: LocalizedError, Equatable {
  /// The user kept a chat's message text from a company its text wasn't allowed for.
  case messageTextStays

  var errorDescription: String? {
    "This chat includes text from your messages, so it wasn't sent. Continue it with Local, or start a new chat."
  }
}

/// Whether a flagged reply has started: its first text or tool call (F30).
private final class NativeReplyStart: Sendable {
  private let started = Mutex(false)
  var isStarted: Bool { started.withLock { $0 } }
  @Sendable func mark() { started.withLock { $0 = true } }
}

/// Saves the chat's message-text mark as soon as a tool returns message text. On a provider-search
/// request the user hasn't allowed, it then holds the text back and restarts the turn (F30, spec §2):
/// the provider's search runs on its servers, where no card can ask for each query.
private struct SavingMessagesGate: MessagesAccessGate {
  let gate: CoordinatorMessagesGate
  let restartsProviderSearch: Bool
  let onMark: @Sendable () async -> Void

  func mayRead(chatGUID: String, name: String, participants: [String]) async -> Bool {
    await gate.mayRead(chatGUID: chatGUID, name: name, participants: participants)
  }
  func maySearch(query: String) async -> Bool { await gate.maySearch(query: query) }
  func isAllowed(chatGUID: String) async -> Bool { await gate.isAllowed(chatGUID: chatGUID) }
  func didReturnMessageText() async throws {
    await gate.didReturnMessageText()
    await onMark()
    if restartsProviderSearch { throw ProviderSearchRestart() }
  }
  func didReturnContactDetails() async {
    await gate.didReturnContactDetails()
    await onMark()
  }
}

/// The small-model path's own loaded model for the on-device search's helper calls (D107, D108,
/// D120): the embedded text engine the answer uses; nothing new is loaded.
private struct LocalModelSearchAssistant: SearchModelAssistant {
  let engine: any LocalModelEngine

  func complete(_ prompt: String, maximumTokens: Int) async throws -> String {
    let message = ChatMessage(role: .user, content: prompt)
    let prepared = try await engine.prepare(LocalModelRequest(messages: [message], maximumTokenCount: maximumTokens))
    let stream = engine.stream(LocalModelRequest(messages: prepared.messages, maximumTokenCount: maximumTokens,
                                                 temperature: 0))
    return try await ScreenSearchContext.collect(stream, maximumBytes: 4_096)
  }
}
