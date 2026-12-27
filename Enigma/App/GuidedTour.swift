import AppKit
import Combine
import SwiftUI

/// The tour in the main window, fully scripted: Return or the card's button
/// takes each next beat. A stop has one or more steps: a question that types
/// itself into the composer and plays a scripted reply in a temporary chat,
/// a new chat, or a beat of the selection stop, which runs the real selection
/// panel against a pretend document in its own window.
@MainActor
final class GuidedTour: ObservableObject {
  static let shared = GuidedTour()
  /// The stop to pick up at when Enigma restarts mid-tour, as Screen Recording needs.
  static let progressKey = "guidedTour.stop.v1"

  enum Stop: Int, CaseIterable {
    case ask, code, keys, selection, files, messages, newChat, modes, permissions, done
  }

  /// The four stops for day one, then the end. The numbers above are saved, so they don't follow this order.
  nonisolated static let main: [Stop] = [.ask, .keys, .selection, .permissions, .done]
  /// What "Show me more" goes on to, and Help opens one at a time.
  nonisolated static let more: [Stop] = [.code, .files, .messages, .newChat, .modes]

  /// Where the current step is: typing, ready for Return, playing, or the stop is done.
  enum Beat { case typing, ready, playing, finished }

  /// What a press of Return asks the window to do.
  enum Action {
    case send(TourDemo), newChat
    /// Replace text on the selection stop's revision card.
    case replace
    /// Send on the approval card.
    case approveSend
  }

  @Published private(set) var stop: Stop?
  /// The stops this tour goes through, in order.
  @Published private(set) var route = GuidedTour.main
  @Published private(set) var stepIndex = 0
  @Published private(set) var beat: Beat = .finished
  /// What the composer shows while a demo types itself.
  @Published private(set) var draft = ""
  /// The selection stop's pretend document.
  @Published var scene = TourScene()
  /// The character perches on the card, except while a scripted reply plays.
  @Published var characterOnCard = true
  /// Measured by the card, so the character's perch can sit on it.
  @Published var cardHeight: CGFloat = 220
  /// The tour picked up again after a restart, for the card's welcome back.
  @Published private(set) var resumed = false
  /// Set by the window, also while it grows for the tour and shrinks back.
  @Published var layout = TourWindowLayout.page
  var pageWidth: CGFloat? { layout.pageWidth }
  var showsOnlyRail: Bool { layout.showsOnlyCard }
  /// Which permissions are on, and which Turn on… was pressed for. Kept here, because the card is made again for
  /// each stop. Contacts and Automation aren't the tour's, so they aren't checked.
  private(set) lazy var permissions = MacPermissionState { [.contacts, .automation].contains($0) ? nil : $0.isGranted }

  private let defaults: UserDefaults
  /// Tests share the app's defaults, so their tours never save or resume progress.
  private let persists: Bool
  /// Set once an existing user takes or declines the tour's invite.
  nonisolated static let inviteKey = "guidedTour.invite.v1"
  @Published private(set) var inviteDismissed = false
  private var typing: Task<Void, Never>?
  private var playing: Task<Void, Never>?
  private var lastAdvance = Date.distantPast
  /// Replaced in tests, which would otherwise wait between presses.
  var now: () -> Date = { Date() }
  private var newChatObserver: NSObjectProtocol?
  private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  init(defaults: UserDefaults = EnigmaStorage.defaults, persists: Bool = !TestHost.isActive) {
    self.defaults = defaults
    self.persists = persists
    // ⌘N or New chat at the new-chat step counts as doing it.
    newChatObserver = NotificationCenter.default.addObserver(forName: .newChatRequested, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isActive else { return }
        // ⌘N is the new-chat stop's step; anywhere else it leaves the tour.
        // Return on the card has already taken the step by the time its new chat arrives.
        guard self.stop == .newChat else { self.requestFinish(); return }
        if self.beat == .ready, self.currentStep?.kind == .newChat { self.stepFinished() }
      }
    }
  }

  var isActive: Bool { stop != nil }

  /// Opened at login, Enigma has nothing on screen, and the tour's selection stop opens a window of its own.
  /// So a tour to pick up again waits until Enigma is opened.
  var waitsForWindow = false

  /// Where a restart left the tour, until it's picked up there.
  private var savedStop: Stop? {
    guard persists, stop == nil, defaults.object(forKey: Self.progressKey) != nil else { return nil }
    return Stop(rawValue: defaults.integer(forKey: Self.progressKey))
  }

  /// The tour picks up as soon as Enigma is opened, so it opens as its window.
  var isWaiting: Bool { waitsForWindow && savedStop != nil }

  func windowOpened() {
    guard waitsForWindow else { return }
    waitsForWindow = false
    resumeIfInterrupted()
  }

  /// Where the rail starts in a window `width` wide: beside the page, which
  /// keeps its width while the window resizes for the tour, or at the
  /// window's right edge while the window is only the rail.
  func railMinX(in width: CGFloat) -> CGFloat {
    if showsOnlyRail { return width - GuidedTourPlacement.railWidth }
    return pageWidth.map { min($0, width) } ?? width - GuidedTourPlacement.railWidth
  }

  var currentStep: TourStep? {
    guard let steps = stop?.steps, steps.indices.contains(stepIndex) else { return nil }
    return steps[stepIndex]
  }

  func begin() {
    // Taking the tour, from Replay too, retires the invite.
    if persists { defaults.set(true, forKey: Self.inviteKey) }
    inviteDismissed = true
    route = Self.main
    go(route[0])
  }

  /// The done card's "Show me more".
  func showMore() {
    route = Self.more + [.done]
    go(route[0])
  }

  /// One stop on its own, from Help.
  func show(_ stop: Stop) {
    route = [stop, .done]
    go(stop)
  }

  /// The done card offers the other stops only after the main ones.
  var offersMore: Bool { stop == .done && route == Self.main }

  /// Where `stop` is among the stops that show something, e.g. (2, 4). Nil at the end, and for a stop on its own.
  func position(of stop: Stop) -> (number: Int, count: Int)? {
    let stops = route.filter { $0 != .done }
    guard stops.count > 1, let index = stops.firstIndex(of: stop) else { return nil }
    return (index + 1, stops.count)
  }

  func canGoBack(from stop: Stop) -> Bool { route.first != stop }

  /// Existing users, set up before this launch, are invited to the tour once.
  nonisolated static func showsInvite(defaults: UserDefaults, setupCompleted: Bool, isFreshSetup: Bool) -> Bool {
    setupCompleted && !isFreshSetup && !defaults.bool(forKey: inviteKey)
  }

  func dismissInvite(takeTour: Bool) {
    if persists { defaults.set(true, forKey: Self.inviteKey) }
    inviteDismissed = true
    if takeTour { begin() }
  }

  /// After a restart mid-tour, picks up at the same stop.
  func resumeIfInterrupted() {
    guard !waitsForWindow, let saved = savedStop else { return }
    go(saved)
    resumed = true
  }

  func go(_ stop: Stop) {
    typing?.cancel()
    playing?.cancel()
    let leaving = self.stop
    // Picked up after a restart, the route is the one the stop is on.
    if !route.contains(stop) { route = Self.main.contains(stop) ? Self.main : Self.more + [.done] }
    self.stop = stop
    // One stop from Help isn't progress through the tour, so a restart doesn't pick it up.
    if persists, route.count > 2 { defaults.set(stop.rawValue, forKey: Self.progressKey) }
    resumed = false
    characterOnCard = true
    scene = TourScene()
    stepIndex = 0
    if stop == .selection {
      // Enigma steps aside for the pretend app, as if you'd switched to it.
      NotificationCenter.default.post(name: .guidedTourStepAside, object: nil)
      TourDocumentWindow.shared.open()
    } else if leaving == .selection {
      leaveDocument()
    }
    startStep()
  }

  /// Return or the card's button, in either window.
  func press() {
    if let action = advance() { NotificationCenter.default.post(name: .guidedTourAction, object: action) }
  }

  /// End tour or Start chatting, in either window.
  func requestFinish() { NotificationCenter.default.post(name: .guidedTourFinishRequested, object: nil) }

  /// Finishes the typing, takes the step, or moves on. Returns what the window should do.
  func advance() -> Action? {
    // The composer and the card's button can both see one Return.
    guard now().timeIntervalSince(lastAdvance) > 0.25 else { return nil }
    lastAdvance = now()
    switch beat {
    case .typing:
      finishTyping()
      return nil
    case .ready:
      guard let step = currentStep else { return nil }
      switch step.kind {
      case .send(let demo):
        beat = .playing
        draft = ""
        characterOnCard = false
        return .send(demo)
      case .askSelection:
        beat = .playing
        draft = ""
        scene.phase = .sent
        return .send(TourScene.demo)
      case .newChat:
        stepFinished()
        return .newChat
      case .replace:
        beat = .playing
        return .replace
      case .approve:
        beat = .playing
        return .approveSend
      case .select, .summon:
        beat = .playing
        play(step.kind)
        return nil
      }
    case .playing:
      return nil
    case .finished:
      next()
      return nil
    }
  }

  /// Return came too soon after the send card opened to count, so the step waits for another.
  func approvalIgnored() {
    if beat == .playing, currentStep?.kind == .approve { beat = .ready }
  }

  /// The step played out: the next one starts, or the stop is done.
  func stepFinished() {
    guard let stop, beat != .finished else { return }
    stepIndex += 1
    if stepIndex < stop.steps.count { startStep() } else { beat = .finished }
  }

  func next() {
    guard let stop else { return }
    if let index = route.firstIndex(of: stop), index + 1 < route.count { go(route[index + 1]) } else { end() }
  }

  func back() {
    guard let stop, let index = route.firstIndex(of: stop), index > 0 else { return }
    go(route[index - 1])
  }

  func end() {
    typing?.cancel()
    playing?.cancel()
    if persists { defaults.removeObject(forKey: Self.progressKey) }
    let leaving = stop
    stop = nil
    route = Self.main
    beat = .finished
    draft = ""
    scene = TourScene()
    characterOnCard = true
    resumed = false
    if leaving == .selection { leaveDocument() }
  }

  // MARK: The selection stop

  /// The selection shortcut during the selection stop: it takes the ⌥⌥ step
  /// instead of reading another app.
  func shortcutPressed() {
    guard beat == .ready, currentStep?.kind == .summon else { return }
    press()
  }

  /// Replace text, sent to the pretend document instead of another app. The
  /// window steps aside and comes back the way a real paste makes it.
  func replaceInDocument(_ text: String, automatic: Bool) async -> Bool {
    NotificationCenter.default.post(name: .selectionReplacementBegan, object: nil)
    TourDocumentWindow.shared.bringForward()
    try? await Task.sleep(for: .milliseconds(reduceMotion ? 100 : 380))
    scene.phase = .replaced
    try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 1150))
    NotificationCenter.default.post(name: .selectionReplacementEnded,
                                    object: SelectionReplacementEnd(automatic: automatic, sent: true))
    if currentStep?.kind == .replace { stepFinished() }
    return true
  }

  /// Back to Enigma's own window, as it was before the stop.
  private func leaveDocument() {
    NotificationCenter.default.post(name: .guidedTourComeBack, object: nil)
    TourDocumentWindow.shared.close()
  }

  // MARK: Steps

  /// A question types itself into the composer.
  private func startStep() {
    typing?.cancel()
    draft = ""
    guard let step = currentStep else { beat = .finished; return }
    switch step.kind {
    case .send(let demo): type(demo.prompt, firstStep: stepIndex == 0)
    case .askSelection: type(TourScene.demo.prompt, firstStep: false)
    case .newChat, .select, .summon, .replace, .approve: beat = .ready
    }
  }

  /// Types `text` a character at a time, with a pause after a leading `/` so
  /// the command list shows.
  private func type(_ text: String, firstStep: Bool) {
    beat = .typing
    guard !reduceMotion else { finishTyping(); return }
    typing = Task { [weak self] in
      // Time for the character to land first.
      try? await Task.sleep(for: .milliseconds(firstStep ? 900 : 500))
      var typed = ""
      for character in text {
        guard let self, !Task.isCancelled else { return }
        typed.append(character)
        self.draft = typed
        let pause = typed == "/" ? 1100 : Int.random(in: 28...62)
        try? await Task.sleep(for: .milliseconds(pause))
      }
      guard let self, !Task.isCancelled else { return }
      self.beat = .ready
    }
  }

  private func finishTyping() {
    typing?.cancel()
    switch currentStep?.kind {
    case .send(let demo)?: draft = demo.prompt
    case .askSelection?: draft = TourScene.demo.prompt
    default: break
    }
    beat = .ready
  }

  /// Selecting the line, and the two ⌥ taps that open the real panel under it.
  private func play(_ kind: TourStep.Kind) {
    playing = Task { [weak self] in
      // The tour can end before this starts.
      guard let self, !Task.isCancelled else { return }
      func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(self.reduceMotion ? 0 : milliseconds)) }
      switch kind {
      case .select:
        self.scene.phase = .selected
        await pause(900)
        guard !Task.isCancelled else { return }
      case .summon:
        self.scene.keys = 1
        await pause(260)
        guard !Task.isCancelled else { return }
        self.scene.keys = 2
        await pause(320)
        guard !Task.isCancelled else { return }
        self.scene.phase = .panel
        if let selection = TourDocumentWindow.shared.selectionOnScreen {
          NotificationCenter.default.post(name: .guidedTourSummon, object: NSValue(rect: selection))
        }
        await pause(700)
        guard !Task.isCancelled else { return }
        self.scene.keys = 0
      case .send, .askSelection, .newChat, .replace, .approve:
        break
      }
      self.stepFinished()
    }
  }
}

extension Notification.Name {
  /// The tour asks the main window to step aside, come back, or
  /// open the selection panel under the pretend document's selection.
  static let guidedTourStepAside = Notification.Name("guidedTourStepAside")
  static let guidedTourComeBack = Notification.Name("guidedTourComeBack")
  static let guidedTourSummon = Notification.Name("guidedTourSummon")
  /// A `GuidedTour.Action` for the window to carry out.
  static let guidedTourAction = Notification.Name("guidedTourAction")
  static let guidedTourFinishRequested = Notification.Name("guidedTourFinishRequested")
}

/// One step of a stop, named on the card's checklist.
struct TourStep: Equatable {
  enum Kind: Equatable {
    /// A question typed into the composer and sent.
    case send(TourDemo)
    case newChat
    /// The selection stop: select text, tap ⌥ twice, ask, put it back.
    case select, summon, askSelection, replace
    /// Send on the real approval card of the text the last step asked for.
    case approve
  }

  var label: String
  var kind: Kind
}

/// The selection stop's pretend document, beat by beat.
struct TourScene: Equatable {
  enum Phase: Int, Comparable {
    case document, selected, panel, sent, replaced
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  var phase = Phase.document
  /// How many ⌥ presses show.
  var keys = 0

  static let original = "Don’t be late. The boat leaves at 2 sharp."
  static let revised = "Try to get there a little early, the boat leaves at 2!"
  static let context = ConversationContext(id: UUID(uuidString: "00000000-0000-0000-0000-00000000F14A")!,
                                           sourceName: "Shmoogle Docs", text: original)
  /// The question the panel types, with the selection attached, and its reply with a revision.
  static let demo = TourDemo(prompt: "make this friendlier", script: .friendlier, contexts: [context], opensInWindow: true)
}

/// A question the tour types and sends, with what's attached to it and the reply it plays.
struct TourDemo: Equatable {
  var prompt: String
  var script: TourScript
  var attachments: [MessageAttachment] = []
  var contexts: [ConversationContext] = []
  var thinks = false
  /// Sent from the selection panel: the chat moves into the window, as a real send does.
  var opensInWindow = false
}

/// A scripted exchange: the activity steps it shows, then a reply streamed word by word.
struct TourScript: Equatable {
  var reply: String
  var phases: [AssistantActivity.Phase]
  var sources: [WebSearchSource] = []
  var places: [MapPlace]? = nil
  /// Shown above the reply as its words start, as a real forecast's card is.
  var weatherCard: WeatherCardModel? = nil
  /// How long each activity step shows, in milliseconds.
  var phaseDuration = 900
  /// A revision of the attached selection, for the reply's edit card.
  var revision: String? = nil
  /// A text the reply asks to send, on the real approval card. The reply
  /// waits for an answer, and nothing is ever sent.
  var approval: MessagesSendApproval? = nil
  /// The reply when the text isn't approved.
  var declined: String? = nil

  static let sears = TourScript(
    reply: "Architect Bruce Graham and structural engineer Fazlur Khan of Skidmore, Owings & Merrill. It went up in the early 1970s and was the tallest building in the world for nearly 25 years.",
    phases: [.searching, .readingSources],
    sources: [WebSearchSource(title: "Willis Tower - Wikipedia", url: URL(string: "https://en.wikipedia.org/wiki/Willis_Tower")!)])

  static let museums = TourScript(
    reply: "Plenty. The Art Institute of Chicago is right next door. The Field Museum, Shedd Aquarium and Adler Planetarium share the Museum Campus, about a 25-minute walk south along the lake.",
    phases: [.findingPlaces],
    places: [
      MapPlace(id: "tour.art", name: "Art Institute of Chicago", coordinate: SearchCoordinate(latitude: 41.8796, longitude: -87.6237), distanceMeters: nil),
      MapPlace(id: "tour.field", name: "Field Museum", coordinate: SearchCoordinate(latitude: 41.8663, longitude: -87.6170), distanceMeters: nil),
      MapPlace(id: "tour.shedd", name: "Shedd Aquarium", coordinate: SearchCoordinate(latitude: 41.8676, longitude: -87.6140), distanceMeters: nil),
      MapPlace(id: "tour.adler", name: "Adler Planetarium", coordinate: SearchCoordinate(latitude: 41.8663, longitude: -87.6068), distanceMeters: nil),
    ])

  /// Computed, so the card's date is always tomorrow's.
  static var weather: TourScript { TourScript(
    reply: "Breezy and mostly sunny, with little chance of rain. Bring a jacket for the lakefront. (An example: I check the real forecast once the tour is over.)",
    phases: [.checkingWeather],
    weatherCard: WeatherCardModel(
      place: "Chicago",
      caption: "Tomorrow · " + DateFormatter.fixed("EEE d MMM", .current).string(from: .now.addingTimeInterval(86_400)),
      code: 1, light: .day, units: .us,
      content: .day(high: 58, low: 44, rainChance: 10, amount: 0, wind: 18, sunset: "4:41 PM", hours: [
        .init(time: "6 AM", code: 1, isDay: false, temperature: 45, rainChance: 0),
        .init(time: "9 AM", code: 1, isDay: true, temperature: 49, rainChance: 0),
        .init(time: "12 PM", code: 1, isDay: true, temperature: 55, rainChance: 5),
        .init(time: "3 PM", code: 2, isDay: true, temperature: 58, rainChance: 10),
        .init(time: "6 PM", code: 2, isDay: false, temperature: 53, rainChance: 10),
        .init(time: "9 PM", code: 1, isDay: false, temperature: 48, rainChance: 5),
      ]))) }

  static let code = TourScript(
    reply: "Chicago’s grid counts out from State and Madison, 800 numbers to a mile:\n\n```python\ndef miles_from_downtown(number: int) -> float:\n    \"\"\"Miles from State and Madison for a Chicago address number.\"\"\"\n    return number / 800\n\nprint(miles_from_downtown(3600))  # 4.5: Addison, by Wrigley Field\n```",
    phases: [.thinking])

  static let think = TourScript(
    reply: "Take the Blue Line. At 5 on a Friday the Kennedy is usually jammed and driving can take over an hour, while the train runs often and gets from the Loop to O’Hare in about 45 minutes. Drive only with a lot of luggage or a group to split the ride.",
    phases: [.thinking], phaseDuration: 2400)

  static let files = TourScript(
    reply: "Done. Trip notes.md is now a packing list in three parts: clothes for the lake wind, things for the game, and chargers. I changed only that file, and you can undo it.",
    phases: [.thinking], phaseDuration: 1400)

  static let readMessages = TourScript(
    reply: "Mom said Sunday dinner is at 6 at her place, and asked if you can bring an Eli’s Cheesecake.",
    phases: [.readingMessages], phaseDuration: 1200)

  static let friendlier = TourScript(
    reply: "Here’s a friendlier version. Replace text puts it back in your draft.",
    phases: [.thinking], revision: TourScene.revised)

  static let sendMessage = TourScript(
    reply: "Sent to Sam: “Running 10 minutes late, see you soon!” (An example: the tour never sends a real text.)",
    phases: [.readingMessages, .awaitingApproval], phaseDuration: 1000,
    approval: MessagesSendApproval(conversationName: nil,
      recipients: [MessagesSendApproval.Recipient(name: "Sam", handle: "123-456-7891")],
      service: "iMessage", text: "Running 10 minutes late, see you soon!", target: .iMessage("1234567891")),
    declined: "Okay, I didn’t send it. Nothing goes to anyone until you choose Send.")
}

/// A macOS permission the tour asks for at its end, with its live state.
@MainActor
enum TourPermission: CaseIterable {
  case accessibility, fullDiskAccess, screenRecording, location

  var title: String {
    switch self {
    case .accessibility: "Accessibility"
    case .fullDiskAccess: "Full Disk Access"
    case .screenRecording: "Screen Recording"
    case .location: "Location"
    }
  }

  /// The shortcuts Accessibility lets work in any app, each once.
  static func shortcutList(_ summon: String?, _ selection: String?) -> String? {
    let keys = [summon, summon == selection ? nil : selection].compactMap(\.self)
    return keys.isEmpty ? nil : keys.joined(separator: " and ")
  }

  /// What it unlocks.
  @MainActor var unlocks: String {
    switch self {
    case .accessibility:
      Self.shortcutList(ShortcutStore.shared.binding(.summon)?.display, ShortcutStore.shared.selectionBinding?.display)
        .map { "\($0) from any app, and putting edits back" } ?? "Reading selected text, and putting edits back"
    case .fullDiskAccess: "/messages"
    case .screenRecording: "/screen and /snapshot, only when you ask"
    case .location: "Nearby places and weather, only when you ask"
    }
  }

  /// Screen Recording reaches Enigma only after it restarts. Accessibility
  /// and Full Disk Access work at once: both are checked on each use.
  var needsRestart: Bool { self == .screenRecording }

  /// The same permission in Settings → Privacy. Location has its own service.
  var macPermission: MacPermission? {
    switch self {
    case .accessibility: .accessibility
    case .screenRecording: .screenRecording
    case .fullDiskAccess: .fullDiskAccess
    case .location: nil
    }
  }

  /// What a row on the card shows.
  enum Row { case off, waitsForRestart, on }

  func row(_ permissions: MacPermissionState, locationIsAllowed: Bool) -> Row {
    guard let macPermission else { return locationIsAllowed ? .on : .off }
    if permissions.isGranted(macPermission) == true { return .on }
    return needsRestart && permissions.nextStep(macPermission) != nil ? .waitsForRestart : .off
  }

  /// The same Turn on… as Settings → Privacy.
  func turnOn(_ permissions: MacPermissionState) {
    guard let macPermission else { return LocationService.shared.requestAccess() }
    permissions.hasAsked(macPermission)
    macPermission.turnOn()
  }
}

/// Restarts this copy of Enigma: a helper opens it again once this process has exited.
@MainActor
enum AppRelaunch {
  /// Asks before a restart that would lose work. Set at launch.
  static var confirms: @MainActor () -> Bool = { true }

  /// Every way to reopen Enigma that a person presses, except an update's own.
  static func askThenRestart(updater: AppUpdater = .shared, reopen: @MainActor () -> Void = reopenAfterQuitting) {
    if confirms() { restart(updater: updater, reopen: reopen) }
  }

  /// A downloaded update installs on quit, so it does the restart: opening the old app meanwhile would get in its way.
  static func restart(updater: AppUpdater = .shared, reopen: @MainActor () -> Void = reopenAfterQuitting) {
    if updater.pendingUpdate?.stage == .readyToInstall { updater.performPendingUpdate(asks: false) } else { reopen() }
  }

  private static func reopenAfterQuitting() {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
      "sh", "\(getpid())", Bundle.main.bundleURL.path,
    ]
    guard (try? process.run()) != nil else { return }
    NSApp.terminate(nil)
  }
}

extension GuidedTour.Stop {
  /// A checklist step's state, as VoiceOver reads it.
  static func stepState(isDone: Bool, isCurrent: Bool) -> String {
    isDone ? "done" : isCurrent ? "current" : "to do"
  }

  var title: String {
    switch self {
    case .ask: "Just ask"
    case .code: "Code, and thinking it through"
    case .keys: "Always one keystroke away"
    case .selection: "Ask about anything you select"
    case .files: "Bring your files"
    case .messages: "Your Messages, in your own words"
    case .newChat: "Start fresh anytime"
    case .modes: "Auto is on by default"
    case .permissions: "Choose what I can do"
    case .done: "You’re all set"
    }
  }

  @MainActor var detail: String {
    func keys(_ action: ShortcutAction) -> String? { ShortcutStore.shared.binding(action)?.display }
    return switch self {
    case .ask: "Ask the way you’d ask a friend. I work out on my own when to search the web, find places or check the weather."
    case .code: "I write and explain code. When you want a specific tool, start with / to pick a command, like /think for a plan or a trade-off."
    case .keys: "I’m built for the keyboard."
    case .selection: "Here’s how it works in any app, like this draft."
    case .files: "Attach files or folders with +\(keys(.panel(.fileMode)).map { " or \($0)" } ?? ""). I tidy notes and fix typos, ask before touching code, and you can undo every change."
    case .messages: "Ask about a chat or have me text someone. Nothing sends until you approve it."
    case .newChat: "\(keys(.panel(.newChat)).map { "\($0), or New chat" } ?? "Click New chat") in the sidebar. Recents keeps your last \(ChatSessionStore.maximumRetainedSessions) chats, and after 5 minutes away I start fresh on my own."
    case .modes: "I answer on this Mac and use the cloud only when it helps. Switch for one chat from this menu\(keys(.panel(.modePalette)).map { " or with \($0)" } ?? "")."
    case .permissions: "All optional. Turn on what you’re comfortable with."
    case .done: "\(keys(.summon).map { "Press \($0) in any app" } ?? "Click my menu bar icon") to bring me back. Forget a shortcut? Help, at the bottom of the sidebar, lists every one."
    }
  }

  /// A short line under the detail: what the stop's feature needs, or where to change it.
  var footnote: String? {
    switch self {
    case .selection: "In other apps this needs Accessibility, in Settings → Privacy."
    case .messages: "Needs Full Disk Access, in Settings → Privacy."
    case .modes: "Change the default in Settings → Models."
    case .done: "Replay this tour any time from Settings → General."
    default: nil
    }
  }

  /// How the selection stop says to ask about a selection.
  @MainActor static func selectionStep(_ binding: KeyBinding?) -> String {
    let binding = binding ?? ShortcutStore.selectionBackup
    return binding.kind == .doubleTap ? "Tap \(binding.keycaps[0]) twice" : "Press \(binding.display)"
  }

  /// The stop's steps, in order. More than one shows as a checklist on the card.
  @MainActor var steps: [TourStep] {
    switch self {
    case .ask:
      [TourStep(label: "Search the web", kind: .send(TourDemo(prompt: "who designed the Sears Tower?", script: .sears))),
       TourStep(label: "Find places", kind: .send(TourDemo(prompt: "any good museums near Millennium Park?", script: .museums))),
       TourStep(label: "Check the weather", kind: .send(TourDemo(prompt: "will it rain in Chicago tomorrow?", script: .weather)))]
    case .code:
      [TourStep(label: "Write some code", kind: .send(TourDemo(
         prompt: "write a Python function for how far a Chicago address is from downtown", script: .code))),
       TourStep(label: "Think it through with /think", kind: .send(TourDemo(
         prompt: "/think Blue Line or drive to O’Hare at 5 on a Friday?", script: .think, thinks: true)))]
    case .selection:
      [TourStep(label: "Select text in any app", kind: .select),
       TourStep(label: Self.selectionStep(ShortcutStore.shared.selectionBinding), kind: .summon),
       TourStep(label: "Ask in your own words", kind: .askSelection),
       TourStep(label: "Put it back", kind: .replace)]
    case .files:
      [TourStep(label: "Tidy a file", kind: .send(TourDemo(
         prompt: "turn my trip notes into a packing list", script: .files,
         attachments: [MessageAttachment(name: "Trip notes.md", isDirectory: false)])))]
    case .messages:
      [TourStep(label: "Read and search", kind: .send(TourDemo(prompt: "what did Mom say about Sunday dinner?", script: .readMessages))),
       TourStep(label: "Ask for a text", kind: .send(TourDemo(prompt: "text Sam that I’m running 10 minutes late", script: .sendMessage))),
       TourStep(label: "Approve it", kind: .approve)]
    case .newChat:
      [TourStep(label: "Start a new chat", kind: .newChat)]
    case .keys, .modes, .permissions, .done:
      []
    }
  }

  /// The control the stop points at, if any.
  var target: TourTarget? {
    switch self {
    case .ask, .code, .messages: .composer
    case .files: .files
    case .newChat: .newChat
    case .modes: .model
    case .done: .help
    case .keys, .selection, .permissions: nil
    }
  }

  /// The composer is where every demo happens, so it isn't ringed; smaller targets are.
  var ringsTarget: Bool { target != nil && target != .composer }

  var expectations: [String] {
    guard self == .modes else { return [] }
    return [
      "Nothing leaves your Mac unless you use the cloud or search.",
      "Smaller local models need a / for Messages, edit, translate and think.",
      "Hard questions go better with a ChatGPT or Claude plan connected.",
    ]
  }
}

// MARK: Overlay

/// Where the tour's card goes: in a rail the window grows for the tour, beside
/// the page, level with what the stop points at, so it never covers the chat
/// or the composer.
struct GuidedTourPlacement: Equatable {
  static let railWidth: CGFloat = 352
  static let margin: CGFloat = 24
  /// Room above the card for the character perched on it.
  static let perchRoom: CGFloat = 64

  let highlight: CGRect?
  let cardWidth: CGFloat
  let cardOrigin: CGPoint

  /// The window at the permissions stop: the tour window's height, the rail's
  /// width, against the right edge of the screen.
  static func railFrame(tour: NSRect, in visible: NSRect) -> NSRect {
    NSRect(x: visible.maxX - railWidth, y: tour.minY, width: railWidth, height: tour.height)
  }

  /// `railMinX` is where the rail starts, beside the page; by default the
  /// rail is the window's right edge.
  init(target: CGRect?, container: CGSize, cardHeight: CGFloat, railMinX: CGFloat? = nil) {
    let bounds = CGRect(origin: .zero, size: container)
    let visible = target.map { $0.insetBy(dx: -5, dy: -5).intersection(bounds) }
    highlight = visible.flatMap { $0.isNull ? nil : $0 }
    cardWidth = Self.railWidth - 2 * Self.margin
    let lowest = max(Self.perchRoom, container.height - cardHeight - Self.margin)
    // Level with the target, or a little above the middle without one.
    let ideal = highlight.map { $0.midY - cardHeight / 2 } ?? (container.height - cardHeight) * 0.42
    cardOrigin = CGPoint(x: (railMinX ?? container.width - Self.railWidth) + Self.margin,
                         y: min(max(Self.perchRoom, ideal), lowest))
  }
}

/// The tour's rail beside the page: the window grows by its width for the
/// tour, so the page keeps its own.
struct GuidedTourRail: View {
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    palette.sidebar.color
      .overlay(alignment: .leading) { EnigmaVerticalHairline(edge: .border) }
      .accessibilityHidden(true)
  }
}

/// The character's perch on the tour card. It sits inside the character's
/// stage, under the card, at the card's top-left corner.
struct GuidedTourPerch: View {
  @ObservedObject var tour: GuidedTour
  let anchors: [TourTarget: Anchor<CGRect>]
  static let slot: EnigmaCharacterSlotID = "tour.card"

  var body: some View {
    GeometryReader { geometry in
      if let stop = tour.stop {
        let placement = GuidedTourPlacement(target: stop.target.flatMap { anchors[$0] }.map { geometry[$0] },
                                            container: geometry.size, cardHeight: tour.cardHeight,
                                            railMinX: tour.railMinX(in: geometry.size.width))
        Color.clear
          .enigmaCharacterSlot(id: Self.slot, size: 54)
          .position(x: placement.cardOrigin.x + 36, y: placement.cardOrigin.y - 22)
      }
    }
    .allowsHitTesting(false)
  }
}

/// The tour's card and highlight. Only the card takes clicks.
struct GuidedTourOverlay: View {
  @ObservedObject var tour: GuidedTour
  let anchors: [TourTarget: Anchor<CGRect>]
  var onAdvance: () -> Void
  var onFinish: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geometry in
      if let stop = tour.stop {
        let target = stop.target.flatMap { anchors[$0] }.map { geometry[$0] }
        let placement = GuidedTourPlacement(target: target, container: geometry.size, cardHeight: tour.cardHeight,
                                            railMinX: tour.railMinX(in: geometry.size.width))
        ZStack(alignment: .topLeading) {
          if stop.ringsTarget, let highlight = placement.highlight {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(palette.accent.color, lineWidth: 2)
              .frame(width: highlight.width, height: highlight.height)
              .position(x: highlight.midX, y: highlight.midY)
              .allowsHitTesting(false)
          }
          GuidedTourCard(tour: tour, stop: stop, onAdvance: onAdvance, onFinish: onFinish)
            .frame(width: placement.cardWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tour.cardHeight = $0 }
            .offset(x: placement.cardOrigin.x, y: placement.cardOrigin.y)
            .id(stop)
            .transition(reduceMotion ? .opacity.animation(EnigmaMotion.pageChange.animation) : .opacity.combined(with: .scale(scale: 0.96)))
        }
        // The card moves on its own only for a new stop or a new height. It
        // follows a window that's growing or shrinking frame by frame. With
        // Reduce Motion it never moves: it goes straight to its place.
        .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: stop)
        .animation(reduceMotion ? nil : EnigmaMotion.pageChange.animation, value: tour.cardHeight)
      }
    }
  }
}

struct GuidedTourCard: View {
  @ObservedObject var tour: GuidedTour
  /// The steps name shortcuts.
  @ObservedObject private var shortcuts = ShortcutStore.shared
  let stop: GuidedTour.Stop
  var onAdvance: () -> Void
  var onFinish: () -> Void
  @Environment(\.enigmaPalette) private var palette
  @AccessibilityFocusState private var titleFocused: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      // Room for the character, who perches on the card's corner.
      HStack {
        Spacer()
        if let position = tour.position(of: stop) {
          Text("\(position.number)/\(position.count)")
            .font(EnigmaTypography.mono(11.5))
            .foregroundStyle(palette.textTertiary.color)
            .accessibilityLabel("Stop \(position.number) of \(position.count)")
        }
      }
      if tour.resumed {
        Text("Welcome back. Picking up where we left off.")
          .font(EnigmaTypography.ui(12.5, weight: .medium))
          .foregroundStyle(palette.accentText.color)
      }
      Text(stop.title)
        .font(EnigmaTypography.ui(17, weight: .semibold))
        .tracking(-0.3)
        .foregroundStyle(palette.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
        // VoiceOver moves to each new stop's title, so the stop is announced.
        .accessibilityFocused($titleFocused)
        .task(id: stop) { titleFocused = true }
      Text(stop.detail)
        .font(EnigmaTypography.ui(13.5))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
      if stop.steps.count > 1 { checklist }
      if stop == .keys { GuidedTourKeys() }
      if !stop.expectations.isEmpty {
        VStack(alignment: .leading, spacing: 7) {
          ForEach(stop.expectations, id: \.self) { line in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text("›").font(EnigmaTypography.mono(12)).foregroundStyle(palette.accentText.color)
              Text(line)
                .font(EnigmaTypography.ui(13))
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
      }
      if stop == .permissions { GuidedTourPermissions(permissions: tour.permissions) }
      if let footnote = stop.footnote {
        Text(footnote)
          .font(EnigmaTypography.ui(12.5))
          .foregroundStyle(palette.textSecondary.color)
          .fixedSize(horizontal: false, vertical: true)
      }
      buttons.padding(.top, 2)
    }
    .padding(16)
    .background(palette.surface.color, in: shape)
    .enigmaEdge(shape)
  }

  /// The stop's steps: done ones checked, the current one marked.
  private var checklist: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(stop.steps.enumerated()), id: \.offset) { index, step in
        let isDone = tour.stop == stop && (index < tour.stepIndex || tour.beat == .finished)
        let isCurrent = tour.stop == stop && index == tour.stepIndex && tour.beat != .finished
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(isDone ? "✓" : isCurrent ? "→" : "·")
            .font(EnigmaTypography.mono(12))
            .foregroundStyle(isDone || isCurrent ? palette.accentText.color : palette.textTertiary.color)
            .frame(width: 12)
            .accessibilityHidden(true)
          Text(step.label)
            .font(EnigmaTypography.ui(13, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? palette.textPrimary.color
                             : isDone ? palette.textSecondary.color : palette.textTertiary.color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(GuidedTour.Stop.stepState(isDone: isDone, isCurrent: isCurrent))
      }
    }
    .padding(.vertical, 2)
    .animation(EnigmaMotion.pageChange.animation, value: tour.stepIndex)
  }

  /// The green button only moves the tour on, so it never names the demo's action.
  static func advanceLabel(at stop: GuidedTour.Stop) -> String {
    stop == .done ? "Start chatting" : "Next"
  }

  private var buttons: some View {
    HStack(spacing: 12) {
      if stop == .done {
        if tour.offersMore {
          Button("Show me more") { tour.showMore() }
            .enigmaButtonStyle(.text)
            .padding(.leading, -8)
            .accessibilityHint("Code, files, Messages, chats and models")
            .enigmaTestMarker("Show me more")
        }
        Spacer(minLength: 0)
        EnigmaReturnButton(Self.advanceLabel(at: .done), action: onFinish)
      } else {
        Button("End tour") { onFinish() }
          .enigmaButtonStyle(.text)
          .padding(.leading, -8)
        Spacer(minLength: 0)
        if tour.canGoBack(from: stop) {
          Button("Back") { tour.back() }.enigmaButtonStyle(.text)
            .disabled(tour.beat == .playing)
        }
        // Return here too when the composer isn't focused; the tour takes one beat per press.
        EnigmaReturnButton(Self.advanceLabel(at: stop), action: onAdvance)
          .disabled(tour.beat == .playing)
          .enigmaTestMarker("Tour next")
      }
    }
  }
}

/// The keyboard stop: the three keys that matter most, large, then where Enigma lives.
struct GuidedTourKeys: View {
  @Environment(\.enigmaPalette) private var palette
  @ObservedObject private var shortcuts = ShortcutStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 10) {
        if let summon = shortcuts.binding(.summon) { row(summon.keycaps, "Summon me from any app") }
        row((shortcuts.selectionBinding ?? ShortcutStore.selectionBackup).keycaps, "Ask about the text you’ve selected")
        row(["esc"], "Hide me again")
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.background.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      VStack(alignment: .leading, spacing: 7) {
        fact("menubar.rectangle", "I live in the menu bar. Settings → General puts me in the Dock too.")
        fact("eye.slash", "Screenshots and screen sharing leave my window out.")
      }
    }
  }

  private func row(_ keys: [String], _ label: String) -> some View {
    HStack(spacing: 12) {
      HStack(spacing: 4) {
        ForEach(keys.indices, id: \.self) { index in
          GuidedTourKeycap(key: keys[index])
        }
      }
      .frame(width: 72, alignment: .leading)
      Text(label)
        .font(EnigmaTypography.ui(13.5, weight: .medium))
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func fact(_ symbol: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: symbol)
        .font(EnigmaTypography.symbol(12))
        .foregroundStyle(palette.accentText.color)
        .frame(width: 18)
      Text(text)
        .font(EnigmaTypography.ui(13))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// A large keycap, pressed while `isPressed`.
struct GuidedTourKeycap: View {
  let key: String
  var isPressed = false
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    Text(key)
      .font(EnigmaTypography.ui(key.count > 1 ? 12 : 16, weight: .medium))
      .foregroundStyle(isPressed ? palette.onAccent.color : palette.textPrimary.color)
      .frame(minWidth: 30, minHeight: 30)
      .padding(.horizontal, key.count > 1 ? 6 : 0)
      .background(isPressed ? palette.accent.color : palette.surface.color, in: shape)
      .enigmaEdge(shape)
      .scaleEffect(isPressed ? 0.92 : 1)
  }
}

/// The last stop's permissions: each optional, with what it unlocks and its
/// live state. Screen Recording, the only one that needs a restart, never
/// restarts on its own: it waits for the next launch unless asked.
struct GuidedTourPermissions: View {
  /// The rows name the shortcuts Accessibility is for.
  @ObservedObject private var shortcuts = ShortcutStore.shared
  @Environment(\.enigmaPalette) private var palette
  @ObservedObject var permissions: MacPermissionState
  @ObservedObject private var location = LocationService.shared
  @State private var isWindowVisible = true
  private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(TourPermission.allCases, id: \.self) { permission in
        row(permission)
          .padding(.vertical, 9)
          .overlay(alignment: .top) { EnigmaHairline() }
      }
      EnigmaHairline()
      Text("Turn on… opens System Settings: switch on Enigma, then come back. Location asks in a macOS dialog first. For Full Disk Access, drag Enigma from the Finder window into the list. If macOS offers to reopen Enigma, Later is fine.")
        .font(EnigmaTypography.ui(12.5))
        .foregroundStyle(palette.textSecondary.color)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 10)
    }
    .onAppear {
      LocationService.shared.refreshAuthorization()
      check()
    }
    // Each check opens the Messages database, so none while Enigma is hidden.
    .background(EnigmaWindowVisibilityReader { visible in
      isWindowVisible = visible
      if visible { check() }
    })
    .onReceive(refresh) { _ in if isWindowVisible { check() } }
  }

  private func row(_ permission: TourPermission) -> some View {
    let state = permission.row(permissions, locationIsAllowed: location.isAllowed)
    return HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(permission.title)
          .font(EnigmaTypography.ui(13.5, weight: .medium))
          .foregroundStyle(palette.textPrimary.color)
        Text(state == .waitsForRestart ? "Works next time Enigma opens." : permission.unlocks)
          .font(EnigmaTypography.ui(12))
          .foregroundStyle(palette.textTertiary.color)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      switch state {
      case .on:
        EnigmaStatusLine(.on, "on")
      case .waitsForRestart:
        Button("Restart now") { AppRelaunch.askThenRestart() }
          .enigmaButtonStyle(.text)
      case .off:
        Button("Turn on…") { permission.turnOn(permissions) }
          .enigmaButtonStyle(.secondary)
          .accessibilityLabel("Turn on \(permission.title)")
      }
    }
  }

  private func check() {
    SelectionAccessibilityAccess.shared.refresh()
    permissions.refresh()
  }
}


/// What a tour stop points at, marked with `tourTarget(_:)` on the control.
enum TourTarget: Hashable {
  case composer, files, model, help, newChat
}

struct TourTargetAnchors: PreferenceKey {
  static let defaultValue: [TourTarget: Anchor<CGRect>] = [:]
  static func reduce(value: inout [TourTarget: Anchor<CGRect>], nextValue: () -> [TourTarget: Anchor<CGRect>]) {
    value.merge(nextValue(), uniquingKeysWith: { _, new in new })
  }
}

extension View {
  /// Never mark a view that contains another target: the outer one replaces the inner one.
  func tourTarget(_ target: TourTarget) -> some View {
    anchorPreference(key: TourTargetAnchors.self, value: .bounds) { [target: $0] }
  }
}

extension ChatViewModel {
  /// Plays a scripted exchange in a temporary chat that's never
  /// saved. A text it asks to send waits on `confirm`, the real approval card.
  func playTourExchange(_ demo: TourDemo, confirm: (@MainActor (MessagesSendApproval) async -> Bool)? = nil,
                        onFinish: @escaping @MainActor () -> Void) {
    // A model may still be installing from setup; the example needs none.
    guard !isChatActive else { onFinish(); return }
    if !isTemporaryChat { startTemporaryChat(context: nil) }
    var message = ChatMessage(role: .user, content: demo.prompt)
    message.attachments = demo.attachments.isEmpty ? nil : demo.attachments
    message.contexts = demo.contexts.isEmpty ? nil : demo.contexts
    message.extendedThinking = demo.thinks ? true : nil
    tourAppend(message, script: demo.script, confirm: confirm, onFinish: onFinish)
  }
}

/// The one-time invite under the empty chat's greeting.
struct TourInvite: View {
  let answer: (_ takeTour: Bool) -> Void

  var body: some View {
    EnigmaOfferCard(title: "See what Enigma can do?", answers: [
      // Escape hides the window, as with no card: nothing waits for this answer.
      EnigmaAnswer(title: "Not now") { answer(false) },
      EnigmaAnswer(title: "Take the tour") { answer(true) },
    ])
    .enigmaTestMarker("Tour invite")
  }
}
