import AppKit
import Combine
import Foundation
import Synchronization

@MainActor
final class ChatViewModel: ObservableObject {
  static let shared = ChatViewModel(engine: LocalModelLibrary(), modelAdvisor: .shared,
                                    webSearch: OnDeviceSearchProvider.live(), braveSearch: BraveSearchClient(),
                                    searchSettings: .shared,
                                    locationProvider: LocationService.shared, nativeToolsEnabled: NativeTools.isEnabled)

  /// What the window draws of `work`. Model installs report through `modelOperation`.
  enum State: Equatable {
    case idle
    case preparing
    case refiningSearch
    case searching
    case streaming
    case failed(String)
  }

  typealias Sleep = @Sendable (Duration) async throws -> Void

  @Published private(set) var sessions: [ChatSession]
  /// Asks before a link in a reply opens, in a chat that holds text from Messages.
  let replyLinks = ReplyLinks()
  @Published private(set) var selectedSessionID: UUID? {
    didSet {
      guard selectedSessionID != oldValue else { return }
      // An edit is for the chat it was typed in, while it's still open (F9).
      setEditAside()
      replyLinks.close()
    }
  }
  /// The chat whose last accepted request used Messages, typed or recognized. It lets a
  /// follow-up like "send her a message saying …" carry Messages over. In memory only: each question
  /// sets or clears it as it joins its chat, and so does leaving the chat.
  @Published private(set) var messagesFollowUpSessionID: UUID?
  var previousTurnUsedMessages: Bool {
    messagesFollowUpSessionID != nil && messagesFollowUpSessionID == selectedSessionID
  }
  @Published private(set) var installedModel: LocalModel? {
    // Auto's last decision named the model before it, or that there was none.
    didSet { if installedModel?.id != oldValue?.id { autoRouteDecision = nil } }
  }
  /// The model downloading, or the last one downloaded this launch.
  @Published private(set) var downloadedModelName: String?
  /// A local model picked while a reply ran, loaded once the chat is free (B21).
  @Published private(set) var pendingModelID: String?
  @Published private(set) var installedModels: [LocalModel] = []
  @Published private(set) var contextNotice: String?
  /// The selected chat's share of its route's budget, after its last preparation (F35).
  @Published private(set) var contextUsage: ContextUsage?
  private let compactor = ChatCompactor()
  static let longContextNotice = "Answered in the cloud: the latest messages are too long for this Mac."
  /// What the chat is doing: nothing, a request, a model load, the tour's script, or showing a failure.
  @Published private(set) var work = ChatWork.idle {
    didSet { lastRequestActivityAt = .now }
  }
  /// Changes to it never end or start a request: that takes a new `work`.
  private(set) var activeRequest: ActiveRequest? {
    get { work.request }
    set { if let newValue { work = .request(newValue) } }
  }
  var state: State { work.state }
  /// What the failure's card says, while `state` is failed.
  var failure: ReplyFailure? { work.failure }
  var activity: AssistantActivity? { activeRequest?.activity }
  /// The route and model of the last request this launch, for bug reports (F12).
  private(set) var lastRouteName: String?
  /// Events only: never a prompt, a reply or a failure's text.
  private let log: EnigmaLog
  @Published private(set) var autoRouteDecision: AutoRouter.Decision?
  @Published private(set) var screenRouteDecision: ScreenRoutingPolicy.Decision?
  private var stayedHere = StayedHere()
  /// When a request last started, streamed, or ended, failed or not. In
  /// memory only: a failure doesn't move its chat in Recents, but it still
  /// counts as use for the 5-minute return.
  private(set) var lastRequestActivityAt: Date?
  @Published private(set) var modelWork: ModelWork?
  var modelOperation: ModelOperation? { modelWork?.operation }
  /// The last install, delete or model switch failure, apart from the chat's
  /// own. Cleared when the next model operation starts.
  @Published private var lastModelFailure: ModelFailure?
  var modelFailure: String? { lastModelFailure?.text }
  var needsNewModelList: Bool { lastModelFailure?.isUnreadableList == true }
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
  private var replacementTask: Task<Void, Never>?
  private var selectionSettingsObservation: AnyCancellable?
  private var privateContentObservation: AnyCancellable?
  @Published private var specialChat: SpecialChat?
  /// The open chat, while it's kept in memory and never saved.
  private var temporarySessionID: UUID? { specialChat?.temporaryID }
  private var selectionSessionID: UUID? { specialChat?.selectionID }
  var isTemporaryChat: Bool { selectedSessionID != nil && selectedSessionID == temporarySessionID }
  /// The open chat is the one the selection was captured for.
  var isSelectionChat: Bool { selectedSessionID != nil && selectedSessionID == selectionSessionID }
  /// The chat just opened in the window from the panel, which says once
  /// whether it's now saved or stays private.
  struct OpenedSelectionChat: Equatable {
    let id: UUID
    let isPrivate: Bool
  }
  var openedSelectionChat: OpenedSelectionChat? {
    guard case .selection(let id, .window(let isPrivate, isNews: true)) = specialChat else { return nil }
    return OpenedSelectionChat(id: id, isPrivate: isPrivate)
  }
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

  /// A resend under way (F3): the chat as saved before it, and the messages it replaces.
  private struct PendingResend {
    let saved: ChatSession
    let replacedIDs: Set<UUID>
    /// The replaced reply was whole, so this asks for another one, in other words.
    let isFinished: Bool
    /// Whether the replaced turn searched. Nil when that doesn't say whether to search now: for an
    /// edit, which decides as typed text does, and a question no reply finished.
    let searched: Bool?
    /// An edit's message and text (F9), handed back if the edit's reply never starts.
    let edit: MessageEdit?
    let removed: @MainActor (Set<UUID>) -> Void
  }
  private var pendingResend: PendingResend?
  /// The sent message open in its editor (F9), one at a time. An edit whose reply never started is
  /// handed back here too.
  @Published private(set) var messageEdit: MessageEdit?
  /// Takes what was typed in an editor that closes without Send or Cancel. The window keeps it for Restore draft.
  var keepsEditText: ((String) -> Void)?
  /// A sent message is open in its editor, so there are typed words that nothing has sent.
  var isEditingMessage: Bool { messageEdit != nil }

  /// Opens the editor of message `id` with its `text`, changes the text there, or closes it with nil.
  func edit(_ id: UUID, text: String?) {
    if messageEdit?.messageID == id {
      if let text { messageEdit?.text = text } else { messageEdit = nil }
    } else if let text {
      setEditAside()
      messageEdit = MessageEdit(messageID: id, text: text, original: text)
    }
  }

  /// Closes an editor whose message can't be edited any more, keeping what was typed.
  func setEditAside() {
    guard let edit = messageEdit else { return }
    messageEdit = nil
    if edit.hasNewText { keepsEditText?(edit.text) }
  }

  /// The selected chat's summary, as requests send it.
  var appliedSummary: ChatSummary? { selectedSession?.summary }

  /// The chat so far, as a request on `route` carries it. Text read from a screenshot for a model on
  /// this Mac doesn't go along to a cloud model.
  private func requestMessages(for route: Route) -> [ChatMessage] {
    route.mode == .cloud ? requestMessagesForAnywhere : requestMessages
  }

  private var requestMessagesForAnywhere: [ChatMessage] {
    requestMessages.map { message in
      var copy = message
      if copy.screenText?.staysOnThisMac == true { copy.screenText = nil }
      return copy
    }
  }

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
  /// receive, with the selection an earlier message carried. Screenshot text that stays on this Mac
  /// must not make the chat look too long for it: the cloud model it went to wouldn't get that text.
  var autoRoutingContextMessages: [ChatMessage] { requestMessagesForAnywhere.map(ConversationContextPrompt.expand) }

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
      return revision.isWaiting && attachedContexts.contains { $0.id == revision.contextID }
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
    activeRequest?.edit = nil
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
    cancelTourReply()
    stopStreaming()
    forgetChatState()
    leaveEmptyChat(for: nil)
    discardTemporaryChat()
    files.restoreSelection(nil)
    contextNotice = nil
    let session = ChatSession(title: "Temporary chat")
    specialChat = isSelectionChat ? .selection(session.id, .panel) : .ghost(session.id)
    sessions.append(session)
    selectedSessionID = session.id
    files.conversationID = session.id
    attachedContexts = context.map { [$0] } ?? []
  }

  /// Leaving the selection's chat: the selection and its drafts go, and so
  /// does the chat itself while it's still temporary. A chat that moved to
  /// the window goes too while it's still empty, as when its first question
  /// was stopped or failed before reaching it, so abandoned sends don't fill
  /// Recents with empty chats. An empty one was never written, so the saved
  /// file needs no change.
  private func discardTemporaryChat() {
    replacementTask?.cancel(); replacementTask = nil
    selectionRevisions = [:]
    if let temporarySessionID {
      removeSessions([temporarySessionID])
      files.discardChanges(inTemporaryChat: temporarySessionID)
    }
    if let selectionSessionID, selectionSessionID != temporarySessionID,
       sessions.first(where: { $0.id == selectionSessionID })?.messages.isEmpty == true {
      removeSessions([selectionSessionID])
    }
    specialChat = nil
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
    guard case .selection(let id, _) = specialChat, id == temporarySessionID,
          let index = sessions.firstIndex(where: { $0.id == id }) else { return }
    let isPrivate = selectionEditingSettings.keepsChatsPrivate
    specialChat = .selection(id, .window(isPrivate: isPrivate, isNews: true))
    guard !isPrivate else { return }
    files.keepChanges(ofTemporaryChat: id)
    // Titled like any new chat: from its first question once that's in it. A
    // question still being prepared isn't, and may never be, if it fails.
    let question = sessions[index].messages.first { $0.role == .user }?.content
    sessions[index].title = question.map(ChatSession.title(for:)) ?? ChatSession.untitled
    // It goes to the top of Recents, selected.
    sessions[index].lastActivityAt = .now
    sortAndPersistSessions(changed: id)
    // Its first reply finished while it was temporary, so it's titled now (F38).
    if let pending = untitledTemporaryChat, pending.id == id, activeRequest == nil {
      titleInBackground(sessionID: id, route: pending.route)
    }
  }

  // Presentation is immediate; persistence still waits for successful preparation.
  var pendingUserMessage: ChatMessage? { activeRequest?.pendingUserMessage }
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

  /// Messages typed while a reply ran, for the open chat. Memory only: a
  /// message is saved once it's sent, by the usual path.
  @Published private(set) var messageQueue = MessageQueue()
  /// Sends a queued message on the route selected now, calling the closure
  /// once its request is accepted. AppShellView owns routing and commands.
  var queuedMessageSender: (@MainActor (QueuedMessage, _ onAccepted: @escaping @MainActor () -> Void) -> Void)?

  var selectedSession: ChatSession? {
    guard let selectedSessionID else { return nil }
    return sessions.first(where: { $0.id == selectedSessionID })
  }

  /// Whether the composer and chat controls must wait. A model download does not count.
  var isBusy: Bool { isChatActive || modelOperation?.blocksChat == true }

  /// A request, or other chat work, is running.
  var isChatActive: Bool { work.isBusy || isApplyingSelection || files.isWorking || files.isPicking }

  /// A reply is under way. False while a model loads, `/compact` runs, a file is picked, or files change
  /// without one, as in an Undo.
  var isWritingReply: Bool { activeRequest != nil && !isCompactRequest }

  /// A model is being downloaded or installed. False while one is checked or deleted.
  var isInstallingModel: Bool {
    switch modelOperation {
    case .downloading, .waitingToInstall, .installing: true
    case .deleting, .benchmarking, nil: false
    }
  }

  /// A model install, delete or performance check is running, until it acknowledges cancellation.
  var isManagingModels: Bool { modelWork != nil }

  /// Installing, selecting, deleting, importing and measuring models wait for
  /// any model operation and for the current request.
  var canChangeModels: Bool { !isBusy && !isManagingModels }

  let files: FileModeCoordinator
  /// Saves answers as files (F39). Tests put their own here before anything is shown.
  lazy var saves = SaveService(folder: .shared, files: files)
  let appleMessages: MessagesCoordinator
  /// The open permission card for tools a capable model calls on its own (F32).
  let toolPermissions: ToolPermissionCoordinator
  /// Fires when something starts to wait for the person: a request ended, or a card asks. For the menu bar's dot.
  var waitingMoments: AnyPublisher<Void, Never> {
    let ended = $work.map { $0.request != nil }.removeDuplicates().dropFirst().filter { !$0 }.map { _ in }
    let asks = [appleMessages.$pendingSend.map { $0 != nil }.eraseToAnyPublisher(),
                appleMessages.$pendingChoice.map { $0 != nil }.eraseToAnyPublisher(),
                toolPermissions.$pending.map { $0 != nil }.eraseToAnyPublisher(),
                files.$question.map { $0 != nil }.eraseToAnyPublisher(),
                saves.$approval.map { $0 != nil }.eraseToAnyPublisher()]
    return Publishers.MergeMany(asks).filter { $0 }.map { _ in }.merge(with: ended).eraseToAnyPublisher()
  }
  /// F32's switch for this chat: flagged routes take `submitNative` only while it's on.
  let nativeToolsEnabled: Bool
  /// F38's model-written titles. Off in the test host unless a test asks, so other tests' stub engines see only their own requests.
  private let writesTitles: Bool
  private var warmUp = WarmUp()
  var isWarmingUp: Bool { warmUp.isRunning }
  /// Whether a cloud provider may search, and be told the user's area.
  private let providerSearchAccess: ProviderSearchAccess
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
  /// Whether this Mac has no network now, for errors that don't say so themselves.
  var isOffline: @MainActor () -> Bool = { ScreenConnectivity.shared.isOffline }
  /// `find_places` and `get_weather` on capable turns (F29 CP6); replaceable in tests.
  /// Offline in the test host, so a default-built chat never reaches Apple Maps or Open-Meteo (D139).
  var placeSearch: any PlaceSearching = TestHost.isActive ? MapKitPlaceSearch.offline : MapKitPlaceSearch()
  var weatherLookup: any WeatherLooking = TestHost.isActive ? OpenMeteoWeather(client: OfflineSearchHTTPClient())
    : OpenMeteoWeather()
  var weatherGeocoder: any Geocoding = TestHost.isActive ? OpenMeteoGeocoder(client: OfflineSearchHTTPClient())
    : OpenMeteoGeocoder()
  /// Reads the links the person pastes (F42); replaceable in tests.
  var linkedPages = LinkedPageReader.live()
  /// On-device search, the default for everyone (D128).
  private let webSearch: any WebSearchProvider
  /// Brave, used only while a Brave key is saved (D128, D129). Nil in tests unless one injects it,
  /// so a test can't reach Brave's network.
  private let braveSearch: (any WebSearchProvider)?
  private let cloudProviders: CloudProviderRegistry
  private let sessionStore: ChatSessionStore
  let sessionWriter: ChatSessionWriter
  private let sleep: Sleep
  /// Asks before a model is downloaded over a connection that may cost money. Takes its name and bytes.
  typealias AllowsDownload = @MainActor @Sendable (String, Int64) async -> Bool
  private let allowsDownload: AllowsDownload
  private let installEngine: LocalFileToolsInstallation.Install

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
    visionEngine: (any LocalVisionServing)? = nil,
    modelAdvisor: LocalModelAdvisor? = nil,
    cloudProviders: CloudProviderRegistry = .live,
    webSearch: any WebSearchProvider = OnDeviceSearchProvider.live(),
    braveSearch: (any WebSearchProvider)? = nil,
    searchSettings: WebSearchSettings? = nil,
    locationProvider: (any LocationProviding)? = nil,
    sessionStore: ChatSessionStore = ChatSessionStore(),
    sessionWriter: ChatSessionWriter? = nil,
    sleep: @escaping Sleep = { duration in try await Task.sleep(for: duration) },
    nativeToolsEnabled: Bool = NativeTools.isEnabled,
    nativeWebSearchProviders: Set<CloudProviderID> = CloudProviderID.nativeWebSearchProviders,
    writesTitles: Bool = !TestHost.isActive,
    allowsDownload: @escaping AllowsDownload = { name, bytes in
      TestHost.isActive ? true : await MeteredDownloadPrompt.allows(name, bytes: bytes)
    },
    installEngine: @escaping LocalFileToolsInstallation.Install = { try await LocalFileToolsInstallation.shared.run(progress: $0) },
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
    self.installEngine = installEngine
    makeMessagesToolbox = messagesToolbox ?? { confirm in MessagesTools(confirmSend: confirm) }
    self.messagesAccess = messagesAccess ?? { try MessagesDatabase().checkAccess() }
    self.localToolRuntime = localToolRuntime ?? { LocalFileRuntime.executable(for: $0) != nil }
    // One server answers everything. A library that runs its own models, as scripted ones do, is that server.
    let visionEngine = visionEngine ?? (engine as? any LocalVisionServing) ?? LlamaServerVisionEngine()
    self.fileInference = fileInference ?? (visionEngine as? any LocalToolInference) ?? LlamaServerVisionEngine()
    self.fileCodex = fileCodex
    self.fileCloudAvailability = fileCloudAvailability ?? {
      if await ScreenConnectivity.shared.isOffline { return .unavailable(reason: "This Mac is offline.") }
      guard CodexRuntimeConfiguration.executableURL() != nil else { return .unavailable(reason: "Sign in to ChatGPT in Settings → Models to use Codex.") }
      return await fileCodex.fileEditingAvailability(preferredModelID: CloudPreferencesStore().chosenModel(for: .chatGPT))
    }
    self.visionEngine = visionEngine
    self.modelAdvisor = modelAdvisor
    self.webSearch = webSearch
    self.braveSearch = braveSearch
    self.searchSettings = searchSettings
    self.locationProvider = locationProvider
    providerSearchAccess = ProviderSearchAccess(enabledProviders: nativeWebSearchProviders,
                                                toolPermissions: self.toolPermissions, locationProvider: locationProvider)
    self.cloudProviders = cloudProviders
    self.sessionStore = sessionStore
    self.sessionWriter = sessionWriter ?? ChatSessionWriter { try sessionStore.save($0) }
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
    replyLinks.asksFirst = { [weak self] in self.map { chat in chat.selectedSessionID.map { chat.toolPermissions.store.hasMessageText(session: $0) } == true } ?? false }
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
      for id in Array(self.selectionRevisions.keys) { self.selectionRevisions[id]?.showCard() }
    }
    // Saved as soon as a tool returns some, before any reply can quote it, so gate 3 still asks after a relaunch.
    privateContentObservation = self.toolPermissions.store.$privateContent.dropFirst().sink { [weak self] in
      self?.savePrivateContent($0)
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
        self?.lastModelFailure = ModelFailure(text: error.localizedDescription, isUnreadableList: true)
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

  /// Whether importing this file must download the engine first: nothing on this Mac could run it.
  func importNeedsEngine(_ sourceURL: URL) -> Bool {
    !localToolRuntime(LocalModel(id: "import", displayName: "", fileURL: sourceURL))
  }

  /// Importing copies and commits in one step, so it holds chat like a commit. `installsEngine`
  /// downloads the engine first, while chat goes on; without it, nothing is imported.
  func installModel(from sourceURL: URL, installsEngine: Bool = false) {
    guard canChangeModels else { return }
    clearModelFailure()
    let engineBytes = LocalVisionRuntime.bundled.archive.expectedByteCount
    if installsEngine { downloadedModelName = LocalFileToolsInstallation.name }
    let operation = installsEngine ? ModelOperation.downloading(ModelDownloadProgress(receivedByteCount: 0, expectedByteCount: engineBytes))
      : .installing
    let didAccessSecurityScope = sourceURL.startAccessingSecurityScopedResource()
    let modelName = sourceURL.deletingPathExtension().lastPathComponent
    let model = LocalModel(id: Self.importID(for: modelName, vision: false, installed: installedModels), displayName: modelName, fileURL: sourceURL)

    modelWork = ModelWork(operation: operation, task: Task { [weak self, engine] in
      defer {
        if didAccessSecurityScope { sourceURL.stopAccessingSecurityScopedResource() }
      }
      do {
        try LocalVisionModelValidation.validateGGUF(sourceURL)
        try await Task.detached { try LocalVisionModelValidation.validateChatTemplate(sourceURL) }.value
        try await engine.checkLibrary()
        if installsEngine {
          guard await self?.allowsDownload(LocalFileToolsInstallation.name, engineBytes) == true else { throw CancellationError() }
          try await self?.installEngine { [weak self] in await self?.updateDownloadProgress($0) }
          try await self?.holdChatForModelCommit()
        }
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        try await engine.install(model)
        guard let self else { return }
        await self.refreshInstalledModel()
        try Task.checkCancellation()
        await self.benchmarkInstalledModel(prediction: nil)
        self.finishInstallation()
      } catch is CancellationError {
        self?.finishInstallation()
      } catch {
        self?.failInstallation(error)
      }
    })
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
    let start = ModelDownloadProgress(receivedByteCount: 0, expectedByteCount: descriptor.downloadByteCount)
    modelWork = ModelWork(operation: .downloading(start), task: Task { [weak self, engine] in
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
    })
  }

  func cancelInstallation() {
    // Keep submission blocked until the downloader/benchmark acknowledges cancellation.
    modelWork?.task.cancel()
  }

  func runModelBenchmark() {
    guard canChangeModels, let installedModel else { return }
    clearModelFailure()
    modelWork = ModelWork(operation: .benchmarking, task: Task { [weak self] in
      guard let self else { return }
      await stopLocalBackgroundRuns()
      await modelAdvisor?.detectHardware()
      let prediction = modelAdvisor?.recommendations(installedModels: installedModels)
        .assessments.first { $0.id == installedModel.id }
      await benchmarkInstalledModel(prediction: prediction)
      finishInstallation()
    })
  }

  private func benchmarkInstalledModel(prediction: LocalModelAssessment?) async {
    guard let modelAdvisor, let model = installedModel else { return }
    modelWork?.operation = .benchmarking
    benchmarkNotice = nil
    do {
      try Task.checkCancellation()
      if modelAdvisor.hardware == nil { await modelAdvisor.detectHardware() }
      if let metrics = try await visionEngine.benchmark(model: model) {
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
    clearModelFailure()
    // Keep submission blocked until the engine and the displayed selection agree.
    work = .loadingModel(keeping: keepsFailure ? failure : nil)
    let settle = { (chat: ChatViewModel) in
      guard case .loadingModel(let kept) = chat.work else { return }
      chat.work = kept.map(ChatWork.failed) ?? .idle
    }
    Task { [weak self, engine] in
      do {
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        try await engine.selectModel(id: id)
        guard let self else { return }
        await self.refreshInstalledModel()
        settle(self)
      } catch {
        if let self { settle(self) }
        self?.showModelFailure(error)
      }
      self?.chatBecameFree()
    }
  }

  /// Every end of busy work calls this: a model picked meanwhile loads, then the queued messages go, on a
  /// fresh turn, once whatever just ended has let go of the chat.
  private func chatBecameFree() {
    applyPendingModelSelection()
    guard !messageQueue.isEmpty else { return }
    Task { @MainActor [weak self] in self?.drainQueue() }
  }

  private func applyPendingModelSelection() {
    guard let pendingModelID, canChangeModels else { return }
    selectModel(id: pendingModelID, keepsFailure: true)
  }

  func deleteModel(id: String) {
    guard canChangeModels, installedModels.contains(where: { $0.id == id }) else { return }
    benchmarkNotice = nil
    clearModelFailure()
    modelWork = ModelWork(operation: .deleting, task: Task { [weak self, engine] in
      do {
        await self?.stopLocalBackgroundRuns()
        await self?.visionEngine.unload()
        try await engine.deleteModel(id: id)
        guard let self else { return }
        await self.refreshInstalledModel()
        self.finishInstallation()
      } catch {
        self?.failInstallation(error)
      }
    })
  }

  /// File Mode has its own explicit route. Auto stays local; a write request never causes upload.
  func submitFiles(_ prompt: String, mode: ChatMode, cloudProvider: CloudProviderID,
                   cloudModelID: String, onAccepted: @escaping @MainActor () -> Void = {}) {
    guard !isBusy, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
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
      : local ? model?.fileAccess ?? .readOnly : .readWrite
    let fileTools: AgentFileTools
    do { fileTools = try files.begin(access: level, isLocal: local, prompt: prompt,
      isTemporary: temporarySessionID != nil && temporarySessionID == selectedSessionID, cloudAvailability: fileCloudAvailability) }
    catch { files.error = error.localizedDescription; return }
    var userMessage = contextualMessage(prompt)
    userMessage.turnKind = .files
    userMessage.attachments = files.selection?.attachments.map { MessageAttachment(name: $0.name, isDirectory: $0.isDirectory) }
    if level == .readWrite, let folders = files.selection?.attachments.filter(\.isDirectory), !folders.isEmpty {
      userMessage.saveFolders = folders
    }
    let history = requestMessages(for: route) + [userMessage]
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : cloudModelID, userMessage: userMessage)
    let sessionID = ensureSelectedSession()
    let responseID = UUID()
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
    let output = newFileOutput(for: responseID, in: sessionID)
    activeRequest?.task = Task { [weak self, fileInference, fileCodex, files] in
      let fileTools = fileTools.reporting(to: { [weak self] in await self?.receiveActivity($0, requestID: active.id) }, output: output)
      var failure: Error?
      do {
        try Task.checkCancellation()
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        if local, let model {
          // The engine may be busy with this chat's background run (F35).
          await self?.waitBeforeEngine(sessionID, requestID: active.id)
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
          try await Self.readReply(NewestModelProvider.streamFiles(fileCodex, request, fileTools: fileTools),
            onActivity: { self?.receiveActivity($0, requestID: active.id) },
            onText: { self?.appendFileText($0, messageID: responseID, sessionID: sessionID, requestID: active.id) })
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      // Finish closes the authority before enabling the composer, including Stop and late events.
      let changedFiles = await files.finish(workspace: fileTools.workspace)
      await self?.showNewFiles(of: output, on: responseID)
      // An edit without a word is still an answer: the files, or the card asking about one, show it.
      await self?.finishGeneration(id: active.id, error: failure,
                                   needsReply: !changedFiles && files.protectedWrite == nil)
    }
    onAccepted()
  }

  /// `/messages` gives the model the Messages tools for this request only. Auto stays on this
  /// Mac; only an explicitly selected cloud model receives what the tools return.
  func submitMessages(_ prompt: String, mode: ChatMode, cloudProvider: CloudProviderID,
                      cloudModelID: String, onAccepted: @escaping @MainActor () -> Void = {}) {
    guard !isBusy, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
        appleMessages.report(LocalFileToolsInstallation.neededText)
        return
      }
    } else {
      guard !cloudModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        appleMessages.report("Choose a cloud model in Settings to use Messages in the cloud.")
        return
      }
      provider = toolProvider(for: cloudProvider)
      guard provider != nil else {
        appleMessages.report("\(cloudProvider.displayName) can't use Messages tools. Choose another provider or a local model.")
        return
      }
    }
    let route = Route(mode: local ? .local : .cloud, providerID: local ? "llama.cpp" : cloudProvider.rawValue,
      modelID: local ? model!.id : cloudModelID, usesNetwork: !local)
    // No card may name the wrong company, so a route whose company Enigma doesn't know gets no Messages.
    guard let destination = ToolDestination(route: route) else {
      appleMessages.report("\(cloudProvider.displayName) can't use Messages tools. Choose another provider or a local model.")
      return
    }
    guard messageTextMayGo(to: route) else {
      appleMessages.report(NativeToolsError.messageTextStays.localizedDescription)
      return
    }
    var userMessage = contextualMessage(prompt)
    userMessage.turnKind = .messages
    let history = requestMessages(for: route) + [ConversationContextPrompt.expand(userMessage)]
    let sendingOff = local && model?.allowsSensitiveTools != true
    let responseID = UUID()
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : cloudModelID, userMessage: userMessage)
    let sessionID = ensureSelectedSession()
    var toolbox = makeMessagesToolbox { [weak appleMessages, weak self] approval in
      guard await appleMessages?.confirm(approval) == true else { return false }
      return await self?.startSend(approval, requestID: active.id, messageID: responseID) ?? false
    }
    if var messages = toolbox as? MessagesTools {
      messages.gate = messagesGate(destination: destination, sessionID: sessionID)
      messages.allowsSending = !sendingOff
      messages.stepBudget = ToolStepBudget()
      messages.chooseRecipient = { [weak appleMessages] in await appleMessages?.choose($0) }
      messages.onReceipt = { [weak self] id, receipt in await self?.noteReceipt(receipt, id: id, messageID: responseID) }
      toolbox = messages
    }
    // Says why before the model can't send (F27); the shell offers Switch to Cloud beside it.
    contextNotice = sendingOff ? model.map { SensitiveTools.offNotice($0.displayName) } : nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    // A typed /messages is about their messages, so later searches ask first even if it reads none (gate 3).
    toolPermissions.store.markMessageText(session: sessionID, destination: destination)
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    activeRequest?.task = Task { [weak self, fileInference] in
      var failure: Error?
      do {
        try Task.checkCancellation()
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        if local, let model {
          // The engine may be busy with this chat's background run (F35).
          await self?.waitBeforeEngine(sessionID, requestID: active.id)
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
          try await Self.readReply(provider.stream(request, toolbox: toolbox),
            onActivity: { self?.receiveActivity($0, requestID: active.id) },
            onText: { self?.appendFileText($0, messageID: responseID, sessionID: sessionID, requestID: active.id) })
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      await self?.finishMessagesTurn(id: active.id, error: failure)
    }
    onAccepted()
  }

  /// Ends a request whose tools could send a message or need macOS's permission.
  private func finishMessagesTurn(id: UUID, error: (any Error)?) async {
    // One that ends while a send approval is open never sends. One that was stopped declined it
    // then, and a card open now belongs to the next.
    if activeRequest?.id == id { appleMessages.decline() }
    // A permission macOS withheld mid-request gets the card with its settings button, which
    // says everything the status line would; the reply still reads Request failed.
    let settingsError = (error as? MessagesError).flatMap { $0.privacyPane == nil ? nil : $0 }
    if let settingsError, activeRequest?.id == id { appleMessages.report(settingsError) }
    await finishGeneration(id: id, error: error, showsProblem: settingsError == nil)
  }

  /// Hands over a cloud reply as it comes. Static, so waiting for it doesn't keep the chat alive.
  private static func readReply(_ stream: AsyncThrowingStream<ChatEvent, Error>,
                                onActivity: (AssistantActivityEvent) -> Void, onText: (String) throws -> Void) async throws {
    for try await event in stream {
      try Task.checkCancellation()
      switch event {
      case .activity(let update): onActivity(update)
      case .token(let text): try onText(text)
      case .completed: break
      }
    }
  }

  // MARK: Native tool calling (F32)

  /// The provider that runs `id`'s tool turns, or nil when it can't call tools.
  private func toolProvider(for id: CloudProviderID) -> (any ToolCallingChatProvider)? {
    (id == .chatGPT ? NewestModelProvider.wrapping(fileCodex, for: .chatGPT)
      : cloudProviders.provider(for: id)) as? any ToolCallingChatProvider
  }

  /// The commands and attachments a flagged turn's tools follow, with this Mac's settings.
  func nativeToolPlan(for typed: ComposerCommands) -> NativeToolPlan {
    NativeToolPlan.make(.init(typed: typed, hasSelection: attachedContexts.contains { $0.kind == .selectedText },
      hasFiles: false, hasScreenshot: false, searchesAutomatically: searchSettings?.automaticallySearch ?? false))
  }

  /// Warms the local model while the user types (F32): starts its server and reads the next
  /// turn's system prompt, tools if it has any, and earlier messages into the prompt cache, so the
  /// reply after a pause doesn't wait for them. Only where a local turn would run: Local, and Auto,
  /// which starts local. The draft is read for its typed commands only, which shape that prompt; its
  /// text is never sent, as it may never be. Returns whether a warm-up started.
  @discardableResult
  func warmNativeTurn(draft: String, mode: ChatMode, hasScreenshot: Bool) -> Bool {
    guard nativeToolsEnabled else { return false }
    guard !warmUp.isRunning else {
      warmUp.lookAgain(at: .init(text: draft, mode: mode, hasScreenshot: hasScreenshot))
      return false
    }
    guard mode != .cloud, !hasScreenshot, !isBusy, files.selection == nil,
          !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !Self.endsInPartialCommand(draft),
          let model = installedModel else { return false }
    let typed = ComposerCommands(draft)
    guard !typed.screen, !typed.compact else { return false }
    let commands = Set(SlashCommand.tokens(in: draft).map(\.command))
    guard warmUp.mayStart(modelID: model.id, commands: commands) else { return false }
    guard model.catalogDescriptor?.supportsNativeTools == true else {
      // A plain turn, with a stand-in for the draft, which is never read.
      var message = ThinkCommand.message(draft)
      message.content = "."
      let messages = ChatCompactor.applying(appliedSummary, to: requestMessages + [message])
      startWarmUp(model: model, commands: commands) { [visionEngine] in await visionEngine.warm(messages: messages, model: model) }
      return true
    }
    // Built as the turn builds it; its tools never run.
    let toolbox = nativeToolbox(plan: nativeToolPlan(for: typed), destination: .thisMac, sessionID: UUID(),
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

  private func startWarmUp(model: LocalModel, commands: Set<SlashCommand>, _ warm: @escaping @MainActor () async -> LocalWarmUpResult) {
    warmUp.start(modelID: model.id, commands: commands)
    Task { [weak self] in
      let result = await warm()
      guard let self else { return }
      // The user may have typed a command meanwhile, which needs another prefix.
      if let later = warmUp.end(modelID: model.id, with: result) {
        warmNativeTurn(draft: later.text, mode: later.mode, hasScreenshot: later.hasScreenshot)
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
  func submitNative(_ prompt: String, route: Route, plan: NativeToolPlan, notice: String? = nil,
                    onAccepted: @escaping @MainActor () -> Void = {}) {
    let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
    if local { warmUp.forgetFailure() }
    var provider: (any ToolCallingChatProvider)?
    guard let destination = ToolDestination(route: route) else {
      refuse(CloudProviderError.invalidResponse)
      return
    }
    if local {
      guard let model, model.id == route.modelID else {
        refuse(LocalInferenceError.noModelInstalled)
        return
      }
    } else {
      guard let providerID = CloudProviderID(rawValue: route.providerID) else {
        refuse(CloudProviderError.invalidResponse)
        return
      }
      provider = toolProvider(for: providerID)
      guard provider != nil else {
        refuse(ReplyFailure(message: "\(providerID.displayName) can't use tools. Choose another provider or a local model.",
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
    let history = requestMessages(for: route) + [requestMessage]
    if plan.inputs?.typed.search == true { userMessage.asksToSearch = true }
    // Greedy, as the tool choice was evaluated, except for another answer to the same question.
    let asksAgain = pendingResend.map { resend in
      resend.isFinished && (resend.edit.map { edit in resend.saved.messages.first { $0.id == edit.messageID }?.content == edit.text } ?? true)
    } ?? false
    let temperature = asksAgain ? 0.7 : 0
    let active = beginGeneration(route: route, modelDisplayName: local ? model!.displayName : route.modelID, userMessage: userMessage,
                                 notice: notice)
    let sessionID = ensureSelectedSession()
    let responseID = UUID()
    let remade = local ? plan : plan.remade(providerSearchAccess.providerSearchAllowed(route: route) ? .provider(approved: false) : .enigma)
    // A regenerated reply never searches when the reply it replaces chose not to (F3).
    let plan = (pendingResend?.searched == false ? remade.remade(.declined) : remade).openingLinks(in: prompt, on: route)
    if let selection {
      activeRequest?.proposals = NativeProposals(messageID: responseID, sessionID: sessionID, contextID: selection.id,
                                                editRequested: plan.editRequested)
    }
    let evidenceTokens = local ? ToolStepBudget.localEvidenceTokens : WebSearchLimits.evidenceTokens
    // Shared by every run of this turn, so a run that starts again can't send the same text twice.
    let sendLedger = MessagesSendLedger()
    // Each run measures it again before its first step.
    let stepBudget = ToolStepBudget()
    let toolbox = nativeToolbox(plan: plan, destination: destination, sessionID: sessionID, responseID: responseID,
                                requestID: active.id, evidenceTokens: evidenceTokens, stepBudget: stepBudget,
                                sendLedger: sendLedger, question: prompt)
    // A summary is asked for without tools, so theirs isn't room it lacks.
    let noTools = nativeToolbox(plan: .empty, destination: destination, sessionID: sessionID, responseID: responseID,
                                requestID: active.id, evidenceTokens: evidenceTokens)
    let toolNames = toolbox.definitions.map(\.name).joined(separator: ",")
    NativeTools.logger.info("Native turn: \(route.mode.rawValue, privacy: .public) \(route.providerID, privacy: .public); tools \(toolNames, privacy: .public); required \(toolbox.offeredRequiredTool ?? "none", privacy: .public); provider search \(plan.searchBackend == .provider, privacy: .public)")
    // A typed /messages on a model that can't send says why (F27); other turns offer Messages quietly.
    contextNotice = plan.messagesRequested && local && model?.allowsSensitiveTools != true
      ? model.map { SensitiveTools.offNotice($0.displayName) } : nil
    // Shown at once; it lands in the chat, and the draft clears, only once the request is under
    // way, as on plain turns. A failure before that keeps the draft.
    activeRequest?.pendingUserMessage = userMessage
    activeRequest?.task = Task { [weak self, fileInference] in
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
          let prepared = try await chat.compactedRequest(history, sessionID: sessionID, requestID: active.id,
            prepare: { try LocalToolAgent.prepare($0, model: model, toolbox: toolbox) },
            prepareSummary: { try LocalToolAgent.prepare($0, model: model, toolbox: noTools) },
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
          var plan = plan
          // In a chat holding message text, contact details or text from local files, or on a typed
          // /messages turn, the provider's search runs only once the user allows it for this provider;
          // declined, the turn doesn't search (owner, 2026-10-29 and 2026-12-21). Allowed, a Messages read no longer restarts the request.
          if plan.searchBackend == .provider {
            if let holding = plan.messagesRequested ? .messageText : chat.lookUpHolding(sessionID) {
              let allowed = try await chat.providerSearchAccess.allowsProviderSearch(
                route: route, destination: destination, sessionID: sessionID, holding: holding)
              plan = plan.remade(allowed ? .provider(approved: true) : .declined)
              if !allowed { NativeTools.logger.info("Provider search declined: \(route.providerID, privacy: .public)") }
            } else if chat.providerSearchAccess.providerSearchGranted(route: route, destination: destination, sessionID: sessionID) {
              // A grant already given lets a read partway through go to the provider, with no card.
              plan = plan.remade(.provider(approved: true))
            }
          }
          // F30, spec §2a: a nearby question asks, per provider, before the area goes to its search.
          let locationAnswer = plan.searchBackend == .provider
            ? try await chat.providerSearchAccess.providerSearchLocation(for: prompt, route: route, destination: destination,
                                                                         sessionID: sessionID)
            : nil
          let location = locationAnswer?.location
          // Declined on the card, this turn or earlier in this chat: no tool gets the location (D87, D89).
          let locationDeclined = locationAnswer?.declined
            ?? chat.providerSearchAccess.isLocationDeclined(route: route, sessionID: sessionID)
          // Runs again only as `NativeToolPlan.rerun` says (F30).
          while true {
            var toolbox = chat.nativeToolbox(plan: plan, destination: destination, sessionID: sessionID, responseID: responseID,
                                             requestID: active.id, evidenceTokens: evidenceTokens, stepBudget: stepBudget,
                                             location: plan.searchBackend == .provider ? location : nil,
                                             locationDeclined: locationDeclined, sendLedger: sendLedger, question: prompt)
            let providerSearch = plan.searchBackend == .provider
              ? ProviderSearch(blockedDomains: chat.searchSettings?.blockedDomainsMostRecentFirst ?? [], location: location)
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
            chat.recordReplySearch(provider: providerSearch != nil, messageID: responseID, sessionID: sessionID,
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
                  chat.addNativeSources(sources, messageID: responseID, sessionID: sessionID, requestID: active.id,
                                        limit: NativeWebSearch.maximumSources)
                case .activity(let update):
                  // ChatGPT and Claude Code name the sources they used only after the whole answer.
                  if providerSearch != nil, case .sourcesDiscovered(let sources) = update, !sources.isEmpty,
                     chat.activeRequest?.id == active.id { chat.activeRequest?.trace.mark(.searched) }
                  chat.receiveActivity(update, requestID: active.id)
                case .token(let text):
                  started.mark()
                  chat.appendFileText(text, messageID: responseID, sessionID: sessionID, requestID: active.id)
                case .completed: break
                }
              }
              break
            } catch {
              try Task.checkCancellation()
              // Remembered either way, so later turns skip it; only a reply not yet started falls back.
              if providerSearch != nil, case CloudProviderError.webSearchUnavailable = error {
                chat.providerSearchAccess.markUnavailable(providerID, modelID: route.modelID)
              }
              guard let rerun = plan.rerun(after: error, hasStarted: started.isStarted) else { throw error }
              chat.restartNativeReply(messageID: responseID, sessionID: sessionID, requestID: active.id)
              switch rerun {
              case .withEnigmaSearch:
                NativeTools.logger.info("Provider search unavailable: \(providerID.rawValue, privacy: .public); falling back")
                plan = plan.remade(.enigma)
              case .afterAsking:
                NativeTools.logger.info("Provider search restart: \(providerID.rawValue, privacy: .public)")
                // The chat now holds message text: the provider searches again only if allowed.
                let allowed = try await chat.providerSearchAccess.allowsProviderSearch(
                  route: route, destination: destination, sessionID: sessionID, holding: .messageText)
                plan = plan.remade(allowed ? .provider(approved: true) : .declined)
              }
            }
          }
        }
        try Task.checkCancellation()
      } catch { failure = ReplyEndingError.reported(error) }
      await self?.finishMessagesTurn(id: active.id, error: failure)
    }
  }

  /// The question and an empty reply land in the chat, once per request.
  private func acceptNative(_ userMessage: ChatMessage, responseID: UUID, sessionID: UUID, requestID: UUID,
                            onAccepted: @MainActor () -> Void) {
    guard activeRequest?.id == requestID,
          sessions.first(where: { $0.id == sessionID })?.messages.contains(where: { $0.id == responseID }) == false else { return }
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: ""), to: sessionID)
    onAccepted()
  }

  /// The plan's parts, in a fixed order so a chat's tool prefix stays the same turn after turn.
  private func nativeToolbox(plan: NativeToolPlan, destination: ToolDestination, sessionID: UUID, responseID: UUID,
                             requestID: UUID, evidenceTokens: Int, stepBudget: ToolStepBudget? = nil,
                             location: ProviderSearchLocation? = nil, locationDeclined: Bool = false,
                             sendLedger: MessagesSendLedger? = nil, question: String = "") -> AssistantToolbox {
    var parts: [any AgentToolbox] = []
    if plan.parts.contains(.search(.provider)) {
      parts.append(ProviderSearchPart(blockedDomains: searchSettings?.blockedDomainsMostRecentFirst ?? [],
                                      location: location,
                                      offersPlacesAndWeather: plan.offersPlacesAndWeather && !locationDeclined))
    }
    let onLimited: SearchLimitsSink = { [weak self] in await self?.noteLimits($0, requestID: requestID) }
    if plan.parts.contains(.search(.enigma)) {
      parts.append(WebSearchTool(
        search: { [weak self] query, recency, maximumTokens in
          guard let self else { throw CancellationError() }
          // `WebSearchTool` fits whatever comes back to the size it asked for (F35).
          return try await self.search(query, writtenQuery: query, maximumTokens: maximumTokens, requestID: requestID,
                                       toolRecency: .some(recency), skipsLocation: locationDeclined)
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
        }, onLimited: onLimited))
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
      let onSent: SentSearchSink = { [weak self] in await self?.noteSent($0, requestID: requestID) }
      if plan.offeredParts.contains(.places) {
        parts.append(PlaceSearchTool(places: placeSearch, location: location, units: { .current },
                                     mayQuery: { await mayLookUp(.placesAfterMessages(place: $0)) }, onSources: onSources,
                                     onPlaces: { @MainActor [weak self] places in
                                       self?.addReplyPlaces(places, messageID: responseID, requestID: requestID)
                                     }, onSent: onSent, onLimited: onLimited))
      }
      if plan.offeredParts.contains(.weather) {
        var weather = WeatherTool(weather: weatherLookup, geocoder: weatherGeocoder, location: location, units: { .current },
                                 mayQuery: { await mayLookUp(.weatherAfterMessages(place: $0)) }, onSources: onSources,
                                 onCard: { @MainActor [weak self] card in
                                   self?.addWeatherCards([card], messageID: responseID, requestID: requestID)
                                 }, onSent: onSent, onLimited: onLimited)
        weather.question = question
        parts.append(weather)
      }
    }
    if plan.parts.contains(.messages),
       var messages = makeMessagesToolbox({ [weak appleMessages, weak self] approval in
         guard await appleMessages?.confirm(approval) == true else { return false }
         return await self?.startSend(approval, requestID: requestID, messageID: responseID) ?? false
       }) as? MessagesTools {
      // Message text is always gated; a toolbox that can't take the gate isn't offered.
      messages.gate = messagesGate(destination: destination, sessionID: sessionID,
                                   restartsProviderSearch: plan.searchBackend == .provider && !plan.providerSearchApproved)
      if let sendLedger { messages.ledger = sendLedger }
      messages.chooseRecipient = { [weak appleMessages] in await appleMessages?.choose($0) }
      messages.onReceipt = { [weak self] id, receipt in await self?.noteReceipt(receipt, id: id, messageID: responseID) }
      messages.stepBudget = stepBudget
      // Every local route runs on the installed model (F27).
      messages.mayBeAboutMessages = plan.messagesRequested || MessagesIntentPolicy.mayBeRequested(question)
      messages.allowsSending = destination != .thisMac || installedModel?.allowsSensitiveTools == true
      parts.append(messages)
    }
    if plan.offeredParts.contains(.saving) {
      parts.append(SaveTools { [weak self] name, content, folder in
        await self?.saveForModel(name: name, content: content, folder: folder, reply: responseID, in: sessionID) ?? SaveTools.stopped
      })
    }
    if plan.offeredParts.contains(.pages) {
      parts.append(ReadPageTool(
        pages: linkedPages, ownWords: { @MainActor [weak self] in self?.ownWords(in: sessionID) ?? [] },
        cap: ReadPageTool.cap(for: activeRequest?.route), stepBudget: stepBudget,
        onActivity: { [weak self] in await self?.receiveActivity($0, requestID: requestID) },
        onSource: { [weak self] in await self?.addNativeSources([$0], messageID: responseID, sessionID: sessionID, requestID: requestID) }))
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

  /// What the person wrote in a chat, the question being answered last. Only a link in it opens (F42):
  /// not one in a reply, a tool's result, a file, a picture or attached text.
  private func ownWords(in sessionID: UUID) -> [String] {
    let replaced = pendingResend?.replacedIDs ?? []
    var own = (sessions.first { $0.id == sessionID }?.messages ?? []).filter { $0.role == .user && !replaced.contains($0.id) }
    if let pending = pendingUserMessage, !own.contains(where: { $0.id == pending.id }) { own.append(pending) }
    return own.map(\.content)
  }

  /// The pages linked in a question, for a model that can't open one itself (F42).
  private func readLinks(in prompt: String, hasMore: Bool, requestID: UUID) async throws -> LinkedEvidence {
    try await linkedPages.evidence(for: prompt, hasMore: hasMore) { [weak self] in await self?.receiveActivity($0, requestID: requestID) }
  }

  /// Shows what a grounded question's reply rests on: its sources, and what its links couldn't give.
  private func showSources(of grounded: GroundedConversation, links: LinkedEvidence, requestID: UUID) {
    receiveActivity(.sourcesSelected(grounded.sources), requestID: requestID)
    for line in links.lines + grounded.cutPages.map({ ReadPageTool.partLine(for: $0.url) })
      + grounded.leftOutPages.map({ ReadPageTool.leftOutLine(for: $0.url) }) {
      receiveActivity(.pageNote(line), requestID: requestID)
    }
  }

  /// Asks before message text is read in this chat, for a plain message and a typed `/messages` alike.
  private func messagesGate(destination: ToolDestination, sessionID: UUID, restartsProviderSearch: Bool = false) -> RestartingMessagesGate {
    RestartingMessagesGate(gate: CoordinatorMessagesGate(coordinator: toolPermissions, destination: destination, session: sessionID),
                           restartsProviderSearch: restartsProviderSearch)
  }

  /// The person agreed to a send: its receipt says so before the text goes. False once its request has
  /// ended, as when Stop came just after the click, and then nothing is sent.
  private func startSend(_ approval: MessagesSendApproval, requestID: UUID, messageID: UUID) -> Bool {
    guard activeRequest?.id == requestID else { return false }
    noteReceipt(MessagesReceipt(approval, .sending), id: approval.id, messageID: messageID)
    return true
  }

  /// A reply whose iMessage may have gone out can't give its place back to the one it replaces, even with
  /// no text yet. Its question becomes a Messages turn: no pencil or Regenerate on it, since neither can
  /// undo a send, and edits before it say its iMessages stay sent. Session-only, like every turn kind.
  private func keepSentTurn(ofReply messageID: UUID) {
    guard let session = sessions.first(where: { $0.messages.contains { $0.id == messageID } }),
          let index = session.messages.firstIndex(where: { $0.id == messageID }),
          session.messages[index].messageReceipts?.contains(where: \.outcome.mayBeSent) == true else { return }
    if pendingResend != nil, messageID == activeRequest?.replyID {
      commitResend()
      // At once, so a crash from here on still shows the turn.
      persistSessions(changed: session.id)
    }
    guard let question = session.messages[..<index].last(where: { $0.role == .user }), question.turnKind != .messages else { return }
    updateMessage(question.id, in: session.id) { $0.turnKind = .messages }
  }

  /// Changes a message in a single update of `sessions`, and returns its chat's ID, or nil if the message is
  /// gone. Every call updates the window, so callers first check that there is something to change.
  /// `change` mustn't touch `sessions`.
  @discardableResult
  private func updateMessage(_ id: UUID, in sessionID: UUID? = nil, _ change: (inout ChatMessage) -> Void) -> UUID? {
    for index in sessions.indices where sessionID == nil || sessions[index].id == sessionID {
      guard let place = sessions[index].messages.firstIndex(where: { $0.id == id }) else { continue }
      change(&sessions[index].messages[place])
      return sessions[index].id
    }
    return nil
  }

  /// Merges a search's sources onto the reply and saves them; a provider's are capped at `limit` (F30).
  private func addNativeSources(_ sources: [WebSearchSource], messageID: UUID, sessionID: UUID, requestID: UUID,
                                limit: Int? = nil) {
    guard activeRequest?.id == requestID else { return }
    var all: [WebSearchSource] = []
    guard updateMessage(messageID, in: sessionID, {
      all = $0.searchSources ?? []
      for source in sources where !all.contains(where: { $0.url == source.url }) { all.append(source) }
      if let limit { all = Array(all.prefix(limit)) }
      $0.searchSources = all
    }) != nil else { return }
    receiveActivity(.sourcesSelected(all), requestID: requestID)
    persistSessions(immediately: false, changed: sessionID)
  }

  /// What a chat holds that a search could repeat, the most private first.
  private func lookUpHolding(_ sessionID: UUID) -> ToolPermissionRequest.Holding? {
    if toolPermissions.store.hasMessageText(session: sessionID) { return .messageText }
    if toolPermissions.store.hasContactDetails(session: sessionID) { return .contactDetails }
    return sessions.first { $0.id == sessionID }?.mayHoldLocalFileText == true ? .files : nil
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
    activeRequest?.weatherCards[messageID] = nil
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
    if updateMessage(messageID, { $0.weatherCards = merged($0.weatherCards) }) != nil { return }
    activeRequest?.weatherCards[messageID] = merged(activeRequest?.weatherCards[messageID])
  }

  /// Puts what became of a send on its reply. Not only while its request runs: Stop can come after
  /// Messages has the message, and what happened to it still counts.
  private func noteReceipt(_ receipt: MessagesReceipt?, id: UUID, messageID: UUID) {
    var isNews = true
    let sessionID = updateMessage(messageID) {
      var all = $0.messageReceipts ?? []
      isNews = receipt.map { !all.contains($0) } ?? true
      if let place = all.firstIndex(where: { $0.id == id }) {
        if let receipt { all[place] = receipt } else { all.remove(at: place) }
      } else if let receipt, receipt.outcome != .duplicate || !all.contains(where: { $0.outcome == .duplicate }) {
        // A model that keeps repeating itself is told of once.
        all.append(receipt)
      }
      $0.messageReceipts = all.isEmpty ? nil : all
    }
    // One still sending can yet be refused; `stopStreaming` and `finishGeneration` count it if they come first.
    if let outcome = receipt?.outcome, outcome.mayBeSent, outcome != .sending { keepSentTurn(ofReply: messageID) }
    if let receipt, isNews, let sessionID, sessionID == selectedSessionID { SpokenStatus.announce(MessagesReceiptCard.spoken(receipt)) }
  }

  func isTemporary(_ sessionID: UUID) -> Bool { temporarySessionID == sessionID }

  /// The chat without what a regenerate or edit is replacing, whose folders the new reply must not use.
  func withoutReplacedMessages(_ session: ChatSession) -> ChatSession {
    guard let pendingResend, pendingResend.saved.id == session.id else { return session }
    var kept = session
    kept.messages.removeAll { pendingResend.replacedIDs.contains($0.id) }
    return kept
  }

  /// Gives a reply that only saved a file its text (F39). Without any, later requests would leave
  /// the exchange out, and a reopened chat would show nothing.
  private func nameSavedFiles(on messageID: UUID) {
    guard let message = sessions.lazy.flatMap(\.messages).first(where: { $0.id == messageID }) else { return }
    let files = (message.saveCards ?? []).compactMap(\.file)
    guard !files.isEmpty, message.content.allSatisfy(\.isWhitespace) else { return }
    let text = files.map { "Saved \($0.name) in \($0.folderName)." }.joined(separator: " ")
    if let sessionID = updateMessage(message.id, { $0.content = text }) { persistSessions(changed: sessionID) }
  }

  /// Puts Enigma's own words above what the model wrote.
  func putAbove(_ text: String, in messageID: UUID) {
    showHeldText()
    let sessionID = updateMessage(messageID) { $0.content = $0.content.allSatisfy(\.isWhitespace) ? text : text + "\n\n" + $0.content }
    if let sessionID { persistSessions(changed: sessionID) }
  }

  /// Puts a saved-file card on its reply, or in the place of an earlier card (F39). Not only while the
  /// reply's request runs: a button works later, and Stop can come after the file is written.
  func showSaveCard(_ card: SaveCard, on messageID: UUID, replacing earlier: UUID? = nil) {
    // A reply that has saved something can't give its place back to the one it replaces.
    if card.file != nil, activeRequest?.replyID == messageID { commitResend() }
    let sessionID = updateMessage(messageID) {
      var all = $0.saveCards ?? []
      if let place = all.firstIndex(where: { $0.id == earlier }) { all[place] = card } else { all.append(card) }
      $0.saveCards = all
    }
    if let sessionID {
      // Its request has ended, and named only the files it had by then.
      if activeRequest?.replyID != messageID { nameSavedFiles(on: messageID) }
      if sessionID == selectedSessionID { SpokenStatus.announce(([card.title] + card.details).joined(separator: ". ")) }
    } else {
      activeRequest?.saveCards[messageID, default: []].append(card)
    }
  }

  /// Merges places in arrival order without duplicates; places for a request that's no longer running are dropped.
  func addReplyPlaces(_ places: [MapPlace], messageID: UUID, requestID: UUID) {
    guard !places.isEmpty, let request = activeRequest, request.id == requestID else { return }
    var merged = request.replyPlaces[messageID] ?? []
    for place in places where !merged.contains(where: { $0.id == place.id }) { merged.append(place) }
    activeRequest?.replyPlaces[messageID] = merged
  }

  /// Puts the places on their replies once the request ends, so the card's pins match the finished
  /// text. `mapPlaces` is session-only and never saved.
  private func attachReplyPlaces() {
    for (messageID, places) in activeRequest?.replyPlaces ?? [:] {
      guard let reply = sessions.lazy.flatMap(\.messages).first(where: { $0.id == messageID }),
            !reply.content.allSatisfy(\.isWhitespace) else { continue }
      updateMessage(messageID) { $0.mapPlaces = places }
    }
  }

  /// Whether the reply's searches ran on the provider's own search (F30).
  private func recordReplySearch(provider: Bool, messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    updateMessage(messageID, in: sessionID) { $0.origin?.providerSearch = provider }
  }

  /// Clears a reply whose request runs again (F30): its text, sources, proposals and activity
  /// belong to the request that stopped.
  private func restartNativeReply(messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    discardHeldText()
    let isInChat = updateMessage(messageID, in: sessionID) {
      $0.content = ""
      $0.searchSources = nil
      $0.weatherCards = nil
    } != nil
    if isInChat { persistSessions(immediately: false, changed: sessionID) }
    guard var request = activeRequest else { return }
    // The activity that says so starts again below.
    request.mayHaveLeft = true
    request.replyPlaces[messageID] = nil
    request.weatherCards[messageID] = nil
    request.proposals?.edit = nil
    request.proposals?.endsWithTranslation = false
    request.phase = .preparing
    request.activity = AssistantActivity(id: requestID, keeping: request.activity.searches, line: request.activity.line,
                                         limits: request.activity.limits)
    activeRequest = request
    receiveActivity(.phase(.thinking), requestID: requestID)
  }

  private func receiveNativeProposal(_ proposal: SelectionProposal, requestID: UUID) {
    guard activeRequest?.id == requestID, let proposals = activeRequest?.proposals else { return }
    showHeldText()
    if proposal.language == nil {
      activeRequest?.proposals?.edit = proposal.text
    } else if let written = sessions.first(where: { $0.id == proposals.sessionID })?.messages
                .first(where: { $0.id == proposals.messageID })?.content {
      // Shown at once: the model's next step can take as long as the translation did.
      append((written.allSatisfy(\.isWhitespace) ? "" : "\n\n") + proposal.text, to: proposals.messageID, in: proposals.sessionID)
      showHeldText()
      activeRequest?.proposals?.endsWithTranslation = true
    }
  }

  /// Puts a flagged request's proposed edit in its reply when it ends, as today's revision block,
  /// so the card, the saved chat and later edits read it as they read a typed /edit's revision. A
  /// translation is there already (`receiveNativeProposal`). Replacing the selection still takes a
  /// click, or the automatic-replace setting. After a failure a finished edit is kept, but it never
  /// pastes on its own.
  private func applyNativeProposals(failed: Bool) {
    guard let proposals = activeRequest?.proposals,
          let reply = sessions.first(where: { $0.id == proposals.sessionID })?.messages
            .first(where: { $0.id == proposals.messageID }) else { return }
    var content = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
    if let edit = proposals.edit, attachedContexts.contains(where: { $0.id == proposals.contextID }) {
      let acknowledgement = content.isEmpty || content.contains("```") || content.contains("<enigma-") ? "Revision ready." : content
      content = SelectionRevisionResponse(acknowledgement: acknowledgement, text: edit).formatted
      // Only a typed /edit pastes on its own; a proposal the model made unasked waits for a click.
      let automatic = !failed && proposals.editRequested && selectionEditingSettings.automaticallyReplace
      selectionRevisions[proposals.messageID] = SelectionRevision(id: proposals.messageID, contextID: proposals.contextID,
                                                                  text: edit, automatic: automatic)
      if automatic { pasteByItself(proposals.messageID) }
    }
    guard content != reply.content else { return }
    updateMessage(reply.id, in: proposals.sessionID) { $0.content = content }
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
    guard nativeToolsEnabled, let model = installedModel, model.catalogDescriptor?.supportsNativeTools == true else { return nil }
    // Built as the turn builds it; its tools never run.
    let toolbox = nativeToolbox(plan: nativeToolPlan(for: ComposerCommands(prompt)), destination: .thisMac, sessionID: UUID(),
                                responseID: UUID(), requestID: UUID(), evidenceTokens: ToolStepBudget.localEvidenceTokens)
    let message = ThinkCommand.message(prompt)
    let room = LocalToolAgent.budget([message], model: model, toolbox: toolbox).availableInputTokens
    // The turns before the current message, which `turnRanges` leaves out.
    let isAlone = appliedSummary == nil && ChatContextPreparer.turnRanges(autoRoutingContextMessages + [message]).isEmpty
    return isAlone ? room : room - ToolStepBudget.historyReserve(of: room)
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

  /// Saves with each chat that it holds message text or contact details. Never the text or who it may go to.
  private func savePrivateContent(_ content: [UUID: PrivateContent]) {
    for index in sessions.indices {
      let session = sessions[index]
      guard let held = content[session.id] else { continue }
      let addsText = held.messageText != nil && session.holdsMessageText != true
      let addsDetails = held.hasContactDetails && session.holdsContactDetails != true
      guard addsText || addsDetails else { continue }
      if addsText { sessions[index].holdsMessageText = true }
      if addsDetails { sessions[index].holdsContactDetails = true }
      if !isUnsaved(session) { persistSessions(changed: session.id) }
    }
  }

  /// The one way a chat goes: what the permission cards granted in it ends too.
  private func removeSessions(_ ids: [UUID]) {
    sessions.removeAll { ids.contains($0.id) }
    for id in ids { toolPermissions.store.endSession(id) }
  }

  private func appendFileText(_ text: String, messageID: UUID, sessionID: UUID, requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    var text = text
    if activeRequest?.proposals?.endsWithTranslation == true {
      // Its own line breaks may come in pieces, so they're replaced by one blank line.
      text = String(text.drop(while: \.isNewline))
      guard !text.isEmpty else { return }
      activeRequest?.proposals?.endsWithTranslation = false
      text = "\n\n" + text
    }
    append(text, to: messageID, in: sessionID)
  }

  /// `ComposerSender` has already decided about automatic search, for a draft or an edited question,
  /// with `ComposerIntent`: a dismissed search chip must stay off. A question no reply finished decides
  /// here again, unless it was sent without one.
  func shouldSearch(_ prompt: String, explicitlyEnabled: Bool) -> Bool {
    // Source material may refine an authorized query, but cannot authorize network access.
    // A typed /maps searches like /search (spec §6.3).
    if explicitlyEnabled || ComposerCommands(prompt).maps { return true }
    guard let resend = pendingResend, resend.edit == nil, resend.searched == nil,
          let index = resend.saved.messages.firstIndex(where: { resend.replacedIDs.contains($0.id) }) else { return false }
    let previous = resend.saved.messages[..<index].last { $0.role == .user }
    return resend.saved.messages[index].asksToSearch ?? ComposerIntent.resolve(.init(
      draft: prompt, hasSelection: attachedContexts.contains { $0.kind == .selectedText },
      previousTurnUsedMessages: previous?.turnKind == .messages,
      searchesAutomatically: searchSettings?.automaticallySearch ?? false)).search
  }

  func submit(_ prompt: String, searchEnabled: Bool = false, notice: String? = nil,
              onAccepted: @escaping @MainActor () -> Void = {}) {
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ThinkCommand.message(trimmedPrompt).content.isEmpty, !isBusy else { return }
    let searchEnabled = shouldSearch(trimmedPrompt, explicitlyEnabled: searchEnabled)
    // Before the list of installed models has been read, the request itself looks up the selected one.
    let model = installedModel?.screenModel ?? ScreenModel(id: "", provider: "local", isLocal: true, capabilities: .textOnly)
    submitScreen(trimmedPrompt, attachment: nil, decision: .text(model), selectedMode: .local,
                 searchEnabled: searchEnabled, notice: notice, cloudUploadAllowed: { false },
                 onAccepted: onAccepted)
  }

  func submitScreen(
    _ prompt: String,
    attachment: ScreenAttachment?,
    decision: ScreenRoutingPolicy.Decision,
    selectedMode: ChatMode,
    searchEnabled: Bool = false,
    notice: String? = nil,
    cloudUploadAllowed: @escaping @MainActor () -> Bool,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !ThinkCommand.message(prompt).content.isEmpty, !isBusy, let model = decision.model else { return }
    let searchEnabled = shouldSearch(prompt, explicitlyEnabled: searchEnabled)
    guard selectedMode != .local || model.isLocal else {
      refuse(ScreenRequestError.cloudUploadNotAllowed)
      return
    }
    if decision.sendsImage && !model.canUseVision {
      refuse(ScreenRequestError.textOnlyModel)
      return
    }
    if !messageTextMayGo(to: model.route) {
      refuse(NativeToolsError.messageTextStays)
      return
    }
    var userMessage = contextualMessage(prompt)
    userMessage.asksToSearch = searchEnabled
    if attachment != nil { userMessage.turnKind = .screen }
    let preferOCR = attachment.map {
      ScreenRoutingPolicy.hasConfidentTextForLookup(prompt: prompt,
        ocr: ScreenOCRResult(text: $0.ocrText, confidence: $0.ocrConfidence))
    } ?? false
    let requestText = attachment.map { ScreenPromptContext.text(userPrompt: userMessage.content, ocr: $0.ocrText, preferOCR: preferOCR) } ?? userMessage.content
    var current = userMessage
    current.content = requestText
    let history = requestMessages(for: model.route) + [current]
    let pixels = decision.sendsImage ? attachment?.originalImage.cgImage(forProposedRect: nil, context: nil, hints: nil) : nil
    if decision.sendsImage && pixels == nil { refuse(ScreenCaptureError.invalidImage); return }
    // Sending tries a model whose warm-up failed again; its error, if any, now shows.
    if model.isLocal { warmUp.forgetFailure() }
    let localName = model.isLocal && installedModel?.id == model.id ? installedModel?.displayName : nil
    let active = beginGeneration(route: model.route(searchEnabled: searchEnabled), modelDisplayName: localName ?? model.id, userMessage: userMessage,
                                 notice: notice)
    contextNotice = nil
    screenRouteDecision = attachment == nil ? nil : decision
    var pending = userMessage
    pending.imagePreview = attachment?.messagePreview
    activeRequest?.pendingUserMessage = pending
    let sessionID = selectedSessionID
    activeRequest?.task = Task { [weak self, engine] in
      guard let owner = self else { return }
      do {
        let image: PreparedScreenImage?
        if let pixels {
          image = try await Task.detached(priority: .userInitiated) { try ScreenImagePreprocessor.prepare(pixels) }.value
        } else { image = nil }
        try owner.checkOwns(active.id)
        await owner.waitBeforeEngine(sessionID, requestID: active.id)
        var target = model
        if target.isLocal, target.id.isEmpty {
          guard let selected = await engine.installedModel() else { throw LocalInferenceError.noModelInstalled }
          try owner.checkOwns(active.id)
          target = selected.screenModel
          owner.moveRequest(to: target.route(searchEnabled: searchEnabled), modelDisplayName: selected.displayName)
        }
        let turn = ScreenTurn(requestID: active.id, sessionID: sessionID, prompt: prompt, question: userMessage, history: history,
                              attachment: attachment, preferOCR: preferOCR, image: image, searchEnabled: searchEnabled,
                              cloudUploadAllowed: cloudUploadAllowed, onAccepted: onAccepted)
        var search = ScreenTurn.Search.notRun
        while true {
          do {
            try await owner.answer(turn, on: target, search: &search)
            break
          } catch {
            // A genuinely offline cloud attempt can fall back before any reply is accepted.
            guard !target.isLocal, image != nil, selectedMode == .auto,
                  owner.activeRequest?.id == active.id, owner.activeRequest?.replyID == nil,
                  isOfflineFailure(error, isOffline: owner.isOffline()),
                  let fallback = await engine.installedModel(), fallback.supportsVision else { throw error }
            try owner.checkOwns(active.id)
            target = fallback.screenModel
            owner.screenRouteDecision = .vision(target)
            // From here a failure is this Mac's. Only being offline from the start proves the picture stayed.
            if normalizedCloudError(error) as? CloudProviderError != .offline { owner.activeRequest?.mayHaveLeft = true }
            owner.moveRequest(to: target.route, modelDisplayName: fallback.displayName)
          }
        }
        await owner.finishGeneration(id: active.id)
      } catch {
        await owner.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
  }

  /// A screenshot's or a plain local question, the same for every model that tries it.
  private struct ScreenTurn {
    /// How far its search got. A second try goes on from there, so nothing is searched twice.
    enum Search {
      case notRun
      /// The model wrote it from the screenshot.
      case query(String)
      case results([WebSearchResult], query: String?)

      var query: String? {
        switch self {
        case .notRun: nil
        case .query(let query): query
        case .results(_, let query): query
        }
      }
    }

    let responseID = UUID()
    let requestID: UUID
    /// The chat it was asked in; nil for one that isn't made yet.
    let sessionID: UUID?
    let prompt: String
    let question: ChatMessage
    let history: [ChatMessage]
    let attachment: ScreenAttachment?
    let preferOCR: Bool
    let image: PreparedScreenImage?
    let searchEnabled: Bool
    let cloudUploadAllowed: @MainActor () -> Bool
    let onAccepted: @MainActor () -> Void
  }

  /// Throws once Stop or another request took the chat.
  private func checkOwns(_ requestID: UUID) throws {
    try Task.checkCancellation()
    guard activeRequest?.id == requestID else { throw CancellationError() }
  }

  /// One try at a screen turn: the whole reply, from `target`.
  private func answer(_ turn: ScreenTurn, on target: ScreenModel, search: inout ScreenTurn.Search) async throws {
    let route = target.route(searchEnabled: turn.searchEnabled)
    let prepare: ([ChatMessage], PreparedScreenImage?) async throws -> PreparedConversation
    let localModel: LocalModel?
    if target.isLocal {
      let installed = await engine.installedModels()
      try Task.checkCancellation()
      guard let installedModel = installed.first(where: { $0.id == target.id }) else { throw LocalInferenceError.noModelInstalled }
      guard let selected = await engine.installedModel() else { throw LocalInferenceError.noModelInstalled }
      guard selected.id == target.id else {
        throw LocalInferenceError.bridgeFailure("The selected local model changed. Please send your draft again.")
      }
      localModel = installedModel
      if installedModel.supportsVision {
        try LocalVisionModelValidation.validate(installedModel)
      } else {
        guard turn.image == nil else { throw ScreenRequestError.textOnlyModel }
      }
      prepare = { [visionEngine] in try await visionEngine.prepare(messages: $0, image: $1, model: installedModel, maximumTokens: nil) }
    } else {
      localModel = nil
      guard CloudProviderID(rawValue: target.provider) != nil else { throw CloudProviderError.invalidResponse }
      let request = ChatRequest(sessionID: selectedSessionID ?? UUID(), messages: turn.history,
                                route: route, image: turn.image, allowsCloudImages: turn.image != nil && turn.cloudUploadAllowed())
      try ScreenRequestGuard.validateCloud(request)
      prepare = { messages, image in
        try CloudContext.prepare(ChatRequest(sessionID: request.sessionID, messages: messages,
          route: route, image: image, allowsCloudImages: request.allowsCloudImages))
      }
    }
    // Validate the full question and screenshot budget before contacting a search provider.
    // The original history: an offline retry must not compact the compacted copy again.
    let compaction = try await compactedRequest(turn.history, sessionID: turn.sessionID, requestID: turn.requestID,
      prepare: { try await prepare($0, turn.image) },
      prepareSummary: {
        guard let localModel else { return try await prepare($0, nil) }
        return try await visionEngine.prepare(messages: $0, image: nil, model: localModel,
                                              maximumTokens: ChatCompactor.summaryOutputTokens)
      },
      summary: {
        if let localModel {
          return visionEngine.stream(messages: $0.messages, image: nil, model: localModel,
                                     maximumTokens: ChatCompactor.summaryOutputTokens, temperature: 0.2, onCutOff: {})
        }
        return try await screenOutput($0, image: nil, target: target, localModel: localModel, activeID: turn.requestID,
                                      cloudUploadAllowed: turn.cloudUploadAllowed, temperature: 0.2)
      })
    var prepared = compaction.prepared
    var sources: [WebSearchSource]?
    let links = try await readLinks(in: turn.prompt, hasMore: turn.searchEnabled || turn.attachment != nil || turn.question.contexts != nil,
                                    requestID: turn.requestID)
    if turn.searchEnabled || !links.isEmpty {
      try checkOwns(turn.requestID)
      var results = links.results
      if case .results(let found, _) = search {
        results += found
      } else if turn.searchEnabled {
        if let attachment = turn.attachment, search.query == nil {
          moveRequest(to: route, modelDisplayName: localModel?.displayName ?? target.id)
          activeRequest?.phase = .refiningSearch
          receiveActivity(.phase(.refiningSearch), requestID: turn.requestID)
          let queryRequest = [ChatMessage(role: .user, content:
            ScreenSearchContext.queryPrompt(question: ScreenSearchContext.question(turn.prompt), material: .screen(ocr: attachment.ocrText)))]
          let queryContext = try await prepare(queryRequest, turn.image)
          let queryStream = try await screenOutput(queryContext, image: turn.image, target: target, localModel: localModel,
                                                   activeID: turn.requestID, cloudUploadAllowed: turn.cloudUploadAllowed, temperature: 0)
          search = .query(try ScreenSearchContext.query(from:
            await ScreenSearchContext.collect(queryStream, maximumBytes: 1_024)))
        }
        try checkOwns(turn.requestID)
        if turn.image != nil && !target.isLocal && !turn.cloudUploadAllowed() {
          throw ScreenRequestError.cloudUploadNotAllowed
        }
        activeRequest?.phase = .searching
        // Screen queries resolve the user's references with relevant observed facts.
        // Pixels, raw OCR, and conversation history are never attached to a search.
        let found = try await self.search(turn.prompt, writtenQuery: search.query, maximumTokens: WebSearchLimits.evidenceTokens,
                                          requestID: turn.requestID, assistantModel: turn.attachment == nil ? localModel : nil)
        search = .results(found, query: search.query)
        results += found
      }
      try checkOwns(turn.requestID)
      activeRequest?.phase = .preparing
      var messages = compaction.messages
      if let attachment = turn.attachment, let query = search.query {
        messages[messages.count - 1].content = ScreenPromptContext.text(userPrompt: turn.prompt,
          ocr: attachment.ocrText, preferOCR: turn.preferOCR)
          + "\n\nSearch query used to retrieve the evidence: " + query
      }
      let grounded = try await WebSearchContext.prepare(messages: locationGrounded(messages), results: results, notes: links.notes) {
        try await prepare($0, turn.image)
      }
      prepared = grounded.prepared
      sources = grounded.sources
      // A fallback grounds again: its places replace the first attempt's.
      if activeRequest?.id == turn.requestID { activeRequest?.replyPlaces[turn.responseID] = nil }
      addReplyPlaces(results, kept: grounded.sources, messageID: turn.responseID, requestID: turn.requestID)
      addWeatherCards(results, kept: grounded.sources, messageID: turn.responseID, requestID: turn.requestID)
      showSources(of: grounded, links: links, requestID: turn.requestID)
    }
    try checkOwns(turn.requestID)
    receiveActivity(.phase(.thinking), requestID: turn.requestID)
    // A question to an imported model joins the chat once the model has prepared it; every other
    // waits for the reply's first word (docs/Selection-Context.md).
    var acceptedSession: UUID?
    if localModel?.supportsVision == false {
      show(prepared)
      acceptedSession = accept(turn, on: target, sources: sources)
      try checkOwns(turn.requestID)
    }
    let output = try await screenOutput(prepared, image: turn.image, target: target,
      localModel: localModel, activeID: turn.requestID, cloudUploadAllowed: turn.cloudUploadAllowed,
      temperature: turn.searchEnabled || !links.isEmpty ? 0.2 : 0.7,
      onCutOff: { [weak self] in await self?.receiveActivity(.lengthLimit, requestID: turn.requestID) })
    show(prepared)
    moveRequest(to: route, modelDisplayName: localModel?.displayName ?? target.id)
    var hasText = false
    for try await fragment in output {
      try checkOwns(turn.requestID)
      guard !fragment.isEmpty else { continue }
      let session = acceptedSession ?? accept(turn, on: target, sources: sources)
      acceptedSession = session
      try checkOwns(turn.requestID)
      hasText = true
      append(fragment, to: turn.responseID, in: session)
    }
    guard hasText else { throw target.isLocal ? ReplyEndingError.empty : CloudProviderError.streamEndedUnexpectedly }
  }

  /// The question and its empty reply join the chat, which is returned.
  private func accept(_ turn: ScreenTurn, on target: ScreenModel, sources: [WebSearchSource]?) -> UUID {
    let session = ensureSelectedSession()
    // The preview is UI-only; persistence still saves just the user's question.
    var question = turn.question
    question.imagePreview = turn.attachment?.messagePreview
    if let text = turn.attachment?.ocrText.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
      question.screenText = ScreenText(text: text, staysOnThisMac: target.isLocal)
    }
    append(question, to: session)
    append(ChatMessage(id: turn.responseID, role: .assistant, content: "", searchSources: sources), to: session)
    turn.onAccepted()
    return session
  }

  private func screenOutput(
    _ prepared: PreparedConversation, image: PreparedScreenImage?, target: ScreenModel,
    localModel: LocalModel?, activeID: UUID, cloudUploadAllowed: @MainActor () -> Bool,
    temperature: Float = 0.7, onCutOff: @escaping @Sendable () async -> Void = {}
  ) async throws -> AsyncThrowingStream<String, Error> {
    try Task.checkCancellation()
    guard activeRequest?.id == activeID else { throw CancellationError() }
    if let localModel {
      return visionEngine.stream(messages: prepared.messages, image: image, model: localModel, maximumTokens: nil,
                                 temperature: temperature, onCutOff: onCutOff)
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
    isAuto: Bool = false,
    notice: String? = nil,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedModelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
    let searchEnabled = shouldSearch(trimmedPrompt, explicitlyEnabled: searchEnabled)
    screenRouteDecision = nil
    guard !ThinkCommand.message(trimmedPrompt).content.isEmpty, !trimmedModelID.isEmpty, !isBusy else { return }
    let route = Route.cloud(providerID, modelID: trimmedModelID, isAuto: isAuto)
    // F32: a cloud model without native tools can't show the card, so it doesn't take a chat whose
    // message text wasn't allowed for its company.
    if !messageTextMayGo(to: route) {
      refuse(NativeToolsError.messageTextStays)
      return
    }
    var userMessage = contextualMessage(trimmedPrompt)
    userMessage.asksToSearch = searchEnabled
    let history = requestMessages(for: route) + [userMessage]
    let prepare = { (messages: [ChatMessage]) in
      try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: messages, route: route))
    }
    let prepared: PreparedConversation
    contextNotice = nil
    do { prepared = try prepare(history) } catch {
      refuse(error)
      return
    }
    // Searching, a link, a saved summary and a chat compaction could fit need the asynchronous preparation
    // (F35), and the question joins the chat only after it. Any other joins at once.
    let preparesFirst = searchEnabled || !PastedLinks.asked(in: trimmedPrompt).isEmpty || selectedSession?.summary != nil
      || (!ChatCompactor.keepsEveryTurn(prepared, of: history) && ChatCompactor.canCompact(history))
    let compactedSession = selectedSessionID
    let responseID = UUID()
    let provider = cloudProviders.provider(for: providerID)
    let active = beginGeneration(route: route, modelDisplayName: trimmedModelID, userMessage: userMessage, notice: notice)
    let ready = preparesFirst ? nil : joinChat(userMessage, responseID: responseID, sending: prepared, on: route)
    if preparesFirst {
      if searchEnabled { activeRequest?.phase = .searching }
      activeRequest?.pendingUserMessage = userMessage
    }
    // While it waits for the reply it holds neither the chat nor, if that's called below, `onAccepted`.
    activeRequest?.task = Task { [weak self, onAccepted = preparesFirst ? onAccepted : nil] in
      do {
        try Task.checkCancellation()
        guard self?.activeRequest?.id == active.id else { return }
        var request = ready
        if preparesFirst, let owner = self {
          let compaction = try await owner.compactedRequest(history, sessionID: compactedSession, requestID: active.id,
            prepare: prepare,
            summary: { provider.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
          var prepared = compaction.prepared
          var sources: [WebSearchSource]?
          let links = try await owner.readLinks(in: trimmedPrompt, hasMore: searchEnabled || userMessage.contexts != nil, requestID: active.id)
          if searchEnabled || !links.isEmpty {
            try Task.checkCancellation()
            guard owner.activeRequest?.id == active.id else { return }
            var results = links.results
            if searchEnabled {
              owner.activeRequest?.phase = .searching
              results += try await owner.search(userMessage.content, maximumTokens: WebSearchLimits.evidenceTokens, requestID: active.id)
            }
            try Task.checkCancellation()
            guard owner.activeRequest?.id == active.id else { return }
            let grounded = try await WebSearchContext.prepare(
              messages: owner.locationGrounded(compaction.messages), results: results, notes: links.notes) { try prepare($0) }
            prepared = grounded.prepared
            sources = grounded.sources
            owner.addReplyPlaces(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
            owner.addWeatherCards(results, kept: grounded.sources, messageID: responseID, requestID: active.id)
            owner.showSources(of: grounded, links: links, requestID: active.id)
          }
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
          request = owner.joinChat(userMessage, responseID: responseID, sending: prepared, sources: sources, on: route)
          onAccepted?()
          try Task.checkCancellation()
          guard owner.activeRequest?.id == active.id else { return }
        }
        guard let request else { return }
        self?.receiveActivity(.phase(.thinking), requestID: active.id)
        try await Self.readReply(provider.stream(request), onActivity: { self?.receiveActivity($0, requestID: active.id) }) {
          guard let self, self.activeRequest?.id == active.id else { throw CancellationError() }
          self.append($0, to: responseID, in: request.sessionID)
        }
        try Task.checkCancellation()
        await self?.finishGeneration(id: active.id)
      } catch {
        await self?.finishGeneration(id: active.id, error: ReplyEndingError.reported(error))
      }
    }
    // Install the handle before calling out: acceptance may synchronously Stop or start a new chat.
    if !preparesFirst { onAccepted() }
  }

  /// A cloud question and its empty reply join the chat. Returns the request to send.
  private func joinChat(_ userMessage: ChatMessage, responseID: UUID, sending prepared: PreparedConversation,
                        sources: [WebSearchSource]? = nil, on route: Route) -> ChatRequest {
    let sessionID = ensureSelectedSession()
    show(prepared)
    activeRequest?.phase = .preparing
    append(userMessage, to: sessionID)
    append(ChatMessage(id: responseID, role: .assistant, content: "", searchSources: sources), to: sessionID)
    return ChatRequest(sessionID: sessionID, messages: prepared.messages, route: route)
  }

  func submitAuto(
    _ prompt: String,
    cloud: AutoRouter.CloudConfiguration?,
    searchEnabled: Bool = false,
    onAccepted: @escaping @MainActor () -> Void = {}
  ) {
    guard !isBusy, !ThinkCommand.message(prompt).content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    work = .idle
    contextNotice = nil
    // Auto starts local: with a flagged local model, its own tools decide about search.
    let localFlagged = nativeToolsEnabled && installedModel?.catalogDescriptor?.supportsNativeTools == true
    let searchEnabled = localFlagged ? searchEnabled
      : shouldSearch(prompt, explicitlyEnabled: searchEnabled)
    var decision = (searchEnabled || cloud != nil)
      ? AutoRouter.decide(AutoRouter.Request(
        webSearchEnabled: searchEnabled,
        prompt: ConversationContextPrompt.expand(contextualMessage(prompt, responseInstructions: false)).content,
        question: prompt, contextMessages: autoRoutingContextMessages,
        localModel: installedModel, localInputTokens: localToolInputTokens(for: (searchEnabled ? "/search " : "") + prompt),
        cloud: cloud, modelChoosesSearch: localFlagged,
        summary: appliedSummary.map(ChatCompactor.rendered)
      ))
      : AutoRouter.localFallback(localModel: installedModel)
    var notice: String?
    // A chat holding message text stays where that text was allowed, as Auto /messages stays on this Mac.
    // So does one that used files on this Mac; that one says so.
    if let route = decision.route, !autoMayUse(route) {
      decision = AutoRouter.localFallback(localModel: installedModel)
      if localFilesStay(from: route) {
        if decision.route == nil {
          decision = AutoRouter.Decision(route: nil, reason: decision.reason, limitation: .localFilesStay)
        } else {
          notice = AutoRouter.localFilesStayNotice
        }
      }
    }
    autoRouteDecision = decision
    guard let route = decision.route else { return }
    // Owner, 2026-11-03: say why a long chat left this Mac.
    if decision.reason == .exceedsLocalContext, route.mode == .cloud { notice = Self.longContextNotice }
    if nativeToolsEnabled, NativeTools.isCapable(route: route, localModel: installedModel) {
      // A search chip shown for an unflagged local model counts as a typed /search here.
      let typed = ComposerCommands((searchEnabled ? "/search " : "") + prompt)
      submitNative(prompt, route: route, plan: nativeToolPlan(for: typed), notice: notice, onAccepted: onAccepted)
      return
    }
    switch route.mode {
    case .local:
      submit(prompt, searchEnabled: searchEnabled, notice: notice, onAccepted: onAccepted)
    case .cloud:
      guard let provider = CloudProviderID(rawValue: route.providerID) else { return }
      submitCloud(prompt, provider: provider, modelID: route.modelID, searchEnabled: searchEnabled,
                  isAuto: route.isAuto, notice: notice, onAccepted: onAccepted)
    case .auto:
      break
    }
  }

  func clearAutoRouteDecision() {
    autoRouteDecision = nil
  }

  // MARK: Resend (F3, F9)

  /// Sends the user message `id` again, as `text` or, when nil, as it was with its /think choice,
  /// on the route `send` picks; `send` gets the prompt and whether the replaced turn searched or asked
  /// to, which only a regenerate repeats. For an edit it's always false: the text is new, so the sender decides
  /// (`ComposerSender.searches(edit:of:)`), or a model that chooses its own tools does.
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
    let replies = session.messages[(index + 1)...].prefix { $0.role != .user }
    let isFinished = replies.contains {
      !$0.content.allSatisfy(\.isWhitespace) && $0.activity?.phase != .failed && $0.activity?.phase != .cancelled
    }
    // One that failed counts: the old reply did search. Nothing says so where the search was only typed.
    let searched = replies.contains {
      $0.searchSources?.contains { $0.isLinkedPage != true } == true || $0.activity.map { !$0.searches.isEmpty || $0.phases.contains(where: \.isSearching) } == true
    } || (!isFinished && question.asksToSearch == true)
    // Sending an edit closes its editor. Another editor closes only if its message goes too.
    if text != nil, messageEdit?.messageID == id { messageEdit = nil }
    if let edit = messageEdit, replaced.contains(where: { $0.id == edit.messageID }) { setEditAside() }
    pendingResend = PendingResend(saved: session, replacedIDs: Set(replaced.map(\.id)), isFinished: isFinished,
                                  searched: text == nil && (searched || isFinished) ? searched : nil,
                                  edit: text.map { MessageEdit(messageID: id, text: $0) }, removed: removed)
    send((question.extendedThinking == true ? "/think " : "") + (text ?? question.content), text == nil && searched)
    // A route that started nothing leaves the chat as it was.
    if activeRequest == nil {
      handBack(pendingResend?.edit)
      pendingResend = nil
    }
  }

  /// An edit whose reply never started reopens its message's editor.
  private func handBack(_ edit: MessageEdit?) {
    guard let edit else { return }
    setEditAside()
    messageEdit = edit
  }

  /// The new reply's first token: the replaced messages go, in memory and on disk.
  private func commitResend() {
    guard let resend = pendingResend else { return }
    pendingResend = nil
    guard let index = sessions.firstIndex(where: { $0.id == resend.saved.id }) else { return }
    let hadPlaceholder = sessions[index].titleStage == .placeholder
    let dropped = sessions[index].messages.filter { resend.replacedIDs.contains($0.id) }
    sessions[index].messages.removeAll { resend.replacedIDs.contains($0.id) }
    // A summary that covered a dropped message no longer matches the chat (F35).
    if let through = sessions[index].summary?.throughMessageID, resend.replacedIDs.contains(through) {
      sessions[index].summary = nil
    }
    for message in dropped { selectionRevisions[message.id] = nil }
    markMoveSaid()
    // An edited first message retitles the chat, unless it was renamed or titled already (F38).
    if let first = dropped.first(where: { $0.role == .user }), first.id == resend.saved.messages.first(where: { $0.role == .user })?.id,
       hadPlaceholder, let new = sessions[index].messages.first(where: { $0.role == .user }) {
      sessions[index].title = ChatSession.title(for: new.content)
    }
    // Not at once: the first token's text joins the reply just after this.
    persistSessions(immediately: false, changed: resend.saved.id)
    resend.removed(Set(dropped.flatMap { [$0.id, $0.activity?.id].compactMap { $0 } }))
  }

  /// Before the first token: the chat goes back to how it was saved.
  private func restoreResend() {
    guard let resend = pendingResend else { return }
    pendingResend = nil
    handBack(resend.edit)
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
    guard let task = activeRequest?.task else { return nil }
    showHeldText()
    files.revoke()
    appleMessages.decline()
    messageQueue.hold()
    if let id = activeRequest?.id { receiveActivity(.phase(.cancelled), requestID: id) }
    noteWhatMayHaveLeft()
    // A stopped reply with text keeps its card (D146); finishGeneration won't run for it.
    attachReplyPlaces()
    if let replyID = activeRequest?.replyID {
      nameSavedFiles(on: replyID)
      keepSentTurn(ofReply: replyID)
    }
    // Revoke ownership before cancellation can release any queued events or cleanup.
    endRequest(.stopped)
    restoreResend()
    task.cancel()
    sessionWriter.flush()
    chatBecameFree()
    return task
  }

  /// Opens a fresh chat: no chat selected, as at launch. Nothing is written
  /// for it; `ensureSelectedSession()` makes it once it's used.
  func newChat() {
    cancelTourReply()
    // Stopping first: a question still being prepared never reached its
    // chat, so a chat it was the first of is left empty and goes.
    stopStreaming()
    forgetChatState()
    leaveEmptyChat(for: nil)
    discardTemporaryChat()
    SelectionContextService.shared.discardTarget()
    files.restoreSelection(nil)
    contextNotice = nil
    selectedSessionID = nil
    files.conversationID = nil
  }

  /// What the open chat shows beside its messages, such as its error and how it was routed: it goes when
  /// another chat opens. Stop a running reply first, which can put a message back in the queue.
  private func forgetChatState() {
    messageQueue.clear()
    // Another chat has its own usage, known after its next preparation.
    contextUsage = nil
    autoRouteDecision = nil
    screenRouteDecision = nil
    messagesFollowUpSessionID = nil
    appleMessages.issue = nil
    switch work {
    case .failed: work = .idle
    case .loadingModel: work = .loadingModel(keeping: nil)
    case .idle, .request, .tour: break
    }
  }

  /// Leaving the open chat for `next`, or for a new chat: a chat that never
  /// got a message, as one that only had files attached, goes. It was never
  /// written. Temporary and selection chats go through `discardTemporaryChat()`.
  private func leaveEmptyChat(for next: UUID?) {
    guard let id = selectedSessionID, id != next, id != temporarySessionID, id != selectionSessionID,
          sessions.first(where: { $0.id == id })?.messages.isEmpty == true else { return }
    removeSessions([id])
  }

  func selectSession(id: UUID) {
    guard sessions.contains(where: { $0.id == id }), !isBusy else { return }
    openChat(id)
  }

  /// Opens a saved chat.
  private func openChat(_ id: UUID) {
    leaveEmptyChat(for: id)
    if id != selectionSessionID { discardTemporaryChat(); SelectionContextService.shared.discardTarget() }
    if id != selectedSessionID { forgetChatState() }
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
    if activeRequest != nil || files.isWorking || files.isPicking || isApplyingSelection { return "You can switch chats once Enigma is done" }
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
    removeSessions([id])
    sessionStore.forget(id)
    persistSessions(changed: id)
  }

  /// Everything not yet written, on this thread: the app quits as soon as this returns.
  func saveBeforeQuit() {
    showHeldText()
    // A question joins its chat with its reply's first words. Quitting before then keeps it too.
    if let question = pendingUserMessage, pendingResend == nil { append(question, to: ensureSelectedSession()) }
    sessionWriter.flushSynchronously()
    if let temporarySessionID { files.discardChanges(inTemporaryChat: temporarySessionID) }
    files.saveBeforeQuit()
  }

  func applicationBecameInactive() {
    showHeldText()
    sessionWriter.flush()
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
    if message.role == .assistant, let request = activeRequest {
      activeRequest?.replyID = message.id
      if let line = CloudPreferencesStore().moveNotice(for: request.route) { activeRequest?.activity.addLine(line) }
      markMoveSaid()
      message.activity = activity
      // The free pool may answer on another model than the one chosen (F34).
      message.origin = ReplyOrigin(mode: request.route.mode, providerID: request.route.providerID,
                                   modelName: activity?.answeredBy.map { cloudModelName?($0) ?? $0 } ?? request.modelDisplayName,
                                   braveSearch: request.usedBrave)
      if let cards = activeRequest?.weatherCards.removeValue(forKey: message.id) { message.weatherCards = cards }
      if let cards = activeRequest?.saveCards.removeValue(forKey: message.id) { message.saveCards = cards }
    }
    if message.role == .user, let request = activeRequest {
      if !request.mayHaveLeft { stayedHere.insert(message.id) }
      messagesFollowUpSessionID = message.turnKind == .messages ? sessionID : nil
    }
    sessions[index].append(message)
    if pendingUserMessage?.id == message.id { activeRequest?.pendingUserMessage = nil }
    sortAndPersistSessions(changed: sessionID)
  }

  /// Adds a piece of the reply. The first shows at once and later ones at most every
  /// `textInterval`: each update lays out the whole chat, so a fast model would outrun the window.
  private func append(_ fragment: String, to messageID: UUID, in sessionID: UUID) {
    lastRequestActivityAt = .now
    if activeRequest?.phase != .streaming { activeRequest?.phase = .streaming }
    guard !fragment.isEmpty else { return }
    // Blank space isn't a reply yet: one that never gets further puts the old one back.
    if !fragment.allSatisfy(\.isWhitespace), pendingResend?.saved.id == sessionID,
       pendingResend?.replacedIDs.contains(messageID) == false {
      commitResend()
    }
    activeRequest?.trace.mark(.firstText)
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
    removeSessions(evicted)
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
    modelWork = nil
    chatBecameFree()
    // The free space changed, and with it which models fit.
    if let modelAdvisor, modelAdvisor.hardware != nil { Task { await modelAdvisor.detectHardware() } }
  }

  private func updateDownloadProgress(_ progress: ModelDownloadProgress) {
    guard !Task.isCancelled, case .downloading(let shown) = modelOperation else { return }
    // The whole window observes this, and shows whole percents.
    func percent(_ progress: ModelDownloadProgress) -> Int { Int(progress.fractionCompleted * 100) }
    guard percent(progress) != percent(shown) || progress.phase != shown.phase
      || progress.expectedByteCount != shown.expectedByteCount else { return }
    modelWork?.operation = .downloading(progress)
  }

  /// Waits for the current request to end, then holds chat for the commit
  /// and the performance check. The wait ends with cancellation.
  private func holdChatForModelCommit() async throws {
    while isChatActive {
      if case .downloading = modelOperation { modelWork?.operation = .waitingToInstall }
      try await Task.sleep(for: .milliseconds(100))
    }
    try Task.checkCancellation()
    guard modelOperation?.blocksChat != true else { return }
    modelWork?.operation = .installing
    await stopLocalBackgroundRuns()
    // The old model leaves memory before the new package is installed and measured.
    await visionEngine.unload()
    try Task.checkCancellation()
  }

  private func failInstallation(_ error: Error, of name: String? = nil) {
    if Task.isCancelled { finishInstallation(); return }
    showModelFailure(error, installing: name)
    finishInstallation()
  }

  private func showModelFailure(_ error: Error, installing name: String? = nil) {
    let text = name.map { name in
      "Couldn't install \(name): \(error.localizedDescription)"
        + (error is URLError ? " Install it again to go on from what has been downloaded." : "")
    } ?? error.localizedDescription
    lastModelFailure = ModelFailure(text: text, isUnreadableList: error as? LocalInferenceError == .unreadableLibrary)
    log.record("A model install, delete or switch failed", error: error)
  }

  private func clearModelFailure() { lastModelFailure = nil }

  /// `prompt` is the user's text; `writtenQuery`, a query the screen path's model already wrote from it.
  /// `toolRecency` is set for `web_search` (F29 CP5): the web route with the tool's recency, never
  /// a route the recognizers chose from the model's query, which is searched as written.
  /// `assistantModel` is the small-model path's loaded model: the on-device provider asks it to
  /// rewrite the typed question and check the passages (D107, D108).
  private func search(_ prompt: String, writtenQuery: String? = nil, maximumTokens: Int,
                      requestID: UUID, toolRecency: SearchRecency?? = nil, skipsLocation: Bool = false,
                      assistantModel: LocalModel? = nil) async throws -> [WebSearchResult] {
    receiveActivity(.phase(.searching), requestID: requestID)
    // The user's text loses its slash commands here on every route, before refining, routing
    // and the provider. A model-written query is used as written.
    let question = writtenQuery ?? ScreenSearchContext.question(prompt)
    var contextualQuery = question
    var refined = false
    // Only the source material this request carries refines its query.
    if toolRecency == nil, let active = activeRequest, active.id == requestID, case let source = active.source,
       !source.contexts.isEmpty || source.draft != nil {
      activeRequest?.phase = .refiningSearch
      receiveActivity(.phase(.refiningSearch), requestID: requestID)
      var contexts = source.contexts
      if let draft = source.draft {
        contexts.append(ConversationContext(sourceName: "Proposed revision", text: draft))
      }
      let message = ChatMessage(role: .user, content: ScreenSearchContext.queryPrompt(question: question, material: .attachedText(contexts)))
      let stream = try await answerOnce([message], on: active.route)
      do {
        contextualQuery = try ScreenSearchContext.query(from:
          await ScreenSearchContext.collect(stream, maximumBytes: 1_024), source: .attachedText)
        refined = true
      } catch ScreenSearchError.outputTooLong {
        throw ScreenSearchError.outputTooLong(.attachedText)
      }
      try Task.checkCancellation()
      guard activeRequest?.id == requestID else { throw CancellationError() }
      activeRequest?.phase = .searching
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
    // web_search's own query decides for itself, as its recency does.
    if toolRecency == nil { request.dateQuestion = typedQuestion }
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
        activeRequest?.locationContext = location.modelContext
        request.city = location.searchCity
        request.coordinate = location.coordinate
        request.distanceOrigin = location.exactCoordinate
      } catch is LocationError where toolRecency != nil {
        // Location is off or not found: the model's own search still runs, without a city.
        try Task.checkCancellation()
      }
    }
    // Only text-only models, which are imported: one with vision gets the code-only clean-up and no
    // check on this path (D120, D124).
    let assistant = assistantModel.flatMap {
      $0.supportsVision ? nil : LocalModelSearchAssistant(server: visionEngine, model: $0) as any SearchModelAssistant
    }
    let onActivity: AssistantActivitySink = { [weak self] event in
      // Retrieval candidates are not citation sources until context fitting selects them.
      if case .sourcesDiscovered = event {
        await self?.receiveActivity(.phase(.readingSources), requestID: requestID)
      }
      if case .sent(let search) = event { await self?.noteSent(search, requestID: requestID) }
      if case .searchLimited(let limits) = event { await self?.noteLimits(limits, requestID: requestID) }
    }
    var results: [WebSearchResult]
    // Brave answers web searches only: places and weather stay on Apple Maps and Open-Meteo (D138).
    if request.route == .web, usesBraveSearch, let braveSearch {
      do {
        results = try await braveSearch.search(request, assistant: nil, onActivity: onActivity)
        // Brave never sees the blocked sites, so they're dropped here (D132).
        results = results.filter { searchSettings?.isBlocked($0.source.url) != true }
        guard !results.isEmpty else { throw WebSearchError.noResults }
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
    return results
  }

  /// Brave runs the next search while a Brave key is saved; otherwise on-device (D128, D129).
  var usesBraveSearch: Bool { braveSearch != nil && searchSettings?.hasAPIKey == true }

  private func recordBraveSearch(requestID: UUID) {
    guard activeRequest?.id == requestID else { return }
    activeRequest?.usedBrave = true
    if let replyID = activeRequest?.replyID { updateMessage(replyID) { $0.origin?.braveSearch = true } }
  }

  /// One of Enigma's own searches, for the list under the reply. Without a network none has gone.
  private func noteSent(_ search: SentSearch, requestID: UUID) {
    if !isOffline() { receiveActivity(.sent(search), requestID: requestID) }
  }

  /// A search that couldn't use a site (R10), for the line above the reply.
  private func noteLimits(_ limits: SearchLimits, requestID: UUID) {
    var limits = limits
    limits.hasBraveKey = usesBraveSearch
    limits.isOffline = isOffline()
    receiveActivity(.searchLimited(limits), requestID: requestID)
  }

  private func receiveActivity(_ event: AssistantActivityEvent, requestID: UUID) {
    guard activeRequest?.id == requestID, var updated = activity else { return }
    if case .sourcesSelected(let sources) = event, !sources.isEmpty { activeRequest?.trace.mark(.searched) }
    updated.apply(event)
    guard updated != activity else { return }
    // Text that came before this step shows before it.
    showHeldText()
    activeRequest?.activity = updated
    guard let messageID = activeRequest?.replyID else { return }
    updateMessage(messageID) {
      $0.activity = updated
      // The free pool answered on another model than the chosen one (F34).
      if case .answeredBy(let model) = event, let origin = $0.origin {
        $0.origin = ReplyOrigin(
          mode: origin.mode, providerID: origin.providerID, modelName: cloudModelName?(model) ?? model,
          providerSearch: origin.providerSearch, braveSearch: origin.braveSearch)
      }
    }
  }

  private func locationGrounded(_ messages: [ChatMessage]) -> [ChatMessage] {
    guard let context = activeRequest?.locationContext, !messages.isEmpty else { return messages }
    var result = messages
    result[result.count - 1].content += "\n\n" + context + "\nUse this location for this question only; mention the area in your answer, but don't repeat the coordinates."
    return result
  }

  /// Names a cloud model from its ID, where its list does.
  var cloudModelName: ((String) -> String?)?

  private func displayName(_ name: String, on route: Route) -> String {
    route.mode == .cloud && name == route.modelID ? cloudModelName?(name) ?? name : name
  }

  /// `notice` is the line above this request's reply, such as free models running out (F34).
  private func beginGeneration(route: Route, modelDisplayName: String, userMessage: ChatMessage,
                               notice: String? = nil, isCompact: Bool = false) -> ActiveRequest {
    toolPermissions.startTurn()
    // A title still being written gives way to the new message (F38).
    titleRun?.task.cancel()
    lastTextShownAt = nil
    let id = UUID()
    var request = ActiveRequest(
      id: id, route: route, modelDisplayName: displayName(modelDisplayName, on: route),
      activity: AssistantActivity(id: id, line: notice.map { ReplyNotice(text: $0, kind: .chosenHere) }),
      trace: RequestTrace(isCompact: isCompact), mayHaveLeft: earlierTryMayHaveLeft,
      source: (userMessage.contexts ?? [], userMessage.selectionDraft))
    if userMessage.selectionResponseMode == .edit,
       let context = userMessage.contexts?.first(where: { $0.kind == .selectedText }) {
      request.edit = (context.id, selectionEditingSettings.automaticallyReplace)
    }
    // The note that a chat opened in the window is saved, or private, is said
    // once, under its first exchange: the next message ends it.
    if messages.contains(where: { $0.role == .user }) { specialChat?.forgetNews() }
    work = .request(request)
    lastRouteName = request.displayName
    log.record("Request started: \(logName(of: request))")
    return request
  }

  /// The running request goes on with another route or model.
  private func moveRequest(to route: Route, modelDisplayName: String) {
    guard var request = activeRequest else { return }
    let before = request.displayName
    request.route = route
    request.modelDisplayName = displayName(modelDisplayName, on: route)
    activeRequest = request
    lastRouteName = request.displayName
    if request.displayName != before { log.record("Request moved to: \(logName(of: request))") }
  }

  /// A newer model counts as announced once the reply that says so is in the chat to stay.
  private func markMoveSaid() {
    let store = CloudPreferencesStore()
    guard pendingResend == nil, let route = activeRequest?.route, let line = store.moveNotice(for: route),
          activity?.line?.text == line else { return }
    store.takeMoveNotice(for: route)
  }

  /// Whether the running request's reply has nothing to show: no text, which a proposal has
  /// become by now, no weather card and no saved file. A message that wasn't sent is worth a receipt, but not the
  /// reply this one would replace.
  private var isReplyEmpty: Bool {
    guard let messageID = activeRequest?.replyID,
          let reply = sessions.lazy.flatMap(\.messages).first(where: { $0.id == messageID }) else { return true }
    return reply.content.allSatisfy(\.isWhitespace) && reply.weatherCards?.isEmpty != false
      && !(reply.saveCards ?? []).contains { $0.file != nil }
      && !(reply.messageReceipts ?? []).contains { pendingResend == nil || $0.outcome.mayBeSent }
  }

  /// Ends the running request, with its one line in the log: how it ended, and how long each part took.
  private func endRequest(_ end: RequestTrace.End, error: (any Error)? = nil, leaving next: ChatWork = .idle) {
    guard let request = activeRequest else { return }
    log.record(request.trace.finish(end, error: error, route: request.route, messageCount: messages.count))
    work = next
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
    guard selectionRevisions[messageID]?.isWaiting == true else { return }
    selectionRevisions[messageID]?.text = text
  }

  /// Pastes a revision without a click.
  private func pasteByItself(_ messageID: UUID) {
    replacementTask = Task { [weak self] in await self?.applySelectionRevision(messageID: messageID) }
  }

  func applySelectionRevision(messageID: UUID) async {
    guard !Task.isCancelled, activeRequest == nil, !isApplyingSelection, let revision = selectionRevisions[messageID],
          revision.isWaiting, attachedContexts.contains(where: { $0.id == revision.contextID }), !revision.text.isEmpty else {
      // Nothing will paste it now, and its card is hidden until it shows here.
      if selectionRevisions[messageID]?.status == .pastesByItself { selectionRevisions[messageID]?.showCard() }
      return
    }
    isApplyingSelection = true
    selectionRevisions[messageID]?.apply()
    defer { isApplyingSelection = false; chatBecameFree() }
    let sent = await replaceSelection(revision.text, revision.contextID, revision.automatic)
    guard selectionRevisions[messageID]?.contextID == revision.contextID else { return }
    selectionRevisions[messageID]?.applied(sent: sent, problem: sent ? nil : replacementProblem(), startedByItself: revision.automatic)
    let notSent = "Automatic replacement was not sent. The revised text is in the card."
    if sent, contextNotice == notSent { contextNotice = nil }
    if !sent && revision.automatic { contextNotice = notSent }
  }

  /// Asks `route`'s model one question beside the chat, such as a search query. With `needsSameModel`, a
  /// model installed since the route was chosen doesn't answer.
  private func answerOnce(_ messages: [ChatMessage], on route: Route,
                          needsSameModel: Bool = false) async throws -> AsyncThrowingStream<String, Error> {
    if route.mode == .local {
      guard let model = await engine.installedModel(), !needsSameModel || model.id == route.modelID else {
        throw LocalInferenceError.noModelInstalled
      }
      let prepared = try await visionEngine.prepare(messages: messages, image: nil, model: model, maximumTokens: nil)
      return visionEngine.stream(messages: prepared.messages, image: nil, model: model, maximumTokens: nil,
                                 temperature: 0, onCutOff: {})
    }
    guard let providerID = CloudProviderID(rawValue: route.providerID) else { throw CloudProviderError.invalidResponse }
    let prepared = try CloudContext.prepare(ChatRequest(sessionID: selectedSessionID ?? UUID(), messages: messages, route: route))
    return cloudProviders.provider(for: providerID).textStream(ChatRequest(
      sessionID: selectedSessionID ?? UUID(), messages: prepared.messages, route: route))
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
    let history = requestMessages(for: active.route) + [instruction]
    let stream = try await answerOnce(history, on: active.route, needsSameModel: true)
    return SelectionRevisionResponse.recover(try await ScreenSearchContext.collect(stream, maximumBytes: 300_000))
  }

  /// Shows why a request was refused before it ran.
  private func refuse(_ error: any Error, about subject: ReplyFailure.Subject? = nil) {
    refuse(ReplyFailure(error, context: .init(isInChat: pendingResend != nil, mayHaveLeft: earlierTryMayHaveLeft)), about: subject)
  }

  private func refuse(_ failure: ReplyFailure, about subject: ReplyFailure.Subject? = nil) {
    // The failure's text can quote a provider's reply, so only the fact is logged.
    if self.failure?.message != failure.message { log.record("A request was refused") }
    work = .failed(card(for: failure, about: subject ?? failedSubject()))
  }

  private func card(for failure: ReplyFailure, about subject: ReplyFailure.Subject) -> ReplyFailure {
    var failure = failure
    failure.subject = subject
    let all = selectedSession?.messages ?? []
    if case .question(let id, _) = subject, let question = all.firstIndex(where: { $0.id == id }) {
      let after = all[(question + 1)...]
      failure.subject = .question(id, reply: after.first.flatMap { $0.role == .assistant ? $0.id : nil })
      if after.contains(where: { $0.role == .user }), failure.answers.contains(where: { [.tryAgain, .onThisMac].contains($0) }) {
        failure.note = [failure.note, ReplyFailure.removesLater].compactMap(\.self).joined(separator: " ")
      }
    }
    return failure
  }

  /// Puts away the failure's card.
  func dismissFailure() {
    if case .failed = work { work = .idle }
  }

  /// What the running request did, for the words of its failure.
  private func failureContext() -> ReplyFailure.Context {
    let reply = messages.last.flatMap { $0.id == activeRequest?.replyID ? $0 : nil }
    return .init(route: activeRequest?.route, modelName: activeRequest?.modelDisplayName,
                 isInChat: reply != nil || pendingResend != nil,
                 hasText: reply?.content.allSatisfy(\.isWhitespace) == false, activity: activity,
                 mayHaveLeft: activeRequest?.mayHaveLeft ?? true, hasBraveKey: usesBraveSearch)
  }

  /// Which message a failure now would be about.
  private func failedSubject() -> ReplyFailure.Subject {
    if let resend = pendingResend {
      // An edit goes back to its field.
      guard resend.edit == nil, let question = resend.saved.messages.first(where: { resend.replacedIDs.contains($0.id) }) else { return .elsewhere }
      return .question(question.id, reply: nil)
    }
    if let replyID = activeRequest?.replyID, messages.last?.id == replyID {
      return messages.last { $0.role == .user }.map { .question($0.id, reply: nil) } ?? .elsewhere
    }
    // A queued message goes back to the queue.
    return messageQueue.isSending ? .elsewhere : .draft
  }

  /// Whether the message about to be sent may have left this Mac already.
  private var earlierTryMayHaveLeft: Bool {
    guard let resend = pendingResend else { return !stayedHere.areUnsentHere }
    return resend.saved.messages.contains {
      $0.role == .user && resend.replacedIDs.contains($0.id) && !stayedHere.contains($0.id)
    }
  }

  /// Remembers, as the running request ends, whether it may have sent words somewhere. A request
  /// takes the chat's earlier messages along, so that counts for all of them.
  private func noteWhatMayHaveLeft(error: (any Error)? = nil) {
    let context = failureContext()
    let stayed = activeRequest?.route.mode == .local ? !context.mayHaveSentElsewhere
      : error.map { ReplyFailure($0, context: context).place?.staysHere == true } ?? false
    guard !stayed else { return }
    stayedHere.mayHaveLeft((messages + (pendingResend?.saved.messages ?? [])).map(\.id),
                           isUnsent: activeRequest?.replyID == nil && pendingResend == nil && !isCompactRequest)
  }

  /// `showsProblem` is false when a card already explains the error.
  /// `needsReply` is false where the answer isn't text: File Mode's edits and `/compact`.
  /// `compactsAfter` is false after `/compact`: one that failed would only do the same work again.
  private func finishGeneration(id: UUID, error: Error? = nil, showsProblem: Bool = true, needsReply: Bool = true,
                                compactsAfter: Bool = true) async {
    var error = error
    // Also after Stop, which returns early below: File Mode's workspace and
    // the replaced request's cleanup have let go only now.
    defer { chatBecameFree() }
    showHeldText()
    if error == nil, !Task.isCancelled, let active = activeRequest, active.id == id,
       let editing = active.edit,
       attachedContexts.contains(where: { $0.id == editing.contextID }),
       let message = messages.last, message.role == .assistant, !message.content.isEmpty,
       !message.content.contains(SelectionRevisionResponse.opening) {
      do {
        let recovery = try await recoverSelectionResponse(active: active)
        try Task.checkCancellation()
        guard activeRequest?.id == id else { return }
        if activeRequest?.edit != nil, attachedContexts.contains(where: { $0.id == editing.contextID }) {
          switch recovery {
          case .revision(let response):
            if let selectedSessionID, updateMessage(message.id, in: selectedSessionID, { $0.content = response.formatted }) != nil {
              persistSessions(changed: selectedSessionID)
            }
          case .answer: break
          case nil: contextNotice = "The model could not prepare a revised-text card. Ask it to try again."
          }
        }
      } catch {
        if !Task.isCancelled, activeRequest?.id == id, activeRequest?.edit != nil {
          contextNotice = "The revised-text card could not be prepared. Please try again."
        }
      }
    }
    guard activeRequest?.id == id else { return }
    if !Task.isCancelled { applyNativeProposals(failed: error != nil) }
    if error == nil, !Task.isCancelled, let editing = activeRequest?.edit,
       attachedContexts.contains(where: { $0.id == editing.contextID }), let message = messages.last, message.role == .assistant {
      if let response = SelectionRevisionResponse.parse(message.content) {
        let automatic = editing.automatic && selectionEditingSettings.automaticallyReplace
        selectionRevisions[message.id] = SelectionRevision(id: message.id, contextID: editing.contextID,
          text: response.text, automatic: automatic)
        if automatic { pasteByItself(message.id) }
      } else if message.content.contains(SelectionRevisionResponse.opening) {
        contextNotice = "The model did not return a complete revision. Ask it to try again."
      }
    }
    attachReplyPlaces()
    let replyID = activeRequest?.replyID
    if let replyID { keepSentTurn(ofReply: replyID) }
    // The one check for every route: a reply with nothing in it isn't an answer.
    if error == nil, needsReply, !Task.isCancelled, isReplyEmpty { error = ReplyEndingError.empty }
    receiveActivity(.phase(error == nil ? .completed : .failed), requestID: id)
    let failed = failureContext()
    let subject = failedSubject()
    noteWhatMayHaveLeft(error: error)
    // After the failure's words are chosen: a saved file is no text the provider sent.
    if let replyID { nameSavedFiles(on: replyID) }
    // A regenerated reply that is only a card replaces the old one; one with nothing puts it back.
    if error == nil, !Task.isCancelled, !isReplyEmpty { commitResend() }
    restoreResend()
    let finishedRoute = activeRequest?.route
    let failure = error.flatMap { showsProblem ? card(for: ReplyFailure($0, context: failed), about: subject) : nil }
    endRequest(error == nil ? (Task.isCancelled ? .stopped : .ok) : .failed, error: error,
               leaving: failure.map(ChatWork.failed) ?? .idle)
    sessionWriter.flush()
    if error == nil, !Task.isCancelled { messageQueue.sent() } else { messageQueue.hold() }
    // A model pick waiting for this reply (B21) changes the route, so nothing compacts on the old one.
    let switchesModel = pendingModelID != nil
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
    try checkOwns(requestID)
    if waited == nil, activeRequest?.skipsSummary == true {
      activeRequest?.skipsSummary = false
      waited = false
    }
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
  var isCompactRequest: Bool { activeRequest?.isCompact == true }

  /// `/compact`: summarizes the selected chat's turns on `route`, whatever its usage. Nothing is sent to the model but the summary request.
  func compactNow(route: Route) async {
    guard !isBusy else { return }
    let history = requestMessages(for: route)
    guard let sessionID = selectedSessionID, ChatCompactor.canSummarize(history, existing: selectedSession?.summary) else {
      contextNotice = Self.nothingToSummarize
      return
    }
    // As on every send: a chat holding message text goes only where that was allowed, and Auto
    // sends no chat that used files on this Mac.
    guard messageTextMayGo(to: route) else {
      // `/compact` is neither a question nor a draft to send again.
      refuse(NativeToolsError.messageTextStays, about: .elsewhere)
      return
    }
    guard !localFilesStay(from: route) else {
      refuse(ReplyFailure(message: AutoRouter.localFilesStayNotice, isProblem: false), about: .elsewhere)
      return
    }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    let active = beginGeneration(route: route, modelDisplayName: localModel?.displayName ?? route.modelID,
                                 userMessage: ChatMessage(role: .user, content: ""), isCompact: true)
    contextNotice = nil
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
        let result = try await owner.compactedRequest(history + [standIn], sessionID: sessionID, requestID: active.id,
                                                      force: true, prepare: steps.prepare,
                                                      prepareSummary: steps.prepareSummary, summary: steps.summary)
        owner.contextUsage = result.prepared.usage
        // A background run waited for may have summarized everything already.
        if result.newSummary == nil, owner.sessions.first(where: { $0.id == sessionID })?.summary == summaryBefore {
          owner.contextNotice = Self.summaryFailed
          owner.activeRequest?.trace.problem = .failed
        }
      } catch is CancellationError {
        if owner.activeRequest?.id == active.id { owner.activeRequest?.trace.problem = .interrupted }
      } catch {
        if owner.activeRequest?.id == active.id {
          owner.contextNotice = Self.summaryFailed
          owner.activeRequest?.trace.problem = .failed
        }
      }
      await owner.finishGeneration(id: active.id, needsReply: false, compactsAfter: false)
    }
    activeRequest?.task = task
    await task.value
  }

  private struct CompactionSteps {
    /// Counts as the next send does.
    let prepare: ([ChatMessage]) async throws -> PreparedConversation
    /// Prepares the summary request as it goes: no image, the summary's own allowance.
    let prepareSummary: ([ChatMessage]) async throws -> PreparedConversation
    let summary: (PreparedConversation) async throws -> AsyncThrowingStream<String, Error>
  }

  /// How a chat on `route` is counted and summarized.
  private func compactionSteps(route: Route, localModel: LocalModel?, sessionID: UUID,
                               requestID: UUID) throws -> CompactionSteps {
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
    let visionEngine = visionEngine
    if let model = localModel, let toolbox = nextToolbox, let noTools {
      return CompactionSteps(prepare: { try LocalToolAgent.prepare($0, model: model, toolbox: toolbox) },
                             prepareSummary: { try LocalToolAgent.prepare($0, model: model, toolbox: noTools) },
                             summary: { [unowned self] in toolRuntimeSummary($0, model: model) })
    } else if let model = localModel {
      let limit = ChatCompactor.summaryOutputTokens
      return CompactionSteps(
        prepare: { try await visionEngine.prepare(messages: $0, image: nil, model: model, maximumTokens: nil) },
        prepareSummary: { try await visionEngine.prepare(messages: $0, image: nil, model: model, maximumTokens: limit) },
        summary: {
          visionEngine.stream(messages: $0.messages, image: nil, model: model, maximumTokens: limit, temperature: 0.2, onCutOff: {})
        })
    }
    guard let providerID = CloudProviderID(rawValue: route.providerID) else { throw CloudProviderError.invalidResponse }
    let provider = cloudProviders.provider(for: providerID)
    return CompactionSteps(
      prepare: { try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: $0, route: route), toolbox: nextToolbox) },
      prepareSummary: { try CloudContext.prepare(ChatRequest(sessionID: UUID(), messages: $0, route: route)) },
      summary: { provider.textStream(ChatRequest(sessionID: UUID(), messages: $0.messages, route: route)) })
  }

  // MARK: Background compaction (F35 CP4)

  private struct BackgroundCompaction {
    let id = UUID()
    /// Runs on this Mac's model, so it holds the local engine another chat's send or a model switch needs.
    let isLocal: Bool
    /// False when it failed: a send that waited for it doesn't try again.
    let task: Task<Bool, Never>
  }

  /// One per chat, by session ID.
  private var compactions: [UUID: BackgroundCompaction] = [:]
  /// The selected chat is compacting in the background.
  var isCompacting: Bool { selectedSessionID.map { compactions[$0] != nil } ?? false }
  nonisolated static let compactionWait: Duration = .seconds(30)
  private struct CompactionSkipped: Error {}

  /// After a reply: a chat that fills 90% or more of what it may, the reply included, is summarized
  /// now, so the next send needn't wait.
  func compactInBackground(route: Route) {
    let reply = requestMessages.last.map { ContextEstimate.tokens($0.content) } ?? 0
    guard contextUsage?.needsSummary(adding: reply) == true, let sessionID = selectedSessionID, compactions[sessionID] == nil,
          !isTourReplyPlaying, let session = selectedSession, messageTextMayGo(to: route) else { return }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    let history = requestMessages(for: route) + [ChatMessage(role: .user, content: ".")]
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
        let result = try await compactor.compact(history, existing: existing, force: true, prepare: steps.prepare,
                                                 prepareSummary: steps.prepareSummary) { messages, existing in
          let request = try await steps.prepareSummary([ChatCompactor.summaryRequest(messages, existing: existing)])
          return try await Self.summaryText(steps.summary(request))
        }
        try Task.checkCancellation()
        if let summary = result.newSummary,
           let current = sessions.first(where: { $0.id == sessionID }), current.messages.starts(with: prefix) {
          // It would close an open editor on a message it covers. The next send summarizes for itself.
          guard !covers(summary, messageEdit?.messageID, in: current.messages) else { return true }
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
    Task { [weak self] in
      _ = await run.task.value
      guard let self, compactions[sessionID]?.id == run.id else { return }
      compactions[sessionID] = nil
    }
  }

  private func covers(_ summary: ChatSummary, _ id: UUID?, in messages: [ChatMessage]) -> Bool {
    messages.prefix(summary.covered(in: messages) ?? 0).contains { $0.id == id }
  }

  /// Waits for the chat's background run before a send's first engine call, which would
  /// otherwise queue silently behind it on the engine actor.
  private func waitBeforeEngine(_ sessionID: UUID?, requestID: UUID) async {
    defer { if activeRequest?.id == requestID { activeRequest?.trace.mark(.waited) } }
    // Another chat's run gives way: that chat compacts on its own next send instead.
    await cancelLocalCompactions(except: sessionID)
    // A cancelled title call lets go of the engine first (F38).
    if let run = titleRun, run.isLocal { await run.task.value }
    guard let sessionID, let waited = await waitForCompaction(of: sessionID, requestID: requestID) else { return }
    if !waited, activeRequest?.id == requestID { activeRequest?.skipsSummary = true }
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
  /// True when it finished, false when it failed or timed out, nil when none ran.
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
          summary.covered(in: sessions[index].messages) != nil else { return }
    sessions[index].summary = summary
    persistSessions(changed: sessionID)
  }

  /// The request a send prepared: its omitted-messages notice, and its usage for the context ring.
  private func show(_ prepared: PreparedConversation) {
    activeRequest?.trace.mark(.prepared)
    // The send's own F27 notice stays unless the request has one of its own.
    contextNotice = prepared.notice ?? (SensitiveTools.isNotice(contextNotice) ? contextNotice : nil)
    contextUsage = prepared.usage
  }

  // MARK: Chat titles (F38)

  private struct TitleRun {
    let id = UUID()
    /// Runs on this Mac's model, so a send waits for it to let go of the engine once cancelled, and
    /// it takes the server's one prompt cache from the chat.
    let isLocal: Bool
    let sessionID: UUID
    let task: Task<Void, Never>
  }

  /// At most one: only a chat's first reply is titled, and a new send cancels it.
  private var titleRun: TitleRun?
  /// A temporary chat's first exchange, titled only if it's opened in the window as an ordinary chat.
  private var untitledTemporaryChat: (id: UUID, route: Route)?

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
    guard writesTitles, !isTourReplyPlaying, messageQueue.isEmpty,
          let session = sessions.first(where: { $0.id == sessionID }) else { return }
    // Only its first finished reply titles a chat, now or, if the chat was temporary then, once it's opened in
    // the window. One that failed or was stopped, with or without text, doesn't count. Replies restored after
    // a relaunch carry no activity, so they count.
    guard let first = session.messages.firstIndex(where: {
      $0.role == .assistant && !$0.content.isEmpty && ![.cancelled, .failed].contains($0.activity?.phase)
    }), first == session.messages.indices.last || untitledTemporaryChat?.id == sessionID,
      let question = session.messages[..<first].last(where: { $0.role == .user }) else { return }
    let reply = session.messages[first]
    // Never saved, so never titled; unless it's opened in the window as an ordinary chat.
    if isUnsaved(session) {
      untitledTemporaryChat = (sessionID, route)
      return
    }
    guard session.titleStage == .placeholder, messageTextMayGo(to: route) else { return }
    if untitledTemporaryChat?.id == sessionID { untitledTemporaryChat = nil }
    let localModel = route.mode == .local ? installedModel : nil
    if route.mode == .local, localModel == nil { return }
    // A local summary running now would share the local server, and each would unload it under the other.
    if localModel != nil, compactions.values.contains(where: \.isLocal) { return }
    let prompt = ChatMessage(role: .user, content: Self.titleRequest(question: question.content, reply: reply.content))
    titleRun?.task.cancel()
    let run = TitleRun(isLocal: localModel != nil, sessionID: sessionID, task: Task { [weak self] in
      guard let self else { return }
      do {
        let text: String
        if let localModel {
          // The model runs on the local server the chat's turns use. A streamed step, stopped by a
          // send or once read, keeps that server loaded rather than restarting it.
          let events = fileInference.streamTools(messages: [AgentInferenceMessage(role: "user", content: prompt.content)],
                                                 tools: [], model: localModel, requiredTool: nil, temperature: 0)
          text = try await Self.titleText(events.compactMap { event -> String? in
            if case .text(let fragment) = event { fragment } else { nil }
          })
        } else {
          let steps = try compactionSteps(route: route, localModel: nil, sessionID: sessionID, requestID: UUID())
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
    Task { [weak self] in
      await run.task.value
      guard let self, titleRun?.id == run.id else { return }
      titleRun = nil
      // The title took the server's prompt cache: the chat's next turn is read into it again now,
      // as typing would. Only typed commands shape that prefix; "." stands in for a draft with none.
      if run.isLocal {
        warmUp.cool()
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

  private func send(_ message: QueuedMessage) {
    guard let sender = queuedMessageSender else {
      messageQueue.returnToHead(message)
      return
    }
    messageQueue.send(message)
    sender(message) { [weak self] in self?.messageQueue.reachedChat(id: message.id) }
    // Nothing started, as when no model is ready or a check failed at once.
    if !isChatActive { messageQueue.hold() }
  }
}

// MARK: Scripted tour replies

extension ChatViewModel {
  /// Appends the person's message and a reply that plays `script`: its
  /// activity steps, then words streamed in, then the map card. The open chat
  /// is temporary, so none of it is saved.
  func tourAppend(_ message: ChatMessage, script: TourScript,
                  confirm: (@MainActor (MessagesSendApproval) async -> Bool)? = nil,
                  onFinish: @escaping @MainActor () -> Void) {
    guard let sessionID = selectedSessionID, sessions.contains(where: { $0.id == sessionID }) else { onFinish(); return }
    func update(_ change: (inout ChatMessage) -> Void, id: UUID) {
      updateMessage(id, in: sessionID, change)
    }
    guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { onFinish(); return }
    sessions[index].messages.append(message)
    var reply = ChatMessage(role: .assistant, content: "")
    var activity = AssistantActivity(id: reply.id)
    reply.activity = activity
    reply.origin = ReplyOrigin(mode: .local, providerID: "tour", modelName: "example reply")
    sessions[index].messages.append(reply)
    let replyID = reply.id
    cancelTourReply()
    work = .tour(Task { @MainActor [weak self] in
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
      if case .tour(let task, _) = work { work = .tour(task, isWriting: true) }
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
      work = .idle
      onFinish()
    }, isWriting: false)
  }

  private var isTourReplyPlaying: Bool { if case .tour = work { true } else { false } }

  /// Stops a tour reply partway, freeing the chat; its finish never runs.
  func cancelTourReply() {
    guard case .tour(let task, _) = work else { return }
    task.cancel()
    work = .idle
  }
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

/// On a provider-search request the user hasn't allowed, holds message text back and restarts the turn
/// (F30, spec §2): the provider's search runs on its servers, where no card can ask for each query.
private struct RestartingMessagesGate: MessagesAccessGate {
  let gate: CoordinatorMessagesGate
  let restartsProviderSearch: Bool

  func mayRead(chatGUID: String, name: String, participants: [String]) async -> Bool {
    await gate.mayRead(chatGUID: chatGUID, name: name, participants: participants)
  }
  func maySearch(query: String) async -> Bool { await gate.maySearch(query: query) }
  func isAllowed(chatGUID: String) async -> Bool { await gate.isAllowed(chatGUID: chatGUID) }
  func didReturnMessageText() async throws {
    await gate.didReturnMessageText()
    if restartsProviderSearch { throw ProviderSearchRestart() }
  }
  func didReturnContactDetails() async { await gate.didReturnContactDetails() }
}

/// An imported model's help with the on-device search (D107, D108, D120): its query and its check of
/// the results come from the model that answers, on the server the answer uses.
private struct LocalModelSearchAssistant: SearchModelAssistant {
  let server: any LocalVisionServing
  let model: LocalModel

  func complete(_ prompt: String, maximumTokens: Int) async throws -> String {
    let message = ChatMessage(role: .user, content: prompt)
    var reply = ""
    for try await fragment in server.stream(messages: [message], image: nil, model: model, maximumTokens: maximumTokens,
                                            temperature: 0, onCutOff: {}) {
      reply += fragment
    }
    try Task.checkCancellation()
    return reply
  }
}
