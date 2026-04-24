import SwiftUI

/// Step 3 — the last chance to back out. Two safeguards:
///   1) A visible warning card with the disk's name and size.
///   2) A 3-second press-and-hold on the big red "Bake USB" button.
/// The Next footer button is hidden on this step; the hold-to-bake is
/// the only way forward.
struct ReviewView: View {

    @EnvironmentObject private var flow: FlowViewModel

    @State private var holdProgress: Double = 0
    @State private var isHolding: Bool = false
    @State private var holdTimer: Timer?

    private let requiredHoldSeconds: Double = 3.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review and confirm")
                .font(.system(size: 15, weight: .semibold))

            summaryCard
            warningCard

            Spacer(minLength: 0)

            holdToBakeButton
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        }
        .animation(.easeOut(duration: 0.1), value: isHolding)
    }

    // MARK: - Subviews

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(label: "Source",  value: sourceDescription,
                symbol: "arrow.down.doc.fill")
            Divider().opacity(0.4)
            row(label: "Target",  value: targetDescription,
                symbol: "externaldrive.fill")
            Divider().opacity(0.4)
            row(label: "Device",  value: "/dev/\(flow.disk?.id ?? "—")",
                symbol: "terminal.fill",
                valueMono: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        )
    }

    private func row(label: String, value: String, symbol: String,
                     valueMono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(valueMono
                      ? .system(size: 12, weight: .medium, design: .monospaced)
                      : .system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
    }

    private var warningCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 3) {
                Text("This will permanently erase **\(flow.disk?.name ?? "the selected disk")**.")
                    .font(.system(size: 12, weight: .semibold))
                Text("Everything currently on it — files, partitions, anything — will be gone.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.red.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.red.opacity(0.25), lineWidth: 1)
        )
    }

    private var holdToBakeButton: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.red)

            // Progress fill that animates during the hold.
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.25))
                    .frame(width: geo.size.width * holdProgress)
                    .animation(.linear(duration: 0.05), value: holdProgress)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Image(systemName: holdProgress >= 1 ? "flame.fill" : "hand.point.up.left.fill")
                    .font(.system(size: 14, weight: .semibold))
                Text(holdProgress >= 1 ? "Baking…"
                      : isHolding ? "Keep holding…"
                      : "Hold to bake")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
        }
        .frame(height: 48)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(
            LongPressGesture(minimumDuration: requiredHoldSeconds)
                .onChanged { _ in startHolding() }
                .onEnded { _ in completeHold() }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onEnded { _ in
                    if holdProgress < 1 {
                        cancelHolding()
                    }
                }
        )
    }

    // MARK: - Logic

    private var sourceDescription: String {
        flow.source?.lastPathComponent ?? "—"
    }

    private var targetDescription: String {
        guard let d = flow.disk else { return "—" }
        return "\(d.name) · \(d.sizeBytes.humanReadableBytes)"
    }

    private func startHolding() {
        guard !isHolding else { return }
        isHolding = true
        holdTimer?.invalidate()
        let tick = 0.03
        holdTimer = Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { t in
            Task { @MainActor in
                holdProgress = min(1, holdProgress + tick / requiredHoldSeconds)
                if holdProgress >= 1 {
                    t.invalidate()
                }
            }
        }
    }

    private func cancelHolding() {
        holdTimer?.invalidate()
        holdTimer = nil
        isHolding = false
        if holdProgress < 1 {
            withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
        }
    }

    private func completeHold() {
        holdTimer?.invalidate()
        holdTimer = nil
        holdProgress = 1
        flow.startBake()
    }
}

@MainActor
private func reviewPreviewFlow() -> FlowViewModel {
    let flow = FlowViewModel()
    flow.source = URL(fileURLWithPath: "/tmp/Win11.iso")
    flow.disk = RemovableDisk(
        id: "disk10", name: "Kingston DataTraveler 70",
        sizeBytes: 61_872_793_600, connection: .usb,
        isRemovable: true, isEjectable: true,
        devicePath: "/dev/disk10"
    )
    return flow
}

#Preview {
    ReviewView()
        .environmentObject(reviewPreviewFlow())
        .frame(width: 580, height: 540)
        .padding()
}
