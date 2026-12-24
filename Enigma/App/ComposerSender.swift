import SwiftUI

/// Decides and starts every send from the composer: typed, queued, Messages, files, screenshots,
/// `/compact` and "Try again". `SendPlanner` picks the route.
///
/// Parts of a send run after the call that started it: a capture's question seconds later, and what
/// follows once a message is accepted. So this holds only objects and bindings, never a copy of the
/// mode, the draft or a setting.
@MainActor
struct ComposerSender {
  let localChat: LocalChatViewModel
  let screen: ScreenComposerCoordinator
  let files: FileModeCoordinator
  let messages: MessagesCoordinator
  let cloudSettings: CloudSettingsModel
  let screenSettings: ScreenSettings
  let searchSettings: WebSearchSettings
  let connectivity: ScreenConnectivity
  @Binding var shell: ShellPresentation
  @Binding var sentDraft: (text: String, messageID: UUID)?
  @Binding var lastAttempt: DraftAttempt?
  @Binding var dismissedInferences: Set<SlashCommand>
  @Binding var screenUploadConsent: ScreenUploadConsent?
  /// Whether the window's field takes typing now.
  let composerCanType: @MainActor () -> Bool
  /// The window's own Send, given whether commands are recognized: it first checks what holds Send, such
  /// as the welcome, a card or the tour, which can open while a capture is taken.
  let submitAgain: @MainActor (Bool) -> Void

  private var draft: String {
    get { screen.draft }
    nonmutating set { screen.draft = newValue }
  }

  struct DraftAttempt: Equatable {
    let text: String
    let screenshot: ScreenAttachment?
    let files: WorkspaceSelection?
    let contexts: [UUID]

    static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.text == rhs.text && lhs.screenshot?.id == rhs.screenshot?.id && lhs.files == rhs.files && lhs.contexts == rhs.contexts
    }
  }

  var currentAttempt: DraftAttempt {
    DraftAttempt(text: draft, screenshot: screen.attachment, files: files.selection, contexts: localChat.attachedContexts.map(\.id))
  }

  /// Sends the draft, or queues it during a reply. The window has checked that nothing holds Send.
  func submitDraft(recognizesCommands: Bool) {
    if queuesDraft {
      guard canQueueDraft, localChat.queueMessage(visibleDraft, dismissed: dismissedInferences) else { return }
      draft = ""
      return
    }
    guard !localChat.isBusy, !screen.isBusy, !files.isWorking, !files.isPicking else {
      // A model being installed holds the panel's question; its details show the progress.
      if localChat.modelOperation?.blocksChat == true { shell.revealSelectionProblem() }
      return
    }
    // A typed /screen captures first; the send that follows the capture
    // finishes it, so an earlier problem doesn't reopen the details meanwhile.
    var finishesSend = true
    defer { if finishesSend { finishSendFromPanel() } }
    let originalDraft = draft
    lastAttempt = currentAttempt
    let submission = ComposerSubmission.plan(composerIntent(recognizesCommands: recognizesCommands), hasFileSelection: files.selection != nil,
                                             hasScreenshot: screen.isEnabled, canSubmit: canSubmit)
    messages.withdraw([ComposerSubmission.needsPromptMessage, ComposerSubmission.nothingToFindMessage,
                       ComposerSubmission.attachWhileBusyMessage])
    switch submission {
    case .none:
      return
    case .fileConflict:
      files.error = ComposerSubmission.fileConflictMessage
    case .files(let prompt):
      localChat.submitFiles(prompt, mode: shell.selectedMode, cloudProvider: cloudSettings.preferredProvider,
        cloudModelID: cloudSettings.preferredModelID) {
          acceptDraft(originalDraft)
        }
    case .messagesConflict:
      messages.report(ComposerSubmission.messagesConflictMessage)
    case .nothingToFind:
      messages.report(ComposerSubmission.nothingToFindMessage)
    case .needsPrompt:
      messages.report(ComposerSubmission.needsPromptMessage)
    case .mapsConflict:
      messages.report(ComposerSubmission.mapsConflictMessage)
    case .messages(let prompt):
      submitMessages(prompt)
    case .captureScreen:
      finishesSend = false
      Task {
        let automaticPrompt = await screen.capture(submittedCommand: true)
        shell.isComposerFocused = true
        if automaticPrompt != nil { submitAgain(false) }
      }
    case .screenAttachment:
      if let attachment = screen.attachment { submitScreenAttachment(attachment, recognizesCommands: recognizesCommands) }
    case .chat(let prompt, let searchEnabled):
      submitChat(prompt, searchEnabled: searchEnabled) {
        acceptDraft(originalDraft)
      }
      rememberSentDraft(originalDraft)
    case .compact:
      draft = ""
      if let route = sendPlanner.compactRoute() { Task { await localChat.compactNow(route: route) } }
    }
  }

  /// Sends a chat message on the selected route. The resolved draft already
  /// decided search, including a dismissed search chip. `mode` sends this one message there instead.
  func submitChat(_ prompt: String, searchEnabled: Bool, on mode: ChatMode? = nil, onAccepted accepted: @escaping @MainActor () -> Void) {
    let plan = sendPlanner(on: mode).chat()
    if let notice = plan.notice { localChat.nextReplyNotice = notice }
    switch plan.send {
    case .native(let route):
      let typed = ComposerCommands((searchEnabled ? "/search " : "") + prompt)
      localChat.submitNative(prompt, route: route, plan: localChat.nativeToolPlan(for: typed), onAccepted: accepted)
    case .local:
      localChat.submit(prompt, searchEnabled: searchEnabled, onAccepted: accepted)
    case .cloud(let provider, let modelID):
      localChat.submitCloud(prompt, provider: provider, modelID: modelID, searchEnabled: searchEnabled,
                            onAccepted: accepted)
    case .auto(let cloud):
      localChat.submitAuto(prompt, cloud: cloud, searchEnabled: searchEnabled, onAccepted: accepted)
    }
  }

  /// Sends the question `questionID` again: as it was, searching if it did then, or as edited `text`,
  /// searching if that text would as a draft.
  func resend(from questionID: UUID, text: String?, on mode: ChatMode? = nil) {
    let editSearches = text.map { searches(edit: $0, of: questionID) }
    localChat.resend(fromUserMessage: questionID, text: text, send: { prompt, searchedBefore in
      submitChat(prompt, searchEnabled: editSearches ?? searchedBefore, on: mode, onAccepted: {})
    }, removed: { shell.expandedActivities.subtract($0) })
  }

  /// Search is all an edit takes from its wording: no chip shows what else was recognized. The draft's
  /// files, screenshot and dismissed chips aren't the edit's.
  func searches(edit text: String, of questionID: UUID) -> Bool {
    var context = intentContext(draft: text, hasFileSelection: false, hasScreenshot: false, dismissed: [])
    // The edit follows the turn before it, which later turns may have hidden from `previousTurnUsedMessages`.
    let previous = localChat.presentationMessages.prefix { $0.id != questionID }.last { $0.role == .user }
    if previous?.turnKind == .messages { context.previousTurnUsedMessages = true }
    return ComposerIntent.resolve(context).search
  }

  /// Sends a queued message as Send would have sent it as a draft, on the
  /// route selected now: its commands resolve now, and it never takes a
  /// screenshot or files, which belong to the field's draft. Anything that
  /// starts no request leaves it to the queue, which puts it back in front
  /// and waits.
  func sendQueuedMessage(_ message: QueuedMessage, onAccepted: @escaping @MainActor () -> Void) {
    guard !screen.isBusy, !files.isPicking else { return }
    let intent = ComposerIntent.resolve(intentContext(draft: message.text, hasFileSelection: false, hasScreenshot: false,
                                                      dismissed: message.dismissed))
    switch ComposerSubmission.plan(intent, hasFileSelection: false, hasScreenshot: false, canSubmit: canSubmit) {
    case .none, .captureScreen, .screenAttachment, .fileConflict, .files, .nothingToFind, .needsPrompt, .mapsConflict, .compact:
      return
    case .messagesConflict:
      messages.report(ComposerSubmission.messagesConflictMessage)
    case .messages(let prompt):
      // The one-time cloud disclosure is answered from the field, never for a message sent unseen.
      if !sendMessages(prompt, onAccepted: onAccepted) {
        messages.report(ComposerSubmission.queuedMessagesDisclosureMessage)
      }
    case .chat(let prompt, let searchEnabled):
      submitChat(prompt, searchEnabled: searchEnabled, onAccepted: onAccepted)
    }
  }

  /// A draft's message reached the chat. A question about a selection leaves a draft set aside for it.
  private func acceptDraft(_ sent: String) {
    draft = ComposerSubmission.draftAfterAcceptance(current: draft, sent: sent)
    if !localChat.isSelectionChat { screen.forgetHeldDraft() }
  }

  func submitMessages(_ prompt: String) {
    defer { finishSendFromPanel() }
    let originalDraft = draft
    if !sendMessages(prompt, onAccepted: { acceptDraft(originalDraft) }) {
      messages.requestDisclosure(for: cloudSettings.preferredProvider, prompt: prompt)
    }
  }

  /// Sends a Messages request on the selected route. False, with nothing sent, while the one-time
  /// notice about the cloud provider is still to be answered.
  private func sendMessages(_ prompt: String, onAccepted: @escaping @MainActor () -> Void) -> Bool {
    let route = sendPlanner.messagesRoute()
    guard !ComposerSubmission.asksMessagesCloudNotice(mode: shell.selectedMode, nativeRoute: route,
                                                      hasDisclosed: messages.hasDisclosed(cloudSettings.preferredProvider)) else { return false }
    if let route {
      // The permission card asks before any chat is read, so the one-time notice isn't needed.
      localChat.submitNative(prompt, route: route, plan: localChat.nativeToolPlan(for: ComposerCommands("/messages " + prompt)),
                             onAccepted: onAccepted)
    } else {
      localChat.submitMessages(prompt, mode: shell.selectedMode, cloudProvider: cloudSettings.preferredProvider,
                               cloudModelID: cloudSettings.preferredModelID, onAccepted: onAccepted)
    }
    return true
  }

  private func submitScreenAttachment(_ attachment: ScreenAttachment, recognizesCommands: Bool) {
    let originalDraft = draft
    let intent = composerIntent(recognizesCommands: recognizesCommands)
    guard intent.hasPrompt else { return }
    let prompt = intent.submissionPrompt
    let searchEnabled = localChat.shouldSearch(prompt, explicitlyEnabled: intent.search)
    let plan = sendPlanner.screen(SendPlanner.Screenshot(
      prompt: prompt, searchEnabled: searchEnabled,
      ocr: ScreenOCRResult(text: attachment.ocrText, confidence: attachment.ocrConfidence),
      contextMessages: localChat.autoRoutingContextMessages, summary: localChat.appliedSummary.map(ChatCompactor.rendered),
      allowsCloudScreenshots: screenSettings.allowCloudScreenshots,
      hasExplainedCloudPermission: screenSettings.hasExplainedCloudPermission,
      autoMayUse: localChat.autoMayUse, filesStay: localChat.localFilesStay))
    guard case .send(let decision, let mode, let notice) = plan else {
      if case .refused(let reason) = plan { screen.error = reason }
      return
    }
    screen.updateDecision(decision)
    screen.error = nil
    switch decision {
    case .needsCloudPermission:
      reviewScreenPermission(recognizesCommands: recognizesCommands)
    case .blocked(let reason):
      screen.error = reason
    case .text, .vision:
      if let notice { localChat.nextReplyNotice = notice }
      localChat.submitScreen(prompt, attachment: attachment, decision: decision, selectedMode: mode,
        searchEnabled: searchEnabled,
        cloudUploadAllowed: { screenSettings.sendsPicturesToCloud }) {
          acceptDraft(originalDraft)
          if screen.attachment?.id == attachment.id { screen.removeAttachment() }
          shell.isComposerFocused = true
        }
      rememberSentDraft(originalDraft)
    }
  }

  /// After a send from the selection panel. A question whose request started
  /// moves its chat to the window's own layout before any reply, as ⌘O does:
  /// into Recents, or kept temporary when "Keep selection chats private" is
  /// on. A send that started none stays in the panel, and opens its details
  /// on whatever stopped it, every time, so a repeated send never looks like
  /// it did nothing. One waiting on a question opens them on its card.
  private func finishSendFromPanel() {
    guard shell.isSelectionComposer else { return }
    if localChat.activeRequest != nil {
      NotificationCenter.default.post(name: .selectionChatOpenInWindowRequested, object: nil)
      return
    }
    guard screenUploadConsent == nil else { return }
    if messages.cloudDisclosure != nil { shell.revealSelectionProblem(); return }
    var failed = false
    if case .failed = localChat.state { failed = true }
    // A question typed with no model ready sends nothing, so the details say what's missing.
    let isBlocked = !canSubmit && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if failed || isBlocked || localChat.autoRouteDecision?.limitation != nil || screen.error != nil || files.error != nil
        || messages.issue != nil {
      shell.revealSelectionProblem()
    }
  }

  func sendDraftHere() {
    guard let message = draftChatMessage else { return }
    let sent = draft
    lastAttempt = currentAttempt
    submitChat(message.prompt, searchEnabled: message.searches, on: .local) { acceptDraft(sent) }
    rememberSentDraft(sent)
    finishSendFromPanel()
  }

  /// The draft as a plain chat message, or nil when it needs its own route, as files and screenshots do.
  var draftChatMessage: (prompt: String, searches: Bool)? {
    guard files.selection == nil, screen.attachment == nil,
          case .chat(let prompt, let searches) = ComposerSubmission.plan(composerIntent, hasFileSelection: false,
            hasScreenshot: false, canSubmit: true) else { return nil }
    return (prompt, searches)
  }

  /// The field's draft was just sent and its message waits to be accepted.
  /// Anything typed since replaces it, and stays once the message is accepted.
  var isDraftSent: Bool {
    guard let sentDraft, let pending = localChat.pendingUserMessage else { return false }
    return pending.id == sentDraft.messageID && sentDraft.text == screen.draft
  }

  /// The draft the field shows: blank for one already sent.
  var visibleDraft: String { isDraftSent ? "" : draft }

  /// Remembers a draft just sent while its message waits to be accepted.
  private func rememberSentDraft(_ text: String) {
    sentDraft = localChat.pendingUserMessage.map { (text, $0.id) }
  }

  /// Send and Return queue the draft instead of sending it: a reply is
  /// running, or queued messages are on their way. Never in the compact panel.
  private var queuesDraft: Bool {
    !shell.isSelectionComposer
      && (localChat.activeRequest != nil || (!localChat.messageQueue.isEmpty && !localChat.messageQueue.isHeld))
  }

  /// A draft with a screenshot or files stays in the field with them: only text is queued.
  var canQueueDraft: Bool {
    queuesDraft && composerCanType()
      && ComposerSubmission.canQueue(visibleDraft, in: localChat.messageQueue,
                                     hasAttachments: screen.attachment != nil || files.selection != nil)
  }

  /// What the composer's chips and Send both resolve, so they agree.
  private var composerIntentContext: ComposerIntent.Context {
    intentContext(draft: draft, hasFileSelection: files.selection != nil, hasScreenshot: screen.isEnabled,
                  dismissed: dismissedInferences)
  }

  private func intentContext(draft: String, hasFileSelection: Bool, hasScreenshot: Bool,
                             dismissed: Set<SlashCommand>) -> ComposerIntent.Context {
    var context = ComposerIntent.Context(
      draft: draft, hasSelection: hasSelectedText,
      hasFileSelection: hasFileSelection, hasScreenshot: hasScreenshot,
      previousTurnUsedMessages: localChat.previousTurnUsedMessages,
      searchesAutomatically: searchSettings.automaticallySearch, dismissed: dismissed)
    context.nativeTools = composerChoosesTools
    return context
  }

  /// The selected mode's model chooses its own tools (F32), so the composer recognizes nothing.
  private var composerChoosesTools: Bool {
    localChat.nativeToolsEnabled && NativeTools.isCapable(mode: shell.selectedMode, localModel: localChat.installedModel,
      cloudProvider: cloudSettings.preferredProvider, cloudModelID: cloudSettings.preferredModelID)
  }

  /// Where a send goes, from what's selected and connected now.
  private var sendPlanner: SendPlanner { sendPlanner(on: nil) }

  private func sendPlanner(on mode: ChatMode?) -> SendPlanner {
    SendPlanner(mode: mode ?? shell.selectedMode, localModel: localChat.installedModel, provider: cloudSettings.preferredProvider,
                modelID: cloudSettings.preferredModelID, isOffline: connectivity.isOffline,
                nativeToolsEnabled: localChat.nativeToolsEnabled, isCloudConfigured: { cloudSettings.isConfigured },
                autoCloud: { cloudSettings.autoCloudConfiguration() },
                freeModelsOutNotice: { cloudSettings.freeModelsOutNotice() }, modelName: { cloudSettings.modelName($0) })
  }

  var composerIntent: ComposerIntent { composerIntent(recognizesCommands: true) }

  /// `recognizesCommands` is false for the request a typed `/screen` or `/snapshot`
  /// sends after its capture: captures run only their typed commands.
  private func composerIntent(recognizesCommands: Bool) -> ComposerIntent {
    ComposerIntent.resolve(composerIntentContext.recognizingCommands(recognizesCommands))
  }

  var hasSelectedText: Bool { localChat.attachedContexts.contains { $0.kind == .selectedText } }

  var canSubmit: Bool {
    ComposerSubmission.canSubmit(mode: shell.selectedMode, hasLocalModel: localChat.installedModel != nil,
      isCloudConfigured: cloudSettings.isConfigured, hasAutoCloud: cloudSettings.autoCloudConfiguration() != nil, isBusy: localChat.isBusy)
  }

  static let screenshotKeptMessage = "Screenshot kept on this Mac. Use a local vision model, or let cloud models see pictures in Settings → Privacy."

  func reviewScreenPermission(recognizesCommands: Bool = true) {
    guard shell.selectedMode != .local, let attachment = screen.attachment else { return }
    shell.isSelectionDetailsPresented = false
    screenUploadConsent = ScreenUploadConsent(attachment: attachment, provider: cloudSettings.preferredProvider,
                                              recognizesCommands: recognizesCommands)
  }

  func answerScreenPermission(_ consent: ScreenUploadConsent, allow: Bool) {
    screenUploadConsent = nil
    // A replaced draft or destination must not inherit an unseen image's approval.
    guard screen.attachment?.id == consent.attachment.id,
          cloudSettings.preferredProvider == consent.provider, shell.selectedMode != .local else { return }
    screenSettings.answerCloudPermission(allow: allow)
    if allow {
      // Recheck the current route and permission before sending pixels.
      submitAgain(consent.recognizesCommands)
    } else {
      screen.error = Self.screenshotKeptMessage
    }
  }
}
