#if DEBUG
import Foundation
import InkyCore

/// Made-up weather, the same everywhere: used by a run with `--data`, which
/// asks no one for the real one.
struct WeatherSamples: WeatherService {
    func forecast(at coordinate: Coordinate, in timeZone: TimeZone) async throws -> Forecast {
        let conditions: [WeatherCondition] = [.rain, .partlyCloudy, .clear, .lightSnow, .fog, .thunderstorm, .overcast]
        let days = (0..<14).map { index in
            Forecast.Day(
                date: Date.now.addingTimeInterval(Double(index) * 86_400),
                high: 16 - Double(index), low: 5 - Double(index),
                condition: conditions[index % conditions.count], chanceOfRain: [90, 20, 0, 70, 10, 95, 30][index % 7]
            )
        }
        return Forecast(now: .init(temperature: 5.4, condition: .lightRain, isDay: true), days: days)
    }
}
#endif
