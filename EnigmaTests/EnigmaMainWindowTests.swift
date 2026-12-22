import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Enigma

/// The main window: its shared logic, how it starts after an upgrade, its
/// controls clicked for real in a key window, its fit at the panel's sizes,
/// the tour's anchors, the character, and its screenshots.
final class EnigmaMainWindowTests: XCTestCase {

  // MARK: Greeting

  func testGreetingFollowsTheTimeOfDay() {
    XCTAssertEqual(MainPageGreeting.text(hour: 0), "Morning. What are we poking at?")
    XCTAssertEqual(MainPageGreeting.text(hour: 11), "Morning. What are we poking at?")
    XCTAssertEqual(MainPageGreeting.text(hour: 12), "Afternoon. What are we poking at?")
    XCTAssertEqual(MainPageGreeting.text(hour: 17), "Afternoon. What are we poking at?")
    XCTAssertEqual(MainPageGreeting.text(hour: 18), "Evening. What are we poking at?")
    XCTAssertEqual(MainPageGreeting.text(hour: 23), "Evening. What are we poking at?")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = try! XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 20)))
    XCTAssertEqual(MainPageGreeting.text(at: date, calendar: calendar), "Evening. What are we poking at?")
  }

  // MARK: Route status

  func testLocalStatusSpeaksUpOnlyWhenThereIsSomethingToSay() {
    func status(_ state: LocalChatViewModel.State, model: String? = "Qwen3 8B") -> ChatRouteStatus? {
      ChatRouteStatus.make(.init(mode: .local, state: state, localModelName: model))
    }
    for state in [LocalChatViewModel.State.idle, .preparing, .refiningSearch, .searching, .streaming] {
      XCTAssertNil(status(state), "\(state): the composer and the reply already say it")
    }
    XCTAssertEqual(status(.idle, model: nil),
                   ChatRouteStatus(kind: .missing, text: "Choose a model to chat on this Mac.", action: .chooseModel))
    XCTAssertNil(status(.failed("The model stopped.")), "Its card says it")
    func operation(_ operation: LocalChatViewModel.ModelOperation, state: LocalChatViewModel.State = .idle) -> ChatRouteStatus? {
      ChatRouteStatus.make(.init(mode: .local, state: state, modelOperation: operation, localModelName: "Qwen3 8B"))
    }
    XCTAssertEqual(operation(.benchmarking), ChatRouteStatus(kind: .modelWork, text: "Checking model performance…"))
    XCTAssertEqual(operation(.installing)?.text, "Installing local model…")
    XCTAssertEqual(operation(.deleting)?.text, "Deleting local model…")
    let download = LocalChatViewModel.ModelOperation.downloading(ModelDownloadProgress(receivedByteCount: 42, expectedByteCount: 100))
    XCTAssertEqual(operation(download)?.text, "Downloading 42%")
    XCTAssertEqual(operation(.downloading(ModelDownloadProgress(receivedByteCount: 42, expectedByteCount: 100, phase: .waitingForNetwork)))?.text,
                   "Download waiting to try again…")
    XCTAssertNil(operation(download, state: .streaming), "A reply during a download shows the reply")
  }

  func testCloudStatusNamesWhatIsMissingAndOffersSettings() {
    var context = ChatRouteStatus.Context(mode: .cloud, cloudProvider: .chatGPT)
    XCTAssertEqual(ChatRouteStatus.make(context), ChatRouteStatus(kind: .missing,
      text: "Sign in with ChatGPT to use your Codex allowance.", action: .openSettings))
    context.cloudProvider = .claudeCode
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Sign in to Claude Code to use your Claude plan.")
    context.cloudProvider = .anthropic
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Add a \(CloudProviderID.anthropic.displayName) API key.")
    context.hasCloudAccess = true
    context.cloudCompatibility = .unsupported
    XCTAssertEqual(ChatRouteStatus.make(context), ChatRouteStatus(kind: .limit,
      text: CloudModelCompatibility.unsupported.message, action: .openModelSettings))
    context.isCloudConfigured = true
    context.cloudCompatibility = .unverified
    for state in [LocalChatViewModel.State.idle, .preparing, .streaming] {
      context.state = state
      XCTAssertNil(ChatRouteStatus.make(context), "\(state)")
    }
    context.state = .idle
    context.modelOperation = .installing
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Finish the local model task before using Cloud mode.")
    context.modelOperation = .downloading(ModelDownloadProgress(receivedByteCount: 1, expectedByteCount: 2))
    XCTAssertNil(ChatRouteStatus.make(context), "Cloud stays usable while a model downloads")
    context.modelOperation = nil
    context.state = .failed("Rate limited.")
    XCTAssertNil(ChatRouteStatus.make(context), "Its card says it")
  }

  func testAutoStatusAndRunningRequests() {
    var context = ChatRouteStatus.Context(mode: .auto)
    XCTAssertEqual(ChatRouteStatus.make(context), ChatRouteStatus(kind: .missing,
      text: "Choose a local model or connect Cloud to use Auto.", action: .chooseModel))
    let free = ChatRouteStatus.Context(mode: .auto, cloudProvider: .free, hasCloudAccess: true, isCloudConfigured: true)
    XCTAssertEqual(ChatRouteStatus.make(free)?.action, .openSettings, "Connected, but Auto may not use it yet")
    XCTAssertEqual(ChatRouteStatus.make(.init(mode: .auto, cloudProvider: .openAI, hasCloudAccess: true))?.action, .openModelSettings)
    context.localModelName = "Qwen3 8B"
    XCTAssertNil(ChatRouteStatus.make(context), "Either route is enough")
    context.hasAutoCloud = true
    XCTAssertNil(ChatRouteStatus.make(context))
    context.autoDecision = AutoRouter.Decision(
      route: Route(mode: .local, providerID: "local", modelID: "qwen", usesNetwork: false),
      modelDisplayName: "Qwen3 8B", reason: .cloudUnavailable, limitation: nil)
    XCTAssertNil(ChatRouteStatus.make(context), "The reply says where Auto went")
    context.autoDecision = AutoRouter.localFallback(localModel: nil)
    XCTAssertEqual(ChatRouteStatus.make(context)?.kind, .limit)
    XCTAssertEqual(ChatRouteStatus.make(context)?.lineStatus, .attention, "A limit isn't a failure")
    XCTAssertEqual(ChatRouteStatus.make(context)?.lineLimit, 6)
    XCTAssertEqual(ChatRouteStatus.make(context)?.action, .chooseModel, "Nothing could answer, so it offers a model")
    context.hasActiveRequest = true
    XCTAssertNil(ChatRouteStatus.make(context), "A running request has its reply's line")
  }

  @MainActor
  func testVoiceOverHearsWhatHappensAwayFromItsFocus() {
    typealias State = LocalChatViewModel.State
    func reply(_ old: State, _ new: State, _ phase: AssistantActivity.Phase? = .completed) -> String? {
      SpokenStatus.reply(from: old, to: new, phase: phase)
    }
    XCTAssertEqual(reply(.streaming, .idle), "Reply finished")
    XCTAssertEqual(reply(.streaming, .idle, .cancelled), "Reply stopped")
    for phase in [nil, .failed, .generating] as [AssistantActivity.Phase?] { XCTAssertNil(reply(.streaming, .idle, phase)) }
    XCTAssertEqual(reply(.preparing, .failed("No connection.")), "No connection.")
    XCTAssertEqual(SpokenStatus.reply(from: .preparing, to: .failed("x"), phase: .failed, failure: ReplyFailure(CloudProviderError.rateLimited(.openAI))),
                   "OpenAI is limiting requests. OpenAI turned your message away. Try again shortly.")
    for quiet in [(State.idle, State.preparing), (.preparing, .streaming), (.failed("x"), .idle), (.failed("x"), .failed("x"))] {
      XCTAssertNil(reply(quiet.0, quiet.1))
    }

    func send(_ recipients: [MessagesSendApproval.Recipient], group: String? = nil, isGroup: Bool = false) -> String {
      SpokenStatus.send(MessagesSendApproval(conversationName: group, isGroup: isGroup, recipients: recipients,
                                             service: "iMessage", text: "A secret", target: .chat("x")))
    }
    XCTAssertEqual(send([.init(name: "Alice", handle: "+15550100")]),
                   "Enigma asks: Should I send this to Alice? I'd be sending it as you, by iMessage.")
    XCTAssertEqual(send([.init(name: nil, handle: "+15550100")]),
                   "Enigma asks: Should I send this to +15550100? I'd be sending it as you, by iMessage.")
    XCTAssertEqual(send([.init(name: "Alice", handle: "a"), .init(name: "Bob", handle: "b")], group: "Trip", isGroup: true),
                   "Enigma asks: Should I send this to 2 people in Trip? I'd be sending it as you, by iMessage.")
    let read = ToolPermissionRequest(permission: .readChat(chatGUID: "g", name: "Mom"), destination: .anthropic, session: UUID())
    XCTAssertEqual(read.ask.spoken, "Enigma asks: Can I read your chat with Mom? I'd be sending what I read to Anthropic.")
    // A model's own words can quote a message, so they are on the card but not said unasked.
    for permission in [ToolPermission.searchChats(query: "a secret"), .searchAfterMessages(query: "a secret"),
                       .placesAfterMessages(place: "a secret"), .weatherAfterMessages(place: "a secret"),
                       .lookUpAfterFiles(.searchAfterMessages(query: "a secret"))] {
      let said = ToolPermissionRequest(permission: permission, destination: .thisMac, session: UUID()).ask.spoken
      XCTAssertFalse(said.contains("secret"), said)
    }

    XCTAssertEqual(SpokenStatus.row("/search", detail: "Search the web", index: 1, count: 7), "/search, Search the web, 2 of 7")
    XCTAssertEqual(SpokenStatus.row("Auto", isCurrent: true, index: 0, count: 3), "Auto, selected, 1 of 3")
  }

  /// What the window says as replies end: once each, and nothing for a chat left mid-reply.
  @MainActor
  func testRepliesAreAnnouncedAsTheyEnd() async throws {
    var said: [String] = []
    SpokenStatus.onAnnounce = { said.append($0) }
    addTeardownBlock { @MainActor in SpokenStatus.onAnnounce = nil }
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    func ask(_ question: String) async throws {
      let count = fixture.engine.requestCount
      fixture.screen.draft = question
      // The first send moves the composer down, and a click on a moving button can miss it.
      var place: NSRect?, unmoved = 0
      try await waitForUI("Send, at rest", in: host.view) {
        let now = host.marker("Send message").map { frameFromTop(of: $0, in: host.view) }
        unmoved = now != nil && now == place ? unmoved + 1 : 0
        place = now
        return unmoved >= 5
      }
      try await clickTestControl("Send message", in: host.view)
      try await waitForUI("the request running", in: host.view) { fixture.engine.requestCount == count + 1 }
      fixture.engine.send("An answer. ")
      try await waitForUI("the answer streaming", in: host.view) {
        fixture.chat.state == .streaming && fixture.chat.presentationMessages.last?.content.isEmpty == false
      }
    }
    try await ask("One")
    fixture.engine.finish()
    try await waitForUI("the finished reply said, not \(said)", in: host.view) { said == ["Reply finished"] }
    try await ask("Two")
    try await clickTestControl("Stop response", in: host.view)
    try await waitForUI("the stopped reply said, not \(said)", in: host.view) { said == ["Reply finished", "Reply stopped"] }
    try await ask("Three")
    fixture.chat.newChat()
    try await waitForUI("the new chat", in: host.view) { fixture.chat.state == .idle && fixture.chat.presentationMessages.isEmpty }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(said, ["Reply finished", "Reply stopped"], "Leaving a chat mid-reply isn't a finished reply")
  }

  func testAFailureHasRoomForItsWholeExplanation() {
    XCTAssertEqual(ChatRouteStatus(kind: .problem, text: "Long").lineLimit, 6)
    XCTAssertEqual(ChatRouteStatus(kind: .missing, text: "Short").lineLimit, 2)
  }

  /// The first model is usually still downloading when the first question is typed, in Auto.
  func testAutoShowsAModelOnItsWayAndWhyItFailed() {
    var context = ChatRouteStatus.Context(mode: .auto)
    let download = LocalChatViewModel.ModelOperation.downloading(ModelDownloadProgress(receivedByteCount: 42, expectedByteCount: 100))
    context.modelOperation = download
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Downloading 42%")
    context.state = .failed("No model is ready.")
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Downloading 42%", "The download is what a question waits for")
    context.hasAutoCloud = true
    XCTAssertEqual(ChatRouteStatus.make(context)?.text, "Downloading 42%", "A failure has its own card")
    context.modelOperation = nil
    XCTAssertNil(ChatRouteStatus.make(context))
    context.modelOperation = download
    context.state = .streaming
    XCTAssertNil(ChatRouteStatus.make(context), "A reply during a download shows the reply")

    context = ChatRouteStatus.Context(mode: .auto)
    context.modelFailure = "The download stopped."
    XCTAssertEqual(ChatRouteStatus.make(context), ChatRouteStatus(kind: .problem, text: "The download stopped.", action: .chooseModel))
    context.hasAutoCloud = true
    XCTAssertNil(ChatRouteStatus.make(context), "The cloud can answer")
    context.mode = .local
    XCTAssertEqual(ChatRouteStatus.make(context)?.action, .chooseModel)
  }

  func testRouteIndicatorShowsWhereTheNextRequestRuns() {
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .local, requestMode: nil, autoDecisionMode: nil,
                                               hasLocalModel: false, hasAutoCloud: false), .local)
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .cloud, requestMode: nil, autoDecisionMode: nil,
                                               hasLocalModel: true, hasAutoCloud: false), .cloud)
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .auto, requestMode: nil, autoDecisionMode: nil,
                                               hasLocalModel: true, hasAutoCloud: true), .local)
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .auto, requestMode: nil, autoDecisionMode: nil,
                                               hasLocalModel: false, hasAutoCloud: true), .cloud)
    XCTAssertNil(ComposerRouteIndicator.make(mode: .auto, requestMode: nil, autoDecisionMode: nil,
                                             hasLocalModel: false, hasAutoCloud: false))
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .auto, requestMode: nil, autoDecisionMode: .cloud,
                                               hasLocalModel: true, hasAutoCloud: true), .cloud)
    XCTAssertEqual(ComposerRouteIndicator.make(mode: .local, requestMode: .cloud, autoDecisionMode: nil,
                                               hasLocalModel: true, hasAutoCloud: false), .cloud,
                   "The request in flight keeps its route")
    XCTAssertEqual(ComposerRouteIndicator.local.text, "● local")
    XCTAssertEqual(ComposerRouteIndicator.cloud.text, "○ cloud")
  }

  func testComposerNoticeFollowsTheRoute() {
    XCTAssertEqual(ComposerRouteIndicator.notice(for: .local),
                   "Local models make more mistakes, especially with tools. Check important info.")
    XCTAssertEqual(ComposerRouteIndicator.notice(for: .cloud), "AI can make mistakes. Check important info.")
    XCTAssertEqual(ComposerRouteIndicator.notice(for: nil), "AI can make mistakes. Check important info.",
                   "With no route to run, the general line")
  }

  @MainActor
  func testComposerNoticeShowsUnderADockedChatAndFollowsTheRoute() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    let host = Host(fixture, size: CGSize(width: 1200, height: 780), test: self)
    let local = "Composer notice " + ComposerRouteIndicator.notice(for: .local)
    let cloud = "Composer notice " + ComposerRouteIndicator.notice(for: .cloud)
    fixture.chat.newChat()
    try await waitForUI("the empty page", in: host.view) { host.shows("Routing mode: Auto") && host.shows("Route ● local") }
    XCTAssertFalse(host.shows(local) || host.shows(cloud), "The empty page keeps its examples under the composer")

    fixture.chat.selectSession(id: fixture.earlierSessionID!)
    try await waitForUI("the local notice under the docked composer", in: host.view) { host.shows(local) }
    try await waitForSettledLayout(in: host, "the docked composer", markers: ["Mode and model", local])
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") }
    try await clickTestControl("Menu item Cloud", in: host.view)
    try await waitForUI("the cloud notice", in: host.view) { host.shows(cloud) && !host.shows(local) }
  }

  // MARK: F27 notice

  @MainActor
  func testSensitiveToolsAreClaimedOnlyWhereKnownAndAnnouncedOnlyOnAChange() throws {
    let file = URL(fileURLWithPath: "/tmp/m.gguf")
    let large = try XCTUnwrap(BundledLocalModels.models.first { $0.familyID == "Gemma 4 12B" })
    let allowed = LocalModel(id: large.id, displayName: large.displayName, fileURL: file, catalogDescriptor: large)
    let blocked = LocalModel(id: "import", displayName: "Import", fileURL: file)
    XCTAssertEqual(SensitiveTools.allowed(mode: .local, model: allowed), true)
    XCTAssertEqual(SensitiveTools.allowed(mode: .auto, model: blocked), false)
    XCTAssertNil(SensitiveTools.allowed(mode: .local, model: nil))
    XCTAssertEqual(SensitiveTools.allowed(mode: .cloud, model: blocked), true, "Cloud is never blocked")
    XCTAssertEqual(SensitiveTools.allowed(mode: .cloud, model: nil), true)
    XCTAssertNil(SensitiveTools.change(from: nil, to: false), "The model arriving at launch")
    XCTAssertNil(SensitiveTools.change(from: false, to: false))
    XCTAssertEqual(SensitiveTools.change(from: true, to: false), false, "A smaller model, or Cloud to Local")
    XCTAssertEqual(SensitiveTools.change(from: false, to: true), true, "An install finishing, or Local to Cloud")
  }

  /// F27: Local to Cloud and back says so, and the off note offers Cloud's settings with no provider set up.
  @MainActor
  func testSensitiveToolsNoticeFollowsTheModeAndOffersCloud() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    let host = Host(fixture, size: CGSize(width: 1200, height: 780), test: self)
    fixture.chat.selectSession(id: fixture.earlierSessionID!)
    try await waitForUI("the docked composer", in: host.view) { host.shows("Mode and model") }
    try await waitForSettledLayout(in: host, "the docked composer", markers: ["Mode and model"])
    XCTAssertNil(fixture.chat.contextNotice, "Not at launch")
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") }
    try await clickTestControl("Menu item Cloud", in: host.view)
    try await waitForUI("the back-on note and the menu closed", in: host.view) {
      fixture.chat.contextNotice == SensitiveTools.backOn && !host.shows("Menu item Cloud")
    }
    XCTAssertFalse(host.shows("Switch to Cloud"))
    try await waitForSettledLayout(in: host, "the cloud route", markers: ["Mode and model"])
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Local") }
    try await clickTestControl("Menu item Local", in: host.view)
    try await waitForUI("the off note and its button", in: host.view) {
      fixture.chat.contextNotice == SensitiveTools.offNotice("Fixture 8B") && host.shows("Switch to Cloud")
    }
    try await waitForSettledLayout(in: host, "the off note", markers: ["Switch to Cloud"])
    let settings = expectation(forNotification: .settingsRequested, object: nil)
    try await clickTestControl("Switch to Cloud", in: host.view)
    await fulfillment(of: [settings], timeout: 3)
  }

  // MARK: Character

  func testCharacterStateFollowsTheWindow() {
    typealias Inputs = MainWindowCharacter.Inputs
    XCTAssertEqual(MainWindowCharacter.state(Inputs()), .idle)
    XCTAssertEqual(MainWindowCharacter.state(Inputs(isTyping: true)), .listening)
    XCTAssertEqual(MainWindowCharacter.state(Inputs(routeCanRun: false, isTyping: true)), .error,
                   "A route that can't run shows the error state, even while typing")
    XCTAssertEqual(MainWindowCharacter.state(Inputs(hasProblem: true)), .error)
    XCTAssertEqual(MainWindowCharacter.state(Inputs(isWorking: true, routeCanRun: false)), .thinking,
                   "A model download thinks rather than complains")
    XCTAssertEqual(MainWindowCharacter.state(Inputs(isWorking: true, isStreaming: true)), .answering)
    XCTAssertEqual(MainWindowCharacter.mainSlotSize, 92)
  }

  // MARK: Mode and model menu

  @MainActor
  func testThePickerListsTheModesThenEveryModelWhateverTheMode() {
    var calls: [String] = []
    let actions = ModeAndModelMenu.Actions(
      chooseMode: { calls.append("mode \($0.rawValue)") }, selectLocalModel: { calls.append("local \($0)") },
      selectCloudModel: { calls.append("\($0.rawValue) \($1)") }, findModel: { calls.append("find") },
      openSettings: { calls.append("settings") })
    var menu = ModeAndModelMenu(
      mode: .local, isBusy: false, hasActiveRequest: false,
      localModels: [.init(id: "q", name: "Qwen3 8B", supportsVision: false),
                    .init(id: "g", name: "Gemma 4", supportsVision: true)],
      selectedLocalID: "q", cloudProvider: .claudeCode,
      clouds: [.init(provider: .chatGPT, models: [.init(id: "gpt", name: "GPT", supportsVision: true)]),
               .init(provider: .claudeCode, models: [.init(id: "sonnet", name: "Sonnet", supportsVision: true),
                                                     .init(id: "haiku", name: "Haiku", supportsVision: true)])],
      selectedCloudID: "sonnet", autoCloudID: "sonnet")
    func selected() -> [String] { menu.sections(actions).dropFirst().flatMap(\.items).filter(\.isSelected).map(\.title) }
    XCTAssertEqual(menu.label, "Qwen3 8B")
    var sections = menu.sections(actions)
    XCTAssertEqual(sections.map(\.title), [nil, "On this Mac", CloudProviderID.chatGPT.displayName, CloudProviderID.claudeCode.displayName, nil])
    XCTAssertEqual(sections.map(\.staysHere), [nil, true, false, false, nil])
    XCTAssertEqual(sections[0].items.map(\.title), ["Auto", "Local", "Cloud"])
    XCTAssertEqual(sections[0].items.map(\.isSelected), [false, true, false])
    XCTAssertEqual(sections[0].items.map(\.glyphs), [[true, false], [true], [false]])
    XCTAssertEqual(sections[1].items.map(\.detail), ["text only", nil], "Only what's news")
    XCTAssertEqual(selected(), ["Qwen3 8B"])
    XCTAssertEqual(ModeAndModelMenu.CloudChoice(id: "x", name: "X", supportsVision: true, isUnverified: true).detail,
                   "typed by hand · unverified")
    XCTAssertEqual(sections[4].items.map(\.title), ["Manage models…"])

    // Picking a model also picks its mode, and its provider.
    sections[0].items[2].action()
    sections[1].items[1].action()
    sections[2].items[0].action()
    sections[4].items[0].action()
    XCTAssertEqual(calls, ["mode cloud", "local g", "mode local", "chatgpt-codex gpt", "mode cloud", "settings"])

    menu.mode = .cloud
    XCTAssertEqual(menu.label, "Sonnet", "Its name, not its ID")
    XCTAssertEqual(selected(), ["Sonnet"])
    menu.selectedCloudID = "typed-by-hand"
    XCTAssertEqual(menu.sections(actions)[3].items.map(\.title), ["typed-by-hand", "Sonnet", "Haiku"], "In use, so it's listed")
    menu.selectedCloudID = "sonnet"

    menu.mode = .auto
    menu.isBusy = true
    menu.hasActiveRequest = true
    XCTAssertEqual(menu.label, "Auto")
    XCTAssertEqual(selected(), ["Qwen3 8B", "Sonnet"], "Both that Auto can use")
    sections = menu.sections(actions)
    XCTAssertTrue(sections.dropLast().flatMap(\.items).allSatisfy(\.isEnabled), "A pick mid-reply is for the next request (B21)")
    menu.isManagingModels = true
    XCTAssertFalse(menu.sections(actions)[1].items.contains(where: \.isEnabled), "Local models still wait for a model install")

    menu = ModeAndModelMenu(mode: .auto, isBusy: false, hasActiveRequest: false, localModels: [], selectedLocalID: nil,
                            cloudProvider: .chatGPT, clouds: [], selectedCloudID: "", autoCloudID: nil)
    calls = []
    sections = menu.sections(actions)
    XCTAssertEqual(sections.map { $0.items.map(\.title) }, [["Auto", "Local", "Cloud"], ["Find a model for this Mac…"], ["Manage models…"]])
    sections[1].items[0].action()
    XCTAssertEqual(calls, ["find"])
    menu.mode = .local
    XCTAssertEqual(menu.label, "Choose model")
    menu.mode = .cloud
    XCTAssertEqual(menu.label, "Choose cloud model")
  }

  @MainActor
  func testThePickerSaysWhereTheWordsWouldGo() {
    var menu = ModeAndModelMenu(
      mode: .cloud, isBusy: false, hasActiveRequest: false, localModels: [.init(id: "q", name: "Qwen3 8B", supportsVision: false)],
      selectedLocalID: "q", cloudProvider: .chatGPT, clouds: [.init(provider: .chatGPT, models: [])], selectedCloudID: "gpt", autoCloudID: "gpt")
    func places() -> [String] { menu.header().places.map { ($0.staysHere ? "● " : "○ ") + $0.text } }
    XCTAssertEqual(places(), ["● On this Mac first. Cloud only when needed.", "● Stays on this Mac.", "○ Sent to ChatGPT."])
    menu.hasActiveRequest = true
    XCTAssertEqual(places(), ["● On this Mac first, from your next message.", "● Stays on this Mac, from your next message.",
                              "○ Sent to ChatGPT, from your next message."])
    menu.hasActiveRequest = false
    menu.cloudProvider = .free
    menu.clouds.append(.init(provider: .free, models: []))
    XCTAssertEqual(places().last, "○ Sent to \(CloudProviderID.free.recipientName).", "Google, not a pool's name")
    menu.autoCloudID = nil
    XCTAssertEqual(places().first, "● On this Mac. Auto isn’t using the cloud.", "It is connected")
    menu.cloudProvider = .anthropic
    XCTAssertEqual(places().last, "○ Anthropic isn’t connected. Pick a model below.")
    menu.clouds = []
    XCTAssertEqual(places().first, "● On this Mac. Cloud isn’t connected.")
    menu.localModels = []
    XCTAssertEqual(places(), ["● Needs a model or a cloud connection first.", "● Stays on this Mac. Needs a model first.",
                              "○ Needs a cloud connection first."])
    menu.cloudProvider = .chatGPT
    menu.clouds = [.init(provider: .chatGPT, models: [])]
    menu.autoCloudID = "gpt"
    XCTAssertEqual(places().first, "○ Sent to ChatGPT. No model on this Mac yet.")
  }

  /// ⌘K, Return: the model in use isn't chosen again, which would load it again or forget it was typed.
  @MainActor
  func testChoosingTheModelInUseChangesNothing() throws {
    var calls: [String] = []
    let actions = ModeAndModelMenu.Actions(
      chooseMode: { calls.append($0.rawValue) }, selectLocalModel: { calls.append($0) },
      selectCloudModel: { calls.append("\($0.rawValue) \($1)") }, findModel: {}, openSettings: {})
    func pick(_ title: String, _ mode: ChatMode) throws -> [String] {
      let menu = ModeAndModelMenu(
        mode: mode, isBusy: false, hasActiveRequest: false,
        localModels: [.init(id: "q", name: "Qwen", supportsVision: true), .init(id: "g", name: "Gemma", supportsVision: true)],
        selectedLocalID: "q", cloudProvider: .openAI,
        clouds: [.init(provider: .openAI, models: [.init(id: "one", name: "One", supportsVision: true),
                                                   .init(id: "two", name: "Two", supportsVision: true)])],
        selectedCloudID: "one", autoCloudID: nil)
      XCTAssertEqual(menu.label, mode == .cloud ? "One" : "Qwen", "Its name, not its ID")
      calls = []
      try XCTUnwrap(menu.sections(actions).flatMap(\.items).first { $0.title == title }).action()
      return calls
    }
    XCTAssertEqual(try pick("Qwen", .local), ["local"])
    XCTAssertEqual(try pick("Gemma", .local), ["g", "local"])
    XCTAssertEqual(try pick("One", .cloud), ["cloud"])
    XCTAssertEqual(try pick("Two", .cloud), ["openai two", "cloud"])
  }

  @MainActor
  func testThePickerFiltersByModelAndHeading() {
    let groups = [EnigmaMenuSection("On this Mac", items: ["Qwen3 8B", "Gemma 4 12B"].map { EnigmaMenuItem(id: $0, title: $0) {} }),
                  EnigmaMenuSection("Gemini", items: ["Gemini 3.8 Flash"].map { EnigmaMenuItem(id: $0, title: $0) {} })]
    func titles(_ query: String) -> [String] { EnigmaPickerList.matching(query, in: groups).flatMap(\.items).map(\.title) }
    XCTAssertEqual(titles("gem"), ["Gemma 4 12B", "Gemini 3.8 Flash"])
    XCTAssertEqual(titles("8B "), ["Qwen3 8B"])
    XCTAssertEqual(titles("mac gem"), ["Gemma 4 12B"], "Every word, in the name or its heading")
    XCTAssertEqual(titles("llama"), [])
    XCTAssertEqual(titles(" "), ["Qwen3 8B", "Gemma 4 12B", "Gemini 3.8 Flash"])
  }

  @MainActor
  func testOnlyOneCharacterShowsWhileThePickerIsOpen() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
    }
    let slot = try XCTUnwrap(character.model.slot?.center)
    try await holdCharacter(character, at: slot, in: host.view)
    let radius = character.model.bodyRadius
    XCTAssertEqual(try characterBodyPixels(host.capture(), around: slot, bodyRadius: radius), 2)
    NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
    try await waitForUI("only its outline", in: host.view) {
      host.shows("Picker question") && (try? characterBodyPixels(host.capture(), around: slot, bodyRadius: radius)) == 0
    }
    NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
    try await waitForUI("the character back", in: host.view) {
      !host.shows("Picker question") && (try? characterBodyPixels(host.capture(), around: slot, bodyRadius: radius)) == 2
    }
  }

  @MainActor
  func testThePickerIsWorkedFromTheKeyboard() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    var spoken: [String] = []
    SpokenStatus.onAnnounce = { spoken.append($0) }
    addTeardownBlock { @MainActor in SpokenStatus.onAnnounce = nil }
    let window = host.window
    func press(_ characters: String, _ keyCode: UInt16 = 0) throws {
      for type: NSEvent.EventType in [.keyDown, .keyUp] {
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
          characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)))
      }
    }
    func open() async throws {
      NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
      try await waitForUI("the picker", in: host.view) { host.shows("Picker question") }
      try await waitForOpenMenuToTakeFocus(in: host.view)
    }
    try await waitForUI("the local route", in: host.view) { host.shows("Route ● local") }
    try await open()
    XCTAssertTrue(spoken.contains { $0.hasPrefix("Who should answer? Stays on this Mac. Fixture 8B, On this Mac, ") }, "\(spoken)")
    // Typing finds a model, and Escape clears it before it closes.
    try press("8", 28)
    try press("b", 11)
    try await waitForUI("what was typed", in: host.view) { host.shows("Picker query 8b") && host.shows("Menu item Fixture 8B") }
    try press("z", 6)
    try await waitForUI("no match", in: host.view) { host.shows("No models match") && !host.shows("Menu item Fixture 8B") }
    XCTAssertEqual(spoken.last, "No models match")
    try press("\u{7F}", 51)
    try await waitForUI("one letter less", in: host.view) { host.shows("Picker query 8b") && host.shows("Menu item Fixture 8B") }
    XCTAssertTrue(EnigmaMenuPresenter.dismissOpenMenu(in: window))
    try await waitForUI("the question again", in: host.view) { host.shows("Picker question") && host.shows("Menu item Auto") }
    // Up from the model in use are the modes, whose line says where the words would go.
    try press("\u{F700}", 126)
    try press("\u{F703}", 124)
    try await waitForUI("what Cloud would mean", in: host.view) { host.shows("Picker place Needs a cloud connection first.") }
    XCTAssertTrue(EnigmaMenuPresenter.dismissOpenMenu(in: window))
    try await waitForUI("the picker closed", in: host.view) { !host.shows("Picker question") && window.firstResponder is SlashCommandTextView }
    // A number picks a mode.
    try await open()
    try await waitForUI("Local still, as looking changes nothing", in: host.view) { host.shows("Picker place Stays on this Mac.") }
    try press("1", 18)
    try await waitForUI("the picker closed by its number", in: host.view) { !host.shows("Picker question") && window.firstResponder is SlashCommandTextView }
    try await open()
    try await waitForUI("Auto chosen", in: host.view) { host.shows("Picker place On this Mac. Cloud isn’t connected.") }
  }

  // MARK: Examples and layout

  func testCommandExamplesFollowTheAvailableCommands() {
    // Retargeted (CP8): search needs no key, so /search's example is always shown.
    let available = SlashCommandExample.examples(available: SlashCommand.available())
    XCTAssertEqual(available.map(\.command), [.screen, .search, .edit, .translate])
    let withoutSearch = SlashCommandExample.examples(available: SlashCommand.allCases.filter { $0 != .search && $0 != .maps })
    XCTAssertEqual(withoutSearch.map(\.command), [.screen, .edit, .translate, .think])
    XCTAssertEqual(SlashCommandExample.examples(available: SlashCommand.allCases, limit: 10).count,
                   SlashCommand.allCases.count, "Every command has an example line")
    XCTAssertEqual(SlashCommandExample.example(for: .translate).argument, "\"Bạn khỏe không?\"")
  }

  func testMainPageDropsExamplesThenTheCharacterAsTheWindowShrinks() {
    let tall = MainPageLayout(height: 780, topBar: 0, info: 96, composer: 86, accessories: 0, availableExamples: 4)
    XCTAssertEqual(tall.header, .full)
    XCTAssertEqual(tall.exampleCount, 4)
    let minimum = MainPageLayout(height: 420, topBar: 0, info: 96, composer: 86, accessories: 0, availableExamples: 4)
    XCTAssertEqual(minimum.header, .full, "The character still fits the minimum window")
    XCTAssertGreaterThanOrEqual(minimum.exampleCount, 1)
    let hiddenSidebar = MainPageLayout(height: 420, topBar: EnigmaTopBar.height, info: 96, composer: 86,
                                       accessories: 0, availableExamples: 4)
    XCTAssertLessThanOrEqual(hiddenSidebar.exampleCount, minimum.exampleCount)
    let crowded = MainPageLayout(height: 420, topBar: 44, info: 96, composer: 86, accessories: 150,
                                 availableExamples: 4)
    XCTAssertEqual(crowded.header, .hidden)
    XCTAssertEqual(crowded.exampleCount, 0)
    let tiny = MainPageLayout(height: 200, topBar: 44, info: 96, composer: 86, accessories: 300, availableExamples: 4)
    XCTAssertEqual(tiny.accessoriesLimit, 6, "Accessories scroll before they push the composer out")
    for height in stride(from: 300.0, through: 900, by: 10) {
      for accessories in [0.0, 40, 160] {
        let layout = MainPageLayout(height: height, topBar: 44, info: 96, composer: 86, accessories: accessories,
                                    availableExamples: 4)
        let examples = layout.exampleCount > 0
          ? MainPageLayout.examplesTopPadding + CGFloat(layout.exampleCount) * MainPageLayout.exampleLineHeight : 0
        let used = 44 + MainPageLayout.headerHeight(layout.header, info: 96) + min(accessories, layout.accessoriesLimit)
          + MainPageLayout.accessoriesSpacing + 86 + examples
        XCTAssertLessThanOrEqual(used, height - MainPageLayout.bottomPadding + 0.5,
                                 "Everything fits at \(height) with \(accessories) of accessories")
        if layout.header != .full { XCTAssertEqual(layout.exampleCount, 0, "Examples go before the character") }
      }
    }
  }

  func testSidebarWidthStaysReadableFromTheMinimumToTheDefaultWindow() {
    XCTAssertEqual(MainPageLayout.sidebarWidth(for: 640), 190)
    XCTAssertEqual(MainPageLayout.sidebarWidth(for: 1200), 240)
    XCTAssertEqual(MainPageLayout.sidebarWidth(for: 1100), 220)
  }

  func testHelpWritesModifierShortcutsTogether() {
    typealias Shortcut = KeyboardShortcutsHelp.Shortcut
    XCTAssertEqual(Shortcut("", "⌘ N").compactKeys, "⌘N")
    XCTAssertEqual(Shortcut("", "⌥ ⌃").compactKeys, "⌥⌃")
    XCTAssertEqual(Shortcut("", "⇧ ⌘ Z").compactKeys, "⇧⌘Z")
    XCTAssertEqual(Shortcut("", "⇧ ⌥ Space").compactKeys, "⇧⌥ Space")
    XCTAssertEqual(Shortcut("", "⌃ Tab").compactKeys, "⌃ Tab")
    XCTAssertEqual(Shortcut("", "⌃ ⌘ S").compactKeys, "⌃⌘S")
    XCTAssertEqual(Shortcut("", "⇧ ⌘ A").compactKeys, "⇧⌘A")
    XCTAssertEqual(Shortcut("", "⌘ twice").compactKeys, "⌘ twice")
    XCTAssertEqual(Shortcut("", "Tab / Return").compactKeys, "Tab / Return")
    XCTAssertEqual(Shortcut("", "⌘ .").compactKeys, "⌘.")
    XCTAssertTrue(KeyboardShortcutsHelp.commandsNote().contains("remain highlighted"))
    XCTAssertTrue(KeyboardShortcutsHelp.showOrHideNote.contains("release"))
    XCTAssertTrue(KeyboardShortcutsHelp.field.contains(Shortcut("Insert a new line", "⇧ Return")))
  }

  /// Help and Settings name the selection chat and web search as the
  /// Settings pages do ("Selection", "Web search"), not by old names.
  func testHelpAndSettingsUseTheCurrentPageNames() {
    let texts = [KeyboardShortcutsHelp.selectionBackup.title, KeyboardShortcutsHelp.selectionNote,
                 KeyboardShortcutsHelp.searchNote, GeneralSettingsPage.newChatsNote]
    for text in texts {
      XCTAssertFalse(text.contains("Selection Context"), text)
      XCTAssertFalse(text.contains("Web Search settings"), text)
    }
    XCTAssertEqual(KeyboardShortcutsHelp.selectionBackup.title, "Selection chat backup")
    XCTAssertTrue(KeyboardShortcutsHelp.selectionNote.contains("web search settings"))
    XCTAssertTrue(GeneralSettingsPage.newChatsNote.contains("selection chat"))
  }

  // MARK: Upgrading

  /// Settings an earlier version may have saved: "Use new UI" off, on, or
  /// unreadable, and the liquid-glass appearance. None of them is read any
  /// more, so whatever is saved, the app starts in the one UI, follows the
  /// appearance setting, and leaves the old values alone.
  static var staleSettings: [[String: Any]] { [
    [:],
    ["enigma.newUI.isEnabled": false, "aiSpotlight.glassAppearance.isEnabled": true,
     "aiSpotlight.glassAppearance.clarity": 0.42, "aiSpotlight.glassAppearance.opacity": 0.78],
    ["enigma.newUI.isEnabled": true, "aiSpotlight.glassAppearance.isEnabled": false],
    ["enigma.newUI.isEnabled": "yes", "aiSpotlight.glassAppearance.clarity": "clear"],
  ] }

  @MainActor
  func testAnExistingInstallStartsInTheUIWhateverOldSettingsAreSaved() async throws {
    for stale in Self.staleSettings {
      let label = stale.isEmpty ? "no old settings" : "old settings \(stale)"
      let fixture = try await Fixture(test: self)
      for (key, value) in stale { fixture.defaults.set(value, forKey: key) }
      let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
      func dark() -> Bool { host.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
      try await waitForUI("the window in Paper with \(label)", in: host.view) {
        host.shows("New chat") && (try? host.pixel(at: CGPoint(x: 12, y: 500))).map {
          EnigmaSnapshot.matches($0, EnigmaPalette.paper.sidebar) } == true && !dark()
      }
      try assertPixel(try host.capture(), at: CGPoint(x: 600, y: 600), is: EnigmaPalette.paper.background, label)
      XCTAssertNotNil(composerEditor(in: host.view), "The real message field: \(label)")
      XCTAssertFalse(fixture.setup.isPresented, "An existing install skips the welcome: \(label)")

      fixture.appearance.appearance = .ink
      try await waitForUI("the window in Ink with \(label)", in: host.view) {
        (try? host.pixel(at: CGPoint(x: 12, y: 500))).map { EnigmaSnapshot.matches($0, EnigmaPalette.ink.sidebar) } == true
          && dark()
      }
      fixture.appearance.appearance = .system
      let system = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
      try await waitForUI("the window following the Mac with \(label)", in: host.view) {
        host.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == system
      }
      for (key, value) in stale {
        XCTAssertEqual(fixture.defaults.object(forKey: key) as? NSObject, value as? NSObject,
                       "Old values are left alone: \(key)")
      }
    }
  }

  @MainActor
  func testAFreshInstallStartsWithTheWelcomeWhateverOldSettingsAreSaved() async throws {
    for stale in Self.staleSettings {
      let label = stale.isEmpty ? "no old settings" : "old settings \(stale)"
      let fixture = try await Fixture(test: self, model: nil)
      // A first launch: setup hasn't run and no model is installed.
      fixture.defaults.removeObject(forKey: WelcomeSetup.completedKey)
      fixture.defaults.removeObject(forKey: "localModelOnboardingDismissed")
      for (key, value) in stale { fixture.defaults.set(value, forKey: key) }
      let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
      // The welcome covers the sidebar, so its left margin is the canvas.
      try await waitForUI("the welcome in Paper with \(label)", in: host.view) {
        fixture.setup.isPresented && (try? host.pixel(at: CGPoint(x: 12, y: 500))).map {
          EnigmaSnapshot.matches($0, EnigmaPalette.paper.background) } == true
      }
      XCTAssertEqual(composerEditor(in: host.view)?.isEditable, false, "The chat waits under the welcome: \(label)")
      fixture.setup.finish(takeTour: false)
      try await waitForUI("the window after the welcome with \(label)", in: host.view) {
        host.shows("New chat") && composerEditor(in: host.view)?.isEditable == true
      }
    }
  }

  @MainActor
  func testFrameFitsTheMinimumAndDefaultPanelWithAndWithoutTheSidebar() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    let host = Host(fixture, size: CGSize(width: 1200, height: 780), test: self)
    for size in [CGSize(width: 640, height: 420), CGSize(width: 1200, height: 780)] {
      for sidebar in [true, false] {
        for docked in [false, true] {
          let label = "\(Int(size.width))×\(Int(size.height)), sidebar \(sidebar), docked \(docked)"
          host.window.setContentSize(size)
          if docked { fixture.chat.selectSession(id: fixture.earlierSessionID!) } else { fixture.chat.newChat() }
          if host.shows("Hide chat history") != sidebar {
            try await clickTestControl(sidebar ? "Show chat history" : "Hide chat history", in: host.view)
          }
          try await waitForUI("layout at \(label)", in: host.view) {
            host.shows("Send message") && host.shows(sidebar ? "Hide chat history" : "Show chat history")
              && host.shows("Routing mode: Auto") != docked
          }
          let names = ["Send message", "Attach files", "Commands", "Mode and model"] + (sidebar
            ? ["New chat", "Help", "Settings", "Developer Tools"] : ["Show chat history", "Bar help", "Bar settings"])
          // The composer docks and the sidebar slides on springs, which a slow
          // machine is still drawing here: measure where they come to rest.
          try await waitForSettledLayout(in: host, label, markers: names)
          let bounds = host.view.bounds
          let editor = try XCTUnwrap(composerEditor(in: host.view))
          let field = host.view.convert(editor.bounds, from: editor)
          XCTAssertTrue(bounds.contains(field), "The message field is inside the window at \(label): \(field)")
          for name in names {
            let marker = try XCTUnwrap(host.marker(name), "\(name) at \(label)")
            let frame = host.view.convert(marker.bounds, from: marker)
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(name) is inside the window at \(label): \(frame)")
          }
          if let example = host.marker("Example /screen") {
            let frame = host.view.convert(example.bounds, from: example)
            XCTAssertFalse(frame.intersects(field), "Examples sit below the composer at \(label)")
            XCTAssertLessThanOrEqual(frame.maxY, bounds.maxY, label)
          }
        }
      }
    }
  }

  // MARK: Sidebar and Help

  @MainActor
  func testSidebarActionsWork() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let earlier = try XCTUnwrap(fixture.earlierSessionID)
    try await waitForUI("the sidebar's recent chat", in: host.view) { host.shows("Recent Earlier chat") }

    try await clickTestControl("Recent Earlier chat", in: host.view)
    try await waitForUI("the chosen chat", in: host.view) { fixture.chat.selectedSessionID == earlier }

    let newChat = expectation(forNotification: .newChatRequested, object: nil)
    try await clickTestControl("New chat", in: host.view)
    await fulfillment(of: [newChat], timeout: 3)
    try await waitForUI("a new chat", in: host.view) { fixture.chat.selectedSessionID != earlier }

    let settings = expectation(forNotification: .settingsRequested, object: nil)
    try await clickTestControl("Settings", in: host.view)
    await fulfillment(of: [settings], timeout: 3)

    try await clickTestControl("Hide chat history", in: host.view)
    try await waitForUI("the hidden sidebar", in: host.view) { !host.shows("New chat") && host.shows("Show chat history") }
    try await clickTestControl("Show chat history", in: host.view)
    try await waitForUI("the sidebar again", in: host.view) { host.shows("New chat") }
    try await clickTestControl("Hide chat history", in: host.view)
    let barNewChat = expectation(forNotification: .newChatRequested, object: nil)
    try await clickTestControl("Bar new chat", in: host.view)
    await fulfillment(of: [barNewChat], timeout: 3)
    try await waitForUI("a new chat restoring the start preference's sidebar, as before", in: host.view) {
      host.shows("New chat")
    }

    // ⌃⌘S posts this through the panel.
    NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
    try await waitForUI("⌃⌘S hides the sidebar", in: host.view) { !host.shows("New chat") }
    NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
    try await waitForUI("⌃⌘S shows the sidebar", in: host.view) { host.shows("New chat") }

    try await clickTestControl("Developer Tools", in: host.view)
    try await waitForUI("Developer Tools", in: host.view) { host.shows("Replay welcome setup") }
    try await clickTestControl("Replay welcome setup", in: host.view)
    try await waitForUI("the welcome replayed from Developer Tools", in: host.view) { fixture.setup.isPresented }
  }

  /// Under Reduce Motion, hiding and showing the sidebar puts the composer's
  /// message field and Send where they rest at once, on the main page and in
  /// a chat, instead of sliding the main column sideways. They still take clicks.
  @MainActor
  func testUnderReduceMotionTheSidebarToggleMovesTheComposerAtOnce() async throws {
    let size = CGSize(width: 1000, height: 660)
    for docked in [false, true] {
      let label = docked ? "in a chat" : "on the main page"
      let shown = try await restingComposerFrames(size: size, sidebar: true, docked: docked)
      let hidden = try await restingComposerFrames(size: size, sidebar: false, docked: docked)
      XCTAssertGreaterThan(abs(shown.send.minX - hidden.send.minX), 20, "The sidebar moves the composer \(label)")

      let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
      fixture.reduceMotion = true
      fixture.animates = true
      if docked { fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID)) }
      let host = Host(fixture, size: size, test: self)
      func frames() -> (send: CGRect, field: CGRect)? {
        guard let marker = host.marker("Send message"), let editor = composerEditor(in: host.view) else { return nil }
        return (host.view.convert(marker.bounds, from: marker), host.view.convert(editor.bounds, from: editor))
      }
      func isAt(_ place: (send: CGRect, field: CGRect), _ frames: (send: CGRect, field: CGRect)?) -> Bool {
        guard let frames else { return false }
        func matches(_ frame: CGRect, _ target: CGRect) -> Bool {
          abs(frame.minX - target.minX) < 1 && abs(frame.minY - target.minY) < 1
        }
        return matches(frames.send, place.send) && matches(frames.field, place.field)
      }
      // Every place the field and Send are seen while the sidebar changes.
      var seen: [(send: CGRect, field: CGRect)] = []
      func observe() {
        if let current = frames(), seen.last.map({ $0 != current }) ?? true { seen.append(current) }
      }
      func between() -> [String] {
        seen.filter { !isAt(shown, $0) && !isAt(hidden, $0) }.map { "\($0.send) \($0.field)" }
      }
      try await waitForUI("the composer at rest beside the sidebar \(label)", in: host.view) {
        isAt(shown, frames()) && composerAcceptsClicks(in: host.view)
      }

      // ⌃⌘S posts this through the panel.
      NotificationCenter.default.post(name: .sidebarToggleRequested, object: nil)
      try await waitForUI("the composer at rest without the sidebar \(label) (seen \(seen))", in: host.view) {
        observe()
        return isAt(hidden, frames()) && host.shows("Show chat history") && composerAcceptsClicks(in: host.view)
      }
      XCTAssertEqual(between(), [], "Hiding the sidebar moves the composer at once \(label)")

      seen = []
      try await clickTestControl("Show chat history", in: host.view)
      try await waitForUI("the composer at rest beside the sidebar again \(label) (seen \(seen))", in: host.view) {
        observe()
        return isAt(shown, frames()) && host.shows("New chat") && composerAcceptsClicks(in: host.view)
      }
      XCTAssertEqual(between(), [], "Showing the sidebar moves the composer at once \(label)")

      // Send takes the click where it's drawn.
      let editor = try XCTUnwrap(composerEditor(in: host.view))
      editor.insertText("Explain actors", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
      try await waitForUI("the draft \(label)", in: host.view) { fixture.screen.draft == "Explain actors" }
      try await clickTestControl("Send message", in: host.view)
      try await waitForUI("the request \(label)", in: host.view) { fixture.chat.activeRequest != nil }
      host.window.orderOut(nil)
    }
  }

  /// Update available (F33) shows only while an update waits, beside the sidebar too, and does what
  /// the menu bar's item does.
  @MainActor
  func testUpdateAvailableShowsOnlyWithAPendingUpdateAndPerformsIt() async throws {
    let fixture = try await Fixture(test: self)
    fixture.start.showsSidebar = true
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerAcceptsClicks(in: host.view) }
    XCTAssertFalse(host.shows("Update available"))

    fixture.updater.backendUpdateAvailable(version: "0.10.1")
    try await waitForUI("Update available beside the sidebar", in: host.view) { host.shows("Update available") }
    try await clickTestControl("Update available", in: host.view)
    XCTAssertEqual(fixture.updaterBackend.checkCount, 1, "Hands the update back to Sparkle, as the menu item does")

    fixture.updater.backendSessionEnded()
    try await waitForUI("Update available gone", in: host.view) { !host.shows("Update available") }

    // A downloaded one says that it restarts Enigma.
    var installs = 0
    fixture.updater.backendUpdateReady(version: "0.10.1") { installs += 1 }
    try await waitForUI("Restart to update", in: host.view) { host.shows("Restart to update") }
    try await clickTestControl("Restart to update", in: host.view)
    XCTAssertEqual(installs, 1)
    host.window.orderOut(nil)
  }

  /// The other chats can't be opened while a reply runs, and look it.
  @MainActor
  func testOtherChatsAreDisabledDuringAReply() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    func isEnabled() -> Bool? {
      func find(_ view: NSView) -> TestControlMarker.Marker? {
        if let marker = view as? TestControlMarker.Marker, marker.identifier?.rawValue == "Recent Earlier chat" { return marker }
        return view.subviews.lazy.compactMap(find).first
      }
      return find(host.view)?.isEnabled
    }
    try await waitForUI("the sidebar's recent chat", in: host.view) { isEnabled() == true }
    XCTAssertNil(fixture.chat.chatSwitchBlock)
    fixture.engine.holdPreparation()
    fixture.chat.submit("Hello")
    try await waitForUI("the row disabled", in: host.view) { isEnabled() == false }
    XCTAssertEqual(fixture.chat.chatSwitchBlock, "Stop the reply to switch chats")
    fixture.engine.releasePreparation()
    await fixture.chat.stopStreaming()?.value
    try await waitForUI("the row enabled again", in: host.view) { isEnabled() == true }
    host.window.orderOut(nil)
  }

  @MainActor
  func testUnderReduceMotionOpeningWhatsNewMovesTheComposerAtOnce() async throws {
    // Wide enough for the corner to float beside the sidebar, so only What's new? brings the bar.
    let size = CGSize(width: MainPageLayout.sidebarWidth(for: 1100) + 680 + 2 * ReportBugButton.cornerWidth + 20, height: 660)
    let rest = try await restingComposerFrames(size: size, sidebar: true, docked: false)
    let fixture = try await Fixture(test: self)
    fixture.reduceMotion = true
    fixture.animates = true
    let note = ReleaseNote(version: "0.11.0", markdown: "# Enigma 0.11.0")
    fixture.whatsNew = WhatsNew(version: "0.11.0", build: "4", notes: [note], defaults: fixture.defaults)
    let host = Host(fixture, size: size, test: self)
    try await waitForUI("What's new? in the bar beside the sidebar", in: host.view) {
      host.shows("What's new") && composerAcceptsClicks(in: host.view)
    }
    try await waitForSettledLayout(in: host, "the bar shown", markers: ["Send message"])
    func send() -> CGRect? { host.marker("Send message").map { host.view.convert($0.bounds, from: $0) } }
    let start = try XCTUnwrap(send())
    XCTAssertGreaterThan(abs(start.minY - rest.send.minY), 20, "The bar holds the page lower")
    func isAt(_ target: CGRect, _ frame: CGRect) -> Bool {
      abs(frame.minX - target.minX) < 1 && abs(frame.minY - target.minY) < 1
    }
    var seen: [CGRect] = []

    try await clickTestControl("What's new", in: host.view)
    try await waitForUI("the composer at rest without the bar (seen \(seen))", in: host.view) {
      if let frame = send(), seen.last != frame { seen.append(frame) }
      return !host.shows("What's new") && send().map { isAt(rest.send, $0) } == true
    }
    XCTAssertEqual(seen.filter { !isAt(start, $0) && !isAt(rest.send, $0) }, [],
                   "The bar goes and the composer moves at once")

    try await waitForUI("the notes", in: host.view) { host.window.attachedSheet?.contentView != nil }
    let sheet = try XCTUnwrap(host.window.attachedSheet)
    let sheetView = try XCTUnwrap(sheet.contentView)
    try await waitForUI("the notes' Done button", in: sheetView) { Host.marker("Done", in: sheetView) != nil }
    sheet.makeKey()
    try await clickTestControl("Done", in: sheetView)
    try await waitForUI("the notes to close and the composer to take clicks", in: host.view) {
      host.window.attachedSheet == nil && composerAcceptsClicks(in: host.view)
    }
    XCTAssertTrue(isAt(rest.send, try XCTUnwrap(send())))
  }

  /// Where the composer's Send button and message field rest under Reduce
  /// Motion in a window that opened with the sidebar shown or hidden, so the
  /// composer never moved there.
  @MainActor
  private func restingComposerFrames(size: CGSize, sidebar: Bool, docked: Bool) async throws -> (send: CGRect, field: CGRect) {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Earlier chat")])
    fixture.reduceMotion = true
    fixture.start.showsSidebar = sidebar
    if docked { fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID)) }
    let host = Host(fixture, size: size, test: self)
    try await waitForUI("the composer with the sidebar \(sidebar ? "shown" : "hidden")", in: host.view) {
      host.shows(sidebar ? "New chat" : "Show chat history") && host.shows("Example /screen") != docked
        && composerAcceptsClicks(in: host.view)
    }
    try await waitForSettledLayout(in: host, "sidebar \(sidebar), docked \(docked)", markers: ["Send message"])
    let marker = try XCTUnwrap(host.marker("Send message"))
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    let frames = (send: host.view.convert(marker.bounds, from: marker), field: host.view.convert(editor.bounds, from: editor))
    host.window.orderOut(nil)
    return frames
  }

  @MainActor
  func testHelpOpensAndDoneClosesIt() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await clickTestControl("Help", in: host.view)
    try await waitForUI("the Help sheet", in: host.view) { host.window.attachedSheet?.contentView != nil }
    let sheet = try XCTUnwrap(host.window.attachedSheet)
    let sheetView = try XCTUnwrap(sheet.contentView)
    try await waitForUI("Help's Done button", in: sheetView) { Host.marker("Done", in: sheetView) != nil }
    sheet.makeKey()
    try await clickTestControl("Done", in: sheetView)
    try await waitForUI("Help to close", in: host.view) { host.window.attachedSheet == nil }

    try await clickTestControl("Hide chat history", in: host.view)
    try await clickTestControl("Bar help", in: host.view)
    try await waitForUI("Help from the hidden sidebar's bar", in: host.view) { host.window.attachedSheet != nil }
    host.window.attachedSheet.map { host.window.endSheet($0) }
  }

  // MARK: Composer

  @MainActor
  func testComposerControlsTypeCommandsAttachFilesAndChooseTheMode() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))

    try await clickTestControl("Commands", in: host.view)
    try await waitForUI("/ in the field with the command list", in: host.view) {
      editor.string == "/" && fixture.screen.draft == "/" && editor.completion?.commands.isEmpty == false
    }
    XCTAssertTrue(host.window.firstResponder === editor, "The / button gives the field focus")
    XCTAssertEqual(editor.completion?.commands, SlashCommand.available())
    XCTAssertEqual(editor.commandTextColor, EnigmaPalette.paper.accentText.nsColor, "Commands use accentText")
    editor.completion?.dismiss()

    editor.insertText("", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    try await clickTestControl("Example /screen", in: host.view)
    try await waitForUI("the example's command in the field", in: host.view) { fixture.screen.draft == "/screen " }

    editor.insertText("Summarize this", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    XCTAssertEqual(fixture.screen.draft, "Summarize this", "Typing reaches the composer binding")

    try await clickTestControl("Attach files", in: host.view)
    try await waitForUI("the file picker", in: host.view) { fixture.picker.count == 1 && fixture.files.selection != nil }
    XCTAssertEqual(fixture.screen.draft, "Summarize this", "Attaching keeps the draft")

    try await waitForUI("the local route", in: host.view) { host.shows("Route ● local") }
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") && host.shows("Menu item Fixture 8B") }
    try await clickTestControl("Menu item Cloud", in: host.view)
    try await waitForUI("the cloud route after choosing Cloud", in: host.view) {
      host.shows("Route ○ cloud") && !host.shows("Menu item Cloud")
    }
    try await waitForUI("focus back in the field", in: host.view) { host.window.firstResponder === editor }
  }

  @MainActor
  func testCommandKOpensTheModePaletteAndFileShortcutStillWorks() async throws {
    let fixture = try await Fixture(test: self)
    let root = fixture.shell()
    let view = NSHostingView(rootView: root)
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults), contentView: view, reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    try await waitForUI("the composer", in: view) { composerEditor(in: view)?.isEditable == true }
    func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
      try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("the mode palette from ⌘K", in: view) { Host.marker("Menu item Auto", in: view) != nil }
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("⌘K again closes it", in: view) { Host.marker("Menu item Auto", in: view) == nil }
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("the mode palette again", in: view) { Host.marker("Menu item Auto", in: view) != nil }
    try await clickTestControl("Menu item Auto", in: view)
    try await waitForUI("the palette closes after choosing", in: view) { Host.marker("Menu item Auto", in: view) == nil }

    XCTAssertFalse(window.performKeyEquivalent(with: try key("ƒ", keyCode: 3, modifiers: [.option, .shift])), "⇧⌥F is no longer a shortcut")
    XCTAssertEqual(fixture.picker.count, 0)
    XCTAssertTrue(window.performKeyEquivalent(with: try key("A", keyCode: 0, modifiers: [.command, .shift])))
    try await waitForUI("⇧⌘A opens the picker", in: view) { fixture.picker.count == 1 }
  }

  @MainActor
  func testRestoreDraftBringsBackWhatANewChatClearedUntilTheNextSend() async throws {
    let saved = Fixture.savedSession("Tides")
    let fixture = try await Fixture(test: self, sessions: [saved], capture: DraftTestCapture())
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    XCTAssertFalse(host.shows("Restore draft"))
    _ = await fixture.screen.capture()
    fixture.screen.draft = "A long unsent question"
    let screenshot = try XCTUnwrap(fixture.screen.attachment)
    fixture.chat.selectSession(id: saved.id)
    try await waitForUI("the other chat", in: host.view) { fixture.chat.selectedSessionID == saved.id }
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(fixture.screen.attachment?.id, screenshot.id, "It stays with the draft when switching chats")

    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("the offer", in: host.view) { fixture.screen.draft.isEmpty && host.shows("Restore draft") }
    XCTAssertNil(fixture.screen.attachment)
    try await clickTestControl("Restore draft", in: host.view)
    try await waitForUI("the draft back", in: host.view) {
      fixture.screen.draft == "A long unsent question" && !host.shows("Restore draft")
    }
    XCTAssertEqual(fixture.screen.attachment?.id, screenshot.id)

    fixture.screen.removeAttachment()
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("the offer again", in: host.view) { host.shows("Restore draft") }
    fixture.screen.draft = "Another question"
    try await waitForUI("Send enabled", in: host.view) { composerEditor(in: host.view)?.string == "Another question" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the send ends the offer", in: host.view) {
      fixture.engine.requestCount == 1 && fixture.screen.heldDraft == nil && !host.shows("Restore draft")
    }
  }

  /// Owner decision, December 2026: a selection's chat sets the draft aside and leaves it for
  /// the window, even after its own question and with words of its own left unsent.
  @MainActor
  func testADraftOutlastsASelectionChatAndTheGhostButtonKeepsOneToo() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "A long unsent question"
    try await clickTestControl(TemporaryChatButton.markerName, in: host.view)
    try await waitForUI("the ghost chat", in: host.view) { fixture.chat.isTemporaryChat && host.shows("Restore draft") }
    XCTAssertEqual(fixture.screen.heldDraft?.text, "A long unsent question")
    fixture.screen.restoreHeldDraft()

    let context = ConversationContext(sourceName: "Test editor", text: "Selected passage")
    NotificationCenter.default.post(name: .selectionContextRequested, object: context)
    try await waitForUI("the selection chat", in: host.view) { fixture.chat.isSelectionChat && fixture.screen.draft.isEmpty }
    XCTAssertEqual(fixture.screen.heldDraft?.text, "A long unsent question")
    fixture.screen.draft = "a few words"
    NotificationCenter.default.post(name: .selectionContextRequested, object: context)
    try await waitForUI("the next selection", in: host.view) { fixture.screen.draft.isEmpty }
    XCTAssertEqual(fixture.screen.heldDraft?.text, "A long unsent question", "The first draft is the one kept")

    fixture.screen.draft = "What does it mean?"
    try await waitForUI("Send enabled", in: host.view) { composerEditor(in: host.view)?.string == "What does it mean?" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the question sent", in: host.view) { fixture.engine.requestCount == 1 && fixture.screen.draft.isEmpty }
    XCTAssertEqual(fixture.screen.heldDraft?.text, "A long unsent question", "A selection's question leaves it")
  }

  @MainActor
  func testACaptureThatFoundNothingSaysSoInTheChatItKept() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "Unsent"
    NotificationCenter.default.post(name: .selectionNotCaptured, object: SelectionCaptureNotice.chatKept)
    try await waitForUI("the line", in: host.view) { fixture.chat.contextNotice == SelectionCaptureNotice.chatKept }
    XCTAssertEqual(fixture.screen.draft, "Unsent")
    XCTAssertTrue(SelectionCaptureNotice.keptChat(fixture.chat.contextNotice))
  }

  @MainActor
  func testSendStartsARequestAndStopEndsIt() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    editor.insertText("Hello there", replacementRange: NSRange(location: 0, length: 0))
    try await waitForUI("Send enabled", in: host.view) { fixture.screen.draft == "Hello there" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("a running request with Stop", in: host.view) {
      fixture.engine.requestCount == 1 && fixture.chat.activeRequest != nil && host.shows("Stop response")
    }
    XCTAssertEqual(fixture.screen.draft, "", "An accepted draft clears, as before")
    try await waitForUI("the composer docked under the conversation after the first send", in: host.view) {
      !host.shows("Example /screen") && !host.shows("Routing mode: Auto")
    }
    try await clickTestControl("Stop response", in: host.view)
    try await waitForUI("the request to stop", in: host.view) {
      fixture.chat.activeRequest == nil && host.shows("Send message")
    }
  }

  @MainActor
  func testTypingDuringAReplyQueuesMessagesThatSendInTurn() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    func type(_ text: String) async throws {
      editor.insertText(text, replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
      try await waitForUI("the draft \(fixture.screen.draft)", in: host.view) { fixture.screen.draft.hasSuffix(text) }
    }
    func pressReturn() throws {
      editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
        windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: 36)))
    }
    try await type("First question")
    addTeardownBlock { @MainActor in fixture.engine.releasePreparation() }
    fixture.engine.holdPreparation()
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the sent message pending, the field blank", in: host.view) {
      fixture.engine.isHoldingPreparation && fixture.chat.pendingUserMessage != nil && editor.string.isEmpty
    }
    try pressReturn()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(fixture.chat.messageQueue.isEmpty, "A second Return doesn't queue the message already sent")
    XCTAssertFalse(host.shows("Queue message"), "No queue Send over a field that shows blank")
    // Typed between Send and acceptance: kept, not blanked by the pending message.
    try await type("Sec")
    try await type("ond")
    XCTAssertEqual(editor.string, "Second", "Each keystroke stays while the message is pending")
    fixture.engine.releasePreparation()
    try await waitForUI("the first request running", in: host.view) {
      fixture.engine.requestCount == 1 && fixture.chat.pendingUserMessage == nil && host.shows("Stop response")
    }
    try await waitForUI("the composer docked under the conversation", in: host.view) {
      !host.shows("Example /screen") && !host.shows("Routing mode: Auto")
    }
    XCTAssertEqual(fixture.screen.draft, "Second", "Text typed right after Send stays in the field")
    XCTAssertEqual(editor.string, "Second")
    XCTAssertTrue(editor.isEditable, "The field takes typing during the reply")
    try await waitForUI("the field focused during the reply", in: host.view) { host.window.firstResponder === editor }
    fixture.screen.draft = ""
    try await waitForUI("an empty field", in: host.view) { editor.string.isEmpty }
    try await clickTestControl("Commands", in: host.view)
    try await waitForUI("/ and the command list during the reply", in: host.view) {
      editor.string == "/" && editor.completion?.commands.isEmpty == false
    }
    try await clickTestControl("Attach files", in: host.view)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.picker.count, 0, "Attach stays off during a reply")
    fixture.screen.draft = "Second"
    try await waitForUI("the draft back, the command list closed", in: host.view) {
      editor.string == "Second" && editor.completion?.commands.isEmpty != false
    }
    XCTAssertTrue(host.shows("Queue message"), "Send appears beside Stop once the field has text")

    try pressReturn()
    try await waitForUI("Return queues the message", in: host.view) {
      fixture.chat.messageQueue.messages.map(\.text) == ["Second"]
    }
    try await waitForUI("the queued row with a dashed outline", in: host.view) {
      host.shows("Queued message")
        && host.shows("Send queued message now") && host.shows("Cancel queued message")
    }
    XCTAssertEqual(fixture.screen.draft, "")
    XCTAssertEqual(fixture.engine.requestCount, 1)

    try await type("/screen what is this?")
    try pressReturn()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.chat.messageQueue.messages.count, 1, "/screen isn't queued")
    XCTAssertEqual(fixture.screen.draft, "/screen what is this?", "It stays in the field")
    fixture.screen.draft = ""
    try await waitForUI("the field cleared", in: host.view) { editor.string.isEmpty }
    try await type("Third")
    try await clickTestControl("Queue message", in: host.view)
    try await waitForUI("the Send beside Stop queues too", in: host.view) {
      fixture.chat.messageQueue.messages.map(\.text) == ["Second", "Third"] && fixture.screen.draft.isEmpty
    }

    let third = try XCTUnwrap(fixture.chat.messageQueue.messages.last)
    fixture.chat.cancelQueuedMessage(id: third.id)
    fixture.engine.finish()
    try await waitForUI("the queued message sending as a solid bubble", in: host.view) {
      fixture.engine.requestCount == 2 && fixture.chat.messageQueue.isEmpty && !host.shows("Queued message")
        && fixture.chat.presentationMessages.filter { $0.role == .user }.map(\.content) == ["First question", "Second"]
    }
    fixture.engine.finish()
    try await waitForUI("the queue drained", in: host.view) { fixture.chat.activeRequest == nil }
    XCTAssertEqual(fixture.engine.requestCount, 2, "The cancelled message never sent")
  }

  @MainActor
  func testSendNowAndCancelOnQueuedMessages() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "First question"
    try await waitForUI("the draft", in: host.view) { composerEditor(in: host.view)?.string == "First question" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the first request running", in: host.view) { fixture.chat.activeRequest != nil }
    XCTAssertTrue(fixture.chat.queueMessage("Cancel me"))
    try await waitForUI("one queued message", in: host.view) { host.shows("Cancel queued message") }
    try await waitForSettledLayout(in: host, "the queued row", markers: ["Cancel queued message"])
    try await clickTestControl("Cancel queued message", in: host.view)
    try await waitForUI("the x cancels it", in: host.view) {
      fixture.chat.messageQueue.isEmpty && !host.shows("Queued message")
    }
    XCTAssertTrue(fixture.chat.queueMessage("Right now"))
    try await waitForUI("Send now", in: host.view) { host.shows("Send queued message now") }
    try await waitForSettledLayout(in: host, "the queued row", markers: ["Send queued message now"])
    try await clickTestControl("Send queued message now", in: host.view)
    try await waitForUI("the reply stopped and the message sent", in: host.view) {
      fixture.engine.requestCount == 2 && fixture.chat.messageQueue.isEmpty && !host.shows("Queued message")
        && fixture.chat.presentationMessages.filter { $0.role == .user }.map(\.content) == ["First question", "Right now"]
    }
  }

  @MainActor
  func testSendNowDuringAPendingSendKeepsItsDraftAndAttachedFilesStayWithTheField() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.screen.draft = "First question"
    try await waitForUI("the draft", in: host.view) { editor.string == "First question" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the first request running", in: host.view) {
      fixture.chat.activeRequest != nil && fixture.chat.pendingUserMessage == nil
    }
    XCTAssertTrue(fixture.chat.queueMessage("Held"))
    fixture.chat.stopStreaming()
    try await waitForUI("a held queue", in: host.view) {
      fixture.chat.messageQueue.isHeld && fixture.chat.activeRequest == nil && host.shows("Send queued message now")
    }

    // A direct send from the field, stopped by Send now before it's accepted, leaves its draft in the field.
    fixture.screen.draft = "Hello"
    try await waitForUI("the new draft", in: host.view) { editor.string == "Hello" }
    addTeardownBlock { @MainActor in fixture.engine.releasePreparation() }
    fixture.engine.holdPreparation()
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the direct send pending", in: host.view) {
      fixture.engine.isHoldingPreparation && fixture.chat.pendingUserMessage?.content == "Hello" && editor.string.isEmpty
    }
    // The composer is still springing down from the first send; a click while it passes over Send now lands in it.
    try await waitForSettledLayout(in: host, "the direct send pending", markers: ["Send queued message now"])
    try await clickTestControl("Send queued message now", in: host.view)
    try await waitForUI("the held message pending, the stopped draft back in the field", in: host.view) {
      fixture.chat.pendingUserMessage?.content == "Held" && editor.string == "Hello"
    }
    XCTAssertEqual(fixture.screen.draft, "Hello")
    fixture.engine.releasePreparation()
    try await waitForUI("the held message sent", in: host.view) {
      fixture.engine.requestCount == 2 && fixture.chat.pendingUserMessage == nil
    }
    XCTAssertEqual(editor.string, "Hello")
    fixture.engine.finish()
    try await waitForUI("the reply ends", in: host.view) { fixture.chat.activeRequest == nil }

    // Files attached for the field's draft never go with a queued message.
    XCTAssertTrue(fixture.chat.queueMessage("Queued with no files"))
    try await waitForUI("the queued message sending at once, nothing running", in: host.view) {
      fixture.engine.requestCount == 3 && fixture.chat.activeRequest != nil
    }
    XCTAssertTrue(fixture.chat.queueMessage("Plain question"))
    fixture.chat.stopStreaming()
    try await waitForUI("held again", in: host.view) {
      fixture.chat.messageQueue.isHeld && fixture.chat.activeRequest == nil
    }
    // ⇧⌘A
    NotificationCenter.default.post(name: .fileModeRequested, object: nil)
    try await waitForUI("files attached for the draft", in: host.view) { fixture.files.selection != nil }
    try await waitForSettledLayout(in: host, "the files card above the composer", markers: ["Send queued message now"])
    // The files card makes the chat shorter; the end, with Send now, stays in view above it.
    XCTAssertTrue(testControlIsUncovered("Send queued message now", in: host.view), "Send now isn't under the files card")
    try await clickTestControl("Send queued message now", in: host.view)
    try await waitForUI("the queued message sent as a plain question", in: host.view) {
      fixture.engine.requestCount == 4 && fixture.engine.lastRequest?.prompt == "Plain question"
    }
    XCTAssertNotNil(fixture.files.selection, "The files stay with the field's draft")

    // A draft with files attached stays in the field with them; it isn't queued without them.
    try await waitForUI("the reply running with files attached", in: host.view) {
      fixture.chat.activeRequest != nil && fixture.files.selection != nil
    }
    fixture.screen.draft = "Summarize these"
    try await waitForUI("the draft", in: host.view) { editor.string == "Summarize these" }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(fixture.chat.messageQueue.isEmpty)
    XCTAssertEqual(fixture.screen.draft, "Summarize these", "It stays in the field with its files")
  }

  @MainActor
  func testAHeldQueueStaysInViewWhenTheChatsFirstQuestionStops() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.screen.draft = "First question"
    try await waitForUI("the draft", in: host.view) { editor.string == "First question" }
    addTeardownBlock { @MainActor in fixture.engine.releasePreparation() }
    fixture.engine.holdPreparation()
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the first question pending", in: host.view) {
      fixture.engine.isHoldingPreparation && fixture.chat.pendingUserMessage != nil && editor.string.isEmpty
    }
    editor.insertText("Follow-up", replacementRange: NSRange(location: 0, length: 0))
    try await waitForUI("the typed follow-up", in: host.view) { fixture.screen.draft == "Follow-up" }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the follow-up queued", in: host.view) {
      fixture.chat.messageQueue.messages.map(\.text) == ["Follow-up"] && host.shows("Queued message")
    }
    NotificationCenter.default.post(name: .stopStreamingRequested, object: nil)
    try await waitForUI("the stopped question, its follow-up held", in: host.view) {
      fixture.chat.activeRequest == nil && fixture.chat.messageQueue.isHeld && fixture.chat.messages.isEmpty
    }
    try await waitForSettledLayout(in: host, "the chat after Stop", markers: ["Send queued message now"])
    XCTAssertTrue(host.shows("Queued message"), "The held message stays in view, not lost")
    XCTAssertTrue(host.shows("Cancel queued message"))
    XCTAssertFalse(host.shows("Example /screen"), "The chat stays open over its queue")
  }

  @MainActor
  func testTheQueueIsFullAtFive() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.chat.submit("First question")
    try await waitForUI("the reply running", in: host.view) { fixture.chat.activeRequest != nil }
    for index in 1...5 { XCTAssertTrue(fixture.chat.queueMessage("Queued \(index)")) }
    try await waitForSettledLayout(in: host, "five queued rows", markers: ["Stop response"])
    fixture.screen.draft = "Sixth"
    try await waitForUI("the sixth draft and the queue Send", in: host.view) {
      editor.string == "Sixth" && host.shows("Queue message")
    }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await clickTestControl("Queue message", in: host.view)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(fixture.chat.messageQueue.messages.count, 5, "Send and Return are off at the cap")
    XCTAssertEqual(fixture.screen.draft, "Sixth", "The draft waits in the field")
    let first = try XCTUnwrap(fixture.chat.messageQueue.messages.first)
    fixture.chat.cancelQueuedMessage(id: first.id)
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("one cancelled, the draft queues", in: host.view) {
      fixture.chat.messageQueue.messages.last?.text == "Sixth" && fixture.screen.draft.isEmpty
    }
  }

  @MainActor
  func testTypingOverASentDraftBringsBackItsRecognizedCommands() async throws {
    let fixture = try await Fixture(test: self, messagesAccess: {})
    try emptyAppDefaults().set(true, forKey: ComposerIntent.inferCommandsKey)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.screen.draft = "what did Sam text me"
    try await waitForUI("the messages chip", in: host.view) { host.shows("Recognized messages") }
    try await clickTestControl("Recognized messages", in: host.view)
    try await waitForUI("the dismissed chip", in: host.view) { !host.shows("Recognized messages") }
    addTeardownBlock { @MainActor in fixture.engine.releasePreparation() }
    fixture.engine.holdPreparation()
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the question pending, the field blank", in: host.view) {
      fixture.engine.isHoldingPreparation && fixture.chat.pendingUserMessage != nil && editor.string.isEmpty
    }
    editor.insertText("what did Alex text me", replacementRange: NSRange(location: 0, length: 0))
    try await waitForUI("the chip for the new draft", in: host.view) {
      fixture.screen.draft == "what did Alex text me" && host.shows("Recognized messages")
    }
  }

  @MainActor
  func testAQueuedMessagesRequestNeverSkipsTheCloudDisclosure() async throws {
    let accessed = MainWindowTestFlag()
    let fixture = try await Fixture(test: self, messagesAccess: { accessed.set() })
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    try await waitForUI("the local route", in: host.view) { host.shows("Route ● local") }
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") }
    try await clickTestControl("Menu item Cloud", in: host.view)
    try await waitForUI("the cloud route", in: host.view) { host.shows("Route ○ cloud") && !host.shows("Menu item Cloud") }

    // A reply runs (on this Mac, started directly); the next request is Cloud.
    fixture.chat.submit("First question")
    try await waitForUI("the reply running", in: host.view) { fixture.engine.requestCount == 1 }
    XCTAssertTrue(fixture.chat.queueMessage("/messages what did Sam text me"))
    fixture.engine.finish()
    try await waitForUI("the queued /messages held, unsent", in: host.view) {
      fixture.chat.activeRequest == nil && fixture.chat.messageQueue.isHeld
        && fixture.chat.messageQueue.messages.map(\.text) == ["/messages what did Sam text me"]
    }
    XCTAssertEqual(fixture.chat.appleMessages.issue?.message, ComposerSubmission.queuedMessagesDisclosureMessage)
    XCTAssertNil(fixture.chat.appleMessages.cloudDisclosure, "No disclosure opens for a message sent unseen")
    XCTAssertFalse(accessed.isSet, "Messages was never read")
    XCTAssertEqual(fixture.engine.requestCount, 1)
    XCTAssertEqual(fixture.chat.messages.filter { $0.role == .user }.map(\.content), ["First question"])
  }

  @MainActor
  func testADismissedRecognizedCommandStaysOffForTheQueuedMessage() async throws {
    let accessed = MainWindowTestFlag()
    let fixture = try await Fixture(test: self, messagesAccess: { accessed.set() })
    try emptyAppDefaults().set(true, forKey: ComposerIntent.inferCommandsKey)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.chat.submit("First question")
    try await waitForUI("the reply running", in: host.view) {
      fixture.engine.requestCount == 1 && host.shows("Stop response")
    }
    try await waitForUI("the composer docked under the conversation", in: host.view) {
      !host.shows("Example /screen") && !host.shows("Routing mode: Auto")
    }
    fixture.screen.draft = "what did Sam text me"
    try await waitForUI("the messages chip", in: host.view) { host.shows("Recognized messages") }
    try await clickTestControl("Recognized messages", in: host.view)
    try await waitForUI("the dismissed chip", in: host.view) { !host.shows("Recognized messages") }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the message queued with its dismissal", in: host.view) {
      fixture.chat.messageQueue.messages.first?.dismissed == [.messages] && fixture.screen.draft.isEmpty
    }
    fixture.engine.finish()
    try await waitForUI("the queued message sent as a plain question", in: host.view) {
      fixture.engine.requestCount == 2 && fixture.engine.lastRequest?.prompt == "what did Sam text me"
    }
    XCTAssertFalse(accessed.isSet, "Messages stays off after the person turned it off")
    XCTAssertNil(fixture.chat.appleMessages.issue)
  }

  @MainActor
  func testEditorTakesFocusWhenThePanelIsPresented() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    host.window.makeFirstResponder(nil)
    NotificationCenter.default.post(name: .panelPresented, object: nil)
    try await waitForUI("the field to take focus", in: host.view) {
      host.window.firstResponder === composerEditor(in: host.view) && composerAcceptsClicks(in: host.view)
    }
  }

  @MainActor
  func testSelectionPanelUsesTheCompactPanel() async throws {
    let fixture = try await Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let sizes = PanelSizeStore(defaults: fixture.defaults)
    sizes.save(NSSize(width: 900, height: 600))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view, reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    try await waitForUI("the window frame", in: view) { Host.marker("New chat", in: view) != nil }
    let visible = try XCTUnwrap(window.screen?.visibleFrame)
    controller.presentSelectionContext(ConversationContext(sourceName: "Test editor", text: "Please send the report today."),
      cursor: NSPoint(x: visible.midX, y: visible.minY + 120), selection: nil, visible: visible)
    try await waitForUI("the compact panel", in: view) {
      controller.isSelectionComposer && window.frame.height < 150 && fixture.chat.attachedContexts.count == 1
        && composerAcceptsClicks(in: view) && Host.marker("New chat", in: view) == nil
        && Host.marker("Compact panel", in: view) != nil && Host.marker("Mode and model", in: view) != nil
    }
    let editor = try XCTUnwrap(composerEditor(in: view))
    XCTAssertEqual(editor.commandTextColor, EnigmaPalette.paper.accentText.nsColor,
                   "The compact panel's field takes the palette's colors")
    fixture.screen.draft = "Explain this passage"
    try await waitForUI("the draft in the editor", in: view) { editor.string == fixture.screen.draft }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the chat moving to the window's layout", in: view) {
      !controller.isSelectionComposer && fixture.engine.requestCount == 1
        && Host.marker("Compact panel", in: view) == nil && Host.marker("Your message", in: view) != nil
        && (Host.marker("Send message", in: view) != nil || Host.marker("Stop response", in: view) != nil)
    }
    XCTAssertTrue(view.bounds.contains(view.convert(try XCTUnwrap(composerEditor(in: view)).bounds,
                                                     from: try XCTUnwrap(composerEditor(in: view)))))
  }

  /// The tour's selection stop runs the real panel over its pretend
  /// document: the window steps aside, ⌥⌥ opens the compact panel with the
  /// draft's line attached, a send moves the chat into the window with a
  /// revision and no model request, and Replace text changes the document
  /// while the window steps aside and comes back.
  @MainActor
  func testTourSelectionStopRunsTheRealPanelOverThePretendDocument() async throws {
    let fixture = try await Fixture(test: self)
    // Accessibility missing: the tour's chat still never asks for it.
    fixture.selectionAccess = SelectionAccessibilityAccess(checkTrust: { false }, prompt: {}, openSettings: { _ in })
    let view = NSHostingView(rootView: fixture.shell())
    let sizes = PanelSizeStore(defaults: fixture.defaults)
    sizes.save(NSSize(width: 1100, height: 720))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view, reduceMotion: { true })
    controller.show()
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end(); controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    try await waitForUI("the window", in: view) { Host.marker("New chat", in: view) != nil }

    tour.go(.selection)
    try await waitForUI("the window stepping aside for the document", in: view) {
      !window.isVisible && TourDocumentWindow.shared.selectionOnScreen != nil
    }
    tour.press()
    try await waitForUI("the line selected", in: view) { tour.scene.phase == .selected && tour.beat == .ready }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the real panel under the selection", in: view) {
      controller.isSelectionComposer && window.isVisible && window.frame.height < 200
        && fixture.chat.attachedContexts.map(\.id) == [TourScene.context.id]
        && Host.marker("Compact panel", in: view) != nil
    }
    XCTAssertNotEqual(fixture.character.state, .error, "Missing Accessibility isn't a problem in the tour")
    XCTAssertNil(Host.marker("Selection details needs attention", in: view), "Nor does the panel's status flag it")
    XCTAssertFalse(composerAcceptsClicks(in: view), "The panel takes no clicks")
    let selection = try XCTUnwrap(TourDocumentWindow.shared.selectionOnScreen)
    XCTAssertLessThanOrEqual(window.frame.maxY, selection.minY + 1, "The panel opens under the selected line")
    try await waitForUI("the question typed into the panel", in: view, timeout: .seconds(10)) {
      tour.beat == .ready && fixture.screen.draft == TourScene.demo.prompt
    }
    // ⌘O would move the chat into the window before the tour's send.
    _ = window.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: .command, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "o",
      charactersIgnoringModifiers: "o", isARepeat: false, keyCode: 31)))
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertTrue(controller.isSelectionComposer, "⌘O doesn't move the tour's chat early")
    let editor = try XCTUnwrap(composerEditor(in: view))
    // With Reduce Motion on (as on CI) the panel and typing are instant, so
    // wait out the tour's 0.25 s between presses or it drops this Return.
    try await Task.sleep(for: .milliseconds(300))
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    // One wait per condition, so a slow CI machine says which one it was still waiting on.
    try await waitForUI("the chat moved into the window", in: view, timeout: .seconds(20)) {
      !controller.isSelectionComposer && Host.marker("Compact panel", in: view) == nil
    }
    try await waitForUI("the question in the window", in: view, timeout: .seconds(20)) {
      Host.marker("Your message", in: view) != nil
    }
    try await waitForUI("the scripted reply's revision card", in: view, timeout: .seconds(20)) {
      Host.marker("Replace text", in: view) != nil
    }
    try await waitForUI("the replace step ready", in: view, timeout: .seconds(20)) {
      tour.beat == .ready && tour.currentStep?.kind == .replace
    }
    XCTAssertNil(Host.marker("Open Accessibility Settings…", in: view), "The tour's chat has no Accessibility card")
    try await clickTestControl("Replace text", in: view)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(fixture.chat.selectionRevisions.values.first?.status, .ready, "The reply's Replace text takes no click")
    XCTAssertEqual(fixture.engine.requestCount, 0, "The tour's reply is scripted")
    tour.press()
    try await waitForUI("the window stepping aside for the paste", in: view) { !window.isVisible }
    try await waitForUI("the replacement in the document and the window back", in: view, timeout: .seconds(10)) {
      tour.scene.phase == .replaced && window.isVisible && tour.beat == .finished
        && fixture.chat.selectionRevisions.values.first?.status == .sent
    }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the next stop back in the window", in: view) { tour.stop == .permissions && window.isVisible }
  }

  /// The tour's text to Sam waits on the real approval card,
  /// Return in the composer approves it, and nothing is sent.
  /// Moving to another stop mid-reply stops that reply: the chat is free at
  /// once, and its late finish never skips a step of the new stop.
  @MainActor
  func testLeavingAStopMidReplyStopsTheReply() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.ask)
    try await waitForUI("the first question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the reply playing", in: host.view, timeout: .seconds(5)) {
      tour.beat == .playing && fixture.chat.isBusy
    }
    tour.go(.code)
    try await waitForUI("the chat free again", in: host.view, timeout: .seconds(1)) { !fixture.chat.isBusy }
    try await Task.sleep(for: .seconds(6))
    XCTAssertEqual(tour.stop, .code)
    XCTAssertEqual(tour.stepIndex, 0, "The old reply's finish didn't take a step here")
  }

  /// Approving when nothing waits, as when the example couldn't start, still finishes the stop.
  @MainActor
  func testApprovingWithNothingPendingFinishesTheStep() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(try XCTUnwrap(GuidedTour.Stop.allCases.first { $0.steps.last?.kind == .approve }))
    while let step = tour.currentStep, step.kind != .approve { tour.stepFinished() }
    XCTAssertEqual(tour.beat, .ready)
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the stop finished", in: host.view) { tour.beat == .finished }
  }

  /// A reply left during its last phase stays stopped: the chat is still free
  /// a moment later, not taken back by the reply waking up.
  @MainActor
  func testLeavingDuringAReplysLastPhaseKeepsTheChatFree() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.code)
    try await waitForUI("the coding question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the one-phase reply thinking", in: host.view, timeout: .seconds(5)) {
      tour.beat == .playing && fixture.chat.isBusy
    }
    tour.go(.files)
    try await Task.sleep(for: .seconds(2))
    XCTAssertFalse(fixture.chat.isBusy, "The cancelled reply didn't take the chat back")
  }

  /// A tour demo plays in a temporary chat: nothing it says reaches Recents.
  /// Leaving the permissions stop, the real window grows back from the card
  /// without crossing the screen's right edge, and the page never squeezes.
  @MainActor
  func testLeavingThePermissionsStopGrowsBackWithoutSqueezingThePage() async throws {
    let fixture = try await Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let sizes = PanelSizeStore(defaults: fixture.defaults)
    sizes.save(NSSize(width: 900, height: 610))
    let controller = SpotlightPanelController(sizeStore: sizes, contentView: view, welcomeSetup: fixture.setup,
                                              reduceMotion: { false })
    controller.show()
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end(); controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    let visible = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
    tour.go(.modes)
    try await waitForUI("the tour's size", in: view, timeout: .seconds(5)) {
      window.frame.width > 1000 && tour.pageWidth != nil
    }
    try await Task.sleep(for: .milliseconds(800))
    tour.go(.permissions)
    try await waitForUI("the card at the right edge", in: view, timeout: .seconds(5)) {
      abs(window.frame.width - GuidedTourPlacement.railWidth) < 0.5 && abs(window.frame.maxX - visible.maxX) < 0.5
    }
    try await Task.sleep(for: .milliseconds(300))
    let composerWidth = try XCTUnwrap(composerEditor(in: view)).frame.width
    tour.go(.modes)
    let deadline = Date().addingTimeInterval(3)
    var widths: Set<Int> = []
    while Date() < deadline, tour.showsOnlyRail || window.frame.width < 1000 {
      XCTAssertLessThanOrEqual(window.frame.maxX, visible.maxX + 0.5, "Growing back stays on the screen")
      if let editor = composerEditor(in: view) { widths.insert(Int(editor.frame.width.rounded())) }
      try await Task.sleep(for: .milliseconds(8))
    }
    XCTAssertFalse(tour.showsOnlyRail)
    XCTAssertEqual(widths, [Int(composerWidth.rounded())], "The page keeps its width while the window grows")
  }

  @MainActor
  func testNoTourChatReachesRecents() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    let before = fixture.chat.historySessions.map(\.id)
    tour.go(.ask)
    try await waitForUI("the first question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the first demo answered", in: host.view, timeout: .seconds(15)) {
      tour.stepIndex == 1 && !fixture.chat.isBusy
    }
    XCTAssertTrue(fixture.chat.isTemporaryChat)
    XCTAssertEqual(fixture.chat.historySessions.map(\.id), before)
    tour.end()
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("a fresh chat", in: host.view) { !fixture.chat.isTemporaryChat }
    XCTAssertEqual(fixture.chat.historySessions.map(\.id), before, "Leaving the tour doesn't keep its chat")
  }

  /// A stop from Help starts once the sheet is gone, and leaving it returns to the chat and mode.
  @MainActor
  func testAStopFromHelpReturnsToTheOpenChatAndMode() async throws {
    let session = ChatSession(messages: [ChatMessage(role: .user, content: "Earlier")])
    let fixture = try await Fixture(test: self, sessions: [session])
    fixture.start.mode = .cloud
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    fixture.start.mode = .local
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    fixture.chat.selectSession(id: session.id)
    try await waitForUI("the chat in Cloud", in: host.view) { host.shows("Route ○ cloud") }

    func openHelp() async throws -> NSView {
      try await clickTestControl("Help", in: host.view)
      try await waitForUI("the Help sheet", in: host.view) { host.window.attachedSheet?.contentView != nil }
      host.window.attachedSheet?.makeKey()
      let sheet = try XCTUnwrap(host.window.attachedSheet?.contentView)
      try await waitForUI("the end of the list", in: sheet) {
        Self.scrollView(in: sheet).map { scroll in
          scroll.documentView?.scrollToVisible(NSRect(x: 0, y: (scroll.documentView?.bounds.height ?? 1) - 1, width: 1, height: 1))
        }
        return Host.marker("Show \(GuidedTour.Stop.newChat.title)", in: sheet) != nil
      }
      return sheet
    }
    var sheet = try await openHelp()
    var hadSheet: Bool?
    let watch = tour.$stop.sink { if $0 != nil, hadSheet == nil { hadSheet = host.window.attachedSheet != nil } }
    defer { watch.cancel() }
    try await clickTestControl("Show \(GuidedTour.Stop.newChat.title)", in: sheet)
    try await waitForUI("the stop", in: host.view, timeout: .seconds(5)) { tour.stop == .newChat }
    XCTAssertEqual(hadSheet, false, "The sheet is gone first")
    // The stop's own step opens a new chat, in the start mode.
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("the new chat", in: host.view) { fixture.chat.selectedSessionID != session.id && !host.shows("Route ○ cloud") }
    tour.requestFinish()
    try await waitForUI("the chat and mode from before", in: host.view) {
      tour.stop == nil && fixture.chat.selectedSessionID == session.id && host.shows("Route ○ cloud")
    }

    // ⌘N leaves another stop for a new chat instead.
    sheet = try await openHelp()
    try await clickTestControl("Show \(GuidedTour.Stop.files.title)", in: sheet)
    try await waitForUI("the files stop", in: host.view, timeout: .seconds(5)) { tour.stop == .files }
    NotificationCenter.default.post(name: .newChatRequested, object: nil)
    try await waitForUI("a new chat", in: host.view) { tour.stop == nil && fixture.chat.selectedSessionID != session.id }
  }

  private static func scrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView, scroll.documentView.map({ $0.bounds.height > scroll.bounds.height }) == true { return scroll }
    return view.subviews.lazy.compactMap(scrollView).first
  }

  /// The card sits in the rail right of the page; its button and Return each take a beat.
  @MainActor
  func testTourCardSitsInTheRailAndTakesReturnAndItsButton() async throws {
    let fixture = try await Fixture(test: self)
    let size = CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860)
    let host = Host(fixture, size: size, test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.ask)
    try await waitForUI("the first question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    let button = try XCTUnwrap(host.marker("Tour next"))
    let frame = button.convert(button.bounds, to: nil)
    XCTAssertGreaterThanOrEqual(frame.minX, size.width - GuidedTourPlacement.railWidth, "The card is in the rail")
    try await Task.sleep(for: .milliseconds(300))
    try await clickTestControl("Tour next", in: host.view)
    try await waitForUI("the button took the first step", in: host.view, timeout: .seconds(15)) {
      tour.stepIndex == 1 && tour.beat == .ready
    }
    try await Task.sleep(for: .milliseconds(300))
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("Return took the second step", in: host.view, timeout: .seconds(15)) {
      tour.stepIndex == 2 && tour.beat == .ready
    }
  }

  /// The tour's chat is a demo: its composer takes no typing and nothing in
  /// the window under the card takes a click, until the tour ends.
  @MainActor
  func testTourChatTakesNoTypingOrClicks() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.ask)
    try await waitForUI("the first question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    let typed = editor.string
    editor.insertText("!", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
    XCTAssertEqual(editor.string, typed, "Typing doesn't change the tour's question")
    XCTAssertFalse(composerAcceptsClicks(in: host.view), "The composer takes no clicks")
    // A click on New chat in the sidebar would leave the tour.
    try await clickTestControl("New chat", in: host.view)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(tour.stop, .ask, "The sidebar takes no clicks")
    // Nor do the window's shortcuts: ⇧⌘A, ⌘K, ⌃Tab and ⌃⌘S.
    let session = fixture.chat.selectedSessionID
    for name in [Notification.Name.fileModeRequested, .modePaletteRequested, .recentChatCycleRequested,
                 .sidebarToggleRequested] {
      NotificationCenter.default.post(name: name, object: nil)
    }
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(fixture.picker.count, 0, "⇧⌘A opens no file picker")
    XCTAssertFalse(host.shows("Menu item Cloud"), "⌘K opens no mode menu")
    XCTAssertEqual(fixture.chat.selectedSessionID, session, "⌃Tab opens no saved chat")
    XCTAssertTrue(host.shows("New chat"), "⌃⌘S keeps the sidebar")

    // The tour's reply can still be scrolled: the chat takes the pointer, its rows' buttons don't.
    tour.press()
    try await waitForUI("the first reply", in: host.view, timeout: .seconds(15)) {
      tour.stepIndex == 1 && tour.beat == .ready
    }
    let chat = try XCTUnwrap(Self.descendants(host.view).compactMap { $0 as? NSScrollView }
      .filter { !editor.isDescendant(of: $0) && !$0.isHiddenOrHasHiddenAncestor }
      .max { $0.bounds.width < $1.bounds.width })
    let center = chat.convert(NSPoint(x: chat.bounds.midX, y: chat.bounds.midY), to: host.view.superview)
    let hit = try XCTUnwrap(host.view.hitTest(center))
    XCTAssertTrue(hit === chat || hit.isDescendant(of: chat), "Scrolling reaches the chat")

    tour.requestFinish()
    try await waitForUI("the chat back", in: host.view) { !tour.isActive && composerAcceptsClicks(in: host.view) }
    editor.insertText("hi", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    XCTAssertEqual(fixture.screen.draft, "hi", "Typing works again after the tour")
  }

  private static func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { descendants($0) }
  }

  /// A stop with a target puts the card level with it, kept inside the window.
  func testTourStopsWithATargetSitLevelWithIt() {
    let container = CGSize(width: 1000 + GuidedTourPlacement.railWidth, height: 780)
    let height: CGFloat = 220
    for midY in [120.0, 400, 700] {
      let target = CGRect(x: 100, y: midY - 20, width: 200, height: 40)
      let placement = GuidedTourPlacement(target: target, container: container, cardHeight: height, railMinX: 1000)
      let cardMid = placement.cardOrigin.y + height / 2
      let lowest = container.height - GuidedTourPlacement.margin
      let expected = min(max(midY, GuidedTourPlacement.perchRoom + height / 2), lowest - height / 2)
      XCTAssertEqual(cardMid, expected, accuracy: 0.5, "target at \(midY)")
      XCTAssertEqual(placement.cardOrigin.x, 1000 + GuidedTourPlacement.margin)
    }
  }

  @MainActor
  func testTourMessagesStopAsksOnTheRealApprovalCard() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1280 + GuidedTourPlacement.railWidth, height: 860), test: self)
    let tour = GuidedTour.shared
    addTeardownBlock { @MainActor in tour.end() }
    tour.go(.messages)
    try await waitForUI("the first question typed", in: host.view, timeout: .seconds(10)) { tour.beat == .ready }
    tour.press()
    try await waitForUI("the second question typed", in: host.view, timeout: .seconds(15)) {
      tour.stepIndex == 1 && tour.beat == .ready
    }
    try await Task.sleep(for: .milliseconds(300))
    tour.press()
    try await waitForUI("the approval card, waiting", in: host.view, timeout: .seconds(10)) {
      host.shows("Send") && host.shows("Don't Send") && tour.currentStep?.kind == .approve && tour.beat == .ready
    }
    try await Task.sleep(for: .milliseconds(300))
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
    try await waitForUI("the reply once it's approved", in: host.view, timeout: .seconds(10)) {
      !host.shows("Don't Send") && tour.beat == .finished && !fixture.chat.isBusy
        && fixture.chat.presentationMessages.last?.content.hasPrefix("Sent to Sam") == true
    }
    XCTAssertEqual(fixture.engine.requestCount, 0, "The tour's reply is scripted")
  }

  // MARK: Tour

  // MARK: Character

  @MainActor
  func testCharacterFallsIntoTheMainPageAndListensErrsAndIdles() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.state == .idle
    }

    let editor = try XCTUnwrap(composerEditor(in: host.view))
    host.window.makeFirstResponder(editor)
    editor.insertText("What is", replacementRange: NSRange(location: 0, length: 0))
    try await waitForUI("the character listening", in: host.view) {
      character.state == .listening && character.attention == MainWindowCharacter.composerTarget
    }
    editor.insertText("", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    try await waitForUI("the character idle again", in: host.view) { character.state == .idle && character.attention == nil }

    try await clickTestControl("Routing mode: Cloud", in: host.view)
    try await waitForUI("the error state when Cloud can't run", in: host.view) { character.state == .error }
    try await clickTestControl("Routing mode: Local", in: host.view)
    try await waitForUI("idle with a local model", in: host.view) { character.state == .idle }

    fixture.setup.replay()
    try await waitForUI("the character on the welcome", in: host.view) {
      character.activeSlot == WelcomeSetup.CharacterSlot.hero.id
    }
    fixture.setup.finish(takeTour: false)
    try await waitForUI("the character back on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.state == .idle
        && composerEditor(in: host.view)?.isEditable == true
    }
  }

  @MainActor
  func testCharacterFallsFromTheWelcomeRatherThanJumping() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    fixture.setup.replay()
    try await waitForUI("the character settled on the welcome", in: host.view, timeout: .seconds(8)) {
      character.activeSlot == WelcomeSetup.CharacterSlot.hero.id && character.isPresent
        && character.model.slot?.size == WelcomeSetup.CharacterSlot.hero.size && !character.model.isFalling
        && character.model.velocity.dx.magnitude + character.model.velocity.dy.magnitude < 1
    }
    let start = character.model.position
    fixture.setup.finish(takeTour: false)
    // Sampled until it sets off for the main page, however slowly the machine
    // draws frames: a jump would already be there.
    let samples = try await sampleCharacter(character, in: host, for: .seconds(3)) { sample in
      sample.slot?.size == MainWindowCharacter.mainSlotSize
        && hypot(sample.position.x - start.x, sample.position.y - start.y) > 0.5
    }
    XCTAssertTrue(samples.allSatisfy(\.present), "The character stays drawn as the welcome leaves")
    let target = try XCTUnwrap(samples.last?.slot, "The character heads for the main page's slot")
    XCTAssertEqual(target.size, MainWindowCharacter.mainSlotSize)
    let last = try XCTUnwrap(samples.last)
    XCTAssertGreaterThan(hypot(last.position.x - target.center.x, last.position.y - target.center.y), 4,
                         "As it sets off from the welcome it's still on its way, not at \(target.center)")
    XCTAssertGreaterThan(samples.filter { hypot($0.position.x - start.x, $0.position.y - start.y) > 0.5 }.count, 0,
                         "It moves from where it was drawn")
    try await waitForUI("the character landing on the main page", in: host.view, timeout: .seconds(5)) {
      guard let slot = character.model.slot else { return false }
      return !character.model.isFalling
        && hypot(character.model.position.x - slot.center.x, character.model.position.y - slot.center.y) < 2
    }
  }

  @MainActor
  func testCharacterGlidesFromTheWelcomeHeroIntoTheStepHeader() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    fixture.setup.replay()
    try await waitForUI("the character settled on the welcome", in: host.view, timeout: .seconds(8)) {
      character.model.slot?.size == WelcomeSetup.CharacterSlot.hero.size && character.isPresent
        && character.model.velocity.dx.magnitude + character.model.velocity.dy.magnitude < 1
    }
    let start = character.model.position
    fixture.setup.advance()
    // Sampled until it sets off for the header, however slowly the machine draws frames.
    let samples = try await sampleCharacter(character, in: host, for: .seconds(3)) { sample in
      sample.slot?.size == WelcomeSetup.CharacterSlot.header.size
        && hypot(sample.position.x - start.x, sample.position.y - start.y) > 0.5
    }
    XCTAssertTrue(samples.allSatisfy(\.present), "The character stays drawn through the step change")
    let target = try XCTUnwrap(samples.last?.slot)
    XCTAssertEqual(target.size, WelcomeSetup.CharacterSlot.header.size)
    let last = try XCTUnwrap(samples.last)
    XCTAssertGreaterThan(hypot(last.position.x - target.center.x, last.position.y - target.center.y), 4,
                         "It glides into the header instead of appearing there")
    XCTAssertGreaterThan(samples.filter { hypot($0.position.x - start.x, $0.position.y - start.y) > 0.5 }.count, 0,
                         "It moves from where it was drawn")
  }

  @MainActor
  func testHiddenCharacterIgnoresKeysAndPointerMoves() async throws {
    let character = EnigmaCharacterController(seed: 2)
    // A frame with no slots: nothing is drawn, and the timeline comes to rest.
    _ = character.frame(at: 1, slots: [:], targets: ["field": CGPoint(x: 10, y: 10)], reduceMotion: false)
    try await waitForUI("the hidden character's timeline to rest") { character.activity == .rest }
    var publishes = 0
    let token = character.$activity.dropFirst().sink { _ in publishes += 1 }
    defer { token.cancel() }
    for index in 0..<10 {
      character.key(towards: "field")
      character.pointerMoved(to: CGPoint(x: CGFloat(index) * 7, y: 40))
      character.attention = index.isMultiple(of: 2) ? "field" : nil
    }
    await Task.yield()
    XCTAssertEqual(character.activity, .rest)
    XCTAssertEqual(publishes, 0, "Keys, pointer moves, and attention don't redraw a character that isn't drawn")
  }

  /// The keys beside a sidebar row are the ones Settings → Shortcuts has now.
  @MainActor
  func testSidebarRowsShowTheChosenShortcut() async throws {
    let store = ShortcutStore.shared, newChat = ShortcutAction.panel(.newChat)
    store.reset(newChat)
    defer { store.reset(newChat) }
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the sidebar", in: host.view) { host.shows("New chat") }
    func row() throws -> Data {
      let marker = try XCTUnwrap(Host.marker("New chat", in: host.view))
      let image = try XCTUnwrap(host.capture().cgImage), scale = CGFloat(image.width) / host.view.bounds.width
      var frame = marker.convert(marker.bounds, to: host.view)
      if !host.view.isFlipped { frame.origin.y = host.view.bounds.height - frame.maxY }
      let crop = frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
      return try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(image.cropping(to: crop))).representation(using: .png, properties: [:]))
    }
    let before = try row()
    store.set(.keys("j", [.control, .command], keyCode: 38), for: newChat)
    try await waitForUI("the new keys", in: host.view) { (try? row()).map { $0 != before } == true }
    store.reset(newChat)
    try await waitForUI("⌘N again", in: host.view) { (try? row()) == before }
  }

  @MainActor
  func testWithNothingSetUpTheMainPageAsksWhereToThink() async throws {
    let fixture = try await Fixture(test: self, model: nil)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the question, with the character standing on it", in: host.view) {
      host.shows("Asks Where should I think?") && host.shows("Choose a model…") && host.shows("Sign in…")
        && fixture.character.state == .asking && fixture.character.activeSlot == MainWindowCharacter.mainSlot
    }
    XCTAssertFalse(host.shows("Page status Choose a local model or connect Cloud to use Auto."), "Asked once")
    XCTAssertFalse(host.shows("Routing mode: Local"), "There is nothing to route to yet")
    let settings = expectation(forNotification: .settingsRequested, object: nil) {
      ($0.object as? SettingsView.SettingsDestination) == .cloud
    }
    try await clickTestControl("Sign in…", in: host.view)
    await fulfillment(of: [settings], timeout: 3)

    try await clickTestControl("Choose a model…", in: host.view)
    try await waitForUI("the model sheet, which recommends one", in: host.view) {
      fixture.advisor.isOnboardingPresented && host.window.attachedSheet != nil
    }
    XCTAssertFalse(host.window.attachedSheet is NSSavePanel, "Not a file picker: a new person has no model file")
    fixture.advisor.dismissOnboarding()
    try await waitForUI("the sheet to close", in: host.view) { host.window.attachedSheet == nil }
    XCTAssertNil(fixture.chat.installedModel, "Closing installs nothing")

    // **Sign in…** was pressed, but a model for this Mac was looked at since, so the mode stays.
    try fixture.cloud.saveAPIKey("test-key", for: .openAI)
    try await waitForUI("the modes", in: host.view) { host.shows("Routing mode: Local") }
    XCTAssertTrue(host.shows("Page status Choose a model to chat on this Mac."), "Still Local")
    XCTAssertEqual(fixture.cloud.preferredProvider, .chatGPT)
    // With a provider connected, only the mode that has no model says so.
    try await clickTestControl("Routing mode: Local", in: host.view)
    try await waitForUI("the missing-model status and its action", in: host.view) {
      !host.shows("Asks Where should I think?") && host.shows("Page status Choose a model to chat on this Mac.")
        && host.shows("Choose a model…")
    }
    XCTAssertEqual(fixture.character.state, .error, "No local model: the route can't run")
  }

  /// Connecting after **Sign in…** picks that provider, and moves only Local, which can't use it: to
  /// Auto, never to Cloud.
  @MainActor
  func testConnectingAfterSignInUsesThatProviderWithoutChoosingCloud() async throws {
    for mode in [ChatMode.local, .auto, .cloud] {
      let fixture = try await Fixture(test: self, model: nil)
      fixture.start.mode = mode
      let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
      try await waitForUI("the question", in: host.view) { host.shows("Sign in…") && host.shows("Asks Where should I think?") }
      try await clickTestControl("Sign in…", in: host.view)
      try fixture.cloud.saveAPIKey("test-key", for: .openAI)
      try await waitForUI("the provider in \(mode)", in: host.view) {
        fixture.cloud.preferredProvider == .openAI && !host.shows("Asks Where should I think?")
          && !host.shows("Page status Choose a model to chat on this Mac.")
      }
      // No model is chosen, so Auto has no route to show.
      XCTAssertEqual(host.shows("Route ○ cloud"), mode == .cloud, "\(mode)")
      XCTAssertFalse(host.shows("Route ● local"), "\(mode)")
    }
  }

  /// The smallest window still says what is missing, and how to fix it.
  @MainActor
  func testTheSmallestWindowStillOffersSetup() async throws {
    let fixture = try await Fixture(test: self, model: nil)
    let missing = "Route status Choose a model to chat on this Mac."
    let host = Host(fixture, size: PanelSizeStore.minimumSize, test: self)
    try await waitForUI("a way to choose a model", in: host.view) {
      host.shows("Choose a model…") && (host.shows("Asks Where should I think?") || host.shows(missing))
    }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    editor.insertText(String(repeating: "A longer question\n", count: 8), replacementRange: editor.selectedRange())
    try await waitForUI("the status over a tall composer", in: host.view) {
      host.shows(missing) && host.shows("Choose a model…")
        && !host.shows("Asks Where should I think?")
    }
  }

  func testTheSetupCardNamesTheDownloadOnlyWhenOneFits() {
    XCTAssertEqual(EnigmaSetupCard.local(download: nil), "Your questions stay here. Works offline.")
    XCTAssertEqual(EnigmaSetupCard.local(download: 3_200_000_000), "Your questions stay here. Works offline. One download, 3.2 GB.")
  }

  @MainActor
  func testAReplyEndingLeavesTheFieldBeingTypedInFocused() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "Hello there"
    try await waitForUI("Send enabled", in: host.view) { composerEditor(in: host.view)?.string == "Hello there" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("a running request", in: host.view) { fixture.chat.activeRequest != nil && host.shows("Stop response") }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    host.window.makeFirstResponder(editor)
    editor.insertText("Next question", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    try await waitForUI("the next draft", in: host.view) { fixture.screen.draft == "Next question" }
    editor.submit?()
    try await waitForUI("it queued", in: host.view) { !fixture.chat.messageQueue.isEmpty }
    let other = NSTextView(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    host.view.addSubview(other)
    try await waitForUI("the composer to let go", in: host.view) {
      host.window.makeFirstResponder(other)
      return host.window.firstResponder === other
    }
    // The binding follows the field on the next turn.
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertTrue(host.window.firstResponder === other)
    await fixture.chat.stopStreaming()?.value
    try await waitForUI("the reply ended", in: host.view) { !fixture.chat.isBusy && !host.shows("Stop response") }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(host.window.firstResponder === other, "Typing goes on in the field that had it")
    // Another window in front changes nothing: the chat's window keeps its own focus.
    host.window.resignKey()
    fixture.chat.sendQueuedMessageNow(id: try XCTUnwrap(fixture.chat.messageQueue.messages.first?.id))
    try await waitForUI("the queued message running", in: host.view) { fixture.engine.requestCount == 2 && fixture.chat.isBusy }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(host.window.firstResponder === other, "nor does the queued message starting")
  }

  @MainActor
  func testTheUploadsOffCardOpensTheScreenSettings() async throws {
    let fixture = try await Fixture(test: self)
    fixture.start.mode = .auto
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    await fixture.screen.attach(imageData: try ScreenCaptureTests.png())
    fixture.screen.updateDecision(.needsCloudPermission)
    let opened = expectation(forNotification: .settingsRequested, object: nil) {
      ($0.object as? SettingsView.SettingsDestination) == .screen
    }
    try await clickTestControl("Screen Settings", in: host.view)
    await fulfillment(of: [opened], timeout: 3)
  }

  @MainActor
  func testSendingOnlyACommandAsksForTheQuestion() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    fixture.screen.draft = "/think "
    try await waitForUI("Send enabled", in: host.view) { composerEditor(in: host.view)?.string == "/think " }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("what's missing", in: host.view) {
      fixture.chat.appleMessages.issue?.message == ComposerSubmission.needsPromptMessage
    }
    XCTAssertEqual(fixture.screen.draft, "/think ", "The draft stays")
    XCTAssertEqual(fixture.engine.requestCount, 0)
    fixture.screen.draft = "/think Why is the sky blue?"
    try await waitForUI("the question", in: host.view) { composerEditor(in: host.view)?.string == "/think Why is the sky blue?" }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the request", in: host.view) { fixture.engine.requestCount == 1 }
    XCTAssertNil(fixture.chat.appleMessages.issue, "The hint goes with the send it asked for")
  }

  @MainActor
  func testEscapeHidesThePanelWhateverHasFocus() async throws {
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Cats")])
    let view = NSHostingView(rootView: fixture.shell())
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults), contentView: view, reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    try await waitForUI("the composer", in: view) { composerEditor(in: view)?.isEditable == true }
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    // What a click can focus besides the composer: the reply's selectable text and the panel itself.
    func elsewhereViews() -> [NSView] {
      views(view).filter { $0.acceptsFirstResponder && ($0 as? NSTextView)?.isEditable != true && !($0 is NSScrollView || $0 is NSClipView) }
    }
    // macOS 26's selectable text takes no focus (CI lists only the composer and the panel), so there it's the panel alone.
    let expected = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)) ? 2 : 1
    try await waitForUI("the reply's selectable text and the panel (focusable: "
                        + "\(views(view).filter(\.acceptsFirstResponder).map { String(describing: type(of: $0)) }))", in: view) {
      elsewhereViews().count >= expected
    }
    let elsewhere = elsewhereViews()
    for target in elsewhere {
      controller.show()
      let window = try XCTUnwrap(view.window)
      XCTAssertTrue(window.makeFirstResponder(target))
      XCTAssertTrue(window.firstResponder === target)
      // Through the app, as a key press arrives, not straight to the panel's key handling.
      NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false, keyCode: 53)))
      XCTAssertFalse(controller.isVisible, "Escape hides the panel with \(type(of: target)) focused")
    }
  }

  @MainActor
  func testEscapeKeyPressClosesTheMenuAndCommandListBeforeHidingThePanel() async throws {
    let fixture = try await Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults), contentView: view, reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    try await waitForUI("the composer", in: view) { composerEditor(in: view)?.isEditable == true }
    func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
      try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }
    // Through the app, as a key press arrives, so the panel's sendEvent sees it first.
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("the mode palette", in: view) { Host.marker("Menu item Auto", in: view) != nil }
    NSApp.sendEvent(try key("\u{1b}", keyCode: 53, modifiers: []))
    XCTAssertTrue(controller.isVisible, "Escape closes the menu first")
    try await waitForUI("the menu to close", in: view) { Host.marker("Menu item Auto", in: view) == nil }
    let editor = try XCTUnwrap(composerEditor(in: view))
    XCTAssertTrue(window.makeFirstResponder(editor))
    editor.insertText("/", replacementRange: NSRange(location: 0, length: 0))
    try await waitForUI("the command list", in: view) { editor.completion?.commands.isEmpty == false }
    NSApp.sendEvent(try key("\u{1b}", keyCode: 53, modifiers: []))
    XCTAssertTrue(controller.isVisible, "Escape closes the command list first")
    XCTAssertEqual(editor.completion?.commands.isEmpty, true)
    NSApp.sendEvent(try key("\u{1b}", keyCode: 53, modifiers: []))
    XCTAssertFalse(controller.isVisible, "With nothing open, Escape hides the panel")
  }

  @MainActor
  func testEscapeClosesTheOpenMenuBeforeHidingThePanel() async throws {
    let fixture = try await Fixture(test: self)
    let view = NSHostingView(rootView: fixture.shell())
    let controller = SpotlightPanelController(sizeStore: PanelSizeStore(defaults: fixture.defaults), contentView: view, reduceMotion: { true })
    controller.show()
    addTeardownBlock { @MainActor in controller.hide(); view.window?.contentView = nil }
    let window = try XCTUnwrap(view.window)
    try await waitForUI("the composer", in: view) { composerEditor(in: view)?.isEditable == true }
    func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
      try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("the mode palette", in: view) { Host.marker("Menu item Auto", in: view) != nil }
    XCTAssertTrue(window.performKeyEquivalent(with: try key("\u{1b}", keyCode: 53, modifiers: [])))
    try await waitForUI("Escape closes only the menu (menu open: \(Host.marker("Menu item Auto", in: view) != nil), "
                        + "panel visible: \(controller.isVisible), first responder: \(String(describing: window.firstResponder)), "
                        + "key window: \(window.isKeyWindow), app active: \(NSApp.isActive), "
                        + "app's key window: \(String(describing: NSApp.keyWindow)))",
                        in: view) {
      Host.marker("Menu item Auto", in: view) == nil && window.firstResponder === composerEditor(in: view)
    }
    XCTAssertTrue(controller.isVisible, "The panel stays open")
    XCTAssertTrue(window.performKeyEquivalent(with: try key("\u{1b}", keyCode: 53, modifiers: [])))
    XCTAssertFalse(controller.isVisible, "With nothing open, Escape hides the panel as before")

    controller.show()
    XCTAssertTrue(window.performKeyEquivalent(with: try key("k", keyCode: 40, modifiers: .command)))
    try await waitForUI("the mode palette again", in: view) { Host.marker("Menu item Auto", in: view) != nil }
    controller.hide()
    controller.show()
    try await waitForUI("no stale menu after hiding the panel", in: view) {
      Host.marker("Menu item Auto", in: view) == nil && Host.marker("Mode and model", in: view) != nil
    }
  }

  @MainActor
  func testWhatsNewSitsTopRightWithOrWithoutTheSidebarAndGoesOnceOpened() async throws {
    let size = CGSize(width: 1000, height: 660)
    for sidebar in [true, false] {
      let label = sidebar ? "beside the sidebar" : "with the sidebar hidden"
      let fixture = try await Fixture(test: self)
      fixture.start.showsSidebar = sidebar
      let note = ReleaseNote(version: "0.11.0", markdown: "# Enigma 0.11.0\n\n- **Something new.** It works.")
      fixture.whatsNew = WhatsNew(version: "0.11.0", build: "4", notes: [note], defaults: fixture.defaults)
      let host = Host(fixture, size: size, test: self)
      try await waitForUI("What's new? \(label)", in: host.view) { host.shows("What's new") }
      XCTAssertEqual(host.shows("Show chat history"), !sidebar, "The bar has the sidebar's actions only without it")
      let button = try XCTUnwrap(host.marker("What's new"))
      let frame = host.view.convert(button.bounds, from: button)
      let top = host.view.isFlipped ? frame.minY : size.height - frame.maxY
      // Report a bug keeps the corner with the ghost button just left of it; What's new? comes and goes left of those.
      let bug = try XCTUnwrap(host.marker(ReportBugButton.title))
      let bugFrame = host.view.convert(bug.bounds, from: bug)
      let ghost = try XCTUnwrap(host.marker(TemporaryChatButton.markerName))
      let ghostFrame = host.view.convert(ghost.bounds, from: ghost)
      XCTAssertEqual(size.width - bugFrame.maxX, 12, accuracy: 2, "Report a bug at the right edge \(label): \(bugFrame)")
      XCTAssertEqual(bugFrame.minX - ghostFrame.maxX, 4, accuracy: 2, "The ghost just left of Report a bug \(label): \(ghostFrame)")
      XCTAssertEqual(ghostFrame.minX - frame.maxX, 4, accuracy: 2, "Just left of the ghost \(label): \(frame)")
      XCTAssertLessThan(top, EnigmaTopBar.height, "In the top bar \(label): \(frame)")
      if !sidebar {
        let settings = try XCTUnwrap(host.marker("Bar settings"))
        XCTAssertGreaterThan(frame.minX, host.view.convert(settings.bounds, from: settings).maxX, "Right of Settings")
      }

      try await clickTestControl("What's new", in: host.view)
      try await waitForUI("the notes \(label)", in: host.view) { host.window.attachedSheet?.contentView != nil }
      let sheetView = try XCTUnwrap(host.window.attachedSheet?.contentView)
      try await waitForUI("the 0.11.0 notes in the sheet", in: sheetView) {
        Host.marker("Release notes 0.11.0", in: sheetView) != nil
      }
      try await waitForUI("Opened once, it's gone \(label)", in: host.view) { !host.shows("What's new") }
      XCTAssertEqual(host.shows("Show chat history"), !sidebar, "The bar stays while the sidebar is hidden")
      XCTAssertEqual(fixture.defaults.string(forKey: WhatsNew.lastSeenBuildKey), "4")
      host.window.attachedSheet.map { host.window.endSheet($0) }
    }
  }

  /// Report a bug sits in the window's top-right corner and opens the form. Beside the sidebar
  /// it floats there while the chat column leaves the corner free; in a narrower window the
  /// top bar comes back to hold it, so it never covers a message. The tour hides it.
  @MainActor
  func testReportABugSitsInTheCornerClearOfTheChat() async throws {
    let wide = MainPageLayout.sidebarWidth(for: 1100) + 680 + 2 * ReportBugButton.cornerWidth + 20
    for (width, floats) in [(wide, true), (CGFloat(820), false)] {
      let size = CGSize(width: width, height: 660)
      let label = floats ? "floating at \(width)" : "in the bar at \(width)"
      let fixture = try await Fixture(test: self)
      fixture.start.showsSidebar = true
      let host = Host(fixture, size: size, test: self)
      try await waitForUI("Report a bug \(label)", in: host.view) { host.shows(ReportBugButton.title) }
      XCTAssertEqual(host.shows("Bar settings"), false, "The bar keeps only its slot beside the sidebar")
      let bug = try XCTUnwrap(host.marker(ReportBugButton.title))
      let frame = host.view.convert(bug.bounds, from: bug)
      let top = host.view.isFlipped ? frame.minY : size.height - frame.maxY
      XCTAssertEqual(size.width - frame.maxX, 12, accuracy: 2, "At the right edge \(label): \(frame)")
      XCTAssertLessThan(top, EnigmaTopBar.height, "In the top bar's row \(label): \(frame)")
      let mainWidth = width - MainPageLayout.sidebarWidth(for: width)
      let columnRight = width - (mainWidth - min(680, mainWidth - 48)) / 2
      XCTAssertEqual(host.shows("Floating report a bug"), floats, "Floating only with room \(label)")
      if floats { XCTAssertLessThanOrEqual(columnRight, frame.minX, "Clear of the chat column \(label)") }
      else { XCTAssertGreaterThan(columnRight, frame.minX, "The narrow case is the one that needs the bar") }

      let opened = XCTNSNotificationExpectation(name: .bugReportRequested)
      try await clickTestControl(ReportBugButton.title, in: host.view)
      await fulfillment(of: [opened], timeout: 2)

      let tour = GuidedTour.shared
      tour.go(.ask)
      try await waitForUI("hidden in the tour \(label)", in: host.view) { !host.shows(ReportBugButton.title) }
      tour.end()
    }
  }

  /// F10: the ghost button sits in the top-right corner beside the sidebar, floating or in the
  /// bar, and with the sidebar hidden. It starts a temporary chat, where the character wears its
  /// ghost sheet, and clicked again leaves it for an ordinary new chat.
  @MainActor
  func testGhostButtonTogglesATemporaryChatInTheCorner() async throws {
    let wide = MainPageLayout.sidebarWidth(for: 1100) + 680 + 2 * ReportBugButton.cornerWidth + 20
    for (width, sidebar) in [(wide, true), (CGFloat(820), true), (CGFloat(820), false)] {
      let label = "at \(width), sidebar \(sidebar)"
      let fixture = try await Fixture(test: self)
      fixture.start.showsSidebar = sidebar
      let host = Host(fixture, size: CGSize(width: width, height: 660), test: self)
      try await waitForUI("the ghost button \(label)", in: host.view) {
        host.shows(TemporaryChatButton.markerName) && composerAcceptsClicks(in: host.view)
      }
      XCTAssertNil(fixture.character.costume)

      try await clickTestControl(TemporaryChatButton.markerName, in: host.view)
      try await waitForUI("a temporary chat in its sheet \(label)", in: host.view) {
        fixture.chat.isTemporaryChat && fixture.character.costume == .ghost
          && host.shows("Window tag \(CompactPanelHints.temporaryTag)")
      }
      XCTAssertFalse(fixture.chat.isSelectionChat)

      try await clickTestControl(TemporaryChatButton.markerName, in: host.view)
      try await waitForUI("back to an ordinary chat \(label)", in: host.view) {
        !fixture.chat.isTemporaryChat && fixture.character.costume == nil
          && !host.shows("Window tag \(CompactPanelHints.temporaryTag)")
      }
    }
  }

  @MainActor
  func testComposerMenuOpensClearOfTheComposerBox() async throws {
    let fixture = try await Fixture(test: self)
    // Wide enough for the corner to float, with no top bar holding the page lower.
    let width = MainPageLayout.sidebarWidth(for: 1100) + 680 + 2 * ReportBugButton.cornerWidth + 20
    let host = Host(fixture, size: CGSize(width: width, height: 660), test: self)
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Auto") }
    let send = try XCTUnwrap(host.marker("Send message"))
    let menu = try XCTUnwrap(host.marker("Menu Mode and model"))
    let sendFrame = host.view.convert(send.bounds, from: send)
    let menuFrame = host.view.convert(menu.bounds, from: menu)
    let gap = host.view.isFlipped ? menuFrame.minY - sendFrame.maxY : sendFrame.minY - menuFrame.maxY
    // Send sits 9 pt above the box's bottom edge, and the menu opens 8 pt below the box.
    XCTAssertEqual(gap, 9 + EnigmaComposer.menuGap, accuracy: 1.5,
                   "The menu opens clear of the composer: \(menuFrame) vs \(sendFrame)")
  }

  @MainActor
  func testMenuOpensWhereItsRowsFitAndOtherwiseShowsItsScroller() {
    let container = CGSize(width: 800, height: 660)
    let composer = CGRect(x: 600, y: 320, width: 120, height: 60)
    XCTAssertFalse(EnigmaMenuPlacement(anchor: composer, container: container).opensUpward,
                   "Unmeasured, the menu opens below while there's 220 pt of room")
    let tall = EnigmaMenuPlacement(anchor: composer, container: container, contentHeight: 300)
    XCTAssertTrue(tall.opensUpward, "Measured rows that don't fit below open upward when there's more room")
    XCTAssertGreaterThanOrEqual(tall.maximumHeight, 300)
    XCTAssertEqual(EnigmaMenuPlacement(anchor: composer, container: container, contentHeight: 120).opensUpward, false)
  }

  @MainActor
  func testMenuThatDoesNotFitShowsThereIsMoreAndReachesItsLastRow() async throws {
    let fixture = try await Fixture(test: self)
    try fixture.credentials.setAPIKey("test-key", for: .gemini)
    let host = Host(fixture, size: CGSize(width: 1000, height: 320), test: self)
    try await clickTestControl("Routing mode: Auto", in: host.view)
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Auto") }
    try await waitForUI("a menu cut short saying there's more", in: host.view) { host.shows("Menu has more rows") }
    // The keyboard reaches the last model, up past the footer from the modes, scrolling it into view.
    try await waitForOpenMenuToTakeFocus(in: host.view)
    let window = host.window
    for _ in 0..<2 {
      for type: NSEvent.EventType in [.keyDown, .keyUp] {
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
          characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}", isARepeat: false, keyCode: 126)))
      }
    }
    try await waitForUI("the more-rows strip gone at the end", in: host.view) { !host.shows("Menu has more rows") }
  }

  // MARK: Character under menus

  @MainActor
  func testOpenMenuDrawsAboveTheCharacterAndTakesTheClickOnItsRow() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the character on the main page", in: host.view) {
      character.activeSlot == MainWindowCharacter.mainSlot && character.isPresent
    }
    try await waitForUI("the local route", in: host.view) { host.shows("Route ● local") }
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Cloud") }
    let row = frameFromTop(of: try XCTUnwrap(host.marker("Menu item Cloud")), in: host.view)
    let center = CGPoint(x: row.midX, y: row.midY)
    try await holdCharacter(character, at: center, in: host.view)
    let radius = character.model.bodyRadius
    XCTAssertEqual(try characterBodyPixels(host.capture(), around: center, bodyRadius: radius), 0,
                   "The menu's row draws over the character")

    try await clickTestControl("Menu item Cloud", in: host.view)
    try await waitForUI("the row picked, not the character", in: host.view) {
      host.shows("Route ○ cloud") && !host.shows("Menu item Cloud")
    }
    XCTAssertTrue(character.model.isDragging, "The click didn't reach the character")
    try await waitForUI("the character where the menu was", in: host.view) {
      (try? characterBodyPixels(host.capture(), around: center, bodyRadius: radius)) == 2
    }
  }

  @MainActor
  func testOpenMenuClosesWhenTheWelcomeDisablesTheWindow() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await clickTestControl("Mode and model", in: host.view)
    try await waitForUI("the open menu", in: host.view) { host.shows("Menu item Auto") }
    // As when Replay Welcome is chosen from the menu bar while the menu is open.
    fixture.setup.replay()
    try await waitForUI("the menu closed under the welcome", in: host.view) {
      fixture.setup.isPresented && !host.shows("Menu item Auto")
    }
  }

  @MainActor
  func testSlashCommandListHidesTheCharacterItCoversAndTakesTheClickOnItsRow() async throws {
    let fixture = try await Fixture(test: self)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    let character = fixture.character
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    try await clickTestControl("Commands", in: host.view)
    try await waitForUI("the command list", in: host.view) { editor.completion?.commands.isEmpty == false }
    let command = try XCTUnwrap(editor.completion?.commands.last)
    try await waitForUI("the command's row", in: host.view) { host.shows("Slash command \(command.token)") }
    let row = frameFromTop(of: try XCTUnwrap(host.marker("Slash command \(command.token)")), in: host.view)
    let center = CGPoint(x: row.midX, y: row.midY)
    try await holdCharacter(character, at: center, in: host.view)
    let radius = character.model.bodyRadius
    XCTAssertEqual(try characterBodyPixels(host.capture(), around: center, bodyRadius: radius), 0,
                   "The command list hides the character it covers")

    try await clickTestControl("Slash command \(command.token)", in: host.view)
    try await waitForUI("the command picked, not the character", in: host.view) {
      editor.string == command.token + " " && editor.completion?.commands.isEmpty == true
    }
    XCTAssertTrue(character.model.isDragging, "The click didn't reach the character")
    try await waitForUI("the character where the list was", in: host.view) {
      (try? characterBodyPixels(host.capture(), around: center, bodyRadius: radius)) == 2
    }
  }

  // MARK: Screenshots

  @MainActor
  func testScreenshots() async throws {
    let folder = try EnigmaSnapshot.directory()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let fixture = try await Fixture(test: self, sessions: [Fixture.savedSession("Quantizing a GGUF"),
                                                           Fixture.savedSession("Actor isolation in tests")])
    let size = CGSize(width: 1000, height: 660)
    let host = Host(fixture, size: size, test: self)
    if let start = fixture.chat.sessions.first(where: { $0.messages.isEmpty })?.id { fixture.chat.selectSession(id: start) }
    // As when the panel opens: the message field takes focus.
    NotificationCenter.default.post(name: .panelPresented, object: nil)

    try await snapshot("main-page", host, fixture) { host.shows("Example /screen") }
    try await clickTestControl("Hide chat history", in: host.view)
    try await snapshot("main-page-no-sidebar", host, fixture) { host.shows("Show chat history") }
    try await clickTestControl("Show chat history", in: host.view)

    let editor = try XCTUnwrap(composerEditor(in: host.view))
    try await clickTestControl("Commands", in: host.view)
    try await snapshot("composer-commands", host, fixture) { editor.completion?.commands.isEmpty == false }
    editor.completion?.dismiss()
    editor.insertText("", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))

    try await clickTestControl("Mode and model", in: host.view)
    try await snapshot("model-menu", host, fixture) { host.shows("Menu item Fixture 8B") }
    host.window.makeFirstResponder(editor)
    NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
    try await waitForUI("menu closed", in: host.view) { !host.shows("Menu item Auto") }

    try await clickTestControl("Routing mode: Auto", in: host.view)
    NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
    try await snapshot("mode-palette", host, fixture) { host.shows("Menu item Auto") && host.shows("Menu item Manage models…") }
    NotificationCenter.default.post(name: .modePaletteRequested, object: nil)
    try await waitForUI("palette closed", in: host.view) { !host.shows("Menu item Auto") }

    fixture.chat.selectSession(id: try XCTUnwrap(fixture.earlierSessionID))
    try await snapshot("conversation-docked", host, fixture) { !host.shows("Example /screen") && host.shows("Send message") }

    // A reply running, with two messages queued under it and the next one typed.
    fixture.chat.submit("And how small can it get before quality drops?")
    try await waitForUI("the reply running", in: host.view) { fixture.chat.activeRequest != nil }
    // The context ring before the model menu (F35).
    try await snapshot("conversation-context-ring", host, fixture) { host.shows("Context ring") }
    XCTAssertTrue(fixture.chat.queueMessage("Which quantization should I pick for 16 GB?"))
    XCTAssertTrue(fixture.chat.queueMessage("Compare Q4_K_M and Q5_K_M."))
    fixture.screen.draft = "And for 8 GB?"
    try await snapshot("conversation-queued", host, fixture) {
      host.shows("Queued message") && host.shows("Queue message") && editor.string == "And for 8 GB?"
    }
    fixture.chat.newChat()
    fixture.screen.draft = ""

    host.window.setContentSize(PanelSizeStore.minimumSize)
    try await snapshot("minimum-size", host, fixture) { host.shows("Send message") }

    let empty = try await Fixture(test: self, model: nil)
    let first = Host(empty, size: size, test: self)
    try await snapshot("nothing-set-up", first, empty) { first.shows("Asks Where should I think?") && first.shows("Example /screen") }

    try EnigmaSnapshot.save("help", size: KeyboardShortcutsHelpView.size) {
      KeyboardShortcutsHelpView()
    }
    let notes = ReleaseNote.load(from: ReleaseNote.bundledDirectory)
      .sorted { ReleaseNote.isNewer($0.version, than: $1.version) }.prefix(2)
    try EnigmaSnapshot.save("whats-new", size: WhatsNewView.size) {
      WhatsNewView(version: notes.first?.version ?? "", notes: Array(notes))
    }
    let actions = EnigmaTopBar.SidebarActions(show: {}, openHelp: {}, openSettings: {}, newChat: {})
    try EnigmaSnapshot.save("top-bar-whats-new", size: CGSize(width: 480, height: EnigmaTopBar.height * 2)) {
      VStack(spacing: 0) {
        EnigmaTopBar(sidebarActions: nil, whatsNew: (label: "What's new", open: {}))
        EnigmaTopBar(sidebarActions: actions, whatsNew: (label: "What's new", open: {}))
      }
    }
    try EnigmaSnapshot.save("top-bar-update-available", size: CGSize(width: 480, height: EnigmaTopBar.height * 2)) {
      VStack(spacing: 0) {
        EnigmaTopBar(sidebarActions: nil, whatsNew: nil, update: (PendingUpdate(version: "0.14.0", stage: .available), {}))
        EnigmaTopBar(sidebarActions: actions, whatsNew: (label: "What's new", open: {}),
                     update: (PendingUpdate(version: "0.14.0", stage: .readyToInstall), {}))
      }
    }
  }

  private struct CharacterSample {
    let present: Bool
    let position: CGPoint
    let slot: EnigmaCharacterModel.Slot?
  }

  /// The character in every frame drawn over `duration`, or until a frame is
  /// `done`, drawing the window as it goes.
  @MainActor
  private func sampleCharacter(_ character: EnigmaCharacterController, in host: Host, for duration: Duration,
                               until done: (CharacterSample) -> Bool = { _ in false }) async throws -> [CharacterSample] {
    // Every frame the stage computes is recorded, however late this loop
    // runs, so a slow machine can't skip the frames between start and end.
    character.recordFrames(true)
    defer { character.recordFrames(false) }
    let samples = [CharacterSample(present: character.isPresent, position: character.model.position,
                                   slot: character.model.slot)]
    func recorded() -> [CharacterSample] {
      samples + (character.recordedFrames ?? []).map { CharacterSample(present: $0.present, position: $0.position, slot: $0.slot) }
    }
    if done(samples[0]) { return samples }
    let end = ContinuousClock.now.advanced(by: duration)
    repeat {
      await Task.yield()
      host.view.layoutSubtreeIfNeeded()
      host.window.displayIfNeeded()
      let all = recorded()
      if let finish = all.firstIndex(where: done) { return Array(all[...finish]) }
      try await Task.sleep(for: .milliseconds(8))
    } while ContinuousClock.now < end
    return recorded()
  }

  /// Waits until the composer field and the `markers` have kept their frames
  /// for a moment, as once the window's transitions have finished.
  @MainActor
  private func waitForSettledLayout(in host: Host, _ label: String, markers: [String],
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
    var frames: [CGRect] = []
    var since = ContinuousClock.now
    try await waitForUI("the layout to settle at \(label): \(frames)", in: host.view, file: file, line: line) {
      let views = [composerEditor(in: host.view) as NSView?] + markers.map { host.marker($0) }
      let current = views.map { view in view.map { host.view.convert($0.bounds, from: $0) } ?? .null }
      if current != frames {
        frames = current
        since = .now
      }
      return since.duration(to: .now) >= .milliseconds(200)
    }
  }

  /// Saves the hosted window in Paper and Ink, switching the real appearance setting.
  @MainActor
  private func snapshot(_ name: String, _ host: Host, _ fixture: Fixture, until ready: () -> Bool) async throws {
    let folder = try EnigmaSnapshot.directory()
    for (appearance, palette) in [(EnigmaAppearance.paper, EnigmaPalette.paper), (.ink, .ink)] {
      fixture.appearance.appearance = appearance
      let probe = CGPoint(x: host.view.bounds.width - 6, y: host.view.bounds.height / 2)
      try await waitForUI("\(name) in \(appearance)", in: host.view) {
        ready() && (try? host.pixel(at: probe)).map { EnigmaSnapshot.matches($0, palette.background) } == true
      }
      // Let transitions (the dock, the header's fade) and the character settle.
      for _ in 0..<30 { try await Task.sleep(for: .milliseconds(30)); host.view.layoutSubtreeIfNeeded(); host.window.displayIfNeeded() }
      let image = try host.capture()
      let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
      try png.write(to: folder.appending(path: "\(name)-\(appearance.rawValue).png"))
    }
    fixture.appearance.appearance = .paper
  }

  private func assertPixel(_ image: NSBitmapImageRep, at point: CGPoint, is expected: EnigmaColor, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) throws {
    let color = try EnigmaSnapshot.pixel(image, at: point)
    XCTAssertTrue(EnigmaSnapshot.matches(color, expected), "\(message): \(color) at \(point)", file: file, line: line)
  }
}

// MARK: Fixture

extension EnigmaMainWindowTests {
  /// The main window with offline models: a local model whose replies wait
  /// until stopped, no cloud account, no Brave key, a file picker that returns
  /// a folder, and Paper. Nothing reads the installed app's settings.
  @MainActor
  final class Fixture {
    let defaults: UserDefaults
    let root: URL
    let engine: MainWindowTestEngine
    let chat: LocalChatViewModel
    let files: FileModeCoordinator
    let picker: MainWindowTestPicker
    let screen: ScreenComposerCoordinator
    let credentials = ScreenTestCredentialStore()
    let cloud: CloudSettingsModel
    let search: WebSearchSettings
    let advisor: LocalModelAdvisor
    let setup: WelcomeSetup
    let start: StartPreferences
    let appearance: EnigmaAppearancePreference
    let character = EnigmaCharacterController(seed: 6)
    /// The chat's /edit setting, isolated from the installed app's.
    let selectionEditing: SelectionEditingSettings
    /// Accessibility, allowed by default and never the Mac's real state. A
    /// test that needs it missing sets its own.
    var selectionAccess = SelectionAccessibilityAccess(checkTrust: { true }, prompt: {}, openSettings: { _ in })
    /// Reduce Motion, off by default and never the Mac's real setting, which
    /// GitHub's macOS runners turn on. A test that needs it on sets its own.
    var reduceMotion = false
    /// Animations, off by default so each change lands at once. A test that
    /// watches how something moves turns them on.
    var animates = false
    /// What's new?, never showing unless a test gives it notes.
    var whatsNew = WhatsNew(version: "", build: "", notes: [], defaults: nil)
    let updaterBackend = FakeUpdaterBackend()
    lazy var updater = AppUpdater(backend: updaterBackend)
    /// Text that Replace text would have pasted into another app.
    let pastes = MainWindowTestPastes()
    /// Where Replace text would paste, never the Mac's real selection: none
    /// until a test remembers one.
    let selectionContext = SelectionContextService()
    private(set) var earlierSessionID: UUID?

    static func savedSession(_ title: String) -> ChatSession {
      var session = ChatSession(title: title)
      session.append(ChatMessage(role: .user, content: "Tell me about \(title.lowercased())."))
      session.append(ChatMessage(role: .assistant, content: "Here is a short answer about \(title.lowercased())."))
      return session
    }

    init(test: XCTestCase, model: LocalModel? = LocalModel(id: "fixture", displayName: "Fixture 8B",
                                                           fileURL: URL(fileURLWithPath: "/tmp/enigma-main-fixture.gguf")),
         sessions: [ChatSession] = [], messagesAccess: (@Sendable () throws -> Void)? = nil,
         nativeToolsEnabled: Bool = false, toolInference: (any LocalToolInference)? = nil,
         searchKey: String? = nil, cloudProviders: CloudProviderRegistry = .live,
         capture: any ScreenCapturing = ScreenCaptureService()) async throws {
      screen = ScreenComposerCoordinator(captureService: capture)
      let name = "EnigmaMainWindowTests-\(UUID())"
      defaults = try XCTUnwrap(UserDefaults(suiteName: name))
      root = FileManager.default.temporaryDirectory.appending(path: name)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let folder = root.appending(path: "Project", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("Hello".utf8).write(to: folder.appending(path: "hello.txt"))
      defaults.set(true, forKey: WelcomeSetup.completedKey)
      defaults.set(true, forKey: "localModelOnboardingDismissed")
      defaults.set(ChatMode.local.rawValue, forKey: StartPreferences.modeKey)
      defaults.set(true, forKey: StartPreferences.sidebarKey)
      let store = ChatSessionStore(applicationSupportDirectory: root)
      if !sessions.isEmpty { try store.save(sessions) }
      earlierSessionID = sessions.first?.id
      engine = MainWindowTestEngine(model: model)
      picker = MainWindowTestPicker([folder])
      files = FileModeCoordinator(picker: picker, journalDirectory: root.appending(path: "Recovery"))
      selectionEditing = SelectionEditingSettings(defaults: defaults)
      let search = WebSearchSettings(credentials: MainWindowTestSearchCredentials(key: searchKey), defaults: defaults)
      self.search = search
      let chat = LocalChatViewModel(engine: engine, selectionEditingSettings: selectionEditing,
        replaceSelection: { [pastes] text, contextID, automatic in
          // The tour's selection takes the app's own path, into its pretend document.
          if contextID == TourScene.context.id {
            return await SelectionContextService.shared.replace(with: text, contextID: contextID, automatic: automatic)
          }
          pastes.texts.append(text)
          pastes.automatic.append(automatic)
          return true
        },
        files: files, appleMessages: MessagesCoordinator(defaults: defaults),
        toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: defaults)),
        messagesAccess: messagesAccess, fileInference: toolInference, visionEngine: engine,
        cloudProviders: cloudProviders, searchSettings: searchKey == nil ? nil : search, sessionStore: store, nativeToolsEnabled: nativeToolsEnabled)
      self.chat = chat
      await chat.refreshInstalledModel()
      cloud = CloudSettingsModel(credentialStore: credentials,
        catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(), cacheDirectory: root),
        preferences: CloudPreferencesStore(defaults: defaults), codexAvailable: { false },
        claudeCode: ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: root, executable: { nil })))
      advisor = LocalModelAdvisor(directory: root, modelsDirectory: root, defaults: defaults, trust: nil)
      setup = WelcomeSetup(defaults: defaults)
      start = StartPreferences(defaults: defaults)
      appearance = EnigmaAppearancePreference(defaults: defaults)
      // System would follow the appearance of the Mac the tests run on.
      appearance.appearance = .paper
      let root = root
      test.addTeardownBlock { @MainActor in
        await chat.stopStreaming()?.value
        await chat.sessionWriter.waitForPendingWrites()
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
      }
    }

    func shell() -> some View {
      AppShellView(cloudSettings: cloud,
        localChat: chat, screen: screen, modelAdvisor: advisor, searchSettings: search, startPreferences: start,
        welcomeSetup: setup, whatsNew: whatsNew, updater: updater, appearance: appearance, character: character,
        selectionAccess: selectionAccess, selectionContext: selectionContext)
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) })
        .enigmaTestReduceMotion(reduceMotion)
        .transaction { [animates] in if !animates { $0.disablesAnimations = true } }
    }
  }

  /// The shell in a borderless window that can become key, so clicks reach
  /// its SwiftUI controls.
  @MainActor
  final class Host {
    let view: NSView
    let window: NSWindow

    init(_ fixture: Fixture, size: CGSize, test: XCTestCase, root: AnyView? = nil) {
      view = NSHostingView(rootView: root ?? AnyView(fixture.shell()))
      window = MainWindowKeyableWindow(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.colorSpace = .sRGB
      window.backgroundColor = .clear
      window.isOpaque = false
      window.contentView = view
      window.orderFrontRegardless()
      window.makeKey()
      view.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      test.addTeardownBlock { @MainActor [window] in
        window.attachedSheet.map { window.endSheet($0) }
        window.orderOut(nil)
        window.contentView = nil
      }
    }

    static func marker(_ name: String, in view: NSView) -> NSView? {
      if view is TestControlMarker.Marker, view.identifier?.rawValue == name, !view.isHiddenOrHasHiddenAncestor,
         view.visibleRect.width > 1, view.visibleRect.height > 1 { return view }
      return view.subviews.lazy.compactMap { marker(name, in: $0) }.first
    }

    func marker(_ name: String) -> NSView? { Self.marker(name, in: view) }
    func shows(_ name: String) -> Bool { marker(name) != nil }

    func capture() throws -> NSBitmapImageRep { try EnigmaSnapshot.capture(view) }
    func pixel(at point: CGPoint) throws -> EnigmaColor { try EnigmaSnapshot.pixel(try capture(), at: point) }
  }
}

/// Records the tour's anchors as rectangles in the window.
private final class AnchorBox {
  var rects: [TourTarget: CGRect] = [:]
}

private struct AnchorProbe: View {
  let box: AnchorBox
  let rects: [TourTarget: CGRect]

  var body: some View {
    box.rects = rects
    return Color.clear.allowsHitTesting(false)
  }
}

/// A panel like the app's own, which can take key focus in a background test run.
private final class MainWindowKeyableWindow: NSPanel {
  override var canBecomeKey: Bool { true }
}

/// Records what the chat would paste over a selection, instead of pasting.
@MainActor
final class MainWindowTestPastes {
  var texts: [String] = []
  /// Whether each paste was an automatic /edit replacement.
  var automatic: [Bool] = []
}

final class MainWindowTestPicker: WorkspacePicking, @unchecked Sendable {
  var urls: [URL]?
  var count = 0
  private let lock = NSLock()
  private var holding = false
  /// The picker stays open, as a person choosing a folder keeps it, until cleared.
  var holds: Bool {
    get { lock.withLock { holding } }
    set { lock.withLock { holding = newValue } }
  }
  init(_ urls: [URL]?) { self.urls = urls }
  func pick() async -> [URL]? {
    count += 1
    while holds { try? await Task.sleep(for: .milliseconds(10)) }
    return urls
  }
}

/// Set once from any thread, as by a `@Sendable` test hook.
final class MainWindowTestFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false
  var isSet: Bool { lock.withLock { value } }
  func set() { lock.withLock { value = true } }
}

/// A local model whose replies wait until the request is stopped, unless a
/// test streams words into them with `send(_:)` and ends them with `finish`.
/// It also answers for a vision model's projector, the same way.
final class MainWindowTestEngine: LocalModelEngine, LocalVisionServing, @unchecked Sendable {
  private let model: LocalModel?
  private let lock = NSLock()
  private var requests = 0
  private var latest: LocalModelRequest?
  private var replies: [AsyncThrowingStream<String, Error>.Continuation] = []
  private var hasText = false

  private var withholds = false
  private var window = 4_096
  private var preparationGates: [UUID: CheckedContinuation<Void, Never>] = [:]
  private var holdsPreparation = false
  private var preparationFailure: (any Error)?

  init(model: LocalModel?) { self.model = model }

  var requestCount: Int { lock.withLock { requests } }
  /// The window preparation counts against (F35): a long chat that isn't meant to be summarized sets a larger one.
  var contextWindow: Int {
    get { lock.withLock { window } }
    set { lock.withLock { window = newValue } }
  }
  /// The engine reports no model, as when it's removed after the chat last
  /// looked: a question then fails while it's prepared, before it's accepted.
  var withholdsModel: Bool {
    get { lock.withLock { withholds } }
    set { lock.withLock { withholds = newValue } }
  }
  /// Preparation ends with this, so a question fails before it's accepted.
  var preparationError: (any Error)? {
    get { lock.withLock { preparationFailure } }
    set { lock.withLock { preparationFailure = newValue } }
  }
  /// Preparation waits until `releasePreparation()`, so a sent message stays pending.
  func holdPreparation() { lock.withLock { holdsPreparation = true } }
  func releasePreparation() {
    let gates = lock.withLock {
      holdsPreparation = false
      defer { preparationGates = [:] }
      return Array(preparationGates.values)
    }
    gates.forEach { $0.resume() }
  }
  var isHoldingPreparation: Bool { lock.withLock { !preparationGates.isEmpty } }

  func prepare(_ request: LocalModelRequest) async throws -> PreparedConversation {
    // Each held preparation has its own gate, and Stop releases it, so a
    // failing test can't leave a request suspended for teardown to wait on.
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let waits = lock.withLock {
          guard holdsPreparation, !Task.isCancelled else { return false }
          preparationGates[id] = continuation
          return true
        }
        if !waits { continuation.resume() }
      }
    } onCancel: {
      lock.withLock { preparationGates.removeValue(forKey: id) }?.resume()
    }
    try Task.checkCancellation()
    if let preparationError { throw preparationError }
    return try ChatContextPreparer.prepare(
      request.messages, budget: ContextBudget(contextWindow: contextWindow, outputTokens: request.maximumTokenCount, overheadTokens: 256),
      countTokens: { $0.reduce(0) { $0 + $1.content.utf8.count + 32 } })
  }

  /// The latest request's messages, as the model received them.
  var lastRequest: LocalModelRequest? { lock.withLock { latest } }

  func install(_ model: LocalModel) async throws {}
  func installedModel() async -> LocalModel? { withholdsModel ? nil : model }
  func installedModels() async -> [LocalModel] { model.map { [$0] } ?? [] }
  func selectModel(id: String) async throws {}
  func download(_ model: LocalModelDescriptor,
                progress: @escaping @Sendable (ModelDownloadProgress) async -> Void) async throws -> LocalModel {
    throw LocalInferenceError.invalidModelFile
  }
  func stream(_ request: LocalModelRequest) -> AsyncThrowingStream<String, Error> {
    lock.withLock { requests += 1; latest = request; hasText = false }
    return AsyncThrowingStream { continuation in self.lock.withLock { self.replies.append(continuation) } }
  }

  func prepare(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) async throws -> PreparedConversation {
    try await prepare(LocalModelRequest(messages: messages))
  }
  func stream(messages: [ChatMessage], image: PreparedScreenImage?, model: LocalModel) -> AsyncThrowingStream<String, Error> {
    stream(LocalModelRequest(messages: messages))
  }

  /// Streams `text` into the latest reply.
  func send(_ text: String) {
    _ = lock.withLock { hasText = true; return replies.last }?.yield(text)
  }

  /// Ends the latest reply, or fails it with `error`. A reply that got no text says "Done.":
  /// an empty one is an error.
  func finish(throwing error: Error? = nil) {
    let (reply, isEmpty) = lock.withLock { (replies.last, !hasText) }
    if error == nil, isEmpty { reply?.yield("Done.") }
    reply?.finish(throwing: error)
  }
  func unload() async {}
}

private struct MainWindowTestSearchCredentials: WebSearchCredentialStore {
  var key: String?
  func apiKey() throws -> String? { key }
  func setAPIKey(_ value: String) throws {}
  func removeAPIKey() throws {}
}

// F32 CP4: the shell sends flagged routes to submitNative and shows no recognized chips there.
extension EnigmaMainWindowTests {
  @MainActor
  func testFlaggedLocalSendsGoThroughTheNativeToolLoop() async throws {
    let inference = NativeScriptedInference(steps: [.text("Native answer."), .text("Native Messages answer.")])
    let fixture = try await Fixture(test: self, model: NativeToolRequestTests.flaggedModel, messagesAccess: {},
                                    nativeToolsEnabled: true, toolInference: inference, searchKey: "test-key")
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    XCTAssertTrue(fixture.search.canSearchAutomatically, "A draft like this one shows a search chip on other models")
    XCTAssertTrue(ComposerIntent.resolve(.init(draft: "What's the latest news today?", searchesAutomatically: true)).search)
    fixture.screen.draft = "What's the latest news today?"
    try await waitForUI("the draft", in: host.view) { editor.string == "What's the latest news today?" }
    var warms = await inference.warms
    for _ in 0..<200 where warms.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
      warms = await inference.warms
    }
    XCTAssertEqual(warms.count, 1, "Typing warmed the local model")
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the native reply", in: host.view) {
      fixture.chat.activeRequest == nil && fixture.chat.messages.last?.content == "Native answer."
    }
    var required = await inference.requiredTools
    XCTAssertEqual(required, [nil], "No recognized search chip, so nothing is forced")
    XCTAssertEqual(fixture.engine.requestCount, 0, "Today's plain path never ran")
    try await waitForUI("the chat free again", in: host.view) { !fixture.chat.isBusy }

    // The queue sends through the shell's own routing, as a message typed during a reply would.
    XCTAssertTrue(fixture.chat.queueMessage("/messages who texted me?"))
    try await waitForUI("the native Messages reply; state \(fixture.chat.state), messages \(fixture.chat.messages.map(\.content))",
                        in: host.view) {
      fixture.chat.activeRequest == nil && fixture.chat.messages.last?.content == "Native Messages answer."
    }
    required = await inference.requiredTools
    XCTAssertEqual(required.count, 2)
    let requests = await inference.requests
    XCTAssertTrue(requests.last?.tools.contains("get_messages") == true)
    XCTAssertTrue(requests.last?.messages.first?.content?.contains(AssistantToolbox.typedMessagesInstruction) == true)
  }

  @MainActor
  func testFlaggedMessagesTypedInTheFieldGoThroughTheGatedToolLoop() async throws {
    let inference = NativeScriptedInference(steps: [.text("Native Messages answer.")])
    let fixture = try await Fixture(test: self, model: NativeToolRequestTests.flaggedModel, messagesAccess: {},
                                    nativeToolsEnabled: true, toolInference: inference)
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    let editor = try XCTUnwrap(composerEditor(in: host.view))
    fixture.screen.draft = "/messages who texted me?"
    try await waitForUI("the draft", in: host.view) { editor.string.contains("who texted me?") }
    try await clickTestControl("Send message", in: host.view)
    try await waitForUI("the native Messages reply; state \(fixture.chat.state), messages \(fixture.chat.messages.map(\.content))",
                        in: host.view) {
      fixture.chat.activeRequest == nil && fixture.chat.messages.last?.content == "Native Messages answer."
    }
    let requests = await inference.requests
    XCTAssertEqual(requests.count, 1)
    XCTAssertTrue(requests.last?.tools.contains("get_messages") == true)
    XCTAssertTrue(requests.last?.messages.first?.content?.contains(AssistantToolbox.typedMessagesInstruction) == true)
    XCTAssertEqual(fixture.engine.requestCount, 0, "Today's ungated Messages loop never ran")
  }
}

// F35 CP3: the summary marker in the chat, and /compact.
extension EnigmaMainWindowTests {
  private static let markerName = "Chat footnote " + ConversationTranscript.summaryMarkerText

  /// `turns` exchanges; each message is `bytes` long.
  private static func chatSession(turns: Int, bytes: Int = 20) -> ChatSession {
    var session = ChatSession(title: "Chat")
    for turn in 0..<turns {
      session.append(ChatMessage(role: .user, content: "Question \(turn) " + String(repeating: "q", count: max(0, bytes - 11))))
      session.append(ChatMessage(role: .assistant, content: "Answer \(turn) " + String(repeating: "a", count: max(0, bytes - 9))))
    }
    return session
  }

  @MainActor
  private func openChat(_ session: ChatSession) async throws -> (Fixture, Host, SlashCommandTextView) {
    let fixture = try await Fixture(test: self, sessions: [session])
    let host = Host(fixture, size: CGSize(width: 1000, height: 660), test: self)
    fixture.chat.selectSession(id: session.id)
    try await waitForUI("the composer", in: host.view) { composerEditor(in: host.view)?.isEditable == true }
    return (fixture, host, try XCTUnwrap(composerEditor(in: host.view)))
  }

  @MainActor
  private func send(_ text: String, in host: Host, editor: SlashCommandTextView, fixture: Fixture) async throws {
    editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    try await waitForUI("the draft", in: host.view) { fixture.screen.draft == text }
    editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: host.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
      isARepeat: false, keyCode: 36)))
  }

  /// Answers the engine's next stream with `text`, once `count` streams have started.
  @MainActor
  private func answer(_ text: String, request count: Int, fixture: Fixture, host: Host) async throws {
    try await waitForUI("stream \(count)", in: host.view) { fixture.engine.requestCount == count }
    fixture.engine.send(text)
    fixture.engine.finish()
  }

  @MainActor
  func testMarkerAppearsAfterSummarizedMessages() async throws {
    var session = Self.chatSession(turns: 4)
    let through = session.messages[3]
    session.summary = ChatSummary(text: "Notes.", throughMessageID: through.id, createdAt: .now)
    let transcript = ConversationTranscript(messages: session.messages, activity: nil, isResponding: false,
                                            summarizedThrough: through.id)
    let index = try XCTUnwrap(transcript.rows.firstIndex { if case .summaryMarker = $0 { true } else { false } })
    XCTAssertEqual(transcript.rows[index - 1].id, through.id, "Right after the last summarized message")
    XCTAssertEqual(transcript.rows.count, session.messages.count + 1)
    XCTAssertFalse(Set(transcript.rows.map(\.id)).count < transcript.rows.count, "Row ids stay unique")

    let (_, host, _) = try await openChat(session)
    try await waitForUI("the marker", in: host.view) { host.shows(Self.markerName) }
  }

  @MainActor
  func testMarkerReplacesOmittedNotice() async throws {
    // Six turns of 800 bytes are past the fixture's 3,328 tokens of input (a byte a token).
    let (fixture, host, editor) = try await openChat(Self.chatSession(turns: 6, bytes: 400))
    XCTAssertFalse(host.shows(Self.markerName))
    try await send("Next question", in: host, editor: editor, fixture: fixture)
    // The turns don't fit one summary request here, so they're summarized in chunks, then answered.
    var chunks = 0
    while true {
      try await waitForUI("stream \(chunks + 1)", in: host.view) { fixture.engine.requestCount == chunks + 1 }
      guard fixture.engine.lastRequest?.messages.first?.content.hasPrefix(ChatCompactor.instruction) == true else { break }
      chunks += 1
      fixture.engine.send("Notes \(chunks).")
      fixture.engine.finish()
    }
    fixture.engine.send("Reply.")
    fixture.engine.finish()
    try await waitForUI("the reply", in: host.view) { fixture.chat.activeRequest == nil && fixture.chat.messages.last?.content == "Reply." }
    XCTAssertGreaterThan(chunks, 1)
    XCTAssertTrue(fixture.engine.lastRequest?.messages.first?.content.hasPrefix(ChatCompactor.summaryPrefix) == true)
    XCTAssertEqual(fixture.chat.selectedSession?.summary?.text, "Notes \(chunks).")
    XCTAssertNil(fixture.chat.contextNotice, "Summarized turns aren't reported as omitted")
    try await waitForUI("the marker", in: host.view) { host.shows(Self.markerName) }
  }

  @MainActor
  func testRingShowsInComposerAfterASend() async throws {
    let (fixture, host, editor) = try await openChat(Self.chatSession(turns: 1))
    XCTAssertFalse(host.shows("Context ring"), "Nothing measured yet")
    try await send("Next question", in: host, editor: editor, fixture: fixture)
    try await answer("Reply.", request: 1, fixture: fixture, host: host)
    try await waitForUI("the reply", in: host.view) { fixture.chat.activeRequest == nil }
    XCTAssertNotNil(fixture.chat.contextUsage)
    try await waitForUI("the ring", in: host.view) { host.shows("Context ring") }
    // A new chat's empty page has nothing to measure.
    fixture.chat.newChat()
    try await waitForUI("the ring hides", in: host.view) { !host.shows("Context ring") }
  }

  @MainActor
  func testDroppedTurnsStillShowNotice() async throws {
    let (fixture, host, editor) = try await openChat(Self.chatSession(turns: 6, bytes: 400))
    try await send("Next question", in: host, editor: editor, fixture: fixture)
    try await answer("", request: 1, fixture: fixture, host: host)  // An empty summary is unusable.
    try await answer("Reply.", request: 2, fixture: fixture, host: host)
    try await waitForUI("the reply", in: host.view) { fixture.chat.activeRequest == nil && fixture.chat.messages.last?.content == "Reply." }
    XCTAssertNotNil(fixture.chat.contextNotice, "The last-resort drop keeps its notice")
    XCTAssertNil(fixture.chat.selectedSession?.summary)
    XCTAssertFalse(host.shows(Self.markerName))
  }

  @MainActor
  func testCompactCommandSummarizes() async throws {
    let session = Self.chatSession(turns: 4)
    let (fixture, host, editor) = try await openChat(session)
    // After the command list, which takes the first Return, closes.
    try await send("/compact ", in: host, editor: editor, fixture: fixture)
    try await waitForUI("summarizing", in: host.view) {
      fixture.chat.activity?.status == "Summarizing earlier messages…" && fixture.engine.requestCount == 1
        && host.shows("Route status Summarizing earlier messages… · on this Mac")
    }
    XCTAssertTrue(host.shows("Reply meta"), "The last reply isn't the one being written")
    XCTAssertEqual(fixture.screen.draft, "", "The command is used up")
    let request = try XCTUnwrap(fixture.engine.lastRequest)
    XCTAssertEqual(request.messages.count, 1)
    XCTAssertTrue(request.messages[0].content.hasPrefix(ChatCompactor.instruction))
    XCTAssertFalse(request.messages[0].content.contains("/compact"), "The command isn't sent to the model")
    fixture.engine.send("Notes.")
    fixture.engine.finish()
    try await waitForUI("the marker", in: host.view) { fixture.chat.activeRequest == nil && host.shows(Self.markerName) }
    XCTAssertEqual(fixture.chat.selectedSession?.summary?.throughMessageID, session.messages.last?.id, "Every turn")
    XCTAssertEqual(fixture.chat.messages.count, session.messages.count, "Nothing was sent as a message")
    XCTAssertNil(fixture.chat.contextNotice)
  }

  @MainActor
  func testCompactCommandWithNoTurnsSaysNothingToSummarize() async throws {
    let (fixture, host, editor) = try await openChat(Self.chatSession(turns: 0))
    // After the command list, which takes the first Return, closes.
    try await send("/compact ", in: host, editor: editor, fixture: fixture)
    try await waitForUI("the note", in: host.view) { fixture.chat.contextNotice == "Nothing to summarize yet." }
    XCTAssertEqual(fixture.engine.requestCount, 0)
    XCTAssertNil(fixture.chat.selectedSession?.summary)
  }

  @MainActor
  func testCompactIsListedWithDescription() {
    XCTAssertEqual(SlashCommand.compact.description, "Summarize earlier messages to free up context")
    XCTAssertEqual(SlashCommand.completion(in: "/com", selection: NSRange(location: 4, length: 0))?.commands, [.compact])
    XCTAssertNil(SlashCommand.completion(in: "hi /com", selection: NSRange(location: 7, length: 0)),
                 "Offered only on its own")
    XCTAssertEqual(SlashCommand.tokens(in: " /compact ").map(\.command), [.compact])
    XCTAssertTrue(SlashCommand.tokens(in: "/compact this chat").isEmpty, "With other text it isn't a command")
    XCTAssertEqual(ComposerSubmission.plan(.init(draft: "/compact"), canSubmit: true), .compact)
    XCTAssertEqual(ComposerSubmission.plan(.init(draft: "/compact this chat"), canSubmit: true),
                   .chat(prompt: "/compact this chat", searchEnabled: false))
    let example = SlashCommandExample.example(for: .compact)
    XCTAssertNil(example.argument, "The example line is just /compact")
    XCTAssertTrue(SlashCommandExample.order.contains(.compact))
  }
}

@MainActor
private struct DraftTestCapture: ScreenCapturing {
  func capture() async throws -> NSImage? {
    let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    return context?.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: 64, height: 64)) }
  }

  func captureDesktop() async throws -> NSImage? { try await capture() }
}
