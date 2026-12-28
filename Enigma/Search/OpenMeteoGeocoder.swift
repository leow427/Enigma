import Foundation

protocol Geocoding: Sendable {
  /// The place's coordinate (rounded to 2 decimals) and its resolved name with country, or nil
  /// when nothing matches.
  func locate(_ place: String) async throws -> (coordinate: SearchCoordinate, name: String)?
  /// The same, telling `onSent` each name it sends.
  func locate(_ place: String, onSent: @escaping SentSearchSink) async throws -> (coordinate: SearchCoordinate, name: String)?
}

extension Geocoding {
  func locate(_ place: String, onSent: @escaping SentSearchSink) async throws -> (coordinate: SearchCoordinate, name: String)? {
    await onSent(SentSearch(text: place, service: .openMeteo))
    return try await locate(place)
  }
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

  func locate(_ place: String, onSent: @escaping SentSearchSink) async throws -> (coordinate: SearchCoordinate, name: String)? {
    let reporting = ReportingSearchClient.reading(["name"], in: client, service: .openMeteo, onSent: onSent)
    return try await Self(client: reporting, language: language, clock: clock).locate(place)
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
    guard let entries = (try? JSONDecoder().decode(Response.self, from: data)).map({ $0.results ?? [] }) else {
      throw WeatherLookupError.invalidResponse
    }
    let found = entries.compactMap(\.match)
    // Matches that can't be read are a changed answer, not a place nobody knows.
    guard entries.isEmpty || !found.isEmpty else { throw WeatherLookupError.invalidResponse }
    return found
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
