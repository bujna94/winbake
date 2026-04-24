import SwiftUI

/// Shared visual tokens. Warm amber accent against Mac chrome, with
/// vibrancy-friendly material surfaces. Dark-mode-correct by default —
/// colors are defined in the asset catalog where they need to vary.
enum Theme {

    // Warm accent. If the asset catalog is missing at runtime we fall
    // back to an equivalent hex so the UI still looks right in previews.
    static let accent = Color("AccentColor", bundle: .main)
    static let accentFallback = Color(red: 0.82, green: 0.46, blue: 0.22)

    static let cornerRadius: CGFloat = 14
    static let cardPadding: CGFloat = 18

    // Shadows are subtle — avoid the drop-shadow look.
    static let cardShadowRadius: CGFloat = 10
    static let cardShadowOpacity: Double = 0.08
}

// MARK: - Card container

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var isSelected: Bool = false
    var isHovered: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(.background)
                    .shadow(
                        color: .black.opacity(scheme == .dark
                                              ? Theme.cardShadowOpacity * 2
                                              : Theme.cardShadowOpacity),
                        radius: Theme.cardShadowRadius, x: 0, y: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? Theme.accent : .secondary.opacity(0.18),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .overlay(
                // Subtle hover tint
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(Theme.accent.opacity(isHovered && !isSelected ? 0.04 : 0))
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}

// MARK: - Step indicator strip

struct StepIndicator: View {
    let current: FlowStep

    var body: some View {
        HStack(spacing: 6) {
            ForEach(FlowStep.allCases) { step in
                Capsule()
                    .fill(step.rawValue <= current.rawValue
                          ? Theme.accent
                          : Color.secondary.opacity(0.25))
                    .frame(width: step == current ? 24 : 10, height: 4)
                    .animation(.spring(response: 0.4, dampingFraction: 0.7),
                               value: current)
            }
        }
    }
}

// MARK: - Primary button style

struct BakeButtonStyle: ButtonStyle {
    var prominent: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? Theme.accent : Color.secondary.opacity(0.15))
            )
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
