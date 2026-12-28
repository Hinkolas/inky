import Foundation

/// A question about the weather: "weather in tokyo", "tokyo weather friday",
/// "weather tomorrow in paris".
struct WeatherQuery: Equatable {
    /// Nil where none was named: the weather at home is meant.
    var place: Place?
    /// The first moment of the day that is asked about, on the calendar of
    /// the place. Nil asks how it is right now.
    var day: Date?
    /// Where "today" is today.
    var timeZone: TimeZone

    /// Nil if `query` does not ask about the weather, or about a day that is
    /// over. "weather" on its own is a search, as for the application, until
    /// there is a home it can be about.
    init?(_ query: String, home: Place?, places: () -> PlaceIndex, names: Names, locale: Locale, now: Date = .now) {
        // Every search comes through here, and few of them say this.
        guard Self.words.contains(where: { query.localizedCaseInsensitiveContains($0) }),
              let tokens = Lexer(locale: locale).tokens(of: query)
        else { return nil }

        func parse(in timeZone: TimeZone) -> (place: Place?, day: Date?, today: Date)? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            calendar.locale = locale
            var parser = WeatherParser(tokens: tokens, places: places(), names: names, calendar: calendar, now: now)
            return parser.result().map { ($0.place, $0.day, parser.today) }
        }

        // The place says what day it is there, and may come after the day.
        let first = home?.timeZone ?? .current
        guard var found = parse(in: first) else { return nil }
        timeZone = found.place?.timeZone ?? first
        if timeZone != first {
            guard let again = parse(in: timeZone) else { return nil }
            found = again
        }
        if home == nil, found.place == nil, found.day == nil { return nil }
        if let day = found.day, day < found.today { return nil }
        place = found.place
        day = found.day
    }

    fileprivate static let words = ["weather", "forecast"]
}

private struct WeatherParser: DayReading {
    let tokens: [Token]
    let places: PlaceIndex
    let names: Names
    let calendar: Calendar
    let now: Date
    var position = 0

    mutating func result() -> (place: Place?, day: Date?)? {
        if take("weather", "forecast") || take("weather") || take("forecast") {
            // "forecast" on its own could be a search for anything.
            if position == end { return tokens[0].word == "weather" ? (nil, nil) : nil }
            let start = position
            let place = askedPlace()
            let day = askedDay()
            if position == end { return (place, day) }
            position = start
            if let day = askedDay(), let place = askedPlace(), position == end { return (place, day) }
            return nil
        }
        // "tokyo weather", "tokyo weather friday".
        guard let place = askedPlace(), take("weather", "forecast") || take("weather") || take("forecast") else { return nil }
        let day = askedDay()
        return position == end ? (place, day) : nil
    }

    /// "in tokyo", "tokyo". A country or a time zone has no weather.
    private mutating func askedPlace() -> Place? {
        let start = position
        _ = take("in") || take("at") || take("for") || take(sign: ",")
        if let place = place(), place.coordinate != nil { return place }
        position = start
        return nil
    }

    /// "tomorrow", "on friday", ", 28 dec".
    private mutating func askedDay() -> Date? {
        let start = position
        _ = take(sign: ",")
        _ = take("on") || take("for")
        if let day = day(.upcoming) { return day.date }
        position = start
        return nil
    }
}
