import Foundation

/// A removable disk we could flash to. Populated from DiskArbitration;
/// internal/system disks are filtered out before this type is constructed.
struct RemovableDisk: Identifiable, Hashable {
    enum Connection: String {
        case usb
        case sd
        case thunderbolt
        case externalSSD
        case unknown
    }

    let id: String              // BSD name, e.g. "disk4"
    let name: String            // Volume or media name
    let sizeBytes: Int64
    let connection: Connection
    let isRemovable: Bool       // must be true to even appear
    let isEjectable: Bool
    let devicePath: String      // e.g. "/dev/disk4"

    /// How the UI should represent this disk visually. USB disks get
    /// the warm bespoke USB-A artwork; other media stays on SF Symbols.
    enum Icon: Hashable {
        case asset(String)
        case sfSymbol(String)
    }

    var icon: Icon {
        switch connection {
        case .usb:         return .asset("USBAIcon")
        case .sd:          return .sfSymbol("sdcard.fill")
        case .thunderbolt: return .sfSymbol("bolt.horizontal.fill")
        case .externalSSD: return .sfSymbol("externaldrive.fill")
        case .unknown:     return .sfSymbol("externaldrive")
        }
    }
}
