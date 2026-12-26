import AppKit
import Combine
import SwiftUI

@MainActor
final class WelcomeSetup: ObservableObject {
  static let shared = WelcomeSetup()
  static let completedKey = "welcomeSetup.completed.v1"
  static let progressKey = "welcomeSetup.step.v1"
  enum Step: Int, CaseIterable { case welcome, models, connections, walkthrough }
  @Published private(set) var isPresented = false
  @Published var step: Step = .welcome {
    didSet { if isPresented { defaults.set(step.rawValue, forKey: Self.progressKey) } }
  }
  private let defaults: UserDefaults
  private var started = false
  /// Setup was already done, or skipped for an existing user, when this launch started it.
  @Published private(set) var wasCompletedBeforeLaunch = false
  /// The model step checks this Mac once per setup run, before it recommends.
  @Published private(set) var hasCheckedMac = false

  init(defaults: UserDefaults = EnigmaStorage.defaults) {
    self.defaults = defaults
    // A tour another test started doesn't carry into this one.
    if TestHost.isActive { GuidedTour.shared.end() }
  }

  func start(hasInstalledModels: Bool) {
    guard !started else { return }
    started = true
    wasCompletedBeforeLaunch = defaults.bool(forKey: Self.completedKey)
    guard !wasCompletedBeforeLaunch else { return }
    // Existing users can opt in through Replay; interrupted new setup resumes.
    if defaults.object(forKey: Self.progressKey) == nil,
       hasInstalledModels || defaults.bool(forKey: LocalModelAdvisor.onboardingDismissedKey) {
      defaults.set(true, forKey: Self.completedKey)
      wasCompletedBeforeLaunch = true
      return
    }
    isPresented = true
    step = Step(rawValue: defaults.integer(forKey: Self.progressKey)) ?? .welcome
  }

  func replay() {
    hasCheckedMac = false
    isPresented = true
    step = .welcome
  }

  func finish(takeTour: Bool) {
    defaults.set(true, forKey: Self.completedKey)
    defaults.removeObject(forKey: Self.progressKey)
    defaults.set(true, forKey: LocalModelAdvisor.onboardingDismissedKey)
    // Someone who just finished setup has been offered the tour.
    defaults.set(true, forKey: GuidedTour.inviteKey)
    // The tour starts first, so the window goes straight from the welcome's size to the tour's.
    if takeTour { GuidedTour.shared.begin() }
    isPresented = false
  }

  /// Measures this Mac again, rather than reusing a saved result, so the
  /// recommendations come from a check made before anything installs.
  func checkMac(with advisor: LocalModelAdvisor) async {
    guard !hasCheckedMac else { return }
    // A detection already running (launch's) would make this one return at once.
    while advisor.isDetecting {
      do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
    }
    await advisor.detectHardware(remeasureBandwidth: true)
    hasCheckedMac = true
  }

  static func choices(_ recommendations: LocalModelRecommendations, preserving selectedID: String? = nil) -> [LocalModelAssessment] {
    var choices = recommendations.roles.map(\.assessment)
    // A benchmark can reorder recommendations; do not require a second download.
    if let selectedID, !choices.contains(where: { $0.id == selectedID }),
       let chosen = recommendations.assessments.first(where: { $0.id == selectedID && $0.fit.canRun }) {
      if choices.count == 3 { choices.removeLast() }
      choices.append(chosen)
    }
    return choices
  }
}

// MARK: Flow for the welcome

extension WelcomeSetup {
  /// The step counter, like `2/4`.
  static func counter(for step: Step) -> String { "\(step.rawValue + 1)/\(Step.allCases.count)" }

  func goBack() { step = Step(rawValue: step.rawValue - 1) ?? .welcome }

  func advance() { step = Step(rawValue: step.rawValue + 1) ?? .walkthrough }

  /// Where the character sits: large on the welcome, small in each later step's header.
  enum CharacterSlot: Equatable {
    case hero, header

    var id: EnigmaCharacterSlotID { self == .hero ? "welcome.hero" : "welcome.header" }
    var size: CGFloat { self == .hero ? 170 : 44 }
  }

  static func characterSlot(for step: Step) -> CharacterSlot { step == .welcome ? .hero : .header }

  /// What the character reacts to during setup.
  struct Activity: Equatable {
    var isDetectingHardware = false
    var isInstalling = false
    var installFailed = false
    var connectionFailed = false
  }

  /// It thinks while the Mac is checked or a model downloads and verifies, shows
  /// the error state when an install or connection fails. The welcome has no key
  /// field to listen to since search needs no setup (F29 CP8).
  static func characterState(for step: Step, _ activity: Activity) -> EnigmaCharacterState {
    switch step {
    case .welcome, .walkthrough:
      return .idle
    case .models:
      if activity.installFailed { return .error }
      return activity.isDetectingHardware || activity.isInstalling ? .thinking : .idle
    case .connections:
      if activity.connectionFailed { return .error }
      return .idle
    }
  }

  /// Downloading, verifying, installing, and the first performance check.
  static func isInstalling(_ operation: ChatViewModel.ModelOperation?) -> Bool {
    switch operation {
    case .downloading, .waitingToInstall, .installing, .benchmarking: true
    case .deleting, nil: false
    }
  }

  /// A download runs beside chat, so the welcome moves on without waiting
  /// for it: the tour plays while the model arrives.
  static func continuesDuringDownload(_ operation: ChatViewModel.ModelOperation?) -> Bool {
    switch operation {
    case .downloading, .waitingToInstall: true
    case .installing, .deleting, .benchmarking, nil: false
    }
  }

  /// Back works during a download too, like Continue.
  static func canGoBack(_ operation: ChatViewModel.ModelOperation?, canChangeModels: Bool) -> Bool {
    canChangeModels || continuesDuringDownload(operation)
  }

  /// Why the tour doesn't start: it plays in a temporary chat of its own, and would take the open one with it.
  static let temporaryChatNote = "A temporary chat is open, and the tour would replace it. Skip the tour, then replay setup once you’re done with that chat."

  /// The last page's line when there's nothing to chat with yet.
  static func modelLine(hasModel: Bool, operation: ChatViewModel.ModelOperation?) -> (text: String, isBusy: Bool)? {
    if hasModel { return nil }
    return isInstalling(operation)
      ? ("Your model is still downloading. You can chat as soon as it's ready.", true)
      : ("No model is ready yet. Connect Cloud or install a model in Settings before sending your first message.", false)
  }

  /// What the models step's one primary button does.
  enum ModelAction: Equatable {
    case install, update, use, proceed
  }

  /// Nil when nothing can be done yet, like before a model is chosen. `proceed`
  /// when local models are skipped, or the chosen one is installed, up to date and in use.
  static func modelAction(selected: LocalModelAssessment?, installed: [LocalModel], activeID: String?,
                          skipLocal: Bool) -> ModelAction? {
    if skipLocal { return .proceed }
    guard let selected, selected.fit.canRun else { return nil }
    guard let model = installed.first(where: { $0.id == selected.id }) else { return .install }
    if selected.model.requiresUpdate(model) { return .update }
    return activeID == selected.id ? .proceed : .use
  }

  /// Whether Return presses the models step's button. Never for a download:
  /// installing or updating takes a click or Space.
  static func returnPressesModelAction(_ action: ModelAction?) -> Bool {
    action != .install && action != .update
  }
}

extension Notification.Name {
  static let welcomeSetupRequested = Notification.Name("welcomeSetupRequested")
}
