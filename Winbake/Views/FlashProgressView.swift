import SwiftUI

/// Step 4 — live bake progress. Renders:
///   - overall progress bar with stage label
///   - current file + bytes/sec + ETA
///   - expandable log (collapsed by default)
///   - cancel button
/// The "Baking" metaphor gets a subtle treatment: the progress bar is
/// warm amber, and the stage icon is `flame.fill`. Nothing cartoonish.
struct FlashProgressView: View {

    @EnvironmentObject private var flow: FlowViewModel

    @State private var showLog: Bool = false
    @State private var log: [String] = []
    @State private var lastStage: FlashProgress.Stage? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            progressBar

            stageInfo

            Spacer(minLength: 0)

            if let err = flow.lastError {
                errorBanner(err)
            }

            HStack {
                Button {
                    showLog.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showLog
                              ? "chevron.down" : "chevron.right")
                        Text("Details")
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    flow.cancelBake()
                } label: {
                    Text("Cancel")
                }
                .buttonStyle(BakeButtonStyle(prominent: false))
                .disabled(flow.progress.stage == .done)
            }

            if showLog {
                logView
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: flow.progress) { new in
            appendLogIfStageChanged(new)
        }
        .animation(.easeOut(duration: 0.15), value: showLog)
        .animation(.easeOut(duration: 0.2), value: flow.progress.fractionComplete)
    }

    // MARK: - Subviews

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent.opacity(0.18))
                Image(systemName: flow.progress.stage == .done
                      ? "checkmark.seal.fill"
                      : "flame.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(flow.progress.stage == .done ? "Done" : "Baking…")
                    .font(.system(size: 14, weight: .semibold))
                Text(flow.progress.stage.rawValue)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(percentText)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private var progressBar: some View {
        ProgressView(value: clamp(flow.progress.fractionComplete))
            .tint(Theme.accent)
            .animation(.easeOut(duration: 0.2),
                       value: flow.progress.fractionComplete)
    }

    private var stageInfo: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let file = flow.progress.currentFile {
                HStack(spacing: 6) {
                    Image(systemName: "doc")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11))
                    Text(file)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                if let bps = flow.progress.bytesPerSecond, bps > 0 {
                    Label(
                        "\(Int64(bps).humanReadableBytes)/s",
                        systemImage: "speedometer"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                if let eta = flow.progress.etaSeconds, eta > 0 {
                    Label(
                        formatETA(eta),
                        systemImage: "clock"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private func errorBanner(_ err: FlashError) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 3) {
                Text("Bake failed")
                    .font(.system(size: 12, weight: .semibold))
                Text(err.errorDescription ?? "Unknown error")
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

    private var logView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(height: 110)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
    }

    // MARK: - Helpers

    private var percentText: String {
        let pct = Int((clamp(flow.progress.fractionComplete) * 100).rounded())
        return "\(pct)%"
    }

    private func appendLogIfStageChanged(_ p: FlashProgress) {
        if lastStage != p.stage {
            lastStage = p.stage
            log.append("→ \(p.stage.rawValue)")
        }
        if let msg = p.message, log.last != msg {
            log.append(msg)
        }
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    private func clamp(_ v: Double) -> Double { min(1, max(0, v)) }

    private func formatETA(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s left" }
        let m = seconds / 60
        let s = seconds % 60
        return "\(m)m \(s)s left"
    }
}

@MainActor
private func flashPreviewFlow() -> FlowViewModel {
    let flow = FlowViewModel()
    flow.progress = FlashProgress(
        stage: .copying,
        fractionComplete: 0.42,
        currentFile: "sources/install.wim",
        bytesPerSecond: 45_000_000,
        etaSeconds: 123,
        message: "Copying files"
    )
    return flow
}

#Preview {
    FlashProgressView()
        .environmentObject(flashPreviewFlow())
        .frame(width: 580, height: 500)
        .padding()
}
