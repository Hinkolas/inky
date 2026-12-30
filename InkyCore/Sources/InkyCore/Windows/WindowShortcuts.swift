import Foundation
import Observation

/// Something a shortcut does to the window the user is in.
public enum WindowCommand: Hashable, Sendable {
    /// Puts it in a zone of a layout, on a display that has this layout.
    case zone(String, layout: String)
    /// Gives it the size and place it had before it was put anywhere.
    case restore
    case nextDisplay
    case previousDisplay

    /// The commands that are the same on every display.
    public static let everywhere: [WindowCommand] = [.restore, .previousDisplay, .nextDisplay]

    /// What the shortcuts are kept under.
    var key: String {
        switch self {
        case .zone(let zone, let layout): "\(layout)/\(zone)"
        case .restore: "restore"
        case .nextDisplay: "next-display"
        case .previousDisplay: "previous-display"
        }
    }

    public var title: String {
        switch self {
        case .zone(let zone, let layout):
            WindowLayout.all.first { $0.id == layout }?.zone(zone)?.title ?? zone
        case .restore: "Restore Size"
        case .nextDisplay: "Next Display"
        case .previousDisplay: "Previous Display"
        }
    }

    public var initialShortcuts: [KeyCombo] {
        switch self {
        case .zone(let zone, let layout):
            WindowLayout.all.first { $0.id == layout }?.zone(zone)?.shortcuts ?? []
        case .restore: [.window(.down)]
        case .nextDisplay: [.window(.right, command: true)]
        case .previousDisplay: [.window(.left, command: true)]
        }
    }
}

/// The shortcuts that move windows. The same keys can do something else on
/// each kind of display. Only what the user changed is kept, as a JSON file.
@MainActor
@Observable
public final class WindowShortcutStore {
    private var changed: [String: [KeyCombo]] = [:]

    /// Called after a shortcut changed.
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private let fileURL: URL?

    /// How many shortcuts one command can have.
    public static let limit = 2

    private struct File: Codable {
        var shortcuts: [String: [KeyCombo]]
    }

    /// Pass nil to keep the shortcuts in memory only.
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let file = try? JSONDecoder().decode(File.self, from: data) {
            changed = file.shortcuts
        }
    }

    public func shortcuts(for command: WindowCommand) -> [KeyCombo] {
        changed[command.key] ?? command.initialShortcuts
    }

    /// Puts `combo` in place of the shortcut at `index`, adds it if there is
    /// none there, or takes that one away with nil.
    public func set(_ combo: KeyCombo?, at index: Int, for command: WindowCommand) {
        var shortcuts = shortcuts(for: command)
        if let combo {
            if shortcuts.indices.contains(index) {
                shortcuts[index] = combo
            } else if shortcuts.count < Self.limit {
                shortcuts.append(combo)
            }
        } else if shortcuts.indices.contains(index) {
            shortcuts.remove(at: index)
        }
        guard shortcuts != self.shortcuts(for: command) else { return }
        // Set back by hand, it is as if it was never changed.
        changed[command.key] = shortcuts == command.initialShortcuts ? nil : shortcuts
        didChange()
    }

    public var isChanged: Bool { !changed.isEmpty }

    /// Goes back to the shortcuts Inky comes with.
    public func reset() {
        guard isChanged else { return }
        changed = [:]
        didChange()
    }

    /// What `combo` does on a display with this layout.
    public func command(with combo: KeyCombo, in layout: WindowLayout) -> WindowCommand? {
        commands(in: layout).first { shortcuts(for: $0).contains(combo) }
    }

    /// What has `combo` already, where `command` would want it: on the same
    /// kind of display, or on every one.
    public func command(with combo: KeyCombo, conflictingWith command: WindowCommand) -> WindowCommand? {
        let layouts = switch command {
        case .zone(_, let id): WindowLayout.all.filter { $0.id == id }
        default: WindowLayout.all
        }
        for layout in layouts {
            if let other = commands(in: layout).first(where: { $0 != command && shortcuts(for: $0).contains(combo) }) {
                return other
            }
        }
        return nil
    }

    /// Every shortcut that does something on displays with these layouts.
    public func shortcuts(in layouts: [WindowLayout]) -> Set<KeyCombo> {
        Set(layouts.flatMap(commands).flatMap(shortcuts))
    }

    private func commands(in layout: WindowLayout) -> [WindowCommand] {
        WindowCommand.everywhere + layout.zones.map { .zone($0.id, layout: layout.id) }
    }

    private func didChange() {
        write()
        onChange?()
    }

    private func write() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(File(shortcuts: changed)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
