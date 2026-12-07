import SwiftUI

/// The sidebar: the user's profiles in their own order, reorderable by drag (native `List` +
/// `onMove`) and by the Move Up / Move Down commands. Source: Docs/UI/app-shell-architecture.md section 3.
///
/// No create, duplicate or delete exists (Docs/Contracts/01 section 7).
struct SidebarView: View {
    @Environment(ProfilesModel.self) private var profiles
    @Environment(PromptsModel.self) private var prompts
    @Environment(SkillsModel.self) private var skills
    @Bindable var window: WindowState
    let actions: ProfileActions
    @State private var showNewProfileSheet = false
    @State private var showImportSheet = false

    var body: some View {
        List(selection: $window.route) {
            Section("Library") {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "square.grid.2x2")
                        .foregroundStyle(Color.studioBlurple)
                        .frame(width: 16)
                    Text("Profiles Gallery")
                }
                .tag(SidebarRoute.gallery)

                HStack(spacing: Spacing.s) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.studioBlurple)
                        .frame(width: 16)
                    Text("Skills")
                    Spacer()
                    if case .loaded(let list) = skills.state {
                        Text(list.count, format: .number)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(SidebarRoute.skills)
            }

            Section {
                ForEach(profiles.profiles) { profile in
                    SidebarProfileRow(
                        profile: profile,
                        isRenaming: window.renamingID == profile.id,
                        onCommitRename: { actions.commitRename(profile.id, to: $0) },
                        onCancelRename: { actions.cancelRename() })
                    .tag(SidebarRoute.profile(profile.id))
                    .contextMenu { ProfileContextMenu(profile: profile, actions: actions) }
                    .moveDisabled(!profiles.canEdit)
                }
                .onMove { offsets, destination in
                    Task { await profiles.move(fromOffsets: offsets, toOffset: destination) }
                }
            } header: {
                HStack {
                    Text("Profiles")
                    Spacer()
                    Menu {
                        Button("New Profile…") { showNewProfileSheet = true }
                        Button("Import from Claude Profiles…") { showImportSheet = true }
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!profiles.canEdit)
                    .help("Add or import a Claude profile")
                }
            }

            Section {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "trash")
                        .foregroundStyle(Color.studioBlurple)
                        .frame(width: 16)
                    Text("Recently Deleted")
                    Spacer()
                    let trashCount = prompts.trashedPrompts.count
                    if trashCount > 0 {
                        Text(trashCount, format: .number)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .tag(SidebarRoute.recentlyDeleted)
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 200)
        .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        .sheet(isPresented: $showNewProfileSheet) {
            NewProfileSheet(profiles: profiles) { created in
                window.route = .profile(created.id)
            }
        }
        .sheet(isPresented: $showImportSheet) {
            ImportClaudeProfilesSheet(profiles: profiles) { imported in
                window.route = .profile(imported.id)
            }
        }
    }
}
