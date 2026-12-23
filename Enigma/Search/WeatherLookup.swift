import Foundation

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
    let parse = DateFormatter.fixed("yyyy-MM-dd'T'HH:mm", offset)
    let hourLabel = DateFormatter.fixed("EEE HH:mm", local)
    let clockLabel = DateFormatter.fixed("HH:mm", local)
    let dateParse = DateFormatter.fixed("yyyy-MM-dd", .gmt)
    let dateLabel = DateFormatter.fixed("EEE d MMM", .gmt)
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
  static var dateParser: DateFormatter { DateFormatter.fixed("yyyy-MM-dd", .gmt) }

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
