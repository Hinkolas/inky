import AppKit
import ApplicationServices

public enum WindowError: Error, Equatable, Sendable {
    /// macOS does not let Inky control the application.
    case notAllowed
    /// The application has no window to move.
    case noWindow
    /// The window is in full screen, or cannot be moved.
    case notMovable
    /// The application does not answer.
    case notResponding
}

/// A window that can be moved. The real one talks to its application.
protocol MovableWindow {
    /// The same for as long as the window is open.
    var identity: AnyHashable { get }
    func frame() throws -> CGRect
    func move(to origin: CGPoint) throws
    func resize(to size: CGSize) throws
    var isResizable: Bool { get }
    var isFullScreen: Bool { get }
}

/// Puts a window somewhere, whatever it makes of that: applications have the
/// last word on the size of their windows.
enum WindowPlacement {
    private static let tolerance: CGFloat = 1.5

    /// Gives `window` the frame `target`, or as near to it as it gets, and
    /// returns the frame it has then. All of it stays in `area`, or at least
    /// its title bar if it is too large for that.
    static func place(_ window: some MovableWindow, in target: CGRect, area: CGRect, pause: () -> Void = {}) throws -> CGRect {
        guard !window.isFullScreen else { throw WindowError.notMovable }
        guard window.isResizable else {
            // In the middle of where it was to go, as large as it is.
            let size = try window.frame().size
            let centered = CGPoint(x: target.midX - size.width / 2, y: target.midY - size.height / 2)
            try window.move(to: origin(centered, of: size, in: area))
            return try window.frame()
        }
        // The size first, so the window fits where it goes. Then again: on
        // the way to another display it could not be larger than the one it
        // was on.
        try window.resize(to: target.size)
        try window.move(to: target.origin)
        try window.resize(to: target.size)

        var frame = try window.frame()
        if !isNear(frame, target) {
            // Some applications take a moment, or put back what a drag that
            // has just ended had set.
            pause()
            try window.move(to: target.origin)
            try window.resize(to: target.size)
            frame = try window.frame()
        }
        // It can insist on being larger, and must not stick out for that.
        let kept = origin(frame.origin, of: frame.size, in: area)
        if abs(kept.x - frame.minX) > tolerance || abs(kept.y - frame.minY) > tolerance {
            try window.move(to: kept)
            frame = try window.frame()
        }
        return frame
    }

    /// The origin nearest to `origin` with which something of this size is in
    /// `area`. What does not fit starts at the top left.
    static func origin(_ origin: CGPoint, of size: CGSize, in area: CGRect) -> CGPoint {
        CGPoint(
            x: max(area.minX, min(origin.x, area.maxX - size.width)),
            y: max(area.minY, min(origin.y, area.maxY - size.height))
        )
    }

    static func isNear(_ one: CGRect, _ other: CGRect, within tolerance: CGFloat = tolerance) -> Bool {
        abs(one.minX - other.minX) <= tolerance && abs(one.minY - other.minY) <= tolerance
            && abs(one.width - other.width) <= tolerance && abs(one.height - other.height) <= tolerance
    }
}

/// Remembers what windows were like before they were put into a zone.
struct WindowMemory {
    struct Entry {
        /// Where the window was when the user had put it there.
        var original: CGRect
        /// Where Inky put it last, and in which zone.
        var placed: CGRect
        var zoneID: String?
        fileprivate var order: Int
    }

    private var entries: [AnyHashable: Entry] = [:]
    private var count = 0
    private static let limit = 100

    /// What is known of a window that is still where Inky put it. One the
    /// user has moved or resized since is the user's again.
    func entry(for identity: AnyHashable, at frame: CGRect) -> Entry? {
        guard let entry = entries[identity], WindowPlacement.isNear(entry.placed, frame, within: 4) else { return nil }
        return entry
    }

    /// `before` is where the window was, and `after` where it is now.
    mutating func placed(_ identity: AnyHashable, from before: CGRect, to after: CGRect, zoneID: String?) {
        let original = entry(for: identity, at: before)?.original ?? before
        count += 1
        entries[identity] = Entry(original: original, placed: after, zoneID: zoneID, order: count)
        // Windows that were closed are not heard of again.
        if entries.count > Self.limit, let oldest = entries.min(by: { $0.value.order < $1.value.order }) {
            entries[oldest.key] = nil
        }
    }

    mutating func forget(_ identity: AnyHashable) {
        entries[identity] = nil
    }
}

/// Moves windows, one after the other and off the main thread: an application
/// that hangs must not take Inky with it.
public actor WindowMover {
    private let queue = DispatchSerialQueue(label: "io.github.hinkolas.inky.windows", qos: .userInteractive)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var memory = WindowMemory()

    public init() {}

    /// Which window of an application is meant.
    public enum Target: Sendable {
        /// The one the user is in.
        case focused(pid_t)
        /// One that was dragged, and where it was before that.
        case dragged(ListedWindow)
    }

    /// What there is to do, on the displays as they are.
    public enum Move: Sendable {
        /// To the zone that `zoneID` names on the display the window is on.
        case zone(@Sendable (WindowDisplay) -> String?)
        /// To this zone of this display.
        case place(String, on: WindowDisplay)
        /// To the zone in the center where the display has one, and otherwise
        /// to the middle, as large as it is.
        case center
        case restore
        /// To the display that many further on.
        case display(Int)
        /// The user let go of it outside of a zone. If it had come from one,
        /// it gets the size back that it had before, under the pointer.
        case release(at: CGPoint)
    }

    /// Returns false if there was nothing to do.
    @discardableResult
    public func perform(_ move: Move, on target: Target, displays: [WindowDisplay], gap: CGFloat) throws -> Bool {
        let window: any MovableWindow
        switch target {
        // The Accessibility API carries out what an application asks of
        // itself right where it asks. Here that is not the main thread, and
        // AppKit ends the application for it.
        case .focused(let pid) where pid == getpid(): window = try OwnWindow.key()
        case .focused(let pid): window = try AXWindow.focused(in: pid)
        case .dragged(let listed) where listed.pid == getpid(): throw WindowError.noWindow
        case .dragged(let listed): window = try AXWindow.matching(listed)
        }
        var before: CGRect?
        if case .dragged(let listed) = target { before = listed.frame }
        return try perform(move, on: window, before: before, displays: displays, gap: gap) {
            Thread.sleep(forTimeInterval: 0.06)
        }
    }

    /// `before` is where the window was when it was picked up, if it was.
    func perform(
        _ move: Move,
        on window: some MovableWindow,
        before: CGRect? = nil,
        displays: [WindowDisplay],
        gap: CGFloat,
        pause: () -> Void = {}
    ) throws -> Bool {
        let current = try window.frame()
        guard let display = displays.showing(current) else { return false }
        // While it was dragged it left the place it is remembered at.
        let earlier = before ?? current
        let known = memory.entry(for: window.identity, at: earlier)

        func put(in zone: WindowZone, on display: WindowDisplay) throws {
            let after = try WindowPlacement.place(window, in: zone.frame.rect(in: display.area, gap: gap), area: display.area, pause: pause)
            memory.placed(window.identity, from: earlier, to: after, zoneID: zone.id)
        }

        switch move {
        case .zone(let choose):
            guard let id = choose(display), let zone = display.layout.zone(id) else { return false }
            try put(in: zone, on: display)

        case .place(let id, let display):
            guard let zone = display.layout.zone(id) else { return false }
            try put(in: zone, on: display)

        case .center:
            if let zone = display.layout.zone("center") {
                try put(in: zone, on: display)
                return true
            }
            let size = CGSize(width: min(current.width, display.area.width), height: min(current.height, display.area.height))
            let target = CGRect(
                x: (display.area.midX - size.width / 2).rounded(), y: (display.area.midY - size.height / 2).rounded(),
                width: size.width, height: size.height
            )
            let after = try WindowPlacement.place(window, in: target, area: display.area, pause: pause)
            memory.placed(window.identity, from: earlier, to: after, zoneID: nil)

        case .restore:
            guard let known else { return false }
            // The display it was on may be gone, or have become smaller.
            let area = displays.showing(known.original)?.area ?? display.area
            _ = try WindowPlacement.place(window, in: fitted(known.original, in: area), area: area, pause: pause)
            memory.forget(window.identity)

        case .display(let offset):
            guard let next = displays.neighbor(of: display, by: offset) else { return false }
            // What is on the left goes to the left, however wide that is there.
            if let id = known?.zoneID, let zone = next.layout.zone(id) {
                try put(in: zone, on: next)
                return true
            }
            let size = CGSize(width: min(current.width, next.area.width), height: min(current.height, next.area.height))
            // As far from the edges as before, for the room there is.
            func moved(_ value: CGFloat, _ room: CGFloat, _ from: CGFloat, _ newRoom: CGFloat, _ to: CGFloat) -> CGFloat {
                to + newRoom * (room > 0 ? min(max((value - from) / room, 0), 1) : 0.5)
            }
            let target = CGRect(
                x: moved(current.minX, display.area.width - current.width, display.area.minX, next.area.width - size.width, next.area.minX).rounded(),
                y: moved(current.minY, display.area.height - current.height, display.area.minY, next.area.height - size.height, next.area.minY).rounded(),
                width: size.width, height: size.height
            )
            let after = try WindowPlacement.place(window, in: target, area: next.area, pause: pause)
            memory.placed(window.identity, from: earlier, to: after, zoneID: nil)

        case .release(let pointer):
            guard let known, !WindowPlacement.isNear(known.original, known.placed), window.isResizable else { return false }
            let size = known.original.size
            // It stays under the pointer, which holds it as far along the
            // title bar as before.
            let along = current.width > 0 ? min(max((pointer.x - current.minX) / current.width, 0), 1) : 0.5
            let area = displays.containing(pointer)?.area ?? display.area
            let origin = CGPoint(x: (pointer.x - size.width * along).rounded(), y: max(current.minY, area.minY))
            try window.resize(to: size)
            try window.move(to: origin)
            memory.forget(window.identity)
        }
        return true
    }

    private func fitted(_ frame: CGRect, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
        return CGRect(origin: WindowPlacement.origin(frame.origin, of: size, in: area), size: size)
    }
}

// MARK: - Inky's own windows

/// A window of Inky, such as the settings, moved on the main thread.
struct OwnWindow: MovableWindow, @unchecked Sendable {
    /// Only touched on the main thread.
    private let window: NSWindow
    let identity: AnyHashable

    /// The window the user is in. The launcher is not one to be moved.
    static func key() throws -> OwnWindow {
        let found = onMain { () -> OwnWindow? in
            guard let window = NSApp?.keyWindow ?? NSApp?.mainWindow, window.styleMask.contains(.titled) else { return nil }
            return OwnWindow(window: window, identity: CGWindowID(window.windowNumber))
        }
        guard let found else { throw WindowError.noWindow }
        return found
    }

    func frame() -> CGRect {
        Self.onMain { Self.flipped(window.frame) }
    }

    func move(to origin: CGPoint) {
        Self.onMain { window.setFrame(Self.flipped(CGRect(origin: origin, size: window.frame.size)), display: true) }
    }

    func resize(to size: CGSize) {
        Self.onMain {
            // Setting a frame does not ask what the window's smallest size is.
            let smallest = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size
            let size = CGSize(width: max(size.width, smallest.width), height: max(size.height, smallest.height))
            window.setFrame(Self.flipped(CGRect(origin: Self.flipped(window.frame).origin, size: size)), display: true)
        }
    }

    var isResizable: Bool { Self.onMain { window.styleMask.contains(.resizable) } }
    var isFullScreen: Bool { Self.onMain { window.styleMask.contains(.fullScreen) } }

    /// AppKit measures from the bottom left of the first display.
    @MainActor
    private static func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The main thread never waits for the mover, so the mover can wait for it.
    private static func onMain<Value: Sendable>(_ body: @MainActor () -> Value) -> Value {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
}

// MARK: - Accessibility

/// A window of another application, through the Accessibility API.
struct AXWindow: MovableWindow {
    let element: AXUIElement
    let identity: AnyHashable

    /// How long an application may take to answer. Each request asks it anew,
    /// and the first one that is not answered ends the move.
    private static let timeout: Float = 0.5

    private init(_ element: AXUIElement) {
        // Per element: what an application hands out has the default, which
        // is much longer.
        AXUIElementSetMessagingTimeout(element, Self.timeout)
        self.element = element
        identity = Self.windowID(of: element).map(AnyHashable.init) ?? AnyHashable(element)
    }

    static func focused(in pid: pid_t) throws -> AXWindow {
        let application = application(pid)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard let value = try copy(attribute, of: application),
                  CFGetTypeID(value) == AXUIElementGetTypeID()
            else { continue }
            let window = value as! AXUIElement
            if try copy(kAXRoleAttribute, of: window) as? String == kAXWindowRole { return AXWindow(window) }
        }
        throw WindowError.noWindow
    }

    /// The window that the window server lists as `listed`.
    static func matching(_ listed: ListedWindow) throws -> AXWindow {
        guard let windows = try copy(kAXWindowsAttribute, of: application(listed.pid)) as? [AXUIElement] else {
            throw WindowError.noWindow
        }
        if let window = windows.first(where: { windowID(of: $0) == listed.id }) { return AXWindow(window) }
        // Without the ids, the one that is where the window server has it now.
        guard let now = ListedWindow.window(listed.id)?.frame else { throw WindowError.noWindow }
        let same = windows.map(AXWindow.init).filter { window in
            (try? window.frame()).map { WindowPlacement.isNear($0, now, within: 3) } ?? false
        }
        // Two windows in the same place cannot be told apart. Rather none
        // than the wrong one.
        guard same.count == 1 else { throw WindowError.noWindow }
        return same[0]
    }

    private static func application(_ pid: pid_t) -> AXUIElement {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        return application
    }

    // MARK: Window

    func frame() throws -> CGRect {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = try Self.copy(kAXPositionAttribute, of: element), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = try Self.copy(kAXSizeAttribute, of: element), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { throw WindowError.notMovable }
        return CGRect(origin: origin, size: size)
    }

    func move(to origin: CGPoint) throws {
        var origin = origin
        try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin))
    }

    func resize(to size: CGSize) throws {
        var size = size
        try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size))
    }

    var isResizable: Bool {
        var isSettable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &isSettable)
        return error == .success && isSettable.boolValue
    }

    var isFullScreen: Bool {
        (try? Self.copy("AXFullScreen", of: element)) as? Bool ?? false
    }

    // MARK: Requests

    private static func copy(_ attribute: String, of element: AXUIElement) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        switch error {
        case .success: return value
        case .apiDisabled: throw WindowError.notAllowed
        case .cannotComplete: throw WindowError.notResponding
        default: return nil
        }
    }

    private func set(_ attribute: String, _ value: AXValue?) throws {
        guard let value else { return }
        switch AXUIElementSetAttributeValue(element, attribute as CFString, value) {
        case .apiDisabled: throw WindowError.notAllowed
        case .cannotComplete: throw WindowError.notResponding
        // Where the window ended up is looked at afterwards.
        default: return
        }
    }

    /// The window server's id of a window. macOS has no public way to ask for
    /// it, so this is looked up, and done without where it is not there.
    private static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let copyWindowID else { return nil }
        var id = CGWindowID(0)
        return copyWindowID(element, &id) == .success && id != 0 ? id : nil
    }

    private typealias CopyWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let copyWindowID: CopyWindowID? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: CopyWindowID.self) }
}
