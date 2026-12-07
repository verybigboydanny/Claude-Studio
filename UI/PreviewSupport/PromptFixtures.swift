#if DEBUG
import Foundation

/// TEMPORARY fixtures for previews and tests. Never used by the shipping app.
///
/// Every title and body is invented. Nothing here is read from, or imitates, any real prompt, profile
/// file or configuration. Ids match `ProfileFixtures` so profile-scoped prompts line up with it.
enum PromptFixtures {
    static let design = ProfileID(rawValue: "design")
    static let research = ProfileID(rawValue: "research")

    static func prompt(
        _ id: String, _ title: String, scope: PromptScope = .global, summary: String = "",
        category: String? = nil, body: String = "Example body.", revision: Int = 1
    ) -> Prompt {
        Prompt(
            id: PromptID(rawValue: id), scope: scope, title: title, summary: summary, category: category,
            body: body, createdAt: ProfileFixtures.referenceDate, modifiedAt: ProfileFixtures.referenceDate,
            revision: Revision(rawValue: "r\(revision)"))
    }

    /// Six global prompts in two categories plus one uncategorised, and one prompt in each of two profiles.
    static var prompts: [Prompt] {
        [
            prompt("g1", "Meeting summary", summary: "Condenses notes into decisions.", category: "Writing"),
            prompt("g2", "Plain language rewrite", category: "Writing"),
            prompt("g3", "Code review checklist", summary: "What to check first.", category: "Engineering"),
            prompt("g4", "Bug report triage", category: "Engineering"),
            prompt("g5", "Weekly planning"),
            prompt("d1", "Design critique", scope: .profile(design), category: "Review"),
            prompt("r1", "Source evaluation", scope: .profile(research)),
        ]
    }
}
#endif
