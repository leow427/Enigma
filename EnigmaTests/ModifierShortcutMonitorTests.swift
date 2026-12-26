import AppKit
import XCTest
@testable import Enigma

/// Which modifier presses set off the two global shortcuts, and which don't. Everything here goes in
/// through a pretend Mac: no real monitor is installed, and the settings are a suite of their own.
@MainActor
final class ModifierShortcutMonitorTests: XCTestCase {
  private let optionOption = KeyBinding.tapTwice(.option)
  private let controlControl = KeyBinding.tapTwice(.control)
  private let optionControl = KeyBinding.together([.option, .control])

  private func start(summon: KeyBinding?, selection: KeyBinding?) throws -> PretendMac {
    let mac = try PretendMac(test: self)
    mac.store.set(summon, for: .summon)
    mac.store.set(selection, for: .selection)
    mac.start()
    return mac
  }

  // MARK: Which shortcut fires

  func testEachKindFiresOnlyForItsOwnBinding() throws {
    let shift = KeyBinding.tapTwice(.shift), commandShift = KeyBinding.together([.command, .shift])
    for (summon, selection) in [(optionControl, shift), (optionOption, commandShift), (optionOption, shift), (optionControl, commandShift)] {
      let mac = try start(summon: summon, selection: selection)
      let name = "\(summon.display) and \(selection.display)"
      XCTAssertEqual(mac.together(.leftOption, .leftControl), summon == optionControl ? [.summon] : [], name)
      XCTAssertEqual(mac.tapTwice(.leftOption), summon == optionOption ? [.summon] : [], name)
      XCTAssertEqual(mac.together(.leftCommand, .leftShift), selection == commandShift ? [.selection] : [], name)
      XCTAssertEqual(mac.tapTwice(.leftShift), selection == shift ? [.selection] : [], name)
      XCTAssertEqual(mac.tapTwice(.leftControl) + mac.tapTwice(.leftCommand) + mac.together(.leftOption, .leftShift), [], name)
    }
  }

  func testTheDefaultsFireInEnigmaAndInOtherApps() throws {
    let mac = try PretendMac(test: self)
    mac.start()
    for inEnigma in [false, true] {
      mac.isEnigmaInFront = inEnigma
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
      XCTAssertEqual(mac.tapTwice(.leftOption), [.selection])
    }
  }

  func testNoShortcutOrOneWithAKeyNeverFires() throws {
    for binding in [nil, KeyBinding.keys("k", [.option, .control], keyCode: 40), .keys("k", .option, keyCode: 40),
                    // Nothing writes this one, but settings are read from a file.
                    KeyBinding(kind: .doubleTap, modifiers: NSEvent.ModifierFlags([.option, .control]).rawValue)] {
      let mac = try start(summon: binding, selection: binding)
      XCTAssertEqual(mac.together(.leftOption, .leftControl) + mac.tapTwice(.leftOption) + mac.tapTwice(.leftControl), [])
    }
  }

  func testFiresOnTheReleaseNotThePress() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    XCTAssertEqual(mac.press(.leftOption) + mac.press(.leftControl), [])
    XCTAssertEqual(mac.release(.leftControl), [.summon])
    XCTAssertEqual(mac.release(.leftOption), [])
    XCTAssertEqual(mac.tap(.leftOption) + mac.press(.leftOption), [])
    XCTAssertEqual(mac.release(.leftOption), [.selection])
    XCTAssertEqual(mac.tap(.leftOption), [], "A third tap starts over")
  }

  // MARK: Both actions on one shortcut

  /// Settings can leave both actions on one shortcut. The summon double tap is seen first and resets
  /// the selection's, so only it fires; with a chord, the selection's fires and then summon's.
  func testBothActionsOnOneShortcut() throws {
    let taps = try start(summon: optionOption, selection: optionOption)
    XCTAssertEqual(taps.tapTwice(.leftOption), [.summon])
    XCTAssertEqual(taps.tapTwice(.leftOption), [.summon])
    let chords = try start(summon: optionControl, selection: optionControl)
    XCTAssertEqual(chords.together(.leftOption, .leftControl), [.selection, .summon])
    XCTAssertEqual(chords.together(.leftControl, .leftOption), [.selection, .summon])
  }

  func testSettingsCanLeaveBothActionsOnOneShortcut() throws {
    let mac = try start(summon: optionOption, selection: controlControl)
    mac.store.reset(.selection)
    XCTAssertEqual(mac.store.binding(.selection), mac.store.binding(.summon))
    XCTAssertEqual(mac.tapTwice(.leftOption), [.summon])
  }

  /// Each shortcut asks for itself whether it's paused, because an earlier one may have changed that.
  func testWhatTheFirstHandlerChangesHoldsForTheSecond() throws {
    let changes: [(PretendMac) -> Void] = [
      { $0.store.isRecording = true }, { $0.isSecureInputOn = true }, { $0.store.set(nil, for: .summon) },
    ]
    for change in changes {
      let mac = try start(summon: optionControl, selection: optionControl)
      mac.onFire = { [unowned mac] action in if action == .selection { change(mac) } }
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.selection])
    }
  }

  // MARK: Changing the shortcut

  func testAChangedShortcutWorksFromTheNextPress() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
    mac.store.set(.together([.command, .shift]), for: .summon)
    mac.store.set(.tapTwice(.shift), for: .selection)
    XCTAssertEqual(mac.together(.leftOption, .leftControl) + mac.tapTwice(.leftOption), [])
    XCTAssertEqual(mac.together(.leftCommand, .leftShift), [.summon])
    XCTAssertEqual(mac.tapTwice(.leftShift), [.selection])
    mac.store.set(controlControl, for: .summon)
    mac.store.set(optionControl, for: .selection)
    XCTAssertEqual(mac.tapTwice(.leftControl), [.summon])
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.selection])
  }

  func testANewChordFiresOnItsFirstPress() throws {
    let mac = try start(summon: optionControl, selection: nil)
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
    mac.store.set(.together([.command, .shift]), for: .summon)
    XCTAssertEqual(mac.together(.leftCommand, .leftShift), [.summon])
  }

  func testAChordChangedInTheMiddleOfAPressWaitsUntilEverythingIsReleased() throws {
    let mac = try start(summon: .together([.command, .shift]), selection: nil)
    _ = mac.press(.leftOption)
    mac.store.set(optionControl, for: .summon)
    XCTAssertEqual(mac.press(.leftControl) + mac.release(.leftControl) + mac.release(.leftOption), [], "⌥ was down before the change")
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])

    // From a double tap to a chord, with ⌥ already down.
    mac.store.set(optionOption, for: .summon)
    _ = mac.press(.leftOption)
    mac.store.set(optionControl, for: .summon)
    XCTAssertEqual(mac.press(.leftControl), [])
    XCTAssertEqual(mac.release(.leftControl) + mac.release(.leftOption), [], "⌥ went down while it was a double tap")

    // Off and on again while both are held: nothing was seen in between, so it still counts.
    _ = mac.press(.leftOption); _ = mac.press(.leftControl)
    mac.store.set(nil, for: .summon)
    mac.store.set(optionControl, for: .summon)
    XCTAssertEqual(mac.release(.leftControl), [.summon])
    _ = mac.release(.leftOption)

    // Off for one event, then back.
    _ = mac.press(.leftOption)
    mac.store.set(nil, for: .summon)
    _ = mac.press(.leftControl)
    mac.store.set(optionControl, for: .summon)
    XCTAssertEqual(mac.release(.leftControl) + mac.release(.leftOption), [])
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
  }

  func testAChordChangedToOneThatSharesAModifierAlsoWaits() throws {
    let mac = try start(summon: .together([.option, .shift]), selection: nil)
    _ = mac.together(.leftOption, .leftShift)
    _ = mac.press(.leftOption)
    mac.store.set(optionControl, for: .summon)
    XCTAssertEqual(mac.press(.leftControl) + mac.release(.leftControl) + mac.release(.leftOption), [])
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
  }

  func testADoubleTapChangedBetweenItsTapsStartsOver() throws {
    let mac = try start(summon: nil, selection: optionOption)
    _ = mac.tap(.leftOption)
    mac.store.set(controlControl, for: .selection)
    XCTAssertEqual(mac.tap(.leftControl), [], "One tap of each isn't two of either")
    XCTAssertEqual(mac.tap(.leftControl), [.selection])

    _ = mac.press(.leftControl)
    mac.store.set(optionOption, for: .selection)
    XCTAssertEqual(mac.release(.leftControl) + mac.tap(.leftOption), [])
    XCTAssertEqual(mac.tap(.leftOption), [.selection])

    // Another kind for one event, then back.
    _ = mac.tap(.leftOption)
    mac.store.set(optionControl, for: .selection)
    _ = mac.press(.leftOption)
    mac.store.set(optionOption, for: .selection)
    XCTAssertEqual(mac.release(.leftOption), [])
    XCTAssertEqual(mac.tapTwice(.leftOption), [.selection])
  }

  // MARK: Pauses

  func testNothingFiresDuringSecureInputOrRecording() throws {
    let pauses: [(PretendMac, Bool) -> Void] = [{ $0.isSecureInputOn = $1 }, { $0.store.isRecording = $1 }]
    for pause in pauses {
      let mac = try start(summon: optionControl, selection: optionOption)
      pause(mac, true)
      XCTAssertEqual(mac.together(.leftOption, .leftControl) + mac.tapTwice(.leftOption), [])
      pause(mac, false)
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
      XCTAssertEqual(mac.tapTwice(.leftOption), [.selection])

      // Starting in the middle, with both kinds half done.
      _ = mac.press(.leftOption); _ = mac.press(.leftControl)
      pause(mac, true)
      XCTAssertEqual(mac.release(.leftControl) + mac.release(.leftOption), [])
      pause(mac, false)
      _ = mac.tap(.leftOption)
      pause(mac, true)
      _ = mac.press(.leftOption)
      pause(mac, false)
      XCTAssertEqual(mac.release(.leftOption), [], "The second press was missed")

      // Ending in the middle.
      pause(mac, true)
      _ = mac.press(.leftOption)
      pause(mac, false)
      XCTAssertEqual(mac.press(.leftControl) + mac.release(.leftControl) + mac.release(.leftOption), [])
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
      pause(mac, true)
      _ = mac.tap(.leftOption)
      pause(mac, false)
      XCTAssertEqual(mac.tap(.leftOption), [])
      XCTAssertEqual(mac.tap(.leftOption), [.selection])
    }
  }

  // MARK: Other input

  func testKeysAndClicksCancelBothKindsButScrollingOnlyTheDoubleTap() throws {
    for (input, cancelsChord) in [(CGEventType.keyDown, true), (.leftMouseDown, true), (.rightMouseDown, true),
                                  (.otherMouseDown, true), (.scrollWheel, false), (.mouseMoved, false)] {
      let mac = try start(summon: optionControl, selection: optionOption)
      _ = mac.press(.leftOption); _ = mac.press(.leftControl)
      mac.use(input)
      XCTAssertEqual(mac.release(.leftControl), cancelsChord ? [] : [.summon], "\(input.rawValue)")
      _ = mac.release(.leftOption)
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])

      let cancelsTap = input != .mouseMoved
      _ = mac.tap(.leftOption)
      mac.use(input)
      XCTAssertEqual(mac.tap(.leftOption), cancelsTap ? [] : [.selection], "\(input.rawValue) between the taps")
      if cancelsTap { XCTAssertEqual(mac.tap(.leftOption), [.selection]) }
      _ = mac.tap(.leftOption); _ = mac.press(.leftOption)
      mac.use(input)
      XCTAssertEqual(mac.release(.leftOption), cancelsTap ? [] : [.selection], "\(input.rawValue) during the second tap")
    }
  }

  func testLeftAndRightKeys() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    XCTAssertEqual(mac.together(.rightOption, .leftControl), [.summon])
    XCTAssertEqual(mac.together(.leftOption, .rightControl), [.summon])
    XCTAssertEqual(mac.tapTwice(.rightOption), [.selection])
    XCTAssertEqual(mac.tap(.leftOption) + mac.tap(.rightOption), [.selection], "One tap of each")
    XCTAssertEqual(mac.press(.leftOption) + mac.press(.rightOption) + mac.release(.leftOption) + mac.release(.rightOption), [])
    XCTAssertEqual(mac.tap(.leftOption), [], "Both at once wasn't a tap")
    XCTAssertEqual(mac.tap(.leftOption), [.selection])
  }

  func testAThirdModifierCancelsBothKinds() throws {
    for third in [Key.leftShift, .leftCommand, .function] {
      let mac = try start(summon: optionControl, selection: optionOption)
      _ = mac.press(.leftOption); _ = mac.press(.leftControl)
      XCTAssertEqual(mac.tap(third) + mac.release(.leftControl) + mac.release(.leftOption), [])
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
      _ = mac.tap(.leftOption)
      XCTAssertEqual(mac.tap(third) + mac.tap(.leftOption), [])
      XCTAssertEqual(mac.tap(.leftOption), [.selection])
    }
  }

  // MARK: Double-tap speed

  func testTheDoubleTapSpeedIsKeptWithinItsLimits() throws {
    // From the first release to the second. 0.35 is what an unusable setting becomes.
    for (setting, longest) in [(nil, 0.35), (0.2, 0.2), (0.5, 0.5), (0.6, 0.6), (0.199, 0.35), (0.601, 0.35), (0, 0.35), (-1, 0.35), (9, 0.35)]
      as [(Double?, Double)] {
      let mac = try start(summon: nil, selection: optionOption)
      mac.defaults.set(setting, forKey: "enigma.selection.doubleOption.interval")
      for (gap, fires) in [(longest - 0.01, true), (longest + 0.01, false)] {
        _ = mac.tap(.leftOption)
        _ = mac.press(.leftOption, after: gap - 0.05)
        XCTAssertEqual(mac.release(.leftOption, after: 0.05), fires ? [.selection] : [], "\(setting ?? .nan) at \(gap)")
        mac.now += 5
      }
    }
  }

  func testTheSpeedCanChangeBetweenTheTaps() throws {
    let mac = try start(summon: optionOption, selection: nil)
    _ = mac.tap(.leftOption)
    mac.defaults.set(0.6, forKey: "enigma.selection.doubleOption.interval")
    _ = mac.press(.leftOption, after: 0.45)
    XCTAssertEqual(mac.release(.leftOption), [.summon])
  }

  // MARK: Reset

  func testResetClearsOnlyTheSelectionDoubleTap() throws {
    let selection = try start(summon: optionControl, selection: optionOption)
    _ = selection.tap(.leftOption)
    selection.reset()
    XCTAssertEqual(selection.tap(.leftOption), [])
    XCTAssertEqual(selection.tap(.leftOption), [.selection])
    _ = selection.tap(.leftOption); _ = selection.press(.leftOption)
    selection.reset()
    XCTAssertEqual(selection.release(.leftOption), [])
    _ = selection.press(.leftOption); _ = selection.press(.leftControl)
    selection.reset()
    XCTAssertEqual(selection.release(.leftControl), [.summon], "The summon chord goes on")

    let others = try start(summon: optionOption, selection: optionControl)
    _ = others.tap(.leftOption)
    others.reset()
    XCTAssertEqual(others.tap(.leftOption), [.summon], "The summon double tap goes on")
    _ = others.press(.leftOption); _ = others.press(.leftControl)
    others.reset()
    XCTAssertEqual(others.release(.leftControl), [.selection], "So does the selection chord")
  }

  // MARK: Starting and stopping

  func testStoppingInTheMiddleOfAPressForgetsIt() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    _ = mac.press(.leftOption); _ = mac.press(.leftControl)
    mac.stop()
    XCTAssertEqual(mac.release(.leftControl), [], "Stopped")
    mac.start()
    XCTAssertEqual(mac.press(.leftControl) + mac.release(.leftControl) + mac.release(.leftOption), [], "⌥ was down at the start")
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])

    _ = mac.press(.leftOption); _ = mac.press(.leftControl)
    mac.stop(); mac.start()
    XCTAssertEqual(mac.release(.leftControl) + mac.release(.leftOption), [], "Both were down at the start")

    _ = mac.tap(.leftOption)
    mac.stop(); mac.start()
    XCTAssertEqual(mac.tap(.leftOption), [])
    XCTAssertEqual(mac.tap(.leftOption), [.selection])
    mac.stop()
    XCTAssertEqual(mac.together(.leftOption, .leftControl) + mac.tapTwice(.leftOption), [])

    let others = try start(summon: optionOption, selection: optionControl)
    _ = others.press(.leftOption); _ = others.press(.leftControl)
    others.stop(); others.start()
    XCTAssertEqual(others.release(.leftControl) + others.release(.leftOption), [])
    _ = others.tap(.leftOption)
    others.stop(); others.start()
    XCTAssertEqual(others.tap(.leftOption), [])
  }

  func testAChordOtherThanTheDefaultFiresOnItsFirstPressAfterStarting() throws {
    let mac = try start(summon: .together([.command, .shift]), selection: optionControl)
    for _ in 0..<2 {
      XCTAssertEqual(mac.together(.leftCommand, .leftShift), [.summon])
      XCTAssertEqual(mac.together(.leftCommand, .leftShift), [.summon])
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.selection])
      mac.stop(); mac.start()
    }
  }

  // MARK: Another app comes to the front

  func testAnotherAppComingForwardResetsOnlyDoubleTaps() throws {
    for (summon, selection) in [(optionControl, optionOption), (optionOption, optionControl)] {
      let mac = try start(summon: summon, selection: selection)
      let chord: ShortcutAction = summon == optionControl ? .summon : .selection
      _ = mac.tap(.leftOption)
      mac.switchApps()
      XCTAssertEqual(mac.accessChecks, 1, "Settings and the cards follow a changed permission")
      XCTAssertEqual(mac.tap(.leftOption), [])
      XCTAssertEqual(mac.tap(.leftOption), [chord == .summon ? .selection : .summon])
      _ = mac.press(.leftOption); _ = mac.press(.leftControl)
      mac.switchApps()
      XCTAssertEqual(mac.release(.leftControl), [chord])
    }
  }

  /// Global monitors need adding again once Accessibility is allowed.
  func testAChangedPermissionStartsOver() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    let running = 2  // One for other apps, one for Enigma.
    XCTAssertEqual(mac.monitorsRunning, running)
    mac.start()
    XCTAssertEqual(mac.monitorsAdded, running, "Already started")
    mac.switchApps()
    XCTAssertEqual(mac.monitorsAdded, running)
    for trusted in [true, false] {
      let added = mac.monitorsAdded
      mac.isTrusted = trusted
      _ = mac.press(.leftOption); _ = mac.press(.leftControl)
      mac.switchApps()
      XCTAssertEqual(mac.monitorsAdded, added + running)
      XCTAssertEqual(mac.monitorsRunning, running, "The old ones are gone")
      XCTAssertEqual(mac.release(.leftControl) + mac.release(.leftOption), [], "Both were down at the start")
      XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
      XCTAssertEqual(mac.tapTwice(.leftOption), [.selection])
      mac.switchApps()
      XCTAssertEqual(mac.monitorsAdded, added + running, "Only once for each change")
    }
    mac.stop()
    XCTAssertEqual(mac.monitorsRunning, 0)
    mac.isTrusted = true
    mac.switchApps()
    XCTAssertEqual(mac.monitorsRunning, 0, "Stopped, it no longer follows the permission")
  }

  /// Any refresh counts, such as the permission card's, while System Settings is still in front.
  func testAllowingAccessibilityStartsOverWithoutSwitchingApps() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    let added = mac.monitorsAdded
    mac.isTrusted = true
    mac.access.refresh()
    XCTAssertEqual(mac.monitorsAdded, added + 2)
    XCTAssertEqual(mac.monitorsRunning, 2, "The old ones are gone")
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [.summon])
    mac.access.refresh()
    XCTAssertEqual(mac.monitorsAdded, added + 2, "Only once for each change")
  }

  // MARK: Handlers

  /// A handler can open a window and let events through before it returns.
  func testAHandlerThatLetsMoreEventsThroughFiresOnce() throws {
    let chord = try start(summon: optionControl, selection: nil)
    chord.onFire = { [unowned chord] _ in chord.onFire = nil; _ = chord.release(.leftOption) }
    XCTAssertEqual(chord.together(.leftOption, .leftControl), [.summon])
    XCTAssertEqual(chord.together(.leftOption, .leftControl), [.summon])
    let taps = try start(summon: optionOption, selection: nil)
    taps.onFire = { [unowned taps] _ in taps.onFire = nil; _ = taps.tap(.leftOption) }
    XCTAssertEqual(taps.tapTwice(.leftOption), [.summon])
    XCTAssertEqual(taps.tap(.leftOption), [.summon], "The tap inside the handler was the first of two")
  }

  func testNothingKeepsTheMonitorAlive() throws {
    let mac = try start(summon: optionControl, selection: optionOption)
    XCTAssertTrue(mac.dropMonitor())
    XCTAssertEqual(mac.together(.leftOption, .leftControl), [])
  }

  // MARK: Saved settings

  /// People's choices are stored under these names.
  func testTheSavedSettingsKeepTheirNames() {
    XCTAssertEqual(ModifierShortcutMonitor.modifierKey, "enigma.selection.modifier")
    XCTAssertEqual(ModifierShortcutMonitor.enabledKey, "enigma.selection.doubleOption.enabled")
    XCTAssertEqual(ModifierShortcutMonitor.intervalKey, "enigma.selection.doubleOption.interval")
  }
}

// MARK: - The pretend Mac

/// A modifier key by its hardware code.
enum Key: UInt16, CaseIterable {
  case leftOption = 58, rightOption = 61, leftCommand = 55, rightCommand = 54
  case leftShift = 56, rightShift = 60, leftControl = 59, rightControl = 62, function = 63

  var flag: NSEvent.ModifierFlags {
    switch self {
    case .leftOption, .rightOption: .option
    case .leftCommand, .rightCommand: .command
    case .leftShift, .rightShift: .shift
    case .leftControl, .rightControl: .control
    case .function: .function
    }
  }
}

extension KeyBinding {
  static func tapTwice(_ modifier: NSEvent.ModifierFlags) -> KeyBinding { KeyBinding(kind: .doubleTap, modifiers: modifier.rawValue) }
  static func together(_ modifiers: NSEvent.ModifierFlags) -> KeyBinding { KeyBinding(kind: .chord, modifiers: modifiers.rawValue) }
}

/// Keys, settings and permissions for the shortcut monitor, wired to it as the app delegate does.
@MainActor
final class PretendMac {
  let defaults: UserDefaults
  let store: ShortcutStore
  var now: TimeInterval = 100
  var isEnigmaInFront = false
  var isSecureInputOn = false
  var isTrusted = false
  /// Called as a shortcut fires, after it's noted.
  var onFire: ((ShortcutAction) -> Void)?
  private(set) var accessChecks = 0
  private(set) lazy var access = SelectionAccessibilityAccess(
    checkTrust: { [unowned self] in accessChecks += 1; return isTrusted }, prompt: {}, openSettings: { _ in })
  private(set) var monitorsAdded = 0
  private var held: Set<Key> = []
  private var counts: [UInt32: UInt32] = [:]
  private var fired: [ShortcutAction] = []
  private var globalMonitors: [(id: Int, receive: (NSEvent) -> Void)] = []
  private var localMonitors: [(id: Int, receive: (NSEvent) -> NSEvent?)] = []
  private let activations = NotificationCenter()

  init(test: XCTestCase) throws {
    defaults = test.scratchDefaults()
    store = ShortcutStore(defaults: defaults)
    makeMonitor()
    // Not the one it's made with.
    accessChecks = 0
  }

  // MARK: The app delegate's part

  private var monitor: ModifierShortcutMonitor?

  private func makeMonitor() {
    monitor = ModifierShortcutMonitor(
      mac: source, summon: { [unowned self] in reset(); fire(.summon) }, selection: { [unowned self] in fire(.selection) })
  }
  func start() { monitor?.start() }
  func stop() { monitor?.stop() }
  func reset() { monitor?.reset() }
  /// Without stopping it first. Returns whether it's gone.
  func dropMonitor() -> Bool {
    weak let dropped = monitor
    monitor = nil
    return dropped == nil
  }

  // MARK: What the monitor sees

  var source: ModifierEventSource {
    ModifierEventSource(
      store: store, defaults: defaults,
      isSecureInputOn: { [unowned self] in isSecureInputOn },
      inputCount: { [unowned self] types in types.reduce(0) { $0 &+ counts[$1.rawValue, default: 0] } },
      heldModifiers: { [unowned self] in flags },
      access: access,
      activations: activations,
      addGlobalMonitor: { [unowned self] in monitorsAdded += 1; globalMonitors.append((monitorsAdded, $0)); return monitorsAdded },
      addLocalMonitor: { [unowned self] in monitorsAdded += 1; localMonitors.append((monitorsAdded, $0)); return monitorsAdded },
      removeMonitor: { [unowned self] token in
        globalMonitors.removeAll { $0.id == token as? Int }
        localMonitors.removeAll { $0.id == token as? Int }
      })
  }
  var monitorsRunning: Int { globalMonitors.count + localMonitors.count }
  private var flags: NSEvent.ModifierFlags { held.reduce(into: []) { $0.formUnion($1.flag) } }
  private func fire(_ action: ShortcutAction) { fired.append(action); onFire?(action) }

  // MARK: What a person does. Each says which shortcuts fired.

  func press(_ key: Key, after delay: TimeInterval = 0.04) -> [ShortcutAction] { held.insert(key); return send(key, after: delay) }
  func release(_ key: Key, after delay: TimeInterval = 0.04) -> [ShortcutAction] { held.remove(key); return send(key, after: delay) }
  func tap(_ key: Key) -> [ShortcutAction] { press(key) + release(key) }
  func tapTwice(_ key: Key) -> [ShortcutAction] { tap(key) + tap(key) }
  func together(_ first: Key, _ second: Key) -> [ShortcutAction] {
    press(first) + press(second) + release(second) + release(first)
  }
  /// A key press, click or scroll, which only the system's count shows.
  func use(_ input: CGEventType) { counts[input.rawValue, default: 0] += 1 }
  func switchApps() { activations.post(name: NSWorkspace.didActivateApplicationNotification, object: nil) }

  /// macOS calls the last global monitor added first.
  private func send(_ key: Key, after delay: TimeInterval) -> [ShortcutAction] {
    now += delay
    let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: now, windowNumber: 0, context: nil,
                                 characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue)!
    let before = fired.count
    if isEnigmaInFront {
      for monitor in localMonitors.reversed() { XCTAssertTrue(monitor.receive(event) === event, "Enigma still gets the key") }
    } else {
      for monitor in globalMonitors.reversed() { monitor.receive(event) }
    }
    return Array(fired[before...])
  }
}
