import Foundation
import ServiceManagement
import os.log

/// Orchestrates the full bake pipeline. The app side of the helper
/// conversation lives here — `HelperClient` does the XPC, we do the
/// product-facing stream and error mapping.
protocol FlashService: AnyObject {

    /// Begin baking. Returns when the helper's reply callback fires
    /// (success or failure). Progress events arrive on `progressStream`
    /// during the call.
    func bake(iso: URL, to disk: RemovableDisk) async throws

    /// Live progress stream. One stream per `FlashService` instance;
    /// consumers subscribe once at the top of the flow.
    var progressStream: AsyncStream<FlashProgress> { get }

    /// Request cancellation; safe from any thread.
    func cancel()
}

/// Default implementation. Ensures the helper daemon is registered,
/// then invokes `helperClient.bake(...)` and fans progress events back
/// onto `progressStream` as `FlashProgress` values for the UI.
final class DefaultFlashService: FlashService {

    init(helper: HelperClient = HelperClient()) {
        self.helper = helper
        let (stream, continuation) = AsyncStream<FlashProgress>.makeStream()
        self.progressStream = stream
        self.continuation = continuation
    }

    let progressStream: AsyncStream<FlashProgress>
    private let continuation: AsyncStream<FlashProgress>.Continuation
    private let helper: HelperClient
    private var bakeTask: Task<Void, Error>?

    func bake(iso: URL, to disk: RemovableDisk) async throws {
        bakeTask?.cancel()

        try await ensureHelperRegistered()

        let wimlibPath = try Self.resolveBundledWimlibPath()
        let isoPath = iso.path
        let bsdName = disk.id

        // Reset state.
        continuation.yield(.zero)

        let task = Task { [helper, continuation] in
            try await helper.bake(
                isoPath: isoPath,
                bsdName: bsdName,
                wimlibImagexPath: wimlibPath,
                onProgress: { event in
                    let stage = FlashProgress.Stage(rawValue: event.stageRaw)
                        ?? .copying
                    continuation.yield(FlashProgress(
                        stage: stage,
                        fractionComplete: event.fractionComplete,
                        currentFile: event.currentFile,
                        bytesPerSecond: event.bytesPerSecond > 0
                            ? event.bytesPerSecond
                            : nil,
                        etaSeconds: event.etaSeconds > 0
                            ? event.etaSeconds
                            : nil,
                        message: event.message
                    ))
                }
            )
        }
        bakeTask = task
        try await task.value
    }

    func cancel() {
        bakeTask?.cancel()
        Task { await helper.cancelCurrentOperation() }
    }

    // MARK: - Helpers

    private static let log = OSLog(
        subsystem: "com.winbake.Winbake",
        category: "FlashService"
    )

    private func ensureHelperRegistered() async throws {
        let service = SMAppService.daemon(
            plistName: WinbakeHelperConstants.daemonPlistName
        )

        os_log(.info, log: Self.log,
               "SMAppService status on entry: %{public}@",
               String(describing: service.status))

        // Health-check with a short timeout. If the helper is reachable
        // we can skip all the registration dance. If it hangs for more
        // than ~1.5 s, something is wrong — almost always a stale BTM
        // UUID pointing at a moved bundle (DerivedData was wiped,
        // or the app was rebuilt to a different path). Recover by
        // unregistering + re-registering so BTM re-resolves the
        // current path.
        if service.status == .enabled,
           await helperIsReachable(timeout: 1.5) {
            return
        }

        if service.status == .enabled {
            os_log(.info, log: Self.log,
                   "SMAppService .enabled but helper unreachable — resetting registration to refresh BTM bundle path")
            do {
                try await service.unregister()
                os_log(.info, log: Self.log, "unregister() ok")
            } catch {
                let ns = error as NSError
                os_log(.info, log: Self.log,
                       "unregister() threw (may be benign): %{public}@ (%{public}d)",
                       ns.domain, ns.code)
            }
        }

        // register() can throw when the BTM entry already exists — in
        // which case BTM's own log shows `disposition=[enabled,allowed,notified]`
        // and we're actually fine. Check the status rather than
        // treating the throw as terminal.
        do {
            try service.register()
            os_log(.info, log: Self.log, "register() ok")
        } catch {
            let ns = error as NSError
            os_log(.info, log: Self.log,
                   "register() threw (will check status anyway): %{public}@ (%{public}d)",
                   ns.domain, ns.code)
        }

        // Give launchd a moment to finish re-plumbing the new BTM entry
        // before we start probing. Without this, the next XPC call can
        // race the daemon's first spawn and see a stale "spawn scheduled"
        // state again.
        try? await Task.sleep(nanoseconds: 400_000_000)

        os_log(.info, log: Self.log,
               "SMAppService status after register: %{public}@",
               String(describing: service.status))

        switch service.status {
        case .enabled:
            return
        case .requiresApproval:
            throw FlashError.helperAuthorizationDenied
        case .notRegistered, .notFound:
            throw FlashError.helperAuthorizationDenied
        @unknown default:
            throw FlashError.helperUnavailable
        }
    }

    /// Open a one-shot XPC connection, ask the helper for its version,
    /// and hard-timeout the whole thing. Used to detect "registered
    /// but can't actually spawn" — the state launchd gets into when
    /// the daemon's binary was missing at an earlier spawn attempt
    /// and launchd is now throttling its respawn indefinitely.
    ///
    /// We use a lock + single-resume continuation instead of a
    /// TaskGroup race because `withTaskGroup` doesn't return until
    /// all child tasks finish, and a hung XPC continuation never
    /// finishes — so `cancelAll()` alone won't unblock us.
    private func helperIsReachable(timeout seconds: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var done = false
            func finish(_ value: Bool) {
                lock.lock(); defer { lock.unlock() }
                if done { return }
                done = true
                continuation.resume(returning: value)
            }

            let conn = NSXPCConnection(
                machServiceName: WinbakeHelperConstants.machServiceName,
                options: .privileged
            )
            conn.remoteObjectInterface = NSXPCInterface(with: WinbakeHelperProtocol.self)
            conn.invalidationHandler = { finish(false) }
            conn.resume()

            guard let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in
                finish(false)
            }) as? WinbakeHelperProtocol else {
                finish(false)
                conn.invalidate()
                return
            }

            proxy.helperVersion { _ in
                finish(true)
            }

            // Hard timeout — kills the connection if nothing responds.
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                conn.invalidate()
                finish(false)
            }
        }
    }

    /// `wimlib-imagex` is bundled at
    /// `Winbake.app/Contents/Resources/Vendor/wimlib-imagex`. Run
    /// `scripts/fetch-vendor.sh` to populate it before a release build.
    static func resolveBundledWimlibPath() throws -> String {
        if let url = Bundle.main.url(
            forResource: "wimlib-imagex",
            withExtension: nil,
            subdirectory: "Vendor"
        ), FileManager.default.isExecutableFile(atPath: url.path) {
            return url.path
        }

        // Dev fallback: if the user has wimlib installed via Homebrew
        // locally, use that. Production bundles must ship the vendor
        // binary; this is only a convenience for `xcodebuild run`.
        for candidate in [
            "/opt/homebrew/bin/wimlib-imagex",
            "/usr/local/bin/wimlib-imagex",
        ] {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        throw FlashError.unknown(
            underlying: NSError(
                domain: "Winbake",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey:
                            "wimlib-imagex not bundled. Run scripts/fetch-vendor.sh or install via `brew install wimlib` for Debug."]
            )
        )
    }
}
