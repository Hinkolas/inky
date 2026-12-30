import AppKit
import InkyCore

/// Follows windows that are dragged anywhere on the Mac, and offers them
/// zones.
///
/// It only listens to the mouse, and so holds nothing up. macOS tells it
/// where the pointer goes without any permission; that a window goes along is
/// seen in the window server's list. Inky's own windows are not among them:
/// macOS does not report what happens in the application that listens.
final class WindowDragMonitor {
    private unowned let manager: WindowManager
    private var monitor: Any?
    private var drag = WindowDrag()

    /// What is known once a window is being dragged.
    private struct Session {
        var window: ListedWindow
        var displays: [WindowDisplay]
        var display: WindowDisplay?
        var zone: WindowZone?
        /// Escape was pressed: the window is only moved.
        var isCancelled = false
    }

    private var session: Session?
    private var pressPoint = CGPoint.zero
    private var lastLook: TimeInterval = 0
    private var watch: Timer?
    /// Since when the button is up without macOS having said so.
    private var releasedSince: TimeInterval?
    /// Escape belongs to Inky only while zones are showing.
    private var escapeKeys: [GlobalHotKey] = []

    /// How far a window is dragged before zones come up, so that they do not
    /// for one that is only nudged.
    private static let reach: CGFloat = 24
    /// How often it is looked whether a window goes along.
    private static let interval: TimeInterval = 1.0 / 60

    init(manager: WindowManager) {
        self.manager = manager
    }

    func setRunning(_ isRunning: Bool) {
        guard isRunning != (monitor != nil) else { return }
        if isRunning {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                self?.handle(event)
            }
        } else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            cancel()
        }
    }

    /// Forgets what is being dragged. The window stays where it is.
    func cancel() {
        drag.end()
        session = nil
        releasedSince = nil
        watch?.invalidate()
        watch = nil
        hideZones()
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: press(event)
        case .leftMouseDragged: move()
        case .leftMouseUp: release()
        default: break
        }
    }

    private static var pointer: CGPoint { WindowManager.flipped(NSEvent.mouseLocation) }

    private func press(_ event: NSEvent) {
        // The last button that went up may not have been reported.
        if session != nil { cancel() }
        pressPoint = event.cgEvent?.location ?? Self.pointer
        lastLook = 0
        let id = event.cgEvent?.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent) ?? 0
        let window = CGWindowID(exactly: id).flatMap { $0 == 0 ? nil : ListedWindow.window($0) }
        drag.press(on: window, at: pressPoint, time: event.timestamp)
    }

    private func move() {
        if session == nil {
            guard drag.state == .idle || drag.state == .undecided else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastLook >= Self.interval else { return }
            lastLook = now
            drag.move(
                to: Self.pointer, at: now, ownPID: ProcessInfo.processInfo.processIdentifier,
                lookUp: ListedWindow.window, lookUpAt: ListedWindow.window(at:)
            )
            guard case .moving(let window) = drag.state else { return }
            // Zones a window could not go to would be a promise.
            guard WindowAccess.covers(NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier) else {
                drag.end()
                return
            }
            session = Session(window: window, displays: WindowManager.displays)
            startWatching()
        }
        update()
    }

    /// Picks the zone under the pointer, and shows it.
    private func update() {
        guard var session else { return }
        let pointer = Self.pointer
        let isWanted = !session.isCancelled && manager.wantsZones(with: NSEvent.modifierFlags)
            && (session.zone != nil || hypot(pointer.x - pressPoint.x, pointer.y - pressPoint.y) >= Self.reach)
        if isWanted, let display = session.displays.containing(pointer) {
            let current = display == session.display ? session.zone : nil
            let zone = display.layout.zone(at: pointer, display: display.frame, area: display.area, current: current?.id)
            guard display != session.display || zone != current else { return }
            session.display = display
            session.zone = zone
            self.session = session
            if let zone {
                manager.showZones(on: display, picked: zone)
                takeEscape()
            }
        } else if session.zone != nil {
            session.display = nil
            session.zone = nil
            self.session = session
            hideZones()
        }
    }

    private func release() {
        guard session != nil else {
            drag.end()
            return
        }
        // Where it is let go counts, and the keys held then.
        update()
        guard let session else { return }
        cancel()
        if let display = session.display, let zone = session.zone {
            manager.perform(.place(zone.id, on: display), on: .dragged(session.window), displays: session.displays)
        } else {
            manager.perform(.release(at: Self.pointer), on: .dragged(session.window), displays: session.displays, isQuiet: true)
        }
    }

    // MARK: - While a window is dragged

    /// Looks at the keys, which can change while the pointer rests, and at
    /// the button: macOS may keep it to itself that it went up.
    private func startWatching() {
        watch?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func look() {
        guard NSEvent.pressedMouseButtons & 1 == 0 else {
            releasedSince = nil
            update()
            return
        }
        // Usually the event is only on its way.
        let now = ProcessInfo.processInfo.systemUptime
        if let releasedSince {
            if now - releasedSince > 0.4 { cancel() }
        } else {
            releasedSince = now
        }
    }

    private func takeEscape() {
        guard escapeKeys.isEmpty else { return }
        // With ⇧ too, which may be what holds the zones up.
        escapeKeys = [[], NSEvent.ModifierFlags.shift].compactMap { flags in
            GlobalHotKey(KeyCombo(keyCode: 53, modifiers: flags.rawValue)) { [weak self] in
                self?.session?.isCancelled = true
                self?.update()
            }
        }
    }

    private func hideZones() {
        for key in escapeKeys { key.unregister() }
        escapeKeys = []
        manager.hideZones()
    }
}
