import Foundation
import Testing
@testable import InkyCore

private let locale = Locale(identifier: "en_GB")
private let places = PlaceIndex(list: """
Tokyo\tJP\tAsia/Tokyo\t\t35.7\t139.7
Berlin\tDE\tEurope/Berlin\t\t52.5\t13.4
Paris\tFR\tEurope/Paris\t\t48.9\t2.3
New York City\tUS\tAmerica/New_York\t\t40.7\t-74.0
@DE\tEurope/Berlin
""", locale: locale)
private let berlin = places.city(named: "Berlin")!
private let tokyo = places.city(named: "Tokyo")!

/// Wednesday, 23 December 2026, nine in the evening in Berlin. In Tokyo it
/// is five in the morning of the 24th.
private let evening = ISO8601DateFormatter().date(from: "2026-12-23T20:00:00Z")!

/// What Open-Meteo answered about Tokyo at that time, cut down to some days.
private let answer = Data("""
{"latitude":35.7,"longitude":139.6875,"utc_offset_seconds":32400,"timezone":"Asia/Tokyo",
"current":{"time":"2026-12-24T05:00","interval":900,"temperature_2m":5.4,"weather_code":61,"is_day":0},
"daily":{"time":["2026-12-24","2026-12-25","2026-12-26","2027-01-08"],"weather_code":[63,61,71,null],
"temperature_2m_max":[15.9,7.1,1.6,null],"temperature_2m_min":[4.9,3.7,-0.4,null],
"precipitation_probability_max":[100,100,69,6]}}
""".utf8)

@Suite struct WeatherQueryTests {
    private let names = Names(locale: locale)

    private func parse(_ query: String, home: Place? = berlin) -> WeatherQuery? {
        WeatherQuery(query, home: home, places: { places }, names: names, locale: locale, now: evening)
    }

    /// The day that is asked about, on the calendar of the place.
    private func day(_ asked: WeatherQuery?) -> String? {
        asked?.day.map { day in
            var style = Date.ISO8601FormatStyle(timeZone: asked!.timeZone).year().month().day()
            style.timeZone = asked!.timeZone
            return day.formatted(style)
        }
    }

    @Test(arguments: [
        ("weather in tokyo", "Tokyo, Japan", nil),
        ("Weather Tokyo", "Tokyo, Japan", nil),
        ("tokyo weather", "Tokyo, Japan", nil),
        ("weather forecast for new york", "New York City, United States", nil),
        ("forecast paris", "Paris, France", nil),
        ("weather in paris tomorrow", "Paris, France", "2026-12-24"),
        ("weather tomorrow in paris", "Paris, France", "2026-12-24"),
        ("paris weather friday", "Paris, France", "2026-12-25"),
        ("weather in paris on friday", "Paris, France", "2026-12-25"),
        ("weather for paris, 28 dec", "Paris, France", "2026-12-28"),
        ("weather in paris new year's eve", "Paris, France", "2026-12-31"),
        ("weather tomorrow", nil, "2026-12-24"),
        ("weather for tomorrow", nil, "2026-12-24"),
        ("weather", nil, nil),
    ] as [(String, String?, String?)])
    func aPlaceAndADayAreRead(query: String, place: String?, day: String?) throws {
        let asked = try #require(parse(query))
        #expect(asked.place?.name == place)
        #expect(self.day(asked) == day)
    }

    /// It is the 24th there already, whichever comes first.
    @Test(arguments: ["weather in tokyo tomorrow", "weather tomorrow in tokyo", "tokyo weather tomorrow"])
    func tomorrowIsThatOfThePlace(query: String) {
        #expect(day(parse(query)) == "2026-12-25")
    }

    @Test(arguments: [
        "weather app", "weather in germany", "weather in CET", "weather in tokyo yesterday", "weather in", "weather tokyo paris",
        "forecast", "tokyo", "time in tokyo", "weathering", "weather in tokyo tomorrow at 5pm", "underweather tokyo", "",
    ])
    func otherSearchesAreLeftAlone(query: String) {
        #expect(parse(query) == nil)
    }

    @Test func theWordAloneIsASearchWithoutAHome() {
        #expect(parse("weather", home: nil) == nil)
        #expect(parse("weather tomorrow", home: nil) != nil)
    }

    @Test func citiesOnTheListHaveACoordinate() {
        #expect(Place.city(named: "tokio")?.coordinate == tokyo.coordinate)
        #expect(Place.city(named: "Köln")?.coordinate == Coordinate(latitude: 50.9, longitude: 7.0))
        #expect(Place.city(named: "Germany") == nil)
        #expect(Place.city(named: "PST") == nil)
        for alias in PlaceIndex.aliases {
            #expect(Place.city(named: alias.alias) != nil, "\(alias.alias)")
        }
    }
}

@Suite struct OpenMeteoTests {
    @Test func onlyTheRoundedCoordinateAndTheTimeZoneAreSent() throws {
        let exact = try #require(Coordinate(latitude: 35.68951, longitude: 139.69171))
        let url = OpenMeteo.url(for: exact, in: tokyo.timeZone)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host() == "api.open-meteo.com" && url.scheme == "https")
        #expect(items.first { $0.name == "latitude" }?.value == "35.7")
        #expect(items.first { $0.name == "longitude" }?.value == "139.7")
        #expect(items.first { $0.name == "timezone" }?.value == "Asia/Tokyo")
        #expect(items.map(\.name) == ["latitude", "longitude", "timezone", "forecast_days", "current", "daily"])
    }

    @Test func theAnswerIsRead() throws {
        let forecast = try #require(OpenMeteo.forecast(from: answer, in: tokyo.timeZone))
        #expect(forecast.now == Forecast.Now(temperature: 5.4, condition: .lightRain, isDay: false))
        // The last one has no numbers yet.
        #expect(forecast.days.map(\.condition) == [.rain, .lightRain, .lightSnow])
        #expect(forecast.day(of: evening, in: tokyo.timeZone)?.high == 15.9)
    }

    @Test func whatIsNoForecastIsAnError() async {
        for (body, status) in [("{}", 200), ("{\"error\":true}", 400), (String(decoding: answer, as: UTF8.self), 429)] {
            let service = OpenMeteo { _ in (Data(body.utf8), status) }
            await #expect(throws: InkyError.self) { try await service.forecast(at: tokyo.coordinate!, in: tokyo.timeZone) }
        }
    }
}

/// Counts what it is asked instead of asking anyone.
@MainActor
private final class StubWeather: WeatherService {
    var error: (any Error)?
    private(set) var asked: [Coordinate] = []

    func forecast(at coordinate: Coordinate, in timeZone: TimeZone) async throws -> Forecast {
        asked.append(coordinate)
        if let error { throw error }
        return OpenMeteo.forecast(from: answer, in: timeZone)!
    }
}

@MainActor
@Suite struct WeatherModuleTests {
    private final class Clock { var now = evening }

    private let service = StubWeather()
    private let clock = Clock()

    private func makeModule(allowed: Bool = true, home: Place? = nil, locale: Locale = locale, pause: Duration = .zero) -> WeatherModule {
        let module = WeatherModule(service: service, places: { places }, locale: locale, pause: pause, now: { [clock] in clock.now })
        module.isAllowed = allowed
        module.home = home
        return module
    }

    /// The answer to `query` once there is one.
    private func answer(_ query: String, in module: WeatherModule) async throws -> ResultItem {
        await withCheckedContinuation { continuation in
            module.onChange = {
                module.onChange = nil
                continuation.resume()
            }
            #expect(module.instantResults(for: query).first?.title == "Looking up the weather…")
        }
        return try #require(module.instantResults(for: query).first)
    }

    @Test func nothingIsAskedBeforeTheUserAgreed() async throws {
        let module = makeModule(allowed: false, home: berlin)
        var asked = 0
        var switchedOff = 0
        module.onAskToAllow = { asked += 1 }
        module.onSwitchOff = { switchedOff += 1 }
        for query in ["weather in tokyo", "weather in tokyo tomorrow", "weather"] {
            #expect(module.instantResults(for: query).map(\.id) == ["weather:offer"])
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(service.asked.isEmpty)
        let offer = try #require(module.instantResults(for: "weather in tokyo").first)
        try await offer.actions[0].perform(ActionContext())
        try await offer.actions[1].perform(ActionContext())
        #expect(asked == 1 && switchedOff == 1)
        #expect(module.instantResults(for: "something else").isEmpty)
    }

    @Test func switchingItOffStopsWhatWasAboutToBeAsked() async throws {
        let module = makeModule(pause: .milliseconds(30))
        _ = module.instantResults(for: "weather in tokyo")
        module.isAllowed = false
        try await Task.sleep(for: .milliseconds(100))
        #expect(service.asked.isEmpty)
    }

    @Test func theWeatherNowIsShown() async throws {
        let item = try await answer("weather in tokyo", in: makeModule())
        #expect(item.title == "5° · Light rain")
        #expect(item.subtitle == "Tokyo, JP · High 16°, low 5° · Open-Meteo")
        #expect(item.icon == .symbol("cloud.rain.fill", tint: .blue))
        #expect(item.actions.map(\.title) == ["Copy", "Visit Open-Meteo.com"])
    }

    @Test func oneRequestAnswersForEveryDay() async throws {
        let module = makeModule()
        let tomorrow = try await answer("weather in tokyo tomorrow", in: module)
        #expect(tomorrow.title == "7° / 4° · Light rain")
        #expect(tomorrow.subtitle == "Tokyo, JP · Fri 25 · 100% rain · Open-Meteo")
        let saturday = try #require(module.instantResults(for: "tokyo weather saturday").first)
        #expect(saturday.title == "2° / 0° · Light snow")
        #expect(saturday.subtitle?.contains("69% snow") == true)
        #expect(service.asked == [tokyo.coordinate!])
    }

    @Test func anAnswerIsKeptForAWhile() async throws {
        let module = makeModule()
        _ = try await answer("weather in tokyo", in: module)
        clock.now += WeatherModule.lifetime + 1
        _ = try await answer("weather in tokyo", in: module)
        #expect(service.asked.count == 2)
    }

    @Test func degreesAreThoseOfTheMac() async throws {
        let item = try await answer("weather in tokyo", in: makeModule(locale: Locale(identifier: "en_US")))
        #expect(item.title == "42° · Light rain")
    }

    @Test func theHomeIsMeantWhereNoPlaceIsNamed() async throws {
        let module = makeModule(home: berlin)
        #expect(try await answer("weather", in: module).subtitle?.hasPrefix("Berlin, DE") == true)
        module.home = nil
        #expect(module.instantResults(for: "weather").isEmpty)
        #expect(module.instantResults(for: "weather tomorrow").map(\.id) == ["weather:home"])
    }

    @Test func aDayTooFarAwayIsNotAskedAbout() async throws {
        let module = makeModule()
        let item = try #require(module.instantResults(for: "weather in tokyo 1 march").first)
        #expect(item.title.hasPrefix("No forecast for"))
        try await Task.sleep(for: .milliseconds(20))
        #expect(service.asked.isEmpty)
        // One that is within reach, but has no numbers yet.
        #expect(try await answer("weather in tokyo 8 jan", in: module).title.hasPrefix("No forecast for"))
    }

    @Test func whatWentWrongIsSaid() async throws {
        service.error = InkyError("No luck")
        let item = try await answer("weather in tokyo", in: makeModule())
        #expect(item.title == "No luck")
    }

    @Test func onlyTheLastPlaceTypedIsAskedAbout() async throws {
        let module = makeModule(pause: .milliseconds(30))
        _ = module.instantResults(for: "weather in berlin")
        _ = module.instantResults(for: "weather in tokyo")
        for _ in 0..<200 where service.asked.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(service.asked == [tokyo.coordinate!])
    }
}
