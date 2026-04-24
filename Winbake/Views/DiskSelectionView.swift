import SwiftUI

/// Step 2 — pick the USB to bake. Subscribes to
/// `FlowViewModel.diskService.disks` for live updates on plug/unplug.
/// The service layer has already filtered out the boot disk and
/// non-removable media; this view just renders the list.
struct DiskSelectionView: View {

    @EnvironmentObject private var flow: FlowViewModel

    @State private var disks: [RemovableDisk] = []
    @State private var hoveredID: String?

    /// Minimum practical USB size for a modern Windows ISO. 7 GB is a
    /// safe lower bound; most Win 11 images run 5-6 GB. We show smaller
    /// drives but disable selection on them.
    private let minimumBytes: Int64 = 7 * 1_073_741_824

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose the USB to bake")
                .font(.system(size: 15, weight: .semibold))

            Text("Only removable drives appear here. Your Mac's internal "
                 + "disk is never shown. All data on the drive you pick "
                 + "will be erased.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if disks.isEmpty {
                emptyState
                    .transition(.opacity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        ForEach(disks) { disk in
                            diskRow(disk)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if let selected = flow.disk {
                warningBanner(for: selected)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Spacer(minLength: 0)
        }
        .task { await observeDisks() }
        .onChange(of: disks) { new in
            // If the previously-selected disk was unplugged, clear it.
            if let sel = flow.disk, !new.contains(where: { $0.id == sel.id }) {
                flow.disk = nil
            }
        }
        .animation(.easeOut(duration: 0.2), value: disks)
        .animation(.easeOut(duration: 0.2), value: flow.disk)
    }

    // MARK: - Subviews

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No removable disks connected")
                .font(.system(size: 13, weight: .medium))
            Text("Plug in a USB drive to continue.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .padding()
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
    }

    private func diskRow(_ disk: RemovableDisk) -> some View {
        let isSelectable = disk.sizeBytes >= minimumBytes
        let isSelected = flow.disk?.id == disk.id
        let isHovered = hoveredID == disk.id

        return Button {
            guard isSelectable else { return }
            flow.disk = disk
        } label: {
            HStack(alignment: .center, spacing: 14) {
                diskIcon(for: disk)
                    .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(disk.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if !isSelectable {
                            Text("too small")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(.red.opacity(0.15))
                                )
                                .foregroundStyle(.red)
                        }
                    }
                    Text("\(disk.sizeBytes.humanReadableBytes) · \(connectionLabel(disk.connection)) · /dev/\(disk.id)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected
                          ? Theme.accent.opacity(0.10)
                          : (isHovered && isSelectable
                             ? Color.secondary.opacity(0.08)
                             : Color.secondary.opacity(0.04)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? Theme.accent : Color.secondary.opacity(0.15),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .opacity(isSelectable ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!isSelectable)
        .onHover { hoveredID = $0 ? disk.id : nil }
    }

    @ViewBuilder
    private func diskIcon(for disk: RemovableDisk) -> some View {
        switch disk.icon {
        case .asset(let name):
            // The bespoke USB artwork already has a rounded-square
            // backdrop — render it directly without a tinted container.
            Image(name)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        case .sfSymbol(let name):
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent.opacity(0.14))
                Image(systemName: name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private func warningBanner(for disk: RemovableDisk) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("All data on \(disk.name) will be permanently erased.")
                    .font(.system(size: 12, weight: .semibold))
                Text("You'll confirm on the next step before any writes happen.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.red.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.red.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Helpers

    private func observeDisks() async {
        disks = flow.diskService.currentDisks()
        for await list in flow.diskService.disks {
            disks = list
        }
    }

    private func connectionLabel(_ c: RemovableDisk.Connection) -> String {
        switch c {
        case .usb:         return "USB"
        case .sd:          return "SD card"
        case .thunderbolt: return "Thunderbolt"
        case .externalSSD: return "External SSD"
        case .unknown:     return "External"
        }
    }
}

#Preview {
    DiskSelectionView()
        .environmentObject(FlowViewModel())
        .frame(width: 580, height: 500)
        .padding()
}
