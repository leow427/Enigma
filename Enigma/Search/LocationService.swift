import Combine
@preconcurrency import CoreLocation
import Foundation
import MapKit

struct ApproximateLocation: Equatable, Sendable {
  /// The area when reverse geocoding found no city.
  static let unknownArea = "current area"
  let area: String
  /// Rounded to 2 decimals, about 1 km: what Apple Maps, Open-Meteo and reverse geocoding get.
  let latitude: Double
  let longitude: Double
  var coordinate: SearchCoordinate { SearchCoordinate(latitude: latitude, longitude: longitude) }
  /// As Location Services gave it, for the model answering a nearby question, local or cloud (owner,
  /// 2026-10-31). Never sent to a search site, Apple Maps or Open-Meteo.
  let exactCoordinate: SearchCoordinate
  /// The geocoded parts a provider's search may get (F30), when the geocoder gave them.
  var city: String?
  var region: String?
  /// ISO 3166-1 alpha-2.
  var countryCode: String?
  /// What search sites get for "near me" (F29): the area with its context, such as "Austin, TX", since they
  /// never get coordinates. Nil when reverse geocoding found nothing.
  var searchCity: String? { area == Self.unknownArea ? nil : area }
  /// The location line the model gets with a nearby question: the exact coordinate.
  var modelContext: String {
    let exact = String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"),
                       exactCoordinate.latitude, exactCoordinate.longitude)
    return "Current location: \(area) (\(exact))"
  }

  /// What a provider's own web search gets once the user allows it (spec §2a): the area and this
  /// Mac's time zone. Coordinates stay on the Mac.
  var providerSearchLocation: ProviderSearchLocation {
    ProviderSearchLocation(city: city, region: region, countryCode: countryCode, timeZone: TimeZone.current.identifier)
  }

  init(latitude: Double, longitude: Double, area: String = ApproximateLocation.unknownArea,
       city: String? = nil, region: String? = nil, countryCode: String? = nil) {
    self.area = area
    exactCoordinate = SearchCoordinate(latitude: latitude, longitude: longitude)
    let latitude = (latitude * 100).rounded() / 100
    let longitude = (longitude * 100).rounded() / 100
    self.latitude = latitude
    self.longitude = longitude
    self.city = city
    self.region = region
    self.countryCode = countryCode
  }
}

enum LocationError: LocalizedError {
  case unavailable
  var errorDescription: String? {
    "Your location is unavailable. Include a city or area in your question, or enable location access in Settings."
  }
}

@MainActor
protocol LocationProviding: AnyObject {
  func currentLocation() async throws -> ApproximateLocation
}

/// A bounded, cancellable one-shot request. The service does not persist location.
@MainActor
final class LocationService: NSObject, ObservableObject, @MainActor CLLocationManagerDelegate, LocationProviding {
  static let shared = LocationService()
  @Published var isEnabled: Bool {
    didSet {
      defaults.set(isEnabled, forKey: "location.enabled")
      if isEnabled { forgetMissingAccess() } else { finish(.failure(LocationError.unavailable)) }
    }
  }
  private static let usualStatus = "Location is requested only for nearby questions."
  @Published private(set) var status = LocationService.usualStatus
  /// macOS's answer for Enigma, once the manager exists: see `refreshAuthorization()`.
  @Published private(set) var authorization = CLAuthorizationStatus.notDetermined {
    didSet { if authorization != oldValue { forgetMissingAccess() } }
  }
  var isAllowed: Bool { authorization == .authorizedAlways }
  /// Location Services in System Settings, where access is allowed or denied.
  static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
  private let defaults: UserDefaults
  private let makeManager: () -> CLLocationManager
  private let openSettings: (URL) -> Void
  /// How long a request waits for macOS's prompt to be answered, then for a location.
  private let promptTimeout: Duration
  private let fixTimeout: Duration
  /// One manager for the app's life: one released while macOS's prompt is up drops the answer, so the
  /// prompt came back on every question and Enigma never joined the Location Services list.
  private var manager: CLLocationManager?
  /// The request is waiting for the prompt's answer; macOS reports `denied` meanwhile, which isn't final.
  private var awaitingAuthorization = false
  /// The questions waiting: they share one request.
  private var waiting: [UUID: CheckedContinuation<ApproximateLocation, Error>] = [:]
  /// The request under way, for its timers and address.
  private var requestID: UUID?
  private var timeout: Task<Void, Never>?
  /// The best fix so far, until the first is good enough or `settleTime` is up.
  private var best: CLLocation?
  private var settle: Task<Void, Never>?
  /// The address lookup for the chosen fix.
  private var lookup: Task<Void, Never>?
  private let settleTime: Duration
  private let addressTimeout: Duration
  /// The address of a rounded coordinate, or nil.
  private let address: @MainActor (CLLocation) async -> Address?

  init(defaults: UserDefaults = EnigmaStorage.defaults, makeManager: @escaping () -> CLLocationManager = { CLLocationManager() },
       openSettings: @escaping (URL) -> Void = { _ = NSWorkspace.shared.open($0) },
       promptTimeout: Duration = .seconds(60), fixTimeout: Duration = .seconds(20),
       settleTime: Duration = .seconds(2), addressTimeout: Duration = .seconds(2),
       address: @escaping @MainActor (CLLocation) async -> Address? = LocationService.liveAddress) {
    self.defaults = defaults
    self.makeManager = makeManager
    self.openSettings = openSettings
    self.promptTimeout = promptTimeout
    self.fixTimeout = fixTimeout
    self.settleTime = settleTime
    self.addressTimeout = addressTimeout
    self.address = address
    isEnabled = defaults.object(forKey: "location.enabled") as? Bool ?? true
    super.init()
  }

  /// Once location is on, the last question's "enable location access" no longer holds.
  private func forgetMissingAccess() {
    if isEnabled, isAllowed, status == LocationError.unavailable.localizedDescription { status = Self.usualStatus }
  }

  /// Made on first use, never at launch, and kept.
  private func locationManager() -> CLLocationManager {
    if let manager { return manager }
    let manager = makeManager()
    // Precise, for the model (owner, 2026-10-31); search sites, Apple Maps and Open-Meteo get it rounded.
    manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    manager.delegate = self
    self.manager = manager
    authorization = manager.authorizationStatus
    return manager
  }

  /// Reads macOS's answer for the Permissions row and the tour; asks nothing.
  func refreshAuthorization() {
    authorization = locationManager().authorizationStatus
  }

  /// Turn on…: macOS's own prompt before it has an answer, Location Services in System Settings after.
  /// Only asks: no location is requested.
  func requestAccess() {
    let manager = locationManager()
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      openSettings(Self.privacySettingsURL)
    }
  }

  /// Questions asked at the same time share one request; stopping one leaves the others waiting.
  func currentLocation() async throws -> ApproximateLocation {
    try Task.checkCancellation()
    guard isEnabled else { throw LocationError.unavailable }
    let id = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
        waiting[id] = continuation
        if requestID == nil { startRequest() }
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        guard let self, let continuation = waiting[id] else { return }
        guard waiting.count == 1 else {
          waiting[id] = nil
          continuation.resume(throwing: CancellationError())
          return
        }
        finish(.failure(CancellationError()))
      }
    }
  }

  private func startRequest() {
    let id = UUID()
    requestID = id
    let manager = locationManager()
    status = "Finding your location…"
    switch manager.authorizationStatus {
    case .denied, .restricted: finish(.failure(LocationError.unavailable))
    case .notDetermined:
      // Asking for a location alone fails with `denied` while the prompt is up (checked on macOS 27):
      // ask first, and request the location once macOS has an answer.
      awaitingAuthorization = true
      startTimeout(promptTimeout, id: id)
      manager.requestWhenInUseAuthorization()
    default: requestFix(manager, id: id)
    }
  }

  /// Updates until a fix is good enough. `requestLocation()` would hold back every fix less precise
  /// than asked for until its own timeout, and a Mac, which locates by Wi-Fi, rarely gets to 10 m.
  private func requestFix(_ manager: CLLocationManager, id: UUID) {
    awaitingAuthorization = false
    startTimeout(fixTimeout, id: id)
    manager.startUpdatingLocation()
  }

  private func startTimeout(_ duration: Duration, id: UUID) {
    timeout?.cancel()
    timeout = after(duration, id: id) { service in
      // A coarse fix still waiting for a better one is an answer.
      if let best = service.best { service.use(best, id: id) } else { service.finish(.failure(LocationError.unavailable)) }
    }
  }

  private func after(_ duration: Duration, id: UUID, _ action: @escaping @MainActor (LocationService) -> Void) -> Task<Void, Never> {
    Task { [weak self] in
      do { try await Task.sleep(for: duration) } catch { return }
      guard let self, requestID == id else { return }
      action(self)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard self.manager === manager else { return }
    authorization = manager.authorizationStatus
    guard let id = requestID else { return }
    switch manager.authorizationStatus {
    case .denied, .restricted: finish(.failure(LocationError.unavailable))
    case .notDetermined: return
    default: if awaitingAuthorization { requestFix(manager, id: id) }
    }
  }

  /// Good enough at once: this recent and this precise. Otherwise the best fix within `settleTime` of the first.
  static let freshAge: TimeInterval = 60
  static let goodAccuracy: CLLocationAccuracy = 100

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard self.manager === manager, let id = requestID, lookup == nil else { return }
    for location in locations where location.horizontalAccuracy >= 0 && abs(location.timestamp.timeIntervalSinceNow) < 300 {
      if location.horizontalAccuracy <= Self.goodAccuracy, abs(location.timestamp.timeIntervalSinceNow) < Self.freshAge {
        return use(location, id: id)
      }
      if best.map({ location.horizontalAccuracy <= $0.horizontalAccuracy }) ?? true { best = location }
    }
    if best != nil, settle == nil {
      settle = after(settleTime, id: id) { service in
        if let best = service.best { service.use(best, id: id) }
      }
    }
  }

  /// Finishes with `location` and its address, or without one that takes too long.
  private func use(_ location: CLLocation, id: UUID) {
    manager?.stopUpdatingLocation()
    settle?.cancel()
    // Reverse geocoding gets the rounded coordinate; the exact one stays on the Mac.
    let exact = location.coordinate
    let fallback = ApproximateLocation(latitude: exact.latitude, longitude: exact.longitude)
    timeout?.cancel()
    timeout = after(addressTimeout, id: id) { $0.finish(.success(fallback)) }
    lookup = Task { [weak self, address] in
      let found = await address(CLLocation(latitude: fallback.latitude, longitude: fallback.longitude))
      // An older request's answer must not finish this one.
      guard let self, requestID == id else { return }
      finish(.success(found.map {
        ApproximateLocation(latitude: exact.latitude, longitude: exact.longitude, area: $0.area,
                            city: $0.city, region: $0.region, countryCode: $0.countryCode)
      } ?? fallback))
    }
  }

  struct Address: Sendable {
    let area: String
    var city: String?
    var region: String?
    var countryCode: String?
  }

  static func liveAddress(_ location: CLLocation) async -> Address? {
    // Used on the main actor only; the cancel handler just can't say so.
    guard let made = MKReverseGeocodingRequest(location: location) else { return nil }
    nonisolated(unsafe) let request = made
    // A cancelled request never calls back, so the cancellation answers for it.
    let answer = OneAnswer<Address?>()
    return try? await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        answer.set(continuation)
        request.getMapItems { items, _ in
          let address = items?.first?.addressRepresentations
          let area = address?.cityWithContext ?? ""
          answer.resume(with: .success(area.isEmpty ? nil : Address(
            area: area, city: address?.cityName,
            region: region(cityWithContext: area, city: address?.cityName, country: address?.regionName),
            countryCode: address?.region?.identifier)))
        }
      }
    } onCancel: {
      answer.resume(with: .failure(CancellationError()))
      Task { @MainActor in request.cancel() }
    }
  }

  /// The state or province in "Cupertino, CA": what follows the city, unless it's the country.
  nonisolated static func region(cityWithContext: String, city: String?, country: String?) -> String? {
    guard let city, cityWithContext.hasPrefix(city + ", ") else { return nil }
    let rest = cityWithContext.dropFirst(city.count + 2).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty || rest == country ? nil : rest
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    // Unknown for now: Core Location keeps trying, and the time limit still ends it.
    guard self.manager === manager, !awaitingAuthorization, lookup == nil,
          (error as? CLError)?.code != .locationUnknown else { return }
    finish(.failure(LocationError.unavailable))
  }

  private func finish(_ result: Result<ApproximateLocation, Error>) {
    guard requestID != nil else { return }
    let continuations = waiting.values
    waiting = [:]
    requestID = nil
    timeout?.cancel()
    timeout = nil
    settle?.cancel()
    settle = nil
    best = nil
    lookup?.cancel()
    lookup = nil
    awaitingAuthorization = false
    // The manager stays, so a prompt still on screen keeps its answer for the next question.
    manager?.stopUpdatingLocation()
    switch result {
    case .success: status = "Location was used for your last nearby question."
    case .failure(let error): status = error is CancellationError ? "Location request cancelled." : LocationError.unavailable.localizedDescription
    }
    for continuation in continuations { continuation.resume(with: result) }
  }
}
