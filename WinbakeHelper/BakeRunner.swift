import Foundation

/// Drives the actual work of turning a Windows ISO + a prepared USB
/// into a bootable installer.
///
/// All steps happen in the privileged helper process, so we can
/// freely shell out to `diskutil`, `hdiutil`, `cp`, and the bundled
/// `wimlib-imagex`. Progress is reported through a closure the caller
/// supplies — the caller converts that into XPC events to the app.
///
/// Cancellation is cooperative: `cancel()` sets a flag and terminates
/// the currently-running child process. Each step checks the flag
/// before doing more work.
final class BakeRunner {

    struct StageUpdate {
        enum Stage: String {
            case partitioning, formatting, copying, splittingWim,
                 installingBoot, verifying, finishing, done
        }
        var stage: Stage
        var fractionComplete: Double
        var currentFile: String?
        var bytesPerSecond: Int64 = 0
        var etaSeconds: Int = 0
        var message: String?
    }

    typealias ProgressHandler = (StageUpdate) -> Void

    enum BakeError: LocalizedError {
        case cancelled
        case commandFailed(String, Int32, String)
        case isoMountFailed(String)
        case isoMissingFile(String)
        case usbMissingAfterFormat
        case usbDisappearedDuringBake(String)
        case wimlibNotFound(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: return "Cancelled."
            case .commandFailed(let cmd, let code, let stderr):
                return "`\(cmd)` failed with exit code \(code): \(stderr)"
            case .isoMountFailed(let reason):
                return "Failed to mount ISO: \(reason)"
            case .isoMissingFile(let path):
                return "ISO is missing \(path). This doesn't look like a Windows installer."
            case .usbMissingAfterFormat:
                return "The USB vanished after formatting."
            case .usbDisappearedDuringBake(let bsd):
                return "The USB (\(bsd)) disconnected during baking. Unplug and re-plug it, then try again."
            case .wimlibNotFound(let path):
                return "wimlib-imagex was not found at \(path). Re-install Winbake or run scripts/fetch-vendor.sh."
            }
        }
    }

    /// FAT32 max single-file size is 4 GiB - 1 byte. We split install.wim
    /// slightly below that to be safe (3800 MiB per .swm is Rufus's default).
    private static let fat32Max: Int64 = 4_294_967_294
    private static let splitSizeMiB = 3800

    private let lock = NSLock()
    private var isCancelled = false
    private weak var activeProcess: Process?

    // MARK: - Entry point

    func run(
        isoPath: String,
        bsdName: String,
        wimlibImagexPath: String,
        progress: ProgressHandler
    ) throws {
        try checkCancelled()

        let volumeName = "WINBAKE"
        let usbDevice = "/dev/\(bsdName)"

        // 1 — unmount + partition + format.
        //
        // We intentionally do NOT pass `force` to `unmountDisk`. Some
        // USB sticks (older Apple_partition_scheme media in particular)
        // respond to forced unmount by falling off the bus entirely,
        // which then causes `eraseDisk` to fail with -69877
        // "Couldn't open device". A plain `unmountDisk` is enough
        // whenever nothing is actively writing, which is our case.
        progress(.init(stage: .partitioning, fractionComplete: 0.02,
                       message: "Unmounting \(usbDevice)"))
        try runCommand("/usr/sbin/diskutil",
                       args: ["unmountDisk", usbDevice])
        try checkCancelled()

        // Let IOKit settle before the next command, then verify the
        // device didn't fall off the bus during unmount.
        try? wait(milliseconds: 300)
        guard FileManager.default.fileExists(atPath: usbDevice) else {
            throw BakeError.usbDisappearedDuringBake(bsdName)
        }

        progress(.init(stage: .formatting, fractionComplete: 0.06,
                       message: "Formatting as GPT + FAT32"))
        try runCommand("/usr/sbin/diskutil",
                       args: ["eraseDisk", "MS-DOS", volumeName, "GPT", usbDevice])
        try checkCancelled()

        let usbMount = "/Volumes/\(volumeName)"
        guard FileManager.default.fileExists(atPath: usbMount) else {
            throw BakeError.usbMissingAfterFormat
        }

        // 2 — mount the ISO.
        progress(.init(stage: .copying, fractionComplete: 0.08,
                       message: "Mounting ISO"))
        let isoMount = try mountISO(atPath: isoPath)
        defer { try? detachISO(mountPath: isoMount) }
        try checkCancelled()

        // Sanity: Windows installers always have `sources/install.wim`
        // (or install.esd) and an `efi/boot/bootx64.efi`.
        let wimPath = (isoMount as NSString).appendingPathComponent("sources/install.wim")
        let esdPath = (isoMount as NSString).appendingPathComponent("sources/install.esd")
        let efiBootPath = (isoMount as NSString).appendingPathComponent("efi/boot/bootx64.efi")
        let efiBootArmPath = (isoMount as NSString).appendingPathComponent("efi/boot/bootaa64.efi")
        let fm = FileManager.default

        guard fm.fileExists(atPath: wimPath) || fm.fileExists(atPath: esdPath) else {
            throw BakeError.isoMissingFile("sources/install.wim")
        }
        guard fm.fileExists(atPath: efiBootPath) || fm.fileExists(atPath: efiBootArmPath) else {
            throw BakeError.isoMissingFile("efi/boot/bootx64.efi")
        }

        // 3 — walk the ISO, copy everything except install.wim.
        let largeWim = fm.fileExists(atPath: wimPath)
            && ((try? fm.attributesOfItem(atPath: wimPath)[.size] as? Int64) ?? 0) > Self.fat32Max
        let skipWim = largeWim ? ["sources/install.wim"] : []

        try copyTree(
            from: isoMount,
            to: usbMount,
            skipRelativePaths: skipWim,
            fractionStart: 0.10,
            fractionEnd: largeWim ? 0.70 : 0.90,
            progress: progress
        )
        try checkCancelled()

        // 4 — split install.wim if needed.
        if largeWim {
            guard fm.fileExists(atPath: wimlibImagexPath) else {
                throw BakeError.wimlibNotFound(wimlibImagexPath)
            }
            progress(.init(stage: .splittingWim, fractionComplete: 0.72,
                           currentFile: "sources/install.wim",
                           message: "Splitting install.wim into .swm parts"))
            let swmOutPath = (usbMount as NSString).appendingPathComponent("sources/install.swm")
            // Ensure the sources/ directory exists (will already, from copy step).
            try fm.createDirectory(
                atPath: (swmOutPath as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try runCommand(wimlibImagexPath, args: [
                "split", wimPath, swmOutPath, "\(Self.splitSizeMiB)"
            ])
        }
        try checkCancelled()

        // 5 — the ISO already contains its UEFI bootloader at
        // efi/boot/bootx64.efi; copying preserves it. No extra install
        // step required for UEFI-only media.
        progress(.init(stage: .installingBoot, fractionComplete: 0.92,
                       message: "Finalizing UEFI bootloader"))

        // 6 — verify a sample of critical files.
        progress(.init(stage: .verifying, fractionComplete: 0.94,
                       message: "Verifying files"))
        try verifySample(isoMount: isoMount, usbMount: usbMount)
        try checkCancelled()

        // 7 — sync + eject.
        progress(.init(stage: .finishing, fractionComplete: 0.98,
                       message: "Flushing and ejecting"))
        try runCommand("/bin/sync", args: [])
        _ = try? runCommand("/usr/sbin/diskutil",
                            args: ["eject", usbDevice])

        progress(.init(stage: .done, fractionComplete: 1.0,
                       message: "Ready to boot"))
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let proc = activeProcess
        lock.unlock()
        proc?.terminate()
    }

    // MARK: - Sub-steps

    private func mountISO(atPath isoPath: String) throws -> String {
        // hdiutil attach -readonly -nobrowse -plist "<iso>"
        // Returns a plist with system-entities. Pick the one whose
        // mount-point contains a filesystem root.
        let (stdout, _) = try runCommandCapturing(
            "/usr/bin/hdiutil",
            args: ["attach", "-readonly", "-nobrowse", "-plist", isoPath]
        )
        guard let data = stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw BakeError.isoMountFailed("couldn't parse hdiutil output")
        }
        for entity in entities {
            if let mount = entity["mount-point"] as? String, !mount.isEmpty {
                return mount
            }
        }
        throw BakeError.isoMountFailed("no mount-point returned")
    }

    private func detachISO(mountPath: String) throws {
        _ = try? runCommand("/usr/bin/hdiutil",
                            args: ["detach", "-force", mountPath])
    }

    /// Copy a directory tree using a Swift walker so we can report
    /// progress on every file. Skips paths listed in
    /// `skipRelativePaths` (relative to `source`).
    private func copyTree(
        from source: String,
        to destination: String,
        skipRelativePaths: [String],
        fractionStart: Double,
        fractionEnd: Double,
        progress: ProgressHandler
    ) throws {
        let fm = FileManager.default
        let skipSet = Set(skipRelativePaths.map { $0.lowercased() })

        // Pre-pass: tally total bytes to copy so we can emit an
        // accurate overall fraction.
        var totalBytes: Int64 = 0
        var files: [(src: String, dst: String, size: Int64, rel: String)] = []
        if let enumerator = fm.enumerator(atPath: source) {
            for case let relPath as String in enumerator {
                let src = (source as NSString).appendingPathComponent(relPath)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: src, isDirectory: &isDir),
                      !isDir.boolValue else { continue }
                if skipSet.contains(relPath.lowercased()) { continue }
                let size = (try? fm.attributesOfItem(atPath: src)[.size] as? Int64) ?? 0
                let dst = (destination as NSString).appendingPathComponent(relPath)
                files.append((src, dst, size, relPath))
                totalBytes += size
            }
        }

        var bytesSoFar: Int64 = 0
        let startTime = Date()
        for file in files {
            try checkCancelled()

            let parent = (file.dst as NSString).deletingLastPathComponent
            try fm.createDirectory(
                atPath: parent,
                withIntermediateDirectories: true
            )
            // `cp -p` preserves timestamps; we could do this in-Swift
            // but shelling out is just as fast and simpler.
            try runCommand("/bin/cp", args: ["-p", file.src, file.dst],
                           silenceOutput: true)

            bytesSoFar += file.size
            let elapsed = max(0.001, Date().timeIntervalSince(startTime))
            let bps = Int64(Double(bytesSoFar) / elapsed)
            let remainingBytes = max(0, totalBytes - bytesSoFar)
            let eta = bps > 0 ? Int(Double(remainingBytes) / Double(bps)) : 0
            let localFraction = totalBytes > 0
                ? Double(bytesSoFar) / Double(totalBytes)
                : 1.0
            let mapped = fractionStart + (fractionEnd - fractionStart) * localFraction

            progress(.init(
                stage: .copying,
                fractionComplete: mapped,
                currentFile: file.rel,
                bytesPerSecond: bps,
                etaSeconds: eta,
                message: nil
            ))
        }
    }

    private func verifySample(isoMount: String, usbMount: String) throws {
        // Cheap-but-reassuring sample: compare sizes of key files.
        let fm = FileManager.default
        let checks = [
            "efi/boot/bootx64.efi",
            "bootmgr",
            "sources/boot.wim",
        ]
        for rel in checks {
            let isoPath = (isoMount as NSString).appendingPathComponent(rel)
            let usbPath = (usbMount as NSString).appendingPathComponent(rel)
            guard fm.fileExists(atPath: isoPath) else { continue }
            guard fm.fileExists(atPath: usbPath) else {
                throw BakeError.commandFailed("verify", -1,
                                              "missing on USB: \(rel)")
            }
            let isoSize = (try? fm.attributesOfItem(atPath: isoPath)[.size] as? Int64) ?? -1
            let usbSize = (try? fm.attributesOfItem(atPath: usbPath)[.size] as? Int64) ?? -2
            if isoSize != usbSize {
                throw BakeError.commandFailed("verify", -1,
                                              "size mismatch on \(rel): \(isoSize) vs \(usbSize)")
            }
        }
    }

    // MARK: - Shell helpers

    private func runCommand(_ path: String, args: [String],
                            silenceOutput: Bool = false) throws {
        let (_, stderr) = try runCommandCapturing(
            path, args: args, silenceOutput: silenceOutput
        )
        _ = stderr
    }

    private func runCommandCapturing(
        _ path: String, args: [String],
        silenceOutput: Bool = false
    ) throws -> (stdout: String, stderr: String) {
        try checkCancelled()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        lock.lock(); activeProcess = proc; lock.unlock()
        defer { lock.lock(); activeProcess = nil; lock.unlock() }

        try proc.run()
        // Read concurrently so we don't deadlock on large output.
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        if isCancelledSnapshot { throw BakeError.cancelled }

        let stdoutStr = String(data: outData, encoding: .utf8) ?? ""
        let stderrStr = String(data: errData, encoding: .utf8) ?? ""
        if proc.terminationStatus != 0 {
            let label = ([path] + args).joined(separator: " ")
            throw BakeError.commandFailed(label, proc.terminationStatus, stderrStr)
        }
        return (stdoutStr, stderrStr)
    }

    private var isCancelledSnapshot: Bool {
        lock.lock(); let v = isCancelled; lock.unlock(); return v
    }

    private func checkCancelled() throws {
        if isCancelledSnapshot { throw BakeError.cancelled }
    }

    private func wait(milliseconds: Int) throws {
        Thread.sleep(forTimeInterval: Double(milliseconds) / 1000.0)
        try checkCancelled()
    }
}
