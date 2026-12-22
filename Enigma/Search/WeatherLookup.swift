import Foundation

/// The units weather and distances use: the Mac's measurement system and temperature setting (spec §6.4).
struct MeasurementUnits: Equatable, Sendable {
  var miles = false
  var inches = false
  var fahrenheit = false

  static let metric = Self()
  static let us = Self(miles: true, inches: true, fahrenheit: true)
  /// Miles, with rain in millimetres and degrees Celsius.
  static let uk = Self(miles: true)

  static var current: Self { Self(locale: .current) }

  init(miles: Bool = false, inches: Bool = false, fahrenheit: Bool = false) {
    self.miles = miles
    self.inches = inches
    self.fahrenheit = fahrenheit
  }

  /// The temperature unit is its own choice in System Settings.
  init(locale: Locale) {
    self = locale.measurementSystem == .us ? .us : locale.measurementSystem == .uk ? .uk : .metric
    fahrenheit = UnitTemperature(forLocale: locale) == .fahrenheit
  }
}

/// Open-Meteo's forecast response (spec §6.4). Date-times are local to the place, without an
/// offset; `utcOffsetSeconds` gives their offset and `timezone` the place's time zone (CP0's Q8).
struct WeatherForecast: Decodable, Equatable, Sendable {
  struct Current: Decodable, Equatable, Sendable {
    let time: String
    let temperature: Double?
    let apparentTemperature: Double?
    let relativeHumidity: Double?
    let precipitation: Double?
    let weatherCode: Int?
    let windSpeed: Double?
    /// 1 by day, 0 at night (F36's sky).
    var isDay: Int? = nil

    enum CodingKeys: String, CodingKey {
      case time, precipitation
      case temperature = "temperature_2m", apparentTemperature = "apparent_temperature"
      case relativeHumidity = "relative_humidity_2m", weatherCode = "weather_code", windSpeed = "wind_speed_10m"
      case isDay = "is_day"
    }
  }

  struct Hourly: Decodable, Equatable, Sendable {
    let time: [String]
    let temperature: [Double?]
    let precipitationProbability: [Double?]
    let weatherCode: [Int?]
    /// 1 by day, 0 at night, for the card's hourly icons.
    var isDay: [Int?]? = nil

    enum CodingKeys: String, CodingKey {
      case time
      case temperature = "temperature_2m", precipitationProbability = "precipitation_probability"
      case weatherCode = "weather_code", isDay = "is_day"
    }
  }

  struct Daily: Decodable, Equatable, Sendable {
    /// Calendar dates (`2026-11-02`), never shifted by an offset.
    let time: [String]
    let weatherCode: [Int?]
    let temperatureMax: [Double?]
    let temperatureMin: [Double?]
    let precipitationProbabilityMax: [Double?]
    let precipitationSum: [Double?]
    let sunrise: [String?]
    let sunset: [String?]
    let uvIndexMax: [Double?]
    let windSpeedMax: [Double?]
    /// Centimetres, or inches in US units (F36's snow amount).
    var snowfallSum: [Double?]? = nil

    enum CodingKeys: String, CodingKey {
      case time, sunrise, sunset
      case snowfallSum = "snowfall_sum"
      case weatherCode = "weather_code", temperatureMax = "temperature_2m_max", temperatureMin = "temperature_2m_min"
      case precipitationProbabilityMax = "precipitation_probability_max", precipitationSum = "precipitation_sum"
      case uvIndexMax = "uv_index_max", windSpeedMax = "wind_speed_10m_max"
    }
  }

  /// Open-Meteo's unit labels, such as "°F", "mp/h" and "inch".
  struct Units: Decodable, Equatable, Sendable {
    let temperature: String?
    let relativeHumidity: String?
    let precipitation: String?
    let windSpeed: String?

    enum CodingKeys: String, CodingKey {
      case precipitation
      case temperature = "temperature_2m", relativeHumidity = "relative_humidity_2m", windSpeed = "wind_speed_10m"
    }
  }

  let current: Current
  let hourly: Hourly
  let daily: Daily
  let currentUnits: Units
  let utcOffsetSeconds: Int
  let timezone: String

  enum CodingKeys: String, CodingKey {
    case current, hourly, daily, timezone
    case currentUnits = "current_units", utcOffsetSeconds = "utc_offset_seconds"
  }
}

protocol WeatherLooking: Sendable {
  func forecast(at coordinate: SearchCoordinate, units: MeasurementUnits) async throws -> WeatherForecast
}

/// What went wrong with Open-Meteo, in words a capable model passes on.
enum WeatherLookupError: LocalizedError, Equatable {
  case timedOut, unreachable, invalidResponse
  case failed(Int)

  var errorDescription: String? {
    switch self {
    case .timedOut: "Open-Meteo didn't answer in time."
    case .unreachable: "Open-Meteo could not be reached."
    case .invalidResponse: "Open-Meteo returned an invalid response."
    case .failed(let status): "Open-Meteo failed (\(status))."
    }
  }
}

/// A time limit around one lookup; the loser is cancelled, and the caller's cancellation wins.
enum LookupTimeLimit {
  static func run<T: Sendable>(_ limit: Duration, clock: any Clock<Duration> = ContinuousClock(),
                               timeoutError: any Error & Sendable,
                               _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T?.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await clock.sleep(for: limit)
        return nil
      }
      defer { group.cancelAll() }
      guard let first = try await group.next(), let value = first else {
        try Task.checkCancellation()
        throw timeoutError
      }
      return value
    }
  }

  /// One GET through search's own session, as JSON-ish data, with Open-Meteo's errors.
  static func get(_ url: URL, client: any SearchHTTPClient, maximumBytes: Int) async throws -> Data {
    var request = URLRequest(url: url)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let response: SearchHTTPResponse
    do {
      response = try await client.send(request, maximumBytes: maximumBytes)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      throw WeatherLookupError.unreachable
    }
    guard response.statusCode == 200 else { throw WeatherLookupError.failed(response.statusCode) }
    guard !response.truncated else { throw WeatherLookupError.invalidResponse }
    return response.body
  }
}

/// Open-Meteo's forecast (spec §6.4): coordinates rounded to 2 decimals, within 3 s.
struct OpenMeteoWeather: WeatherLooking {
  static let timeout: Duration = .seconds(3)
  static let maximumBytes = 512 * 1_024

  private let client: any SearchHTTPClient
  private let clock: any Clock<Duration>

  init(client: any SearchHTTPClient = URLSessionSearchHTTPClient.live, clock: any Clock<Duration> = ContinuousClock()) {
    self.client = client
    self.clock = clock
  }

  static func url(for coordinate: SearchCoordinate, units: MeasurementUnits) -> URL {
    var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
    var items = [
      URLQueryItem(name: "latitude", value: rounded(coordinate.latitude)),
      URLQueryItem(name: "longitude", value: rounded(coordinate.longitude)),
      URLQueryItem(name: "current",
                   value: "temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,wind_speed_10m,is_day"),
      URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day"),
      URLQueryItem(name: "daily",
                   value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max,wind_speed_10m_max,snowfall_sum"),
      URLQueryItem(name: "timezone", value: "auto"),
      URLQueryItem(name: "forecast_days", value: "7"),
    ]
    if units.fahrenheit { items.append(URLQueryItem(name: "temperature_unit", value: "fahrenheit")) }
    if units.miles { items.append(URLQueryItem(name: "wind_speed_unit", value: "mph")) }
    if units.inches { items.append(URLQueryItem(name: "precipitation_unit", value: "inch")) }
    components.queryItems = items
    return components.url!
  }

  /// About 1 km: 2 decimals, whatever the caller passed.
  static func rounded(_ value: Double) -> String {
    String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), (value * 100).rounded() / 100)
  }

  func forecast(at coordinate: SearchCoordinate, units: MeasurementUnits) async throws -> WeatherForecast {
    let url = Self.url(for: coordinate, units: units)
    let data = try await LookupTimeLimit.run(Self.timeout, clock: clock, timeoutError: WeatherLookupError.timedOut) {
      [client] in try await LookupTimeLimit.get(url, client: client, maximumBytes: Self.maximumBytes)
    }
    do {
      return try JSONDecoder().decode(WeatherForecast.self, from: data)
    } catch {
      throw WeatherLookupError.invalidResponse
    }
  }
}

protocol Geocoding: Sendable {
  /// The place's coordinate (rounded to 2 decimals) and its resolved name with country, or nil
  /// when nothing matches.
  func locate(_ place: String) async throws -> (coordinate: SearchCoordinate, name: String)?
}

/// Open-Meteo's geocoding (spec §6.4, CP0b's Q4), within 2 s in all. It asks for enough matches to
/// find a named state or country among them, and prefers an exact name, since a typo otherwise
/// resolves to another place (D81).
struct OpenMeteoGeocoder: Geocoding {
  static let timeout: Duration = .seconds(2)
  static let resultCount = 30
  static let maximumBytes = 256 * 1_024

  private let client: any SearchHTTPClient
  private let language: String
  private let clock: any Clock<Duration>

  init(client: any SearchHTTPClient = URLSessionSearchHTTPClient.live,
       language: String = Locale.current.language.languageCode?.identifier ?? "en",
       clock: any Clock<Duration> = ContinuousClock()) {
    self.client = client
    self.language = language
    self.clock = clock
  }

  struct Match: Decodable, Equatable, Sendable {
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let countryCode: String?
    let admin1: String?
    var admin2: String? = nil
    var admin3: String? = nil
    var population: Int? = nil
    /// GeoNames' kind of place: "PPL…" is a town, "PCL…" a whole country.
    var featureCode: String? = nil

    enum CodingKeys: String, CodingKey {
      case name, latitude, longitude, country, admin1, admin2, admin3, population
      case countryCode = "country_code", featureCode = "feature_code"
    }

    /// "Paris, Île-de-France Region, France": name, region and country as returned.
    var displayName: String {
      var parts = [name]
      if let admin1, !admin1.isEmpty, admin1 != name { parts.append(admin1) }
      if let country, !country.isEmpty, country != name { parts.append(country) }
      return parts.joined(separator: ", ")
    }
  }

  private struct Response: Decodable {
    let results: [Entry]?
    /// A match without coordinates is skipped; the others still count.
    struct Entry: Decodable {
      let match: Match?
      init(from decoder: Decoder) throws { match = try? Match(from: decoder) }
    }
  }

  func url(for name: String, language: String? = nil) -> URL {
    var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
    components.queryItems = [URLQueryItem(name: "name", value: name),
                             URLQueryItem(name: "count", value: String(Self.resultCount)),
                             URLQueryItem(name: "language", value: language ?? self.language),
                             URLQueryItem(name: "format", value: "json")]
    return components.url!
  }

  func locate(_ place: String) async throws -> (coordinate: SearchCoordinate, name: String)? {
    let best = try await LookupTimeLimit.run(Self.timeout, clock: clock, timeoutError: WeatherLookupError.timedOut) {
      try await find(place)
    }
    return best.map { best in
      (SearchCoordinate(latitude: (best.latitude * 100).rounded() / 100,
                        longitude: (best.longitude * 100).rounded() / 100), best.displayName)
    }
  }

  private func find(_ place: String) async throws -> Match? {
    // Open-Meteo matches names only: "springfield, illinois" is searched as "springfield".
    var parts = Self.parts(Self.alias(place) ?? place)
    // "boston, and should i bring an umbrella": the question goes on after the place.
    if let clause = parts.dropFirst().firstIndex(where: { part in
      Self.folded(part).split(separator: " ").first.map { Self.clauseWords.contains(String($0)) } ?? true
    }) { parts.removeSubrange(clause...) }
    guard var name = parts.first else { return nil }
    if parts.count > 1, let known = Self.alias(name).map(Self.parts) {
      // "soho, london" is the alias itself; "LA, CA" only needs the full name.
      if Self.folded(parts[1]) == Self.folded(known[0]) { parts = known; name = known[0] }
      else if !Self.districts.contains(Self.folded(name)) { name = known[0] }
    }
    // A state or country is no single town: only a city of the same name has a forecast ("New York",
    // "Washington", "Luxembourg"). "England" is also a town in Arkansas.
    if parts.count == 1, Self.isRegion(name) {
      return try await city(namedLike: name)
    }
    let words = name.split(separator: " ").map(String.init)
    // "san francisco ca" also starts the name of a town in Mexico, so the state comes off first.
    if parts.count == 1, words.count > 1, let state = words.last, Self.states[Self.folded(state)] != nil {
      let town = words.dropLast().joined(separator: " ")
      if let found = try await best(town, qualifiers: [state]), Self.isNamed(found, town) { return found }
    }
    if let found = try await best(name, qualifiers: Array(parts.dropFirst())) { return found }
    // "portland maine", "sydney new south wales": the last words name the state or country.
    guard parts.count == 1, words.count > 1 else { return nil }
    for count in 1...min(3, words.count - 1) {
      let qualifier = words.suffix(count).joined(separator: " ")
      let town = words.dropLast(count).joined(separator: " ")
      // "the uk", "northern england": nothing left that names a town.
      guard !Self.notATown.contains(Self.folded(town)) else { continue }
      // No comma says where the name ends, so the town must match exactly.
      if let found = try await best(town, qualifiers: [qualifier]), Self.isNamed(found, town) { return found }
    }
    return nil
  }

  /// The city that answers for a state or country, judged by its English name ("Singapur" in a German list).
  private func city(namedLike region: String) async throws -> Match? {
    async let own = language == "en" ? [] : try? matches(region, language: language)
    guard let city = Self.best(try await matches(region, language: "en"), name: region, qualifiers: []),
          Self.standsForRegion(city, name: region) else { return nil }
    return await own?.first { $0.latitude == city.latitude && $0.longitude == city.longitude } ?? city
  }

  /// The best match in the Mac's language and in English: "florence" and "cologne" name other
  /// towns in a German list, and states have German names there. The larger place wins.
  private func best(_ name: String, qualifiers: [String]) async throws -> Match? {
    guard language != "en" else { return Self.best(try await matches(name, language: "en"), name: name, qualifiers: qualifiers) }
    async let english = try? matches(name, language: "en")
    let own = try await matches(name, language: language)
    let local = Self.closest(own, name: name, qualifiers: qualifiers)
    guard let (other, rank) = Self.closest(await english ?? [], name: name, qualifiers: qualifiers) else { return local?.match }
    // "richmond, ca": California by its English name comes before Canada by its code.
    if let local, local.rank < rank || local.rank == rank && (local.match.population ?? 0) >= (other.population ?? 0) {
      return local.match
    }
    // The same place under its name in the Mac's language.
    return own.first { $0.latitude == other.latitude && $0.longitude == other.longitude } ?? other
  }

  private func matches(_ name: String, language: String) async throws -> [Match] {
    let data = try await LookupTimeLimit.get(url(for: name, language: language), client: client, maximumBytes: Self.maximumBytes)
    do {
      return try JSONDecoder().decode(Response.self, from: data).results?.compactMap(\.match) ?? []
    } catch {
      throw WeatherLookupError.invalidResponse
    }
  }

  /// Among the matches in every named state or country, or nil when there is none: an exact name,
  /// unless the first match is a far larger place ("Washington" is Washington D.C.).
  static func best(_ matches: [Match], name: String, qualifiers: [String]) -> Match? {
    closest(matches, name: name, qualifiers: qualifiers)?.match
  }

  private static func closest(_ matches: [Match], name: String, qualifiers: [String]) -> (match: Match, rank: Int)? {
    let areas = qualifiers.map(area).filter { !$0.isEmpty }
    let ranked = matches.compactMap { match -> (match: Match, rank: Int)? in
      // A country is an area, not a place with one forecast.
      guard match.featureCode?.hasPrefix("PCL") != true else { return nil }
      var total = 0
      for (index, qualifier) in areas.enumerated() {
        if let rank = rank(match, in: qualifier) { total += rank; continue }
        // "Kyoto, Kyoto Prefecture, Japan": a part Open-Meteo doesn't know can stand before the last one.
        guard index < areas.count - 1, !isRegion(qualifier) else { return nil }
        total += 3
      }
      return (match, total)
    }
    guard let closest = ranked.map(\.rank).min() else { return nil }
    let fitting = ranked.filter { $0.rank == closest }.map(\.match)
    guard let first = fitting.first else { return nil }
    let wanted = folded(name)
    guard let exact = fitting.first(where: { folded($0.name) == wanted }) else { return (first, closest) }
    // Without a population there's nothing to compare, so only a large city comes first.
    let farLarger = exact.population.map { 10 * max($0, 1) } ?? 100_000
    return ((first.population ?? 0) > farLarger ? first : exact, closest)
  }

  private static func isNamed(_ match: Match, _ name: String) -> Bool { folded(match.name) == folded(name) }

  /// Whether a town can answer for the state or country it shares a name with: a large city, or a
  /// capital such as Mexico City. Franceville isn't France, nor Indianapolis India.
  private static func standsForRegion(_ match: Match, name: String) -> Bool {
    if match.featureCode == "PPLC", folded(match.name).hasPrefix(withoutThe(folded(name)) + " ") { return true }
    return isNamed(match, name) && ((match.population ?? 0) >= 100_000 || match.featureCode == "PPLC")
  }

  private static func parts(_ place: String) -> [String] {
    place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  }

  /// A state, country or city as `rank` compares it: "the bahamas" and "nyc" become "bahamas" and "new york".
  private static func area(_ qualifier: String) -> String {
    let name = withoutThe(folded(qualifier))
    if states[name] == nil, let city = aliases[name].flatMap({ parts($0).first }) { return folded(city) }
    return name
  }

  private static func withoutThe(_ name: String) -> String { name.hasPrefix("the ") ? String(name.dropFirst(4)) : name }

  /// How closely a match fits a state, country or county: 0 is closest, nil isn't in it. A state
  /// comes before a country code, so CA, DE and IN are California, Delaware and Indiana first.
  private static func rank(_ match: Match, in qualifier: String) -> Int? {
    func named(_ area: String?) -> Bool {
      guard let area = area.map(folded) else { return false }
      return area == qualifier || area.hasPrefix(qualifier + " ") || area == "the " + qualifier
    }
    func inCounty(_ area: String?) -> Bool {
      guard let area = area.map(folded) else { return false }
      return area == qualifier || area + " county" == qualifier || area == qualifier + " county"
    }
    let code = match.countryCode.map(folded)
    if let states = states[qualifier], let admin1 = match.admin1.map(folded), states.contains(admin1) { return 0 }
    if named(match.admin1) || named(match.country) { return 0 }
    if let country = countries[qualifier] {
      // Places people also give a neighbour's name: Hong Kong, China and Belfast, Ireland.
      if code == country { return 0 }
      if country == "cn", code == "hk" || code == "mo" { return 1 }
      if country == "ie", match.admin1.map(folded) == "northern ireland" { return 1 }
    }
    if code == qualifier { return 1 }
    // "hyde park, london", before London, Ontario.
    if match.admin2.map(folded) == "greater " + qualifier { return 1 }
    // "springfield, washington" is the state, not Washington County in Kentucky, and "amsterdam,
    // holland" the country, not Holland Township in New Jersey.
    if stateNames.contains(qualifier) || states[qualifier] != nil || countries[qualifier] != nil { return nil }
    return inCounty(match.admin2) || inCounty(match.admin3) ? 2 : nil
  }

  /// Short and older names Open-Meteo doesn't know, or finds somewhere else.
  private static let aliases = ["la": "Los Angeles, California", "sf": "San Francisco, California", "nyc": "New York, New York",
    "dc": "Washington, DC", "philly": "Philadelphia, Pennsylvania", "vegas": "Las Vegas, Nevada", "kiev": "Kyiv",
    "bombay": "Mumbai", "calcutta": "Kolkata", "saint louis": "St. Louis, Missouri", "soho": "London, England",
    "bali": "Denpasar, Indonesia", "bangalore": "Bengaluru, India", "saigon": "Ho Chi Minh City", "rio": "Rio de Janeiro",
    "goa": "Vasco da Gama, India", "xian": "Xi'an, China", "queenstown": "Queenstown, New Zealand", "santa fe": "Santa Fe, New Mexico",
    "st paul": "Saint Paul, Minnesota", "quebec city": "Québec, Canada", "marrakech": "Marrakesh", "macau": "Macao",
    "washington dc": "Washington, DC", "soho london": "London, England", "hyde park london": "London, England",
    "galapagos": "Puerto Ayora, Ecuador", "galapagos islands": "Puerto Ayora, Ecuador"]
  private static func alias(_ place: String) -> String? { aliases[withoutThe(folded(place))] }
  /// Aliases for a part of a city: "soho, new york" is another one.
  private static let districts: Set<String> = ["soho"]
  /// What's left of "the uk" or "northern england" without its last word.
  private static let notATown: Set<String> = ["the", "north", "south", "east", "west", "central", "northern", "southern", "eastern",
    "western", "upstate", "downtown", "greater", "mainland", "rural", "all of", "most of", "parts of"]
  /// Words that carry a question on after a comma.
  private static let clauseWords: Set<String> = ["and", "or", "but", "so", "will", "should", "please", "do", "does", "is", "are",
    "what", "how", "when", "can", "could", "i", "i'm", "we", "also", "if", "then", "because", "thanks", "thank", "just", "tell", "give"]
  /// Country codes by English name. Open-Meteo has its own spellings ("Republic of Türkiye", "Czechia").
  private static let countries: [String: String] = {
    let english = Locale(identifier: "en_US")
    var codes: [String: String] = [:]
    for region in Locale.Region.isoRegions where region.identifier.count == 2 {
      if let name = english.localizedString(forRegionCode: region.identifier) { codes[folded(name)] = region.identifier.lowercased() }
    }
    for (name, code) in ["usa": "us", "america": "us", "uk": "gb", "britain": "gb", "great britain": "gb", "uae": "ae",
      "china": "cn", "congo": "cd", "turkey": "tr", "czech republic": "cz", "korea": "kr", "holland": "nl", "the netherlands": "nl", "burma": "mm",
      "myanmar": "mm", "macedonia": "mk", "ivory coast": "ci", "cape verde": "cv", "swaziland": "sz", "hong kong": "hk",
      "macau": "mo", "macao": "mo", "republic of ireland": "ie", "republic of korea": "kr", "the philippines": "ph", "palestine": "ps"] { codes[name] = code }
    // Also a US state, which comes first.
    codes["georgia"] = nil
    return codes
  }()
  /// US states, Canadian provinces, Australian states and the UK's countries by their usual abbreviations.
  private static let states: [String: [String]] = {
    let list = """
      AL Alabama;AK Alaska;AZ Arizona;AR Arkansas;CA California;CO Colorado;CT Connecticut;DE Delaware;FL Florida;GA Georgia;\
      HI Hawaii;ID Idaho;IL Illinois;IN Indiana;IA Iowa;KS Kansas;KY Kentucky;LA Louisiana;ME Maine;MD Maryland;\
      MA Massachusetts;MI Michigan;MN Minnesota;MS Mississippi;MO Missouri;MT Montana;NE Nebraska;NV Nevada;\
      NH New Hampshire;NJ New Jersey;NM New Mexico;NY New York;NC North Carolina;ND North Dakota;OH Ohio;OK Oklahoma;\
      OR Oregon;PA Pennsylvania;RI Rhode Island;SC South Carolina;SD South Dakota;TN Tennessee;TX Texas;UT Utah;VT Vermont;\
      VA Virginia;WA Washington;WV West Virginia;WI Wisconsin;WY Wyoming;DC District of Columbia;BC British Columbia;\
      ON Ontario;QC Quebec;AB Alberta;MB Manitoba;SK Saskatchewan;NS Nova Scotia;NB New Brunswick;\
      NL Newfoundland and Labrador;PE Prince Edward Island;NSW New South Wales;VIC Victoria;QLD Queensland;\
      WA Western Australia;SA South Australia;TAS Tasmania;ACT Australian Capital Territory;NT Northern Territory;\
      NT Northwest Territories;YT Yukon;NU Nunavut;NI Northern Ireland;ENG England;SCO Scotland;WAL Wales;\
      MASS Massachusetts;CALIF California;PENN Pennsylvania;CONN Connecticut
      """
    return Dictionary(grouping: list.split(separator: ";").map { $0.split(separator: " ", maxSplits: 1) },
                      by: { folded(String($0[0])) }).mapValues { $0.map { folded(String($0[1])) } }
  }()
  private static let stateNames = Set(states.values.joined())

  /// Whether `text` is a state or country, by name or abbreviation.
  static func isRegion(_ text: String) -> Bool {
    let area = withoutThe(folded(text))
    return states[area] != nil || stateNames.contains(area) || countries[area] != nil || area == "georgia"
  }

  /// Lowercased words without accents or punctuation; "D.C.", "U.S.A." and "U.K." lose their dots.
  private static func folded(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .replacing(/\b(?:[a-z]\.){2,}/) { $0.output.filter { $0 != "." } }
      .split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
  }
}

/// The forecast as words, for the small models' excerpt and `get_weather`'s JSON (spec §6.2, §6.4).
struct WeatherReport: Encodable, Equatable, Sendable {
  struct Now: Encodable, Equatable, Sendable {
    let temperature: String
    let feelsLike: String
    let conditions: String
    let humidity: String
    let wind: String
    let precipitation: String

    enum CodingKeys: String, CodingKey {
      case temperature, conditions, humidity, wind, precipitation
      case feelsLike = "feels_like"
    }
  }

  struct Hour: Encodable, Equatable, Sendable {
    let time: String
    let temperature: String
    let conditions: String
    let precipitationChance: String

    enum CodingKeys: String, CodingKey {
      case time, temperature, conditions
      case precipitationChance = "precipitation_chance"
    }
  }

  struct Day: Encodable, Equatable, Sendable {
    let date: String
    let conditions: String
    let high: String
    let low: String
    let precipitationChance: String
    let precipitation: String
    let uvIndex: String
    let maximumWind: String
    let sunrise: String
    let sunset: String

    enum CodingKeys: String, CodingKey {
      case date, conditions, high, low, precipitation, sunrise, sunset
      case precipitationChance = "precipitation_chance", uvIndex = "uv_index", maximumWind = "maximum_wind"
    }
  }

  let place: String
  let timeZone: String
  let now: Now
  let next24Hours: [Hour]
  let next7Days: [Day]

  enum CodingKeys: String, CodingKey {
    case place, now
    case timeZone = "time_zone", next24Hours = "next_24_hours", next7Days = "next_7_days"
  }
}

enum WeatherLookup {
  static let source = WebSearchSource(title: "Open-Meteo forecast", url: URL(string: "https://open-meteo.com/")!)
  /// The next 24 hours, in 3-hour steps.
  static let hourSteps = 8, hourStride = 3

  /// Open-Meteo's WMO weather codes, as its documentation words them.
  static func description(forCode code: Int) -> String {
    switch code {
    case 0: "clear sky"
    case 1: "mainly clear"
    case 2: "partly cloudy"
    case 3: "overcast"
    case 45: "fog"
    case 48: "freezing fog"
    case 51: "light drizzle"
    case 53: "drizzle"
    case 55: "heavy drizzle"
    case 56: "light freezing drizzle"
    case 57: "freezing drizzle"
    case 61: "light rain"
    case 63: "rain"
    case 65: "heavy rain"
    case 66: "light freezing rain"
    case 67: "freezing rain"
    case 71: "light snow"
    case 73: "snow"
    case 75: "heavy snow"
    case 77: "snow grains"
    case 80: "light showers"
    case 81: "showers"
    case 82: "violent showers"
    case 85: "light snow showers"
    case 86: "snow showers"
    case 95: "thunderstorm"
    case 96, 99: "thunderstorm with hail"
    default: "unknown conditions"
    }
  }

  /// The forecast in words: now, the next 24 hours from the current hour, and 7 days. Date-times
  /// are parsed with the response's offset and shown in the place's time zone; days stay dates.
  static func report(_ forecast: WeatherForecast, placeName: String, now: Date) -> WeatherReport {
    let offset = TimeZone(secondsFromGMT: forecast.utcOffsetSeconds) ?? .gmt
    let local = TimeZone(identifier: forecast.timezone) ?? offset
    let parse = formatter("yyyy-MM-dd'T'HH:mm", offset)
    let hourLabel = formatter("EEE HH:mm", local)
    let clockLabel = formatter("HH:mm", local)
    let dateParse = formatter("yyyy-MM-dd", .gmt)
    let dateLabel = formatter("EEE d MMM", .gmt)
    let units = forecast.currentUnits
    let temperature = units.temperature ?? ""
    let wind = units.windSpeed ?? ""
    let rain = units.precipitation ?? ""

    let current = forecast.current
    let nowLine = WeatherReport.Now(
      temperature: number(current.temperature, temperature), feelsLike: number(current.apparentTemperature, temperature),
      conditions: current.weatherCode.map(description(forCode:)) ?? "unknown conditions",
      humidity: number(current.relativeHumidity, units.relativeHumidity ?? "%", decimals: 0),
      wind: number(current.windSpeed, wind, spaced: true), precipitation: amount(current.precipitation, rain))

    let hourly = forecast.hourly
    let start = hourly.time.firstIndex { text in
      parse.date(from: text).map { $0.addingTimeInterval(3_600) > now } ?? false
    } ?? hourly.time.count
    let hours = stride(from: start, to: hourly.time.count, by: hourStride).prefix(hourSteps).map { index in
      WeatherReport.Hour(
        time: parse.date(from: hourly.time[index]).map(hourLabel.string(from:)) ?? hourly.time[index],
        temperature: number(element(hourly.temperature, index), temperature),
        conditions: element(hourly.weatherCode, index).map(description(forCode:)) ?? "unknown conditions",
        precipitationChance: number(element(hourly.precipitationProbability, index), "%", decimals: 0))
    }

    let daily = forecast.daily
    let days = daily.time.indices.map { index in
      WeatherReport.Day(
        date: dateParse.date(from: daily.time[index]).map(dateLabel.string(from:)) ?? daily.time[index],
        conditions: element(daily.weatherCode, index).map(description(forCode:)) ?? "unknown conditions",
        high: number(element(daily.temperatureMax, index), temperature),
        low: number(element(daily.temperatureMin, index), temperature),
        precipitationChance: number(element(daily.precipitationProbabilityMax, index), "%", decimals: 0),
        precipitation: amount(element(daily.precipitationSum, index), rain),
        uvIndex: number(element(daily.uvIndexMax, index), ""),
        maximumWind: number(element(daily.windSpeedMax, index), wind, spaced: true),
        sunrise: sun(daily, index, parse).map { clockLabel.string(from: $0.rise) } ?? "none",
        sunset: sun(daily, index, parse).map { clockLabel.string(from: $0.set) } ?? "none")
    }
    return WeatherReport(place: placeName, timeZone: forecast.timezone, now: nowLine, next24Hours: hours, next7Days: days)
  }

  /// The small models' excerpt (kind `.weather`), sourced to Open-Meteo with no location.
  static func excerpt(_ forecast: WeatherForecast, placeName: String, now: Date) -> WebSearchResult {
    let report = report(forecast, placeName: placeName, now: now)
    var lines = ["Forecast for \(report.place) (local times)."]
    let current = report.now
    lines.append("Now: \(current.temperature), feels like \(current.feelsLike), \(current.conditions), humidity \(current.humidity), wind \(current.wind), precipitation \(current.precipitation).")
    lines.append("Next 24 hours:")
    lines += report.next24Hours.map { "- \($0.time): \($0.temperature), \($0.conditions), \($0.precipitationChance) chance of precipitation" }
    lines.append("Next 7 days:")
    lines += report.next7Days.map { day in
      "- \(day.date): \(day.conditions), high \(day.high), low \(day.low), \(day.precipitationChance) chance of precipitation, \(day.precipitation), UV \(day.uvIndex), wind up to \(day.maximumWind), sunrise \(day.sunrise), sunset \(day.sunset)"
    }
    return WebSearchResult(source: source, snippets: [lines.joined(separator: "\n")], site: "Open-Meteo", kind: .weather)
  }

  /// The day's sunrise and sunset, or nil when it has none: Open-Meteo gives midnight for both in the
  /// polar night, and midnights a day apart under the midnight sun.
  static func sun(_ daily: WeatherForecast.Daily, _ index: Int, _ parse: DateFormatter) -> (rise: Date, set: Date)? {
    guard let rise = element(daily.sunrise, index), let set = element(daily.sunset, index),
          rise != set, !(rise.hasSuffix("T00:00") && set.hasSuffix("T00:00")),
          let rise = parse.date(from: rise), let set = parse.date(from: set) else { return nil }
    return (rise, set)
  }

  // MARK: Formatting

  /// Parses the forecast's calendar dates (`2026-11-02`).
  static var dateParser: DateFormatter { formatter("yyyy-MM-dd", .gmt) }

  static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = format
    return formatter
  }

  private static func element<T>(_ values: [T?], _ index: Int) -> T? {
    values.indices.contains(index) ? values[index] : nil
  }

  private static func number(_ value: Double?, _ unit: String, decimals: Int = 1, spaced: Bool = false) -> String {
    guard let value else { return "unknown" }
    let text = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
    if unit.isEmpty { return text }
    return text + (spaced ? " " : "") + unit
  }

  /// Rain and snow: two decimals in inches, one in millimetres.
  private static func amount(_ value: Double?, _ unit: String) -> String {
    number(value, unit, decimals: unit == "inch" ? 2 : 1, spaced: true)
  }
}

// MARK: The weather card (F36)

/// Which forecast days a weather card shows: from `get_weather`'s dates, or from the question's
/// time words on the wording route. Days are the forecast's own dates, local to the place.
enum WeatherDays: Equatable, Sendable {
  case today, tomorrow, weekend, week
  /// Monday to Sunday after this week, and the weekend after the coming one.
  case nextWeek, nextWeekend
  /// "in 3 days", and "the next 3 days" from today.
  case inDays(Int), first(Int)
  /// "on the 25th", "December 25": the next such day.
  case date(month: Int?, day: Int)
  /// The next day with this weekday, today included: 1 is Sunday, 7 Saturday, as `Calendar`.
  case weekday(Int)
  /// `get_weather`'s range, as `YYYY-MM-DD`.
  case dates(start: String, end: String)

  private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

  private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
  private static let monthName = #"(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#
  private static let ordinal = #"(\d{1,2})(?:st|nd|rd|th)?"#
  private static let monthDay = try! NSRegularExpression(pattern: #"\b\#(monthName)\.? \#(ordinal)\b(?!:)"#)
  private static let dayMonth = try! NSRegularExpression(pattern: #"\b\#(ordinal) (?:of )?\#(monthName)\b"#)
  private static let dayOnly = try! NSRegularExpression(pattern: #"\bon the (\d{1,2})(?:st|nd|rd|th)\b"#)
  private static let inSomeDays = try! NSRegularExpression(pattern: #"\bin (a|an|one|two|three|four|five|six|seven|\d{1,3}) (day|week)s?\b"#)
  private static let nextDays = try! NSRegularExpression(pattern: #"\b(?:next|coming) (two|three|four|five|six|seven|\d{1,3}) days\b"#)

  private static func count(_ word: String) -> Int? {
    ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7][word] ?? Int(word)
  }

  /// A dated question's days, or nil when it names no date.
  private static func dated(_ text: String) -> WeatherDays? {
    func groups(_ pattern: NSRegularExpression) -> [String]? {
      guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
      return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
    func date(_ month: String?, _ day: String) -> WeatherDays? {
      guard let day = Int(day), (1...31).contains(day) else { return nil }
      return .date(month: month.flatMap { name in months.firstIndex { name.hasPrefix($0) } }.map { $0 + 1 }, day: day)
    }
    if text.contains(/\bday after tomorrow\b/) { return .inDays(2) }
    if let found = groups(monthDay) { return date(found[0], found[1]) }
    if let found = groups(dayMonth) { return date(found[1], found[0]) }
    if let found = groups(dayOnly) { return date(nil, found[0]) }
    if let found = groups(inSomeDays), let count = count(found[0]) { return .inDays(found[1] == "week" ? count * 7 : count) }
    if let found = groups(nextDays), let count = count(found[0]), count > 0 { return .first(count) }
    return nil
  }

  /// "this weekend", "next week", "in 3 days", "on the 25th", "tomorrow" or a weekday name, also as
  /// "this weekend's" or "tomorrow’s"; anything else is today.
  init(question: String) {
    let text = question.replacingOccurrences(of: "’", with: "'").lowercased()
    // Simple word boundaries, so "weekend's" still has "weekend" as a word.
    if let dated = Self.dated(text) {
      self = dated
    } else if text.contains(/\bnext weekend\b/.wordBoundaryKind(.simple)) {
      self = .nextWeekend
    } else if text.contains(/\bnext week\b/.wordBoundaryKind(.simple)) {
      self = .nextWeek
    } else if text.contains(/\bweekend\b/.wordBoundaryKind(.simple)) {
      self = .weekend
    } else if text.contains(/\b(?:week|next (?:7|seven) days)\b/.wordBoundaryKind(.simple)) {
      self = .week
    } else if text.contains(/\btomorrow\b/.wordBoundaryKind(.simple)) {
      self = .tomorrow
    } else if let index = Self.weekdays.firstIndex(where: { text.contains($0) }) {
      self = .weekday(index + 1)
    } else {
      self = .today
    }
  }

  /// The days asked for, counted from the forecast's first, or nil when that isn't known. They can
  /// run past the forecast.
  private func asked(from first: String) -> ClosedRange<Int>? {
    guard let start = WeatherLookup.dateParser.date(from: first), let weekday = Self.weekday(of: first) else { return nil }
    // Days until Monday and Saturday; both count today as this week's.
    let monday = weekday == 1 ? 1 : 9 - weekday, saturday = weekday == 1 ? -1 : 7 - weekday
    switch self {
    case .nextWeek: return monday...(monday + 6)
    case .nextWeekend: return (saturday + 7)...(saturday + 8)
    case .inDays(let count): return count...count
    case .first(let count): return 0...(count - 1)
    case .date(let month, let day):
      let calendar = Calendar.gregorianGMT
      let wanted = DateComponents(month: month, day: day)
      if calendar.date(start, matchesComponents: wanted) { return 0...0 }
      return calendar.nextDate(after: start, matching: wanted, matchingPolicy: .strict)
        .flatMap { calendar.dateComponents([.day], from: start, to: $0).day }.map { $0...$0 }
    default: return nil
    }
  }

  /// Whether some of the days asked for are later than the forecast's last.
  func runPast(_ dates: [String]) -> Bool {
    if case .dates(_, let end) = self { return dates.last.map { end > $0 } ?? false }
    guard let first = dates.first, let asked = asked(from: first) else { return false }
    return asked.upperBound >= dates.count
  }

  /// The days among the forecast's `dates`, or nil when none of them is in the forecast.
  func indices(in dates: [String]) -> ClosedRange<Int>? {
    guard let last = dates.indices.last else { return nil }
    switch self {
    case .nextWeek, .nextWeekend, .inDays, .first, .date:
      guard let asked = asked(from: dates[0]), asked.lowerBound <= last else { return nil }
      return asked.lowerBound...min(asked.upperBound, last)
    case .today: return 0...0
    case .tomorrow: return last >= 1 ? 1...1 : nil
    case .week: return 0...last
    case .weekend:
      // Saturday and Sunday, or Sunday alone once Saturday has passed.
      guard let start = dates.indices.first(where: { [7, 1].contains(Self.weekday(of: dates[$0])) }) else { return nil }
      return start...(Self.weekday(of: dates[start]) == 7 ? min(start + 1, last) : start)
    case .weekday(let day):
      return dates.indices.first { Self.weekday(of: dates[$0]) == day }.map { $0...$0 }
    case .dates(let start, let end):
      // ISO dates sort as text.
      guard let first = dates.firstIndex(where: { $0 >= start }), let final = dates.lastIndex(where: { $0 <= end }),
            first <= final else { return nil }
      return first...final
    }
  }

  static func weekday(of date: String) -> Int? {
    WeatherLookup.dateParser.date(from: date).map { Calendar.gregorianGMT.component(.weekday, from: $0) }
  }
}

/// What a weather card shows. Every figure comes from the Open-Meteo forecast, never from the
/// model's text, so the card can't show a made-up temperature. Session-only, like the map card.
struct WeatherCardModel: Equatable, Sendable, Identifiable {
  enum Sky: Equatable, Sendable, CaseIterable { case clear, partlyCloudy, overcast, fog, rain, snow, storm }
  /// Twilight is the 45 minutes either side of the day's sunrise and sunset.
  enum Light: Equatable, Sendable, CaseIterable { case day, twilight, night }

  struct Hour: Equatable, Sendable {
    var time: String
    var code: Int
    var isDay: Bool
    var temperature: Double
    var rainChance: Int?
  }

  struct Day: Equatable, Sendable {
    /// "Today", "Sat".
    var weekday: String
    var code: Int
    var high: Double
    var low: Double
    var rainChance: Int?
    var wind: Double?
  }

  enum Content: Equatable, Sendable {
    /// Today, from the current conditions.
    case now(temperature: Double, feelsLike: Double, high: Double, low: Double, rainChance: Int?, wind: Double?,
             hours: [Hour])
    /// A later single day, like tomorrow: its high, low and chance of rain instead of now. The
    /// amount is snow in snowy weather, otherwise rain.
    case day(high: Double, low: Double, rainChance: Int?, amount: Double?, wind: Double?, sunset: String?,
             hours: [Hour])
    /// One column per day, up to the forecast's 7.
    case days([Day])
  }

  /// The full place name, so two Portlands keep two cards.
  var id: String
  var place: String
  /// "Oregon, United States", for a place the question named.
  var region: String?
  /// "Now · Tue 3 Nov", "This weekend · Sat 7 – Sun 8 Nov".
  var caption: String
  /// The sky's weather code: now's, the day's, or the first day's.
  var code: Int
  var light: Light
  var units: MeasurementUnits = .metric
  var content: Content

  var sky: Sky { Self.sky(forCode: code) }
  var fullPlace: String { region.map { "\(place), \($0)" } ?? place }

  /// Steps of the hourly strip: the next 6 hours today, 06:00 to 21:00 on a later day.
  static let hourCount = 6
  static let laterDayHours = ["06", "09", "12", "15", "18", "21"]
  static let twilight: TimeInterval = 45 * 60

  /// The card for `days` of `forecast`, or nil when those days aren't in it or its figures are missing.
  /// `isNamed` shows the region of a place the question named, so a wrong match shows.
  init?(forecast: WeatherForecast, placeName: String, isNamed: Bool = false, days: WeatherDays, now: Date,
        locale: Locale = .autoupdatingCurrent) {
    let daily = forecast.daily
    guard let range = days.indices(in: daily.time) else { return nil }
    let offset = TimeZone(secondsFromGMT: forecast.utcOffsetSeconds) ?? .gmt
    let local = TimeZone(identifier: forecast.timezone) ?? offset
    let parse = WeatherLookup.formatter("yyyy-MM-dd'T'HH:mm", offset)
    // "4 PM" on the strip and "5:49 PM" for sunset, or "16:00" and "17:49" where the Mac's clock has 24
    // hours, like the time under each reply.
    // Looks for a 24-hour symbol, since a 12-hour format may have "B" ("下午") instead of "a".
    let has24Hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains { "Hk".contains($0) } == true
    let clock = WeatherLookup.formatter(has24Hours ? "HH:mm" : "h a", local)
    let sunsetClock = WeatherLookup.formatter(has24Hours ? "HH:mm" : "h:mm a", local)
    func element<T>(_ values: [T?]?, _ index: Int) -> T? {
      guard let values, values.indices.contains(index) else { return nil }
      return values[index]
    }
    func chance(_ value: Double?) -> Int? { value.map { Int($0.rounded()) } }
    func dayLabel(_ index: Int, _ format: String) -> String {
      WeatherLookup.dateParser.date(from: daily.time[index])
        .map(WeatherLookup.formatter(format, .gmt).string(from:)) ?? daily.time[index]
    }
    func hour(_ index: Int) -> Hour? {
      let hourly = forecast.hourly
      guard let temperature = element(hourly.temperature, index), let code = element(hourly.weatherCode, index),
            let date = parse.date(from: hourly.time[index]) else { return nil }
      return Hour(time: clock.string(from: date), code: code, isDay: element(hourly.isDay, index).map { $0 != 0 } ?? true,
                  temperature: temperature, rainChance: chance(element(hourly.precipitationProbability, index)))
    }

    let first = range.lowerBound
    let parts = placeName.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    let name = parts.first ?? placeName
    id = placeName
    region = isNamed && parts.count > 1 ? parts.dropFirst().joined(separator: ", ") : nil
    place = name.prefix(1).uppercased() + name.dropFirst()
    units = MeasurementUnits(miles: forecast.currentUnits.windSpeed == "mp/h", inches: forecast.currentUnits.precipitation == "inch",
                             fahrenheit: forecast.currentUnits.temperature == "°F")
    let dates = range.count == 1 ? dayLabel(first, "EEE d MMM")
      : (dayLabel(first, "MMM") == dayLabel(range.upperBound, "MMM") ? dayLabel(first, "EEE d")
        : dayLabel(first, "EEE d MMM")) + " – " + dayLabel(range.upperBound, "EEE d MMM")

    if range.count > 1 {
      var columns: [Day] = []
      for index in range {
        guard let code = element(daily.weatherCode, index), let high = element(daily.temperatureMax, index),
              let low = element(daily.temperatureMin, index) else { return nil }
        columns.append(Day(weekday: index == 0 ? "Today" : dayLabel(index, "EEE"), code: code, high: high, low: low,
                           rainChance: chance(element(daily.precipitationProbabilityMax, index)),
                           wind: element(daily.windSpeedMax, index)))
      }
      let weekend = range.count == 2 && WeatherDays.weekday(of: daily.time[first]) == 7
      let week = range == 0...(daily.time.count - 1) && range.count == 7
      caption = (weekend ? "This weekend · " : week ? "This week · " : "") + dates
      code = columns[0].code
      light = .day
      content = .days(columns)
      return
    }

    guard let high = element(daily.temperatureMax, first), let low = element(daily.temperatureMin, first) else { return nil }
    let rainChance = chance(element(daily.precipitationProbabilityMax, first))
    if first == 0 {
      let current = forecast.current
      guard let temperature = current.temperature, let code = current.weatherCode ?? element(daily.weatherCode, 0)
      else { return nil }
      let start = forecast.hourly.time.firstIndex { parse.date(from: $0).map { $0 > now } ?? false }
        ?? forecast.hourly.time.count
      let hours = (start..<forecast.hourly.time.count).lazy.compactMap(hour).prefix(Self.hourCount)
      caption = "Now · " + dates
      self.code = code
      light = Self.light(isDay: current.isDay, now: now,
                         sunrise: WeatherLookup.sun(daily, 0, parse)?.rise, sunset: WeatherLookup.sun(daily, 0, parse)?.set)
      content = .now(temperature: temperature, feelsLike: current.apparentTemperature ?? temperature, high: high, low: low,
                     rainChance: rainChance, wind: current.windSpeed, hours: Array(hours))
    } else {
      guard let code = element(daily.weatherCode, first) else { return nil }
      let day = daily.time[first]
      let hours = Self.laterDayHours.compactMap { mark in
        forecast.hourly.time.firstIndex(of: "\(day)T\(mark):00").flatMap(hour)
      }
      caption = (first == 1 ? "Tomorrow · " : "") + dates
      self.code = code
      light = .day
      let snowy = Self.sky(forCode: code) == .snow
      content = .day(high: high, low: low, rainChance: rainChance,
                     amount: snowy ? element(daily.snowfallSum, first) : element(daily.precipitationSum, first),
                     wind: element(daily.windSpeedMax, first),
                     sunset: WeatherLookup.sun(daily, first, parse).map { sunsetClock.string(from: $0.set) }, hours: hours)
    }
  }

  init(place: String, caption: String, code: Int, light: Light, units: MeasurementUnits = .metric, content: Content) {
    id = place
    self.place = place
    self.caption = caption
    self.code = code
    self.light = light
    self.units = units
    self.content = content
  }

  /// Twilight near sunrise and sunset; otherwise Open-Meteo's `is_day`, or the sun's times.
  static func light(isDay: Int?, now: Date, sunrise: Date?, sunset: Date?) -> Light {
    for edge in [sunrise, sunset].compactMap({ $0 }) where abs(now.timeIntervalSince(edge)) <= twilight {
      return .twilight
    }
    if let isDay { return isDay != 0 ? .day : .night }
    guard let sunrise, let sunset else { return .day }
    return now >= sunrise && now < sunset ? .day : .night
  }

  static func sky(forCode code: Int) -> Sky {
    switch code {
    case 0, 1: .clear
    case 2: .partlyCloudy
    case 3: .overcast
    case 45, 48: .fog
    case 71...77, 85, 86: .snow
    case 95...99: .storm
    default: .rain
    }
  }

  /// How hard rain or snow falls; 1 is moderate.
  static func intensity(forCode code: Int) -> Double {
    switch code {
    case 51, 56, 77: 0.45
    case 61, 66, 71, 80, 85: 0.6
    case 53, 57: 0.7
    case 55: 0.9
    case 65, 75, 82: 1.5
    case 95...99: 1.3
    default: 1
    }
  }

  static func condition(forCode code: Int) -> String {
    let words = WeatherLookup.description(forCode: code)
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  /// An outline SF Symbol for a weather code.
  static func symbol(forCode code: Int, isDay: Bool) -> String {
    switch code {
    case 0, 1: isDay ? "sun.max" : "moon.stars"
    case 2: isDay ? "cloud.sun" : "cloud.moon"
    case 3: "cloud"
    case 45, 48: "cloud.fog"
    case 51...57: "cloud.drizzle"
    case 65, 67: "cloud.heavyrain"
    case 80...82: isDay ? "cloud.sun.rain" : "cloud.moon.rain"
    case 71...77, 85, 86: "cloud.snow"
    case 95...99: "cloud.bolt.rain"
    default: "cloud.rain"
    }
  }

  /// What falls, for the chance-of label.
  var precipitationWord: String { sky == .snow ? "Snow" : "Rain" }

  func degrees(_ value: Double) -> String {
    let whole = Int(value.rounded())
    return (whole < 0 ? "−" : "") + "\(abs(whole))°"
  }

  func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "–" }

  func speed(_ value: Double?) -> String {
    guard let value else { return "–" }
    return "\(Int(value.rounded())) \(units.miles ? "mph" : "km/h")"
  }

  /// Rain in mm and snow in cm, or both in inches.
  func amount(_ value: Double) -> String {
    if units.inches { return String(format: "%.2f in", locale: Locale(identifier: "en_US_POSIX"), value) }
    let unit = sky == .snow ? "cm" : "mm"
    return value > 0 && value < 1 ? String(format: "%.1f \(unit)", locale: Locale(identifier: "en_US_POSIX"), value)
      : "\(Int(value.rounded())) \(unit)"
  }

  /// VoiceOver reads the card as one summary.
  var accessibilityLabel: String {
    let condition = Self.condition(forCode: code).lowercased()
    let when = caption.replacingOccurrences(of: " · ", with: ", ")
    let place = fullPlace
    func whole(_ value: Double) -> Int { Int(value.rounded()) }
    func chanceOf(_ value: Int?, _ word: String) -> String {
      value.map { ", \($0) percent chance of \(word)" } ?? ""
    }
    switch content {
    case let .now(temperature, _, high, low, _, _, _):
      return "\(place), \(whole(temperature)) degrees, \(condition), high \(whole(high)), low \(whole(low))"
    case let .day(high, low, rainChance, _, _, _, _):
      return "\(place), \(when), \(condition), high \(whole(high)), low \(whole(low))"
        + chanceOf(rainChance, precipitationWord.lowercased())
    case let .days(days):
      return "\(place), \(when). " + days.map {
        "\($0.weekday), \(Self.condition(forCode: $0.code).lowercased()), high \(whole($0.high)), low \(whole($0.low))"
          + chanceOf($0.rainChance, Self.sky(forCode: $0.code) == .snow ? "snow" : "rain")
      }.joined(separator: ". ")
    }
  }
}

extension Calendar {
  static let gregorianGMT: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }()
}
