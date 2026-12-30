import ApplicationServices
import Foundation

/// Whether macOS lets Inky move the windows of other applications.
///
/// Since macOS 27.3 the user can allow an application to control single
/// applications, or all of them. `AXIsProcessTrusted` answers yes to both,
/// so what is asked here says which.
public enum WindowAccess: Sendable {
    case none
    /// Some applications, or perhaps none yet.
    case someApplications
    case allApplications

    public static var current: WindowAccess {
        guard AXIsProcessTrusted() else { return .none }
        guard let names else { return .allApplications }
        return check(names.allApplications, names, prompts: false) ? .allApplications : .someApplications
    }

    /// Whether the windows of the application `bundleID` can be moved. macOS
    /// has the last word when it is tried.
    public static func covers(_ bundleID: String?) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let names else { return true }
        if check(names.allApplications, names, prompts: false) { return true }
        return bundleID.map { check($0 as CFString, names, prompts: false) } ?? false
    }

    /// Has macOS ask the user to allow Inky to control all applications.
    /// Windows can be anyone's, so that is what moving them takes.
    public static func request() {
        if let names {
            _ = check(names.allApplications, names, prompts: true)
        } else {
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private static var promptKey: CFString { "AXTrustedCheckOptionPrompt" as CFString }

    /// The option macOS 27.3 added, and its value for all applications.
    private struct Names: @unchecked Sendable {
        var target: CFString
        var allApplications: CFString
    }

    /// Looked up by name: Inky is built with SDKs that do not have them, and
    /// runs where macOS does not. Nil before macOS 27.3.
    private static let names: Names? = {
        func constant(_ name: String) -> CFString? {
            // RTLD_DEFAULT: ApplicationServices is loaded already.
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return symbol.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue()
        }
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = constant("kAXTrustedCheckTargetAllApplications")
        else { return nil }
        return Names(target: target, allApplications: all)
    }()

    private static func check(_ target: CFString, _ names: Names, prompts: Bool) -> Bool {
        AXIsProcessTrustedWithOptions([names.target: target, promptKey: prompts] as CFDictionary)
    }
}
