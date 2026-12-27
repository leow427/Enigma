import AppKit
import Carbon
import Combine

/// Whether something waits in the hidden window: a reply that ended there, a failure or a question.
/// It lasts until Enigma is next shown, and says only that something waits. While it does, opening Enigma goes
/// back to that chat (`ChatReturnState.hasWaitingReply`).
@MainActor
final class WaitingReply: ObservableObject {
  @Published private(set) var isWaiting = false
  private var observations: Set<AnyCancellable> = []

  /// `moments` fires when a request ends or a card starts to wait.
  init(moments: AnyPublisher<Void, Never>, isShown: @escaping @MainActor () -> Bool) {
    moments.sink { [weak self] in
      MainActor.assumeIsolated { if !isShown() { self?.isWaiting = true } }
    }.store(in: &observations)
    NotificationCenter.default.publisher(for: .panelPresented).sink { [weak self] _ in
      MainActor.assumeIsolated { self?.isWaiting = false }
    }.store(in: &observations)
  }
}

@MainActor
final class MenuBarController: NSObject {
  private var statusItem: NSStatusItem?
  private let panelController: SpotlightPanelController
  private let updater: AppUpdater
  private let waitingReply: WaitingReply
  private let shortcuts: ShortcutStore
  private var statusObservation: AnyCancellable?

  private static let restartToUpdate = "Restart to Update"
  private static let pendingUpdateID = NSUserInterfaceItemIdentifier("pendingUpdate")
  static let secureInputID = NSUserInterfaceItemIdentifier("secureInput")
  private static let checkForUpdatesID = NSUserInterfaceItemIdentifier("checkForUpdates")
  static let openID = NSUserInterfaceItemIdentifier("open")
  static let newChatID = NSUserInterfaceItemIdentifier("newChat")
  static let settingsID = NSUserInterfaceItemIdentifier("settings")

  /// Whether an app holds macOS's secure input, which hides modifier keys from Enigma.
  private let isSecureInputOn: @MainActor () -> Bool

  init(panelController: SpotlightPanelController, updater: AppUpdater, waitingReply: WaitingReply? = nil,
       shortcuts: ShortcutStore = .shared, isSecureInputOn: @escaping @MainActor () -> Bool = { IsSecureEventInputEnabled() }) {
    self.isSecureInputOn = isSecureInputOn
    self.panelController = panelController
    self.updater = updater
    self.waitingReply = waitingReply ?? WaitingReply(moments: .init(Empty()), isShown: { true })
    self.shortcuts = shortcuts
  }

  func install() {
    guard statusItem == nil else { return }

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.menu = makeMenu()
    statusItem = item
    if let button = item.button { followStatus(on: button) }
  }

  /// The icon carries a dot while an update waits (F33), and another while a reply or a question
  /// waits in the hidden window (U7).
  func followStatus(on button: NSButton) {
    statusObservation = updater.$offer.combineLatest(waitingReply.$isWaiting).sink { [weak button] offer, waiting in
      if let button { Self.showStatus(on: button, updateAvailable: offer.pending != nil, replyReady: waiting) }
    }
  }

  /// What the status button's tooltip and VoiceOver say. Never what the reply is.
  static func statusLabel(updateAvailable: Bool, replyReady: Bool) -> String {
    ["Enigma", replyReady ? "reply ready" : nil, updateAvailable ? "update available" : nil].compactMap(\.self).joined(separator: ", ")
  }

  static func showStatus(on button: NSButton, updateAvailable: Bool, replyReady: Bool = false) {
    button.image = statusImage(updateAvailable: updateAvailable, replyReady: replyReady)
    let label = statusLabel(updateAvailable: updateAvailable, replyReady: replyReady)
    button.setAccessibilityLabel(label)
    button.toolTip = label
  }

  /// The status image with a small dot in its top-right corner for an update, and one in its
  /// lower-right for a reply, drawn into the template, so they follow the menu bar's light and dark
  /// appearance like the mark itself.
  static func statusImage(updateAvailable: Bool, replyReady: Bool) -> NSImage? {
    guard updateAvailable || replyReady, let mark = statusImage() else { return statusImage() }
    let image = NSImage(size: mark.size, flipped: false) { rect in
      mark.draw(in: rect)
      func dot(_ side: CGFloat, y: CGFloat) {
        // A clear ring keeps the dot apart from the mark beneath it.
        let ring = NSRect(x: rect.maxX - side - 1, y: y, width: side + 2, height: side + 2)
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(ovalIn: ring).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setFill()
        NSBezierPath(ovalIn: ring.insetBy(dx: 1, dy: 1)).fill()
      }
      let update = rect.width * 0.36, reply = rect.width * 5 / 18
      if updateAvailable { dot(update, y: rect.maxY - update - 1) }
      if replyReady { dot(reply, y: rect.minY - 1) }
      return true
    }
    image.isTemplate = true
    return image
  }

  func makeMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.delegate = self
    let secureInput = NSMenuItem(title: "Shortcuts paused: an app is using secure input", action: nil, keyEquivalent: "")
    secureInput.identifier = Self.secureInputID
    secureInput.isEnabled = false
    menu.addItem(secureInput)
    menu.addItem(makeItem("Open", id: Self.openID, action: #selector(openApp)))
    menu.addItem(makeItem("New Chat", id: Self.newChatID, action: #selector(startNewChat)))
    menu.addItem(makeItem("Privacy Hide", action: #selector(hideApp)))
    menu.addItem(.separator())
    let pendingUpdate = makeItem(Self.restartToUpdate, id: Self.pendingUpdateID, action: #selector(performPendingUpdate))
    pendingUpdate.isHidden = true
    menu.addItem(pendingUpdate)
    menu.addItem(makeItem("Check for Updates…", id: Self.checkForUpdatesID, action: #selector(checkForUpdates)))
    menu.addItem(makeItem("Report a Bug…", action: #selector(reportBug)))
    menu.addItem(makeItem("Settings", id: Self.settingsID, action: #selector(openSettings)))
    menu.addItem(.separator())
    menu.addItem(makeItem("Quit", action: #selector(quitApp)))
    menuNeedsUpdate(menu)
    return menu
  }

  /// What a right-click on the Dock icon adds to macOS's own items.
  func makeDockMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(makeItem("New Chat", action: #selector(startNewChat)))
    menu.addItem(makeItem("Settings", action: #selector(openSettings)))
    return menu
  }

  /// The status item's image: the character's monochrome template, drawn from
  /// its still pose (see `EnigmaAppIcon`), at the menu bar's 18 pt. A copy, so
  /// resizing it leaves the asset's other uses alone.
  static func statusImage() -> NSImage? {
    let logo = NSImage(named: "EnigmaMenuBarMark")?.copy() as? NSImage
    logo?.size = NSSize(width: EnigmaAppIcon.menuBarSide, height: EnigmaAppIcon.menuBarSide)
    logo?.isTemplate = true
    return logo
  }

  private func makeItem(_ title: String, id: NSUserInterfaceItemIdentifier? = nil, action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.identifier = id
    item.target = self
    return item
  }

  @objc private func openApp() {
    panelController.show()
  }

  @objc private func startNewChat() {
    panelController.show()
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
  }

  @objc private func hideApp() {
    panelController.hide()
  }

  @objc private func openSettings() {
    NotificationCenter.default.post(name: .settingsRequested, object: nil)
  }

  @objc private func reportBug() {
    NotificationCenter.default.post(name: .bugReportRequested, object: nil)
  }

  @objc private func quitApp() {
    NSApp.terminate(nil)
  }

  @objc private func performPendingUpdate() {
    updater.performPendingUpdate()
  }

  @objc private func checkForUpdates() {
    updater.checkForUpdates()
  }
}

extension MenuBarController: NSMenuDelegate {
  /// The shortcut Settings → Shortcuts has now, at the item's right, which also works while the menu is open.
  private func showKeys(of shortcut: PanelShortcut, on item: NSMenuItem) {
    let binding = shortcuts.binding(.panel(shortcut)).flatMap { $0.kind == .keys ? $0 : nil }
    item.keyEquivalent = binding?.key ?? ""
    item.keyEquivalentModifierMask = binding?.flags ?? []
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    for item in menu.items {
      switch item.identifier {
      case Self.secureInputID:
        item.isHidden = !isSecureInputOn()
      case Self.pendingUpdateID:
        item.isHidden = updater.pendingUpdate == nil
        item.title = updater.pendingUpdate?.menuTitle ?? Self.restartToUpdate
      case Self.checkForUpdatesID:
        item.isEnabled = updater.canCheckForUpdates
      case Self.openID:
        // Two modifiers alone can't be a menu's key equivalent.
        item.badge = shortcuts.binding(.summon).map { NSMenuItemBadge(string: $0.display) }
      case Self.newChatID:
        showKeys(of: .newChat, on: item)
      case Self.settingsID:
        showKeys(of: .settings, on: item)
      default:
        break
      }
    }
  }
}
