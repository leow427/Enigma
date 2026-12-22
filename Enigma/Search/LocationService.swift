import Combine
@preconcurrency import CoreLocation
import Foundation
import MapKit

/// Only the current question can request location, never quoted or attached content.
enum LocationIntent {
  static func needsLocation(_ prompt: String) -> Bool {
    needsLocation(normalized: WebSearchPolicy.questionText(prompt))
  }

  /// `needsLocation` for text already normalized by `WebSearchPolicy.questionText`.
  static func needsLocation(normalized text: String) -> Bool {
    guard !WebSearchPolicy.isOfflineOrTransformation(text),
          !matches(optOutLocation, text) else { return false }
    if matches(namedPlace, text) || cityBeforeWeather(text) != nil { return false }
    if matches(nearbyCue, text) || hasLocalPlaceCue(text) || hasNearestCue(text) { return true }
    guard asksAboutWeather(text) else { return false }
    // Named destinations take precedence over the device's location. "is it warm enough for shorts" names none.
    if asksOnlyHowItFeels(text) ? namesPlaceElsewhere(text) : matches(namedDestination, text) { return false }
    // "what's the forecast for home prices": in a forecast-only question a time or home word counts only on its own.
    if !matches(weatherWord, text) && !matches(bareWeatherTopic, text) && matches(forecastDestination, text) { return false }
    return !matches(conceptualWeather, text)
  }

  /// "near me", "nearby", "around me", "in my area", "locally", or "local" before a place word.
  static func hasNearbyCue(normalized text: String) -> Bool {
    matches(SearchRouting.nearbyPhrase, text) || hasLocalPlaceCue(text) || hasNearestCue(text)
  }

  /// "nearest gas station", "coffee near here", "is there a target around here"; not "around here" in a
  /// message about something else, or in one about code.
  static func hasNearestCue(_ text: String) -> Bool {
    (matches(nearestPlace, text) || matches(placeNearHere, text)) && !isDeveloperQuestion(text)
  }

  /// Another place in a question about how it feels: "in the uk", "on maui", or "for paris", where only
  /// a known city or a region counts ("a jacket for court" names none).
  private static func namesPlaceElsewhere(_ text: String) -> Bool {
    matches(inThePlace, text) || matches(onPlace, text) || placeAfterFor(text) != nil
  }

  /// "paris" in "do i need a jacket for paris tomorrow" or "… going to paris today".
  private static func placeAfterFor(_ text: String) -> String? {
    forPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).lazy.compactMap { match -> String? in
      guard let range = Range(match.range(at: 1), in: text) else { return nil }
      let place = text[range].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
      return namesKnownCity(place.split(separator: " ").map(String.init)) || OpenMeteoGeocoder.isRegion(place) ? place : nil
    }.first
  }

  /// "do i need a jacket for court tomorrow": no other weather word, so not every "for" names a place.
  private static func asksOnlyHowItFeels(_ text: String) -> Bool {
    matches(feelsLikeWord, text) && !matches(weatherWord, text) && !matches(precipitation, text)
  }

  /// "local <place word>", except an ambiguous word in a how-to or developer question:
  /// "how do i import a local library" and "best local library for python" stay on the Mac.
  static func hasLocalPlaceCue(_ text: String) -> Bool {
    // "how to open a local bakery" is about running a business, not finding one.
    if matches(businessHowTo, text) { return false }
    if matches(SearchRouting.localUnambiguousPlace, text) { return true }
    return matches(SearchRouting.localAmbiguousPlace, text) && !isDeveloperQuestion(text)
  }

  /// A question about weather software ("weather api for python", "best weather app"), not the weather.
  static func isAboutWeatherSoftware(_ text: String) -> Bool {
    isDeveloperQuestion(text) || matches(softwareWords, text)
  }

  /// A how-to question, or one with a developer word: "pip install", "import", "python".
  static func isDeveloperQuestion(_ text: String) -> Bool {
    matches(SearchRouting.howTo, text) || matches(developerWords, text)
  }

  /// A weather question about now, the coming days or right here, not about climate, records or the news.
  static func asksAboutWeatherNow(normalized text: String) -> Bool {
    guard !WebSearchPolicy.isOfflineOrTransformation(text), asksAboutWeather(text),
          !matches(conceptualWeather, text), !matches(weatherBackground, text) else { return false }
    return true
  }

  /// "weather" or "forecast" with a now word or a nearby cue; a bare topic word ("rain jackets",
  /// "temperature to bake salmon") only with a time word, a weather verb or "do i need", or
  /// "temperature in <named place>" (D12).
  private static func asksAboutWeather(_ text: String) -> Bool {
    if matches(indoors, text) || matches(weatherThing, text) && !matches(wearsForWeather, text) { return false }
    // "forecast" alone is a weather word only after a topic word or leading the question: "sales
    // forecast" and "how to forecast demand" aren't about the weather (D24).
    if matches(weatherWord, text) || matches(forecastAsWeather, text) {
      if matches(asksAboutNow, text) || matches(forecastAfterTopic, text) || matches(shortForecastQuestion, text)
        || cityBeforeWeather(text) != nil { return true }
      // "weather near me", "local weather". Snow and umbrellas near me are places, not forecasts.
      if matches(nearbyCue, text) { return true }
      // A forecast for a named place can be days away: "weather in Paris this weekend".
      return matches(comingDays, text) && weatherPlace(normalized: text) != nil
    }
    guard matches(bareWeatherTopic, text) else { return false }
    if matches(feelsLikeOutside, text) || matches(feelsLikeQuestion, text) { return true }
    if matches(bareWeatherTiming, text) || matches(temperatureNow, text) || matches(bareTopicNow, text) { return true }
    // "rain in seattle this weekend": these times count anywhere only with a place, so "my baby's
    // temperature is 101 right now" isn't a weather question (D24).
    if matches(placedTime, text) && weatherPlace(normalized: text) != nil { return true }
    return matches(temperatureInPlace, text) && weatherPlace(normalized: text) != nil
  }

  /// "paris" in "weather in paris this weekend": the words after in, at, for or near, up to the next of
  /// those or a time word. Candidates are tried in order and the first that isn't a time, home, work,
  /// school or a language wins, so "will it rain in the afternoon in london" finds "london".
  /// Each candidate ends at the next preposition and the search stops at the first place, so long
  /// drafts stay linear.
  static func weatherPlace(normalized text: String) -> String? {
    if let city = cityBeforeWeather(text) { return city }
    if asksOnlyHowItFeels(text) { return mapsArea(normalized: text) ?? placeAfterFor(text) }
    var found: String?
    weatherPlacePattern.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
      guard let match, let range = Range(match.range(at: 1), in: text) else { return }
      let place = text[range].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
      guard !place.isEmpty, place != "the", !matches(timePhrase, place), !matches(notAPlace, place) else { return }
      found = place
      stop.pointee = true
    }
    return found
  }

  /// "nyc" in "nyc weather today" (D18): up to three words before "weather" and only time words
  /// after it. Never "local", "my", "current", an adjective, a time, a language or a developer word.
  static func cityBeforeWeather(_ text: String) -> String? {
    let whole = NSRange(text.startIndex..., in: text)
    let short = cityTopicPattern.firstMatch(in: text, range: whole) ?? topicCityPattern.firstMatch(in: text, range: whole)
    guard let match = cityWeatherPattern.firstMatch(in: text, range: whole) ?? short,
          let range = Range(match.range(at: 1), in: text) else { return nil }
    var words = text[range].split(separator: " ").map(String.init)
    // A descriptive first word describes the weather ("hourly weather", "beach weather"); later, a place
    // name can hold one ("bay area", "long beach").
    guard let first = words.first, !descriptiveWeatherWord.contains(first) else { return nil }
    let afterComma = words.firstIndex { $0.hasSuffix(",") }.map { $0 + 1 }
    for (index, word) in words.enumerated() where index != afterComma {
      if functionWord.contains(word) || matches(timePhrase, word) || matches(developerWords, word)
        || matches(notAPlace, word) { return nil }
    }
    if match === short, !namesKnownCity(words) { return nil }
    // "boston hourly weather": a trailing modifier isn't part of the city.
    while words.count > 1, let last = words.last, weatherModifier.contains(last) { words.removeLast() }
    return words.joined(separator: " ")
  }

  static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
    pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  // Compiled once. All patterns are fixed, tested source literals, never user-provided regexes.
  private static let cityWeatherPattern = try! NSRegularExpression(pattern: #"^([a-z][a-z'.-]*(?: [a-z][a-z'.-]*){0,2}) weather(?: (?:today|tonight|tomorrow|this week|this weekend|right now|now|forecast))*[?.!]*$"#)
  private static let telegraphTime = #"(?:today|tonight|tomorrow|this week|this weekend|next week|right now|now)"#
  /// "tokyo rain forecast tomorrow", "chicago snow this week": a city, a topic word, a time. "vail snow
  /// this weekend" and "seattle rain right now" stay on the web (D24).
  private static let cityTopicPattern = try! NSRegularExpression(pattern: #"^([a-z][a-z'.,-]*(?: [a-z][a-z'.-]*){0,2}?) (?:rain|snow|temperature|umbrella|weather|forecast)(?: forecast)?(?: (?:today|tonight|tomorrow|this week|next week|now))+[?.!]*$"#)
  /// "weather tokyo tomorrow", "chance of rain chicago tomorrow", "will it rain tokyo tomorrow", "weather nyc".
  private static let topicCityPattern = try! NSRegularExpression(pattern: #"^(?:weather(?: forecast)?|(?:(?:chances? of|will it|is it going to|is it) )?(?:rain|raining|snow|snowing|temperature)(?: forecast)?(?=.* \#(telegraphTime)[?.!]*$)) (?!\#(telegraphTime))([a-z][a-z'.-]*,?(?: (?!\#(telegraphTime))[a-z][a-z'.-]*){0,2}?)(?: \#(telegraphTime))*[?.!]*$"#)
  /// The cities "weather boston" and "chicago snow this week" are taken to name. Without "in" nothing
  /// marks a place, and "later", "wedding" and "hard" are towns too, so any other word keeps the
  /// current location in use.
  private static let knownCities: Set<String> = Set("""
    new york;new york city;nyc;los angeles;la;chicago;houston;phoenix;philadelphia;philly;san antonio;san diego;dallas;austin;jacksonville;fort worth;san jose;
    columbus;charlotte;indianapolis;san francisco;sf;seattle;denver;oklahoma city;nashville;washington;washington dc;dc;el paso;las vegas;vegas;boston;detroit;portland;
    louisville;memphis;baltimore;milwaukee;albuquerque;tucson;fresno;sacramento;mesa;atlanta;kansas city;colorado springs;omaha;raleigh;miami;virginia beach;long beach;
    oakland;minneapolis;bakersfield;tulsa;tampa;arlington;aurora;new orleans;wichita;cleveland;honolulu;anaheim;orlando;st louis;st. louis;saint louis;pittsburgh;cincinnati;
    anchorage;henderson;greensboro;lincoln;buffalo;newark;durham;st paul;st. paul;irvine;reno;scottsdale;boise;spokane;richmond;des moines;salt lake city;baton rouge;
    birmingham;rochester;providence;knoxville;fort lauderdale;chattanooga;santa fe;santa barbara;palm springs;savannah;charleston;madison;ann arbor;boulder;aspen;brooklyn;
    manhattan;queens;staten island;hartford;albany;syracuse;akron;toledo;lexington;little rock;tallahassee;key west;eugene;tacoma;bellevue;springfield;burlington;
    toronto;montreal;vancouver;calgary;edmonton;ottawa;winnipeg;quebec city;halifax;victoria;mexico city;guadalajara;monterrey;cancun;tijuana;havana;san juan;kingston;nassau;
    panama city;bogota;medellin;cartagena;lima;quito;santiago;buenos aires;montevideo;sao paulo;rio de janeiro;rio;brasilia;caracas;
    london;manchester;liverpool;leeds;bristol;edinburgh;glasgow;cardiff;belfast;dublin;cork;galway;oxford;cambridge;brighton;york;paris;lyon;marseille;nice;bordeaux;toulouse;
    strasbourg;berlin;munich;hamburg;frankfurt;cologne;stuttgart;dusseldorf;vienna;salzburg;zurich;geneva;basel;bern;amsterdam;rotterdam;the hague;brussels;antwerp;bruges;luxembourg;
    madrid;barcelona;seville;valencia;malaga;bilbao;lisbon;porto;rome;milan;naples;florence;venice;turin;bologna;palermo;athens;thessaloniki;santorini;copenhagen;stockholm;gothenburg;
    oslo;bergen;helsinki;reykjavik;tallinn;riga;vilnius;warsaw;krakow;prague;budapest;bratislava;ljubljana;zagreb;dubrovnik;split;belgrade;sarajevo;sofia;bucharest;kyiv;kiev;odesa;moscow;
    st petersburg;istanbul;ankara;antalya;tbilisi;yerevan;baku;tel aviv;jerusalem;beirut;amman;damascus;baghdad;tehran;riyadh;jeddah;mecca;dubai;abu dhabi;doha;kuwait city;muscat;
    cairo;alexandria;casablanca;marrakech;tunis;algiers;lagos;abuja;accra;dakar;nairobi;addis ababa;kampala;kigali;dar es salaam;johannesburg;cape town;durban;pretoria;harare;
    karachi;lahore;islamabad;delhi;new delhi;mumbai;bombay;bangalore;bengaluru;hyderabad;chennai;kolkata;calcutta;pune;jaipur;goa;kathmandu;dhaka;colombo;
    bangkok;chiang mai;phuket;hanoi;ho chi minh city;saigon;da nang;phnom penh;siem reap;kuala lumpur;singapore;jakarta;bali;manila;cebu;
    hong kong;macau;taipei;shanghai;beijing;shenzhen;guangzhou;chengdu;xian;wuhan;seoul;busan;tokyo;osaka;kyoto;yokohama;nagoya;sapporo;fukuoka;hiroshima;
    sydney;melbourne;brisbane;perth;adelaide;canberra;hobart;gold coast;cairns;darwin;auckland;wellington;christchurch;queenstown
    """.split(whereSeparator: { $0 == ";" || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) })

  /// "portland", "portland, maine" or "portland me": a known city, then at most its state or country.
  /// A state or country counts by its full name: "me", "in" and "or" are abbreviations too.
  private static func namesKnownCity(_ words: [String]) -> Bool {
    let whole = words.joined(separator: " ")
    if whole == "uk" || whole.count > 3 && OpenMeteoGeocoder.isRegion(whole) { return true }
    return (1...max(1, min(4, words.count))).contains { count in
      guard count <= words.count else { return false }
      let city = words.prefix(count).joined(separator: " ").trimmingCharacters(in: [",", "."])
      let rest = words.dropFirst(count).joined(separator: " ")
      return knownCities.contains(city) && (rest.isEmpty || OpenMeteoGeocoder.isRegion(rest))
    }
  }
  private static let nearestPlaceWord = #"(?:\#(SearchRouting.placeWords)|starbucks|stores?|shops?|bank|airport|beach|post office)"#
  /// "nearest coffee shop", "closest pharmacy to me"; "nearest coffee shop to the louvre" is about the Louvre.
  static let nearestPlace = try! NSRegularExpression(pattern: #"\b(?:nearest|closest) (?:\w+ ){0,2}?\#(nearestPlaceWord)\b(?! holiday)(?!(?: \w+){0,2} (?:to|from|for) (?!me\b|us\b|here\b|my\b))"#)
  /// Places people ask for by "is there a … around here", and which other sentences mention too.
  private static let askedPlaceWord = #"(?:doctors?|dentists?|vets?|mechanics?|garages?|barbers?|barbershops?|hairdressers?|salons?|spas?|florists?|laundromats?|dry cleaners?|car wash(?:es)?|atms?|banks?|target|walmart|costco|ikea|trader joe's|whole foods|mcdonald's|malls?|markets?|bookstores?|bookshops?|bars?|clubs?|brewery|breweries|diners?|delis?|food|food trucks?|places? to \w+|somewhere to \w+|cinemas?|(?:movie )?theat(?:er|re)s?|parks?|playgrounds?|pools?|beach(?:es)?|trails?|hikes?|zoos?|library|libraries|church(?:es)?|mosques?|synagogues?|schools?|motels?|hostels?|campgrounds?|parking|chargers?|charging stations?|(?:train |bus |subway |metro )?stations?|bus stops?|toilets?|bathrooms?|restrooms?)"#
  /// "Around here" counts only with somewhere to go: "i feel so alone around here" and "is there a typo
  /// around here" aren't searches.
  private static let placeNearHere = try! NSRegularExpression(pattern: #"\b\#(nearestPlaceWord)(?: \w+){0,2} (?:near|around) here\b|\b(?:(?:is|are) there|where(?:'s| is| are)|find(?: me)?|any) (?:[\w'-]+ ){0,4}?\#(askedPlaceWord)(?: [\w'-]+){0,2} (?:near|around) here\b|\b(?:things|what's there|what is there|anything|something) to do(?: [\w'-]+){0,2} (?:near|around) here\b|\bwhere (?:can|should|do) (?:i|we) (?:eat|drink|park|swim|shop|stay|go|get|buy|find)\b(?: [\w'-]+){0,4} (?:near|around) here\b"#)
  /// Words that never belong to a city before "weather", wherever they are ("hows the weather").
  private static let functionWord: Set<String> = ["my", "our", "your", "the", "a", "an", "what", "what's", "whats",
    "how", "how's", "hows", "is", "are", "any", "check", "show", "get", "give", "tell", "me", "this", "next", "now",
    "here", "there", "see", "today", "tomorrow", "tonight", "today's", "tomorrow's", "tonight's", "todays", "tomorrows",
    "tonights"]
  /// Words that describe the weather: never the city's first word ("hourly weather today", "beach weather"),
  /// but a later word can be part of a place ("bay area", "long beach") (D22).
  private static let descriptiveWeatherWord: Set<String> = ["local", "current", "outside", "live", "real", "time",
    "bad", "good", "nice", "great", "cold", "hot", "warm", "cool", "wet", "dry", "rainy", "snowy", "sunny", "cloudy",
    "windy", "stormy", "severe", "extreme", "mild", "fair", "crazy", "weird", "summer", "winter", "spring", "fall",
    "autumn", "marine", "aviation", "ski", "beach", "sweater", "golf", "fishing", "space", "hurricane", "storm",
    "flying", "driving", "travel", "nearby", "hourly", "area", "regional", "outdoor", "real-time", "hiking",
    "running", "picnic", "humid", "foggy", "chilly", "perfect", "beautiful", "daily", "weekly",
    // Found by the regression probe (D23).
    "awful", "lovely", "terrible", "horrible", "pleasant", "gloomy", "dreary", "muggy", "icy", "hazy", "smoky",
    "freezing", "frigid", "wild", "snow", "rain", "tornado", "fire", "flood", "camping", "biking", "cycling",
    "boating", "sailing", "surfing", "football", "baseball", "soccer", "bbq", "barbecue", "world", "national",
    "global", "international", "realtime", "weather"]
  /// Descriptive words dropped from the end of a city: "boston hourly weather" is "boston".
  private static let weatherModifier: Set<String> = ["local", "current", "live", "hourly", "daily", "weekly",
    "regional", "real-time", "outdoor"]
  /// Words that end a weather place, and a holiday or time of day that is also a place name.
  private static let stopWords = #"(?:today|tonight|tomorrow|this|next|on|in|at|for|near|and|or|with|will|is|right now|now|later)"#
  /// Holidays and times of day that are also place names ("easter island", "sunrise florida"): a time
  /// only on their own, or with "eve" or "day", before the end, punctuation or a stop word.
  private static let placeLikeTimes = #"(?:easter|christmas|sunrise|sunset|dinner)(?: eve| day)?(?=\s*$|\s*[.,!?;:]|\s+\#(stopWords)\b)"#
  /// Times that mean today here, and home, work and school: never a named place, so they leave the
  /// current location in use ("rain at noon", "weather at home", "rain in the afternoon", D7, D11).
  /// Months, weekdays and "the weekend" still count as a destination there, so seasonal questions stay
  /// on the web (owner decision 2 of 2026-10-27).
  private static let nearTime = #"(?:\#(placeLikeTimes)|(?:the |this )?(?:morning|afternoon|evening|night)|the moment|noon|midnight|breakfast|lunch|lunchtime|dawn|dusk|thanksgiving|new year(?:'s)?(?: eve| day)?|halloween|home|work|school)"#
  private static let times = #"(?:morning|afternoon|evening|night|weekend|week|month|year|hours?|minutes?|days?|january|february|march|april|may|june|july|august|september|october|november|december|monday|tuesday|wednesday|thursday|friday|saturday|sunday|noon|midnight|breakfast|lunch|lunchtime|dawn|dusk|thanksgiving|new year(?:'s)?|halloween)"#
  /// Language names: "restaurant in spanish" and "weather in spanish" aren't about a place.
  static let languages = #"(?:english|spanish|french|german|italian|portuguese|chinese|mandarin|cantonese|japanese|korean|arabic|russian|hindi|dutch|swedish|norwegian|danish|finnish|polish|turkish|greek|hebrew|latin|vietnamese|thai|indonesian|ukrainian|czech|hungarian|romanian|irish|welsh|swahili|tagalog|persian|farsi|urdu|bengali|punjabi|sign language)"#
  private static let softwareWords = try! NSRegularExpression(pattern: #"\b(?:apps?|widgets?)\b"#)
  private static let businessHowTo = try! NSRegularExpression(pattern: #"^how (?:to|do i|do you|can i) (?:open|start|run|own|market)\b"#)
  private static let developerWords = try! NSRegularExpression(pattern: #"\b(?:import|imports|install|installing|installed|link|linking|linker|package|packages|module|modules|dependency|dependencies|pip|npm|yarn|pnpm|cargo|cmake|gradle|maven|cocoapods|spm|python|swift|swiftui|java|javascript|typescript|node|rust|golang|ruby|php|cpp|xcode|compile|compiler|framework|sdk|api|sql|array|algorithm|code|repo|git|github|docker|project|elixir|kotlin|haskell|scala|dart|flutter|react|vue|angular|django|rails|laravel|dotnet|csharp|unity)\b"#)
  private static let optOutLocation = try! NSRegularExpression(pattern: #"\b(?:(?:do not|don't|dont|never) (?:use|access|share|detect) (?:my |the )?location|without (?:my )?location)\b"#)
  static let namedPlace = try! NSRegularExpression(pattern: #"\b(?:in|at|near)\s+(?!(?:me|my|this|the|here|\#(nearTime))\b)[a-z]"#)
  private static let nearbyCue = try! NSRegularExpression(pattern: #"\b(?:near me|around me|nearby|my (?:current )?location|where am i|in my area|locally|local (?:weather|events|places))\b"#)
  /// A destination after in/at/for/near where a time, home, work or school word must stand alone (D29).
  private static let forecastDestination = try! NSRegularExpression(pattern: #"\b(?:in|at|for|near)\s+(?!(?:today|tonight|tomorrow|this|the next|(?:\#(nearTime))(?=\s*$|\s*[.,!?;:]|\s+\#(stopWords)\b))\b)[a-z]"#)
  private static let weatherWord = try! NSRegularExpression(pattern: #"\bweather\b"#)
  private static let forecastPrefix = #"(?:local |\d+[- ]?day |hourly |daily |weekly |extended |weekend )?"#
  /// "forecast" as a weather word: after a topic word, or leading the question ("what's the forecast for
  /// new york tomorrow", "10 day forecast").
  private static let forecastAsWeather = try! NSRegularExpression(pattern: #"\b(?:weather|rain|snow|temperature|local|(?:today|tonight|tomorrow)(?:'s|s)?|this week(?:end)?'s) forecast\b|^(?:what's |what is |how's |how is |check |show me |get )?(?:the )?\#(forecastPrefix)forecast\b"#)
  /// "weather forecast", "rain forecast", "local forecast", "tomorrow's forecast": a now word, like "today".
  /// "local forecast" is no nearby cue, so "local forecast for boston" names Boston (D27).
  private static let forecastAfterTopic = try! NSRegularExpression(pattern: #"\b(?:weather|rain|snow|temperature|local|(?:today|tonight|tomorrow)(?:'s|s)?|this week(?:end)?'s) forecast\b"#)
  /// "forecast", "the forecast", "10 day forecast", "hourly forecast tomorrow" as the whole question.
  private static let shortForecastQuestion = try! NSRegularExpression(pattern: #"^(?:what's |what is |how's |how is |check |show me |get )?(?:the )?\#(forecastPrefix)forecast(?: (?:for )?(?:today|tonight|tomorrow|this week|this weekend))*(?: looking)?[?.!]*$"#)
  /// A bare topic word with "this weekend", "right now" or a part of the day, as the whole question (D24).
  private static let bareTopicNow = try! NSRegularExpression(pattern: #"^(?:(?:what's|what is|any|is there|will there be|how much) )?(?:the )?(?:rain|snow|temperature|umbrella) (?:this weekend|right now|this (?:morning|afternoon|evening))[?.!]*$"#)
  private static let placedTime = try! NSRegularExpression(pattern: #"\b(?:this weekend|right now|this (?:morning|afternoon|evening))\b"#)
  private static let weatherThing = try! NSRegularExpression(pattern: #"\b(?:rain|snow|weather) (?:radar|jackets?|boots?|coats?|tires?|gauges?|barrels?|gear|pants|sensors?|balloons?|vanes?|stripping|emoji|icons?|blowers?|globes?|angels?|white)\b|\bsnow on the beach\b(?! (?:today|tonight|tomorrow|this|next|right now|now|later)\b)|\bumbrella (?:insurance|policy|stands?|academy)\b|\btemperature (?:sensors?|scale|conversion)\b"#)
  /// "do i need a rain jacket today" asks for the forecast; "best rain jackets" doesn't.
  private static let wearsForWeather = try! NSRegularExpression(pattern: #"\b(?:do|will|should) i (?:need|wear|bring|take|pack)(?: to (?:wear|bring|take|pack))? (?:my |an? |some )?(?:rain|snow) (?:jackets?|boots?|coats?|gear|pants)\b"#)
  private static let indoors = try! NSRegularExpression(pattern: #"\b(?:in|at) (?:the |my |our |a )?(?:oven|fridge|refrigerator|freezer|bedroom|server room)\b|\bin (?:the|my|our|a) (?:room|house|car|pool|office)\b|\bin (?:outer )?space\b(?! coast)"#)
  private static let bareWeatherTopic = try! NSRegularExpression(pattern: #"\b(?:temperature|rain|raining|snow|snowing|umbrella)\b|\#(feelsLike)"#)
  /// "do i need a jacket", "is it windy", "how cold is it", "uv index", "when is sunset".
  private static let feelsLike = #"\b(?:do i need (?:a |an |my )?(?:jacket|coat|sweater|sunscreen|gloves)|(?:is it|will it|is it going to|is it gonna) (?:be |get )?(?:too |very |really |that )?(?:sunny|cloudy|windy|humid|hot|cold|warm|chilly|foggy|freezing)|how (?:hot|cold|warm|windy|humid) (?:is it|will it (?:be|get)|is it going to (?:be|get))|(?:what's|what is) the uv index|(?:when|what time) (?:is|does) (?:the )?(?:sunrise|sunset|sun (?:rise|set)))\b(?= *(?:[?.!,]|$|outside|out|today|tonight|tomorrow|right|now|this|in|at|on|for|here|enough|index))"#
  private static let feelsLikeWord = try! NSRegularExpression(pattern: feelsLike)
  /// "in the uk", not "in the morning" or "at the weekend".
  private static let inThePlace = try! NSRegularExpression(pattern: #"\b(?:in|at|near) the (?!(?:\#(times)|next|coming|early|late|middle|moment|sun|shade|same|same time|future)\b)[a-z]"#)
  /// "on maui", not "on monday", "on the 4th", "on christmas" or "on my run".
  private static let onPlace = try! NSRegularExpression(pattern: #"\bon (?!(?:\#(times)|sundays?|saturdays?|weekends?|christmas|easter|new year|average|my|me|our|this|that|a|an|the)\b)[a-z]"#)
  private static let forPattern = try! NSRegularExpression(pattern: #"\b(?:for|to|visit|visiting) (?=([a-z](?:(?!\s+(?:today|tonight|tomorrow|this|next|on|in|at|for|near|right now|now|later)\b).)*))"#)
  private static let precipitation = try! NSRegularExpression(pattern: #"\b(?:temperature|rain|raining|snow|snowing|umbrella|forecast)\b"#)
  /// "is it windy", "how cold is it", "when is sunset" as the whole question.
  private static let feelsLikeQuestion = try! NSRegularExpression(pattern: #"^\#(feelsLike)[?.! ]*$"#)
  private static let feelsLikeOutside = try! NSRegularExpression(pattern: #"\#(feelsLike) (?:it )?(?:outside|out there)\b"#)
  /// A time word, a weather verb ("will it rain", "is it gonna snow", "chance of rain"), "do i need",
  /// "outside" next to the topic word, or "temperature near me" (D15). "Outside" alone isn't enough:
  /// "too cold to sleep outside" isn't a forecast question.
  private static let bareWeatherTiming = try! NSRegularExpression(pattern: #"\b(?:today|tonight|tomorrow|this week|do i need|(?:raining|snowing) outside|temperature (?:near me|around me|in my area|nearby)|(?:will|is) it (?:going to |gonna |supposed to |expected to )?(?:be )?(?:rain|raining|snow|snowing)|chances? of (?:rain|snow))\b"#)
  /// The whole question asks for the temperature here and now: "what's the current temperature", "what
  /// temperature is it now", "what's the outside temperature". A phrase inside a longer question ("my cpu's
  /// current temperature") never counts (D20).
  private static let temperatureNow = try! NSRegularExpression(pattern: #"^(?:(?:what's|what is|how's|is) )?(?:the )?(?:current outside temperature|current temperature|temperature (?:right now|now|at the moment)|temperature like|temperature (?:is it )?outside|outside temperature)(?: (?:here|outside|now|right now|today|at the moment))*[?.!]*$|^what temperature is it(?: (?:right now|now|outside))*[?.!]*$"#)
  /// "what's the temperature in denver", not "in fahrenheit", "in the oven", "in python" or "in your
  /// bedroom", and only when the question starts with it: "normal body temperature in adults" isn't (D12, D15).
  private static let temperatureInPlace = try! NSRegularExpression(pattern: #"^(?:what's |what is |what )?(?:the )?(?:current )?temperature (?:is it )?(?:(?:like|now|right now|outside) )*(?:in|at|near) (?!(?:the|which|what|whom|who|your|my|our|their|his|her|its|this|that|these|those|me|us|them|a|an|fahrenheit|celsius|centigrade|kelvin|degrees?|f|c|k|python|swift|java|javascript|excel|space|mars|the moon|moon|sun|venus|jupiter|refrigerator|fridge|freezer|oven|room|house|car|pool|body|water|\#(languages))\b)[a-z]"#)
  private static let namedDestination = try! NSRegularExpression(pattern: #"\b(?:in|at|for|near)\s+(?!(?:today|tonight|tomorrow|this|the next|\#(nearTime))\b)[a-z]"#)
  /// "what is weather", "define rain", "how does the weather work"; not "what's the weather", which asks
  /// about here and now (D18).
  private static let conceptualWeather = try! NSRegularExpression(pattern: #"^(?:(?:what is|what's) (?:a )?(?:weather|rain|snow|temperature)|(?:define|explain) (?:the |a )?(?:weather|rain|snow|temperature)|(?:what is|what's|how does) (?:the |a )?(?:weather|rain|snow|temperature) (?:work|mean))[?.!]*$"#)
  private static let asksAboutNow = try! NSRegularExpression(pattern: #"\b(?:today|tonight|tomorrow|todays|tonights|tomorrows|this week|will it|is it|what's|what is|what are|do i need)\b"#)
  /// Background words, and a month or season after in/during ("paris in may", "rome in the summer"): a
  /// seasonal question is better answered by the web than by a 7-day forecast (D18).
  private static let weatherBackground = try! NSRegularExpression(pattern: #"\b(?:news|latest|record|average|historical|history|climate|(?:in|during) (?:the )?(?:early |late |mid-?)?(?:january|february|march|april|may|june|july|august|september|october|november|december|spring|summer|fall|autumn|winter))\b"#)
  private static let comingDays = try! NSRegularExpression(pattern: #"\b(?:this weekend|next week)\b"#)
  // Starts with a letter, like `namedDestination`, so the two agree on what a place is. The candidate is
  // captured inside a lookahead so every in, at, for or near is tried, and it ends at the next one.
  /// /maps (spec §6.3): the first area after in/at/near that isn't a time, home, work or school.
  static func mapsArea(normalized text: String) -> String? {
    var found: String?
    mapsAreaPattern.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
      guard let match, let range = Range(match.range(at: 1), in: text) else { return }
      let place = text[range].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
      guard !place.isEmpty, place != "the", !matches(timePhrase, place), !matches(notAPlace, place) else { return }
      found = place
      stop.pointee = true
    }
    return found
  }

  private static let mapsAreaPattern = try! NSRegularExpression(pattern: #"\b(?:in|at|near)\s+(?=(?!(?:me|my|this|here|today|tonight|tomorrow|next|on|a|an)\b)([a-z](?:(?!\s+(?:today|tonight|tomorrow|this|next|on|in|at|for|near|right now|now|later)\b).)*))"#)
  private static let weatherPlacePattern = try! NSRegularExpression(pattern: #"\b(?:in|at|for|near)\s+(?=(?!(?:me|my|this|here|today|tonight|tomorrow|next|on|a|an)\b)([a-z](?:(?!\s+(?:today|tonight|tomorrow|this|next|on|in|at|for|near|right now|now|later)\b).)*))"#)
  private static let timePhrase = try! NSRegularExpression(pattern: #"^(?:the )?(?:\#(times)\b|\#(placeLikeTimes))"#)
  /// A language only as the whole candidate: "spanish" isn't a place, "dutch harbor" and "latin america" are.
  private static let notAPlace = try! NSRegularExpression(pattern: #"^(?:home|work|school)\b|^\#(languages)$"#)
}

struct ApproximateLocation: Equatable, Sendable {
  /// The area when reverse geocoding found no city.
  static let unknownArea = "current area"
  let area: String
  let coordinates: String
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
    coordinates = String(format: "%.2f, %.2f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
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
      if !isEnabled { finish(.failure(LocationError.unavailable)) }
    }
  }
  @Published private(set) var status = "Location is requested only for nearby questions."
  /// macOS's answer for Enigma, once the manager exists: see `refreshAuthorization()`.
  @Published private(set) var authorization = CLAuthorizationStatus.notDetermined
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
