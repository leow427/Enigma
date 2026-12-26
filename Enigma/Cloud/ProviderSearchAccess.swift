import Foundation

/// Whether a cloud provider may use its own web search (F30), and whether it may be told the user's
/// area (D87, D89). The chat works out what it holds and passes that in; this asks, and remembers.
@MainActor
final class ProviderSearchAccess {
  /// The providers whose own web search flagged cloud turns may use (F30). Tests pin either backend.
  private let enabledProviders: Set<CloudProviderID>
  /// Providers and models whose search was unavailable this run. Never saved.
  private var nativeWebSearchAvailability = NativeWebSearchAvailability()
  /// Chats and providers whose share-location card was declined (D89): their places, weather and
  /// web_search tools get no location until a later Allow. In memory only: never saved.
  private var declinedLocations: Set<String> = []
  private let toolPermissions: ToolPermissionCoordinator
  private let locationProvider: (any LocationProviding)?
  private var accountObserver: NSObjectProtocol?

  init(enabledProviders: Set<CloudProviderID>, toolPermissions: ToolPermissionCoordinator,
       locationProvider: (any LocationProviding)?, notificationCenter: NotificationCenter = .default) {
    self.enabledProviders = enabledProviders
    self.toolPermissions = toolPermissions
    self.locationProvider = locationProvider
    accountObserver = notificationCenter.addObserver(
      forName: .cloudAccountChanged, object: nil, queue: .main
    ) { [weak self] note in
      guard let provider = (note.object as? String).flatMap(CloudProviderID.init(rawValue:)) else { return }
      MainActor.assumeIsolated { self?.nativeWebSearchAvailability.forget(provider) }
    }
  }

  /// The area a provider-search turn may send, looked up on the Mac (F30, spec §2a): only for a nearby
  /// question in the user's own words, with Location on and an area found, once this provider is
  /// allowed on its card. Without it the instruction says to ask which city. Stop ends the turn.
  func providerSearchLocation(for prompt: String, route: Route, destination: ToolDestination,
                              sessionID: UUID) async throws -> ProviderSearchLocationAnswer {
    let before = isLocationDeclined(route: route, sessionID: sessionID) ? ProviderSearchLocationAnswer.declined : .notShared
    guard let provider = CloudProviderID(rawValue: route.providerID), let locationProvider,
          LocationIntent.needsLocation(ScreenSearchContext.question(prompt)) else { return before }
    let found: ApproximateLocation
    do {
      found = try await locationProvider.currentLocation()
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return before
    }
    try Task.checkCancellation()
    let location = found.providerSearchLocation
    guard !location.displayName.isEmpty else { return before }
    // Another question on screen is answered no for this one, which the user then never saw.
    let isAsking = toolPermissions.pending != nil
    let allowed = await toolPermissions.authorize(.shareLocation(provider: provider, area: location.displayName),
                                                  destination: destination, session: sessionID)
    try Task.checkCancellation()
    if !allowed, isAsking { return before }
    // Remembered for this chat and provider until a later Allow (D89).
    let key = Self.locationDeclineKey(provider: provider, sessionID: sessionID)
    if allowed { declinedLocations.remove(key) } else { declinedLocations.insert(key) }
    return allowed ? .shared(location) : .declined
  }

  private static func locationDeclineKey(provider: CloudProviderID, sessionID: UUID) -> String {
    "\(sessionID.uuidString)|\(provider.rawValue)"
  }

  /// Whether this chat declined sharing its location with the route's provider (D89).
  func isLocationDeclined(route: Route, sessionID: UUID) -> Bool {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return declinedLocations.contains(Self.locationDeclineKey(provider: provider, sessionID: sessionID))
  }

  /// Whether a flagged cloud turn may use its provider's own web search (F30). In a chat holding
  /// message text, `allowsProviderSearch` asks first.
  func providerSearchAllowed(route: Route) -> Bool {
    guard route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return NativeWebSearch.isAllowed(provider: provider, modelID: route.modelID,
                                     enabledProviders: enabledProviders, availability: nativeWebSearchAvailability)
  }

  /// The provider-search card (owner, 2026-10-29): the provider's queries run on its servers, where
  /// no card can ask, so in a chat with something private the user allows the search itself, per
  /// provider. A grant answers without a card; Stop while it shows ends the turn.
  func allowsProviderSearch(route: Route, destination: ToolDestination, sessionID: UUID,
                            holding: ToolPermissionRequest.Holding) async throws -> Bool {
    guard let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    let allowed = await toolPermissions.authorize(.providerSearchAfterMessages(provider: provider),
                                                  destination: destination, session: sessionID, holding: holding)
    try Task.checkCancellation()
    return allowed
  }

  func providerSearchGranted(route: Route, destination: ToolDestination, sessionID: UUID) -> Bool {
    guard let provider = CloudProviderID(rawValue: route.providerID) else { return false }
    return toolPermissions.store.isGranted(.providerSearchAfterMessages(provider: provider), destination: destination,
                                           session: sessionID)
  }

  /// The provider said this model can't search, so later turns skip its search.
  func markUnavailable(_ provider: CloudProviderID, modelID: String) {
    nativeWebSearchAvailability.markUnavailable(provider, modelID: modelID)
  }
}
