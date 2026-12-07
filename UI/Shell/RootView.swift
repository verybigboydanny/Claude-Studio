import AppKit
import SwiftUI

/// The window's root: a sidebar of profiles and a detail pane. Source:
/// Docs/UI/app-shell-architecture.md sections 2 to 4.
///
/// Data is shared (`ProfilesModel`); selection and rename state are per window (`WindowState`).
/// There are no placeholder screens: Master Prompts, Recently Deleted and the other areas get a
/// route only when they are built.
struct RootView: View {
    let profiles: ProfilesModel
    let prompts: PromptsModel
    let skills: SkillsModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: WindowState
    @State private var profileCommands: ProfileCommandContext
    @State private var promptCommands: PromptCommandContext
    @SceneStorage("sidebarRoute") private var storedRoute = ""
    @SceneStorage("profileTab") private var storedProfileTab = ProfileTab.overview.rawValue
    @SceneStorage("promptViewMode") private var storedViewMode = PromptViewMode.customOrder.rawValue

    init(profiles: ProfilesModel, prompts: PromptsModel, skills: SkillsModel) {
        let window = WindowState()
        self.profiles = profiles
        self.prompts = prompts
        self.skills = skills
        _window = State(initialValue: window)
        _profileCommands = State(initialValue: ProfileCommandContext(profiles: profiles, window: window))
        _promptCommands = State(initialValue: PromptCommandContext(prompts: prompts, window: window))
    }

    private var actions: ProfileActions {
        ProfileActions(profiles: profiles, window: window)
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(window: window, actions: actions)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) { warningStack }
                .overlay(alignment: .bottom) {
                    if let offer = prompts.undoOffer {
                        UndoToast(
                            offer: offer,
                            onUndo: { Task { await prompts.undoDelete() } },
                            onDismiss: { prompts.dismissUndo() })
                    }
                }
                .animation(Motion.resolved(Motion.standard, reduceMotion: reduceMotion), value: window.route)
                .animation(Motion.resolved(Motion.toast, reduceMotion: reduceMotion), value: prompts.undoOffer != nil)
        }
        .preferredColorScheme(.dark)
        .navigationSplitViewStyle(.balanced)
        .tint(Color(red: 0.43, green: 0.33, blue: 0.96))
        .environment(profiles)
        .environment(prompts)
        .environment(skills)
        .focusedSceneValue(\.profileCommands, profileCommands)
        .focusedSceneValue(\.promptCommands, promptCommands)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    actions.refresh()
                    Task {
                        await prompts.refreshAll()
                        await skills.refresh(userInitiated: true)
                    }
                }
                .help("Reload profiles, prompts, and skills")
            }
        }
        .alert(
            activeError?.presentation.title ?? "",
            isPresented: errorIsPresented,
            presenting: activeError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.presentation.message)
        }
        .task {
            restoreState()
            profiles.start()
            prompts.start()
            skills.start()
            await skills.loadIfNeeded()
            await prompts.loadTrashIfNeeded()

            // Poll resource usage every 5 seconds while a window is open so CPU/RAM stay live.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                await profiles.refresh()
            }
        }
        .onChange(of: profiles.profiles.map(\.id)) { _, _ in window.reconcile(with: profiles.state) }
        .onChange(of: profiles.state.value != nil) { _, _ in window.reconcile(with: profiles.state) }
        .onChange(of: window.route) { _, route in storedRoute = route?.storageValue ?? "" }
        .onChange(of: window.profileTab) { _, tab in storedProfileTab = tab.rawValue }
        .onChange(of: window.promptViewMode) { _, mode in storedViewMode = mode.rawValue }
        // The store may not push changes (the contract allows an empty stream), so reload whenever
        // the app comes to the front. Cheap: it is a rescan, and refreshes coalesce.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await profiles.refresh()
                await prompts.refreshAll()
                await skills.refresh()
            }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch window.route {
        case .gallery:
            ProfileGalleryView(window: window)
        case .skills:
            SkillManagerView(skillsModel: skills, profilesModel: profiles)
        case .recentlyDeleted:
            RecentlyDeletedView(promptsModel: prompts, profilesModel: profiles)
        case .profile, nil:
            profileDetail
        }
    }

    @ViewBuilder
    private var profileDetail: some View {
        switch profiles.state {
        case .idle, .loading:
            LoadingStateView(title: "Loading profiles…")
        case .failed(let error):
            ErrorStateView(presentation: StudioErrorPresentation(error)) {
                Task { await profiles.load() }
            }
        case .loaded(let list):
            if list.isEmpty {
                EmptyStateView(
                    title: "No Claude profiles found",
                    systemImage: "person.crop.rectangle.stack",
                    message: "Claude Studio lists profiles created with Claude Profiles. Create one there, then reload.",
                    actionTitle: "Reload",
                    action: { Task { await profiles.load() } })
            } else if let id = window.selectedProfileID, let profile = profiles.profile(for: id) {
                ProfileDetailView(profile: profile, actions: actions, window: window)
            } else {
                ContentUnavailableView("Select a Profile", systemImage: "person.crop.rectangle.stack")
            }
        }
    }

    @ViewBuilder
    private var warningStack: some View {
        let allWarnings = profiles.warnings + prompts.trashWarnings + skills.warnings
        if !allWarnings.isEmpty {
            VStack(spacing: Spacing.s) {
                ForEach(allWarnings, id: \.self) { warning in
                    WarningBanner(warning: warning)
                }
            }
            .padding(Spacing.s)
        }
    }

    // MARK: Helpers

    private var activeError: PresentedError? {
        profiles.presentedError ?? prompts.presentedError ?? skills.presentedError
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { activeError != nil },
            set: {
                if !$0 {
                    profiles.dismissError()
                    prompts.dismissError()
                    skills.dismissError()
                }
            })
    }

    /// Reopens where this window was, if that destination still makes sense once data loads.
    private func restoreState() {
        if window.route == nil, let route = SidebarRoute(storageValue: storedRoute) {
            window.route = route
        }
        if let tab = ProfileTab(rawValue: storedProfileTab) {
            window.profileTab = tab
        }
        if let mode = PromptViewMode(rawValue: storedViewMode) {
            window.promptViewMode = mode
        }
    }
}

#if DEBUG
#Preview("Root: loaded") {
    RootView(
        profiles: ProfilesModel(store: MockProfileStore()),
        prompts: PromptsModel(store: MockPromptStore()),
        skills: SkillsModel(store: MockSkillStore()))
        .frame(width: 1000, height: 640)
}

#Preview("Root: read-only warning") {
    RootView(
        profiles: ProfilesModel(store: MockProfileStore(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])),
        prompts: PromptsModel(store: MockPromptStore(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])),
        skills: SkillsModel(store: MockSkillStore(warnings: [StoreWarning(kind: .storeReadOnly, detail: "")])))
        .frame(width: 1000, height: 640)
}

#Preview("Root: no profiles") {
    RootView(
        profiles: ProfilesModel(store: MockProfileStore(profiles: [])),
        prompts: PromptsModel(store: MockPromptStore()),
        skills: SkillsModel(store: MockSkillStore()))
        .frame(width: 1000, height: 640)
}
#endif
