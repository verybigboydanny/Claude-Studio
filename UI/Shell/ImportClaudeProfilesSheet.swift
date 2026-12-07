import SwiftUI

/// Lists profiles found in `~/.claude-instances`, `~/Applications`, and default Claude so the user
/// can selectively import them into `BigBoyClaudes`.
struct ImportClaudeProfilesSheet: View {
    let profiles: ProfilesModel
    let onImported: (Profile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [ImportableProfile] = []
    @State private var isLoading = true
    @State private var importingID: ProfileID?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Import from Claude Profiles")
                .font(.headline)

            Text("Copies a profile's data directory into BigBoyClaudes without modifying the original.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Group {
                if isLoading {
                    ProgressView("Scanning Claude Profiles…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        "No Claude Profiles Found",
                        systemImage: "person.crop.rectangle.stack",
                        description: Text("No profiles were found in ~/.claude-instances or ~/Library/Application Support/Claude."))
                    .frame(minHeight: 160)
                } else {
                    List(candidates) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.body.weight(.medium))
                                Text(item.sourceDirectory.path)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if item.alreadyImported {
                                Text("Imported")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button(importingID == item.id ? "Importing…" : "Import") {
                                    importItem(item)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(importingID != nil)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minHeight: 180, maxHeight: 280)
                }
            }

            HStack {
                Button("Choose Custom Folder…") {
                    chooseCustomFolder()
                }
                Spacer()
                Button("Done") { dismiss() }
            }
        }
        .padding(Spacing.l)
        .frame(width: 480)
        .task {
            candidates = await profiles.fetchImportableProfiles()
            isLoading = false
        }
    }

    private func importItem(_ item: ImportableProfile) {
        importingID = item.id
        Task {
            if let imported = await profiles.importProfile(from: item.sourceDirectory, name: item.name) {
                onImported(imported)
                candidates = await profiles.fetchImportableProfiles()
            }
            importingID = nil
        }
    }

    private func chooseCustomFolder() {
        guard let url = SystemActions.chooseDirectory(title: String(localized: "Import Claude Profile Folder")) else { return }
        Task {
            if let imported = await profiles.importProfile(from: url) {
                onImported(imported)
                dismiss()
            }
        }
    }
}
