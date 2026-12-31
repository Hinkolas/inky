import AppKit
import InkyCore

/// Builds the app's long-lived objects and wires them together.
final class AppContext {
    let preferences = Preferences.shared
    let quicklinks: QuicklinkStore
    let favicons: FaviconStore
    let exchangeRates: ExchangeRateStore
    let engine: SearchEngine
    let uninstaller: ApplicationUninstaller
    let clipboard: ClipboardHistory
    let inputHistory: InputHistory
    let launcher: LauncherController
    let fileModule = FileModule()
    let contacts: ContactsModule
    let translation: TranslationModule
    let weather: WeatherModule
    let windows: WindowManager
    let updates = Updates()

    /// Called when the commands that can be run, or their hotkeys, may have
    /// changed.
    var onCommandsChange: () -> Void = {}
    /// Called when the welcome window closes.
    var onOnboardingClose: () -> Void = {}

    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var updateNotice: UpdateNotice?
    private let clipboardModule = ClipboardModule()
    /// False until the app says that what is copied may be kept.
    private var recordsClipboard = false

    init() {
        #if DEBUG
        let directory = DebugLaunch.dataDirectory ?? AppSupport.directory
        let caches = DebugLaunch.dataDirectory ?? AppSupport.cacheDirectory
        // A run with data of its own uninstalls only what is in that folder,
        // so nothing it does can reach a real application.
        uninstaller = DebugLaunch.dataDirectory.map {
            ApplicationUninstaller(home: $0.path, coversSystem: false)
        } ?? ApplicationUninstaller()
        // And it has a pasteboard to itself: what the user copies is not
        // read, and what it copies does not replace it.
        let pasteboard = DebugLaunch.dataDirectory == nil ? NSPasteboard.general : NSPasteboard.withUniqueName()
        // And contacts that are made up, so that macOS never asks to read
        // the user's on its account.
        contacts = DebugLaunch.dataDirectory == nil
            ? ContactsModule()
            : ContactsModule(reader: ContactSamples(access: DebugLaunch.contactsAccess))
        let translator = DebugLaunch.translator
        // And weather that is made up, so that no one is asked for it.
        weather = DebugLaunch.dataDirectory == nil ? WeatherModule() : WeatherModule(service: WeatherSamples())
        #else
        let directory = AppSupport.directory
        let caches = AppSupport.cacheDirectory
        uninstaller = ApplicationUninstaller()
        let pasteboard = NSPasteboard.general
        contacts = ContactsModule()
        let translator = AppleTranslator()
        weather = WeatherModule()
        #endif
        translation = TranslationModule(translator: translator, pair: preferences.translationPair)
        #if DEBUG
        // Nor does such a run read what the user has selected.
        if DebugLaunch.dataDirectory != nil {
            translation.readSelection = { _ in try DebugLaunch.selection() }
        }
        #endif
        preferences.onTranslationPairChange = { [preferences, translation] in
            translation.pair = preferences.translationPair
        }
        clipboard = ClipboardHistory(
            store: ClipboardStore(directory: directory.appendingPathComponent("Clipboard", isDirectory: true)),
            pasteboard: pasteboard,
            retention: preferences.clipboardRetention,
            keepsConcealed: preferences.clipboardKeepsConcealed
        )
        preferences.onClipboardRetentionChange = { [preferences, clipboard] in
            clipboard.retention = preferences.clipboardRetention
        }
        preferences.onClipboardConcealedChange = { [preferences, clipboard] in
            clipboard.keepsConcealed = preferences.clipboardKeepsConcealed
        }
        quicklinks = QuicklinkStore(fileURL: directory.appendingPathComponent("quicklinks.json"))

        favicons = FaviconStore(
            directory: caches.appendingPathComponent("Favicons", isDirectory: true),
            source: preferences.faviconSource
        )
        IconCache.shared.favicons = favicons
        preferences.onFaviconSourceChange = { [preferences, favicons] in
            favicons.source = preferences.faviconSource
        }

        exchangeRates = ExchangeRateStore(
            directory: caches.appendingPathComponent("ExchangeRates", isDirectory: true),
            source: preferences.exchangeRateSource
        )
        preferences.onExchangeRateSourceChange = { [preferences, exchangeRates] in
            exchangeRates.source = preferences.exchangeRateSource
        }

        let calculator = CalculatorModule(exchangeRates: exchangeRates)
        calculator.pixelsPerRem = Double(preferences.pixelsPerRem)
        preferences.onPixelsPerRemChange = { [preferences, calculator] in
            calculator.pixelsPerRem = Double(preferences.pixelsPerRem)
        }

        let commands = InkyCommandModule()
        let quicklinkModule = QuicklinkModule(store: quicklinks)
        let applications = ApplicationModule(uninstaller: uninstaller)
        let browser = BrowserModule()
        fileModule.maxResults = preferences.fileSearchLimit
        #if DEBUG
        // A run with data of its own finds only the files in that folder.
        fileModule.scopes = DebugLaunch.dataDirectory.map { [$0.appendingPathComponent("Files", isDirectory: true).path] }
        #endif

        let usage = UsageStore(fileURL: directory.appendingPathComponent("usage.json"))
        let color = ColorModule(usage: usage)
        color.pickFormat = preferences.colorPickFormat
        preferences.onColorPickFormatChange = { [preferences, color] in
            color.pickFormat = preferences.colorPickFormat
        }

        inputHistory = InputHistory(
            fileURL: directory.appendingPathComponent("history.json"),
            limit: preferences.historyLimit
        )
        // The rankings remember what was typed to find an item. Searches
        // that are not to be kept are not kept there either.
        usage.keepsQueries = preferences.historyLimit > 0
        preferences.onHistoryLimitChange = { [preferences, inputHistory, usage] in
            inputHistory.limit = preferences.historyLimit
            usage.keepsQueries = preferences.historyLimit > 0
        }
        // Until the user chooses, the fallbacks are what the quicklinks say.
        let fallbacks = FallbackStore(
            fileURL: directory.appendingPathComponent("fallbacks.json"),
            initial: quicklinks.initialFallbacks
        )

        // The clipboard history had a hotkey before any other command could.
        let commandStore = CommandStore(
            fileURL: directory.appendingPathComponent("commands.json"),
            initialHotkeys: preferences.formerClipboardHotkey.map { [ClipboardModule.historyID: $0] } ?? [:]
        )

        #if DEBUG
        let movesWindows = DebugLaunch.dataDirectory == nil
        #else
        let movesWindows = true
        #endif
        windows = WindowManager(
            shortcuts: WindowShortcutStore(fileURL: directory.appendingPathComponent("windows.json")),
            preferences: preferences,
            isLive: movesWindows
        )
        let windowModule = WindowModule()
        let system = SystemModule()

        // This order is the order of sections when nothing is typed.
        engine = SearchEngine(
            modules: [
                quicklinkModule,
                commands,
                clipboardModule,
                system,
                windowModule,
                applications,
                SystemSettingsModule(),
                contacts,
                calculator,
                TimeModule(),
                weather,
                color,
                translation,
                browser,
                fileModule,
            ],
            usage: usage,
            fallbacks: fallbacks,
            commands: commandStore,
            index: SearchIndex(fileURL: directory.appendingPathComponent("index.sqlite"))
        )
        engine.isEnabled = { [preferences] id in preferences.isEnabled(id) }

        // The pictures of what the index holds, such as a contact's photo,
        // are asked of their source when they are shown, and asked again
        // when its items changed.
        let pictures = PictureStore { [engine] source, id in await engine.picture(of: id, from: source) }
        IconCache.shared.pictures = pictures
        let indexDidChange = engine.index.onChange
        engine.index.onChange = {
            indexDidChange?()
            pictures.invalidate()
        }

        launcher = LauncherController(
            engine: engine, quicklinks: quicklinks, uninstaller: uninstaller, clipboard: clipboard, history: inputHistory
        )
        launcher.resumesWithin = { [preferences] in preferences.resumeWindow.duration }
        launcher.model.pastesOnReturn = { [preferences] in preferences.clipboardPastes }
        #if DEBUG
        // A run with data of its own must not type into the user's applications.
        launcher.model.pressesKeys = DebugLaunch.dataDirectory == nil
        #endif
        launcher.model.fileScopes = fileModule.scopes
        launcher.model.contactsModule = contacts
        launcher.model.translationModule = translation
        launcher.model.downloadLanguages = { [unowned self] direction in
            // What was typed is still there afterwards.
            launcher.hide(resumable: true)
            showSettings(pane: translation.id, download: direction, closingLauncher: false)
        }
        launcher.model.configureContacts = { [unowned self] in showSettings(pane: contacts.id) }
        launcher.model.openSettings = { [unowned self] pane in
            // A text or a quicklink that is being written is still there
            // afterwards.
            launcher.hide(resumable: true)
            showSettings(pane: pane, closingLauncher: false)
        }
        launcher.model.configureFallbacks = { [unowned self] in showSettings(pane: "fallbacks") }
        launcher.model.configureCommand = { [unowned self] item in showSettings(pane: "commands", search: item.title) }

        commands.openSettings = { [unowned self] in showSettings(pane: "general") }
        if Updates.isSupported {
            commands.checkForUpdates = { [updates] in updates.check() }
        }
        commands.createQuicklink = { [unowned self] in launcher.model.editQuicklink(nil) }
        commands.manageQuicklinks = { [unowned self] in launcher.model.showQuicklinks() }
        quicklinkModule.onEdit = { [unowned self] quicklink in launcher.model.editQuicklink(quicklink) }
        browser.onCreateQuicklink = { [unowned self] link in launcher.model.createQuicklink(to: link) }
        quicklinkModule.onDelete = { [unowned self] quicklink in launcher.model.deleteQuicklink(quicklink) }
        system.onFailure = { [unowned self] error in launcher.model.report(error) }
        applications.onIconsChange = { IconCache.shared.invalidateFileIcons(at: $0) }
        applications.onUninstall = { [unowned self] app in launcher.model.reviewUninstall(of: app) }
        applications.onChooseUninstall = { [unowned self] in launcher.model.showUninstaller() }
        // The module lists the applications again, without the one that went.
        launcher.model.applicationsDidChange = { [applications] in applications.onChange?() }

        // The loupe comes once the launcher is out of the way of what is
        // to be picked.
        color.onPick = { [unowned self] in
            launcher.hide { ColorPicker.pick(with: color) }
        }
        clipboardModule.onOpen = { [unowned self] in launcher.model.showClipboard() }
        fileModule.onOpen = { [unowned self] query in launcher.model.showFiles(query: query) }
        contacts.onOpen = { [unowned self] query in launcher.model.showContacts(query: query) }
        translation.onOpen = { [unowned self] text, source, target in
            launcher.model.showTranslate(text, from: source, to: target)
        }
        translation.onDownload = { [unowned self] direction in launcher.model.downloadLanguages(direction) }
        weather.onAskToAllow = { [unowned self] in
            let question = launcher.model.query
            launcher.hide()
            guard agreeToWeather() else { return }
            // Right to the answer of what was asked.
            launcher.show()
            launcher.model.setQuery(question)
        }
        weather.onSwitchOff = { [unowned self] in
            preferences.setEnabled(weather.id, false)
            launcher.model.refresh()
        }
        weather.onChooseHome = { [unowned self] in launcher.model.openSettings(weather.id) }
        preferences.onWeatherChange = { [unowned self] in updateWeather() }
        updateWeather()
        windowModule.onRun = { [windows] command, pid in try await windows.run(command, pid: pid) }
        windows.onShortcutsChange = { [unowned self] in onCommandsChange() }
        preferences.onZoneDisplayChange = { [windows] in windows.update() }
        clipboardModule.onClear = { [clipboard] in
            Task { await clipboard.clear() }
        }
        preferences.onModulesChange = { [unowned self] in
            updateClipboardRecording()
            updateWeather()
            windows.update()
            engine.modulesDidChange()
            onCommandsChange()
        }
        commandStore.onChange = { [unowned self] in onCommandsChange() }
        // A command is there to be run once its module has listed it.
        let refreshLauncher = engine.onChange
        engine.onChange = { [unowned self] in
            refreshLauncher?()
            onCommandsChange()
        }
    }

    /// Begins to keep what is copied, for as long as the clipboard history is on.
    func startClipboard() {
        recordsClipboard = true
        updateClipboardRecording()
    }

    private func updateClipboardRecording() {
        guard recordsClipboard else { return }
        if preferences.isEnabled(clipboardModule.id) {
            clipboard.start()
        } else {
            clipboard.stop()
        }
    }

    /// Switches a module on or off, as a switch in a window does. Weather is
    /// only switched on once the user agreed to where it comes from.
    func setInUse(_ moduleID: String, _ isOn: Bool) {
        if isOn, moduleID == weather.id, !agreeToWeather() { return }
        preferences.setEnabled(moduleID, isOn)
        if isOn, moduleID == WindowModule.moduleID, WindowAccess.current == .none {
            #if DEBUG
            if DebugLaunch.isQuiet || DebugLaunch.dataDirectory != nil { return }
            #endif
            WindowAccess.request()
        }
    }

    /// What runs with `combo` already, other than a window shortcut: "opens
    /// Inky", "is the hotkey of Clipboard History".
    func hotkeyUse(of combo: KeyCombo) -> String? {
        if combo == preferences.hotkey { return "already opens Inky" }
        // One that is switched off leaves its keys to others meanwhile.
        guard let id = engine.commandStore.command(with: combo), let item = engine.command(withID: id) else { return nil }
        return "is already the hotkey of \(item.title)"
    }

    /// What `combo` does to windows, on any kind of display, while that is on.
    func windowShortcut(with combo: KeyCombo) -> WindowCommand? {
        guard windows.isOn else { return nil }
        return WindowLayout.all.lazy.compactMap { [windows] in windows.shortcuts.command(with: combo, in: $0) }.first
    }

    /// Whether the user agrees that Open-Meteo is asked for the weather. They
    /// are asked if they have not said so before.
    private func agreeToWeather() -> Bool {
        if preferences.agreesToWeather { return true }
        #if DEBUG
        if DebugLaunch.isQuiet {
            WeatherAgreement.showQuietly()
            return false
        }
        #endif
        guard WeatherAgreement.ask() else { return false }
        preferences.agreesToWeather = true
        return true
    }

    private func updateWeather() {
        weather.isAllowed = preferences.isInUse(weather.id)
        let name = preferences.weatherHome
        guard !name.isEmpty else {
            weather.home = nil
            return
        }
        // The list of cities may still have to be read, which Inky does not
        // wait for as it starts.
        Task {
            let home = await Task.detached { Place.city(named: name) }.value
            if preferences.weatherHome == name { weather.home = home }
        }
    }

    /// Runs a command as its hotkey does, unless it or its module is off.
    func runCommand(_ id: String) {
        guard let item = engine.command(withID: id) else { return }
        launcher.run(item)
    }

    /// Fetches every website icon again, in the background.
    func refreshFavicons() {
        favicons.refreshAll(including: quicklinks.quicklinks.compactMap { Favicon.host(of: $0.link) })
    }

    /// `search` is what the list of all commands is narrowed down to, and
    /// `download` what macOS is asked to download for translating.
    func showSettings(
        pane: String? = nil,
        search: String? = nil,
        download: TranslationDirection? = nil,
        closingLauncher: Bool = true,
        activating: Bool = true
    ) {
        if closingLauncher { launcher.hide() }
        #if DEBUG
        // Whatever asked for it, a quiet run comes in front of nothing.
        let activating = activating && !DebugLaunch.isQuiet
        #endif
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(context: self)
        }
        settingsWindow?.show(pane: pane, search: search, download: download, activating: activating)
    }

    #if DEBUG
    /// The pane the settings show, for the state a run prints.
    var debugSettingsPane: String { settingsWindow?.debugPane ?? "none" }
    #endif

    /// Shows the welcome window. Once it closes, it is not shown by itself again.
    func showOnboarding(step: OnboardingStep? = nil, activating: Bool = true) {
        launcher.hide()
        if onboardingWindow == nil {
            let window = OnboardingWindowController(context: self)
            window.onClose = { [unowned self] in
                preferences.hasLaunchedBefore = true
                onboardingWindow = nil
                onOnboardingClose()
            }
            onboardingWindow = window
        }
        onboardingWindow?.show(step: step, activating: activating)
    }

    /// Says that Inky was updated from `previous` to the version that runs.
    func showUpdateNotice(from previous: String, activating: Bool = true) {
        updateNotice?.close()
        let notice = UpdateNotice(from: previous, to: UpdateNotice.currentVersion)
        notice.onClose = { [unowned self] in updateNotice = nil }
        updateNotice = notice
        notice.show(activating: activating)
    }
}

/// Inky's own commands.
final class InkyCommandModule: Module {
    let id = "inky"
    let info = ModuleInfo(
        title: "Inky",
        summary: "Commands for Inky itself.",
        icon: .inky
    )
    var onChange: (@MainActor () -> Void)?

    var openSettings: () -> Void = {}
    /// Nil in a build that does not update itself.
    var checkForUpdates: (() -> Void)?
    var createQuicklink: () -> Void = {}
    var manageQuicklinks: () -> Void = {}

    func candidates() async -> [ResultItem] {
        var items = [
            ResultItem(
                id: "inky:create-quicklink",
                title: "Create Quicklink",
                icon: .symbol("link.badge.plus", tint: .purple),
                kind: "Command",
                keywords: ["New Quicklink", "Add Quicklink"],
                actions: [
                    Action("Create Quicklink", symbol: "link.badge.plus", behavior: .keepOpen) { [weak self] _ in
                        self?.createQuicklink()
                    },
                ]
            ),
            ResultItem(
                id: "inky:manage-quicklinks",
                title: "Manage Quicklinks",
                icon: .symbol("link", tint: .purple),
                kind: "Command",
                keywords: ["Edit Quicklinks", "Browse Quicklinks", "All Quicklinks"],
                actions: [
                    Action("Open", symbol: "link", behavior: .keepOpen) { [weak self] _ in
                        self?.manageQuicklinks()
                    },
                ]
            ),
            ResultItem(
                id: "inky:settings",
                title: "Inky Settings",
                icon: .symbol("gearshape.fill", tint: .indigo),
                kind: "Command",
                keywords: ["Preferences"],
                actions: [
                    Action("Open Settings", symbol: "gearshape") { [weak self] _ in
                        self?.openSettings()
                    },
                ]
            ),
            ResultItem(
                id: "inky:quit",
                title: "Quit Inky",
                icon: .symbol("xmark", tint: .gray),
                kind: "Command",
                actions: [
                    Action("Quit Inky", symbol: "xmark") { _ in
                        NSApp.terminate(nil)
                    },
                ]
            ),
        ]
        if checkForUpdates != nil {
            items.append(ResultItem(
                id: "inky:check-for-updates",
                title: "Check for Updates",
                icon: .symbol("arrow.down.circle.fill", tint: .indigo),
                kind: "Command",
                keywords: ["Update Inky"],
                actions: [
                    Action("Check for Updates", symbol: "arrow.down.circle") { [weak self] _ in
                        self?.checkForUpdates?()
                    },
                ]
            ))
        }
        return items
    }
}
