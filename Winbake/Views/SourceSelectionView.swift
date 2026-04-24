import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// Step 1. The user supplies a Windows ISO — either by clicking the
/// card to open a file picker, or by dragging a file onto it.
///
/// v1 intentionally ships without an in-app Microsoft downloader. The
/// public API Fido-style flow is dead (Microsoft went SPA), and we
/// don't ship a maintenance-fragile scraper. The subtle "Get it from
/// microsoft.com" link hands the user to Safari for one-off downloads.
struct SourceSelectionView: View {

    @EnvironmentObject private var flow: FlowViewModel

    @State private var isImporting = false
    @State private var isHovering = false
    @State private var isDropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pick your Windows ISO")
                .font(.system(size: 15, weight: .semibold))

            Text("Winbake bakes from an ISO you already have. "
                 + "Click the card or drag a .iso onto it.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            dropCard
                .padding(.top, 4)

            microsoftLink

            Spacer(minLength: 0)
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [UTType(filenameExtension: "iso") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                flow.source = url
            }
        }
        .animation(.easeOut(duration: 0.18), value: flow.source)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.12), value: isDropTarget)
    }

    // MARK: - Drop card

    private var dropCard: some View {
        Button {
            isImporting = true
        } label: {
            VStack(spacing: 10) {
                if let url = flow.source {
                    selectedFileContent(url: url)
                } else {
                    emptyContent
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, flow.source == nil ? 38 : 20)
            .padding(.horizontal, 20)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(
                        borderColor,
                        style: StrokeStyle(
                            lineWidth: isDropTarget ? 2 : 1,
                            dash: flow.source == nil ? [6, 4] : []
                        )
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .onDrop(
            of: [.fileURL],
            isTargeted: $isDropTarget
        ) { providers in
            handleDrop(providers: providers)
        }
    }

    @ViewBuilder
    private var emptyContent: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 46, height: 46)
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }

        VStack(spacing: 4) {
            Text(isDropTarget ? "Drop to use this file" : "Choose a Windows .iso")
                .font(.system(size: 14, weight: .semibold))
            Text(isDropTarget
                 ? " "
                 : "Click to browse, or drag one here.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func selectedFileContent(url: URL) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accent.opacity(0.18))
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(url.deletingLastPathComponent().path)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Text(Int64(size).humanReadableBytes)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Text("Change…")
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
        }
    }

    private var microsoftLink: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.right.square")
                .font(.system(size: 10))
            Text("Need one?")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button("Get it from microsoft.com") {
                NSWorkspace.shared.open(URL(
                    string: "https://www.microsoft.com/software-download/windows11"
                )!)
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
    }

    // MARK: - Drop handling

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.pathExtension.lowercased() == "iso" else {
                return
            }
            DispatchQueue.main.async {
                flow.source = url
            }
        }
        return true
    }

    // MARK: - Styling

    private var background: some ShapeStyle {
        if isDropTarget { return AnyShapeStyle(Theme.accent.opacity(0.12)) }
        if flow.source != nil { return AnyShapeStyle(Color.secondary.opacity(0.04)) }
        if isHovering { return AnyShapeStyle(Theme.accent.opacity(0.05)) }
        return AnyShapeStyle(Color.secondary.opacity(0.04))
    }

    private var borderColor: Color {
        if isDropTarget { return Theme.accent }
        if flow.source != nil { return .secondary.opacity(0.25) }
        return .secondary.opacity(0.35)
    }
}

#Preview {
    SourceSelectionView()
        .environmentObject(FlowViewModel())
        .frame(width: 580, height: 540)
        .padding()
}
