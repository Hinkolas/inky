import AppKit

/// Answers questions about the weather as they are typed.
///
/// The weather is the one thing Inky asks someone else about that depends on
/// what the user typed. So nothing is asked before the user agreed to it: until
/// `isAllowed` is set, a question is answered with the offer to turn it on.
@MainActor
public final class WeatherModule: Module {
    public static let moduleID = "weather"
    public static let title = "Weather"
    public static let icon = Icon.symbol("cloud.sun.fill", tint: .blue)

    public let id = WeatherModule.moduleID
    public let info = ModuleInfo(
        title: WeatherModule.title,
        summary: "Type a question about the weather somewhere to see its answer. It comes from Open-Meteo.",
        icon: WeatherModule.icon
    )
    public var onChange: (@MainActor () -> Void)?

    /// Whether the user agreed that Open-Meteo is asked, and has the weather
    /// switched on. Nothing leaves the Mac while this is false.
    public var isAllowed = false {
        didSet {
            guard isAllowed != oldValue else { return }
            forget()
            onChange?()
        }
    }

    /// The city "weather" on its own is about.
    public var home: Place? {
        didSet { if home != oldValue { onChange?() } }
    }

    /// Set by the app to ask whether Open-Meteo may be asked.
    public var onAskToAllow: (@MainActor () -> Void)?
    /// Set by the app to switch the weather off, offer included.
    public var onSwitchOff: (@MainActor () -> Void)?
    /// Set by the app to show the settings, where the home city is chosen.
    public var onChooseHome: (@MainActor () -> Void)?

    private let service: any WeatherService
    private let places: () -> PlaceIndex
    private let locale: Locale
    private let names: Names
    /// How long to wait for the next key before asking.
    private let pause: Duration
    private let now: () -> Date

    /// What was answered, for as long as it is worth showing. In memory only.
    private var kept: [Coordinate: (forecast: Forecast, fetched: Date)] = [:]
    /// The requests that are on their way.
    private var running: [Coordinate: Task<Forecast, any Error>] = [:]
    /// What went wrong last, and where.
    private var failure: (coordinate: Coordinate, message: String, time: ContinuousClock.Instant)?
    /// Waits for a pause in typing, and for the answer after it.
    private var waiting: (coordinate: Coordinate, task: Task<Void, Never>)?

    /// Open-Meteo has new numbers every quarter of an hour.
    static let lifetime: TimeInterval = 30 * 60

    public convenience init(service: any WeatherService = OpenMeteo()) {
        self.init(service: service, places: { .shared })
    }

    init(
        service: any WeatherService,
        places: @escaping () -> PlaceIndex,
        locale: Locale = .current,
        pause: Duration = .milliseconds(300),
        now: @escaping () -> Date = { .now }
    ) {
        self.service = service
        self.places = places
        self.locale = locale
        self.pause = pause
        self.now = now
        names = Names(locale: locale)
    }

    public func instantResults(for query: String) -> [ResultItem] {
        guard let asked = WeatherQuery(query, home: home, places: places, names: names, locale: locale, now: now()) else {
            stopWaiting()
            return []
        }
        guard isAllowed else { return [offer] }
        guard let place = asked.place ?? home, let coordinate = place.coordinate else { return [homeRequest] }
        if let day = asked.day, daysAhead(day, in: asked.timeZone) >= OpenMeteo.days {
            stopWaiting()
            return [tooFar(day, place)]
        }
        if let forecast = keptForecast(at: coordinate) {
            stopWaiting()
            return [item(for: asked, at: place, forecast)]
        }
        // What did not work is tried again, but not by the very refresh that
        // shows that it did not.
        if let failure, failure.coordinate == coordinate, failure.time.duration(to: .now) < .seconds(3) {
            return [row(title: failure.message, subtitle: place.name)]
        }
        wait(for: place, at: coordinate)
        return [row(title: "Looking up the weather…", subtitle: place.name)]
    }

    // MARK: - Asking

    private func keptForecast(at coordinate: Coordinate) -> Forecast? {
        guard let kept = kept[coordinate], now().timeIntervalSince(kept.fetched) < Self.lifetime else { return nil }
        return kept.forecast
    }

    /// Asks once nothing was typed for a moment. A request that was sent is
    /// not taken back: the next day asked about is in its answer too.
    private func wait(for place: Place, at coordinate: Coordinate) {
        guard waiting?.coordinate != coordinate else { return }
        stopWaiting()
        waiting = (coordinate, Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            await self?.ask(for: place, at: coordinate)
            guard !Task.isCancelled, let self else { return }
            waiting = nil
            onChange?()
        })
    }

    private func stopWaiting() {
        waiting?.task.cancel()
        waiting = nil
    }

    /// The only place anything is sent from.
    private func ask(for place: Place, at coordinate: Coordinate) async {
        guard isAllowed else { return }
        let work = running[coordinate] ?? Task { [service] in
            try await service.forecast(at: coordinate, in: place.timeZone)
        }
        running[coordinate] = work
        let result = await work.result
        // Taken care of by another who waited for it, or forgotten meanwhile,
        // as when the weather was switched off.
        guard running[coordinate] == work else { return }
        running[coordinate] = nil
        switch result {
        case .success(let forecast):
            kept = kept.filter { now().timeIntervalSince($0.value.fetched) < Self.lifetime }
            kept[coordinate] = (forecast, now())
            failure = nil
        case .failure(let error):
            failure = (coordinate, error.localizedDescription, .now)
        }
    }

    private func forget() {
        stopWaiting()
        for work in running.values { work.cancel() }
        running = [:]
        kept = [:]
        failure = nil
    }

    // MARK: - Rows

    private func row(title: String, subtitle: String?, icon: Icon = WeatherModule.icon, actions: [Action] = []) -> ResultItem {
        // The same row while the answer is on its way, so it stays selected.
        ResultItem(id: "weather:result", title: title, subtitle: subtitle, icon: icon, kind: Self.title, actions: actions)
    }

    private var offer: ResultItem {
        ResultItem(
            id: "weather:offer",
            title: "Turn on Weather",
            subtitle: "It comes from \(OpenMeteo.name), so it needs your OK",
            icon: Self.icon,
            kind: Self.title,
            actions: [
                Action("Turn On…", symbol: "cloud.sun", behavior: .keepOpen) { [weak self] _ in self?.onAskToAllow?() },
                Action("Don’t Offer Weather", symbol: "nosign", behavior: .keepOpen) { [weak self] _ in self?.onSwitchOff?() },
            ]
        )
    }

    private var homeRequest: ResultItem {
        ResultItem(
            id: "weather:home",
            title: "Choose your home city",
            subtitle: "Or say where: weather in tokyo tomorrow",
            icon: Self.icon,
            kind: Self.title,
            actions: [
                Action("Open Settings", symbol: "gearshape", behavior: .keepOpen) { [weak self] _ in self?.onChooseHome?() },
            ]
        )
    }

    private func tooFar(_ day: Date, _ place: Place) -> ResultItem {
        row(
            title: "No forecast for \(label(for: day, in: place.timeZone)) yet",
            subtitle: "\(place.shortName) · Forecasts reach two weeks ahead"
        )
    }

    private func item(for asked: WeatherQuery, at place: Place, _ forecast: Forecast) -> ResultItem {
        let title: String
        // There is little room: the rest of the row is the title and a key.
        var details = [place.shortName]
        let icon: Icon
        if let day = asked.day {
            guard let there = forecast.day(of: day, in: place.timeZone) else { return tooFar(day, place) }
            title = "\(degrees(there.high)) / \(degrees(there.low)) · \(there.condition.title)"
            details.append(shortLabel(for: day, in: place.timeZone))
            if let chance = there.chanceOfRain {
                details.append("\(chance)% \(there.condition.isSnow ? "snow" : "rain")")
            }
            icon = there.condition.icon()
        } else {
            let current = forecast.now
            title = "\(degrees(current.temperature)) · \(current.condition.title)"
            if let today = forecast.day(of: now(), in: place.timeZone) {
                details.append("High \(degrees(today.high)), low \(degrees(today.low))")
            }
            icon = current.condition.icon(isDay: current.isDay)
        }
        // Its license asks for credit next to the data, and a link: that is
        // the second action, as a row has no links.
        details.append(OpenMeteo.name)
        return row(
            title: title, subtitle: details.joined(separator: " · "), icon: icon,
            actions: [
                .copy(title, title: "Copy"),
                Action("Visit Open-Meteo.com", symbol: "safari") { _ in NSWorkspace.shared.open(OpenMeteo.website) },
            ]
        )
    }

    // MARK: - Words

    /// In whole degrees of the unit the user's Mac is set to.
    private func degrees(_ celsius: Double) -> String {
        let unit = UnitTemperature(forLocale: locale, usage: .weather)
        let value = Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit).value
        return Int(value.rounded()).formatted(.number.locale(locale)) + "°"
    }

    private func label(for day: Date, in timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(locale)
        style.timeZone = timeZone
        return day.formatted(style)
    }

    /// "Fri 25": within two weeks, a day needs no month.
    private func shortLabel(for day: Date, in timeZone: TimeZone) -> String {
        var weekday = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale)
        weekday.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return "\(day.formatted(weekday)) \(calendar.component(.day, from: day))"
    }

    private func daysAhead(_ day: Date, in timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now()), to: day).day ?? 0
    }
}
