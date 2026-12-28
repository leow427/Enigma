import Foundation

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

  private static let timeWords = try! NSRegularExpression(
    pattern: #"\b(?:today|tonight|now|tomorrow|days?|week|weekend|mondays?|tuesdays?|wednesdays?|thursdays?|fridays?|saturdays?|sundays?)\b"#)

  private static let otherTimes = try! NSRegularExpression(
    pattern: #"\b(?:was|were|did|last|past|previous|ago|before|after|following|weeks|months?|years?|20\d\d|\d{1,2}(?:st|nd|rd|th)|(?:in|of|early|mid|late) may|"#
      + #"jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b"#)

  /// The model's days, unless the question names only a weekend or a weekday and they hold no such day: a small
  /// model called Wednesday and Thursday this weekend. `dates` are the forecast's. Never for another weekend or
  /// weekday than the coming one, such as last weekend or one in March.
  func corrected(for question: String, in dates: [String]) -> WeatherDays {
    let text = question.lowercased()
    guard Self.timeWords.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) == 1,
          Self.otherTimes.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil else { return self }
    let asked = WeatherDays(question: text), shown = indices(in: dates)
    switch asked {
    case .weekend, .nextWeekend:
      guard let wanted = asked.indices(in: dates) else { return asked }
      if let shown { return shown.overlaps(wanted) ? self : asked }
      // Dates past the forecast may be right for any other weekend.
      return text.contains(/\b(?:this|the|coming|next|upcoming) weekend\b/.wordBoundaryKind(.simple)) ? asked : self
    case .weekday(let day):
      // Dates past the forecast may be that day of a later week.
      guard let shown else { return self }
      return shown.contains { Self.weekday(of: dates[$0]) == day } ? self : asked
    default: return self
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
    let parse = DateFormatter.fixed("yyyy-MM-dd'T'HH:mm", offset)
    // "4 PM" on the strip and "5:49 PM" for sunset, or "16:00" and "17:49" where the Mac's clock has 24
    // hours, like the time under each reply.
    // Looks for a 24-hour symbol, since a 12-hour format may have "B" ("下午") instead of "a".
    let has24Hours = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains { "Hk".contains($0) } == true
    let clock = DateFormatter.fixed(has24Hours ? "HH:mm" : "h a", local)
    let sunsetClock = DateFormatter.fixed(has24Hours ? "HH:mm" : "h:mm a", local)
    func chance(_ value: Double?) -> Int? { value.map { Int($0.rounded()) } }
    func dayLabel(_ index: Int, _ format: String) -> String {
      WeatherLookup.dateParser.date(from: daily.time[index])
        .map(DateFormatter.fixed(format, .gmt).string(from:)) ?? daily.time[index]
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
