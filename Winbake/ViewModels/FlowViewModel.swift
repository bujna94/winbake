import Foundation
import Combine

/// The single source of truth for the baking flow. Owns the current
/// step, the user's selections, and the progress stream. Views
/// `@EnvironmentObject`-observe this so every step reflects the same
/// state.
@MainActor
final class FlowViewModel: ObservableObject {

    // MARK: Flow state

    @Published var step: FlowStep = .source

    /// The user-chosen Windows ISO on disk. v1 ships without an
    /// in-app downloader — users supply their own file.
    @Published var source: URL?

    /// The target USB once the user picks one in Step 2.
    @Published var disk: RemovableDisk?

    /// Live progress during Step 4.
    @Published var progress: FlashProgress = .zero

    /// Set when the pipeline fails; shown as an inline banner.
    @Published var lastError: FlashError?

    // MARK: Services (injected)

    let diskService: DiskService
    let flashService: FlashService

    init(
        diskService: DiskService = DiskArbitrationService(),
        flashService: FlashService = DefaultFlashService()
    ) {
        self.diskService = diskService
        self.flashService = flashService
    }

    // MARK: Step transitions

    func advance() {
        guard let next = FlowStep(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    func back() {
        guard let prev = FlowStep(rawValue: step.rawValue - 1) else { return }
        step = prev
    }

    func reset() {
        source = nil
        disk = nil
        progress = .zero
        lastError = nil
        step = .source
    }

    // MARK: Validation

    /// Whether the "Next" button should be enabled for the current step.
    var canAdvance: Bool {
        switch step {
        case .source:   return source != nil
        case .disk:     return disk != nil
        case .review:   return source != nil && disk != nil
        case .flashing: return progress.stage == .done
        case .done:     return false
        }
    }

    // MARK: Bake lifecycle

    private var bakeTask: Task<Void, Never>?
    private var progressObserverTask: Task<Void, Never>?

    /// Called from Step 3 once the user has triple-confirmed. Moves to
    /// Step 4, subscribes to the progress stream, and kicks off the
    /// helper-side bake.
    func startBake() {
        guard let isoURL = source, let disk else { return }

        step = .flashing
        lastError = nil
        progress = .zero

        progressObserverTask?.cancel()
        progressObserverTask = Task { [flashService] in
            for await event in flashService.progressStream {
                await MainActor.run { self.progress = event }
                if event.stage == .done { break }
            }
        }

        bakeTask?.cancel()
        bakeTask = Task { [flashService] in
            do {
                try await flashService.bake(iso: isoURL, to: disk)
                await MainActor.run {
                    if self.progress.stage != .done {
                        self.progress = FlashProgress(
                            stage: .done,
                            fractionComplete: 1,
                            currentFile: nil,
                            bytesPerSecond: nil,
                            etaSeconds: nil,
                            message: "Ready to boot"
                        )
                    }
                    self.step = .done
                }
            } catch {
                await MainActor.run {
                    self.lastError = (error as? FlashError)
                        ?? .unknown(underlying: error)
                }
            }
        }
    }

    /// The Step 4 "Cancel" button calls this; propagates to the
    /// helper and unwinds.
    func cancelBake() {
        flashService.cancel()
        bakeTask?.cancel()
        progressObserverTask?.cancel()
    }
}
