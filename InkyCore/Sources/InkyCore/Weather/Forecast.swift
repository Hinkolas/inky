import Foundation

/// What it is like outside, in one or two words.
public enum WeatherCondition: Sendable, Hashable, CaseIterable {
    case clear, mostlyClear, partlyCloudy, overcast, fog
    case drizzle, freezingDrizzle
    case lightRain, rain, heavyRain, freezingRain, showers, heavyShowers
    case lightSnow, snow, heavySnow, snowShowers
    case thunderstorm, hailstorm

    public var title: String {
        switch self {
        case .clear: "Clear"
        case .mostlyClear: "Mostly clear"
        case .partlyCloudy: "Partly cloudy"
        case .overcast: "Overcast"
        case .fog: "Fog"
        case .drizzle: "Drizzle"
        case .freezingDrizzle: "Freezing drizzle"
        case .lightRain: "Light rain"
        case .rain: "Rain"
        case .heavyRain: "Heavy rain"
        case .freezingRain: "Freezing rain"
        case .showers: "Showers"
        case .heavyShowers: "Heavy showers"
        case .lightSnow: "Light snow"
        case .snow: "Snow"
        case .heavySnow: "Heavy snow"
        case .snowShowers: "Snow showers"
        case .thunderstorm: "Thunderstorm"
        case .hailstorm: "Hailstorm"
        }
    }

    /// Whether what falls is snow.
    var isSnow: Bool {
        switch self {
        case .lightSnow, .snow, .heavySnow, .snowShowers: true
        default: false
        }
    }

    public func icon(isDay: Bool = true) -> Icon {
        switch self {
        case .clear, .mostlyClear:
            isDay ? .symbol("sun.max.fill", tint: .orange) : .symbol("moon.stars.fill", tint: .indigo)
        case .partlyCloudy:
            isDay ? .symbol("cloud.sun.fill", tint: .blue) : .symbol("cloud.moon.fill", tint: .indigo)
        case .overcast: .symbol("cloud.fill", tint: .gray)
        case .fog: .symbol("cloud.fog.fill", tint: .gray)
        case .drizzle, .freezingDrizzle: .symbol("cloud.drizzle.fill", tint: .blue)
        case .lightRain, .rain, .showers: .symbol("cloud.rain.fill", tint: .blue)
        case .heavyRain, .heavyShowers: .symbol("cloud.heavyrain.fill", tint: .blue)
        case .freezingRain: .symbol("cloud.sleet.fill", tint: .teal)
        case .lightSnow, .snow, .heavySnow, .snowShowers: .symbol("cloud.snow.fill", tint: .teal)
        case .thunderstorm: .symbol("cloud.bolt.rain.fill", tint: .purple)
        case .hailstorm: .symbol("cloud.hail.fill", tint: .purple)
        }
    }

    /// By the code of the World Meteorological Organization, of which
    /// Open-Meteo uses these. Nil for any other.
    init?(code: Int) {
        switch code {
        case 0: self = .clear
        case 1: self = .mostlyClear
        case 2: self = .partlyCloudy
        case 3: self = .overcast
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57: self = .freezingDrizzle
        case 61: self = .lightRain
        case 63: self = .rain
        case 65: self = .heavyRain
        case 66, 67: self = .freezingRain
        case 71: self = .lightSnow
        case 73, 77: self = .snow
        case 75: self = .heavySnow
        case 80, 81: self = .showers
        case 82: self = .heavyShowers
        case 85, 86: self = .snowShowers
        case 95: self = .thunderstorm
        case 96, 99: self = .hailstorm
        default: return nil
        }
    }
}

/// The weather of one place: how it is, and how the days to come will be.
public struct Forecast: Sendable, Equatable {
    /// Temperatures are in degrees Celsius.
    public struct Now: Sendable, Equatable {
        public var temperature: Double
        public var condition: WeatherCondition
        public var isDay: Bool

        public init(temperature: Double, condition: WeatherCondition, isDay: Bool) {
            self.temperature = temperature
            self.condition = condition
            self.isDay = isDay
        }
    }

    public struct Day: Sendable, Equatable {
        /// A moment of the day, at the place.
        public var date: Date
        public var high: Double
        public var low: Double
        public var condition: WeatherCondition
        /// How likely it is that something falls, in percent.
        public var chanceOfRain: Int?

        public init(date: Date, high: Double, low: Double, condition: WeatherCondition, chanceOfRain: Int?) {
            self.date = date
            self.high = high
            self.low = low
            self.condition = condition
            self.chanceOfRain = chanceOfRain
        }
    }

    public var now: Now
    public var days: [Day]

    public init(now: Now, days: [Day]) {
        self.now = now
        self.days = days
    }

    /// The day that `date` is on in `timeZone`, if there is a forecast for it.
    func day(of date: Date, in timeZone: TimeZone) -> Day? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return days.first { calendar.isDate($0.date, inSameDayAs: date) }
    }
}

/// Knows the weather.
public protocol WeatherService: Sendable {
    /// The days are those of `timeZone`.
    func forecast(at coordinate: Coordinate, in timeZone: TimeZone) async throws -> Forecast
}
