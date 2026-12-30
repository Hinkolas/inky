import AppKit
import InkyCore
import Observation
import SwiftUI

/// Shows where a window goes when it is let go: the zone that is picked. It
/// takes no clicks and no keys.
final class ZoneOverlay {
    private let model = ZoneOverlayModel()
    private var panel: NSPanel?

    func show(on display: WindowDisplay, picked zone: WindowZone, gap: CGFloat) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let frame = WindowManager.flipped(display.frame)
        let isNew = !panel.isVisible || panel.frame != frame || !model.isShown
        if panel.frame != frame { panel.setFrame(frame, display: false) }

        let area = display.area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let motion = Motion.current
        // On another display the zone is there, and does not fly in from
        // where it was on the last one.
        var transaction = Transaction(animation: isNew ? nil : motion.zone)
        transaction.disablesAnimations = isNew
        withTransaction(transaction) {
            model.zone = zone
            model.picked = zone.frame.rect(in: area, gap: gap)
        }
        panel.orderFrontRegardless()
        withAnimation(motion.quick) { model.isShown = true }
    }

    func hide() {
        guard let panel, model.isShown else { return }
        let motion = Motion.current
        guard motion.level != .off else {
            model.isShown = false
            panel.orderOut(nil)
            return
        }
        withAnimation(motion.exit) {
            model.isShown = false
        } completion: { [model] in
            // Another window may be dragged by now.
            if !model.isShown { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        // Over the windows, under the menu bar and Inky's own panels.
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: ZoneOverlayView(model: model))
        // The panel is as large as the display, whatever is in it.
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        return panel
    }
}

@Observable
final class ZoneOverlayModel {
    var zone: WindowZone?
    /// Where the zone is, from the top left of the display.
    var picked = CGRect.zero
    var isShown = false
}

struct ZoneOverlayView: View {
    let model: ZoneOverlayModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape
                .fill(Theme.accent.opacity(0.3))
                .strokeBorder(Theme.accent, lineWidth: 3)
                .overlay(alignment: .bottom) {
                    if let zone = model.zone {
                        Text(zone.detail)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .contentTransition(.opacity)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(Theme.accent, in: Capsule())
                            .padding(.bottom, 26)
                    }
                }
                // Clear of the edges, and of a neighbor's outline.
                .frame(width: max(0, model.picked.width - 8), height: max(0, model.picked.height - 8))
                .offset(x: model.picked.minX + 4, y: model.picked.minY + 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(model.isShown ? 1 : 0)
        .accessibilityHidden(true)
    }
}

/// The lines between the columns or rows of a layout.
nonisolated struct ZoneLines: Shape {
    let layout: WindowLayout
    let area: CGRect

    func path(in rect: CGRect) -> Path {
        Path { path in
            for index in 1..<max(layout.cellCount, 1) {
                let fraction = CGFloat(index) / CGFloat(layout.cellCount)
                switch layout.division {
                case .columns:
                    let x = area.minX + area.width * fraction
                    path.move(to: CGPoint(x: x, y: area.minY))
                    path.addLine(to: CGPoint(x: x, y: area.maxY))
                case .rows:
                    let y = area.minY + area.height * fraction
                    path.move(to: CGPoint(x: area.minX, y: y))
                    path.addLine(to: CGPoint(x: area.maxX, y: y))
                }
            }
        }
    }
}
