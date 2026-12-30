import Foundation

/// Puts windows into place: with shortcuts, by dragging them, and with a few
/// commands in the search. Off until the user turns it on, since it takes a
/// permission no other part of Inky needs as much.
///
/// The commands are the ones that mean something on every display. The zones
/// of each kind of display have shortcuts of their own, see `WindowLayout`.
@MainActor
public final class WindowModule: Module {
    public nonisolated static let moduleID = "windows"

    public let id = WindowModule.moduleID
    public let info = ModuleInfo(
        title: "Windows",
        summary: "Hold ⇧ while you drag a window to put it into a part of the screen, or send it there with a shortcut. Each kind of display has its own layout.",
        icon: .symbol("macwindow", tint: .blue)
    )
    public var onChange: (@MainActor () -> Void)?

    public enum Command: String, CaseIterable, Sendable {
        case left, right, center, fill, restore
        case nextDisplay = "next-display"
        case previousDisplay = "previous-display"
    }

    /// Set by the app. Moves the window of the application with this pid, or
    /// says why it could not.
    public var onRun: (@MainActor (Command, pid_t?) async throws -> Void)?

    public init() {}

    public func candidates() async -> [ResultItem] {
        Command.allCases.map { command in
            let (title, symbol, keywords) = Self.look(of: command)
            return ResultItem(
                id: "windows:\(command.rawValue)",
                title: title,
                icon: .symbol(symbol, tint: .blue),
                kind: "Window",
                keywords: keywords,
                actions: [
                    Action(title, symbol: symbol) { [weak self] context in
                        try await self?.onRun?(command, context.frontmostPID)
                    },
                ]
            )
        }
    }

    private static func look(of command: Command) -> (title: String, symbol: String, keywords: [String]) {
        switch command {
        case .left: ("Move Window Left", "rectangle.lefthalf.filled", ["Snap Left", "Left Half", "Tile Left"])
        case .right: ("Move Window Right", "rectangle.righthalf.filled", ["Snap Right", "Right Half", "Tile Right"])
        case .center: ("Center Window", "rectangle.center.inset.filled", ["Middle"])
        case .fill: ("Fill Screen with Window", "rectangle.inset.filled", ["Maximize Window", "Full Screen"])
        case .restore: ("Restore Window Size", "arrow.uturn.backward", ["Undo Window", "Unsnap"])
        case .nextDisplay: ("Move Window to Next Display", "arrow.right.to.line", ["Next Screen", "Other Monitor"])
        case .previousDisplay: ("Move Window to Previous Display", "arrow.left.to.line", ["Previous Screen", "Other Monitor"])
        }
    }
}
