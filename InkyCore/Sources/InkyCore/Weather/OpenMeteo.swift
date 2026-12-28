import Foundation

/// The weather from open-meteo.com, a service that takes no account and no
/// key. It is not Inky's: `WeatherModule` asks it only once the user agreed.
///
/// What is sent is the rounded coordinate of a city and its time zone. Every
/// question about a place sends the same, so the day that is asked about is
/// not told.
public struct OpenMeteo: WeatherService {
    public static let name = "Open-Meteo"
    public static let website = URL(string: "https://open-meteo.com/")!
    /// How it asks to be credited wherever its data is shown, with a link to
    /// its website.
    public static let credit = "Weather data by Open-Meteo.com"
    /// The license of the data, CC BY 4.0, and the weather services it is from.
    public static let license = URL(string: "https://open-meteo.com/en/licence")!
    /// The terms and the privacy policy.
    public static let terms = URL(string: "https://open-meteo.com/en/terms")!
    /// How many days there are forecasts for, today among them. The last of
    /// them can be incomplete.
    static let days = 16

    private let fetch: Download.Fetch

    public init(fetch: @escaping Download.Fetch = Download.fetch) {
        self.fetch = fetch
    }

    public func forecast(at coordinate: Coordinate, in timeZone: TimeZone) async throws -> Forecast {
        let answer: (data: Data, status: Int)
        do {
            answer = try await fetch(Self.url(for: coordinate, in: timeZone))
        } catch {
            throw InkyError("\(Self.name) could not be reached")
        }
        guard answer.status == 200, let forecast = Self.forecast(from: answer.data, in: timeZone) else {
            throw InkyError("\(Self.name) did not answer with a forecast")
        }
        return forecast
    }

    static func url(for coordinate: Coordinate, in timeZone: TimeZone) -> URL {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinate.longitude)),
            URLQueryItem(name: "timezone", value: timeZone.identifier),
            URLQueryItem(name: "forecast_days", value: String(days)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
        ]
        return components.url!
    }

    static func forecast(from data: Data, in timeZone: TimeZone) -> Forecast? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let condition = WeatherCondition(code: answer.current.weatherCode)
        else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let daily = answer.daily
        let days = daily.time.indices.compactMap { index -> Forecast.Day? in
            func value<Value>(_ values: [Value?]) -> Value? {
                values.indices.contains(index) ? values[index] : nil
            }
            let parts = daily.time[index].split(separator: "-").compactMap { Int($0) }
            // At noon, which every day has, whatever the clocks do.
            guard parts.count == 3,
                  let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
                  let high = value(daily.high), let low = value(daily.low),
                  let condition = value(daily.weatherCode).flatMap(WeatherCondition.init(code:))
            else { return nil }
            return Forecast.Day(
                date: date, high: high, low: low, condition: condition, chanceOfRain: value(daily.chanceOfRain)
            )
        }
        let current = answer.current
        return Forecast(
            now: Forecast.Now(temperature: current.temperature, condition: condition, isDay: current.isDay == 1),
            days: days
        )
    }

    /// What it answers, with the names of its fields as they are asked for.
    private struct Answer: Decodable {
        struct Current: Decodable {
            var temperature: Double
            var weatherCode: Int
            var isDay: Int

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case weatherCode = "weather_code"
                case isDay = "is_day"
            }
        }

        struct Daily: Decodable {
            var time: [String]
            var weatherCode: [Int?]
            var high: [Double?]
            var low: [Double?]
            var chanceOfRain: [Int?]

            enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case high = "temperature_2m_max"
                case low = "temperature_2m_min"
                case chanceOfRain = "precipitation_probability_max"
            }
        }

        var current: Current
        var daily: Daily
    }
}
