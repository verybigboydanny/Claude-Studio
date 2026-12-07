import SwiftUI

/// Lists trashed prompts so the user can restore them (including rescuing prompts from removed
/// profiles into an existing scope) or permanently delete them.
/// Source: Docs/UI/app-shell-architecture.md section 3.
struct RecentlyDeletedView: View {
    let promptsModel: PromptsModel
    let profilesModel: ProfilesModel

    @State private var confirmPurgeIDs: [PromptID]?

    var body: some View {
        Group {
            switch promptsModel.trash {
            case .idle, .loading:
                LoadingStateView(title: "Loading recently deleted prompts…")
            case .failed(let error):
                ErrorStateView(presentation: StudioErrorPresentation(error)) {
                    Task { await promptsModel.loadTrash() }
                }
            case .loaded(let items):
                if items.isEmpty {
                    EmptyStateView(
                        title: "No Deleted Prompts",
                        systemImage: "trash",
                        message: "Prompts you delete appear here so you can restore them later.")
                } else {
                    list(items)
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .task {
            await promptsModel.loadTrashIfNeeded()
        }
        .confirmationDialog(
            "Delete Permanently?",
            isPresented: Binding(
                get: { confirmPurgeIDs != nil },
                set: { if !$0 { confirmPurgeIDs = nil } }
            ),
            presenting: confirmPurgeIDs
        ) { ids in
            Button("Delete Permanently", role: .destructive) {
                Task { await promptsModel.purge(ids) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { ids in
            Text("This will permanently remove \(ids.count) prompt(s) and cannot be undone.")
        }
    }

    private func list(_ items: [TrashedPrompt]) -> some View {
        List {
            ForEach(items) { item in
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.prompt.title)
                            .font(.body)
                        HStack(spacing: Spacing.s) {
                            originLabel(for: item)
                            Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    if isOriginalScopeAvailable(item.prompt.scope) {
                        Button("Restore") {
                            Task { await promptsModel.restore(item.id, to: nil) }
                        }
                        .disabled(!promptsModel.canEdit)
                    } else {
                        Menu("Restore to") {
                            ForEach(profilesModel.profiles) { profile in
                                Button(profile.displayName) {
                                    Task { await promptsModel.restore(item.id, to: .profile(profile.id)) }
                                }
                            }
                        }
                        .disabled(!promptsModel.canEdit)
                    }

                    Button("Delete Permanently", role: .destructive) {
                        confirmPurgeIDs = [item.id]
                    }
                    .disabled(!promptsModel.canEdit)
                }
                .padding(.vertical, Spacing.xs)
            }
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private func originLabel(for item: TrashedPrompt) -> some View {
        switch item.prompt.scope {
        case .global:
            ScopeLabel(scope: .global)
                .font(.caption)
        case .profile(let id):
            if let existing = profilesModel.profile(for: id) {
                ScopeLabel(scope: item.prompt.scope, profileName: existing.displayName)
                    .font(.caption)
            } else {
                Label(
                    item.originalProfileName.map { "From removed profile (\($0))" }
                        ?? String(localized: "From a removed profile"),
                    systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func isOriginalScopeAvailable(_ scope: PromptScope) -> Bool {
        switch scope {
        case .global: true
        case .profile(let id): profilesModel.profile(for: id) != nil
        }
    }
}
