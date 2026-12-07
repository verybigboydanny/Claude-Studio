import Foundation

/// How the prompt list is presented. Same data, two views (Docs/Contracts/02 section 4).
/// Raw values are stored per window with `@SceneStorage`.
enum PromptViewMode: String, Codable, CaseIterable, Identifiable {
    /// The flat list in the user's own order; drag to reorder.
    case customOrder
    /// One section per category (plus Uncategorised); items keep the flat order inside a section.
    case groupedByCategory

    var id: String { rawValue }
}
