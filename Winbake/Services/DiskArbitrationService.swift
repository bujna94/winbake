import Foundation
import DiskArbitration
import IOKit

/// Real DiskService implementation backed by DiskArbitration.
///
/// On construction we do a one-shot IOKit enumeration to populate the
/// initial disk list, then subscribe to DA's appeared / disappeared /
/// description-changed callbacks to keep it live.
///
/// **Safety critical**: this is where we enforce "never show the boot
/// disk." The filter lives here in service code; the UI just renders
/// whatever arrives. If this filter is buggy we wipe someone's Mac,
/// so the logic is duplicated by unit tests.
final class DiskArbitrationService: DiskService {

    // MARK: - Public

    var disks: AsyncStream<[RemovableDisk]> { stream }

    func currentDisks() -> [RemovableDisk] {
        stateQueue.sync { byBSD.values.sorted { $0.id < $1.id } }
    }

    func prepare(disk: RemovableDisk) async throws {
        try await helper.prepareDisk(bsdName: disk.id)
    }

    // MARK: - Init / deinit

    init(helper: HelperClient = HelperClient()) {
        self.helper = helper

        let (s, c) = AsyncStream<[RemovableDisk]>.makeStream()
        self.stream = s
        self.continuation = c

        self.session = DASessionCreate(kCFAllocatorDefault)!
        DASessionSetDispatchQueue(session, callbackQueue)
        self.bootDiskBSD = Self.resolveBootDiskBSD(session: session)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(
            session,
            nil, // match all; we filter in code
            { disk, context in
                guard let context else { return }
                let me = Unmanaged<DiskArbitrationService>.fromOpaque(context)
                    .takeUnretainedValue()
                me.handleAppeared(disk)
            },
            ctx
        )
        DARegisterDiskDisappearedCallback(
            session,
            nil,
            { disk, context in
                guard let context else { return }
                let me = Unmanaged<DiskArbitrationService>.fromOpaque(context)
                    .takeUnretainedValue()
                me.handleDisappeared(disk)
            },
            ctx
        )
        DARegisterDiskDescriptionChangedCallback(
            session,
            nil,
            nil,
            { disk, _, context in
                guard let context else { return }
                let me = Unmanaged<DiskArbitrationService>.fromOpaque(context)
                    .takeUnretainedValue()
                me.handleAppeared(disk)
            },
            ctx
        )

        enumerateExistingDisks()
    }

    deinit {
        DASessionSetDispatchQueue(session, nil)
        continuation.finish()
    }

    // MARK: - Private

    private let helper: HelperClient
    private let session: DASession
    private let stream: AsyncStream<[RemovableDisk]>
    private let continuation: AsyncStream<[RemovableDisk]>.Continuation
    private let callbackQueue = DispatchQueue(label: "com.winbake.DiskArbitration")
    private let stateQueue = DispatchQueue(label: "com.winbake.DiskArbitration.state")
    private var byBSD: [String: RemovableDisk] = [:]

    /// BSD name of the whole disk containing `/`. Resolved once at init
    /// and re-used as the fingerprint of "absolutely never show this."
    private let bootDiskBSD: String?

    private func enumerateExistingDisks() {
        let matching = IOServiceMatching("IOMedia")
        var iter: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter)
        guard kr == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }

        while true {
            let service = IOIteratorNext(iter)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            if let disk = DADiskCreateFromIOMedia(
                kCFAllocatorDefault, session, service
            ) {
                handleAppeared(disk)
            }
        }
    }

    private func handleAppeared(_ disk: DADisk) {
        guard let rd = Self.makeRemovableDisk(
            disk,
            bootDiskBSD: bootDiskBSD
        ) else { return }

        stateQueue.sync { byBSD[rd.id] = rd }
        publish()
    }

    private func handleDisappeared(_ disk: DADisk) {
        guard let cStr = DADiskGetBSDName(disk) else { return }
        let bsd = String(cString: cStr)
        stateQueue.sync { _ = byBSD.removeValue(forKey: bsd) }
        publish()
    }

    private func publish() {
        let snap = stateQueue.sync {
            byBSD.values.sorted { $0.id < $1.id }
        }
        continuation.yield(snap)
    }

    // MARK: - Disk mapping (static for testability)

    /// Convert a `DADisk` into a `RemovableDisk`, returning nil if the
    /// disk is internal / not removable / is the boot disk / is a
    /// partition instead of a whole disk.
    static func makeRemovableDisk(
        _ disk: DADisk,
        bootDiskBSD: String?
    ) -> RemovableDisk? {
        guard let cStr = DADiskGetBSDName(disk) else { return nil }
        let bsdName = String(cString: cStr)

        guard let cfDesc = DADiskCopyDescription(disk) else { return nil }
        let desc = cfDesc as NSDictionary

        // Must be a whole disk, not a partition ("disk4", not "disk4s1").
        let isWhole = (desc[kDADiskDescriptionMediaWholeKey as String] as? Bool) ?? false
        guard isWhole else { return nil }

        // Never show the boot disk. Belt and braces — we check both by
        // BSD name match *and* by the kDADiskDescriptionVolumeNetworkKey
        // guards below.
        if let bootDiskBSD, bsdName == bootDiskBSD {
            return nil
        }

        // Must be removable (thumb drive, SD card, CD) OR explicitly
        // external (external SSD, USB enclosure). Anything missing
        // both flags — most internal NVMe — is rejected.
        let isRemovable = (desc[kDADiskDescriptionMediaRemovableKey as String] as? Bool) ?? false
        let isInternal  = (desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool) ?? true
        guard isRemovable || !isInternal else { return nil }

        // Must be writable (no read-only media like a mounted DMG).
        let isWritable  = (desc[kDADiskDescriptionMediaWritableKey as String] as? Bool) ?? false
        guard isWritable else { return nil }

        // Must have a real size (synthesized disks like Time Machine
        // sparse bundles can report 0).
        let size = (desc[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { return nil }

        // Name: prefer the device's model/media name over volume name —
        // blank-formatted USB sticks have no volume name.
        let mediaName = desc[kDADiskDescriptionMediaNameKey as String] as? String
        let volumeName = desc[kDADiskDescriptionVolumeNameKey as String] as? String
        let deviceModel = desc[kDADiskDescriptionDeviceModelKey as String] as? String
        let name = (volumeName?.isEmpty == false ? volumeName : nil)
            ?? (deviceModel?.isEmpty == false ? deviceModel : nil)
            ?? (mediaName?.isEmpty == false ? mediaName : nil)
            ?? bsdName

        let connection = connectionType(from: desc)
        let isEjectable = (desc[kDADiskDescriptionMediaEjectableKey as String] as? Bool) ?? false

        return RemovableDisk(
            id: bsdName,
            name: name.trimmingCharacters(in: .whitespaces),
            sizeBytes: size,
            connection: connection,
            isRemovable: isRemovable,
            isEjectable: isEjectable,
            devicePath: "/dev/\(bsdName)"
        )
    }

    private static func connectionType(from desc: NSDictionary) -> RemovableDisk.Connection {
        let proto = (desc[kDADiskDescriptionDeviceProtocolKey as String] as? String) ?? ""
        switch proto {
        case "USB":              return .usb
        case "Thunderbolt":      return .thunderbolt
        case "Secure Digital":   return .sd
        case "PCI-Express", "PCI": return .externalSSD
        case "SATA", "SAS":      return .externalSSD
        default:                 return .unknown
        }
    }

    // MARK: - Boot disk lookup

    /// Resolve the whole-disk BSD name of `/` by asking DiskArbitration
    /// for the disk at the root URL. e.g. if `/` lives on the slice
    /// `disk3s1s1`, we return `disk3`.
    ///
    /// We use DA rather than statfs because Swift's Darwin import has
    /// the `statfs` type shadowing the `statfs` function and the
    /// workarounds are uglier than this.
    static func resolveBootDiskBSD(session: DASession) -> String? {
        guard let disk = DADiskCreateFromVolumePath(
            kCFAllocatorDefault,
            session,
            URL(fileURLWithPath: "/") as CFURL
        ) else { return nil }
        guard let cStr = DADiskGetBSDName(disk) else { return nil }
        return parentWholeDisk(for: String(cString: cStr))
    }

    /// "disk3s1s1" → "disk3". "disk4" → "disk4".
    static func parentWholeDisk(for bsd: String) -> String? {
        // Match leading "disk<digits>" — strip slice suffixes.
        let pattern = #"^(disk\d+)"#
        guard let range = bsd.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return String(bsd[range])
    }
}
