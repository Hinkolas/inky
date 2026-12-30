import AppKit
import InkyCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var context: AppContext!
    private var hotKey: GlobalHotKey?
    /// The hotkeys of commands that macOS accepted, by the command's id.
    private var commandHotKeys: [String: (combo: KeyCombo, hotKey: GlobalHotKey)] = [:]
    /// The shortcuts that move windows, by their keys: what the same keys do
    /// depends on the display.
    private var windowHotKeys: [KeyCombo: GlobalHotKey] = [:]
    private let statusItem = StatusItemController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()

        let context = AppContext()
        self.context = context
        let preferences = context.preferences

        NSApp.appearance = preferences.appearance.appearance
        preferences.onAppearanceChange = {
            NSApp.appearance = preferences.appearance.appearance
        }

        #if DEBUG
        // A quiet run must not be noticed: it shares the Mac, and the hotkey,
        // with whoever is using it, and possibly with their own Inky.
        if DebugLaunch.isQuiet {
            DebugLaunch.apply(to: context)
            return
        }
        #endif

        statusItem.onOpen = { [weak context] in context?.launcher.show() }
        statusItem.onSettings = { [weak context] in context?.showSettings() }
        if Updates.isSupported {
            statusItem.onCheckForUpdates = { [weak context] in context?.updates.check() }
        }
        statusItem.setVisible(preferences.showMenuBarIcon)

        preferences.onHotkeyChange = { [weak self] in self?.registerHotKey() }
        context.onCommandsChange = { [weak self] in self?.registerCommandHotKeys() }
        preferences.onMenuBarChange = { [weak self] in
            self?.statusItem.setVisible(preferences.showMenuBarIcon)
        }
        registerHotKey()
        context.updates.start()
        context.windows.start()
        registerCommandHotKeys()

        Task {
            await context.engine.reloadAll()
        }

        // An app without a Dock icon that shows nothing on first launch looks
        // broken. Until the welcome window has been closed once, it greets.
        if preferences.hasLaunchedBefore {
            context.startClipboard()
        } else {
            // Nothing copied is kept before the user has seen the window
            // that says it would be, and lets them turn that off.
            context.onOnboardingClose = { [weak context] in context?.startClipboard() }
            context.showOnboarding()
        }

        if let previous = UpdateNotice.previousVersion(preferences) {
            context.showUpdateNotice(from: previous)
        }

        #if DEBUG
        DebugLaunch.apply(to: context)
        #endif
    }

    /// Opening Inky again, from Finder or Spotlight, shows the launcher.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        context.launcher.show()
        return false
    }

    /// What is still in the search, as in a launcher that was put away,
    /// would be gone without a trace.
    func applicationWillTerminate(_ notification: Notification) {
        context?.launcher.model.rememberInput()
    }

    @objc func showSettings(_ sender: Any?) {
        context.showSettings()
    }

    private func registerHotKey() {
        let preferences = context.preferences
        hotKey?.unregister()
        hotKey = nil
        // Inky's own hotkey comes first: the keys it takes, no command gets.
        for registered in commandHotKeys.values {
            registered.hotKey.unregister()
        }
        commandHotKeys = [:]
        for hotKey in windowHotKeys.values { hotKey.unregister() }
        windowHotKeys = [:]
        // While the user records a new hotkey the old ones must not fire.
        guard !preferences.isRecordingHotkey else { return }

        hotKey = GlobalHotKey(preferences.hotkey) { [weak self] in
            self?.context.launcher.toggle()
        }
        preferences.isHotkeyAvailable = hotKey != nil
        registerCommandHotKeys()
    }

    /// Brings the registered hotkeys in line with the commands that have
    /// one and can be run: those that are there, and not switched off.
    private func registerCommandHotKeys() {
        let preferences = context.preferences
        let engine = context.engine
        // Nothing fires while a new hotkey is recorded.
        let wanted = preferences.isRecordingHotkey
            ? [:]
            : engine.commandStore.hotkeys.filter { engine.command(withID: $0.key) != nil }

        for (id, registered) in commandHotKeys where wanted[id] != registered.combo {
            registered.hotKey.unregister()
            commandHotKeys[id] = nil
        }

        // A command that was given keys takes them from the windows.
        let windowShortcuts = preferences.isRecordingHotkey
            ? []
            : context.windows.wantedShortcuts.subtracting(wanted.values).subtracting([preferences.hotkey])
        for (combo, hotKey) in windowHotKeys where !windowShortcuts.contains(combo) {
            hotKey.unregister()
            windowHotKeys[combo] = nil
        }

        var unavailable: Set<String> = []
        var taken: Set<KeyCombo> = [preferences.hotkey]
        taken.formUnion(commandHotKeys.values.map(\.combo))
        // In the same order every time, should two commands want the same keys.
        for (id, combo) in wanted.sorted(by: { $0.key < $1.key }) where commandHotKeys[id] == nil {
            guard taken.insert(combo).inserted,
                  let hotKey = GlobalHotKey(combo, handler: { [weak self] in self?.context.runCommand(id) })
            else {
                unavailable.insert(id)
                continue
            }
            commandHotKeys[id] = (combo, hotKey)
        }
        if preferences.unavailableHotkeys != unavailable {
            preferences.unavailableHotkeys = unavailable
        }

        var refused: Set<KeyCombo> = []
        for combo in windowShortcuts where windowHotKeys[combo] == nil {
            windowHotKeys[combo] = GlobalHotKey(combo) { [weak self] in self?.context.windows.run(combo) }
            if windowHotKeys[combo] == nil { refused.insert(combo) }
        }
        if preferences.unavailableWindowShortcuts != refused {
            preferences.unavailableWindowShortcuts = refused
        }
    }
}

#if DEBUG
/// Launch arguments that put the app into a known state for development:
/// `--show`, `--pin`, `--quiet`, `--key`, `--query <text>`,
/// `--keys "tab a cmd+k hide show toggle clipboard run:<command id>"`, `--key-delay <milliseconds>`,
/// `--run <command id>`, `--settings [pane]`, `--search <text>`, `--onboarding [step]`, `--new-quicklink`, `--quicklinks`, `--uninstall [application]`,
/// `--clipboard [filter]`, `--clipboard-samples`, `--files [name]`, `--update-notice [previous version]`,
/// `--search-contacts [name]`, `--contacts notAsked|denied`,
/// `--translate [text]`, `--translator samples|missing[:<languages>]|apple`, `--selection <text>`,
/// `--appearance light|dark`, `--backdrop light|dark`, `--data <folder>`,
/// `--motion full|reduced|off`, `--slow <factor>`, `--resume <seconds>`.
///
/// To look at an animation, stretch it with `--slow` and put `mark` before
/// the key that starts it: `--keys "wait mark return"`. `mark` prints a line
/// to wait for, `wait` pauses for a second.
///
/// With `--data` the file search only looks in the folder `Files` in there,
/// so a run neither lists nor reads the user's own files, and the contacts
/// are made-up ones, so macOS is not asked for the user's. Translations are
/// made up too, unless `--translator apple` asks for real ones, and what is
/// selected in the user's application is what `--selection` says. So is the
/// weather. Whether it was agreed to is a setting, which any run can be given
/// for itself: `-agreesToWeather YES -weatherHome Berlin`. A quiet run shows
/// the question beneath the desktop and takes no answer.
///
/// Where the keyboard ends up depends on the launcher being the key window,
/// which a quiet run is not. `--quiet --key` takes the keyboard while still
/// hidden, and drops what is typed meanwhile instead of acting on it. In
/// such a run `hotkey` and `hotkey:<command id>` press a real hotkey, for
/// Inky and for a command, `probe` presses a key and prints whether it
/// arrived at the launcher, and `blur` takes the keyboard from the field
/// that has it. `--run` opens the launcher as a command's hotkey does. The
/// state line names the field that has the keyboard by its placeholder.
enum DebugLaunch {
    private static let arguments = ProcessInfo.processInfo.arguments

    static var isQuiet: Bool { arguments.contains("--quiet") }

    /// A folder to keep quicklinks and usage in instead of the user's own,
    /// so a run can save and delete freely. It is also the only place
    /// applications are uninstalled from: the ones in its `Applications`,
    /// with what they left in its `Library`.
    static var dataDirectory: URL? {
        guard let path = value(after: "--data") else { return nil }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// What a run with data of its own may do with its made-up contacts.
    static var contactsAccess: ContactsAccess {
        switch value(after: "--contacts") {
        case "notAsked": .notAsked
        case "denied": .denied
        default: .allowed
        }
    }

    /// What translates in this run.
    static var translator: any Translator {
        switch value(after: "--translator") {
        case "apple": AppleTranslator()
        case "samples": TranslationSamples()
        case "missing": TranslationSamples(missing: nil)
        // Without some languages: `missing:de,fr`.
        case let value? where value.hasPrefix("missing:"):
            TranslationSamples(missing: Set(value.dropFirst(8).split(separator: ",").map(String.init)))
        default: dataDirectory == nil ? AppleTranslator() : TranslationSamples()
        }
    }

    /// What a run with data of its own finds selected.
    static func selection() throws -> String {
        guard let text = value(after: "--selection") else { throw InkyError("No selected text was found") }
        return text
    }

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count,
              !arguments[index + 1].hasPrefix("--")
        else { return nil }
        return arguments[index + 1]
    }

    /// The hotkeys of this run, on keys nothing else uses: F13 and up, with
    /// every modifier held.
    private static var hotKeys: [String: (keyCode: UInt32, hotKey: GlobalHotKey)] = [:]

    /// Registers a hotkey for `name` the first time, and presses its keys the
    /// way a keyboard does.
    private static func pressHotKey(_ name: String, handler: @escaping () -> Void) {
        let codes: [UInt32] = [0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50]
        if hotKeys[name] == nil, hotKeys.count < codes.count {
            let code = codes[hotKeys.count]
            let modifiers = NSEvent.ModifierFlags([.command, .option, .control, .shift]).rawValue
            if let hotKey = GlobalHotKey(KeyCombo(keyCode: code, modifiers: modifiers), handler: handler) {
                hotKeys[name] = (code, hotKey)
            }
        }
        guard let code = hotKeys[name]?.keyCode else {
            FileHandle.standardError.write(Data("HOTKEY unavailable\n".utf8))
            return
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: isDown)
            event?.flags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]
            // Where a keyboard's keys come in: hotkeys are matched before a
            // session ever sees them.
            event?.post(tap: .cghidEventTap)
        }
    }

    private static var noticeBackdrop: NSWindow?

    /// The notice of an update on a backdrop, both under the windows of the
    /// user.
    private static func showUpdateNotice(from previous: String, in context: AppContext, dark: Bool) {
        context.showUpdateNotice(from: previous, activating: false)
        guard let notice = NSApp.windows.first(where: { $0.title == "Inky was updated" }) else { return }
        let window = NSWindow(contentRect: notice.frame.insetBy(dx: -40, dy: -40), styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.beneathDesktop.rawValue - 1)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = DebugBackdropView(dark: dark)
        window.orderFrontRegardless()
        noticeBackdrop = window
    }

    static func apply(to context: AppContext) {
        let quiet = isQuiet
        context.launcher.isPinned = arguments.contains("--pin")
        context.launcher.debugQuiet = quiet
        context.launcher.debugTakesKeyboard = quiet && arguments.contains("--key")
        let keyDelay = value(after: "--key-delay").flatMap(Int.init) ?? 120
        // Overrides the setting for this run only.
        if let appearance = value(after: "--appearance").flatMap(AppearanceMode.init) {
            NSApp.appearance = appearance.appearance
        }
        // For how long a launcher that was put away opens again as it was.
        if let seconds = value(after: "--resume").flatMap(TimeInterval.init) {
            context.launcher.resumesWithin = { seconds }
        }
        Motion.debugLevel = value(after: "--motion").flatMap(Motion.Level.init)
        if let slowdown = value(after: "--slow").flatMap(Double.init), slowdown > 0 {
            Motion.debugSlowdown = slowdown
        }
        if quiet, let backdrop = value(after: "--backdrop") {
            context.launcher.debugShowBackdrop(dark: backdrop == "dark")
        }
        if arguments.contains("--settings") {
            context.showSettings(pane: value(after: "--settings"), search: value(after: "--search"), activating: !quiet)
            // A quiet run loads nothing by itself, and the fallback commands
            // are listed from what the modules offer.
            if quiet {
                Task { await context.engine.reloadAll() }
            }
        }
        if quiet, arguments.contains("--update-notice") {
            showUpdateNotice(from: value(after: "--update-notice") ?? "0.1.0", in: context, dark: value(after: "--backdrop") != "light")
        }
        if arguments.contains("--onboarding") {
            context.showOnboarding(step: value(after: "--onboarding").flatMap(OnboardingStep.init(name:)), activating: !quiet)
            // The features and the examples are listed from the modules.
            if quiet {
                Task { await context.engine.reloadAll() }
            }
        }
        guard !Set(arguments).isDisjoint(with: ["--show", "--query", "--new-quicklink", "--quicklinks", "--uninstall", "--clipboard", "--files", "--search-contacts", "--translate", "--run"]) else {
            return
        }
        Task {
            // Made-up copies, only ever into a history that is the run's own.
            if arguments.contains("--clipboard-samples"), dataDirectory != nil {
                await ClipboardSamples.fill(context.clipboard.store)
            }
            await context.engine.reloadAll()
            if let command = value(after: "--run") {
                // As the command's hotkey does, with the launcher never shown before.
                context.runCommand(command)
            } else {
                context.launcher.show()
            }
            if let query = value(after: "--query") {
                context.launcher.model.setQuery(query)
            }
            if arguments.contains("--quicklinks") {
                context.launcher.model.showQuicklinks()
            }
            if arguments.contains("--new-quicklink") {
                context.launcher.model.editQuicklink(nil)
            }
            if arguments.contains("--uninstall") {
                // The list to choose from, or what would go with the named one.
                let name = value(after: "--uninstall")
                let app = context.uninstaller.installedApplications().first {
                    $0.name.caseInsensitiveCompare(name ?? "") == .orderedSame && context.uninstaller.canUninstall($0)
                }
                if let app {
                    context.launcher.model.reviewUninstall(of: app)
                } else {
                    context.launcher.model.showUninstaller()
                }
            }
            if arguments.contains("--clipboard") {
                context.launcher.model.showClipboard()
                // What to filter by: nothing is typed into a run without focus.
                if let query = value(after: "--clipboard"), case .clipboard(let browser) = context.launcher.model.route {
                    browser.query = query
                }
                // Read before the first key is pressed.
                try? await Task.sleep(for: .milliseconds(200))
            }
            if arguments.contains("--files") {
                context.launcher.model.showFiles(query: value(after: "--files") ?? "")
                // Found, and the first of them read, before a key is pressed.
                try? await Task.sleep(for: .milliseconds(900))
            }
            if arguments.contains("--search-contacts") {
                context.launcher.model.showContacts(query: value(after: "--search-contacts") ?? "")
                // The first of them read before a key is pressed.
                try? await Task.sleep(for: .milliseconds(200))
            }
            if arguments.contains("--translate") {
                context.launcher.model.showTranslate(value(after: "--translate") ?? "")
                // Translated before a key is pressed.
                try? await Task.sleep(for: .milliseconds(500))
            }
            for key in (value(after: "--keys") ?? "").split(separator: " ") {
                try? await Task.sleep(for: .milliseconds(keyDelay))
                switch key {
                case "hide": context.launcher.hide()
                case "show": context.launcher.show()
                // As the hotkey of the clipboard history does.
                case "clipboard": context.runCommand(ClipboardModule.historyID)
                // As the hotkey of any command does: `run:inky:manage-quicklinks`.
                case _ where key.hasPrefix("run:"): context.runCommand(String(key.dropFirst(4)))
                case "wait": try? await Task.sleep(for: .seconds(1))
                case "toggle": context.launcher.toggle()
                case "blur": context.launcher.debugBlur()
                // The real thing: a hotkey registered with macOS, and its keys pressed.
                case "hotkey":
                    pressHotKey("") { context.launcher.toggle() }
                    try? await Task.sleep(for: .milliseconds(keyDelay))
                case _ where key.hasPrefix("hotkey:"):
                    let id = String(key.dropFirst(7))
                    pressHotKey(id) { context.runCommand(id) }
                    try? await Task.sleep(for: .milliseconds(keyDelay))
                case "probe":
                    let arrived = await context.launcher.debugProbe()
                    FileHandle.standardError.write(Data("PROBE arrived=\(arrived)\n".utf8))
                case "mark": FileHandle.standardError.write(Data("MARK\n".utf8))
                default: context.launcher.debugPress(String(key))
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
            FileHandle.standardError.write(Data((context.launcher.debugState + " settings=\(context.debugSettingsPane)\n").utf8))
        }
    }
}
#endif
