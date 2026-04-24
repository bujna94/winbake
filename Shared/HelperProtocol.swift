import Foundation

/// XPC protocol spoken between the main app and the privileged helper.
///
/// This file is compiled into *both* targets — the app uses it to build
/// an `NSXPCInterface`, the helper uses it to vend its implementation.
/// Keep the signatures stable; XPC is Objective-C bridged so all types
/// must be representable (no associated-value enums, no structs without
/// NSSecureCoding bridges).
@objc public protocol WinbakeHelperProtocol {

    /// Health check. Returns the helper's bundle version.
    func helperVersion(reply: @escaping (String) -> Void)

    /// Create a GPT layout and format the single FAT32 partition.
    /// `bsdName` is the device BSD name, e.g. "disk4".
    func prepareDisk(
        bsdName: String,
        reply: @escaping (_ success: Bool, _ errorMessage: String?) -> Void
    )

    /// Run the full bake pipeline for an ISO onto a previously-prepared
    /// disk. The helper mounts the ISO read-only, walks its contents,
    /// splits install.wim with a bundled wimlib if it exceeds 4 GB, and
    /// leaves a UEFI-bootable Windows installer.
    ///
    /// `isoPath` is the absolute POSIX path to the ISO the user picked.
    /// The helper runs as root so it can read it regardless of the
    /// app's sandbox state.
    ///
    /// Progress is reported back to the app over `progressEndpoint`:
    /// the app vends an anonymous listener and passes its endpoint, and
    /// the helper connects to it and pushes events via
    /// `WinbakeHelperProgressProtocol`.
    ///
    /// `wimlibImagexPath` is the absolute path to the wimlib-imagex
    /// binary embedded in the app bundle. The helper can't locate it
    /// on its own because it's running under launchd and doesn't
    /// necessarily know which app bundle registered it.
    func bake(
        isoPath: String,
        bsdName: String,
        wimlibImagexPath: String,
        progressEndpoint: NSXPCListenerEndpoint,
        reply: @escaping (_ success: Bool, _ errorMessage: String?) -> Void
    )

    /// Cancel whatever the helper is currently doing. Safe to call at
    /// any time. The helper unwinds to a consistent on-disk state
    /// before replying.
    func cancelCurrentOperation(reply: @escaping () -> Void)
}

/// Separate listener on the *app* side that the helper calls back into
/// with progress events. Kept small and Obj-C-friendly so it bridges
/// cleanly through the NSXPCConnection pair.
@objc public protocol WinbakeHelperProgressProtocol {
    func helperDidReportProgress(
        stageRaw: String,
        fractionComplete: Double,
        currentFile: String?,
        bytesPerSecond: Int64,
        etaSeconds: Int,
        message: String?
    )
}

/// Constants shared between the two targets.
public enum WinbakeHelperConstants {
    public static let machServiceName = "com.winbake.Winbake.Helper"
    public static let daemonPlistName = "com.winbake.Winbake.Helper.plist"
}
