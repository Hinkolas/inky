import Foundation

// Where windows can be put on a display. Everything here is measured from the
// top left, as the Accessibility API and the window server do. AppKit, which
// measures from the bottom left, is translated where it is asked.

/// A part of a display, in fractions of the room windows have on it.
public struct ZoneFrame: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    static func columns(_ first: Int, _ count: Int, of total: Int) -> ZoneFrame {
        ZoneFrame(x: Double(first) / Double(total), y: 0, width: Double(count) / Double(total), height: 1)
    }

    static func rows(_ first: Int, _ count: Int, of total: Int) -> ZoneFrame {
        ZoneFrame(x: 0, y: Double(first) / Double(total), width: 1, height: Double(count) / Double(total))
    }

    /// The part of `area` the zone covers, on whole points. Zones that share
    /// an edge share it to the point, so nothing shows between them. `gap` is
    /// kept free between two windows, and between a window and the edge.
    public func rect(in area: CGRect, gap: CGFloat = 0) -> CGRect {
        func edges(_ start: Double, _ length: Double, _ origin: CGFloat, _ extent: CGFloat) -> (CGFloat, CGFloat) {
            let end = start + length
            let low = (origin + extent * start).rounded() + (start <= 0.0001 ? gap : (gap / 2).rounded(.down))
            let high = (origin + extent * end).rounded() - (end >= 0.9999 ? gap : (gap / 2).rounded(.up))
            return (low, max(low, high))
        }
        let (left, right) = edges(x, width, area.minX, area.width)
        let (top, bottom) = edges(y, height, area.minY, area.height)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// A place for a window.
public struct WindowZone: Identifiable, Hashable, Sendable {
    /// Names what the zone is for. The same in every layout that has one for
    /// that, so a window can be taken from one display to another.
    public let id: String
    public let title: String
    /// Its shape or its share of the display, such as "16:9" or "½".
    public let detail: String
    public let frame: ZoneFrame
    /// The shortcuts it has until the user chooses others.
    public let shortcuts: [KeyCombo]
}

/// The zones of one kind of display.
public struct WindowLayout: Identifiable, Hashable, Sendable {
    /// How a display is divided while a window is dragged across it.
    public enum Division: Hashable, Sendable {
        case columns
        case rows
    }

    public let id: String
    public let title: String
    /// Which displays it is for.
    public let detail: String
    /// Width by height of a display that is typical of the kind.
    public let shape: CGSize
    public let zones: [WindowZone]

    public let division: Division
    /// The zones of the single columns or rows, in order. The middle of each
    /// picks it.
    let cells: [String]
    /// The zones around each line between two cells, which are picked near it.
    let spans: [String]
    /// The zones the bottom edge picks, from left to right. Without any, the
    /// edge is like the rest of the display.
    let bottomEdge: [String]
    /// Whether the corners pick quarters.
    let hasCorners: Bool

    public func zone(_ id: String) -> WindowZone? {
        zones.first { $0.id == id }
    }

    /// How many columns or rows there are.
    public var cellCount: Int { cells.count }
}

// MARK: - Dragging

public extension WindowLayout {
    /// How far from the left, right and bottom edges, in points, the pointer
    /// is still at the edge.
    static let edge: CGFloat = 14
    /// How far a line between two cells reaches into each of them.
    private static let reach = 0.25
    /// How far past the end of a zone the pointer goes before the next one is
    /// picked, so that it does not flicker between two.
    private static let hold = 0.03

    /// The zone the pointer picks. `display` is all of the display, and `area`
    /// what windows have of it. `current` is the zone that is picked already.
    ///
    /// The middle of a column picks that column, and near a line it is the two
    /// around it. The menu bar, or the top edge, fills the screen.
    func zone(at pointer: CGPoint, display: CGRect, area: CGRect, current: String? = nil) -> WindowZone? {
        guard display.width > 0, display.height > 0 else { return nil }
        let x = min(max(pointer.x - display.minX, 0), display.width)
        let y = min(max(pointer.y - display.minY, 0), display.height)
        let isAtTop = y < max(area.minY - display.minY, Self.edge)
        let isAtBottom = y > display.height - Self.edge
        let isAtSide = x < Self.edge || x > display.width - Self.edge

        if hasCorners {
            // At the top and bottom edges a corner is a tenth of the width,
            // and at the sides a tenth of the height: easy to hit either way.
            let isNearSide = x < display.width * 0.1 || x > display.width * 0.9
            let isHigh = y < display.height * 0.1
            let isLow = y > display.height * 0.9
            if (isAtTop || isAtBottom) && isNearSide || isAtSide && (isHigh || isLow) {
                let row = y < display.height / 2 ? "top" : "bottom"
                let column = x < display.width / 2 ? "left" : "right"
                return zone("\(row)-\(column)")
            }
        }
        if isAtTop { return zone(Self.fillID) }
        if isAtBottom, !bottomEdge.isEmpty {
            let index = Int(x / display.width * CGFloat(bottomEdge.count))
            return zone(bottomEdge[min(index, bottomEdge.count - 1)])
        }

        let position = Double(division == .columns ? x / display.width : y / display.height) * Double(cells.count)
        let line = Int(position.rounded())
        if line > 0, line < cells.count {
            let span = spans[line - 1]
            let reach = Self.reach + (current == nil ? 0 : current == span ? Self.hold : -Self.hold)
            if abs(position - Double(line)) < reach { return zone(span) }
        }
        return zone(cells[min(Int(position), cells.count - 1)])
    }
}

// MARK: - The layouts

public extension WindowLayout {
    static let fillID = "fill"

    static let all = [superUltrawide, ultrawide, standard, portrait]

    /// The layout for a display of this size. The ratio is that of the whole
    /// display: the menu bar and the Dock do not change what kind it is.
    static func matching(_ size: CGSize) -> WindowLayout {
        guard size.width > 0, size.height > 0 else { return standard }
        switch size.width / size.height {
        // 32:10 included, which is 3.2 and rounded may be just below it.
        case 3.15...: return superUltrawide
        case 2.1...: return ultrawide
        case 1.2...: return standard
        default: return portrait
        }
    }

    /// 32:9: two 16:9 displays in one. Four 8:9 columns, and any two of them
    /// that are neighbors make a 16:9.
    static let superUltrawide = WindowLayout(
        id: "super-ultrawide",
        title: "Super ultrawide",
        detail: "32:9",
        shape: CGSize(width: 32, height: 9),
        zones: [
            WindowZone(id: "left", title: "Left", detail: "8:9", frame: .columns(0, 1, of: 4), shortcuts: [.window(.left), .window(.one)]),
            WindowZone(id: "middle-left", title: "Middle Left", detail: "8:9", frame: .columns(1, 1, of: 4), shortcuts: [.window(.two)]),
            WindowZone(id: "middle-right", title: "Middle Right", detail: "8:9", frame: .columns(2, 1, of: 4), shortcuts: [.window(.three)]),
            WindowZone(id: "right", title: "Right", detail: "8:9", frame: .columns(3, 1, of: 4), shortcuts: [.window(.right), .window(.four)]),
            WindowZone(id: "left-half", title: "Left Half", detail: "16:9", frame: .columns(0, 2, of: 4), shortcuts: [.window(.d)]),
            WindowZone(id: "center", title: "Center", detail: "16:9", frame: .columns(1, 2, of: 4), shortcuts: [.window(.up), .window(.f)]),
            WindowZone(id: "right-half", title: "Right Half", detail: "16:9", frame: .columns(2, 2, of: 4), shortcuts: [.window(.g)]),
            fill([.window(.enter)]),
        ],
        division: .columns,
        cells: ["left", "middle-left", "middle-right", "right"],
        spans: ["left-half", "center", "right-half"],
        bottomEdge: [],
        hasCorners: false
    )

    /// 21:9: three columns, and halves with the keys and along the bottom.
    static let ultrawide = WindowLayout(
        id: "ultrawide",
        title: "Ultrawide",
        detail: "21:9",
        shape: CGSize(width: 21, height: 9),
        zones: [
            WindowZone(id: "left", title: "Left Half", detail: "½", frame: .columns(0, 1, of: 2), shortcuts: [.window(.left)]),
            WindowZone(id: "center", title: "Center Half", detail: "½", frame: .columns(1, 2, of: 4), shortcuts: [.window(.up)]),
            WindowZone(id: "right", title: "Right Half", detail: "½", frame: .columns(1, 1, of: 2), shortcuts: [.window(.right)]),
        ] + thirds + quarters + [fill([.window(.enter)])],
        division: .columns,
        cells: ["left-third", "center-third", "right-third"],
        spans: ["left-two-thirds", "right-two-thirds"],
        bottomEdge: ["left", "center", "right"],
        hasCorners: true
    )

    /// 4:3 to 16:9, which is most displays, and that of every MacBook.
    static let standard = WindowLayout(
        id: "standard",
        title: "Standard",
        detail: "16:9, 16:10",
        shape: CGSize(width: 16, height: 10),
        zones: [
            WindowZone(id: "left", title: "Left Half", detail: "½", frame: .columns(0, 1, of: 2), shortcuts: [.window(.left)]),
            WindowZone(id: "right", title: "Right Half", detail: "½", frame: .columns(1, 1, of: 2), shortcuts: [.window(.right)]),
        ] + thirds + quarters + [fill([.window(.up), .window(.enter)])],
        division: .columns,
        cells: ["left", "right"],
        spans: [fillID],
        bottomEdge: ["left-third", "center-third", "right-third"],
        hasCorners: true
    )

    /// Taller than wide, or nearly square. What is left and right elsewhere
    /// is above and below here.
    static let portrait = WindowLayout(
        id: "portrait",
        title: "Portrait",
        detail: "Taller than wide",
        shape: CGSize(width: 10, height: 16),
        zones: [
            WindowZone(id: "left", title: "Top Half", detail: "½", frame: .rows(0, 1, of: 2), shortcuts: [.window(.left)]),
            WindowZone(id: "right", title: "Bottom Half", detail: "½", frame: .rows(1, 1, of: 2), shortcuts: [.window(.right)]),
            WindowZone(id: "left-third", title: "Top Third", detail: "⅓", frame: .rows(0, 1, of: 3), shortcuts: [.window(.d)]),
            WindowZone(id: "center-third", title: "Middle Third", detail: "⅓", frame: .rows(1, 1, of: 3), shortcuts: [.window(.f)]),
            WindowZone(id: "right-third", title: "Bottom Third", detail: "⅓", frame: .rows(2, 1, of: 3), shortcuts: [.window(.g)]),
            WindowZone(id: "left-two-thirds", title: "Top Two Thirds", detail: "⅔", frame: .rows(0, 2, of: 3), shortcuts: [.window(.e)]),
            WindowZone(id: "right-two-thirds", title: "Bottom Two Thirds", detail: "⅔", frame: .rows(1, 2, of: 3), shortcuts: [.window(.t)]),
        ] + quarters + [fill([.window(.up), .window(.enter)])],
        division: .rows,
        cells: ["left", "right"],
        spans: [fillID],
        bottomEdge: [],
        hasCorners: false
    )

    private static func fill(_ shortcuts: [KeyCombo]) -> WindowZone {
        WindowZone(id: fillID, title: "Fill Screen", detail: "Full", frame: ZoneFrame(x: 0, y: 0, width: 1, height: 1), shortcuts: shortcuts)
    }

    private static let thirds = [
        WindowZone(id: "left-third", title: "Left Third", detail: "⅓", frame: .columns(0, 1, of: 3), shortcuts: [.window(.d)]),
        WindowZone(id: "center-third", title: "Center Third", detail: "⅓", frame: .columns(1, 1, of: 3), shortcuts: [.window(.f)]),
        WindowZone(id: "right-third", title: "Right Third", detail: "⅓", frame: .columns(2, 1, of: 3), shortcuts: [.window(.g)]),
        WindowZone(id: "left-two-thirds", title: "Left Two Thirds", detail: "⅔", frame: .columns(0, 2, of: 3), shortcuts: [.window(.e)]),
        WindowZone(id: "right-two-thirds", title: "Right Two Thirds", detail: "⅔", frame: .columns(1, 2, of: 3), shortcuts: [.window(.t)]),
    ]

    private static let quarters = [
        WindowZone(id: "top-left", title: "Top Left", detail: "¼", frame: ZoneFrame(x: 0, y: 0, width: 0.5, height: 0.5), shortcuts: [.window(.one)]),
        WindowZone(id: "top-right", title: "Top Right", detail: "¼", frame: ZoneFrame(x: 0.5, y: 0, width: 0.5, height: 0.5), shortcuts: [.window(.two)]),
        WindowZone(id: "bottom-left", title: "Bottom Left", detail: "¼", frame: ZoneFrame(x: 0, y: 0.5, width: 0.5, height: 0.5), shortcuts: [.window(.three)]),
        WindowZone(id: "bottom-right", title: "Bottom Right", detail: "¼", frame: ZoneFrame(x: 0.5, y: 0.5, width: 0.5, height: 0.5), shortcuts: [.window(.four)]),
    ]
}

/// A key the window shortcuts use, by its place on the keyboard.
enum WindowKey: UInt32 {
    case left = 123, right = 124, down = 125, up = 126, enter = 36
    case one = 18, two = 19, three = 20, four = 21
    case d = 2, e = 14, f = 3, g = 5, t = 17
}

extension KeyCombo {
    /// The key with ⌃⌥ held, and ⌘ as well for another display.
    static func window(_ key: WindowKey, command: Bool = false) -> KeyCombo {
        KeyCombo(keyCode: key.rawValue, modifiers: 1 << 18 | 1 << 19 | (command ? 1 << 20 : 0))
    }
}

// MARK: - Displays

/// A display that is connected.
public struct WindowDisplay: Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let name: String
    /// All of it.
    public let frame: CGRect
    /// What the menu bar and the Dock leave of it.
    public let area: CGRect

    public init(id: UInt32, name: String, frame: CGRect, area: CGRect) {
        self.id = id
        self.name = name
        self.frame = frame
        self.area = area
    }

    public var layout: WindowLayout { .matching(frame.size) }
}

public extension [WindowDisplay] {
    /// The display that shows most of a window, or the nearest one if none
    /// shows any of it.
    func showing(_ window: CGRect) -> WindowDisplay? {
        func shown(_ display: WindowDisplay) -> CGFloat {
            let part = display.frame.intersection(window)
            return part.isNull ? 0 : part.width * part.height
        }
        func distance(_ display: WindowDisplay) -> CGFloat {
            hypot(display.frame.midX - window.midX, display.frame.midY - window.midY)
        }
        return self.max { first, second in
            let (one, two) = (shown(first), shown(second))
            return one != two ? one < two : distance(first) > distance(second)
        }
    }

    func containing(_ point: CGPoint) -> WindowDisplay? {
        // The pointer stops on the last point of a display, which the frame
        // still counts, but at the far edges it can be on the edge itself.
        first { $0.frame.contains(point) } ?? first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    /// The display after `display`, or before it, from left to right. After
    /// the last comes the first again.
    func neighbor(of display: WindowDisplay, by offset: Int) -> WindowDisplay? {
        let ordered = sorted { ($0.frame.minX, $0.frame.minY, $0.id) < ($1.frame.minX, $1.frame.minY, $1.id) }
        guard ordered.count > 1, let index = ordered.firstIndex(where: { $0.id == display.id }) else { return nil }
        return ordered[(index + offset % ordered.count + ordered.count) % ordered.count]
    }
}
