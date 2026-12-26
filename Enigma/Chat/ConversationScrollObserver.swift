import AppKit
import SwiftUI

// MARK: Following the end of the chat

/// Whether the reader has scrolled away from the end of the chat, and the way back.
@MainActor
final class ChatEnd: ObservableObject {
  @Published fileprivate(set) var isAway = false
  fileprivate weak var observer: ConversationScrollObserver.ObserverView?

  /// At once, however far it is, and follows the reply again.
  func goBack() { observer?.returnToTheEnd() }
}

struct ChatEndButton: View {
  let action: () -> Void
  @Environment(\.enigmaPalette) private var palette

  var body: some View {
    Button(action: action) {
      Image(systemName: "arrow.down")
        .font(EnigmaTypography.symbol(12))
        .foregroundStyle(palette.textSecondary.color)
        .frame(width: 28, height: 28)
        .background(palette.surface.color, in: Circle())
        .enigmaEdge(Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help("Go to the end · ⌘↓")
    .accessibilityLabel("Go to the end of the chat")
    .enigmaTestMarker("Go to the end")
  }
}

/// Follow new layout only while the reader remains at the end of the chat, or
/// has just sent a message.
struct ConversationScrollObserver: NSViewRepresentable {
  var contentRevision = ""
  var sendRevision = ""
  var end: ChatEnd?
  func makeNSView(context: Context) -> ObserverView { ObserverView() }
  func updateNSView(_ view: ObserverView, context: Context) {
    view.end = end
    end?.observer = view
    view.sendChanged(sendRevision)
    view.contentChanged(contentRevision)
  }

  final class ObserverView: NSView {
    private var contentRevision = ""
    /// Every send this list has shown. The first value is the chat as opened, and
    /// going back to an earlier one (a failed send removed) isn't a new send.
    private var seenSends: Set<String>?
    func sendChanged(_ revision: String) {
      guard let seen = seenSends else { seenSends = [revision]; return }
      guard !seen.contains(revision) else { return }
      seenSends?.insert(revision)
      // Sending is an explicit wish to see the message and its reply.
      mode = .following(settling: true)
      pendingScroll?.cancel()
      pendingScroll = nil
      scheduleScroll()
    }
    func contentChanged(_ revision: String) {
      guard revision != contentRevision else { return }
      contentRevision = revision
      scheduleScroll()
    }
    private var pendingScroll: DispatchWorkItem?
    private weak var observedScroll: NSScrollView?
    private var previousClipBounds = NSRect.zero
    private var previousDocumentSize = NSSize.zero
    private var isAdjustingScroll = false
    private var hasPositionedInitially = false
    private enum Mode: Equatable {
      /// New layout scrolls to the end. While `settling`, offsets that change are layout's own doing.
      case following(settling: Bool)
      /// The reader is scrolling now.
      case gesture
      /// The reader has scrolled away from the end.
      case away
    }
    private var mode = Mode.following(settling: false) {
      didSet {
        guard !followsLatest else { return }
        pendingScroll?.cancel()
        pendingScroll = nil
      }
    }
    var followsLatest: Bool { if case .following = mode { true } else { false } }
    weak var end: ChatEnd?
    /// How far from the end the reader was during this scroll, or before this step of it.
    private var farthestFromEnd: CGFloat = 0

    override func setFrameSize(_ newSize: NSSize) {
      let changed = frame.size != newSize
      super.setFrameSize(newSize)
      if changed { scheduleScroll() }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      disconnect()
      if window != nil {
        connect()
        scheduleScroll()
      }
    }

    private func connect() {
      guard let scroll = enclosingScrollView, observedScroll !== scroll else { return }
      observedScroll = scroll
      rememberGeometry()
      scroll.contentView.postsBoundsChangedNotifications = true
      let center = NotificationCenter.default
      if let document = scroll.documentView {
        document.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(layoutChanged),
                           name: NSView.frameDidChangeNotification, object: document)
      }
      // The list itself gets shorter when a card opens over the composer, such
      // as attached files. The chat's top stays put then, so its end, and a
      // queued message's Send now, would go out of view under the card.
      scroll.contentView.postsFrameChangedNotifications = true
      center.addObserver(self, selector: #selector(layoutChanged),
                         name: NSView.frameDidChangeNotification, object: scroll.contentView)
      center.addObserver(self, selector: #selector(boundsChanged),
                         name: NSView.boundsDidChangeNotification, object: scroll.contentView)
      center.addObserver(self, selector: #selector(beginScrolling),
                         name: NSScrollView.willStartLiveScrollNotification, object: scroll)
      center.addObserver(self, selector: #selector(endScrolling),
                         name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    }

    private func disconnect() {
      pendingScroll?.cancel()
      pendingScroll = nil
      NotificationCenter.default.removeObserver(self)
      observedScroll = nil
      if mode == .gesture { mode = .away }
    }

    /// How much of the chat is below the visible part, or nil before there's a chat to measure.
    private var distanceFromEnd: CGFloat? {
      guard let scroll = observedScroll, let document = scroll.documentView else { return nil }
      let visible = scroll.contentView.bounds
      return document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
    }

    /// The least scroll away leaves the end. On the way back, 24 pt from it is close enough.
    private var isAtBottom: Bool {
      guard let distance = distanceFromEnd else { return false }
      return distance <= 2 || (distance <= 24 && distance < farthestFromEnd - 2)
    }

    func returnToTheEnd() {
      mode = .following(settling: false)
      scrollToBottomIfFollowing()
    }

    /// Tells the button after the layout that led here, never during it.
    private func reportWhetherAway() {
      guard let end, end.isAway != isAway else { return }
      Task { [weak self] in
        guard let self, end.isAway != isAway else { return }
        end.isAway = isAway
      }
    }

    private var isAway: Bool { !followsLatest && (distanceFromEnd ?? 0) > 120 }

    private func rememberGeometry() {
      defer { reportWhetherAway() }
      let distance = distanceFromEnd ?? 0
      farthestFromEnd = mode == .gesture ? max(farthestFromEnd, distance) : distance
      previousClipBounds = observedScroll?.contentView.bounds ?? .zero
      previousDocumentSize = observedScroll?.documentView?.bounds.size ?? .zero
    }

    /// The chat or the list around it changed size: a reader at the end stays there.
    @objc private func layoutChanged() {
      if followsLatest { mode = .following(settling: true) }
      rememberGeometry()
      scheduleScroll()
    }

    @objc private func beginScrolling() {
      farthestFromEnd = distanceFromEnd ?? 0
      mode = .gesture
    }

    @objc private func endScrolling() {
      // A send or the way back to the end took over from the gesture.
      if !followsLatest { mode = isAtBottom ? .following(settling: false) : .away }
      rememberGeometry()
      if followsLatest { scheduleScroll() }
    }

    @objc private func boundsChanged() {
      guard let scroll = observedScroll else { return }
      defer { rememberGeometry() }
      guard !isAdjustingScroll, hasPositionedInitially else { return }
      // Removing the waiting row can trigger a native offset correction after the
      // document notification. That correction is layout, not reader navigation.
      let event = NSApp.currentEvent
      let input = event?.type
      let recentInput = event.map { ProcessInfo.processInfo.systemUptime - $0.timestamp < 0.2 } ?? false
      let navigationKey = input == .keyDown && [115, 116, 119, 121, 125, 126].contains(Int(event?.keyCode ?? 0))
      let userNavigation = recentInput && (input == .scrollWheel || navigationKey || input == .leftMouseDragged || input == .leftMouseDown)
      if mode == .following(settling: true), !userNavigation { return }
      // Resizing/streaming changes geometry too. Only an offset change at the
      // same size is navigation; live gestures suspend following before layout.
      let bounds = scroll.contentView.bounds
      if mode != .gesture, bounds.origin != previousClipBounds.origin, bounds.size == previousClipBounds.size,
         scroll.documentView?.bounds.size == previousDocumentSize {
        if !isAtBottom { mode = .away } else if !followsLatest { mode = .following(settling: false) }
      }
    }

    private func scheduleScroll() {
      guard followsLatest, pendingScroll == nil else { return }
      let work = DispatchWorkItem { [weak self] in self?.scrollToBottomIfFollowing() }
      pendingScroll = work
      // Coalesce repeated layout changes; recheck reader intent at execution.
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30), execute: work)
    }

    func scrollToBottomIfFollowing() {
      pendingScroll?.cancel()
      pendingScroll = nil
      connect()
      guard followsLatest, window != nil,
            let scroll = observedScroll, let document = scroll.documentView else { return }
      let clip = scroll.contentView
      let bottom = document.isFlipped
        ? max(document.bounds.minY, document.bounds.maxY - clip.bounds.height)
        : document.bounds.minY
      isAdjustingScroll = true
      clip.scroll(to: NSPoint(x: clip.bounds.minX, y: bottom))
      scroll.reflectScrolledClipView(clip)
      isAdjustingScroll = false
      hasPositionedInitially = true
      mode = .following(settling: false)
      rememberGeometry()
    }
  }
}
