import SwiftUI

/// Shows which scope a prompt belongs to. Never colour alone: a symbol and a word always accompany it.
/// Source: Docs/UI/design-system.md sections 3 and 5.
///
/// Global uses the accent tint; a profile scope is neutral. The caller resolves the profile's display
/// name from the profile list (the scope only carries an id).
struct ScopeLabel: View {
    let scope: PromptScope
    /// Display name for `.profile` scopes. `nil` means the profile no longer exists.
    var profileName: String?

    var body: some View {
        switch scope {
        case .global:
            Label("Global", systemImage: "globe")
                .foregroundStyle(.tint)
                .accessibilityLabel(Text("Global"))
        case .profile:
            let name = profileName ?? String(localized: "Removed profile")
            Label(name, systemImage: "person.crop.rectangle")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Profile, \(name)"))
        }
    }
}

#Preview("Scope label") {
    VStack(alignment: .leading, spacing: Spacing.s) {
        ScopeLabel(scope: .global)
        ScopeLabel(scope: .profile(ProfileID(rawValue: "design")), profileName: "Design")
        ScopeLabel(scope: .profile(ProfileID(rawValue: "gone")), profileName: nil)
    }
    .padding(Spacing.l)
}
