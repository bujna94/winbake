import Foundation

/// Enumerates removable disks and issues partition/write requests to the
/// privileged helper. *All* destructive work goes through the helper —
/// the main app never writes to disk devices directly.
protocol DiskService: AnyObject {

    /// A live stream of the current removable-disk list. Updates on
    /// plug/unplug events from DiskArbitration. Internal/system disks
    /// are filtered out *before* they reach this stream.
    var disks: AsyncStream<[RemovableDisk]> { get }

    /// Synchronous snapshot of currently-visible removable disks.
    func currentDisks() -> [RemovableDisk]

    /// Hand the helper a disk and ask for a GPT layout suitable for a
    /// Windows installer. Because we use wimlib to split install.wim,
    /// this is a *single* FAT32 partition covering the whole disk.
    ///
    /// Throws if the helper rejects the request or the disk vanished.
    func prepare(disk: RemovableDisk) async throws
}
