import SwiftUI

/// Shown when the prompt in the store changed while the user was editing it.
/// Source: Docs/UI/app-shell-architecture.md section 3 and section 6.
struct PromptConflictSheet: View {
    let session: PromptDraftSession
    let storedPrompt: Prompt
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Prompt Changed Elsewhere")
                .font(.headline)

            Text("“\(storedPrompt.title)” was updated outside this editor while you had unsaved changes. Choose which version to keep.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GroupBox("Stored Version") {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(storedPrompt.title)
                        .font(.subheadline.weight(.semibold))
                    if !storedPrompt.summary.isEmpty {
                        Text(storedPrompt.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(storedPrompt.body)
                        .font(.caption)
                        .lineLimit(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Spacing.xs)
            }

            HStack {
                Button("Copy Mine") {
                    SystemActions.copyToPasteboard(session.textForClipboard)
                }
                Spacer()
                Button("Take Theirs", role: .destructive) {
                    session.takeTheirs()
                    dismiss()
                }
                Button("Keep Mine") {
                    Task {
                        await session.keepMine()
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Spacing.l)
        .frame(width: 460)
    }
}
