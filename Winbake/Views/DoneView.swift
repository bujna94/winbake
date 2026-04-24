import SwiftUI
import AppKit

/// Step 5 — the bake succeeded. The drive is already ejected, so the
/// only next actions are "bake another" or quit.
struct DoneView: View {
    @EnvironmentObject private var flow: FlowViewModel

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)

            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.16))
                    .frame(width: 92, height: 92)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }

            VStack(spacing: 6) {
                Text("Your USB is ready.")
                    .font(.system(size: 17, weight: .semibold))
                Text(subtitleText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Button {
                    flow.reset()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "flame")
                        Text("Bake another")
                    }
                    .frame(minWidth: 180)
                }
                .buttonStyle(BakeButtonStyle(prominent: true))

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(BakeButtonStyle(prominent: false))
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var subtitleText: String {
        if let disk = flow.disk {
            return "Boot a PC from \(disk.name) to start the Windows installer."
        }
        return "Boot a PC from this USB to start the Windows installer."
    }
}

@MainActor
private func donePreviewFlow() -> FlowViewModel {
    let flow = FlowViewModel()
    flow.disk = RemovableDisk(
        id: "disk10", name: "Kingston DataTraveler 70",
        sizeBytes: 61_872_793_600, connection: .usb,
        isRemovable: true, isEjectable: true,
        devicePath: "/dev/disk10"
    )
    return flow
}

#Preview {
    DoneView()
        .environmentObject(donePreviewFlow())
        .frame(width: 580, height: 520)
}
