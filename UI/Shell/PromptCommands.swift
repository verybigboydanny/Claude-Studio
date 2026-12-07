import SwiftUI

/// Prompt menu commands for the focused window.
/// Source: Docs/UI/app-shell-architecture.md section 5.
struct PromptCommands: Commands {
    @FocusedValue(\.promptCommands) private var context

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Prompt") { context?.newPrompt() }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(!(context?.canCreatePrompt ?? false))
        }

        CommandMenu("Prompt") {
            Button("Copy Prompt Text") { context?.copyPromptText() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!(context?.canCopyPrompt ?? false))

            Button("Delete Prompt") { context?.deleteSelectedPrompt() }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(!(context?.canDeletePrompt ?? false))

            Divider()

            Button(context?.window.promptViewMode == .groupedByCategory ? "Show Custom Order" : "Group by Category") {
                context?.toggleViewMode()
            }
            .keyboardShortcut("g", modifiers: [.command, .option])
            .disabled(!(context?.canToggleViewMode ?? false))
        }
    }
}
