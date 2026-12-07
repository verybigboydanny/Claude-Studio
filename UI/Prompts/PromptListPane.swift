import SwiftUI

/// The left pane of `PromptWorkspaceView`: searchable, reorderable list of prompts in one scope.
/// Source: Docs/UI/app-shell-architecture.md section 3.
struct PromptListPane: View {
    let scope: PromptScope
    let content: ScopeContent
    let promptsModel: PromptsModel
    let profilesModel: ProfilesModel
    @Bindable var window: WindowState
    @Binding var searchText: String
    let onNewPrompt: () -> Void
    let onImport: () -> Void
    let onExportPrompts: () -> Void
    let onExportSkill: () -> Void

    private var layout: PromptListLayout {
        PromptListLayout.make(
            prompts: content.prompts,
            categories: content.categories,
            search: searchText,
            mode: window.promptViewMode)
    }

    var body: some View {
        Group {
            if content.prompts.isEmpty {
                EmptyStateView(
                    title: "No Prompts Yet",
                    systemImage: "text.page",
                    message: "Create a prompt to store and organize it in Claude Studio.",
                    actionTitle: "New Prompt",
                    action: onNewPrompt)
            } else if layout.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                listContent
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search prompts")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("View Mode", selection: $window.promptViewMode) {
                    Label("Custom Order", systemImage: "list.number")
                        .tag(PromptViewMode.customOrder)
                    Label("Group by Category", systemImage: "folder")
                        .tag(PromptViewMode.groupedByCategory)
                }
                .pickerStyle(.segmented)
                .help("Switch between custom order and category grouping")

                Button("New Prompt", systemImage: "plus", action: onNewPrompt)
                    .disabled(!promptsModel.canEdit)
                    .help("New Prompt")

                Menu {
                    Button("Import Prompts…", action: onImport)
                        .disabled(!promptsModel.canEdit)
                    Button("Export Prompts…", action: onExportPrompts)
                        .disabled(content.prompts.isEmpty)
                    Button("Export as Skill…", action: onExportSkill)
                        .disabled(content.prompts.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
    }

    private var listContent: some View {
        List(selection: $window.selectedPromptID) {
            switch layout.mode {
            case .customOrder:
                ForEach(layout.prompts) { prompt in
                    row(for: prompt)
                        .moveDisabled(!layout.canReorder || !promptsModel.canEdit)
                }
                .onMove { offsets, destination in
                    Task { await promptsModel.reorder(in: scope, fromOffsets: offsets, toOffset: destination) }
                }

            case .groupedByCategory:
                ForEach(layout.sections) { section in
                    Section(section.category ?? String(localized: "Uncategorised")) {
                        ForEach(section.prompts) { prompt in
                            row(for: prompt)
                                .moveDisabled(!layout.canReorder || !promptsModel.canEdit)
                        }
                        .onMove { offsets, destination in
                            Task {
                                await promptsModel.reorder(
                                    in: scope,
                                    category: section.category,
                                    fromOffsets: offsets,
                                    toOffset: destination)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func row(for prompt: Prompt) -> some View {
        PromptRow(prompt: prompt)
            .tag(prompt.id)
            .contextMenu {
                Button("Copy Text") {
                    SystemActions.copyToPasteboard(prompt.body)
                }

                Menu("Move to") {
                    ForEach(profilesModel.profiles) { profile in
                        let target = PromptScope.profile(profile.id)
                        if prompt.scope != target {
                            Button(profile.displayName) {
                                Task { await promptsModel.move(prompt, to: target) }
                            }
                        }
                    }
                }
                .disabled(!promptsModel.canEdit)

                Divider()

                Button("Delete", role: .destructive) {
                    Task { await promptsModel.delete(prompt) }
                }
                .disabled(!promptsModel.canEdit)
            }
    }
}
