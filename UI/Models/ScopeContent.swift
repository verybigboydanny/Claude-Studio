import Foundation

/// What the UI holds for one scope's prompts: the ordered prompts, the derived categories, and any
/// non-fatal warnings from the last snapshot.
struct ScopeContent: Equatable, Sendable {
    var prompts: [Prompt]
    var categories: [String]
    var warnings: [StoreWarning]
}
