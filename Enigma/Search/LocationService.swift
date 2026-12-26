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
  /// macOS's answer for Enigma, once the manager exists: see `refreshAuthorization()`.
  @Published private(set) var authorization = CLAuthorizationStatus.notDetermined {
    didSet { if authorization != oldValue { forgetMissingAccess() } }
  }
  var isDenied: Bool { authorization == .denied || authorization == .restricted }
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
  /// The questions waiting: they share one request.
  private var waiting: [UUID: CheckedContinuation<ApproximateLocation, Error>] = [:]
  @Published private var phase = LocationPhase.idle
  /// The current phase's time limit.
  private var timer: Task<Void, Never>?
  /// How the last question's request ended.
  @Published private var lastResult: LocationResult?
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
    if isEnabled, isAllowed, lastResult == .unavailable { lastResult = nil }
  }

  static let deniedStatus = "macOS doesn’t let Enigma use your location. Choose Turn on… for Location in Settings → Privacy."

  /// What Settings says under the switch.
  var status: String {
    if phase.isUnderWay { return "Finding your location…" }
    if isEnabled, isDenied { return Self.deniedStatus }
    return switch lastResult {
    case nil: "Location is requested only for nearby questions."
    case .used: "Location was used for your last nearby question."
    case .cancelled: "Location request cancelled."
    case .unavailable: LocationError.unavailable.localizedDescription
    }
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
        if !phase.isUnderWay { startRequest() }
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
    let manager = locationManager()
    switch manager.authorizationStatus {
    case .denied, .restricted: finish(.failure(LocationError.unavailable))
    case .notDetermined:
      // Asking for a location alone fails with `denied` while the prompt is up (checked on macOS 27):
      // ask first, and request the location once macOS has an answer.
      enter(.prompt, for: promptTimeout) { $0.finish(.failure(LocationError.unavailable)) }
      manager.requestWhenInUseAuthorization()
    default: requestFix(manager)
    }
  }

  /// Updates until a fix is good enough. `requestLocation()` would hold back every fix less precise
  /// than asked for until its own timeout, and a Mac, which locates by Wi-Fi, rarely gets to 10 m.
  private func requestFix(_ manager: CLLocationManager) {
    enter(.finding(until: .now + fixTimeout), for: fixTimeout) { $0.finish(.failure(LocationError.unavailable)) }
    manager.startUpdatingLocation()
  }

  /// Every phase has a time limit, and `onTimeout` belongs to it alone: the last phase's is cancelled here.
  private func enter(_ next: LocationPhase, for limit: Duration, onTimeout: @escaping @MainActor (LocationService) -> Void) {
    phase = next
    timer?.cancel()
    timer = Task { [weak self] in
      try? await Task.sleep(for: limit)
      // One cancelled as its sleep ended gets this far too.
      guard let self, !Task.isCancelled else { return }
      onTimeout(self)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard self.manager === manager else { return }
    authorization = manager.authorizationStatus
    switch manager.authorizationStatus {
    case .denied, .restricted: finish(.failure(LocationError.unavailable))
    case .notDetermined: return
    default: if case .prompt = phase { requestFix(manager) }
    }
  }

  /// Good enough at once: this recent and this precise. Otherwise the best fix within `settleTime` of the first.
  static let freshAge: TimeInterval = 60
  static let goodAccuracy: CLLocationAccuracy = 100

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard self.manager === manager else { return }
    let deadline: ContinuousClock.Instant
    var best: CLLocation?
    switch phase {
    case .finding(let until): deadline = until
    case .settling(let coarse, let until): (deadline, best) = (until, coarse)
    case .idle, .prompt, .address: return
    }
    for location in locations where location.horizontalAccuracy >= 0 && abs(location.timestamp.timeIntervalSinceNow) < 300 {
      if location.horizontalAccuracy <= Self.goodAccuracy, abs(location.timestamp.timeIntervalSinceNow) < Self.freshAge {
        return use(location)
      }
      if best.map({ location.horizontalAccuracy <= $0.horizontalAccuracy }) ?? true { best = location }
    }
    guard let best else { return }
    if case .finding = phase {
      // Never past the time limit, when a coarse fix still waiting for a better one is an answer.
      let end = min(.now + settleTime, deadline)
      enter(.settling(best, until: end), for: ContinuousClock.now.duration(to: end)) { service in
        if case .settling(let best, _) = service.phase { service.use(best) }
      }
    } else {
      phase = .settling(best, until: deadline)
    }
  }

  /// Finishes with `location` and its address, or without one that takes too long.
  private func use(_ location: CLLocation) {
    manager?.stopUpdatingLocation()
    // Reverse geocoding gets the rounded coordinate; the exact one stays on the Mac.
    let exact = location.coordinate
    let fallback = ApproximateLocation(latitude: exact.latitude, longitude: exact.longitude)
    let lookup = Task { [weak self, address] in
      let found = await address(CLLocation(latitude: fallback.latitude, longitude: fallback.longitude))
      // An older request's answer must not finish this one.
      guard let self, !Task.isCancelled else { return }
      finish(.success(found.map {
        ApproximateLocation(latitude: exact.latitude, longitude: exact.longitude, area: $0.area,
                            city: $0.city, region: $0.region, countryCode: $0.countryCode)
      } ?? fallback))
    }
    enter(.address(lookup: lookup), for: addressTimeout) { $0.finish(.success(fallback)) }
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
    let code = (error as? CLError)?.code
    guard self.manager === manager, code != .locationUnknown else { return }
    switch phase {
    // While its prompt is up, macOS reports `denied`, which isn't final.
    case .idle, .prompt, .address: return
    // As at the time limit, a coarse fix is an answer, unless the person just took access away.
    case .settling(let best, _) where code != .denied: use(best)
    case .finding, .settling: finish(.failure(LocationError.unavailable))
    }
  }

  private func finish(_ result: Result<ApproximateLocation, Error>) {
    let continuations = waiting.values
    guard !continuations.isEmpty else { return }
    waiting = [:]
    timer?.cancel()
    if case .address(let lookup) = phase { lookup.cancel() }
    phase = .idle
    // The manager stays, so a prompt still on screen keeps its answer for the next question.
    manager?.stopUpdatingLocation()
    lastResult = switch result {
    case .success: .used
    case .failure(let error): error is CancellationError ? .cancelled : .unavailable
    }
    for continuation in continuations { continuation.resume(with: result) }
  }
}
