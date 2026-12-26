import AppKit
import Combine
import SwiftUI

// The character's place in a window. Screens mark slots with
// `.enigmaCharacterSlot(id:size:)` and hold an `EnigmaCharacterController`; one
// `.enigmaCharacterStage(_:)` at the window root draws the character at the
// active slot and moves it between slots.

/// Names a place where the character can sit.
struct EnigmaCharacterSlotID: Hashable, Sendable, ExpressibleByStringLiteral {
  let rawValue: String

  init(_ rawValue: String) { self.rawValue = rawValue }
  init(stringLiteral value: String) { rawValue = value }
}

/// Names something the character can pay attention to, like the composer.
struct EnigmaCharacterTargetID: Hashable, Sendable, ExpressibleByStringLiteral {
  let rawValue: String

  init(_ rawValue: String) { self.rawValue = rawValue }
  init(stringLiteral value: String) { rawValue = value }
}

/// How the character gets to a new slot.
enum EnigmaCharacterTransition: Sendable {
  /// A crouch, hop, and fall to a lower slot, or a glide to a higher one.
  case automatic
  /// A glide on `characterFollow`, whichever way.
  case glide
  /// A crouch and a high arcing hop that lands on the slot, up or down.
  case fly
  /// No motion.
  case instant
}

/// How often the stage redraws the character.
enum EnigmaCharacterPacing: Equatable, Sendable {
  case paused
  /// Only the idle loop moves: the slow turn, the bob, and the 12 fps outline.
  case ambient
  /// Thinking on its own, which goes on for a while: 60 fps, also on a 120 Hz display.
  case thinking
  /// Every display frame, for falls, drags, ripples, and settling springs.
  case live

  /// The idle loop redraws on twos: 24 fps, twice the outline's 12 fps.
  static let ambientInterval = 1.0 / 24
  static let thinkingInterval = 1.0 / 60

  var interval: Double? {
    switch self {
    case .ambient: Self.ambientInterval
    case .thinking: Self.thinkingInterval
    case .paused, .live: nil
    }
  }

  static func resolve(windowVisible: Bool, reduceMotion: Bool, activity: Self) -> Self {
    !windowVisible || reduceMotion ? .paused : activity
  }

  /// A window counts as visible when it is on screen and not fully covered.
  @MainActor static func isVisible(_ window: NSWindow) -> Bool {
    window.isVisible && window.occlusionState.contains(.visible)
  }
}

/// The character a window shows. Screens hold it to set the state, move the
/// character between slots, and send events, such as `token()` for each
/// streamed token or `key()` for each keystroke.
@MainActor
final class EnigmaCharacterController: ObservableObject {
  @Published var state: EnigmaCharacterState {
    didSet {
      model.state = state
      // While nothing is drawn there's nothing to redraw; a slot coming back draws it.
      if isPresent { wake() }
    }
  }

  /// What the character pays attention to, like the composer while someone types.
  @Published var attention: EnigmaCharacterTargetID? {
    didSet { if isPresent { wake() } }
  }

  /// What the character wears, like an umbrella while a rainy weather card shows (F36). A
  /// change puffs smoke and hops; the new outfit shows once the smoke hides the swap.
  @Published var costume: EnigmaCharacterCostume? {
    didSet { if costume != oldValue { changeOutfit() } }
  }
  /// The outfit the stage draws: `costume`, once a change's smoke is thick enough.
  private(set) var wornCostume: EnigmaCharacterCostume?
  private enum OutfitSwap {
    case none
    /// Its smoke starts on the next frame.
    case nextFrame
    /// In the smoke, until it's thick enough.
    case at(TimeInterval)
  }
  private var outfitSwap = OutfitSwap.none

  /// Low Power Mode: the idle loop stops soon after the last event.
  var savesPower = false {
    didSet {
      model.savesPower = savesPower
      if savesPower != oldValue, isPresent { wake() }
    }
  }

  /// The slot the character is at or heading to.
  var activeSlot: EnigmaCharacterSlotID? { presence.slot }
  @Published private(set) var activity: EnigmaCharacterPacing = .live

  private(set) var model: EnigmaCharacterModel
  /// Whether the character is drawn: its slot has been laid out and is still there.
  var isPresent: Bool { presence.isDrawn }
  /// Changes while SwiftUI renders too, where publishing isn't allowed, so what changes it elsewhere publishes.
  private var presence = EnigmaCharacterPresence.waiting(for: nil, grows: false)
  private var targets: [EnigmaCharacterTargetID: CGPoint] = [:]
  private var lastFrameTime: TimeInterval?
  /// While recording, what each frame the stage computes shows, so a test can
  /// follow a move frame by frame however late it looks. Nil in the app.
  private(set) var recordedFrames: [(present: Bool, position: CGPoint, slot: EnigmaCharacterModel.Slot?)]?
  func recordFrames(_ recording: Bool) { recordedFrames = recording ? [] : nil }
  private var activityRefreshScheduled = false
  /// The slots laid out in the latest frame.
  private var laidOutSlots: Set<EnigmaCharacterSlotID> = []
  private var hideCheckScheduled = false
  private var moveCount = 0
  /// The last move given its `stalledMoveGrace`.
  private var checkedMove = 0
  /// How long a move may wait for its slot before the character hides. Longer
  /// than any layout pass, so a slot that appears an update or two after the
  /// move, like a new chat reply, still gets the fall.
  static let defaultStalledMoveGrace: Duration = .milliseconds(600)
  /// This controller's grace; tests choose their own.
  let stalledMoveGrace: Duration

  init(state: EnigmaCharacterState = .idle, seed: UInt64 = .random(in: .min ... .max),
       stalledMoveGrace: Duration = EnigmaCharacterController.defaultStalledMoveGrace) {
    self.stalledMoveGrace = stalledMoveGrace
    self.state = state
    model = EnigmaCharacterModel(seed: seed)
    model.state = state
  }

  /// Sends the character to `slot`. It appears there instantly the first time.
  func move(to slot: EnigmaCharacterSlotID, _ transition: EnigmaCharacterTransition = .automatic) {
    objectWillChange.send()
    moveCount += 1
    presence.move(to: slot, by: transition, number: moveCount)
    wake()
  }

  /// A typing nudge toward `target`, or toward `attention` when `target` is nil.
  func key(towards target: EnigmaCharacterTargetID? = nil) {
    guard let id = target ?? attention, let point = targets[id] else { return }
    // Nothing is drawn, so there's nothing to redraw.
    if model.key(towards: point), isPresent { wake() }
  }

  /// A ripple for a streamed token. Tokens faster than about 22 a second share ripples.
  func token() {
    if model.token() { wake() }
  }

  /// A wobble, as when someone clicks the character.
  func poke() {
    if model.poke() { wake() }
  }

  /// Not drawn, or under Reduce Motion, the outfit changes at once. Otherwise the smoke starts on
  /// the next frame, after a move sent in the same update has put the character on its new slot.
  private func changeOutfit() {
    if isPresent, !model.reduceMotion {
      outfitSwap = .nextFrame
      wake()
    } else {
      wornCostume = costume
      outfitSwap = .none
    }
  }

  /// Grows the character from nothing at its slot, as on the welcome screen.
  /// Sent before the character is drawn, it plays once the slot is laid out.
  func assemble() {
    if case .waiting(let slot, _) = presence {
      if !model.reduceMotion { presence = .waiting(for: slot, grows: true) }
      return
    }
    if model.assemble() { wake() }
  }

  // MARK: Stage

  /// Brings the simulation up to `time` with the current layout, and returns what to draw.
  func frame(at time: TimeInterval, slots: [EnigmaCharacterSlotID: EnigmaCharacterModel.Slot],
             targets: [EnigmaCharacterTargetID: CGPoint], reduceMotion: Bool) -> EnigmaCharacterFrame {
    model.reduceMotion = reduceMotion
    self.targets = targets
    model.attention = attention.flatMap { targets[$0] }
    sync(slots)
    // Long gaps, like a paused timeline resuming, advance at most one 20 fps frame.
    let dt = lastFrameTime.map { min(0.05, max(0, time - $0)) } ?? 0
    lastFrameTime = time
    if case .nextFrame = outfitSwap {
      if isPresent, model.changeOutfit() {
        outfitSwap = .at(time + EnigmaCharacterTuning.outfitSwapDelay)
      } else {
        outfitSwap = .none
        wornCostume = costume
      }
    }
    model.step(dt: dt)
    if case .at(let swap) = outfitSwap, time >= swap || !isPresent || reduceMotion {
      outfitSwap = .none
      wornCostume = costume
    }
    refreshActivityLater()
    recordedFrames?.append((isPresent, model.position, model.slot))
    return isPresent ? model.frame : .empty
  }

  /// The stage left the window, as when the welcome closes. The character is
  /// no longer drawn, so its next slot is taken instantly, and an `assemble()`
  /// sent with it, as on Replay, plays again.
  func stageDidDisappear() {
    presence.hide()
    lastFrameTime = nil
    model.cancelDrag()
  }

  func pointerMoved(to point: CGPoint?) {
    model.pointer = point
    // While thinking it keeps its own, slower pace.
    if isPresent, model.needsEveryFrame, !model.isOnlyThinking { wake() }
  }

  func contains(_ point: CGPoint) -> Bool { isPresent && model.contains(point) }

  func beginDrag(at point: CGPoint) {
    model.beginDrag(at: point)
    wake()
  }

  func moveDrag(to point: CGPoint) { model.moveDrag(to: point) }

  func endDrag(velocity: CGVector) {
    model.endDrag(velocity: velocity)
    wake()
  }

  /// Something took the character's handle away, so SwiftUI may never end the drag.
  func cancelDrag() {
    guard model.isDragging else { return }
    model.cancelDrag()
    wake()
  }

  private func sync(_ slots: [EnigmaCharacterSlotID: EnigmaCharacterModel.Slot]) {
    laidOutSlots = Set(slots.keys)
    guard let id = activeSlot, let slot = slots[id] else {
      // A slot that's gone, like a reply scrolled out of a lazy list, hides the
      // character until it returns. A pending move waits for its slot instead,
      // but not forever.
      switch presence {
      case .waiting: break
      case .drawn: scheduleHideCheck()
      case .moving(_, _, let number): scheduleStalledMoveCheck(number)
      }
      return
    }
    switch presence {
    case .waiting(_, let grows):
      model.place(at: slot, instantly: true)
      if grows { model.assemble() }
    case .moving(_, let transition, _):
      switch transition {
      case .automatic: model.fall(to: slot)
      case .glide: model.place(at: slot, instantly: false)
      case .fly: model.fly(to: slot)
      case .instant: model.place(at: slot, instantly: true)
      }
    case .drawn:
      model.updateSlot(slot)
    }
    presence = .drawn(at: id)
  }

  /// A slot can leave in the same update that sends the character on, as
  /// when the welcome closes or changes step: the move arrives just after the
  /// frame that first misses the slot. So the character hides only if its
  /// slot is still gone, with no move pending, on the next turn of the main
  /// loop, and a move sent in that update starts from where it was drawn.
  private func scheduleHideCheck() {
    guard !hideCheckScheduled else { return }
    hideCheckScheduled = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      hideCheckScheduled = false
      guard case .drawn(let id) = presence, !laidOutSlots.contains(id) else { return }
      hide()
    }
  }

  private func hide() {
    presence.hide()
    model.cancelDrag()
    // Redraw once without the character, even with the timeline paused,
    // and let the timeline rest.
    objectWillChange.send()
    if activity != neededActivity { activity = neededActivity }
  }

  /// A move whose slot never arrives, like a reply below the visible part of a
  /// chat, would leave the character drawn where its old slot was, with the
  /// timeline running. After `stalledMoveGrace` it hides instead, and takes
  /// the slot instantly when it appears. Each move gets its own check: with
  /// the timeline paused, no later frame comes to ask for one.
  private func scheduleStalledMoveCheck(_ move: Int) {
    guard checkedMove != move else { return }
    checkedMove = move
    let grace = stalledMoveGrace
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: grace)
      guard let self, case .moving(let id, _, move) = presence, !laidOutSlots.contains(id) else { return }
      hide()
    }
  }

  /// What the timeline should do after the latest frame. With nothing drawn,
  /// because no slot is chosen or it has left the layout, it rests: a slot
  /// coming back changes the anchors, which draws a frame and wakes it.
  var neededActivity: EnigmaCharacterPacing {
    if !isPresent || model.isAtRest { return .paused }
    if model.isOnlyThinking { return .thinking }
    return model.needsEveryFrame ? .live : .ambient
  }

  private func wake() {
    if activity != .live { activity = .live }
  }

  /// Frames are built while SwiftUI renders, where publishing isn't allowed, so
  /// the timeline slows down or pauses on the next turn of the main loop.
  private func refreshActivityLater() {
    guard neededActivity != activity, !activityRefreshScheduled else { return }
    activityRefreshScheduled = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      activityRefreshScheduled = false
      let needed = neededActivity
      if needed != activity { activity = needed }
    }
  }
}

// MARK: Slots and targets

struct EnigmaCharacterAnchor {
  enum Role {
    case slot(EnigmaCharacterSlotID, size: CGFloat, movesWithContent: Bool)
    case target(EnigmaCharacterTargetID, point: UnitPoint)
    /// Something drawn over the character, like the slash-command list.
    case cover(cornerRadius: CGFloat)
  }

  let role: Role
  let bounds: Anchor<CGRect>
}

struct EnigmaCharacterAnchorKey: PreferenceKey {
  static var defaultValue: [EnigmaCharacterAnchor] { [] }

  static func reduce(value: inout [EnigmaCharacterAnchor], nextValue: () -> [EnigmaCharacterAnchor]) {
    value.append(contentsOf: nextValue())
  }
}

/// Slots, targets, and covers resolved into the stage's points.
struct EnigmaCharacterPlaces: Equatable {
  /// Where something covers the character: the character isn't drawn or
  /// grabbed there.
  struct Cover: Equatable {
    var frame: CGRect
    var cornerRadius: CGFloat

    var path: Path { Path(roundedRect: frame, cornerRadius: cornerRadius, style: .continuous) }
  }

  var slots: [EnigmaCharacterSlotID: EnigmaCharacterModel.Slot] = [:]
  var targets: [EnigmaCharacterTargetID: CGPoint] = [:]
  var covers: [Cover] = []

  init(slots: [EnigmaCharacterSlotID: EnigmaCharacterModel.Slot] = [:],
       targets: [EnigmaCharacterTargetID: CGPoint] = [:], covers: [Cover] = []) {
    self.slots = slots
    self.targets = targets
    self.covers = covers
  }

  init(_ anchors: [EnigmaCharacterAnchor], in proxy: GeometryProxy) {
    for anchor in anchors {
      let rect = proxy[anchor.bounds]
      switch anchor.role {
      case let .slot(id, size, movesWithContent):
        slots[id] = .init(center: CGPoint(x: rect.midX, y: rect.midY), size: size, movesWithContent: movesWithContent)
      case let .target(id, point):
        targets[id] = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
      case let .cover(cornerRadius):
        covers.append(Cover(frame: rect, cornerRadius: cornerRadius))
      }
    }
  }
}

extension View {
  /// Reserves a `size` × `size` square where the character can sit. The
  /// character's scale follows `size`: 150 on the welcome screen, 92 on the main
  /// page, 40 in the compact panel, and 30 beside a chat reply. A slot in
  /// scrolling content, like a reply, passes `movesWithContent` so the
  /// character scrolls with it rather than trailing behind.
  func enigmaCharacterSlot(id: EnigmaCharacterSlotID, size: CGFloat, movesWithContent: Bool = false) -> some View {
    frame(width: size, height: size)
      .transformAnchorPreference(key: EnigmaCharacterAnchorKey.self, value: .bounds) {
        $0.append(EnigmaCharacterAnchor(role: .slot(id, size: size, movesWithContent: movesWithContent), bounds: $1))
      }
  }

  /// Marks something the character can turn toward, at `point` within this view.
  func enigmaCharacterTarget(_ id: EnigmaCharacterTargetID, at point: UnitPoint = .center) -> some View {
    // Added to what's inside, like the slash-command list's cover in the composer.
    transformAnchorPreference(key: EnigmaCharacterAnchorKey.self, value: .bounds) {
      $0.append(EnigmaCharacterAnchor(role: .target(id, point: point), bounds: $1))
    }
  }

  /// Marks this view as drawn over the character, for something shown in
  /// place below the stage, like the slash-command list: the stage doesn't
  /// draw the character or let it be grabbed within the view's bounds, a
  /// rounded rectangle with `cornerRadius`. Menus and the tour don't need it:
  /// they draw above the stage.
  func enigmaCharacterCover(cornerRadius: CGFloat = 0) -> some View {
    transformAnchorPreference(key: EnigmaCharacterAnchorKey.self, value: .bounds) {
      $0.append(EnigmaCharacterAnchor(role: .cover(cornerRadius: cornerRadius), bounds: $1))
    }
  }

  /// Draws `controller`'s character over this view at its active slot. Apply it
  /// once, at the window root, inside `.enigmaTheme(_:)`. A window that draws
  /// things above the stage, like menus, passes `tracksPointer: false` and
  /// applies `.enigmaCharacterPointer(_:)` outside them, so the character
  /// still follows the pointer over them.
  /// While `isAway`, only its outline shows where it stands.
  func enigmaCharacterStage(_ controller: EnigmaCharacterController, tracksPointer: Bool = true, isAway: Bool = false) -> some View {
    modifier(EnigmaCharacterStage(controller: controller, tracksPointer: tracksPointer, isAway: isAway))
  }

  /// Tells `controller` where the pointer is over this view, which must have
  /// the stage's bounds.
  func enigmaCharacterPointer(_ controller: EnigmaCharacterController) -> some View {
    onContinuousHover(coordinateSpace: .local) { phase in
      switch phase {
      case let .active(location): controller.pointerMoved(to: location)
      case .ended: controller.pointerMoved(to: nil)
      }
    }
  }
}

// MARK: Stage

/// The overlay that draws a window's character, moves it between slots, and
/// lets people drag, throw, and poke it.
struct EnigmaCharacterStage: ViewModifier {
  static let coordinateSpace = "EnigmaCharacterStage"

  /// The clock a costume moves by; nil, a still costume, under Reduce Motion.
  static func costumeTime(_ date: Date, reduceMotion: Bool) -> Double? {
    reduceMotion ? nil : date.timeIntervalSinceReferenceDate
  }

  @ObservedObject var controller: EnigmaCharacterController
  var tracksPointer = true
  var isAway = false
  @Environment(\.enigmaPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isWindowVisible = true

  func body(content: Content) -> some View {
    let pacing = EnigmaCharacterPacing.resolve(
      windowVisible: isWindowVisible, reduceMotion: reduceMotion, activity: controller.activity)
    content
      .modifier(PointerTracking(controller: controller, isOn: tracksPointer))
      .overlayPreferenceValue(EnigmaCharacterAnchorKey.self) { anchors in
        GeometryReader { proxy in
          EnigmaCharacterLayer(controller: controller, places: EnigmaCharacterPlaces(anchors, in: proxy),
                               palette: palette, reduceMotion: reduceMotion, pacing: pacing, isAway: isAway)
        }
      }
      .background(EnigmaWindowVisibilityReader { isWindowVisible = $0 })
      .onAppear { controller.savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
      .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
        controller.savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
      }
      .onChange(of: isAway) { if isAway { controller.cancelDrag() } }
      .onDisappear { controller.stageDidDisappear() }
  }
}

private struct PointerTracking: ViewModifier {
  let controller: EnigmaCharacterController
  let isOn: Bool

  @ViewBuilder func body(content: Content) -> some View {
    if isOn { content.enigmaCharacterPointer(controller) } else { content }
  }
}

private struct EnigmaCharacterLayer: View {
  /// Observed here too: while the timeline is paused, as under Reduce Motion,
  /// only a published change (a new state or slot) redraws the character.
  @ObservedObject var controller: EnigmaCharacterController
  let places: EnigmaCharacterPlaces
  let palette: EnigmaPalette
  let reduceMotion: Bool
  let pacing: EnigmaCharacterPacing
  let isAway: Bool
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    TimelineView(.animation(minimumInterval: pacing.interval,
                            paused: pacing == .paused)) { timeline in
      let frame = controller.frame(at: timeline.date.timeIntervalSinceReferenceDate, slots: places.slots,
                                   targets: places.targets, reduceMotion: reduceMotion)
      ZStack(alignment: .topLeading) {
        Canvas { context, _ in
          // What covers the character hides it, as if drawn above it.
          for cover in places.covers { context.clip(to: cover.path, options: .inverse) }
          if isAway {
            guard let slot = controller.activeSlot.flatMap({ places.slots[$0] }) else { return }
            let rect = CGRect(x: slot.center.x - slot.size / 2, y: slot.center.y - slot.size / 2, width: slot.size, height: slot.size)
            EnigmaMark.draw(.outline, in: rect, palette: palette, increasedContrast: contrast == .increased, in: &context)
            return
          }
          // The stage isn't clipped to the slot, so hats and the umbrella draw above it.
          EnigmaCharacterCostume.draw(frame, wearing: controller.wornCostume, palette: palette,
                                      time: EnigmaCharacterStage.costumeTime(timeline.date, reduceMotion: reduceMotion),
                                      in: &context)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        if !frame.isEmpty, !isAway {
          handle
        }
      }
      .coordinateSpace(.named(EnigmaCharacterStage.coordinateSpace))
    }
  }

  /// The character's hit area and its single accessibility element.
  private var handle: some View {
    let side = max(controller.model.bodyRadius * 2.5, 12)
    let position = controller.model.position
    return Color.clear
      .frame(width: side, height: side)
      // Clicks where something covers the character go to it instead.
      .contentShape(EnigmaCharacterHitShape(
        covers: places.covers.map { $0.path.offsetBy(dx: side / 2 - position.x, dy: side / 2 - position.y) }))
      // While it asks it stays put, so it can't be dragged over the answers.
      .gesture(drag, including: isHeld ? .none : .all)
      .pointerStyle(isHeld ? nil : (controller.model.isDragging ? .grabActive : .grabIdle))
      .accessibilityElement()
      .accessibilityLabel(EnigmaCharacterState.accessibilityLabel)
      .accessibilityValue(controller.state.accessibilityValue)
      .accessibilityAddTraits(.isImage)
      .position(position)
  }

  private var isHeld: Bool { reduceMotion || (controller.state == .asking && !controller.model.isDragging) }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .named(EnigmaCharacterStage.coordinateSpace))
      .onChanged { value in
        if controller.model.isDragging {
          controller.moveDrag(to: value.location)
        } else {
          controller.beginDrag(at: value.startLocation)
          controller.moveDrag(to: value.location)
        }
      }
      .onEnded { value in
        controller.moveDrag(to: value.location)
        controller.endDrag(velocity: CGVector(dx: value.velocity.width, dy: value.velocity.height))
      }
  }
}

/// The character's hit area: a circle filling the handle, less what covers it,
/// in the handle's coordinates.
struct EnigmaCharacterHitShape: Shape {
  let covers: [Path]

  func path(in rect: CGRect) -> Path {
    covers.reduce(Path(ellipseIn: rect)) { $0.subtracting($1) }
  }
}

/// Reports whether the window is on screen and not fully covered, so the
/// stage can pause its timeline.
struct EnigmaWindowVisibilityReader: NSViewRepresentable {
  let onChange: @MainActor (Bool) -> Void

  func makeNSView(context: Context) -> ReaderView {
    let view = ReaderView()
    view.onChange = onChange
    return view
  }

  func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

  static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.stopObserving() }

  final class ReaderView: NSView {
    var onChange: (@MainActor (Bool) -> Void)?
    private var observer: NSObjectProtocol?
    private var reported: Bool?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stopObserving()
      if let window {
        observer = NotificationCenter.default.addObserver(
          forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated { self?.report() }
        }
      }
      report()
    }

    func stopObserving() {
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    private func report() {
      let visible = window.map(EnigmaCharacterPacing.isVisible) ?? false
      guard visible != reported else { return }
      reported = visible
      // This can run while SwiftUI updates its views, so report on the next turn.
      Task { @MainActor [weak self] in self?.onChange?(visible) }
    }
  }
}
