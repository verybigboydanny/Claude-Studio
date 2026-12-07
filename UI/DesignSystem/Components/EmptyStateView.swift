import SwiftUI

/// A designed empty state with one optional primary action. Wraps `ContentUnavailableView`, so
/// system semantics (and VoiceOver behaviour) come for free. Source: Docs/UI/design-system.md section 5.
///
/// Copy must stay honest: prompts are "stored in Claude Studio", never "applied" to Claude.
struct EmptyStateView: View {
    let title: LocalizedStringKey
    let systemImage: String
    let message: LocalizedStringKey
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

#Preview("Empty: Master Prompts") {
    EmptyStateView(
        title: "No Master Prompts yet",
        systemImage: "text.document",
        message: "Prompts stored here are available to every profile in Claude Studio. Copy one and paste it into Claude's own instructions when you want to use it.",
        actionTitle: "New Prompt",
        action: {})
        .frame(width: 420, height: 320)
}
