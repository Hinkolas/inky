import AppKit
import InkyCore
import Observation
import ServiceManagement

/// Whether Inky is drawn light or dark.
enum AppearanceMode: String, CaseIterable, Identifiable {
    /// Follow the Mac.
    case system
    case light
    case dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Nil leaves the choice to the system.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// How long after the launcher was put away it opens again as it was left.
enum ResumeWindow: String, CaseIterable, Identifiable {
    case off
    case minute
    case fiveMinutes
    case always

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "Never"
        case .minute: "Within 1 minute"
        case .fiveMinutes: "Within 5 minutes"
        case .always: "Always"
        }
    }

    /// In seconds.
    var duration: TimeInterval {
        switch self {
        case .off: 0
        case .minute: 60
        case .fiveMinutes: 300
        case .always: .infinity
        }
    }
}

/// User settings, stored in UserDefaults.
@Observable
final class Preferences {
    static let shared = Preferences()

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored var onHotkeyChange: (() -> Void)?
    @ObservationIgnored var onMenuBarChange: (() -> Void)?
    @ObservationIgnored var onAppearanceChange: (() -> Void)?
    @ObservationIgnored var onFaviconSourceChange: (() -> Void)?
    @ObservationIgnored var onExchangeRateSourceChange: (() -> Void)?
    @ObservationIgnored var onPixelsPerRemChange: (() -> Void)?
    @ObservationIgnored var onColorPickFormatChange: (() -> Void)?
    @ObservationIgnored var onTranslationPairChange: (() -> Void)?
    /// Called when the user agreed to the weather, or moved.
    @ObservationIgnored var onWeatherChange: (() -> Void)?
    @ObservationIgnored var onClipboardRetentionChange: (() -> Void)?
    @ObservationIgnored var onClipboardConcealedChange: (() -> Void)?
    @ObservationIgnored var onHistoryLimitChange: (() -> Void)?
    /// Called when a module was turned on or off.
    @ObservationIgnored var onModulesChange: (() -> Void)?
    /// Called when zones are to be shown at other times.
    @ObservationIgnored var onZoneDisplayChange: (() -> Void)?

    var hotkey: KeyCombo {
        didSet {
            defaults.set(try? JSONEncoder().encode(hotkey), forKey: Key.hotkey)
            onHotkeyChange?()
        }
    }

    /// Whether macOS accepted the hotkey. Set by the app after registering it.
    var isHotkeyAvailable = true

    /// True while the settings window is capturing a new hotkey, of Inky or
    /// of a command.
    var isRecordingHotkey = false {
        didSet { onHotkeyChange?() }
    }

    var showMenuBarIcon: Bool {
        didSet {
            defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon)
            onMenuBarChange?()
        }
    }

    var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            onAppearanceChange?()
        }
    }

    /// Whether the launcher animates. The Mac's Reduce Motion still applies.
    var animations: Bool {
        didSet { defaults.set(animations, forKey: Key.animations) }
    }

    /// How long the launcher, put away by a click elsewhere or by its
    /// hotkey, opens again with what was in it.
    var resumeWindow: ResumeWindow {
        didSet { defaults.set(resumeWindow.rawValue, forKey: Key.resumeWindow) }
    }

    /// How many searches the launcher remembers for ↑ to bring back. None
    /// switches that off.
    var historyLimit: Int {
        didSet {
            defaults.set(historyLimit, forKey: Key.historyLimit)
            onHistoryLimitChange?()
        }
    }

    static let historyLimits = [0, 25, 50, 100, 250]

    /// Where website icons come from, if anywhere.
    var faviconSource: FaviconSource {
        didSet {
            defaults.set(faviconSource.rawValue, forKey: Key.faviconSource)
            onFaviconSourceChange?()
        }
    }

    /// Where exchange rates come from, if anywhere.
    var exchangeRateSource: ExchangeRateSource {
        didSet {
            defaults.set(exchangeRateSource.rawValue, forKey: Key.exchangeRateSource)
            onExchangeRateSourceChange?()
        }
    }

    /// How many pixels the calculator takes a rem to be.
    var pixelsPerRem: Int {
        didSet {
            defaults.set(pixelsPerRem, forKey: Key.pixelsPerRem)
            onPixelsPerRemChange?()
        }
    }

    static let pixelsPerRemRange = 1...100

    /// How Pick Color writes the color it copies.
    var colorPickFormat: ColorValue.Format {
        didSet {
            defaults.set(colorPickFormat.rawValue, forKey: Key.colorPickFormat)
            onColorPickFormatChange?()
        }
    }

    /// The two languages Translate goes back and forth between.
    var translationPair: LanguagePair {
        didSet {
            defaults.set([translationPair.first.id, translationPair.second.id], forKey: Key.translationLanguages)
            onTranslationPairChange?()
        }
    }

    /// Whether the user agreed that Open-Meteo is asked for the weather.
    /// Until then Weather is off, whatever its switch was last set to.
    var agreesToWeather: Bool {
        didSet {
            defaults.set(agreesToWeather, forKey: Key.agreesToWeather)
            onWeatherChange?()
        }
    }

    /// The name of the city the weather is about where none is named. It may
    /// be empty, or no city at all.
    var weatherHome: String {
        didSet {
            defaults.set(weatherHome, forKey: Key.weatherHome)
            onWeatherChange?()
        }
    }

    var fileSearchLimit: Int {
        didSet { defaults.set(fileSearchLimit, forKey: Key.fileSearchLimit) }
    }

    /// How long the clipboard history keeps a copy.
    var clipboardRetention: ClipboardRetention {
        didSet {
            defaults.set(clipboardRetention.rawValue, forKey: Key.clipboardRetention)
            onClipboardRetentionChange?()
        }
    }

    /// Whether the clipboard history keeps what password managers mark as
    /// confidential. Off unless the user turns it on.
    var clipboardKeepsConcealed: Bool {
        didSet {
            defaults.set(clipboardKeepsConcealed, forKey: Key.clipboardKeepsConcealed)
            onClipboardConcealedChange?()
        }
    }

    /// Whether Return, in the clipboard history, pastes into the application
    /// the user is in. Otherwise it copies, and ⌘↵ pastes.
    var clipboardPastes: Bool {
        didSet { defaults.set(clipboardPastes, forKey: Key.clipboardPastes) }
    }

    /// The commands whose hotkey does nothing: macOS did not accept it, or
    /// it is the one that opens Inky. Set by the app after registering them.
    var unavailableHotkeys: Set<String> = []

    /// The window shortcuts macOS did not accept. Set by the app as well.
    var unavailableWindowShortcuts: Set<KeyCombo> = []

    /// When the zones are shown while a window is dragged.
    var zoneDisplay: ZoneDisplay {
        didSet {
            defaults.set(zoneDisplay.rawValue, forKey: Key.zoneDisplay)
            onZoneDisplayChange?()
        }
    }

    /// The points kept free between windows that are put into zones.
    var windowGap: Int {
        didSet { defaults.set(windowGap, forKey: Key.windowGap) }
    }

    static let windowGapRange = 0...40

    /// The hotkey the clipboard history had when it was the only command
    /// with one. It is where the hotkeys of commands start from.
    var formerClipboardHotkey: KeyCombo? {
        defaults.data(forKey: Key.clipboardHotkey)
            .flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) }
    }

    private var disabledModules: Set<String> {
        didSet { defaults.set(disabledModules.sorted(), forKey: Key.disabledModules) }
    }

    /// The modules that are off until the user turns them on. The others are
    /// on until they are turned off.
    private static let optional: Set = [WindowModule.moduleID]

    private var enabledModules: Set<String> {
        didSet { defaults.set(enabledModules.sorted(), forKey: Key.enabledModules) }
    }

    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: Key.hasLaunchedBefore) }
        set { defaults.set(newValue, forKey: Key.hasLaunchedBefore) }
    }

    /// The version of Inky that ran last, to tell when it was updated.
    var lastVersion: String? {
        get { defaults.string(forKey: Key.lastVersion) }
        set { defaults.set(newValue, forKey: Key.lastVersion) }
    }

    private init() {
        defaults.register(defaults: [
            Key.showMenuBarIcon: true, Key.animations: true, Key.fileSearchLimit: 8, Key.pixelsPerRem: 16,
            Key.clipboardPastes: true, Key.historyLimit: 100,
        ])
        hotkey = defaults.data(forKey: Key.hotkey)
            .flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? .defaultLauncher
        showMenuBarIcon = defaults.bool(forKey: Key.showMenuBarIcon)
        appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceMode.init) ?? .system
        animations = defaults.bool(forKey: Key.animations)
        resumeWindow = defaults.string(forKey: Key.resumeWindow).flatMap(ResumeWindow.init) ?? .minute
        let limit = defaults.integer(forKey: Key.historyLimit)
        historyLimit = Self.historyLimits.contains(limit) ? limit : 100
        faviconSource = defaults.string(forKey: Key.faviconSource).flatMap(FaviconSource.init) ?? .duckDuckGo
        exchangeRateSource = defaults.string(forKey: Key.exchangeRateSource).flatMap(ExchangeRateSource.init) ?? .ecb
        let pixels = defaults.integer(forKey: Key.pixelsPerRem)
        pixelsPerRem = Self.pixelsPerRemRange.contains(pixels) ? pixels : 16
        colorPickFormat = defaults.string(forKey: Key.colorPickFormat).flatMap(ColorValue.Format.init(rawValue:)) ?? .hex
        let languages = (defaults.stringArray(forKey: Key.translationLanguages) ?? []).map(TranslationLanguage.init)
        translationPair = languages.count == 2
            ? LanguagePair(languages[0], languages[1])
            : .suggested(preferred: Locale.preferredLanguages, region: Locale.current.region?.identifier)
        agreesToWeather = defaults.bool(forKey: Key.agreesToWeather)
        weatherHome = defaults.string(forKey: Key.weatherHome) ?? ""
        fileSearchLimit = defaults.integer(forKey: Key.fileSearchLimit)
        clipboardRetention = defaults.string(forKey: Key.clipboardRetention).flatMap(ClipboardRetention.init) ?? .threeMonths
        clipboardPastes = defaults.bool(forKey: Key.clipboardPastes)
        clipboardKeepsConcealed = defaults.bool(forKey: Key.clipboardKeepsConcealed)
        zoneDisplay = defaults.string(forKey: Key.zoneDisplay).flatMap(ZoneDisplay.init) ?? .always
        windowGap = min(max(defaults.integer(forKey: Key.windowGap), Self.windowGapRange.lowerBound), Self.windowGapRange.upperBound)
        enabledModules = Set(defaults.stringArray(forKey: Key.enabledModules) ?? [])
        // Modules were called providers before, and their switches were kept under that name.
        if defaults.object(forKey: Key.disabledModules) == nil,
           let disabled = defaults.stringArray(forKey: Key.disabledProviders) {
            defaults.set(disabled, forKey: Key.disabledModules)
        }
        defaults.removeObject(forKey: Key.disabledProviders)
        disabledModules = Set(defaults.stringArray(forKey: Key.disabledModules) ?? [])
    }

    func isEnabled(_ moduleID: String) -> Bool {
        Self.optional.contains(moduleID) ? enabledModules.contains(moduleID) : !disabledModules.contains(moduleID)
    }

    /// Whether the module does what it is there for. Weather that is enabled
    /// but was not agreed to only offers to be turned on.
    func isInUse(_ moduleID: String) -> Bool {
        isEnabled(moduleID) && (moduleID != WeatherModule.moduleID || agreesToWeather)
    }

    func setEnabled(_ moduleID: String, _ enabled: Bool) {
        if Self.optional.contains(moduleID) {
            if enabled { enabledModules.insert(moduleID) } else { enabledModules.remove(moduleID) }
        } else if enabled {
            disabledModules.remove(moduleID)
        } else {
            disabledModules.insert(moduleID)
        }
        onModulesChange?()
    }

    // MARK: - Launch at login

    var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchesAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    private enum Key {
        static let hotkey = "hotkey"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let appearance = "appearance"
        static let animations = "animations"
        static let resumeWindow = "resumeWindow"
        static let historyLimit = "historyLimit"
        static let faviconSource = "faviconSource"
        static let exchangeRateSource = "exchangeRateSource"
        static let pixelsPerRem = "pixelsPerRem"
        static let colorPickFormat = "colorPickFormat"
        static let translationLanguages = "translationLanguages"
        static let agreesToWeather = "agreesToWeather"
        static let weatherHome = "weatherHome"
        static let fileSearchLimit = "fileSearchLimit"
        static let clipboardRetention = "clipboardRetention"
        static let clipboardPastes = "clipboardPastes"
        static let clipboardKeepsConcealed = "clipboardKeepsConcealed"
        static let clipboardHotkey = "clipboardHotkey"
        static let disabledModules = "disabledModules"
        static let enabledModules = "enabledModules"
        static let zoneDisplay = "zoneDisplay"
        static let windowGap = "windowGap"
        static let disabledProviders = "disabledProviders"
        static let hasLaunchedBefore = "hasLaunchedBefore"
        static let lastVersion = "lastVersion"
    }
}
