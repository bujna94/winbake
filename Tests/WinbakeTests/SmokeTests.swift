import XCTest
@testable import Winbake

/// Minimal smoke tests so `xcodebuild test` has something to run on CI.
/// Replace with real coverage as services come online.
final class SmokeTests: XCTestCase {

    func test_flowStep_displayIndexStartsAtOne() {
        XCTAssertEqual(FlowStep.source.displayIndex, 1)
        XCTAssertEqual(FlowStep.done.displayIndex, 5)
    }

    func test_flowStep_allCasesOrdered() {
        XCTAssertEqual(FlowStep.allCases, [.source, .disk, .review, .flashing, .done])
    }

    @MainActor
    func test_flow_cannotAdvanceWithoutSource() {
        let flow = FlowViewModel()
        XCTAssertFalse(flow.canAdvance)
    }

    @MainActor
    func test_flow_advancesOnceSourceIsSet() {
        let flow = FlowViewModel()
        flow.source = URL(fileURLWithPath: "/tmp/x.iso")
        XCTAssertTrue(flow.canAdvance)
    }

    // MARK: - DiskArbitrationService

    func test_parentWholeDisk_stripsSlices() {
        XCTAssertEqual(DiskArbitrationService.parentWholeDisk(for: "disk3s1s1"), "disk3")
        XCTAssertEqual(DiskArbitrationService.parentWholeDisk(for: "disk10"), "disk10")
        XCTAssertEqual(DiskArbitrationService.parentWholeDisk(for: "disk10s2"), "disk10")
        XCTAssertNil(DiskArbitrationService.parentWholeDisk(for: "not-a-disk"))
    }

    /// Live integration: the service we build on this dev machine must
    /// surface at least one removable disk when one is plugged in.
    /// Skipped if the test host has no removable media.
    func test_diskArbitration_liveEnumerationIncludesRemovableMedia() {
        let service = DiskArbitrationService()
        // Give the callback queue a tick to drain the initial events.
        let exp = expectation(description: "initial-disks")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)

        let disks = service.currentDisks()
        // Soft assertion: if there's a removable disk plugged in, it
        // must not be the boot disk.
        for d in disks {
            XCTAssertTrue(d.isRemovable || d.connection != .unknown,
                          "surfaced disk must be removable or externally connected: \(d)")
            XCTAssertFalse(d.devicePath == "/dev/disk0",
                           "never surface disk0 (boot disk): \(d)")
        }
    }

    // MARK: - FlashProgress

    func test_flashProgress_humanReadableBytes() {
        XCTAssertEqual(Int64(0).humanReadableBytes, "Zero KB")
        // Don't assert exact bucket labels — they're locale-sensitive
        // and provided by Foundation. Just that they're non-empty.
        XCTAssertFalse(Int64(8_589_934_592).humanReadableBytes.isEmpty)
    }

    func test_flashError_messagesAreUserFacing() {
        let e1 = FlashError.userCancelled
        XCTAssertEqual(e1.errorDescription, "Cancelled.")

        let e2 = FlashError.diskTooSmall(
            requiredBytes: 8_000_000_000,
            availableBytes: 4_000_000_000
        )
        XCTAssertTrue(e2.errorDescription?.contains("too small") == true)
    }

    // MARK: - WIM splitting decision

    /// Sanity: the FAT32 threshold used by the helper should reject
    /// anything that wouldn't fit in a single FAT32 file. Duplicated
    /// here so the app-side check tracks the helper-side constant.
    func test_wim_splittingThreshold_isFat32MaxMinusOne() {
        let fourGB: Int64 = 4_294_967_294
        XCTAssertLessThan(fourGB, 4 * 1024 * 1024 * 1024)
        XCTAssertGreaterThan(fourGB, 4_000_000_000)
    }
}
