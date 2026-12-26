import XCTest
@testable import Enigma

/// The states of the cloud's settings, sign-ins and plan programs that used to be able to disagree
/// (docs/superpowers/plans/2026-12-26-implicit-state-machines).
@MainActor
final class CloudStateMachineTests: XCTestCase {
  private func settings(_ credentials: any CloudCredentialStore = ScreenTestCredentialStore(keys: [.openAI: "key", .gemini: "key"]),
                        provider: CloudProviderID = .openAI, preferences: CloudPreferencesStore? = nil,
                        codex: CodexSubscriptionClient? = nil, claudeCode: ClaudeCodeSubscriptionClient? = nil,
                        center: NotificationCenter = NotificationCenter(),
                        answer: @escaping ScreenTestTransport.DataHandler = { _ in throw URLError(.notConnectedToInternet) },
                        checkFreeModel: CloudSettingsModel.FreeModelCheck? = nil)
    -> CloudSettingsModel {
    let store = preferences ?? CloudPreferencesStore(defaults: scratchDefaults())
    if preferences == nil { store.setPreferredProvider(provider) }
    let codex = codex ?? CodexSubscriptionClient(transport: PlanTransport())
    let claudeCode = claudeCode ?? ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: scratchPath(), executable: { nil }))
    return CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: ScreenTestTransport(dataHandler: answer),
                                 cacheDirectory: scratchPath(), codex: codex, claudeCode: claudeCode),
      preferences: store, codex: codex, codexAvailable: { true }, claudeCode: claudeCode,
      claudeCodeSignInPollInterval: .milliseconds(20), notificationCenter: center, checkFreeModel: checkFreeModel)
  }

  private nonisolated static func list(_ ids: String...) -> CloudDataResponse {
    CloudDataResponse(data: Data(#"{"data":[\#(ids.map { #"{"id":"\#($0)"}"# }.joined(separator: ","))]}"#.utf8), statusCode: 200)
  }

  private func program(_ script: String, in folder: URL? = nil, named name: String = "claude") throws -> URL {
    let url = try (folder ?? scratchFolder()).appending(path: name)
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
  }

  private func claude(_ program: URL) throws -> ClaudeCodeSubscriptionClient {
    ClaudeCodeSubscriptionClient(runtime: ClaudeCodeRuntime(directory: try scratchFolder(), executable: { program }))
  }

  // MARK: Model list (F6-01)

  func testChoosingAnotherProviderEndsTheLoad() async throws {
    let asked = LockedBox(false), answer = AsyncStream<Void>.makeStream()
    let settings = settings { _ in
      asked.update { $0 = true }
      for await _ in answer.stream { break }
      return Self.list("gpt-5.6-luna")
    }
    let load = Task { await settings.discoverModels(forceRefresh: true) }
    try await waitUntil { asked.value }
    XCTAssertTrue(settings.isDiscovering)
    settings.preferredProvider = .free
    XCTAssertFalse(settings.isDiscovering, "Free models load nothing")
    answer.continuation.finish()
    await load.value
    XCTAssertFalse(settings.models.contains { $0.id == "gpt-5.6-luna" })
  }

  func testAReplacedKeyLoadsItsModels() async throws {
    let settings = settings { _ in Self.list("gpt-5.6-luna") }
    var key = "another"
    XCTAssertNil(CloudSettingsForm.saveAPIKey(&key, for: .openAI, in: settings))
    try await waitUntil("the new key's models") { settings.models.map(\.id) == ["gpt-5.6-luna"] }
  }

  func testADailyRefreshOvertakenByANewKeySaysNothing() async throws {
    let asked = LockedBox(false), answer = AsyncStream<Void>.makeStream()
    let settings = settings { _ in
      asked.update { $0 = true }
      for await _ in answer.stream { break }
      return Self.list("gpt-5.6-luna")
    }
    let refresh = Task { await settings.refreshModelsQuietly(for: .openAI) }
    try await waitUntil { asked.value }
    try settings.saveAPIKey("another", for: .openAI)
    await settings.loadCachedModels()
    answer.continuation.finish()
    _ = await refresh.value
    XCTAssertNil(settings.modelDiscoveryNotice, "The new key's list was never asked for")
  }

  func testTheListKeepsWhatIsOnScreen() {
    let old = [CloudModel(id: "old", displayName: "Old", provider: .openAI)], new = [CloudModel(id: "new", displayName: "New", provider: .openAI)]
    let load = UUID()
    var list = CloudModelList.notLoaded
    list.startLoading(load)
    XCTAssertEqual(list, .loading(load, showing: nil))
    list.fill(from: old)
    XCTAssertEqual(list, .loading(load, showing: old), "The saved list doesn't end the load")
    list = .failed("Offline", showing: [])
    XCTAssertFalse(list.hasLoaded)
    list.fill(from: old)
    XCTAssertEqual(list, .failed("Offline", showing: old), "Nor the error")
    list.refresh(with: new)
    XCTAssertEqual(list, .loaded(new))
  }

  // MARK: Plans (F6-02 to F6-05)

  func testAnOlderVersionReadsARefusedSignInAsSignedOut() {
    let defaults = scratchDefaults(), key = "aiSpotlight.cloud.signedIn.chatgpt-codex"
    let preferences = CloudPreferencesStore(defaults: defaults)
    defaults.set(true, forKey: key)
    XCTAssertTrue(preferences.isSignedIn(to: .chatGPT))
    XCTAssertFalse(preferences.isSignInRefused(by: .chatGPT))
    preferences.setSignInRefused(by: .chatGPT)
    XCTAssertTrue(preferences.isSignInRefused(by: .chatGPT))
    XCTAssertFalse(defaults.bool(forKey: key))
    preferences.setIsSignedIn(true, to: .chatGPT)
    XCTAssertFalse(preferences.isSignInRefused(by: .chatGPT))
  }

  func testOnlyADifferentAccountIsAChange() {
    let one = CodexAccount(email: "one@example.com", plan: "plus"), two = CodexAccount(email: "two@example.com", plan: "plus")
    typealias Plan = PlanAccount<CodexAccount>
    XCTAssertFalse(Plan.signedIn(one).isAnotherAccount(than: .remembered))
    XCTAssertFalse(Plan.signedIn(one).isAnotherAccount(than: .signedIn(one)))
    XCTAssertTrue(Plan.signedIn(two).isAnotherAccount(than: .signedIn(one)))
    XCTAssertTrue(Plan.notSignedIn.isAnotherAccount(than: .remembered))
  }

  func testAReplacedCheckHasNoSay() {
    let first = UUID(), second = UUID()
    var check = SignInCheckProgress.running(first)
    check.forgetResult()
    XCTAssertTrue(check.isRunning, "Only a result goes")
    check = .running(second)
    check.finish(first, with: .notSignedIn)
    XCTAssertEqual(check, .running(second))
    check.finish(second, with: .notSignedIn)
    XCTAssertEqual(check.result, .notSignedIn)
  }

  func testAWaitKeepsItsLastProblem() {
    var signIn = ClaudeCodeSignIn.waiting(installs: true)
    signIn.note("No plan")
    XCTAssertEqual(signIn, .waiting(installs: true, problem: "No plan"))
    signIn.stopWaiting(failure: "Not finished")
    XCTAssertEqual(signIn, .failed("No plan"))
    signIn = .waiting(installs: false)
    signIn.stopWaiting()
    XCTAssertEqual(signIn, .idle)
  }

  func testSignOutWorksWhileTheModelsLoadAfterSigningIn() async throws {
    let transport = PlanTransport(holds: "model/list")
    let settings = settings(provider: .openAI, codex: CodexSubscriptionClient(transport: transport))
    settings.signInWithChatGPT { _ in true }
    try await waitUntil { settings.hasCloudAccess(for: .chatGPT) }
    await transport.waitUntilHeld()
    await settings.signOutOfChatGPT()
    XCTAssertFalse(settings.hasCloudAccess(for: .chatGPT))
    await transport.release()
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(settings.models.isEmpty, "The list was the account's that was signed out of")
  }

  func testACheckFromBeforeTheSignInHasNoSay() async throws {
    let transport = PlanTransport(holds: "account/read", failsWhenReleased: true)
    let settings = settings(codex: CodexSubscriptionClient(transport: transport))
    let check = Task { await settings.refreshChatGPTAccount() }
    await transport.waitUntilHeld()
    settings.signInWithChatGPT { _ in true }
    try await waitUntil { settings.chatGPTAccount != nil && !settings.isSigningIn }
    await transport.release()
    _ = await check.value
    XCTAssertNil(settings.accountError)
    XCTAssertNotNil(settings.chatGPTAccount)
  }

  func testARefusedSignInIsStillRefusedAfterARelaunch() async throws {
    let preferences = CloudPreferencesStore(defaults: scratchDefaults()), center = NotificationCenter()
    let first = settings(preferences: preferences, center: center)
    await first.refreshChatGPTAccount()
    XCTAssertTrue(first.hasCloudAccess(for: .chatGPT))
    center.post(name: .chatGPTSignInEnded, object: ContinuousClock.now)
    let relaunched = settings(preferences: preferences)
    XCTAssertFalse(relaunched.hasCloudAccess(for: .chatGPT))
    await relaunched.refreshChatGPTAccount()
    XCTAssertFalse(relaunched.hasCloudAccess(for: .chatGPT), "Codex goes on naming the refused account")
    relaunched.signInWithChatGPT { _ in true }
    try await waitUntil { relaunched.hasCloudAccess(for: .chatGPT) }
    let again = settings(preferences: preferences)
    XCTAssertTrue(again.hasCloudAccess(for: .chatGPT))
  }

  func testAChosenFileIsSavedOnlyOnceItAnswered() async throws {
    let preferences = CloudPreferencesStore(defaults: scratchDefaults())
    let folder = try scratchFolder(), started = folder.appending(path: "started"), go = folder.appending(path: "go")
    let chosen = try program("""
      : > '\(started.path)'
      while [ ! -e '\(go.path)' ]; do /bin/sleep 0.05; done
      echo '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com"}'
      """, in: folder)
    let settings = settings(preferences: preferences, claudeCode: try claude(chosen))
    let choice = Task { await settings.chooseClaudeCode(at: chosen) }
    try await waitUntil { FileManager.default.fileExists(atPath: started.path) }
    XCTAssertNil(preferences.chosenClaudeCodePath(), "Quitting now keeps the choice from before")
    try Data().write(to: go)
    let accepted = await choice.value
    XCTAssertTrue(accepted)
    XCTAssertEqual(preferences.chosenClaudeCodePath(), chosen.path)
  }

  // MARK: Keys (F6-06)

  func testAKeyDeletedElsewhereTakesItsTestResultAlong() async throws {
    let credentials = ScreenTestCredentialStore(keys: [.openAI: "key"]), center = NotificationCenter()
    let settings = settings(credentials, center: center) { _ in Self.list("gpt-5.6-luna") }
    await settings.testConnection(to: .openAI)
    XCTAssertEqual(settings.connectionState(for: .openAI), .connected(1))
    center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(settings.connectionState(for: .openAI), .connected(1), "The key is still there")
    try credentials.removeAPIKey(for: .openAI)
    center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(settings.connectionState(for: .openAI), .idle)
  }

  // MARK: Chosen model (F6-08, F8-12)

  func testAModelPickedFromTheMenuIsNoLongerTyped() async {
    let settings = settings { _ in Self.list("gpt-6-luna", "gpt-5.6-luna") }
    settings.useTypedModel("gpt-5.6-luna")
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-5.6-luna", "Typed, so it stays")
    settings.chooseModel("gpt-5.6-luna", from: .openAI)
    await settings.discoverModels(forceRefresh: true)
    XCTAssertEqual(settings.preferredModelID, "gpt-6-luna", "Picked, so it follows the newest")
  }

  func testShowingClaudesDefaultChoosesNothing() {
    let preferences = CloudPreferencesStore(defaults: scratchDefaults())
    preferences.setPreferredProvider(.openAI)
    let settings = settings(preferences: preferences)
    settings.preferredProvider = .claudeCode
    XCTAssertEqual(settings.preferredModelID, ClaudeCodeSubscriptionClient.defaultModelID)
    XCTAssertNil(preferences.chosenModel(for: .claudeCode))
    settings.chooseModel("sonnet", from: .claudeCode)
    XCTAssertEqual(preferences.chosenModel(for: .claudeCode), "sonnet", "Picking it does")
  }

  func testAProvenModelIsNotGivenUpForOneBadRequest() async {
    let store = CloudPreferencesStore(defaults: scratchDefaults())
    func models(_ ids: String...) -> [CloudModel] { ids.map { CloudModel(id: $0, displayName: $0, provider: .openAI) } }
    store.setPreferredModel("gpt-5.6-luna", for: .openAI)
    store.followNewest(for: .openAI, in: models("gpt-7-luna"))
    store.undoMove(for: .openAI, to: "gpt-7-luna")
    store.followNewest(for: .openAI, in: models("gpt-7-luna", "gpt-6-luna"))
    store.confirmMove(for: .openAI, to: "gpt-6-luna")
    let provider = NewestModelProvider.wrapping(BadRequestProvider(), for: .openAI, preferences: store)
    let request = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "Hi")], route: .cloud(.openAI, modelID: "gpt-6-luna"))
    do { for try await _ in provider.stream(request) {} } catch {
      XCTAssertEqual(error as? CloudProviderError, .requestFailed(statusCode: 400, message: "Bad"))
    }
    XCTAssertEqual(store.chosenModel(for: .openAI), "gpt-6-luna")
  }

  func testAModelChangedElsewhereLeavesAnIDBeingTyped() {
    func text(_ typed: String, isTyping: Bool) -> String { CloudModelRows.fieldText(typed, isTyping: isTyping, from: "old", to: "new") }
    XCTAssertEqual(text("gpt-", isTyping: true), "gpt-")
    XCTAssertEqual(text("old", isTyping: true), "new", "Nothing was typed yet, and leaving the field must not choose the old model")
    XCTAssertEqual(text("", isTyping: false), "new")
  }

  // MARK: Free models and the model menu (F6-09, F6-10)

  func testTheFreeModelInUseIsOfferedThroughoutTheDailyCheck() async throws {
    let before = FreeModelCatalog.quick
    defer { FreeModelCatalog.quick = before }
    FreeModelCatalog.quick = ["flash": "gemini-4-flash"]
    let listed = ["gemini-4-flash", "gemini-3.6-flash", "gemini-4-flash-lite", "gemini-3.5-flash-lite"]
    let list = try JSONSerialization.data(withJSONObject: ["models": listed.map {
      ["name": "models/\($0)", "supportedGenerationMethods": ["generateContent"]] }])
    let preferences = CloudPreferencesStore(defaults: scratchDefaults())
    preferences.setPreferredProvider(.free)
    preferences.setPreferredModel("gemini-4-flash", for: .free)
    preferences.freeModelsBefore = ["gemini-4-flash": "gemini-3.6-flash"]
    let second = LockedBox(false), answer = AsyncStream<Void>.makeStream()
    let settings = settings(preferences: preferences, answer: { _ in CloudDataResponse(data: list, statusCode: 200) }, checkFreeModel: { model in
      guard model == "gemini-4-flash-lite" else { return false }
      second.update { $0 = true }
      for await _ in answer.stream { break }
      return false
    })
    await settings.refreshModelsQuietly(for: .gemini)
    let check = Task { await settings.checkFreeModels() }
    try await waitUntil { second.value }
    XCTAssertTrue(FreeModelCatalog.ranked.contains(settings.preferredModelID), "A message sent now still works")
    answer.continuation.finish()
    await check.value
    XCTAssertEqual(settings.preferredModelID, "gemini-3.6-flash")
    XCTAssertEqual(FreeModelCatalog.quick, [:])
  }

  func testTheMenuLeavesOutAProviderSignedOutOf() async throws {
    let settings = settings()
    await settings.refreshChatGPTAccount()
    await settings.refreshModelsQuietly(for: .chatGPT)
    await settings.loadPickerModels()
    XCTAssertTrue(settings.pickerModels.contains { $0.0 == .chatGPT })
    await settings.signOutOfChatGPT()
    XCTAssertFalse(settings.pickerModels.contains { $0.0 == .chatGPT })
  }

  // MARK: The provider's own search (F6-20, X3-05)

  func testAnAreaNobodyWasAskedAboutIsNotDeclined() async throws {
    let permissions = ToolPermissionCoordinator(store: ToolGrantStore(defaults: scratchDefaults()))
    let austin = ApproximateLocation(latitude: 30.27, longitude: -97.74, area: "Austin, TX", city: "Austin", region: "TX", countryCode: "US")
    let access = ProviderSearchAccess(enabledProviders: [.openAI], toolPermissions: permissions,
                                      locationProvider: NativeLocation(.success(austin)))
    let route = Route.cloud(.openAI, modelID: "model"), chat = UUID()
    let destination = try XCTUnwrap(ToolDestination(route: route))
    let other = Task { await permissions.authorize(.providerSearchAfterMessages(provider: .openAI), destination: destination, session: UUID()) }
    try await waitUntil { permissions.pending != nil }
    let answer = try await access.providerSearchLocation(for: "Coffee shops near me", route: route, destination: destination, sessionID: chat)
    XCTAssertNil(answer.location)
    XCTAssertFalse(answer.declined, "Another card was open, so this one never showed")
    XCTAssertFalse(access.isLocationDeclined(route: route, sessionID: chat))
    other.cancel()
    _ = await other.value
  }

  func testAnotherAccountMaySearchAgain() async throws {
    let settings = settings(center: .default)
    let access = ProviderSearchAccess(enabledProviders: [.chatGPT, .claudeCode],
      toolPermissions: ToolPermissionCoordinator(store: ToolGrantStore(defaults: scratchDefaults())), locationProvider: nil)
    let chatGPT = Route.cloud(.chatGPT, modelID: "model"), claude = Route.cloud(.claudeCode, modelID: "sonnet")
    await settings.refreshChatGPTAccount()
    access.markUnavailable(.chatGPT, modelID: "model")
    access.markUnavailable(.claudeCode, modelID: "sonnet")
    await settings.refreshChatGPTAccount()
    XCTAssertFalse(access.providerSearchAllowed(route: chatGPT), "The same account")
    await settings.signOutOfChatGPT()
    XCTAssertTrue(access.providerSearchAllowed(route: chatGPT))
    XCTAssertFalse(access.providerSearchAllowed(route: claude), "Only the provider whose account changed")
  }

  // MARK: Codex (F8-01, F8-05)

  /// Something Codex started can hold its output open after it has ended.
  func testARequestStartsCodexAgainWhenItHasEnded() async throws {
    let codex = try program("""
      while IFS= read -r line; do
        id=${line#*'"id":'}; id=${id%%[!0-9]*}
        case "$line" in
          *'"method":"initialize"'*) echo '{"id":'$id',"result":{}}' ;;
          *'"method":"end"'*) /bin/sleep 20 & echo '{"id":'$id',"result":{}}'; exit 0 ;;
          *'"id":'*) echo '{"id":'$id',"result":{"ok":true}}' ;;
        esac
      done
      """, named: "codex")
    let server = CodexAppServer(configuration: .init(directory: try scratchFolder()), executable: { codex }, requestTimeout: .seconds(5))
    addTeardownBlock { await server.disconnect() }
    _ = try await server.request("end", params: .object([:]))
    try await Task.sleep(for: .milliseconds(300))
    let result = try await server.request("account/read", params: .object([:]))
    XCTAssertEqual(result["ok"].bool, true)
  }

  func testATurnThatLostCodexIsNotTidiedUpOnTheNextOne() async throws {
    let transport = PlanTransport(failsTurn: .disconnected)
    let client = CodexSubscriptionClient(transport: transport)
    let request = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "Hi")], route: .cloud(.chatGPT, modelID: "model"))
    do {
      for try await _ in client.stream(request) {}
      XCTFail("Codex was lost")
    } catch { XCTAssertEqual(error as? CodexError, .disconnected) }
    try await Task.sleep(for: .milliseconds(200))
    let asked = await transport.methods
    XCTAssertEqual(asked.last, "turn/start", "A request now would only start another Codex")
  }

  func testASignOutEndsWhatRunsAndSaysWhy() async throws {
    let codex = try program("""
      while IFS= read -r line; do
        id=${line#*'"id":'}; id=${id%%[!0-9]*}
        case "$line" in *'"method":"initialize"'*) echo '{"id":'$id',"result":{}}' ;; esac
      done
      """, named: "codex")
    let server = CodexAppServer(configuration: .init(directory: try scratchFolder()), executable: { codex }, requestTimeout: .seconds(10))
    let reply = try await server.notifications()
    let request = Task { try await server.request("turn/start", params: .object([:])) }
    try await Task.sleep(for: .milliseconds(200))
    await server.disconnect(with: .signedOut)
    do { _ = try await request.value; XCTFail("Codex never answers") } catch { XCTAssertEqual(error as? CodexError, .signedOut) }
    do { for try await _ in reply.stream {}; XCTFail("It was signed out") } catch { XCTAssertEqual(error as? CodexError, .signedOut) }
  }

  func testOnlySigningOutSaysSo() async throws {
    let said = LockedBox<[Bool]>()
    let client = CodexSubscriptionClient(transport: PlanTransport(), authenticationChanged: { said.append($0) })
    _ = try await client.signIn { _ in true }
    try await client.signOut()
    XCTAssertEqual(said.values, [true, false])
  }

  func testAReplyEndedBySigningOutSaysSo() {
    let failure = ReplyFailure(CodexError.signedOut, context: .init(route: .cloud(.chatGPT, modelID: "model"), hasText: true))
    XCTAssertEqual(failure.sentence, "You signed out of ChatGPT.")
    XCTAssertFalse(failure.isProblem)
    XCTAssertEqual(failure.answers, [.onThisMac, .openSettings])
  }

  // MARK: Claude Code's sign-in and the permissions (F6-05, F6-26)

  func testClaudeCodeSayingItIsSignedOutCounts() async throws {
    let folder = try scratchFolder(), signedOut = folder.appending(path: "signed-out")
    let program = try program("""
      if [ "$1" = auth ]; then
        [ -e '\(signedOut.path)' ] && echo '{"loggedIn":false}' || echo '{"loggedIn":true,"authMethod":"claude.ai"}'
      else
        echo '{"type":"result","subtype":"error","is_error":true,"result":"Not logged in"}'
      fi
      """, in: folder)
    let center = NotificationCenter()
    let runtime = ClaudeCodeRuntime(directory: try scratchFolder(), executable: { program })
    let client = ClaudeCodeSubscriptionClient(runtime: runtime, signInEnded: { center.post(name: .claudeCodeSignInEnded, object: $0) })
    let settings = settings(claudeCode: client, center: center)
    await settings.refreshClaudeCodeAccount()
    XCTAssertTrue(settings.hasCloudAccess(for: .claudeCode))
    let request = ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "Hi")], route: .cloud(.claudeCode, modelID: "sonnet"))
    do { for try await _ in client.stream(request) {}; XCTFail("It isn't signed in") } catch {
      XCTAssertEqual(error as? ClaudeCodeError, .notSignedIn)
    }
    try await waitUntil("Settings to offer Sign in") { !settings.hasCloudAccess(for: .claudeCode) }
    await settings.refreshClaudeCodeAccount()
    XCTAssertTrue(settings.hasCloudAccess(for: .claudeCode), "Its own answer counts again")
    try Data().write(to: signedOut)
    await settings.refreshClaudeCodeAccount()
    XCTAssertFalse(settings.hasCloudAccess(for: .claudeCode))
  }

  func testScreenRecordingIsNotTurnedOnTwice() {
    var granted: Set<MacPermission> = []
    let permissions = MacPermissionState { $0 == .automation ? nil : granted.contains($0) }
    XCTAssertEqual(permissions.status(.automation), .unknown)
    for permission in MacPermission.allCases { permissions.hasAsked(permission) }
    permissions.refresh()
    XCTAssertEqual(permissions.status(.screenRecording), .needsReopen)
    XCTAssertEqual(permissions.status(.fullDiskAccess), .waiting)
    XCTAssertEqual(permissions.nextStep(.screenRecording), MacPermission.screenRecording.nextStep)
    XCTAssertEqual(permissions.status(.automation), .unknown)
    granted = [.screenRecording, .fullDiskAccess]
    permissions.refresh()
    XCTAssertEqual(permissions.status(.screenRecording), .on)
    granted = []
    permissions.refresh()
    XCTAssertEqual(permissions.status(.fullDiskAccess), .off, "Switched off since")
    XCTAssertNil(permissions.nextStep(.fullDiskAccess))
  }

  // MARK: Helper programs (F8-08, F8-09)

  func testAProgramThatHasNotEndedHasNoEnding() throws {
    let helper = HelperProcess()
    let status: Int32? = helper.terminationStatus
    XCTAssertNil(status, "Not a clean exit")
  }

  /// `claude auth status` can leave an updater running that holds its error output.
  func testAnAnswerCountsWhileAChildHoldsTheErrorOutput() async throws {
    let client = try claude(try program("""
      /bin/sleep 20 >/dev/null &
      echo '{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com"}'
      """))
    let account = try await client.account()
    XCTAssertEqual(account?.email, "person@example.com")
  }

  func testAnotherCopysPromptFilesStay() throws {
    let runtime = ClaudeCodeRuntime(directory: try scratchFolder())
    let folder = runtime.directory.appending(path: "prompts")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copy = HelperProcess()
    copy.executableURL = URL(filePath: "/bin/sleep")
    copy.arguments = ["30"]
    try copy.run()
    defer { copy.terminate() }
    // No program has the second number.
    let running = "\(copy.processIdentifier)-running.txt", ended = "99999999-ended.txt", own = "\(getpid())-own.txt"
    for name in [running, ended, own] { try Data("prompt".utf8).write(to: folder.appending(path: name)) }
    runtime.removePromptFiles()
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [running])
  }
}

/// Refuses what is sent to the newer model; the older one answers.
private struct BadRequestProvider: ChatProvider {
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    AsyncThrowingStream {
      guard request.route.modelID == "gpt-6-luna" else { $0.yield(.token("Hello")); $0.finish(); return }
      $0.finish(throwing: CloudProviderError.requestFailed(statusCode: 400, message: "Bad"))
    }
  }
}

/// A signed-in Codex with one model. It can hold one request until released, or fail a turn.
private actor PlanTransport: CodexRPCTransport {
  private let holds: String?
  private let failsWhenReleased: Bool
  private let failsTurn: CodexError?
  private var held: CheckedContinuation<Void, Never>?
  private var hasHeld = false
  private var isSignedIn = true
  private var observers: [AsyncThrowingStream<CodexNotification, Error>.Continuation] = []
  private(set) var methods: [String] = []

  init(holds: String? = nil, failsWhenReleased: Bool = false, failsTurn: CodexError? = nil) {
    self.holds = holds
    self.failsWhenReleased = failsWhenReleased
    self.failsTurn = failsTurn
  }

  func waitUntilHeld() async { while held == nil { try? await Task.sleep(for: .milliseconds(5)) } }
  func release() { held?.resume(); held = nil }

  func request(_ method: String, params: CodexValue) async throws -> CodexValue {
    methods.append(method)
    if method == holds, !hasHeld {
      hasHeld = true
      await withCheckedContinuation { held = $0 }
      if failsWhenReleased { throw CodexError.timedOut }
    }
    switch method {
    case "account/read":
      return .object(["account": isSignedIn ? .object(["type": .string("chatgpt"), "email": .string("person@example.com")]) : .null])
    case "account/logout": isSignedIn = false; return .object([:])
    case "account/login/start":
      isSignedIn = true
      for observer in observers {
        observer.yield(CodexNotification(method: "account/login/completed", params: .object(["loginId": .string("one"), "success": .bool(true)])))
      }
      return .object(["type": .string("chatgpt"), "loginId": .string("one"), "authUrl": .string("https://auth.openai.com/x")])
    case "model/list":
      return .object(["data": .array([.object(["model": .string("model"), "displayName": .string("Model")])]), "nextCursor": .null])
    case "thread/start": return .object(["thread": .object(["id": .string("thread")])])
    case "turn/start":
      if let failsTurn { for observer in observers { observer.finish(throwing: failsTurn) } }
      return .object(["turn": .object(["id": .string("turn")])])
    default: return .object([:])
    }
  }

  func notifications() -> CodexNotificationSubscription {
    let stream = AsyncThrowingStream<CodexNotification, Error> { observers.append($0) }
    return CodexNotificationSubscription(stream: stream, cancel: {})
  }

  func setFileHandler(threadID: String, handler: CodexServerRequestHandler?) {}
}
