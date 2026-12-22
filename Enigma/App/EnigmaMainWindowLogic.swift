import CoreGraphics
import Foundation
import SwiftUI

// Logic the main window's views would otherwise hide inline: the greeting,
// the route status line and indicator, the character's state, the mode and
// model menu, the slash command examples, and how the main page fits a small
// window. Each is a plain value, so it can be tested without building a view.

// MARK: Greeting

enum MainPageGreeting {
  /// A short greeting for the hour, from 0 to 23, as in the mockup.
  static func text(hour: Int) -> String {
    let time = hour < 12 ? "Morning." : hour < 18 ? "Afternoon." : "Evening."
    return time + " What are we poking at?"
  }

  static func text(at date: Date, calendar: Calendar = .current) -> String {
    text(hour: calendar.component(.hour, from: date))
  }
}

// MARK: Route status

/// What the window says about the selected route when there is something to say: a short monospace
/// line, and an action when something is missing. A route that is ready, or running a request, has
/// none: the composer's ● or ○ says where a message goes, and the reply's own line how it's going.
struct ChatRouteStatus: Equatable {
  enum Kind: Equatable {
    /// A model is being downloaded, installed, checked or deleted.
    case modelWork
    /// Something needed is missing, like a model or a sign-in.
    case missing
    /// The route can't run as chosen: a limit, not a failure.
    case limit
    /// A model couldn't be loaded. A failed request has its own card.
    case problem
  }

  enum Action: Equatable {
    /// Open the model sheet, which recommends and downloads one.
    case chooseModel
    /// Settings → Cloud.
    case openSettings
    /// Settings → Cloud with Advanced open, where the model is chosen.
    case openModelSettings
  }

  let kind: Kind
  let text: String
  var action: Action?
  /// Whether the text explains why something didn't or can't run, so it's shown in full.
  var isExplanation: Bool { kind == .problem || kind == .limit }
  var lineLimit: Int { isExplanation ? 6 : 2 }

  /// The route's state, from the chat, the cloud settings, and Auto's decision.
  struct Context: Equatable {
    var mode: ChatMode
    var state: LocalChatViewModel.State = .idle
    var modelOperation: LocalChatViewModel.ModelOperation?
    var modelFailure: String?
    var hasActiveRequest = false
    /// What `/compact` is doing: it has no reply whose own line could say so.
    var compacting: String?
    var localModelName: String?
    var cloudProvider: CloudProviderID = .chatGPT
    var hasCloudAccess = false
    var isCloudConfigured = false
    var cloudCompatibility: CloudModelCompatibility = .unselected
    var autoDecision: AutoRouter.Decision?
    /// Auto has a configured cloud model to fall back on.
    var hasAutoCloud = false
    var autoMayUseFreeGemini = false
  }

  static func make(_ context: Context) -> ChatRouteStatus? {
    if let compacting = context.compacting { return ChatRouteStatus(kind: .modelWork, text: compacting) }
    if context.hasActiveRequest { return nil }
    return switch context.mode {
    case .local: local(context)
    case .cloud: cloud(context)
    case .auto: auto(context)
    }
  }

  private static func modelOperation(_ operation: LocalChatViewModel.ModelOperation) -> ChatRouteStatus {
    let text = switch operation {
    case .benchmarking: "Checking model performance…"
    case .installing: "Installing local model…"
    case .deleting: "Deleting local model…"
    case .downloading(let progress):
      progress.phase == .waitingForNetwork ? "Download waiting to try again…"
        : "Downloading \(Int((progress.fractionCompleted * 100).rounded()))%"
    case .waitingToInstall: "Installing after this reply…"
    }
    return ChatRouteStatus(kind: .modelWork, text: text)
  }

  private static func local(_ context: Context) -> ChatRouteStatus? {
    // A download shows its progress between replies; work that holds the chat
    // shows over an earlier reply's error.
    if let operation = context.modelOperation {
      switch context.state {
      case .idle, .failed: return modelOperation(operation)
      case .preparing, .refiningSearch, .searching, .streaming: break
      }
    }
    if let failure = context.modelFailure, context.state == .idle {
      return ChatRouteStatus(kind: .problem, text: failure, action: .chooseModel)
    }
    guard context.state == .idle, context.localModelName == nil else { return nil }
    return ChatRouteStatus(kind: .missing, text: "Choose a model to chat on this Mac.", action: .chooseModel)
  }

  private static func cloud(_ context: Context) -> ChatRouteStatus? {
    let provider = context.cloudProvider
    guard context.hasCloudAccess else {
      let text = switch provider {
      case .chatGPT: "Sign in with ChatGPT to use your Codex allowance."
      case .claudeCode: "Sign in to Claude Code to use your Claude plan."
      case .free: "Get a free Gemini key in Settings to use free models."
      default: "Add a \(provider.displayName) API key."
      }
      return ChatRouteStatus(kind: .missing, text: text, action: .openSettings)
    }
    guard context.isCloudConfigured else {
      return ChatRouteStatus(kind: .limit, text: context.cloudCompatibility.message, action: .openModelSettings)
    }
    if context.state == .idle, context.modelOperation?.blocksChat == true {
      return ChatRouteStatus(kind: .modelWork, text: "Finish the local model task before using Cloud mode.")
    }
    return nil
  }

  private static func auto(_ context: Context) -> ChatRouteStatus? {
    let hasRoute = context.localModelName != nil || context.hasAutoCloud
    var hasFailed = false
    if case .failed = context.state { hasFailed = true }
    if let operation = context.modelOperation, context.state == .idle || hasFailed { return modelOperation(operation) }
    if hasFailed { return nil }
    if let decision = context.autoDecision, decision.route != nil { return nil }
    if let limitation = context.autoDecision?.limitation {
      return ChatRouteStatus(kind: .limit, text: limitation.message, action: limitation == .noLocalModel ? .chooseModel : nil)
    }
    if hasRoute { return nil }
    // The model that was to be the first one didn't arrive.
    if let failure = context.modelFailure { return ChatRouteStatus(kind: .problem, text: failure, action: .chooseModel) }
    // A provider is connected, but Auto can't use it as it is.
    if context.hasCloudAccess {
      if context.cloudProvider == .free, !context.autoMayUseFreeGemini {
        return ChatRouteStatus(kind: .limit, text: "Auto uses free Gemini models only if you allow it. You can also switch to Cloud.",
                               action: .openSettings)
      }
      if !context.isCloudConfigured {
        return ChatRouteStatus(kind: .limit, text: context.cloudCompatibility.message, action: .openModelSettings)
      }
    }
    return ChatRouteStatus(kind: .missing, text: "Choose a local model or connect Cloud to use Auto.", action: .chooseModel)
  }

  var lineStatus: EnigmaStatusLine.Status {
    switch kind {
    case .modelWork: .busy
    case .missing: .off
    case .limit: .attention
    case .problem: .problem
    }
  }

  var actionTitle: String? {
    switch action {
    case .chooseModel: "Choose a model…"
    case .openSettings, .openModelSettings: "Open Settings"
    case nil: nil
    }
  }
}

// MARK: Route indicator

/// The composer's `● local` or `○ cloud`: where the next request runs.
enum ComposerRouteIndicator: Equatable {
  case local
  case cloud

  init(_ mode: ChatMode) { self = mode == .cloud ? .cloud : .local }

  /// The running request's route wins. Auto shows its latest decision, then
  /// whichever route it can use. Nil when no route can run.
  static func make(mode: ChatMode, requestMode: ChatMode?, autoDecisionMode: ChatMode?,
                   hasLocalModel: Bool, hasAutoCloud: Bool) -> ComposerRouteIndicator? {
    if let requestMode { return requestMode == .cloud ? .cloud : .local }
    switch mode {
    case .local: return .local
    case .cloud: return .cloud
    case .auto:
      if let autoDecisionMode { return autoDecisionMode == .cloud ? .cloud : .local }
      if hasLocalModel { return .local }
      return hasAutoCloud ? .cloud : nil
    }
  }

  var glyph: String { self == .local ? "●" : "○" }
  var text: String { glyph + (self == .local ? " local" : " cloud") }
  func color(in palette: EnigmaPalette) -> EnigmaColor { self == .local ? palette.statusLocal : palette.statusCloud }
  var accessibilityLabel: String { self == .local ? "Runs on this Mac" : "Runs in the cloud" }

  /// The line under the docked composer. With no route to run, the general line.
  static func notice(for route: ComposerRouteIndicator?) -> String {
    route == .local ? "Local models make more mistakes, especially with tools. Check important info."
      : "AI can make mistakes. Check important info."
  }
}

// MARK: Character

/// What the window's character does outside the welcome.
enum MainWindowCharacter {
  /// The main page's 92 pt slot.
  static let mainSlot: EnigmaCharacterSlotID = "main.hero"
  static let mainSlotSize: CGFloat = 92
  /// The composer, which the character turns toward while someone types.
  static let composerTarget: EnigmaCharacterTargetID = "main.composer"
  /// The ledge of a card that asks.
  static let askSlot: EnigmaCharacterSlotID = "main.ask"
  /// The ledge of a failed request's card.
  static let failureSlot: EnigmaCharacterSlotID = "main.failure"

  struct Inputs: Equatable {
    /// A request is preparing or searching, or a capture, file pick, or model task is running.
    var isWorking = false
    var isStreaming = false
    /// The route can't run as chosen: something is missing or broken.
    var routeCanRun = true
    var hasProblem = false
    /// The composer has focus and holds a draft.
    var isTyping = false
    /// A card waits for the person's answer.
    var isAsking = false
  }

  /// It asks while a card waits, answers while a reply streams, thinks while work is underway, shows
  /// the error state when the route can't run, and listens while someone types.
  static func state(_ inputs: Inputs) -> EnigmaCharacterState {
    if inputs.isAsking { return .asking }
    if inputs.isStreaming { return .answering }
    if inputs.isWorking { return .thinking }
    if inputs.hasProblem || !inputs.routeCanRun { return .error }
    if inputs.isTyping { return .listening }
    return .idle
  }
}

// MARK: Mode and model menu

/// What the composer's mode and model picker lists, which `⌘K` also opens: the three modes, every
/// model the person could use whatever the mode, and where to manage them. Picking a model also picks
/// its mode and provider.
struct ModeAndModelMenu {
  struct LocalChoice: Equatable {
    let id: String
    let name: String
    let supportsVision: Bool
  }

  struct CloudChoice: Equatable {
    let id: String
    let name: String
    let supportsVision: Bool
    /// A free model out of usage until then (F34).
    var outUntil: Date? = nil
    var isUnverified = false

    /// Only what's news about it.
    var detail: String? {
      if let outUntil { return "out until \(outUntil.formatted(date: .omitted, time: .shortened))" }
      return isUnverified ? "typed by hand · unverified" : supportsVision ? nil : "text only"
    }
  }

  /// One connected provider and its models.
  struct Cloud: Equatable {
    let provider: CloudProviderID
    var models: [CloudChoice]
  }

  struct Actions {
    var chooseMode: (ChatMode) -> Void
    var selectLocalModel: (String) -> Void
    var selectCloudModel: (CloudProviderID, String) -> Void
    var findModel: () -> Void
    var openSettings: () -> Void
  }

  /// Every connected provider's models. The chosen one gets a row even when its ID was typed and isn't listed.
  @MainActor
  static func clouds(in settings: CloudSettingsModel, now: Date = Date()) -> [Cloud] {
    let id = settings.preferredModelID
    return settings.pickerModels.map { provider, models in
      var choices = models.map {
        CloudChoice(id: $0.id, name: $0.displayName, supportsVision: $0.supportsVision,
                    outUntil: $0.provider == .free && FreeModelUsage.shared.isExhausted($0.id, now: now)
                      ? FreeModelUsage.shared.resetTime($0.id) : nil)
      }
      if provider == settings.preferredProvider, settings.selectedModelCompatibility == .unverified,
         !choices.contains(where: { $0.id == id }) {
        choices.append(CloudChoice(id: id, name: id, supportsVision: false, isUnverified: true))
      }
      return Cloud(provider: provider, models: choices)
    }
  }

  var mode: ChatMode
  var isBusy: Bool
  /// A model install, delete or check is running: local models can't be changed.
  var isManagingModels = false
  /// The request in flight keeps its route; a new choice applies to the next one.
  var hasActiveRequest: Bool
  var localModels: [LocalChoice]
  var selectedLocalID: String?
  var cloudProvider: CloudProviderID
  var clouds: [Cloud]
  var selectedCloudID: String
  /// The cloud model Auto may use, or nil when it has none.
  var autoCloudID: String?

  /// Where a mode sends the words, as its line under the question says.
  func place(_ mode: ChatMode) -> EnigmaPickerHeader.Place {
    let next = hasActiveRequest ? ", from your next message." : "."
    switch mode {
    case .auto:
      if localModels.isEmpty {
        guard autoCloudID != nil else { return .init(staysHere: true, text: "Needs a model or a cloud connection first.") }
        return .init(staysHere: false, text: "Sent to \(recipient)\(next)\(hasActiveRequest ? "" : " No model on this Mac yet.")")
      }
      guard autoCloudID != nil else {
        return .init(staysHere: true, text: "On this Mac\(next) \(clouds.isEmpty ? "Cloud isn’t connected." : "Auto isn’t using the cloud.")")
      }
      return .init(staysHere: true, text: hasActiveRequest ? "On this Mac first\(next)" : "On this Mac first. Cloud only when needed.")
    case .local:
      return .init(staysHere: true, text: localModels.isEmpty ? "Stays on this Mac. Needs a model first." : "Stays on this Mac\(next)")
    case .cloud:
      guard !clouds.isEmpty else { return .init(staysHere: false, text: "Needs a cloud connection first.") }
      guard clouds.contains(where: { $0.provider == cloudProvider }) else {
        return .init(staysHere: false, text: "\(cloudProvider.shortName) isn’t connected. Pick a model below.")
      }
      return .init(staysHere: false, text: "Sent to \(recipient)\(next)")
    }
  }

  private var recipient: String { cloudProvider == .free ? cloudProvider.recipientName : cloudProvider.shortName }

  func header(hasLedge: Bool = true) -> EnigmaPickerHeader {
    EnigmaPickerHeader(places: ChatMode.allCases.map(place), hasLedge: hasLedge)
  }

  /// What the trigger shows: the mode, or the model a fixed mode uses.
  var label: String {
    switch mode {
    case .auto: return "Auto"
    case .local: return localModels.first { $0.id == selectedLocalID }?.name ?? "Choose model"
    case .cloud:
      let listed = clouds.first { $0.provider == cloudProvider }?.models.first { $0.id == selectedCloudID }
      return selectedCloudID.isEmpty ? "Choose cloud model" : listed?.name ?? selectedCloudID
    }
  }

  func sections(_ actions: Actions) -> [EnigmaMenuSection] {
    var sections = [EnigmaMenuSection(items: ChatMode.allCases.map { option in
      EnigmaMenuItem(id: AnyHashable("mode.\(option.rawValue)"), title: option.displayName, isSelected: option == mode,
                     glyphs: option == .auto ? [true, false] : [option == .local]) {
        actions.chooseMode(option)
      }
    })]
    let isFindEnabled = !isBusy && !isManagingModels
    let local = localModels.isEmpty
      ? [EnigmaMenuItem(id: AnyHashable("action.find"), title: "Find a model for this Mac…", isEnabled: isFindEnabled,
                        action: actions.findModel)]
      : localModels.map { model in
        EnigmaMenuItem(id: AnyHashable("local.\(model.id)"), title: model.name, detail: model.supportsVision ? nil : "text only",
                       isSelected: mode != .cloud && model.id == selectedLocalID, isEnabled: !isManagingModels) {
          // A pick is for the next request, in that model's mode (B20, B21). Choosing the one in use
          // again would only have it load again.
          if model.id != selectedLocalID { actions.selectLocalModel(model.id) }
          actions.chooseMode(.local)
        }
      }
    sections.append(EnigmaMenuSection("On this Mac", staysHere: true, items: local))
    for cloud in clouds {
      let isCurrent = cloud.provider == cloudProvider
      let selected = mode == .cloud ? selectedCloudID : mode == .auto ? autoCloudID : nil
      var models = cloud.models
      // An ID typed in Settings, or one that has left the provider's list.
      if isCurrent, let selected, !selected.isEmpty, !models.contains(where: { $0.id == selected }) {
        models.insert(CloudChoice(id: selected, name: selected, supportsVision: true), at: 0)
      }
      guard !models.isEmpty else { continue }
      sections.append(EnigmaMenuSection(cloud.provider.displayName, staysHere: false, items: models.map { model in
        EnigmaMenuItem(id: AnyHashable("cloud.\(cloud.provider.rawValue).\(model.id)"), title: model.name, detail: model.detail,
                       isSelected: isCurrent && model.id == selected, isEnabled: model.outUntil == nil) {
          if !isCurrent || model.id != selectedCloudID { actions.selectCloudModel(cloud.provider, model.id) }
          actions.chooseMode(.cloud)
        }
      }))
    }
    sections.append(EnigmaMenuSection(items: [EnigmaMenuItem(
      id: AnyHashable("action.settings"), title: "Manage models…", isEnabled: !isBusy, action: actions.openSettings)]))
    return sections
  }
}

// MARK: Slash command examples

/// A command written as an example line on the main page, like
/// `› /translate "Bạn khỏe không?" ⟶ "How are you?"`.
struct SlashCommandExample: Equatable, Identifiable {
  let command: SlashCommand
  /// What follows the command, like a quoted question. Nil for a bare command.
  let argument: String?
  /// What comes back.
  let result: String

  var id: SlashCommand { command }

  /// The order the main page lists commands in, most useful first.
  static let order: [SlashCommand] = [.screen, .search, .edit, .translate, .think, .snapshot, .messages, .maps, .compact]

  static func example(for command: SlashCommand) -> SlashCommandExample {
    switch command {
    case .screen: SlashCommandExample(command: command, argument: nil, result: "ask about what’s on screen")
    case .snapshot: SlashCommandExample(command: command, argument: nil, result: "ask about part of the screen")
    case .search: SlashCommandExample(command: command, argument: "\"macos 26.1 date\"", result: "an answer with sources")
    case .think: SlashCommandExample(command: command, argument: "a hard question", result: "a more careful answer")
    case .edit: SlashCommandExample(command: command, argument: "[selection]", result: "a tighter draft")
    case .translate: SlashCommandExample(command: command, argument: "\"Bạn khỏe không?\"", result: "\"How are you?\"")
    case .messages: SlashCommandExample(command: command, argument: "\"what did Sam say?\"", result: "from your Messages")
    case .maps: SlashCommandExample(command: command, argument: "bookshops", result: "places from Apple Maps")
    case .compact: SlashCommandExample(command: command, argument: nil, result: "earlier messages summarized")
    }
  }

  /// Examples for the commands that are available, in `order`, at most `limit`.
  static func examples(available: [SlashCommand], limit: Int = 4) -> [SlashCommandExample] {
    Array(order.filter(available.contains).prefix(max(0, limit)).map(example(for:)))
  }
}

// MARK: Layout

/// How the main page fits its window: the sidebar's width, and how much of the
/// empty page's header and how many example lines fit above and below the
/// composer. Heights are in points.
struct MainPageLayout: Equatable {
  enum Header: Equatable {
    /// The character's slot, the greeting, the status line, and the controls.
    case full
    /// Everything but the character.
    case compact
    /// Nothing: the composer needs the room.
    case hidden
  }

  /// Above the slot, where the antenna reaches.
  static let slotTopPadding: CGFloat = 34
  /// The slot and the space under it.
  static let slotBlock: CGFloat = MainWindowCharacter.mainSlotSize + 14
  static let compactTopPadding: CGFloat = 24
  static let headerGap: CGFloat = 18
  /// Between the accessories and the composer.
  static let accessoriesSpacing: CGFloat = 8
  static let exampleLineHeight: CGFloat = 26
  static let examplesTopPadding: CGFloat = 12
  static let bottomPadding: CGFloat = 16
  static let maximumExamples = 4

  let header: Header
  let exampleCount: Int
  /// The tallest the accessories above the composer may be before they scroll.
  let accessoriesLimit: CGFloat

  /// `info` is the measured greeting, status, and controls; `composer` and
  /// `accessories` are measured too, and `topBar` is the hidden sidebar's bar.
  /// The greeting and status come before the character, and both before the
  /// example lines.
  init(height: CGFloat, topBar: CGFloat, info: CGFloat, composer: CGFloat, accessories: CGFloat,
       availableExamples: Int) {
    let room = max(0, height - topBar - composer - Self.accessoriesSpacing - Self.bottomPadding)
    accessoriesLimit = max(0, room - 40)
    let available = room - min(accessories, accessoriesLimit)
    let full = Self.headerHeight(.full, info: info)
    let compact = Self.headerHeight(.compact, info: info)
    header = available >= full ? .full : available >= compact ? .compact : .hidden
    let left = available - Self.headerHeight(header, info: info) - Self.examplesTopPadding
    let fitting = header != .full || left < Self.exampleLineHeight
      ? 0 : Int((left / Self.exampleLineHeight).rounded(.down))
    exampleCount = min(fitting, availableExamples, Self.maximumExamples)
  }

  /// The header's height in each style, with the gap under it.
  static func headerHeight(_ header: Header, info: CGFloat) -> CGFloat {
    switch header {
    case .full: slotTopPadding + slotBlock + info + headerGap
    case .compact: compactTopPadding + info + headerGap
    case .hidden: 0
    }
  }

  /// The sidebar takes about a fifth of the window, within readable bounds.
  static func sidebarWidth(for windowWidth: CGFloat) -> CGFloat {
    min(240, max(190, (windowWidth * 0.2).rounded()))
  }

  /// The empty page's column, so lines stay readable in a wide window.
  static let columnMaximumWidth: CGFloat = 680
}

// MARK: Help

/// The shortcuts Help lists.
enum KeyboardShortcutsHelp {
  struct Shortcut: Equatable, Hashable {
    let title: String
    let keys: String

    init(_ title: String, _ keys: String) {
      self.title = title
      self.keys = keys
    }

    /// The keys as the app writes them: modifier symbols run together
    /// with a single following key, like `⌘N` and `⌥⌃`, while words keep
    /// their spaces, like `⌃ Tab`.
    var compactKeys: String {
      let modifiers: Set<Character> = ["⌘", "⌥", "⌃", "⇧"]
      let parts = keys.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
      var result = ""
      for (index, part) in parts.enumerated() {
        if index > 0 {
          let previous = parts[index - 1]
          let joins = previous.count == 1 && previous.first.map(modifiers.contains) == true && part.count == 1
          result += joins ? "" : " "
        }
        result += part
      }
      return result
    }
  }

  /// Asking about a selection, as set in Settings → Shortcuts.
  @MainActor
  static func selectionChat(_ store: ShortcutStore) -> Shortcut {
    let binding = store.selectionBinding
    let keys = binding.map { $0.kind == .doubleTap ? "\($0.keycaps[0]) twice" : $0.display }
    return Shortcut("New temporary chat with selection", keys ?? "None")
  }

  static let selectionBackup = Shortcut("Selection chat backup", "⌥⇧Space")
  static let selectionNote = "Highlight text in another app, then use this shortcut. Context stays in a temporary chat and follows your selected model and web search settings. Use /edit with your instructions to get a revised-text card with Edit and Replace text. Questions stay read-only. Use /translate to translate to English, or name another language. Settings → Selection offers automatic replacement without a preview. Replacement pastes into the selection currently active in the source app. Your clipboard is preserved. Password fields are excluded."

  static func accessibilityNote(appName: String) -> String {
    "System Settings → Privacy & Security → Accessibility. Enable \(appName) (Enigma). If it is missing, use + to add the app you are running."
  }

  static let showOrHideNote = "Press these keys together, then release them, on their own. Using them with another key or modifier does nothing here. Accessibility permission lets this shortcut work while another app is active."

  /// The window's shortcuts as set in Settings → Shortcuts, after Esc.
  @MainActor
  static func windowShortcuts(_ store: ShortcutStore) -> [Shortcut] {
    [Shortcut("Hide the panel", "Esc")]
      + ShortcutAction.window.map { Shortcut($0.title, store.binding($0)?.display ?? "None") }
  }

  /// Show or hide Enigma, as set in Settings → Shortcuts.
  @MainActor
  static func summon(_ store: ShortcutStore) -> Shortcut {
    Shortcut("Show or hide Enigma", store.binding(.summon)?.display ?? "None")
  }

  /// Keys in the message field, which stay as they are.
  static let field: [Shortcut] = [
    Shortcut("Send from the message field", "Return"),
    Shortcut("Complete a slash command", "Tab / Return"),
    Shortcut("Choose a command suggestion", "↑ / ↓"),
    Shortcut("Dismiss command suggestions", "Esc"),
    Shortcut("Insert a new line", "⇧ Return"),
    Shortcut("Replace the selection with an /edit reply", "⌘ Return"),
  ]

  static let search = Shortcut("Search for this message only", "/search")
  static let maps = Shortcut("Find places with Apple Maps", "/maps")
  static let searchNote = "/search applies to one answer. Delete it before sending to cancel explicit search. Automatic search is controlled in Settings → Search and maps."

  static let commands: [Shortcut] = [
    Shortcut("Capture the full desktop", "/screen"),
    Shortcut("Capture a screen region", "/snapshot"),
    Shortcut("Think harder for this answer", "/think"),
  ]

  /// Commands are highlighted in `accentText` as they're typed.
  static func commandsNote() -> String {
    "/screen captures all displays; /snapshot selects a region. Add a question to capture and send, or use the command alone to attach. /think applies to one answer. Commands can appear anywhere in your message and remain highlighted in the input. Put literal command examples in quotes or backticks."
  }

  static let editing: [Shortcut] = [
    Shortcut("Select all", "⌘ A"),
    Shortcut("Copy", "⌘ C"),
    Shortcut("Cut", "⌘ X"),
    Shortcut("Paste", "⌘ V"),
    Shortcut("Undo", "⌘ Z"),
    Shortcut("Redo", "⇧ ⌘ Z"),
  ]

  static let legend = "⌘ Command · ⌥ Option · ⌃ Control · ⇧ Shift"

  /// The double-tap speeds, with the seconds they allow between taps.
  static let intervals: [(title: String, seconds: Double)] = [("Fast", 0.25), ("Normal", 0.35), ("Relaxed", 0.5)]
}

extension SensitiveTools {
  /// Whether the next request may change files and send messages (F27). Cloud is never blocked
  /// (its file card offers Codex where needed); nil while there's no local model yet.
  static func allowed(mode: ChatMode, model: LocalModel?) -> Bool? {
    mode == .cloud ? true : model.map(\.allowsSensitiveTools)
  }

  /// What to announce: only a change between two known values, so never at launch, when the
  /// model arrives after the window.
  static func change(from old: Bool?, to new: Bool?) -> Bool? {
    guard let old, let new, old != new else { return nil }
    return new
  }
}

// MARK: VoiceOver

/// What VoiceOver says when something happens away from its focus: a reply ends, a card waits, or the
/// highlight moves in a list whose field keeps the focus. Never a message's or a reply's text.
enum SpokenStatus {
  /// Nil when nothing worth interrupting for happened, such as a reply starting.
  /// `phase` is the open chat's last reply's: leaving a chat mid-reply says nothing.
  /// `failure` is what a failed request's card says.
  static func reply(from old: LocalChatViewModel.State, to new: LocalChatViewModel.State,
                    phase: AssistantActivity.Phase?, failure: ReplyFailure? = nil) -> String? {
    switch (new, phase) {
    case (.failed(let message), _): old == new ? nil : failure?.spoken ?? message
    case (.idle, .completed): old == .streaming ? "Reply finished" : nil
    case (.idle, .cancelled): old == .streaming ? "Reply stopped" : nil
    default: nil
    }
  }

  @MainActor
  static func send(_ approval: MessagesSendApproval) -> String {
    let ask = MessagesSendApprovalCard.ask(approval)
    // A group's name says more than how many are in it.
    guard approval.isGroup, let name = ask.subject else { return ask.spoken }
    return "Enigma asks: \(ask.question.dropLast()) in \(name)? \(ask.place)"
  }

  /// A list's highlighted row: "/search, Search the web, 2 of 7".
  static func row(_ title: String, detail: String? = nil, isCurrent: Bool = false, index: Int, count: Int) -> String {
    ([title, detail, isCurrent ? "selected" : nil].compactMap(\.self) + ["\(index + 1) of \(count)"]).joined(separator: ", ")
  }

  /// Hears each announcement in tests.
  @MainActor static var onAnnounce: ((String) -> Void)?

  /// `isUrgent` interrupts other speech, for something that waits for an answer.
  @MainActor
  static func announce(_ text: String?, isUrgent: Bool = false) {
    guard let text else { return }
    onAnnounce?(text)
    var announcement = AttributedString(text)
    if isUrgent { announcement.accessibilitySpeechAnnouncementPriority = .high }
    AccessibilityNotification.Announcement(announcement).post()
  }
}
