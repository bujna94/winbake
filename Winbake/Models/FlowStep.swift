import Foundation

/// The five-step baking flow. Kept as a simple enum so the root view
/// can drive a matched-geometry transition between cases.
enum FlowStep: Int, CaseIterable, Identifiable, Hashable {
    case source
    case disk
    case review
    case flashing
    case done

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .source:   return "Choose source"
        case .disk:     return "Choose USB"
        case .review:   return "Review"
        case .flashing: return "Baking"
        case .done:     return "Done"
        }
    }

    /// One-based index for the step indicator strip.
    var displayIndex: Int { rawValue + 1 }
}
