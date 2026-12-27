import AppKit
import Combine
import QuartzCore
import SwiftUI

struct PanelSizeStore {
  /// Room for the sidebar, the chat at its widest and the corner's buttons, without the top bar.
  static let defaultSize = NSSize(width: 1050, height: 700)
  static let minimumSize = NSSize(width: 640, height: 420)

  private enum Key {
    static let width = "aiSpotlight.panel.width"
    static let height = "aiSpotlight.panel.height"
  }

  private let defaults: UserDefaults

  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
  }

  func load() -> NSSize {
    let width = defaults.double(forKey: Key.width)
    let height = defaults.double(forKey: Key.height)
    guard width.isFinite,
          height.isFinite,
          width >= Self.minimumSize.width,
          height >= Self.minimumSize.height else {
      return Self.defaultSize
    }
    return NSSize(width: width, height: height)
  }

  func save(_ size: NSSize) {
    guard size.width.isFinite, size.height.isFinite else { return }
    defaults.set(max(size.width, Self.minimumSize.width), forKey: Key.width)
    defaults.set(max(size.height, Self.minimumSize.height), forKey: Key.height)
  }

  static func centeredFrame(size: NSSize, in visibleFrame: NSRect) -> NSRect {
    let fittedSize = NSSize(
      width: min(size.width, visibleFrame.width),
      height: min(size.height, visibleFrame.height)
    )
    return NSRect(
      x: visibleFrame.midX - fittedSize.width / 2,
      y: visibleFrame.midY - fittedSize.height / 2,
      width: fittedSize.width,
      height: fittedSize.height
    )
  }
}

/// How the compact panel moves into the window once its chat opens there:
/// from wherever the panel is to the window's normal frame, on the
/// `EnigmaMotion.panelToWindow` spring.
enum SelectionPanelMotion {
  /// The panel's size when it opens, before its content reports its height.
  static let composerSize = NSSize(width: 720, height: 92)

  /// A spring's progress from 0 to 1 after `time` seconds, starting at rest,
  /// in the response and damping terms SwiftUI uses.
  static func springProgress(at time: Double, spring: EnigmaSpring = EnigmaMotion.panelToWindow) -> Double {
    guard time > 0 else { return 0 }
    let stiffness = 2 * Double.pi / spring.response
    let damping = min(spring.dampingFraction, 0.999)
    let decay = damping * stiffness
    let frequency = stiffness * (1 - damping * damping).squareRoot()
    return 1 - exp(-decay * time) * (cos(frequency * time) + decay / frequency * sin(frequency * time))
  }

  /// How long the spring takes to come, and stay, within a thousandth of
  /// its target, so the jump to the target at the end can't be seen.
  static func settlingDuration(_ spring: EnigmaSpring = EnigmaMotion.panelToWindow) -> Double {
    let step = 0.001
    var time = 0.0
    var settled = 0.0
    // Past 5 seconds no spring Enigma uses is still moving.
    while time < 5 {
      time += step
      if abs(1 - springProgress(at: time, spring: spring)) >= 0.001 { settled = time }
    }
    return settled + step
  }

  /// The panel's frame part of the way, `progress`, from `start` to `target`:
  /// its position and size move together.
  static func frame(at progress: Double, from start: NSRect, to target: NSRect) -> NSRect {
    func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
    return NSRect(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY),
                  width: mix(start.width, target.width), height: mix(start.height, target.height))
  }
}

/// What the compact panel's content reports about its composer: how tall it
/// is, how tall it is at rest, without an open list, menu, or details, and how
/// much of its height is room above the input for a list or menu that opens
/// upward, so the input stays where it was.
struct SelectionComposerReport: Equatable, Sendable {
  var height: CGFloat
  var restingHeight: CGFloat
  var roomAbove: CGFloat

  init(height: CGFloat, restingHeight: CGFloat? = nil, roomAbove: CGFloat = 0) {
    self.height = height
    self.restingHeight = restingHeight ?? height
    self.roomAbove = roomAbove
  }
}

/// Carries the compact panel's composer report up to the window, which
/// posts it to the controller. The tallest report wins.
struct SelectionComposerHeight: PreferenceKey {
  static let defaultValue = SelectionComposerReport(height: 0)
  static func reduce(value: inout SelectionComposerReport, nextValue: () -> SelectionComposerReport) {
    let next = nextValue()
    if next.height > value.height { value = next }
  }
}

/// What summoning Enigma could leave behind: the open chat, as plain values.
struct ChatReturnState: Equatable {
  /// The open chat's last use: its last activity, or a request starting,
  /// streaming or ending, failed or not. Nil when no chat with messages is
  /// open: then there's nothing to leave.
  var lastUsedAt: Date?
  /// Unsent text, a screenshot, or files in the composer, a sent message open
  /// in its editor, queued messages, a selection revision not yet applied or
  /// dismissed, or a File Mode edit waiting on "Use Codex".
  var hasUnsentWork = false
  /// A reply, file work, or a model operation holding the chat.
  var isBusy = false
  /// A selection is still attached to the open chat.
  var hasSelection = false
  /// A new chat set a draft aside, which only the window offers to restore.
  var holdsDraft = false
  /// The menu bar's dot is on: a reply or a question waits here.
  var hasWaitingReply = false

  /// Nothing to come back to: Enigma can open on a new question.
  var isEmpty: Bool { lastUsedAt == nil && !hasUnsentWork && !isBusy && !hasSelection && !holdsDraft && !hasWaitingReply }
}

extension ChatReturnState {
  /// What restarting would lose, for an update or not. The tour's temporary chat is only its example.
  @MainActor static func unfinishedWork(chat: ChatViewModel, screen: ScreenComposerCoordinator?) -> UnfinishedWork {
    UnfinishedWork(isReplying: chat.isWritingReply, isChangingFiles: chat.files.isWorking && !chat.isWritingReply,
                   isInstallingModel: chat.isInstallingModel,
                   isTemporaryChat: chat.isTemporaryChat && !chat.messages.isEmpty && !GuidedTour.shared.isActive,
                   hasUnsentMessage: hasDraft(screen) || screen?.heldDraft != nil || !chat.messageQueue.isEmpty
                     || chat.isEditingMessage)
  }

  @MainActor private static func hasDraft(_ screen: ScreenComposerCoordinator?) -> Bool {
    screen.map { !$0.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.attachment != nil } ?? false
  }

  @MainActor init(chat: ChatViewModel, screen: ScreenComposerCoordinator?) {
    if let session = chat.selectedSession, !session.messages.isEmpty {
      lastUsedAt = max(session.lastActivityAt, chat.lastRequestActivityAt ?? .distantPast)
    }
    var awaitsCodex = false
    if case .cloudRequired = chat.files.protectedWrite { awaitsCodex = true }
    hasUnsentWork = Self.hasDraft(screen) || !chat.messageQueue.isEmpty || chat.files.selection != nil
      || chat.isEditingMessage || chat.hasPendingSelectionRevision || awaitsCodex
    isBusy = chat.isBusy
    hasSelection = !chat.attachedContexts.isEmpty
    holdsDraft = screen?.heldDraft != nil
  }
}

/// When summoning Enigma opens a new chat instead of the one the user left:
/// once it has been neither shown nor used for more than `awayLimit`. Only
/// time hidden counts, so a window left open behind other apps comes back to
/// the same chat. A chat with nothing in it, unsent work, a running reply, or
/// one that waits to be read is never left.
enum ChatReturnPolicy {
  static let awayLimit: TimeInterval = 5 * 60

  /// `chat` is read only once the panel has been hidden long enough.
  static func startsNewChat(hiddenAt: Date?, now: Date, chat: @autoclosure () -> ChatReturnState) -> Bool {
    guard let hiddenAt, now.timeIntervalSince(hiddenAt) > awayLimit else { return false }
    let chat = chat()
    guard let lastUsedAt = chat.lastUsedAt, !chat.hasUnsentWork, !chat.isBusy,
          !chat.hasWaitingReply else { return false }
    return now.timeIntervalSince(max(hiddenAt, lastUsedAt)) > awayLimit
  }
}

@MainActor
final class SpotlightPanelController: NSObject, NSWindowDelegate {
  private let panel: SpotlightPanel
  private let sizeStore: PanelSizeStore
  private let hideApp: @MainActor () -> Void
  private let reduceMotion: @MainActor () -> Bool
  /// The visible part of the screen the panel is on. Tests set their own geometry.
  private let visibleFrame: @MainActor (NSWindow) -> NSRect?
  private var welcomeObservation: AnyCancellable?
  /// The window's own size, while setup or the tour has it at another.
  private var normalSize: NSSize?
  /// Set while the window is the compact panel.
  private var compact: CompactPanel?
  var isSelectionComposer: Bool { compact != nil }
  var isQuestionPanel: Bool { compact?.kind == .question }
  private let opensPanel: @MainActor () -> Bool
  /// The latest composer the content reported, also for the next panel's first size.
  private(set) var selectionComposer: SelectionComposerReport?
  private var currentMove: PanelMove?
  private var presence = PanelPresence.unopened
  var isCapturingScreen: Bool { presence.isCapturing }
  private let now: @MainActor () -> Date
  private let chatState: @MainActor () -> ChatReturnState
  /// Whether the menu bar's dot is on. Set at launch.
  var hasWaitingReply: @MainActor () -> Bool = { false }
  let unfinishedWork: @MainActor () -> UnfinishedWork
  private let captureSelection: @MainActor (_ isSummon: Bool) async -> SelectionCapture
  private let activeVisibleFrame: @MainActor () -> NSRect?
  /// When the user last hid the panel, for `ChatReturnPolicy`; nil while it's shown.
  var hiddenAt: Date? { presence.hiddenSince }
  var isVisible: Bool { panel.isVisible && !isCapturingScreen }
  /// Shown and not left behind System Settings (`SystemSettingsWindowOrder`): the summon shortcut brings a
  /// covered panel forward instead of hiding it.
  private var isInFront: Bool { isVisible && (panel.level == .floating || panel.isKeyWindow) }

  init(
    sizeStore: PanelSizeStore = PanelSizeStore(),
    contentView: NSView? = nil,
    welcomeSetup: WelcomeSetup? = nil,
    reduceMotion: @escaping @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
    visibleFrame: @escaping @MainActor (NSWindow) -> NSRect? = { $0.screen?.visibleFrame },
    now: @escaping @MainActor () -> Date = { .now },
    chatState: (@MainActor () -> ChatReturnState)? = nil,
    /// Whether the summon shortcut opens a new question in the compact panel.
    opensPanel: (@MainActor () -> Bool)? = nil,
    // Summoned with the open chat's text still selected, Enigma comes back to that chat.
    captureSelection: @escaping @MainActor (_ returnsToChat: Bool) async -> SelectionCapture = { returnsToChat in
      let open = returnsToChat ? ChatViewModel.shared.attachedContexts.map(\.id) : []
      return await SelectionContextService.shared.capture(openContextIDs: Set(open))
    },
    activeVisibleFrame: @escaping @MainActor () -> NSRect? = {
      let pointer = NSEvent.mouseLocation
      return (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame
    },
    // Hiding the test host would hide the windows of every later test.
    hideApp: @escaping @MainActor () -> Void = { if !TestHost.isActive { NSApp.hide(nil) } }
  ) {
    self.hideApp = hideApp
    self.captureSelection = captureSelection
    // Content given by a test may not have a panel to show.
    let isApp = contentView == nil
    self.opensPanel = opensPanel ?? { isApp && StartPreferences.shared.summonOpens == .panel }
    self.activeVisibleFrame = activeVisibleFrame
    self.sizeStore = sizeStore
    self.now = now
    // The window's own composer, so its unsent draft counts. Content given
    // by a test brings its own state.
    let screen = contentView == nil ? ScreenComposerCoordinator() : nil
    self.chatState = chatState ?? { ChatReturnState(chat: .shared, screen: screen) }
    unfinishedWork = { ChatReturnState.unfinishedWork(chat: .shared, screen: screen) }
    self.reduceMotion = reduceMotion
    self.visibleFrame = visibleFrame
    panel = SpotlightPanel(
      contentRect: NSRect(origin: .zero, size: sizeStore.load()),
      styleMask: [.borderless, .nonactivatingPanel, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    super.init()

    panel.delegate = self
    panel.title = "Enigma"
    // Best-effort exclusion for capture clients that honor the legacy window flag.
    // ScreenCaptureKit may still include this window; keep it visible locally.
    panel.sharingType = .none
    panel.isFloatingPanel = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    // It opens and hides at once: a key pressed many times a day shouldn't wait for the system's animation.
    panel.animationBehavior = .none
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = true
    panel.minSize = PanelSizeStore.minimumSize
    panel.contentView = contentView ?? NSHostingView(
      rootView: AppShellView(cloudSettings: .shared, screen: screen ?? ScreenComposerCoordinator(), modelAdvisor: .shared,
                             searchSettings: .shared, startPreferences: .shared, welcomeSetup: .shared)
    )

    NotificationCenter.default.addObserver(self, selector: #selector(beginScreenCapture), name: .screenCaptureBegan, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(endScreenCapture), name: .screenCaptureEnded, object: nil)

    NotificationCenter.default.addObserver(self, selector: #selector(applicationHidden), name: NSApplication.didHideNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(giveKeyboardBackSoon), name: NSWindow.willCloseNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(giveKeyboardBackSoon), name: .windowOrderedOut, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(beginSelectionReplacement), name: .selectionReplacementBegan, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(endSelectionReplacement(_:)), name: .selectionReplacementEnded, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(openSelectionChatInWindow), name: .selectionChatOpenInWindowRequested, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(userDragBegan(_:)), name: .enigmaWindowDragBegan, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(userDragEnded(_:)), name: .enigmaWindowDragEnded, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(resizeSelectionComposer(_:)), name: .selectionComposerHeightChanged, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(restoreNormalPanel), name: .newChatRequested, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(restoreNormalPanel), name: .selectionPanelResetRequested, object: nil)
    // The tour's selection stop uses the real panel over a pretend document.
    NotificationCenter.default.addObserver(self, selector: #selector(tourStepAside), name: .guidedTourStepAside, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(tourComeBack), name: .guidedTourComeBack, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(tourSummon(_:)), name: .guidedTourSummon, object: nil)
    if let welcomeSetup {
      // The hands-on tour grows the window by its rail.
      welcomeObservation = welcomeSetup.$isPresented.combineLatest(GuidedTour.shared.$stop)
        .map { presented, guided -> WelcomeSizing in
          guided == .permissions ? .rail : guided != nil ? .tour : presented ? .welcome : .normal
        }
        .removeDuplicates()
        // The page keeps the window's width from the moment the tour starts,
        // so its rail never squeezes it before the window has grown.
        .handleEvents(receiveOutput: { [weak self] sizing in
          guard let self, sizing == .tour, GuidedTour.shared.layout == .page else { return }
          GuidedTour.shared.layout = .pageAndCard(pageWidth: self.panel.frame.width)
        })
        // @Published emits before storing the new value. Resizing synchronously
        // can lay out the hosting view with stale welcome/disabled state.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] sizing in self?.setWelcomeSizing(sizing) }
    }
    panel.onHide = { [weak self] in
      self?.hide()
    }
    panel.onShortcut = { [weak self] shortcut in
      self?.perform(shortcut) ?? false
    }
  }

  @objc private func beginSelectionReplacement() {
    finishMove()
    // The tour's pretend paste needs no focus handed back, so the
    // window fades aside for it.
    if GuidedTour.shared.stop == .selection {
      presence.stepAside(for: .tour)
      fadeOut()
      return
    }
    presence.stepAside(for: .paste)
    // A nonactivating panel can own keyboard focus while the source is already
    // frontmost. Activating that app alone does not release the panel's focus.
    panel.orderOut(nil)
  }

  @objc private func endSelectionReplacement(_ notification: Notification) {
    let staysHidden = (notification.object as? SelectionReplacementEnd)?.keepsWindowHidden == true
    switch presence {
    // The tour's pretend paste always comes back, to its card.
    case .aside(.tour, _): fadeIn()
    // The capture's end brings the window back.
    case .aside(.capture, _): return
    // After a paste the window stays hidden, the same as Escape hides it:
    // summoning Enigma again shows the same chat.
    case .aside(.paste, _) where staysHidden: hide(); return
    // Summoned again during the paste, it stays.
    case _ where staysHidden: return
    default: bringForward()
    }
    NotificationCenter.default.post(name: .panelPresented, object: nil)
  }

  private var selectionInvocation: Task<Void, Never>?

  /// The summon shortcut: hides Enigma, or opens it on a new question or the chat the user left.
  func summon() {
    guard !isCapturingScreen else { return }
    isInFront ? hide() : openForSummon()
  }

  /// The summon shortcut, when it also asks about selections: a
  /// fresh selection opens the selection panel, and anything else what `summon()` does.
  func summonOrSelect() {
    guard !isInFront else { hide(); return }
    summonSelectionContext(orElse: { [weak self] in self?.openForSummon() })
  }

  /// With no chat, draft or queue to come back to, a new question in the compact panel, if
  /// Settings says so; otherwise the window.
  private func openForSummon() {
    guard !isCapturingScreen else { return }
    // The tour's document has the screen: the shortcut takes the tour's step, if it's the next one.
    if presence.isAsideForTour { GuidedTour.shared.shortcutPressed(); return }
    // Back as it was left, with whatever was typed: in the window, if Settings says so now.
    if isQuestionPanel { opensPanel() ? presentQuestionPanel(startsNewChat: nil) : show(); return }
    let leavesChat = returnsToANewChat
    guard opensPanel(), !panel.isVisible, compact == nil || leavesChat, normalSize == nil,
          panel.attachedSheet == nil, !GuidedTour.shared.isActive, !GuidedTour.shared.isWaiting else { show(); return }
    let chat = chatToReturnTo
    guard chat.isEmpty || leavesChat && !chat.holdsDraft else { show(); return }
    presentQuestionPanel(startsNewChat: leavesChat)
  }

  /// The compact panel for a new question, always at the same spot of the pointer's display.
  /// `startsNewChat` is whether it leaves a chat for that, or nil to keep the question already there.
  private func presentQuestionPanel(startsNewChat: Bool?) {
    let visible = activeVisibleFrame() ?? panel.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    presentCompactPanel(.question, at: SelectionPanelPlacement.questionFrame(size: composerSize, visible: visible),
                        visible: visible) {
      if let startsNewChat { NotificationCenter.default.post(name: .questionPanelRequested, object: startsNewChat) }
    }
  }

  /// The selection shortcut. Only a captured selection replaces a chat with something unsent or
  /// running; `orElse` is the summon shortcut's fallback, which opens the window as it was.
  func summonSelectionContext(orElse: (() -> Void)? = nil) {
    // During the tour's selection stop, ⌥⌥ takes its step instead of reading another app.
    if GuidedTour.shared.stop == .selection { GuidedTour.shared.shortcutPressed(); return }
    guard !isCapturingScreen, selectionInvocation == nil else { return }
    // Setup and the tour have the window at another size, so the small panel couldn't show what was captured.
    guard normalSize == nil, !GuidedTour.shared.isWaiting else {
      // Until Enigma is opened after a login, nothing on screen says why, so setup or the tour comes up.
      if let orElse { orElse() } else if case .unopened = presence { show() }
      return
    }
    // The window can't become the small panel under a sheet, as in `openForSummon`. Nothing is captured,
    // so the open chat keeps its own selection.
    guard panel.attachedSheet == nil else { show(); return }
    let cursor = NSEvent.mouseLocation
    let screens = NSScreen.screens
    let pointerScreen = screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
    let visible = pointerScreen?.visibleFrame
    // Away long enough for a new chat, the text still selected starts one, as new text would.
    let returnsToChat = orElse != nil && !returnsToANewChat
    selectionInvocation = Task { [weak self, captureSelection] in
      let service = SelectionContextService.shared
      let capture = await captureSelection(returnsToChat)
      guard let self else { return }
      defer { self.selectionInvocation = nil }
      guard !self.isCapturingScreen else { service.discardTarget(); return }
      if case .attached(let context) = capture {
        let selection = service.selectionBounds()
        // Selected from the keyboard, the text can be on another display than the pointer.
        let index = SelectionPanelPlacement.screen(of: selection, pointer: cursor, in: screens.map(\.frame))
        self.presentSelectionContext(context, cursor: index == nil ? cursor : selection?.origin ?? cursor, selection: selection,
                                     visible: index.map { screens[$0].visibleFrame } ?? visible)
        return
      }
      if let orElse { orElse(); return }
      guard case .nothing(let notice) = capture else { return }
      let chat = self.chatState()
      guard chat.hasUnsentWork || chat.isBusy else {
        service.beginWithoutSelection()
        self.presentSelectionContext(nil, cursor: cursor, selection: nil, visible: visible)
        return
      }
      self.show()
      NotificationCenter.default.post(name: .selectionNotCaptured, object: notice)
    }
  }

  func presentSelectionContext(_ context: ConversationContext?, cursor: NSPoint, selection: NSRect?, visible: NSRect?) {
    // The tour's selection stop opens it while the tour has the window enlarged.
    guard normalSize == nil || GuidedTour.shared.stop == .selection else { return }
    let visible = visible ?? panel.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    presentCompactPanel(.selection, at: SelectionPanelPlacement.frame(size: composerSize, cursor: cursor, selection: selection,
                                                                      visible: visible), visible: visible) {
      NotificationCenter.default.post(name: .selectionContextRequested, object: context)
    }
  }

  /// Opens the compact panel at `frame`; `prepare` sets up its chat before it's shown.
  private func presentCompactPanel(_ kind: CompactPanel.Kind, at frame: NSRect, visible: NSRect, prepare: () -> Void) {
    finishMove()
    compact = CompactPanel(kind: kind, windowFrame: compact?.windowFrame ?? panel.frame, restingTop: frame.maxY, placedFrame: frame)
    panel.minSize = NSSize(width: 640, height: 72)
    panel.setFrame(frame, display: true)
    restCompactPanel(in: visible)
    prepare()
    cancelFade()
    bringForward()
    NotificationCenter.default.post(name: .panelPresented, object: nil)
  }

  /// Where the compact panel is now is its resting place, so later resizing grows from here, and lists open
  /// above or below for the room it has here. `roomAbove` is the part of its height that an open list takes.
  private func restCompactPanel(in visible: NSRect?, roomAbove: CGFloat = 0) {
    compact?.restingTop = panel.frame.maxY - roomAbove
    compact?.placedFrame = panel.frame
    guard let visible else { return }
    NotificationCenter.default.post(name: .selectionPanelPlaced, object: panel.frame.minY - visible.minY)
  }

  /// The panel opens at its last reported resting height, so it doesn't jump
  /// on arrival, or at its first size before anything has been reported.
  private var composerSize: NSSize {
    guard let report = selectionComposer, report.height > 0 else {
      return SelectionPanelMotion.composerSize
    }
    return NSSize(width: SelectionPanelMotion.composerSize.width, height: max(72, report.restingHeight))
  }

  /// The content reports its composer's height.
  @objc private func resizeSelectionComposer(_ notification: Notification) {
    guard let report = notification.object as? SelectionComposerReport,
          let placed = compact?.placedFrame, report.height.isFinite else { return }
    let previous = selectionComposer
    selectionComposer = report
    guard let visible = visibleFrame(panel) else { return }
    var frame = panel.frame
    frame.size.height = min(max(72, report.height), visible.height)
    // Someone moved the panel: where it is now is its new resting place.
    if panel.frame != placed { compact?.restingTop = panel.frame.maxY - (previous?.roomAbove ?? 0) }
    // The input stays in place: the panel grows down from its resting top, or
    // up by the room a list or menu needs above the input. Pushed up
    // to fit the screen, it comes back once the list closes. Wherever the
    // user has moved it, it stays on the visible screen.
    let top = (compact?.restingTop ?? panel.frame.maxY) + report.roomAbove
    frame.origin.y = min(max(top - frame.height, visible.minY), visible.maxY - frame.height)
    frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
    if abs(frame.height - panel.frame.height) > 1 || abs(frame.minY - panel.frame.minY) > 1
        || abs(frame.minX - panel.frame.minX) > 1 {
      panel.setFrame(frame, display: true)
    }
    compact?.placedFrame = panel.frame
  }

  /// Moves the panel to `target`: on the spring while it's on screen, or at
  /// once with Reduce Motion. The window's minimum size applies once it's
  /// there, and the content hears that it has settled.
  private func move(to target: NSRect, completion: (() -> Void)? = nil) {
    // A new move starts from wherever the last one had reached.
    currentMove?.cancel()
    currentMove = nil
    guard !reduceMotion(), panel.isVisible else {
      panel.setFrame(target, display: true)
      panel.minSize = PanelSizeStore.minimumSize
      NotificationCenter.default.post(name: .selectionPanelSettled, object: nil)
      completion?()
      return
    }
    let duration = SelectionPanelMotion.settlingDuration()
    let link = panel.displayLink(target: self, selector: #selector(stepMove(_:)))
    link.add(to: .main, forMode: .common)
    let deadline = Task { [weak self] in
      try? await Task.sleep(for: .seconds(duration + 0.25))
      guard !Task.isCancelled else { return }
      self?.finishMove()
    }
    currentMove = PanelMove(link: link, deadline: deadline, start: panel.frame, target: target, duration: duration,
                            completion: completion)
  }

  /// One step of the move, at the time the frame will reach the screen.
  @objc private func stepMove(_ link: CADisplayLink) {
    guard let move = currentMove else { link.invalidate(); return }
    let began = move.began ?? link.timestamp
    currentMove?.began = began
    let seconds = link.targetTimestamp - began
    guard seconds < move.duration else { finishMove(); return }
    let progress = SelectionPanelMotion.springProgress(at: seconds)
    panel.setFrame(SelectionPanelMotion.frame(at: progress, from: move.start, to: move.target), display: true)
  }

  /// A running move jumps to its end.
  private func finishMove() {
    guard let move = currentMove else { return }
    move.cancel()
    currentMove = nil
    panel.setFrame(move.target, display: true)
    panel.minSize = PanelSizeStore.minimumSize
    NotificationCenter.default.post(name: .selectionPanelSettled, object: nil)
    move.completion?()
  }

  /// Sending a question, ⌘O, or the Open in window button, at any point in
  /// the panel: its chat becomes the main window's, which moves to the
  /// window's normal size, centered on the screen the panel is on.
  @objc func openSelectionChatInWindow() {
    finishMove()
    guard let normal = compact?.windowFrame else { return }
    compact = nil
    let frame = visibleFrame(panel).map { fittedFrame(for: normal.size, in: $0) } ?? normal
    NotificationCenter.default.post(name: .selectionChatOpenedInWindow, object: nil)
    move(to: frame)
    // A click on the pretend document's card leaves Return with
    // the document. The chat in the window takes it back.
    if GuidedTour.shared.stop == .selection { panel.makeKey() }
  }

  /// The user started dragging the panel: a running move into the window
  /// jumps to its end, so the drag moves the window at its final size.
  @objc private func userDragBegan(_ notification: Notification) {
    guard notification.object as? NSWindow === panel else { return }
    finishMove()
  }

  @objc private func userDragEnded(_ notification: Notification) {
    guard notification.object as? NSWindow === panel, compact != nil else { return }
    restCompactPanel(in: visibleFrame(panel), roomAbove: selectionComposer?.roomAbove ?? 0)
  }

  /// The window fades aside for the tour's pretend document,
  /// which rises in its place.
  @objc private func tourStepAside() {
    finishMove()
    presence.stepAside(for: .tour)
    fadeOut()
  }

  /// Back as the window, wherever the tour left it.
  @objc private func tourComeBack() {
    if compact != nil { restoreNormalPanel() }
    fadeIn()
  }

  /// Fades the window out, then takes it off the screen.
  private func fadeOut(duration: Double = 0.22) {
    guard !reduceMotion(), panel.isVisible else { orderOutQuietly(); return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      panel.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        // Shown again since, it stays.
        guard let self else { return }
        if case .shown = self.presence { return }
        self.orderOutQuietly()
      }
    }
  }

  /// Brings the window back, fading in if it was away.
  private func fadeIn(duration: Double = 0.28) {
    let reduce = reduceMotion()
    if !panel.isVisible { panel.alphaValue = reduce ? 1 : 0 }
    bringForward()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = reduce ? 0 : duration
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().alphaValue = 1
    }
  }

  /// Shows the window in front, with the keyboard, and no longer counts it as hidden.
  private func bringForward() {
    guard !isCapturingScreen else { return }
    presence = .shown
    panel.orderFrontRegardless()
    panel.makeKey()
  }

  /// Fully there at once, also in the middle of a fade.
  private func cancelFade() {
    guard panel.alphaValue < 1 else { return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      panel.animator().alphaValue = 1
    }
  }

  /// Off the screen, back at full opacity for next time.
  private func orderOutQuietly() {
    panel.orderOut(nil)
    panel.alphaValue = 1
  }

  /// The real panel, under the pretend document's selected line.
  @objc private func tourSummon(_ notification: Notification) {
    guard let selection = (notification.object as? NSValue)?.rectValue else { return }
    let screen = NSScreen.screens.first { $0.frame.intersects(selection) } ?? NSScreen.main
    presentSelectionContext(TourScene.context, cursor: NSPoint(x: selection.minX, y: selection.minY),
                            selection: selection, visible: screen?.visibleFrame)
  }

  @objc private func restoreNormalPanel() {
    finishMove()
    guard let frame = compact?.windowFrame else { return }
    compact = nil
    panel.minSize = PanelSizeStore.minimumSize
    // The window stays on the display the panel is on; the one it came from may even be gone.
    let visible = visibleFrame(panel)
    let restored = if let visible, !visible.intersects(frame) { fittedFrame(for: frame.size, in: visible) } else { frame }
    panel.setFrame(restored, display: true)
    NotificationCenter.default.post(name: .selectionPanelRestored, object: nil)
  }

  private var chatToReturnTo: ChatReturnState {
    var chat = chatState()
    chat.hasWaitingReply = hasWaitingReply()
    return chat
  }

  /// Whether showing the panel now starts a new chat. Never during the tour, which a new chat ends:
  /// it waits while people are in System Settings.
  private var returnsToANewChat: Bool {
    !panel.isVisible && !GuidedTour.shared.isActive && ChatReturnPolicy.startsNewChat(hiddenAt: hiddenAt, now: now(), chat: chatToReturnTo)
  }

  /// The window, as the menu bar and reopening the app ask for it.
  func show() {
    guard !isCapturingScreen else { return }
    // The window isn't opened over the tour's document. The tour brings it back.
    if presence.isAsideForTour { TourDocumentWindow.shared.bringForward(); return }
    // A question left in the compact panel comes along.
    if isQuestionPanel {
      openSelectionChatInWindow()
      // The window is centered on the pointer's display below, so it doesn't glide there first.
      finishMove()
    }
    // Back after more than five minutes away: a new chat, through the same
    // path as ⌘N, so a compact panel returns to the window too. Applied and
    // laid out before the panel is ordered front, so it opens on the new chat.
    if returnsToANewChat {
      NotificationCenter.default.post(name: .newChatRequested, object: nil)
      panel.contentView?.layoutSubtreeIfNeeded()
    }
    cancelFade()
    centerOnActiveDisplay()
    bringForward()
    NotificationCenter.default.post(name: .panelPresented, object: nil)
  }

  /// Opened by someone, Enigma shows its window. Opened by macOS at login it shows nothing, but is ready for
  /// its first shortcut: the view has started, and a small panel has a place to open its window.
  func launch(atLogin: Bool) {
    guard atLogin else { show(); return }
    GuidedTour.shared.waitsForWindow = true
    centerOnActiveDisplay()
    panel.contentView?.layoutSubtreeIfNeeded()
  }

  @objc private func beginScreenCapture() {
    guard !isCapturingScreen else { return }
    finishMove()
    let others = NSApp.windows.filter { $0 !== panel && $0.isVisible }
    presence.stepAside(for: .capture(others))
    others.forEach { $0.orderOut(nil) }
    // Removing the panel from the window server avoids capturing it and gives
    // SwiftUI a fresh compositor surface when the panel is restored. Keeping an
    // ordered window at zero alpha can leave that surface transparent after the
    // system screenshot picker disconnects on macOS 26.
    panel.orderOut(nil)
  }

  @objc private func endScreenCapture() {
    guard case .aside(.capture(let others), _) = presence else { return }
    others.forEach { $0.orderFrontRegardless() }
    presence = .shown
    bringForward()
    panel.contentView?.needsLayout = true
    panel.contentView?.needsDisplay = true
    NotificationCenter.default.post(name: .panelPresented, object: nil)
  }

  /// ⌘H hides the whole app, which counts as hiding the panel.
  @objc private func applicationHidden() {
    if !isCapturingScreen, hiddenAt == nil { hide() }
  }

  func hide() {
    // Esc or ⌥⌃ during the tour leaves it, as End tour does. The tour's own
    // step aside orders the window out quietly instead. At the permissions
    // stop hiding is how people reach System Settings, so the tour waits there,
    // and a restart for Screen Recording still resumes it.
    if GuidedTour.shared.isActive, GuidedTour.shared.stop != .permissions { GuidedTour.shared.requestFinish() }
    finishMove()
    presence.hide(at: now(), isOnScreen: panel.isVisible)
    panel.orderOut(nil)
    NotificationCenter.default.post(name: .panelHidden, object: nil)
    giveKeyboardBackSoon()
  }

  /// Settings makes Enigma the active app, and it stays so with every window gone, keeping the keyboard
  /// from the app behind it. Hiding the app hands it back. Next turn, once a closing window has gone and
  /// any window opened in its place is there.
  @objc private func giveKeyboardBackSoon() {
    DispatchQueue.main.async { [weak self] in
      guard let self, NSApp.isActive, !NSApp.isHidden, !self.isCapturingScreen,
            // The menu bar icon is a window too, and stays.
            !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey && $0.level < .statusBar }) else { return }
      self.hideApp()
    }
  }

  /// A resize started while the panel moves into the window starts from the
  /// window's final frame, as a drag does.
  func windowWillStartLiveResize(_ notification: Notification) {
    finishMove()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard normalSize == nil, compact == nil else { return }
    sizeStore.save(panel.frame.size)
  }

  private enum WelcomeSizing { case normal, welcome, tour, rail }

  /// The welcome is at least 1280 by 860; the tour adds its rail on the right,
  /// so the page keeps its width. Back to the saved size after both.
  private func setWelcomeSizing(_ sizing: WelcomeSizing) {
    let size: NSSize
    let animates: Bool
    switch sizing {
    case .normal:
      guard let previous = normalSize else { return }
      size = previous
      normalSize = nil
      animates = true
    case .welcome, .tour, .rail:
      // The compact panel's size isn't the window's to go back to.
      if normalSize == nil { restoreNormalPanel() }
      let base = normalSize ?? panel.frame.size
      animates = normalSize != nil
      normalSize = base
      let width = max(1280, base.width) + (sizing == .welcome ? 0 : GuidedTourPlacement.railWidth)
      size = NSSize(width: width, height: max(860, base.height))
    }
    let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
    let centered = visible.map { fittedFrame(for: size, in: $0) }
      ?? NSRect(origin: panel.frame.origin, size: size)
    let frame = sizing == .rail ? visible.map { GuidedTourPlacement.railFrame(tour: centered, in: $0) } ?? centered
      : centered
    // The page keeps its width while the window grows by the tour's rail,
    // which the window's edge uncovers, and while it shrinks back, until the
    // window is narrower than the page. Nothing in the page reflows for it.
    let tour = GuidedTour.shared
    switch sizing {
    case .tour:
      let page = frame.width - GuidedTourPlacement.railWidth
      // On a screen too narrow for the page and its rail, the page narrows
      // on the window's spring instead of at once.
      if animates, let current = tour.pageWidth, abs(current - page) > 0.5 {
        withAnimation(EnigmaMotion.panelToWindow.animation) { tour.layout.setPageWidth(page) }
      } else {
        tour.layout.setPageWidth(page)
      }
    case .normal: if let page = tour.pageWidth { tour.layout.setPageWidth(max(page, frame.width)) }
    // From the card alone, once the window has grown.
    case .welcome: if !tour.showsOnlyRail { tour.layout = .page }
    case .rail: tour.layout = .card(pageWidth: tour.pageWidth ?? centered.width - GuidedTourPlacement.railWidth)
    }
    let settled: (() -> Void)? = switch sizing {
    case .normal, .welcome: { GuidedTour.shared.layout = .page }
    // Resized by hand, the card's window can't be made narrower than the card.
    case .rail: { [weak self] in self?.panel.minSize = NSSize(width: GuidedTourPlacement.railWidth, height: 420) }
    case .tour: { GuidedTour.shared.layout.showPage() }
    }
    // Growing for the tour and settling back afterwards move on the window's
    // spring; the welcome opens at its size.
    if animates {
      move(to: frame, completion: settled)
    } else {
      panel.setFrame(frame, display: true)
      settled?()
    }
  }

  /// Resized by hand during the tour, the page takes the new
  /// width beside its rail.
  func windowDidResize(_ notification: Notification) {
    guard currentMove == nil, !isSelectionComposer, GuidedTour.shared.isActive,
          case .pageAndCard = GuidedTour.shared.layout else { return }
    GuidedTour.shared.layout = .pageAndCard(pageWidth: panel.frame.width - GuidedTourPlacement.railWidth)
  }

  /// The window's size after it was cut to fit a small display.
  private var cutSize: NSSize?

  /// A window of `size` centered in `visible`, at the size last chosen if it's still at one it was cut
  /// to. Cutting it is remembered, for the next bigger display.
  private func fittedFrame(for size: NSSize, in visible: NSRect) -> NSRect {
    let chosen = size == cutSize ? sizeStore.load() : size
    let frame = PanelSizeStore.centeredFrame(size: chosen, in: visible)
    // Setup's, the tour's and the compact panel's sizes aren't the person's.
    if normalSize == nil, compact == nil { cutSize = frame.size == chosen ? nil : frame.size }
    return frame
  }

  private func centerOnActiveDisplay() {
    guard let visibleFrame = activeVisibleFrame() else { return }

    let centeredFrame = fittedFrame(for: panel.frame.size, in: visibleFrame)
    // At the tour's permissions stop it stays the card at the right edge, clear of System Settings.
    panel.setFrame(GuidedTour.shared.showsOnlyRail
                   ? GuidedTourPlacement.railFrame(tour: centeredFrame, in: visibleFrame) : centeredFrame, display: true)
    if compact != nil { restCompactPanel(in: visibleFrame, roomAbove: selectionComposer?.roomAbove ?? 0) }
  }

  /// Returns false for a shortcut that does nothing here, so it is not consumed.
  private func perform(_ shortcut: PanelShortcut) -> Bool {
    let name: Notification.Name
    switch shortcut {
    case .toggleSidebar:
      // The history belongs to the window; the selection panel has none, and
      // the shortcut is left unhandled there.
      guard compact == nil else { return false }
      NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
      return true
    case .openInWindow:
      // Only the selection panel's chat opens in the window; elsewhere the key
      // is left unhandled rather than swallowed.
      // The tour moves its chat into the window on its own send.
      guard compact != nil, !GuidedTour.shared.isActive else { return false }
      openSelectionChatInWindow()
      return true
    case .fileMode: name = .fileModeRequested
    case .newChat: name = .newChatRequested
    case .modePalette: name = .modePaletteRequested
    case .stopStreaming: name = .stopStreamingRequested
    // Under a reply in the window; the selection panel has neither button's shortcut.
    case .copyReply, .regenerateReply:
      guard compact == nil else { return false }
      name = shortcut == .copyReply ? .copyReplyRequested : .regenerateReplyRequested
    case .cycleRecentChat: name = .recentChatCycleRequested
    case .settings: name = .settingsRequested
    }
    NotificationCenter.default.post(name: name, object: nil)
    return true
  }
}

private final class SpotlightPanel: NSPanel {
  var onHide: (() -> Void)?
  /// Returns whether the shortcut was handled; an unhandled one goes on down the responder chain.
  var onShortcut: ((PanelShortcut) -> Bool)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53, handleEscape() { return }
    super.keyDown(with: event)
  }

  /// A reply's selectable text takes focus when clicked and keeps Escape, so
  /// Escape is handled here before it reaches anything but an editable text view
  /// (the composer, a field), which still gets it for its command list or marked text.
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == 53, (firstResponder as? NSTextView)?.isEditable != true, handleEscape() { return }
    super.sendEvent(event)
  }

  /// False leaves the key to the input method that is composing.
  private func handleEscape() -> Bool {
    switch EscapeTarget.current(in: self) {
    case .inputMethod: return false
    case .commandList(let completion): completion.dismiss()
    case .menu(let menu): menu.escape()
    case .opened(let opened): opened.escape()
    case .window: onHide?()
    }
    return true
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.keyCode == 53 { return handleEscape() }
    // The shortcuts chosen in Settings → Shortcuts.
    switch ShortcutStore.shared.action(for: event) {
    case .panel(let shortcut)?:
      if onShortcut?(shortcut) == true { return true }
    case .command(let command)?:
      NotificationCenter.default.post(name: .commandShortcutPressed, object: command)
      return true
    default:
      break
    }
    if returnsToTheEnd(event) {
      NotificationCenter.default.post(name: .chatEndRequested, object: nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

extension SpotlightPanel {
  /// ⌘↓ goes back to the end of the chat, except in a field with text, where it moves the caret.
  private func returnsToTheEnd(_ event: NSEvent) -> Bool {
    guard event.keyCode == 125,
          event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return false }
    guard let editor = firstResponder as? NSTextView, editor.isEditable else { return true }
    return editor.string.isEmpty
  }
}

/// System Settings is the one app allowed in front of Enigma (owner, 2026-11-01): while it's the active
/// app, Enigma's floating windows drop to the normal level, so a permission's pane is never hidden behind
/// the chat or Settings. Any other app becoming active, Enigma included, floats them again.
@MainActor
final class SystemSettingsWindowOrder {
  static let shared = SystemSettingsWindowOrder()
  static let systemSettingsBundleID = "com.apple.systempreferences"
  private let windows: () -> [NSWindow]
  /// Each lowered window and the level it returns to.
  private var lowered: [(window: NSWindow, level: NSWindow.Level)] = []
  private var observer: NSObjectProtocol?

  init(windows: @escaping () -> [NSWindow] = { NSApp.windows }) {
    self.windows = windows
  }

  func start() {
    guard observer == nil else { return }
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] notification in
      let id = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
      MainActor.assumeIsolated { self?.applicationActivated(bundleID: id) }
    }
  }

  func applicationActivated(bundleID: String?) {
    if bundleID == Self.systemSettingsBundleID {
      // Up to `.floating` only: never the status item, menus or alerts.
      for window in windows() where window.level.rawValue > NSWindow.Level.normal.rawValue
        && window.level.rawValue <= NSWindow.Level.floating.rawValue && !lowered.contains(where: { $0.window === window }) {
        lowered.append((window, window.level))
        window.level = .normal
      }
    } else {
      lowered.forEach { $0.window.level = $0.level }
      lowered = []
    }
  }
}
