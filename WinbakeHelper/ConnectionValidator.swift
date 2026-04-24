import Foundation
import Security
import os.log

/// Verifies that an incoming XPC connection is coming from a Winbake
/// build signed by the same Team ID as this helper. Without this, any
/// local process could connect and drive raw disk operations — this is
/// the single most security-sensitive bit of code in the helper.
enum ConnectionValidator {

    private static let log = OSLog(
        subsystem: "com.winbake.Winbake.Helper",
        category: "ConnectionValidator"
    )

    /// The code-signing requirement that incoming connections must
    /// satisfy. In plain English: same Team ID (334EJ7NNV2), same
    /// bundle ID, signed with a Developer ID Application cert anchored
    /// at Apple.
    ///
    /// NOTE: csreq does NOT accept C-style comments. The OIDs are:
    ///   1.2.840.113635.100.6.2.6  — Apple Worldwide Developer Relations
    ///                               (Developer ID intermediate CA)
    ///   1.2.840.113635.100.6.1.13 — Developer ID Application leaf cert
    private static let requirement: String = [
        "anchor apple generic",
        "identifier \"com.winbake.Winbake\"",
        "certificate leaf[subject.OU] = \"334EJ7NNV2\"",
        "certificate 1[field.1.2.840.113635.100.6.2.6]",
        "certificate leaf[field.1.2.840.113635.100.6.1.13]",
    ].joined(separator: " and ")

    static func isCallerAuthorized(_ conn: NSXPCConnection) -> Bool {
        let pid = conn.processIdentifier
        guard pid > 0 else {
            os_log(.error, log: log, "reject: bad pid %{public}d", pid)
            return false
        }

        var codeRef: SecCode?
        let attrs = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        let copyStatus = SecCodeCopyGuestWithAttributes(nil, attrs, [], &codeRef)
        guard copyStatus == errSecSuccess, let code = codeRef else {
            os_log(.error, log: log,
                   "reject: SecCodeCopyGuestWithAttributes failed for pid %{public}d (OSStatus %{public}d)",
                   pid, copyStatus)
            return false
        }

        var requirementRef: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(
            requirement as CFString, [], &requirementRef
        )
        guard reqStatus == errSecSuccess, let req = requirementRef else {
            os_log(.error, log: log,
                   "reject: requirement parse failed (OSStatus %{public}d) — requirement=%{public}@",
                   reqStatus, requirement)
            return false
        }

        var errorRef: Unmanaged<CFError>?
        let checkStatus = SecCodeCheckValidityWithErrors(code, [], req, &errorRef)
        if checkStatus == errSecSuccess {
            return true
        }
        let err = errorRef?.takeRetainedValue()
        os_log(.error, log: log,
               "reject: SecCodeCheckValidity failed (OSStatus %{public}d, pid %{public}d): %{public}@",
               checkStatus, pid, err.map { String(describing: $0) } ?? "no error")
        return false
    }
}
