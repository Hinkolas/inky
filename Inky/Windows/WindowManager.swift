import AppKit
import InkyCore
import SwiftUI

/// Puts windows into zones, for the shortcuts, the commands in the search and
/// the windows that are dragged. It does nothing while Windows is off.
final class WindowManager {
    let shortcuts: WindowShortcutStore
    private let preferences: Preferences
    private let mover = WindowMover()
    private let overlay = ZoneOverlay()
    private lazy var drags = WindowDragMonitor(manager: self)

    /// False in a run with data of its own, which leaves the user's windows
    /// alone.
    private let isLive: Bool
    private var isStarted = false
    /// How many moves an application has not finished yet.
    private var pending = 0

    /// Called when other keys are wanted than before.
    var onShortcutsChange: () -> Void = {}

    init(shortcuts: WindowShortcutStore, preferences: Preferences, isLive: Bool) {
        self.shortcuts = shortcuts
        self.preferences = preferences
        self.isLive = isLive
        shortcuts.onChange = { [unowned self] in onShortcutsChange() }
    }

    var isOn: Bool { preferences.isEnabled(WindowModule.moduleID) }

    func start() {
        guard isLive, !isStarted else { return }
        isStarted = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drags.cancel()
                // Another display can mean another layout, with keys of its own.
                self?.onShortcutsChange()
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.drags.cancel() }
            }
        }
        update()
    }

    /// Watches for windows being dragged, or stops, as the settings say.
    func update() {
        guard isStarted else { return }
        drags.setRunning(isOn && preferences.zoneDisplay != .never)
    }

    // MARK: - Displays

    /// The displays as they are now, measured from the top left of the first.
    static var displays: [WindowDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return WindowDisplay(id: id, name: screen.localizedName, frame: flipped(screen.frame), area: flipped(screen.visibleFrame))
        }
    }

    /// Between AppKit's coordinates, which start at the bottom left of the
    /// first display, and those of the window server, either way.
    static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func flipped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    // MARK: - Shortcuts

    /// The keys that do something on a display that is connected.
    var wantedShortcuts: Set<KeyCombo> {
        guard isStarted, isOn else { return [] }
        return shortcuts.shortcuts(in: Self.displays.map(\.layout))
    }

    /// Does what `combo` means on the display the window is on. Keys that only
    /// mean something on another one do nothing.
    func run(_ combo: KeyCombo) {
        let displays = Self.displays
        var zones: [String: String] = [:]
        for layout in Set(displays.map(\.layout)) {
            switch shortcuts.command(with: combo, in: layout) {
            case .zone(let zone, _): zones[layout.id] = zone
            case .restore: return perform(.restore, displays: displays)
            case .nextDisplay: return perform(.display(1), displays: displays)
            case .previousDisplay: return perform(.display(-1), displays: displays)
            case nil: break
            }
        }
        perform(.zone { [zones] in zones[$0.layout.id] }, displays: displays)
    }

    private func perform(_ move: WindowMover.Move, displays: [WindowDisplay]) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return NSSound.beep() }
        perform(move, on: .focused(pid), displays: displays)
    }

    // MARK: - Moving

    /// What a command from the search does.
    func run(_ command: WindowModule.Command, pid: pid_t?) async throws {
        guard isLive else { return }
        guard let pid else { throw InkyError("There is no window to move") }
        let move: WindowMover.Move = switch command {
        case .left: .zone { _ in "left" }
        case .right: .zone { _ in "right" }
        case .fill: .zone { _ in WindowLayout.fillID }
        case .center: .center
        case .restore: .restore
        case .nextDisplay: .display(1)
        case .previousDisplay: .display(-1)
        }
        do {
            let moved = try await mover.perform(move, on: .focused(pid), displays: Self.displays, gap: CGFloat(preferences.windowGap))
            guard moved else { throw InkyError(Self.nothingToDo(command)) }
        } catch let error as WindowError {
            if error == .notAllowed { WindowAccess.request() }
            throw InkyError(Self.explanation(of: error))
        }
    }

    func perform(_ move: WindowMover.Move, on target: WindowMover.Target, displays: [WindowDisplay], isQuiet: Bool = false) {
        guard isLive, isOn else { return }
        // An application that hangs does not get to them, and they would all
        // happen at once when it is back.
        guard pending < 3 else { return }
        pending += 1
        let gap = CGFloat(preferences.windowGap)
        Task {
            defer { pending -= 1 }
            do {
                let moved = try await mover.perform(move, on: target, displays: displays, gap: gap)
                if !moved, !isQuiet { NSSound.beep() }
            } catch WindowError.notAllowed {
                if !isQuiet { askForAccess() }
            } catch {
                if !isQuiet { NSSound.beep() }
            }
        }
    }

    /// Whether macOS was asked since Inky started. Its question need not come
    /// up with every key.
    private var hasAskedForAccess = false

    private func askForAccess() {
        ScreenToast.show(
            Label("Inky is not allowed to move this window yet", systemImage: "macwindow.badge.plus")
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassSurface(cornerRadius: 14)
        )
        guard !hasAskedForAccess else { return }
        hasAskedForAccess = true
        WindowAccess.request()
    }

    private static func nothingToDo(_ command: WindowModule.Command) -> String {
        switch command {
        case .restore: "The window is where you put it yourself"
        case .nextDisplay, .previousDisplay: "There is only one display"
        default: "The window cannot go there"
        }
    }

    private static func explanation(of error: WindowError) -> String {
        switch error {
        case .notAllowed: "Inky is not allowed to move this window yet"
        case .noWindow: "There is no window to move"
        case .notMovable: "This window cannot be moved"
        case .notResponding: "The app is not responding"
        }
    }

    // MARK: - Dragging

    func showZones(on display: WindowDisplay, picked zone: WindowZone) {
        overlay.show(on: display, picked: zone, gap: CGFloat(preferences.windowGap))
    }

    func hideZones() {
        overlay.hide()
    }

    /// Whether the zones are to be there with these keys held.
    func wantsZones(with flags: NSEvent.ModifierFlags) -> Bool {
        switch preferences.zoneDisplay {
        case .always: !flags.contains(.shift)
        case .shift: flags.contains(.shift)
        case .never: false
        }
    }
}
