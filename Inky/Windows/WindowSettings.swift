import AppKit
import InkyCore
import SwiftUI

/// When the zones come up while a window is dragged.
enum ZoneDisplay: String, CaseIterable, Identifiable {
    case shift
    case always
    case never

    var id: Self { self }

    var title: String {
        switch self {
        case .always: "Whenever a window is dragged"
        case .shift: "Only while ⇧ is held"
        case .never: "Never"
        }
    }

    var explanation: String {
        switch self {
        case .always: "Let go of a window to put it into the zone under the pointer. Hold ⇧ or press Esc to only move it."
        case .shift: "Hold ⇧ while you drag, and let go of the window to put it into the zone under the pointer. Press Esc to only move it."
        case .never: "Windows are put into place with shortcuts only."
        }
    }
}

/// Whether Inky may move windows, how they are dragged, and the zones and
/// shortcuts of each kind of display.
struct WindowSettings: View {
    let context: AppContext

    @State private var access = WindowAccess.current
    @State private var systemTiles = SystemTiling.reactsToEdges
    @State private var displays = WindowManager.displays
    /// Nil until the user chooses another than the one that is in use.
    @State private var chosen: String?
    @State private var highlighted: String?

    var body: some View {
        @Bindable var preferences = context.preferences
        let isOn = preferences.isEnabled(WindowModule.moduleID)

        if isOn, access != .allApplications {
            AccessSection(access: access)
        }
        if isOn, systemTiles, preferences.zoneDisplay != .never {
            SystemTilingSection()
        }

        Section {
            Picker("Show zones", selection: $preferences.zoneDisplay) {
                ForEach(ZoneDisplay.allCases) { display in
                    Text(display.title).tag(display)
                }
            }
        } header: {
            Text("Dragging")
        } footer: {
            Text(preferences.zoneDisplay.explanation)
        }
        .disabled(!isOn)

        Section {
            Stepper(
                preferences.windowGap == 0 ? "No gap between windows" : "Gap of \(preferences.windowGap) pt between windows",
                value: $preferences.windowGap, in: Preferences.windowGapRange, step: 2
            )
        }
        .disabled(!isOn)

        let layout = WindowLayout.all.first { $0.id == chosen } ?? displays.first?.layout ?? .standard
        Section {
            LayoutPicker(layouts: WindowLayout.all, displays: displays, selection: Binding(
                get: { layout.id },
                set: { chosen = $0 }
            ))
            LayoutPreview(layout: layout, highlighted: highlighted)
            ForEach(layout.zones) { zone in
                WindowShortcutRow(command: .zone(zone.id, layout: layout.id), title: zone.title, detail: zone.detail, context: context) {
                    ZoneIcon(zone: zone, shape: layout.shape)
                }
                .onHover { isInside in
                    if isInside { highlighted = zone.id } else if highlighted == zone.id { highlighted = nil }
                }
            }
        } header: {
            Text("Layouts")
        } footer: {
            Text("Inky uses the layout that fits the shape of the display a window is on, so the same keys can do something else on each. Click a shortcut to change it, or press Delete then to remove it.")
        }
        .disabled(!isOn)

        Section {
            ForEach(WindowCommand.everywhere, id: \.self) { command in
                WindowShortcutRow(command: command, title: command.title, context: context) {
                    Image(systemName: Self.symbol(of: command))
                        .foregroundStyle(.secondary)
                        .frame(width: ZoneIcon.width)
                }
            }
        } header: {
            HStack {
                Text("On every display")
                Spacer()
                Button("Reset All Shortcuts") { context.windows.shortcuts.reset() }
                    .controlSize(.small)
                    .disabled(!context.windows.shortcuts.isChanged)
            }
        }
        .disabled(!isOn)
        // Nothing says when these change: both are set in System Settings.
        .task {
            while !Task.isCancelled {
                let current = WindowAccess.current
                if access != current { access = current }
                let tiles = SystemTiling.reactsToEdges
                if systemTiles != tiles { systemTiles = tiles }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = WindowManager.displays
        }
    }

    private static func symbol(of command: WindowCommand) -> String {
        switch command {
        case .nextDisplay: "arrow.right.to.line"
        case .previousDisplay: "arrow.left.to.line"
        default: "arrow.uturn.backward"
        }
    }
}

private struct AccessSection: View {
    let access: WindowAccess

    var body: some View {
        Section {
            LabeledContent {
                HStack {
                    Button("Allow…") { WindowAccess.request() }
                    Button("Open Settings") { ClipDescription.openAccessibilitySettings() }
                }
            } label: {
                Label(
                    access == .none ? "Inky may not move windows yet" : "Inky may only move the windows of some apps",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .symbolRenderingMode(.multicolor)
            }
        } footer: {
            Text("To move the windows of other apps, Inky has to be allowed to control them. That is a far-reaching permission: macOS may show a notice while Inky has it. Inky uses it for your windows, to paste for you and to read what you selected when you ask it to.")
        }
    }
}

/// Says that macOS puts windows into place as well.
private struct SystemTilingSection: View {
    var body: some View {
        Section {
            LabeledContent {
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } label: {
                Label("macOS also tiles windows at the screen edges", systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            }
        } footer: {
            Text("Both may react when you drag a window there. You can turn it off in Desktop & Dock, under Windows: “Drag windows to screen edges to tile” and “Drag windows to menu bar to fill screen”.")
        }
    }
}

// MARK: - Layouts

/// The kinds of displays to choose from, and which are connected.
private struct LayoutPicker: View {
    let layouts: [WindowLayout]
    let displays: [WindowDisplay]
    @Binding var selection: String

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(layouts) { layout in
                let isSelected = layout.id == selection
                let used = displays.filter { $0.layout == layout }.map(\.name)
                Button { selection = layout.id } label: {
                    VStack(spacing: 5) {
                        LayoutIcon(layout: layout)
                            .frame(height: 24)
                        Text(layout.title)
                            .font(.callout.weight(.medium))
                        Text(used.isEmpty ? layout.detail : used.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent.opacity(0.85)) : AnyShapeStyle(.secondary))
                    }
                    .lineLimit(1)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
                    .background(
                        isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(used.isEmpty ? "For displays that are \(layout.detail.lowercasedFirst)" : "In use on \(used.joined(separator: ", "))")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// A small display with its columns or rows.
private struct LayoutIcon: View {
    let layout: WindowLayout

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            RoundedRectangle(cornerRadius: 2.5).strokeBorder(lineWidth: 1.5)
            ZoneLines(layout: layout, area: area).stroke(lineWidth: 1)
        }
        .aspectRatio(layout.shape, contentMode: .fit)
        .frame(maxWidth: 46, maxHeight: 24)
    }
}

/// The display with its lines, and the zone whose row the pointer is on.
private struct LayoutPreview: View {
    let layout: WindowLayout
    let highlighted: String?

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.subtleFill)
                ZoneLines(layout: layout, area: area)
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
                if let zone = highlighted.flatMap(layout.zone) {
                    let frame = zone.frame.rect(in: area).insetBy(dx: 3, dy: 3)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.accent.opacity(0.3))
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .overlay { Text(zone.detail).fontWeight(.semibold) }
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(.secondary, lineWidth: 1.5)
            }
        }
        .aspectRatio(layout.shape, contentMode: .fit)
        .frame(maxWidth: 440, maxHeight: 130)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }
}

/// Where on the display a zone is.
private struct ZoneIcon: View {
    static let width: CGFloat = 46

    let zone: WindowZone
    let shape: CGSize

    var body: some View {
        GeometryReader { proxy in
            let frame = zone.frame.rect(in: CGRect(origin: .zero, size: proxy.size))
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                RoundedRectangle(cornerRadius: 2.5).strokeBorder(.secondary, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2.5))
        }
        .aspectRatio(shape, contentMode: .fit)
        .frame(width: Self.width, height: 18)
        .accessibilityHidden(true)
    }
}

// MARK: - Shortcuts

/// Something a shortcut does, and the shortcuts that do it.
private struct WindowShortcutRow<Leading: View>: View {
    let command: WindowCommand
    let title: String
    var detail: String?
    let context: AppContext
    @ViewBuilder var icon: Leading

    /// Why the keys pressed last could not become the shortcut.
    @State private var refusal: String?

    var body: some View {
        let store = context.windows.shortcuts
        let shortcuts = store.shortcuts(for: command)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                icon
                Text(title)
                if let detail {
                    Text(detail).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                // Always one more than there are, to add one with, up to the limit.
                ForEach(0..<min(shortcuts.count + 1, WindowShortcutStore.limit), id: \.self) { index in
                    HotkeyRecorder(
                        combo: Binding(
                            get: { shortcuts.indices.contains(index) ? shortcuts[index] : nil },
                            set: {
                                refusal = nil
                                store.set($0, at: index, for: command)
                            }
                        ),
                        style: shortcuts.isEmpty ? .chip(adding: "Add Shortcut") : .chip(adding: nil),
                        refusal: { combo in
                            refusal = reason(against: combo, at: index)
                            return refusal
                        }
                    ) { isRecording in
                        if isRecording { refusal = nil }
                        context.preferences.isRecordingHotkey = isRecording
                    }
                }
            }
            if let problem = refusal ?? unavailability(of: shortcuts) {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func unavailability(of shortcuts: [KeyCombo]) -> String? {
        let unavailable = context.preferences.unavailableWindowShortcuts
        for combo in shortcuts {
            if let use = context.hotkeyUse(of: combo) { return "\(combo.symbols.joined()) \(use)." }
            if unavailable.contains(combo) { return "macOS did not accept \(combo.symbols.joined())." }
        }
        return nil
    }

    /// Why `combo` cannot be the shortcut at `index`, or nil if it can.
    private func reason(against combo: KeyCombo, at index: Int) -> String? {
        let keys = combo.symbols.joined()
        if let use = context.hotkeyUse(of: combo) { return "\(keys) \(use). Choose a different one." }
        let store = context.windows.shortcuts
        if let other = store.command(with: combo, conflictingWith: command) {
            return "\(keys) is already the shortcut of \(other.title)."
        }
        if let same = store.shortcuts(for: command).firstIndex(of: combo), same != index {
            return "\(title) already has this shortcut."
        }
        return nil
    }
}
