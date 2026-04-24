import SwiftUI

/// Root window. Owns the header, the step indicator strip, and routes
/// to the per-step view via a simple switch + transition.
struct ContentView: View {
    @EnvironmentObject private var flow: FlowViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            stepStrip
                .padding(.top, 6)
                .padding(.bottom, 18)

            Group {
                switch flow.step {
                case .source:   SourceSelectionView()
                case .disk:     DiskSelectionView()
                case .review:   ReviewView()
                case .flashing: FlashProgressView()
                case .done:     DoneView()
                }
            }
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .move(edge: .trailing)),
                removal:   .opacity.combined(with: .move(edge: .leading))
            ))
            .animation(.easeInOut(duration: 0.22), value: flow.step)

            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .background(windowBackground)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(0.18))
                Image(systemName: "flame.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 1) {
                Text("Winbake")
                    .font(.system(size: 17, weight: .semibold))
                Text("Bake a Windows USB on your Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var stepStrip: some View {
        HStack {
            StepIndicator(current: flow.step)
            Spacer()
            Text("Step \(flow.step.displayIndex) of \(FlowStep.allCases.count) — \(flow.step.title)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: - Footer (back / next)

    private var footer: some View {
        HStack {
            if flow.step != .source && flow.step != .flashing && flow.step != .done {
                Button("Back") { flow.back() }
                    .buttonStyle(BakeButtonStyle(prominent: false))
            }

            Spacer()

            if flow.step == .source || flow.step == .disk {
                Button {
                    flow.advance()
                } label: {
                    HStack(spacing: 6) {
                        Text("Next")
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(BakeButtonStyle(prominent: true))
                .disabled(!flow.canAdvance)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 18)
    }

    private var windowBackground: some View {
        // A very subtle vertical warmth wash, layered over the system
        // window chrome. Stays readable in both light and dark mode.
        LinearGradient(
            colors: [
                Theme.accent.opacity(0.05),
                Color.clear
            ],
            startPoint: .top,
            endPoint: .center
        )
        .background(.background)
        .ignoresSafeArea()
    }
}

#Preview {
    ContentView()
        .environmentObject(FlowViewModel())
        .frame(width: 580, height: 660)
}
