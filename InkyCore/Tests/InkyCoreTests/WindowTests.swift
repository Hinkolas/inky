import AppKit
import Foundation
import Testing
@testable import InkyCore

private let g9 = WindowDisplay(
    id: 1, name: "Odyssey G9",
    frame: CGRect(x: 0, y: 0, width: 5120, height: 1440), area: CGRect(x: 0, y: 30, width: 5120, height: 1410)
)
/// To the left of the G9, and a little lower.
private let macBook = WindowDisplay(
    id: 2, name: "Built-in Display",
    frame: CGRect(x: -1800, y: 200, width: 1800, height: 1169), area: CGRect(x: -1800, y: 238, width: 1800, height: 1131)
)

// MARK: - Layouts

@Suite struct WindowLayoutTests {
    @Test(arguments: [
        (5120.0, 1440.0, "super-ultrawide"), (3840, 1080, "super-ultrawide"), (3840, 1200, "super-ultrawide"),
        (3440, 1440, "ultrawide"), (2560, 1080, "ultrawide"), (5120, 2160, "ultrawide"),
        (1800, 1169, "standard"), (2560, 1440, "standard"), (1280, 1024, "standard"), (1024, 768, "standard"),
        (1440, 2560, "portrait"), (1280, 1440, "portrait"),
        // A G9 that shows two pictures side by side is two normal displays.
        (2560, 1440, "standard"),
        (0, 0, "standard"),
    ])
    func aDisplayGetsTheLayoutOfItsShape(width: Double, height: Double, id: String) {
        #expect(WindowLayout.matching(CGSize(width: width, height: height)).id == id)
    }

    @Test func everyZoneThatIsPickedExists() {
        for layout in WindowLayout.all {
            #expect(layout.spans.count == layout.cells.count - 1)
            for id in layout.cells + layout.spans + layout.bottomEdge + [WindowLayout.fillID] {
                #expect(layout.zone(id) != nil, "\(layout.id) has no \(id)")
            }
            #expect(Set(layout.zones.map(\.id)).count == layout.zones.count)
            if layout.hasCorners {
                for id in ["top-left", "top-right", "bottom-left", "bottom-right"] { #expect(layout.zone(id) != nil) }
            }
        }
    }

    @Test func theUsualSplitCoversTheG9WithoutGaps() throws {
        let layout = g9.layout
        let frames = try ["left", "center", "right"].map { try #require(layout.zone($0)).frame.rect(in: g9.area) }
        #expect(frames.map(\.width) == [1280, 2560, 1280])
        #expect(frames.map(\.minX) == [0, 1280, 3840])
        #expect(frames.allSatisfy { $0.minY == 30 && $0.height == 1410 })
    }

    @Test func neighborsMeetOnWholePoints() throws {
        // 1801 cannot be divided evenly by two or three.
        let area = CGRect(x: 10, y: 0, width: 1801, height: 997)
        let layout = WindowLayout.standard
        for ids in [["left", "right"], ["left-third", "center-third", "right-third"], ["left-third", "right-two-thirds"]] {
            let frames = try ids.map { try #require(layout.zone($0)).frame.rect(in: area) }
            for (one, next) in zip(frames, frames.dropFirst()) { #expect(one.maxX == next.minX) }
            #expect(frames.first?.minX == area.minX)
            #expect(frames.last?.maxX == area.maxX)
            #expect(frames.allSatisfy { $0 == $0.integral })
        }
    }

    @Test(arguments: [CGFloat(8), 5])
    func aGapIsTheSameEverywhere(gap: CGFloat) throws {
        let left = try #require(g9.layout.zone("left")).frame.rect(in: g9.area, gap: gap)
        let center = try #require(g9.layout.zone("center")).frame.rect(in: g9.area, gap: gap)
        #expect(left.minX == g9.area.minX + gap)
        #expect(left.minY == g9.area.minY + gap)
        #expect(left.maxY == g9.area.maxY - gap)
        #expect(center.minX - left.maxX == gap)
    }
}

// MARK: - Picking a zone

@Suite struct ZonePickingTests {
    private func pick(_ x: Double, _ y: Double, on display: WindowDisplay = g9, current: String? = nil) -> String? {
        let pointer = CGPoint(x: display.frame.minX + display.frame.width * x, y: display.frame.minY + display.frame.height * y)
        return display.layout.zone(at: pointer, display: display.frame, area: display.area, current: current)?.id
    }

    @Test func theMiddleOfAColumnPicksItAndALinePicksTheTwoAroundIt() {
        #expect(pick(0.02, 0.5) == "left")
        #expect(pick(0.125, 0.5) == "left")
        #expect(pick(0.25, 0.5) == "left-half")
        #expect(pick(0.375, 0.5) == "middle-left")
        #expect(pick(0.5, 0.5) == "center")
        #expect(pick(0.625, 0.5) == "middle-right")
        #expect(pick(0.75, 0.5) == "right-half")
        #expect(pick(0.98, 0.5) == "right")
        // As low as it goes, too.
        #expect(pick(0.5, 1) == "center")
    }

    @Test func theTopFillsTheScreen() {
        #expect(pick(0.1, 0) == "fill")
        #expect(pick(0.1, 0.015) == "fill")
        // The title bar of a window at the top is not the top.
        #expect(pick(0.1, 0.03) == "left")
        #expect(pick(0.5, 0, on: macBook) == "fill")
    }

    @Test func aNormalDisplayHasHalvesCornersAndThirds() {
        #expect(pick(0.2, 0.5, on: macBook) == "left")
        #expect(pick(0.5, 0.5, on: macBook) == "fill")
        #expect(pick(0.8, 0.5, on: macBook) == "right")
        #expect(pick(0, 0, on: macBook) == "top-left")
        #expect(pick(1, 0.05, on: macBook) == "top-right")
        #expect(pick(0.05, 1, on: macBook) == "bottom-left")
        #expect(pick(1, 1, on: macBook) == "bottom-right")
        #expect(pick(0.2, 1, on: macBook) == "left-third")
        #expect(pick(0.5, 1, on: macBook) == "center-third")
        #expect(pick(0.8, 1, on: macBook) == "right-third")
        #expect(pick(0, 0.5, on: macBook) == "left")
    }

    @Test func aPortraitDisplayIsDividedAcross() {
        let display = WindowDisplay(id: 3, name: "", frame: CGRect(x: 0, y: 0, width: 1440, height: 2560), area: CGRect(x: 0, y: 30, width: 1440, height: 2530))
        #expect(pick(0.5, 0.2, on: display) == "left")
        #expect(pick(0.5, 0.5, on: display) == "fill")
        #expect(pick(0.9, 0.9, on: display) == "right")
        #expect(display.layout.zone("right")?.frame.rect(in: display.area).minY == 1295)
    }

    @Test func aZoneIsHeldALittlePastItsEnd() {
        // The line between "left" and "left-half" is at 0.75 of a column.
        let line = 0.75 / 4
        #expect(pick(line + 0.004, 0.5) == "left-half")
        #expect(pick(line + 0.004, 0.5, current: "left") == "left")
        #expect(pick(line - 0.004, 0.5) == "left")
        #expect(pick(line - 0.004, 0.5, current: "left-half") == "left-half")
        #expect(pick(line + 0.02, 0.5, current: "left") == "left-half")
    }

    @Test func everyPointPicksSomething() {
        for layout in WindowLayout.all {
            for x in 0...40 {
                for y in 0...40 {
                    let point = CGPoint(x: Double(x) * 25, y: Double(y) * 25)
                    let frame = CGRect(x: 0, y: 0, width: 1000, height: 1000)
                    #expect(layout.zone(at: point, display: frame, area: frame.insetBy(dx: 0, dy: 20)) != nil)
                }
            }
        }
    }
}

// MARK: - Displays

@Suite struct WindowDisplayTests {
    @Test func aWindowIsOnTheDisplayThatShowsMostOfIt() {
        let displays = [g9, macBook]
        #expect(displays.showing(CGRect(x: -300, y: 300, width: 1000, height: 500)) == g9)
        #expect(displays.showing(CGRect(x: -800, y: 300, width: 1000, height: 500)) == macBook)
        // Off every display, as after one was unplugged.
        #expect(displays.showing(CGRect(x: -4000, y: 300, width: 100, height: 100)) == macBook)
        #expect([WindowDisplay]().showing(.zero) == nil)
    }

    @Test func displaysFollowEachOtherFromLeftToRight() {
        let displays = [g9, macBook]
        #expect(displays.neighbor(of: macBook, by: 1) == g9)
        #expect(displays.neighbor(of: g9, by: 1) == macBook)
        #expect(displays.neighbor(of: macBook, by: -1) == g9)
        #expect([g9].neighbor(of: g9, by: 1) == nil)
    }

    @Test func thePointerCanBeOnTheLastPoint() {
        #expect([g9].containing(CGPoint(x: 5120, y: 1440)) == g9)
        #expect([g9].containing(CGPoint(x: 5200, y: 700)) == nil)
    }
}

// MARK: - Shortcuts

@MainActor
@Suite struct WindowShortcutTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("inky-\(UUID().uuidString).json")
    }

    private func zone(_ id: String, _ layout: WindowLayout = .superUltrawide) -> WindowCommand {
        .zone(id, layout: layout.id)
    }

    @Test func theSameKeysDoWhatFitsTheDisplay() {
        let store = WindowShortcutStore(fileURL: nil)
        #expect(store.command(with: .window(.up), in: .superUltrawide) == zone("center"))
        #expect(store.command(with: .window(.up), in: .standard) == zone("fill", .standard))
        #expect(store.command(with: .window(.left), in: .superUltrawide) == zone("left"))
        #expect(store.command(with: .window(.down), in: .portrait) == .restore)
        #expect(store.command(with: .window(.e), in: .superUltrawide) == nil)
    }

    @Test func noLayoutComesWithKeysThatMeanTwoThings() {
        let store = WindowShortcutStore(fileURL: nil)
        for layout in WindowLayout.all {
            let commands = WindowCommand.everywhere + layout.zones.map { .zone($0.id, layout: layout.id) }
            let shortcuts = commands.flatMap(store.shortcuts)
            #expect(Set(shortcuts).count == shortcuts.count, "\(layout.id)")
            #expect(commands.allSatisfy { !store.shortcuts(for: $0).isEmpty && store.shortcuts(for: $0).count <= WindowShortcutStore.limit })
        }
    }

    @Test func onlyWhatWasChangedIsKept() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let x = KeyCombo(keyCode: 7, modifiers: 1 << 20)
        let store = WindowShortcutStore(fileURL: file)
        var changes = 0
        store.onChange = { changes += 1 }

        store.set(x, at: 1, for: zone("left"))
        store.set(nil, at: 0, for: .restore)
        #expect(changes == 2)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("center"))

        let again = WindowShortcutStore(fileURL: file)
        #expect(again.shortcuts(for: zone("left")) == [.window(.left), x])
        #expect(again.shortcuts(for: .restore).isEmpty)
        #expect(again.shortcuts(for: zone("center")) == [.window(.up), .window(.f)])

        again.reset()
        #expect(!again.isChanged)
        #expect(again.shortcuts(for: .restore) == [.window(.down)])
        #expect(!WindowShortcutStore(fileURL: file).isChanged)
    }

    @Test func settingAShortcutBackCountsAsUnchanged() {
        let store = WindowShortcutStore(fileURL: nil)
        store.set(nil, at: 0, for: .restore)
        #expect(store.isChanged)
        store.set(.window(.down), at: 0, for: .restore)
        #expect(!store.isChanged)
    }

    @Test func thereIsRoomForTwo() {
        let store = WindowShortcutStore(fileURL: nil)
        store.set(KeyCombo(keyCode: 7, modifiers: 1 << 20), at: 2, for: zone("left"))
        #expect(store.shortcuts(for: zone("left")).count == 2)
    }

    @Test func keysAreTakenOnlyWhereTheyWouldMeanTwoThings() {
        let store = WindowShortcutStore(fileURL: nil)
        // ⌃⌥E is on other displays, not on this one.
        #expect(store.command(with: .window(.e), conflictingWith: zone("left")) == nil)
        #expect(store.command(with: .window(.f), conflictingWith: zone("left")) == zone("center"))
        #expect(store.command(with: .window(.left), conflictingWith: zone("left")) == nil)
        #expect(store.command(with: .window(.down), conflictingWith: zone("left")) == .restore)
        // What works everywhere is in the way anywhere.
        #expect(store.command(with: .window(.e), conflictingWith: .restore) != nil)
    }

    @Test func onlyTheDisplaysThatAreThereTakeKeys() {
        let store = WindowShortcutStore(fileURL: nil)
        #expect(!store.shortcuts(in: [.superUltrawide]).contains(.window(.e)))
        #expect(store.shortcuts(in: [.superUltrawide, .standard]).contains(.window(.e)))
        #expect(store.shortcuts(in: []).isEmpty)
    }

    @Test func aBrokenFileLeavesTheShortcutsInkyComesWith() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{ nonsense".utf8).write(to: file)
        #expect(WindowShortcutStore(fileURL: file).shortcuts(for: .restore) == [.window(.down)])
    }
}

// MARK: - Telling what is dragged

@Suite struct WindowDragTests {
    /// Replays a drag. `window` is where the window is at each step.
    private func replay(
        _ steps: [(pointer: CGPoint, window: CGRect?)],
        isListed: Bool = true,
        layer: Int = 0,
        pid: pid_t = 50,
        interval: TimeInterval = 0.02
    ) -> WindowDrag {
        var drag = WindowDrag()
        func listed(_ frame: CGRect?) -> ListedWindow? {
            frame.map { ListedWindow(id: 7, pid: pid, layer: layer, frame: $0) }
        }
        drag.press(on: isListed ? listed(steps[0].window) : nil, at: steps[0].pointer, time: 0)
        for (index, step) in steps.enumerated().dropFirst() {
            drag.move(to: step.pointer, at: Double(index) * interval, ownPID: 1, lookUp: { _ in listed(step.window) }, lookUpAt: { _ in listed(step.window) })
        }
        return drag
    }

    private let frame = CGRect(x: 100, y: 100, width: 800, height: 600)

    private func along(_ steps: Int, window: (CGFloat) -> CGRect?) -> [(pointer: CGPoint, window: CGRect?)] {
        (0...steps).map { step in
            let distance = CGFloat(step) * 10
            return (CGPoint(x: 300 + distance, y: 110), window(distance))
        }
    }

    @Test func aWindowThatFollowsThePointerIsDragged() {
        let drag = replay(along(5) { frame.offsetBy(dx: $0, dy: 0) })
        // It says where the window was, not where it is.
        #expect(drag.state == .moving(ListedWindow(id: 7, pid: 50, layer: 0, frame: frame)))
    }

    @Test func aClickIsNothing() {
        #expect(replay([(CGPoint(x: 300, y: 110), frame), (CGPoint(x: 301, y: 111), frame)]).state == .idle)
    }

    @Test func selectingTextIsNotDraggingAWindow() {
        #expect(replay(along(5) { _ in frame }).state == .undecided)
        #expect(replay(along(5) { _ in frame }, interval: 1).state == .other)
    }

    @Test func resizingIsNotDragging() {
        // From the left edge, so that the window moves as well.
        #expect(replay(along(5) { CGRect(x: 100 + $0, y: 100, width: 800 - $0, height: 600) }).state == .other)
    }

    @Test func aWindowThatGoesItsOwnWayIsNotDragged() {
        #expect(replay(along(5) { frame.offsetBy(dx: -$0 * 20, dy: 0) }).state == .other)
    }

    @Test func whatIsNotAnOrdinaryWindowIsLeftAlone() {
        #expect(replay(along(5) { frame.offsetBy(dx: $0, dy: 0) }, layer: 25).state == .other)
        #expect(replay(along(5) { frame.offsetBy(dx: $0, dy: 0) }, pid: 1).state == .other)
        #expect(replay(along(5) { _ in nil }).state == .other)
    }

    @Test func aWindowThatClosesIsNotDragged() {
        #expect(replay(along(5) { $0 < 20 ? frame : nil }).state == .other)
    }

    @Test func theMenuBarStopsTheWindowAndNotTheDrag() {
        var steps: [(pointer: CGPoint, window: CGRect?)] = [(CGPoint(x: 300, y: 300), frame)]
        for step in 1...20 {
            let distance = CGFloat(step) * 10
            steps.append((CGPoint(x: 300 + distance, y: 300 - distance), CGRect(x: 100 + distance, y: max(30, 100 - distance), width: 800, height: 600)))
        }
        guard case .moving = replay(steps).state else { return #expect(Bool(false)) }
    }

    @Test func theWindowIsLookedForWhereTheEventDoesNotSay() {
        guard case .moving = replay(along(5) { frame.offsetBy(dx: $0, dy: 0) }, isListed: false).state else { return #expect(Bool(false)) }
    }

    @Test func pressingAgainStartsOver() {
        var drag = replay(along(5) { frame.offsetBy(dx: $0, dy: 0) })
        // The button was let go where nobody saw it.
        drag.press(on: ListedWindow(id: 7, pid: 50, layer: 0, frame: frame), at: .zero, time: 1)
        #expect(drag.state == .idle)
        drag.end()
        drag.move(to: CGPoint(x: 500, y: 500), at: 2, ownPID: 1, lookUp: { _ in nil }, lookUpAt: { _ in nil })
        #expect(drag.state == .idle)
    }
}

// MARK: - Moving

private final class FakeWindow: MovableWindow {
    var identity: AnyHashable
    var now: CGRect
    var minimum = CGSize.zero
    var isResizable = true
    var isFullScreen = false
    var error: WindowError?
    /// How many requests are ignored first, as after a drag.
    var ignored = 0
    var requests = 0

    init(_ frame: CGRect, id: Int = 1) {
        now = frame
        identity = id
    }

    private func answer() throws -> Bool {
        requests += 1
        if let error { throw error }
        if ignored > 0 {
            ignored -= 1
            return false
        }
        return true
    }

    func frame() throws -> CGRect {
        if let error { throw error }
        return now
    }

    func move(to origin: CGPoint) throws {
        if try answer() { now.origin = origin }
    }

    func resize(to size: CGSize) throws {
        if try answer(), isResizable {
            now.size = CGSize(width: max(size.width, minimum.width), height: max(size.height, minimum.height))
        }
    }
}

@Suite struct WindowMoverTests {
    private let displays = [g9, macBook]
    private let start = CGRect(x: 400, y: 300, width: 900, height: 700)

    @discardableResult
    private func move(_ mover: isolated WindowMover, _ window: FakeWindow, _ move: WindowMover.Move, before: CGRect? = nil, on displays: [WindowDisplay]? = nil) throws -> Bool {
        try mover.perform(move, on: window, before: before, displays: displays ?? self.displays, gap: 0)
    }

    private func zone(_ id: String) -> WindowMover.Move { .zone { _ in id } }

    @Test func aWindowGoesIntoAZoneAndBack() async throws {
        let mover = WindowMover()
        try await run(mover) { mover in
            let window = FakeWindow(start)
            #expect(try move(mover, window, zone("center")))
            #expect(window.now == CGRect(x: 1280, y: 30, width: 2560, height: 1410))
            // From zone to zone it still knows where it came from.
            try move(mover, window, zone("left"))
            #expect(window.now == CGRect(x: 0, y: 30, width: 1280, height: 1410))
            #expect(try move(mover, window, .restore))
            #expect(window.now == start)
            #expect(try !move(mover, window, .restore))
        }
    }

    @Test func aWindowTheUserMovedIsRememberedAnew() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            try move(mover, window, zone("left"))
            let theirs = CGRect(x: 2000, y: 400, width: 700, height: 500)
            window.now = theirs
            #expect(try !move(mover, window, .restore))
            try move(mover, window, zone("right"))
            try move(mover, window, .restore)
            #expect(window.now == theirs)
        }
    }

    @Test func theZoneIsThatOfTheDisplayTheWindowIsOn() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(CGRect(x: -1500, y: 400, width: 600, height: 400))
            try move(mover, window, .zone { $0.layout.id == "standard" ? "left" : "center" })
            #expect(window.now == CGRect(x: -1800, y: 238, width: 900, height: 1131))
            #expect(try !move(mover, window, .zone { _ in nil }))
            #expect(try !move(mover, window, zone("center")), "a normal display has no center")
        }
    }

    @Test func aWindowThatInsistsOnItsSizeStaysOnTheDisplay() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            window.minimum = CGSize(width: 1600, height: 200)
            try move(mover, window, zone("right"))
            #expect(window.now == CGRect(x: 5120 - 1600, y: 30, width: 1600, height: 1410))
            // Larger than all of the display: the title bar can be reached.
            window.minimum = CGSize(width: 1600, height: 2000)
            try move(mover, window, zone("right"))
            #expect(window.now.minY == 30)
        }
    }

    @Test func aWindowThatCannotBeResizedIsCentered() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(CGRect(x: 0, y: 100, width: 400, height: 300))
            window.isResizable = false
            try move(mover, window, zone("center"))
            #expect(window.now == CGRect(x: 2360, y: 585, width: 400, height: 300))
        }
    }

    @Test func whatTheEndOfADragUndoesIsDoneAgain() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start.offsetBy(dx: 800, dy: 50))
            window.ignored = 3
            try move(mover, window, .place("left", on: g9), before: start)
            #expect(window.now == CGRect(x: 0, y: 30, width: 1280, height: 1410))
            // Back to where it was picked up, not where it was let go.
            try move(mover, window, .restore)
            #expect(window.now == start)
        }
    }

    @Test func aFullScreenWindowAndOneThatIsNotAllowedAreLeftAlone() async throws {
        await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            window.isFullScreen = true
            #expect(throws: WindowError.notMovable) { try move(mover, window, zone("left")) }
            #expect(window.requests == 0)
            window.isFullScreen = false
            window.error = .notAllowed
            #expect(throws: WindowError.notAllowed) { try move(mover, window, zone("left")) }
            window.error = nil
            #expect(window.now == start)
        }
    }

    @Test func anotherDisplayHasItsOwnIdeaOfLeft() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            try move(mover, window, zone("left"))
            try move(mover, window, .display(1))
            #expect(window.now == CGRect(x: -1800, y: 238, width: 900, height: 1131))
            try move(mover, window, .display(-1))
            #expect(window.now == CGRect(x: 0, y: 30, width: 1280, height: 1410))
            try move(mover, window, .restore)
            #expect(window.now == start)
            #expect(try !move(mover, window, .display(1), on: [g9]))
        }
    }

    @Test func aWindowInNoZoneKeepsItsSizeWhereItFits() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(CGRect(x: 4220, y: 740, width: 900, height: 700))
            try move(mover, window, .display(1))
            // From one lower right corner to the other.
            #expect(window.now == CGRect(x: -900, y: 669, width: 900, height: 700))
            let large = FakeWindow(CGRect(x: 100, y: 30, width: 3000, height: 1410), id: 2)
            try move(mover, large, .display(1))
            #expect(large.now == macBook.area)
        }
    }

    @Test func theCenterIsAZoneOrTheMiddle() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            try move(mover, window, .center)
            #expect(window.now == CGRect(x: 1280, y: 30, width: 2560, height: 1410))
            // A normal display has no such zone, and the window keeps its size.
            let small = FakeWindow(CGRect(x: -1700, y: 300, width: 600, height: 531), id: 2)
            try move(mover, small, .center)
            #expect(small.now == CGRect(x: -1200, y: 538, width: 600, height: 531))
            try move(mover, small, .restore)
            #expect(small.now == CGRect(x: -1700, y: 300, width: 600, height: 531))
        }
    }

    @Test func draggedOutOfAZoneAWindowGetsItsSizeBack() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            try move(mover, window, zone("center"))
            let placed = window.now
            window.now = placed.offsetBy(dx: 500, dy: 200)
            // Held by the title bar, three quarters along it.
            let pointer = CGPoint(x: window.now.minX + 1920, y: window.now.minY + 10)
            #expect(try move(mover, window, .release(at: pointer), before: placed.offsetBy(dx: 1, dy: 1)))
            #expect(window.now.size == start.size)
            #expect(window.now.minX == pointer.x - 675)
            #expect(window.now.minY == 230)
            // Any other window that is let go is simply where it is.
            #expect(try !move(mover, window, .release(at: pointer), before: start))
        }
    }

    @Test func aDisplayThatIsGoneDoesNotTakeTheWindowWithIt() async throws {
        try await run(WindowMover()) { mover in
            let window = FakeWindow(start)
            try move(mover, window, zone("center"))
            window.now = CGRect(x: 1280, y: 30, width: 2560, height: 1410)
            let small = WindowDisplay(id: 4, name: "", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), area: CGRect(x: 0, y: 30, width: 1000, height: 770))
            try move(mover, window, .restore, on: [small])
            #expect(small.area.contains(window.now))
        }
    }

    /// Runs `body` where the mover is.
    private func run<Failure: Error>(_ mover: WindowMover, _ body: @Sendable (isolated WindowMover) throws(Failure) -> Void) async throws(Failure) {
        try await body(mover)
    }
}

// MARK: - macOS's own tiling

@Suite struct SystemTilingTests {
    private let side = "EnableTilingByEdgeDrag"
    private let top = "EnableTopTilingByEdgeDrag"

    @Test func itIsOnUntilBothAreTurnedOff() {
        #expect(SystemTiling.reactsToEdges { _ in nil })
        #expect(SystemTiling.reactsToEdges { [side: false][$0] })
        #expect(SystemTiling.reactsToEdges { [side: false, top: true][$0] })
        #expect(!SystemTiling.reactsToEdges { [side: false, top: false][$0] })
        // As `defaults write` leaves it.
        #expect(!SystemTiling.reactsToEdges { [side: NSNumber(value: 0), top: NSNumber(value: 0)][$0] })
    }
}

// MARK: - The module

@MainActor
@Suite struct WindowModuleTests {
    @Test func theCommandsMoveTheWindowOfTheApplicationTheUserIsIn() async throws {
        let module = WindowModule()
        var ran: [(WindowModule.Command, pid_t?)] = []
        module.onRun = { ran.append(($0, $1)) }
        let items = await module.candidates()
        #expect(items.map(\.id) == WindowModule.Command.allCases.map { "windows:\($0.rawValue)" })
        let left = try #require(items.first?.actions.first)
        try await left.perform(ActionContext(frontmostPID: 42))
        #expect(ran.count == 1)
        #expect(ran.first?.0 == .left)
        #expect(ran.first?.1 == 42)
        // A symbol that is not there would leave an empty tile.
        for item in items {
            guard case .symbol(let name, _) = item.icon else { continue }
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }
}
