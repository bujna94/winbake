import Foundation

/// Progress reported from the flash pipeline. The UI observes this to
/// render the bake screen (Step 4). All stages share one struct so the
/// view layer doesn't need to switch on sub-types.
struct FlashProgress: Equatable {
    enum Stage: String {
        case partitioning    = "Partitioning"
        case formatting      = "Formatting"
        case copying         = "Copying files"
        case splittingWim    = "Splitting install.wim"
        case installingBoot  = "Installing bootloader"
        case verifying       = "Verifying"
        case finishing       = "Finalizing"
        case done            = "Done"
    }

    var stage: Stage
    var fractionComplete: Double   // 0.0 … 1.0 for the overall pipeline
    var currentFile: String?       // e.g. "sources/install.wim"
    var bytesPerSecond: Int64?
    var etaSeconds: Int?
    var message: String?           // human-readable status line

    static let zero = FlashProgress(
        stage: .partitioning,
        fractionComplete: 0,
        currentFile: nil,
        bytesPerSecond: nil,
        etaSeconds: nil,
        message: nil
    )
}

/// Errors surfaced by the flash pipeline. Designed to map cleanly to
/// user-facing strings — never leak raw `diskutil` output.
enum FlashError: LocalizedError {
    case userCancelled
    case diskNoLongerPresent
    case diskTooSmall(requiredBytes: Int64, availableBytes: Int64)
    case helperUnavailable
    case helperAuthorizationDenied
    case isoUnreadable(underlying: Error)
    case verificationFailed(path: String)
    case unknown(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .userCancelled:
            return "Cancelled."
        case .diskNoLongerPresent:
            return "The selected disk was disconnected."
        case .diskTooSmall(let need, let have):
            return "This USB is too small: needs \(need.humanReadableBytes), has \(have.humanReadableBytes)."
        case .helperUnavailable:
            return "The privileged helper couldn't be reached. Try restarting Winbake."
        case .helperAuthorizationDenied:
            return "Permission was not granted to perform privileged disk operations."
        case .isoUnreadable(let err):
            return "The ISO could not be read: \(err.localizedDescription)"
        case .verificationFailed(let path):
            return "Verification failed while checking \(path)."
        case .unknown(let err):
            return err.localizedDescription
        }
    }
}

extension Int64 {
    /// Human-readable bytes, e.g. 8_589_934_592 -> "8.0 GB".
    var humanReadableBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
