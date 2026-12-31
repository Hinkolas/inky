import AppKit

/// What Inky has Finder do.
///
/// Finder answers once it is done, which can take as long as the user needs
/// for whatever macOS and Finder ask, or as long as a large Trash takes to
/// empty. The wait is on a thread of its own: on the main thread Inky would
/// be frozen, with the launcher in front of the very question. AppleScript
/// runs on the main thread only, so these are the events it would send.
enum Finder {
    /// Moves the files to the Trash. One request for all of them, so Finder
    /// asks for a password once.
    static func delete(_ paths: [String]) async throws {
        try await send { deleteEvent(paths) }
    }

    /// Empties the Trash, without asking.
    static func emptyTrash() async throws {
        try await send { emptyTrashEvent() }
    }

    // MARK: - Events

    /// `tell application "Finder" to delete`
    static func deleteEvent(_ paths: [String]) -> NSAppleEventDescriptor {
        let files = NSAppleEventDescriptor.list()
        for path in paths {
            // Zero adds it at the end.
            files.insert(NSAppleEventDescriptor(fileURL: URL(fileURLWithPath: path)), at: 0)
        }
        let event = event(AEEventClass(kAECoreSuite), AEEventID(kAEDelete))
        event.setParam(files, forKeyword: keyDirectObject)
        return event
    }

    /// `tell application "Finder" to empty`
    static func emptyTrashEvent() -> NSAppleEventDescriptor {
        // "fndr" and "empt" in Finder's scripting dictionary. Swift has no
        // names for them.
        event(0x666E_6472, 0x656D_7074)
    }

    private static func event(_ eventClass: AEEventClass, _ id: AEEventID) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: eventClass,
            eventID: id,
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
    }

    // MARK: - Sending

    private static func send(_ event: @escaping @Sendable () -> NSAppleEventDescriptor) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    do {
                        let reply = try event().sendEvent(
                            options: [.waitForReply, .canInteract, .canSwitchLayer], timeout: 600
                        )
                        try check(reply)
                    } catch let error as NSError where error.domain == NSOSStatusErrorDomain {
                        if let failure = failure(error.code, nil) { throw failure }
                    }
                })
            }
        }
    }

    /// Throws what Finder says went wrong.
    static func check(_ reply: NSAppleEventDescriptor) throws {
        let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
        let message = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue
        if code != 0, let failure = failure(Int(code), message) { throw failure }
    }

    /// Nil for what is not worth an error: the user canceled, or Finder is
    /// still at it after all this time.
    static func failure(_ code: Int, _ message: String?) -> InkyError? {
        switch code {
        case userCanceledErr, errAETimeout: nil
        case errAEEventNotPermitted:
            InkyError("Inky may not control Finder. Allow it in System Settings → Privacy & Security → Automation.")
        default: InkyError(message ?? "Finder could not do it (error \(code))")
        }
    }
}
