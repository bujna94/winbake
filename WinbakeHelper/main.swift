import Foundation

/// Entry point for the privileged helper. Runs as a launchd daemon under
/// root via SMAppService. Listens on the mach service
/// `com.winbake.Winbake.Helper` and vends `WinbakeHelperProtocol`.
///
/// For now all privileged operations are stubs — we're building the
/// wiring end-to-end so the app can be signed, notarized, and launched.
/// The real partitioning / wim-splitting / bootloader work lands in
/// follow-up changes in `HelperService`.

final class HelperDelegate: NSObject, NSXPCListenerDelegate {

    func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection conn: NSXPCConnection
    ) -> Bool {
        // Verify the caller is a Winbake build signed by the same team.
        // Without this any local process could drive privileged disk
        // operations — the single most important check in the helper.
        guard ConnectionValidator.isCallerAuthorized(conn) else {
            return false
        }

        conn.exportedInterface = NSXPCInterface(with: WinbakeHelperProtocol.self)
        conn.exportedObject = HelperService()
        conn.invalidationHandler = { /* no-op for now */ }
        conn.interruptionHandler = { /* no-op for now */ }
        conn.resume()
        return true
    }
}

// Create and start the listener. `NSXPCListener(machServiceName:)` picks
// up the socket launchd already opened for us when it launched this
// daemon, so there's nothing to configure beyond the name.
let delegate = HelperDelegate()
let listener = NSXPCListener(
    machServiceName: WinbakeHelperConstants.machServiceName
)
listener.delegate = delegate
listener.resume()

// Park the thread forever; launchd keeps us alive.
RunLoop.current.run()
