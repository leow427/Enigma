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

/// The forecast's figure for one hour or day, or nil when it has none.
func element<T>(_ values: [T?]?, _ index: Int) -> T? {
  guard let values, values.indices.contains(index) else { return nil }
  return values[index]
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
