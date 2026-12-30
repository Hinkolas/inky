import CoreGraphics
import Foundation

/// A window as the window server lists it, which it does without any
/// permission.
public struct ListedWindow: Hashable, Sendable {
    public var id: CGWindowID
    public var pid: pid_t
    public var layer: Int
    public var frame: CGRect

    public init(id: CGWindowID, pid: pid_t, layer: Int, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.layer = layer
        self.frame = frame
    }

    private init?(_ info: [String: Any]) {
        guard let id = info[kCGWindowNumber as String] as? CGWindowID,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary as CFDictionary?,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        self.init(id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? 0, frame: frame)
    }

    public static func window(_ id: CGWindowID) -> ListedWindow? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        return list?.lazy.compactMap(ListedWindow.init).first { $0.id == id }
    }

    /// The window in front at `point`. Only asked where the event did not say.
    public static func window(at point: CGPoint) -> ListedWindow? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return list?.lazy.compactMap(ListedWindow.init).first { $0.layer == 0 && $0.frame.contains(point) }
    }
}

/// Tells dragging a window from everything else that is dragged: a selection,
/// a file, the corner of a window. macOS does not say which it is. A window
/// that keeps its size and goes where the pointer goes is being dragged.
public struct WindowDrag: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        /// Something is dragged. Perhaps it is a window.
        case undecided
        /// This window is, and this is where it was.
        case moving(ListedWindow)
        /// It is not a window, or not one to be put anywhere.
        case other
    }

    public private(set) var state = State.idle

    private var pressed: (window: ListedWindow?, point: CGPoint, time: TimeInterval)?
    /// The window, and the pointer when the window was there.
    private var start: (window: ListedWindow, pointer: CGPoint, time: TimeInterval)?

    /// How far something is dragged before it counts as dragged.
    static let threshold: CGFloat = 4
    /// A window lags behind the pointer a little.
    static let tolerance: CGFloat = 80
    /// What has not moved a window by then is not going to.
    static let patience: TimeInterval = 1.5

    public init() {}

    /// The button went down. `window` is the one that gets the click, as far
    /// as the event says.
    public mutating func press(on window: ListedWindow?, at point: CGPoint, time: TimeInterval) {
        state = .idle
        start = nil
        pressed = (window, point, time)
    }

    /// The pointer moved with the button down. `lookUp` finds a window as it
    /// is now, and `lookUpAt` the one in front at a point, for a click that
    /// did not say what it was on. `ownPID` is Inky's.
    public mutating func move(
        to pointer: CGPoint,
        at time: TimeInterval,
        ownPID: pid_t,
        lookUp: (CGWindowID) -> ListedWindow?,
        lookUpAt: (CGPoint) -> ListedWindow?
    ) {
        guard let pressed else { return }
        if start == nil {
            guard hypot(pointer.x - pressed.point.x, pointer.y - pressed.point.y) >= Self.threshold else { return }
            guard let window = pressed.window ?? lookUpAt(pressed.point),
                  // Menus, the Dock and the desktop are on layers of their own.
                  window.layer == 0, window.pid != ownPID
            else {
                state = .other
                return
            }
            state = .undecided
            // One found only now may have moved already.
            start = pressed.window == nil ? (window, pointer, time) : (window, pressed.point, time)
        }
        guard let start else { return }
        guard state == .undecided else { return }
        guard let now = lookUp(start.window.id), now.frame.size == start.window.frame.size else {
            // Gone, or its size is what is being changed.
            state = .other
            return
        }
        let moved = CGSize(width: now.frame.minX - start.window.frame.minX, height: now.frame.minY - start.window.frame.minY)
        let dragged = CGSize(width: pointer.x - start.pointer.x, height: pointer.y - start.pointer.y)
        guard hypot(moved.width, moved.height) >= Self.threshold else {
            if time - start.time > Self.patience { state = .other }
            return
        }
        // Across, a window goes wherever the pointer does. The menu bar stops
        // it on the way up.
        guard abs(moved.width - dragged.width) <= Self.tolerance else {
            state = .other
            return
        }
        state = .moving(start.window)
    }

    public mutating func end() {
        state = .idle
        pressed = nil
        start = nil
    }
}
