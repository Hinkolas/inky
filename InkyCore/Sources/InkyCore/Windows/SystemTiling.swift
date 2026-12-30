import Foundation

/// macOS's own way of putting windows into place, which offers to resize one
/// that is dragged to an edge of the screen.
public enum SystemTiling {
    /// Whether dragging a window to an edge, or to the menu bar, makes macOS
    /// resize it. Inky can only look: it is the user's setting.
    public static var reactsToEdges: Bool {
        let domain = "com.apple.WindowManager" as CFString
        // Changed in System Settings while Inky runs.
        CFPreferencesAppSynchronize(domain)
        return reactsToEdges { CFPreferencesCopyAppValue($0 as CFString, domain) }
    }

    /// Both are on until the user turns them off, and not written down before.
    static func reactsToEdges(reading value: (String) -> Any?) -> Bool {
        ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"].contains { value($0) as? Bool ?? true }
    }
}
