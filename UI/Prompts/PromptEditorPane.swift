import AppKit
import SwiftUI

/// The right pane of `PromptWorkspaceView`: edits one prompt with debounced autosave.
/// Unsaved text lives only in `session` (`@State`), never in a shared model.
/// Source: Docs/UI/app-shell-architecture.md section 3.
struct PromptEditorPane: View {
    let prompt: Prompt
    let categories: [String]
    let promptsModel: PromptsModel
    let profilesModel: ProfilesModel
    let onExportSkill: (Prompt) -> Void

    @State private var session: PromptDraftSession
    @State private var showConflictSheet = false
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""

    init(
        prompt: Prompt,
        categories: [String],
        promptsModel: PromptsModel,
        profilesModel: ProfilesModel,
        onExportSkill: @escaping (Prompt) -> Void
    ) {
        self.prompt = prompt
        self.categories = categories
        self.promptsModel = promptsModel
        self.profilesModel = profilesModel
        self.onExportSkill = onExportSkill
        _session = State(initialValue: PromptDraftSession(prompt: prompt, model: promptsModel))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            Divider()
            editorBody
        }
        .padding(Spacing.l)
        .disabled(promptsModel.isEditingDisabled)
        .onChange(of: prompt.id) { _, _ in
            let previous = session
            session = PromptDraftSession(prompt: prompt, model: promptsModel)
            Task { await previous.flush() }
        }
        .onChange(of: session.conflict != nil) { _, hasConflict in
            if hasConflict { showConflictSheet = true }
        }
        .onDisappear {
            let current = session
            Task { await current.flush() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            let current = session
            Task { await current.flush() }
        }
        .sheet(isPresented: $showConflictSheet) {
            if let stored = session.conflict {
                PromptConflictSheet(session: session, storedPrompt: stored)
            }
        }
        .alert("New Category", isPresented: $showNewCategoryAlert) {
            TextField("Category name", text: $newCategoryName)
            Button("Cancel", role: .cancel) { newCategoryName = "" }
            Button("Apply") {
                let cleaned = PromptInput.singleLine(newCategoryName)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    session.categoryText = cleaned
                    session.noteEdit()
                }
                newCategoryName = ""
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                TextField("Title", text: $session.title)
                    .font(.title2.weight(.semibold))
                    .textFieldStyle(.plain)
                    .onChange(of: session.title) { _, _ in session.noteEdit() }

                if session.title.count > StudioLimits.promptTitleMax - 30 {
                    Text("\(session.title.count)/\(StudioLimits.promptTitleMax)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(session.title.count > StudioLimits.promptTitleMax ? .red : .secondary)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                TextField("Description (optional)", text: $session.summary, axis: .vertical)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .onChange(of: session.summary) { _, _ in session.noteEdit() }

                if session.summary.count > StudioLimits.promptSummaryMax - 120 {
                    Text("\(session.summary.count)/\(StudioLimits.promptSummaryMax)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(session.summary.count > StudioLimits.promptSummaryMax ? .red : .secondary)
                }
            }

            HStack(spacing: Spacing.m) {
                Menu {
                    Button("Uncategorised") {
                        session.categoryText = ""
                        session.noteEdit()
                    }
                    if !categories.isEmpty { Divider() }
                    ForEach(categories, id: \.self) { category in
                        Button(category) {
                            session.categoryText = category
                            session.noteEdit()
                        }
                    }
                    Divider()
                    Button("New Category…") {
                        newCategoryName = ""
                        showNewCategoryAlert = true
                    }
                } label: {
                    Label(
                        PromptInput.category(from: session.categoryText) ?? String(localized: "Uncategorised"),
                        systemImage: "folder")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                ScopeLabel(scope: prompt.scope, profileName: profileName(for: prompt.scope))

                Spacer()

                SaveStatusLabel(status: session.status)

                if session.status == .failed {
                    Button("Try Again") {
                        Task { await session.retry() }
                    }
                    .controlSize(.small)
                }

                if session.conflict != nil {
                    Button("Resolve Conflict…") {
                        showConflictSheet = true
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
            }

            if let failure = session.failure, session.status == .failed {
                Text(failure.message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            actionBar
        }
    }

    private var actionBar: some View {
        HStack(spacing: Spacing.s) {
            Button("Copy", systemImage: "doc.on.doc") {
                SystemActions.copyToPasteboard(session.body)
            }
            .controlSize(.small)

            Menu {
                ForEach(profilesModel.profiles) { profile in
                    let target = PromptScope.profile(profile.id)
                    if prompt.scope != target {
                        Button(profile.displayName) {
                            Task {
                                await session.flush()
                                await promptsModel.move(prompt, to: target)
                            }
                        }
                    }
                }
            } label: {
                Label("Move to", systemImage: "folder.badge.plus")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(!promptsModel.canEdit)

            Button("Export as Skill…", systemImage: "square.and.arrow.up") {
                onExportSkill(prompt)
            }
            .controlSize(.small)

            Spacer()

            Button("Delete", systemImage: "trash", role: .destructive) {
                Task { await promptsModel.delete(prompt) }
            }
            .controlSize(.small)
            .disabled(!promptsModel.canEdit)
        }
    }

    private var editorBody: some View {
        VStack(alignment: .trailing, spacing: Spacing.xs) {
            TextEditor(text: $session.body)
                .font(.body)
                .scrollContentBackground(.hidden)
                .onChange(of: session.body) { _, _ in session.noteEdit() }

            if session.body.count > StudioLimits.promptBodyMax - 2_000 {
                Text("\(session.body.count)/\(StudioLimits.promptBodyMax)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(session.body.count > StudioLimits.promptBodyMax ? .red : .secondary)
            }
        }
    }

    private func profileName(for scope: PromptScope) -> String? {
        guard case .profile(let id) = scope else { return nil }
        return profilesModel.profile(for: id)?.displayName
    }
}
