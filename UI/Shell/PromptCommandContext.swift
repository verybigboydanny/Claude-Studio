import Foundation

/// What the menu bar can do for prompts in the focused window.
/// Source: Docs/UI/app-shell-architecture.md section 5.
@MainActor
final class PromptCommandContext {
    let prompts: PromptsModel
    let window: WindowState

    init(prompts: PromptsModel, window: WindowState) {
        self.prompts = prompts
        self.window = window
    }

    var activeScope: PromptScope? { window.activePromptScope }

    var selectedPrompt: Prompt? {
        guard let scope = activeScope, let id = window.selectedPromptID else { return nil }
        return prompts.prompt(id, in: scope)
    }

    var canCreatePrompt: Bool { activeScope != nil && prompts.canEdit }
    var canCopyPrompt: Bool { selectedPrompt != nil }
    var canDeletePrompt: Bool { selectedPrompt != nil && prompts.canEdit }
    var canToggleViewMode: Bool { activeScope != nil }

    func newPrompt() {
        guard let scope = activeScope else { return }
        Task {
            if let created = await prompts.create(in: scope) {
                window.selectedPromptID = created.id
            }
        }
    }

    func copyPromptText() {
        guard let prompt = selectedPrompt else { return }
        SystemActions.copyToPasteboard(prompt.body)
    }

    func deleteSelectedPrompt() {
        guard let prompt = selectedPrompt else { return }
        Task { await prompts.delete(prompt) }
    }

    func toggleViewMode() {
        window.promptViewMode = window.promptViewMode == .customOrder ? .groupedByCategory : .customOrder
    }
}
