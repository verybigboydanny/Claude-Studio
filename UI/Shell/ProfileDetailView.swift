import SwiftUI

/// The Overview for one profile: names, status and where its data lives. Only facts the backend
/// supplied are shown; missing ones are simply absent. Source: Docs/UI/app-shell-architecture.md section 3.
///
/// A grouped `Form` with `LabeledContent`, not hand-built cards (Docs/UI/design-system.md section 1).
struct ProfileDetailView: View {
    let profile: Profile
    let actions: ProfileActions
    @Bindable var window: WindowState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ProfilesModel.self) private var profiles
    @Environment(PromptsModel.self) private var prompts
    @Environment(SkillsModel.self) private var skills

    var body: some View {
        Group {
            switch window.profileTab {
            case .overview:
                overviewForm
                    .transition(.opacity.combined(with: .offset(y: 6)))
            case .prompts:
                PromptWorkspaceView(
                    scope: .profile(profile.id),
                    promptsModel: prompts,
                    profilesModel: profiles,
                    window: window)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            case .skills:
                ProfileSkillsView(
                    profile: profile,
                    skillsModel: skills,
                    profilesModel: profiles)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .navigationTitle(profile.displayName)
        .animation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion), value: window.profileTab)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Tab", selection: $window.profileTab) {
                    Text("Overview").tag(ProfileTab.overview)
                    Text("Prompts").tag(ProfileTab.prompts)
                    Text("Skills").tag(ProfileTab.skills)
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }
        }
    }

    private var overviewForm: some View {
        Form {
            Section {
                LabeledContent("Name", value: profile.displayName)
                if profile.isAliased {
                    LabeledContent("Name in Claude Profiles", value: profile.nativeName)
                }
                HStack {
                    Button("Rename…") { actions.startRename(profile.id) }
                        .buttonStyle(.bordered)
                        .disabled(!actions.canRename(profile.id))
                    if profile.isAliased {
                        Button("Revert Name") { actions.revertName(profile.id) }
                            .buttonStyle(.bordered)
                            .disabled(!actions.canRevertName(profile.id))
                    }
                }
            } header: {
                Text("Name")
            } footer: {
                if profiles.renameBehavior == .studioAlias {
                    Text("Shown only in Claude Studio. The name in Claude Profiles and the Dock doesn't change.")
                }
            }

            Section("Icon") {
                ProfileIconPickerGrid(
                    selectedSymbol: profile.details.iconName ?? ProfileIconCatalog.defaultIcon,
                    isEnabled: profiles.canEdit,
                    onSelect: { symbol in
                        Task { await profiles.setIcon(symbol, for: profile.id) }
                    })
                .padding(.vertical, Spacing.xs)
            }

            if hasStatus {
                Section("Status") {
                    if let isRunning = profile.details.isRunning {
                        LabeledContent("State") {
                            HStack(spacing: Spacing.m) {
                                Label(isRunning ? "Running" : "Not running",
                                      systemImage: isRunning ? "circle.fill" : "circle")
                                    .foregroundStyle(isRunning ? .green : .secondary)
                                if isRunning {
                                    Button("Quit") { actions.quit(profile.id) }
                                        .controlSize(.small)
                                } else {
                                    Button("Open") { actions.open(profile.id) }
                                        .controlSize(.small)
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                    if let lastOpened = profile.details.lastOpened {
                        LabeledContent("Last opened",
                                       value: lastOpened.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let count = profile.details.openCount {
                        LabeledContent("Times opened") { Text(count, format: .number) }
                    }
                }
            }

            if profile.details.isRunning == true, let resources = profile.details.resources {
                Section("Resource Monitor") {
                    LabeledContent("CPU") {
                        Text(String(format: "%.1f%%", resources.cpuPercent))
                            .monospacedDigit()
                    }
                    LabeledContent("Memory") {
                        Text(ProfileGalleryView.formatMemory(resources.memoryBytes))
                            .monospacedDigit()
                    }
                    LabeledContent("Processes") {
                        Text(resources.processCount, format: .number)
                            .monospacedDigit()
                    }
                    let history = profiles.resourceHistory[profile.id] ?? [resources]
                    ResourceGraphView(samples: history)
                        .padding(.vertical, Spacing.xs)
                }
            }

            if let location = profile.details.location {
                Section("Data") {
                    LabeledContent("Folder") {
                        Text(location.path)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Button("Reveal in Finder") { actions.revealDataFolder(profile.id) }
                        .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var hasStatus: Bool {
        profile.details.isRunning != nil
            || profile.details.lastOpened != nil
            || profile.details.openCount != nil
    }
}
