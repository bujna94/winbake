import Foundation
import ServiceManagement

/// Thin async wrapper over the NSXPCConnection to the privileged helper.
/// All privileged work funnels through here so the rest of the app
/// stays free of XPC boilerplate.
final class HelperClient {

    init() {}

    // MARK: SMAppService registration

    /// Register the helper's launchd daemon with the system. Safe to
    /// call repeatedly.
    ///
    /// On first run this triggers the Login Items pane — the user has
    /// to enable Winbake there before the helper can run.
    func register() throws {
        let service = SMAppService.daemon(
            plistName: WinbakeHelperConstants.daemonPlistName
        )
        try service.register()
    }

    var registrationStatus: SMAppService.Status {
        SMAppService.daemon(
            plistName: WinbakeHelperConstants.daemonPlistName
        ).status
    }

    // MARK: RPC

    /// Return the helper's reported version, or throw if it's unreachable.
    func helperVersion() async throws -> String {
        try await withProxy { proxy, continuation in
            proxy.helperVersion { version in
                continuation.resume(returning: version)
            }
        }
    }

    func prepareDisk(bsdName: String) async throws {
        try await withVoidProxy { proxy, continuation in
            proxy.prepareDisk(bsdName: bsdName) { ok, err in
                Self.resume(continuation, ok: ok, err: err)
            }
        }
    }

    /// Orchestrate the bake. The returned AsyncStream ends on either
    /// successful completion (a terminal `.done` event from the helper)
    /// or with an error. The caller is responsible for observing both.
    ///
    /// We vend an anonymous NSXPCListener so the helper can push
    /// progress callbacks at us directly — one bidirectional channel
    /// rather than the app polling.
    func bake(
        isoPath: String,
        bsdName: String,
        wimlibImagexPath: String,
        onProgress: @escaping (WinbakeProgressEvent) -> Void
    ) async throws {

        let listener = NSXPCListener.anonymous()
        let delegate = ProgressListenerDelegate(onProgress: onProgress)
        listener.delegate = delegate
        listener.resume()
        defer { listener.invalidate() }

        // Keep the delegate alive for the duration of the call.
        _ = delegate

        try await withVoidProxy { proxy, continuation in
            proxy.bake(
                isoPath: isoPath,
                bsdName: bsdName,
                wimlibImagexPath: wimlibImagexPath,
                progressEndpoint: listener.endpoint
            ) { ok, err in
                Self.resume(continuation, ok: ok, err: err)
            }
        }
    }

    func cancelCurrentOperation() async {
        _ = try? await withVoidProxy { proxy, continuation in
            proxy.cancelCurrentOperation {
                continuation.resume()
            }
        }
    }

    // MARK: Internals

    private static func resume(
        _ continuation: CheckedContinuation<Void, Error>,
        ok: Bool,
        err: String?
    ) {
        if ok {
            continuation.resume()
        } else {
            continuation.resume(
                throwing: FlashError.unknown(
                    underlying: NSError(
                        domain: "WinbakeHelper",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey:
                                    err ?? "Unknown helper error"]
                    )
                )
            )
        }
    }

    private func makeConnection() -> NSXPCConnection {
        let conn = NSXPCConnection(
            machServiceName: WinbakeHelperConstants.machServiceName,
            options: .privileged
        )
        conn.remoteObjectInterface = NSXPCInterface(
            with: WinbakeHelperProtocol.self
        )
        conn.resume()
        return conn
    }

    private func withProxy<T>(
        _ body: @escaping (
            _ proxy: WinbakeHelperProtocol,
            _ continuation: CheckedContinuation<T, Error>
        ) -> Void
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let conn = makeConnection()
            guard let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in
                continuation.resume(throwing: FlashError.helperUnavailable)
            }) as? WinbakeHelperProtocol else {
                continuation.resume(throwing: FlashError.helperUnavailable)
                return
            }
            body(proxy, continuation)
        }
    }

    private func withVoidProxy(
        _ body: @escaping (
            _ proxy: WinbakeHelperProtocol,
            _ continuation: CheckedContinuation<Void, Error>
        ) -> Void
    ) async throws {
        let _: Void = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            let conn = makeConnection()
            guard let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in
                continuation.resume(throwing: FlashError.helperUnavailable)
            }) as? WinbakeHelperProtocol else {
                continuation.resume(throwing: FlashError.helperUnavailable)
                return
            }
            body(proxy, continuation)
        }
    }
}

/// App-side Swift struct carrying a progress event from the helper.
struct WinbakeProgressEvent: Sendable, Equatable {
    let stageRaw: String
    let fractionComplete: Double
    let currentFile: String?
    let bytesPerSecond: Int64
    let etaSeconds: Int
    let message: String?
}

/// Bridges the incoming `WinbakeHelperProgressProtocol` callbacks from
/// the helper into a Swift closure. Each bake gets a fresh listener +
/// delegate so closures don't leak across calls.
private final class ProgressListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let onProgress: (WinbakeProgressEvent) -> Void

    init(onProgress: @escaping (WinbakeProgressEvent) -> Void) {
        self.onProgress = onProgress
    }

    func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection conn: NSXPCConnection
    ) -> Bool {
        conn.exportedInterface = NSXPCInterface(
            with: WinbakeHelperProgressProtocol.self
        )
        conn.exportedObject = ProgressReceiver(onProgress: onProgress)
        conn.resume()
        return true
    }
}

private final class ProgressReceiver: NSObject, WinbakeHelperProgressProtocol {
    private let onProgress: (WinbakeProgressEvent) -> Void
    init(onProgress: @escaping (WinbakeProgressEvent) -> Void) {
        self.onProgress = onProgress
    }
    func helperDidReportProgress(
        stageRaw: String,
        fractionComplete: Double,
        currentFile: String?,
        bytesPerSecond: Int64,
        etaSeconds: Int,
        message: String?
    ) {
        onProgress(WinbakeProgressEvent(
            stageRaw: stageRaw,
            fractionComplete: fractionComplete,
            currentFile: currentFile,
            bytesPerSecond: bytesPerSecond,
            etaSeconds: etaSeconds,
            message: message
        ))
    }
}
