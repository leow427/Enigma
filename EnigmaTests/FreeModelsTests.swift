import Foundation
import os
import SwiftUI
import XCTest
@testable import Enigma

final class FreeModelsTests: XCTestCase {
  // synthetic until Task 7 captures a real body
  private let perDay = #"{"error":{"code":429,"status":"RESOURCE_EXHAUSTED","message":"Quota exceeded","details":[{"@type":"type.googleapis.com/google.rpc.QuotaFailure","violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]},{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"3600s"}]}}"#
  private var perMinute: String {
    perDay.replacingOccurrences(of: "PerDay", with: "PerMinute").replacingOccurrences(of: "3600s", with: "21s")
  }
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  // MARK: - Task 1: usage errors

  /// Google resets daily limits at midnight Pacific time, whatever `retryDelay` says.
  func testPerDayQuotaIsExhaustedUntilMidnightPacific() throws {
    let format = ISO8601DateFormatter()
    for (now, reset) in [("2026-12-22T20:15:00Z", "2026-12-23T08:00:00Z"), // PST
                         ("2026-12-22T07:59:59Z", "2026-12-22T08:00:00Z"),
                         ("2026-12-22T08:00:00Z", "2026-12-23T08:00:00Z"),
                         ("2026-07-01T20:15:00Z", "2026-07-02T07:00:00Z"), // PDT
                         ("2026-03-08T12:00:00Z", "2026-03-09T07:00:00Z"), // the clocks go forward that day
                         ("2026-11-01T07:30:00Z", "2026-11-02T08:00:00Z")] { // and back
      for body in [perDay, perDay.replacingOccurrences(of: "3600s", with: "1s")] {
        XCTAssertEqual(cloudHTTPError(provider: .gemini, statusCode: 429, data: Data(body.utf8), now: try XCTUnwrap(format.date(from: now))),
                       .quotaExhausted(.gemini, resetsAt: try XCTUnwrap(format.date(from: reset))), now)
      }
    }
  }

  func testPerMinuteQuotaStaysRateLimited() {
    XCTAssertEqual(cloudHTTPError(provider: .gemini, statusCode: 429, data: Data(perMinute.utf8), now: now),
                   .rateLimited(.gemini))
  }

  func testUnparsable429StaysRateLimited() {
    XCTAssertEqual(cloudHTTPError(provider: .gemini, statusCode: 429, data: Data("<html>".utf8), now: now),
                   .rateLimited(.gemini))
  }

  func testQuotaExhaustedMessageNamesResetTime() {
    let message = CloudProviderError.quotaExhausted(.gemini, resetsAt: now).errorDescription!
    XCTAssertTrue(message.contains(now.formatted(date: .omitted, time: .shortened)), message)
  }

  // MARK: - Task 2: notice

  func testNoticeIsKeptOnTheActivity() {
    var activity = AssistantActivity(id: UUID())
    activity.apply(.notice("Switched to Apple's cloud model"))
    activity.apply(.phase(.generating))
    XCTAssertEqual(activity.notice, "Switched to Apple's cloud model")
  }

  func testNoticeArrivingAfterTheReplyEndedIsStillShown() {
    var activity = AssistantActivity(id: UUID())
    activity.apply(.phase(.completed))
    activity.apply(.notice("Answered on this Mac."))
    XCTAssertEqual(activity.notice, "Answered on this Mac.")
  }

  // MARK: - Task 3: the Free models provider

  func testRankingAndAvailability() {
    XCTAssertEqual(FreeModelCatalog.ranked, ["gemini-3.6-flash", "apple-pcc", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
    XCTAssertEqual(FreeModelCatalog.displayName("gemini-3.5-flash-lite"), "Gemini 3.5 Flash-Lite")
    XCTAssertEqual(FreeModelCatalog.available(hasGeminiKey: true, appleAvailable: false).map(\.id),
                   ["gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
    XCTAssertEqual(FreeModelCatalog.available(hasGeminiKey: false, appleAvailable: true).map(\.id), ["apple-pcc"])
    XCTAssertTrue(FreeModelCatalog.available(hasGeminiKey: true, appleAvailable: true).allSatisfy { $0.provider == .free })
  }

  // MARK: - The newest free version (owner, 2026-12-21)

  @MainActor
  func testANewerFreeModelIsUsedWhileItAnswersQuickly() async throws {
    let before = FreeModelCatalog.quick
    defer { FreeModelCatalog.quick = before }
    let defaults = scratchDefaults(), root = scratchPath()
    let preferences = CloudPreferencesStore(defaults: defaults)
    preferences.setPreferredProvider(.free)
    preferences.setPreferredModel("gemini-3.6-flash", for: .free)
    let listed = ["gemini-4-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-4-flash-preview", "gemini-5-pro"]
    let list = try JSONSerialization.data(withJSONObject: ["models": listed.map {
      ["name": "models/\($0)", "supportedGenerationMethods": ["generateContent"]] }])
    let transport = ListTransport(statusCode: 200, body: String(decoding: list, as: UTF8.self))
    let credentials = ScreenTestCredentialStore()
    try credentials.setAPIKey("fixture-key", for: .gemini)
    let catalog = CloudModelCatalog(credentialStore: credentials, transport: transport, cacheDirectory: root)
    let answers = QuickAnswers([true, true, nil, false])
    let settings = CloudSettingsModel(credentialStore: credentials, catalog: catalog, preferences: preferences,
                                      codexAvailable: { false }, checkFreeModel: { answers.next($0) })
    await settings.checkFreeModels()
    XCTAssertEqual(answers.asked, [], "Nothing is tried before Gemini's list is known")
    await settings.refreshModelsQuietly(for: .gemini)

    let day: TimeInterval = 24 * 60 * 60
    await settings.checkFreeModels(now: now)
    XCTAssertEqual(answers.asked, ["gemini-4-flash"], "The Flash-Lite in use is the newest")
    XCTAssertEqual(FreeModelCatalog.ranked, ["gemini-4-flash", "gemini-3.6-flash", "apple-pcc", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
    XCTAssertEqual(settings.preferredModelID, "gemini-4-flash")
    XCTAssertEqual(settings.models.first?.displayName, "Gemini 4 Flash")
    XCTAssertEqual(settings.selectedModelCompatibility, .compatible)
    XCTAssertEqual(preferences.takeMoveNotice(for: Route(mode: .cloud, providerID: "free", modelID: "gemini-4-flash", usesNetwork: true)),
                   "Now using Gemini 4 Flash, the newest version of Gemini 3.6 Flash.")

    await settings.checkFreeModels(now: now.addingTimeInterval(3_600))
    XCTAssertEqual(answers.asked.count, 1, "Once a day, even when another refresh is retried")
    await settings.checkFreeModels(now: now.addingTimeInterval(day))
    await settings.checkFreeModels(now: now.addingTimeInterval(2 * day))
    XCTAssertEqual(settings.preferredModelID, "gemini-4-flash", "Not learning anything changes nothing")
    await settings.checkFreeModels(now: now.addingTimeInterval(3 * day))
    XCTAssertEqual(answers.asked.count, 4)
    XCTAssertEqual(settings.preferredModelID, "gemini-3.6-flash", "Too slow now")
    XCTAssertEqual(FreeModelCatalog.ranked, FreeModelCatalog.reviewed)
  }

  func testAQuickAnswerIsTextInTime() async {
    func check(_ provider: any ChatProvider) async -> Bool? {
      await FreeModelCatalog.answersQuickly("gemini-4-flash", gemini: provider, limit: .milliseconds(200))
    }
    let quick = await check(StubProvider { $0.yield(.token("Hello")); $0.finish() })
    XCTAssertEqual(quick, true)
    let silent = await check(StubProvider { _ in })
    XCTAssertEqual(silent, false)
    let missing = await check(StubProvider { $0.finish(throwing: CloudProviderError.requestFailed(statusCode: 503, message: nil)) })
    XCTAssertEqual(missing, false)
    for error in [CloudProviderError.offline, .quotaExhausted(.gemini, resetsAt: nil), .rateLimited(.gemini)] {
      let unknown = await check(StubProvider { $0.finish(throwing: error) })
      XCTAssertNil(unknown, "\(error)")
    }
  }

  func testExhaustionExpiresAtResetTime() {
    let usage = FreeModelUsage()
    usage.markExhausted("gemini-3.8-flash", until: now.addingTimeInterval(60))
    XCTAssertTrue(usage.isExhausted("gemini-3.8-flash", now: now))
    XCTAssertFalse(usage.isExhausted("gemini-3.8-flash", now: now.addingTimeInterval(61)))
    XCTAssertFalse(usage.isExhausted("gemini-2.5-flash", now: now))
  }

  func testExhaustionWithoutResetTimeLastsAnHour() {
    let usage = FreeModelUsage()
    usage.markExhausted("apple-pcc", until: nil, now: now)
    XCTAssertTrue(usage.isExhausted("apple-pcc", now: now.addingTimeInterval(3_599)))
    XCTAssertFalse(usage.isExhausted("apple-pcc", now: now.addingTimeInterval(3_601)))
  }

  func testFreeDefersToTheUnderlyingModel() {
    XCTAssertEqual(FreeModelCatalog.underlyingProvider("gemini-3.8-flash"), .gemini)
    XCTAssertNil(FreeModelCatalog.underlyingProvider("apple-pcc"))
    XCTAssertTrue(CloudModelCapabilities.supportsNativeTools(provider: .free, modelID: "gemini-3.8-flash"))
    XCTAssertTrue(CloudModelCapabilities.supportsNativeTools(provider: .free, modelID: "apple-pcc"))
    XCTAssertEqual(ToolDestination(route: Route(mode: .cloud, providerID: "free", modelID: "apple-pcc", usesNetwork: true)), .apple)
    XCTAssertEqual(ToolDestination(route: Route(mode: .cloud, providerID: "free", modelID: "gemini-3.8-flash", usesNetwork: true)), .google)
    XCTAssertEqual(CloudProviderID.free.displayName, "Free models")
  }

  @MainActor
  func testFreeAccessFollowsTheGeminiKey() throws {
    let credentials = ScreenTestCredentialStore()
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: OfflineTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "FreeModels-\(UUID())")),
      preferences: CloudPreferencesStore(defaults: scratchDefaults()), codexAvailable: { false })
    XCTAssertFalse(settings.hasCloudAccess(for: .free))
    try settings.saveAPIKey("test-only-key", for: .gemini)
    XCTAssertTrue(settings.hasCloudAccess(for: .free))
    try settings.removeAPIKey(for: .gemini)
    XCTAssertFalse(settings.hasCloudAccess(for: .free))
    // Another key has its own daily limits.
    FreeModelUsage.shared.markExhausted("gemini-3.8-flash", until: .distantFuture)
    XCTAssertTrue(FreeModelUsage.shared.isExhausted("gemini-3.8-flash", now: now))
    try settings.saveAPIKey("another-key", for: .gemini)
    XCTAssertFalse(FreeModelUsage.shared.isExhausted("gemini-3.8-flash", now: now))
  }

  /// Google says nothing while it thinks, and URLSession gives up after 60 seconds by default.
  func testGeminiMayThinkPastTheUsualTimeout() async throws {
    let transport = ScreenTestTransport()
    let client = CloudProviderRegistry(credentialStore: ScreenTestCredentialStore(keys: [.gemini: "fixture"]), transport: transport)
      .provider(for: .gemini)
    let request = ChatRequest(sessionID: UUID(), messages: [ThinkCommand.message("/think solve")],
      route: Route(mode: .cloud, providerID: CloudProviderID.gemini.rawValue, modelID: "gemini-3.8-flash", usesNetwork: true))
    do { for try await _ in client.stream(request) {} } catch {}
    do { for try await _ in try XCTUnwrap(client as? any ToolCallingChatProvider).stream(request, toolbox: SampleToolbox()) {} } catch {}
    XCTAssertEqual(transport.streamRequests.count, 2)
    for sent in transport.streamRequests { XCTAssertGreaterThan(sent.timeoutInterval, FreeModelPool.live(gemini: client,
      credentialStore: ScreenTestCredentialStore(keys: [:])).thinkingDeadline / .seconds(1)) }
  }

  /// The deadline and the cancelled reply race: the pool must always go on to the next model.
  func testASilentModelNeverEndsAsAnEmptyReply() async throws {
    for _ in 0..<300 {
      let fake = ScriptedFreeProvider(["gemini-3.8-flash": .silent])
      let all = try await events(pool(fake, usage: FreeModelUsage(), firstEventDeadline: .microseconds(200)).stream(request("gemini-3.8-flash")))
      XCTAssertFalse(all.isEmpty)
      guard !all.isEmpty else { return }
    }
  }

  // MARK: - Task 4: fallback in the pool

  let ranked = ["gemini-3.8-flash", "apple-pcc", "gemini-2.5-flash"]

  func pool(_ fake: ScriptedFreeProvider, usage: FreeModelUsage, models: [String]? = nil,
                    allowsGeminiInAuto: Bool = false, switches: LockedStrings = LockedStrings(),
                    firstEventDeadline: Duration = .seconds(30), thinkingDeadline: Duration = .seconds(30)) -> FreeModelPool {
    let models = models ?? ranked
    return FreeModelPool(gemini: fake, apple: fake, usage: usage, models: { models },
                         allowsGeminiInAuto: { allowsGeminiInAuto }, onSwitch: { switches.append($0.to) }, now: { [now] in now },
                         firstEventDeadline: firstEventDeadline, thinkingDeadline: thinkingDeadline)
  }

  // Google's free tier answers an overloaded model with 503, or not at all (live, 2026-10-31).
  func testAnOverloadedModelStepsDownForThisRequest() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.requestFailed(statusCode: 503, message: "overloaded"))])
    let switches = LockedStrings()
    let all = try await events(pool(fake, usage: FreeModelUsage(), switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(all.first, .activity(.notice("Answered with Apple's cloud model: Gemini 3.8 Flash is busy right now.")))
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash", "free:apple-pcc"])
    XCTAssertEqual(switches.values, [], "Busy isn't a daily limit, so the choice stays")
  }

  /// A reply has one notice, so it says both why the model changed and that the answer was cut off.
  func testACutOffReplyKeepsTheReasonTheModelChanged() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.requestFailed(statusCode: 503, message: "overloaded")),
                                     "apple-pcc": .tokenThenCutOff("Half", "This reply reached its length limit.")])
    let all = try await events(pool(fake, usage: FreeModelUsage()).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(all.suffix(3), [.token("Half"), .activity(.cutOff("This reply reached its length limit.")), .completed])
    var activity = AssistantActivity(id: UUID())
    for case .activity(let event) in all { activity.apply(event) }
    XCTAssertEqual(activity.notice, "Answered with Apple's cloud model: Gemini 3.8 Flash is busy right now. This reply reached its length limit.")
  }

  func testAModelThatSaysNothingStepsDownAtTheDeadline() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .silent])
    let all = try await events(pool(fake, usage: FreeModelUsage(), firstEventDeadline: .milliseconds(100))
      .stream(request("gemini-3.8-flash")))
    XCTAssertEqual(all.first, .activity(.notice("Answered with Apple's cloud model: Gemini 3.8 Flash is busy right now.")))
    XCTAssertTrue(all.contains(.token("from apple-pcc")))
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash", "cancelled:gemini-3.8-flash", "free:apple-pcc"])
  }

  func testAReplyThatHasStartedIsNeverCutOffByTheDeadline() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .tokenThenPause("Hi", .milliseconds(300))])
    let all = try await events(pool(fake, usage: FreeModelUsage(), firstEventDeadline: .milliseconds(100))
      .stream(request("gemini-3.8-flash")))
    XCTAssertEqual(all, [.token("Hi"), .completed])
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash"])
  }

  /// With /think, Gemini says nothing until it has finished thinking.
  func testThinkingGetsALongerDeadline() async throws {
    let script = ["gemini-3.8-flash": ScriptedFreeProvider.Script.pauseThenToken(.milliseconds(300), "Thought through")]
    let thinking = ScriptedFreeProvider(script)
    let all = try await events(pool(thinking, usage: FreeModelUsage(), firstEventDeadline: .milliseconds(50))
      .stream(request("gemini-3.8-flash", prompt: "/think hard question")))
    XCTAssertEqual(all, [.token("Thought through"), .completed])
    let plain = ScriptedFreeProvider(script)
    _ = try await events(pool(plain, usage: FreeModelUsage(), firstEventDeadline: .milliseconds(50)).stream(request("gemini-3.8-flash")))
    XCTAssertTrue(plain.calls.contains("free:apple-pcc"))
    let live = FreeModelPool(gemini: plain, apple: nil, models: { [] }, allowsGeminiInAuto: { false }, onSwitch: { _ in })
    XCTAssertEqual(live.firstEventDeadline, .seconds(12))
    XCTAssertEqual(live.thinkingDeadline, .seconds(90))
  }

  func testEveryModelBusyIsNotALimitReached() async throws {
    let overloaded = ScriptedFreeProvider.Script.fail(CloudProviderError.requestFailed(statusCode: 503, message: "overloaded"))
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": overloaded, "apple-pcc": overloaded, "gemini-2.5-flash": overloaded])
    let usage = FreeModelUsage()
    // One of them being out for the day doesn't make the others so.
    for isOneOut in [false, true] {
      if isOneOut { usage.markExhausted("apple-pcc", until: now.addingTimeInterval(300)) }
      do {
        _ = try await events(pool(fake, usage: usage).stream(request("gemini-3.8-flash")))
        XCTFail("Every free model is busy")
      } catch {
        XCTAssertEqual((error as? CloudProviderError)?.errorDescription, "The free models are busy right now. Try again in a moment.")
      }
    }
  }

  func testAModelGoogleNoLongerHasIsPassedOver() async throws {
    let gone = CloudProviderError.requestFailed(statusCode: 404, message: "models/gemini-3.8-flash is not found")
    let switches = LockedStrings()
    let one = ScriptedFreeProvider(["gemini-3.8-flash": .fail(gone)])
    let all = try await events(pool(one, usage: FreeModelUsage(), switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(all.first, .activity(.notice("Answered with Apple's cloud model: Gemini 3.8 Flash isn't available.")))
    XCTAssertTrue(all.contains(.token("from apple-pcc")))
    XCTAssertEqual(switches.values, [])

    let none = ScriptedFreeProvider(["gemini-3.8-flash": .fail(gone)])
    do {
      _ = try await events(pool(none, usage: FreeModelUsage(), models: ["gemini-3.8-flash"]).stream(request("gemini-3.8-flash")))
      XCTFail("Nothing answered")
    } catch { XCTAssertEqual(error as? CloudProviderError, gone) }

    // Every model Google still has is out for the day.
    let usage = FreeModelUsage(), reset = now.addingTimeInterval(300)
    for id in ["apple-pcc", "gemini-2.5-flash"] { usage.markExhausted(id, until: reset) }
    do {
      _ = try await events(pool(one, usage: usage).stream(request("gemini-3.8-flash")))
      XCTFail("Nothing answered")
    } catch { XCTAssertEqual(error as? CloudProviderError, .quotaExhausted(.free, resetsAt: reset)) }
  }

  func request(_ model: String, mode: ChatMode = .cloud, prompt: String = "hi") -> ChatRequest {
    ChatRequest(sessionID: UUID(), messages: [ThinkCommand.message(prompt)],
                route: Route(mode: mode, providerID: CloudProviderID.free.rawValue, modelID: model, usesNetwork: true))
  }

  func events(_ stream: AsyncThrowingStream<ChatEvent, Error>) async throws -> [ChatEvent] {
    var all: [ChatEvent] = []
    for try await event in stream { all.append(event) }
    return all
  }

  func testDailyLimitSwitchesSavesAndRetries() async throws {
    let reset = now.addingTimeInterval(3_600)
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.quotaExhausted(.gemini, resetsAt: reset))])
    let usage = FreeModelUsage(), switches = LockedStrings()
    let all = try await events(pool(fake, usage: usage, switches: switches).stream(request("gemini-3.8-flash")))
    let time = reset.formatted(date: .omitted, time: .shortened)
    XCTAssertEqual(all.first, .activity(.notice("Switched to Apple's cloud model: Gemini 3.8 Flash reached its free daily limit (resets \(time)).")))
    XCTAssertEqual(Array(all.dropFirst().prefix(2)), [.activity(.answeredBy("Apple's cloud model")), .token("from apple-pcc")])
    XCTAssertEqual(switches.values, ["apple-pcc"])
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash", "free:apple-pcc"])
    XCTAssertTrue(usage.isExhausted("gemini-3.8-flash", now: now))
  }

  func testPerMinuteLimitRetriesWithoutSaving() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.rateLimited(.gemini))])
    let usage = FreeModelUsage(), switches = LockedStrings()
    let all = try await events(pool(fake, usage: usage, switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertTrue(all.contains(.token("from apple-pcc")))
    XCTAssertEqual(switches.values, [])
    XCTAssertFalse(usage.isExhausted("gemini-3.8-flash", now: now))
  }

  func testNoRetryAfterTextStreamed() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .tokenThenFail("Hi", CloudProviderError.rateLimited(.gemini))])
    do {
      _ = try await events(pool(fake, usage: FreeModelUsage()).stream(request("gemini-3.8-flash")))
      XCTFail("A reply that already started must not be retried")
    } catch { XCTAssertEqual(error as? CloudProviderError, .rateLimited(.gemini)) }
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash"])
  }

  func testExhaustedChoiceIsSkipped() async throws {
    let usage = FreeModelUsage(), switches = LockedStrings()
    usage.markExhausted("gemini-3.8-flash", until: now.addingTimeInterval(600))
    let fake = ScriptedFreeProvider([:])
    let all = try await events(pool(fake, usage: usage, switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(fake.calls, ["free:apple-pcc"])
    XCTAssertEqual(switches.values, ["apple-pcc"])
    if case .activity(.notice(let text)) = all.first { XCTAssertTrue(text.hasPrefix("Switched to Apple's cloud model: Gemini 3.8 Flash")) }
    else { XCTFail("Expected a notice first, got \(all)") }
  }

  func testAutoSkipsGeminiWithoutTheToggle() async throws {
    let fake = ScriptedFreeProvider([:])
    // Auto's cloud routes are `.cloud` routes marked `isAuto`, as `AutoRouter` builds them.
    _ = try await events(pool(fake, usage: FreeModelUsage()).stream(autoRequest("gemini-3.8-flash")))
    XCTAssertEqual(fake.calls, ["free:apple-pcc"])
  }

  func testAllOutThrowsStopTextWithEarliestReset() async throws {
    let usage = FreeModelUsage()
    usage.markExhausted("gemini-3.8-flash", until: now.addingTimeInterval(900))
    usage.markExhausted("apple-pcc", until: now.addingTimeInterval(300))
    usage.markExhausted("gemini-2.5-flash", until: now.addingTimeInterval(600))
    let fake = ScriptedFreeProvider([:])
    do {
      _ = try await events(pool(fake, usage: usage).stream(request("gemini-3.8-flash")))
      XCTFail("Every free model is out")
    } catch {
      let earliest = now.addingTimeInterval(300)
      XCTAssertEqual(error as? CloudProviderError, .quotaExhausted(.free, resetsAt: earliest))
      XCTAssertEqual((error as? CloudProviderError)?.errorDescription,
                     "Free limits reached. They reset at \(earliest.formatted(date: .omitted, time: .shortened)), or connect another provider in Settings.")
    }
    XCTAssertEqual(fake.calls, [])
  }

  @MainActor
  func testSettingsFollowAPoolSwitch() async throws {
    let center = NotificationCenter()
    let credentials = ScreenTestCredentialStore()
    try credentials.setAPIKey("test-only-key", for: .gemini)
    // Saved before init, so no provider change starts a list load that would drop the posted ID.
    let preferences = CloudPreferencesStore(defaults: scratchDefaults())
    preferences.setPreferredProvider(.free)
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: OfflineTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "FreeModels-\(UUID())")),
      preferences: preferences, codexAvailable: { false },
      notificationCenter: center)
    XCTAssertEqual(settings.preferredProvider, .free)
    // A private center: the test host's own settings model listens on the default one.
    center.post(name: .freeModelSwitched, object: FreeSwitch(from: settings.preferredModelID, to: "some-next-model"))
    await Task.yield()
    XCTAssertEqual(settings.preferredModelID, "some-next-model")

    // X3-01: a pick made while the next model was still silent is newer than the switch.
    settings.chooseModel("picked-meanwhile")
    center.post(name: .freeModelSwitched, object: FreeSwitch(from: "some-next-model", to: "answered-late"))
    await Task.yield()
    XCTAssertEqual(settings.preferredModelID, "picked-meanwhile")
  }

  func testASwitchSaysWhichModelItMovesFrom() async throws {
    let usage = FreeModelUsage(), switches = OSAllocatedUnfairLock(initialState: [FreeSwitch]())
    usage.markExhausted("gemini-3.8-flash", until: now.addingTimeInterval(600))
    let fake = ScriptedFreeProvider([:]), models = ranked
    let pool = FreeModelPool(gemini: fake, apple: fake, usage: usage, models: { models }, allowsGeminiInAuto: { false },
                             onSwitch: { change in switches.withLock { $0.append(change) } }, now: { [now] in now })
    _ = try await events(pool.stream(request("gemini-3.8-flash")))
    XCTAssertEqual(switches.withLock { $0 }, [FreeSwitch(from: "gemini-3.8-flash", to: "apple-pcc")])
  }

  /// F6-13: only the chosen model is out for the day, so the menu stays on it and the notice says "Answered".
  func testABusyModelAfterADailyLimitChangesNoChoice() async throws {
    let reset = now.addingTimeInterval(3_600)
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.quotaExhausted(.gemini, resetsAt: reset)),
                                     "apple-pcc": .fail(CloudProviderError.rateLimited(.free))])
    let usage = FreeModelUsage(), switches = LockedStrings()
    let all = try await events(pool(fake, usage: usage, switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(switches.values, [])
    let time = reset.formatted(date: .omitted, time: .shortened)
    let name = FreeModelCatalog.displayName("gemini-2.5-flash")
    XCTAssertTrue(all.contains(.activity(.notice("Answered with \(name): Gemini 3.8 Flash reached its free daily limit (resets \(time))."))), "\(all)")

    // Every model passed over is out for the day: the first that isn't becomes the choice.
    usage.markExhausted("apple-pcc", until: reset)
    _ = try await events(pool(ScriptedFreeProvider([:]), usage: usage, switches: switches).stream(request("gemini-3.8-flash")))
    XCTAssertEqual(switches.values, ["gemini-2.5-flash"])
  }

  /// Gemini 3 models think at medium by default, which held a free "hi" for 40 s; only /think asks for more.
  func testGemini3ThinksLowUnlessAskedToThink() {
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-3.6-flash", thinks: false) as NSDictionary?, ["thinkingLevel": "low"])
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-3.5-flash-lite", thinks: false) as NSDictionary?, ["thinkingLevel": "minimal"])
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-3.8-flash", thinks: false) as NSDictionary?, ["thinkingLevel": "low"])
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-3.5-flash-lite", thinks: true) as NSDictionary?, ["thinkingLevel": "high"])
    XCTAssertNil(GeminiContentClient.thinkingConfig(model: "gemini-2.5-flash", thinks: false))
    XCTAssertEqual(GeminiContentClient.thinkingConfig(model: "gemini-2.5-flash", thinks: true) as NSDictionary?, ["thinkingBudget": 2_048])
  }

  // MARK: - Task 5: Auto and the all-out route

  @MainActor
  private func freeSettings(geminiKey: Bool = true, transport: any CloudNetworkTransport = OfflineTransport()) throws -> CloudSettingsModel {
    let credentials = ScreenTestCredentialStore()
    if geminiKey { try credentials.setAPIKey("test-only-key", for: .gemini) }
    let settings = CloudSettingsModel(
      credentialStore: credentials,
      catalog: CloudModelCatalog(credentialStore: credentials, transport: transport,
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "FreeModels-\(UUID())")),
      preferences: CloudPreferencesStore(defaults: scratchDefaults()), codexAvailable: { false })
    settings.preferredProvider = .free
    return settings
  }

  @MainActor
  func testAutoUsesFreeGeminiOnlyWithTheToggle() throws {
    let settings = try freeSettings()
    XCTAssertNil(settings.autoFreeModelID(now: now, usage: FreeModelUsage()))
    settings.autoMayUseFreeGemini = true
    XCTAssertEqual(settings.autoFreeModelID(now: now, usage: FreeModelUsage()), "gemini-3.6-flash")
  }

  @MainActor
  func testAutoSkipsAnExhaustedFreeModel() throws {
    let settings = try freeSettings()
    settings.autoMayUseFreeGemini = true
    let usage = FreeModelUsage()
    usage.markExhausted("gemini-3.6-flash", until: now.addingTimeInterval(60))
    XCTAssertEqual(settings.autoFreeModelID(now: now, usage: usage), "gemini-3.5-flash-lite")
  }

  @MainActor
  func testAllOutReportsTheEarliestResetUntilItPasses() throws {
    let settings = try freeSettings()
    let usage = FreeModelUsage()
    XCTAssertNil(settings.freeModelsAllOut(now: now, usage: usage))
    usage.markExhausted("gemini-3.6-flash", until: now.addingTimeInterval(900))
    usage.markExhausted("gemini-3.5-flash-lite", until: now.addingTimeInterval(300))
    XCTAssertNil(settings.freeModelsAllOut(now: now, usage: usage), "3.8 Flash is still available")
    usage.markExhausted("gemini-3.8-flash", until: now.addingTimeInterval(600))
    XCTAssertEqual(settings.freeModelsAllOut(now: now, usage: usage), now.addingTimeInterval(300))
    XCTAssertNil(settings.freeModelsAllOut(now: now.addingTimeInterval(301), usage: usage))
  }

  @MainActor
  func testNoFreeModelsMeansNotAllOut() throws {
    XCTAssertNil(try freeSettings(geminiKey: false).freeModelsAllOut(now: now, usage: FreeModelUsage()))
  }

  // MARK: - Review round 1

  private func autoRequest(_ model: String) -> ChatRequest {
    var route = Route(mode: .cloud, providerID: CloudProviderID.free.rawValue, modelID: model, usesNetwork: true)
    route.isAuto = true
    return ChatRequest(sessionID: UUID(), messages: [ChatMessage(role: .user, content: "hi")], route: route)
  }

  func testAutoRouteKeepsGeminiOutAndSavesNoSwitch() async throws {
    let fake = ScriptedFreeProvider(["apple-pcc": .fail(CloudProviderError.quotaExhausted(.free, resetsAt: nil))])
    let switches = LockedStrings()
    do {
      _ = try await events(pool(fake, usage: FreeModelUsage(), switches: switches).stream(autoRequest("apple-pcc")))
      XCTFail("Auto must not step down to Gemini without the toggle")
    } catch {}
    XCTAssertEqual(fake.calls, ["free:apple-pcc"])
    XCTAssertEqual(switches.values, [])
  }

  func testAutoWithTheToggleStepsDownWithoutSavingTheSwitch() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.quotaExhausted(.gemini, resetsAt: nil))])
    let switches = LockedStrings()
    _ = try await events(pool(fake, usage: FreeModelUsage(), allowsGeminiInAuto: true, switches: switches)
      .stream(autoRequest("gemini-3.8-flash")))
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash", "free:apple-pcc"])
    XCTAssertEqual(switches.values, [], "Auto's pick never replaces the user's Cloud-mode choice")
  }

  func testNoRetryOnceAToolHasStarted() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .activityThenFail(CloudProviderError.rateLimited(.gemini))])
    do {
      _ = try await events(pool(fake, usage: FreeModelUsage()).stream(request("gemini-3.8-flash")))
      XCTFail("A request whose tool started must not run again")
    } catch { XCTAssertEqual(error as? CloudProviderError, .rateLimited(.gemini)) }
    XCTAssertEqual(fake.calls, ["gemini:gemini-3.8-flash"])
  }

  func testAnsweringModelIsReportedWhenItDiffersFromTheChoice() async throws {
    let fake = ScriptedFreeProvider(["gemini-3.8-flash": .fail(CloudProviderError.rateLimited(.gemini))])
    let all = try await events(pool(fake, usage: FreeModelUsage()).stream(request("gemini-3.8-flash")))
    XCTAssertTrue(all.contains(.activity(.answeredBy("Apple's cloud model"))), "\(all)")
  }

  func testPoolRefusesAChoiceThatIsntSetUp() async throws {
    let fake = ScriptedFreeProvider([:])
    do {
      _ = try await events(pool(fake, usage: FreeModelUsage(), models: ["gemini-3.8-flash"]).stream(request("apple-pcc")))
      XCTFail("Another company's model must not stand in silently")
    } catch { XCTAssertEqual(error as? CloudProviderError, .unsupportedModel(.free, modelID: "apple-pcc")) }
    XCTAssertEqual(fake.calls, [])
  }

  func testScreenModelCarriesTheAutoMark() {
    var model = CloudModel(id: "apple-pcc", displayName: "Apple's cloud model", provider: .free).screenModel
    XCTAssertFalse(model.route.isAuto)
    model.isAuto = true
    XCTAssertTrue(model.route(searchEnabled: true).isAuto)
  }

  @MainActor
  func testAFreeModelThatIsntSetUpCantBeSent() async throws {
    let settings = try freeSettings()
    await settings.loadCachedModels()
    settings.preferredModelID = "apple-pcc"
    XCTAssertFalse(settings.selectedModelCompatibility.allowsSending)
    settings.preferredModelID = "gemini-3.8-flash"
    XCTAssertTrue(settings.selectedModelCompatibility.allowsSending)
  }

  @MainActor
  func testFreeModelListFollowsTheGeminiKey() throws {
    let settings = try freeSettings(geminiKey: false)
    XCTAssertEqual(settings.models, [])
    try settings.saveAPIKey("test-only-key", for: .gemini)
    XCTAssertEqual(settings.models.map(\.id), ["gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
    try settings.removeAPIKey(for: .gemini)
    XCTAssertEqual(settings.models, [])
  }

  @MainActor
  func testASavedFreeModelThatsNoLongerOfferedMovesToTheTopOne() async throws {
    let settings = try freeSettings()
    settings.preferredModelID = "gemini-2.5-pro"
    await settings.loadCachedModels()
    XCTAssertEqual(settings.preferredModelID, "gemini-3.6-flash")
  }

  @MainActor
  func testAutoConfigurationForFreeModels() throws {
    let settings = try freeSettings()
    settings.preferredModelID = "apple-pcc"
    XCTAssertNil(settings.autoCloudConfiguration(usage: FreeModelUsage()), "Gemini stays out of Auto by default")
    settings.autoMayUseFreeGemini = true
    let configuration = settings.autoCloudConfiguration(usage: FreeModelUsage())
    XCTAssertEqual(configuration?.provider, .free)
    XCTAssertEqual(configuration?.modelID, "gemini-3.6-flash")
  }

  @MainActor
  func testFreeModelsOutNoticeOnlyWhenEveryModelIsOut() throws {
    let settings = try freeSettings()
    let usage = FreeModelUsage()
    XCTAssertNil(settings.freeModelsOutNotice(now: now, usage: usage))
    for id in FreeModelCatalog.ranked { usage.markExhausted(id, until: now.addingTimeInterval(60)) }
    XCTAssertEqual(settings.freeModelsOutNotice(now: now, usage: usage),
                   "Free models are out until \(now.addingTimeInterval(60).formatted(date: .omitted, time: .shortened)). Answered on this Mac.")
    settings.preferredProvider = .gemini
    XCTAssertNil(settings.freeModelsOutNotice(now: now, usage: usage), "Only when Free models is the provider")
  }

  @MainActor
  func testPrivacyCopyNamesTheCompany() throws {
    XCTAssertEqual(CloudProviderID.free.recipientName, "Google (Gemini's free tier)")
    XCTAssertEqual(CloudProviderID.gemini.recipientName, "Gemini")
    let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let consent = ScreenUploadConsent(attachment: try ScreenAttachment(image: NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 4, height: 4))), provider: .free)
    XCTAssertTrue(consent.explanation.contains("Google (Gemini's free tier)"))
    XCTAssertTrue(consent.explanation.contains("On the free tier, Google may use it to improve its products."))
  }

  // Repointed in Task 6: the Settings row now ships, so Free models is offered.
  func testFreeModelsIsOfferedInTheProviderMenu() {
    XCTAssertTrue(CloudProviderID.allCases.contains(.free))
  }

  // MARK: - Task 6: Settings, welcome setup and ⌘K

  func testFreeModelsRowStatus() {
    XCTAssertEqual(FreeModelsConnectionControls.status(hasAccess: false, isSelected: false).1, "not set up")
    XCTAssertEqual(FreeModelsConnectionControls.status(hasAccess: true, isSelected: false).1, "ready")
    XCTAssertEqual(FreeModelsConnectionControls.status(hasAccess: true, isSelected: true).1, "ready · selected for cloud")
  }

  func testFreeModelsRowCopy() {
    XCTAssertEqual(FreeModelsConnectionControls.getKeyTitle, "Get a free Gemini key")
    XCTAssertEqual(FreeModelsConnectionControls.keyPageURL.absoluteString, "https://aistudio.google.com/apikey")
    XCTAssertEqual(FreeModelsConnectionControls.autoToggleTitle, "Auto may use free Gemini models")
    XCTAssertEqual(FreeModelsConnectionControls.freeTierNote,
                   "On Google's free tier, prompts may be used to improve Google's products.")
    XCTAssertEqual(FreeModelsConnectionControls.billingNote,
                   "If billing is on for this key, Google charges for these requests.")
    XCTAssertEqual(FreeModelsConnectionControls.macOS26Note, "Update to macOS 27 to get Apple's free cloud model.")
  }

  @MainActor
  func testPastingAKeySavesSelectsAndListsFreeModels() async throws {
    let list = #"{"models":[{"name":"models/gemini-3.6-flash","supportedGenerationMethods":["generateContent"]}]}"#
    let settings = try freeSettings(geminiKey: false, transport: ListTransport(statusCode: 200, body: list))
    settings.preferredProvider = .chatGPT
    var key = "  test-only-key  "
    XCTAssertNil(FreeModelsConnectionControls.save(&key, in: settings))
    XCTAssertEqual(key, "")
    let error = await FreeModelsConnectionControls.check(in: settings)
    XCTAssertNil(error)
    XCTAssertTrue(settings.hasAPIKey(for: .gemini))
    XCTAssertEqual(settings.preferredProvider, .free)
    XCTAssertEqual(settings.models.map(\.id), ["gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
    XCTAssertEqual(settings.preferredModelID, "gemini-3.6-flash")
  }

  @MainActor
  func testARejectedKeyIsSavedButShownAsAProblem() async throws {
    let rejected = #"{"error":{"code":400,"status":"INVALID_ARGUMENT","message":"API key not valid.","details":[{"reason":"API_KEY_INVALID"}]}}"#
    let settings = try freeSettings(geminiKey: false, transport: ListTransport(statusCode: 400, body: rejected))
    var key = "wrong"
    XCTAssertNil(FreeModelsConnectionControls.save(&key, in: settings))
    let error = await FreeModelsConnectionControls.check(in: settings)
    XCTAssertEqual(error, CloudProviderError.authenticationFailed(.gemini).localizedDescription)
    XCTAssertTrue(settings.hasAPIKey(for: .gemini), "The network may be at fault, so the key stays")
    XCTAssertEqual(FreeModelsConnectionControls.failure(in: settings), error)
    let status = FreeModelsConnectionControls.status(hasAccess: true, isSelected: true, testFailed: true)
    XCTAssertEqual(status.0, .problem)
    XCTAssertEqual(status.1, "last check failed")
  }

  /// F6-07: the key is tested again on the API keys line, which says so to this form too.
  @MainActor
  func testAnOldKeyErrorGoesOnceTheKeyWorks() async throws {
    let list = #"{"models":[{"name":"models/gemini-3.6-flash","supportedGenerationMethods":["generateContent"]}]}"#
    let transport = FixableTransport(body: list)
    let settings = try freeSettings(transport: transport)
    let rejected = CloudProviderError.authenticationFailed(.gemini).localizedDescription
    for isInSettings in [false, true] {
      transport.isRejecting = true
      await settings.testConnection(to: .gemini)
      let window = UnshownWindow(AnyView(FreeModelsConnectionControls(settings: settings)
        .environment(\.enigmaSettingsStyle, isInSettings).environment(\.settingsOpenRow, .constant(.freeModels))
        .environment(\.enigmaTestMarker, { AnyView(TestControlMarker(name: $0).allowsHitTesting(false)) }).enigmaTheme(.paper)), test: self)
      let sent = transport.count
      try await window.press("Check the Gemini key again")
      try await waitForUI("the check", in: window.view) { transport.count > sent && settings.connectionState(for: .gemini) == .failed(rejected) }
      try await waitForUI("the error", in: window.view) { window.shows(rejected) }
      transport.isRejecting = false
      await settings.testConnection(to: .gemini)
      XCTAssertNil(FreeModelsConnectionControls.failure(in: settings))
      for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); window.view.layoutSubtreeIfNeeded() }
      XCTAssertFalse(window.shows(rejected), "In Settings: \(isInSettings)")
    }
  }

  @MainActor
  func testAKeyThatCannotBeSavedStaysInTheField() throws {
    struct FullKeychain: CloudCredentialStore {
      struct Failure: Error {}
      func apiKey(for provider: CloudProviderID) throws -> String? { nil }
      func setAPIKey(_ apiKey: String, for provider: CloudProviderID) throws { throw Failure() }
      func removeAPIKey(for provider: CloudProviderID) throws {}
    }
    let settings = CloudSettingsModel(credentialStore: FullKeychain(),
      catalog: CloudModelCatalog(credentialStore: FullKeychain(), transport: OfflineTransport(),
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "FreeModels-\(UUID())")),
      preferences: CloudPreferencesStore(defaults: scratchDefaults()), codexAvailable: { false })
    var key = "pasted"
    XCTAssertNotNil(FreeModelsConnectionControls.save(&key, in: settings))
    XCTAssertEqual(key, "pasted")
  }

  /// The pool moves on at once; the same busy model on the user's own Gemini route is tried again.
  func testThePoolTriesEachModelOnce() async throws {
    let transport = ListTransport(statusCode: 503, body: "{}")
    let credentials = ScreenTestCredentialStore()
    try credentials.setAPIKey("test-only-key", for: .gemini)
    var client = GeminiContentClient(credentialStore: credentials, transport: transport)
    client.retryDelays = [.milliseconds(1), .milliseconds(1)]
    do { _ = try await events(FreeModelPool.live(gemini: client, credentialStore: credentials).stream(request("gemini-3.8-flash"))) } catch {}
    XCTAssertEqual(transport.count, FreeModelCatalog.available(hasGeminiKey: true, appleAvailable: false).count)
  }

  func testMenuMarksAFreeModelOutOfUsage() {
    let reset = now.addingTimeInterval(600)
    let menu = ModeAndModelMenu(mode: .cloud, isBusy: false, hasActiveRequest: false, localModels: [], selectedLocalID: nil,
      cloudProvider: .free,
      clouds: [ModeAndModelMenu.Cloud(provider: .free, models: [
        ModeAndModelMenu.CloudChoice(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", supportsVision: true, outUntil: reset),
        ModeAndModelMenu.CloudChoice(id: "gemini-2.5-flash", name: "Gemini 2.5 Flash", supportsVision: true)])],
      selectedCloudID: "gemini-2.5-flash")
    let actions = ModeAndModelMenu.Actions(chooseMode: { _ in }, selectLocalModel: { _ in }, selectCloudModel: { _, _ in },
                                           findModel: {}, openSettings: {})
    let section = menu.sections(actions).first { $0.title == "Free models" }
    XCTAssertEqual(section?.items.map(\.detail), ["out until \(reset.formatted(date: .omitted, time: .shortened))", nil])
    XCTAssertEqual(section?.items.map(\.isEnabled), [false, true])
  }

  func testCloudStatusAsksForAFreeGeminiKey() {
    let context = ChatRouteStatus.Context(mode: .cloud, cloudProvider: .free)
    XCTAssertEqual(ChatRouteStatus.make(context), ChatRouteStatus(kind: .missing,
      text: "Get a free Gemini key in Settings to use free models.", action: .openSettings))
  }

  func testWelcomeCloudStepMentionsFreeModels() {
    XCTAssertEqual(WelcomeSetupView.headerCopy(for: .connections).subtitle,
                   "Use your ChatGPT or Claude plan, or free models, for the hard stuff. Totally optional.")
  }
}

/// Answers every free model with one token naming it, unless scripted otherwise. Records each call
/// as "<route provider>:<model>".
final class ScriptedFreeProvider: ChatProvider, ToolCallingChatProvider, @unchecked Sendable {
  enum Script { case fail(Error), tokenThenCutOff(String, String), tokenThenFail(String, Error), activityThenFail(Error), silent, tokenThenPause(String, Duration), pauseThenToken(Duration, String) }
  private let lock = NSLock()
  private let scripts: [String: Script]
  private var stored: [String] = []
  init(_ scripts: [String: Script]) { self.scripts = scripts }
  var calls: [String] { lock.withLock { stored } }

  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    let model = request.route.modelID
    lock.withLock { stored.append("\(request.route.providerID):\(model)") }
    return AsyncThrowingStream { continuation in
      switch scripts[model] {
      case .fail(let error)?: continuation.finish(throwing: error)
      case .tokenThenCutOff(let text, let notice)?:
        continuation.yield(.token(text)); continuation.yield(.activity(.cutOff(notice)))
        continuation.yield(.completed); continuation.finish()
      case .tokenThenFail(let text, let error)?: continuation.yield(.token(text)); continuation.finish(throwing: error)
      case .activityThenFail(let error)?: continuation.yield(.activity(.phase(.searching))); continuation.finish(throwing: error)
      case .silent?:
        // Says nothing until cancelled, like a stalled overloaded model.
        let task = Task { try? await Task.sleep(for: .seconds(60)); continuation.finish() }
        continuation.onTermination = { _ in task.cancel(); self.lock.withLock { self.stored.append("cancelled:\(model)") } }
      case .tokenThenPause(let text, let pause)?:
        continuation.yield(.token(text))
        Task { try? await Task.sleep(for: pause); continuation.yield(.completed); continuation.finish() }
      case .pauseThenToken(let pause, let text)?:
        let task = Task {
          try await Task.sleep(for: pause)
          continuation.yield(.token(text)); continuation.yield(.completed); continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
      case nil: continuation.yield(.token("from \(model)")); continuation.yield(.completed); continuation.finish()
      }
    }
  }

  func stream(_ request: ChatRequest, toolbox: any AgentToolbox) -> AsyncThrowingStream<ChatEvent, Error> { stream(request) }
}

/// Answers every request the same, and counts them.
/// Refuses the key until `isRejecting` is off.
private final class FixableTransport: CloudNetworkTransport, @unchecked Sendable {
  private static let rejected = #"{"error":{"code":400,"status":"INVALID_ARGUMENT","message":"API key not valid.","details":[{"reason":"API_KEY_INVALID"}]}}"#
  private let state = OSAllocatedUnfairLock(initialState: (isRejecting: true, requests: 0))
  private let body: String
  var count: Int { state.withLock { $0.requests } }
  var isRejecting: Bool {
    get { state.withLock { $0.isRejecting } }
    set { state.withLock { $0.isRejecting = newValue } }
  }
  init(body: String) { self.body = body }
  func data(for request: URLRequest) async throws -> CloudDataResponse {
    let isRejecting = state.withLock { $0.requests += 1; return $0.isRejecting }
    return CloudDataResponse(data: Data((isRejecting ? Self.rejected : body).utf8), statusCode: isRejecting ? 400 : 200)
  }
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> { AsyncThrowingStream { $0.finish() } }
}

final class ListTransport: CloudNetworkTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var requests = 0
  let statusCode: Int
  let body: String
  var count: Int { lock.withLock { requests } }
  init(statusCode: Int, body: String) { (self.statusCode, self.body) = (statusCode, body) }
  func data(for request: URLRequest) async throws -> CloudDataResponse {
    lock.withLock { requests += 1 }
    return CloudDataResponse(data: Data(body.utf8), statusCode: statusCode)
  }
  func stream(for request: URLRequest) -> AsyncThrowingStream<CloudNetworkEvent, Error> {
    lock.withLock { requests += 1 }
    return AsyncThrowingStream {
      $0.yield(.response(statusCode: statusCode)); $0.yield(.data(Data(body.utf8))); $0.finish()
    }
  }
}

private final class QuickAnswers: @unchecked Sendable {
  private let lock = NSLock()
  private var answers: [Bool?]
  private var models: [String] = []
  init(_ answers: [Bool?]) { self.answers = answers }
  var asked: [String] { lock.withLock { models } }
  func next(_ modelID: String) -> Bool? {
    lock.withLock { models.append(modelID); return answers.removeFirst() }
  }
}

private struct StubProvider: ChatProvider {
  let answer: @Sendable (AsyncThrowingStream<ChatEvent, Error>.Continuation) -> Void
  func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
    AsyncThrowingStream { answer($0) }
  }
}
