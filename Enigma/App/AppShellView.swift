import AppKit
import Combine
import SwiftUI

struct AppShellView: View {
  @ObservedObject private var welcomeSetup: WelcomeSetup
  /// The hands-on tour in the main window.
  @ObservedObject private var guidedTour = GuidedTour.shared
  @ObservedObject private var whatsNew: WhatsNew
  @ObservedObject private var updater: AppUpdater
  /// System, Paper, or Ink.
  @ObservedObject private var appearance: EnigmaAppearancePreference
  /// The window's character: on the welcome, then on the main page. Owned
  /// here but not observed: the stage redraws it, and nothing here reads it.
  @State private var character: EnigmaCharacterController
  @ObservedObject private var selectionAccess: SelectionAccessibilityAccess
  @ObservedObject private var shortcuts = ShortcutStore.shared
  @ObservedObject private var selectionContext: SelectionContextService
  @ObservedObject private var cloudSettings: CloudSettingsModel
  @StateObject private var localChat: LocalChatViewModel
  @ObservedObject private var modelAdvisor: LocalModelAdvisor
  @ObservedObject private var files: FileModeCoordinator
  @ObservedObject private var messages: MessagesCoordinator
  @ObservedObject private var toolPermissions: ToolPermissionCoordinator
  @ObservedObject private var saves: SaveService
  /// Whether a selection chat stays private when opened in the window.
  @ObservedObject private var selectionEditing: SelectionEditingSettings
  @State private var isFileCloudConsentPresented = false
  /// Files or an image are dragged over the window or panel (F4).
  @State private var isDropTargeted = false
  /// Permissions an update cleared, for its one-time card.
  @State private var permissionsAgain: [MacPermission] = []
  @StateObject private var screen: ScreenComposerCoordinator
  @ObservedObject private var screenSettings: ScreenSettings
  @ObservedObject private var connectivity = ScreenConnectivity.shared
  @State private var screenUploadConsent: ScreenUploadConsent?
  private var draft: String {
    get { screen.draft }
    nonmutating set { screen.draft = newValue }
  }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The reply ⇧⌘C copied last, whose Copy button shows the tick.
  @State private var copiedReply: CopiedReply?
  /// A sent message is open in its editor.
  @State private var isEditingMessage = false
  /// A tour stop chosen in Help, until the sheet has closed.
  @State private var requestedStop: GuidedTour.Stop?
  /// The chat and mode a stop from Help was opened in.
  @State private var beforeStop: (session: UUID?, mode: ChatMode)?
  @State private var editedRevisions: Set<UUID> = []
  @Environment(\.enigmaPasteboard) private var pasteboard
  @ShortcutKeys(.panel(.stopStreaming)) private var stopKeys
  @ShortcutKeys(.panel(.openInWindow)) private var openInWindowKeys
  @ObservedObject private var searchSettings: WebSearchSettings
  @State private var chatToDelete: ChatHistoryRow?
  @ObservedObject private var startPreferences: StartPreferences
  @State private var shell: ShellPresentation
  /// Text the composer's `/` button or a command example types into the field.
  @State private var composerInsertion: SlashCommandInsertion?
  /// The compact panel sits too low on its screen for lists and menus to open
  /// under it, so they open above its input.
  @State private var compactOpensOverlaysAbove = false
  @AppStorage(ComposerIntent.inferCommandsKey, store: EnigmaStorage.defaults) private var infersCommands = ComposerIntent.infersCommandsByDefault
  /// Recognized commands turned off for the current draft. Cleared when the draft empties.
  @State private var dismissedInferences: Set<SlashCommand> = []
  /// **Sign in…** on the empty page's question was pressed, no provider is connected yet, and nothing
  /// else was chosen since.
  @State private var choseProvider = false
  /// The draft as it was sent, and the pending message it became: while that
  /// message waits to be accepted, the field shows blank for the draft, but
  /// keeps anything typed meanwhile.
  @State private var sentDraft: (text: String, messageID: UUID)?
  /// What the composer last tried to send. A failure's card sends only that again.
  @State private var lastAttempt: DraftAttempt?

  private struct DraftAttempt: Equatable {
    let text: String
    let screenshot: ScreenAttachment?
    let files: WorkspaceSelection?
    let contexts: [UUID]

    static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.text == rhs.text && lhs.screenshot?.id == rhs.screenshot?.id && lhs.files == rhs.files && lhs.contexts == rhs.contexts
    }
  }

  /// The accounts, models and saved settings have no defaults, so a test cannot reach the app's own
  /// by leaving one out.
  init(
    localEngine: (any LocalModelEngine)? = nil,
    cloudSettings: CloudSettingsModel,
    cloudProviders: CloudProviderRegistry = .live,
    localChat: LocalChatViewModel? = nil,
    screen: ScreenComposerCoordinator = ScreenComposerCoordinator(),
    screenSettings: ScreenSettings = .shared,
    modelAdvisor: LocalModelAdvisor,
    searchSettings: WebSearchSettings,
    startPreferences: StartPreferences,
    welcomeSetup: WelcomeSetup,
    whatsNew: WhatsNew = .shared,
    updater: AppUpdater = .shared,
    appearance: EnigmaAppearancePreference = .shared,
    character: EnigmaCharacterController? = nil,
    selectionAccess: SelectionAccessibilityAccess = .shared,
    selectionContext: SelectionContextService = .shared
  ) {
    self.selectionAccess = selectionAccess
    self.selectionContext = selectionContext
    self.cloudSettings = cloudSettings
    self.modelAdvisor = modelAdvisor
    self.searchSettings = searchSettings
    self.screenSettings = screenSettings
    self.welcomeSetup = welcomeSetup
    self.whatsNew = whatsNew
    self.updater = updater
    self.appearance = appearance
    self.startPreferences = startPreferences
    _shell = State(initialValue: ShellPresentation(mode: startPreferences.mode, showsSidebar: startPreferences.showsSidebar))
    _character = State(initialValue: character ?? EnigmaCharacterController())
    _screen = StateObject(wrappedValue: screen)
    let chat = localChat ?? localEngine.map { LocalChatViewModel(engine: $0, cloudProviders: cloudProviders) } ?? .shared
    _localChat = StateObject(wrappedValue: chat)
    self.files = chat.files
    self.messages = chat.appleMessages
    self.toolPermissions = chat.toolPermissions
    self.saves = chat.saves
    self.selectionEditing = chat.selectionEditingSettings
  }

  /// Notices and cards over the composer, as opaque cards. The compact panel's
  /// details leave out the screenshot that sits under its input, so the
  /// screenshot's consent sheet has one home.
  /// `showsStatus` is for a page too short for its header, which says it otherwise.
  private func composerAccessories(showsScreenshot: Bool = true, showsStatus: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      // The empty page shows the status under its greeting instead. The panel has no page.
      if showsStatus || !isChatEmpty || shell.isSelectionComposer, let status = routeStatusSummary {
        EnigmaRouteStatusLine(status: status, isActionEnabled: !localChat.isBusy,
                              performAction: performRouteAction)
          .transition(.opacity)
      }
      if let failure = shownFailure, !isFailureInReply {
        EnigmaFailureCard(failure: failure, slot: failureSlot, isEnabled: canAnswerFailure, answer: answerFailure)
          .transition(askTransition)
      }
      if let notice = localChat.contextNotice {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          EnigmaChatNote(notice)
          if notice.hasPrefix(SensitiveTools.off) && shell.selectedMode != .cloud {
            Button(cloudSettings.isConfigured ? "Switch to Cloud" : "Open Settings", action: switchToCloud)
              .enigmaButtonStyle(.text)
              .disabled(localChat.isBusy)
              .accessibilityLabel(cloudSettings.isConfigured ? "Switch to Cloud" : "Open Cloud settings")
              .enigmaTestMarker("Switch to Cloud")
          }
        }
        .transition(.opacity)
      }
      if let held = screen.heldDraft, !guidedTour.isActive {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          EnigmaChatNote(held.text.isEmpty ? "Your screenshot was set aside." : "Your unsent message was set aside.")
          Button("Restore draft") {
            screen.restoreHeldDraft()
            shell.isComposerFocused = true
          }
          .enigmaButtonStyle(.text)
          .disabled(screen.isBusy)
          .enigmaTestMarker("Restore draft")
        }
        .transition(.opacity)
      }
      if let decision = localChat.screenRouteDecision {
        EnigmaChatNote(decision.status + (decision.sendsImage ? "" : " · Image not sent"), isLive: localChat.activeRequest != nil)
      }
      // A private selection chat in the window says it's temporary for as long
      // as it's open, where the panel's chat says it: in the panel, its hint row.
      if localChat.isTemporaryChat && !shell.isSelectionComposer {
        EnigmaChatNote(CompactPanelHints.temporaryTag)
          .enigmaTestMarker("Window tag \(CompactPanelHints.temporaryTag)")
      }
      // The selection's chat, in the panel or kept in the window, needs
      // Accessibility to replace the selection.
      // Not in the tour's demo chat, which never needs it.
      if !selectionAccess.isGranted && localChat.isSelectionChat && !guidedTour.isActive {
        AccessibilityNeededCard(appName: SelectionAccessibilityAccess.appName) { selectionAccess.requestAccess() }
      }
      // Above the selection, so its button is in view: the panel's details scroll.
      if let error = screen.error {
        ScreenErrorCard(error: error, permission: screen.permissionProblem) {
          MacPermissionRows.openScreenSettings()
        } reopen: {
          // Asks first when that would lose a message, a reply or a download.
          var work = ChatReturnState.unfinishedWork(chat: localChat, screen: screen)
          if isEditingMessage { work.hasUnsentMessage = true }
          if work.confirmsRestart(forUpdate: false) { AppRelaunch.restart() }
        }
      }
      if let notice = selectionContext.notice, localChat.isSelectionChat {
        EnigmaChatNote(notice, mark: .attention)
      }
      if showsScreenshot, let attachment = screen.attachment, localChat.pendingUserMessage == nil {
        screenshotAttachment(attachment)
      }
      if asksAboutUploads {
        ScreenUploadsOffCard(recipient: cloudSettings.preferredProvider.recipientName, review: { reviewScreenPermission() },
                             openSettings: openScreenPage)
      }
      askCards
      if let issue = messages.issue {
        MessagesIssueCard(issue: issue, openSettings: messages.openPrivacySettings) { messages.issue = nil }
      }
      if files.selection != nil || files.error != nil || files.protectedWrite != nil {
        FileAttachmentCard(files: files, access: fileAccess, isCloud: shell.selectedMode == .cloud,
          isBusy: localChat.isBusy, blockedModelName: shell.selectedMode == .cloud ? nil
            : localChat.installedModel.flatMap { $0.allowsSensitiveTools ? nil : $0.displayName },
          useCodex: { isFileCloudConsentPresented = true })
      }
      if let codexQuestion {
        CodexFilesCard(files: codexQuestion.attachments.map(\.name), slot: askSlot, answer: answerCodexConsent)
          .transition(askTransition)
      }
      if let confirmation = files.confirmation {
        FileConfirmationCard(confirmation: confirmation) { files.answerConfirmation($0, to: confirmation) }
          .id(confirmation.path)
          .transition(askTransition)
      }
      FileChangeSummary(files: files, isBusy: localChat.isBusy)
    }
    // Notices fade in and out; Reduce Motion keeps them still.
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: localChat.contextNotice)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: routeStatusSummary == nil)
    .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 1), value: openAsk)
  }

  /// The cards that wait for an answer about Messages or a look-up, one at a time.
  @ViewBuilder private var askCards: some View {
    if let provider = messages.cloudDisclosure {
      MessagesFirstUseCard(provider: provider, slot: askSlot) { answerDisclosure($0, to: provider) }
        .id(provider)
        .transition(askTransition)
    }
    if let choice = messages.pendingChoice {
      MessagesRecipientCard(choice: choice, slot: askSlot, takesFocus: draft.isEmpty) {
        if messages.pick($0, for: choice.id) { shell.isComposerFocused = true }
      }
        .id(choice.id)
        .transition(askTransition)
    }
    if let approval = messages.pendingSend {
      MessagesSendApprovalCard(approval: approval, slot: askSlot) { messages.answer($0, to: approval.id) }
        .id(approval.id)
        .transition(askTransition)
    }
    if let request = toolPermissions.pending {
      ToolPermissionCard(request: request, localModel: localChat.installedModel?.displayName, slot: askSlot) {
        toolPermissions.answer($0, to: request.id)
      }
      .id(request.id)
      .transition(askTransition)
    }
    if let approval = saves.approval {
      SaveApprovalCard(approval: approval, slot: askSlot) { saves.answer($0, to: approval.id) }
        .id(approval.id)
        .transition(askTransition)
    }
  }

  /// It rises 6 pt as it fades in, and only fades away.
  private var askTransition: AnyTransition {
    .asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)),
                removal: .opacity.animation(.easeOut(duration: 0.12)))
  }

  /// The last request's failure, with the answers that would do something now.
  private var shownFailure: ReplyFailure? {
    guard !guidedTour.isActive, let failure = localChat.failure else { return nil }
    var shown = failure
    shown.answers = failure.answers.filter { offers($0, for: failure) }
    if !shown.answers.contains(where: { [.tryAgain, .onThisMac].contains($0) }), shown.note?.hasSuffix(ReplyFailure.removesLater) == true {
      let rest = shown.note?.dropLast(ReplyFailure.removesLater.count).trimmingCharacters(in: .whitespaces)
      shown.note = rest?.isEmpty == false ? rest : nil
    }
    return shown
  }

  private var currentAttempt: DraftAttempt {
    DraftAttempt(text: draft, screenshot: screen.attachment, files: files.selection, contexts: localChat.attachedContexts.map(\.id))
  }

  /// Something else is in the composer than the message that failed, which is put within reach again.
  private func holdFailedDraft() {
    guard localChat.failure?.isDraft == true, !guidedTour.isActive, let lastAttempt, lastAttempt.text != draft else { return }
    screen.holdFailed(lastAttempt.text, attachment: lastAttempt.screenshot)
  }

  private func offers(_ answer: ReplyFailure.Answer, for failure: ReplyFailure) -> Bool {
    switch answer {
    case .onThisMac:
      guard localChat.installedModel != nil, shell.selectedMode != .local, localChat.messageQueue.isEmpty else { return false }
      return failure.questionID.map(canResend) ?? (failure.isDraft && lastAttempt == currentAttempt && draftChatMessage != nil)
    case .tryAgain:
      if let question = failure.questionID { return canResend(question) && canRegenerate }
      // What failed here isn't sent to the cloud because the mode has changed or the network is back.
      return failure.isDraft && lastAttempt == currentAttempt && canSendDraft && localChat.messageQueue.isEmpty
        && (!failure.ranHere || shell.selectedMode == .local || draftChatMessage != nil)
    case .continueWithLocal: return localChat.installedModel != nil && shell.selectedMode != .local
    // The panel's chat has its own way to start again.
    case .newChat: return !shell.isSelectionComposer
    case .openSettings, .openModelSettings, .openSearchSettings, .openPermissions, .chooseModel: return true
    }
  }

  private func canResend(_ question: UUID) -> Bool {
    conversationTranscript.rows.contains { if case .reply(let reply) = $0 { reply.regeneratesFrom == question } else { false } }
  }

  /// The draft as a plain chat message, or nil when it needs its own route, as files and screenshots do.
  private var draftChatMessage: (prompt: String, searches: Bool)? {
    guard files.selection == nil, screen.attachment == nil,
          case .chat(let prompt, let searches) = ComposerSubmission.plan(composerIntent, hasFileSelection: false,
            hasScreenshot: false, canSubmit: true) else { return nil }
    return (prompt, searches)
  }

  private var canAnswerFailure: Bool {
    !localChat.isBusy && !screen.isBusy && !files.isWorking && !files.isPicking && !asksBeforeSending
  }

  /// The failure's card is in the reply that failed. The panel shows no replies.
  private var isFailureInReply: Bool {
    guard !shell.isSelectionComposer, let id = localChat.failure?.replyID else { return false }
    return localChat.presentationMessages.contains { $0.id == id }
  }

  /// Where the character stands on a failure's card. Beside a reply with no text it is already there.
  private var failureSlot: EnigmaCharacterSlotID? {
    guard shownFailure != nil, !isCharacterAsking, askSlot != nil else { return nil }
    if isFailureInReply, let last = localChat.presentationMessages.last, last.id == localChat.failure?.replyID,
       last.content.allSatisfy(\.isWhitespace) { return nil }
    return MainWindowCharacter.failureSlot
  }

  private func answerFailure(_ answer: ReplyFailure.Answer) {
    guard canAnswerFailure, let failure = shownFailure, failure.answers.contains(answer) else { return }
    switch answer {
    case .onThisMac:
      if let question = failure.questionID {
        resend(from: question, text: nil, on: .local)
      } else {
        sendDraftHere()
      }
    case .tryAgain:
      // What failed on this Mac is tried on this Mac, whatever the mode is.
      if let question = failure.questionID {
        resend(from: question, text: nil, on: failure.ranHere ? .local : nil)
      } else if failure.ranHere, draftChatMessage != nil {
        sendDraftHere()
      } else {
        submitDraft()
      }
    case .openSettings: performRouteAction(.openSettings)
    case .openModelSettings: performRouteAction(.openModelSettings)
    case .openSearchSettings:
      shell.prepareForSettings()
      NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.search)
    case .openPermissions:
      shell.prepareForSettings()
      NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.permissions)
    case .chooseModel: performRouteAction(.chooseModel)
    case .newChat: NotificationCenter.default.post(name: .newChatRequested, object: nil)
    case .continueWithLocal:
      shell.selectedMode = .local
      localChat.dismissFailure()
      shell.isComposerFocused = true
    }
  }

  private func sendDraftHere() {
    guard let message = draftChatMessage else { return }
    let sent = draft
    lastAttempt = currentAttempt
    submitChat(message.prompt, searchEnabled: message.searches, on: .local) { acceptDraft(sent) }
    rememberSentDraft(sent)
    finishSendFromPanel()
  }

  /// What the open card asks, for its motion and VoiceOver. Nil when nothing waits.
  private var openAsk: EnigmaAsk? {
    if let confirmation = files.confirmation { return FileConfirmationCard.ask(confirmation) }
    if let choice = messages.pendingChoice { return MessagesRecipientCard.ask(choice) }
    if let approval = messages.pendingSend { return MessagesSendApprovalCard.ask(approval) }
    if let request = toolPermissions.pending { return request.ask }
    if let approval = saves.approval { return SaveApprovalCard.ask(approval) }
    if let provider = messages.cloudDisclosure { return MessagesFirstUseCard.ask(provider) }
    if let codexQuestion { return CodexFilesCard.ask(codexQuestion.attachments.map(\.name)) }
    return nil
  }

  /// The files Codex is being asked about, while that question is open.
  private var codexQuestion: WorkspaceSelection? { isFileCloudConsentPresented ? files.codexSelection : nil }

  /// Where the character stands on a card. In the panel it stays beside the field, above the card, and
  /// in the tour it can be standing on the tour's own.
  private var askSlot: EnigmaCharacterSlotID? {
    shell.isSelectionComposer || (guidedTour.isActive && guidedTour.characterOnCard) ? nil : MainWindowCharacter.askSlot
  }

  /// A card the character asks from is open.
  private var isCharacterAsking: Bool {
    messages.pendingChoice != nil || messages.pendingSend != nil || toolPermissions.pending != nil || saves.approval != nil || asksBeforeSending
  }

  /// A card asks about the draft before it is sent, so the draft waits as it is.
  private var asksBeforeSending: Bool {
    messages.cloudDisclosure != nil || codexQuestion != nil
  }

  private func answerDisclosure(_ allowed: Bool, to provider: CloudProviderID) {
    let prompt = messages.answerDisclosure(allow: allowed, to: provider)
    if messages.cloudDisclosure == nil { shell.isComposerFocused = true }
    if let prompt { submitMessages(prompt) }
  }

  private func answerCodexConsent(_ allowed: Bool) {
    isFileCloudConsentPresented = false
    shell.isComposerFocused = true
    guard allowed else { return }
    cloudSettings.preferredProvider = .chatGPT
    shell.selectedMode = .cloud
    if let handoff = files.prepareProtectedCloudDraft() {
      cloudSettings.useChatGPTModelFromFileMode(handoff.modelID)
      if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = handoff.prompt }
    }
  }

  /// Closes a card about a draft that is no longer the one it asked about.
  private func withdrawDraftQuestions() {
    messages.withdrawDisclosure()
    isFileCloudConsentPresented = false
  }

  /// Where the attached picture would go on the mode picked now.
  private var screenshotPlace: ScreenAttachmentPlace {
    let mode = shell.selectedMode
    let canUseCloud = mode == .cloud ? cloudSettings.hasCloudAccess(for: cloudSettings.preferredProvider)
      : mode == .auto && autoCloudConfiguration != nil
    return .make(mode: mode, hasLocalModel: localChat.installedModel != nil, searches: composerIntent.search,
                 recipient: canUseCloud ? cloudSettings.preferredProvider.recipientName : nil,
                 sendsPictures: screenSettings.allowCloudScreenshots && screenSettings.hasExplainedCloudPermission
                   && (mode == .auto || CloudModelCapabilities.takesImages(provider: cloudSettings.preferredProvider,
                                                                           modelID: cloudSettings.preferredModelID)))
  }

  /// The attached screenshot, with the consent sheet that asks before a cloud
  /// model sees it.
  private func screenshotAttachment(_ attachment: ScreenAttachment) -> some View {
    ScreenAttachmentCard(attachment: attachment, place: screenshotPlace, isBusy: localChat.isBusy || screen.isBusy,
      remove: screen.removeAttachment, retake: captureScreen)
      .sheet(item: $screenUploadConsent, onDismiss: { shell.isComposerFocused = !localChat.isBusy }) { consent in
        ScreenUploadConsentView(consent: consent,
          allow: { answerScreenPermission(consent, allow: true) },
          decline: { answerScreenPermission(consent, allow: false) })
          .enigmaTheme(appearance.appearance)
      }
  }

  // Keep these modifier groups separate so Swift can type-check each expression.
  /// The compact selection panel, or the window frame with the sidebar and main page.
  @ViewBuilder private var windowFrame: some View {
    if shell.isSelectionComposer {
      compactPanel.allowsHitTesting(!guidedTour.isActive)
    } else {
      shellLayout
    }
  }

  /// The window's corners. The compact panel draws its own.
  private var windowShape: AnyShape {
    shell.isSelectionComposer ? AnyShape(Rectangle())
      : AnyShape(RoundedRectangle(cornerRadius: EnigmaWindowChrome.cornerRadius, style: .continuous))
  }

  private var welcomeShell: some View {
    windowFrame
    // The tour's chat is a demo: it scrolls, but its controls take no clicks
    // and the composer shows what the tour types without taking typing of its own.
    .environment(\.enigmaTourDemo, guidedTour.isActive)
    .disabled(welcomeSetup.isPresented)
    .accessibilityHidden(welcomeSetup.isPresented)
    .overlay {
      ZStack {
        if welcomeSetup.isPresented {
          WelcomeSetupView(setup: welcomeSetup, character: character, advisor: modelAdvisor, chat: localChat,
            cloud: cloudSettings, search: searchSettings)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -12)))
        }
      }
      // Fading away while the window grows for the tour, the
      // welcome keeps its width, as the page under it does.
      .frame(width: guidedTour.pageWidth)
      .frame(maxWidth: .infinity, alignment: .leading)
      // The welcome fades away over the main page.
      .animation(reduceMotion ? .easeOut(duration: 0.2) : EnigmaMotion.screenChange.animation,
                 value: welcomeSetup.isPresented)
    }
    // The welcome stays inside the window's corners.
    .clipShape(windowShape)
    // The character's perch on the tour card, inside the stage.
    .overlayPreferenceValue(TourTargetAnchors.self) { anchors in
      if !shell.isSelectionComposer { GuidedTourPerch(tour: guidedTour, anchors: anchors) }
    }
    // One stage for the whole window, so the character can fall from the
    // welcome into the main page.
    // While the model picker is open its own mark asks, so there are never two.
    .enigmaCharacterStage(character, tracksPointer: false,
                          isAway: shell.isModePalettePresented && !shell.isSelectionComposer && !welcomeSetup.isPresented)
    // The tour and open menus draw above the character, so it never covers
    // their rows and buttons or takes their clicks. The tour's scrim stays
    // inside the window's corners.
    .overlayPreferenceValue(TourTargetAnchors.self) { anchors in
      ZStack {
        // While the window is the selection panel, the tour's card is in the pretend document.
        if guidedTour.isActive && !welcomeSetup.isPresented && !shell.isSelectionComposer {
          GuidedTourOverlay(tour: guidedTour, anchors: anchors, onAdvance: advanceTour, onFinish: finishGuidedTour)
            .transition(.opacity)
        }
      }
      // The tour fades in as the welcome fades away under it.
      .animation(reduceMotion ? .easeOut(duration: 0.2) : EnigmaMotion.screenChange.animation,
                 value: guidedTour.isActive)
    }
    // One menu host for the window, the compact panel, and the welcome,
    // above everything else in them. The window's controls are disabled
    // during the welcome and the tour, which closes their open menus.
    .enigmaMenuHost()
    // The character follows the pointer over the tour and open menus too.
    .enigmaCharacterPointer(character)
    // One theme for the window, its welcome, tour, menus, and character.
    .enigmaTheme(appearance.appearance)
  }

  private var commandObservedShell: some View {
    welcomeShell
    .onPreferenceChange(SelectionComposerHeight.self) { report in
      guard shell.isSelectionComposer, report.height > 0 else { return }
      NotificationCenter.default.post(name: .selectionComposerHeightChanged, object: report)
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionPanelRestored)) { _ in
      shell.leaveSelectionPanel()
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionPanelSettled)) { _ in
      shell.isSettlingIntoWindow = false
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionChatOpenedInWindow)) { _ in
      // The panel's chat is now the window's: the normal layout with the
      // sidebar as a new chat has it, in Recents and written once its first
      // question lands, unless "Keep selection chats private" is on.
      shell.openSelectionChatInWindow(showsSidebar: startPreferences.showsSidebar)
      // The tour's chats stay temporary, never in Recents.
      if !guidedTour.isActive, localChat.isSelectionChat { localChat.openTemporaryChatInWindow() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionPanelPlaced)) { notification in
      guard let roomBelow = notification.object as? CGFloat else { return }
      compactOpensOverlaysAbove = CompactPanelLayout.opensOverlaysAbove(roomBelow: roomBelow)
    }
    .onReceive(NotificationCenter.default.publisher(for: .sidebarToggleRequested)) { _ in
      guard !welcomeSetup.isPresented, !guidedTour.isActive else { return }
      // From the keyboard it's there at once; a click slides it.
      var atOnce = Transaction()
      atOnce.disablesAnimations = true
      withTransaction(atOnce) { shell.isSidebarVisible.toggle() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .fileModeRequested)) { _ in
      guard !welcomeSetup.isPresented, !guidedTour.isActive else { return }
      activateFileMode(from: .keyboard)
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionContextRequested)) { notification in
      guard !welcomeSetup.isPresented else { return }
      setDraftAside()
      shell.beginSelectionComposer(mode: startPreferences.mode, showsSidebar: startPreferences.showsSidebar)
      localChat.startTemporaryChat(context: notification.object as? ConversationContext)
    }
    .onReceive(NotificationCenter.default.publisher(for: .questionPanelRequested)) { notification in
      guard !welcomeSetup.isPresented else { return }
      beginQuestion(leavingChat: notification.object as? Bool ?? false)
    }
    .onReceive(NotificationCenter.default.publisher(for: .selectionNotCaptured)) { notification in
      guard !welcomeSetup.isPresented, let notice = notification.object as? String else { return }
      localChat.selectionNotCaptured(notice)
    }
    .onReceive(NotificationCenter.default.publisher(for: .newChatRequested)) { _ in
      guard !welcomeSetup.isPresented else { return }
      // ⌘N asks for a new chat, except where it's the stop's own step.
      if guidedTour.stop != .newChat { beforeStop = nil }
      setDraftAside()
      shell.startNewChat(mode: startPreferences.mode, showsSidebar: startPreferences.showsSidebar)
      localChat.newChat()
    }
    .onReceive(NotificationCenter.default.publisher(for: .modePaletteRequested)) { _ in
      guard !welcomeSetup.isPresented, !guidedTour.isActive else { return }
      shell.isModePalettePresented.toggle()
    }
    .onChange(of: shell.isModePalettePresented) { _, isOpen in
      if isOpen { Task { await cloudSettings.loadPickerModels() } }
    }
    .onReceive(NotificationCenter.default.publisher(for: .settingsRequested)) { _ in
      shell.isModePalettePresented = false
    }
  }

  private var observedShell: some View {
    commandObservedShell
    .onReceive(NotificationCenter.default.publisher(for: .panelPresented)) { _ in
      selectionAccess.refresh()
      Task { await modelAdvisor.refreshCatalog() }
      shell.isComposerFocused = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .panelHidden)) { _ in
      localChat.applicationBecameInactive()
      // An open menu or the details don't outlive the panel.
      shell.isModePalettePresented = false
      shell.isSelectionDetailsPresented = false
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      selectionAccess.refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
      localChat.applicationBecameInactive()
    }
    .onReceive(NotificationCenter.default.publisher(for: .stopStreamingRequested)) { _ in
      localChat.stopStreaming()
    }
    .onReceive(NotificationCenter.default.publisher(for: .copyReplyRequested)) { _ in copyNewestReply() }
    .onReceive(NotificationCenter.default.publisher(for: .regenerateReplyRequested)) { _ in regenerateNewestReply() }
    .onReceive(NotificationCenter.default.publisher(for: .recentChatCycleRequested)) { _ in
      guard !welcomeSetup.isPresented, !guidedTour.isActive else { return }
      // The panel stays while the chat can't switch, as when a request or the
      // file picker is running: its chat isn't left half in the window.
      let leavesPanel = shell.isSelectionComposer
      guard localChat.cycleRecentChat() else { return }
      shell.cycleRecentChat()
      if leavesPanel { NotificationCenter.default.post(name: .selectionPanelResetRequested, object: nil) }
    }
  }

  private var selectionObservedShell: some View {
    observedShell
    .onChange(of: localChat.state) { old, state in
      if case .failed = state { holdFailedDraft() }
      if shell.isSelectionComposer, case .failed = state { shell.revealSelectionProblem() }
      SpokenStatus.announce(SpokenStatus.reply(from: old, to: state,
        phase: localChat.presentationMessages.last?.activity?.phase, failure: localChat.failure))
    }
    // A request waits on these cards, wherever VoiceOver is.
    .onChange(of: openAsk) { _, ask in
      SpokenStatus.announce(messages.pendingSend.map(SpokenStatus.send) ?? ask?.spoken, isUrgent: true)
    }
    // Only on a change, never at launch, when the model arrives after the window (F27).
    .onChange(of: sensitiveToolsAllowed) { old, new in
      guard let allowed = SensitiveTools.change(from: old, to: new) else { return }
      localChat.noteSensitiveTools(allowed: allowed)
      if let notice = localChat.contextNotice { AccessibilityNotification.Announcement(notice).post() }
    }
    .onChange(of: cloudSettings.hasAnyCloudAccess) { _, connected in
      if connected { useConnectedProvider() }
    }
    // A mode or a model for this Mac chosen after **Sign in…** is the newer answer.
    .onChange(of: shell.selectedMode) { _, _ in choseProvider = false }
    .onChange(of: localChat.modelOperation != nil) { _, _ in choseProvider = false }
    .onChange(of: screenshotsMayGo) { _, may in
      // What these say is no longer so.
      if may, [ScreenRoutingPolicy.screenshotUploadDisabledMessage, Self.screenshotKeptMessage].contains(screen.error) { screen.error = nil }
    }
    .onChange(of: screen.error) { _, error in
      SpokenStatus.announce(error.map { ScreenErrorCard.spoken($0, permission: screen.permissionProblem) })
      if shell.isSelectionComposer, error != nil { shell.revealSelectionProblem() }
    }
    .onChange(of: files.error) { _, error in
      SpokenStatus.announce(error)
      if shell.isSelectionComposer, error != nil { shell.revealSelectionProblem() }
    }
    .onChange(of: messages.issue) { _, issue in
      SpokenStatus.announce(issue?.message)
      if shell.isSelectionComposer, issue != nil { shell.revealSelectionProblem() }
    }
  }

  /// The character's state and attention follow the window outside the welcome.
  private var characterObservedShell: some View {
    selectionObservedShell
    .onChange(of: mainCharacterState, initial: true) { _, state in
      guard !welcomeSetup.isPresented else { return }
      character.state = state
    }
    .onChange(of: windowCharacterCostume, initial: true) { _, costume in character.costume = costume }
    .onChange(of: isTypingInComposer) { _, typing in
      guard !welcomeSetup.isPresented else { return }
      character.attention = typing ? MainWindowCharacter.composerTarget : nil
    }
    .onChange(of: DraftQuestion(draft: screen.draft, isOpen: asksBeforeSending)) { old, new in
      // The field is held while a card asks about its draft, so this is a new chat or a restored draft.
      if old.isOpen, new.isOpen, old.draft != new.draft { withdrawDraftQuestions() }
    }
    // Its files were removed, so the next ones attached aren't what it asked about.
    .onChange(of: files.codexSelection == nil) { _, isGone in
      if isGone { isFileCloudConsentPresented = false }
    }
    // Nothing left to see: the last card was answered, or Accessibility is on now.
    .onChange(of: detailsHoldSomething) { _, holds in
      if !holds { shell.isSelectionDetailsPresented = false }
    }
    // In the panel the cards are in the details, and a question no one can see must not hold the field.
    .onChange(of: shell.isSelectionDetailsPresented) { _, isPresented in
      if !isPresented { withdrawDraftQuestions() }
    }
    .onChange(of: screen.draft) { old, new in
      // Sending or clearing the draft brings back dismissed recognized commands.
      if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !dismissedInferences.isEmpty {
        dismissedInferences = []
      }
      // A local model loads while the question is typed (F32).
      if !welcomeSetup.isPresented && !guidedTour.isActive {
        localChat.warmNativeTurn(draft: new, mode: shell.selectedMode, hasScreenshot: screen.attachment != nil)
      }
      // A nudge toward the composer for each keystroke that adds text.
      guard !welcomeSetup.isPresented, shell.isComposerFocused, new.count > old.count else { return }
      character.key(towards: MainWindowCharacter.composerTarget)
    }
    .onChange(of: CharacterPlacement(session: localChat.selectedSessionID, slot: windowCharacterSlot)) { old, new in
      // In the open chat it falls into the first reply and moves down to each
      // newer one. Opening another chat, saved or new, puts it there at once.
      guard !welcomeSetup.isPresented, old.slot != new.slot else { return }
      // To and from a question it always glides: a hop would be too playful for one.
      if [old.slot, new.slot].contains(where: { [MainWindowCharacter.askSlot, MainWindowCharacter.failureSlot].contains($0) }), old.session == new.session {
        character.move(to: new.slot, .glide)
        return
      }
      // It flies between the tour's stops, but moves into and out of
      // the selection panel the way it does outside the tour.
      let panelMove = old.slot == CompactPanelLayout.inputSlot || new.slot == CompactPanelLayout.inputSlot
      if !panelMove, guidedTour.isActive || old.slot == GuidedTourPerch.slot { character.move(to: new.slot, .fly); return }
      character.move(to: new.slot, ChatCharacterMove.transition(fromSession: old.session, toSession: new.session,
                                                                isResponding: localChat.activeRequest != nil))
    }
    .onChange(of: localChat.presentationMessages.last?.content.utf8.count) { _, _ in
      // One ripple per streamed update, while the character is in the chat to show it.
      guard !welcomeSetup.isPresented, localChat.state == .streaming, character.isPresent else { return }
      character.token()
    }
    .onAppear {
      settleCharacter(.instant)
    }
  }

  var body: some View {
    characterObservedShell
    // "Never use this site" on source rows, for the main window and the compact panel (spec §8).
    .environment(\.sourceBlocking, SourceBlocking(settings: searchSettings))
    // Drops on the window or panel outside the message field, which takes its own (F4).
    // shortcut: reads the system drag pasteboard (NSDraggingInfo's) so drops follow the field's
    // rules; move to NSItemProvider loading if SwiftUI ever stops using it.
    .onDrop(of: canAttach ? [.fileURL, .image] : [], isTargeted: $isDropTargeted) { _ in
      ComposerPasteboard.item(in: NSPasteboard(name: .drag)).map(attachDropped) ?? false
    }
    .environment(\.composerDrops, ComposerDrops(attach: { attachDropped($0) }, canAttach: { canAttach },
                                               targetChanged: { isDropTargeted = $0 }))
    .environment(\.composerDropTargeted, isDropTargeted)
    .sheet(isPresented: $modelAdvisor.isOnboardingPresented, onDismiss: { modelAdvisor.dismissOnboarding() }) {
      LocalModelOnboardingView(advisor: modelAdvisor, chat: localChat) {
        // Auto already prefers this Mac.
        if shell.selectedMode == .cloud { shell.selectedMode = .local }
      }
        .enigmaTheme(appearance.appearance)
    }
    .modifier(FileModeDialogs(files: files, reviewAppearance: appearance.appearance))
    .onChange(of: localChat.selectedSessionID) { _, _ in withdrawDraftQuestions() }
    .onChange(of: localChat.isBusy) { _, busy in
      if busy { withdrawDraftQuestions() }
      // A disabled TextField cannot take focus at first-token acceptance.
      // Restore its editor only after the owning request has finished. The
      // window's editor stays editable during a reply, and keeps focus,
      // unless the person has moved on to another field meanwhile.
      shell.requestBusyChanged(busy, composerStaysEditable: !shell.isSelectionComposer && composerCanType,
                               isFocusElsewhere: !shell.isSelectionComposer && ComposerFocus.isElsewhere)
      if !busy { messages.withdraw([ComposerSubmission.attachWhileBusyMessage]) }
      // Whatever held the chat has let go, such as the file picker: the
      // next queued message can go.
      if !busy { localChat.drainQueue() }
    }
    .onAppear {
      localChat.queuedMessageSender = { message, accepted in sendQueuedMessage(message, onAccepted: accepted) }
      localChat.cloudModelName = { [weak cloudSettings] in cloudSettings?.modelName($0) }
    }
    // The sender holds this view, which holds the chat: let go with the view.
    .onDisappear { localChat.queuedMessageSender = nil }
    .onChange(of: localChat.selectedSessionID) { old, new in
      if shell.sessionChanged(isTemporaryChat: localChat.isTemporaryChat, isFirst: old == nil || new == nil) {
        NotificationCenter.default.post(name: .selectionPanelResetRequested, object: nil)
      }
      // A screenshot stays with the draft, as its text does; a capture's error doesn't.
      // Files left in the chat being opened take its place, as attaching them does.
      if localChat.activeRequest == nil, screen.attachment == nil || localChat.files.selection != nil {
        screen.removeAttachment()
      }
    }
    .onChange(of: screenSettings.allowCloudScreenshots) { _, allowed in
      if !allowed, localChat.screenRouteDecision?.sendsImage == true, localChat.activeRequest?.route.mode == .cloud {
        localChat.stopStreaming()
      }
    }
    // The sheet has to be gone before the tour moves the window.
    .sheet(isPresented: $shell.isHelpPresented, onDismiss: showRequestedStop) {
      KeyboardShortcutsHelpView(canShowStops: canShowStops, show: { requestedStop = $0 })
        .enigmaTheme(appearance.appearance)
    }
    .sheet(isPresented: $shell.isWhatsNewPresented) {
      WhatsNewView(version: whatsNew.newestVersion, notes: whatsNew.notes)
        .enigmaTheme(appearance.appearance)
    }
    .task {
      await localChat.refreshInstalledModel()
      welcomeSetup.start(hasInstalledModels: !localChat.installedModels.isEmpty)
      #if !DEBUG
      if !TestHost.isActive {
        permissionsAgain = await PermissionUpdateCleanup.run(
          defaults: EnigmaStorage.defaults, signer: PermissionUpdateCleanup.currentSigner(),
          usedBefore: welcomeSetup.wasCompletedBeforeLaunch, isGranted: { $0.isGranted }, reset: MacPermission.resetEntry)
      }
      #endif
      // A restart mid-tour, as for Screen Recording, picks up there.
      if !welcomeSetup.isPresented { guidedTour.resumeIfInterrupted() }
      await modelAdvisor.start(installedModels: localChat.installedModels, presentOnboarding: false)
    }
    .onChange(of: welcomeSetup.isPresented) { _, presented in
      shell.welcomeChanged(isPresented: presented)
      if !presented { startPreferences.mode = .auto }
      // The character falls from the welcome into the main page's slot.
      if !presented { settleCharacter(.fly) }
    }
    // The tour types its demos into the composer.
    .onChange(of: guidedTour.draft) { _, text in
      guard guidedTour.isActive else { return }
      draft = text
      shell.isComposerFocused = true
    }
    .onChange(of: guidedTour.stop) { _, stop in
      // A reply from the stop just left stops with it.
      localChat.cancelTourReply()
      if stop != nil { shell.isComposerFocused = true }
      // Leaving the tour's text unapproved doesn't send it.
      if messages.pendingSend != nil { messages.decline() }
    }
    // A command's own shortcut starts it in the composer, as its example does.
    .onReceive(NotificationCenter.default.publisher(for: .commandShortcutPressed)) { notification in
      guard let command = notification.object as? SlashCommand, composerCanType else { return }
      shell.isComposerFocused = true
      composerInsertion = SlashCommandInsertion(text: command.token + " ")
    }
    .onReceive(NotificationCenter.default.publisher(for: .guidedTourAction)) { notification in
      if let action = notification.object as? GuidedTour.Action { performTourAction(action) }
    }
    .onReceive(NotificationCenter.default.publisher(for: .guidedTourFinishRequested)) { _ in
      finishGuidedTour()
    }
    .onChange(of: shell.selectedMode, initial: true) { _, mode in
      localChat.clearAutoRouteDecision()
      guard mode == .cloud || mode == .auto else { return }
      Task {
        if cloudSettings.preferredProvider == .chatGPT {
          await cloudSettings.refreshChatGPTAccount()
        } else if cloudSettings.preferredProvider == .claudeCode {
          await cloudSettings.refreshClaudeCodeAccount()
        }
        if cloudSettings.hasCloudAccess(for: cloudSettings.preferredProvider) {
          await cloudSettings.discoverModels()
        }
      }
    }
  }

  // MARK: Window frame

  /// The window: the sidebar and the main page on an opaque background.
  private var shellLayout: some View {
    GeometryReader { geometry in
      let page = tourPageWidth(in: geometry.size.width)
      HStack(spacing: 0) {
        HStack(spacing: 0) {
          if shell.isSidebarVisible {
            sidebar
              .allowsHitTesting(!guidedTour.isActive)
              .frame(width: MainPageLayout.sidebarWidth(for: page))
              .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
          }
          let mainWidth = page - (shell.isSidebarVisible ? MainPageLayout.sidebarWidth(for: page) : 0)
          mainColumn(mainWidth: mainWidth)
            .overlay(alignment: .topTrailing) { floatingReportBug(mainWidth: mainWidth) }
            // Under Reduce Motion the main column doesn't slide: it takes its
            // new width at once, so its AppKit views (the message field, Send)
            // never pass through in-between frames, and only the sidebar fades.
            .transaction(value: shell.isSidebarVisible) { if reduceMotion { $0.animation = nil } }
        }
        .frame(width: page)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : EnigmaMotion.sidebar.animation,
                   value: shell.isSidebarVisible)
        // The tour's card sits in a rail beside the page. The
        // window's edge uncovers it as the window grows, and covers it again.
        if showsTourRail || guidedTour.pageWidth != nil {
          GuidedTourRail()
            .frame(width: GuidedTourPlacement.railWidth)
        }
      }
      // While the window is only the tour's rail, the page sits off its left edge.
      .frame(width: geometry.size.width, alignment: guidedTour.showsOnlyRail ? .trailing : .leading)
    }
    .modifier(EnigmaWindowChrome())
    // The window's minimum height, except while it's the panel or on its way
    // from the panel, which starts smaller.
    .frame(minWidth: guidedTour.showsOnlyRail ? GuidedTourPlacement.railWidth : 640,
           minHeight: shell.isSelectionComposer || shell.isSettlingIntoWindow ? 0 : 420)
  }

  private var sidebar: some View {
    EnigmaSidebar(
      // A private selection chat stays out of Recents.
      rows: ChatHistoryList.rows(sessions: localChat.historySessions, selectedSessionID: localChat.selectedSessionID),
      tourStep: guidedTour.stop?.target,
      switchBlock: localChat.chatSwitchBlock,
      select: { target in
        switch target {
        case .newChat: NotificationCenter.default.post(name: .newChatRequested, object: nil)
        case .session(let id): localChat.selectSession(id: id)
        }
      },
      delete: { chatToDelete = $0 },
      newChat: { NotificationCenter.default.post(name: .newChatRequested, object: nil) },
      hide: { shell.isSidebarVisible = false },
      openHelp: { shell.isHelpPresented = true },
      openSettings: openSettings
    ) {
      // Developer Tools is for development only; Settings has the same tools.
      #if DEBUG
      DeveloperToolsView(advisor: modelAdvisor, chat: localChat, replayWelcome: { welcomeSetup.replay() })
      #endif
    }
    .alert(item: $chatToDelete) { row in
      Alert(title: Text("Delete this chat?"),
            message: Text("“\(row.title)” will be deleted from this Mac. You can't undo this."),
            primaryButton: .destructive(Text("Delete")) {
              if case .session(let id) = row.target { localChat.deleteChat(id: id) }
            },
            secondaryButton: .cancel())
    }
  }

  /// The test host shares the app's defaults, so it never shows the invite.
  private var showsTourInvite: Bool {
    !TestHost.isActive && !guidedTour.isActive && !guidedTour.inviteDismissed && !welcomeSetup.isPresented
      && GuidedTour.showsInvite(defaults: EnigmaStorage.defaults, setupCompleted: true,
                                isFreshSetup: !welcomeSetup.wasCompletedBeforeLaunch)
  }

  /// The top bar shows with the sidebar hidden or What's new? waiting, and also when the chat
  /// column is too wide for Report a bug to float clear of it.
  private func showsTopBar(mainWidth: CGFloat) -> Bool {
    EnigmaTopBar.isShown(isSidebarVisible: shell.isSidebarVisible, hasWhatsNew: whatsNew.showsButton,
                         hasUpdate: updater.pendingUpdate != nil)
      || !ReportBugButton.floatsClear(ofChatIn: mainWidth)
  }

  private func mainColumn(mainWidth: CGFloat) -> some View {
    let examples = SlashCommandExample.examples(available: SlashCommand.available())
    let selectionKeys = selectionAccess.isGranted ? shortcuts.selectionBinding?.display : nil
    return EnigmaMainColumn(
      isEmpty: isChatEmpty,
      showsTopBar: showsTopBar(mainWidth: mainWidth),
      availableExamples: examples.count + (selectionKeys == nil ? 0 : 1),
      topBar: { topBar.allowsHitTesting(!guidedTour.isActive) },
      header: { style in
        EnigmaMainPageHeader(style: style, greeting: MainPageGreeting.text(at: .now), status: routeStatusSummary,
                             performStatusAction: performRouteAction, mode: $shell.selectedMode,
                             isStatusActionEnabled: !localChat.isBusy, setup: setupCard) {
          if showsTourInvite {
            TourInvite { guidedTour.dismissInvite(takeTour: $0) }
              .transition(.opacity)
          }
          if !permissionsAgain.isEmpty && !guidedTour.isActive && !welcomeSetup.isPresented {
            PermissionsAgainCard(permissions: permissionsAgain, openPermissions: {
              permissionsAgain = []
              shell.prepareForSettings()
              NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.permissions)
            }, dismiss: { permissionsAgain = [] })
            .transition(.opacity)
          }
        }
        .allowsHitTesting(!guidedTour.isActive)
      },
      conversation: { messageList },
      accessories: { composerAccessories(showsStatus: $0).allowsHitTesting(!guidedTour.isActive) },
      composer: { docked in
        VStack(spacing: 6) {
          composer(docked: docked)
          if docked { ComposerNotice(route: routeIndicator) }
        }
        .allowsHitTesting(!guidedTour.isActive)
      },
      examples: { count in
        EnigmaCommandExamples(examples: Array(examples.prefix(count)), selectionKeys: count > examples.count ? selectionKeys : nil,
                              isEnabled: composerCanType) { command in
          shell.isComposerFocused = true
          composerInsertion = SlashCommandInsertion(text: command.token + " ")
        }
        .allowsHitTesting(!guidedTour.isActive)
      })
  }

  private var topBar: EnigmaTopBar {
    let sidebarActions = EnigmaTopBar.SidebarActions(
      show: { shell.isSidebarVisible = true },
      openHelp: { shell.isHelpPresented = true },
      openSettings: openSettings,
      newChat: { NotificationCenter.default.post(name: .newChatRequested, object: nil) })
    // The button fades out as the notes open, or goes at once under Reduce Motion.
    let openWhatsNew: () -> Void = {
      shell.isWhatsNewPresented = true
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { whatsNew.open() }
    }
    let reportBug: (() -> Void)? = guidedTour.isActive ? nil : { openBugReport() }
    let temporaryChat: (isOn: Bool, toggle: () -> Void)? = guidedTour.isActive ? nil
      : (isOn: localChat.isTemporaryChat, toggle: { toggleTemporaryChat() })
    return EnigmaTopBar(sidebarActions: shell.isSidebarVisible ? nil : sidebarActions,
                        whatsNew: whatsNew.showsButton ? (label: whatsNew.accessibilityLabel, open: openWhatsNew) : nil,
                        update: updater.pendingUpdate.map { ($0, { updater.performPendingUpdate() }) },
                        temporaryChat: temporaryChat,
                        reportBug: reportBug)
  }

  /// The ghost button and Report a bug in the top-right corner while the top bar is hidden, where the bar would put them.
  @ViewBuilder private func floatingReportBug(mainWidth: CGFloat) -> some View {
    if !showsTopBar(mainWidth: mainWidth), !guidedTour.isActive {
      HStack(spacing: 4) {
        TemporaryChatButton(isOn: localChat.isTemporaryChat, action: toggleTemporaryChat, isFloating: true)
        ReportBugButton(action: openBugReport, isFloating: true)
          .enigmaTestMarker("Floating report a bug")
      }
      .padding(.horizontal, 12)
      .frame(height: EnigmaTopBar.height)
    }
  }

  /// Empties the composer for a new chat. A few words left in a selection's chat don't replace
  /// the longer draft it set aside.
  private func setDraftAside() {
    screen.clearDraft(holding: !guidedTour.isActive && !(localChat.isSelectionChat && screen.heldDraft != nil))
  }

  /// The summon shortcut's panel. Leaving a chat, it starts a new one as ⌘N does. A new chat already
  /// open keeps the mode chosen for it, and stays temporary if the ghost button made it so.
  private func beginQuestion(leavingChat: Bool) {
    let isGhostChat = localChat.isTemporaryChat && !localChat.isSelectionChat
    if leavingChat { setDraftAside() }
    shell.beginSelectionComposer(mode: leavingChat ? startPreferences.mode : shell.selectedMode,
                                 showsSidebar: startPreferences.showsSidebar, asksNewQuestion: true)
    if leavingChat || !isGhostChat { localChat.newChat() }
  }

  /// F10: the ghost button starts a temporary chat, reset as ⌘N resets a new chat; in one, it
  /// leaves it for an ordinary new chat.
  private func toggleTemporaryChat() {
    guard !localChat.isTemporaryChat else {
      NotificationCenter.default.post(name: .newChatRequested, object: nil)
      return
    }
    setDraftAside()
    shell.startNewChat(mode: startPreferences.mode, showsSidebar: startPreferences.showsSidebar)
    localChat.startGhostChat()
  }

  private func openBugReport() {
    shell.prepareForSettings()
    NotificationCenter.default.post(name: .bugReportRequested, object: nil)
  }

  private func composer(docked: Bool) -> some View {
    EnigmaComposer(
      text: composerText, isFocused: composerFocus, isEnabled: composerCanType,
      availableCommands: availableCommands, insertion: composerInsertion, opensSuggestionsBelow: !docked,
      submit: { submitDraft() },
      files: files, isAttachDisabled: localChat.isBusy || files.isPicking || files.isWorking || asksBeforeSending,
      attach: { activateFileMode(from: .menu) },
      beginCommand: {
        shell.isComposerFocused = true
        composerInsertion = SlashCommandInsertion(text: "/")
      },
      route: routeIndicator, menu: modeAndModelMenu, menuActions: modeAndModelActions,
      isMenuPresented: $shell.isModePalettePresented,
      // Closing the menu returns to the message field.
      menuClosed: { shell.isComposerFocused = true },
      isResponding: localChat.activeRequest != nil, canSend: canSendDraft,
      send: { submitDraft() }, stop: { localChat.stopStreaming() },
      showsQueueButton: !visibleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, canQueue: canQueueDraft,
      inferredCommands: recognizedCommands, dismissInferred: dismissRecognizedCommand, contextUsage: ringUsage)
  }

  /// What the selected route is missing or waiting for, for the main page and above the composer.
  private var routeStatusSummary: ChatRouteStatus? {
    let mode = shell.selectedMode
    var context = ChatRouteStatus.Context(mode: mode, state: localChat.state, modelOperation: localChat.modelOperation,
      modelFailure: localChat.modelFailure,
      hasActiveRequest: localChat.activeRequest != nil,
      compacting: localChat.isCompactRequest
        ? localChat.activity.map { AssistantActivityView.text($0, runsIn: localChat.activeRequest?.route.mode) } : nil,
      localModelName: localChat.installedModel?.displayName)
    // Cloud checks run only for the modes that use the cloud.
    if mode != .local, localChat.activeRequest == nil {
      context.cloudProvider = cloudSettings.preferredProvider
      context.autoDecision = localChat.autoRouteDecision
      if mode == .cloud {
        context.hasCloudAccess = cloudSettings.hasCloudAccess(for: cloudSettings.preferredProvider)
        context.isCloudConfigured = context.hasCloudAccess && cloudSettings.isConfigured
        context.cloudCompatibility = cloudSettings.selectedModelCompatibility
      } else {
        context.hasAutoCloud = autoCloudConfiguration != nil
        context.hasCloudAccess = cloudSettings.hasCloudAccess(for: cloudSettings.preferredProvider)
        context.isCloudConfigured = context.hasCloudAccess && cloudSettings.isConfigured
        context.cloudCompatibility = cloudSettings.selectedModelCompatibility
        context.autoMayUseFreeGemini = cloudSettings.autoMayUseFreeGemini
      }
    }
    let status = ChatRouteStatus.make(context)
    // A failure's card already offers the settings the route is missing.
    if let status, [.missing, .limit].contains(status.kind), status.action != nil,
       shownFailure?.answers.contains(where: { [.openSettings, .openModelSettings, .chooseModel].contains($0) }) == true { return nil }
    return status
  }

  /// Neither this Mac nor a provider can answer yet. Waits until this Mac was looked at, so it never flashes at launch.
  private var needsSetup: Bool {
    modelAdvisor.hardware != nil && localChat.installedModels.isEmpty && !cloudSettings.hasAnyCloudAccess
      && !guidedTour.isActive && !welcomeSetup.isPresented && routeStatusSummary?.kind == .missing
  }

  private var setupCard: EnigmaSetupCard? {
    guard needsSetup else { return nil }
    let recommended = modelAdvisor.recommendations(installedModels: []).recommended
    return EnigmaSetupCard(download: recommended?.downloadByteCount, isEnabled: !localChat.isBusy,
                           chooseModel: {
                             choseProvider = false
                             performRouteAction(.chooseModel)
                           }, signIn: {
                             choseProvider = true
                             performRouteAction(.openSettings)
                           })
  }

  /// "With a provider" was the answer to where to think, and one is connected now. Local can't use it,
  /// so it becomes Auto; Auto and Cloud stay as they are.
  private func useConnectedProvider() {
    guard choseProvider else { return }
    choseProvider = false
    guard localChat.installedModels.isEmpty else { return }
    if !cloudSettings.hasCloudAccess(for: cloudSettings.preferredProvider),
       let connected = CloudProviderID.allCases.first(where: cloudSettings.hasCloudAccess) {
      cloudSettings.preferredProvider = connected
    }
    if shell.selectedMode == .local { shell.selectedMode = .auto }
  }

  private func performRouteAction(_ action: ChatRouteStatus.Action) {
    switch action {
    case .chooseModel: Task { await modelAdvisor.replayOnboarding() }
    case .openSettings: openConnectionSettings()
    case .openModelSettings: openModelSettings()
    }
  }

  private var routeIndicator: ComposerRouteIndicator? {
    ComposerRouteIndicator.make(
      mode: shell.selectedMode, requestMode: localChat.activeRequest?.route.mode,
      autoDecisionMode: localChat.autoRouteDecision?.route?.mode, hasLocalModel: localChat.installedModel != nil,
      hasAutoCloud: shell.selectedMode == .auto && autoCloudConfiguration != nil)
  }

  private var modeAndModelMenu: ModeAndModelMenu {
    ModeAndModelMenu(
      mode: shell.selectedMode, isBusy: localChat.isBusy, isManagingModels: localChat.isManagingModels,
      hasActiveRequest: localChat.activeRequest != nil,
      localModels: localChat.installedModels.map {
        ModeAndModelMenu.LocalChoice(id: $0.id, name: $0.displayName, supportsVision: $0.supportsVision)
      },
      selectedLocalID: localChat.pendingModelID ?? localChat.installedModel?.id,
      cloudProvider: cloudSettings.preferredProvider,
      clouds: ModeAndModelMenu.clouds(in: cloudSettings),
      selectedCloudID: cloudSettings.preferredModelID, autoCloudID: autoCloudConfiguration?.modelID)
  }

  private var modeAndModelActions: ModeAndModelMenu.Actions {
    ModeAndModelMenu.Actions(
      chooseMode: { shell.chooseMode($0) },
      selectLocalModel: { localChat.selectModel(id: $0) },
      selectCloudModel: { cloudSettings.chooseModel($1, from: $0) },
      findModel: { Task { await modelAdvisor.replayOnboarding() } },
      // After the menu has closed and handed focus back, so Settings keeps it.
      openSettings: { Task { @MainActor in openModelSettings() } })
  }

  // MARK: Compact panel

  /// The compact selection panel, with the same actions, notices, cards, and
  /// consent steps as the window.
  private var compactPanel: some View {
    EnigmaCompactPanel(
      opensOverlaysAbove: compactOpensOverlaysAbove,
      hints: CompactPanelHints.hints(isResponding: localChat.activeRequest != nil, stop: stopKeys, open: openInWindowKeys),
      isTemporary: localChat.isTemporaryChat,
      // The details are hidden, so the hint row says when file edits and sending turn off or on (F27).
      // It also says why a capture left this chat open.
      notice: SensitiveTools.isNotice(localChat.contextNotice) || SelectionCaptureNotice.keptChat(localChat.contextNotice)
        ? localChat.contextNotice : nil,
      selection: {
        // A new question has no selection to speak of.
        if !shell.isQuestionPanel {
          EnigmaCompactSelectionLine(
            contexts: localChat.attachedContexts,
            isBusy: localChat.isBusy || selectionContext.isWorking,
            statusNeedsAttention: detailsHoldSomething,
            isStatusPresented: shell.isSelectionDetailsPresented,
            toggleStatus: { shell.isSelectionDetailsPresented.toggle() },
            remove: { localChat.removeContext(id: $0) },
            openInWindow: { NotificationCenter.default.post(name: .selectionChatOpenInWindowRequested, object: nil) },
            opensPrivately: selectionEditing.keepsChatsPrivate)
        }
      },
      composer: { compactComposer },
      attachment: {
        if let attachment = screen.attachment, localChat.pendingUserMessage == nil {
          screenshotAttachment(attachment)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
      },
      details: {
        if shell.isSelectionDetailsPresented {
          EnigmaCompactDetails { composerAccessories(showsScreenshot: false) }
            // Escape closes the details first, before the panel.
            .enigmaDismissesOnEscape { shell.isSelectionDetailsPresented = false }
            .transition(.opacity)
        }
      })
    .animation(reduceMotion ? .easeOut(duration: 0.12) : EnigmaMotion.menu.animation,
               value: shell.isSelectionDetailsPresented)
    .frame(minWidth: 640)
  }

  private var compactComposer: some View {
    EnigmaCompactComposer(
      text: composerText, isFocused: composerFocus, isEnabled: composerIsEnabled,
      availableCommands: availableCommands,
      placeholder: CompactPanelLayout.placeholder(hasSelection: !localChat.attachedContexts.isEmpty),
      opensSuggestionsAbove: compactOpensOverlaysAbove,
      insertion: composerInsertion, submit: { submitDraft() },
      files: files, isAttachDisabled: localChat.isBusy || files.isPicking || files.isWorking || asksBeforeSending,
      attach: { activateFileMode(from: .menu) },
      chip: CompactRouteChip.text(mode: shell.selectedMode, route: routeIndicator,
                                  modelName: shell.selectedMode == .auto ? nil : compactModelName),
      route: routeIndicator,
      menu: modeAndModelMenu, menuActions: modeAndModelActions,
      isMenuPresented: $shell.isModePalettePresented,
      menuClosed: { shell.isComposerFocused = true },
      isResponding: localChat.activeRequest != nil, canSend: canSendDraft,
      send: { submitDraft() }, stop: { localChat.stopStreaming() },
      inferredCommands: recognizedCommands, dismissInferred: dismissRecognizedCommand)
  }

  /// Whether the panel's details would show anything: the cards and notes `composerAccessories` holds.
  /// The selection isn't one, since the panel's first line shows it. The tour's demo takes no clicks.
  private var detailsHoldSomething: Bool {
    guard !guidedTour.isActive else { return false }
    return CompactPanelCharacter.statusNeedsAttention(notice: selectionContext.notice, isAccessibilityGranted: selectionAccess.isGranted)
      || routeStatusSummary != nil || (shownFailure != nil && !isFailureInReply)
      || localChat.contextNotice != nil || screen.heldDraft != nil
      || localChat.screenRouteDecision != nil || screen.error != nil
      || asksAboutUploads || openAsk != nil || messages.issue != nil
      || files.selection != nil || files.error != nil || files.protectedWrite != nil || !files.visibleChanges.isEmpty
  }

  /// The context ring's usage: hidden on the empty page and in the tour (F35).
  private var ringUsage: ContextUsage? { guidedTour.isActive || isChatEmpty ? nil : localChat.contextUsage }

  /// The model a fixed mode uses, for the compact panel's route chip.
  private var compactModelName: String? {
    switch shell.selectedMode {
    case .local: localChat.installedModel?.displayName
    case .cloud: cloudSettings.preferredModelID.isEmpty ? nil : cloudSettings.modelName(cloudSettings.preferredModelID)
    case .auto: nil
    }
  }

  // MARK: Character

  private var isTypingInComposer: Bool {
    shell.isComposerFocused && composerCanType && !visibleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var mainCharacterState: EnigmaCharacterState {
    let state = localChat.state
    let isPreparing = state == .preparing || state == .refiningSearch || state == .searching
    let isModelTask = localChat.modelOperation != nil
    return MainWindowCharacter.state(MainWindowCharacter.Inputs(
      isWorking: isPreparing || isModelTask || screen.isBusy || files.isWorking || files.isPicking,
      isStreaming: state == .streaming,
      routeCanRun: ComposerSubmission.canSubmit(
        mode: shell.selectedMode, hasLocalModel: localChat.installedModel != nil,
        isCloudConfigured: cloudSettings.isConfigured, hasAutoCloud: autoCloudConfiguration != nil, isBusy: false),
      hasProblem: hasRouteProblem || hasSelectionProblem,
      isTyping: isTypingInComposer,
      isAsking: isCharacterAsking || shownFailure?.isProblem == false || (isChatEmpty && needsSetup && !shell.isSelectionComposer)))
  }

  /// In the compact panel, the selection couldn't be read or Accessibility is missing.
  private var hasSelectionProblem: Bool {
    CompactPanelCharacter.hasSelectionProblem(
      isPanel: shell.isSelectionComposer,
      hasSelection: !localChat.attachedContexts.isEmpty, notice: selectionContext.notice,
      isAccessibilityGranted: selectionAccess.isGranted || guidedTour.isActive, isTemporaryChat: localChat.isSelectionChat)
  }

  /// The last request failed, or Auto can't take the next one. A route that's
  /// missing something is covered by `routeCanRun`.
  private var hasRouteProblem: Bool {
    if case .failed = localChat.state { return localChat.failure?.isProblem ?? true }
    return shell.selectedMode == .auto && localChat.autoRouteDecision?.limitation != nil
  }

  /// Where the character sits outside the welcome: beside the latest reply
  /// in a chat, and otherwise on the main page, or beside the compact panel's input.
  private var windowCharacterSlot: EnigmaCharacterSlotID {
    if guidedTour.isActive && !shell.isSelectionComposer {
      if guidedTour.characterOnCard { return GuidedTourPerch.slot }
    }
    if isCharacterAsking, let askSlot { return askSlot }
    if let failureSlot { return failureSlot }
    let home = shell.isSelectionComposer ? CompactPanelLayout.inputSlot : MainWindowCharacter.mainSlot
    guard !isChatEmpty else { return home }
    return ConversationTranscript.latestReplySlot(messages: localChat.presentationMessages,
                                                  activity: localChat.activity) ?? home
  }

  /// The character's costume: its ghost sheet in a temporary chat in the window (F10), or one for
  /// a weather card on the latest reply it sits beside (F36).
  private var windowCharacterCostume: EnigmaCharacterCostume? {
    guard !welcomeSetup.isPresented else { return nil }
    // The tour's demo chats are temporary too, but aren't ghost mode.
    if localChat.isTemporaryChat, !shell.isSelectionComposer, !guidedTour.isActive { return .ghost }
    guard !isChatEmpty,
          !(guidedTour.isActive && guidedTour.characterOnCard && !shell.isSelectionComposer) else { return nil }
    return ConversationTranscript.costume(messages: localChat.presentationMessages, activity: localChat.activity)
  }

  /// The tour's rail shows in the window, not the compact panel.
  private var showsTourRail: Bool {
    guidedTour.isActive && !welcomeSetup.isPresented && !shell.isSelectionComposer
  }

  /// The page's width in a window `width` wide. While the window
  /// grows for the tour, or shrinks back after it, the page keeps its width,
  /// so nothing in it reflows, until the window is narrower than the page.
  private func tourPageWidth(in width: CGFloat) -> CGFloat {
    // Off the window's left edge while the window is only the rail, the page keeps its width.
    if let page = guidedTour.pageWidth { return guidedTour.showsOnlyRail ? page : min(page, width) }
    return showsTourRail ? max(0, width - GuidedTourPlacement.railWidth) : width
  }

  /// Return or the card's button takes the tour's next beat.
  private func advanceTour() {
    if guidedTour.stop == .done { finishGuidedTour(); return }
    guidedTour.press()
  }

  /// Carries out what a press asked for, from this window's card
  /// and composer or the pretend document's card.
  private func performTourAction(_ action: GuidedTour.Action) {
    switch action {
    case .send(let demo):
      draft = ""
      // A text to send waits on the real approval card, and the tour moves
      // on to approving it. Nothing is sent.
      var confirm: (@MainActor (MessagesSendApproval) async -> Bool)?
      if demo.script.approval != nil {
        let messages = messages
        confirm = { approval in
          GuidedTour.shared.stepFinished()
          return await messages.confirm(approval)
        }
      }
      localChat.playTourExchange(demo, confirm: confirm) { GuidedTour.shared.stepFinished() }
      // A send from the selection panel moves its chat into the window, as a real one does.
      if demo.opensInWindow && shell.isSelectionComposer {
        NotificationCenter.default.post(name: .selectionChatOpenInWindowRequested, object: nil)
      }
    case .newChat:
      NotificationCenter.default.post(name: .newChatRequested, object: nil)
    case .replace:
      // The revision card's own Replace text, which the tour sends to the pretend document.
      guard let id = localChat.selectionRevisions.first(where: { $0.value.contextID == TourScene.context.id })?.key else {
        GuidedTour.shared.stepFinished()
        return
      }
      Task { await localChat.applySelectionRevision(messageID: id) }
    case .approveSend:
      // Without a card, as when the example couldn't start, the tour still moves on.
      guard let approval = messages.pendingSend else { return GuidedTour.shared.stepFinished() }
      if !messages.answer(true, to: approval.id) { GuidedTour.shared.approvalIgnored() }
    }
  }

  /// Whether one stop, from Help, would take nothing with it: it uses the message field, and leaves
  /// the open chat, which a saved one survives.
  private var canShowStops: Bool {
    let state = ChatReturnState(chat: localChat, screen: screen)
    return !state.hasUnsentWork && !state.isBusy && !state.hasSelection && !isEditingMessage && !localChat.isChatActive
      && (!localChat.isTemporaryChat || localChat.messages.isEmpty)
  }

  /// The stop chosen in Help, once its sheet is gone.
  private func showRequestedStop() {
    guard let stop = requestedStop else { return }
    requestedStop = nil
    Task {
      // macOS 26 calls a sheet dismissed while it is still attached to its window.
      for _ in 0..<100 where NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
        try? await Task.sleep(for: .milliseconds(10))
      }
      guard canShowStops, !guidedTour.isActive else { return }
      beforeStop = (localChat.isTemporaryChat ? nil : localChat.selectedSessionID, shell.selectedMode)
      guidedTour.show(stop)
    }
  }

  /// Leaves the tour for a fresh chat, or, after a stop from Help, for the chat and mode it was opened in.
  private func finishGuidedTour() {
    guard guidedTour.isActive else { return }
    guidedTour.end()
    localChat.newChat()
    draft = ""
    if let (session, mode) = beforeStop {
      beforeStop = nil
      shell.selectedMode = mode
      if let session { localChat.selectSession(id: session) }
    }
    shell.isComposerFocused = true
  }

  /// Sends the character to its slot in the window with its state there.
  private func settleCharacter(_ transition: EnigmaCharacterTransition) {
    guard !welcomeSetup.isPresented else { return }
    character.move(to: windowCharacterSlot, transition)
    // On the next turn, once the update that closed the welcome has finished,
    // so the welcome's last state change can't land after this one.
    Task { @MainActor in
      guard !welcomeSetup.isPresented else { return }
      character.state = mainCharacterState
      character.attention = isTypingInComposer ? MainWindowCharacter.composerTarget : nil
    }
  }

  // MARK: Composer state, shared by the window and the compact panel

  private var composerText: Binding<String> {
    Binding(get: { visibleDraft }, set: {
      // Typing over a sent draft starts a new one: the sent draft's dismissed chips stay with it.
      if isDraftSent { dismissedInferences = [] }
      screen.draft = $0
    })
  }

  /// The field's draft was just sent and its message waits to be accepted.
  /// Anything typed since replaces it, and stays once the message is accepted.
  private var isDraftSent: Bool {
    guard let sentDraft, let pending = localChat.pendingUserMessage else { return false }
    return pending.id == sentDraft.messageID && sentDraft.text == screen.draft
  }

  /// The draft the field shows: blank for one already sent.
  private var visibleDraft: String { isDraftSent ? "" : draft }

  /// Remembers a draft just sent while its message waits to be accepted.
  private func rememberSentDraft(_ text: String) {
    sentDraft = localChat.pendingUserMessage.map { (text, $0.id) }
  }

  private var composerFocus: Binding<Bool> {
    Binding(get: { shell.isComposerFocused && !welcomeSetup.isPresented },
            set: { shell.isComposerFocused = $0 })
  }

  /// Whether the compact panel's field takes input. A panel send moves to the
  /// window as soon as its request starts, so there's no queue there.
  private var composerIsEnabled: Bool {
    !(localChat.isBusy || screen.isBusy || files.isWorking || files.isPicking)
      && !welcomeSetup.isPresented && !asksBeforeSending
  }

  /// Whether the window's field takes typing: during a reply too, including
  /// a File Mode run, so the next message can be queued. A capture, the file
  /// picker, and a model install, delete or performance check still block it.
  private var composerCanType: Bool {
    !(screen.isBusy || files.isPicking || localChat.modelOperation?.blocksChat == true)
      && !welcomeSetup.isPresented && !asksBeforeSending
  }

  /// Send and Return queue the draft instead of sending it: a reply is
  /// running, or queued messages are on their way. Never in the compact panel.
  private var queuesDraft: Bool {
    !shell.isSelectionComposer
      && (localChat.activeRequest != nil || (!localChat.messageQueue.isEmpty && !localChat.messageQueue.isHeld))
  }

  /// A draft with a screenshot or files stays in the field with them: only text is queued.
  private var canQueueDraft: Bool {
    queuesDraft && composerCanType
      && ComposerSubmission.canQueue(visibleDraft, in: localChat.messageQueue,
                                     hasAttachments: screen.attachment != nil || files.selection != nil)
  }

  private var hasSelectedText: Bool { localChat.attachedContexts.contains { $0.kind == .selectedText } }

  private var availableCommands: [SlashCommand] {
    SlashCommand.available(hasSelection: hasSelectedText, hasChat: !localChat.presentationMessages.isEmpty)
  }

  /// Send is available for a draft the selected route can take.
  private var canSendDraft: Bool {
    !(!canSubmit || asksBeforeSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || SlashCommand.isUnfinished(draft) || screen.isBusy || files.isWorking || files.isPicking)
  }

  /// Nothing has been sent in this chat, and nothing is on its way or
  /// queued: a held queue keeps the chat, and its rows, in view.
  private var isChatEmpty: Bool {
    localChat.presentationMessages.isEmpty && localChat.activeRequest == nil && localChat.messageQueue.isEmpty
  }

  /// What keeps a reader at the bottom following the chat, for both lists.
  private var conversationScrollRevision: String {
    (localChat.presentationMessages.last?.content ?? "") + String(localChat.presentationMessages.count)
      + (localChat.activity?.status ?? "") + String(shell.expandedActivities.count)
      + String(localChat.messageQueue.messages.count)
  }

  /// The latest message the person sent, for both lists: a new one brings the end into view.
  private var conversationSendRevision: String {
    localChat.presentationMessages.last { $0.role == .user }?.id.uuidString ?? ""
  }

  /// The chat, with a new identity for each chat so it opens at its own end.
  private var messageList: some View {
    EnigmaMessageList(transcript: conversationTranscript, scrollRevision: conversationScrollRevision,
                      sendRevision: conversationSendRevision,
                      activityExpansion: activityExpansion,
                      queued: localChat.messageQueue.messages,
                      sendQueuedNow: { localChat.sendQueuedMessageNow(id: $0) },
                      cancelQueued: { localChat.cancelQueuedMessage(id: $0) },
                      footnote: openedSelectionChatNote,
                      regenerate: regenerateAction, canRegenerate: canRegenerate,
                      edit: guidedTour.isActive ? nil : { resend(from: $0, text: $1) },
                      runsIn: localChat.activeRequest?.route.mode, copied: copiedReply,
                      returnedEdit: localChat.returnedEdit,
                      takeReturnedEdit: { _ = localChat.takeReturnedEdit(for: $0) },
                      failure: shownFailure, failureSlot: failureSlot, canAnswerFailure: canAnswerFailure,
                      answerFailure: answerFailure,
                      saving: saving, isUndoDisabled: files.isWorking,
                      revisionState: revisionState) {
      revisionCard($0)
    }
    .id(localChat.selectedSessionID)
    .onPreferenceChange(EditsMessage.self) { isEditingMessage = $0 }
    .onPreferenceChange(EditsRevision.self) { editedRevisions = $0 }
    .environment(\.characterIsAsking, (isCharacterAsking || failureSlot != nil) && !shell.isSelectionComposer)
  }

  /// The Save buttons and saved-file cards. The tour's replies aren't kept, so they have none.
  private var saving: ChatSaving? {
    guard !guidedTour.isActive else { return nil }
    return ChatSaving(reply: { reply, format in Task { await localChat.saveReply(reply, as: format) } },
                      code: { await localChat.saveCode($0, language: $1, textAbove: $2, in: $3) },
                      card: { action, card in Task { await localChat.perform(action, onSaveCard: card) } })
  }

  /// The one-time line under a chat just opened in the window from the panel:
  /// saved to history, or private.
  private var openedSelectionChatNote: String? {
    guard let opened = localChat.openedSelectionChat, opened.id == localChat.selectedSessionID else { return nil }
    return opened.isPrivate ? CompactPanelHints.privateNote : CompactPanelHints.savedNote
  }

  private func revisionState(_ message: ChatMessage) -> SelectionRevisionState? {
    guard let revision = localChat.selectionRevisions[message.id], !revision.automatic else { return nil }
    let context = localChat.attachedContexts.first { $0.id == revision.contextID }
    return SelectionRevisionState(revision: revision, isDisabled: localChat.isBusy,
                                  canReplace: context != nil && selectionContext.hasTarget,
                                  appName: context?.appName, original: context?.text,
                                  takesKey: replacesFromKeyboard(message))
  }

  /// ⌘↩ replaces the text of the card at the end of the chat, while nothing is typed, asked, or being
  /// edited somewhere else.
  private func replacesFromKeyboard(_ message: ChatMessage) -> Bool {
    localChat.presentationMessages.last?.id == message.id && localChat.messageQueue.isEmpty && openAsk == nil
      && draft.allSatisfy(\.isWhitespace) && !guidedTour.isActive && !welcomeSetup.isPresented
      && !isEditingMessage && editedRevisions.isSubset(of: [message.id])
  }

  /// The /edit revision card under a reply, when it has one to review.
  @ViewBuilder private func revisionCard(_ message: ChatMessage) -> some View {
    if let state = revisionState(message) {
      SelectionRevisionCard(revision: state.revision, disabled: state.isDisabled, appName: state.appName,
        original: state.original, canReplace: state.canReplace, takesKey: state.takesKey,
        update: { localChat.updateSelectionRevision(messageID: message.id, text: $0) },
        replace: { Task { await localChat.applySelectionRevision(messageID: message.id) } })
    }
  }

  private var conversationTranscript: ConversationTranscript {
    ConversationTranscript(messages: localChat.presentationMessages.map(localChat.selectionDisplayMessage),
                           activity: localChat.activity,
                           isResponding: localChat.activeRequest != nil && !localChat.isCompactRequest,
                           summarizedThrough: localChat.selectedSession?.summary?.throughMessageID)
  }

  private func activityExpansion(_ id: UUID) -> Binding<Bool> {
    Binding(get: { shell.isActivityExpanded(id) }, set: { shell.setActivity(id, expanded: $0) })
  }

  private var canSubmit: Bool {
    ComposerSubmission.canSubmit(mode: shell.selectedMode, hasLocalModel: localChat.installedModel != nil,
      isCloudConfigured: cloudSettings.isConfigured, hasAutoCloud: autoCloudConfiguration != nil, isBusy: localChat.isBusy)
  }

  /// Regenerate waits for the route, a running reply and anything queued (F3).
  private var canRegenerate: Bool {
    canSubmit && localChat.messageQueue.isEmpty && !screen.isBusy && !files.isWorking && !files.isPicking
  }

  /// ⇧⌘C: the newest finished reply, as its Copy button copies it.
  private func copyNewestReply() {
    guard !shell.isSelectionComposer, !guidedTour.isActive, !welcomeSetup.isPresented else { return }
    let newest = conversationTranscript.rows.lazy.reversed().compactMap { row -> ChatMessage? in
      guard case .reply(let reply) = row, !reply.isInProgress, !reply.content.allSatisfy(\.isWhitespace) else { return nil }
      return reply.message
    }.first
    guard let reply = newest,
          ChatCopy.write(.reply(reply.content), to: pasteboard) else { return }
    copiedReply = CopiedReply(messageID: reply.id, count: (copiedReply?.count ?? 0) + 1)
    SpokenStatus.announce("Reply copied")
  }

  /// ⌘R: the chat's last reply again, when its Regenerate button could, or what a failure's card
  /// offers to try again. A key is pressed by accident, so it does nothing over an edit in progress
  /// or a card's question.
  private func regenerateNewestReply() {
    guard !shell.isSelectionComposer, !welcomeSetup.isPresented, !isEditingMessage, !asksBeforeSending else { return }
    // Not for an earlier reply, where trying again removes what follows: that takes its button.
    if let failure = shownFailure, failure.answers.contains(.tryAgain),
       failure.questionID == nil || failure.replyID == localChat.presentationMessages.last?.id { return answerFailure(.tryAgain) }
    // The message that failed isn't the last reply's question, so asking that again isn't what was meant.
    if localChat.failure?.isDraft == true { return }
    // The key wouldn't show that what failed here now goes to the cloud.
    if localChat.failure?.ranHere == true, shell.selectedMode != .local { return }
    guard let regenerateAction,
          case .reply(let reply)? = conversationTranscript.rows.last, let question = reply.regeneratesFrom else { return }
    regenerateAction(question)
  }

  /// None during the tour: its demo replies are never sent again.
  private var regenerateAction: ((UUID) -> Void)? {
    if guidedTour.isActive { return nil }
    return { resend(from: $0, text: nil) }
  }

  /// Sends a question again on the current route: as it was, regenerating its reply (F3), or as
  /// edited `text`, rewinding the chat to it (F9). The draft is left alone. `mode` runs this one
  /// question there instead.
  private func resend(from questionID: UUID, text: String?, on mode: ChatMode? = nil) {
    guard mode != nil || canRegenerate else { return }
    localChat.resend(fromUserMessage: questionID, text: text, send: { prompt, searches in
      submitChat(prompt, searchEnabled: searches, on: mode, onAccepted: {})
    }, removed: { shell.expandedActivities.subtract($0) })
  }

  private var sensitiveToolsAllowed: Bool? {
    SensitiveTools.allowed(mode: shell.selectedMode, model: localChat.installedModel)
  }

  /// Auto keeps File Mode and Messages on this Mac, so a model that can't change files or send
  /// offers the cloud instead (F27), or its settings while no provider is connected.
  private func switchToCloud() {
    if cloudSettings.isConfigured { shell.selectedMode = .cloud } else { openConnectionSettings() }
  }

  private var fileAccess: FileAccessLevel {
    if shell.selectedMode == .cloud { return cloudSettings.preferredProvider == .chatGPT ? .readWrite : .readOnly }
    return localChat.installedModel.map { LocalFileCapabilities.production.access(for: $0) } ?? .readOnly
  }

  private func activateFileMode(from source: FileModeCoordinator.Activation) {
    guard !localChat.isBusy, !screen.isBusy, !asksBeforeSending else { return }
    Task {
      await files.activate(from: source)
      if files.selection != nil {
        screen.removeAttachment()
        draft = SlashCommand.removing([.search], from: draft)
      }
      shell.isComposerFocused = true
    }
  }

  /// Whether files or an image can be attached now, as with the Attach button.
  private var canAttach: Bool {
    !localChat.isBusy && !screen.isBusy && !files.isWorking && !files.isPicking && !guidedTour.isActive
      && !welcomeSetup.isPresented && !asksBeforeSending
  }

  /// Files or an image dropped on the window, the panel or the field, or
  /// pasted (F4): refused while Attach is, then attached as Attach or a
  /// screenshot would be. False when nothing was attached.
  private func attachDropped(_ item: ComposerPasteboard.Item) -> Bool {
    guard !guidedTour.isActive, !welcomeSetup.isPresented else { return false }
    guard canAttach else {
      // A card that asks is on screen, and says why by itself.
      if !asksBeforeSending { messages.report(ComposerSubmission.attachWhileBusyMessage) }
      return false
    }
    messages.withdraw([ComposerSubmission.attachWhileBusyMessage])
    let route: ComposerDrop?
    switch item {
    case .image(let data):
      Task { await screen.attach(imageData: data); shell.isComposerFocused = true }
      return true
    case .files(let urls): route = ComposerDrop.route(urls)
    }
    switch route {
    case .image(let url):
      Task { await screen.attach(imageAt: url); shell.isComposerFocused = true }
    case .files(let urls, let includesImages):
      do { try files.attach(urls, imagesAsFiles: includesImages) } catch {
        files.error = error.localizedDescription
        return false
      }
      screen.removeAttachment()
      draft = SlashCommand.removing([.search], from: draft)
      shell.isComposerFocused = true
    case nil: return false
    }
    return true
  }

  private func captureScreen() {
    guard !localChat.isBusy else { return }
    Task {
      _ = await screen.capture()
      shell.isComposerFocused = true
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
      previousTurnUsedMessages: localChat.previousTurnUsedMessages, infersCommands: infersCommands,
      searchesAutomatically: searchSettings.canSearchAutomatically, dismissed: dismissed)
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

  private var composerIntent: ComposerIntent { composerIntent(recognizesCommands: true) }

  /// `recognizesCommands` is false for the request a typed `/screen` or `/snapshot`
  /// sends after its capture: captures run only their typed commands.
  private func composerIntent(recognizesCommands: Bool) -> ComposerIntent {
    ComposerIntent.resolve(composerIntentContext.recognizingCommands(recognizesCommands))
  }

  /// The chips for the draft the field shows; none while it shows blank for a sent message.
  private var recognizedCommands: [SlashCommand] {
    isDraftSent ? [] : composerIntent.inferred
  }

  private func dismissRecognizedCommand(_ command: SlashCommand) {
    dismissedInferences.insert(command)
    shell.isComposerFocused = true
  }

  private func submitDraft(recognizesCommands: Bool = true) {
    // Return after Esc closed the command list: "/" alone is no message.
    guard !welcomeSetup.isPresented, !asksBeforeSending, !SlashCommand.isUnfinished(draft) else { return }
    // During the tour a send plays a scripted reply.
    if guidedTour.isActive {
      advanceTour()
      return
    }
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
        if automaticPrompt != nil { submitDraft(recognizesCommands: false) }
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
  private func submitChat(_ prompt: String, searchEnabled: Bool, on mode: ChatMode? = nil, onAccepted accepted: @escaping @MainActor () -> Void) {
    let plan = sendPlanner(on: mode).chat(prompt: prompt, searchEnabled: searchEnabled)
    if let notice = plan.notice { localChat.nextReplyNotice = notice }
    switch plan.send {
    case .native(let route):
      let typed = ComposerCommands((searchEnabled ? "/search " : "") + prompt)
      localChat.submitNative(prompt, route: route, plan: localChat.nativeToolPlan(for: typed), onAccepted: accepted)
    case .local:
      localChat.submit(prompt, searchEnabled: searchEnabled, allowsAutomaticSearch: false, onAccepted: accepted)
    case .cloud(let provider, let modelID):
      localChat.submitCloud(prompt, provider: provider, modelID: modelID, searchEnabled: searchEnabled,
                            allowsAutomaticSearch: false, onAccepted: accepted)
    case .auto(let cloud):
      localChat.submitAuto(prompt, cloud: cloud, searchEnabled: searchEnabled, allowsAutomaticSearch: false, onAccepted: accepted)
    }
  }

  /// Sends a queued message as Send would have sent it as a draft, on the
  /// route selected now: its commands resolve now, and it never takes a
  /// screenshot or files, which belong to the field's draft. Anything that
  /// starts no request leaves it to the queue, which puts it back in front
  /// and waits.
  private func sendQueuedMessage(_ message: QueuedMessage, onAccepted: @escaping @MainActor () -> Void) {
    guard !welcomeSetup.isPresented, !screen.isBusy, !files.isPicking else { return }
    let intent = ComposerIntent.resolve(intentContext(draft: message.text, hasFileSelection: false, hasScreenshot: false,
                                                      dismissed: message.dismissed))
    switch ComposerSubmission.plan(intent, hasFileSelection: false, hasScreenshot: false, canSubmit: canSubmit) {
    case .none, .captureScreen, .screenAttachment, .fileConflict, .files, .nothingToFind, .needsPrompt, .mapsConflict, .compact:
      return
    case .messagesConflict:
      messages.report(ComposerSubmission.messagesConflictMessage)
    case .messages(let prompt):
      if let route = sendPlanner.messagesRoute(prompt: prompt) {
        localChat.submitNative(prompt, route: route, plan: localChat.nativeToolPlan(for: ComposerCommands("/messages " + prompt)),
                               onAccepted: onAccepted)
        return
      }
      // The one-time cloud disclosure is answered from the field, never for a message sent unseen.
      if ComposerSubmission.asksMessagesCloudNotice(mode: shell.selectedMode, nativeRoute: nil,
                                                    hasDisclosed: messages.hasDisclosed(cloudSettings.preferredProvider)) {
        messages.report(ComposerSubmission.queuedMessagesDisclosureMessage)
        return
      }
      localChat.submitMessages(prompt, mode: shell.selectedMode, cloudProvider: cloudSettings.preferredProvider,
                               cloudModelID: cloudSettings.preferredModelID, onAccepted: onAccepted)
    case .chat(let prompt, let searchEnabled):
      submitChat(prompt, searchEnabled: searchEnabled, onAccepted: onAccepted)
    }
  }

  /// A draft's message reached the chat. A question about a selection leaves a draft set aside for it.
  private func acceptDraft(_ sent: String) {
    draft = ComposerSubmission.draftAfterAcceptance(current: draft, sent: sent)
    if !localChat.isSelectionChat { screen.forgetHeldDraft() }
  }

  private func submitMessages(_ prompt: String) {
    defer { finishSendFromPanel() }
    let originalDraft = draft
    let route = sendPlanner.messagesRoute(prompt: prompt)
    if ComposerSubmission.asksMessagesCloudNotice(mode: shell.selectedMode, nativeRoute: route,
                                                  hasDisclosed: messages.hasDisclosed(cloudSettings.preferredProvider)) {
      messages.requestDisclosure(for: cloudSettings.preferredProvider, prompt: prompt)
      return
    }
    if let route {
      // The permission card asks before any chat is read, so the one-time notice isn't needed.
      localChat.submitNative(prompt, route: route, plan: localChat.nativeToolPlan(for: ComposerCommands("/messages " + prompt))) {
        acceptDraft(originalDraft)
      }
      return
    }
    localChat.submitMessages(prompt, mode: shell.selectedMode, cloudProvider: cloudSettings.preferredProvider,
      cloudModelID: cloudSettings.preferredModelID) {
        acceptDraft(originalDraft)
      }
  }

  private func submitScreenAttachment(_ attachment: ScreenAttachment, recognizesCommands: Bool) {
    let originalDraft = draft
    let intent = composerIntent(recognizesCommands: recognizesCommands)
    guard intent.hasPrompt else { return }
    let prompt = intent.submissionPrompt
    let searchEnabled = localChat.shouldSearch(prompt, explicitlyEnabled: intent.search, allowsAutomaticSearch: false)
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
        searchEnabled: searchEnabled, allowsAutomaticSearch: false,
        cloudUploadAllowed: { screenSettings.allowCloudScreenshots && screenSettings.hasExplainedCloudPermission }) {
          acceptDraft(originalDraft)
          if screen.attachment?.id == attachment.id { screen.removeAttachment() }
          shell.isComposerFocused = true
        }
      rememberSentDraft(originalDraft)
    }
  }

  /// A screenshot stays here in Local, or may go to a provider.
  private var screenshotsMayGo: Bool {
    shell.selectedMode == .local || (screenSettings.allowCloudScreenshots && screenSettings.hasExplainedCloudPermission)
  }

  /// The decision is the last send's, so not once uploads are on or the picture stays here anyway.
  private var asksAboutUploads: Bool {
    guard !screenshotsMayGo, let decision = screen.attachment?.routingDecision else { return false }
    return decision == .needsCloudPermission || decision == .blocked(ScreenRoutingPolicy.screenshotUploadDisabledMessage)
  }

  private static let screenshotKeptMessage = "Screenshot kept on this Mac. Use a local vision model, or enable uploads in Screen settings."

  private func reviewScreenPermission(recognizesCommands: Bool = true) {
    guard shell.selectedMode != .local, let attachment = screen.attachment else { return }
    shell.isSelectionDetailsPresented = false
    screenUploadConsent = ScreenUploadConsent(attachment: attachment, provider: cloudSettings.preferredProvider,
                                              recognizesCommands: recognizesCommands)
  }

  private func answerScreenPermission(_ consent: ScreenUploadConsent, allow: Bool) {
    screenUploadConsent = nil
    // A replaced draft or destination must not inherit an unseen image's approval.
    guard screen.attachment?.id == consent.attachment.id,
          cloudSettings.preferredProvider == consent.provider, shell.selectedMode != .local else { return }
    screenSettings.answerCloudPermission(allow: allow)
    if allow {
      // Recheck the current route and permission before sending pixels.
      submitDraft(recognizesCommands: consent.recognizesCommands)
    } else {
      screen.error = Self.screenshotKeptMessage
    }
  }


  private var autoCloudConfiguration: AutoRouter.CloudConfiguration? { cloudSettings.autoCloudConfiguration() }

  private func openConnectionSettings() {
    shell.prepareForSettings()
    NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.cloud)
  }

  /// Where screenshots may be sent, in Enigma's own settings.
  private func openScreenPage() {
    shell.prepareForSettings()
    NotificationCenter.default.post(name: .settingsRequested, object: SettingsView.SettingsDestination.screen)
  }

  private func openSettings() {
    shell.prepareForSettings()
    NotificationCenter.default.post(name: .settingsRequested, object: nil)
  }

  /// The model picker's Manage models…, on the page for the current mode.
  private func openModelSettings() {
    shell.prepareForSettings()
    NotificationCenter.default.post(name: .settingsRequested, object: shell.selectedMode == .cloud
      ? SettingsView.SettingsRequest(destination: .cloud, opensAdvanced: true) as Any
      : SettingsView.SettingsDestination.local as Any)
  }
}

/// The draft, and whether a card asks about it. Compared together, a question and the draft it is
/// about arriving in one update isn't a changed draft.
private struct DraftQuestion: Equatable {
  let draft: String
  let isOpen: Bool
}

/// Which chat is open and where the character sits in it.
private struct CharacterPlacement: Equatable {
  let session: UUID?
  let slot: EnigmaCharacterSlotID
}
