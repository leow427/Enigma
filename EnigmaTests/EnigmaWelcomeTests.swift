import AppKit
import SwiftUI
import XCTest
@testable import Enigma

/// First-run setup: its flow logic, its rendering at the panel's sizes, the
/// window it opens in, and its screenshots.
final class EnigmaWelcomeTests: XCTestCase {
  private let gib = LocalHardwareProfile.gib

  // MARK: Flow logic

  /// The last page while a model is still on its way.
  @MainActor
  func testTheLastPageSaysAModelIsDownloading() {
    let downloading = LocalChatViewModel.ModelOperation.downloading(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2))
    XCTAssertNil(WelcomeSetup.modelLine(hasModel: true, operation: nil))
    XCTAssertNil(WelcomeSetup.modelLine(hasModel: true, operation: downloading))
    XCTAssertEqual(WelcomeSetup.modelLine(hasModel: false, operation: downloading)?.isBusy, true)
    XCTAssertEqual(WelcomeSetup.modelLine(hasModel: false, operation: downloading)?.text,
                   "Your model is still downloading. You can chat as soon as it's ready.")
    XCTAssertEqual(WelcomeSetup.modelLine(hasModel: false, operation: nil)?.isBusy, false)
    XCTAssertTrue(WelcomeSetup.canGoBack(downloading, canChangeModels: false))
    XCTAssertFalse(WelcomeSetup.canGoBack(.installing, canChangeModels: false))
    XCTAssertTrue(WelcomeSetup.canGoBack(nil, canChangeModels: true))
  }

  /// VoiceOver reads the counter in words and each checklist step's state.
  @MainActor
  func testTourCardSpeaksItsSteps() {
    XCTAssertEqual(GuidedTour.Stop.stepState(isDone: true, isCurrent: false), "done")
    XCTAssertEqual(GuidedTour.Stop.stepState(isDone: false, isCurrent: true), "current")
    XCTAssertEqual(GuidedTour.Stop.stepState(isDone: false, isCurrent: false), "to do")
  }

  /// The card's green button moves the tour on, so it says Next at every stop
  /// rather than what the demo does, like Send; the last stop ends the tour.
  func testTourCardButtonSaysNext() {
    for stop in GuidedTour.Stop.allCases where stop != .done {
      XCTAssertEqual(GuidedTourCard.advanceLabel(at: stop), "Next", "\(stop)")
    }
    XCTAssertEqual(GuidedTourCard.advanceLabel(at: .done), "Start chatting")
  }

  /// Four stops, then the end, which goes on to the other five only when asked.
  @MainActor
  func testTheTourHasFourStopsAndMoreWhenAsked() {
    let tour = GuidedTour(defaults: UserDefaults(suiteName: #function)!, persists: false)
    defer { tour.end() }
    func walk() -> [GuidedTour.Stop] {
      var stops: [GuidedTour.Stop] = []
      while let stop = tour.stop, stops.count < 20 { stops.append(stop); if stop == .done { break }; tour.next() }
      return stops
    }
    // `go` would open the pretend document at the selection stop, so only the order is checked here.
    XCTAssertEqual(GuidedTour.main, [.ask, .keys, .selection, .permissions, .done])
    XCTAssertEqual(Set(GuidedTour.main + GuidedTour.more), Set(GuidedTour.Stop.allCases))
    XCTAssertTrue(tour.position(of: .permissions).map { $0 == (4, 4) } == true)
    XCTAssertNil(tour.position(of: .done))
    tour.go(.done)
    XCTAssertTrue(tour.offersMore)
    tour.showMore()
    XCTAssertFalse(tour.canGoBack(from: .code))
    XCTAssertTrue(tour.position(of: .files).map { $0 == (2, 5) } == true)
    XCTAssertEqual(walk(), GuidedTour.more + [.done])
    XCTAssertFalse(tour.offersMore, "Everything has been shown")
    tour.back()
    XCTAssertEqual(tour.stop, .modes)

    tour.show(.files)
    XCTAssertNil(tour.position(of: .files), "One stop on its own isn't counted")
    XCTAssertFalse(tour.canGoBack(from: .files))
    XCTAssertEqual(walk(), [.files, .done])
    tour.next()
    XCTAssertNil(tour.stop)

    // Picked up after a restart at a stop of the longer route.
    tour.go(.messages)
    XCTAssertEqual(tour.route, GuidedTour.more + [.done])
  }

  func testInviteShowsOnceToExistingUsersOnly() {
    let defaults = UserDefaults(suiteName: #function)!
    defaults.removePersistentDomain(forName: #function)
    XCTAssertTrue(GuidedTour.showsInvite(defaults: defaults, setupCompleted: true, isFreshSetup: false))
    XCTAssertFalse(GuidedTour.showsInvite(defaults: defaults, setupCompleted: true, isFreshSetup: true))
    XCTAssertFalse(GuidedTour.showsInvite(defaults: defaults, setupCompleted: false, isFreshSetup: false))
    defaults.set(true, forKey: GuidedTour.inviteKey)
    XCTAssertFalse(GuidedTour.showsInvite(defaults: defaults, setupCompleted: true, isFreshSetup: false))
  }

  /// Someone who finished setup (with or without the tour) or took the tour from
  /// Replay has seen it: the invite never follows.
  @MainActor
  func testFinishingSetupOrTakingTheTourRetiresTheInvite() {
    for takeTour in [false, true] {
      let suite = "\(#function)-\(takeTour)"
      let defaults = UserDefaults(suiteName: suite)!
      defaults.removePersistentDomain(forName: suite)
      let setup = WelcomeSetup(defaults: defaults)
      setup.start(hasInstalledModels: false)
      setup.finish(takeTour: takeTour)
      GuidedTour.shared.end()
      let nextLaunch = WelcomeSetup(defaults: defaults)
      nextLaunch.start(hasInstalledModels: true)
      XCTAssertFalse(GuidedTour.showsInvite(defaults: defaults, setupCompleted: true,
                                            isFreshSetup: !nextLaunch.wasCompletedBeforeLaunch), "takeTour \(takeTour)")
    }
  }

  @MainActor
  func testSetupInterruptedBeforeTheUpdateResumesWithoutAnInvite() {
    let defaults = UserDefaults(suiteName: #function)!
    defaults.removePersistentDomain(forName: #function)
    defaults.set(WelcomeSetup.Step.models.rawValue, forKey: WelcomeSetup.progressKey)
    let setup = WelcomeSetup(defaults: defaults)
    setup.start(hasInstalledModels: true)
    XCTAssertTrue(setup.isPresented)
    XCTAssertEqual(setup.step, .models)
    XCTAssertFalse(setup.wasCompletedBeforeLaunch)
  }

  @MainActor
  func testExistingUsersCountAsSetUpBeforeLaunch() {
    let defaults = UserDefaults(suiteName: #function)!
    defaults.removePersistentDomain(forName: #function)
    let migrated = WelcomeSetup(defaults: defaults)
    migrated.start(hasInstalledModels: true)
    XCTAssertFalse(migrated.isPresented)
    XCTAssertTrue(migrated.wasCompletedBeforeLaunch, "Someone with a model from before setup existed")
    let finished = WelcomeSetup(defaults: defaults)
    finished.start(hasInstalledModels: false)
    XCTAssertTrue(finished.wasCompletedBeforeLaunch)
    let fresh = WelcomeSetup(defaults: UserDefaults(suiteName: #function + ".fresh")!)
    UserDefaults(suiteName: #function + ".fresh")!.removePersistentDomain(forName: #function + ".fresh")
    fresh.start(hasInstalledModels: false)
    XCTAssertFalse(fresh.wasCompletedBeforeLaunch)
  }

  @MainActor
  func testCounterReadsTheStepOutOfFour() {
    XCTAssertEqual(WelcomeSetup.Step.allCases.map(WelcomeSetup.counter(for:)), ["1/4", "2/4", "3/4", "4/4"])
  }

  @MainActor
  func testBackAndContinueStayWithinTheFourSteps() throws {
    let setup = WelcomeSetup(defaults: try defaults())
    setup.replay()
    setup.goBack()
    XCTAssertEqual(setup.step, .welcome, "Back on the first step stays there")
    var visited = [setup.step]
    for _ in 0..<5 {
      setup.advance()
      visited.append(setup.step)
    }
    XCTAssertEqual(visited, [.welcome, .models, .connections, .walkthrough, .walkthrough, .walkthrough])
    setup.goBack()
    XCTAssertEqual(setup.step, .connections)
  }

  @MainActor
  func testCharacterGlidesFromTheWelcomeIntoTheStepHeader() {
    XCTAssertEqual(WelcomeSetup.characterSlot(for: .welcome), .hero)
    XCTAssertEqual(WelcomeSetup.CharacterSlot.hero.size, 170)
    XCTAssertEqual(WelcomeSetup.CharacterSlot.header.size, 44)
    XCTAssertNotEqual(WelcomeSetup.CharacterSlot.hero.id, WelcomeSetup.CharacterSlot.header.id)
    for step in [WelcomeSetup.Step.models, .connections, .walkthrough] {
      XCTAssertEqual(WelcomeSetup.characterSlot(for: step), .header)
    }
    XCTAssertEqual(WelcomeSetup.characterTransition(from: .welcome, to: .models), .glide)
    XCTAssertEqual(WelcomeSetup.characterTransition(from: .models, to: .welcome), .automatic,
                   "Back to the welcome drops it into the large slot")
    XCTAssertNil(WelcomeSetup.characterTransition(from: .models, to: .connections),
                 "Between later steps it stays in the header")
    XCTAssertNil(WelcomeSetup.characterTransition(from: .welcome, to: .welcome))
  }

  @MainActor
  func testCharacterThinksListensAndShowsErrorsOnTheRightSteps() {
    typealias Activity = WelcomeSetup.Activity
    let state = WelcomeSetup.characterState
    XCTAssertEqual(state(.models, Activity(isDetectingHardware: true)), .thinking)
    XCTAssertEqual(state(.models, Activity(isInstalling: true)), .thinking)
    XCTAssertEqual(state(.models, Activity(installFailed: true)), .error)
    XCTAssertEqual(state(.models, Activity()), .idle)
    XCTAssertEqual(state(.models, Activity(connectionFailed: true)), .idle,
                   "Connection cues belong to the connections step")
    // Retargeted (CP8): the welcome has no key field, so nothing makes it listen.
    XCTAssertEqual(state(.connections, Activity()), .idle)
    XCTAssertEqual(state(.connections, Activity(connectionFailed: true)), .error)
    XCTAssertEqual(state(.connections, Activity(isInstalling: true)), .idle)
    for step in [WelcomeSetup.Step.welcome, .walkthrough] {
      XCTAssertEqual(state(step, Activity(isDetectingHardware: true, isInstalling: true, installFailed: true,
                                          connectionFailed: true)), .idle)
    }
  }

  @MainActor
  func testDownloadingVerifyingAndCheckingCountAsInstalling() {
    let progress = ModelDownloadProgress(receivedByteCount: 5, expectedByteCount: 10)
    let installing: [LocalChatViewModel.ModelOperation?] = [.downloading(progress), .waitingToInstall, .installing, .benchmarking]
    let other: [LocalChatViewModel.ModelOperation?] = [nil, .deleting]
    XCTAssertTrue(installing.allSatisfy(WelcomeSetup.isInstalling))
    XCTAssertFalse(other.contains(where: WelcomeSetup.isInstalling))
    XCTAssertTrue(WelcomeSetup.installFailed("The download couldn't be verified."))
    XCTAssertFalse(WelcomeSetup.installFailed(nil), "A chat error is not an install failure")
  }

  @MainActor
  func testModelStepHasOneActionThatContinuesExactlyWhenSetupAllowsIt() throws {
    let recommendations = LocalModelSelector.select(manifest: .bundled, hardware: hardware(memory: 32))
    let selected = try XCTUnwrap(WelcomeSetup.choices(recommendations).first)
    let current = installedModel(for: selected)
    var stale = current
    stale.visionConfiguration?.packageRevision = "old"
    let action = WelcomeSetup.modelAction
    XCTAssertEqual(action(selected, [], nil, false), .install)
    XCTAssertEqual(action(selected, [stale], selected.id, false), .update)
    XCTAssertEqual(action(selected, [current], "other", false), .use)
    XCTAssertEqual(action(selected, [current], selected.id, false), .proceed)
    XCTAssertNil(action(nil, [], nil, false), "Nothing to do before a model is chosen")
    XCTAssertEqual(action(nil, [], nil, true), .proceed, "Skipping local models continues")
    // Continue is offered exactly when `canContinue` allows moving on.
    for selection in [selected, nil] as [LocalModelAssessment?] {
      for installed in [[], [current], [stale]] {
        for activeID in [nil, selected.id, "other"] {
          for skip in [false, true] {
            XCTAssertEqual(action(selection, installed, activeID, skip) == .proceed,
                           WelcomeSetup.canContinue(selected: selection, installed: installed, activeID: activeID,
                                                    skipLocal: skip, busy: false))
          }
        }
      }
    }
  }

  @MainActor
  func testReturnPressesTheModelButtonOnlyWhenNothingDownloads() {
    XCTAssertFalse(WelcomeSetup.returnPressesModelAction(.install))
    XCTAssertFalse(WelcomeSetup.returnPressesModelAction(.update))
    XCTAssertTrue(WelcomeSetup.returnPressesModelAction(.use))
    XCTAssertTrue(WelcomeSetup.returnPressesModelAction(.proceed))
  }

  @MainActor
  func testWelcomeRendersEveryStepAtMinimumAndDefaultPanelSizes() async throws {
    let fixture = try await Fixture(test: self)
    fixture.setup.replay()
    for step in WelcomeSetup.Step.allCases {
      fixture.setup.step = step
      for size in [CGSize(width: 640, height: 420), CGSize(width: 1200, height: 780)] {
        for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
          let character = EnigmaCharacterController(seed: 3)
          let image = try EnigmaSnapshot.render(
            fixture.welcome(character: character).enigmaCharacterStage(character).enigmaTheme(appearance),
            size: size)
          let label = "\(step) at \(Int(size.width))×\(Int(size.height)) in \(appearance)"
          for corner in [CGPoint(x: 0, y: 0), CGPoint(x: size.width - 0.5, y: 0), CGPoint(x: 0, y: size.height - 0.5),
                         CGPoint(x: size.width - 0.5, y: size.height - 0.5)] {
            XCTAssertLessThan(try alpha(image, at: corner), 0.05, "Corners stay transparent: \(label)")
          }
          // The margin beside the content column is the opaque canvas.
          try assertPixel(image, at: CGPoint(x: 14, y: size.height / 2), is: palette.background, label)
          XCTAssertEqual(character.activeSlot, WelcomeSetup.characterSlot(for: step).id, label)
        }
      }
    }
  }

  @MainActor
  func testOnboardingSheetRendersWithRealChoices() async throws {
    let fixture = try await Fixture(test: self)
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      let image = try EnigmaSnapshot.render(
        LocalModelOnboardingView(advisor: fixture.advisor, chat: fixture.chat, useThisMac: {}).enigmaTheme(appearance),
        size: CGSize(width: 560, height: 650))
      try assertPixel(image, at: CGPoint(x: 8, y: 325), is: palette.background, "\(appearance) sheet")
    }
  }

  // MARK: In the app

  @MainActor
  func testChatBecomesEditableImmediatelyAfterEveryWelcomeExit() async throws {
    let fixture = try await Fixture(test: self)
    let preferences = StartPreferences(defaults: fixture.defaults)
    preferences.mode = .cloud
    let view = NSHostingView(rootView: fixture.shell(preferences: preferences)
      .transaction { $0.disablesAnimations = true })
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults),
      contentView: view, welcomeSetup: fixture.setup)
    controller.show()
    defer { controller.hide(); view.window?.contentView = nil }
    try await waitForUI("new welcome host to install the composer", in: view) { composerEditor(in: view) != nil }
    for exit in 0..<3 {
      fixture.setup.replay()
      try await waitForUI("new welcome replay to disable the composer", in: view) {
        composerEditor(in: view)?.isEditable == false
      }
      fixture.setup.finish(takeTour: exit != 0)
      if exit != 0 { GuidedTour.shared.end() }
      try await waitForUI("new welcome exit \(exit) to enable, focus, and uncover the composer", in: view) {
        guard let composer = composerEditor(in: view) else { return false }
        return composer.isEditable && composer.window?.firstResponder === composer && composerAcceptsClicks(in: view)
      }
      let composer = try XCTUnwrap(composerEditor(in: view))
      XCTAssertTrue(composer.isEditable, "New welcome exit \(exit) must enable the composer")
      XCTAssertEqual(preferences.mode, .auto)
      let point = composer.convert(NSPoint(x: composer.bounds.midX, y: composer.bounds.midY), to: view.superview)
      let hit = try XCTUnwrap(view.hitTest(point))
      XCTAssertTrue(hit === composer || hit.isDescendant(of: composer),
                    "New welcome exit \(exit) must allow clicks through to chat; hit \(hit)")
      let draft = "Ready after new exit \(exit)"
      composer.insertText(draft, replacementRange: NSRange(location: 0, length: composer.string.utf16.count))
      XCTAssertEqual(fixture.screen.draft, draft, "Typing must reach the composer binding after every exit")
    }
  }

  @MainActor
  func testReturnPressesTheStepsPrimaryButton() async throws {
    let fixture = try await Fixture(test: self)
    fixture.setup.replay()
    let character = EnigmaCharacterController(seed: 2)
    let view = NSHostingView(rootView: fixture.welcome(character: character).enigmaCharacterStage(character)
      .enigmaTheme(.paper).transaction { $0.disablesAnimations = true })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.contentView = view
    defer { window.contentView = nil }
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    func pressReturn() throws {
      let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
      _ = window.performKeyEquivalent(with: event)
    }
    try pressReturn()
    try await waitForUI("Return to start setup", in: view) { fixture.setup.step == .models }
    try await waitForUI("the character to glide to the header", in: view) {
      character.activeSlot == WelcomeSetup.CharacterSlot.header.id
    }
    fixture.setup.step = .walkthrough
    try await waitForUI("the walkthrough", in: view) { true }
    try pressReturn()
    // Return starts the hands-on tour in the main window.
    try await waitForUI("Return to take the tour", in: view) { GuidedTour.shared.isActive }
    GuidedTour.shared.end()
    XCTAssertFalse(fixture.setup.isPresented)
  }

  // MARK: Screenshots

  /// The card stays in its rail, level with what it points at,
  /// with room above it for the character.
  func testGuidedTourCardStaysInItsRail() {
    let window = CGSize(width: 1632, height: 860)
    let railStart = window.width - GuidedTourPlacement.railWidth
    let composer = CGRect(x: 420, y: 760, width: 680, height: 72)
    let low = GuidedTourPlacement(target: composer, container: window, cardHeight: 240)
    XCTAssertGreaterThan(low.cardOrigin.x, railStart)
    XCTAssertLessThanOrEqual(low.cardOrigin.x + low.cardWidth, window.width - GuidedTourPlacement.margin)
    XCTAssertEqual(low.cardOrigin.y + 240, window.height - GuidedTourPlacement.margin)
    let high = GuidedTourPlacement(target: CGRect(x: 420, y: 10, width: 40, height: 20), container: window, cardHeight: 240)
    XCTAssertEqual(high.cardOrigin.y, GuidedTourPlacement.perchRoom)
    let middle = GuidedTourPlacement(target: CGRect(x: 420, y: 400, width: 680, height: 60), container: window, cardHeight: 200)
    XCTAssertEqual(middle.cardOrigin.y + 100, 430)
    XCTAssertNil(GuidedTourPlacement(target: nil, container: window, cardHeight: 200).highlight)
  }

  @MainActor
  func testSaveWelcomeScreenshots() async throws {
    _ = try EnigmaSnapshot.directory()
    let fixture = try await Fixture(test: self)
    fixture.setup.replay()
    let defaultSize = CGSize(width: 1200, height: 780)
    for step in WelcomeSetup.Step.allCases {
      fixture.setup.step = step
      try await saveWelcome("welcome-\(step.rawValue + 1)-\(step)", fixture: fixture, step: step, size: defaultSize)
    }
    try await saveWelcome("welcome-1-welcome-minimum", fixture: fixture, step: .welcome, size: CGSize(width: 640, height: 420))
    for stop in [GuidedTour.Stop.ask, .code, .keys, .selection, .messages, .modes, .permissions, .done] {
      try EnigmaSnapshot.save("guided-\(stop)", size: CGSize(width: 360, height: 620)) {
        GuidedTourCard(tour: GuidedTour(), stop: stop, onAdvance: {}, onFinish: {})
          .frame(width: GuidedTourPlacement.railWidth - 2 * GuidedTourPlacement.margin)
      }
    }
    // The selection stop's pretend document, beat by beat.
    let sceneTour = GuidedTour(defaults: UserDefaults(suiteName: "GuidedTourScene-\(UUID())")!)
    let beats: [(String, TourScene)] = [
      ("document", TourScene()),
      ("selected", TourScene(phase: .selected)),
      ("keys", TourScene(phase: .selected, keys: 2)),
      ("replaced", TourScene(phase: .replaced)),
    ]
    for (name, scene) in beats {
      sceneTour.scene = scene
      try EnigmaSnapshot.save("guided-document-\(name)", size: TourDocumentWindow.contentSize) {
        TourDocumentView(tour: sceneTour, measures: false)
      }
    }
  }

  @MainActor
  private func saveWelcome(_ name: String, fixture: Fixture, step: WelcomeSetup.Step, size: CGSize) async throws {
    fixture.setup.step = step
    let character = EnigmaCharacterController(seed: 5)
    // Already in place, so the screenshot shows it rather than its grow-in.
    character.move(to: WelcomeSetup.characterSlot(for: step).id, .instant)
    // The welcome checks the Mac again when it appears, as setup always has.
    try await EnigmaSnapshot.save(name, size: size, until: { !fixture.advisor.isDetecting }) {
      fixture.welcome(character: character).enigmaCharacterStage(character)
    }
  }

  @MainActor
  func testTheModelStepChecksThisMacOncePerSetupBeforeRecommending() async throws {
    let probes = ProbeCounter()
    let fixture = try await Fixture(test: self, measureBandwidth: { probes.count += 1; return 400 })
    XCTAssertEqual(probes.count, 1, "Launch measures once and saves it")
    fixture.setup.replay()
    XCTAssertFalse(fixture.setup.hasCheckedMac)
    await fixture.setup.checkMac(with: fixture.advisor)
    XCTAssertEqual(probes.count, 2, "Setup measures again, not the saved result")
    XCTAssertTrue(fixture.setup.hasCheckedMac)
    await fixture.setup.checkMac(with: fixture.advisor)
    XCTAssertEqual(probes.count, 2, "Once per setup")
    fixture.setup.replay()
    XCTAssertFalse(fixture.setup.hasCheckedMac, "Replaying setup checks again")
  }

  /// Closing setup during launch's own check used to spin until that check ended.
  @MainActor
  func testCancellingTheMacCheckStopsWaitingForLaunchsCheck() async throws {
    let fixture = try await Fixture(test: self)
    let release = DispatchSemaphore(value: 0)
    let profile = hardware(memory: 32)
    let root = FileManager.default.temporaryDirectory.appending(path: "EnigmaWelcomeTests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let slow = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: fixture.defaults, trust: nil,
                                 detect: { _ in release.wait(); return profile })
    let launch = Task { await slow.detectHardware() }
    try await waitForUI("launch's check") { slow.isDetecting }
    let check = Task { await fixture.setup.checkMac(with: slow) }
    check.cancel()
    await check.value
    XCTAssertTrue(slow.isDetecting, "It returned without waiting")
    XCTAssertFalse(fixture.setup.hasCheckedMac)
    release.signal()
    await launch.value
  }

  /// The tour can start while setup's model is still installing.
  @MainActor
  func testATourExamplePlaysWhileAModelInstalls() async throws {
    let fixture = try await Fixture(test: self)
    fixture.chat.installModel(from: FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID()).gguf"))
    XCTAssertEqual(fixture.chat.modelOperation?.blocksChat, true)
    var finished = false
    fixture.chat.playTourExchange(TourDemo(prompt: "cafes near me", script: TourScript(reply: "Here are three.", phases: [])),
                                  onFinish: { finished = true })
    XCTAssertEqual(fixture.chat.messages.first?.content, "cafes near me")
    XCTAssertFalse(finished, "It plays rather than being skipped")
    try await waitForUI("the example's end") { finished }
    XCTAssertEqual(fixture.chat.messages.last?.content, "Here are three.")
  }

  @MainActor
  func testASecondPressWithinTheDebounceIsIgnoredAndOneAfterItAdvances() throws {
    let tour = GuidedTour()
    var time = Date(timeIntervalSince1970: 1_000)
    tour.now = { time }
    defer { tour.end() }
    tour.go(.newChat)
    guard case .newChat? = tour.advance() else { return XCTFail("The first press takes the step") }
    XCTAssertEqual(tour.beat, .finished)
    time += 0.2
    _ = tour.advance()
    XCTAssertEqual(tour.stop, .newChat, "The composer and the card's button can both see one Return")
    time += 0.1
    _ = tour.advance()
    XCTAssertNotEqual(tour.stop, .newChat)
  }

  @MainActor
  func testEndingTheTourMidSummonOpensNothing() async throws {
    let tour = GuidedTour()
    let summon = expectation(forNotification: .guidedTourSummon, object: nil)
    summon.isInverted = true
    tour.go(.selection)
    defer { tour.end() }
    tour.press()
    try await waitForUI("the summon step") { tour.currentStep?.kind == .summon && tour.beat == .ready }
    tour.letTheNextPressCount()
    tour.press()
    XCTAssertEqual(tour.beat, .playing)
    // Between the two taps. A polling wait could miss it: Reduce Motion has no pauses.
    while tour.scene.keys == 0 { await Task.yield() }
    tour.end()
    await fulfillment(of: [summon], timeout: 1)
    XCTAssertEqual(tour.scene, TourScene())
  }

  @MainActor
  func testTheModelStepShowsItsChoicesOnlyOnceTheMacIsChecked() async throws {
    let fixture = try await Fixture(test: self)
    fixture.setup.replay()
    fixture.setup.step = .models
    let host = Host(fixture, test: self)
    try await waitForUI("the choices after the check", in: host.view) {
      fixture.setup.hasCheckedMac && host.shows("Install model")
    }
  }

  /// F27 (was F6): the smallest Mac's model can act too, so setup doesn't send it to the cloud.
  @MainActor
  func testTheModelStepPointsNoMacAtTheCloud() async throws {
    let small = try await Fixture(test: self, memory: 8)
    small.setup.replay()
    small.setup.step = .models
    let host = Host(small, test: self)
    try await waitForUI("the 8 GB choices", in: host.view) { small.setup.hasCheckedMac && host.shows("Install model") }
    XCTAssertFalse(host.shows("Small model cloud note"))
    let large = try await Fixture(test: self)
    large.setup.replay()
    large.setup.step = .models
    let largeHost = Host(large, test: self)
    try await waitForUI("the choices", in: largeHost.view) { large.setup.hasCheckedMac && largeHost.shows("Install model") }
    XCTAssertFalse(largeHost.shows("Small model cloud note"))
  }

  // MARK: Helpers

  @MainActor
  private func defaults() throws -> UserDefaults {
    let name = "EnigmaWelcomeTests-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
    return defaults
  }

  private func hardware(memory: Int) -> LocalHardwareProfile {
    LocalHardwareProfile(physicalMemory: Int64(memory) * gib, isAppleSilicon: true, hasMetal: true,
      hasUnifiedMemory: true, chip: "Apple M3 Pro", device: "MacBook Pro", cpuCount: 12, performanceCPUCount: 6,
      availableDiskBytes: 212 * gib, metalRecommendedWorkingSet: nil, metalMaximumBufferLength: 8 * gib,
      lowPowerMode: false)
  }

  private func installedModel(for assessment: LocalModelAssessment) -> LocalModel {
    let descriptor = assessment.model
    let file = URL(fileURLWithPath: "/tmp/enigma-welcome-fixture.gguf")
    return LocalModel(id: assessment.id, displayName: descriptor.displayName, fileURL: file,
      catalogDescriptor: descriptor, visionConfiguration: LocalVisionConfiguration(projectorURL: file,
        serverExecutableURL: URL(fileURLWithPath: "/bin/echo"), contextWindow: descriptor.recommendedContextSize,
        packageRevision: descriptor.packageRevision))
  }

  private func alpha(_ image: NSBitmapImageRep, at point: CGPoint) throws -> Double {
    try EnigmaSnapshot.pixel(image, at: point).opacity
  }

  private func assertPixel(_ image: NSBitmapImageRep, at point: CGPoint, is expected: EnigmaColor, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) throws {
    let color = try EnigmaSnapshot.pixel(image, at: point)
    XCTAssertTrue(EnigmaSnapshot.matches(color, expected), "\(message): \(color) at \(point)", file: file, line: line)
  }

  /// Real setup models with offline fixtures: a 32 GB Mac, no models, no
  /// Codex or Claude Code on the machine, and no Brave key.
  @MainActor
  private final class Fixture {
    let defaults: UserDefaults
    let setup: WelcomeSetup
    let advisor: LocalModelAdvisor
    let chat: LocalChatViewModel
    let cloud: CloudSettingsModel
    let search: WebSearchSettings
    let screen = ScreenComposerCoordinator()

    init(test: EnigmaWelcomeTests, engine: any LocalModelEngine = WelcomeTestEngine(),
         searchCredentials: any WebSearchCredentialStore = WelcomeTestSearchCredentials(),
         measureBandwidth: (@Sendable () -> Double?)? = nil, memory: Int = 32) async throws {
      let root = FileManager.default.temporaryDirectory.appending(path: "EnigmaWelcomeTests-\(UUID())")
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defaults = try test.defaults()
      let profile = test.hardware(memory: memory)
      advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: defaults, trust: nil,
                                  detect: { _ in profile }, measureBandwidth: measureBandwidth)
      await advisor.detectHardware()
      let chat = LocalChatViewModel(engine: engine, sessionStore: ChatSessionStore(applicationSupportDirectory: root))
      self.chat = chat
      let credentials = ScreenTestCredentialStore()
      cloud = CloudSettingsModel(credentialStore: credentials,
        catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: root),
        preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
        claudeCode: ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: { nil })))
      search = WebSearchSettings(credentials: searchCredentials, defaults: defaults)
      setup = WelcomeSetup(defaults: defaults)
      test.addTeardownBlock { @MainActor in
        await chat.stopStreaming()?.value
        await chat.sessionWriter.waitForPendingWrites()
        try? FileManager.default.removeItem(at: root)
      }
    }

    func welcome(character: EnigmaCharacterController) -> WelcomeSetupView {
      WelcomeSetupView(setup: setup, character: character, advisor: advisor, chat: chat, cloud: cloud, search: search)
    }

    func shell(preferences: StartPreferences? = nil) -> AppShellView {
      AppShellView(cloudSettings: cloud,
        localChat: chat, screen: screen, modelAdvisor: advisor, searchSettings: search,
        startPreferences: preferences ?? StartPreferences(defaults: defaults), welcomeSetup: setup,
        appearance: EnigmaAppearancePreference(defaults: defaults))
    }
  }
}

private actor WelcomeTestEngine: ScriptedLocalEngine {
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { nil }
  func installedModels() async -> [LocalModel] { [] }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.invalidModelFile
  }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

private struct WelcomeTestSearchCredentials: WebSearchCredentialStore {
  func apiKey() throws -> String? { nil }
  func setAPIKey(_ value: String) throws {}
  func removeAPIKey() throws {}
}

// MARK: Hosted interactions

extension EnigmaWelcomeTests {
  /// The welcome in a window, with its own character, as `AppShellView` shows it.
  @MainActor
  private final class Host {
    let view: NSView
    let window: NSWindow
    let character = EnigmaCharacterController(seed: 4)

    init(_ fixture: Fixture, test: XCTestCase) {
      let root = fixture.welcome(character: character).enigmaCharacterStage(character).enigmaTheme(.paper)
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
        .transaction { $0.disablesAnimations = true }
      view = NSHostingView(rootView: root)
      window = KeyableTestWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = view
      // Clicks reach SwiftUI controls only in a window that can take them.
      window.orderFrontRegardless()
      window.makeKey()
      view.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      test.addTeardownBlock { @MainActor [window] in
        window.orderOut(nil)
        window.contentView = nil
      }
    }

    func returnKey() throws -> NSEvent {
      try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    }

    /// Return through the window's key-equivalent path, where default buttons answer.
    func pressReturnAsShortcut() throws { _ = window.performKeyEquivalent(with: try returnKey()) }

    /// Return as AppKit delivers it: key equivalents first, then the first responder.
    func typeReturn() throws { window.sendEvent(try returnKey()) }

    /// The visible marker named `name`, from `.enigmaTestMarker`.
    func marker(_ name: String) -> NSView? {
      func search(_ node: NSView) -> NSView? {
        if node is TestControlMarker.Marker, node.identifier?.rawValue == name, !node.isHiddenOrHasHiddenAncestor,
           node.visibleRect.width > 1, node.visibleRect.height > 1 { return node }
        return node.subviews.lazy.compactMap(search).first
      }
      return search(view)
    }

    func shows(_ name: String) -> Bool { marker(name) != nil }

    /// Clicks the real control behind a marker with a mouse down and up.
    func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
      let target = try XCTUnwrap(marker(name), "No control \(name)", file: file, line: line)
      let location = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
      for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
          eventNumber: 0, clickCount: 1, pressure: 1), file: file, line: line)
        window.sendEvent(event)
      }
    }

    var keyField: NSSecureTextField? {
      func search(_ view: NSView) -> NSSecureTextField? {
        if let field = view as? NSSecureTextField { return field }
        return view.subviews.lazy.compactMap(search).first
      }
      return search(view)
    }
  }

  @MainActor
  func testConnectionsStepLeavesOutTheAPIKeyNoteForRoom() async throws {
    let fixture = try await Fixture(test: self)
    fixture.setup.replay()
    fixture.setup.step = .connections
    let host = Host(fixture, test: self)
    try await waitForUI("the Terminal steps disclosure", in: host.view) { host.shows("Terminal steps") }
    XCTAssertFalse(host.shows("Anthropic API key note"))
  }

  @MainActor
  func testSkippingLocalModelsTurnsThePrimaryButtonIntoContinue() async throws {
    let engine = RecordingModelEngine()
    let fixture = try await Fixture(test: self, engine: engine)
    fixture.setup.replay()
    fixture.setup.step = .models
    let host = Host(fixture, test: self)
    try await waitForUI("the install button", in: host.view) { fixture.setup.hasCheckedMac && host.shows("Install model") }
    try host.press("Skip local models")
    try await waitForUI("Continue after skipping", in: host.view) { host.shows("Continue") }
    XCTAssertFalse(host.shows("Install model"))
    try host.press("Continue")
    try await waitForUI("the connections step", in: host.view) { fixture.setup.step == .connections }
    let downloads = await engine.downloads
    XCTAssertTrue(downloads.isEmpty)
  }

  @MainActor
  func testReturnNeverStartsADownloadButInstallDoes() async throws {
    let engine = RecordingModelEngine()
    let fixture = try await Fixture(test: self, engine: engine)
    fixture.setup.replay()
    fixture.setup.step = .models
    let host = Host(fixture, test: self)
    let recommended = try XCTUnwrap(WelcomeSetup.choices(
      fixture.advisor.recommendations(installedModels: [])).first)
    try await waitForUI("the install button", in: host.view) { fixture.setup.hasCheckedMac && host.shows("Install model") }
    try host.pressReturnAsShortcut()
    try host.typeReturn()
    try await Task.sleep(for: .milliseconds(300))
    var downloads = await engine.downloads
    XCTAssertTrue(downloads.isEmpty, "Return must never start a download")
    XCTAssertEqual(fixture.setup.step, .models)
    try host.press("Install model")
    try await waitForUI("Install to reach the engine", in: host.view) {
      fixture.chat.modelOperation != nil
    }
    for _ in 0..<100 where downloads.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
      downloads = await engine.downloads
    }
    XCTAssertEqual(downloads, [recommended.id])
  }

  @MainActor
  func testUseReachesSelectModelAndReturnPressesIt() async throws {
    let recommendations = LocalModelSelector.select(manifest: .bundled, hardware: hardware(memory: 32))
    let recommended = try XCTUnwrap(WelcomeSetup.choices(recommendations).first)
    let engine = RecordingModelEngine(installed: [installedModel(for: recommended)])
    let fixture = try await Fixture(test: self, engine: engine)
    await fixture.chat.refreshInstalledModel()
    fixture.setup.replay()
    fixture.setup.step = .models
    let host = Host(fixture, test: self)
    try await waitForUI("the Use button", in: host.view) { fixture.setup.hasCheckedMac && host.shows("Use this model") }
    // Use keeps Return, since it downloads nothing.
    try host.pressReturnAsShortcut()
    var selections: [String] = []
    for _ in 0..<100 where selections.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
      selections = await engine.selections
    }
    XCTAssertEqual(selections, [recommended.id])
    let downloads = await engine.downloads
    XCTAssertTrue(downloads.isEmpty, "Using a downloaded model downloads nothing")
  }
}

extension EnigmaWelcomeTests {
  @MainActor
  func testReturnInTheModelSheetNeverStartsADownload() async throws {
    let engine = RecordingModelEngine()
    let fixture = try await Fixture(test: self, engine: engine)
    let view = NSHostingView(rootView: LocalModelOnboardingView(advisor: fixture.advisor, chat: fixture.chat, useThisMac: {})
      .enigmaTheme(.paper))
    let window = KeyableTestWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 650), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    window.makeKey()
    defer {
      window.orderOut(nil)
      window.contentView = nil
    }
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    _ = window.performKeyEquivalent(with: event)
    window.sendEvent(event)
    try await Task.sleep(for: .milliseconds(300))
    let downloads = await engine.downloads
    XCTAssertTrue(downloads.isEmpty, "Return in the model sheet must not download")
    XCTAssertEqual(fixture.chat.state, .idle)
  }
}

/// Counts bandwidth probes, which run off the main actor.
private final class ProbeCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0
  var count: Int {
    get { lock.withLock { value } }
    set { lock.withLock { value = newValue } }
  }
}

/// Records downloads and selections. Downloads then fail, so nothing installs.
private actor RecordingModelEngine: ScriptedLocalEngine {
  private(set) var downloads: [String] = []
  private(set) var selections: [String] = []
  private let installed: [LocalModel]

  init(installed: [LocalModel] = []) { self.installed = installed }
  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { nil }
  func installedModels() async -> [LocalModel] { installed }
  func selectModel(id: String) async throws { selections.append(id) }
  func download(_ model: LocalModelDescriptor, progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    downloads.append(model.id)
    throw LocalInferenceError.invalidModelFile
  }
  nonisolated func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
  func unload() async {}
}

private final class RecordingSearchCredentials: WebSearchCredentialStore, @unchecked Sendable {
  private(set) var saved: [String] = []
  func apiKey() throws -> String? { saved.last }
  func setAPIKey(_ value: String) throws { saved.append(value) }
  func removeAPIKey() throws { saved.removeAll() }
}

/// A borderless window that can become key, as the panel can.
private final class KeyableTestWindow: NSWindow {
  override var canBecomeKey: Bool { true }
}
