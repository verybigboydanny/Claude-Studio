import SwiftUI
import UniformTypeIdentifiers

/// List pane + editor pane in an `HSplitView` for a single prompt scope.
/// Source: Docs/UI/app-shell-architecture.md section 3.
struct PromptWorkspaceView: View {
    let scope: PromptScope
    let promptsModel: PromptsModel
    let profilesModel: ProfilesModel
    @Bindable var window: WindowState

    @State private var searchText = ""
    @State private var showExportSkillSheet = false
    @State private var skillInitialSelection: Set<PromptID> = []
    @State private var importReport: ImportReport?

    var body: some View {
        Group {
            switch promptsModel.state(for: scope) {
            case .idle, .loading:
                LoadingStateView(title: "Loading prompts…")
            case .failed(let error):
                ErrorStateView(presentation: StudioErrorPresentation(error)) {
                    Task { await promptsModel.load(scope) }
                }
            case .loaded(let content):
                loadedView(content)
            }
        }
        .task(id: scope) {
            await promptsModel.loadIfNeeded(scope)
            reconcileSelection()
        }
        .onChange(of: promptsModel.prompts(in: scope).map(\.id)) { _, _ in
            reconcileSelection()
        }
        .sheet(isPresented: $showExportSkillSheet) {
            ExportSkillSheet(
                availablePrompts: promptsModel.prompts(in: scope),
                initialSelection: skillInitialSelection,
                promptsModel: promptsModel)
        }
        .sheet(item: Binding(
            get: { importReport.map { IdentifiableImportReport(report: $0) } },
            set: { if $0 == nil { importReport = nil } }
        )) { wrapper in
            ImportReportSheet(report: wrapper.report)
        }
    }

    @ViewBuilder
    private func loadedView(_ content: ScopeContent) -> some View {
        VStack(spacing: 0) {
            if !content.warnings.isEmpty {
                VStack(spacing: Spacing.s) {
                    ForEach(content.warnings, id: \.self) { warning in
                        WarningBanner(warning: warning)
                    }
                }
                .padding(Spacing.s)
            }

            HSplitView {
                PromptListPane(
                    scope: scope,
                    content: content,
                    promptsModel: promptsModel,
                    profilesModel: profilesModel,
                    window: window,
                    searchText: $searchText,
                    onNewPrompt: createPrompt,
                    onImport: importPrompts,
                    onExportPrompts: { exportPrompts(content.prompts) },
                    onExportSkill: {
                        skillInitialSelection = window.selectedPromptID.map { [$0] } ?? []
                        showExportSkillSheet = true
                    })
                .frame(minWidth: 200, idealWidth: 230, maxWidth: 320, maxHeight: .infinity)

                if let selectedID = window.selectedPromptID,
                   let selected = content.prompts.first(where: { $0.id == selectedID }) {
                    PromptEditorPane(
                        prompt: selected,
                        categories: content.categories,
                        promptsModel: promptsModel,
                        profilesModel: profilesModel,
                        onExportSkill: { prompt in
                            skillInitialSelection = [prompt.id]
                            showExportSkillSheet = true
                        })
                    .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("Select a Prompt", systemImage: "text.page")
                        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reconcileSelection() {
        let items = promptsModel.prompts(in: scope)
        if let selected = window.selectedPromptID, items.contains(where: { $0.id == selected }) {
            return
        }
        window.selectedPromptID = items.first?.id
    }

    private func createPrompt() {
        Task {
            if let created = await promptsModel.create(in: scope) {
                window.selectedPromptID = created.id
            }
        }
    }

    private func importPrompts() {
        guard let url = SystemActions.chooseOpenFile(
            allowedContentTypes: [.json],
            title: String(localized: "Import Prompts")
        ) else { return }

        Task {
            let result = await promptsModel.importPrompts(from: url, into: scope)
            switch result {
            case .success(let report):
                importReport = report
            case .failure(let error):
                // PromptsModel.importPrompts returns Result so the UI can show it; surface via alert if needed.
                importReport = ImportReport(
                    added: [],
                    skipped: [],
                    failed: [ImportIssue(itemDescription: url.lastPathComponent, reason: StudioErrorPresentation(error).message)])
            }
        }
    }

    private func exportPrompts(_ prompts: [Prompt]) {
        guard !prompts.isEmpty else { return }
        guard let url = SystemActions.chooseSaveFile(
            suggestedFileName: "claude-studio-prompts.json",
            allowedContentTypes: [.json],
            title: String(localized: "Export Prompts")
        ) else { return }

        let ids = prompts.map(\.id)
        Task {
            _ = await promptsModel.exportPrompts(ids, to: url)
        }
    }
}

private struct IdentifiableImportReport: Identifiable {
    let id = UUID()
    let report: ImportReport
}
