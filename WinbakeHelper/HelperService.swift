import Foundation

/// Vends the XPC-facing surface of the helper. Delegates the real work
/// to `BakeRunner`; this file is just the bridge between the XPC wire
/// protocol and that runner.
final class HelperService: NSObject, WinbakeHelperProtocol {

    private let runnerLock = NSLock()
    private var runner: BakeRunner?

    func helperVersion(reply: @escaping (String) -> Void) {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "0.1.0"
        reply(version)
    }

    func prepareDisk(
        bsdName: String,
        reply: @escaping (Bool, String?) -> Void
    ) {
        // `bake(...)` does partitioning as its first step, so
        // prepareDisk stays a no-op for the v0.1 pipeline. If callers
        // need a separate partition-only call later we'll wire it up
        // without changing the protocol.
        reply(true, nil)
    }

    func bake(
        isoPath: String,
        bsdName: String,
        wimlibImagexPath: String,
        progressEndpoint: NSXPCListenerEndpoint,
        reply: @escaping (Bool, String?) -> Void
    ) {
        // Establish the callback connection to the app. We own it for
        // the duration of this operation; if it drops we still keep
        // baking but stop emitting progress.
        let progressConn = NSXPCConnection(listenerEndpoint: progressEndpoint)
        progressConn.remoteObjectInterface = NSXPCInterface(
            with: WinbakeHelperProgressProtocol.self
        )
        progressConn.resume()

        let progressProxy = progressConn.remoteObjectProxyWithErrorHandler { _ in
            // Ignore — we'll just stop getting progress events.
        } as? WinbakeHelperProgressProtocol

        let runner = BakeRunner()
        runnerLock.lock(); self.runner = runner; runnerLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                self?.runnerLock.lock()
                self?.runner = nil
                self?.runnerLock.unlock()
                progressConn.invalidate()
            }

            do {
                try runner.run(
                    isoPath: isoPath,
                    bsdName: bsdName,
                    wimlibImagexPath: wimlibImagexPath,
                    progress: { update in
                        progressProxy?.helperDidReportProgress(
                            stageRaw: update.stage.rawValue,
                            fractionComplete: update.fractionComplete,
                            currentFile: update.currentFile,
                            bytesPerSecond: update.bytesPerSecond,
                            etaSeconds: update.etaSeconds,
                            message: update.message
                        )
                    }
                )
                reply(true, nil)
            } catch {
                reply(false, error.localizedDescription)
            }
        }
    }

    func cancelCurrentOperation(reply: @escaping () -> Void) {
        runnerLock.lock(); let r = runner; runnerLock.unlock()
        r?.cancel()
        reply()
    }
}
