import XCTest
@testable import Enigma

/// Whether a cloud provider may search, and whether it may be told the user's area (F30, D87, D89).
/// Each test checks the answer and which cards were shown to get it. Whole turns are in NativeToolRequestTests.
@MainActor
final class ProviderSearchAccessTests: XCTestCase {
  private var suiteName: String!
  private var defaults: UserDefaults!
  private var permissions: ToolPermissionCoordinator!
  private let chatA = UUID(), chatB = UUID()

  private static let nearby = "Coffee shops near me"
  private static let elsewhere = "Find me a coffee shop"
  private static let austin = ApproximateLocation(latitude: 30.27, longitude: -97.74, area: "Austin, TX", city: "Austin",
                                                  region: "TX", countryCode: "US")
  private static let austinArea = "Austin, TX, United States"

  override func setUpWithError() throws {
    suiteName = "ProviderSearchAccessTests-\(UUID())"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    permissions = ToolPermissionCoordinator(store: ToolGrantStore(defaults: defaults))
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    permissions = nil
    defaults = nil
  }

  private func makeAccess(enabled: Set<CloudProviderID> = [.anthropic, .openAI],
                          location: (any LocationProviding)? = nil) -> ProviderSearchAccess {
    ProviderSearchAccess(enabledProviders: enabled, toolPermissions: permissions, locationProvider: location)
  }

  private func route(_ provider: CloudProviderID = .anthropic, model: String = "model") -> Route {
    .cloud(provider, modelID: model)
  }

  private func destination(_ route: Route) throws -> ToolDestination { try XCTUnwrap(ToolDestination(route: route)) }

  /// Runs `body`, answering each card in turn, and returns the cards it showed. One without an answer is declined.
  private func cards(_ answers: [ToolPermissionAnswer] = [], during body: () async throws -> Void)
    async rethrows -> [ToolPermissionRequest] {
    var shown: [ToolPermissionRequest] = []
    var remaining = answers
    let permissions = permissions!
    let token = permissions.$pending.compactMap { $0 }.sink { request in
      shown.append(request)
      let answer = remaining.isEmpty ? ToolPermissionAnswer.deny : remaining.removeFirst()
      Task { @MainActor in permissions.answer(answer) }
    }
    defer { token.cancel() }
    try await body()
    return shown
  }

  /// Asks where the user is for `prompt` as a new turn, and checks the answer and the cards shown for it.
  private func expectLocation(_ access: ProviderSearchAccess, _ prompt: String = nearby, route: Route? = nil, chat: UUID,
                              answers: [ToolPermissionAnswer] = [], shares: Bool, declined: Bool,
                              asks: [ToolPermission], line: UInt = #line) async throws {
    let route = route ?? self.route()
    permissions.startTurn()
    var found: (location: ProviderSearchLocation?, declined: Bool)?
    let shown = try await cards(answers) {
      found = try await access.providerSearchLocation(for: prompt, route: route, destination: destination(route), sessionID: chat)
    }
    XCTAssertEqual(found?.location, shares ? Self.austin.providerSearchLocation : nil, line: line)
    XCTAssertEqual(found?.declined, declined, line: line)
    XCTAssertEqual(shown.map(\.permission), asks, line: line)
    XCTAssertEqual(shown.map(\.session), asks.map { _ in chat }, line: line)
    XCTAssertEqual(access.isLocationDeclined(route: route, sessionID: chat), declined, line: line)
  }

  private func askArea(_ provider: CloudProviderID = .anthropic) -> ToolPermission {
    .shareLocation(provider: provider, area: Self.austinArea)
  }

  // MARK: The user's area

  /// D89: the decline holds for a later question in the chat that isn't about nearby places.
  func testADeclinedAreaStaysDeclinedInTheChat() async throws {
    let location = NativeLocation(.success(Self.austin))
    let access = makeAccess(location: location)
    try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
    try await expectLocation(access, Self.elsewhere, chat: chatA, shares: false, declined: true, asks: [])
    XCTAssertEqual(location.calls, 1, "Only a nearby question looks the area up")
  }

  /// Another nearby question asks again, and Allow clears the decline (D89).
  func testAllowingLaterClearsTheDecline() async throws {
    let access = makeAccess(location: NativeLocation(.success(Self.austin)))
    try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
    try await expectLocation(access, chat: chatA, answers: [.conversation], shares: true, declined: false, asks: [askArea()])
    try await expectLocation(access, Self.elsewhere, chat: chatA, shares: false, declined: false, asks: [])
    try await expectLocation(access, chat: chatA, shares: true, declined: false, asks: [])
  }

  /// An Always grant from another chat answers without a card, and clears this chat's decline (D90).
  func testAnAlwaysGrantClearsTheDeclineWithoutAsking() async throws {
    let access = makeAccess(location: NativeLocation(.success(Self.austin)))
    try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
    try await expectLocation(access, chat: chatB, answers: [.always], shares: true, declined: false, asks: [askArea()])
    XCTAssertTrue(access.isLocationDeclined(route: route(), sessionID: chatA), "Until this chat asks for the area again")
    try await expectLocation(access, chat: chatA, shares: true, declined: false, asks: [])
  }

  /// No area is neither a question nor a decline.
  func testNoAreaFoundAsksNothingAndDeclinesNothing() async throws {
    let unnamed = ApproximateLocation(latitude: 30.27, longitude: -97.74)
    for location in [nil, NativeLocation(.failure(LocationError.unavailable)), NativeLocation(.success(unnamed))] {
      try await expectLocation(makeAccess(location: location), chat: chatA, shares: false, declined: false, asks: [])
      XCTAssertEqual(location?.calls ?? 1, 1)
    }
  }

  func testNoAreaFoundKeepsAnEarlierDecline() async throws {
    let unnamed = ApproximateLocation(latitude: 30.27, longitude: -97.74)
    for later in [Result<ApproximateLocation, Error>.failure(LocationError.unavailable), .success(unnamed)] {
      let location = ChangingLocation(.success(Self.austin))
      let access = makeAccess(location: location)
      try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
      location.result = later
      try await expectLocation(access, chat: chatA, shares: false, declined: true, asks: [])
    }
  }

  func testADeclineIsForOneProvider() async throws {
    let access = makeAccess(location: NativeLocation(.success(Self.austin)))
    try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
    try await expectLocation(access, Self.elsewhere, route: route(.openAI), chat: chatA, shares: false, declined: false, asks: [])
    try await expectLocation(access, route: route(.openAI), chat: chatA, answers: [.conversation], shares: true, declined: false,
                             asks: [askArea(.openAI)])
    XCTAssertTrue(access.isLocationDeclined(route: route(), sessionID: chatA), "Allowing one provider leaves the other declined")
    XCTAssertTrue(access.isLocationDeclined(route: route(model: "another"), sessionID: chatA), "Every model of the provider")
  }

  func testADeclineIsForOneChat() async throws {
    let access = makeAccess(location: NativeLocation(.success(Self.austin)))
    try await expectLocation(access, chat: chatA, answers: [.deny], shares: false, declined: true, asks: [askArea()])
    try await expectLocation(access, Self.elsewhere, chat: chatB, shares: false, declined: false, asks: [])
    try await expectLocation(access, chat: chatB, answers: [.conversation], shares: true, declined: false, asks: [askArea()])
    XCTAssertTrue(access.isLocationDeclined(route: route(), sessionID: chatA), "Allowing one chat leaves the other declined")
  }

  /// Stop closes the card, which isn't the user's answer: the turn ends and no decline is remembered.
  func testStopWhileAskingForTheAreaDeclinesNothing() async throws {
    let access = makeAccess(location: NativeLocation(.success(Self.austin)))
    let route = route(), destination = try destination(route), chat = chatA
    let turn = Task { try await access.providerSearchLocation(for: Self.nearby, route: route, destination: destination, sessionID: chat).declined }
    try await waitUntil { self.permissions.pending != nil }
    turn.cancel()
    do {
      _ = try await turn.value
      XCTFail("Stop ends the turn")
    } catch { XCTAssertTrue(error is CancellationError) }
    XCTAssertFalse(access.isLocationDeclined(route: route, sessionID: chat))
  }

  // MARK: Whether the provider may search

  func testOnlyAnEnabledProviderMaySearch() async {
    let access = makeAccess(enabled: [.anthropic, .gemini])
    let shown = await cards {
      XCTAssertTrue(access.providerSearchAllowed(route: route()))
      XCTAssertFalse(access.providerSearchAllowed(route: route(.openAI)), "Not enabled")
      XCTAssertFalse(access.providerSearchAllowed(route: route(.gemini)), "Never Gemini")
      XCTAssertFalse(access.providerSearchAllowed(route: .local("model")))
      XCTAssertFalse(access.providerSearchAllowed(route: Route(mode: .cloud, providerID: "someone-else", modelID: "model",
                                                               usesNetwork: true)))
    }
    XCTAssertEqual(shown, [])
  }

  func testAModelMarkedUnavailableMayNotSearch() async {
    let access = makeAccess()
    let shown = await cards {
      XCTAssertTrue(access.providerSearchAllowed(route: route()))
      access.markUnavailable(.anthropic, modelID: "model")
      XCTAssertFalse(access.providerSearchAllowed(route: route()))
      XCTAssertTrue(access.providerSearchAllowed(route: route(model: "another")))
      XCTAssertTrue(access.providerSearchAllowed(route: route(.openAI)), "The same model ID at another provider")
    }
    XCTAssertEqual(shown, [])
  }

  /// Declining isn't remembered, so the next turn asks again. Allowing covers this provider in this chat.
  func testSearchingAPrivateChatAsksUntilAllowed() async throws {
    let access = makeAccess()
    let route = route(), destination = try destination(route)
    let question = ToolPermission.providerSearchAfterMessages(provider: .anthropic)
    for (answers, allowed, asked) in [([ToolPermissionAnswer.deny], false, 1), ([.conversation], true, 1), ([], true, 0)] {
      permissions.startTurn()
      var answer: Bool?
      let shown = try await cards(answers) {
        answer = try await access.allowsProviderSearch(route: route, destination: destination, sessionID: chatA, holding: .files)
      }
      XCTAssertEqual(answer, allowed)
      XCTAssertEqual(shown.map(\.ask), Array(repeating: ToolPermissionRequest(permission: question, destination: destination,
                                                                              session: chatA, holding: .files).ask, count: asked))
      XCTAssertEqual(access.providerSearchGranted(route: route, destination: destination, sessionID: chatA), allowed)
    }
    let other = self.route(.openAI)
    XCTAssertFalse(access.providerSearchGranted(route: route, destination: destination, sessionID: chatB), "Another chat")
    XCTAssertFalse(access.providerSearchGranted(route: other, destination: try self.destination(other), sessionID: chatA),
                   "Another provider")
    XCTAssertNil(permissions.pending, "Checking for a grant asks nothing")
  }
}

/// A location whose answer changes between turns.
@MainActor
private final class ChangingLocation: LocationProviding {
  var result: Result<ApproximateLocation, Error>
  init(_ result: Result<ApproximateLocation, Error>) { self.result = result }
  func currentLocation() async throws -> ApproximateLocation { try result.get() }
}
